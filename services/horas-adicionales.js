import {Prisma} from '../generated/prisma/client.ts';

const minute=60000, hour=60*minute, day=24*hour, offset=5*hour;
const D=Prisma.Decimal;
export const OVERTIME_SOURCE='https://www.trabajo.gob.ec/5-cual-es-la-jornada-maxima-de-trabajo-para-el-personal-sujeto-al-codigo-del-trabajo-y-cuando-procede-el-pago-por-horas-suplementarias-y-extraordinarias/';

export function calculateOvertime(intervals,dayTypes,base){
 const rate=new D(base);
 if(!rate.isFinite()||!rate.gt(0))throw new RangeError('Base diurna inválida');
 const daily=new Map(),weekly=new Map(),segments=[];
 const amounts={SUPLEMENTARIA:new D(0),EXTRAORDINARIA:new D(0)};
 let previousEnd=-Infinity;
 for(const interval of [...intervals].sort((a,b)=>Date.parse(a.inicio)-Date.parse(b.inicio))){
  const start=Date.parse(interval.inicio),end=Date.parse(interval.fin);
  if(!Number.isFinite(start)||!Number.isFinite(end)||end<=start||start<previousEnd)
   throw new RangeError('Intervalos adicionales inválidos o solapados');
  previousEnd=end;
  for(let cursor=start;cursor<end;){
   const localDay=Math.floor((cursor-offset)/day)*day;
   const midnight=localDay+offset;
   const date=new Date(localDay).toISOString().slice(0,10);
   const dayType=dayTypes[date];
   if(!['ORDINARIO','DESCANSO','FERIADO'].includes(dayType))
    throw new RangeError('Falta clasificación documentada del día '+date);
   const early=cursor<midnight+6*hour;
   const until=Math.min(end,early?midnight+6*hour:midnight+day);
   const minutes=(until-cursor)/minute;
   const kind=early||dayType!=='ORDINARIO'?'EXTRAORDINARIA':'SUPLEMENTARIA';
   const multiplier=kind==='SUPLEMENTARIA'?'1.5':'2';
   if(kind==='SUPLEMENTARIA'){
    const weekday=new Date(localDay).getUTCDay()||7;
    const week=localDay-(weekday-1)*day;
    daily.set(date,(daily.get(date)||0)+minutes);
    weekly.set(week,(weekly.get(week)||0)+minutes);
    if(daily.get(date)>240||weekly.get(week)>720)
     throw new RangeError('Límite de horas suplementarias excedido');
   }
   const amount=rate.times(until-cursor).times(multiplier).div(hour);
   amounts[kind]=amounts[kind].plus(amount);
   segments.push({asistencia_id:interval.asistencia_id,inicio:new Date(cursor).toISOString(),
    fin:new Date(until).toISOString(),fecha_local:date,tipo_dia:dayType,
    tipo:kind,minutos:minutes,multiplicador:multiplier});
   cursor=until;
  }
 }
 return {base_hora_diurna:rate.toString(),fuente:OVERTIME_SOURCE,segmentos:segments,
  suplementarias:amounts.SUPLEMENTARIA.toFixed(2),extraordinarias:amounts.EXTRAORDINARIA.toFixed(2)};
}

export function authorizeOvertime(input,observed,actorId){
 const reference=typeof input?.referencia==='string'?input.referencia.trim():'';
 if(reference.length<5||reference.length>120||!Array.isArray(input?.intervalos)||
    !input.intervalos.length||input.intervalos.length>150||
    !/^\d{1,5}(\.\d{1,6})?$/.test(String(input?.base_hora_diurna)))
  throw new RangeError('Indique intervalos, base diurna y referencia de autorización');
 const intervals=input.intervalos.map(row=>{
  const id=String(row?.asistencia_id),start=Date.parse(row?.inicio),end=Date.parse(row?.fin);
  const hasZone=value=>typeof value==='string'&&/T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,3})?)?(?:Z|[+-]\d{2}:\d{2})$/.test(value);
  if(!/^\d+$/.test(id)||!hasZone(row?.inicio)||!hasZone(row?.fin)||
     !Number.isFinite(start)||!Number.isFinite(end)||start>=end||
     !observed.some(x=>x.asistencia_id===id&&Date.parse(x.inicio)<=start&&Date.parse(x.fin)>=end))
   throw new RangeError('La autorización debe estar dentro de una marcación conciliada');
  return {asistencia_id:id,inicio:new Date(start).toISOString(),fin:new Date(end).toISOString()};
 });
 const result=calculateOvertime(intervals,input.tipos_dia||{},input.base_hora_diurna);
 return {...result,referencia:reference,autorizado_por:actorId,autorizado_en:new Date().toISOString(),
  intervalos:intervals,tipos_dia:Object.fromEntries(result.segmentos.map(s=>[s.fecha_local,s.tipo_dia]))};
}

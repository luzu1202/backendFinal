import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';

const D=Prisma.Decimal;
const money=value=>new D(value);
const accounts={salary:'2.1.04',iess:'2.1.07',provisions:'2.1.08'};
const origins={salary:'NOMINA_PAGO',iess:'NOMINA_IESS',provisions:'NOMINA_PROV'};
const simulation='1.1.09';
const options={isolationLevel:'Serializable',timeout:30000};

function roleIds(values){
 if(!Array.isArray(values)||!values.length||values.length>30||
    values.some(value=>!/^\d{1,18}$/.test(String(value))||BigInt(value)<1n))
  throw fail(400,'Seleccione entre 1 y 30 roles válidos');
 return [...new Set(values.map(value=>BigInt(value)))].sort((a,b)=>a<b?-1:a>b?1:0);
}

function line(codigo,debe,haber){
 return {codigo,debe:String(debe),haber:String(haber)};
}

async function post(tx,origin,id,actor,description,lines){
 const debit=lines.reduce((sum,l)=>sum.plus(l.debe),money(0));
 const credit=lines.reduce((sum,l)=>sum.plus(l.haber),money(0));
 if(!debit.gt(0)||!debit.eq(credit)||lines.some(l=>money(l.debe).lt(0)||money(l.haber).lt(0)))
  throw fail(409,'El asiento de nómina debe estar balanceado y tener importe positivo');
 await tx.$queryRaw`SELECT fn_erp_asiento(${origin},${id},${description},${actor}::integer,CURRENT_DATE,${JSON.stringify(lines)}::jsonb)::text`;
 const entry=await tx.asiento_contable.findFirstOrThrow({where:{tipo_origen:origin,origen_id:id},select:{asiento_id:true}});
 return String(entry.asiento_id);
}

async function lockedRole(tx,id){
 const row=await tx.rol_pago.findUnique({where:{rol_pago_id:id},include:{periodo_nomina:true,rol_pago_detalle:{include:{rubro_nomina:true}}}});
 if(!row)throw fail(404,'Rol de pago inexistente');
 await tx.$queryRaw`SELECT periodo_id FROM periodo_nomina WHERE periodo_id=${row.periodo_id} FOR UPDATE`;
 await tx.$queryRaw`SELECT rol_pago_id FROM rol_pago WHERE rol_pago_id=${id} FOR UPDATE`;
 return row;
}

function event(actor,reference,asiento_id){
 return {usuario_id:actor,fecha:new Date().toISOString(),referencia:reference,asiento_id};
}

function requireOpen(row){
 if(row.periodo_nomina.estado!=='ABIERTO')throw fail(409,'El período no está abierto');
}

export async function payrollAction(tx,action,ids,actor,reference,kind='salary'){
 if(action==='pagar'&&!Object.hasOwn(origins,kind))throw fail(400,'Tipo de obligación inválido');
 const out=[];
 for(const id of roleIds(ids)){
  const row=await lockedRole(tx,id);
  const snapshot=row.calculo_preliminar||{},finance=snapshot.finanzas||{};
  if(action==='aprobar'&&['APROBADO','PAGADO'].includes(row.estado)&&finance.aprobacion||
     action==='pagar'&&finance.pagos?.[kind]&&row.estado!=='ANULADO'||
     action==='anular'&&row.estado==='ANULADO'&&finance.anulacion){
   out.push(row);continue;
  }
  requireOpen(row);
  let state=row.estado;
  if(action==='aprobar'){
   if(state!=='DEFINITIVO'||!snapshot.liquidacion||snapshot.bloqueos?.length)
    throw fail(409,'El rol debe tener una liquidación definitiva sin bloqueos');
   const detail=row.rol_pago_detalle;
   const amount=code=>money(detail.find(x=>x.rubro_nomina.codigo===code)?.monto||0);
   const personal=amount('IESS_PERSONAL'),patronal=money(snapshot.iess_patronal);
   const provision=Object.values(snapshot.provisiones||{}).reduce((sum,value)=>sum.plus(value),money(0));
   const reserve=money(snapshot.provisiones?.fondoIess||0);
   const iess=personal.plus(patronal).plus(reserve),provisions=provision.minus(reserve);
   if(!row.total_egresos.eq(personal)||!row.total_ingresos.minus(personal).eq(row.neto_pagar)||
      !detail.filter(x=>x.rubro_nomina.tipo==='INGRESO').reduce((sum,x)=>sum.plus(x.monto),money(0)).eq(row.total_ingresos))
    throw fail(409,'El rol contiene descuentos sin cuenta o importes inconsistentes');
   const lines=[line('6.1.01',row.total_ingresos,0),line('6.1.04',patronal.plus(provision),0),
    line(accounts.salary,0,row.neto_pagar),line(accounts.iess,0,iess),line(accounts.provisions,0,provisions)];
   const seat=await post(tx,'NOMINA',id,actor,'Liquidación de nómina',lines);
   finance.aprobacion=event(actor,reference,seat);
   finance.obligaciones={salary:String(row.neto_pagar),iess:String(iess),provisions:String(provisions)};
   finance.pagos={};
   state='APROBADO';
  } else if(action==='pagar'){
   if(!['APROBADO','PAGADO'].includes(state)||!finance.aprobacion||!Object.hasOwn(origins,kind))
    throw fail(409,'Se requiere un rol aprobado y un tipo de obligación válido');
   const amount=money(finance.obligaciones[kind]);
   if(!amount.gt(0))throw fail(409,'No existe importe pendiente en esa obligación');
   const seat=await post(tx,origins[kind],id,actor,'Pago simulado de nómina',
    [line(accounts[kind],amount,0),line(simulation,0,amount)]);
   finance.pagos[kind]=event(actor,reference,seat);
   if(kind==='salary')state='PAGADO';
  } else if(action==='anular'){
   if(!['DEFINITIVO','APROBADO','PAGADO'].includes(state))throw fail(409,'El rol no admite anulación');
   let seat=null;
   if(finance.aprobacion){
    const lines=await tx.$queryRaw`
     SELECT c.codigo,sum(d.haber) AS debe,sum(d.debe) AS haber
     FROM asiento_contable a JOIN asiento_detalle d USING(asiento_id) JOIN cuenta_contable c USING(cuenta_id)
     WHERE a.origen_id=${id} AND a.tipo_origen IN ('NOMINA','NOMINA_PAGO','NOMINA_IESS','NOMINA_PROV')
     GROUP BY c.codigo`;
    seat=await post(tx,'NOMINA_REV',id,actor,'Reversión de nómina anulada',lines.map(x=>{
     const net=money(x.debe).minus(x.haber);
     return net.gte(0)?line(x.codigo,net,0):line(x.codigo,0,net.neg());
    }));
   } else if(state!=='DEFINITIVO')throw fail(409,'El rol histórico no tiene trazabilidad financiera');
   finance.anulacion=event(actor,reference,seat);
   state='ANULADO';
  } else throw fail(400,'Operación inválida');
  const updated=await tx.rol_pago.update({where:{rol_pago_id:id},
   data:{estado:state,calculo_preliminar:{...snapshot,finanzas:finance}}});
  out.push(updated);
 }
 return out;
}

export async function payrollClose(tx,id,actor,reference){
 await tx.$queryRaw`SELECT periodo_id FROM periodo_nomina WHERE periodo_id=${id} FOR UPDATE`;
 const period=await tx.periodo_nomina.findUnique({where:{periodo_id:id},include:{rol_pago:true}});
 if(!period)throw fail(404,'Período inexistente');
 if(period.estado==='CERRADO')return period;
 if(period.estado!=='ABIERTO'||!period.rol_pago.some(x=>x.estado==='PAGADO')||
    period.rol_pago.some(x=>!['PAGADO','ANULADO'].includes(x.estado)))
  throw fail(409,'El período requiere roles pagados o anulados');
 for(const row of period.rol_pago){
  if(row.estado==='ANULADO')continue;
  const finance=row.calculo_preliminar?.finanzas;
  if(!finance?.obligaciones||Object.entries(finance.obligaciones).some(([key,amount])=>money(amount).gt(0)&&!finance.pagos?.[key]))
   throw fail(409,'El período tiene obligaciones pendientes de pago simulado');
 }
 const contracts=await tx.contrato.findMany({where:{tipo:{not:'PRACTICAS'},fecha_inicio:{lte:period.fecha_fin},
  OR:[{fecha_fin:null},{fecha_fin:{gte:period.fecha_inicio}}],
  empleado:{fecha_ingreso:{lte:period.fecha_fin},OR:[{fecha_salida:null},{fecha_salida:{gte:period.fecha_inicio}}]}},
  select:{empleado_id:true}});
 const covered=new Set(period.rol_pago.map(x=>x.empleado_id));
 if(contracts.some(x=>!covered.has(x.empleado_id)))throw fail(409,'Hay empleados con contrato sin rol en el período');
 for(const row of period.rol_pago)await tx.rol_pago.update({where:{rol_pago_id:row.rol_pago_id},
  data:{calculo_preliminar:{...row.calculo_preliminar,cierre:event(actor,reference,null)}}});
 return tx.periodo_nomina.update({where:{periodo_id:id},data:{estado:'CERRADO'}});
}

export function payrollOperation(action){
 return async(req,res)=>{
  const reference=typeof req.body?.referencia==='string'?req.body.referencia.trim():'';
  if(reference.length<5||reference.length>120)throw fail(400,'Indique una referencia o justificación');
  const actor=req.user.usuario_id;
  const id=Number(req.body?.periodo_id);
  if(action==='cerrar'&&(!Number.isInteger(id)||id<1||id>2147483647))throw fail(400,'Período inválido');
  const result=await prisma.$transaction(tx=>action==='cerrar'
   ?payrollClose(tx,id,actor,reference)
   :payrollAction(tx,action,req.body?.roles,actor,reference,req.body?.obligacion),options);
  res.json(result);
 };
}

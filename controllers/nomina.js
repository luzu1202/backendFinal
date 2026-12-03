import {reviewAttendance,payrollAttendanceBlockers} from '../services/asistencia-nomina.js';
import {nightPremium,NIGHT_SOURCE} from '../services/recargo-nocturno.js';
import {annualIncomeTax} from '../services/impuesto-renta-nomina.js';
import {payrollBenefits} from '../services/beneficios-nomina.js';
import {authorizeOvertime} from '../services/horas-adicionales.js';
import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
import {Prisma} from '../generated/prisma/client.ts';
const D=value=>new Prisma.Decimal(value);
const round=value=>value.toDecimalPlaces(2);
const integer=(value,min,max)=>{const n=Number(value);if(!Number.isSafeInteger(n)||n<min||n>max)throw fail(400,'Valor inválido');return n};
const include={empleado:{select:{empleado_id:true,nombres:true,apellidos:true,cedula:true,cargo:{select:{nombre:true}}}},periodo_nomina:true,rol_pago_detalle:{include:{rubro_nomina:true}}};
export async function periods(req,res){res.json(await prisma.periodo_nomina.findMany({orderBy:[{anio:'desc'},{mes:'desc'}],take:120}))}
export async function period(req,res){
 const anio=integer(req.body?.anio,2000,2100),mes=integer(req.body?.mes,1,12);
 const row=await prisma.periodo_nomina.create({data:{anio,mes,fecha_inicio:new Date(Date.UTC(anio,mes-1,1)),fecha_fin:new Date(Date.UTC(anio,mes,0))}});
 res.status(201).json(row);
}
export async function list(req,res){
 const where={},page=integer(req.query.page||1,1,10000);
 if(req.query.periodo)where.periodo_id=integer(req.query.periodo,1,2147483647);
 if(req.query.empleado)where.empleado_id=integer(req.query.empleado,1,2147483647);
 if(req.query.estado){if(!['BORRADOR','DEFINITIVO','APROBADO','PAGADO','ANULADO'].includes(req.query.estado))throw fail(400,'Estado inválido');where.estado=req.query.estado}
 const [rows,total,totales]=await prisma.$transaction([
  prisma.rol_pago.findMany({where,include,orderBy:{rol_pago_id:'desc'},skip:(page-1)*25,take:25}),
  prisma.rol_pago.count({where}),
  prisma.rol_pago.groupBy({by:['periodo_id','estado'],where,orderBy:[{periodo_id:'desc'},{estado:'asc'}],_count:{_all:true},_sum:{total_ingresos:true,total_egresos:true,neto_pagar:true}})
 ]);
 res.json({rows,total,page,totales});
}
export async function finalize(req,res){return review(req,res,true)}
export async function review(req,res,definitive=false){
 const reference=req.body?.referencia;
 if(typeof reference!=='string'||reference.trim().length<5||reference.trim().length>120)
  throw fail(400,'Indique la referencia documental de la revision');
 return calculate(req,res,{reference:reference.trim(),definitive:definitive===true});
}
export async function draft(req,res){return calculate(req,res)}
async function calculate(req,res,reviewRequest){
 const rows=await prisma.$transaction(tx=>calculatePayroll(tx,req.body,req.user,reviewRequest),
  {isolationLevel:'Serializable',timeout:30000});
 res.status(201).json(rows);
}

export async function calculatePayroll(tx,body,user,reviewRequest){
 const periodo_id=integer(body?.periodo_id,1,2147483647),input=body?.empleados;
 if(!Array.isArray(input)||!input.length||input.length>50)throw fail(400,'Seleccione entre 1 y 50 empleados');
 const ids=[...new Set(input.map(x=>integer(x,1,2147483647)))];
 const period=await tx.periodo_nomina.findUnique({where:{periodo_id}});
 if(period?.estado!=='ABIERTO')throw fail(409,'Período no abierto');
 const rules=await tx.$queryRaw`SELECT * FROM talento_parametro_nomina WHERE desde<=${period.fecha_inicio}::date AND hasta>=${period.fecha_fin}::date LIMIT 2`;
 if(rules.length!==1)throw fail(409,'Debe existir una única configuración verificada para todo el período');
 const [rule]=rules;
 const expanded=Boolean(reviewRequest)||body?.recalcular===true;
 const concepts=await tx.rubro_nomina.findMany({where:{codigo:{in:['SUELDO','IESS_PERSONAL','DECIMO_13','DECIMO_14','FONDO_RESERVA','BONIFICACION','COMISION','ANTICIPO','DESCUENTO_AUT','RECARGO_NOCTURNO','HORAS_EXTRA']}}});
 const code=Object.fromEntries(concepts.map(c=>[c.codigo,c.rubro_id])),out=[];
 for(const empleado_id of ids){
  const employee=await tx.empleado.findUnique({where:{empleado_id},select:{estado:true,fecha_ingreso:true,fecha_salida:true}});
  if(!employee||employee.fecha_ingreso>period.fecha_inicio||employee.fecha_salida&&employee.fecha_salida<period.fecha_fin||!['ACTIVO','VACACIONES','RETIRADO'].includes(employee.estado))throw fail(409,'Empleado sin período ordinario completo: '+empleado_id);
  const contracts=await tx.contrato.findMany({where:{empleado_id,fecha_inicio:{lte:period.fecha_inicio},OR:[{fecha_fin:null},{fecha_fin:{gte:period.fecha_fin}}]}});
  if(contracts.length!==1||contracts[0].tipo==='PRACTICAS'||contracts[0].horas_semana!==40)throw fail(409,'Se requiere contrato ordinario de jornada completa para el período: '+empleado_id);
  const gross=D(contracts[0].salario_base);if(gross.lt(rule.sbu))throw fail(409,'Remuneración por debajo del SBU del período');
  const novedades=expanded?await tx.nomina_novedad.findMany({where:{periodo_id,empleado_id,anulada_en:null},orderBy:{novedad_id:'asc'}}):[];
  const values=new Map();
  for(const n of novedades)values.set(n.codigo,(values.get(n.codigo)||D(0)).plus(n.monto));
  const earn=['BONIFICACION','COMISION','RECARGO_NOCTURNO','HORAS_EXTRA'],deduct=['ANTICIPO','DESCUENTO_AUT'];
  const requested=body?.beneficios_por_empleado?.[empleado_id]||(ids.length===1?body?.beneficios:null)||{};
  const previous=await tx.rol_pago.findUnique({where:{periodo_id_empleado_id:{periodo_id,empleado_id}},include});
  if(previous&&!expanded){out.push({...previous,existente:true});continue}
  if(reviewRequest&&!previous)throw fail(409,'Genere primero el borrador del empleado '+empleado_id);
  if(previous?.estado&&previous.estado!=='BORRADOR')throw fail(409,'Solo se recalculan borradores');
  let review,night,overtime;
  const overtimeInput=body?.horas_adicionales_por_empleado?.[empleado_id];
  const savedOvertime=previous?.calculo_preliminar?.horas_adicionales;
  const overtimeHistory=[...(previous?.calculo_preliminar?.historial_horas_adicionales||[])];
  if(expanded){
   const attendance=await tx.asistencia.findMany({where:{empleado_id,fecha:{gte:new Date(+period.fecha_inicio-86400000),lte:period.fecha_fin}},select:{asistencia_id:true,turno_id:true,fecha:true,hora_entrada:true,hora_salida:true,minutos_atraso:true,estado:true,turno:{select:{hora_inicio:true,hora_fin:true}}}});
   const schedules=await tx.horario_empleado.findMany({
    where:{empleado_id,vigente_desde:{lte:period.fecha_fin},OR:[{vigente_hasta:null},{vigente_hasta:{gte:new Date(+period.fecha_inicio-86400000)}}]},
    select:{turno_id:true,dia_semana:true,vigente_desde:true,vigente_hasta:true,turno:{select:{hora_inicio:true,hora_fin:true}}}
   });
   review=reviewAttendance(attendance,period.fecha_inicio,period.fecha_fin,schedules);
   if(overtimeInput!==undefined&&!reviewRequest)throw fail(400,'Autorice las horas desde la revisión');
   const authorization=overtimeInput===undefined?savedOvertime:overtimeInput;
   if(overtimeInput!==undefined&&(!overtimeInput||typeof overtimeInput!=='object'))
    throw fail(400,'La autorización de horas adicionales debe incluir su evidencia');
   if(authorization){
    if(!code.HORAS_EXTRA)throw fail(409,'Falta el rubro de horas adicionales');
    try {
     overtime=authorizeOvertime(authorization,review.intervalos_adicionales,
      overtimeInput===undefined?savedOvertime.autorizado_por:user.usuario_id);
     if(D(overtime.base_hora_diurna).gt(gross))throw new RangeError('Base diurna inválida');
     if(savedOvertime){
      const key=x=>JSON.stringify([x.base_hora_diurna,
       x.intervalos.map(i=>[i.asistencia_id,i.inicio,i.fin]).sort(),
       Object.entries(x.tipos_dia).sort()]);
      const same=key(overtime)===key(savedOvertime);
      if(overtimeInput===undefined||overtime.referencia===savedOvertime.referencia&&same){
       overtime.autorizado_en=savedOvertime.autorizado_en;
       overtime.autorizado_por=savedOvertime.autorizado_por;
      } else {
       if(overtime.referencia===savedOvertime.referencia||overtimeHistory.some(x=>x.referencia===overtime.referencia))
        throw new RangeError('El cambio de autorización exige una referencia nueva');
       overtimeHistory.push({...savedOvertime,reemplazada_en:overtime.autorizado_en,reemplazada_por:user.usuario_id});
      }
     }
    } catch(error) {
     if(!(error instanceof RangeError))throw error;
     throw fail(409,error.message);
    }
    const amount=D(overtime.suplementarias).plus(overtime.extraordinarias);
    if(amount.gt(0))values.set('HORAS_EXTRA',amount);
   }

   if(reviewRequest&&requested.base_hora_diurna!=null&&requested.base_hora_diurna!==''){
    const raw=String(requested.base_hora_diurna);
    if(!/^\d{1,5}(\.\d{1,6})?$/.test(raw)||!D(raw).gt(0)||D(raw).gt(gross))
     throw fail(400,'Base de hora diurna invalida para '+empleado_id);
    if(!review.minutos_nocturnos_en_horario)throw fail(409,'No existen minutos nocturnos conciliables');
    if(overtime&&!D(raw).eq(overtime.base_hora_diurna))throw fail(409,'Use la misma base diurna para horas y recargos');
    if(payrollAttendanceBlockers(review).some(reason=>reason!=='RECARGO_NOCTURNO_SIN_LIQUIDAR'&&!(overtime&&reason==='HORAS_ADICIONALES_SIN_LIQUIDAR')))
     throw fail(409,'Concilie las incidencias de asistencia antes de liquidar el recargo nocturno');
    if(!code.RECARGO_NOCTURNO)throw fail(409,'Falta el rubro de recargo nocturno');
    const amount=nightPremium(raw,review.minutos_nocturnos_en_horario);
    if(amount.gt(0))values.set('RECARGO_NOCTURNO',amount);
    night={base_hora_diurna:raw,minutos:review.minutos_nocturnos_en_horario,
     tasa:'25',monto:String(amount),fuente:NIGHT_SOURCE,referencia:reviewRequest.reference};
   }
  }
  const insured=earn.reduce((amount,key)=>amount.plus(values.get(key)||0),gross);
  const personal=round(insured.times(rule.iess_personal).div(100)),patronal=round(insured.times(rule.iess_patronal).div(100));
  const deductions=deduct.reduce((amount,key)=>amount.plus(values.get(key)||0),personal);
  const detail=[{rubro_id:code.SUELDO,monto:gross,descripcion:'Remuneraci?n mensual seg?n contrato'},{rubro_id:code.IESS_PERSONAL,monto:personal,descripcion:'Aporte personal estimado'}];
  let income=insured;
  for(const [key,monto] of values)detail.push({rubro_id:code[key],monto,descripcion:key==='RECARGO_NOCTURNO'?'Recargo nocturno ordinario (art. 49)':key==='HORAS_EXTRA'?'Horas adicionales autorizadas (art. 55)':'Novedades registradas con referencia'});
  const snapshot={parametro_id:rule.parametro_id,iess_patronal:String(patronal),alcance:'SUELDO_IESS',contrato_id:contracts[0].contrato_id,fuentes:{sbu:rule.fuente_sbu,iess:rule.fuente_iess}};
  if(expanded){
   const saving=requested.guardar_configuracion===true;
   if(saving&&!reviewRequest)throw fail(400,'Guarde la configuración de beneficios desde la revisión');
   const context={employeeId:empleado_id,effectiveDate:period.fecha_inicio,requested,actorId:user.usuario_id};
   const explicit=Boolean(requested.decimo_13||requested.decimo_14||requested.fondo_reserva);
   let saved=explicit?null:await payrollBenefits(tx,context);
   const selected=saved||requested;
   const config={decimo_13:selected.decimo_13,decimo_14:selected.decimo_14,fondo_reserva:selected.fondo_reserva||null};
   const valid=['MENSUAL','ACUMULADO'];
   if(!valid.includes(config.decimo_13)||!valid.includes(config.decimo_14))throw fail(400,'Seleccione modalidad de cada d?cimo seg?n solicitud del trabajador');
   const year=new Date(employee.fecha_ingreso);year.setUTCFullYear(year.getUTCFullYear()+1);
   const applicable=period.fecha_inicio>year,partial=period.fecha_inicio<=year&&period.fecha_fin>year;
   if(applicable&&!['EMPLEADO','IESS'].includes(config.fondo_reserva))throw fail(400,'Confirme el destino del fondo de reserva');
   if(config.fondo_reserva!==null&&!['EMPLEADO','IESS'].includes(config.fondo_reserva))
    throw fail(400,'Destino del fondo de reserva inválido');
   if(saving){
    const reference=typeof requested.referencia_configuracion==='string'?requested.referencia_configuracion.trim():'';
    if(!explicit||reference.length<5||reference.length>120)
     throw fail(400,'Registre los beneficios y su referencia documental para '+empleado_id);
    saved=await payrollBenefits(tx,{...context,reference});
   }
   if(saved)snapshot.configuracion_beneficios={
    id:saved.beneficio_id,vigente_desde:saved.vigente_desde.toISOString().slice(0,10),
    referencia:saved.referencia,usuario_id:saved.usuario_id
   };
   const amounts={DECIMO_13:round(insured.div(rule.divisor_decimos)),DECIMO_14:round(D(rule.sbu).div(rule.divisor_decimos)),FONDO_RESERVA:applicable?round(insured.times(rule.fondo_reserva).div(100)):D(0)};
   const add=(key,condition)=>{if(condition&&amounts[key].gt(0)){detail.push({rubro_id:code[key],monto:amounts[key],descripcion:'Beneficio mensual estimado'});income=income.plus(amounts[key])}};
   add('DECIMO_13',config.decimo_13==='MENSUAL');
   add('DECIMO_14',config.decimo_14==='MENSUAL');
   add('FONDO_RESERVA',config.fondo_reserva==='EMPLEADO');
   Object.assign(snapshot,{alcance:'BENEFICIOS_MENSUALES_REVISION',tasas:{sbu:String(rule.sbu),iess_personal:String(rule.iess_personal),iess_patronal:String(rule.iess_patronal),divisor_decimos:String(rule.divisor_decimos),fondo_reserva:String(rule.fondo_reserva)},beneficios:config,provisiones:{decimo13:config.decimo_13==='ACUMULADO'?String(amounts.DECIMO_13):'0',decimo14:config.decimo_14==='ACUMULADO'?String(amounts.DECIMO_14):'0',vacaciones:String(round(insured.div(rule.divisor_vacaciones))),fondoIess:config.fondo_reserva==='IESS'?String(amounts.FONDO_RESERVA):'0'},asistencia:review,responsable_id:user.usuario_id,calculado_en:new Date().toISOString()});
   const observedMs=review.intervalos_adicionales.reduce((sum,x)=>sum+Date.parse(x.fin)-Date.parse(x.inicio),0);
   const authorizedMs=overtime?.intervalos.reduce((sum,x)=>sum+Date.parse(x.fin)-Date.parse(x.inicio),0);
   const crossPeriodWeek=overtime?.segmentos.some(segment=>{
    if(segment.tipo!=='SUPLEMENTARIA')return false;
    const date=new Date(segment.fecha_local);
    const monday=+date-((date.getUTCDay()||7)-1)*86400000;
    return monday<+period.fecha_inicio||monday+6*86400000>+period.fecha_fin;
   });
   const attendanceBlockers=payrollAttendanceBlockers(review).filter(reason=>
    !(night&&reason==='RECARGO_NOCTURNO_SIN_LIQUIDAR')&&
    !(overtime&&authorizedMs===observedMs&&reason==='HORAS_ADICIONALES_SIN_LIQUIDAR'));
   if(crossPeriodWeek)attendanceBlockers.push('SEMANA_SUPLEMENTARIA_INTERPERIODO');
   snapshot.bloqueos=[
    ...attendanceBlockers,
    ...(partial?['ELEGIBILIDAD_PARCIAL_FONDO_RESERVA']:[]),
    'RETENCION_Y_APROBACION_PENDIENTES'
   ];
   if(reviewRequest){
    snapshot.revision={
     referencia:reviewRequest.reference,
     revisado_por:user.usuario_id,
     revisado_en:new Date().toISOString(),
     jornada_conciliada:attendanceBlockers.length===0
    };
   }
   const projection=body?.proyeccion_tributaria_por_empleado?.[empleado_id];
   if(reviewRequest&&projection!==undefined){
    const base=projection?.base_imponible_anual;
    const reference=projection?.referencia?.trim?.();
    if(typeof base!=='string'||!/^\d{1,12}(\.\d{1,2})?$/.test(base)||
     typeof reference!=='string'||reference.length<5||reference.length>120)
     throw fail(400,'Registre la base imponible anual y su referencia documental para '+empleado_id);
    if(period.anio!==2026)throw fail(409,'No existe tabla tributaria verificada para el ejercicio del período');
    snapshot.proyeccion_tributaria={
     ...annualIncomeTax(period.anio,base),referencia:reference,revisado_por:user.usuario_id
    };
   }
   snapshot.vigencia_parametro={desde:rule.desde.toISOString().slice(0,10),hasta:rule.hasta.toISOString().slice(0,10)};
   snapshot.tasas.divisor_vacaciones=String(rule.divisor_vacaciones);
   if(night)snapshot.recargo_nocturno=night;
   if(overtime)snapshot.horas_adicionales=overtime;
   if(overtimeHistory.length)snapshot.historial_horas_adicionales=overtimeHistory;
   snapshot.base_iess=String(insured);
   snapshot.novedades=novedades.map(n=>({id:n.novedad_id,codigo:n.codigo,monto:String(n.monto),referencia:n.referencia,usuario_id:n.usuario_id}));
   snapshot.fuentes.materia_gravada='https://www.iess.gob.ec/documents/10162/36866907/11.%2BLey%2Bde%2BSeguridad%2BSocial.pdf';
   Object.assign(snapshot.fuentes,{beneficios:rule.ref_beneficios,reserva:rule.ref_reserva,vacaciones:rule.ref_vacaciones});
  }
  if(deductions.gt(income))throw fail(409,'Los descuentos superan los ingresos de este borrador');
  const data={total_ingresos:income,total_egresos:deductions,neto_pagar:income.minus(deductions),calculo_preliminar:snapshot};
  if(reviewRequest?.definitive){
   if(!previous?.calculo_preliminar?.revision)throw fail(409,'Revise el borrador antes de liquidarlo');
   const tax=snapshot.proyeccion_tributaria;
   if(!tax||!D(tax.impuesto_causado).eq(0)||D(tax.base_imponible).lt(insured.minus(personal)))
    throw fail(409,'Este flujo requiere una proyección anual documentada sin impuesto causado');
   if(deduct.some(key=>values.get(key)?.gt(0)))throw fail(409,'Existen descuentos pendientes de imputación contable');
   snapshot.bloqueos=snapshot.bloqueos.filter(reason=>reason!=='RETENCION_Y_APROBACION_PENDIENTES');
   if(snapshot.bloqueos.length)throw fail(409,'Liquidación bloqueada: '+snapshot.bloqueos.join(', '));
   if(!data.neto_pagar.gt(0))throw fail(409,'La liquidación requiere un líquido positivo');
   snapshot.liquidacion={usuario_id:user.usuario_id,referencia:reviewRequest.reference,
    fecha:new Date().toISOString(),retencion_mensual:'0.00',ejercicio:tax.ejercicio};
   snapshot.alcance='LIQUIDACION_DEFINITIVA';
   data.estado='DEFINITIVO';
  }
  if(previous)await tx.rol_pago_detalle.deleteMany({where:{rol_pago_id:previous.rol_pago_id}});
  const row=previous?await tx.rol_pago.update({where:{rol_pago_id:previous.rol_pago_id},data:{...data,rol_pago_detalle:{create:detail}},include}):await tx.rol_pago.create({data:{...data,periodo_id,empleado_id,rol_pago_detalle:{create:detail}},include});
  out.push({...row,aporte_patronal_estimado:patronal});
 }
 return out;
}

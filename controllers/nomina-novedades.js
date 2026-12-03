import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';

const codes=['BONIFICACION','COMISION','ANTICIPO','DESCUENTO_AUT'];
const id=value=>{const n=Number(value);if(!Number.isInteger(n)||n<1||n>2147483647)throw fail(400,'Identificador inválido');return n};
const text=(value,max)=>{if(typeof value!=='string'||!value.trim()||value.trim().length>max)throw fail(400,'Indique referencia o justificación válida');return value.trim()};
const txOptions={isolationLevel:'Serializable'};
async function writeNovelty(operation,{retryUnique=false}={}){
 for(let attempt=0;attempt<3;attempt++){
  try{return await prisma.$transaction(operation,txOptions)}
  catch(error){
   const retryable=error.code==='P2034'||(retryUnique&&error.code==='P2002');
   if(!retryable)throw error;
   if(attempt===2)throw fail(409,'La novedad cambio durante el registro. Vuelva a consultar y reintente.');
  }
 }
}
async function checkOpen(tx,periodo_id,empleado_id){
 const p=await tx.periodo_nomina.findUnique({where:{periodo_id}});
 if(p?.estado!=='ABIERTO')throw fail(409,'El período no está abierto');
 if(!await tx.empleado.findUnique({where:{empleado_id},select:{empleado_id:true}}))throw fail(404,'Empleado inexistente');
 if(await tx.rol_pago.count({where:{periodo_id,empleado_id,estado:{not:'BORRADOR'}}}))throw fail(409,'El rol definitivo protege sus novedades');
}
export async function list(req,res){
 const where={periodo_id:id(req.query.periodo),...(req.query.empleado?{empleado_id:id(req.query.empleado)}:{})};
 const page=id(req.query.page||1);if(page>10000)throw fail(400,'Página inválida');
 const [rows,total]=await prisma.$transaction([prisma.nomina_novedad.findMany({where,orderBy:{novedad_id:'desc'},skip:(page-1)*25,take:25}),prisma.nomina_novedad.count({where})]);
 res.json({rows,total,page});
}
export async function create(req,res){
 const b=req.body||{},periodo_id=id(b.periodo_id),empleado_id=id(b.empleado_id),{codigo}=b;
 const raw=String(b.monto);
 if(!codes.includes(codigo)||!/^\d{1,8}(\.\d{1,2})?$/.test(raw)||Number(raw)<=0)throw fail(400,'Concepto o importe inválido');
 const referencia=text(b.referencia,80),motivo=text(b.motivo,200);
 const result=await writeNovelty(async tx=>{
  await checkOpen(tx,periodo_id,empleado_id);
  const key={periodo_id_empleado_id_referencia:{periodo_id,empleado_id,referencia}};
  const old=await tx.nomina_novedad.findUnique({where:key});
  if(old){if(old.anulada_en||old.codigo!==codigo||!old.monto.eq(raw)||old.motivo!==motivo)throw fail(409,'Referencia previamente registrada con otros datos');return old}
  return tx.nomina_novedad.create({data:{periodo_id,empleado_id,codigo,monto:raw,referencia,motivo,usuario_id:req.user.usuario_id}});
 },{retryUnique:true});
 res.status(201).json(result);
}
export async function cancel(req,res){
 const novedad_id=id(req.params.id),motivo=text(req.body?.motivo,200);
 const result=await writeNovelty(async tx=>{
  const old=await tx.nomina_novedad.findUnique({where:{novedad_id}});
  if(!old)throw fail(404,'Novedad inexistente');
  if(old.anulada_en)return old;
  await checkOpen(tx,old.periodo_id,old.empleado_id);
  return tx.nomina_novedad.update({where:{novedad_id},data:{anulada_en:new Date(),anulada_por:req.user.usuario_id,motivo_anulacion:motivo}});
 });
 res.json(result);
}

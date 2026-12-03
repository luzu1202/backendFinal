import {randomUUID} from 'node:crypto';
import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';

const D=Prisma.Decimal;
const txOptions={isolationLevel:'Serializable',timeout:30000};
const types=['ACTIVO','PASIVO','PATRIMONIO','INGRESO','COSTO','GASTO'];
const detail={asiento_detalle:{include:{cuenta_contable:true},orderBy:{asiento_detalle_id:'asc'}}};
const date=value=>{
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))throw fail(400,'Fecha inválida');
 const result=new Date(value);
 if(!Number.isFinite(+result)||result.toISOString().slice(0,10)!==value)throw fail(400,'Fecha inválida');
 return result;
};
const text=(value,min,max)=>{
 const result=typeof value==='string'?value.trim():'';
 if(result.length<min||result.length>max)throw fail(400,'Texto requerido o longitud inválida');
 return result;
};
function id(value,big=false){
 if(!/^[1-9]\d{0,18}$/.test(String(value)))throw fail(400,'Identificador inválido');
 const n=BigInt(value);
 if(n>(big?9223372036854775807n:2147483647n))throw fail(400,'Identificador inválido');
 return big?n:Number(n);
}
export function access(req,_res,next){
 if(!['SUPER_ADMIN','ADMIN_CONTABILIDAD'].includes(req.user?.rol?.nombre))return next(fail(403,'Acceso restringido a Contabilidad'));
 next();
}
function audit(tx,table,key,actor,operation,changes={}){
 return tx.auditoria_cambio.create({data:{tabla:table,registro_id:String(key),accion:'UPDATE',usuario_id:actor,
  datos_nuevos:{operacion:operation,...changes}}});
}

export async function accounts(_req,res){
 res.json(await prisma.cuenta_contable.findMany({orderBy:{codigo:'asc'}}));
}

export async function saveAccount(req,res){
 const body=req.body||{},key=req.params.id?id(req.params.id):null;
 const data={codigo:text(body.codigo,1,20),nombre:text(body.nombre,2,100),tipo:body.tipo,
  naturaleza:body.naturaleza,padre_id:body.padre_id?id(body.padre_id):null,acepta_movimiento:body.acepta_movimiento};
 if(!/^[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*$/.test(data.codigo)||!types.includes(data.tipo)||
  !['DEUDORA','ACREEDORA'].includes(data.naturaleza)||typeof data.acepta_movimiento!=='boolean'||
  data.acepta_movimiento&&!data.padre_id)throw fail(400,'Verifique código, clasificación y cuenta principal');
 const result=await prisma.$transaction(async tx=>{
  const old=key?await tx.cuenta_contable.findUniqueOrThrow({where:{cuenta_id:key}}):null;
  const used=key&&await tx.asiento_detalle.count({where:{cuenta_id:key}});
  // Las integraciones de compras, inventario, ventas y nómina resuelven estos códigos.
  const automatic=old&&/^(1\.1\.0[1-9]|2\.1\.0[1-8]|4\.1\.01|5\.1\.0[1-3]|6\.1\.0[14])$/.test(old.codigo);
  if(key&&!data.acepta_movimiento&&await tx.cuenta_bancaria.count({where:{cuenta_id:key,activa:true}}))
   throw fail(409,'Desactive primero la cuenta bancaria vinculada');
  if(automatic&&(!data.acepta_movimiento||old.codigo!==data.codigo))
   throw fail(409,'La cuenta está vinculada a contabilizaciones automáticas');
  if((used||automatic)&&['codigo','tipo','naturaleza','padre_id'].some(field=>old[field]!==data[field]))
   throw fail(409,'La cuenta tiene movimientos históricos');
  const children=key?await tx.cuenta_contable.findMany({where:{padre_id:key}}):[];
  if(children.some(child=>child.tipo!==data.tipo||child.naturaleza!==data.naturaleza)||children.length&&data.acepta_movimiento)
   throw fail(409,'La clasificación contradice sus cuentas auxiliares');
  for(let current=data.padre_id;current;){
   if(current===key)throw fail(409,'La jerarquía contiene un ciclo');
   const parent=await tx.cuenta_contable.findUnique({where:{cuenta_id:current}});
   if(!parent||parent.acepta_movimiento||parent.tipo!==data.tipo||parent.naturaleza!==data.naturaleza)
    throw fail(409,'La cuenta principal debe ser compatible y no admitir movimientos');
   current=parent.padre_id;
  }
  const row=key?await tx.cuenta_contable.update({where:{cuenta_id:key},data}):await tx.cuenta_contable.create({data});
  await audit(tx,'contabilidad_cuenta',row.cuenta_id,req.user.usuario_id,key?'EDICION':'CREACION',{antes:old,despues:row});
  return row;
 },txOptions);
 res.status(key?200:201).json(result);
}

async function validatedLines(tx,input){
 if(!Array.isArray(input)||input.length<2||input.length>100)throw fail(400,'Indique entre dos y cien líneas');
 const lines=input.map(row=>{
  const amount=value=>{
   if(!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(value)))throw fail(400,'Importe inválido');
   return new D(value);
  };
  const debe=amount(row.debe??0),haber=amount(row.haber??0);
  if(debe.gt(0)===haber.gt(0))throw fail(400,'Cada línea debe tener un importe solo en debe o haber');
  return {cuenta_id:id(row.cuenta_id),debe,haber};
 });
 const keys=[...new Set(lines.map(x=>x.cuenta_id))];
 const count=await tx.cuenta_contable.count({where:{cuenta_id:{in:keys},acepta_movimiento:true}});
 if(count!==keys.length)throw fail(409,'Una cuenta no admite movimientos');
 const sum=field=>lines.reduce((total,x)=>total.plus(x[field]),new D(0));
 if(keys.length<2||!sum('debe').eq(sum('haber')))throw fail(409,'La partida doble está descuadrada');
 return lines;
}
function journalHistory(tx,key){
 return tx.auditoria_cambio.findMany({where:{tabla:'contabilidad_asiento',registro_id:String(key)},orderBy:{auditoria_id:'asc'}});
}
function prior(history,event){return history.find(x=>x.datos_nuevos?.operacion===event)?.datos_nuevos}
function locked(tx,key){
 return tx.$queryRaw`SELECT asiento_id FROM asiento_contable WHERE asiento_id=${key} FOR UPDATE`;
}
const number=()=> 'MAN-'+randomUUID().replaceAll('-','').slice(0,21);
export async function saveJournal(req,res){
 const body=req.body||{},key=req.params.id?id(req.params.id,true):null;
 const data={fecha:date(body.fecha),glosa:text(body.glosa,3,250)};
 const row=await prisma.$transaction(async tx=>{
  if(key){
   await locked(tx,key);
   const old=await tx.asiento_contable.findUniqueOrThrow({where:{asiento_id:key}});
   if(old.tipo_origen!=='MANUAL'||old.origen_id!==null||old.estado!=='BORRADOR'||
    prior(await journalHistory(tx,key),'APROBACION'))throw fail(409,'Solo se editan borradores manuales sin aprobar');
  }
  const lines=await validatedLines(tx,body.lineas);
  if(key){
   await tx.asiento_detalle.deleteMany({where:{asiento_id:key}});
   await tx.asiento_detalle.createMany({data:lines.map(x=>({...x,asiento_id:key}))});
  }
  const row=key?await tx.asiento_contable.update({where:{asiento_id:key},data,include:detail}):
   await tx.asiento_contable.create({data:{...data,numero:number(),tipo_origen:'MANUAL',
    usuario_id:req.user.usuario_id,asiento_detalle:{create:lines}},include:detail});
  await audit(tx,'contabilidad_asiento',row.asiento_id,req.user.usuario_id,key?'EDICION':'CREACION',{
   fecha:row.fecha.toISOString().slice(0,10),glosa:row.glosa,
   lineas:lines.map(l=>({cuenta_id:l.cuenta_id,debe:String(l.debe),haber:String(l.haber)}))
  });
  return row;
 },txOptions);
 res.status(key?200:201).json(row);
}
export async function journalAction(req,res){
 const key=id(req.params.id,true),action=req.params.action,actor=req.user.usuario_id;
 if(!['aprobar','mayorizar','anular'].includes(action))throw fail(404,'Operación inválida');
 const result=await prisma.$transaction(async tx=>{
  await locked(tx,key);
  const row=await tx.asiento_contable.findUniqueOrThrow({where:{asiento_id:key},include:detail});
  const history=await journalHistory(tx,key);
  const approval=prior(history,'APROBACION'),cancel=prior(history,'ANULACION');
  if(action==='anular'&&cancel)return cancel;
  if(row.tipo_origen!=='MANUAL'||row.origen_id!==null)
   throw fail(409,'Los asientos automáticos se revierten desde su documento de origen');
  if(action==='anular'){
   const motivo=text(req.body?.motivo,5,250);
   let reversal=null;
   if(row.estado==='BORRADOR'){
    await tx.asiento_contable.update({where:{asiento_id:key},data:{estado:'ANULADO'}});
   }else if(row.estado==='MAYORIZADO'){
    const fecha=date(req.body?.fecha);
    if(fecha<row.fecha)throw fail(409,'La reversión no puede preceder al asiento original');
    const lines=await validatedLines(tx,row.asiento_detalle.map(x=>({cuenta_id:x.cuenta_id,debe:String(x.haber),haber:String(x.debe)})));
    reversal=await tx.asiento_contable.create({data:{numero:number(),glosa:'Reversión de '+row.numero,
     fecha,tipo_origen:'MANUAL',origen_id:key,usuario_id:actor,asiento_detalle:{create:lines}}});
    await tx.asiento_contable.update({where:{asiento_id:reversal.asiento_id},data:{estado:'MAYORIZADO'}});
   }else throw fail(409,'El asiento no se puede anular');
   const data={motivo,reverso_id:reversal?String(reversal.asiento_id):null};
   await audit(tx,'contabilidad_asiento',key,actor,'ANULACION',data);
   return data;
  }
  if(action==='mayorizar'&&row.estado==='MAYORIZADO'||action==='aprobar'&&approval&&!cancel)return row;
  if(row.estado!=='BORRADOR')throw fail(409,'El asiento debe estar en borrador');
  await validatedLines(tx,row.asiento_detalle.map(x=>({cuenta_id:x.cuenta_id,debe:String(x.debe),haber:String(x.haber)})));
  if(action==='mayorizar'&&!approval)throw fail(409,'Apruebe el asiento antes de mayorizar');
  if(action==='mayorizar')await tx.asiento_contable.update({where:{asiento_id:key},data:{estado:'MAYORIZADO'}});
  await audit(tx,'contabilidad_asiento',key,actor,action==='aprobar'?'APROBACION':'MAYORIZACION');
  return {asiento_id:key,estado:action==='aprobar'?'APROBADO':'MAYORIZADO'};
 },txOptions);
 res.json(result);
}

const originModels={
 RECEPCION:['recepcion_detalle','recepcion_detalle_id',['recepcion_id']],
 REDONDEO_REC:['recepcion_detalle','recepcion_detalle_id',['recepcion_id']],
 DEVOLUCION:['devolucion_proveedor','devolucion_id',[]],
 OBLIGACION:['cuenta_por_pagar','cxp_id',['numero_factura','recepcion_id','proveedor_id']],
 PAGO_PROVEEDOR:['pago_proveedor','pago_proveedor_id',['cxp_id']],
 NOTA_CREDITO:['nota_credito_proveedor','nota_id',['cxp_id','numero']],
 APLICAR_CREDITO:['aplicacion_credito_proveedor','aplicacion_id',[]],
 MERMA:['merma','merma_id',[]],CONSUMO:['kardex_movimiento','kardex_id',[]],
 PRODUCCION:['movimiento_producto','movimiento_producto_id',[]],
 MERMA_TERMINADA:['movimiento_producto','movimiento_producto_id',[]],
 COSTO_TERMINADO:['movimiento_producto','movimiento_producto_id',[]],
 AJUSTE_STOCK:['ajuste_inventario','ajuste_id',[]],
 VENTA:['comprobante','comprobante_id',['secuencial','pedido_id','tipo']],COSTO_VENTA:['pedido','pedido_id',['numero_pedido']],
 COBRO_VENTA:['pago','pago_id',['pedido_id']],REVERSO_COBRO:['reembolso_venta','reembolso_id',[]],
 CREDITO_VENTA:['comprobante','comprobante_id',['secuencial','pedido_id','tipo']],
 MERMA_CANCELADA:['devolucion_venta','devolucion_venta_id',['pedido_id']],
 MOV_CAJA:['movimiento_caja','movimiento_caja_id',['turno_caja_id']],
 GASTO:['gasto_operativo','gasto_id',['numero_documento']],GASTO_REV:['gasto_operativo','gasto_id',['numero_documento']],
 BANCO:['movimiento_bancario','movimiento_id',['referencia','cuenta_bancaria_id']],
 BANCO_REV:['movimiento_bancario','movimiento_id',['referencia','cuenta_bancaria_id']],
 MANUAL:['asiento_contable','asiento_id',['numero','fecha']],
 ...Object.fromEntries(['NOMINA','NOMINA_PAGO','NOMINA_IESS','NOMINA_PROV','NOMINA_REV'].map(key=>
 [key,['rol_pago','rol_pago_id',['periodo_id','estado']]]))
};
export async function journalDetail(req,res){
 const key=id(req.params.id,true);
 const row=await prisma.asiento_contable.findUniqueOrThrow({where:{asiento_id:key},include:detail});
 const history=await journalHistory(prisma,key);
 const mapping=originModels[row.tipo_origen];
 let source=null;
 if(mapping&&row.origen_id!==null){
  const [model,field,fields]=mapping;
  const allowed=Object.keys(Prisma[model[0].toUpperCase()+model.slice(1)+'ScalarFieldEnum']||{});
  if(allowed.includes(field)){
   const data=await prisma[model].findUnique({where:{[field]:row.origen_id},
    select:Object.fromEntries([field,...fields.filter(f=>allowed.includes(f))].map(f=>[f,true]))});
   source={documento:model,datos:data};
  }
 }
 res.json({...row,historial:history,documento:source,aprobado:!!prior(history,'APROBACION'),
  anulacion:prior(history,'ANULACION')??null});
}
const S=Prisma.sql;
const empty=Prisma.empty;
export async function books(req,res){
 const {desde,hasta,origen,estado,cuenta,exportar}=req.query;
 const from=date(desde),to=date(hasta);
 if(from>to)throw fail(400,'El rango de fechas es inválido');
 const book=req.params.book;
 if(!['diario','mayor','balance'].includes(book))throw fail(404,'Libro inexistente');
 const page=req.query.pagina?id(req.query.pagina):1;
 if(page>100000)throw fail(400,'Página inválida');
 const all=exportar==='1',limit=all?5001:50,offset=all?0:(page-1)*limit;
 const account=cuenta?id(cuenta):null;
 if(book==='mayor'&&!account)throw fail(400,'Seleccione una cuenta');
 let rows,totals=null;
 await prisma.$transaction(async tx=>{
  if(book==='diario'){
   if(estado&&!['BORRADOR','MAYORIZADO','ANULADO','TODOS'].includes(estado))throw fail(400,'Estado inválido');
   const state=estado==='TODOS'?empty:S`AND a.estado=${estado||'MAYORIZADO'}`;
   const source=origen?S`AND a.tipo_origen=${text(origen,1,16)}`:empty;
   const byAccount=account?S`AND EXISTS(SELECT 1 FROM asiento_detalle WHERE asiento_id=a.asiento_id AND cuenta_id=${account})`:empty;
   const base=S`FROM asiento_contable a LEFT JOIN asiento_detalle d USING(asiento_id)
    WHERE a.fecha BETWEEN ${from}::date AND ${to}::date ${state} ${source} ${byAccount}`;
   [totals]=await tx.$queryRaw(S`SELECT count(DISTINCT a.asiento_id)::int AS registros,
    coalesce(sum(d.debe),0) AS debe,coalesce(sum(d.haber),0) AS haber ${base}`);
   rows=await tx.$queryRaw(S`SELECT a.asiento_id,a.numero,a.fecha,a.glosa,a.tipo_origen,a.origen_id,a.estado,
    coalesce(sum(d.debe),0) AS debe,coalesce(sum(d.haber),0) AS haber ${base} GROUP BY a.asiento_id
    ORDER BY a.fecha DESC,a.asiento_id DESC LIMIT ${limit} OFFSET ${offset}`);
  }else if(book==='mayor'){
   const scope=S`FROM asiento_detalle d JOIN asiento_contable a USING(asiento_id)
    WHERE a.estado='MAYORIZADO' AND d.cuenta_id=${account} AND a.fecha<=${to}::date`;
   [totals]=await tx.$queryRaw(S`SELECT count(*) FILTER(WHERE a.fecha>=${from}::date)::int AS registros,
    coalesce(sum(d.debe-d.haber) FILTER(WHERE a.fecha<${from}::date),0) AS inicial,
    coalesce(sum(d.debe) FILTER(WHERE a.fecha>=${from}::date),0) AS debe,
    coalesce(sum(d.haber) FILTER(WHERE a.fecha>=${from}::date),0) AS haber,
    coalesce(sum(d.debe-d.haber),0) AS final ${scope}`);
   rows=await tx.$queryRaw(S`SELECT * FROM (
    SELECT a.asiento_id,a.fecha,a.numero,a.glosa,a.tipo_origen,d.asiento_detalle_id,d.debe,d.haber,
    sum(d.debe-d.haber) OVER(ORDER BY a.fecha,a.asiento_id,d.asiento_detalle_id) AS saldo ${scope}
    ) l WHERE fecha>=${from}::date ORDER BY fecha,asiento_id,asiento_detalle_id LIMIT ${limit} OFFSET ${offset}`);
  }else{
   rows=await tx.$queryRaw(S`WITH movement AS (
    SELECT d.cuenta_id,coalesce(sum(d.debe-d.haber) FILTER(WHERE a.fecha<${from}::date),0) AS inicial,
     coalesce(sum(d.debe) FILTER(WHERE a.fecha>=${from}::date),0) AS debe,
     coalesce(sum(d.haber) FILTER(WHERE a.fecha>=${from}::date),0) AS haber,
     sum(d.debe-d.haber) AS final
    FROM asiento_detalle d JOIN asiento_contable a USING(asiento_id)
    WHERE a.estado='MAYORIZADO' AND a.fecha<=${to}::date GROUP BY d.cuenta_id
   ) SELECT c.codigo,c.nombre,c.naturaleza,coalesce(m.inicial,0) AS inicial,
     coalesce(m.debe,0) AS debe,coalesce(m.haber,0) AS haber,coalesce(m.final,0) AS final
    FROM cuenta_contable c LEFT JOIN movement m USING(cuenta_id)
    WHERE c.acepta_movimiento OR m.cuenta_id IS NOT NULL ORDER BY c.codigo`);
   totals={registros:rows.length};
   for(const field of ['inicial','debe','haber','final'])
    totals[field]=rows.reduce((sum,row)=>sum.plus(row[field]),new D(0));
   rows=rows.slice(offset,offset+limit);
  }
 },{isolationLevel:'RepeatableRead'});
 if(all&&rows.length>5000)throw fail(400,'Reduzca el rango para exportar hasta 5000 registros');
 res.json({rows,totals,page});
}

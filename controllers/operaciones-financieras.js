import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';

const D=Prisma.Decimal;
const options={isolationLevel:'Serializable',timeout:30000};
const text=(value,min,max)=>{
 const s=typeof value==='string'?value.trim():'';
 if(s.length<min||s.length>max)throw fail(400,'Verifique los campos obligatorios y su longitud');
 return s;
};
function id(value,big=false){
 if(!/^[1-9]\d{0,18}$/.test(String(value)))throw fail(400,'Identificador inválido');
 const n=BigInt(value);
 if(n>(big?9223372036854775807n:2147483647n))throw fail(400,'Identificador inválido');
 return big?n:Number(n);
}
function date(value){
 const s=text(value,10,10),d=new Date(s);
 if(!/^\d{4}-\d{2}-\d{2}$/.test(s)||!Number.isFinite(+d)||d.toISOString().slice(0,10)!==s)throw fail(400,'Fecha inválida');
 return d;
}
function amount(value){
 if(!/^\d{1,8}(?:\.\d{1,2})?$/.test(String(value)))throw fail(400,'Importe inválido');
 return new D(value);
}
function log(tx,table,key,actor,event,data={}){
 return tx.auditoria_cambio.create({data:{tabla:table,registro_id:String(key),usuario_id:actor,
  accion:'UPDATE',datos_nuevos:{operacion:event,...data}}});
}
const latest=(tx,table,key)=>tx.auditoria_cambio.findMany({where:{tabla:table,registro_id:String(key)},orderBy:{auditoria_id:'asc'}});
const line=(codigo,debe,haber)=>({codigo,debe:String(debe),haber:String(haber)});
async function post(tx,origin,key,description,actor,fecha,lines){
 await tx.$queryRaw`SELECT fn_erp_asiento(${origin},${key},${description},${actor}::integer,${fecha}::date,${JSON.stringify(lines)}::jsonb)::text`;
 return tx.asiento_contable.findFirstOrThrow({where:{tipo_origen:origin,origen_id:key}});
}
const dateCheck=(tx,fecha)=>tx.$queryRaw`SELECT fn_erp_verificar_mes_contable(${fecha}::date)::text`;

export async function periods(_req,res){
 res.json(await prisma.$queryRaw`SELECT mes,cerrado,actualizado_en,usuario_id FROM periodo_contable ORDER BY mes DESC`);
}
export async function setPeriod(req,res){
 const mes=date(req.body?.mes),actor=req.user.usuario_id;
 const reason=text(req.body?.motivo,5,250),closed=req.body?.cerrado;
 if(mes.getUTCDate()!==1||typeof closed!=='boolean')throw fail(400,'Indique el primer día del mes y su estado');
 const result=await prisma.$transaction(async tx=>{
  await tx.$queryRaw`SELECT fn_erp_bloquear_mes_contable(${mes}::date)::text`;
  if(closed){
   const end=new Date(Date.UTC(mes.getUTCFullYear(),mes.getUTCMonth()+1,1));
   const drafts=await tx.asiento_contable.count({where:{fecha:{gte:mes,lt:end},estado:'BORRADOR'}});
   if(drafts)throw fail(409,'Resuelva los asientos en borrador antes de cerrar');
  }
  const [row]=await tx.$queryRaw`INSERT INTO periodo_contable(mes,cerrado,usuario_id)
   VALUES(${mes}::date,${closed},${actor}::integer)
   ON CONFLICT(mes) DO UPDATE SET cerrado=excluded.cerrado,usuario_id=excluded.usuario_id,actualizado_en=now()
   RETURNING *`;
  await log(tx,'contabilidad_periodo',mes.toISOString().slice(0,10),actor,closed?'CIERRE':'APERTURA',{motivo:reason});
  return row;
 },options);
 res.json(result);
}

export async function financeOptions(_req,res){
 const [banks,categories,methods,taxes]=await Promise.all([
  prisma.cuenta_bancaria.findMany({orderBy:{cuenta_bancaria_id:'asc'}}),
  prisma.categoria_gasto.findMany({orderBy:{nombre:'asc'}}),
  prisma.metodo_pago.findMany({select:{metodo_id:true,codigo:true,nombre:true,activo:true}}),
  prisma.impuesto.findMany({orderBy:{codigo:'asc'}})
 ]);
 res.json({banks,categories,methods,taxes});
}
const banks=tx=>tx.cuenta_bancaria;
async function bank(tx,key){
 const row=await banks(tx).findUnique({where:{cuenta_bancaria_id:key},include:{cuenta_contable:true}});
 if(!row||!row.activa||!row.cuenta_contable.acepta_movimiento)throw fail(409,'Cuenta bancaria no disponible');
 return row;
}
export async function saveBank(req,res){
 const body=req.body||{},key=req.params.id?id(req.params.id):null;
 const data={cuenta_id:id(body.cuenta_id),banco:text(body.banco,2,60),numero:text(body.numero,3,30),
  titular:text(body.titular,2,100),tipo:body.tipo,activa:body.activa};
 if(!['AHORROS','CORRIENTE'].includes(data.tipo)||typeof data.activa!=='boolean')throw fail(400,'Tipo o estado inválido');
 const row=await prisma.$transaction(async tx=>{
  const account=await tx.cuenta_contable.findUniqueOrThrow({where:{cuenta_id:data.cuenta_id}});
  if(account.tipo!=='ACTIVO'||account.naturaleza!=='DEUDORA'||!account.acepta_movimiento||
     account.codigo==='1.1.01'||account.codigo==='1.1.09')throw fail(409,'Seleccione una auxiliar bancaria de activo');
  const existing=key?await banks(tx).findUniqueOrThrow({where:{cuenta_bancaria_id:key}}):null;
  if((!existing||existing.cuenta_id!==data.cuenta_id)&&account.codigo!=='1.1.02'&&
     (/^1\.1\.0[1-9]$/.test(account.codigo)||await tx.asiento_detalle.count({where:{cuenta_id:account.cuenta_id}})))
   throw fail(409,'Seleccione una auxiliar bancaria nueva o la cuenta Bancos existente');
  if(existing&&existing.cuenta_id!==data.cuenta_id&&await tx.movimiento_bancario.count({where:{cuenta_bancaria_id:key}}))
   throw fail(409,'La cuenta bancaria tiene movimientos históricos');
  if(await banks(tx).count({where:{cuenta_id:data.cuenta_id,...(key?{cuenta_bancaria_id:{not:key}}:{})}}))
   throw fail(409,'La auxiliar ya está vinculada a otra cuenta bancaria');
  const row=existing?await banks(tx).update({where:{cuenta_bancaria_id:key},data}):await banks(tx).create({data});
  await log(tx,'contabilidad_banco',row.cuenta_bancaria_id,req.user.usuario_id,existing?'EDICION':'CREACION');
  return row;
 },options);
 res.json(row);
}
export async function saveCategory(req,res){
 const body=req.body||{},key=req.params.id?id(req.params.id):null;
 const data={nombre:text(body.nombre,2,60),cuenta_id:id(body.cuenta_id)};
 const row=await prisma.$transaction(async tx=>{
  const account=await tx.cuenta_contable.findUniqueOrThrow({where:{cuenta_id:data.cuenta_id}});
  if(account.tipo!=='GASTO'||!account.acepta_movimiento)throw fail(409,'Seleccione una auxiliar de gastos');
  const row=key?await tx.categoria_gasto.update({where:{categoria_gasto_id:key},data}):await tx.categoria_gasto.create({data});
  await log(tx,'contabilidad_categoria',row.categoria_gasto_id,req.user.usuario_id,key?'EDICION':'CREACION');
  return row;
 },options);
 res.json(row);
}
const modes=['EXTRACTO','DEPOSITO','RETIRO','TRANSFERENCIA'];
export async function saveMovement(req,res){
 const b=req.body||{},mode=b.operacion,key=id(b.cuenta_bancaria_id),actor=req.user.usuario_id;
 const fecha=date(b.fecha),monto=amount(b.monto),referencia=text(b.referencia,3,56),descripcion=text(b.descripcion,3,200);
 const tipo=mode==='EXTRACTO'?b.tipo:mode==='DEPOSITO'?'CREDITO':'DEBITO';
 if(!modes.includes(mode)||!['DEBITO','CREDITO'].includes(tipo)||!monto.gt(0))throw fail(400,'Movimiento inválido');
 const result=await prisma.$transaction(async tx=>{
  await dateCheck(tx,fecha);
  const source=await bank(tx,key);
  if(await tx.movimiento_bancario.count({where:{cuenta_bancaria_id:key,referencia}}))throw fail(409,'Referencia bancaria duplicada');
  const destination=mode==='TRANSFERENCIA'?await bank(tx,id(b.destino_id)):null;
  if(destination&&(destination.cuenta_bancaria_id===key||destination.cuenta_id===source.cuenta_id))throw fail(409,'Seleccione un destino diferente');
  const create=(cuenta_bancaria_id,tipo,referencia)=>tx.movimiento_bancario.create({data:{cuenta_bancaria_id,tipo,referencia,fecha,monto,descripcion}});
  const row=await create(key,tipo,referencia);
  let seat=null,pair=null;
  if(mode!=='EXTRACTO'){
   const origin=source.cuenta_contable.codigo,counter=destination?.cuenta_contable.codigo||'1.1.01';
   if(destination){
    if(await tx.movimiento_bancario.count({where:{cuenta_bancaria_id:destination.cuenta_bancaria_id,referencia:referencia+'-D'}}))
     throw fail(409,'Referencia bancaria duplicada en el destino');
    pair=await create(destination.cuenta_bancaria_id,'CREDITO',referencia+'-D');
   }
   const lines=tipo==='CREDITO'?[line(origin,monto,0),line(counter,0,monto)]:[line(counter,monto,0),line(origin,0,monto)];
   seat=await post(tx,'BANCO',row.movimiento_id,descripcion,actor,fecha,lines);
  }
  await log(tx,'contabilidad_movimiento',row.movimiento_id,actor,mode,{asiento_id:seat?String(seat.asiento_id):null,
   par:pair?String(pair.movimiento_id):null});
  if(pair)await log(tx,'contabilidad_movimiento',pair.movimiento_id,actor,'DESTINO',{origen:String(row.movimiento_id)});
  return row;
 },options);
 res.status(201).json(result);
}
export async function saveExpense(req,res){
 const b=req.body||{},actor=req.user.usuario_id,fecha=date(b.fecha),monto=amount(b.monto),iva=amount(b.iva??0);
 const categoria_gasto_id=id(b.categoria_gasto_id),metodo_id=id(b.metodo_id),numero_documento=text(b.numero_documento,3,30),
  descripcion=text(b.descripcion,3,200);
 if(!monto.gt(0))throw fail(400,'El gasto debe ser positivo');
 const result=await prisma.$transaction(async tx=>{
  await dateCheck(tx,fecha);
  const category=await tx.categoria_gasto.findUniqueOrThrow({where:{categoria_gasto_id},include:{cuenta_contable:true}});
  if(!category.cuenta_contable.acepta_movimiento)throw fail(409,'La cuenta de gasto no admite movimientos');
  const method=await tx.metodo_pago.findUniqueOrThrow({where:{metodo_id}});
  if(!method.activo)throw fail(409,'Método de pago inactivo');
  const counter=method.tipo==='EFECTIVO'?'1.1.01':(await bank(tx,id(b.cuenta_bancaria_id))).cuenta_contable.codigo;
  if(await tx.gasto_operativo.count({where:{numero_documento,categoria_gasto_id}}))throw fail(409,'Documento de gasto duplicado');
  const total=monto.plus(iva);
  const row=await tx.gasto_operativo.create({data:{fecha,monto,iva,total,descripcion,numero_documento,
   categoria_gasto_id,metodo_id,usuario_id:actor}});
  // El impuesto documentado se incluye como costo del gasto; el crédito fiscal requiere otro flujo.
  const seat=await post(tx,'GASTO',row.gasto_id,descripcion,actor,fecha,
   [line(category.cuenta_contable.codigo,total,0),line(counter,0,total)]);
  await log(tx,'contabilidad_gasto',row.gasto_id,actor,'REGISTRO',{cuenta_pago:counter,asiento_id:String(seat.asiento_id)});
  return tx.gasto_operativo.update({where:{gasto_id:row.gasto_id},data:{asiento_id:seat.asiento_id}});
 },options);
 res.status(201).json(result);
}

export async function operations(req,res){
 const {kind}=req.params;
 const from=date(req.query.desde),to=date(req.query.hasta);
 if(from>to)throw fail(400,'Rango de fechas inválido');
 const rows=await prisma.$transaction(async tx=>{
  if(kind==='movimientos'){
   return tx.$queryRaw`SELECT m.movimiento_id,m.cuenta_bancaria_id,b.banco,m.fecha,m.tipo,m.monto,m.referencia,m.conciliado,
    c.conciliacion_id,a.evento,r.evento AS revision,r.diferencia
    FROM movimiento_bancario m JOIN cuenta_bancaria b USING(cuenta_bancaria_id) LEFT JOIN conciliacion c USING(movimiento_id)
    LEFT JOIN LATERAL (SELECT datos_nuevos->>'operacion' AS evento FROM auditoria_cambio WHERE tabla='contabilidad_movimiento'
     AND registro_id=m.movimiento_id::text ORDER BY auditoria_id LIMIT 1) a ON true
    LEFT JOIN LATERAL (SELECT datos_nuevos->>'operacion' AS evento,datos_nuevos->>'diferencia' AS diferencia FROM auditoria_cambio WHERE tabla='contabilidad_movimiento'
     AND registro_id=m.movimiento_id::text ORDER BY auditoria_id DESC LIMIT 1) r ON true
    WHERE m.fecha BETWEEN ${from}::date AND ${to}::date ORDER BY m.fecha DESC,m.movimiento_id DESC LIMIT 5001`;
  }
  if(kind==='gastos')return tx.$queryRaw`SELECT g.gasto_id,c.nombre AS categoria,g.fecha,g.descripcion,g.numero_documento,g.monto,g.iva,g.total,g.asiento_id,
    r.asiento_id AS reverso_id FROM gasto_operativo g JOIN categoria_gasto c USING(categoria_gasto_id)
    LEFT JOIN asiento_contable r ON r.tipo_origen='GASTO_REV' AND r.origen_id=g.gasto_id
    WHERE g.fecha BETWEEN ${from}::date AND ${to}::date ORDER BY g.fecha DESC,g.gasto_id DESC LIMIT 5001`;
  if(kind==='pagar')return tx.$queryRaw`SELECT c.cxp_id,p.razon_social,c.numero_factura,c.fecha_emision,c.fecha_vencimiento,c.estado,c.monto_total,c.saldo,
    c.saldo>0 AND c.fecha_vencimiento<(now() AT TIME ZONE 'America/Guayaquil')::date AS vencido
    FROM cuenta_por_pagar c JOIN proveedor p USING(proveedor_id)
    WHERE c.fecha_emision BETWEEN ${from}::date AND ${to}::date ORDER BY c.fecha_vencimiento,c.cxp_id LIMIT 5001`;
  if(kind==='cobrar')return tx.$queryRaw`WITH cartera AS (
    SELECT coalesce(doc.pedido_id,p.pedido_id,refund.pedido_id) AS pedido_id,sum(d.debe-d.haber) AS saldo
    FROM asiento_detalle d JOIN cuenta_contable cc USING(cuenta_id) JOIN asiento_contable a USING(asiento_id)
    LEFT JOIN comprobante doc ON a.tipo_origen IN ('VENTA','CREDITO_VENTA') AND doc.comprobante_id=a.origen_id
    LEFT JOIN pago p ON a.tipo_origen='COBRO_VENTA' AND p.pago_id=a.origen_id
    LEFT JOIN reembolso_venta re ON a.tipo_origen='REVERSO_COBRO' AND re.reembolso_id=a.origen_id
    LEFT JOIN pago refund ON refund.pago_id=re.pago_id
    WHERE cc.codigo='1.1.08' AND a.estado='MAYORIZADO'
    GROUP BY 1
   )
   SELECT doc.pedido_id,doc.secuencial,doc.comprador_nombre,doc.fecha_emision::date AS fecha_emision,
    v.vencimiento AS fecha_vencimiento,doc.total,coalesce(c.saldo,0) AS saldo,
    coalesce(c.saldo>0 AND v.vencimiento<(now() AT TIME ZONE 'America/Guayaquil')::date,false) AS vencido
   FROM comprobante doc LEFT JOIN cartera c USING(pedido_id)
   LEFT JOIN LATERAL (SELECT (datos_nuevos->>'vencimiento')::date AS vencimiento
    FROM auditoria_cambio WHERE tabla='contabilidad_cartera' AND registro_id=doc.pedido_id::text
    ORDER BY auditoria_id DESC LIMIT 1) v ON true
   WHERE doc.tipo='FACTURA' AND doc.interno AND doc.fecha_emision::date BETWEEN ${from}::date AND ${to}::date
   ORDER BY doc.fecha_emision DESC,doc.comprobante_id DESC LIMIT 5001`;
  throw fail(404,'Operación inexistente');
 },{isolationLevel:'RepeatableRead'});
 if(rows.length>5000)throw fail(400,'Reduzca el rango a un máximo de 5000 registros');
 const field={gastos:'total',pagar:'saldo',cobrar:'saldo'}[kind];
 let totals={registros:rows.length};
 if(field)totals={...totals,[field]:rows.reduce((sum,x)=>sum.plus(x[field]),new D(0))};
 if(kind==='movimientos')for(const type of ['CREDITO','DEBITO'])
  totals[type]=rows.filter(x=>x.tipo===type).reduce((sum,x)=>sum.plus(x.monto),new D(0));
 res.json({rows,totals});
}

const reconSources={
 gasto:['gasto_operativo','gasto_id','GASTO','DEBITO'],
 cliente:['pago','pago_id','COBRO_VENTA','CREDITO'],
 proveedor:['pago_proveedor','pago_proveedor_id','PAGO_PROVEEDOR','DEBITO']
};
export async function reconcile(req,res){
 const key=id(req.params.id,true),b=req.body||{},actor=req.user.usuario_id;
 if(!Object.hasOwn(reconSources,b.tipo))throw fail(400,'Seleccione un documento válido');
 const [model,field,origin,direction]=reconSources[b.tipo],document=id(b.documento_id,true);
 const result=await prisma.$transaction(async tx=>{
  await tx.$queryRaw`SELECT movimiento_id FROM movimiento_bancario WHERE movimiento_id=${key} FOR UPDATE`;
  const row=await tx.movimiento_bancario.findUniqueOrThrow({where:{movimiento_id:key},include:{cuenta_bancaria:true}});
  await dateCheck(tx,row.fecha);
  const history=await latest(tx,'contabilidad_movimiento',key);
  if(row.conciliado||row.tipo!==direction||history[0]?.datos_nuevos.operacion!=='EXTRACTO')
   throw fail(409,'Solo se concilian movimientos de extracto pendientes y del sentido correcto');
  if(await tx.conciliacion.count({where:{[field]:document}}))throw fail(409,'Documento ya conciliado');
  await tx[model].findUniqueOrThrow({where:{[field]:document},select:{[field]:true}});
  if(origin==='GASTO'&&await tx.asiento_contable.count({where:{tipo_origen:'GASTO_REV',origen_id:document}})||
     origin==='COBRO_VENTA'&&await tx.reembolso_venta.count({where:{pago_id:document}}))
   throw fail(409,'El documento fue revertido o reembolsado');
  const seat=await tx.asiento_contable.findFirst({where:{origen_id:document,tipo_origen:origin,estado:'MAYORIZADO'},
   include:{asiento_detalle:{where:{cuenta_id:row.cuenta_bancaria.cuenta_id}}}});
  if(!seat?.asiento_detalle.length)throw fail(409,'El documento no tiene asiento en esta cuenta bancaria');
  const expected=seat.asiento_detalle.reduce((sum,x)=>sum.plus(direction==='CREDITO'?x.debe.minus(x.haber):x.haber.minus(x.debe)),new D(0));
  const difference=row.monto.minus(expected);
  await log(tx,'contabilidad_movimiento',key,actor,difference.eq(0)?'CONCILIADO':'DIFERENCIA',{
   documento:origin,documento_id:String(document),esperado:String(expected),diferencia:String(difference)});
  if(!difference.eq(0))return {conciliado:false,diferencia:difference};
  const match=await tx.conciliacion.create({data:{movimiento_id:key,[field]:document,usuario_id:actor}});
  await tx.movimiento_bancario.update({where:{movimiento_id:key},data:{conciliado:true}});
  return {conciliado:true,conciliacion_id:match.conciliacion_id,diferencia:difference};
 },options);
 res.json(result);
}

export async function reverseOperation(req,res){
 const key=id(req.params.id,true),actor=req.user.usuario_id,fecha=date(req.body?.fecha);
 const motivo=text(req.body?.motivo,5,200),banking=req.params.kind==='movimientos';
 if(!banking&&req.params.kind!=='gastos')throw fail(404,'Operación inválida');
 const origin=banking?'BANCO':'GASTO',reverse=origin+'_REV';
 const result=await prisma.$transaction(async tx=>{
  const original=await tx.asiento_contable.findFirst({where:{origen_id:key,tipo_origen:origin,estado:'MAYORIZADO'},
   include:{asiento_detalle:{include:{cuenta_contable:true}}}});
  if(!original||fecha<original.fecha)throw fail(409,'Asiento de origen inexistente o fecha de reversión inválida');
  await tx.$queryRaw`SELECT asiento_id FROM asiento_contable WHERE asiento_id=${original.asiento_id} FOR UPDATE`;
  const prior=await tx.asiento_contable.findFirst({where:{tipo_origen:reverse,origen_id:key}});
  if(prior)return prior;
  if(!banking&&await tx.conciliacion.count({where:{gasto_id:key}}))throw fail(409,'El gasto ya está conciliado');
  const row=await post(tx,reverse,key,motivo,actor,fecha,original.asiento_detalle.map(l=>line(l.cuenta_contable.codigo,l.haber,l.debe)));
  if(banking){
   const history=await latest(tx,'contabilidad_movimiento',key);
   const pair=history[0]?.datos_nuevos.par;
   const movements=await tx.movimiento_bancario.findMany({where:{movimiento_id:{in:pair?[key,BigInt(pair)]:[key]}}});
   for(const movement of movements){
    const counter=await tx.movimiento_bancario.create({data:{
     cuenta_bancaria_id:movement.cuenta_bancaria_id,fecha,tipo:movement.tipo==='CREDITO'?'DEBITO':'CREDITO',
     monto:movement.monto,descripcion:motivo,referencia:'REV-'+movement.movimiento_id
    }});
    await log(tx,'contabilidad_movimiento',movement.movimiento_id,actor,'REVERSION',{
     asiento_id:String(row.asiento_id),movimiento_inverso:String(counter.movimiento_id)});
   }
  }else await log(tx,'contabilidad_gasto',key,actor,'REVERSION',{asiento_id:String(row.asiento_id),motivo});
  return row;
 },options);
 res.json(result);
}

export async function setTax(req,res){
 const impuesto_id=id(req.params.id),b=req.body||{};
 const motivo=text(b.motivo,5,200),vigente=date(b.vigente_desde);
 const legal=text(b.fuente,8,250);
 if(typeof b.activo!=='boolean'||!/^https:\/\/(?:www\.)?(?:sri\.gob\.ec|registroficial\.gob\.ec|registrooficial\.gob\.ec)\//i.test(legal))
  throw fail(400,'Indique el estado y un enlace oficial del SRI o Registro Oficial');
 const today=new Date().toISOString().slice(0,10);
 if(vigente.toISOString().slice(0,10)>today)throw fail(400,'Registre el cambio cuando entre en vigencia');
 const row=await prisma.$transaction(async tx=>{
  const old=await tx.impuesto.findUniqueOrThrow({where:{impuesto_id}});
  if(!b.activo&&await tx.producto.count({where:{impuesto_id,activo:true}}))
   throw fail(409,'Hay productos activos con esta tarifa');
  const updated=await tx.impuesto.update({where:{impuesto_id},data:{activo:b.activo}});
  await log(tx,'contabilidad_impuesto',impuesto_id,req.user.usuario_id,'ESTADO',{
   antes:old.activo,despues:updated.activo,motivo,fuente:legal,vigente_desde:b.vigente_desde,
   tasa:String(old.porcentaje),codigo_sri:old.codigo_sri});
  return updated;
 },options);
 res.json(row);
}

export async function setReceivableDue(req,res){
 const key=id(req.params.id,true),due=date(req.body?.vencimiento),reason=text(req.body?.motivo,5,200);
 const doc=await prisma.comprobante.findFirst({where:{pedido_id:key,tipo:'FACTURA',interno:true}});
 if(!doc)throw fail(404,'Factura interna inexistente');
 if(req.body.vencimiento<doc.fecha_emision.toISOString().slice(0,10))throw fail(409,'El vencimiento precede la emisión');
 await log(prisma,'contabilidad_cartera',key,req.user.usuario_id,'VENCIMIENTO',
  {vencimiento:req.body.vencimiento,motivo:reason,comprobante_id:String(doc.comprobante_id)});
 res.json({vencimiento:req.body.vencimiento});
}

export async function classifyCash(req,res){
 const key=id(req.params.id,true),activity=req.body?.actividad,motivo=text(req.body?.motivo,5,200);
 if(!['OPERACION','INVERSION','FINANCIACION'].includes(activity))throw fail(400,'Actividad financiera inválida');
 const result=await prisma.$transaction(async tx=>{
  const seat=await tx.asiento_contable.findUniqueOrThrow({where:{asiento_id:key}});
  if(seat.estado!=='MAYORIZADO')throw fail(409,'Seleccione un asiento mayorizado');
  await dateCheck(tx,seat.fecha);
  const [row]=await tx.$queryRaw`WITH efectivo AS (
   SELECT cuenta_id FROM cuenta_contable WHERE codigo IN ('1.1.01','1.1.02')
   UNION SELECT cuenta_id FROM cuenta_bancaria
  ) SELECT coalesce(sum(debe-haber),0) AS neto FROM asiento_detalle JOIN efectivo USING(cuenta_id)
     WHERE asiento_id=${key}`;
  if(row.neto.eq(0))throw fail(409,'El asiento no cambia el efectivo');
  return log(tx,'contabilidad_efectivo',key,req.user.usuario_id,'CLASIFICACION',{actividad:activity,motivo});
 },options);
 res.json(result);
}

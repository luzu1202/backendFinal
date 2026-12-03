import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';
const D=x=>new Prisma.Decimal(x);
const id=x=>{if(!/^[1-9][0-9]{0,17}$/.test(String(x)))throw fail(400,'ID invalido');return BigInt(x);};
const amount=(x,scale)=>{if(!/^\d{1,8}(\.\d{1,3})?$/.test(String(x)))throw fail(400,'Monto o cantidad invalida');const n=D(x);if(n.lte(0)||n.decimalPlaces()>scale)throw fail(400,'Monto o cantidad invalida');return n;};
const str=(x,max)=>{if(typeof x!=='string'||!x.trim()||x.trim().length>max)throw fail(400,'Texto requerido o demasiado largo');return x.trim();};
const day=x=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(String(x)))throw fail(400,'Fecha invalida');const d=new Date(x+'T00:00:00Z');if(!Number.isFinite(+d)||d.toISOString().slice(0,10)!==x)throw fail(400,'Fecha invalida');return d;};
const txOpts={isolationLevel:'Serializable',timeout:20000};
const recInclude={orden_compra:{include:{proveedor:true}},recepcion_detalle:{include:{insumo:{select:{nombre:true}},lote_insumo:true}},devolucion_proveedor:{include:{devolucion_proveedor_detalle:true}},cuenta_por_pagar:true};
export async function options(req,res){const [recepciones,metodos]=await Promise.all([prisma.recepcion.findMany({include:recInclude,orderBy:{recepcion_id:'desc'},take:100}),prisma.metodo_pago.findMany({where:{activo:true},select:{metodo_id:true,nombre:true}})]);res.json({recepciones,metodos});}
export async function returns(req,res){res.json(await prisma.devolucion_proveedor.findMany({include:{proveedor:{select:{razon_social:true}},devolucion_proveedor_detalle:true},orderBy:{devolucion_id:'desc'},take:100}));}
export async function debts(req,res){res.json(await prisma.cuenta_por_pagar.findMany({include:{proveedor:{select:{razon_social:true}},pago_proveedor:{include:{metodo_pago:{select:{nombre:true}}}}},orderBy:{cxp_id:'desc'},take:100}));}
export async function sendReturn(req,res){
 const b=req.body||{},recepcion_id=id(b.recepcion_id),motivo=str(b.motivo,200);
 if(!Array.isArray(b.items)||!b.items.length||b.items.length>100)throw fail(400,'Detalle requerido');
 const seen=new Set(),items=b.items.map(x=>{const k=id(x.recepcion_detalle_id);if(seen.has(String(k)))throw fail(400,'Detalle repetido');seen.add(String(k));return {key:k,qty:amount(x.cantidad,3)};});
 const result=await prisma.$transaction(async tx=>{
  const rec=await tx.recepcion.findUnique({where:{recepcion_id},include:recInclude});if(!rec)throw fail(404,'Recepcion inexistente');
  if(rec.cuenta_por_pagar.some(x=>x.estado==='ANULADA'))throw fail(409,'Factura anulada: revisar cuenta antes de devolver');
  let total=D(0);const selected=[];
  for(const x of items){const d=rec.recepcion_detalle.find(v=>v.recepcion_detalle_id===x.key);if(!d)throw fail(400,'Detalle no pertenece a recepcion');
   const available=d.lote_insumo.filter(l=>!l.bloqueado).reduce((s,l)=>s.plus(D(l.cantidad_actual).minus(l.reservado)),D(0));if(x.qty.gt(available))throw fail(409,'Cantidad superior al saldo de lotes');
   const prior=rec.devolucion_proveedor.filter(v=>v.estado!=='RECHAZADA').flatMap(v=>v.devolucion_proveedor_detalle).filter(v=>v.recepcion_detalle_id===d.recepcion_detalle_id).reduce((a,v)=>a.plus(v.cantidad),D(0));const value=D(d.importe_base).times(prior.plus(x.qty)).div(d.cantidad_recibida).toDecimalPlaces(2).minus(D(d.importe_base).times(prior).div(d.cantidad_recibida).toDecimalPlaces(2));total=total.plus(value);selected.push({...x,d});
  }
  const ret=await tx.devolucion_proveedor.create({data:{recepcion_id,proveedor_id:rec.orden_compra.proveedor_id,motivo,estado:'ENVIADA',total,devolucion_proveedor_detalle:{create:selected.map(x=>({recepcion_detalle_id:x.key,cantidad:x.qty}))}}});
  for(const x of selected){let left=x.qty;for(const lot of x.d.lote_insumo){if(left.eq(0))break;if(lot.bloqueado)continue;const q=Prisma.Decimal.min(left,D(lot.cantidad_actual).minus(lot.reservado));if(q.eq(0))continue;
    const change=await tx.lote_insumo.updateMany({where:{lote_id:lot.lote_id,bloqueado:false,cantidad_actual:{gte:q.plus(lot.reservado)}},data:{cantidad_actual:{decrement:q}}});if(change.count!==1)throw fail(409,'Lote insuficiente');
    const stockKey={insumo_id:lot.insumo_id,bodega_id:lot.bodega_id};const changed=await tx.stock_insumo.updateMany({where:{...stockKey,cantidad:{gte:q}},data:{cantidad:{decrement:q}}});if(changed.count!==1)throw fail(409,'Stock insuficiente');
    const stock=await tx.stock_insumo.findUnique({where:{insumo_id_bodega_id:stockKey}});
    await tx.kardex_movimiento.create({data:{...stockKey,lote_id:lot.lote_id,tipo:'DEVOLUCION_PROVEEDOR',cantidad:q,saldo_posterior:stock.cantidad,costo_unitario:lot.costo_unitario,devolucion_id:ret.devolucion_id,usuario_id:req.user.usuario_id}});left=left.minus(q);
   }}
  return ret;
 },txOpts);res.status(201).json(result);
}
export async function creditReturn(req,res){
 const devolucion_id=id(req.params.id);
 const result=await prisma.$transaction(async tx=>{
 const ret=await tx.devolucion_proveedor.findUnique({where:{devolucion_id},include:{recepcion:{include:{cuenta_por_pagar:true,orden_compra:true}}}});
 if(!ret||ret.estado!=='ENVIADA')throw fail(409,'Solo se acredita una devolucion enviada');
 const debt=ret.recepcion.cuenta_por_pagar[0];
 if(debt){
  if(debt.estado==='ANULADA')throw fail(409,'Factura anulada');
  const numero=str(req.body?.numero,20),fecha=day(req.body?.fecha);
  if(fecha<debt.fecha_emision||fecha>new Date())throw fail(400,'Fecha de nota invalida');
  const base=D(ret.total);
  const received=await tx.recepcion_detalle.aggregate({where:{recepcion_id:ret.recepcion_id},_sum:{importe_base:true}});
  const priorReturns=await tx.devolucion_proveedor.aggregate({where:{recepcion_id:ret.recepcion_id,estado:'ACREDITADA',nota_credito_proveedor:null},_sum:{total:true}});
  const originalNet=D(received._sum.importe_base||0).minus(priorReturns._sum.total||0),originalTax=D(debt.monto_total).minus(originalNet);
  const priorNotes=await tx.nota_credito_proveedor.aggregate({where:{cxp_id:debt.cxp_id},_sum:{base:true,iva:true}});
  const prevBase=D(priorNotes._sum.base||0),prevTax=D(priorNotes._sum.iva||0);
  if(originalNet.lte(0)||originalTax.lt(0)||prevBase.plus(base).gt(originalNet))throw fail(409,'Nota supera base de factura');
  const iva=originalTax.times(prevBase.plus(base)).div(originalNet).toDecimalPlaces(2).minus(prevTax);
  if(iva.lt(0))throw fail(409,'IVA de nota requiere conciliacion');
  const total=base.plus(iva),aplicado=Prisma.Decimal.min(total,debt.saldo),favor=total.minus(aplicado),saldo=D(debt.saldo).minus(aplicado);
  const change=await tx.cuenta_por_pagar.updateMany({where:{cxp_id:debt.cxp_id,saldo:debt.saldo},data:{saldo,estado:saldo.eq(0)?'PAGADA':'PARCIAL'}});if(change.count!==1)throw fail(409,'Saldo modificado');
  await tx.$executeRaw`INSERT INTO nota_credito_proveedor(devolucion_id,cxp_id,proveedor_id,numero,fecha,base,iva,aplicado,credito_favor,usuario_id) VALUES (${devolucion_id},${debt.cxp_id},${debt.proveedor_id},${numero},${fecha}::date,${base},${iva},${aplicado},${favor},${req.user.usuario_id})`;
 }
 const changed=await tx.devolucion_proveedor.updateMany({where:{devolucion_id,estado:'ENVIADA'},data:{estado:'ACREDITADA'}});if(changed.count!==1)throw fail(409,'Estado modificado');return {estado:'ACREDITADA'};
 },txOpts);res.json(result);
}
export async function invoice(req,res){
 const b=req.body||{},recepcion_id=id(b.recepcion_id),numero_factura=str(b.numero_factura,20),fecha_emision=day(b.fecha_emision);
 const row=await prisma.$transaction(async tx=>{
  const rec=await tx.recepcion.findUnique({where:{recepcion_id},include:recInclude});if(!rec)throw fail(404,'Recepcion inexistente');if(rec.cuenta_por_pagar.length)throw fail(409,'Recepcion ya facturada');
  if(rec.devolucion_proveedor.some(x=>x.estado!=='ACREDITADA'&&x.estado!=='RECHAZADA'))throw fail(409,'Acredite primero la devolucion');
  const net=rec.recepcion_detalle.reduce((s,d)=>s.plus(d.importe_base),D(0)).minus(rec.devolucion_proveedor.filter(x=>x.estado==='ACREDITADA').reduce((s,x)=>s.plus(x.total),D(0)));
  const order=rec.orden_compra;const tax=D(order.subtotal).gt(0)?net.times(order.iva).div(order.subtotal).toDecimalPlaces(2):D(0);const total=net.plus(tax);if(total.lte(0))throw fail(400,'No hay importe pendiente de facturar');if(b.total_factura!==undefined&&!amount(b.total_factura,2).eq(total))throw fail(400,'Total de factura no coincide con recepcion e IVA');if(fecha_emision>new Date())throw fail(400,'Fecha de emision futura');
  const due=new Date(fecha_emision);due.setUTCDate(due.getUTCDate()+order.proveedor.dias_credito);
  return tx.cuenta_por_pagar.create({data:{recepcion_id,orden_id:rec.orden_id,proveedor_id:order.proveedor_id,numero_factura,fecha_emision,fecha_vencimiento:due,monto_total:total,saldo:total}});
 },txOpts);res.status(201).json(row);
}
export async function pay(req,res){
 const b=req.body||{},cxp_id=id(req.params.id),monto=amount(b.monto,2),referencia=str(b.referencia,60);
 if(!Number.isInteger(b.metodo_id)||b.metodo_id<1)throw fail(400,'Metodo invalido');
 const row=await prisma.$transaction(async tx=>{
  if(!await tx.metodo_pago.findFirst({where:{metodo_id:b.metodo_id,activo:true}}))throw fail(400,'Metodo inactivo');
  const debt=await tx.cuenta_por_pagar.findUnique({where:{cxp_id}});if(!debt||!['PENDIENTE','PARCIAL'].includes(debt.estado)||monto.gt(debt.saldo))throw fail(409,'Monto superior al saldo o cuenta cerrada');
  if(referencia&&await tx.pago_proveedor.count({where:{cxp_id,referencia}}))throw fail(409,'Referencia ya registrada');
  const saldo=D(debt.saldo).minus(monto);const changed=await tx.cuenta_por_pagar.updateMany({where:{cxp_id,saldo:debt.saldo,estado:debt.estado},data:{saldo,estado:saldo.eq(0)?'PAGADA':'PARCIAL'}});if(changed.count!==1)throw fail(409,'Saldo modificado; vuelva a consultar');
  const payment=await tx.pago_proveedor.create({data:{cxp_id,metodo_id:b.metodo_id,monto,referencia}});
  if(req.user?.usuario_id)await tx.auditoria_cambio.create({data:{tabla:'pago_proveedor',
   registro_id:String(payment.pago_proveedor_id),accion:'INSERT',usuario_id:req.user.usuario_id,
   datos_nuevos:{cxp_id:String(cxp_id),monto:String(monto),referencia}}});
  return payment;
 },txOpts);res.status(201).json(row);
}

export async function reports(req,res){
 const q=req.query||{},tipo=q.tipo||'ordenes',page=Number(q.page||1);if(!Number.isInteger(page)||page<1||page>10000)throw fail(400,'Pagina invalida');
 const from=q.desde?day(q.desde):null,to=q.hasta?day(q.hasta):null;if(from&&to&&from>to)throw fail(400,'Rango invalido');if(to)to.setUTCDate(to.getUTCDate()+1);
 const date={...(from?{gte:from}:{}),...(to?{lt:to}:{})};const proveedor_id=q.proveedor?Number(q.proveedor):null;if(proveedor_id!==null&&(!Number.isInteger(proveedor_id)||proveedor_id<1))throw fail(400,'Proveedor invalido');
 const supplier=proveedor_id?{proveedor_id}:{};
 const filterId=x=>{const n=Number(x);if(!Number.isInteger(n)||n<1||n>2147483647)throw fail(400,'Filtro invalido');return n};
 let ids=q.insumo?[filterId(q.insumo)]:null;if(q.producto){const product=filterId(q.producto);const related=await prisma.$queryRaw`WITH p AS(SELECT ${product}::int producto_id UNION SELECT producto_id FROM combo_componente WHERE combo_id=${product}) SELECT DISTINCT rd.insumo_id FROM receta r JOIN receta_detalle rd USING(receta_id) WHERE r.activa AND (r.producto_id IN(SELECT producto_id FROM p) OR r.opcion_id IN(SELECT o.opcion_id FROM opcion_modificador o JOIN producto_grupo_modificador g USING(grupo_id) WHERE g.producto_id IN(SELECT producto_id FROM p) AND o.activa))`;const material=related.map(x=>x.insumo_id);ids=ids?ids.filter(x=>material.includes(x)):material}
 const material=ids===null?{}:{insumo_id:{in:ids}},orderMaterial=ids===null?{}:{orden_compra_detalle:{some:material}},receptionMaterial=ids===null?{}:{recepcion_detalle:{some:material}},debtMaterial=ids===null?{}:{OR:[{recepcion:receptionMaterial},{recepcion_id:null,orden_compra:orderMaterial}]};
 const state=q.estado?String(q.estado):null;if(state&&!/^[A-Z_]{1,20}$/.test(state))throw fail(400,'Estado invalido');const status=state?{estado:state}:{};
 if(tipo==='detalle'){const where={...material,orden_compra:{...supplier,...status,...(from||to?{fecha_emision:date}:{})}};const [rows,total]=await Promise.all([prisma.orden_compra_detalle.findMany({where,include:{insumo:{include:{unidad_medida:true}},orden_compra:{include:{proveedor:{select:{razon_social:true}}}},recepcion_detalle:{include:{devolucion_proveedor_detalle:{include:{devolucion_proveedor:{select:{estado:true}}}}}},orden_compra_presentacion:true},orderBy:{orden_detalle_id:'desc'},skip:(page-1)*25,take:25}),prisma.orden_compra_detalle.count({where})]);const sums=await prisma.cuenta_por_pagar.aggregate({where:{...supplier,...debtMaterial,estado:{in:['PENDIENTE','PARCIAL']},...(from||to?{fecha_emision:date}:{})},_sum:{saldo:true}});const overdue=await prisma.cuenta_por_pagar.aggregate({where:{...supplier,...debtMaterial,estado:{in:['PENDIENTE','PARCIAL']},fecha_vencimiento:{lt:new Date()},...(from||to?{fecha_emision:date}:{})},_sum:{saldo:true}});return res.json({rows:rows.map(r=>{const received=r.recepcion_detalle.reduce((s,x)=>s.plus(x.cantidad_recibida),D(0)),returned=r.recepcion_detalle.reduce((s,x)=>s.plus(x.devolucion_proveedor_detalle.filter(z=>z.devolucion_proveedor.estado!=='ANULADA').reduce((w,z)=>w.plus(z.cantidad),D(0))),D(0));return {...r,recibido:received,devuelto:returned,pendiente:Prisma.Decimal.max(0,D(r.cantidad).minus(received))}}),total,page,pendiente:sums._sum.saldo||0,vencido:overdue._sum.saldo||0})}
 const spec={
 ordenes:{model:'orden_compra',key:'orden_id',date:'fecha_emision',where:{...supplier,...orderMaterial,...status},include:{proveedor:{select:{razon_social:true}}}},
 recepciones:{model:'recepcion',key:'recepcion_id',date:'fecha_recepcion',where:{orden_compra:{...supplier,...status},...receptionMaterial},include:{orden_compra:{include:{proveedor:{select:{razon_social:true}}}},recepcion_detalle:{include:{insumo:{select:{nombre:true}}}}}},
 devoluciones:{model:'devolucion_proveedor',key:'devolucion_id',date:'fecha',where:{...supplier,...status,...(ids===null?{}:{devolucion_proveedor_detalle:{some:{recepcion_detalle:material}}})},include:{proveedor:{select:{razon_social:true}},devolucion_proveedor_detalle:true}},
 cuentas:{model:'cuenta_por_pagar',key:'cxp_id',date:'fecha_emision',where:{...supplier,...debtMaterial,...status},include:{proveedor:{select:{razon_social:true}}}},
 pendientes:{model:'cuenta_por_pagar',key:'cxp_id',date:'fecha_emision',where:{...supplier,...debtMaterial,saldo:{gt:0},estado:{in:['PENDIENTE','PARCIAL']},...(state?{AND:[status]}:{})},include:{proveedor:{select:{razon_social:true}}}},
 vencidas:{model:'cuenta_por_pagar',key:'cxp_id',date:'fecha_emision',where:{...supplier,...debtMaterial,saldo:{gt:0},estado:{in:['PENDIENTE','PARCIAL']},fecha_vencimiento:{lt:new Date()},...(state?{AND:[status]}:{})},include:{proveedor:{select:{razon_social:true}}}},
 pagadas:{model:'cuenta_por_pagar',key:'cxp_id',date:'fecha_emision',where:{...supplier,...debtMaterial,estado:'PAGADA',...(state?{AND:[status]}:{})},include:{proveedor:{select:{razon_social:true}}}},
 pagos:{model:'pago_proveedor',key:'pago_proveedor_id',date:'fecha',where:{cuenta_por_pagar:{...supplier,...debtMaterial,...status}},include:{cuenta_por_pagar:{include:{proveedor:{select:{razon_social:true}}}},metodo_pago:{select:{nombre:true}}}},
 notas:{model:'nota_credito_proveedor',key:'nota_id',date:'fecha',where:{cuenta_por_pagar:{...supplier,...debtMaterial,...status}},include:{cuenta_por_pagar:{include:{proveedor:{select:{razon_social:true}}}}}}
 }[tipo];if(!spec)throw fail(400,'Reporte invalido');
 const where={...spec.where,...(from||to?{[spec.date]:date}:{})},model=prisma[spec.model];
 const [rows,total]=await Promise.all([model.findMany({where,include:spec.include,orderBy:{[spec.key]:'desc'},skip:(page-1)*25,take:25}),model.count({where})]);
 const sums=await prisma.cuenta_por_pagar.aggregate({where:{...supplier,...debtMaterial,estado:{in:['PENDIENTE','PARCIAL']},...(from||to?{fecha_emision:date}:{})},_sum:{saldo:true}});
 const overdue=await prisma.cuenta_por_pagar.aggregate({where:{...supplier,...debtMaterial,estado:{in:['PENDIENTE','PARCIAL']},fecha_vencimiento:{lt:new Date()},...(from||to?{fecha_emision:date}:{})},_sum:{saldo:true}});
 res.json({rows,total,page,pendiente:sums._sum.saldo||0,vencido:overdue._sum.saldo||0});
}

export async function credits(req,res){const rows=await prisma.nota_credito_proveedor.findMany({where:{credito_favor:{gt:0}},include:{proveedor:{select:{razon_social:true}},aplicacion_credito_proveedor:true},orderBy:{nota_id:'desc'}});res.json(rows.map(n=>({...n,disponible:D(n.credito_favor).minus(n.aplicacion_credito_proveedor.reduce((a,x)=>a.plus(x.monto),D(0)))})));}
export async function applyCredit(req,res){
 const b=req.body||{},nota_id=id(b.nota_id),cxp_id=id(b.cxp_id),monto=amount(b.monto,2),referencia=str(b.referencia,60);
 const result=await prisma.$transaction(async tx=>{const note=await tx.nota_credito_proveedor.findUnique({where:{nota_id},include:{aplicacion_credito_proveedor:true}}),debt=await tx.cuenta_por_pagar.findUnique({where:{cxp_id}});if(!note||!debt||note.proveedor_id!==debt.proveedor_id||!['PENDIENTE','PARCIAL'].includes(debt.estado)||monto.gt(debt.saldo))throw fail(409,'Cuenta no compatible con credito');
 const available=D(note.credito_favor).minus(note.aplicacion_credito_proveedor.reduce((a,x)=>a.plus(x.monto),D(0)));if(monto.gt(available))throw fail(409,'Credito disponible insuficiente');
 const saldo=D(debt.saldo).minus(monto);const changed=await tx.cuenta_por_pagar.updateMany({where:{cxp_id,saldo:debt.saldo},data:{saldo,estado:saldo.eq(0)?'PAGADA':'PARCIAL'}});if(changed.count!==1)throw fail(409,'Saldo modificado');
 return tx.aplicacion_credito_proveedor.create({data:{nota_id,cxp_id,monto,referencia,usuario_id:req.user.usuario_id}});},txOpts);res.status(201).json(result);
}

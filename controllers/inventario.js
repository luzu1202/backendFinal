import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {randomUUID} from 'node:crypto';
import {fail} from '../middleware/security.js';
const D=x=>new Prisma.Decimal(x),txOpts={isolationLevel:'Serializable',timeout:20000};
const int=x=>{if(!Number.isInteger(x)||x<1||x>2147483647)throw fail(400,'Identificador invalido');return x;};
const big=x=>{if(!/^[1-9][0-9]{0,17}$/.test(String(x)))throw fail(400,'Lote invalido');return BigInt(x);};
const qty=(x,scale=3,zero=false)=>{if(!/^\d{1,8}(\.\d{1,4})?$/.test(String(x)))throw fail(400,'Cantidad invalida');const n=D(x);if(n.decimalPlaces()>scale||(!zero&&n.lte(0)))throw fail(400,'Precision o cantidad invalida');return n;};
const today=()=>new Date(new Date().toISOString().slice(0,10)+'T00:00:00Z');
const note=x=>{if(typeof x!=='string'||x.trim().length>200||!x.trim())throw fail(400,'Observacion requerida');return x.trim();};
const reasons=['CADUCIDAD','DANO','ERROR_PREPARACION','DEVOLUCION_CLIENTE','OTRO'];
async function warehouse(tx,id){if(!await tx.bodega.findFirst({where:{bodega_id:id,activa:true}}))throw fail(400,'Bodega inactiva');}
async function deduct(tx,lot,q){
 const key={insumo_id:lot.insumo_id,bodega_id:lot.bodega_id};
 const l=await tx.lote_insumo.updateMany({where:{lote_id:lot.lote_id,bloqueado:false,cantidad_actual:{gte:q.plus(lot.reservado)}},data:{cantidad_actual:{decrement:q}}});
 if(l.count!==1)throw fail(409,'Lote insuficiente');
 const s=await tx.stock_insumo.updateMany({where:{...key,cantidad:{gte:q}},data:{cantidad:{decrement:q}}});if(s.count!==1)throw fail(409,'Stock insuficiente');
 return (await tx.stock_insumo.findUnique({where:{insumo_id_bodega_id:key}})).cantidad;
}
async function movement(tx,lot,q,saldo,tipo,user,extra={}){return tx.kardex_movimiento.create({data:{insumo_id:lot.insumo_id,bodega_id:lot.bodega_id,lote_id:lot.lote_id,tipo,cantidad:q,saldo_posterior:saldo,costo_unitario:lot.costo_unitario,usuario_id:user,...extra}});}
async function fefo(tx,insumo_id,bodega_id,quantity,fn){
 const lots=await tx.lote_insumo.findMany({where:{insumo_id,bodega_id,cantidad_actual:{gt:0},bloqueado:false,fecha_ingreso:{lte:today()},fecha_caducidad:{gte:today()}},orderBy:[{fecha_caducidad:'asc'},{lote_id:'asc'}]});
 let left=quantity;if(lots.reduce((s,l)=>s.plus(D(l.cantidad_actual).minus(l.reservado)),D(0)).lt(left))throw fail(409,'Stock vigente insuficiente para insumo '+insumo_id);
 for(const lot of lots){if(left.eq(0))break;const q=Prisma.Decimal.min(left,D(lot.cantidad_actual).minus(lot.reservado));if(q.eq(0))continue;await fn(lot,q);left=left.minus(q);}
}
const rInclude={producto:{select:{nombre:true,activo:true}},opcion_modificador:{select:{nombre:true,activa:true}},receta_detalle:{include:{insumo:{include:{unidad_medida:true}},receta_detalle_presentacion:true}}};
export async function overview(req,res){
 const [insumos,bodegas,lotes,stock,recetas,productos,opciones]=await Promise.all([prisma.insumo.findMany({where:{activo:true},include:{unidad_medida:true,insumo_presentacion:{where:{activa:true}}}}),prisma.bodega.findMany({where:{activa:true}}),prisma.lote_insumo.findMany({where:{cantidad_actual:{gt:0}},include:{insumo:{select:{nombre:true}},bodega:{select:{nombre:true}}},orderBy:{fecha_caducidad:'asc'}}),prisma.stock_insumo.findMany({where:{bodega_id:1},include:{insumo:{include:{unidad_medida:true}},bodega:true}}),prisma.receta.findMany({include:rInclude}),prisma.producto.findMany({where:{activo:true},select:{producto_id:true,nombre:true}}),prisma.opcion_modificador.findMany({select:{opcion_id:true,nombre:true}})]);
 const dias=Number(req.query?.dias??7);if(!Number.isInteger(dias)||dias<1||dias>90)throw fail(400,'Horizonte de alerta invalido');const now=today(),soon=new Date(now);soon.setUTCDate(soon.getUTCDate()+dias);
 const alertas=insumos.map(i=>({insumo_id:i.insumo_id,nombre:i.nombre,unidad:i.unidad_medida.codigo,minimo:i.stock_minimo,existencia:lotes.filter(l=>l.insumo_id===i.insumo_id&&!l.bloqueado&&l.fecha_caducidad>=now).reduce((s,l)=>s.plus(D(l.cantidad_actual).minus(l.reservado)),D(0))})).filter(x=>D(x.existencia).lte(x.minimo));
 res.json({insumos,bodegas,lotes,stock,recetas,productos,opciones,alertas,dias,caducidad:lotes.filter(l=>l.fecha_caducidad<=soon).map(l=>({...l,estado:l.fecha_caducidad<now?'VENCIDO':'POR VENCER'}))});
}
export async function waste(req,res){const b=req.body||{},lote_id=big(b.lote_id),q=qty(b.cantidad),motivo=b.motivo,observacion=note(b.observacion);if(!reasons.includes(motivo))throw fail(400,'Motivo invalido');
 const result=await prisma.$transaction(async tx=>{const lot=await tx.lote_insumo.findUnique({where:{lote_id}});if(!lot)throw fail(404,'Lote inexistente');await warehouse(tx,lot.bodega_id);
 const saldo=await deduct(tx,lot,q);const m=await tx.merma.create({data:{insumo_id:lot.insumo_id,bodega_id:lot.bodega_id,lote_id,usuario_id:req.user.usuario_id,cantidad:q,costo_total:lot.costo_unitario.times(q).toDecimalPlaces(2),motivo,observacion}});
 await movement(tx,lot,q,saldo,'SALIDA_MERMA',req.user.usuario_id,{merma_id:m.merma_id,observacion});return m;},txOpts);res.status(201).json(result);
}
export async function saveRecipe(req,res){
 const b=req.body||{},producto_id=b.producto_id==null?null:int(b.producto_id),opcion_id=b.opcion_id==null?null:int(b.opcion_id);
 if((producto_id===null)===(opcion_id===null)||typeof b.activa!=='boolean'||!Array.isArray(b.items)||!b.items.length||b.items.length>100)throw fail(400,'Seleccione producto u opcion e ingredientes');
 const rendimiento=qty(b.rendimiento,2),seen=new Set(),raw=b.items.map(x=>{const insumo_id=int(x.insumo_id);if(seen.has(insumo_id))throw fail(400,'Ingrediente repetido');seen.add(insumo_id);const merma_pct=qty(x.merma_pct??0,2,true);if(merma_pct.gte(100))throw fail(400,'Merma debe ser inferior al 100%');return {insumo_id,cantidad:qty(x.cantidad,4),merma_pct,presentacion_id:x.presentacion_id??null};});
 const result=await prisma.$transaction(async tx=>{if(await tx.insumo.count({where:{insumo_id:{in:[...seen]},activo:true}})!==seen.size)throw fail(400,'Ingrediente inactivo');
 const items=[],snapshots=[];for(const x of raw){let cantidad=x.cantidad;if(x.presentacion_id!==null){const presentacion_id=int(x.presentacion_id),p=await tx.insumo_presentacion.findFirst({where:{presentacion_id,insumo_id:x.insumo_id,activa:true,uso:{in:['CONSUMO','AMBOS']}}});if(!p)throw fail(400,'Unidad de consumo incompatible');cantidad=x.cantidad.times(p.factor);if(cantidad.decimalPlaces()>4||cantidad.gte(1e8))throw fail(400,'Precision de consumo invalida');snapshots.push({insumo_id:x.insumo_id,presentacion_id,nombre:p.nombre,factor:p.factor,cantidad_consumo:x.cantidad});}items.push({insumo_id:x.insumo_id,cantidad,merma_pct:x.merma_pct});}
 const data={producto_id,opcion_id,rendimiento,activa:b.activa};let receta_id;
 if(req.method==='PUT'){receta_id=int(Number(req.params.id));await tx.receta.update({where:{receta_id},data});await tx.receta_detalle.deleteMany({where:{receta_id}});await tx.receta_detalle.createMany({data:items.map(x=>({...x,receta_id}))});}
 else{const r=await tx.receta.create({data:{...data,receta_detalle:{create:items}}});receta_id=r.receta_id;}
 if(snapshots.length)await tx.receta_detalle_presentacion.createMany({data:snapshots.map(x=>({...x,receta_id}))});
 return tx.receta.findUnique({where:{receta_id},include:rInclude});},txOpts);res.status(req.method==='PUT'?200:201).json(result);
}
export async function consume(req,res){
 const b=req.body||{},receta_id=int(b.receta_id),bodega_id=1,porciones=int(b.porciones),observacion=note(b.observacion);if(porciones>1000)throw fail(400,'Maximo 1000 porciones');
 const result=await prisma.$transaction(async tx=>{await warehouse(tx,bodega_id);const r=await tx.receta.findFirst({where:{receta_id,activa:true},include:{receta_detalle:{include:{insumo:true}}}});if(!r||!r.receta_detalle.length)throw fail(404,'Receta sin ingredientes');if(r.producto_id&&await tx.producto.findFirst({where:{producto_id:r.producto_id,almacenable:true}}))throw fail(409,'Utilice produccion de lotes terminados para este producto');
 const ref='REC-'+randomUUID().slice(0,12),items=[];
 for(const d of r.receta_detalle){if(!d.insumo.activo||D(d.merma_pct).gte(100))throw fail(400,'Ingrediente inactivo o merma invalida');const q=D(d.cantidad).times(porciones).div(r.rendimiento).div(D(1).minus(D(d.merma_pct).div(100))).toDecimalPlaces(3,Prisma.Decimal.ROUND_UP);
 await fefo(tx,d.insumo_id,bodega_id,q,async(lot,n)=>{const saldo=await deduct(tx,lot,n);await movement(tx,lot,n,saldo,'AJUSTE_NEGATIVO',req.user.usuario_id,{observacion:(ref+' receta '+receta_id+' '+observacion).slice(0,200)});});items.push({insumo_id:d.insumo_id,cantidad:q});}
 return {referencia:ref,items};},txOpts);res.status(201).json(result);
}

export async function presentationList(req,res){res.json(await prisma.insumo_presentacion.findMany({include:{insumo:{include:{unidad_medida:true}}},orderBy:[{insumo_id:'asc'},{presentacion_id:'asc'}]}));}
export async function presentationSave(req,res){
 const b=req.body||{},insumo_id=int(b.insumo_id),nombre=note(b.nombre),factor=qty(b.factor,4),tipo=b.tipo,uso=b.uso||'COMPRA';if(!['COMPRA','CONSUMO','AMBOS'].includes(uso))throw fail(400,'Uso de unidad invalido');
 if(nombre.length>60||!['PESO','VOLUMEN','UNIDAD','EMPAQUE'].includes(tipo))throw fail(400,'Presentacion invalida');
 const i=await prisma.insumo.findFirst({where:{insumo_id,activo:true},include:{unidad_medida:true}});if(!i||!(tipo===i.unidad_medida.tipo||tipo==='EMPAQUE'))throw fail(400,'Unidad incompatible con insumo');
 const r=await prisma.insumo_presentacion.upsert({where:{insumo_id_nombre:{insumo_id,nombre}},create:{insumo_id,nombre,tipo,factor,uso,activa:true},update:{tipo,factor,uso,activa:true}});res.status(201).json(r);
}
export async function lotControl(req,res){const lote_id=big(req.params.id),bloqueado=req.body?.bloqueado;if(typeof bloqueado!=='boolean')throw fail(400,'Estado invalido');const result=await prisma.lote_insumo.updateMany({where:{lote_id,reservado:0},data:{bloqueado}});if(result.count!==1)throw fail(409,'Lote inexistente o reservado');res.json({bloqueado});}
export async function reservations(req,res){res.json(await prisma.reserva_lote.findMany({orderBy:{reserva_id:'desc'},take:100}));}
export async function reserve(req,res){const b=req.body||{},lote_id=big(b.lote_id),cantidad=qty(b.cantidad),referencia=note(b.referencia);if(referencia.length>100)throw fail(400,'Referencia demasiado larga');
 const result=await prisma.$transaction(async tx=>{const lot=await tx.lote_insumo.findUnique({where:{lote_id}});if(!lot||lot.bloqueado||lot.fecha_caducidad<today()||D(lot.cantidad_actual).minus(lot.reservado).lt(cantidad))throw fail(409,'Lote no disponible');await warehouse(tx,lot.bodega_id);
 await tx.lote_insumo.update({where:{lote_id},data:{reservado:{increment:cantidad}}});return tx.reserva_lote.create({data:{lote_id,cantidad,referencia,usuario_id:req.user.usuario_id}});},txOpts);res.status(201).json(result);}
export async function release(req,res){const reserva_id=big(req.params.id);const r=await prisma.$transaction(async tx=>{const row=await tx.reserva_lote.findUnique({where:{reserva_id}});if(!row||row.estado!=='ACTIVA')throw fail(409,'Reserva no activa');await tx.lote_insumo.update({where:{lote_id:row.lote_id},data:{reservado:{decrement:row.cantidad}}});return tx.reserva_lote.update({where:{reserva_id},data:{estado:'LIBERADA',liberada_en:new Date()}});},txOpts);res.json(r);}
export async function fractions(req,res){res.json(await prisma.fraccionamiento.findMany({orderBy:{fraccionamiento_id:'desc'},take:100}));}
export async function fraction(req,res){
 const b=req.body||{},lote_id=big(b.lote_id),procesada=qty(b.cantidad_procesada),porciones=int(b.porciones),peso=qty(b.peso_porcion),merma=qty(b.merma??0,3,true),usable=peso.times(porciones),sobrante=procesada.minus(usable).minus(merma);
 if(sobrante.lt(0))throw fail(400,'Porciones y merma superan cantidad procesada');
 const result=await prisma.$transaction(async tx=>{
 const lot=await tx.lote_insumo.findUnique({where:{lote_id}});if(!lot||lot.bloqueado||lot.fecha_caducidad<today()||D(lot.cantidad_actual).minus(lot.reservado).lt(procesada))throw fail(409,'Cantidad no disponible');await warehouse(tx,lot.bodega_id);
 const expiry=b.fecha_caducidad?new Date(String(b.fecha_caducidad)+'T00:00:00Z'):lot.fecha_caducidad;if(!Number.isFinite(+expiry)||expiry<today()||expiry>lot.fecha_caducidad)throw fail(400,'Caducidad debe heredarse o anticiparse');
 const ref='FRAC-'+randomUUID().slice(0,12),key={insumo_id:lot.insumo_id,bodega_id:lot.bodega_id};
 const saldo=await deduct(tx,lot,usable);await movement(tx,lot,usable,saldo,'AJUSTE_NEGATIVO',req.user.usuario_id,{observacion:ref+' salida a sublote'});
 const child=await tx.lote_insumo.create({data:{...key,lote_padre_id:lote_id,recepcion_detalle_id:lot.recepcion_detalle_id,codigo_lote:'FR-'+randomUUID().replaceAll('-','').slice(0,25),fecha_ingreso:today(),fecha_caducidad:expiry,cantidad_inicial:usable,cantidad_actual:usable,costo_unitario:lot.costo_unitario}});
 const stock=await tx.stock_insumo.update({where:{insumo_id_bodega_id:key},data:{cantidad:{increment:usable}}});await movement(tx,child,usable,stock.cantidad,'AJUSTE_POSITIVO',req.user.usuario_id,{observacion:ref+' ingreso sublote'});
 if(merma.gt(0)){const s=await deduct(tx,lot,merma);const m=await tx.merma.create({data:{...key,lote_id,usuario_id:req.user.usuario_id,cantidad:merma,costo_total:D(lot.costo_unitario).times(merma).toDecimalPlaces(2),motivo:'ERROR_PREPARACION',observacion:ref+' merma fraccionamiento'}});await movement(tx,lot,merma,s,'SALIDA_MERMA',req.user.usuario_id,{merma_id:m.merma_id,observacion:ref});}
 return tx.fraccionamiento.create({data:{lote_origen_id:lote_id,lote_destino_id:child.lote_id,cantidad_procesada:procesada,porciones,peso_porcion:peso,sobrante,merma,costo_porcion:D(lot.costo_unitario).times(peso).toDecimalPlaces(4),rendimiento_teorico:procesada.div(peso).floor().toNumber(),rendimiento_real:usable.div(procesada).times(100).toDecimalPlaces(2),usuario_id:req.user.usuario_id}});
 },txOpts);res.status(201).json(result);
}

export async function adjustment(req,res){
 const b=req.body||{},lote_id=big(b.lote_id),cantidad=qty(b.cantidad),motivo=note(b.motivo),tipo=b.tipo;if(!['POSITIVO','NEGATIVO'].includes(tipo))throw fail(400,'Tipo invalido');
 const result=await prisma.$transaction(async tx=>{let lot=await tx.lote_insumo.findUnique({where:{lote_id}});if(!lot||lot.bloqueado)throw fail(409,'Lote no disponible');await warehouse(tx,lot.bodega_id);let saldo;
 if(tipo==='NEGATIVO'){saldo=await deduct(tx,lot,cantidad);}else{
 if(lot.fecha_caducidad<today())throw fail(409,'No se aumenta un lote vencido');
 const key={insumo_id:lot.insumo_id,bodega_id:lot.bodega_id};lot=await tx.lote_insumo.create({data:{...key,lote_padre_id:lot.lote_id,codigo_lote:'AJ-'+randomUUID().replaceAll('-','').slice(0,25),fecha_ingreso:today(),fecha_caducidad:lot.fecha_caducidad,cantidad_inicial:cantidad,cantidad_actual:cantidad,costo_unitario:lot.costo_unitario}});
 saldo=(await tx.stock_insumo.upsert({where:{insumo_id_bodega_id:key},create:{...key,cantidad},update:{cantidad:{increment:cantidad}}})).cantidad;
 }
 const k=await movement(tx,lot,cantidad,saldo,tipo==='POSITIVO'?'AJUSTE_POSITIVO':'AJUSTE_NEGATIVO',req.user.usuario_id,{observacion:'AJUSTE: '+motivo.slice(0,192)});
 return tx.ajuste_inventario.create({data:{lote_id:lot.lote_id,kardex_id:k.kardex_id,tipo,cantidad,motivo,usuario_id:req.user.usuario_id}});},txOpts);res.status(201).json(result);
}
export async function adjustments(req,res){res.json(await prisma.ajuste_inventario.findMany({orderBy:{ajuste_id:'desc'},take:100}));}
export async function finished(req,res){
 const [productos,lotes,movimientos]=await Promise.all([prisma.producto.findMany({where:{activo:true,tipo:'SIMPLE'},select:{producto_id:true,nombre:true,almacenable:true}}),prisma.lote_producto.findMany({include:{producto:{select:{nombre:true}},bodega:{select:{nombre:true}},produccion_consumo:true},orderBy:{fecha_caducidad:'asc'}}),prisma.movimiento_producto.findMany({orderBy:{movimiento_producto_id:'desc'},take:100})]);res.json({productos,lotes,movimientos});
}
export async function storedConfig(req,res){const producto_id=int(Number(req.params.id)),almacenable=req.body?.almacenable;if(typeof almacenable!=='boolean')throw fail(400,'Estado invalido');
 const result=await prisma.$transaction(async tx=>{const p=await tx.producto.findFirst({where:{producto_id,activo:true,tipo:'SIMPLE'}});if(!p)throw fail(404,'Producto simple no disponible');if(almacenable&&!await tx.receta.findFirst({where:{producto_id,activa:true}}))throw fail(409,'Requiere receta activa');if(!almacenable&&await tx.lote_producto.count({where:{producto_id,cantidad_actual:{gt:0}}}))throw fail(409,'Quedan productos terminados en inventario');return tx.producto.update({where:{producto_id},data:{almacenable}})},txOpts);res.json({producto_id:result.producto_id,almacenable:result.almacenable});
}
export async function produce(req,res){
 const b=req.body||{},producto_id=int(b.producto_id),bodega_id=1,destino_id=1,porciones=int(b.porciones);if(porciones>1000)throw fail(400,'Maximo 1000 porciones');
 const expiry=new Date(String(b.fecha_caducidad)+'T00:00:00Z');if(!Number.isFinite(+expiry)||expiry.toISOString().slice(0,10)!==b.fecha_caducidad||expiry<today())throw fail(400,'Caducidad invalida');
 const result=await prisma.$transaction(async tx=>{await warehouse(tx,bodega_id);await warehouse(tx,destino_id);const p=await tx.producto.findFirst({where:{producto_id,activo:true,almacenable:true,tipo:'SIMPLE'}});if(!p)throw fail(409,'Producto no configurado para almacenar');
 const r=await tx.receta.findFirst({where:{producto_id,activa:true},include:{receta_detalle:{include:{insumo:true}}}});if(!r||!r.receta_detalle.length)throw fail(409,'Receta sin ingredientes');let cost=D(0);const consumed=[],ref='PROD-'+randomUUID().slice(0,12);
 for(const d of r.receta_detalle){if(!d.insumo.activo||D(d.merma_pct).gte(100))throw fail(400,'Ingrediente no disponible');const q=D(d.cantidad).times(porciones).div(r.rendimiento).div(D(1).minus(D(d.merma_pct).div(100))).toDecimalPlaces(3,Prisma.Decimal.ROUND_UP);
 await fefo(tx,d.insumo_id,bodega_id,q,async(lot,n)=>{if(expiry>lot.fecha_caducidad)throw fail(400,'El producto no puede vencer despues del ingrediente');const saldo=await deduct(tx,lot,n),k=await movement(tx,lot,n,saldo,'AJUSTE_NEGATIVO',req.user.usuario_id,{observacion:ref+' elaboracion'});cost=cost.plus(D(lot.costo_unitario).times(n));consumed.push({lote_id:lot.lote_id,kardex_id:k.kardex_id,cantidad:n});});}
 cost=cost.toDecimalPlaces(2);const lot=await tx.lote_producto.create({data:{producto_id,bodega_id:destino_id,receta_id:r.receta_id,codigo:ref,fecha_caducidad:expiry,cantidad_inicial:porciones,cantidad_actual:porciones,costo_total:cost,costo_restante:cost,usuario_id:req.user.usuario_id}});
 await tx.produccion_consumo.createMany({data:consumed.map(x=>({...x,lote_producto_id:lot.lote_producto_id}))});
 await tx.movimiento_producto.create({data:{lote_producto_id:lot.lote_producto_id,tipo:'PRODUCCION',cantidad:porciones,costo:cost,usuario_id:req.user.usuario_id}});return lot;},txOpts);res.status(201).json(result);
}
export async function finishedWaste(req,res){const b=req.body||{},lote_producto_id=big(b.lote_producto_id),cantidad=int(b.cantidad),motivo=note(b.motivo);
 const result=await prisma.$transaction(async tx=>{const lot=await tx.lote_producto.findUnique({where:{lote_producto_id}});if(!lot||lot.cantidad_actual<cantidad)throw fail(409,'Cantidad insuficiente');const costo=cantidad===lot.cantidad_actual?D(lot.costo_restante):D(lot.costo_restante).times(cantidad).div(lot.cantidad_actual).toDecimalPlaces(2);
 await tx.lote_producto.update({where:{lote_producto_id},data:{cantidad_actual:{decrement:cantidad},costo_restante:{decrement:costo}}});return tx.movimiento_producto.create({data:{lote_producto_id,tipo:'MERMA',cantidad,costo,motivo,usuario_id:req.user.usuario_id}});},txOpts);res.status(201).json(result);
}

const kardexEntries=new Set(['ENTRADA_COMPRA','TRANSFERENCIA_ENTRADA','CENTRALIZACION_ENTRADA','AJUSTE_POSITIVO']);
const kardexTypes=new Set([...kardexEntries,'DEVOLUCION_PROVEEDOR','SALIDA_VENTA','SALIDA_MERMA','TRANSFERENCIA_SALIDA','CENTRALIZACION_SALIDA','AJUSTE_NEGATIVO']);
const kardexInclude={
 insumo:{select:{nombre:true,unidad_medida:{select:{codigo:true}}}},
 bodega:{select:{nombre:true}},lote_insumo:{select:{codigo_lote:true}},
 pedido:{select:{numero_pedido:true}},usuario:{select:{nombres:true,apellidos:true}},
 ajuste_inventario:{select:{ajuste_id:true}},produccion_consumo:{select:{lote_producto:{select:{codigo:true}}}}
};
function kardexDate(value){
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))throw fail(400,'Fecha de Kardex invalida');
 const start=new Date(value+'T00:00:00-05:00');
 if(!Number.isFinite(+start)||start.toISOString().slice(0,10)!==value)throw fail(400,'Fecha de Kardex invalida');
 return start;
}
async function kardexRows(tx,where,window){
 const rows=await tx.kardex_movimiento.findMany({where,include:kardexInclude,orderBy:{kardex_id:'desc'},...window});
 const ids=[...new Set(rows.map(x=>x.recepcion_id).filter(Boolean))];
 const receipts=ids.length?await tx.recepcion.findMany({where:{recepcion_id:{in:ids}},select:{recepcion_id:true,orden_compra:{select:{numero:true}}}}):[];
 const orders=new Map(receipts.map(r=>[r.recepcion_id,r.orden_compra.numero]));
 return rows.map(x=>{
  const entry=kardexEntries.has(x.tipo);
  const origen=x.pedido?'Pedido '+x.pedido.numero_pedido:
   x.recepcion_id?['Recepcion #'+x.recepcion_id,orders.get(x.recepcion_id)].filter(Boolean).join(' / '):
   x.devolucion_id?'Devolucion #'+x.devolucion_id:x.merma_id?'Merma #'+x.merma_id:
   x.ajuste_inventario?'Ajuste #'+x.ajuste_inventario.ajuste_id:
   x.produccion_consumo?'Produccion '+x.produccion_consumo.lote_producto.codigo:
   x.observacion||'Movimiento #'+x.kardex_id;
  return {...x,origen,entrada:entry?x.cantidad:null,salida:entry?null:x.cantidad,
   costo_total:x.cantidad.times(x.costo_unitario).toDecimalPlaces(8)};
 });
}
export async function kardex(req,res){
 const q=req.query||{},page=Number(q.page||1);if(!Number.isInteger(page)||page<1||page>10000)throw fail(400,'Pagina invalida');
 const where={};
 if(q.insumo)where.insumo_id=int(Number(q.insumo));
 if(q.bodega)where.bodega_id=int(Number(q.bodega));
 if(q.tipo){
  if(!kardexTypes.has(q.tipo))throw fail(400,'Tipo de movimiento invalido');
  where.tipo=q.tipo;
 }
 const from=q.desde?kardexDate(q.desde):null,to=q.hasta?kardexDate(q.hasta):null;
 if(from&&to&&from>to)throw fail(400,'Rango de fechas invalido');
 if(from||to)where.fecha={...(from?{gte:from}:{}),...(to?{lt:new Date(+to+86400000)}:{})};
 const exporting=q.exportar==='1';
 if(exporting){
  const rows=await prisma.$transaction(async tx=>{
   if(await tx.kardex_movimiento.count({where})>10000)throw fail(400,'Acote las fechas o el insumo para exportar hasta 10000 movimientos');
   return kardexRows(tx,where,{});
  },{isolationLevel:'RepeatableRead',timeout:20000});
  return res.json({rows});
 }
 const [rows,total,insumos,consistency]=await Promise.all([
  kardexRows(prisma,where,{skip:(page-1)*25,take:25}),
  prisma.kardex_movimiento.count({where}),
  prisma.insumo.findMany({select:{insumo_id:true,nombre:true},orderBy:{nombre:'asc'}}),
  prisma.$queryRaw`WITH l AS(SELECT insumo_id,bodega_id,sum(cantidad_actual) cantidad FROM lote_insumo GROUP BY 1,2), k AS(SELECT DISTINCT ON(insumo_id,bodega_id) insumo_id,bodega_id,saldo_posterior FROM kardex_movimiento ORDER BY insumo_id,bodega_id,kardex_id DESC) SELECT coalesce(s.insumo_id,l.insumo_id) insumo_id,coalesce(s.bodega_id,l.bodega_id) bodega_id,coalesce(s.cantidad,0) stock,coalesce(l.cantidad,0) lotes,k.saldo_posterior kardex FROM stock_insumo s FULL JOIN l USING(insumo_id,bodega_id) LEFT JOIN k ON k.insumo_id=coalesce(s.insumo_id,l.insumo_id) AND k.bodega_id=coalesce(s.bodega_id,l.bodega_id) WHERE coalesce(s.cantidad,0)<>coalesce(l.cantidad,0) OR coalesce(s.cantidad,0)<>coalesce(k.saldo_posterior,0)`
 ]);
 res.json({rows,total,page,consistency,insumos});
}

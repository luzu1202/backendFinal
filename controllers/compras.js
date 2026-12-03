import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';
import {randomUUID} from 'node:crypto';
const D=v=>new Prisma.Decimal(v);
const include={proveedor:{select:{razon_social:true}},orden_compra_detalle:{include:{insumo:{select:{nombre:true}},recepcion_detalle:{select:{cantidad_recibida:true,devolucion_proveedor_detalle:{select:{cantidad:true,devolucion_proveedor:{select:{estado:true}}}}}},orden_compra_presentacion:true}}};
function id(v){if(!/^[1-9][0-9]{0,17}$/.test(String(v)))throw fail(400,'ID invalido');return BigInt(v);}
function num(v,scale,positive=false){if(!['number','string'].includes(typeof v)||!/^\d{1,8}(\.\d{1,4})?$/.test(String(v)))throw fail(400,'Cantidad o costo invalido');const n=D(v);if(n.decimalPlaces()>scale||(positive&&n.lte(0)))throw fail(400,'Precision o cantidad invalida');return n;}
export async function options(req,res){const [proveedores,insumos]=await Promise.all([prisma.proveedor.findMany({where:{activo:true},select:{proveedor_id:true,razon_social:true},orderBy:{razon_social:'asc'}}),prisma.insumo.findMany({where:{activo:true},select:{insumo_id:true,nombre:true,proveedor_insumo:{select:{proveedor_id:true,costo_base:true,activo:true,preferente:true}},unidad_medida:{select:{codigo:true}},insumo_presentacion:{where:{activa:true,uso:{in:['COMPRA','AMBOS']}}}},orderBy:{nombre:'asc'}})]);res.json({proveedores,insumos});}
export async function saveAssignment(req,res){
 const {proveedor_id,insumo_id,costo_base,activo,preferente}=req.body||{};
 if(!Number.isInteger(proveedor_id)||!Number.isInteger(insumo_id)||proveedor_id<1||insumo_id<1||
    typeof activo!=='boolean'||typeof preferente!=='boolean'||(!activo&&preferente)||
    !/^[0-9]{1,8}(\.[0-9]{1,8})?$/.test(String(costo_base))||D(costo_base).lte(0)){
  throw fail(400,'Proveedor, insumo, costo base y estado validos requeridos');
 }
 const row=await prisma.$transaction(async tx=>{
  const locked=await tx.$queryRaw`SELECT insumo_id FROM insumo WHERE insumo_id=${insumo_id} AND activo FOR UPDATE`;
  if(!locked.length||!await tx.proveedor.findFirst({where:{proveedor_id,activo:true}}))throw fail(400,'Proveedor o insumo inactivo');
  if(preferente)await tx.proveedor_insumo.updateMany({where:{insumo_id,preferente:true},data:{preferente:false}});
  const data={costo_base,activo,preferente};
  return tx.proveedor_insumo.upsert({where:{proveedor_id_insumo_id:{proveedor_id,insumo_id}},create:{proveedor_id,insumo_id,...data},update:data});
 });
 res.json(row);
}
export async function list(req,res){const page=Number(req.query.page||1);if(!Number.isInteger(page)||page<1||page>10000)throw fail(400,'Pagina invalida');const [rows,total]=await Promise.all([prisma.orden_compra.findMany({include,orderBy:{orden_id:'desc'},skip:(page-1)*25,take:25}),prisma.orden_compra.count()]);res.json({rows,total,page});}
export async function save(req,res){
 const b=req.body||{};if(!Number.isInteger(b.proveedor_id)||b.proveedor_id<1||!Array.isArray(b.items)||!b.items.length||b.items.length>100)throw fail(400,'Proveedor y detalle requeridos');
 const seen=new Set();const raw=b.items.map(x=>{if(!Number.isInteger(x.insumo_id)||x.insumo_id<1||seen.has(x.insumo_id))throw fail(400,'Insumo invalido o repetido');seen.add(x.insumo_id);return {insumo_id:x.insumo_id,cantidad:num(x.cantidad,3,true),costo_unitario:num(x.costo_unitario,4),presentacion_id:x.presentacion_id??null};});
 const tasa=num(b.tasa_iva??0,2);if(tasa.gt(100))throw fail(400,'IVA invalido');
 const row=await prisma.$transaction(async tx=>{
 if(!await tx.proveedor.findFirst({where:{proveedor_id:b.proveedor_id,activo:true}})||await tx.insumo.count({where:{insumo_id:{in:[...seen]},activo:true}})!==seen.size)throw fail(400,'Proveedor o insumo inactivo');
 const assigned=await tx.proveedor_insumo.count({where:{proveedor_id:b.proveedor_id,insumo_id:{in:[...seen]},activo:true}});
 if(assigned!==seen.size)throw fail(400,'El proveedor no suministra todos los insumos seleccionados');
 const items=[];const snapshots=new Map();
 for(const x of raw){let cantidad=x.cantidad,costo_unitario=x.costo_unitario;if(x.presentacion_id!==null){
 if(!Number.isInteger(x.presentacion_id)||x.presentacion_id<1)throw fail(400,'Presentacion invalida');
 const p=await tx.insumo_presentacion.findFirst({where:{presentacion_id:x.presentacion_id,insumo_id:x.insumo_id,activa:true,uso:{in:['COMPRA','AMBOS']}}});if(!p)throw fail(400,'Presentacion no corresponde al insumo');
 cantidad=x.cantidad.times(p.factor);costo_unitario=x.costo_unitario.div(p.factor).toDecimalPlaces(8);
 if(cantidad.decimalPlaces()>3||cantidad.gte(1e9)||!cantidad.times(costo_unitario).toDecimalPlaces(2).eq(x.cantidad.times(x.costo_unitario).toDecimalPlaces(2)))throw fail(400,'Conversion no representable con la precision actual; revise precio o presentacion');
 snapshots.set(x.insumo_id,{presentacion_id:p.presentacion_id,nombre:p.nombre,factor:p.factor,cantidad_compra:x.cantidad,costo_compra:x.costo_unitario});
 }items.push({insumo_id:x.insumo_id,cantidad,costo_unitario});}
 const subtotal=items.reduce((s,x)=>s.plus(x.cantidad.times(x.costo_unitario).toDecimalPlaces(2)),D(0)),iva=subtotal.times(tasa).div(100).toDecimalPlaces(2),data={proveedor_id:b.proveedor_id,subtotal,iva,total:subtotal.plus(iva)};
 let order;if(req.method==='PUT'){const orden_id=id(req.params.id);const changed=await tx.orden_compra.updateMany({where:{orden_id,estado:'BORRADOR'},data});if(changed.count!==1)throw fail(409,'Solo se editan borradores');await tx.orden_compra_detalle.deleteMany({where:{orden_id}});await tx.orden_compra_detalle.createMany({data:items.map(x=>({...x,orden_id}))});order=await tx.orden_compra.findUnique({where:{orden_id},include});}
 else order=await tx.orden_compra.create({data:{...data,numero:'OC-'+randomUUID().replaceAll('-','').slice(0,16),usuario_id:req.user.usuario_id,orden_compra_detalle:{create:items}},include});
 for(const d of order.orden_compra_detalle){const snap=snapshots.get(d.insumo_id);if(snap)await tx.orden_compra_presentacion.create({data:{...snap,orden_detalle_id:d.orden_detalle_id}});}
 return tx.orden_compra.findUnique({where:{orden_id:order.orden_id},include});
 },{isolationLevel:'Serializable',timeout:20000});res.status(req.method==='POST'?201:200).json(row);
}
export async function state(req,res){const target=req.body?.estado;const from=target==='ENVIADA'?['BORRADOR']:target==='CANCELADA'?['BORRADOR','ENVIADA']:null;if(!from)throw fail(400,'Estado no permitido');const result=await prisma.orden_compra.updateMany({where:{orden_id:id(req.params.id),estado:{in:from}},data:{estado:target}});if(result.count!==1)throw fail(409,'Transicion no permitida');res.json({estado:target});}export async function receptionOptions(req,res){res.json(await prisma.bodega.findMany({where:{activa:true},select:{bodega_id:true,nombre:true}}));}
export async function receive(req,res){
 const b=req.body||{},orden_id=id(req.params.id);
 if(!Array.isArray(b.items)||!b.items.length||b.items.length>100)throw fail(400,'Bodega y lotes requeridos');
 const today=new Date(new Date().toISOString().slice(0,10)+'T00:00:00Z');
 const items=b.items.map(x=>{const fecha=new Date(String(x.fecha_caducidad)+'T00:00:00Z');if(!/^\d{4}-\d{2}-\d{2}$/.test(x.fecha_caducidad)||!Number.isFinite(+fecha)||fecha.toISOString().slice(0,10)!==x.fecha_caducidad||fecha<=today)throw fail(400,'Caducidad invalida');if(typeof x.codigo_lote!=='string'||!x.codigo_lote.trim()||x.codigo_lote.length>30)throw fail(400,'Codigo de lote invalido');return {orden_detalle_id:id(x.orden_detalle_id),cantidad:num(x.cantidad,3,true),en_presentacion:x.en_presentacion===true,codigo_lote:x.codigo_lote.trim(),fecha_caducidad:fecha};});
 const result=await prisma.$transaction(async tx=>{
 const lock=await tx.orden_compra.updateMany({where:{orden_id,estado:{in:['ENVIADA','PARCIAL']}},data:{estado:'PARCIAL'}});if(lock.count!==1)throw fail(409,'Orden no disponible para recepcion');
 if(!await tx.bodega.findFirst({where:{bodega_id:1,activa:true}}))throw fail(400,'Bodega inactiva');
 const order=await tx.orden_compra.findUnique({where:{orden_id},include:{orden_compra_detalle:{include:{recepcion_detalle:true,orden_compra_presentacion:true}}}});
 const pending=new Map(order.orden_compra_detalle.map(d=>[String(d.orden_detalle_id),{d,left:d.recepcion_detalle.reduce((s,r)=>s.minus(r.cantidad_recibida),D(d.cantidad))}]));
 const rec=await tx.recepcion.create({data:{orden_id,bodega_id:1,recibido_por:req.user.usuario_id}});
 for(const x of items){const entry=pending.get(String(x.orden_detalle_id));if(!entry)throw fail(400,'Detalle no pertenece a orden');if(x.en_presentacion){if(!entry.d.orden_compra_presentacion)throw fail(400,'Sin presentacion de compra');x.cantidad=x.cantidad.times(entry.d.orden_compra_presentacion.factor);if(x.cantidad.decimalPlaces()>3)throw fail(400,'Precision de conversion invalida');}if(x.cantidad.gt(entry.left))throw fail(400,'Cantidad supera pendiente de recepcion');entry.left=entry.left.minus(x.cantidad);const d=entry.d;
 const detail=await tx.recepcion_detalle.create({data:{recepcion_id:rec.recepcion_id,orden_detalle_id:d.orden_detalle_id,insumo_id:d.insumo_id,cantidad_recibida:x.cantidad,costo_unitario:d.costo_unitario,codigo_lote:x.codigo_lote,fecha_caducidad:x.fecha_caducidad}});
 const lot=await tx.lote_insumo.create({data:{insumo_id:d.insumo_id,bodega_id:1,recepcion_detalle_id:detail.recepcion_detalle_id,codigo_lote:x.codigo_lote,fecha_ingreso:today,fecha_caducidad:x.fecha_caducidad,cantidad_inicial:x.cantidad,cantidad_actual:x.cantidad,costo_unitario:d.costo_unitario}});
 const stock=await tx.stock_insumo.upsert({where:{insumo_id_bodega_id:{insumo_id:d.insumo_id,bodega_id:1}},create:{insumo_id:d.insumo_id,bodega_id:1,cantidad:x.cantidad},update:{cantidad:{increment:x.cantidad}}});
 await tx.kardex_movimiento.create({data:{insumo_id:d.insumo_id,bodega_id:1,lote_id:lot.lote_id,tipo:'ENTRADA_COMPRA',cantidad:x.cantidad,saldo_posterior:stock.cantidad,costo_unitario:d.costo_unitario,recepcion_id:rec.recepcion_id,usuario_id:req.user.usuario_id}});
 }
 const estado=[...pending.values()].every(x=>x.left.eq(0))?'RECIBIDA':'PARCIAL';await tx.orden_compra.update({where:{orden_id},data:{estado}});return {recepcion_id:rec.recepcion_id,estado};
 },{isolationLevel:'Serializable',timeout:20000});res.status(201).json(result);
}

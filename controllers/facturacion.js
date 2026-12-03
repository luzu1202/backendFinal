import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';
import {randomUUID} from 'node:crypto';
const D=x=>new Prisma.Decimal(x),opts={isolationLevel:'Serializable',timeout:20000};
const id=x=>{if(!/^[1-9][0-9]{0,17}$/.test(String(x)))throw fail(400,'ID invalido');return BigInt(x)};
const include={comprobante_detalle:{include:{impuesto:{select:{nombre:true,porcentaje:true}}}},pedido:{select:{numero_pedido:true,usuario_id:true,pago:{select:{pago_id:true,monto:true,estado:true,metodo_pago:{select:{nombre:true}}}}}},asiento_contable:{select:{numero:true,estado:true}}};
const line=(codigo,debe,haber)=>({codigo,debe:String(debe),haber:String(haber)});
async function posting(tx,tipo,id,actor,glosa,lines){await tx.$queryRaw`SELECT fn_erp_asiento(${tipo},${id},${glosa},${actor}::integer,CURRENT_DATE,${JSON.stringify(lines)}::jsonb)::text AS resultado`;return tx.asiento_contable.findFirst({where:{tipo_origen:tipo,origen_id:id}})}
async function seq(tx){const r=await tx.$queryRaw`SELECT nextval('sec_comprobante_interno') AS n`;return String(r[0].n).padStart(9,'0')}
const key=()=>('INTERNO-'+randomUUID()).padEnd(49,' ');
export async function issue(req,res){
 const pedido_id=id(req.params.id);
 const result=await prisma.$transaction(async tx=>{
 await tx.$queryRaw`SELECT set_config('app.usuario_id',${String(req.user.usuario_id)},true)`;
 await tx.$queryRaw`SELECT pedido_id FROM pedido WHERE pedido_id=${pedido_id} FOR UPDATE`;
 const existing=await tx.comprobante.findFirst({where:{pedido_id,tipo:'FACTURA',interno:true},include});if(existing){if(req.user.rol?.nombre==='EMPLEADO_VENTAS'&&existing.responsable_id!==req.user.usuario_id)throw fail(403,'Comprobante de otro responsable');return existing;}
 const o=await tx.pedido.findUnique({where:{pedido_id},include:{estado_pedido:true,pago:true,usuario:{select:{nombres:true,apellidos:true,tipo_identificacion:true,identificacion:true,email:true}},pedidodetalle:{include:{producto:{include:{impuesto:true}}},orderBy:{pedidodetalle_id:'asc'}}}});
 if(!o||!['LISTO','EN_CAMINO','ENTREGADO'].includes(o.estado_pedido.codigo)||!o.pedidodetalle.length)throw fail(409,'Factura solo para pedido preparado');
 const paid=o.pago.filter(x=>x.estado==='APROBADO').reduce((sum,x)=>sum.plus(x.monto),D(0));if(paid.gt(o.total))throw fail(409,'Cobros superan total');
 const subtotal=D(o.subtotal),discount=D(o.descuento);let allocated=D(0),grossSeen=D(0);const lines=[];
 for(const d of o.pedidodetalle){const gross=D(d.precio_unitario).times(d.cantidad).minus(d.descuento_linea);grossSeen=grossSeen.plus(gross);const cumulative=subtotal.gt(0)?discount.times(grossSeen).div(subtotal).toDecimalPlaces(2):D(0),part=cumulative.minus(allocated);allocated=cumulative;
 if(d.tasa_iva==null||d.impuesto_id==null)throw fail(409,'Falta impuesto registrado del pedido');const tax=D(d.tasa_iva),divisor=D(1).plus(tax.div(100)),finalGross=gross.minus(part);const base=finalGross.div(divisor).toDecimalPlaces(2),unit=Prisma.Decimal.max(D(d.precio_unitario).div(divisor).toDecimalPlaces(4,Prisma.Decimal.ROUND_UP),base.div(d.cantidad).toDecimalPlaces(4,Prisma.Decimal.ROUND_UP)),netDiscount=unit.times(d.cantidad).minus(base);if(netDiscount.lt(0))throw fail(409,'Redondeo de precio incompatible');
 lines.push({producto_id:d.producto_id,impuesto_id:d.impuesto_id,descripcion:d.nombre_producto,cantidad:d.cantidad,precio_unitario:unit,descuento:netDiscount,base_imponible:base,valor_iva:finalGross.minus(base)});
 }
 if(!grossSeen.eq(subtotal)||!allocated.eq(discount))throw fail(409,'Detalle no coincide con pedido');
 if(D(o.costo_envio).gt(0)){if(o.tasa_iva_envio==null||o.impuesto_envio_id==null)throw fail(409,'Falta impuesto registrado de envío');const base=D(o.costo_envio).div(D(1).plus(D(o.tasa_iva_envio).div(100))).toDecimalPlaces(2);lines.push({impuesto_id:o.impuesto_envio_id,descripcion:'Servicio de entrega',cantidad:1,precio_unitario:base,descuento:0,base_imponible:base,valor_iva:D(o.costo_envio).minus(base)})}
 const net=lines.reduce((s,x)=>s.plus(x.base_imponible),D(0)),iva=lines.reduce((s,x)=>s.plus(x.valor_iva),D(0));if(!net.plus(iva).eq(o.total))throw fail(409,'Totales no conciliados');
 const [invitado]=o.usuario?[]:await tx.$queryRaw`SELECT nombres,apellidos,tipo_identificacion,identificacion FROM pedido_invitado WHERE pedido_id=${pedido_id}`;
 const u=o.usuario||invitado,valid=u&&['CEDULA','RUC','PASAPORTE'].includes(u.tipo_identificacion)&&u.identificacion;const doc=await tx.comprobante.create({data:{pedido_id,tipo:'FACTURA',interno:true,responsable_id:req.user.usuario_id,secuencial:await seq(tx),clave_acceso:key(),ambiente:1,estado_sri:'PENDIENTE',comprador_tipo_id:valid?u.tipo_identificacion:'CONSUMIDOR_FINAL',comprador_identificacion:valid?u.identificacion:'9999999999999',comprador_nombre:valid?u.nombres+' '+u.apellidos:'Consumidor final',subtotal_sin_impuestos:net,total_descuento:discount,valor_iva:iva,total:o.total,comprobante_detalle:{create:lines}}});
 const asiento=await posting(tx,'VENTA',doc.comprobante_id,req.user.usuario_id,'Factura interna '+doc.secuencial,[line('2.1.06',paid,0),line('1.1.08',D(o.total).minus(paid),0),line('4.1.01',0,net),line('2.1.02',0,iva)]);
 return tx.comprobante.update({where:{comprobante_id:doc.comprobante_id},data:{asiento_id:asiento?.asiento_id},include});
 },opts);res.status(201).json(result);
}
export async function list(req,res){const page=Number(req.query.page||1);if(!Number.isInteger(page)||page<1||page>10000)throw fail(400,'Pagina invalida');const where={interno:true,...(req.user.rol?.nombre==='EMPLEADO_VENTAS'?{responsable_id:req.user.usuario_id}:{}),...(req.query.pedido?{pedido_id:id(req.query.pedido)}:{})};const [rows,total]=await Promise.all([prisma.comprobante.findMany({where,include,orderBy:{comprobante_id:'desc'},take:25,skip:(page-1)*25}),prisma.comprobante.count({where})]);res.json({rows,total,page})}
export async function mine(req,res){res.json(await prisma.comprobante.findMany({where:{interno:true,pedido:{usuario_id:req.user.usuario_id}},include:{comprobante_detalle:{include:{impuesto:{select:{nombre:true}}}},pedido:{select:{numero_pedido:true}}},orderBy:{comprobante_id:'desc'},take:100}))}

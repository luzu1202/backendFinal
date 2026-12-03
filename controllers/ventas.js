import {guestData,hashToken} from '../services/invitados.js';
import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
import {Prisma} from '../generated/prisma/client.ts';
import {randomUUID} from 'node:crypto';
import {cashBalance} from './ventas-devoluciones.js';
import {assertAvailability} from '../services/disponibilidad-venta.js';
const D=x=>new Prisma.Decimal(x),opts={isolationLevel:'Serializable',timeout:20000};
const id=x=>{if(!/^[1-9][0-9]{0,17}$/.test(String(x)))throw fail(400,'ID invalido');return BigInt(x)};
const int=x=>{if(!Number.isInteger(x)||x<1||x>2147483647)throw fail(400,'Identificador invalido');return x};
const money=(x,zero=false)=>{if(!/^\d{1,8}(\.\d{1,2})?$/.test(String(x)))throw fail(400,'Monto invalido');const n=D(x);if(!zero&&n.lte(0))throw fail(400,'Monto debe ser positivo');return n};
const text=(x,max)=>{if(typeof x!=='string'||!x.trim()||x.trim().length>max)throw fail(400,'Texto invalido');return x.trim()};
const actor=(tx,user)=>tx.$queryRaw`SELECT set_config('app.usuario_id',${String(user.usuario_id)},true)`;
const details={pedido_invitado:{select:{nombres:true,apellidos:true,telefono:true,metodo_pago:{select:{nombre:true}}}},devolucion_venta:{select:{tipo:true,total:true,nota_credito_id:true}},pedidodetalle:{include:{pedidodetalle_modificador:{include:{opcion_modificador:{select:{nombre:true}}}}}},estado_pedido:true,pago:{include:{metodo_pago:{select:{nombre:true,tipo:true}}}},pedido_estado_historial:{include:{estado_pedido:true},orderBy:{historial_id:'asc'}},mesa:true,usuario:{select:{nombres:true,apellidos:true}}};
const paid=o=>o.pago.filter(p=>p.estado==='APROBADO').reduce((s,p)=>s.plus(p.monto),D(0));
export async function options(req,res){const [productos,mesas,zonas,metodos,cajas,turnos,empleados,repartidores,estados]=await Promise.all([
 prisma.producto.findMany({where:{activo:true,disponible_local:true},select:{producto_id:true,nombre:true,precio:true,tipo:true,producto_grupo_modificador:{include:{grupo_modificador:{include:{opcion_modificador:{where:{activa:true}}}}}}}}),
 prisma.mesa.findMany(),prisma.zona_cobertura.findMany({where:{activa:true}}),prisma.metodo_pago.findMany({where:{activo:true}}),prisma.caja.findMany({where:{activa:true}}),
 prisma.turno_caja.findMany({where:{estado:'ABIERTO'},include:{caja:true}}),prisma.empleado.findMany({where:{estado:'ACTIVO'},select:{empleado_id:true,nombres:true,apellidos:true,cargo:{select:{nombre:true,area:true}}}}),prisma.repartidor.findMany({where:{disponible:true,empleado:{estado:'ACTIVO'}},select:{repartidor_id:true,empleado:{select:{nombres:true,apellidos:true}}}}),prisma.estado_pedido.findMany()
 ]);const cashier=req.user?.rol?.nombre==='EMPLEADO_VENTAS';res.json({productos,mesas,zonas,metodos,cajas,turnos:cashier?turnos.filter(t=>t.empleado_id===req.user.empleado_id):turnos,empleados:cashier?empleados.filter(e=>e.empleado_id===req.user.empleado_id):empleados,repartidores:cashier?[]:repartidores,estados});}
export async function list(req,res){const q=req.query||{},page=Number(q.page||1);if(!Number.isInteger(page)||page<1||page>10000)throw fail(400,'Pagina invalida');const where={};if(q.estado)where.estado_pedido={codigo:String(q.estado)};if(q.canal){if(!['WEB','LOCAL'].includes(q.canal))throw fail(400,'Canal invalido');where.canal=q.canal}if(q.q)where.numero_pedido={contains:String(q.q).slice(0,20),mode:'insensitive'};const [rows,total]=await Promise.all([prisma.pedido.findMany({where,include:details,orderBy:{pedido_id:'desc'},skip:(page-1)*25,take:25}),prisma.pedido.count({where})]);res.json({rows:rows.map(o=>({...o,cobrado:paid(o),saldo:D(o.total).minus(paid(o))})),total,page});}
export async function makeOrder(req,res,local=false,preview=false){
 const b=req.body||{};if(!Array.isArray(b.items)||!b.items.length||b.items.length>50||!(local?['RETIRO','DOMICILIO','MESA']:['RETIRO','DOMICILIO']).includes(b.tipo_servicio))throw fail(400,'Pedido invalido');
 const guest=!local&&!req.user,hash=guest&&!preview?hashToken(b.seguimiento):null;
 const result=await prisma.$transaction(async tx=>{if(req.user)await actor(tx,req.user);
 if(hash){const [prior]=await tx.$queryRaw`SELECT p.numero_pedido,p.tipo_servicio,p.total FROM pedido_invitado i JOIN pedido p USING(pedido_id) WHERE i.token_hash=${hash}`;if(prior)return prior;}
 const contact=guest&&!preview?guestData(b):null;
 if(contact&&!await tx.metodo_pago.findFirst({where:{metodo_id:contact.metodo_id,activo:true}}))throw fail(400,"M?todo no disponible");const items=[],priceLines=[];let subtotal=D(0),shipping=D(0),extra={};
 for(const i of b.items){const producto_id=int(i.producto_id),cantidad=int(i.cantidad);if(cantidad>99)throw fail(400,'Maximo 99 unidades por linea');
 const p=await tx.producto.findFirst({where:{producto_id,activo:true,...(local?{disponible_local:true}:{disponible_web:true})},include:{impuesto:true,producto_grupo_modificador:{include:{grupo_modificador:{include:{opcion_modificador:{where:{activa:true}}}}}}}});if(!p)throw fail(400,'Producto no disponible');
 const choices=i.opciones??[];if(!Array.isArray(choices)||choices.length>50||choices.some(x=>!Number.isInteger(x))||new Set(choices).size!==choices.length)throw fail(400,'Opciones invalidas');
 const modifiers=[];let price=D(p.precio);for(const link of p.producto_grupo_modificador){const g=link.grupo_modificador,selected=g.opcion_modificador.filter(x=>choices.includes(x.opcion_id));if(selected.length<g.min_selecciones||selected.length>g.max_selecciones)throw fail(400,'Seleccione opciones de '+g.nombre+' para '+p.nombre);for(const o of selected){price=price.plus(o.precio_adicional);modifiers.push({opcion_id:o.opcion_id,precio_adicional:o.precio_adicional})}}
 if(modifiers.length!==choices.length)throw fail(400,'Opcion no corresponde al producto');
 priceLines.push({producto_id,categoria_id:p.categoria_id,precio:p.precio,cantidad,bruto:price.times(cantidad),iva:p.impuesto.porcentaje});items.push({producto_id,nombre_producto:p.nombre,cantidad,precio_unitario:price,pedidodetalle_modificador:{create:modifiers}});subtotal=subtotal.plus(price.times(cantidad));
 }
 if(b.tipo_servicio==='DOMICILIO'){const z=await tx.zona_cobertura.findFirst({where:{zona_id:int(b.zona_id),activa:true}});if(!z||subtotal.lt(z.pedido_minimo))throw fail(400,'Zona o pedido minimo invalido');shipping=D(z.costo_envio);extra={zona_id:z.zona_id,direccion_entrega:text(b.direccion_entrega,250)}}
 if(b.tipo_servicio==='MESA'){const mesa_id=int(b.mesa_id);const m=preview?await tx.mesa.count({where:{mesa_id,estado:'LIBRE'}}):(await tx.mesa.updateMany({where:{mesa_id,estado:'LIBRE'},data:{estado:'OCUPADA'}})).count;if(!m)throw fail(409,'Mesa no disponible');extra.mesa_id=mesa_id}
 if(local&&b.turno_caja_id){const turno_caja_id=int(b.turno_caja_id);if(!await tx.turno_caja.findFirst({where:{turno_caja_id,estado:'ABIERTO',...(req.user?.rol?.nombre==='EMPLEADO_VENTAS'?{empleado_id:req.user.empleado_id}:{})}}))throw fail(409,'Turno cerrado o no autorizado');extra.turno_caja_id=turno_caja_id}
 // Verifica productos almacenables, sin descontar hasta EN_PREPARACION.
 const storage=new Map();for(const i of items){const p=await tx.producto.findUnique({where:{producto_id:i.producto_id}});if(p.almacenable)storage.set(p.producto_id,(storage.get(p.producto_id)||0)+i.cantidad);if(p.tipo==='COMBO'){for(const c of await tx.combo_componente.findMany({where:{combo_id:p.producto_id}})){const child=await tx.producto.findUnique({where:{producto_id:c.producto_id}});if(child.almacenable)storage.set(child.producto_id,(storage.get(child.producto_id)||0)+i.cantidad*c.cantidad)}}}
 for(const [producto_id,qty] of storage){const a=await tx.lote_producto.aggregate({where:{producto_id,bodega_id:1,fecha_caducidad:{gte:new Date(new Date().toISOString().slice(0,10)+'T00:00:00Z')}},_sum:{cantidad_actual:true}});if((a._sum.cantidad_actual||0)<qty)throw fail(409,'Producto terminado sin stock vigente')}
 const customer=local?(b.cliente_id?int(b.cliente_id):null):req.user?.usuario_id??null;
 if(local&&customer&&!await tx.usuario.findFirst({where:{usuario_id:customer,activo:true,rol:{nombre:'CLIENTE'}}}))throw fail(400,'Cliente no disponible');
 if(!local&&!req.user&&b.direccion_id)throw fail(400,"Direcci?n guardada requiere sesi?n");
 if(b.tipo_servicio==="DOMICILIO"&&b.referencia_entrega)extra.referencia_entrega=text(b.referencia_entrega,200);
 if(b.direccion_id){const direccion_id=int(b.direccion_id);if(b.tipo_servicio!=='DOMICILIO'||!customer)throw fail(400,'Dirección no válida');const address=await tx.direccion_cliente.findFirst({where:{direccion_id,usuario_id:customer,zona_id:extra.zona_id}});if(!address)throw fail(400,'Dirección no disponible');extra.direccion_id=direccion_id;extra.direccion_entrega=[address.calle_principal,address.calle_secundaria,address.numeracion,address.sector].filter(Boolean).join(' ').slice(0,250);extra.referencia_entrega=address.referencia;}
 await assertAvailability(tx,items);
 const promo=await discount(tx,b,priceLines,subtotal,!preview);
 if(preview){let grossSeen=D(0),allocated=D(0),iva=D(0);for(const x of priceLines){grossSeen=grossSeen.plus(x.bruto);const cumulative=subtotal.gt(0)?D(promo.descuento).times(grossSeen).div(subtotal).toDecimalPlaces(2):D(0),gross=D(x.bruto).minus(cumulative.minus(allocated));allocated=cumulative;iva=iva.plus(gross.minus(gross.div(D(1).plus(D(x.iva).div(100))).toDecimalPlaces(2)));}
 if(shipping.gt(0)){const tax=await tx.impuesto.findFirst({where:{codigo:'IVA15',activo:true}});if(!tax)throw fail(409,'Falta impuesto de envío');iva=iva.plus(shipping.minus(shipping.div(D(1).plus(D(tax.porcentaje).div(100))).toDecimalPlaces(2)))}
 return {disponible:true,subtotal,descuento:promo.descuento,costo_envio:shipping,iva,total:subtotal.plus(shipping).minus(promo.descuento)}}
 const o=await tx.pedido.create({data:{numero_pedido:(local?'POS-':'WEB-')+randomUUID().replaceAll('-','').slice(0,16),usuario_id:customer,responsable_id:local?req.user.usuario_id:null,notas:b.notas?text(b.notas,300):null,canal:local?'LOCAL':'WEB',tipo_servicio:b.tipo_servicio,subtotal,costo_envio:shipping,total:subtotal.plus(shipping).minus(promo.descuento),...promo,...extra,pedidodetalle:{create:items}}});
 if(contact)await tx.$executeRaw`INSERT INTO pedido_invitado(pedido_id,token_hash,nombres,apellidos,telefono,email,tipo_identificacion,identificacion,metodo_id) VALUES(${o.pedido_id},${hash},${contact.nombres},${contact.apellidos},${contact.telefono},${contact.email},${contact.tipo_identificacion},${contact.identificacion},${contact.metodo_id})`;
 return tx.pedido.update({where:{pedido_id:o.pedido_id},data:{numero_pedido:String(o.pedido_id).padStart(6,'0')},include:{pedidodetalle:true,estado_pedido:true}});
 },opts).catch(async error=>{
 if(hash&&(error.code==='P2034'||error.code==='P2002'||['23505','40001'].includes(error.meta?.code)||/serializ|TransactionWriteConflict/i.test(error.message))){
  const [prior]=await prisma.$queryRaw`SELECT p.numero_pedido,p.tipo_servicio,p.total FROM pedido_invitado i JOIN pedido p USING(pedido_id) WHERE i.token_hash=${hash}`;
  if(prior)return prior;
 }
 throw error;
 });res.status(preview?200:201).json(result);
}
export const quoteLocal=(req,res)=>makeOrder(req,res,true,true);
export const quoteWeb=(req,res)=>makeOrder(req,res,false,true);
export const local=(req,res)=>makeOrder(req,res,true);
export const web=(req,res)=>makeOrder(req,res,false);
export async function state(req,res){const pedido_id=id(req.params.id),target=req.body?.estado;
 const result=await prisma.$transaction(async tx=>{await actor(tx,req.user);const o=await tx.pedido.findUnique({where:{pedido_id},include:{estado_pedido:true,pago:true}});if(!o)throw fail(404,'Pedido inexistente');const current=o.estado_pedido.codigo;
 const allowed={PENDIENTE:['CONFIRMADO','CANCELADO'],CONFIRMADO:['EN_PREPARACION','CANCELADO'],EN_PREPARACION:['LISTO'],LISTO:[o.tipo_servicio==='DOMICILIO'?'EN_CAMINO':'ENTREGADO'],EN_CAMINO:['ENTREGADO']}[current]||[];
 if(!allowed.includes(target))throw fail(409,'Transicion no permitida');if(target==='CANCELADO'&&paid(o).gt(0))throw fail(409,'Pedido cobrado: requiere proceso de reembolso');if(target==='ENTREGADO'&&paid(o).lt(o.total))throw fail(409,'Pedido pendiente de cobro');
 if(target==='EN_CAMINO'&&!o.repartidor_id)throw fail(409,'Asigne repartidor');
 const next=await tx.estado_pedido.findUnique({where:{codigo:target}});if(!next)throw fail(400,'Estado invalido');
 const changed=await tx.pedido.updateMany({where:{pedido_id,estado_id:o.estado_id},data:{estado_id:next.estado_id}});if(!changed.count)throw fail(409,'Estado modificado');
 if(target==='CANCELADO'&&o.promocion_id)await tx.promocion.updateMany({where:{promocion_id:o.promocion_id,usos_actuales:{gt:0}},data:{usos_actuales:{decrement:1}}});
 if(o.mesa_id&&['CANCELADO','ENTREGADO'].includes(target)){if(!await tx.pedido.count({where:{mesa_id:o.mesa_id,estado_pedido:{codigo:{notIn:['ENTREGADO','CANCELADO']}}}}))await tx.mesa.updateMany({where:{mesa_id:o.mesa_id,estado:'OCUPADA'},data:{estado:'LIBRE'}})}
 if(o.repartidor_id&&target==='ENTREGADO')await tx.repartidor.update({where:{repartidor_id:o.repartidor_id},data:{disponible:true}});
 return {estado:target};},opts);res.json(result);
}
export async function assign(req,res){const pedido_id=id(req.params.id),repartidor_id=int(req.body?.repartidor_id);const r=await prisma.$transaction(async tx=>{const o=await tx.pedido.findUnique({where:{pedido_id},include:{estado_pedido:true}});if(!o||o.tipo_servicio!=='DOMICILIO'||o.estado_pedido.codigo!=='LISTO'||o.repartidor_id)throw fail(409,'Pedido no disponible para asignacion');const c=await tx.repartidor.updateMany({where:{repartidor_id,disponible:true,empleado:{estado:'ACTIVO'}},data:{disponible:false}});if(!c.count)throw fail(409,'Repartidor no disponible');return tx.pedido.update({where:{pedido_id},data:{repartidor_id}})},opts);res.json(r)}
export async function pay(req,res){const pedido_id=id(req.params.id),b=req.body||{},monto=money(b.monto),metodo_id=int(b.metodo_id),referencia=text(b.referencia,80);
 const row=await prisma.$transaction(async tx=>{await actor(tx,req.user);await tx.$queryRaw`SELECT pedido_id FROM pedido WHERE pedido_id=${pedido_id} FOR UPDATE`;const o=await tx.pedido.findUnique({where:{pedido_id},include:{estado_pedido:true,pago:true}});if(!o||['CANCELADO','ENTREGADO'].includes(o.estado_pedido.codigo)||monto.gt(D(o.total).minus(paid(o))))throw fail(409,'Pedido cerrado o monto supera saldo');
 if(o.pago.some(p=>p.referencia===referencia&&p.estado==='APROBADO'))throw fail(409,'Referencia ya registrada');
 if(req.cobroContable){
  const [wallet]=await tx.$queryRaw`SELECT coalesce(sum(d.debe-d.haber),0) AS saldo
   FROM asiento_detalle d JOIN asiento_contable a USING(asiento_id) JOIN cuenta_contable c USING(cuenta_id)
   LEFT JOIN comprobante f ON a.tipo_origen IN ('VENTA','CREDITO_VENTA') AND f.comprobante_id=a.origen_id
   LEFT JOIN pago p ON a.tipo_origen='COBRO_VENTA' AND p.pago_id=a.origen_id
   LEFT JOIN reembolso_venta r ON a.tipo_origen='REVERSO_COBRO' AND r.reembolso_id=a.origen_id
   LEFT JOIN pago refunded ON refunded.pago_id=r.pago_id
   WHERE a.estado='MAYORIZADO' AND c.codigo='1.1.08' AND coalesce(f.pedido_id,p.pedido_id,refunded.pedido_id)=${pedido_id}`;
  if(monto.gt(wallet.saldo))throw fail(409,'El cobro supera el saldo contable');
 }
 const method=await tx.metodo_pago.findFirst({where:{metodo_id,activo:true}});if(!method)throw fail(400,'Metodo inactivo');
 const turno_caja_id=b.turno_caja_id?int(b.turno_caja_id):o.turno_caja_id;if(method.tipo==='EFECTIVO'&&!turno_caja_id)throw fail(400,'Efectivo requiere turno de caja');
 if(turno_caja_id&&!await tx.turno_caja.findFirst({where:{turno_caja_id,estado:'ABIERTO',...(req.user?.rol?.nombre==='EMPLEADO_VENTAS'?{empleado_id:req.user.empleado_id}:{})}}))throw fail(409,'Turno cerrado');
 if(turno_caja_id){const [locked]=await tx.$queryRaw`SELECT estado FROM turno_caja WHERE turno_caja_id=${turno_caja_id} FOR UPDATE`;if(locked?.estado!=='ABIERTO')throw fail(409,'Turno cerrado')}
 return tx.pago.create({data:{pedido_id,metodo_id,monto,referencia,turno_caja_id,responsable_id:req.user.usuario_id,estado:'APROBADO'}})},opts);res.status(201).json(row);
}
export async function openShift(req,res){const b=req.body||{},caja_id=int(b.caja_id),empleado_id=int(b.empleado_id),monto_apertura=money(b.monto_apertura,true);if(req.user?.rol?.nombre==='EMPLEADO_VENTAS'&&req.user.empleado_id!==empleado_id)throw fail(403,'Solo puede abrir su propio turno');const row=await prisma.$transaction(async tx=>{if(!await tx.caja.findFirst({where:{caja_id,activa:true}})||!await tx.empleado.findFirst({where:{empleado_id,estado:'ACTIVO'}}))throw fail(400,'Caja o empleado inactivo');if(await tx.turno_caja.count({where:{caja_id,estado:'ABIERTO'}}))throw fail(409,'Caja ya abierta');return tx.turno_caja.create({data:{caja_id,empleado_id,monto_apertura}})},opts);res.status(201).json(row)}
export async function shifts(req,res){res.json(await prisma.turno_caja.findMany({where:req.user?.rol?.nombre==='EMPLEADO_VENTAS'?{empleado_id:req.user.empleado_id}:{},include:{caja:true,empleado:{select:{nombres:true,apellidos:true}}},orderBy:{turno_caja_id:'desc'},take:100}));}
export async function closeShift(req,res){const turno_caja_id=int(Number(req.params.id)),monto_cierre_declarado=money(req.body?.monto_cierre_declarado,true);const row=await prisma.$transaction(async tx=>{const t=await tx.turno_caja.findFirst({where:{turno_caja_id,estado:'ABIERTO',...(req.user?.rol?.nombre==='EMPLEADO_VENTAS'?{empleado_id:req.user.empleado_id}:{})}});if(!t)throw fail(409,'Turno cerrado o no autorizado');await tx.$queryRaw`SELECT turno_caja_id FROM turno_caja WHERE turno_caja_id=${turno_caja_id} FOR UPDATE`;const monto_cierre_sistema=await cashBalance(tx,turno_caja_id,t.monto_apertura);if(monto_cierre_sistema.lt(0))throw fail(409,'Caja negativa, revisar movimientos');return tx.turno_caja.update({where:{turno_caja_id},data:{cierre:new Date(),estado:'CERRADO',monto_cierre_declarado,monto_cierre_sistema}})},opts);res.json(row)}

export async function webOptions(req,res){res.json(await prisma.producto.findMany({where:{activo:true,disponible_web:true},select:{producto_id:true,producto_grupo_modificador:{include:{grupo_modificador:{include:{opcion_modificador:{where:{activa:true},select:{opcion_id:true,nombre:true,precio_adicional:true}}}}}}}}))}

const localClock=()=>{const f=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Guayaquil',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'});const parts=Object.fromEntries(f.formatToParts(new Date()).map(x=>[x.type,x.value]));const date=new Date(parts.year+'-'+parts.month+'-'+parts.day+'T00:00:00Z');return {date,weekday:date.getUTCDay()||7,time:parts.hour+':'+parts.minute+':'+parts.second}};
function activePromo(p){const c=localClock();return p.activa&&p.fecha_inicio<=c.date&&(!p.fecha_fin||p.fecha_fin>=c.date)&&(!p.hora_inicio||p.hora_inicio.toISOString().slice(11,19)<=c.time)&&(!p.hora_fin||p.hora_fin.toISOString().slice(11,19)>=c.time)&&(!p.promocion_dia.length||p.promocion_dia.some(x=>x.dia_semana===c.weekday))&&(p.usos_maximos===null||p.usos_actuales<p.usos_maximos)}
export async function promotions(req,res){res.json(await prisma.promocion.findMany({include:{promocion_dia:true,producto:{select:{nombre:true}},categoria:{select:{nombre:true}}},orderBy:{promocion_id:'desc'}}))}
export async function publicPromotions(req,res){const rows=await prisma.promocion.findMany({where:{activa:true},include:{promocion_dia:true}});res.json(rows.filter(activePromo).map(({promocion_id,nombre,codigo,tipo,valor,producto_id,categoria_id,monto_minimo})=>({promocion_id,nombre,codigo,tipo,valor,producto_id,categoria_id,monto_minimo})))}
export async function savePromotion(req,res){const b=req.body||{},nombre=text(b.nombre,80),codigo=b.codigo?text(b.codigo,30).toUpperCase():null,tipo=b.tipo,valor=money(b.valor,true),monto_minimo=money(b.monto_minimo??0,true),producto_id=b.producto_id?int(b.producto_id):null,categoria_id=b.categoria_id?int(b.categoria_id):null;
 if(!['PORCENTAJE','MONTO_FIJO','PRECIO_ESPECIAL'].includes(tipo)||tipo==='PORCENTAJE'&&valor.gt(100)||producto_id&&categoria_id||tipo==='PRECIO_ESPECIAL'&&!producto_id&&!categoria_id||typeof b.activa!=='boolean')throw fail(400,'Promocion invalida');
 const date=x=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(x))throw fail(400,'Fecha invalida');const d=new Date(x+'T00:00:00Z');if(!Number.isFinite(+d)||d.toISOString().slice(0,10)!==x)throw fail(400,'Fecha invalida');return d};
 const fecha_inicio=date(b.fecha_inicio),fecha_fin=b.fecha_fin?date(b.fecha_fin):null;if(fecha_fin&&fecha_fin<fecha_inicio)throw fail(400,'Rango invalido');
 const time=x=>{if(!x)return null;if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(x))throw fail(400,'Hora invalida');return new Date('1970-01-01T'+x+':00Z')};const hora_inicio=time(b.hora_inicio),hora_fin=time(b.hora_fin);if((hora_inicio&&!hora_fin)||(!hora_inicio&&hora_fin)||hora_inicio&&hora_fin<hora_inicio)throw fail(400,'Horario invalido');
 const days=b.dias||[];if(!Array.isArray(days)||new Set(days).size!==days.length||days.some(x=>!Number.isInteger(x)||x<1||x>7))throw fail(400,'Dias invalidos');const usos_maximos=b.usos_maximos?int(b.usos_maximos):null;
 const data={nombre,codigo,tipo,valor,monto_minimo,producto_id,categoria_id,fecha_inicio,fecha_fin,hora_inicio,hora_fin,usos_maximos,activa:b.activa};
 const row=await prisma.$transaction(async tx=>{let p;if(req.method==='PUT'){const promocion_id=int(Number(req.params.id));const prev=await tx.promocion.findUnique({where:{promocion_id}});if(!prev)throw fail(404,'Promocion inexistente');if(usos_maximos&&usos_maximos<prev.usos_actuales)throw fail(400,'Limite inferior a usos registrados');p=await tx.promocion.update({where:{promocion_id},data});await tx.promocion_dia.deleteMany({where:{promocion_id}})}else p=await tx.promocion.create({data});if(days.length)await tx.promocion_dia.createMany({data:days.map(dia_semana=>({promocion_id:p.promocion_id,dia_semana}))});return p},opts);res.status(req.method==='PUT'?200:201).json(row)}
async function discount(tx,b,lines,subtotal,commit=true){if(!b.promocion_id&&!b.codigo_promocion)return {descuento:D(0)};const p=await tx.promocion.findFirst({where:b.codigo_promocion?{codigo:text(b.codigo_promocion,30).toUpperCase()}:{promocion_id:int(b.promocion_id)},include:{promocion_dia:true}});if(!p||!activePromo(p)||subtotal.lt(p.monto_minimo))throw fail(400,'Promocion no vigente o monto minimo insuficiente');const eligible=lines.filter(x=>(!p.producto_id||x.producto_id===p.producto_id)&&(!p.categoria_id||x.categoria_id===p.categoria_id));if(!eligible.length)throw fail(400,'Promocion no aplica a estos productos');
 const base=eligible.reduce((s,x)=>s.plus(D(x.precio).times(x.cantidad)),D(0));let d=p.tipo==='PORCENTAJE'?base.times(p.valor).div(100):p.tipo==='MONTO_FIJO'?D(p.valor):eligible.reduce((s,x)=>s.plus(Prisma.Decimal.max(0,D(x.precio).minus(p.valor)).times(x.cantidad)),D(0));d=Prisma.Decimal.min(base,d).toDecimalPlaces(2);if(d.lte(0))throw fail(400,'Promocion sin descuento aplicable');
 if(commit){const changed=await tx.promocion.updateMany({where:{promocion_id:p.promocion_id,activa:true,usos_actuales:p.usos_actuales},data:{usos_actuales:{increment:1}}});if(!changed.count)throw fail(409,'Promocion modificada');}return {descuento:d,promocion_id:p.promocion_id}}

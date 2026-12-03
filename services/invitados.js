import {createHash} from 'node:crypto';
import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
export function hashToken(token){
 if(typeof token!=='string'||!/^([a-f0-9]{32}){2}$/.test(token))throw fail(400,'Código de seguimiento inválido');
 return createHash('sha256').update(token).digest('hex');
}
export function guestData(body){
 const g=body?.invitado||{};
 const text=(value,max,required=false)=>{
  if(value==null||value===''){if(required)throw fail(400,'Complete los datos de contacto');return null}
  if(typeof value!=='string'||!value.trim()||value.length>max||/[\x00-\x1f]/.test(value))throw fail(400,'Dato de contacto inválido');
  return value.trim();
 };
 const nombres=text(g.nombres,80,true),apellidos=text(g.apellidos,80),telefono=text(g.telefono,25,true),email=text(g.email,120),tipo=text(g.tipo_identificacion,10),identificacion=text(g.identificacion,20);
 if(!/^\+?[\d ()-]+$/.test(telefono)||telefono.replace(/\D/g,'').length<7)throw fail(400,'Teléfono inválido');
 if(email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))throw fail(400,'Correo inválido');
 const patterns={CEDULA:/^\d{10}$/,RUC:/^\d{13}$/,PASAPORTE:/^[A-Za-z0-9]{3,20}$/};
 if((tipo||identificacion)&&(!Object.hasOwn(patterns,tipo)||!identificacion||!patterns[tipo].test(identificacion)||!apellidos))throw fail(400,'Datos de facturación inválidos');
 if(!Number.isSafeInteger(g.metodo_id)||g.metodo_id<1)throw fail(400,'Seleccione un método de pago');
 return {nombres,apellidos,telefono,email,tipo_identificacion:tipo,identificacion,metodo_id:g.metodo_id};
}
export async function tracking(req,res){
 const hash=hashToken(req.body?.seguimiento);
 const [order]=await prisma.$queryRaw`SELECT p.numero_pedido,p.tipo_servicio,p.total,e.codigo AS estado FROM pedido_invitado i JOIN pedido p USING(pedido_id) JOIN estado_pedido e USING(estado_id) WHERE i.token_hash=${hash}`;
 if(!order)throw fail(404,'Pedido no encontrado');
 res.set('Cache-Control','no-store').json(order);
}
export async function paymentMethods(req,res){
 res.json(await prisma.metodo_pago.findMany({where:{activo:true},select:{metodo_id:true,nombre:true,codigo:true,tipo:true},orderBy:{nombre:'asc'}}));
}

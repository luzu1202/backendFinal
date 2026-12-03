import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
import {event,safeIp} from '../middleware/actividad.js';

const safe=u=>({id:u.usuario_id,nombres:u.nombres,apellidos:u.apellidos,email:u.email,
 rol:u.rol.nombre,cambio_clave:u.cambio_clave});
const invalidHash=bcrypt.hashSync('Comparación de credenciales inexistentes',12);
export const strongPassword=password=>typeof password==='string'&&password.length>=12&&Buffer.byteLength(password)<=72;
export async function register(req,res){
 const {nombres,apellidos,email,password}=req.body;
 const rol=await prisma.rol.findUnique({where:{nombre:'CLIENTE'}});
 const u=await prisma.usuario.create({data:{nombres,apellidos,email,password_hash:await bcrypt.hash(password,12),rol_id:rol.rol_id},include:{rol:true}});
 res.status(201).json(safe(u));
}
async function failedLogin(req,u,reason){
 await prisma.$transaction(async tx=>{
  const now=new Date();
  const session=await tx.sesion_usuario.create({data:{usuario_id:u?.usuario_id??null,
   resultado:'FALLIDO',ip:safeIp(req),fin:now,motivo_fin:'FALLIDO'}});
  await event(tx,req,'LOGIN_FALLIDO',{resultado:'FALLIDO',motivo:reason},u||null,session);
 });
}
export async function login(req,res){
 const {email,password}=req.body;
 const u=await prisma.usuario.findUnique({where:{email},include:{rol:true}});
 if(u&&await prisma.sesion_usuario.count({where:{usuario_id:u.usuario_id,resultado:'FALLIDO',
  inicio:{gte:new Date(Date.now()-15*60*1000)}}})>=8){
  await failedLogin(req,u,'LIMITE');
  throw fail(429,'Demasiados intentos. Intente más tarde');
 }
 const matches=await bcrypt.compare(password,u?.password_hash||invalidHash);
 if(!matches||!u?.activo){await failedLogin(req,u,'CREDENCIALES');throw fail(401,'Credenciales inválidas')}
 const result=await prisma.$transaction(async tx=>{
  await tx.$queryRaw`SELECT usuario_id FROM usuario WHERE usuario_id=${u.usuario_id} FOR UPDATE`;
  const current=await tx.usuario.findUnique({where:{usuario_id:u.usuario_id},include:{rol:true}});
  if(!current?.activo||current.password_hash!==u.password_hash)throw fail(401,'Credenciales inválidas');
  const session=await tx.sesion_usuario.create({data:{usuario_id:current.usuario_id,resultado:'EXITO',ip:safeIp(req)}});
  await tx.usuario.update({where:{usuario_id:current.usuario_id},data:{ultimo_acceso:new Date()}});
  await event(tx,req,'LOGIN_EXITO',{resultado:'EXITO'},current,session);
  return {current,session};
 });
 const token=jwt.sign({sid:result.session.sesion_id},process.env.JWT_SECRET,{subject:String(u.usuario_id),expiresIn:'2h',algorithm:'HS256'});
 res.json({token,usuario:safe(result.current)});
}
export async function me(req,res){
 const result=safe(req.user);
 const restricted=['CLIENTE','SUPER_ADMIN'].includes(result.rol)?[]:await prisma.permiso.findMany({
  where:{codigo:{startsWith:'ACL:'},activo:true,rol_permiso:{none:{rol_id:req.user.rol_id}}},
  select:{codigo:true}
 });
 res.json({...result,rutas_restringidas:restricted.map(item=>item.codigo)});
}
export async function logout(req,res){
 await prisma.$transaction(async tx=>{
  const update=await tx.sesion_usuario.updateMany({where:{sesion_id:req.session.sesion_id,fin:null},
   data:{fin:new Date(),motivo_fin:'CIERRE'}});
  if(update.count)await event(tx,req,'LOGOUT',{resultado:'EXITO'});
 });
 res.status(204).end();
}
export async function changePassword(req,res){
 const {actual,nueva}=req.body||{};
 if(typeof actual!=='string'||Buffer.byteLength(actual)>72||!strongPassword(nueva)||actual===nueva)
  throw fail(400,'Use una contraseña nueva de 12 a 72 bytes');
 if(!await bcrypt.compare(actual,req.user.password_hash))throw fail(401,'Contraseña actual inválida');
 const hash=await bcrypt.hash(nueva,12);
 await prisma.$transaction(async tx=>{
  const change=await tx.usuario.updateMany({where:{usuario_id:req.user.usuario_id,password_hash:req.user.password_hash,activo:true},
   data:{password_hash:hash,cambio_clave:false}});
  if(!change.count)throw fail(409,'La cuenta cambió; vuelva a iniciar sesión');
  await tx.sesion_usuario.updateMany({where:{usuario_id:req.user.usuario_id,fin:null},data:{fin:new Date(),motivo_fin:'CAMBIO_CLAVE'}});
  await event(tx,req,'CLAVE_CAMBIADA',{resultado:'EXITO'});
 });
 res.status(204).end();
}

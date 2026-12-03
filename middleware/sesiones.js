import prisma from '../models/prisma.js';
import {describe,event} from './actividad.js';

export const IDLE_MS=30*60*1000;
export const MAX_MS=2*60*60*1000;
export async function expireSessions(where={}){
 const now=new Date();
 const filter={...where,fin:null,resultado:'EXITO',OR:[
  {ultima_actividad:{lte:new Date(+now-IDLE_MS)}},{inicio:{lte:new Date(+now-MAX_MS)}}]};
 return prisma.$transaction(async tx=>{
  const outdated=await tx.sesion_usuario.findMany({where:filter,include:{usuario:{include:{rol:true}}},
   orderBy:{ultima_actividad:'asc'},take:200});
  let count=0;
  for(const session of outdated){
   const reason=+now-+session.inicio>=MAX_MS?'VENCIMIENTO':'INACTIVIDAD';
   const close=await tx.sesion_usuario.updateMany({where:{sesion_id:session.sesion_id,fin:null,
    ultima_actividad:session.ultima_actividad},data:{fin:now,motivo_fin:reason}});
   if(!close.count)continue;
   count++;
   await event(tx,{method:'SYSTEM',originalUrl:'/api/auth/sesiones'},'SESION_EXPIRADA',
    {resultado:'EXITO',motivo:reason},session.usuario,session);
  }
  return count;
 });
}
export async function touchSession(session){

 const result=await prisma.sesion_usuario.updateMany({where:{sesion_id:session.sesion_id,fin:null,
  inicio:{gt:new Date(Date.now()-MAX_MS)},ultima_actividad:{gt:new Date(Date.now()-IDLE_MS)}},data:{ultima_actividad:new Date()}});
 return result.count===1;
}
export const policyCode=(method,path)=>'ACL:'+method+':'+path;
export async function routeAllowed(req,user){
 if(['SUPER_ADMIN','CLIENTE'].includes(user.rol.nombre))return true;
 const {ruta}=describe(req);
 if(!ruta.startsWith('/admin/')&&!ruta.startsWith('/talento/'))return true;
 const policy=await prisma.permiso.findUnique({where:{codigo:policyCode(req.method,ruta)},
  select:{activo:true,rol_permiso:{where:{rol_id:user.rol_id},select:{rol_id:true}}}});
 return !policy || (policy.activo && policy.rol_permiso.length>0);
}

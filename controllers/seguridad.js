import {randomBytes} from 'node:crypto';
import bcrypt from 'bcrypt';
import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';
import {event} from '../middleware/actividad.js';
import {expireSessions,policyCode} from '../middleware/sesiones.js';

const txOptions={isolationLevel:'Serializable',timeout:30000};
const fields={usuario_id:true,nombres:true,apellidos:true,email:true,activo:true,empleado_id:true,
 rol_id:true,cambio_clave:true,ultimo_acceso:true};
const clean=(value,min,max)=>{
 const s=typeof value==='string'?value.trim():'';
 if(s.length<min||s.length>max)throw fail(400,'Verifique los datos requeridos');
 return s;
};
const uuid=value=>typeof value==='string'&&/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(value);
function id(value,big=false){
 if(!/^[1-9]\d{0,18}$/.test(String(value)))throw fail(400,'Identificador inválido');
 const n=BigInt(value);
 if(n>(big?9223372036854775807n:2147483647n))throw fail(400,'Identificador inválido');
 return big?n:Number(n);
}
function pageOf(query){const p=query.pagina?id(query.pagina):1;if(p>10000)throw fail(400,'Página inválida');return p}
const temporary=()=>randomBytes(24).toString('base64url');
const roleMax=32767;
async function role(tx,value){
 const rol_id=id(value);
 if(rol_id>roleMax)throw fail(400,'Rol inválido');
 return tx.rol.findUniqueOrThrow({where:{rol_id}});
}
async function revokeUser(tx,usuario_id,reason){
 return tx.sesion_usuario.updateMany({where:{usuario_id,fin:null,resultado:'EXITO'},
  data:{fin:new Date(),motivo_fin:reason}});
}
async function assignment(tx,usuario_id,rol_id,actor){
 await tx.usuario_rol.updateMany({where:{usuario_id,rol_id:{not:rol_id},activo:true},data:{activo:false}});
 await tx.usuario_rol.upsert({where:{usuario_id_rol_id:{usuario_id,rol_id}},create:{
  usuario_id,rol_id,asignado_por:actor,activo:true},update:{activo:true,asignado_por:actor,asignado_en:new Date()}});
}
export async function metadata(_req,res){
 const [roles,workers,modules]=await Promise.all([
  prisma.rol.findMany({orderBy:{nombre:'asc'}}),
  prisma.empleado.findMany({select:{empleado_id:true,nombres:true,apellidos:true,estado:true},orderBy:{apellidos:'asc'}}),
  prisma.modulo.findMany({where:{activo:true},select:{modulo_id:true,codigo:true,nombre:true},orderBy:{nombre:'asc'}})
 ]);
 res.json({roles,workers,modules});
}
export async function users(req,res){
 const page=pageOf(req.query),term=req.query.q?clean(req.query.q,1,100):null;
 const where=term?{OR:['email','nombres','apellidos'].map(key=>({[key]:{contains:term,mode:'insensitive'}}))}:{};
 const [rows,total]=await prisma.$transaction([
  prisma.usuario.findMany({where,select:fields,orderBy:{usuario_id:'desc'},skip:(page-1)*50,take:50}),
  prisma.usuario.count({where})]);
 res.json({rows,total,page});
}
export async function saveUser(req,res){
 const b=req.body||{},key=req.params.id?id(req.params.id):null,actor=req.user.usuario_id;
 const nombres=clean(b.nombres,1,80),apellidos=clean(b.apellidos,1,80),email=clean(b.email,3,120).toLowerCase();
 const empleado_id=b.empleado_id?id(b.empleado_id):null;
 if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||typeof b.activo!=='boolean')throw fail(400,'Correo o estado inválido');
 const pass=key?null:temporary(),hash=pass?await bcrypt.hash(pass,12):null;
 const row=await prisma.$transaction(async tx=>{
  const targetRole=await role(tx,b.rol_id);
  const old=key?await tx.usuario.findUniqueOrThrow({where:{usuario_id:key},select:fields}):null;
  if(key===actor&&(!b.activo||old.rol_id!==targetRole.rol_id||old.email!==email))
   throw fail(409,'No puede suspenderse, cambiar su propio rol ni modificar su correo desde aquí');
  if(targetRole.nombre==='CLIENTE'&&empleado_id)throw fail(400,'Una cuenta cliente no se vincula a un trabajador');
  if(empleado_id)await tx.empleado.findUniqueOrThrow({where:{empleado_id},select:{empleado_id:true}});
  if(await tx.usuario.findFirst({where:{email:{equals:email,mode:'insensitive'},...(key?{usuario_id:{not:key}}:{})},select:{usuario_id:true}}))
   throw fail(409,'Correo ya registrado');
  const data={nombres,apellidos,email,activo:b.activo,rol_id:targetRole.rol_id,empleado_id};
  const user=key?await tx.usuario.update({where:{usuario_id:key},data:{...data,
   ...(old.email!==email?{email_verificado:false}:{})},select:fields}):
   await tx.usuario.create({data:{...data,password_hash:hash,cambio_clave:true},select:fields});
  await assignment(tx,user.usuario_id,user.rol_id,actor);
  if(old&&(!user.activo||old.rol_id!==user.rol_id||old.empleado_id!==user.empleado_id||old.email!==user.email))
   await revokeUser(tx,user.usuario_id,'ADMIN_CAMBIO');
  await event(tx,req,key?'USUARIO_EDITADO':'USUARIO_CREADO',{resultado:'EXITO',tabla:'usuario',
   registro_id:String(user.usuario_id),rol_objetivo:targetRole.nombre});
  return user;
 },txOptions);
 res.status(key?200:201).json({usuario:row,...(pass?{clave_temporal:pass}:{})});
}
export async function resetUser(req,res){
 const key=id(req.params.id);
 if(key===req.user.usuario_id)throw fail(409,'Use el cambio de contraseña de su propia sesión');
 const pass=temporary(),hash=await bcrypt.hash(pass,12);
 await prisma.$transaction(async tx=>{
  await tx.usuario.update({where:{usuario_id:key},data:{password_hash:hash,cambio_clave:true}});
  const ended=await revokeUser(tx,key,'REINICIO_CLAVE');
  await event(tx,req,'CLAVE_REINICIADA',{resultado:'EXITO',tabla:'usuario',registro_id:String(key),sesiones:ended.count});
 },txOptions);
 res.json({clave_temporal:pass});
}
export async function saveRole(req,res){
 const rol_id=id(req.params.id);
 if(rol_id>roleMax)throw fail(400,'Rol inválido');
 const descripcion=clean(req.body?.descripcion,1,200);
 const result=await prisma.$transaction(async tx=>{
  const row=await tx.rol.update({where:{rol_id},data:{descripcion}});
  await event(tx,req,'ROL_EDITADO',{resultado:'EXITO',tabla:'rol',registro_id:String(rol_id)});
  return row;
 },txOptions);
 res.json(result);
}
export async function permissions(_req,res){
 const rows=await prisma.permiso.findMany({include:{rol_permiso:{select:{rol_id:true}}},
  orderBy:[{modulo_id:'asc'},{codigo:'asc'}]});
 res.json(rows);
}
function roleIds(value){
 if(!Array.isArray(value)||value.length>60)throw fail(400,'Seleccione roles válidos');
 const ids=[...new Set(value.map(x=>id(x)))];
 if(ids.some(x=>x>roleMax))throw fail(400,'Rol inválido');
 return ids;
}
async function grants(tx,permission,ids,actor,req){
 if(await tx.rol.count({where:{rol_id:{in:ids}}})!==ids.length)throw fail(400,'Rol inexistente');
 await tx.rol_permiso.deleteMany({where:{permiso_id:permission.permiso_id,rol_id:{notIn:ids}}});
 if(ids.length)await tx.rol_permiso.createMany({data:ids.map(rol_id=>({rol_id,permiso_id:permission.permiso_id})),skipDuplicates:true});
 await event(tx,req,'PERMISOS_EDITADOS',{resultado:'EXITO',tabla:'permiso',registro_id:String(permission.permiso_id)});
}
export async function configurePermission(req,res){
 const b=req.body||{},ids=roleIds(b.roles),key=req.params.id?id(req.params.id):null;
 const result=await prisma.$transaction(async tx=>{
  let permission;
  if(key)permission=await tx.permiso.findUniqueOrThrow({where:{permiso_id:key}});
  else{
   const modulo_id=id(b.modulo_id),method=clean(b.metodo,3,6),route=clean(b.ruta,4,130);
   if(modulo_id>roleMax||!['GET','POST','PUT','PATCH','DELETE'].includes(method)||
    !/^\/(admin|talento)(?:\/(?:[a-z][a-z\d_-]*|:id))+$/.test(route)||
    route.startsWith('/admin/seguridad'))throw fail(400,'Ruta o método inválido');
   const moduleRow=await tx.modulo.findFirst({where:{modulo_id,activo:true}});
   if(!moduleRow)throw fail(400,'Módulo inexistente');
   permission=await tx.permiso.create({data:{modulo_id,codigo:policyCode(method,route),nombre:clean(b.nombre,2,100),activo:true}});
  }
  await grants(tx,permission,ids,req.user.usuario_id,req);
  return permission;
 },txOptions);
 res.json(result);
}
export async function sessions(req,res){
 const page=pageOf(req.query);
 const filters=req.query.usuario?{usuario_id:id(req.query.usuario)}:{};
 await expireSessions(filters);
 const state=req.query.estado;
 const where={...filters,...(state==='ACTIVA'?{fin:null,resultado:'EXITO'}:state==='CERRADA'?{fin:{not:null},resultado:'EXITO'}:
  state==='FALLIDA'?{resultado:'FALLIDO'}:{})};
 const select={sesion_id:true,usuario_id:true,inicio:true,ultima_actividad:true,fin:true,motivo_fin:true,resultado:true,ip:true};
 const [rows,total]=await prisma.$transaction([
  prisma.sesion_usuario.findMany({where,select,orderBy:{inicio:'desc'},skip:(page-1)*50,take:50}),
  prisma.sesion_usuario.count({where})]);
 res.json({rows,total,page});
}
export async function revokeSession(req,res){
 const key=req.params.id;
 if(!uuid(key)||key===req.session.sesion_id)throw fail(400,'Seleccione otra sesión activa');
 const reason=clean(req.body?.motivo,5,120);
 await prisma.$transaction(async tx=>{
  const row=await tx.sesion_usuario.findUniqueOrThrow({where:{sesion_id:key}});
  const updated=await tx.sesion_usuario.updateMany({where:{sesion_id:key,fin:null,resultado:'EXITO'},
   data:{fin:new Date(),motivo_fin:'REVOCACION'}});
  if(!updated.count)throw fail(409,'La sesión ya terminó');
  await event(tx,req,'SESION_REVOCADA',{resultado:'EXITO',usuario_objetivo:row.usuario_id,
   sesion_objetivo:key,motivo_codigo:reason.length>0?'ADMINISTRATIVA':null});
 },txOptions);
 res.status(204).end();
}

function day(value,until=false){
 const s=clean(value,10,10),d=new Date(s);
 if(!/^\d{4}-\d{2}-\d{2}$/.test(s)||!Number.isFinite(+d)||d.toISOString().slice(0,10)!==s)throw fail(400,'Fecha inválida');
 return new Date(+d+5*3600000+(until?86400000:0));
}
const ident=value=>typeof value==='string'&&/^[a-zA-Z0-9_/:.-]{1,160}$/.test(value)?value:null;
function project(row){
 const d=row.detalle&&typeof row.detalle==='object'?row.detalle:{};
 return {evento_id:row.evento_id,tipo:ident(row.tipo),usuario_id:row.usuario_id,
  empleado_id:Number.isSafeInteger(d.empleado_id)?d.empleado_id:null,rol:ident(d.rol),
  modulo:ident(d.modulo),operacion:ident(d.operacion),ruta:ident(d.ruta),
  tabla:ident(d.tabla),registro_id:/^\d{1,19}$/.test(String(d.registro_id))?String(d.registro_id):null,
  resultado:ident(d.resultado),estado_http:Number.isSafeInteger(d.estado_http)?d.estado_http:null,
  sesion_id:row.sesion_id,ip:row.ip,fecha:row.fecha,solicitud_id:uuid(d.solicitud_id)?d.solicitud_id:null};
}
const sql=Prisma.sql;
export async function activity(req,res){
 const q=req.query,page=pageOf(q),exporting=q.exportar==='1',limit=exporting?5001:50;
 const conditions=sql`WHERE true ${q.usuario?sql`AND usuario_id=${id(q.usuario)}`:Prisma.empty}
  ${q.empleado?sql`AND detalle->>'empleado_id'=${String(id(q.empleado))}`:Prisma.empty}
  ${q.rol?sql`AND detalle->>'rol'=${clean(q.rol,1,40)}`:Prisma.empty}
  ${q.modulo?sql`AND detalle->>'modulo'=${clean(q.modulo,1,40)}`:Prisma.empty}
  ${q.operacion?sql`AND (detalle->>'operacion'=${clean(q.operacion,1,40)} OR tipo=${clean(q.operacion,1,40)})`:Prisma.empty}
  ${q.resultado?sql`AND detalle->>'resultado'=${clean(q.resultado,1,12)}`:Prisma.empty}
  ${q.desde?sql`AND fecha>=${day(q.desde)}`:Prisma.empty}${q.hasta?sql`AND fecha<${day(q.hasta,true)}`:Prisma.empty}`;
 const [rows,[total]]=await prisma.$transaction([
  prisma.$queryRaw(sql`SELECT evento_id,tipo,usuario_id,sesion_id,detalle,ip,fecha FROM log_evento ${conditions}
   ORDER BY fecha DESC,evento_id DESC LIMIT ${limit} OFFSET ${exporting?0:(page-1)*limit}`),
  prisma.$queryRaw(sql`SELECT count(*)::int AS total FROM log_evento ${conditions}`)]);
 if(exporting&&rows.length>5000)throw fail(400,'Reduzca el rango: máximo 5000 actividades');
 res.json({rows:rows.map(project),total:total.total,page});
}
export async function activityDetail(req,res){
 const eventRow=await prisma.log_evento.findUniqueOrThrow({where:{evento_id:id(req.params.id,true)}});
 const row=project(eventRow);
 const changes=row.solicitud_id?await prisma.$queryRaw`
  SELECT tabla,registro_id,accion,fecha,
   fn_erp_proyeccion_auditoria(datos_anteriores) AS antes,
   fn_erp_proyeccion_auditoria(datos_nuevos) AS despues
  FROM auditoria_cambio WHERE datos_nuevos->>'solicitud_id'=${row.solicitud_id}
  ORDER BY auditoria_id LIMIT 200`:[];
 res.json({...row,cambios:changes});
}

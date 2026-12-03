import {isIP} from 'node:net';
import prisma from '../models/prisma.js';
import {requestContext} from './contexto.js';

const groups={compras:'COMPRAS',inventario:'INVENTARIOS',inventarios:'INVENTARIOS',ventas:'VENTAS',
 talento:'TALENTO_HUMANO',nomina:'TALENTO_HUMANO',contabilidad:'CONTABILIDAD',seguridad:'SEGURIDAD'};
const roleModule={ADMIN_COMPRAS:'COMPRAS',ADMIN_INVENTARIO:'INVENTARIOS',ADMIN_VENTAS:'VENTAS',
 EMPLEADO_VENTAS:'VENTAS',ADMIN_TALENTO_HUMANO:'TALENTO_HUMANO',EMPLEADO_TALENTO_HUMANO:'TALENTO_HUMANO',
 ADMIN_CONTABILIDAD:'CONTABILIDAD'};
export function describe(req){
 const segments=(req.originalUrl||'').split('?')[0].split('/').slice(2).filter(Boolean).map(value=>{
  try{return decodeURIComponent(value).toLowerCase()}catch{return '_'}
 });
 const first=segments[0]||'',second=segments[1]||'';
 const raw=first==='admin'?second:first;
 const area=groups[raw]||roleModule[req.user?.rol?.nombre]||
  (raw==='productos'?'INVENTARIOS':raw==='pedidos'?'VENTAS':raw==='auth'?'SEGURIDAD':'ERP');
 const keys=segments.filter(x=>/^\d{1,19}$/.test(x));
 const normal=segments.map(x=>/^\d+$/.test(x)||/^[0-9a-f-]{36}$/i.test(x)?':id':
  /^[a-z][a-z_0-9-]{0,45}$/.test(x)?x:'_');
 const end=normal.at(-1)||'';
 const operation=({aprobar:'APROBACION',mayorizar:'MAYORIZACION',anular:'ANULACION',cerrar:'CIERRE',
  revertir:'REVERSION',pagar:'PAGO',liquidacion:'LIQUIDACION',conciliar:'CONCILIACION',revocar:'REVOCACION'})[end]||
  ({GET:'CONSULTA',POST:'REGISTRO',PUT:'MODIFICACION',PATCH:'MODIFICACION',DELETE:'ELIMINACION'})[req.method]||'SOLICITUD';
 const resource=(first==='admin'?normal[2]:normal[1])||raw;
 const subject=first==='admin'&&['catalog','erp','tablas'].includes(raw)?resource:null;
 return {modulo:area,operacion:operation,ruta:'/'+normal.join('/'),recurso:resource,tabla:subject,
  registro_id:keys.at(-1)??null,metodo:req.method};
}
export const safeIp=req=>typeof req.ip==='string'&&isIP(req.ip)?req.ip:null;
export function event(tx,req,tipo,extra={},user=req.user,session=req.session){
 const scope=requestContext.getStore();
 return tx.log_evento.create({data:{tipo,usuario_id:user?.usuario_id??null,sesion_id:session?.sesion_id??null,
  ip:safeIp(req),detalle:{...describe(req),empleado_id:user?.empleado_id??null,rol:user?.rol?.nombre??null,
  solicitud_id:req.auditRequestId??scope?.requestId??null,...extra}}});
}
export function auditResponse(req,res,next){
 res.once('finish',()=>{
  const path=(req.originalUrl||'').split('?')[0];
  if(path==='/api/auth/login'&&[400,429].includes(res.statusCode)){
   event(prisma,req,'LOGIN_RECHAZADO',{resultado:'FALLIDO',estado_http:res.statusCode}).catch(err=>console.error('auditoria',err.code||err.name));
   return;
  }
  const role=req.user?.rol?.nombre;
  if(!role||role==='CLIENTE'||!['GET','POST','PUT','PATCH','DELETE'].includes(req.method)||
     path.startsWith('/api/auth/')||path==='/api/admin/seguridad/actividad')return;
  event(prisma,req,'ACTIVIDAD_ERP',{resultado:res.statusCode<400?'EXITO':'FALLIDO',estado_http:res.statusCode})
   .catch(err=>console.error('auditoria',err.code||err.name));
 });
 next();
}

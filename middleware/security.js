import jwt from 'jsonwebtoken';
import prisma from '../models/prisma.js';
import {validationResult} from 'express-validator';
import {expireSessions,touchSession,routeAllowed,IDLE_MS,MAX_MS} from './sesiones.js';
export const fail=(status,message)=>Object.assign(new Error(message),{status});
export function validate(req,res,next){const e=validationResult(req);if(!e.isEmpty())return res.status(400).json({error:'Datos invalidos',details:e.array().map(({path,msg})=>({path,msg}))});next();}
export async function auth(req,res,next){
 const token=req.headers.authorization?.match(/^Bearer (.+)$/)?.[1]||'';
 let claims;
 try{claims=jwt.verify(token,process.env.JWT_SECRET,{algorithms:['HS256'],ignoreExpiration:true})}
 catch{throw fail(401,'Token inválido o expirado')}
 const subject=Number(claims?.sub);
 if(typeof claims!=='object'||!Number.isSafeInteger(subject)||subject<1||
  !/^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(String(claims.sid))||!Number.isInteger(claims.exp))
  throw fail(401,'Token inválido');
 const session=await prisma.sesion_usuario.findFirst({where:{
  sesion_id:claims.sid,usuario_id:subject,fin:null,resultado:'EXITO'},include:{usuario:{include:{rol:true}}}});
 if(!session?.usuario?.activo)throw fail(401,'Sesión inválida');
 req.user=session.usuario;req.session=session;
 if(Date.now()>=claims.exp*1000||Date.now()-+session.inicio>=MAX_MS||Date.now()-+session.ultima_actividad>=IDLE_MS){
  await expireSessions({sesion_id:claims.sid});
  throw fail(401,'Sesión expirada');
 }
 if(!await touchSession(session))throw fail(401,'Sesión inválida');
 const path=(req.originalUrl||'').split('?')[0];
 if(req.user.cambio_clave&&!['/api/auth/cambiar-clave','/api/auth/me','/api/auth/logout'].includes(path))
  throw fail(403,'Cambie la contraseña temporal antes de continuar');
 if(!await routeAllowed(req,req.user))throw fail(403,'Operación sin permiso');
 next();
}
export function admin(req,res,next){if(req.user.rol.nombre!=='SUPER_ADMIN')return next(fail(403,'Acceso denegado'));next();}
export function errors(err,req,res,next){if(res.headersSent)return next(err);const conflict=err.code==='P2034'||['40001','40P01'].includes(err.meta?.code)||/TransactionWriteConflict|could not serialize access/i.test(err.message||'');const status=(Number.isInteger(err.status)&&err.status>=400&&err.status<=599?err.status:null)||(conflict?409:null)||({P2002:409,P2003:400,P2004:409,P2025:404}[err.code])||500;if(status===500)console.error(err.code||err.name);res.status(status).json({error:status===500?'Error interno':err.status?err.message:conflict?'Operación simultánea; actualice e intente de nuevo':'Operacion no disponible'});}
export const moduleRoles={ADMIN_COMPRAS:'proveedor orden_compra orden_compra_detalle recepcion recepcion_detalle devolucion_proveedor devolucion_proveedor_detalle cuenta_por_pagar pago_proveedor nota_credito_proveedor orden_compra_presentacion aplicacion_credito_proveedor',ADMIN_INVENTARIO:'insumo unidad_medida stock_insumo lote_insumo kardex_movimiento merma receta receta_detalle categoria producto etiqueta producto_etiqueta combo_componente grupo_modificador opcion_modificador producto_grupo_modificador insumo_presentacion receta_detalle_presentacion reserva_lote fraccionamiento lote_producto produccion_consumo movimiento_producto ajuste_inventario',EMPLEADO_VENTAS:'pedido pedidodetalle pedidodetalle_modificador pedido_estado_historial estado_pedido mesa pago metodo_pago caja turno_caja',ADMIN_VENTAS:'pedido pedidodetalle pedidodetalle_modificador pedido_estado_historial estado_pedido carrito carrito_item carrito_item_opcion direccion_cliente zona_cobertura repartidor mesa pago metodo_pago caja turno_caja propina promocion promocion_dia',ADMIN_TALENTO_HUMANO:'empleado cargo contrato asistencia turno horario_empleado periodo_nomina rol_pago rol_pago_detalle rubro_nomina',ADMIN_CONTABILIDAD:'cuenta_contable asiento_contable asiento_detalle comprobante comprobante_detalle cuenta_bancaria movimiento_bancario conciliacion categoria_gasto gasto_operativo impuesto'};
export function canTable(user,name){return user.rol.nombre==='SUPER_ADMIN'||(moduleRoles[user.rol.nombre]||'').split(' ').includes(name);}
export function erpAdmin(req,res,next){if(req.user.rol.nombre!=='SUPER_ADMIN'&&!Object.hasOwn(moduleRoles,req.user.rol.nombre))return next(fail(403,'Acceso denegado'));next();}
export const tableAccess=name=>(req,res,next)=>canTable(req.user,name||req.params.table)?next():next(fail(403,'Modulo no autorizado'));
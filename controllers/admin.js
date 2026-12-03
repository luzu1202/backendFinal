import prisma from '../models/prisma.js';
import {fail,canTable} from '../middleware/security.js';
import {Prisma} from '../generated/prisma/client.ts';
export const models=Object.keys(Prisma.ModelName).filter(name=>!['pedido_invitado','talento_asistencia_auditoria','talento_parametro_nomina','nomina_novedad','nomina_beneficio_empleado','periodo_contable'].includes(name)).sort();
const sensitive=/sesion_id|password|hash|token|secreto|secret|clave|identificacion|telefono|email|direccion|cuenta|salario|ip$|user_agent|detalle|notas|referencia|nombre|apellido/i;
export function tables(req,res){res.json(models.filter(name=>canTable(req.user,name)));}
export async function records(req,res){return readTable(req.params.table,res);}
export async function readTable(name,res){if(!models.includes(name))throw fail(404,'Tabla no disponible');const fields=Prisma[name[0].toUpperCase()+name.slice(1)+'ScalarFieldEnum'];const select=Object.fromEntries(Object.keys(fields||{}).filter(k=>!sensitive.test(k)&&(/_id$|^id$|^activo$|^activa$|^estado$|^creado_en$|^actualizado_en$|^codigo$|^tipo$|^cantidad$|^total$|^precio$|^stock$/.test(k))).map(k=>[k,true]));if(!Object.keys(select).length)return res.json([]);res.json(await prisma[name].findMany({select,take:100}));}
export async function products(req,res){res.json(await prisma.producto.findMany({orderBy:{producto_id:'asc'}}));}
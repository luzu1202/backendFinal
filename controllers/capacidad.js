import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';
const D=x=>new Prisma.Decimal(x);
const need=(d,r)=>D(d.cantidad).div(r.rendimiento).div(D(1).minus(D(d.merma_pct).div(100)));
export async function capacity(req,res){
 const b=req.body||{},plan=b.plan||[];if(!Array.isArray(plan)||plan.length>100)throw fail(400,'Plan invalido');
 const warehouse=1;
 const now=new Date(new Date().toISOString().slice(0,10)+'T00:00:00Z'),soon=new Date(now);soon.setUTCDate(soon.getUTCDate()+7);
 const [recipes,lots]=await prisma.$transaction([prisma.receta.findMany({where:{activa:true},include:{producto:{select:{nombre:true,activo:true}},opcion_modificador:{select:{nombre:true,activa:true}},receta_detalle:{include:{insumo:{include:{unidad_medida:true}}}}}}),prisma.lote_insumo.findMany({where:{cantidad_actual:{gt:0},bloqueado:false,fecha_ingreso:{lte:now},fecha_caducidad:{gte:now},bodega:{activa:true},insumo:{activo:true},...(warehouse?{bodega_id:warehouse}:{})},orderBy:[{fecha_caducidad:'asc'},{lote_id:'asc'}]})],{isolationLevel:'RepeatableRead'});
 res.json(evaluateCapacity(recipes,lots,plan,soon));
}
export function evaluateCapacity(recipes,lots,plan,soon){
 const by=new Map();for(const raw of lots){const l={...raw,cantidad_actual:D(raw.cantidad_actual).minus(raw.reservado)};if(l.cantidad_actual.lte(0))continue;if(!by.has(l.insumo_id))by.set(l.insumo_id,[]);by.get(l.insumo_id).push(l);}
 const capacity=recipes.filter(r=>(r.producto?.activo||r.opcion_modificador?.activa)&&r.receta_detalle.length&&r.receta_detalle.every(d=>d.insumo.activo&&D(d.merma_pct).lt(100))).map(r=>{
 const ingredients=r.receta_detalle.map(d=>{const q=need(d,r),ls=by.get(d.insumo_id)||[],available=ls.reduce((a,l)=>a.plus(l.cantidad_actual),D(0));return {insumo_id:d.insumo_id,nombre:d.insumo.nombre,unidad:d.insumo.unidad_medida.codigo,por_porcion:q,disponible:available,capacidad:available.div(q).floor().toNumber(),lotes:ls.map(l=>({lote_id:l.lote_id,codigo:l.codigo_lote,caducidad:l.fecha_caducidad,cantidad:l.cantidad_actual,capacidad:D(l.cantidad_actual).div(q).floor().toNumber()})),proximo:ls.some(l=>l.fecha_caducidad<=soon)};});
 const total=Math.min(...ingredients.map(i=>i.capacidad));return {receta_id:r.receta_id,nombre:r.producto?.nombre||r.opcion_modificador?.nombre,capacidad:total,limitantes:ingredients.filter(i=>i.capacidad===total).map(i=>i.nombre),recomendado:total>0&&ingredients.some(i=>i.proximo),ingredientes:ingredients};
 });
 const demand=new Map();for(const x of plan){if(!Number.isInteger(x.receta_id)||!Number.isInteger(x.porciones)||x.porciones<1||x.porciones>10000)throw fail(400,'Cantidad del plan invalida');const r=capacity.find(y=>y.receta_id===x.receta_id);if(!r)throw fail(400,'Receta no disponible');for(const d of r.ingredientes)demand.set(d.insumo_id,(demand.get(d.insumo_id)||D(0)).plus(D(d.por_porcion).times(x.porciones).toDecimalPlaces(3,Prisma.Decimal.ROUND_UP)));}
 const requirements=[...demand].map(([insumo_id,q])=>{const ls=by.get(insumo_id)||[],available=ls.reduce((a,l)=>a.plus(l.cantidad_actual),D(0));let remain=q;const asignacion=[];for(const l of ls){if(remain.lte(0))break;const take=Prisma.Decimal.min(remain,l.cantidad_actual);asignacion.push({lote_id:l.lote_id,codigo:l.codigo_lote,antes:l.cantidad_actual,usar:take,despues:D(l.cantidad_actual).minus(take)});remain=remain.minus(take);}return {insumo_id,requerido:q,disponible:available,faltante:Prisma.Decimal.max(0,q.minus(available)),asignacion};});
 return {recetas:capacity,plan:{factible:requirements.every(x=>D(x.faltante).eq(0)),requerimientos:requirements}};
}

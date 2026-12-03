import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
const include={categoria:true,impuesto:true};
const visible={activo:true,disponible_web:true};
const day=()=>new Date(new Date().toISOString().slice(0,10)+'T00:00:00Z');
async function vigente(rows){const ids=rows.filter(p=>p.almacenable).map(p=>p.producto_id);if(!ids.length)return rows;const sums=await prisma.lote_producto.groupBy({by:['producto_id'],where:{producto_id:{in:ids},bodega_id:1,fecha_caducidad:{gte:day()}},_sum:{cantidad_actual:true}});return rows.map(p=>p.almacenable?{...p,stock:sums.find(x=>x.producto_id===p.producto_id)?._sum.cantidad_actual||0}:p);}
export async function list(req,res){res.json(await vigente(await prisma.producto.findMany({where:visible,include,orderBy:{producto_id:'asc'}})));}
export async function one(req,res){const p=await prisma.producto.findFirst({where:{producto_id:Number(req.params.id),...visible},include});if(!p)throw fail(404,'Producto no encontrado');res.json((await vigente([p]))[0]);}
const fields=['categoria_id','impuesto_id','sku','nombre','slug','descripcion','tipo','precio','stock','imagen_url','disponible_web','disponible_local','activo'];
const data=b=>{const d=Object.fromEntries(fields.filter(k=>b[k]!==undefined).map(k=>[k,b[k]]));if(d.imagen_url==="")d.imagen_url=null;if(d.imagen_url){let u;try{u=new URL(d.imagen_url);}catch{throw fail(400,"URL de imagen invalida");}if(u.protocol!=="https:"||!["images.unsplash.com","images.pexels.com"].includes(u.hostname)||u.username||u.password)throw fail(400,"Usa una imagen HTTPS de Unsplash o Pexels");}return d;};
export async function create(req,res){
const d=data(req.body);
const result=await prisma.$transaction(async tx=>{
await tx.$queryRaw`SELECT pg_advisory_xact_lock(731902)::text AS locked`;
const category=await tx.categoria.findUnique({where:{categoria_id:d.categoria_id}});
if(!category)throw fail(400,'Categoria invalida');
const prefix=({'hamburguesas':'HAM','acompanamientos':'ACO','alitas':'ALI','bebidas':'BEB','postres-malteadas':'POS','combos-promos':'CMB'})[category.slug]||'CAT'+category.categoria_id;
const rows=await tx.producto.findMany({where:{sku:{startsWith:prefix+'-'}},select:{sku:true}});
let n=0;for(const {sku} of rows){const suffix=sku.slice(prefix.length+1);if(/^\d+$/.test(suffix))n=Math.max(n,Number(suffix));}
d.sku=prefix+'-'+String(n+1).padStart(3,'0');
return tx.producto.create({data:d});
});res.status(201).json(result);}
export async function update(req,res){const producto_id=Number(req.params.id),d=data(req.body),p=await prisma.producto.findUnique({where:{producto_id}});if(p?.almacenable&&d.stock!==undefined){if(d.stock!==p.stock)throw fail(409,'Stock de producto terminado se gestiona por lotes');delete d.stock;}res.json(await prisma.producto.update({where:{producto_id},data:d}));}
export async function remove(req,res){await prisma.producto.update({where:{producto_id:Number(req.params.id)},data:{activo:false}});res.status(204).end();}
export async function catalogs(req,res){res.json({categorias:await prisma.categoria.findMany({where:{activa:true}}),impuestos:await prisma.impuesto.findMany({where:{activo:true}}),zonas:await prisma.zona_cobertura.findMany({where:{activa:true}})});}
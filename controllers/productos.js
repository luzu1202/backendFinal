import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
const include={categoria:true,impuesto:true};
const visible={activo:true,disponible_web:true};
export async function list(req,res){res.json(await prisma.producto.findMany({where:visible,include,orderBy:{producto_id:'asc'}}));}
export async function one(req,res){const p=await prisma.producto.findFirst({where:{producto_id:Number(req.params.id),...visible},include});if(!p)throw fail(404,'Producto no encontrado');res.json(p);}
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
export async function update(req,res){res.json(await prisma.producto.update({where:{producto_id:Number(req.params.id)},data:data(req.body)}));}
export async function remove(req,res){await prisma.producto.update({where:{producto_id:Number(req.params.id)},data:{activo:false}});res.status(204).end();}
export async function catalogs(req,res){res.json({categorias:await prisma.categoria.findMany({where:{activa:true}}),impuestos:await prisma.impuesto.findMany({where:{activo:true}}),zonas:await prisma.zona_cobertura.findMany({where:{activa:true}})});}
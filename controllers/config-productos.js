import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
const int=(v,min=1,max=2147483647)=>{if(!Number.isInteger(v)||v<min||v>max)throw fail(400,'Numero invalido');return v;};
const str=v=>{if(typeof v!=='string'||!v.trim()||v.trim().length>60)throw fail(400,'Nombre invalido');return v.trim();};
const unique=(arr,key)=>{if(!Array.isArray(arr)||arr.length>100||new Set(arr.map(x=>x[key])).size!==arr.length)throw fail(400,'Detalle repetido o invalido');return arr;};
const txOpts={isolationLevel:'Serializable',timeout:20000};
export async function overview(req,res){const [productos,etiquetas,grupos,combos,asignaciones,tags]=await Promise.all([prisma.producto.findMany({where:{activo:true},select:{producto_id:true,nombre:true,tipo:true}}),prisma.etiqueta.findMany(),prisma.grupo_modificador.findMany({include:{opcion_modificador:true}}),prisma.combo_componente.findMany(),prisma.producto_grupo_modificador.findMany(),prisma.producto_etiqueta.findMany()]);res.json({productos,etiquetas,grupos,combos,asignaciones,tags});}
export async function saveProductConfig(req,res){
 const producto_id=int(Number(req.params.id)),b=req.body||{},tags=unique((b.etiquetas||[]).map(etiqueta_id=>({etiqueta_id})),'etiqueta_id').map(x=>({etiqueta_id:int(x.etiqueta_id),producto_id})),groups=unique(b.grupos||[],'grupo_id').map(x=>({grupo_id:int(x.grupo_id),orden:int(x.orden??0,0,32767),producto_id})),parts=unique(b.componentes||[],'producto_id').map(x=>({producto_id:int(x.producto_id),cantidad:int(x.cantidad,1,32767),combo_id:producto_id}));
 await prisma.$transaction(async tx=>{const p=await tx.producto.findUnique({where:{producto_id}});if(!p)throw fail(404,'Producto inexistente');
 if((p.tipo==='COMBO'&&!parts.length)||(p.tipo!=='COMBO'&&parts.length)||parts.some(x=>x.producto_id===producto_id))throw fail(400,'Componentes de combo invalidos');
 if(parts.length&&await tx.producto.count({where:{producto_id:{in:parts.map(x=>x.producto_id)},tipo:'SIMPLE',activo:true}})!==parts.length)throw fail(400,'Solo componentes simples activos');
 await tx.producto_etiqueta.deleteMany({where:{producto_id}});if(tags.length)await tx.producto_etiqueta.createMany({data:tags});
 await tx.producto_grupo_modificador.deleteMany({where:{producto_id}});if(groups.length)await tx.producto_grupo_modificador.createMany({data:groups});
 await tx.combo_componente.deleteMany({where:{combo_id:producto_id}});if(parts.length)await tx.combo_componente.createMany({data:parts});
 },txOpts);res.json({ok:true});
}
export async function saveGroup(req,res){
 const b=req.body||{},nombre=str(b.nombre),tipo_seleccion=b.tipo_seleccion,min_selecciones=int(b.min_selecciones,0,100),max_selecciones=int(b.max_selecciones,1,100);
 if(!['UNICA','MULTIPLE'].includes(tipo_seleccion)||min_selecciones>max_selecciones||(tipo_seleccion==='UNICA'&&max_selecciones!==1))throw fail(400,'Reglas de seleccion invalidas');
 if(!Array.isArray(b.opciones)||!b.opciones.length||b.opciones.length>100)throw fail(400,'Opciones invalidas');
 const options=b.opciones.map(x=>{const nombre=str(x.nombre),precio_adicional=Number(x.precio_adicional);if(!Number.isFinite(precio_adicional)||precio_adicional<0||precio_adicional>99999999||typeof x.activa!=='boolean')throw fail(400,'Opcion invalida');return {opcion_id:x.opcion_id?int(x.opcion_id):null,nombre,precio_adicional,activa:x.activa};});
 if(new Set(options.map(x=>x.nombre)).size!==options.length||options.filter(x=>x.activa).length<min_selecciones)throw fail(400,'Opciones repetidas o insuficientes');
 const g=await prisma.$transaction(async tx=>{const data={nombre,tipo_seleccion,min_selecciones,max_selecciones};const group=req.method==='PUT'?await tx.grupo_modificador.update({where:{grupo_id:int(Number(req.params.id))},data}):await tx.grupo_modificador.create({data});const keep=[];
 for(const x of options){const {opcion_id,...d}=x;if(opcion_id){const u=await tx.opcion_modificador.updateMany({where:{opcion_id,grupo_id:group.grupo_id},data:d});if(u.count!==1)throw fail(400,'Opcion no pertenece a grupo');keep.push(opcion_id);}else{const n=await tx.opcion_modificador.create({data:{...d,grupo_id:group.grupo_id}});keep.push(n.opcion_id);}}
 await tx.opcion_modificador.updateMany({where:{grupo_id:group.grupo_id,opcion_id:{notIn:keep}},data:{activa:false}});
 return tx.grupo_modificador.findUnique({where:{grupo_id:group.grupo_id},include:{opcion_modificador:true}});},txOpts);res.status(req.method==='POST'?201:200).json(g);
}

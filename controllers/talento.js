import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
export const sections=['empleado','cargo','contrato','turno','horario_empleado','asistencia'];
const specs={
 empleado:{key:'empleado_id',fields:{cargo_id:'id',cedula:'cedula',nombres:80,apellidos:80,email:'?email',telefono:'?phone',fecha_ingreso:'date',fecha_salida:'?date',fecha_nacimiento:'?date',estado:['ACTIVO','VACACIONES','SUSPENDIDO','RETIRADO']},include:{cargo:{select:{nombre:true}},usuario:{select:{usuario_id:true}}}},
 cargo:{key:'cargo_id',fields:{nombre:50,area:['ADMINISTRATIVA','COCINA','SERVICIO','LOGISTICA'],salario_referencial:'money',activo:'bool'}},
 contrato:{key:'contrato_id',fields:{empleado_id:'id',tipo:['INDEFINIDO','PLAZO_FIJO','EVENTUAL','PRACTICAS'],fecha_inicio:'date',fecha_fin:'?date',salario_base:'money',horas_semana:'id'}},
 turno:{key:'turno_id',fields:{nombre:40,hora_inicio:'time',hora_fin:'time'}},
 horario_empleado:{key:'horario_id',fields:{empleado_id:'id',turno_id:'id',dia_semana:'id',vigente_desde:'date',vigente_hasta:'?date'}},
 asistencia:{key:'asistencia_id',fields:{empleado_id:'id',turno_id:'id',fecha:'date',hora_entrada:'?datetime',hora_salida:'?datetime',estado:['PRESENTE','ATRASO','FALTA','PERMISO'],justificacion:'?reason'}}
};
const dayMs=86400000;
function date(v){if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(v))throw fail(400,'Fecha inválida');const d=new Date(v+'T00:00:00Z');if(!Number.isFinite(+d)||d.toISOString().slice(0,10)!==v)throw fail(400,'Fecha inválida');return d}
function parse(v,type){
 if(typeof type==='string'&&type.startsWith('?'))return v==null||v===''?null:parse(v,type.slice(1));
 if(Array.isArray(type)){if(!type.includes(v))throw fail(400,'Opción inválida');return v}
 if(type==='id'){const n=Number(v);if(!Number.isSafeInteger(n)||n<1||n>2147483647)throw fail(400,'Identificador inválido');return n}
 if(type==='bool'){if(typeof v!=='boolean')throw fail(400,'Estado inv?lido');return v}
 if(type==='date')return date(v);
 if(type==='time'){if(!/^([01]\d|2[0-3]):[0-5]\d$/.test(v))throw fail(400,'Hora inválida');return new Date('1970-01-01T'+v+':00Z')}
 if(type==='datetime'){if(typeof v!=='string'||!/^\d{4}-\d{2}-\d{2}T([01]\d|2[0-3]):[0-5]\d$/.test(v))throw fail(400,'Fecha y hora inválidas');date(v.slice(0,10));return new Date(v+':00-05:00')}
 if(type==='money'){if(!/^\d{1,8}(\.\d{1,2})?$/.test(String(v)))throw fail(400,'Importe inválido');return String(v)}
 const rules={cedula:/^\d{10}$/,email:/^[^\s@]+@[^\s@]+\.[^\s@]+$/,phone:/^\+?[\d ()-]{7,20}$/};
 const cap=typeof type==='number'?type:({cedula:10,email:120,phone:20,reason:200}[type]);
 if(typeof v!=='string'||!v.trim()||v.trim().length>cap||(rules[type]&&!rules[type].test(v.trim())))throw fail(400,'Texto inválido');
 return v.trim();
}
function section(req){const name=req.params.section;if(!Object.hasOwn(specs,name))throw fail(404,'Proceso no disponible');return [name,specs[name]]}
const overlap=(from,to,end,start)=>({[start]:{lte:to||new Date('9999-12-31')},OR:[{[end]:null},{[end]:{gte:from}}]});
const hours=row=>row.hora_entrada&&row.hora_salida?Math.round((+row.hora_salida-+row.hora_entrada)/36000)/100:null;
export function access(req,res,next){if(!['ADMIN_TALENTO_HUMANO','SUPER_ADMIN'].includes(req.user?.rol?.nombre))return next(fail(403,'Acceso restringido a Talento Humano'));next()}
export async function metadata(req,res){
 const [name,s]=section(req),[cargos,empleados,turnos]=await Promise.all([
 prisma.cargo.findMany({select:{cargo_id:true,nombre:true},orderBy:{nombre:'asc'}}),
 prisma.empleado.findMany({select:{empleado_id:true,nombres:true,apellidos:true,estado:true},orderBy:{apellidos:'asc'}}),prisma.turno.findMany({select:{turno_id:true,nombre:true}})]);
 res.json({key:s.key,fields:s.fields,cargos,empleados,turnos,name,puede_vincular:req.user.rol.nombre==="SUPER_ADMIN"});
}
export async function list(req,res){
 const [name,s]=section(req),q=String(req.query.q||'').trim().slice(0,80),page=parse(req.query.page||1,'id'),where={};
 if(page>10000)throw fail(400,'Página inválida');
 if(req.query.empleado&&['contrato','asistencia','horario_empleado'].includes(name))where.empleado_id=parse(req.query.empleado,'id');
 if(name==='contrato'&&req.query.vigencia){
  const today=date(new Intl.DateTimeFormat('en-CA',{timeZone:'America/Guayaquil',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()));
  const mode=req.query.vigencia;
  if(mode==='vigentes')Object.assign(where,{fecha_inicio:{lte:today},OR:[{fecha_fin:null},{fecha_fin:{gte:today}}]});
  else if(mode==='por_vencer')Object.assign(where,{fecha_inicio:{lte:today},fecha_fin:{gte:today,lte:new Date(+today+30*dayMs)}});
  else if(mode==='vencidos')where.fecha_fin={lt:today};
  else throw fail(400,'Filtro de vigencia invalido');
 }
 if(req.query.cargo&&name==='empleado')where.cargo_id=parse(req.query.cargo,'id');
 if(req.query.estado&&s.fields.estado)where.estado=parse(req.query.estado,s.fields.estado);
 if(name==='asistencia'&&(req.query.desde||req.query.hasta))where.fecha={...(req.query.desde?{gte:date(req.query.desde)}:{}),...(req.query.hasta?{lte:date(req.query.hasta)}:{})};
 if(q&&name==='empleado')where.OR=['nombres','apellidos','cedula'].map(k=>({[k]:{contains:q,mode:'insensitive'}}));
 if(q&&['turno','cargo'].includes(name))where.nombre={contains:q,mode:'insensitive'};
 const [rows,total]=await prisma.$transaction([prisma[name].findMany({where,include:s.include,orderBy:{[s.key]:'desc'},skip:(page-1)*25,take:25}),prisma[name].count({where})]);
 res.json({rows:name==='asistencia'?rows.map(x=>({...x,horas_trabajadas:hours(x)})):rows,total,page});
}
export async function save(req,res){
 const [name,s]=section(req),body=req.body||{},update=req.method==='PUT',key=update?(name==='asistencia'?BigInt(parse(req.params.id,'id')):parse(req.params.id,'id')):null,data={};
 for(const [field,type] of Object.entries(s.fields))data[field]=parse(body[field],type);
 const reason=data.justificacion;delete data.justificacion;
 const row=await prisma.$transaction(async tx=>{
  await tx.$queryRaw`SELECT set_config('app.usuario_id',${String(req.user.usuario_id)},true)`;
  const model=tx[name],before=update?await model.findUnique({where:{[s.key]:key}}):null;
  if(update&&!before)throw fail(404,'Registro inexistente');
  if(name==='empleado'){
   if(data.fecha_salida&&data.fecha_salida<data.fecha_ingreso||Boolean(data.fecha_salida)!==(data.estado==='RETIRADO'))throw fail(400,'Indique fecha de salida solo para retiro');
   if((!before||before.cargo_id!==data.cargo_id)&&!await tx.cargo.findFirst({where:{cargo_id:data.cargo_id,activo:true}}))throw fail(409,'Cargo inactivo');
  }
  if(name==='contrato'){
   if(update)throw fail(409,'Use la acción de finalizar y registre la renovación');
   if(data.horas_semana>40||Number(data.salario_base)<=0||data.fecha_fin&&data.fecha_fin<data.fecha_inicio)throw fail(400,'Condiciones de contrato inválidas');
   if(data.tipo!=='INDEFINIDO'&&!data.fecha_fin)throw fail(400,'Indique la fecha de finalización');
   if(await tx.contrato.count({where:{empleado_id:data.empleado_id,...overlap(data.fecha_inicio,data.fecha_fin,'fecha_fin','fecha_inicio')}}))throw fail(409,'Ya existe un contrato en ese intervalo');
  }
  if(name==='turno'&&+data.hora_inicio===+data.hora_fin)throw fail(400,'El turno debe tener duración');
  if(name==='horario_empleado'){
   if(data.dia_semana>7||data.vigente_hasta&&data.vigente_hasta<data.vigente_desde)throw fail(400,'Vigencia inválida');
   const spans=t=>[+t.hora_inicio,+t.hora_fin+(t.hora_fin<t.hora_inicio?dayMs:0)];
   const shift=await tx.turno.findUnique({where:{turno_id:data.turno_id}});if(!shift)throw fail(404,'Turno inexistente');
   const rows=await tx.horario_empleado.findMany({where:{empleado_id:data.empleado_id,...(update?{horario_id:{not:key}}:{}),...overlap(new Date(+data.vigente_desde-dayMs),data.vigente_hasta&&new Date(+data.vigente_hasta+dayMs),'vigente_hasta','vigente_desde')},include:{turno:true}});
   const [a,b]=spans(shift);
   for(const r of rows){const [c,d]=spans(r.turno);for(const n of [-1,0,1]){if((data.dia_semana+n+6)%7+1!==r.dia_semana)continue;
    const first=+r.vigente_desde-n*dayMs,last=r.vigente_hasta?+r.vigente_hasta-n*dayMs:Infinity;
    if(Math.max(first,+data.vigente_desde)<=Math.min(last,data.vigente_hasta?+data.vigente_hasta:Infinity)&&a<d+n*dayMs&&b>c+n*dayMs)throw fail(409,'Horario incompatible');
   }}
  }
  if(name==='asistencia'){
   if(update&&(data.empleado_id!==before.empleado_id||data.turno_id!==before.turno_id||+data.fecha!==+before.fecha))throw fail(400,'Una corrección no cambia empleado, fecha ni turno');
   if((update||data.estado==='PERMISO')&&!reason)throw fail(400,'Indique una justificación');
   const shift=await tx.turno.findUnique({where:{turno_id:data.turno_id}}),dow=data.fecha.getUTCDay()||7;
   if(!shift||!await tx.horario_empleado.findFirst({where:{empleado_id:data.empleado_id,turno_id:data.turno_id,dia_semana:dow,vigente_desde:{lte:data.fecha},OR:[{vigente_hasta:null},{vigente_hasta:{gte:data.fecha}}]}}))throw fail(409,'No hay horario asignado para esa fecha');
   if(['FALTA','PERMISO'].includes(data.estado)){data.hora_entrada=null;data.hora_salida=null;data.minutos_atraso=0}
   else{
    const start=+data.fecha+ +shift.hora_inicio+18000000;
    if(!data.hora_entrada||Math.abs(+data.hora_entrada-start)>dayMs/2||data.hora_salida&&(data.hora_salida<=data.hora_entrada||+data.hora_salida-+data.hora_entrada>dayMs))throw fail(400,'Marcación inválida');
    data.minutos_atraso=Math.max(0,Math.floor((+data.hora_entrada-start)/60000));data.estado=data.minutos_atraso?'ATRASO':'PRESENTE';
   }
   const locked=await tx.rol_pago.count({where:{empleado_id:data.empleado_id,estado:{not:'BORRADOR'},periodo_nomina:{fecha_inicio:{lte:data.fecha},fecha_fin:{gte:data.fecha}}}});
   if(locked)throw fail(409,'La nómina aprobada protege esta asistencia');
  }
  const result=update?await model.update({where:{[s.key]:key},data}):await model.create({data});
  if(name==='asistencia'&&reason)await tx.$executeRaw`INSERT INTO talento_asistencia_auditoria(asistencia_id,usuario_id,motivo,antes,despues) VALUES(${result.asistencia_id},${req.user.usuario_id},${reason},${JSON.stringify(before,(_,v)=>typeof v==='bigint'?String(v):v)}::jsonb,${JSON.stringify(result,(_,v)=>typeof v==='bigint'?String(v):v)}::jsonb)`;
  return result;
 },{isolationLevel:'Serializable'});
 res.status(update?200:201).json(row);
}
export async function finalize(req,res){
 const key=parse(req.params.id,'id'),fecha_fin=date(req.body?.fecha_fin);
 const row=await prisma.$transaction(async tx=>{
  const old=await tx.contrato.findUnique({where:{contrato_id:key}});
  if(!old?.vigente||fecha_fin<old.fecha_inicio||old.fecha_fin&&fecha_fin>old.fecha_fin)throw fail(409,'El contrato no admite esa finalización');
  if(await tx.rol_pago.count({where:{empleado_id:old.empleado_id,estado:{not:'BORRADOR'},periodo_nomina:{fecha_inicio:{lte:old.fecha_fin||new Date('9999-12-31')},fecha_fin:{gt:fecha_fin}}}}))throw fail(409,'La fecha afecta una nómina aprobada');
  return tx.contrato.update({where:{contrato_id:key},data:{fecha_fin,vigente:false}});
 },{isolationLevel:'Serializable'});
 res.json(row);
}

// Only the superadministrator can change which existing account represents an employee.
export async function linkAccount(req,res){
 if(req.user.rol.nombre!=='SUPER_ADMIN')throw fail(403,'Solo superadministración puede vincular cuentas');
 const employee=parse(req.params.id,'id'),account=parse(req.body?.usuario_id,'id');
 const row=await prisma.$transaction(async tx=>{
  const [worker,user]=await Promise.all([
   tx.empleado.findUnique({where:{empleado_id:employee},select:{estado:true,usuario:{select:{usuario_id:true}}}}),
   tx.usuario.findUnique({where:{usuario_id:account},select:{empleado_id:true,rol:{select:{nombre:true}},activo:true}})
  ]);
  if(worker?.estado!=='ACTIVO'||!user?.activo||user.rol.nombre==='CLIENTE')throw fail(409,'Empleado o cuenta interna no disponible');
  if(worker.usuario&&worker.usuario.usuario_id!==account||user.empleado_id&&user.empleado_id!==employee)throw fail(409,'Ya existe una vinculación');
  return tx.usuario.update({where:{usuario_id:account},data:{empleado_id:employee},select:{usuario_id:true,empleado_id:true}});
 },{isolationLevel:'Serializable'});
 res.json(row);
}

export async function attendanceHistory(req,res){
 const raw=String(req.params.id||'');
 if(!/^[1-9]\d{0,17}$/.test(raw))throw fail(400,'Asistencia inválida');
 const rows=await prisma.$queryRaw`SELECT fecha,usuario_id,motivo,antes,despues FROM talento_asistencia_auditoria WHERE asistencia_id=${BigInt(raw)} ORDER BY auditoria_id DESC LIMIT 100`;
 res.json(rows);
}

export async function ownAttendance(req,res){
 if(req.user?.rol?.nombre!=='EMPLEADO_TALENTO_HUMANO'||!req.user.empleado_id)throw fail(403,'Cuenta laboral sin acceso');
 const rows=await prisma.asistencia.findMany({where:{empleado_id:req.user.empleado_id},select:{fecha:true,hora_entrada:true,hora_salida:true,minutos_atraso:true,estado:true,turno:{select:{nombre:true}}},orderBy:{fecha:'desc'},take:60});
 res.set('Cache-Control','no-store').json(rows.map(row=>({...row,horas_trabajadas:hours(row)})));
}

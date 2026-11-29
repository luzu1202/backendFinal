import assert from 'node:assert/strict';
import {test,before,after} from 'node:test';
import {randomUUID} from 'node:crypto';
import {createApp} from '../index.js';
import {models} from '../controllers/admin.js';
import prisma from '../models/prisma.js';
const enabled=process.env.GITHUB_ACTIONS==='true'&&new URL(process.env.DATABASE_URL).pathname==='/brasa_ci';
let server,base,adminToken,clientToken;
if(enabled){
before(async()=>{
 server=createApp().listen(0,'127.0.0.1');
 await new Promise(r=>server.once('listening',r));
 base='http://127.0.0.1:'+server.address().port+'/api';
 const password=randomUUID();
 const post=(path,body)=>fetch(base+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});
 for(const role of ['SUPER_ADMIN','CLIENTE']){
  const email=randomUUID()+'@example.invalid';
  const registration=await post('/auth/register',{email,password,nombres:'CI',apellidos:'Test'});
  assert.equal(registration.status,201);
  const r=await prisma.rol.findUniqueOrThrow({where:{nombre:role}});
  await prisma.usuario.update({where:{email},data:{rol_id:r.rol_id,activo:true}});
  const login=await post('/auth/login',{email,password});
  assert.equal(login.status,200);
  const data=await login.json();
  assert.equal(data.usuario.rol,role);
  assert.ok(data.token);
  if(role==='SUPER_ADMIN')adminToken=data.token;else clientToken=data.token;
 }
});
after(async()=>{if(server)await new Promise(r=>server.close(r));await prisma.$disconnect();});
}
for(const name of models){
 test('Authenticated admin GET '+name,{skip:!enabled},async()=>{
  const r=await fetch(base+'/admin/erp/'+name,{headers:{authorization:'Bearer '+adminToken}});
  assert.equal(r.status,200);
  const rows=await r.json();assert.ok(Array.isArray(rows));assert.ok(rows.length<=100);
  for(const row of rows)for(const key of Object.keys(row))assert.doesNotMatch(key,/password|hash|token|secreto|secret|clave|identificacion|telefono|email|direccion|salario|user_agent/i);
 });
 test('Client forbidden GET '+name,{skip:!enabled},async()=>{
  const r=await fetch(base+'/admin/erp/'+name,{headers:{authorization:'Bearer '+clientToken}});
  assert.equal(r.status,403);
 });
}
test('Logout revokes admin token',{skip:!enabled},async()=>{
 const headers={authorization:'Bearer '+adminToken};
 assert.equal((await fetch(base+'/auth/logout',{method:'POST',headers})).status,204);
 assert.equal((await fetch(base+'/admin/erp/producto',{headers})).status,401);
});
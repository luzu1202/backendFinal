import {createApp} from './index.js';
import prisma from './models/prisma.js';
const s=createApp().listen(0,'127.0.0.1'); await new Promise(r=>s.once('listening',r));
const base='http://127.0.0.1:'+s.address().port+'/api';
try{for(const path of ['/health','/productos','/productos/1','/catalogos','/pedidos']){const r=await fetch(base+path);const j=await r.json();console.log(path,r.status,Array.isArray(j)?j.length:'');}
const r=await fetch(base+'/auth/login',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({email:'nobody@example.invalid',password:'invalid123'})});console.log('Invalid login',r.status);
}finally{s.close();await prisma.$disconnect();}

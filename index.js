import 'dotenv/config';
import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import morgan from 'morgan';
import {fileURLToPath,pathToFileURL} from 'node:url';
import api from './routes/api.js';
import {requestScope} from './middleware/contexto.js';
import {auditResponse} from './middleware/actividad.js';
import {errors} from './middleware/security.js';
export function createApp(){if(!process.env.JWT_SECRET||process.env.JWT_SECRET.length<32)throw new Error('JWT_SECRET requerido');const app=express();app.disable('x-powered-by');app.set('json replacer',(_,v)=>typeof v==='bigint'?v.toString():v);app.use(helmet({contentSecurityPolicy:{directives:{imgSrc:[String.fromCharCode(39)+'self'+String.fromCharCode(39),'data:','https://images.unsplash.com','https://images.pexels.com']}}}));app.use(cors({origin:(process.env.CORS_ORIGIN||'http://localhost:3000').split(',')}));app.use(express.json({limit:'100kb'}));app.use(morgan('tiny'));app.get('/api/health',(req,res)=>res.json({ok:true}));app.use('/api',(req,res,next)=>{res.set('Cache-Control','no-store');next();});app.use('/api',requestScope,auditResponse,api);app.use('/api',(req,res)=>res.status(404).json({error:'Ruta no encontrada'}));app.use(express.static(fileURLToPath(new URL('../frontend/',import.meta.url))));app.use(errors);return app;}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href)createApp().listen(Number(process.env.PORT)||3000,()=>console.log('Brasa Urbana API lista'));
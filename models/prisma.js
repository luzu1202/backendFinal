import 'dotenv/config';
import {PrismaPg} from '@prisma/adapter-pg';
import {PrismaClient} from '../generated/prisma/client.ts';
import {requestContext} from '../middleware/contexto.js';
const client=new PrismaClient({adapter:new PrismaPg({connectionString:process.env.DATABASE_URL})});
export const prisma=new Proxy(client,{get(target,key){
 if(key!=='$transaction')return Reflect.get(target,key,target);
 return (operation,options)=>{
  const context=requestContext.getStore(),actor=context?.req.user?.usuario_id;
  if(!actor||typeof operation!=='function')return target.$transaction(operation,options);
  return target.$transaction(async tx=>{
   await tx.$queryRaw`SELECT set_config('app.usuario_id',${String(actor)},true),
    set_config('app.erp_solicitud',${context.requestId},true)`;
   return operation(tx);
  },options);
 };
}});
export default prisma;
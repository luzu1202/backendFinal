import {AsyncLocalStorage} from 'node:async_hooks';
import {randomUUID} from 'node:crypto';

export const requestContext=new AsyncLocalStorage();
export function requestScope(req,_res,next){
 req.auditRequestId=randomUUID();
 requestContext.run({req,requestId:req.auditRequestId},next);
}

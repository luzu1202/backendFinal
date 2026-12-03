import {fail} from '../middleware/security.js';

const select={beneficio_id:true,vigente_desde:true,decimo_13:true,decimo_14:true,
 fondo_reserva:true,referencia:true,usuario_id:true};

export async function payrollBenefits(tx,{employeeId,effectiveDate,requested,reference,actorId}){
 const store=tx.nomina_beneficio_empleado;
 if(reference){
  const data={empleado_id:employeeId,vigente_desde:effectiveDate,referencia:reference,
   usuario_id:actorId,decimo_13:requested.decimo_13,decimo_14:requested.decimo_14,
   fondo_reserva:requested.fondo_reserva||null};
  const {empleado_id,vigente_desde,referencia}=data;
  const current=await store.findUnique({
   where:{empleado_id_vigente_desde_referencia:{empleado_id,vigente_desde,referencia}},select
  });
  if(!current)return store.create({data,select});
  if(current.decimo_13!==data.decimo_13||current.decimo_14!==data.decimo_14||
   current.fondo_reserva!==data.fondo_reserva)
   throw fail(409,'La referencia de beneficios ya existe con otras modalidades');
  return current;
 }
 return store.findFirst({
  where:{empleado_id:employeeId,vigente_desde:{lte:effectiveDate}},
  orderBy:[{vigente_desde:'desc'},{beneficio_id:'desc'}],select
 });
}

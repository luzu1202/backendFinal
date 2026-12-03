const minute=60000,day=86400000,offset=5*60*minute;
const overlap=(start,end,from,to)=>Math.max(0,Math.min(end,to)-Math.max(start,from));
function nocturnal(start,end){
 let ms=0;
 for(let localDay=Math.floor((start-offset)/day)*day+offset-day;localDay<end;localDay+=day)
  ms+=overlap(start,end,localDay+19*60*minute,localDay+day+6*60*minute);
 return ms;
}
export function reviewAttendance(rows,first,last,schedules){
 const from=+first+offset,to=+last+offset+day;
 const slots=[];
 const review={registros:rows.length,minutos_registrados:0,minutos_en_horario:0,minutos_nocturnos_en_horario:0,minutos_fuera_horario:0,intervalos_adicionales:[],atrasos:0,faltas:0,permisos:0,incompletas:0,solapamientos:0};
 for(const row of rows){
  const inPeriod=+row.fecha>=+first&&+row.fecha<=+last;
  if(inPeriod)review.atrasos+=row.minutos_atraso;
  const scheduled=+row.fecha+offset+ +row.turno.hora_inicio;
  const scheduledEnd=+row.fecha+offset+ +row.turno.hora_fin+(row.turno.hora_fin<row.turno.hora_inicio?day:0);
  const plannedInPeriod=overlap(scheduled,scheduledEnd,from,to)>0;
  if(row.estado==='FALTA'){if(inPeriod||plannedInPeriod)review.faltas++;continue}
  if(row.estado==='PERMISO'){if(inPeriod||plannedInPeriod)review.permisos++;continue}
  if(!row.hora_entrada||!row.hora_salida||row.hora_salida<=row.hora_entrada){
   if(inPeriod||plannedInPeriod||(row.hora_salida&&+row.hora_salida>from)||(row.hora_entrada&&+row.hora_entrada>=from))
    review.incompletas++;
   continue;
  }
  const start=Math.max(from,+row.hora_entrada),end=Math.min(to,+row.hora_salida);
  if(end<=start)continue;
  slots.push({start,end,scheduled,scheduledEnd,asistencia_id:row.asistencia_id});
 }
 slots.sort((a,b)=>a.start-b.start||a.end-b.end);
 let covered=from;
 for(const slot of slots){
  if(slot.start<covered)review.solapamientos++;
  const start=Math.max(slot.start,covered);if(start>=slot.end)continue;
  covered=slot.end;
  const ordinary=overlap(start,slot.end,slot.scheduled,slot.scheduledEnd);
  review.minutos_registrados+=(slot.end-start)/minute;
  review.minutos_en_horario+=ordinary/minute;
  review.minutos_fuera_horario+=(slot.end-start-ordinary)/minute;
  const extra=[
   [start,Math.min(slot.end,slot.scheduled)],
   [Math.max(start,slot.scheduledEnd),slot.end]
  ];
  for(const [from,to] of extra){
   if(to<=from)continue;
   review.intervalos_adicionales.push({
    asistencia_id:slot.asistencia_id==null?null:String(slot.asistencia_id),
    inicio:new Date(from).toISOString(),fin:new Date(to).toISOString(),minutos:(to-from)/minute
   });
  }
  if(ordinary)review.minutos_nocturnos_en_horario+=nocturnal(Math.max(start,slot.scheduled),Math.min(slot.end,slot.scheduledEnd))/minute;
 }
 if(schedules!==undefined){
  const registered=new Set(rows.map(row=>+row.fecha+':'+row.turno_id));
  const planned=new Set();
  const missing=[],plannedIntervals=[];
  let minutes=0;
  for(let date=+first-day;date<=+last;date+=day){
   const weekday=new Date(date).getUTCDay()||7;
   for(const schedule of schedules){
    if(schedule.dia_semana!==weekday||+schedule.vigente_desde>date||
     (schedule.vigente_hasta&&+schedule.vigente_hasta<date))continue;
    const start=date+offset+ +schedule.turno.hora_inicio;
    const end=date+offset+ +schedule.turno.hora_fin+
     (schedule.turno.hora_fin<schedule.turno.hora_inicio?day:0);
    const duration=overlap(start,end,from,to);
    if(!duration)continue;
    const key=date+':'+schedule.turno_id;
    if(planned.has(key))continue;
    planned.add(key);
    plannedIntervals.push({start:Math.max(start,from),end:Math.min(end,to)});
    minutes+=duration/minute;
    if(!registered.has(key))missing.push({fecha:new Date(date).toISOString().slice(0,10),turno_id:schedule.turno_id});
   }
  }
  plannedIntervals.sort((a,b)=>a.start-b.start||a.end-b.end);
  let plannedEnd=from,solapamientos_horarios=0;
  for(const interval of plannedIntervals){
   if(interval.start<plannedEnd)solapamientos_horarios++;
   plannedEnd=Math.max(plannedEnd,interval.end);
  }
  const unmatched=rows.filter(row=>{
   const start=+row.fecha+offset+ +row.turno.hora_inicio;
   const end=+row.fecha+offset+ +row.turno.hora_fin+(row.turno.hora_fin<row.turno.hora_inicio?day:0);
   const affectsPeriod=+row.fecha>=+first&&+row.fecha<=+last ||
    overlap(start,end,from,to)>0 ||
    row.hora_entrada&&row.hora_salida&&overlap(+row.hora_entrada,+row.hora_salida,from,to)>0;
   return affectsPeriod&&!planned.has(+row.fecha+':'+row.turno_id);
  });
  Object.assign(review,{turnos_planificados:planned.size,minutos_planificados:minutes,
   turnos_sin_registro:missing,solapamientos_horarios,asistencias_sin_horario:unmatched.map(row=>String(row.asistencia_id))});
 }
 return review;
}

export function payrollAttendanceBlockers(attendance){
 const reasons=[];
 if(!attendance.turnos_planificados)reasons.push('SIN_HORARIO');
 if(attendance.turnos_sin_registro.length)reasons.push('TURNOS_SIN_REGISTRO');
 if(attendance.asistencias_sin_horario.length)reasons.push('ASISTENCIAS_SIN_HORARIO');
 if(attendance.incompletas)reasons.push('MARCACIONES_INCOMPLETAS');
 if(attendance.solapamientos_horarios)reasons.push('HORARIOS_SOLAPADOS');
 if(attendance.solapamientos)reasons.push('SOLAPAMIENTOS');
 if(attendance.faltas||attendance.permisos||attendance.atrasos)reasons.push('INCIDENCIAS_SIN_LIQUIDAR');
 if(attendance.minutos_fuera_horario)reasons.push('HORAS_ADICIONALES_SIN_LIQUIDAR');
 if(attendance.minutos_nocturnos_en_horario)reasons.push('RECARGO_NOCTURNO_SIN_LIQUIDAR');
 if(attendance.minutos_en_horario!==attendance.minutos_planificados)reasons.push('DIFERENCIA_MINUTOS_ORDINARIOS');
 return reasons;
}

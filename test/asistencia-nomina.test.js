import {test} from 'node:test';
import assert from 'node:assert/strict';
import {reviewAttendance,payrollAttendanceBlockers} from '../services/asistencia-nomina.js';
const date=x=>new Date(x);
test('Jornada nocturna en Quito y solapamientos sin duplicación',()=>{
 const row={fecha:date('2026-12-01'),hora_entrada:date('2026-12-02T00:00Z'),hora_salida:date('2026-12-02T09:00Z'),turno:{hora_inicio:date('1970-01-01T20:00Z'),hora_fin:date('1970-01-01T04:00Z')},estado:'PRESENTE',minutos_atraso:0};
 const r=reviewAttendance([row,row],date('2026-12-01'),date('2026-12-31'));
 assert.equal(r.minutos_registrados,540);assert.equal(r.minutos_en_horario,480);assert.equal(r.minutos_nocturnos_en_horario,480);assert.equal(r.minutos_fuera_horario,60);assert.equal(r.solapamientos,1);
 assert.deepEqual(r.intervalos_adicionales,[{
  asistencia_id:null,inicio:'2026-12-02T00:00:00.000Z',fin:'2026-12-02T01:00:00.000Z',minutos:60
 }]);
});
test('Jornada del mes anterior solo aporta minutos dentro del mes',()=>{
 const row={fecha:date('2026-11-30'),hora_entrada:date('2026-12-01T01:00Z'),hora_salida:date('2026-12-01T09:00Z'),turno:{hora_inicio:date('1970-01-01T20:00Z'),hora_fin:date('1970-01-01T04:00Z')},estado:'PRESENTE',minutos_atraso:0};
 const r=reviewAttendance([row],date('2026-12-01'),date('2026-12-31'));
 assert.equal(r.minutos_registrados,240);assert.equal(r.minutos_nocturnos_en_horario,240);
});

test('Conciliacion de turnos identifica registros faltantes y conserva el cruce de periodo',()=>{
 const turno={hora_inicio:date('1970-01-01T20:00Z'),hora_fin:date('1970-01-01T04:00Z')};
 const schedules=[1,2].map(dia_semana=>({turno_id:3,turno,dia_semana,vigente_desde:date('2026-11-30'),vigente_hasta:null}));
 const prior={asistencia_id:4n,turno_id:3,turno,fecha:date('2026-11-30'),hora_entrada:date('2026-12-01T01:00Z'),hora_salida:date('2026-12-01T09:00Z'),estado:'PRESENTE',minutos_atraso:0};
 const unmatched={...prior,asistencia_id:5n,turno_id:8,fecha:date('2026-12-02'),estado:'PERMISO'};
 const review=reviewAttendance([prior,unmatched],date('2026-12-01'),date('2026-12-02'),schedules);
 assert.equal(review.turnos_planificados,2);
 assert.equal(review.minutos_planificados,720);
 assert.equal(review.minutos_nocturnos_en_horario,240);
 assert.deepEqual(review.turnos_sin_registro,[{fecha:'2026-12-01',turno_id:3}]);
 assert.deepEqual(review.asistencias_sin_horario,['5']);
});

test('Revision ordinaria exige que asistencia y horario coincidan sin recargos pendientes',()=>{
 const ordinary={turnos_planificados:20,turnos_sin_registro:[],asistencias_sin_horario:[],
  incompletas:0,solapamientos:0,faltas:0,permisos:0,atrasos:0,minutos_fuera_horario:0,
  minutos_nocturnos_en_horario:0,minutos_planificados:9600,minutos_en_horario:9600};
 assert.deepEqual(payrollAttendanceBlockers(ordinary),[]);
 assert.deepEqual(payrollAttendanceBlockers({...ordinary,minutos_fuera_horario:30,minutos_nocturnos_en_horario:60}),[
  'HORAS_ADICIONALES_SIN_LIQUIDAR','RECARGO_NOCTURNO_SIN_LIQUIDAR']);
 assert.deepEqual(payrollAttendanceBlockers({...ordinary,turnos_sin_registro:[{}],incompletas:1,minutos_en_horario:9120}),[
  'TURNOS_SIN_REGISTRO','MARCACIONES_INCOMPLETAS','DIFERENCIA_MINUTOS_ORDINARIOS']);
});

test('El límite del mes distingue marcaciones diurnas previas e incidencias nocturnas',()=>{
 const prior={
  asistencia_id:9n,turno_id:2,fecha:date('2026-11-30'),hora_entrada:null,hora_salida:null,
  estado:'PRESENTE',minutos_atraso:0,
  turno:{hora_inicio:date('1970-01-01T08:00Z'),hora_fin:date('1970-01-01T16:00Z')}
 };
 const from=date('2026-12-01'),to=date('2026-12-31');
 const daytime=reviewAttendance([prior],from,to,[]);
 assert.equal(daytime.incompletas,0);
 assert.deepEqual(daytime.asistencias_sin_horario,[]);
 const night={...prior,estado:'PERMISO',turno:{
  hora_inicio:date('1970-01-01T20:00Z'),hora_fin:date('1970-01-01T04:00Z')
 }};
 const overnight=reviewAttendance([night],from,to,[]);
 assert.equal(overnight.permisos,1);
 assert.deepEqual(overnight.asistencias_sin_horario,['9']);
});

test('Detecta horarios planificados solapados aunque no existan marcaciones',()=>{
 const first=date('2026-12-01');
 const schedule=(turno_id,hora_inicio,hora_fin)=>({
  turno_id,dia_semana:2,vigente_desde:first,vigente_hasta:null,
  turno:{hora_inicio:date('1970-01-01T'+hora_inicio+'Z'),hora_fin:date('1970-01-01T'+hora_fin+'Z')}
 });
 const result=reviewAttendance([],first,first,[
  schedule(1,'08:00','12:00'),schedule(2,'11:00','14:00'),schedule(3,'14:00','17:00')
 ]);
 assert.equal(result.solapamientos_horarios,1);
 assert.ok(payrollAttendanceBlockers(result).includes('HORARIOS_SOLAPADOS'));
});

import test from 'node:test';
import assert from 'node:assert/strict';
import {authorizeOvertime,calculateOvertime} from '../services/horas-adicionales.js';

const interval=(inicio,fin)=>({asistencia_id:'1',inicio,fin});
test('separa el cambio de día en Quito y aplica los recargos correspondientes',()=>{
 const result=calculateOvertime([interval('2026-12-02T04:00Z','2026-12-02T06:00Z')],
  {'2026-12-01':'ORDINARIO','2026-12-02':'ORDINARIO'},'2.50');
 assert.equal(result.suplementarias,'3.75');
 assert.equal(result.extraordinarias,'5.00');
 assert.deepEqual(result.segmentos.map(s=>s.fecha_local),['2026-12-01','2026-12-02']);
});

test('aplica el recargo de descanso y feriado y exige clasificación documentada',()=>{
 const row=interval('2026-12-02T14:00Z','2026-12-02T15:00Z');
 for(const type of ['DESCANSO','FERIADO'])
  assert.equal(calculateOvertime([row],{'2026-12-02':type},'3').extraordinarias,'6.00');
 assert.throws(()=>calculateOvertime([row],{},'3'),/clasificación/);
});

test('autoriza un subconjunto de la marcación y rechaza intervalos fuera de ella',()=>{
 const observed=interval('2026-12-02T14:00Z','2026-12-02T16:00Z');
 const request={referencia:'Acta de autorización 23',base_hora_diurna:'4',
  tipos_dia:{'2026-12-02':'ORDINARIO'},intervalos:[interval('2026-12-02T14:30Z','2026-12-02T15:00Z')]};
 assert.equal(authorizeOvertime(request,[observed],12).suplementarias,'3.00');
 assert.throws(()=>authorizeOvertime({...request,intervalos:[
  interval('2026-12-02T13:30Z','2026-12-02T15:00Z')]},[observed],12),/dentro/);
 assert.throws(()=>calculateOvertime([interval('2026-12-02T12:00Z','2026-12-02T17:00Z')],
  request.tipos_dia,'4'),/Límite/);
});

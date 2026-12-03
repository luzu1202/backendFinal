import {test} from 'node:test';
import assert from 'node:assert/strict';
import {nightPremium} from '../services/recargo-nocturno.js';
test('Recargo ordinario del 25 por ciento con fracciones de hora y redondeo final',()=>{
 assert.equal(nightPremium('2.50',450).toFixed(2),'4.69');
 assert.equal(nightPremium('3.125',120).toFixed(2),'1.56');
 assert.equal(nightPremium('3.125',0).toFixed(2),'0.00');
});

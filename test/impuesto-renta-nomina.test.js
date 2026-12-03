import assert from 'node:assert/strict';
import test from 'node:test';
import {annualIncomeTax} from '../services/impuesto-renta-nomina.js';

test('aplica los tramos 2026 del SRI y conserva la version de la tabla',()=>{
 const cases=[
  ['0','0.00',0],['12208','0.00',0],['14000','89.60',12208],
  ['15549','167.05',12208],['15549.01','167.00',15549],
  ['50000','5821.25',46575],['120000','28288.28',109956]
 ];
 for(const [base,expected,bracket] of cases){
  const result=annualIncomeTax(2026,base);
  assert.equal(result.impuesto_causado,expected);
  assert.equal(result.fraccion_basica,bracket);
  assert.match(result.fuente,/NAC-DGERCGC25-00000043/);
 }
});

test('rechaza un ejercicio sin tabla y bases invalidas',()=>{
 assert.throws(()=>annualIncomeTax(2027,'12000'),RangeError);
 for(const base of ['-1','Infinity','1.001'])
  assert.throws(()=>annualIncomeTax(2026,base),RangeError);
});

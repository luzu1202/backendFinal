import {Prisma} from '../generated/prisma/client.ts';

const Decimal=Prisma.Decimal;
const brackets2026=[
 [0,0,0],
 [12208,0,5],
 [15549,167,10],
 [20188,631,12],
 [26700,1412,15],
 [35136,2678,20],
 [46575,4965,25],
 [62005,8823,30],
 [82679,15025,35],
 [109956,24572,37]
];

export function annualIncomeTax(year,taxableIncome){
 if(year!==2026)throw new RangeError('No hay tabla del SRI verificada para este ejercicio');
 const base=new Decimal(taxableIncome);
 if(!base.isFinite()||base.lt(0)||base.decimalPlaces()>2)
  throw new RangeError('La base imponible debe ser un importe no negativo en centavos');
 // En el limite superior inclusivo sigue aplicando el tramo anterior.
 const [lower,fixed,rate]=brackets2026.findLast(([lower])=>base.gt(lower))||brackets2026[0];
 return {
  ejercicio:year,
  fuente:'SRI, resolucion NAC-DGERCGC25-00000043, Registro Oficial 194, segundo suplemento',
  base_imponible:base.toFixed(2),
  fraccion_basica:lower,
  impuesto_fraccion_basica:fixed,
  tasa_excedente:rate,
  impuesto_causado:base.minus(lower).times(rate).div(100).plus(fixed).toFixed(2)
 };
}

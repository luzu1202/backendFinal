import prisma from '../models/prisma.js';
import {Prisma} from '../generated/prisma/client.ts';
import {fail} from '../middleware/security.js';

const D=Prisma.Decimal;
const sql=Prisma.sql;
const zero=()=>new D(0);
const sum=(rows,key)=>rows.reduce((value,row)=>value.plus(row[key]),zero());
const validDate=value=>typeof value==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(value)&&
 Number.isFinite(Date.parse(value))&&new Date(value).toISOString().slice(0,10)===value;

export async function statements(req,res){
 const {desde,hasta}=req.query;
 const kind=req.params.kind;
 if(!validDate(desde)||!validDate(hasta)||desde>hasta)throw fail(400,'Rango de fechas inválido');
 if(!['situacion','resultados','efectivo'].includes(kind))throw fail(404,'Estado financiero inexistente');
 const result=await prisma.$transaction(async tx=>{
  if(kind==='efectivo')return cashStatement(tx,desde,hasta);
  const scope=kind==='situacion'?Prisma.empty:sql`AND a.fecha>=${desde}::date`;
  const ledger=await tx.$queryRaw(sql`SELECT c.codigo,c.nombre,c.tipo,
   sum(d.debe) AS debe,sum(d.haber) AS haber
   FROM asiento_detalle d JOIN asiento_contable a USING(asiento_id)
   JOIN cuenta_contable c USING(cuenta_id)
   WHERE a.estado='MAYORIZADO' AND a.fecha<=${hasta}::date ${scope}
   GROUP BY c.cuenta_id ORDER BY c.codigo`);
  const asset=ledger.filter(x=>x.tipo==='ACTIVO');
  const debt=ledger.filter(x=>x.tipo==='PASIVO');
  const equity=ledger.filter(x=>x.tipo==='PATRIMONIO');
  const revenues=ledger.filter(x=>x.tipo==='INGRESO');
  const costs=ledger.filter(x=>x.tipo==='COSTO');
  const expenses=ledger.filter(x=>x.tipo==='GASTO');
  const debit=rows=>sum(rows,'debe').minus(sum(rows,'haber'));
  const credit=rows=>debit(rows).neg();
  const income=credit(revenues),cost=debit(costs),expense=debit(expenses);
  const profit=income.minus(cost).minus(expense);
  const rows=kind==='situacion'?[...asset,...debt,...equity]:[...revenues,...costs,...expenses];
  const mapped=rows.map(({codigo,nombre,tipo,debe,haber})=>({codigo,nombre,tipo,
   saldo:['ACTIVO','COSTO','GASTO'].includes(tipo)?debe.minus(haber):haber.minus(debe)}));
  if(kind==='resultados')return {rows:mapped,totals:{ingresos:income,costos:cost,gastos:expense,resultado:profit}};
  const assets=debit(asset),liabilities=credit(debt),capital=credit(equity),netEquity=capital.plus(profit);
  mapped.push({codigo:'',nombre:'Resultados acumulados sin cierre patrimonial',tipo:'PATRIMONIO',saldo:profit});
  return {rows:mapped,totals:{activo:assets,pasivo:liabilities,patrimonio:netEquity,resultado_acumulado:profit,
   diferencia:assets.minus(liabilities).minus(netEquity)}};
 },{isolationLevel:'RepeatableRead'});
 res.json(result);
}

async function cashStatement(tx,from,to){
 // La cuenta simulada de nómina se excluye: no representa caja ni bancos.
 const rows=await tx.$queryRaw`WITH efectivo AS (
  SELECT cuenta_id FROM cuenta_contable WHERE codigo IN ('1.1.01','1.1.02')
  UNION SELECT cuenta_id FROM cuenta_bancaria
 ), movimientos AS (
  SELECT a.asiento_id,a.fecha,a.numero,a.glosa,a.tipo_origen,
   sum(CASE WHEN e.cuenta_id IS NOT NULL THEN d.debe-d.haber ELSE 0 END) AS neto,
   count(*) FILTER(WHERE e.cuenta_id IS NULL AND c.tipo='PATRIMONIO') AS capital,
   count(*) FILTER(WHERE e.cuenta_id IS NULL AND c.tipo<>'PATRIMONIO') AS otras
  FROM asiento_contable a JOIN asiento_detalle d USING(asiento_id)
  JOIN cuenta_contable c USING(cuenta_id) LEFT JOIN efectivo e USING(cuenta_id)
  WHERE a.estado='MAYORIZADO' AND a.fecha<=${to}::date GROUP BY a.asiento_id
 )
 SELECT m.asiento_id,m.fecha,m.numero,m.glosa,m.tipo_origen,m.neto,m.fecha<${from}::date AS anterior,
 CASE WHEN c.actividad IS NOT NULL THEN c.actividad
  WHEN capital>0 AND otras=0 THEN 'FINANCIACION'
  WHEN tipo_origen IN ('VENTA','COBRO_VENTA','REVERSO_COBRO','PAGO_PROVEEDOR','GASTO','GASTO_REV') THEN 'OPERACION'
  ELSE 'POR_CLASIFICAR' END AS actividad
 FROM movimientos m LEFT JOIN LATERAL (
  SELECT datos_nuevos->>'actividad' AS actividad FROM auditoria_cambio
   WHERE tabla='contabilidad_efectivo' AND registro_id=m.asiento_id::text ORDER BY auditoria_id DESC LIMIT 1
 ) c ON true WHERE neto<>0 ORDER BY m.fecha,m.asiento_id`;
 const opening=sum(rows.filter(x=>x.anterior),'neto');
 const movements=rows.filter(x=>!x.anterior).map(({anterior,...row})=>row);
 const groups=Object.fromEntries(['OPERACION','INVERSION','FINANCIACION','POR_CLASIFICAR'].map(kind=>
  [kind.toLowerCase(),sum(movements.filter(x=>x.actividad===kind),'neto')]));
 const change=sum(movements,'neto');
 return {rows:movements,totals:{inicial:opening,...groups,variacion:change,final:opening.plus(change)}};
}

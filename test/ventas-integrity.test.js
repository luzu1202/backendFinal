import {test,after} from 'node:test';
import assert from 'node:assert/strict';
import p from '../models/prisma.js';
import {canTable} from '../middleware/security.js';
after(()=>p.$disconnect());
test('Ventas: cajero limitado a pedidos y caja',()=>{const u={rol:{nombre:'EMPLEADO_VENTAS'}};assert(canTable(u,'pedido'));assert(canTable(u,'turno_caja'));assert(!canTable(u,'promocion'));assert(!canTable(u,'proveedor'));assert(!canTable(u,'stock_insumo'));});
test('Ventas: cobros aprobados no exceden total del pedido',async()=>{const r=await p.$queryRaw`SELECT count(*)::int n FROM pedido o WHERE o.total<(SELECT coalesce(sum(monto),0) FROM pago WHERE pedido_id=o.pedido_id AND estado='APROBADO')`;assert.equal(r[0].n,0)});
test('Ventas: un turno abierto como maximo por caja',async()=>{const r=await p.$queryRaw`SELECT count(*)::int n FROM (SELECT caja_id FROM turno_caja WHERE estado='ABIERTO' GROUP BY caja_id HAVING count(*)>1) a`;assert.equal(r[0].n,0)});
test('Ventas: descuentos y total de pedidos consistentes',async()=>{const r=await p.$queryRaw`SELECT count(*)::int n FROM pedido WHERE total<>subtotal-descuento+costo_envio OR descuento<0 OR descuento>subtotal`;assert.equal(r[0].n,0)});

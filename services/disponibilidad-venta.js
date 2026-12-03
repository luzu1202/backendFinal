import {fail} from '../middleware/security.js';
// Calcula demanda de productos, combos y modificadores antes de persistir.
// Los pedidos pendientes se cuentan una sola vez; el trigger consume exclusivamente en preparación.
export async function assertAvailability(tx,items){
 const payload=JSON.stringify(items.map((x,i)=>({line_id:-(i+1),producto_id:x.producto_id,qty:x.cantidad,opciones:x.pedidodetalle_modificador.create.map(o=>o.opcion_id)})));
 const invalid=await tx.$queryRaw`WITH input AS(SELECT * FROM jsonb_to_recordset(${payload}::jsonb) AS x(line_id bigint,producto_id integer,qty numeric,opciones jsonb)), components AS(
 SELECT i.line_id,i.producto_id FROM input i JOIN producto p USING(producto_id) WHERE p.tipo='SIMPLE'
 UNION ALL SELECT i.line_id,c.producto_id FROM input i JOIN combo_componente c ON c.combo_id=i.producto_id)
 SELECT p.nombre FROM components c JOIN producto p USING(producto_id)
 WHERE NOT p.activo OR p.tipo<>'SIMPLE' OR (NOT p.almacenable AND NOT EXISTS(SELECT 1 FROM receta r JOIN receta_detalle USING(receta_id) WHERE r.producto_id=c.producto_id AND r.activa)
 AND NOT EXISTS(SELECT 1 FROM input i CROSS JOIN LATERAL jsonb_array_elements_text(i.opciones) m JOIN opcion_modificador o ON o.opcion_id=m.value::integer JOIN producto_grupo_modificador g ON g.grupo_id=o.grupo_id AND g.producto_id=c.producto_id JOIN receta r ON r.opcion_id=o.opcion_id AND r.activa JOIN receta_detalle USING(receta_id) WHERE i.line_id=c.line_id AND o.activa))
 UNION ALL SELECT p.nombre FROM input i JOIN producto p USING(producto_id) WHERE p.tipo='COMBO' AND NOT EXISTS(SELECT 1 FROM combo_componente c WHERE c.combo_id=p.producto_id)`;
 if(invalid.length)throw fail(409,'Producto sin configuración de inventario: '+invalid[0].nombre);
 const shortage=await tx.$queryRaw`WITH pending AS (SELECT pedido_id FROM pedido JOIN estado_pedido USING(estado_id) WHERE codigo IN ('PENDIENTE','CONFIRMADO')),
 input AS(SELECT * FROM jsonb_to_recordset(${payload}::jsonb) AS x(line_id bigint,producto_id integer,qty numeric,opciones jsonb)),
 lines AS(SELECT d.pedido_id,d.pedidodetalle_id line_id,d.producto_id,d.cantidad::numeric qty FROM pedidodetalle d JOIN pending USING(pedido_id) UNION ALL SELECT 0::bigint,line_id,producto_id,qty FROM input),
 mods AS(SELECT d.line_id,m.opcion_id FROM lines d JOIN pedidodetalle_modificador m ON m.pedidodetalle_id=d.line_id UNION ALL SELECT i.line_id,m.value::int FROM input i CROSS JOIN LATERAL jsonb_array_elements_text(i.opciones) m),
 components AS (SELECT d.pedido_id,d.producto_id,d.qty FROM lines d JOIN producto p USING(producto_id) WHERE p.tipo='SIMPLE'
 UNION ALL SELECT d.pedido_id,c.producto_id,d.qty*c.cantidad FROM lines d JOIN combo_componente c ON c.combo_id=d.producto_id),
 raw AS(SELECT c.pedido_id,rd.insumo_id,c.qty*rd.cantidad/(1-rd.merma_pct/100)/r.rendimiento qty FROM components c JOIN producto p USING(producto_id) JOIN receta r ON r.producto_id=c.producto_id AND r.activa JOIN receta_detalle rd USING(receta_id) WHERE NOT p.almacenable
 UNION ALL SELECT d.pedido_id,rd.insumo_id,d.qty*rd.cantidad/(1-rd.merma_pct/100)/r.rendimiento FROM lines d JOIN mods m USING(line_id) JOIN receta r ON r.opcion_id=m.opcion_id AND r.activa JOIN receta_detalle rd USING(receta_id)),
 demand AS(SELECT pedido_id,insumo_id,round(sum(qty),3) qty FROM raw GROUP BY 1,2), finished AS(SELECT c.pedido_id,c.producto_id,sum(qty) qty FROM components c JOIN producto p USING(producto_id) WHERE p.almacenable GROUP BY 1,2)
 SELECT i.nombre,sum(d.qty)::numeric requerido FROM demand d JOIN insumo i USING(insumo_id) WHERE d.insumo_id IN(SELECT insumo_id FROM demand WHERE pedido_id=0)
 GROUP BY i.insumo_id,i.nombre,i.activo HAVING NOT i.activo OR sum(d.qty)>coalesce((SELECT sum(l.cantidad_actual-l.reservado) FROM lote_insumo l WHERE l.insumo_id=i.insumo_id AND l.bodega_id=1 AND NOT l.bloqueado AND l.fecha_ingreso<=CURRENT_DATE AND l.fecha_caducidad>=CURRENT_DATE),0)
 UNION ALL SELECT p.nombre,sum(f.qty)::numeric FROM finished f JOIN producto p USING(producto_id) WHERE f.producto_id IN(SELECT producto_id FROM finished WHERE pedido_id=0) GROUP BY p.producto_id,p.nombre HAVING sum(f.qty)>coalesce((SELECT sum(l.cantidad_actual) FROM lote_producto l WHERE l.producto_id=p.producto_id AND l.bodega_id=1 AND l.fecha_caducidad>=CURRENT_DATE),0)`;
 if(shortage.length)throw fail(409,'Disponibilidad insuficiente considerando otros pedidos pendientes: '+shortage.map(x=>x.nombre).join(', '));
}

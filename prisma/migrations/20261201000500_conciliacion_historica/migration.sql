BEGIN;
-- Reconstruye los asientos de datos historicos anteriores a los triggers.
-- No cambia cantidades, facturas ni pagos; fn_erp_asiento e indices evitan duplicados.
DO $$
DECLARE r record; net numeric; tax numeric; cuenta text;
BEGIN
 FOR r IN SELECT d.*,c.recibido_por,c.fecha_recepcion FROM recepcion_detalle d JOIN recepcion c USING(recepcion_id)
 WHERE NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='RECEPCION' AND a.origen_id=d.recepcion_detalle_id) LOOP
 PERFORM fn_erp_asiento('RECEPCION',r.recepcion_detalle_id,'Recepcion historica',r.recibido_por,r.fecha_recepcion::date,fn_erp_par('1.1.03','2.1.05',round(r.cantidad_recibida*r.costo_unitario,2)));
 END LOOP;
 FOR r IN SELECT d.* FROM devolucion_proveedor d WHERE d.estado IN ('ENVIADA','ACREDITADA') AND NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='DEVOLUCION' AND a.origen_id=d.devolucion_id) LOOP
 -- El flujo anterior a esta migracion solo admitia devoluciones antes de factura.
 PERFORM fn_erp_asiento('DEVOLUCION',r.devolucion_id,'Devolucion historica',NULL,r.fecha::date,fn_erp_par('2.1.05','1.1.03',r.total));
 END LOOP;
 FOR r IN SELECT c.* FROM cuenta_por_pagar c WHERE c.recepcion_id IS NOT NULL AND c.estado<>'ANULADA' AND NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='OBLIGACION' AND a.origen_id=c.cxp_id) LOOP
 SELECT coalesce(sum(round(cantidad_recibida*costo_unitario,2)),0) INTO net FROM recepcion_detalle WHERE recepcion_id=r.recepcion_id;
 SELECT net-coalesce(sum(total),0) INTO net FROM devolucion_proveedor WHERE recepcion_id=r.recepcion_id AND estado='ACREDITADA';
 tax:=r.monto_total-net;IF tax<0 THEN RAISE EXCEPTION 'Factura historica % requiere conciliacion',r.cxp_id;END IF;
 PERFORM fn_erp_asiento('OBLIGACION',r.cxp_id,'Factura historica '||r.numero_factura,NULL,r.fecha_emision,jsonb_build_array(jsonb_build_object('codigo','2.1.05','debe',net,'haber',0),jsonb_build_object('codigo','1.1.04','debe',tax,'haber',0),jsonb_build_object('codigo','2.1.01','debe',0,'haber',r.monto_total)));
 END LOOP;
 FOR r IN SELECT p.*,m.codigo FROM pago_proveedor p JOIN metodo_pago m USING(metodo_id) WHERE NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='PAGO_PROVEEDOR' AND a.origen_id=p.pago_proveedor_id) LOOP
 cuenta:=CASE WHEN r.codigo='EFECTIVO' THEN '1.1.01' ELSE '1.1.02' END;
 PERFORM fn_erp_asiento('PAGO_PROVEEDOR',r.pago_proveedor_id,'Pago historico',NULL,r.fecha::date,fn_erp_par('2.1.01',cuenta,r.monto));
 END LOOP;
 FOR r IN SELECT m.* FROM merma m WHERE NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='MERMA' AND a.origen_id=m.merma_id) LOOP
 PERFORM fn_erp_asiento('MERMA',r.merma_id,'Merma historica',r.usuario_id,r.fecha::date,fn_erp_par('5.1.02','1.1.03',r.costo_total));END LOOP;
 FOR r IN SELECT k.* FROM kardex_movimiento k WHERE (k.tipo='SALIDA_VENTA' OR (k.tipo='AJUSTE_NEGATIVO' AND k.observacion LIKE 'REC-%')) AND NOT EXISTS(SELECT 1 FROM asiento_contable a WHERE a.tipo_origen='CONSUMO' AND a.origen_id=k.kardex_id) LOOP
 PERFORM fn_erp_asiento('CONSUMO',r.kardex_id,'Consumo historico',r.usuario_id,r.fecha::date,fn_erp_par('5.1.01','1.1.03',round(r.cantidad*r.costo_unitario,2)));END LOOP;
END $$;
COMMIT;

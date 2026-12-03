BEGIN;
ALTER TABLE devolucion_venta DROP CONSTRAINT devolucion_venta_total_check;
ALTER TABLE devolucion_venta ADD CONSTRAINT devolucion_venta_total_check CHECK(total>=0), ADD COLUMN costo_no_recuperable numeric(12,2) NOT NULL DEFAULT 0 CHECK(costo_no_recuperable>=0);
ALTER TABLE asiento_contable DROP CONSTRAINT asiento_contable_tipo_origen_check;
ALTER TABLE asiento_contable ADD CONSTRAINT asiento_contable_tipo_origen_check CHECK(tipo_origen IN ('VENTA','COSTO_VENTA','COMPRA','GASTO','NOMINA','PAGO_PROVEEDOR','MERMA','AJUSTE','MANUAL','RECEPCION','DEVOLUCION','NOTA_CREDITO','OBLIGACION','CONSUMO','PRODUCCION','COSTO_TERMINADO','MERMA_TERMINADA','AJUSTE_STOCK','APLICAR_CREDITO','REDONDEO_REC','COBRO_VENTA','REVERSO_COBRO','CREDITO_VENTA','MOV_CAJA','MERMA_CANCELADA'));
CREATE UNIQUE INDEX ux_asiento_merma_cancelada ON asiento_contable(origen_id) WHERE tipo_origen='MERMA_CANCELADA';
CREATE FUNCTION fn_costo_pedido_contabilizado(p_id bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$
 SELECT coalesce(sum(d.debe),0) FROM public.asiento_contable a JOIN public.asiento_detalle d USING(asiento_id) JOIN public.cuenta_contable c USING(cuenta_id)
 WHERE c.codigo='5.1.01' AND a.estado='MAYORIZADO' AND ((a.tipo_origen='CONSUMO' AND a.origen_id IN(SELECT kardex_id FROM public.kardex_movimiento WHERE pedido_id=p_id AND tipo='SALIDA_VENTA')) OR (a.tipo_origen='COSTO_TERMINADO' AND a.origen_id IN(SELECT movimiento_producto_id FROM public.movimiento_producto WHERE pedido_id=p_id AND tipo='VENTA')))
$$;
CREATE FUNCTION fn_costo_devolucion_venta() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF TG_WHEN='BEFORE' THEN NEW.costo_no_recuperable:=public.fn_costo_pedido_contabilizado(NEW.pedido_id);RETURN NEW;END IF;
 IF NEW.costo_no_recuperable>0 THEN PERFORM public.fn_erp_asiento('MERMA_CANCELADA',NEW.devolucion_venta_id,'Costo no recuperable por devolución o cancelación',NEW.usuario_id,NEW.fecha::date,public.fn_erp_par('5.1.02','5.1.01',NEW.costo_no_recuperable));END IF;
 RETURN NEW;
END $$;
UPDATE devolucion_venta SET costo_no_recuperable=fn_costo_pedido_contabilizado(pedido_id);
DO $$ DECLARE r record;BEGIN FOR r IN SELECT * FROM devolucion_venta WHERE costo_no_recuperable>0 LOOP
 PERFORM fn_erp_asiento('MERMA_CANCELADA',r.devolucion_venta_id,'Reclasificación histórica de costo no recuperable',r.usuario_id,r.fecha::date,fn_erp_par('5.1.02','5.1.01',r.costo_no_recuperable));
END LOOP;END $$;
CREATE TRIGGER trg_costo_devolucion_pre BEFORE INSERT ON devolucion_venta FOR EACH ROW EXECUTE FUNCTION fn_costo_devolucion_venta();
CREATE TRIGGER trg_costo_devolucion_post AFTER INSERT ON devolucion_venta FOR EACH ROW EXECUTE FUNCTION fn_costo_devolucion_venta();
COMMIT;

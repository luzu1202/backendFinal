BEGIN;
ALTER TABLE recepcion_detalle ADD COLUMN importe_base numeric(10,2) NOT NULL DEFAULT 0 CHECK(importe_base>=0);
ALTER TABLE asiento_contable DROP CONSTRAINT asiento_contable_tipo_origen_check;
ALTER TABLE asiento_contable ADD CONSTRAINT asiento_contable_tipo_origen_check CHECK(tipo_origen IN ('VENTA','COSTO_VENTA','COMPRA','GASTO','NOMINA','PAGO_PROVEEDOR','MERMA','AJUSTE','MANUAL','RECEPCION','DEVOLUCION','NOTA_CREDITO','OBLIGACION','CONSUMO','PRODUCCION','COSTO_TERMINADO','MERMA_TERMINADA','AJUSTE_STOCK','APLICAR_CREDITO','REDONDEO_REC'));
CREATE UNIQUE INDEX ux_asiento_redondeo_rec ON asiento_contable(tipo_origen,origen_id) WHERE tipo_origen='REDONDEO_REC';
UPDATE recepcion_detalle SET importe_base=round(cantidad_recibida*costo_unitario,2);
DO $$
DECLARE r record; diff numeric;
BEGIN
 FOR r IN WITH x AS(SELECT d.*,round(sum(cantidad_recibida) OVER(PARTITION BY orden_detalle_id ORDER BY recepcion_detalle_id)*costo_unitario,2)-round((sum(cantidad_recibida) OVER(PARTITION BY orden_detalle_id ORDER BY recepcion_detalle_id)-cantidad_recibida)*costo_unitario,2) correcto FROM recepcion_detalle d WHERE orden_detalle_id IS NOT NULL) SELECT * FROM x WHERE importe_base<>correcto LOOP
 IF EXISTS(SELECT 1 FROM cuenta_por_pagar WHERE recepcion_id=r.recepcion_id) THEN RAISE EXCEPTION 'Recepcion facturada requiere conciliacion de redondeo %',r.recepcion_id;END IF;
 diff:=r.correcto-r.importe_base;
 UPDATE recepcion_detalle SET importe_base=r.correcto WHERE recepcion_detalle_id=r.recepcion_detalle_id;
 PERFORM fn_erp_asiento('REDONDEO_REC',r.recepcion_detalle_id,'Correccion redondeo acumulado recepcion',NULL,CURRENT_DATE,CASE WHEN diff>0 THEN fn_erp_par('1.1.03','2.1.05',diff) ELSE fn_erp_par('2.1.05','1.1.03',-diff) END);
 END LOOP;
END $$;
CREATE FUNCTION fn_importe_recepcion() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE prev numeric; val numeric; c numeric;
BEGIN
 IF NEW.orden_detalle_id IS NULL THEN NEW.importe_base:=round(NEW.cantidad_recibida*NEW.costo_unitario,2);RETURN NEW;END IF;
 SELECT costo_unitario INTO STRICT c FROM public.orden_compra_detalle WHERE orden_detalle_id=NEW.orden_detalle_id FOR UPDATE;
 IF NEW.costo_unitario<>c THEN RAISE EXCEPTION 'Costo de recepcion difiere de orden';END IF;
 SELECT coalesce(sum(cantidad_recibida),0),coalesce(sum(importe_base),0) INTO prev,val FROM public.recepcion_detalle WHERE orden_detalle_id=NEW.orden_detalle_id;
 NEW.importe_base:=round((prev+NEW.cantidad_recibida)*c,2)-val;RETURN NEW;
END $$;
CREATE TRIGGER trg_importe_recepcion BEFORE INSERT ON recepcion_detalle FOR EACH ROW EXECUTE FUNCTION fn_importe_recepcion();
DO $$
DECLARE ddl text;newddl text;
BEGIN
 SELECT pg_get_functiondef('public.fn_erp_contabilizar()'::regprocedure) INTO ddl;
 newddl:=replace(ddl,'v:=round(NEW.cantidad_recibida*NEW.costo_unitario,2);','v:=NEW.importe_base;');
 newddl:=replace(newddl,'sum(round(d.cantidad_recibida*d.costo_unitario,2))','sum(d.importe_base)');
 IF newddl=ddl OR position('v:=NEW.importe_base' in newddl)=0 THEN RAISE EXCEPTION 'Funcion contable inesperada';END IF;EXECUTE newddl;
END $$;
COMMIT;

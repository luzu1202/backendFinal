BEGIN;
INSERT INTO cuenta_contable(codigo,nombre,tipo,naturaleza,padre_id)
SELECT '2.1.06','Anticipos de clientes','PASIVO','ACREEDORA',cuenta_id FROM cuenta_contable WHERE codigo='2' ON CONFLICT(codigo) DO NOTHING;
ALTER TABLE pedido ADD COLUMN responsable_id integer REFERENCES usuario;
ALTER TABLE pago ADD COLUMN responsable_id integer REFERENCES usuario;
ALTER TABLE comprobante ADD COLUMN interno boolean NOT NULL DEFAULT true, ADD COLUMN responsable_id integer REFERENCES usuario, ADD COLUMN documento_origen_id bigint REFERENCES comprobante;
CREATE UNIQUE INDEX ux_factura_interna_pedido ON comprobante(pedido_id) WHERE interno AND tipo='FACTURA' AND pedido_id IS NOT NULL;
CREATE UNIQUE INDEX ux_credito_interno_documento ON comprobante(documento_origen_id) WHERE interno AND tipo='NOTA_CREDITO';
CREATE SEQUENCE sec_comprobante_interno START 1 MAXVALUE 999999999;
ALTER TABLE asiento_contable DROP CONSTRAINT asiento_contable_tipo_origen_check;
ALTER TABLE asiento_contable ADD CONSTRAINT asiento_contable_tipo_origen_check CHECK(tipo_origen IN ('VENTA','COSTO_VENTA','COMPRA','GASTO','NOMINA','PAGO_PROVEEDOR','MERMA','AJUSTE','MANUAL','RECEPCION','DEVOLUCION','NOTA_CREDITO','OBLIGACION','CONSUMO','PRODUCCION','COSTO_TERMINADO','MERMA_TERMINADA','AJUSTE_STOCK','APLICAR_CREDITO','REDONDEO_REC','COBRO_VENTA','REVERSO_COBRO','CREDITO_VENTA'));
CREATE UNIQUE INDEX ux_asiento_venta_documento ON asiento_contable(tipo_origen,origen_id) WHERE tipo_origen IN ('VENTA','COBRO_VENTA','REVERSO_COBRO','CREDITO_VENTA') AND origen_id IS NOT NULL;
CREATE FUNCTION fn_cont_cobro_venta() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE cuenta text;
BEGIN
 IF NEW.estado='APROBADO' AND (TG_OP='INSERT' OR OLD.estado IS DISTINCT FROM NEW.estado) THEN
 SELECT CASE WHEN tipo='EFECTIVO' THEN '1.1.01' ELSE '1.1.02' END INTO STRICT cuenta FROM public.metodo_pago WHERE metodo_id=NEW.metodo_id;
 PERFORM public.fn_erp_asiento('COBRO_VENTA',NEW.pago_id,'Cobro registrado de pedido',NEW.responsable_id,NEW.fecha::date,public.fn_erp_par(cuenta,'2.1.06',NEW.monto));
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_cont_cobro_venta AFTER INSERT OR UPDATE OF estado ON pago FOR EACH ROW EXECUTE FUNCTION fn_cont_cobro_venta();
-- Conciliar cobros anteriores registrados; no se cambian sus datos.
DO $$ DECLARE r record; BEGIN FOR r IN SELECT p.*,m.tipo FROM pago p JOIN metodo_pago m USING(metodo_id) WHERE p.estado='APROBADO' LOOP
 PERFORM fn_erp_asiento('COBRO_VENTA',r.pago_id,'Cobro historico registrado',r.responsable_id,r.fecha::date,fn_erp_par(CASE WHEN r.tipo='EFECTIVO' THEN '1.1.01' ELSE '1.1.02' END,'2.1.06',r.monto)); END LOOP;END $$;
COMMIT;

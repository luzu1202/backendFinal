BEGIN;
INSERT INTO cuenta_contable(codigo,nombre,tipo,naturaleza,padre_id)
SELECT '1.1.08','Cuentas por cobrar clientes','ACTIVO','DEUDORA',cuenta_id FROM cuenta_contable WHERE codigo='1' ON CONFLICT(codigo) DO NOTHING;
CREATE OR REPLACE FUNCTION fn_cont_cobro_venta() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE cuenta text;contrapartida text;
BEGIN
 IF NEW.estado='APROBADO' AND (TG_OP='INSERT' OR OLD.estado IS DISTINCT FROM NEW.estado) THEN
 SELECT CASE WHEN tipo='EFECTIVO' THEN '1.1.01' ELSE '1.1.02' END INTO STRICT cuenta FROM public.metodo_pago WHERE metodo_id=NEW.metodo_id;
 contrapartida:=CASE WHEN EXISTS(SELECT 1 FROM public.comprobante WHERE pedido_id=NEW.pedido_id AND interno AND tipo='FACTURA') THEN '1.1.08' ELSE '2.1.06' END;
 PERFORM public.fn_erp_asiento('COBRO_VENTA',NEW.pago_id,'Cobro registrado de pedido',NEW.responsable_id,NEW.fecha::date,public.fn_erp_par(cuenta,contrapartida,NEW.monto));
 END IF;
 RETURN NEW;
END $$;
COMMIT;

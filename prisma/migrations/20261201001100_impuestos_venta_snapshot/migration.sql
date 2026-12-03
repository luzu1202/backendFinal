BEGIN;
ALTER TABLE pedidodetalle ADD COLUMN impuesto_id integer REFERENCES impuesto, ADD COLUMN tasa_iva numeric(5,2) CHECK(tasa_iva>=0 AND tasa_iva<=100);
ALTER TABLE pedido ADD COLUMN impuesto_envio_id integer REFERENCES impuesto, ADD COLUMN tasa_iva_envio numeric(5,2) CHECK(tasa_iva_envio>=0 AND tasa_iva_envio<=100);
-- Pedidos anteriores: no se alteran sus importes ni comprobantes; se conserva la tasa registrada disponible al migrar.
UPDATE pedidodetalle d SET impuesto_id=p.impuesto_id,tasa_iva=i.porcentaje FROM producto p JOIN impuesto i USING(impuesto_id) WHERE p.producto_id=d.producto_id;
UPDATE pedido SET impuesto_envio_id=i.impuesto_id,tasa_iva_envio=i.porcentaje FROM impuesto i WHERE costo_envio>0 AND i.codigo='IVA15';
ALTER TABLE pedidodetalle ADD CONSTRAINT ck_pedidodet_impuesto_snapshot CHECK(impuesto_id IS NOT NULL AND tasa_iva IS NOT NULL);
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_envio_snapshot CHECK((costo_envio=0 AND impuesto_envio_id IS NULL AND tasa_iva_envio IS NULL) OR (costo_envio>0 AND impuesto_envio_id IS NOT NULL AND tasa_iva_envio IS NOT NULL));
CREATE FUNCTION fn_pedido_impuesto_snapshot() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF TG_TABLE_NAME='pedidodetalle' THEN
  IF TG_OP='INSERT' THEN SELECT p.impuesto_id,i.porcentaje INTO STRICT NEW.impuesto_id,NEW.tasa_iva FROM public.producto p JOIN public.impuesto i USING(impuesto_id) WHERE producto_id=NEW.producto_id;
  ELSIF NEW.producto_id IS DISTINCT FROM OLD.producto_id OR NEW.impuesto_id IS DISTINCT FROM OLD.impuesto_id OR NEW.tasa_iva IS DISTINCT FROM OLD.tasa_iva THEN RAISE EXCEPTION 'Impuesto del pedido no editable'; END IF;
 ELSE
  IF TG_OP='INSERT' THEN
   IF NEW.costo_envio>0 THEN SELECT impuesto_id,porcentaje INTO STRICT NEW.impuesto_envio_id,NEW.tasa_iva_envio FROM public.impuesto WHERE codigo='IVA15' AND activo;
   ELSE NEW.impuesto_envio_id:=NULL;NEW.tasa_iva_envio:=NULL;END IF;
  ELSIF NEW.impuesto_envio_id IS DISTINCT FROM OLD.impuesto_envio_id OR NEW.tasa_iva_envio IS DISTINCT FROM OLD.tasa_iva_envio OR NEW.costo_envio IS DISTINCT FROM OLD.costo_envio THEN RAISE EXCEPTION 'Impuesto de envio no editable';END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_pedido_detalle_impuesto BEFORE INSERT OR UPDATE OF producto_id,impuesto_id,tasa_iva ON pedidodetalle FOR EACH ROW EXECUTE FUNCTION fn_pedido_impuesto_snapshot();
CREATE TRIGGER trg_pedido_envio_impuesto BEFORE INSERT OR UPDATE OF costo_envio,impuesto_envio_id,tasa_iva_envio ON pedido FOR EACH ROW EXECUTE FUNCTION fn_pedido_impuesto_snapshot();
COMMIT;

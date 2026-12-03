BEGIN;
-- Costos ponderados de existencias fisicas; no cambia costo historico de lotes.
CREATE FUNCTION fn_actualizar_costo_insumo(p_id integer) RETURNS void LANGUAGE sql SET search_path=pg_catalog,public AS $$
 UPDATE public.insumo i SET costo_promedio=coalesce((SELECT round(sum(cantidad_actual*costo_unitario)/nullif(sum(cantidad_actual),0),8) FROM public.lote_insumo WHERE insumo_id=p_id),0) WHERE i.insumo_id=p_id
$$;
CREATE FUNCTION fn_costo_lote() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
BEGIN
 IF TG_OP='DELETE' THEN PERFORM public.fn_actualizar_costo_insumo(OLD.insumo_id);RETURN OLD;END IF;
 PERFORM public.fn_actualizar_costo_insumo(NEW.insumo_id);RETURN NEW;
END $$;
CREATE TRIGGER trg_costo_lote_insert AFTER INSERT OR DELETE ON lote_insumo FOR EACH ROW EXECUTE FUNCTION fn_costo_lote();
CREATE TRIGGER trg_costo_lote_update AFTER UPDATE OF cantidad_actual,costo_unitario ON lote_insumo FOR EACH ROW EXECUTE FUNCTION fn_costo_lote();
SELECT fn_actualizar_costo_insumo(insumo_id) FROM insumo;
ALTER TABLE receta_detalle ADD CONSTRAINT ck_merma_receta_util CHECK(merma_pct<100);
CREATE FUNCTION fn_stock_producto_lote() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public AS $$
DECLARE p integer;
BEGIN
 p:=CASE WHEN TG_OP='DELETE' THEN OLD.producto_id ELSE NEW.producto_id END;
 UPDATE public.producto SET stock=coalesce((SELECT sum(cantidad_actual) FROM public.lote_producto WHERE producto_id=p AND fecha_caducidad>=CURRENT_DATE),0) WHERE producto_id=p AND almacenable;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $$;
CREATE TRIGGER trg_stock_producto_lote AFTER INSERT OR UPDATE OF cantidad_actual OR DELETE ON lote_producto FOR EACH ROW EXECUTE FUNCTION fn_stock_producto_lote();
COMMIT;

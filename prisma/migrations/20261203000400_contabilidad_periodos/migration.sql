BEGIN;
CREATE TABLE periodo_contable (
 mes DATE PRIMARY KEY CHECK (extract(day FROM mes)=1),
 cerrado BOOLEAN NOT NULL DEFAULT false,
 actualizado_en TIMESTAMPTZ NOT NULL DEFAULT now(),
 usuario_id INTEGER NOT NULL REFERENCES usuario(usuario_id)
);

CREATE FUNCTION fn_erp_bloquear_mes_contable(d DATE) RETURNS void
LANGUAGE sql SET search_path TO pg_catalog,public AS $$
 SELECT pg_advisory_xact_lock(913210,extract(year FROM d)::integer*12+extract(month FROM d)::integer);
$$;

CREATE FUNCTION fn_erp_verificar_mes_contable(d DATE) RETURNS void
LANGUAGE plpgsql SET search_path TO pg_catalog,public AS $$
BEGIN
 PERFORM public.fn_erp_bloquear_mes_contable(d);
 IF EXISTS(SELECT 1 FROM public.periodo_contable WHERE mes=date_trunc('month',d::timestamp)::date AND cerrado)
 THEN RAISE EXCEPTION 'Período contable cerrado' USING ERRCODE='23514'; END IF;
END;
$$;

CREATE FUNCTION fn_erp_guardar_mes_contable() RETURNS trigger
LANGUAGE plpgsql SET search_path TO pg_catalog,public AS $$
DECLARE d DATE;
BEGIN
 IF TG_TABLE_NAME='asiento_detalle' THEN
  FOR d IN SELECT DISTINCT fecha FROM public.asiento_contable
   WHERE asiento_id IN (CASE WHEN TG_OP<>'INSERT' THEN OLD.asiento_id END,
                        CASE WHEN TG_OP<>'DELETE' THEN NEW.asiento_id END)
   ORDER BY fecha LOOP
   PERFORM public.fn_erp_verificar_mes_contable(d);
  END LOOP;
 ELSE
  FOR d IN SELECT DISTINCT fecha FROM unnest(ARRAY[
   CASE WHEN TG_OP<>'INSERT' THEN OLD.fecha END,
   CASE WHEN TG_OP<>'DELETE' THEN NEW.fecha END
  ]) AS s(fecha) WHERE fecha IS NOT NULL ORDER BY fecha LOOP
   PERFORM public.fn_erp_verificar_mes_contable(d);
  END LOOP;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$$;
CREATE TRIGGER trg_erp_mes_asiento BEFORE INSERT OR UPDATE OR DELETE ON asiento_contable
 FOR EACH ROW EXECUTE FUNCTION fn_erp_guardar_mes_contable();
CREATE TRIGGER trg_erp_mes_detalle BEFORE INSERT OR UPDATE OR DELETE ON asiento_detalle
 FOR EACH ROW EXECUTE FUNCTION fn_erp_guardar_mes_contable();

DO $$
DECLARE original text;
BEGIN
 SELECT pg_get_expr(conbin,conrelid) INTO STRICT original FROM pg_constraint
 WHERE conrelid='public.asiento_contable'::regclass AND conname='asiento_contable_tipo_origen_check';
 ALTER TABLE asiento_contable DROP CONSTRAINT asiento_contable_tipo_origen_check;
 EXECUTE format('ALTER TABLE asiento_contable ADD CONSTRAINT asiento_contable_tipo_origen_check CHECK ((%s) OR tipo_origen IN (''BANCO'', ''BANCO_REV'', ''GASTO_REV''))',original);
END;
$$;
CREATE UNIQUE INDEX ux_asiento_finanzas_operacion ON asiento_contable(tipo_origen,origen_id)
 WHERE tipo_origen IN ('BANCO','BANCO_REV','GASTO_REV','GASTO') AND origen_id IS NOT NULL;
COMMIT;

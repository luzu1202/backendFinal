BEGIN;
ALTER TABLE usuario ADD COLUMN cambio_clave BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE sesion_usuario ADD COLUMN ultima_actividad TIMESTAMP(6);
UPDATE sesion_usuario SET ultima_actividad=inicio;
ALTER TABLE sesion_usuario ALTER COLUMN ultima_actividad SET DEFAULT now();
ALTER TABLE sesion_usuario ALTER COLUMN ultima_actividad SET NOT NULL;
ALTER TABLE sesion_usuario ADD COLUMN motivo_fin VARCHAR(18);

CREATE FUNCTION fn_erp_bitacora_inmutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 RAISE EXCEPTION 'La bitácora es de solo lectura' USING ERRCODE='23514';
END;
$$;
CREATE TRIGGER trg_bitacora_inmutable BEFORE UPDATE OR DELETE OR TRUNCATE ON log_evento
 FOR EACH STATEMENT EXECUTE FUNCTION fn_erp_bitacora_inmutable();
CREATE TRIGGER trg_auditoria_inmutable BEFORE UPDATE OR DELETE OR TRUNCATE ON auditoria_cambio
 FOR EACH STATEMENT EXECUTE FUNCTION fn_erp_bitacora_inmutable();

CREATE FUNCTION fn_erp_proyeccion_auditoria(value jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE WHEN value IS NULL THEN NULL ELSE coalesce(jsonb_object_agg(key, val) FILTER (
  WHERE key ~ '(^[a-z_]+_id$|^activo$|^activa$|^estado$|^tipo$|^canal$|^cerrado$|^conciliado$|^acepta_movimiento$|^resultado$)'
   AND (jsonb_typeof(val) IN ('boolean','number','null') OR
        jsonb_typeof(val)='string' AND val #>> '{}' ~ '^[A-Z0-9_:-]{1,40}$')
 ), '{}'::jsonb) END FROM jsonb_each(value) j(key,val)
$$;

CREATE OR REPLACE FUNCTION public.fn_registrar_auditoria() RETURNS trigger
 LANGUAGE plpgsql SET search_path TO pg_catalog,public AS $$
DECLARE before_row jsonb; after_row jsonb; record_id text; actor integer; context text;
BEGIN
 IF TG_OP<>'INSERT' THEN before_row:=to_jsonb(OLD); END IF;
 IF TG_OP<>'DELETE' THEN after_row:=to_jsonb(NEW); END IF;
 record_id:=coalesce(after_row->>TG_ARGV[0],before_row->>TG_ARGV[0]);
 IF TG_NARGS>1 THEN
  record_id:=record_id||':'||coalesce(after_row->>TG_ARGV[1],before_row->>TG_ARGV[1]);
 END IF;
 context:=nullif(current_setting('app.usuario_id',true),'');
 IF context IS NOT NULL THEN actor:=context::integer; END IF;
 IF actor IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.usuario WHERE usuario_id=actor) THEN actor:=NULL; END IF;
 INSERT INTO public.auditoria_cambio(tabla,registro_id,accion,datos_anteriores,datos_nuevos,usuario_id)
 VALUES(TG_TABLE_NAME,left(record_id,60),TG_OP,public.fn_erp_proyeccion_auditoria(before_row),
        CASE WHEN nullif(current_setting('app.erp_solicitud',true),'') IS NOT NULL THEN
          coalesce(public.fn_erp_proyeccion_auditoria(after_row),'{}'::jsonb)||
          jsonb_build_object('solicitud_id',current_setting('app.erp_solicitud',true))
        ELSE public.fn_erp_proyeccion_auditoria(after_row) END,actor);
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$$;
DO $$
DECLARE r record;
BEGIN
 FOR r IN SELECT * FROM (VALUES
  ('orden_compra','orden_id'),('recepcion','recepcion_id'),('cuenta_por_pagar','cxp_id'),
  ('pago_proveedor','pago_proveedor_id'),('ajuste_inventario','ajuste_id'),('merma','merma_id'),
  ('movimiento_producto','movimiento_producto_id'),('pago','pago_id'),('comprobante','comprobante_id'),
  ('empleado','empleado_id'),('contrato','contrato_id'),('asistencia','asistencia_id'),
  ('rol_pago','rol_pago_id'),('periodo_nomina','periodo_id'),('nomina_novedad','novedad_id'),
  ('asiento_contable','asiento_id'),('cuenta_contable','cuenta_id'),('movimiento_bancario','movimiento_id'),
  ('gasto_operativo','gasto_id'),('conciliacion','conciliacion_id'),('periodo_contable','mes')
 ) AS x(tabla,pk)
 LOOP
  EXECUTE format('CREATE TRIGGER trg_erp_auditoria_seg AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria(%L)',r.tabla,r.pk);
 END LOOP;
END;
$$;
COMMIT;

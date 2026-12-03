BEGIN;

ALTER TABLE rol_pago DROP CONSTRAINT rol_pago_estado_check;
ALTER TABLE rol_pago ADD CONSTRAINT rol_pago_estado_check
  CHECK (estado IN ('BORRADOR','DEFINITIVO','APROBADO','PAGADO','ANULADO'));

ALTER TABLE periodo_nomina DROP CONSTRAINT periodo_nomina_estado_check;
ALTER TABLE periodo_nomina ADD CONSTRAINT periodo_nomina_estado_check
  CHECK (estado IN ('ABIERTO','CALCULADO','PAGADO','CERRADO'));

DO $$
DECLARE original text;
BEGIN
  SELECT pg_get_expr(conbin,conrelid) INTO STRICT original FROM pg_constraint
   WHERE conrelid='public.asiento_contable'::regclass AND conname='asiento_contable_tipo_origen_check';
  ALTER TABLE asiento_contable DROP CONSTRAINT asiento_contable_tipo_origen_check;
  EXECUTE format('ALTER TABLE asiento_contable ADD CONSTRAINT asiento_contable_tipo_origen_check CHECK ((%s) OR tipo_origen IN (''NOMINA_PAGO'', ''NOMINA_IESS'', ''NOMINA_PROV'', ''NOMINA_REV''))',original);
END $$;

CREATE UNIQUE INDEX ux_asiento_nomina_operacion ON asiento_contable(tipo_origen,origen_id)
  WHERE tipo_origen IN ('NOMINA','NOMINA_PAGO','NOMINA_IESS','NOMINA_PROV','NOMINA_REV') AND origen_id IS NOT NULL;

INSERT INTO cuenta_contable (codigo,nombre,tipo,naturaleza,padre_id,acepta_movimiento)
SELECT v.codigo,v.nombre,v.tipo,v.naturaleza,p.cuenta_id,true
FROM (VALUES
 ('2.1.07','Obligaciones laborales IESS','PASIVO','ACREEDORA','2'),
 ('2.1.08','Provisiones laborales por pagar','PASIVO','ACREEDORA','2'),
 ('6.1.04','Aportes y provisiones de nómina','GASTO','DEUDORA','6'),
 ('1.1.09','Contrapartida de pagos simulados de nómina','ACTIVO','DEUDORA','1')
) v(codigo,nombre,tipo,naturaleza,padre)
JOIN cuenta_contable p ON p.codigo=v.padre;

COMMIT;

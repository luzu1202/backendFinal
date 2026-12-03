BEGIN;
CREATE TABLE nomina_novedad (
 novedad_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 periodo_id integer NOT NULL REFERENCES periodo_nomina,
 empleado_id integer NOT NULL REFERENCES empleado,
 codigo varchar(20) NOT NULL CHECK(codigo IN ('BONIFICACION','COMISION','ANTICIPO','DESCUENTO_AUT')),
 monto numeric(10,2) NOT NULL CHECK(monto>0),
 referencia varchar(80) NOT NULL CHECK(length(trim(referencia))>0),
 motivo varchar(200) NOT NULL CHECK(length(trim(motivo))>0),
 usuario_id integer NOT NULL REFERENCES usuario,
 creado_en timestamptz NOT NULL DEFAULT now(),
 anulada_en timestamptz,
 anulada_por integer REFERENCES usuario,
 motivo_anulacion varchar(200),
 UNIQUE(periodo_id,empleado_id,referencia),
 CHECK((anulada_en IS NULL AND anulada_por IS NULL AND motivo_anulacion IS NULL) OR (anulada_en IS NOT NULL AND anulada_por IS NOT NULL AND length(trim(motivo_anulacion))>0 AND motivo_anulacion IS NOT NULL))
);
INSERT INTO rubro_nomina(codigo,nombre,tipo) VALUES ('BONIFICACION','Bonificación remunerativa','INGRESO'),('DESCUENTO_AUT','Descuento autorizado','EGRESO') ON CONFLICT(codigo) DO NOTHING;
COMMIT;

BEGIN;
ALTER TABLE cargo ADD COLUMN activo boolean NOT NULL DEFAULT true;
ALTER TABLE empleado ADD COLUMN fecha_salida date CHECK(fecha_salida>=fecha_ingreso);
CREATE TABLE talento_asistencia_auditoria(
 auditoria_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 asistencia_id bigint NOT NULL REFERENCES asistencia,
 usuario_id integer NOT NULL REFERENCES usuario,
 motivo varchar(200) NOT NULL CHECK(length(trim(motivo))>0),
 antes jsonb NOT NULL, despues jsonb NOT NULL,
 fecha timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_talento_asistencia_auditoria_asistencia ON talento_asistencia_auditoria(asistencia_id);
COMMIT;

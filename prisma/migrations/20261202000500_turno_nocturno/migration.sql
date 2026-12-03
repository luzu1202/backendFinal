BEGIN;
ALTER TABLE turno DROP CONSTRAINT turno_check;
ALTER TABLE turno ADD CONSTRAINT turno_check CHECK(hora_fin <> hora_inicio);
COMMIT;

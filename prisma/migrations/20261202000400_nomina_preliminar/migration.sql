BEGIN;
CREATE TABLE talento_parametro_nomina(
 parametro_id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 desde date NOT NULL, hasta date NOT NULL CHECK(hasta>=desde),
 sbu numeric(10,2) NOT NULL CHECK(sbu>0),
 iess_personal numeric(5,2) NOT NULL CHECK(iess_personal BETWEEN 0 AND 100),
 iess_patronal numeric(5,2) NOT NULL CHECK(iess_patronal BETWEEN 0 AND 100),
 fuente_sbu text NOT NULL, fuente_iess text NOT NULL,
 EXCLUDE USING gist (daterange(desde,hasta,'[]') WITH &&)
);
INSERT INTO talento_parametro_nomina(desde,hasta,sbu,iess_personal,iess_patronal,fuente_sbu,fuente_iess)
VALUES ('2026-01-01','2026-12-31',482,9.45,11.15,
'https://www.trabajo.gob.ec/wp-content/uploads/downloads/2026/01/ACUERDO-MINISTERIAL-MDT-2025-195.pdf',
'https://www.iess.gob.ec/afiliacion-cobertura-pf/');
ALTER TABLE rol_pago ADD COLUMN calculo_preliminar jsonb;
COMMIT;

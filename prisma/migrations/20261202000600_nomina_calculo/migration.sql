BEGIN;
ALTER TABLE talento_parametro_nomina
 ADD COLUMN divisor_vacaciones numeric(6,2) NOT NULL DEFAULT 24 CHECK(divisor_vacaciones>0),
 ADD COLUMN ref_vacaciones text NOT NULL DEFAULT 'https://www.trabajo.gob.ec/wp-content/uploads/downloads/2024/01/CODIGO_DEL_TRABAJO.pdf#page=34',
 ADD COLUMN divisor_decimos numeric(6,2) NOT NULL DEFAULT 12 CHECK(divisor_decimos>0),
 ADD COLUMN fondo_reserva numeric(5,2) NOT NULL DEFAULT 8.33 CHECK(fondo_reserva BETWEEN 0 AND 100),
 ADD COLUMN ref_beneficios text NOT NULL DEFAULT 'https://www.trabajo.gob.ec/29-cual-es-el-plazo-y-como-se-debe-realizar-la-solicitud-para-la-acumulacion-del-pago-de-la-decima-tercera-y-decima-cuarta-remuneracion/',
 ADD COLUMN ref_reserva text NOT NULL DEFAULT 'https://www.iess.gob.ec/es/web/afiliado/fondos-de-reserva';
INSERT INTO rubro_nomina(codigo,nombre,tipo) VALUES
 ('DECIMO_13','Décima tercera remuneración','INGRESO'),
 ('DECIMO_14','Décima cuarta remuneración','INGRESO'),
 ('FONDO_RESERVA','Fondo de reserva pagado al trabajador','INGRESO')
 ON CONFLICT(codigo) DO NOTHING;
COMMIT;

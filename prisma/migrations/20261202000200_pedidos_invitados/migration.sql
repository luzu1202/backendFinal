BEGIN;
ALTER TABLE pedido DROP CONSTRAINT ck_pedido_web_usuario;
CREATE TABLE pedido_invitado(
 pedido_id bigint PRIMARY KEY REFERENCES pedido,
 token_hash char(64) NOT NULL UNIQUE,
 nombres varchar(80) NOT NULL, apellidos varchar(80), telefono varchar(25) NOT NULL,
 email varchar(120), tipo_identificacion varchar(10), identificacion varchar(20),
 metodo_id integer NOT NULL REFERENCES metodo_pago,
 CHECK ((tipo_identificacion IS NULL)=(identificacion IS NULL))
);
CREATE FUNCTION fn_pedido_web_identidad() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.canal='WEB' AND NEW.usuario_id IS NULL AND NOT EXISTS(SELECT 1 FROM pedido_invitado WHERE pedido_id=NEW.pedido_id)
 THEN RAISE EXCEPTION 'Pedido web requiere cliente o invitado'; END IF;
 RETURN NEW;
END $$;
CREATE CONSTRAINT TRIGGER trg_pedido_web_identidad AFTER INSERT OR UPDATE ON pedido DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION fn_pedido_web_identidad();
COMMIT;

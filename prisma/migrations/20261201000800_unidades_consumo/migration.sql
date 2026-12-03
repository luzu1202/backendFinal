BEGIN;
ALTER TABLE insumo_presentacion ADD COLUMN uso varchar(7) NOT NULL DEFAULT 'COMPRA' CHECK(uso IN ('COMPRA','CONSUMO','AMBOS'));
CREATE TABLE receta_detalle_presentacion(
 receta_id integer NOT NULL, insumo_id integer NOT NULL,
 presentacion_id integer NOT NULL REFERENCES insumo_presentacion,
 nombre varchar(60) NOT NULL, factor numeric(14,4) NOT NULL CHECK(factor>0),
 cantidad_consumo numeric(14,4) NOT NULL CHECK(cantidad_consumo>0),
 PRIMARY KEY(receta_id,insumo_id),
 FOREIGN KEY(receta_id,insumo_id) REFERENCES receta_detalle(receta_id,insumo_id) ON DELETE CASCADE
);
COMMIT;

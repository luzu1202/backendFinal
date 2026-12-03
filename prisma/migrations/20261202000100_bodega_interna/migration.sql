BEGIN;
LOCK TABLE bodega, stock_insumo, lote_insumo, lote_producto, kardex_movimiento, reserva_lote IN SHARE ROW EXCLUSIVE MODE;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM bodega WHERE bodega_id=1) THEN RAISE EXCEPTION 'Falta bodega operativa 1'; END IF; END $$;
CREATE TEMP TABLE central_stock ON COMMIT DROP AS SELECT insumo_id,sum(cantidad) cantidad FROM stock_insumo GROUP BY insumo_id;
CREATE TEMP TABLE central_origen ON COMMIT DROP AS SELECT insumo_id,bodega_id,cantidad FROM stock_insumo WHERE bodega_id<>1 AND cantidad>0;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM stock_insumo s FULL JOIN (SELECT insumo_id,bodega_id,sum(cantidad_actual) cantidad FROM lote_insumo GROUP BY 1,2) l USING(insumo_id,bodega_id) WHERE COALESCE(s.cantidad,0)<>COALESCE(l.cantidad,0)) THEN RAISE EXCEPTION 'Stock y lotes no concilian antes de centralizar'; END IF;
END $$;
ALTER TABLE kardex_movimiento DROP CONSTRAINT kardex_movimiento_tipo_check;
ALTER TABLE kardex_movimiento ADD CONSTRAINT kardex_movimiento_tipo_check CHECK(tipo IN ('ENTRADA_COMPRA','SALIDA_VENTA','SALIDA_MERMA','AJUSTE_POSITIVO','AJUSTE_NEGATIVO','DEVOLUCION_PROVEEDOR','TRANSFERENCIA_ENTRADA','TRANSFERENCIA_SALIDA','CENTRALIZACION_ENTRADA','CENTRALIZACION_SALIDA'));
UPDATE lote_insumo SET bodega_id=1 WHERE bodega_id<>1;
UPDATE lote_producto SET bodega_id=1 WHERE bodega_id<>1;
UPDATE stock_insumo SET cantidad=0 WHERE bodega_id<>1 AND cantidad<>0;
INSERT INTO stock_insumo(insumo_id,bodega_id,cantidad) SELECT insumo_id,1,cantidad FROM central_stock ON CONFLICT(insumo_id,bodega_id) DO UPDATE SET cantidad=excluded.cantidad;
INSERT INTO kardex_movimiento(insumo_id,bodega_id,tipo,cantidad,saldo_posterior,observacion)
SELECT insumo_id,bodega_id,'CENTRALIZACION_SALIDA',cantidad,0,'Centralización interna sin efecto contable' FROM central_origen
UNION ALL SELECT o.insumo_id,1,'CENTRALIZACION_ENTRADA',sum(o.cantidad),s.cantidad,'Centralización interna sin efecto contable' FROM central_origen o JOIN central_stock s USING(insumo_id) GROUP BY o.insumo_id,s.cantidad;
UPDATE bodega SET activa=(bodega_id=1);
UPDATE bodega SET nombre='Bodega interna' WHERE bodega_id=1;
ALTER TABLE bodega ADD CONSTRAINT ck_bodega_operativa_unica CHECK(activa=(bodega_id=1));
ALTER TABLE lote_insumo ADD CONSTRAINT ck_lote_insumo_bodega_interna CHECK(bodega_id=1);
ALTER TABLE lote_producto ADD CONSTRAINT ck_lote_producto_bodega_interna CHECK(bodega_id=1);
ALTER TABLE stock_insumo ADD CONSTRAINT ck_stock_bodega_interna CHECK(bodega_id=1 OR cantidad=0);
CREATE FUNCTION fn_recepcion_bodega_interna() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.bodega_id<>1 THEN RAISE EXCEPTION 'Recepción fuera de bodega interna'; END IF; RETURN NEW; END $$;
CREATE TRIGGER trg_recepcion_bodega_interna BEFORE INSERT OR UPDATE OF bodega_id ON recepcion FOR EACH ROW EXECUTE FUNCTION fn_recepcion_bodega_interna();
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM central_stock s LEFT JOIN (SELECT insumo_id,sum(cantidad_actual) cantidad FROM lote_insumo GROUP BY insumo_id) l USING(insumo_id) WHERE s.cantidad<>COALESCE(l.cantidad,0)) THEN RAISE EXCEPTION 'Centralización alteró saldos'; END IF;
END $$;
COMMIT;

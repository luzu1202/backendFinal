BEGIN;

CREATE TABLE proveedor_insumo (
    proveedor_id integer NOT NULL REFERENCES proveedor(proveedor_id) ON DELETE RESTRICT,
    insumo_id integer NOT NULL REFERENCES insumo(insumo_id) ON DELETE RESTRICT,
    costo_base numeric(18,8) NOT NULL CHECK (costo_base > 0),
    preferente boolean NOT NULL DEFAULT false,
    activo boolean NOT NULL DEFAULT true,
    PRIMARY KEY (proveedor_id, insumo_id),
    CHECK (activo OR NOT preferente)
);

CREATE INDEX ix_proveedor_insumo_insumo ON proveedor_insumo(insumo_id);
CREATE UNIQUE INDEX ux_proveedor_insumo_preferente ON proveedor_insumo(insumo_id) WHERE preferente;

INSERT INTO proveedor_insumo (proveedor_id,insumo_id,costo_base,preferente,activo)
SELECT p.proveedor_id,i.insumo_id,v.costo,i.activo,i.activo
FROM (VALUES
    ('1790000001001','INS-CARNE',0.00650000::numeric),
    ('1790000001001','INS-TOC',0.00800000::numeric),
    ('1790000002001','INS-PAN',0.30000000::numeric),
    ('1790000002001','INS-PIE',0.90000000::numeric),
    ('1790000002001','INS-GALL',0.19000000::numeric),
    ('1790000003001','INS-LECH',0.00200000::numeric),
    ('1790000003001','INS-TOM',0.00140000::numeric),
    ('1790000003001','INS-PAPA',0.00120000::numeric),
    ('1790000003001','INS-LIMON',0.00380000::numeric),
    ('1790000004001','INS-QUESO',0.20000000::numeric),
    ('1790000004001','INS-HELV',0.00400000::numeric),
    ('1790000004001','INS-LECHE',0.00120000::numeric),
    ('1790000004001','INS-HELC',0.00450000::numeric),
    ('1790000005001','INS-ALITA',0.25000000::numeric),
    ('1790000006001','INS-SBRASA',0.00350000::numeric),
    ('1790000006001','INS-SPIC',0.00450000::numeric),
    ('1790000006001','INS-SBUF',0.00400000::numeric),
    ('1790000006001','INS-SMIEL',0.00400000::numeric),
    ('1790000007001','INS-COLA',0.50000000::numeric),
    ('1790000007001','INS-NAR',0.50000000::numeric),
    ('1790000007001','INS-LIM',0.50000000::numeric),
    ('1790000007001','INS-MANZ',0.50000000::numeric),
    ('1790000007001','INS-AGUA-B',0.27000000::numeric),
    ('1790000007001','INS-TE-B',0.55000000::numeric),
    ('1790000008001','INS-ACE',0.00180000::numeric),
    ('1790000008001','INS-AZUCAR',0.00125000::numeric),
    ('1790000008001','INS-AGUA-P',0.00022500::numeric)
) v(ruc,codigo,costo)
JOIN proveedor p USING (ruc)
JOIN insumo i USING (codigo);

WITH formatos(codigo,nombre,tipo,factor) AS (VALUES
    ('INS-PIE','Caja de 6 porciones','EMPAQUE',6),
    ('INS-GALL','Caja de 12 unidades','EMPAQUE',12),
    ('INS-AGUA-B','Paquete de 24 botellas','EMPAQUE',24),
    ('INS-TE-B','Caja de 12 botellas','EMPAQUE',12),
    ('INS-MANZ','Caja de 24 botellas','EMPAQUE',24),
    ('INS-LIMON','Botella de 1 litro','VOLUMEN',1000),
    ('INS-AZUCAR','Funda de 1 kg','PESO',1000),
    ('INS-AGUA-P','Botellon de 20 litros','VOLUMEN',20000)
), reused AS (
    SELECT DISTINCT ON (i.insumo_id) pr.presentacion_id, i.insumo_id, f.nombre
    FROM formatos f JOIN insumo i USING (codigo)
    JOIN insumo_presentacion pr ON pr.insumo_id=i.insumo_id AND pr.factor=f.factor
    WHERE pr.activa AND pr.uso IN ('COMPRA','AMBOS')
    ORDER BY i.insumo_id, (pr.nombre=f.nombre) DESC, pr.presentacion_id
), renamed AS (
    UPDATE insumo_presentacion pr SET nombre=r.nombre FROM reused r
    WHERE pr.presentacion_id=r.presentacion_id AND pr.nombre<>r.nombre
    AND NOT EXISTS (SELECT FROM insumo_presentacion x WHERE x.insumo_id=r.insumo_id AND x.nombre=r.nombre)
)
INSERT INTO insumo_presentacion(insumo_id,nombre,tipo,factor,activa,uso)
SELECT i.insumo_id,f.nombre,f.tipo,f.factor,true,'COMPRA'
FROM formatos f JOIN insumo i USING (codigo)
WHERE NOT EXISTS (SELECT FROM reused r WHERE r.insumo_id=i.insumo_id)
ON CONFLICT (insumo_id,nombre) DO UPDATE
SET tipo=excluded.tipo,factor=excluded.factor,activa=true,
    uso=CASE WHEN insumo_presentacion.uso='CONSUMO' THEN 'AMBOS' ELSE insumo_presentacion.uso END;

COMMIT;

INSERT INTO rubro_nomina(codigo,nombre,tipo) VALUES ('RECARGO_NOCTURNO','Recargo nocturno ordinario','INGRESO') ON CONFLICT(codigo) DO NOTHING;

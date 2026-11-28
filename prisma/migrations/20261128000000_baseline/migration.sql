--
-- PostgreSQL database dump
--


-- Dumped from database version 18.6
-- Dumped by pg_dump version 18.6

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA IF NOT EXISTS public;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: fn_asiento_detalle_editable(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_asiento_detalle_editable() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE k bigint; estado text;
BEGIN
 FOR k IN SELECT DISTINCT x FROM unnest(ARRAY[CASE WHEN TG_OP<>'INSERT' THEN OLD.asiento_id END,CASE WHEN TG_OP<>'DELETE' THEN NEW.asiento_id END]) x WHERE x IS NOT NULL ORDER BY x LOOP
  SELECT a.estado INTO estado FROM public.asiento_contable a WHERE a.asiento_id=k FOR UPDATE;
  IF estado IS DISTINCT FROM 'BORRADOR' THEN RAISE EXCEPTION 'Asiento no editable'; END IF;
 END LOOP;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;


--
-- Name: fn_descontar_inventario(bigint, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_descontar_inventario(p_pedido_id bigint, p_bodega_id integer DEFAULT 1) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE r record; l record; resto numeric(12,3); tomar numeric(12,3); saldo numeric(12,3); n integer:=0;
actor integer:=NULLIF(current_setting('app.usuario_id',true),'')::integer;
estado text;
BEGIN
 SELECT e.codigo INTO estado FROM public.pedido p JOIN public.estado_pedido e USING(estado_id)
 WHERE p.pedido_id=p_pedido_id FOR UPDATE OF p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pedido inexistente'; END IF;
 IF EXISTS (SELECT 1 FROM public.kardex_movimiento WHERE pedido_id=p_pedido_id AND tipo='SALIDA_VENTA') THEN RETURN 0; END IF;
 IF estado <> 'EN_PREPARACION' THEN RAISE EXCEPTION 'Pedido no esta en preparacion'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.bodega WHERE bodega_id=p_bodega_id AND activa) THEN RAISE EXCEPTION 'Bodega no disponible'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.pedidodetalle WHERE pedido_id=p_pedido_id) THEN RAISE EXCEPTION 'Pedido sin detalle'; END IF;
 -- Las opciones se validan contra los grupos y cantidades del catalogo.
 IF EXISTS(
 SELECT 1 FROM public.pedidodetalle d JOIN public.producto_grupo_modificador pg USING(producto_id)
 JOIN public.grupo_modificador g USING(grupo_id)
 WHERE d.pedido_id=p_pedido_id AND (SELECT count(*) FROM public.pedidodetalle_modificador dm
 JOIN public.opcion_modificador o USING(opcion_id) WHERE dm.pedidodetalle_id=d.pedidodetalle_id AND o.grupo_id=g.grupo_id AND o.activa)
 NOT BETWEEN g.min_selecciones AND g.max_selecciones)
 OR EXISTS(SELECT 1 FROM public.pedidodetalle d JOIN public.pedidodetalle_modificador dm USING(pedidodetalle_id)
 JOIN public.opcion_modificador o USING(opcion_id)
 WHERE d.pedido_id=p_pedido_id AND (NOT o.activa OR NOT EXISTS(SELECT 1 FROM public.producto_grupo_modificador pg WHERE pg.producto_id=d.producto_id AND pg.grupo_id=o.grupo_id)))
 THEN RAISE EXCEPTION 'Modificadores invalidos'; END IF;
 -- No se acepta un producto sin receta ni un combo sin componentes.
 IF EXISTS (SELECT 1 FROM public.pedidodetalle d JOIN public.producto p USING(producto_id)
 WHERE d.pedido_id=p_pedido_id AND (NOT p.activo OR (p.tipo='COMBO' AND NOT EXISTS(
 SELECT 1 FROM public.combo_componente cc WHERE cc.combo_id=p.producto_id)))) THEN
 RAISE EXCEPTION 'Producto no disponible o combo sin componentes'; END IF;
 IF EXISTS(
 WITH componentes AS (
 SELECT d.pedidodetalle_id,d.producto_id FROM public.pedidodetalle d JOIN public.producto p USING(producto_id)
 WHERE d.pedido_id=p_pedido_id AND p.tipo='SIMPLE'
 UNION ALL
 SELECT d.pedidodetalle_id,cc.producto_id FROM public.pedidodetalle d JOIN public.combo_componente cc ON cc.combo_id=d.producto_id
 WHERE d.pedido_id=p_pedido_id
 )
 SELECT 1 FROM componentes c JOIN public.producto p USING(producto_id)
 WHERE NOT p.activo OR p.tipo<>'SIMPLE' OR
 (NOT EXISTS(SELECT 1 FROM public.receta rr JOIN public.receta_detalle rd USING(receta_id) WHERE rr.producto_id=c.producto_id AND rr.activa)
 AND NOT EXISTS(SELECT 1 FROM public.pedidodetalle_modificador dm JOIN public.opcion_modificador o USING(opcion_id)
 JOIN public.producto_grupo_modificador pg ON pg.grupo_id=o.grupo_id AND pg.producto_id=c.producto_id
 JOIN public.receta rr ON rr.opcion_id=o.opcion_id AND rr.activa JOIN public.receta_detalle rd USING(receta_id)
 WHERE dm.pedidodetalle_id=c.pedidodetalle_id AND o.activa))
 ) THEN RAISE EXCEPTION 'Componente sin receta activa'; END IF;
 FOR r IN
 SELECT insumo_id, round(sum(cant),3) cant FROM (
 SELECT rd.insumo_id, x.qty * rd.cantidad * (1+rd.merma_pct/100)/rc.rendimiento cant
 FROM (
 SELECT d.producto_id,d.cantidad::numeric qty FROM public.pedidodetalle d JOIN public.producto p USING(producto_id)
 WHERE d.pedido_id=p_pedido_id AND p.tipo='SIMPLE'
 UNION ALL
 SELECT cc.producto_id,d.cantidad::numeric*cc.cantidad FROM public.pedidodetalle d
 JOIN public.producto p ON p.producto_id=d.producto_id JOIN public.combo_componente cc ON cc.combo_id=d.producto_id
 WHERE d.pedido_id=p_pedido_id AND p.tipo='COMBO'
 ) x JOIN public.receta rc ON rc.producto_id=x.producto_id AND rc.activa JOIN public.receta_detalle rd USING(receta_id)
 UNION ALL
 SELECT rd.insumo_id,d.cantidad*rd.cantidad*(1+rd.merma_pct/100)/rc.rendimiento
 FROM public.pedidodetalle d JOIN public.pedidodetalle_modificador dm USING(pedidodetalle_id)
 JOIN public.receta rc ON rc.opcion_id=dm.opcion_id AND rc.activa JOIN public.receta_detalle rd USING(receta_id)
 WHERE d.pedido_id=p_pedido_id
 ) t GROUP BY insumo_id ORDER BY insumo_id
 LOOP
  resto:=r.cant;
  IF resto<=0 THEN CONTINUE; END IF;
  SELECT cantidad INTO saldo FROM public.stock_insumo WHERE insumo_id=r.insumo_id AND bodega_id=p_bodega_id FOR UPDATE;
  IF NOT FOUND OR saldo<resto THEN RAISE EXCEPTION 'Stock insuficiente del insumo %',r.insumo_id; END IF;
  FOR l IN SELECT lote_id,cantidad_actual,costo_unitario FROM public.lote_insumo
   WHERE insumo_id=r.insumo_id AND bodega_id=p_bodega_id AND cantidad_actual>0 AND fecha_ingreso<=CURRENT_DATE AND fecha_caducidad>=CURRENT_DATE
   ORDER BY fecha_caducidad,lote_id FOR UPDATE
  LOOP
   EXIT WHEN resto<=0;
   tomar:=least(l.cantidad_actual,resto);
   UPDATE public.lote_insumo SET cantidad_actual=cantidad_actual-tomar WHERE lote_id=l.lote_id;
   UPDATE public.stock_insumo SET cantidad=cantidad-tomar WHERE insumo_id=r.insumo_id AND bodega_id=p_bodega_id RETURNING cantidad INTO saldo;
   INSERT INTO public.kardex_movimiento(insumo_id,bodega_id,lote_id,tipo,cantidad,saldo_posterior,costo_unitario,pedido_id,usuario_id)
   VALUES(r.insumo_id,p_bodega_id,l.lote_id,'SALIDA_VENTA',tomar,saldo,l.costo_unitario,p_pedido_id,actor);
   resto:=resto-tomar; n:=n+1;
  END LOOP;
  IF resto>0 THEN RAISE EXCEPTION 'Lotes vigentes insuficientes para insumo %',r.insumo_id; END IF;
 END LOOP;
 IF n=0 THEN RAISE EXCEPTION 'Pedido sin recetas consumibles'; END IF;
 RETURN n;
END $$;


--
-- Name: fn_normalizar_usuario(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_normalizar_usuario() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    NEW.email := LOWER(BTRIM(NEW.email));
    NEW.nombres := BTRIM(NEW.nombres);
    NEW.apellidos := BTRIM(NEW.apellidos);

    IF NEW.nombres = '' OR NEW.apellidos = '' THEN
        RAISE EXCEPTION
            'Los nombres y apellidos son obligatorios';
    END IF;

    IF TG_OP = 'UPDATE' THEN
        NEW.actualizado_en := CURRENT_TIMESTAMP;

        IF NEW.email IS DISTINCT FROM OLD.email THEN
            NEW.email_verificado := FALSE;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: fn_obtener_permisos_usuario(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_obtener_permisos_usuario(p_usuario_id integer) RETURNS TABLE(permiso_id integer, codigo_permiso text, codigo_modulo text)
    LANGUAGE sql STABLE
    SET search_path TO 'pg_catalog', 'public'
    AS $$
    SELECT DISTINCT
        p.permiso_id,
        p.codigo::TEXT,
        m.codigo::TEXT
    FROM public.usuario u
    JOIN public.usuario_rol ur
        ON ur.usuario_id = u.usuario_id
    JOIN public.rol_permiso rp
        ON rp.rol_id = ur.rol_id
    JOIN public.permiso p
        ON p.permiso_id = rp.permiso_id
    JOIN public.modulo m
        ON m.modulo_id = p.modulo_id
    WHERE u.usuario_id = p_usuario_id
      AND u.activo = TRUE
      AND ur.activo = TRUE
      AND p.activo = TRUE
      AND m.activo = TRUE;
$$;


--
-- Name: fn_obtener_roles_usuario(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_obtener_roles_usuario(p_usuario_id integer) RETURNS TABLE(rol_id smallint, nombre_rol text)
    LANGUAGE sql STABLE
    SET search_path TO 'pg_catalog', 'public'
    AS $$
    SELECT DISTINCT
        r.rol_id,
        r.nombre::TEXT
    FROM public.usuario u
    JOIN public.usuario_rol ur
        ON ur.usuario_id = u.usuario_id
    JOIN public.rol r
        ON r.rol_id = ur.rol_id
    WHERE u.usuario_id = p_usuario_id
      AND u.activo = TRUE
      AND ur.activo = TRUE;
$$;


--
-- Name: fn_pedido_historial(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_pedido_historial() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
BEGIN
 IF TG_OP='INSERT' OR OLD.estado_id IS DISTINCT FROM NEW.estado_id THEN
  INSERT INTO public.pedido_estado_historial(pedido_id,estado_id,usuario_id)
  VALUES(NEW.pedido_id,NEW.estado_id,NULLIF(current_setting('app.usuario_id',true),'')::integer);
 END IF;
 RETURN NEW;
END $$;


--
-- Name: fn_pedido_inventario(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_pedido_inventario() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
BEGIN
 IF (SELECT codigo FROM public.estado_pedido WHERE estado_id=NEW.estado_id)='EN_PREPARACION' THEN
  IF TG_OP='INSERT' THEN RAISE EXCEPTION 'Crear pedido y detalle antes de preparar'; END IF;
  IF OLD.estado_id IS DISTINCT FROM NEW.estado_id THEN PERFORM public.fn_descontar_inventario(NEW.pedido_id,1); END IF;
 END IF;
 RETURN NEW;
END $$;


--
-- Name: fn_registrar_auditoria(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_registrar_auditoria() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE
    v_anterior JSONB;
    v_nuevo JSONB;
    v_registro TEXT;
    v_actor INTEGER;
    v_contexto TEXT;
BEGIN

    IF TG_OP <> 'INSERT' THEN
        v_anterior := TO_JSONB(OLD);
    END IF;

    IF TG_OP <> 'DELETE' THEN
        v_nuevo := TO_JSONB(NEW);
    END IF;

    -- Identificador del registro
    v_registro := COALESCE(
        v_nuevo ->> TG_ARGV[0],
        v_anterior ->> TG_ARGV[0]
    );

    -- Soporte para claves primarias compuestas
    IF TG_NARGS > 1 THEN
        v_registro := v_registro || ':' ||
            COALESCE(
                v_nuevo ->> TG_ARGV[1],
                v_anterior ->> TG_ARGV[1]
            );
    END IF;

    -- Usuario responsable de la operacion
    v_contexto := NULLIF(
        CURRENT_SETTING(
            'app.usuario_id',
            TRUE
        ),
        ''
    );

    IF v_contexto IS NOT NULL THEN
        v_actor := v_contexto::INTEGER;

        IF NOT EXISTS (
            SELECT 1
            FROM public.usuario
            WHERE usuario_id = v_actor
        ) THEN
            RAISE EXCEPTION
                'Usuario de auditoria inexistente';
        END IF;
    END IF;

    -- Excluir contrasenas y datos sensibles
    v_anterior := v_anterior - ARRAY[
        'password_hash',
        'password',
        'token',
        'refresh_token',
        'access_token',
        'telefono',
        'identificacion',
        'email',
        'nombres',
        'apellidos'
    ];

    v_nuevo := v_nuevo - ARRAY[
        'password_hash',
        'password',
        'token',
        'refresh_token',
        'access_token',
        'telefono',
        'identificacion',
        'email',
        'nombres',
        'apellidos'
    ];

    -- Registrar la operacion
    INSERT INTO public.auditoria_cambio (
        tabla,
        registro_id,
        accion,
        datos_anteriores,
        datos_nuevos,
        usuario_id,
        fecha
    )
    VALUES (
        TG_TABLE_NAME,
        v_registro,
        TG_OP,
        v_anterior,
        v_nuevo,
        v_actor,
        CURRENT_TIMESTAMP
    );

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: fn_revocar_sesiones(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_revocar_sesiones(p_usuario_id integer) RETURNS integer
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE
    v_total INTEGER;
BEGIN
    UPDATE public.sesion_usuario
    SET fin = GREATEST(
        CURRENT_TIMESTAMP::TIMESTAMP,
        inicio
    )
    WHERE usuario_id = p_usuario_id
      AND resultado = 'EXITO'
      AND fin IS NULL;

    GET DIAGNOSTICS v_total = ROW_COUNT;

    RETURN v_total;
END;
$$;


--
-- Name: fn_seguridad_cambio_permiso(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_seguridad_cambio_permiso() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_usuario RECORD;
    v_rol_anterior SMALLINT;
    v_rol_nuevo SMALLINT;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        v_rol_anterior := OLD.rol_id;
    END IF;

    IF TG_OP <> 'DELETE' THEN
        v_rol_nuevo := NEW.rol_id;
    END IF;

    FOR v_usuario IN
        SELECT DISTINCT ur.usuario_id
        FROM public.usuario_rol ur
        WHERE ur.rol_id IN (
            v_rol_anterior,
            v_rol_nuevo
        )
        AND ur.activo = TRUE
    LOOP
        PERFORM public.fn_revocar_sesiones(
            v_usuario.usuario_id
        );
    END LOOP;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: fn_seguridad_cambio_rol(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_seguridad_cambio_rol() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN

        PERFORM public.fn_revocar_sesiones(
            OLD.usuario_id
        );

        RETURN OLD;

    ELSIF TG_OP = 'UPDATE' THEN

        IF NEW IS DISTINCT FROM OLD THEN
            PERFORM public.fn_revocar_sesiones(
                OLD.usuario_id
            );

            IF NEW.usuario_id IS DISTINCT FROM OLD.usuario_id THEN
                PERFORM public.fn_revocar_sesiones(
                    NEW.usuario_id
                );
            END IF;
        END IF;

    ELSE

        PERFORM public.fn_revocar_sesiones(
            NEW.usuario_id
        );

    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: fn_seguridad_cambio_usuario(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_seguridad_cambio_usuario() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.password_hash IS DISTINCT FROM OLD.password_hash
       OR NEW.rol_id IS DISTINCT FROM OLD.rol_id
       OR NEW.email IS DISTINCT FROM OLD.email
       OR NEW.activo IS DISTINCT FROM OLD.activo
    THEN
        PERFORM public.fn_revocar_sesiones(
            NEW.usuario_id
        );
    END IF;

    RETURN NEW;
END;
$$;


--
-- Name: fn_sincronizar_usuario_rol(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_sincronizar_usuario_rol() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.rol_id IS DISTINCT FROM NEW.rol_id THEN

            UPDATE public.usuario_rol
            SET activo = FALSE
            WHERE usuario_id = NEW.usuario_id
              AND rol_id = OLD.rol_id;

        ELSE
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO public.usuario_rol (
        usuario_id,
        rol_id,
        activo
    )
    VALUES (
        NEW.usuario_id,
        NEW.rol_id,
        TRUE
    )
    ON CONFLICT (usuario_id, rol_id)
    DO UPDATE SET
        activo = TRUE,
        asignado_en = CURRENT_TIMESTAMP;

    RETURN NEW;
END;
$$;


--
-- Name: fn_touch_negocio(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_touch_negocio() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
BEGIN NEW.actualizado_en:=CURRENT_TIMESTAMP; RETURN NEW; END $$;


--
-- Name: fn_usuario_acceso_modulo(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_usuario_acceso_modulo(p_usuario_id integer, p_modulo text) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'pg_catalog', 'public'
    AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.fn_obtener_permisos_usuario(
            p_usuario_id
        ) p
        WHERE p.codigo_modulo = UPPER(p_modulo)
    );
$$;


--
-- Name: fn_usuario_es_superadmin(integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_usuario_es_superadmin(p_usuario_id integer) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'pg_catalog', 'public'
    AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.fn_obtener_roles_usuario(
            p_usuario_id
        ) r
        WHERE r.nombre_rol = 'SUPER_ADMIN'
    );
$$;


--
-- Name: fn_usuario_tiene_permiso(integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_usuario_tiene_permiso(p_usuario_id integer, p_permiso text) RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path TO 'pg_catalog', 'public'
    AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.fn_obtener_permisos_usuario(
            p_usuario_id
        ) p
        WHERE p.codigo_permiso = p_permiso
    );
$$;


--
-- Name: fn_validar_asiento(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_validar_asiento() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
DECLARE d numeric; h numeric; n bigint;
BEGIN
 IF TG_OP='DELETE' THEN
  IF OLD.estado<>'BORRADOR' THEN RAISE EXCEPTION 'Asiento no editable'; END IF;
  RETURN OLD;
 END IF;
 IF TG_OP='INSERT' AND NEW.estado<>'BORRADOR' THEN RAISE EXCEPTION 'Crear asiento en borrador'; END IF;
 IF TG_OP='UPDATE' AND OLD.estado<>'BORRADOR' AND NEW IS DISTINCT FROM OLD THEN RAISE EXCEPTION 'Asiento cerrado; use un asiento de reverso'; END IF;
 IF NEW.estado='MAYORIZADO' THEN
  SELECT count(*),coalesce(sum(debe),0),coalesce(sum(haber),0) INTO n,d,h FROM public.asiento_detalle WHERE asiento_id=NEW.asiento_id;
  IF n<2 OR d<>h OR d<=0 THEN RAISE EXCEPTION 'Asiento descuadrado o vacio'; END IF;
  IF EXISTS(SELECT 1 FROM public.asiento_detalle ad JOIN public.cuenta_contable c USING(cuenta_id) WHERE ad.asiento_id=NEW.asiento_id AND NOT c.acepta_movimiento)
  THEN RAISE EXCEPTION 'Cuenta no permite movimientos'; END IF;
 END IF;
 RETURN NEW;
END $$;


--
-- Name: usp_descontar_inventario(bigint, integer); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.usp_descontar_inventario(IN p_pedido_id bigint, IN p_bodega_id integer DEFAULT 1)
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
BEGIN PERFORM public.fn_descontar_inventario(p_pedido_id,p_bodega_id); END $$;


--
-- Name: usp_mayorizar_asiento(bigint); Type: PROCEDURE; Schema: public; Owner: -
--

CREATE PROCEDURE public.usp_mayorizar_asiento(IN p_asiento_id bigint)
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'public'
    AS $$
BEGIN
 UPDATE public.asiento_contable SET estado='MAYORIZADO' WHERE asiento_id=p_asiento_id AND estado='BORRADOR';
 IF NOT FOUND THEN RAISE EXCEPTION 'Asiento no existe o no esta en borrador'; END IF;
END $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: asiento_contable; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asiento_contable (
    asiento_id bigint NOT NULL,
    numero character varying(25) NOT NULL,
    fecha date DEFAULT CURRENT_DATE NOT NULL,
    glosa character varying(250) NOT NULL,
    tipo_origen character varying(16) NOT NULL,
    origen_id bigint,
    estado character varying(10) DEFAULT 'BORRADOR'::character varying NOT NULL,
    usuario_id integer,
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT asiento_contable_estado_check CHECK (((estado)::text = ANY (ARRAY[('BORRADOR'::character varying)::text, ('MAYORIZADO'::character varying)::text, ('ANULADO'::character varying)::text]))),
    CONSTRAINT asiento_contable_tipo_origen_check CHECK (((tipo_origen)::text = ANY (ARRAY[('VENTA'::character varying)::text, ('COSTO_VENTA'::character varying)::text, ('COMPRA'::character varying)::text, ('GASTO'::character varying)::text, ('NOMINA'::character varying)::text, ('PAGO_PROVEEDOR'::character varying)::text, ('MERMA'::character varying)::text, ('AJUSTE'::character varying)::text, ('MANUAL'::character varying)::text])))
);


--
-- Name: asiento_contable_asiento_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.asiento_contable ALTER COLUMN asiento_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.asiento_contable_asiento_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: asiento_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asiento_detalle (
    asiento_detalle_id bigint NOT NULL,
    asiento_id bigint NOT NULL,
    cuenta_id integer NOT NULL,
    debe numeric(12,2) DEFAULT 0 NOT NULL,
    haber numeric(12,2) DEFAULT 0 NOT NULL,
    CONSTRAINT asiento_detalle_check CHECK ((((debe > (0)::numeric) AND (haber = (0)::numeric)) OR ((haber > (0)::numeric) AND (debe = (0)::numeric)))),
    CONSTRAINT asiento_detalle_debe_check CHECK ((debe >= (0)::numeric)),
    CONSTRAINT asiento_detalle_haber_check CHECK ((haber >= (0)::numeric))
);


--
-- Name: asiento_detalle_asiento_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.asiento_detalle ALTER COLUMN asiento_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.asiento_detalle_asiento_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: asistencia; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.asistencia (
    asistencia_id bigint NOT NULL,
    empleado_id integer NOT NULL,
    turno_id integer NOT NULL,
    fecha date NOT NULL,
    hora_entrada timestamp(3) without time zone,
    hora_salida timestamp(3) without time zone,
    minutos_atraso smallint DEFAULT 0 NOT NULL,
    estado character varying(10) DEFAULT 'PRESENTE'::character varying NOT NULL,
    CONSTRAINT asistencia_check CHECK (((hora_salida IS NULL) OR (hora_entrada IS NULL) OR (hora_salida > hora_entrada))),
    CONSTRAINT asistencia_estado_check CHECK (((estado)::text = ANY (ARRAY[('PRESENTE'::character varying)::text, ('ATRASO'::character varying)::text, ('FALTA'::character varying)::text, ('PERMISO'::character varying)::text]))),
    CONSTRAINT asistencia_minutos_atraso_check CHECK ((minutos_atraso >= 0))
);


--
-- Name: asistencia_asistencia_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.asistencia ALTER COLUMN asistencia_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.asistencia_asistencia_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: auditoria_cambio; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.auditoria_cambio (
    auditoria_id bigint NOT NULL,
    tabla character varying(60) NOT NULL,
    registro_id character varying(60) NOT NULL,
    accion character varying(6) NOT NULL,
    datos_anteriores jsonb,
    datos_nuevos jsonb,
    usuario_id integer,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT auditoria_cambio_accion_check CHECK (((accion)::text = ANY (ARRAY[('INSERT'::character varying)::text, ('UPDATE'::character varying)::text, ('DELETE'::character varying)::text])))
);


--
-- Name: auditoria_cambio_auditoria_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.auditoria_cambio ALTER COLUMN auditoria_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.auditoria_cambio_auditoria_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: bodega; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bodega (
    bodega_id integer NOT NULL,
    nombre character varying(60) NOT NULL,
    tipo character varying(15) NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    CONSTRAINT bodega_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('COCINA'::character varying)::text, ('SECA'::character varying)::text, ('REFRIGERADA'::character varying)::text, ('CONGELADA'::character varying)::text])))
);


--
-- Name: bodega_bodega_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.bodega ALTER COLUMN bodega_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.bodega_bodega_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: caja; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.caja (
    caja_id integer NOT NULL,
    nombre character varying(50) NOT NULL,
    ubicacion character varying(80),
    activa boolean DEFAULT true NOT NULL
);


--
-- Name: caja_caja_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.caja ALTER COLUMN caja_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.caja_caja_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: cargo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cargo (
    cargo_id integer NOT NULL,
    nombre character varying(50) NOT NULL,
    area character varying(15) NOT NULL,
    salario_referencial numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT cargo_area_check CHECK (((area)::text = ANY (ARRAY[('ADMINISTRATIVA'::character varying)::text, ('COCINA'::character varying)::text, ('SERVICIO'::character varying)::text, ('LOGISTICA'::character varying)::text]))),
    CONSTRAINT cargo_salario_referencial_check CHECK ((salario_referencial >= (0)::numeric))
);


--
-- Name: cargo_cargo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.cargo ALTER COLUMN cargo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.cargo_cargo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: carrito; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.carrito (
    carrito_id bigint NOT NULL,
    usuario_id integer,
    session_token character varying(64),
    promocion_id integer,
    estado character varying(12) DEFAULT 'ACTIVO'::character varying NOT NULL,
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT carrito_check CHECK (((usuario_id IS NOT NULL) OR (session_token IS NOT NULL))),
    CONSTRAINT carrito_estado_check CHECK (((estado)::text = ANY (ARRAY[('ACTIVO'::character varying)::text, ('CONVERTIDO'::character varying)::text, ('ABANDONADO'::character varying)::text])))
);


--
-- Name: carrito_carrito_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.carrito ALTER COLUMN carrito_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.carrito_carrito_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: carrito_item; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.carrito_item (
    carrito_item_id bigint NOT NULL,
    carrito_id bigint NOT NULL,
    producto_id integer NOT NULL,
    cantidad smallint NOT NULL,
    precio_unitario numeric(10,2) NOT NULL,
    notas character varying(200),
    CONSTRAINT carrito_item_cantidad_check CHECK ((cantidad > 0)),
    CONSTRAINT carrito_item_precio_unitario_check CHECK ((precio_unitario >= (0)::numeric))
);


--
-- Name: carrito_item_carrito_item_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.carrito_item ALTER COLUMN carrito_item_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.carrito_item_carrito_item_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: carrito_item_opcion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.carrito_item_opcion (
    carrito_item_id bigint NOT NULL,
    opcion_id integer NOT NULL
);


--
-- Name: categoria; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.categoria (
    categoria_id integer NOT NULL,
    nombre character varying(60) NOT NULL,
    slug character varying(80) NOT NULL,
    descripcion character varying(200),
    orden smallint DEFAULT 0 NOT NULL,
    activa boolean DEFAULT true NOT NULL
);


--
-- Name: categoria_categoria_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.categoria ALTER COLUMN categoria_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.categoria_categoria_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: categoria_gasto; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.categoria_gasto (
    categoria_gasto_id integer NOT NULL,
    nombre character varying(60) NOT NULL,
    cuenta_id integer NOT NULL
);


--
-- Name: categoria_gasto_categoria_gasto_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.categoria_gasto ALTER COLUMN categoria_gasto_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.categoria_gasto_categoria_gasto_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: combo_componente; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.combo_componente (
    combo_id integer NOT NULL,
    producto_id integer NOT NULL,
    cantidad smallint DEFAULT 1 NOT NULL,
    CONSTRAINT combo_componente_cantidad_check CHECK ((cantidad > 0)),
    CONSTRAINT combo_componente_check CHECK ((combo_id <> producto_id))
);


--
-- Name: comprobante; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.comprobante (
    comprobante_id bigint NOT NULL,
    pedido_id bigint,
    asiento_id bigint,
    tipo character varying(12) DEFAULT 'FACTURA'::character varying NOT NULL,
    establecimiento character(3) DEFAULT '001'::bpchar NOT NULL,
    punto_emision character(3) DEFAULT '001'::bpchar NOT NULL,
    secuencial character(9) NOT NULL,
    clave_acceso character(49) NOT NULL,
    ambiente smallint DEFAULT 1 NOT NULL,
    estado_sri character varying(10) DEFAULT 'PENDIENTE'::character varying NOT NULL,
    numero_autorizacion character varying(49),
    fecha_emision timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    fecha_autorizacion timestamp(3) without time zone,
    comprador_tipo_id character varying(20) NOT NULL,
    comprador_identificacion character varying(20) NOT NULL,
    comprador_nombre character varying(150) NOT NULL,
    comprador_email character varying(120),
    comprador_direccion character varying(250),
    subtotal_sin_impuestos numeric(10,2) NOT NULL,
    total_descuento numeric(10,2) DEFAULT 0 NOT NULL,
    valor_iva numeric(10,2) DEFAULT 0 NOT NULL,
    total numeric(10,2) NOT NULL,
    xml_url character varying(300),
    CONSTRAINT comprobante_ambiente_check CHECK ((ambiente = ANY (ARRAY[1, 2]))),
    CONSTRAINT comprobante_check CHECK ((total = (subtotal_sin_impuestos + valor_iva))),
    CONSTRAINT comprobante_comprador_tipo_id_check CHECK (((comprador_tipo_id)::text = ANY (ARRAY[('CEDULA'::character varying)::text, ('RUC'::character varying)::text, ('PASAPORTE'::character varying)::text, ('CONSUMIDOR_FINAL'::character varying)::text]))),
    CONSTRAINT comprobante_estado_sri_check CHECK (((estado_sri)::text = ANY (ARRAY[('PENDIENTE'::character varying)::text, ('ENVIADO'::character varying)::text, ('AUTORIZADO'::character varying)::text, ('RECHAZADO'::character varying)::text, ('ANULADO'::character varying)::text]))),
    CONSTRAINT comprobante_subtotal_sin_impuestos_check CHECK ((subtotal_sin_impuestos >= (0)::numeric)),
    CONSTRAINT comprobante_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('FACTURA'::character varying)::text, ('NOTA_CREDITO'::character varying)::text, ('NOTA_VENTA'::character varying)::text]))),
    CONSTRAINT comprobante_total_check CHECK ((total >= (0)::numeric)),
    CONSTRAINT comprobante_total_descuento_check CHECK ((total_descuento >= (0)::numeric)),
    CONSTRAINT comprobante_valor_iva_check CHECK ((valor_iva >= (0)::numeric))
);


--
-- Name: comprobante_comprobante_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.comprobante ALTER COLUMN comprobante_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.comprobante_comprobante_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: comprobante_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.comprobante_detalle (
    comprobante_detalle_id bigint NOT NULL,
    comprobante_id bigint NOT NULL,
    producto_id integer,
    impuesto_id integer NOT NULL,
    descripcion character varying(150) NOT NULL,
    cantidad numeric(10,2) NOT NULL,
    precio_unitario numeric(12,4) NOT NULL,
    descuento numeric(12,4) DEFAULT 0 NOT NULL,
    base_imponible numeric(10,2) NOT NULL,
    valor_iva numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT comprobante_detalle_base_imponible_check CHECK ((base_imponible >= (0)::numeric)),
    CONSTRAINT comprobante_detalle_cantidad_check CHECK ((cantidad > (0)::numeric)),
    CONSTRAINT comprobante_detalle_check CHECK ((base_imponible = round(((cantidad * precio_unitario) - descuento), 2))),
    CONSTRAINT comprobante_detalle_descuento_check CHECK ((descuento >= (0)::numeric)),
    CONSTRAINT comprobante_detalle_precio_unitario_check CHECK ((precio_unitario >= (0)::numeric)),
    CONSTRAINT comprobante_detalle_valor_iva_check CHECK ((valor_iva >= (0)::numeric))
);


--
-- Name: comprobante_detalle_comprobante_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.comprobante_detalle ALTER COLUMN comprobante_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.comprobante_detalle_comprobante_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: conciliacion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.conciliacion (
    conciliacion_id bigint NOT NULL,
    movimiento_id bigint NOT NULL,
    pago_id bigint,
    gasto_id bigint,
    pago_proveedor_id bigint,
    usuario_id integer,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT conciliacion_check CHECK ((((
CASE
    WHEN (pago_id IS NOT NULL) THEN 1
    ELSE 0
END +
CASE
    WHEN (gasto_id IS NOT NULL) THEN 1
    ELSE 0
END) +
CASE
    WHEN (pago_proveedor_id IS NOT NULL) THEN 1
    ELSE 0
END) = 1))
);


--
-- Name: conciliacion_conciliacion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.conciliacion ALTER COLUMN conciliacion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.conciliacion_conciliacion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: contrato; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.contrato (
    contrato_id integer NOT NULL,
    empleado_id integer NOT NULL,
    tipo character varying(12) NOT NULL,
    fecha_inicio date NOT NULL,
    fecha_fin date,
    salario_base numeric(10,2) NOT NULL,
    horas_semana smallint DEFAULT 40 NOT NULL,
    vigente boolean DEFAULT true NOT NULL,
    CONSTRAINT contrato_check CHECK (((fecha_fin IS NULL) OR (fecha_fin >= fecha_inicio))),
    CONSTRAINT contrato_horas_semana_check CHECK (((horas_semana >= 1) AND (horas_semana <= 60))),
    CONSTRAINT contrato_salario_base_check CHECK ((salario_base >= (0)::numeric)),
    CONSTRAINT contrato_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('INDEFINIDO'::character varying)::text, ('PLAZO_FIJO'::character varying)::text, ('EVENTUAL'::character varying)::text, ('PRACTICAS'::character varying)::text])))
);


--
-- Name: contrato_contrato_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.contrato ALTER COLUMN contrato_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.contrato_contrato_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: cuenta_bancaria; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cuenta_bancaria (
    cuenta_bancaria_id integer NOT NULL,
    cuenta_id integer NOT NULL,
    banco character varying(60) NOT NULL,
    tipo character varying(10) NOT NULL,
    numero character varying(30) NOT NULL,
    titular character varying(100) NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    CONSTRAINT cuenta_bancaria_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('CORRIENTE'::character varying)::text, ('AHORROS'::character varying)::text])))
);


--
-- Name: cuenta_bancaria_cuenta_bancaria_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.cuenta_bancaria ALTER COLUMN cuenta_bancaria_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.cuenta_bancaria_cuenta_bancaria_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: cuenta_contable; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cuenta_contable (
    cuenta_id integer NOT NULL,
    padre_id integer,
    codigo character varying(20) NOT NULL,
    nombre character varying(100) NOT NULL,
    tipo character varying(10) NOT NULL,
    naturaleza character varying(9) NOT NULL,
    acepta_movimiento boolean DEFAULT true NOT NULL,
    CONSTRAINT cuenta_contable_naturaleza_check CHECK (((naturaleza)::text = ANY (ARRAY[('DEUDORA'::character varying)::text, ('ACREEDORA'::character varying)::text]))),
    CONSTRAINT cuenta_contable_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('ACTIVO'::character varying)::text, ('PASIVO'::character varying)::text, ('PATRIMONIO'::character varying)::text, ('INGRESO'::character varying)::text, ('COSTO'::character varying)::text, ('GASTO'::character varying)::text])))
);


--
-- Name: cuenta_contable_cuenta_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.cuenta_contable ALTER COLUMN cuenta_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.cuenta_contable_cuenta_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: cuenta_por_pagar; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cuenta_por_pagar (
    cxp_id bigint NOT NULL,
    proveedor_id integer NOT NULL,
    orden_id bigint,
    recepcion_id bigint,
    numero_factura character varying(20) NOT NULL,
    fecha_emision date NOT NULL,
    fecha_vencimiento date NOT NULL,
    monto_total numeric(10,2) NOT NULL,
    saldo numeric(10,2) NOT NULL,
    estado character varying(10) DEFAULT 'PENDIENTE'::character varying NOT NULL,
    CONSTRAINT cuenta_por_pagar_check CHECK ((saldo <= monto_total)),
    CONSTRAINT cuenta_por_pagar_check1 CHECK ((fecha_vencimiento >= fecha_emision)),
    CONSTRAINT cuenta_por_pagar_estado_check CHECK (((estado)::text = ANY (ARRAY[('PENDIENTE'::character varying)::text, ('PARCIAL'::character varying)::text, ('PAGADA'::character varying)::text, ('ANULADA'::character varying)::text]))),
    CONSTRAINT cuenta_por_pagar_monto_total_check CHECK ((monto_total > (0)::numeric)),
    CONSTRAINT cuenta_por_pagar_saldo_check CHECK ((saldo >= (0)::numeric))
);


--
-- Name: cuenta_por_pagar_cxp_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.cuenta_por_pagar ALTER COLUMN cxp_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.cuenta_por_pagar_cxp_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: devolucion_proveedor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.devolucion_proveedor (
    devolucion_id bigint NOT NULL,
    recepcion_id bigint NOT NULL,
    proveedor_id integer NOT NULL,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    motivo character varying(200) NOT NULL,
    estado character varying(10) DEFAULT 'SOLICITADA'::character varying NOT NULL,
    total numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT devolucion_proveedor_estado_check CHECK (((estado)::text = ANY (ARRAY[('SOLICITADA'::character varying)::text, ('ENVIADA'::character varying)::text, ('ACREDITADA'::character varying)::text, ('RECHAZADA'::character varying)::text]))),
    CONSTRAINT devolucion_proveedor_total_check CHECK ((total >= (0)::numeric))
);


--
-- Name: devolucion_proveedor_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.devolucion_proveedor_detalle (
    devolucion_detalle_id bigint NOT NULL,
    devolucion_id bigint NOT NULL,
    recepcion_detalle_id bigint NOT NULL,
    cantidad numeric(12,3) NOT NULL,
    CONSTRAINT devolucion_proveedor_detalle_cantidad_check CHECK ((cantidad > (0)::numeric))
);


--
-- Name: devolucion_proveedor_detalle_devolucion_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.devolucion_proveedor_detalle ALTER COLUMN devolucion_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.devolucion_proveedor_detalle_devolucion_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: devolucion_proveedor_devolucion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.devolucion_proveedor ALTER COLUMN devolucion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.devolucion_proveedor_devolucion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: direccion_cliente; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.direccion_cliente (
    direccion_id integer NOT NULL,
    usuario_id integer NOT NULL,
    zona_id integer,
    alias character varying(40) DEFAULT 'Casa'::character varying NOT NULL,
    calle_principal character varying(120) NOT NULL,
    calle_secundaria character varying(120),
    numeracion character varying(20),
    sector character varying(80),
    referencia character varying(200),
    latitud numeric(9,6),
    longitud numeric(9,6),
    es_principal boolean DEFAULT false NOT NULL,
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT direccion_cliente_latitud_check CHECK (((latitud >= ('-90'::integer)::numeric) AND (latitud <= (90)::numeric))),
    CONSTRAINT direccion_cliente_longitud_check CHECK (((longitud >= ('-180'::integer)::numeric) AND (longitud <= (180)::numeric)))
);


--
-- Name: direccion_cliente_direccion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.direccion_cliente ALTER COLUMN direccion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.direccion_cliente_direccion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: empleado; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.empleado (
    empleado_id integer NOT NULL,
    cargo_id integer NOT NULL,
    cedula character varying(10) NOT NULL,
    nombres character varying(80) NOT NULL,
    apellidos character varying(80) NOT NULL,
    email character varying(120),
    telefono character varying(20),
    fecha_nacimiento date,
    fecha_ingreso date NOT NULL,
    estado character varying(10) DEFAULT 'ACTIVO'::character varying NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT empleado_estado_check CHECK (((estado)::text = ANY (ARRAY[('ACTIVO'::character varying)::text, ('VACACIONES'::character varying)::text, ('SUSPENDIDO'::character varying)::text, ('RETIRADO'::character varying)::text])))
);


--
-- Name: empleado_empleado_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.empleado ALTER COLUMN empleado_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.empleado_empleado_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: estado_pedido; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.estado_pedido (
    estado_id smallint NOT NULL,
    codigo character varying(20) NOT NULL,
    nombre character varying(40) NOT NULL,
    orden smallint NOT NULL,
    es_final boolean DEFAULT false NOT NULL
);


--
-- Name: estado_pedido_estado_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.estado_pedido ALTER COLUMN estado_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.estado_pedido_estado_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: etiqueta; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.etiqueta (
    etiqueta_id integer NOT NULL,
    nombre character varying(40) NOT NULL,
    color_hex character varying(7),
    CONSTRAINT etiqueta_color_hex_check CHECK (((color_hex)::text ~ '^#[0-9A-Fa-f]{6}$'::text))
);


--
-- Name: etiqueta_etiqueta_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.etiqueta ALTER COLUMN etiqueta_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.etiqueta_etiqueta_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: gasto_operativo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gasto_operativo (
    gasto_id bigint NOT NULL,
    categoria_gasto_id integer NOT NULL,
    proveedor_id integer,
    metodo_id integer NOT NULL,
    turno_caja_id integer,
    asiento_id bigint,
    usuario_id integer,
    descripcion character varying(200) NOT NULL,
    numero_documento character varying(30),
    fecha date DEFAULT CURRENT_DATE NOT NULL,
    monto numeric(10,2) NOT NULL,
    iva numeric(10,2) DEFAULT 0 NOT NULL,
    total numeric(10,2) NOT NULL,
    CONSTRAINT gasto_operativo_check CHECK ((total = (monto + iva))),
    CONSTRAINT gasto_operativo_iva_check CHECK ((iva >= (0)::numeric)),
    CONSTRAINT gasto_operativo_monto_check CHECK ((monto > (0)::numeric)),
    CONSTRAINT gasto_operativo_total_check CHECK ((total > (0)::numeric))
);


--
-- Name: gasto_operativo_gasto_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.gasto_operativo ALTER COLUMN gasto_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.gasto_operativo_gasto_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: grupo_modificador; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.grupo_modificador (
    grupo_id integer NOT NULL,
    nombre character varying(60) NOT NULL,
    tipo_seleccion character varying(10) DEFAULT 'UNICA'::character varying NOT NULL,
    min_selecciones smallint DEFAULT 0 NOT NULL,
    max_selecciones smallint DEFAULT 1 NOT NULL,
    CONSTRAINT grupo_modificador_check CHECK ((max_selecciones >= min_selecciones)),
    CONSTRAINT grupo_modificador_max_selecciones_check CHECK ((max_selecciones >= 1)),
    CONSTRAINT grupo_modificador_min_selecciones_check CHECK ((min_selecciones >= 0)),
    CONSTRAINT grupo_modificador_tipo_seleccion_check CHECK (((tipo_seleccion)::text = ANY (ARRAY[('UNICA'::character varying)::text, ('MULTIPLE'::character varying)::text])))
);


--
-- Name: grupo_modificador_grupo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.grupo_modificador ALTER COLUMN grupo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.grupo_modificador_grupo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: horario_empleado; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.horario_empleado (
    horario_id integer NOT NULL,
    empleado_id integer NOT NULL,
    turno_id integer NOT NULL,
    dia_semana smallint NOT NULL,
    vigente_desde date DEFAULT CURRENT_DATE NOT NULL,
    vigente_hasta date,
    CONSTRAINT horario_empleado_check CHECK (((vigente_hasta IS NULL) OR (vigente_hasta >= vigente_desde))),
    CONSTRAINT horario_empleado_dia_semana_check CHECK (((dia_semana >= 1) AND (dia_semana <= 7)))
);


--
-- Name: horario_empleado_horario_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.horario_empleado ALTER COLUMN horario_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.horario_empleado_horario_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: impuesto; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.impuesto (
    impuesto_id integer NOT NULL,
    codigo character varying(10) NOT NULL,
    nombre character varying(40) NOT NULL,
    porcentaje numeric(5,2) NOT NULL,
    codigo_sri character varying(2) NOT NULL,
    activo boolean DEFAULT true NOT NULL,
    CONSTRAINT impuesto_porcentaje_check CHECK (((porcentaje >= (0)::numeric) AND (porcentaje <= (100)::numeric)))
);


--
-- Name: impuesto_impuesto_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.impuesto ALTER COLUMN impuesto_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.impuesto_impuesto_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: insumo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.insumo (
    insumo_id integer NOT NULL,
    unidad_id smallint NOT NULL,
    codigo character varying(20) NOT NULL,
    nombre character varying(100) NOT NULL,
    stock_minimo numeric(12,3) DEFAULT 0 NOT NULL,
    costo_promedio numeric(12,4) DEFAULT 0 NOT NULL,
    dias_vida_util smallint DEFAULT 365 NOT NULL,
    perecible boolean DEFAULT true NOT NULL,
    activo boolean DEFAULT true NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT insumo_costo_promedio_check CHECK ((costo_promedio >= (0)::numeric)),
    CONSTRAINT insumo_dias_vida_util_check CHECK ((dias_vida_util > 0)),
    CONSTRAINT insumo_stock_minimo_check CHECK ((stock_minimo >= (0)::numeric))
);


--
-- Name: insumo_insumo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.insumo ALTER COLUMN insumo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.insumo_insumo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: kardex_movimiento; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.kardex_movimiento (
    kardex_id bigint NOT NULL,
    insumo_id integer NOT NULL,
    bodega_id integer NOT NULL,
    lote_id bigint,
    tipo character varying(25) NOT NULL,
    cantidad numeric(12,3) NOT NULL,
    saldo_posterior numeric(12,3) NOT NULL,
    costo_unitario numeric(12,4) DEFAULT 0 NOT NULL,
    pedido_id bigint,
    merma_id bigint,
    recepcion_id bigint,
    devolucion_id bigint,
    usuario_id integer,
    observacion character varying(200),
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT kardex_movimiento_cantidad_check CHECK ((cantidad > (0)::numeric)),
    CONSTRAINT kardex_movimiento_costo_unitario_check CHECK ((costo_unitario >= (0)::numeric)),
    CONSTRAINT kardex_movimiento_saldo_posterior_check CHECK ((saldo_posterior >= (0)::numeric)),
    CONSTRAINT kardex_movimiento_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('ENTRADA_COMPRA'::character varying)::text, ('SALIDA_VENTA'::character varying)::text, ('SALIDA_MERMA'::character varying)::text, ('AJUSTE_POSITIVO'::character varying)::text, ('AJUSTE_NEGATIVO'::character varying)::text, ('DEVOLUCION_PROVEEDOR'::character varying)::text, ('TRANSFERENCIA_ENTRADA'::character varying)::text, ('TRANSFERENCIA_SALIDA'::character varying)::text])))
);


--
-- Name: kardex_movimiento_kardex_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.kardex_movimiento ALTER COLUMN kardex_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.kardex_movimiento_kardex_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: log_error; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.log_error (
    log_error_id bigint NOT NULL,
    nivel character varying(8) NOT NULL,
    origen character varying(8) NOT NULL,
    mensaje character varying(500) NOT NULL,
    stack_trace text,
    url character varying(300),
    usuario_id integer,
    detalle jsonb,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT log_error_nivel_check CHECK (((nivel)::text = ANY (ARRAY[('WARNING'::character varying)::text, ('ERROR'::character varying)::text, ('CRITICAL'::character varying)::text]))),
    CONSTRAINT log_error_origen_check CHECK (((origen)::text = ANY (ARRAY[('WEB'::character varying)::text, ('API'::character varying)::text, ('DB'::character varying)::text, ('PAGOS'::character varying)::text, ('SRI'::character varying)::text])))
);


--
-- Name: log_error_log_error_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.log_error ALTER COLUMN log_error_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.log_error_log_error_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: log_evento; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.log_evento (
    evento_id bigint NOT NULL,
    tipo character varying(40) NOT NULL,
    usuario_id integer,
    sesion_id uuid,
    pedido_id bigint,
    detalle jsonb,
    ip character varying(49),
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: log_evento_evento_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.log_evento ALTER COLUMN evento_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.log_evento_evento_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: lote_insumo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.lote_insumo (
    lote_id bigint NOT NULL,
    insumo_id integer NOT NULL,
    bodega_id integer NOT NULL,
    recepcion_detalle_id bigint,
    codigo_lote character varying(30) NOT NULL,
    fecha_ingreso date NOT NULL,
    fecha_caducidad date NOT NULL,
    cantidad_inicial numeric(12,3) NOT NULL,
    cantidad_actual numeric(12,3) NOT NULL,
    costo_unitario numeric(12,4) NOT NULL,
    CONSTRAINT lote_insumo_cantidad_actual_check CHECK ((cantidad_actual >= (0)::numeric)),
    CONSTRAINT lote_insumo_cantidad_inicial_check CHECK ((cantidad_inicial > (0)::numeric)),
    CONSTRAINT lote_insumo_check CHECK ((cantidad_actual <= cantidad_inicial)),
    CONSTRAINT lote_insumo_check1 CHECK ((fecha_caducidad >= fecha_ingreso)),
    CONSTRAINT lote_insumo_costo_unitario_check CHECK ((costo_unitario >= (0)::numeric))
);


--
-- Name: lote_insumo_lote_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.lote_insumo ALTER COLUMN lote_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.lote_insumo_lote_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: merma; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.merma (
    merma_id bigint NOT NULL,
    insumo_id integer NOT NULL,
    bodega_id integer NOT NULL,
    lote_id bigint,
    usuario_id integer,
    cantidad numeric(12,3) NOT NULL,
    costo_total numeric(10,2) DEFAULT 0 NOT NULL,
    motivo character varying(20) NOT NULL,
    observacion character varying(200),
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT merma_cantidad_check CHECK ((cantidad > (0)::numeric)),
    CONSTRAINT merma_costo_total_check CHECK ((costo_total >= (0)::numeric)),
    CONSTRAINT merma_motivo_check CHECK (((motivo)::text = ANY (ARRAY[('CADUCIDAD'::character varying)::text, ('DANO'::character varying)::text, ('ERROR_PREPARACION'::character varying)::text, ('DEVOLUCION_CLIENTE'::character varying)::text, ('OTRO'::character varying)::text])))
);


--
-- Name: merma_merma_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.merma ALTER COLUMN merma_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.merma_merma_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: mesa; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.mesa (
    mesa_id integer NOT NULL,
    numero smallint NOT NULL,
    capacidad smallint NOT NULL,
    area character varying(30) DEFAULT 'SALON'::character varying NOT NULL,
    estado character varying(10) DEFAULT 'LIBRE'::character varying NOT NULL,
    CONSTRAINT mesa_capacidad_check CHECK ((capacidad > 0)),
    CONSTRAINT mesa_estado_check CHECK (((estado)::text = ANY (ARRAY[('LIBRE'::character varying)::text, ('OCUPADA'::character varying)::text, ('RESERVADA'::character varying)::text, ('INACTIVA'::character varying)::text]))),
    CONSTRAINT mesa_numero_check CHECK ((numero > 0))
);


--
-- Name: mesa_mesa_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.mesa ALTER COLUMN mesa_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.mesa_mesa_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: metodo_pago; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.metodo_pago (
    metodo_id integer NOT NULL,
    codigo character varying(20) NOT NULL,
    nombre character varying(50) NOT NULL,
    tipo character varying(15) NOT NULL,
    codigo_sri character varying(2),
    activo boolean DEFAULT true NOT NULL,
    CONSTRAINT metodo_pago_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('EFECTIVO'::character varying)::text, ('TARJETA'::character varying)::text, ('TRANSFERENCIA'::character varying)::text, ('BILLETERA'::character varying)::text])))
);


--
-- Name: metodo_pago_metodo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.metodo_pago ALTER COLUMN metodo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.metodo_pago_metodo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: modulo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.modulo (
    modulo_id smallint NOT NULL,
    codigo character varying(50) NOT NULL,
    nombre character varying(100) NOT NULL,
    descripcion character varying(250),
    activo boolean DEFAULT true NOT NULL,
    creado_en timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: modulo_modulo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.modulo ALTER COLUMN modulo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.modulo_modulo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: movimiento_bancario; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.movimiento_bancario (
    movimiento_id bigint NOT NULL,
    cuenta_bancaria_id integer NOT NULL,
    fecha date NOT NULL,
    descripcion character varying(200),
    referencia character varying(60),
    tipo character varying(7) NOT NULL,
    monto numeric(10,2) NOT NULL,
    conciliado boolean DEFAULT false NOT NULL,
    CONSTRAINT movimiento_bancario_monto_check CHECK ((monto > (0)::numeric)),
    CONSTRAINT movimiento_bancario_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('CREDITO'::character varying)::text, ('DEBITO'::character varying)::text])))
);


--
-- Name: movimiento_bancario_movimiento_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.movimiento_bancario ALTER COLUMN movimiento_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.movimiento_bancario_movimiento_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: opcion_modificador; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.opcion_modificador (
    opcion_id integer NOT NULL,
    grupo_id integer NOT NULL,
    nombre character varying(60) NOT NULL,
    precio_adicional numeric(10,2) DEFAULT 0 NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    CONSTRAINT opcion_modificador_precio_adicional_check CHECK ((precio_adicional >= (0)::numeric))
);


--
-- Name: opcion_modificador_opcion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.opcion_modificador ALTER COLUMN opcion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.opcion_modificador_opcion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: orden_compra; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.orden_compra (
    orden_id bigint NOT NULL,
    numero character varying(20) NOT NULL,
    proveedor_id integer NOT NULL,
    usuario_id integer,
    fecha_emision timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    fecha_entrega_esperada date,
    estado character varying(10) DEFAULT 'BORRADOR'::character varying NOT NULL,
    subtotal numeric(10,2) DEFAULT 0 NOT NULL,
    iva numeric(10,2) DEFAULT 0 NOT NULL,
    total numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT orden_compra_check CHECK ((total = (subtotal + iva))),
    CONSTRAINT orden_compra_estado_check CHECK (((estado)::text = ANY (ARRAY[('BORRADOR'::character varying)::text, ('ENVIADA'::character varying)::text, ('PARCIAL'::character varying)::text, ('RECIBIDA'::character varying)::text, ('CANCELADA'::character varying)::text]))),
    CONSTRAINT orden_compra_iva_check CHECK ((iva >= (0)::numeric)),
    CONSTRAINT orden_compra_subtotal_check CHECK ((subtotal >= (0)::numeric)),
    CONSTRAINT orden_compra_total_check CHECK ((total >= (0)::numeric))
);


--
-- Name: orden_compra_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.orden_compra_detalle (
    orden_detalle_id bigint NOT NULL,
    orden_id bigint NOT NULL,
    insumo_id integer NOT NULL,
    cantidad numeric(12,3) NOT NULL,
    costo_unitario numeric(12,4) NOT NULL,
    subtotal numeric(10,2) GENERATED ALWAYS AS (round((cantidad * costo_unitario), 2)) STORED,
    CONSTRAINT orden_compra_detalle_cantidad_check CHECK ((cantidad > (0)::numeric)),
    CONSTRAINT orden_compra_detalle_costo_unitario_check CHECK ((costo_unitario >= (0)::numeric))
);


--
-- Name: orden_compra_detalle_orden_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.orden_compra_detalle ALTER COLUMN orden_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.orden_compra_detalle_orden_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: orden_compra_orden_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.orden_compra ALTER COLUMN orden_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.orden_compra_orden_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: pago; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pago (
    pago_id bigint NOT NULL,
    pedido_id bigint NOT NULL,
    metodo_id integer NOT NULL,
    turno_caja_id integer,
    monto numeric(10,2) NOT NULL,
    referencia character varying(80),
    estado character varying(12) DEFAULT 'PENDIENTE'::character varying NOT NULL,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT pago_estado_check CHECK (((estado)::text = ANY (ARRAY[('PENDIENTE'::character varying)::text, ('APROBADO'::character varying)::text, ('RECHAZADO'::character varying)::text, ('REEMBOLSADO'::character varying)::text]))),
    CONSTRAINT pago_monto_check CHECK ((monto > (0)::numeric))
);


--
-- Name: pago_pago_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.pago ALTER COLUMN pago_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.pago_pago_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: pago_proveedor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pago_proveedor (
    pago_proveedor_id bigint NOT NULL,
    cxp_id bigint NOT NULL,
    metodo_id integer NOT NULL,
    monto numeric(10,2) NOT NULL,
    referencia character varying(60),
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT pago_proveedor_monto_check CHECK ((monto > (0)::numeric))
);


--
-- Name: pago_proveedor_pago_proveedor_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.pago_proveedor ALTER COLUMN pago_proveedor_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.pago_proveedor_pago_proveedor_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: pedido; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pedido (
    pedido_id bigint NOT NULL,
    numero_pedido character varying(20) NOT NULL,
    usuario_id integer,
    canal character varying(8) NOT NULL,
    tipo_servicio character varying(10) NOT NULL,
    estado_id smallint DEFAULT 1 NOT NULL,
    mesa_id integer,
    direccion_id integer,
    zona_id integer,
    repartidor_id integer,
    promocion_id integer,
    turno_caja_id integer,
    direccion_entrega character varying(250),
    referencia_entrega character varying(200),
    subtotal numeric(10,2) DEFAULT 0 NOT NULL,
    descuento numeric(10,2) DEFAULT 0 NOT NULL,
    costo_envio numeric(10,2) DEFAULT 0 NOT NULL,
    total numeric(10,2) DEFAULT 0 NOT NULL,
    tiempo_estimado_min smallint,
    hora_estimada timestamp(3) without time zone,
    notas character varying(300),
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT ck_pedido_descuento CHECK ((descuento <= subtotal)),
    CONSTRAINT ck_pedido_domicilio CHECK ((((tipo_servicio)::text <> 'DOMICILIO'::text) OR ((zona_id IS NOT NULL) AND (direccion_entrega IS NOT NULL)))),
    CONSTRAINT ck_pedido_mesa CHECK ((((tipo_servicio)::text <> 'MESA'::text) OR (mesa_id IS NOT NULL))),
    CONSTRAINT ck_pedido_total CHECK ((total = ((subtotal - descuento) + costo_envio))),
    CONSTRAINT ck_pedido_web_servicio CHECK ((((canal)::text <> 'WEB'::text) OR ((tipo_servicio)::text = ANY (ARRAY[('DOMICILIO'::character varying)::text, ('RETIRO'::character varying)::text])))),
    CONSTRAINT ck_pedido_web_usuario CHECK ((((canal)::text <> 'WEB'::text) OR (usuario_id IS NOT NULL))),
    CONSTRAINT pedido_canal_check CHECK (((canal)::text = ANY (ARRAY[('WEB'::character varying)::text, ('LOCAL'::character varying)::text]))),
    CONSTRAINT pedido_costo_envio_check CHECK ((costo_envio >= (0)::numeric)),
    CONSTRAINT pedido_descuento_check CHECK ((descuento >= (0)::numeric)),
    CONSTRAINT pedido_subtotal_check CHECK ((subtotal >= (0)::numeric)),
    CONSTRAINT pedido_tiempo_estimado_min_check CHECK ((tiempo_estimado_min > 0)),
    CONSTRAINT pedido_tipo_servicio_check CHECK (((tipo_servicio)::text = ANY (ARRAY[('DOMICILIO'::character varying)::text, ('RETIRO'::character varying)::text, ('MESA'::character varying)::text]))),
    CONSTRAINT pedido_total_check CHECK ((total >= (0)::numeric))
);


--
-- Name: pedido_estado_historial; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pedido_estado_historial (
    historial_id bigint NOT NULL,
    pedido_id bigint NOT NULL,
    estado_id smallint NOT NULL,
    usuario_id integer,
    observacion character varying(200),
    cambiado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: pedido_estado_historial_historial_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.pedido_estado_historial ALTER COLUMN historial_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.pedido_estado_historial_historial_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: pedido_pedido_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.pedido ALTER COLUMN pedido_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.pedido_pedido_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: pedidodetalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pedidodetalle (
    pedidodetalle_id bigint NOT NULL,
    pedido_id bigint NOT NULL,
    producto_id integer NOT NULL,
    nombre_producto character varying(100) NOT NULL,
    cantidad smallint NOT NULL,
    precio_unitario numeric(10,2) NOT NULL,
    descuento_linea numeric(10,2) DEFAULT 0 NOT NULL,
    subtotal_linea numeric(10,2) GENERATED ALWAYS AS (round((((cantidad)::numeric * precio_unitario) - descuento_linea), 2)) STORED,
    notas character varying(200),
    CONSTRAINT pedidodetalle_cantidad_check CHECK ((cantidad > 0)),
    CONSTRAINT pedidodetalle_check CHECK ((descuento_linea <= ((cantidad)::numeric * precio_unitario))),
    CONSTRAINT pedidodetalle_descuento_linea_check CHECK ((descuento_linea >= (0)::numeric)),
    CONSTRAINT pedidodetalle_precio_unitario_check CHECK ((precio_unitario >= (0)::numeric))
);


--
-- Name: pedidodetalle_modificador; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pedidodetalle_modificador (
    pedidodetalle_id bigint NOT NULL,
    opcion_id integer NOT NULL,
    precio_adicional numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT pedidodetalle_modificador_precio_adicional_check CHECK ((precio_adicional >= (0)::numeric))
);


--
-- Name: pedidodetalle_pedidodetalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.pedidodetalle ALTER COLUMN pedidodetalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.pedidodetalle_pedidodetalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: periodo_nomina; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.periodo_nomina (
    periodo_id integer NOT NULL,
    anio smallint NOT NULL,
    mes smallint NOT NULL,
    fecha_inicio date NOT NULL,
    fecha_fin date NOT NULL,
    estado character varying(10) DEFAULT 'ABIERTO'::character varying NOT NULL,
    CONSTRAINT periodo_nomina_anio_check CHECK ((anio >= 2020)),
    CONSTRAINT periodo_nomina_check CHECK ((fecha_fin >= fecha_inicio)),
    CONSTRAINT periodo_nomina_estado_check CHECK (((estado)::text = ANY (ARRAY[('ABIERTO'::character varying)::text, ('CALCULADO'::character varying)::text, ('PAGADO'::character varying)::text]))),
    CONSTRAINT periodo_nomina_mes_check CHECK (((mes >= 1) AND (mes <= 12)))
);


--
-- Name: periodo_nomina_periodo_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.periodo_nomina ALTER COLUMN periodo_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.periodo_nomina_periodo_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: permiso; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.permiso (
    permiso_id integer NOT NULL,
    modulo_id smallint NOT NULL,
    codigo character varying(150) NOT NULL,
    nombre character varying(100) NOT NULL,
    descripcion character varying(250),
    activo boolean DEFAULT true NOT NULL,
    creado_en timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: permiso_permiso_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.permiso ALTER COLUMN permiso_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.permiso_permiso_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: producto; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.producto (
    producto_id integer NOT NULL,
    categoria_id integer NOT NULL,
    impuesto_id integer NOT NULL,
    sku character varying(20) NOT NULL,
    nombre character varying(100) NOT NULL,
    slug character varying(120) NOT NULL,
    descripcion character varying(1000),
    tipo character varying(10) DEFAULT 'SIMPLE'::character varying NOT NULL,
    precio numeric(10,2) NOT NULL,
    stock integer DEFAULT 0 NOT NULL,
    tiempo_preparacion_min smallint DEFAULT 15 NOT NULL,
    imagen_url character varying(1000),
    disponible_web boolean DEFAULT true NOT NULL,
    disponible_local boolean DEFAULT true NOT NULL,
    activo boolean DEFAULT true NOT NULL,
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT producto_precio_check CHECK ((precio >= (0)::numeric)),
    CONSTRAINT producto_stock_check CHECK ((stock >= 0)),
    CONSTRAINT producto_tiempo_preparacion_min_check CHECK ((tiempo_preparacion_min > 0)),
    CONSTRAINT producto_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('SIMPLE'::character varying)::text, ('COMBO'::character varying)::text])))
);


--
-- Name: producto_etiqueta; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.producto_etiqueta (
    producto_id integer NOT NULL,
    etiqueta_id integer NOT NULL
);


--
-- Name: producto_grupo_modificador; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.producto_grupo_modificador (
    producto_id integer NOT NULL,
    grupo_id integer NOT NULL,
    orden smallint DEFAULT 0 NOT NULL
);


--
-- Name: producto_producto_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.producto ALTER COLUMN producto_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.producto_producto_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: promocion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.promocion (
    promocion_id integer NOT NULL,
    nombre character varying(80) NOT NULL,
    codigo character varying(30),
    tipo character varying(16) NOT NULL,
    valor numeric(10,2) NOT NULL,
    producto_id integer,
    categoria_id integer,
    monto_minimo numeric(10,2) DEFAULT 0 NOT NULL,
    fecha_inicio date NOT NULL,
    fecha_fin date,
    hora_inicio time(0) without time zone,
    hora_fin time(0) without time zone,
    usos_maximos integer,
    usos_actuales integer DEFAULT 0 NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT promocion_check CHECK (((fecha_fin IS NULL) OR (fecha_fin >= fecha_inicio))),
    CONSTRAINT promocion_check1 CHECK ((((tipo)::text <> 'PORCENTAJE'::text) OR (valor <= (100)::numeric))),
    CONSTRAINT promocion_check2 CHECK (((producto_id IS NULL) OR (categoria_id IS NULL))),
    CONSTRAINT promocion_check3 CHECK (((usos_maximos IS NULL) OR (usos_actuales <= usos_maximos))),
    CONSTRAINT promocion_monto_minimo_check CHECK ((monto_minimo >= (0)::numeric)),
    CONSTRAINT promocion_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('PORCENTAJE'::character varying)::text, ('MONTO_FIJO'::character varying)::text, ('PRECIO_ESPECIAL'::character varying)::text]))),
    CONSTRAINT promocion_usos_actuales_check CHECK ((usos_actuales >= 0)),
    CONSTRAINT promocion_usos_maximos_check CHECK ((usos_maximos > 0)),
    CONSTRAINT promocion_valor_check CHECK ((valor >= (0)::numeric))
);


--
-- Name: promocion_dia; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.promocion_dia (
    promocion_id integer NOT NULL,
    dia_semana smallint NOT NULL,
    CONSTRAINT promocion_dia_dia_semana_check CHECK (((dia_semana >= 1) AND (dia_semana <= 7)))
);


--
-- Name: promocion_promocion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.promocion ALTER COLUMN promocion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.promocion_promocion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: propina; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.propina (
    propina_id bigint NOT NULL,
    pedido_id bigint NOT NULL,
    empleado_id integer NOT NULL,
    rol_pago_id bigint,
    monto numeric(10,2) NOT NULL,
    fecha timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT propina_monto_check CHECK ((monto > (0)::numeric))
);


--
-- Name: propina_propina_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.propina ALTER COLUMN propina_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.propina_propina_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: proveedor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.proveedor (
    proveedor_id integer NOT NULL,
    ruc character varying(13) NOT NULL,
    razon_social character varying(150) NOT NULL,
    contacto character varying(100),
    email character varying(120),
    telefono character varying(20),
    direccion character varying(200),
    dias_credito smallint DEFAULT 0 NOT NULL,
    activo boolean DEFAULT true NOT NULL,
    CONSTRAINT proveedor_dias_credito_check CHECK ((dias_credito >= 0))
);


--
-- Name: proveedor_proveedor_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.proveedor ALTER COLUMN proveedor_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.proveedor_proveedor_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: recepcion; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.recepcion (
    recepcion_id bigint NOT NULL,
    orden_id bigint NOT NULL,
    bodega_id integer NOT NULL,
    recibido_por integer,
    numero_guia character varying(30),
    factura_proveedor character varying(20),
    fecha_recepcion timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    observacion character varying(200)
);


--
-- Name: recepcion_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.recepcion_detalle (
    recepcion_detalle_id bigint NOT NULL,
    recepcion_id bigint NOT NULL,
    orden_detalle_id bigint,
    insumo_id integer NOT NULL,
    cantidad_recibida numeric(12,3) NOT NULL,
    costo_unitario numeric(12,4) NOT NULL,
    codigo_lote character varying(30) NOT NULL,
    fecha_caducidad date NOT NULL,
    CONSTRAINT recepcion_detalle_cantidad_recibida_check CHECK ((cantidad_recibida > (0)::numeric)),
    CONSTRAINT recepcion_detalle_costo_unitario_check CHECK ((costo_unitario >= (0)::numeric))
);


--
-- Name: recepcion_detalle_recepcion_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.recepcion_detalle ALTER COLUMN recepcion_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.recepcion_detalle_recepcion_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: recepcion_recepcion_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.recepcion ALTER COLUMN recepcion_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.recepcion_recepcion_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: receta; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.receta (
    receta_id integer NOT NULL,
    producto_id integer,
    opcion_id integer,
    rendimiento numeric(8,2) DEFAULT 1 NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    CONSTRAINT receta_check CHECK (((
CASE
    WHEN (producto_id IS NOT NULL) THEN 1
    ELSE 0
END +
CASE
    WHEN (opcion_id IS NOT NULL) THEN 1
    ELSE 0
END) = 1)),
    CONSTRAINT receta_rendimiento_check CHECK ((rendimiento > (0)::numeric))
);


--
-- Name: receta_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.receta_detalle (
    receta_id integer NOT NULL,
    insumo_id integer NOT NULL,
    cantidad numeric(12,4) NOT NULL,
    merma_pct numeric(5,2) DEFAULT 0 NOT NULL,
    CONSTRAINT receta_detalle_cantidad_check CHECK ((cantidad > (0)::numeric)),
    CONSTRAINT receta_detalle_merma_pct_check CHECK (((merma_pct >= (0)::numeric) AND (merma_pct <= (100)::numeric)))
);


--
-- Name: receta_receta_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.receta ALTER COLUMN receta_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.receta_receta_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: repartidor; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.repartidor (
    repartidor_id integer NOT NULL,
    empleado_id integer NOT NULL,
    placa character varying(10),
    tipo_vehiculo character varying(12) DEFAULT 'MOTO'::character varying NOT NULL,
    disponible boolean DEFAULT true NOT NULL,
    CONSTRAINT repartidor_tipo_vehiculo_check CHECK (((tipo_vehiculo)::text = ANY (ARRAY[('MOTO'::character varying)::text, ('BICICLETA'::character varying)::text, ('AUTO'::character varying)::text])))
);


--
-- Name: repartidor_repartidor_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.repartidor ALTER COLUMN repartidor_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.repartidor_repartidor_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rol; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rol (
    rol_id smallint NOT NULL,
    nombre character varying(40) NOT NULL,
    descripcion character varying(200)
);


--
-- Name: rol_pago; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rol_pago (
    rol_pago_id bigint NOT NULL,
    periodo_id integer NOT NULL,
    empleado_id integer NOT NULL,
    total_ingresos numeric(10,2) DEFAULT 0 NOT NULL,
    total_egresos numeric(10,2) DEFAULT 0 NOT NULL,
    neto_pagar numeric(10,2) DEFAULT 0 NOT NULL,
    estado character varying(10) DEFAULT 'BORRADOR'::character varying NOT NULL,
    CONSTRAINT rol_pago_check CHECK ((neto_pagar = (total_ingresos - total_egresos))),
    CONSTRAINT rol_pago_estado_check CHECK (((estado)::text = ANY (ARRAY[('BORRADOR'::character varying)::text, ('APROBADO'::character varying)::text, ('PAGADO'::character varying)::text]))),
    CONSTRAINT rol_pago_total_egresos_check CHECK ((total_egresos >= (0)::numeric)),
    CONSTRAINT rol_pago_total_ingresos_check CHECK ((total_ingresos >= (0)::numeric))
);


--
-- Name: rol_pago_detalle; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rol_pago_detalle (
    rol_pago_detalle_id bigint NOT NULL,
    rol_pago_id bigint NOT NULL,
    rubro_id integer NOT NULL,
    monto numeric(10,2) NOT NULL,
    descripcion character varying(150),
    CONSTRAINT rol_pago_detalle_monto_check CHECK ((monto >= (0)::numeric))
);


--
-- Name: rol_pago_detalle_rol_pago_detalle_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.rol_pago_detalle ALTER COLUMN rol_pago_detalle_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.rol_pago_detalle_rol_pago_detalle_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rol_pago_rol_pago_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.rol_pago ALTER COLUMN rol_pago_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.rol_pago_rol_pago_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rol_permiso; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rol_permiso (
    rol_id smallint NOT NULL,
    permiso_id integer NOT NULL,
    asignado_en timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: rol_rol_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.rol ALTER COLUMN rol_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.rol_rol_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: rubro_nomina; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.rubro_nomina (
    rubro_id integer NOT NULL,
    codigo character varying(20) NOT NULL,
    nombre character varying(60) NOT NULL,
    tipo character varying(7) NOT NULL,
    CONSTRAINT rubro_nomina_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('INGRESO'::character varying)::text, ('EGRESO'::character varying)::text])))
);


--
-- Name: rubro_nomina_rubro_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.rubro_nomina ALTER COLUMN rubro_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.rubro_nomina_rubro_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: sesion_usuario; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sesion_usuario (
    sesion_id uuid DEFAULT gen_random_uuid() NOT NULL,
    usuario_id integer,
    email_intentado character varying(120),
    canal character varying(5) DEFAULT 'WEB'::character varying NOT NULL,
    resultado character varying(8) NOT NULL,
    ip character varying(49),
    user_agent character varying(300),
    inicio timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    fin timestamp(3) without time zone,
    CONSTRAINT sesion_usuario_canal_check CHECK (((canal)::text = ANY (ARRAY[('WEB'::character varying)::text, ('POS'::character varying)::text, ('APP'::character varying)::text]))),
    CONSTRAINT sesion_usuario_check CHECK (((fin IS NULL) OR (fin >= inicio))),
    CONSTRAINT sesion_usuario_resultado_check CHECK (((resultado)::text = ANY (ARRAY[('EXITO'::character varying)::text, ('FALLIDO'::character varying)::text])))
);


--
-- Name: stock_insumo; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stock_insumo (
    insumo_id integer NOT NULL,
    bodega_id integer NOT NULL,
    cantidad numeric(12,3) DEFAULT 0 NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT stock_insumo_cantidad_check CHECK ((cantidad >= (0)::numeric))
);


--
-- Name: turno; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.turno (
    turno_id integer NOT NULL,
    nombre character varying(40) NOT NULL,
    hora_inicio time(0) without time zone NOT NULL,
    hora_fin time(0) without time zone NOT NULL,
    CONSTRAINT turno_check CHECK ((hora_fin > hora_inicio))
);


--
-- Name: turno_caja; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.turno_caja (
    turno_caja_id integer NOT NULL,
    caja_id integer NOT NULL,
    empleado_id integer NOT NULL,
    apertura timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    cierre timestamp(3) without time zone,
    monto_apertura numeric(10,2) DEFAULT 0 NOT NULL,
    monto_cierre_declarado numeric(10,2),
    monto_cierre_sistema numeric(10,2),
    estado character varying(8) DEFAULT 'ABIERTO'::character varying NOT NULL,
    CONSTRAINT turno_caja_check CHECK (((cierre IS NULL) OR (cierre > apertura))),
    CONSTRAINT turno_caja_estado_check CHECK (((estado)::text = ANY (ARRAY[('ABIERTO'::character varying)::text, ('CERRADO'::character varying)::text]))),
    CONSTRAINT turno_caja_monto_apertura_check CHECK ((monto_apertura >= (0)::numeric)),
    CONSTRAINT turno_caja_monto_cierre_declarado_check CHECK ((monto_cierre_declarado >= (0)::numeric)),
    CONSTRAINT turno_caja_monto_cierre_sistema_check CHECK ((monto_cierre_sistema >= (0)::numeric))
);


--
-- Name: turno_caja_turno_caja_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.turno_caja ALTER COLUMN turno_caja_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.turno_caja_turno_caja_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: turno_turno_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.turno ALTER COLUMN turno_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.turno_turno_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: unidad_medida; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.unidad_medida (
    unidad_id smallint NOT NULL,
    codigo character varying(5) NOT NULL,
    nombre character varying(30) NOT NULL,
    tipo character varying(10) NOT NULL,
    CONSTRAINT unidad_medida_tipo_check CHECK (((tipo)::text = ANY (ARRAY[('PESO'::character varying)::text, ('VOLUMEN'::character varying)::text, ('UNIDAD'::character varying)::text])))
);


--
-- Name: unidad_medida_unidad_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.unidad_medida ALTER COLUMN unidad_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.unidad_medida_unidad_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: usuario; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usuario (
    usuario_id integer NOT NULL,
    rol_id smallint NOT NULL,
    empleado_id integer,
    nombres character varying(80) NOT NULL,
    apellidos character varying(80) NOT NULL,
    email character varying(254) NOT NULL,
    telefono character varying(20),
    tipo_identificacion character varying(10),
    identificacion character varying(20),
    password_hash character varying(255) NOT NULL,
    email_verificado boolean DEFAULT false NOT NULL,
    activo boolean DEFAULT true NOT NULL,
    ultimo_acceso timestamp(3) without time zone,
    creado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    actualizado_en timestamp(3) without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT usuario_email_check CHECK ((((email)::text = lower(btrim((email)::text))) AND (length((email)::text) > 0))),
    CONSTRAINT usuario_password_hash_check CHECK (((password_hash)::text ~ '^\$2[aby]\$(0[4-9]|[12][0-9]|3[01])\$[./0-9A-Za-z]{53}$'::text)),
    CONSTRAINT usuario_tipo_identificacion_check CHECK (((tipo_identificacion)::text = ANY (ARRAY[('CEDULA'::character varying)::text, ('RUC'::character varying)::text, ('PASAPORTE'::character varying)::text])))
);


--
-- Name: usuario_rol; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usuario_rol (
    usuario_id integer NOT NULL,
    rol_id smallint NOT NULL,
    asignado_por integer,
    asignado_en timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    activo boolean DEFAULT true NOT NULL
);


--
-- Name: usuario_usuario_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.usuario ALTER COLUMN usuario_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.usuario_usuario_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: v_balance_contable; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_balance_contable AS
SELECT
    NULL::integer AS cuenta_id,
    NULL::character varying(20) AS codigo,
    NULL::character varying(100) AS nombre,
    NULL::character varying(10) AS tipo,
    NULL::character varying(9) AS naturaleza,
    NULL::numeric AS debe,
    NULL::numeric AS haber;


--
-- Name: v_catalogo_web; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_catalogo_web AS
 SELECT p.producto_id,
    p.sku,
    p.nombre,
    p.slug,
    p.descripcion,
    p.tipo,
    p.precio,
    p.imagen_url,
    c.nombre AS categoria,
    c.slug AS categoria_slug
   FROM (public.producto p
     JOIN public.categoria c USING (categoria_id))
  WHERE (p.activo AND p.disponible_web AND c.activa);


--
-- Name: v_cuentas_por_pagar; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_cuentas_por_pagar AS
 SELECT cp.cxp_id,
    cp.proveedor_id,
    p.razon_social,
    cp.fecha_vencimiento,
    cp.monto_total,
    cp.saldo,
    cp.estado
   FROM (public.cuenta_por_pagar cp
     JOIN public.proveedor p USING (proveedor_id));


--
-- Name: v_lotes_vigentes; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_lotes_vigentes AS
 SELECT lote_id,
    insumo_id,
    bodega_id,
    codigo_lote,
    fecha_caducidad,
    cantidad_actual
   FROM public.lote_insumo l
  WHERE ((cantidad_actual > (0)::numeric) AND (fecha_ingreso <= CURRENT_DATE) AND (fecha_caducidad >= CURRENT_DATE));


--
-- Name: v_resumen_ventas; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_resumen_ventas AS
 SELECT (p.creado_en)::date AS fecha,
    p.canal,
    e.codigo AS estado,
    count(*) AS pedidos,
    sum(p.total) AS importe_total
   FROM (public.pedido p
     JOIN public.estado_pedido e USING (estado_id))
  GROUP BY ((p.creado_en)::date), p.canal, e.codigo;


--
-- Name: v_stock_bodega; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_stock_bodega AS
 SELECT s.insumo_id,
    i.codigo,
    i.nombre,
    s.bodega_id,
    b.nombre AS bodega,
    s.cantidad,
    i.stock_minimo,
    (s.cantidad < i.stock_minimo) AS bajo_minimo
   FROM ((public.stock_insumo s
     JOIN public.insumo i USING (insumo_id))
     JOIN public.bodega b USING (bodega_id));


--
-- Name: zona_cobertura; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.zona_cobertura (
    zona_id integer NOT NULL,
    nombre character varying(80) NOT NULL,
    sectores character varying(300),
    costo_envio numeric(10,2) DEFAULT 0 NOT NULL,
    pedido_minimo numeric(10,2) DEFAULT 0 NOT NULL,
    tiempo_estimado_min smallint DEFAULT 30 NOT NULL,
    activa boolean DEFAULT true NOT NULL,
    CONSTRAINT zona_cobertura_costo_envio_check CHECK ((costo_envio >= (0)::numeric)),
    CONSTRAINT zona_cobertura_pedido_minimo_check CHECK ((pedido_minimo >= (0)::numeric)),
    CONSTRAINT zona_cobertura_tiempo_estimado_min_check CHECK ((tiempo_estimado_min > 0))
);


--
-- Name: zona_cobertura_zona_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.zona_cobertura ALTER COLUMN zona_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.zona_cobertura_zona_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: asiento_contable asiento_contable_numero_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_contable
    ADD CONSTRAINT asiento_contable_numero_key UNIQUE (numero);


--
-- Name: asiento_contable asiento_contable_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_contable
    ADD CONSTRAINT asiento_contable_pkey PRIMARY KEY (asiento_id);


--
-- Name: asiento_detalle asiento_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_detalle
    ADD CONSTRAINT asiento_detalle_pkey PRIMARY KEY (asiento_detalle_id);


--
-- Name: asistencia asistencia_empleado_id_turno_id_fecha_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencia
    ADD CONSTRAINT asistencia_empleado_id_turno_id_fecha_key UNIQUE (empleado_id, turno_id, fecha);


--
-- Name: asistencia asistencia_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencia
    ADD CONSTRAINT asistencia_pkey PRIMARY KEY (asistencia_id);


--
-- Name: auditoria_cambio auditoria_cambio_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_cambio
    ADD CONSTRAINT auditoria_cambio_pkey PRIMARY KEY (auditoria_id);


--
-- Name: bodega bodega_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bodega
    ADD CONSTRAINT bodega_nombre_key UNIQUE (nombre);


--
-- Name: bodega bodega_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bodega
    ADD CONSTRAINT bodega_pkey PRIMARY KEY (bodega_id);


--
-- Name: caja caja_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.caja
    ADD CONSTRAINT caja_nombre_key UNIQUE (nombre);


--
-- Name: caja caja_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.caja
    ADD CONSTRAINT caja_pkey PRIMARY KEY (caja_id);


--
-- Name: cargo cargo_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cargo
    ADD CONSTRAINT cargo_nombre_key UNIQUE (nombre);


--
-- Name: cargo cargo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cargo
    ADD CONSTRAINT cargo_pkey PRIMARY KEY (cargo_id);


--
-- Name: carrito_item_opcion carrito_item_opcion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item_opcion
    ADD CONSTRAINT carrito_item_opcion_pkey PRIMARY KEY (carrito_item_id, opcion_id);


--
-- Name: carrito_item carrito_item_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item
    ADD CONSTRAINT carrito_item_pkey PRIMARY KEY (carrito_item_id);


--
-- Name: carrito carrito_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito
    ADD CONSTRAINT carrito_pkey PRIMARY KEY (carrito_id);


--
-- Name: categoria_gasto categoria_gasto_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria_gasto
    ADD CONSTRAINT categoria_gasto_nombre_key UNIQUE (nombre);


--
-- Name: categoria_gasto categoria_gasto_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria_gasto
    ADD CONSTRAINT categoria_gasto_pkey PRIMARY KEY (categoria_gasto_id);


--
-- Name: categoria categoria_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria
    ADD CONSTRAINT categoria_nombre_key UNIQUE (nombre);


--
-- Name: categoria categoria_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria
    ADD CONSTRAINT categoria_pkey PRIMARY KEY (categoria_id);


--
-- Name: categoria categoria_slug_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria
    ADD CONSTRAINT categoria_slug_key UNIQUE (slug);


--
-- Name: combo_componente combo_componente_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.combo_componente
    ADD CONSTRAINT combo_componente_pkey PRIMARY KEY (combo_id, producto_id);


--
-- Name: comprobante comprobante_clave_acceso_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante
    ADD CONSTRAINT comprobante_clave_acceso_key UNIQUE (clave_acceso);


--
-- Name: comprobante_detalle comprobante_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante_detalle
    ADD CONSTRAINT comprobante_detalle_pkey PRIMARY KEY (comprobante_detalle_id);


--
-- Name: comprobante comprobante_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante
    ADD CONSTRAINT comprobante_pkey PRIMARY KEY (comprobante_id);


--
-- Name: comprobante comprobante_tipo_establecimiento_punto_emision_secuencial_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante
    ADD CONSTRAINT comprobante_tipo_establecimiento_punto_emision_secuencial_key UNIQUE (tipo, establecimiento, punto_emision, secuencial);


--
-- Name: conciliacion conciliacion_movimiento_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT conciliacion_movimiento_id_key UNIQUE (movimiento_id);


--
-- Name: conciliacion conciliacion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT conciliacion_pkey PRIMARY KEY (conciliacion_id);


--
-- Name: contrato contrato_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.contrato
    ADD CONSTRAINT contrato_pkey PRIMARY KEY (contrato_id);


--
-- Name: cuenta_bancaria cuenta_bancaria_numero_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_bancaria
    ADD CONSTRAINT cuenta_bancaria_numero_key UNIQUE (numero);


--
-- Name: cuenta_bancaria cuenta_bancaria_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_bancaria
    ADD CONSTRAINT cuenta_bancaria_pkey PRIMARY KEY (cuenta_bancaria_id);


--
-- Name: cuenta_contable cuenta_contable_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_contable
    ADD CONSTRAINT cuenta_contable_codigo_key UNIQUE (codigo);


--
-- Name: cuenta_contable cuenta_contable_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_contable
    ADD CONSTRAINT cuenta_contable_pkey PRIMARY KEY (cuenta_id);


--
-- Name: cuenta_por_pagar cuenta_por_pagar_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_por_pagar
    ADD CONSTRAINT cuenta_por_pagar_pkey PRIMARY KEY (cxp_id);


--
-- Name: cuenta_por_pagar cuenta_por_pagar_proveedor_id_numero_factura_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_por_pagar
    ADD CONSTRAINT cuenta_por_pagar_proveedor_id_numero_factura_key UNIQUE (proveedor_id, numero_factura);


--
-- Name: devolucion_proveedor_detalle devolucion_proveedor_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor_detalle
    ADD CONSTRAINT devolucion_proveedor_detalle_pkey PRIMARY KEY (devolucion_detalle_id);


--
-- Name: devolucion_proveedor devolucion_proveedor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor
    ADD CONSTRAINT devolucion_proveedor_pkey PRIMARY KEY (devolucion_id);


--
-- Name: direccion_cliente direccion_cliente_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.direccion_cliente
    ADD CONSTRAINT direccion_cliente_pkey PRIMARY KEY (direccion_id);


--
-- Name: empleado empleado_cedula_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.empleado
    ADD CONSTRAINT empleado_cedula_key UNIQUE (cedula);


--
-- Name: empleado empleado_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.empleado
    ADD CONSTRAINT empleado_pkey PRIMARY KEY (empleado_id);


--
-- Name: estado_pedido estado_pedido_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estado_pedido
    ADD CONSTRAINT estado_pedido_codigo_key UNIQUE (codigo);


--
-- Name: estado_pedido estado_pedido_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.estado_pedido
    ADD CONSTRAINT estado_pedido_pkey PRIMARY KEY (estado_id);


--
-- Name: etiqueta etiqueta_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.etiqueta
    ADD CONSTRAINT etiqueta_nombre_key UNIQUE (nombre);


--
-- Name: etiqueta etiqueta_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.etiqueta
    ADD CONSTRAINT etiqueta_pkey PRIMARY KEY (etiqueta_id);


--
-- Name: gasto_operativo gasto_operativo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT gasto_operativo_pkey PRIMARY KEY (gasto_id);


--
-- Name: grupo_modificador grupo_modificador_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupo_modificador
    ADD CONSTRAINT grupo_modificador_nombre_key UNIQUE (nombre);


--
-- Name: grupo_modificador grupo_modificador_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.grupo_modificador
    ADD CONSTRAINT grupo_modificador_pkey PRIMARY KEY (grupo_id);


--
-- Name: horario_empleado horario_empleado_empleado_id_turno_id_dia_semana_vigente_de_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horario_empleado
    ADD CONSTRAINT horario_empleado_empleado_id_turno_id_dia_semana_vigente_de_key UNIQUE (empleado_id, turno_id, dia_semana, vigente_desde);


--
-- Name: horario_empleado horario_empleado_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horario_empleado
    ADD CONSTRAINT horario_empleado_pkey PRIMARY KEY (horario_id);


--
-- Name: impuesto impuesto_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.impuesto
    ADD CONSTRAINT impuesto_codigo_key UNIQUE (codigo);


--
-- Name: impuesto impuesto_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.impuesto
    ADD CONSTRAINT impuesto_pkey PRIMARY KEY (impuesto_id);


--
-- Name: insumo insumo_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insumo
    ADD CONSTRAINT insumo_codigo_key UNIQUE (codigo);


--
-- Name: insumo insumo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insumo
    ADD CONSTRAINT insumo_pkey PRIMARY KEY (insumo_id);


--
-- Name: kardex_movimiento kardex_movimiento_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT kardex_movimiento_pkey PRIMARY KEY (kardex_id);


--
-- Name: log_error log_error_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_error
    ADD CONSTRAINT log_error_pkey PRIMARY KEY (log_error_id);


--
-- Name: log_evento log_evento_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_evento
    ADD CONSTRAINT log_evento_pkey PRIMARY KEY (evento_id);


--
-- Name: lote_insumo lote_insumo_insumo_id_codigo_lote_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lote_insumo
    ADD CONSTRAINT lote_insumo_insumo_id_codigo_lote_key UNIQUE (insumo_id, codigo_lote);


--
-- Name: lote_insumo lote_insumo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lote_insumo
    ADD CONSTRAINT lote_insumo_pkey PRIMARY KEY (lote_id);


--
-- Name: merma merma_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.merma
    ADD CONSTRAINT merma_pkey PRIMARY KEY (merma_id);


--
-- Name: mesa mesa_numero_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mesa
    ADD CONSTRAINT mesa_numero_key UNIQUE (numero);


--
-- Name: mesa mesa_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.mesa
    ADD CONSTRAINT mesa_pkey PRIMARY KEY (mesa_id);


--
-- Name: metodo_pago metodo_pago_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.metodo_pago
    ADD CONSTRAINT metodo_pago_codigo_key UNIQUE (codigo);


--
-- Name: metodo_pago metodo_pago_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.metodo_pago
    ADD CONSTRAINT metodo_pago_pkey PRIMARY KEY (metodo_id);


--
-- Name: modulo modulo_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.modulo
    ADD CONSTRAINT modulo_codigo_key UNIQUE (codigo);


--
-- Name: modulo modulo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.modulo
    ADD CONSTRAINT modulo_pkey PRIMARY KEY (modulo_id);


--
-- Name: movimiento_bancario movimiento_bancario_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.movimiento_bancario
    ADD CONSTRAINT movimiento_bancario_pkey PRIMARY KEY (movimiento_id);


--
-- Name: opcion_modificador opcion_modificador_grupo_id_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.opcion_modificador
    ADD CONSTRAINT opcion_modificador_grupo_id_nombre_key UNIQUE (grupo_id, nombre);


--
-- Name: opcion_modificador opcion_modificador_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.opcion_modificador
    ADD CONSTRAINT opcion_modificador_pkey PRIMARY KEY (opcion_id);


--
-- Name: orden_compra_detalle orden_compra_detalle_orden_id_insumo_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra_detalle
    ADD CONSTRAINT orden_compra_detalle_orden_id_insumo_id_key UNIQUE (orden_id, insumo_id);


--
-- Name: orden_compra_detalle orden_compra_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra_detalle
    ADD CONSTRAINT orden_compra_detalle_pkey PRIMARY KEY (orden_detalle_id);


--
-- Name: orden_compra orden_compra_numero_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra
    ADD CONSTRAINT orden_compra_numero_key UNIQUE (numero);


--
-- Name: orden_compra orden_compra_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra
    ADD CONSTRAINT orden_compra_pkey PRIMARY KEY (orden_id);


--
-- Name: pago pago_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago
    ADD CONSTRAINT pago_pkey PRIMARY KEY (pago_id);


--
-- Name: pago_proveedor pago_proveedor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago_proveedor
    ADD CONSTRAINT pago_proveedor_pkey PRIMARY KEY (pago_proveedor_id);


--
-- Name: pedido_estado_historial pedido_estado_historial_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido_estado_historial
    ADD CONSTRAINT pedido_estado_historial_pkey PRIMARY KEY (historial_id);


--
-- Name: pedido pedido_numero_pedido_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT pedido_numero_pedido_key UNIQUE (numero_pedido);


--
-- Name: pedido pedido_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT pedido_pkey PRIMARY KEY (pedido_id);


--
-- Name: pedidodetalle_modificador pedidodetalle_modificador_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle_modificador
    ADD CONSTRAINT pedidodetalle_modificador_pkey PRIMARY KEY (pedidodetalle_id, opcion_id);


--
-- Name: pedidodetalle pedidodetalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle
    ADD CONSTRAINT pedidodetalle_pkey PRIMARY KEY (pedidodetalle_id);


--
-- Name: periodo_nomina periodo_nomina_anio_mes_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.periodo_nomina
    ADD CONSTRAINT periodo_nomina_anio_mes_key UNIQUE (anio, mes);


--
-- Name: periodo_nomina periodo_nomina_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.periodo_nomina
    ADD CONSTRAINT periodo_nomina_pkey PRIMARY KEY (periodo_id);


--
-- Name: permiso permiso_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permiso
    ADD CONSTRAINT permiso_codigo_key UNIQUE (codigo);


--
-- Name: permiso permiso_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permiso
    ADD CONSTRAINT permiso_pkey PRIMARY KEY (permiso_id);


--
-- Name: rol_permiso pk_rol_permiso; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_permiso
    ADD CONSTRAINT pk_rol_permiso PRIMARY KEY (rol_id, permiso_id);


--
-- Name: usuario_rol pk_usuario_rol; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario_rol
    ADD CONSTRAINT pk_usuario_rol PRIMARY KEY (usuario_id, rol_id);


--
-- Name: producto_etiqueta producto_etiqueta_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_etiqueta
    ADD CONSTRAINT producto_etiqueta_pkey PRIMARY KEY (producto_id, etiqueta_id);


--
-- Name: producto_grupo_modificador producto_grupo_modificador_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_grupo_modificador
    ADD CONSTRAINT producto_grupo_modificador_pkey PRIMARY KEY (producto_id, grupo_id);


--
-- Name: producto producto_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto
    ADD CONSTRAINT producto_pkey PRIMARY KEY (producto_id);


--
-- Name: producto producto_sku_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto
    ADD CONSTRAINT producto_sku_key UNIQUE (sku);


--
-- Name: producto producto_slug_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto
    ADD CONSTRAINT producto_slug_key UNIQUE (slug);


--
-- Name: promocion_dia promocion_dia_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.promocion_dia
    ADD CONSTRAINT promocion_dia_pkey PRIMARY KEY (promocion_id, dia_semana);


--
-- Name: promocion promocion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.promocion
    ADD CONSTRAINT promocion_pkey PRIMARY KEY (promocion_id);


--
-- Name: propina propina_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.propina
    ADD CONSTRAINT propina_pkey PRIMARY KEY (propina_id);


--
-- Name: proveedor proveedor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.proveedor
    ADD CONSTRAINT proveedor_pkey PRIMARY KEY (proveedor_id);


--
-- Name: proveedor proveedor_ruc_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.proveedor
    ADD CONSTRAINT proveedor_ruc_key UNIQUE (ruc);


--
-- Name: recepcion_detalle recepcion_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion_detalle
    ADD CONSTRAINT recepcion_detalle_pkey PRIMARY KEY (recepcion_detalle_id);


--
-- Name: recepcion recepcion_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion
    ADD CONSTRAINT recepcion_pkey PRIMARY KEY (recepcion_id);


--
-- Name: receta_detalle receta_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta_detalle
    ADD CONSTRAINT receta_detalle_pkey PRIMARY KEY (receta_id, insumo_id);


--
-- Name: receta receta_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta
    ADD CONSTRAINT receta_pkey PRIMARY KEY (receta_id);


--
-- Name: repartidor repartidor_empleado_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT repartidor_empleado_id_key UNIQUE (empleado_id);


--
-- Name: repartidor repartidor_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT repartidor_pkey PRIMARY KEY (repartidor_id);


--
-- Name: rol rol_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol
    ADD CONSTRAINT rol_nombre_key UNIQUE (nombre);


--
-- Name: rol_pago_detalle rol_pago_detalle_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago_detalle
    ADD CONSTRAINT rol_pago_detalle_pkey PRIMARY KEY (rol_pago_detalle_id);


--
-- Name: rol_pago_detalle rol_pago_detalle_rol_pago_id_rubro_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago_detalle
    ADD CONSTRAINT rol_pago_detalle_rol_pago_id_rubro_id_key UNIQUE (rol_pago_id, rubro_id);


--
-- Name: rol_pago rol_pago_periodo_id_empleado_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago
    ADD CONSTRAINT rol_pago_periodo_id_empleado_id_key UNIQUE (periodo_id, empleado_id);


--
-- Name: rol_pago rol_pago_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago
    ADD CONSTRAINT rol_pago_pkey PRIMARY KEY (rol_pago_id);


--
-- Name: rol rol_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol
    ADD CONSTRAINT rol_pkey PRIMARY KEY (rol_id);


--
-- Name: rubro_nomina rubro_nomina_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rubro_nomina
    ADD CONSTRAINT rubro_nomina_codigo_key UNIQUE (codigo);


--
-- Name: rubro_nomina rubro_nomina_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rubro_nomina
    ADD CONSTRAINT rubro_nomina_pkey PRIMARY KEY (rubro_id);


--
-- Name: sesion_usuario sesion_usuario_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sesion_usuario
    ADD CONSTRAINT sesion_usuario_pkey PRIMARY KEY (sesion_id);


--
-- Name: stock_insumo stock_insumo_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stock_insumo
    ADD CONSTRAINT stock_insumo_pkey PRIMARY KEY (insumo_id, bodega_id);


--
-- Name: turno_caja turno_caja_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.turno_caja
    ADD CONSTRAINT turno_caja_pkey PRIMARY KEY (turno_caja_id);


--
-- Name: turno turno_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.turno
    ADD CONSTRAINT turno_nombre_key UNIQUE (nombre);


--
-- Name: turno turno_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.turno
    ADD CONSTRAINT turno_pkey PRIMARY KEY (turno_id);


--
-- Name: unidad_medida unidad_medida_codigo_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.unidad_medida
    ADD CONSTRAINT unidad_medida_codigo_key UNIQUE (codigo);


--
-- Name: unidad_medida unidad_medida_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.unidad_medida
    ADD CONSTRAINT unidad_medida_pkey PRIMARY KEY (unidad_id);


--
-- Name: usuario usuario_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT usuario_email_key UNIQUE (email);


--
-- Name: usuario usuario_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT usuario_pkey PRIMARY KEY (usuario_id);


--
-- Name: zona_cobertura zona_cobertura_nombre_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.zona_cobertura
    ADD CONSTRAINT zona_cobertura_nombre_key UNIQUE (nombre);


--
-- Name: zona_cobertura zona_cobertura_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.zona_cobertura
    ADD CONSTRAINT zona_cobertura_pkey PRIMARY KEY (zona_id);


--
-- Name: idx_permiso_modulo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_permiso_modulo ON public.permiso USING btree (modulo_id);


--
-- Name: idx_rol_permiso_permiso; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_rol_permiso_permiso ON public.rol_permiso USING btree (permiso_id);


--
-- Name: idx_usuario_rol_asignador; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_usuario_rol_asignador ON public.usuario_rol USING btree (asignado_por);


--
-- Name: idx_usuario_rol_rol; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_usuario_rol_rol ON public.usuario_rol USING btree (rol_id);


--
-- Name: ix_asiento_det_cuenta; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_asiento_det_cuenta ON public.asiento_detalle USING btree (cuenta_id, asiento_id);


--
-- Name: ix_asiento_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_asiento_fecha ON public.asiento_contable USING btree (fecha);


--
-- Name: ix_asiento_origen; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_asiento_origen ON public.asiento_contable USING btree (tipo_origen, origen_id);


--
-- Name: ix_asistencia_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_asistencia_fecha ON public.asistencia USING btree (fecha, empleado_id);


--
-- Name: ix_auditoria_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_auditoria_fecha ON public.auditoria_cambio USING btree (fecha);


--
-- Name: ix_auditoria_tabla; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_auditoria_tabla ON public.auditoria_cambio USING btree (tabla, registro_id, fecha DESC);


--
-- Name: ix_carrito_item; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_carrito_item ON public.carrito_item USING btree (carrito_id);


--
-- Name: ix_carrito_usuario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_carrito_usuario ON public.carrito USING btree (usuario_id) WHERE ((estado)::text = 'ACTIVO'::text);


--
-- Name: ix_combo_comp_prod; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_combo_comp_prod ON public.combo_componente USING btree (producto_id);


--
-- Name: ix_comprobante_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_comprobante_fecha ON public.comprobante USING btree (fecha_emision, estado_sri);


--
-- Name: ix_comprobante_pedido; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_comprobante_pedido ON public.comprobante USING btree (pedido_id);


--
-- Name: ix_cxp_vencimiento; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_cxp_vencimiento ON public.cuenta_por_pagar USING btree (fecha_vencimiento) WHERE (saldo > (0)::numeric);


--
-- Name: ix_direccion_usuario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_direccion_usuario ON public.direccion_cliente USING btree (usuario_id);


--
-- Name: ix_empleado_cargo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_empleado_cargo ON public.empleado USING btree (cargo_id);


--
-- Name: ix_historial_pedido; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_historial_pedido ON public.pedido_estado_historial USING btree (pedido_id, cambiado_en);


--
-- Name: ix_kardex_insumo_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_kardex_insumo_fecha ON public.kardex_movimiento USING btree (insumo_id, fecha DESC);


--
-- Name: ix_kardex_pedido; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_kardex_pedido ON public.kardex_movimiento USING btree (pedido_id) WHERE (pedido_id IS NOT NULL);


--
-- Name: ix_log_error_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_log_error_fecha ON public.log_error USING btree (fecha DESC, nivel);


--
-- Name: ix_log_evento_tipo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_log_evento_tipo ON public.log_evento USING btree (tipo, fecha DESC);


--
-- Name: ix_lote_fefo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_lote_fefo ON public.lote_insumo USING btree (insumo_id, bodega_id, fecha_caducidad) WHERE (cantidad_actual > (0)::numeric);


--
-- Name: ix_merma_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_merma_fecha ON public.merma USING btree (fecha, motivo);


--
-- Name: ix_mov_banc_pendiente; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_mov_banc_pendiente ON public.movimiento_bancario USING btree (cuenta_bancaria_id, fecha) WHERE (conciliado = false);


--
-- Name: ix_oc_proveedor_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_oc_proveedor_fecha ON public.orden_compra USING btree (proveedor_id, fecha_emision DESC);


--
-- Name: ix_opcion_grupo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_opcion_grupo ON public.opcion_modificador USING btree (grupo_id) WHERE (activa = true);


--
-- Name: ix_pago_pedido; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pago_pedido ON public.pago USING btree (pedido_id);


--
-- Name: ix_pago_turno_caja; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pago_turno_caja ON public.pago USING btree (turno_caja_id) WHERE (turno_caja_id IS NOT NULL);


--
-- Name: ix_pedido_canal_fecha; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedido_canal_fecha ON public.pedido USING btree (canal, tipo_servicio, creado_en);


--
-- Name: ix_pedido_creado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedido_creado ON public.pedido USING btree (creado_en);


--
-- Name: ix_pedido_estado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedido_estado ON public.pedido USING btree (estado_id, creado_en DESC);


--
-- Name: ix_pedido_repartidor; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedido_repartidor ON public.pedido USING btree (repartidor_id) WHERE (repartidor_id IS NOT NULL);


--
-- Name: ix_pedido_usuario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedido_usuario ON public.pedido USING btree (usuario_id, creado_en DESC);


--
-- Name: ix_pedidodet_pedido; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedidodet_pedido ON public.pedidodetalle USING btree (pedido_id);


--
-- Name: ix_pedidodet_producto; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedidodet_producto ON public.pedidodetalle USING btree (producto_id);


--
-- Name: ix_pedidodetmod_opcion; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_pedidodetmod_opcion ON public.pedidodetalle_modificador USING btree (opcion_id);


--
-- Name: ix_producto_catalogo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_producto_catalogo ON public.producto USING btree (categoria_id, nombre) WHERE ((activo = true) AND (disponible_web = true));


--
-- Name: ix_promocion_producto; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_promocion_producto ON public.promocion USING btree (producto_id) WHERE (producto_id IS NOT NULL);


--
-- Name: ix_promocion_vigente; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_promocion_vigente ON public.promocion USING btree (activa, fecha_inicio, fecha_fin);


--
-- Name: ix_propina_empleado; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_propina_empleado ON public.propina USING btree (empleado_id, fecha);


--
-- Name: ix_recepcion_orden; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_recepcion_orden ON public.recepcion USING btree (orden_id);


--
-- Name: ix_receta_det_insumo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_receta_det_insumo ON public.receta_detalle USING btree (insumo_id);


--
-- Name: ix_sesion_usuario; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_sesion_usuario ON public.sesion_usuario USING btree (usuario_id, inicio DESC);


--
-- Name: ix_usuario_rol; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_usuario_rol ON public.usuario USING btree (rol_id);


--
-- Name: ux_carrito_session_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_carrito_session_token ON public.carrito USING btree (session_token) WHERE (session_token IS NOT NULL);


--
-- Name: ux_empleado_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_empleado_email ON public.empleado USING btree (email) WHERE (email IS NOT NULL);


--
-- Name: ux_promocion_codigo; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_promocion_codigo ON public.promocion USING btree (codigo) WHERE (codigo IS NOT NULL);


--
-- Name: ux_receta_opcion_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_receta_opcion_id ON public.receta USING btree (opcion_id) WHERE (opcion_id IS NOT NULL);


--
-- Name: ux_receta_producto_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_receta_producto_id ON public.receta USING btree (producto_id) WHERE (producto_id IS NOT NULL);


--
-- Name: ux_usuario_empleado_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_usuario_empleado_id ON public.usuario USING btree (empleado_id) WHERE (empleado_id IS NOT NULL);


--
-- Name: ux_usuario_tipo_identificacion_identificacion; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ux_usuario_tipo_identificacion_identificacion ON public.usuario USING btree (tipo_identificacion, identificacion) WHERE ((tipo_identificacion IS NOT NULL) AND (identificacion IS NOT NULL));


--
-- Name: v_balance_contable _RETURN; Type: RULE; Schema: public; Owner: -
--

CREATE OR REPLACE VIEW public.v_balance_contable AS
 SELECT c.cuenta_id,
    c.codigo,
    c.nombre,
    c.tipo,
    c.naturaleza,
    COALESCE(sum(ad.debe) FILTER (WHERE ((a.estado)::text = 'MAYORIZADO'::text)), (0)::numeric) AS debe,
    COALESCE(sum(ad.haber) FILTER (WHERE ((a.estado)::text = 'MAYORIZADO'::text)), (0)::numeric) AS haber
   FROM ((public.cuenta_contable c
     LEFT JOIN public.asiento_detalle ad USING (cuenta_id))
     LEFT JOIN public.asiento_contable a USING (asiento_id))
  GROUP BY c.cuenta_id;


--
-- Name: asiento_detalle trg_asiento_detalle_validar; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_asiento_detalle_validar BEFORE INSERT OR DELETE OR UPDATE ON public.asiento_detalle FOR EACH ROW EXECUTE FUNCTION public.fn_asiento_detalle_editable();


--
-- Name: asiento_contable trg_asiento_mayorizar; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_asiento_mayorizar BEFORE INSERT OR DELETE OR UPDATE ON public.asiento_contable FOR EACH ROW EXECUTE FUNCTION public.fn_validar_asiento();


--
-- Name: opcion_modificador trg_aud_opcion; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_aud_opcion AFTER DELETE OR UPDATE ON public.opcion_modificador FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('opcion_id');


--
-- Name: pedido trg_aud_pedido; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_aud_pedido AFTER DELETE OR UPDATE ON public.pedido FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('pedido_id');


--
-- Name: producto trg_aud_producto; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_aud_producto AFTER DELETE OR UPDATE ON public.producto FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('producto_id');


--
-- Name: promocion trg_aud_promocion; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_aud_promocion AFTER DELETE OR UPDATE ON public.promocion FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('promocion_id');


--
-- Name: stock_insumo trg_aud_stock; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_aud_stock AFTER DELETE OR UPDATE ON public.stock_insumo FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('insumo_id', 'bodega_id');


--
-- Name: modulo trg_auditoria_modulo; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_modulo AFTER INSERT OR DELETE OR UPDATE ON public.modulo FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('modulo_id');


--
-- Name: permiso trg_auditoria_permiso; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_permiso AFTER INSERT OR DELETE OR UPDATE ON public.permiso FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('permiso_id');


--
-- Name: rol trg_auditoria_rol; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_rol AFTER INSERT OR DELETE OR UPDATE ON public.rol FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('rol_id');


--
-- Name: rol_permiso trg_auditoria_rol_permiso; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_rol_permiso AFTER INSERT OR DELETE OR UPDATE ON public.rol_permiso FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('rol_id', 'permiso_id');


--
-- Name: usuario trg_auditoria_usuario; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_usuario AFTER INSERT OR DELETE OR UPDATE ON public.usuario FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('usuario_id');


--
-- Name: usuario_rol trg_auditoria_usuario_rol; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_auditoria_usuario_rol AFTER INSERT OR DELETE OR UPDATE ON public.usuario_rol FOR EACH ROW EXECUTE FUNCTION public.fn_registrar_auditoria('usuario_id', 'rol_id');


--
-- Name: usuario trg_normalizar_usuario; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_normalizar_usuario BEFORE INSERT OR UPDATE ON public.usuario FOR EACH ROW EXECUTE FUNCTION public.fn_normalizar_usuario();


--
-- Name: pedido trg_pedido_historial; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_pedido_historial AFTER INSERT OR UPDATE OF estado_id ON public.pedido FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_historial();


--
-- Name: pedido trg_pedido_inventario; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_pedido_inventario AFTER INSERT OR UPDATE OF estado_id ON public.pedido FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_inventario();


--
-- Name: rol_permiso trg_seguridad_cambio_permiso; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_seguridad_cambio_permiso AFTER INSERT OR DELETE OR UPDATE ON public.rol_permiso FOR EACH ROW EXECUTE FUNCTION public.fn_seguridad_cambio_permiso();


--
-- Name: usuario_rol trg_seguridad_cambio_rol; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_seguridad_cambio_rol AFTER INSERT OR DELETE OR UPDATE ON public.usuario_rol FOR EACH ROW EXECUTE FUNCTION public.fn_seguridad_cambio_rol();


--
-- Name: usuario trg_seguridad_cambio_usuario; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_seguridad_cambio_usuario AFTER UPDATE ON public.usuario FOR EACH ROW EXECUTE FUNCTION public.fn_seguridad_cambio_usuario();


--
-- Name: usuario trg_sincronizar_usuario_rol; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_sincronizar_usuario_rol AFTER INSERT OR UPDATE OF rol_id ON public.usuario FOR EACH ROW EXECUTE FUNCTION public.fn_sincronizar_usuario_rol();


--
-- Name: carrito trg_touch_carrito; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_carrito BEFORE UPDATE ON public.carrito FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: empleado trg_touch_empleado; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_empleado BEFORE UPDATE ON public.empleado FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: insumo trg_touch_insumo; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_insumo BEFORE UPDATE ON public.insumo FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: pedido trg_touch_pedido; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_pedido BEFORE UPDATE ON public.pedido FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: producto trg_touch_producto; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_producto BEFORE UPDATE ON public.producto FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: promocion trg_touch_promocion; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_promocion BEFORE UPDATE ON public.promocion FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: stock_insumo trg_touch_stock_insumo; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_touch_stock_insumo BEFORE UPDATE ON public.stock_insumo FOR EACH ROW EXECUTE FUNCTION public.fn_touch_negocio();


--
-- Name: asiento_contable fk_asiento_contable_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_contable
    ADD CONSTRAINT fk_asiento_contable_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: asiento_detalle fk_asiento_detalle_asiento_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_detalle
    ADD CONSTRAINT fk_asiento_detalle_asiento_id FOREIGN KEY (asiento_id) REFERENCES public.asiento_contable(asiento_id);


--
-- Name: asiento_detalle fk_asiento_detalle_cuenta_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asiento_detalle
    ADD CONSTRAINT fk_asiento_detalle_cuenta_id FOREIGN KEY (cuenta_id) REFERENCES public.cuenta_contable(cuenta_id);


--
-- Name: asistencia fk_asistencia_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencia
    ADD CONSTRAINT fk_asistencia_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: asistencia fk_asistencia_turno_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.asistencia
    ADD CONSTRAINT fk_asistencia_turno_id FOREIGN KEY (turno_id) REFERENCES public.turno(turno_id);


--
-- Name: auditoria_cambio fk_auditoria_cambio_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.auditoria_cambio
    ADD CONSTRAINT fk_auditoria_cambio_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: carrito_item fk_carrito_item_carrito_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item
    ADD CONSTRAINT fk_carrito_item_carrito_id FOREIGN KEY (carrito_id) REFERENCES public.carrito(carrito_id);


--
-- Name: carrito_item_opcion fk_carrito_item_opcion_carrito_item_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item_opcion
    ADD CONSTRAINT fk_carrito_item_opcion_carrito_item_id FOREIGN KEY (carrito_item_id) REFERENCES public.carrito_item(carrito_item_id);


--
-- Name: carrito_item_opcion fk_carrito_item_opcion_opcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item_opcion
    ADD CONSTRAINT fk_carrito_item_opcion_opcion_id FOREIGN KEY (opcion_id) REFERENCES public.opcion_modificador(opcion_id);


--
-- Name: carrito_item fk_carrito_item_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito_item
    ADD CONSTRAINT fk_carrito_item_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: carrito fk_carrito_promocion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito
    ADD CONSTRAINT fk_carrito_promocion_id FOREIGN KEY (promocion_id) REFERENCES public.promocion(promocion_id);


--
-- Name: carrito fk_carrito_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carrito
    ADD CONSTRAINT fk_carrito_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: categoria_gasto fk_categoria_gasto_cuenta_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categoria_gasto
    ADD CONSTRAINT fk_categoria_gasto_cuenta_id FOREIGN KEY (cuenta_id) REFERENCES public.cuenta_contable(cuenta_id);


--
-- Name: combo_componente fk_combo_componente_combo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.combo_componente
    ADD CONSTRAINT fk_combo_componente_combo_id FOREIGN KEY (combo_id) REFERENCES public.producto(producto_id);


--
-- Name: combo_componente fk_combo_componente_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.combo_componente
    ADD CONSTRAINT fk_combo_componente_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: comprobante fk_comprobante_asiento_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante
    ADD CONSTRAINT fk_comprobante_asiento_id FOREIGN KEY (asiento_id) REFERENCES public.asiento_contable(asiento_id);


--
-- Name: comprobante_detalle fk_comprobante_detalle_comprobante_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante_detalle
    ADD CONSTRAINT fk_comprobante_detalle_comprobante_id FOREIGN KEY (comprobante_id) REFERENCES public.comprobante(comprobante_id);


--
-- Name: comprobante_detalle fk_comprobante_detalle_impuesto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante_detalle
    ADD CONSTRAINT fk_comprobante_detalle_impuesto_id FOREIGN KEY (impuesto_id) REFERENCES public.impuesto(impuesto_id);


--
-- Name: comprobante_detalle fk_comprobante_detalle_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante_detalle
    ADD CONSTRAINT fk_comprobante_detalle_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: comprobante fk_comprobante_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.comprobante
    ADD CONSTRAINT fk_comprobante_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: conciliacion fk_conciliacion_gasto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT fk_conciliacion_gasto_id FOREIGN KEY (gasto_id) REFERENCES public.gasto_operativo(gasto_id);


--
-- Name: conciliacion fk_conciliacion_movimiento_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT fk_conciliacion_movimiento_id FOREIGN KEY (movimiento_id) REFERENCES public.movimiento_bancario(movimiento_id);


--
-- Name: conciliacion fk_conciliacion_pago_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT fk_conciliacion_pago_id FOREIGN KEY (pago_id) REFERENCES public.pago(pago_id);


--
-- Name: conciliacion fk_conciliacion_pago_proveedor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT fk_conciliacion_pago_proveedor_id FOREIGN KEY (pago_proveedor_id) REFERENCES public.pago_proveedor(pago_proveedor_id);


--
-- Name: conciliacion fk_conciliacion_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conciliacion
    ADD CONSTRAINT fk_conciliacion_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: contrato fk_contrato_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.contrato
    ADD CONSTRAINT fk_contrato_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: cuenta_bancaria fk_cuenta_bancaria_cuenta_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_bancaria
    ADD CONSTRAINT fk_cuenta_bancaria_cuenta_id FOREIGN KEY (cuenta_id) REFERENCES public.cuenta_contable(cuenta_id);


--
-- Name: cuenta_contable fk_cuenta_contable_padre_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_contable
    ADD CONSTRAINT fk_cuenta_contable_padre_id FOREIGN KEY (padre_id) REFERENCES public.cuenta_contable(cuenta_id);


--
-- Name: cuenta_por_pagar fk_cuenta_por_pagar_orden_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_por_pagar
    ADD CONSTRAINT fk_cuenta_por_pagar_orden_id FOREIGN KEY (orden_id) REFERENCES public.orden_compra(orden_id);


--
-- Name: cuenta_por_pagar fk_cuenta_por_pagar_proveedor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_por_pagar
    ADD CONSTRAINT fk_cuenta_por_pagar_proveedor_id FOREIGN KEY (proveedor_id) REFERENCES public.proveedor(proveedor_id);


--
-- Name: cuenta_por_pagar fk_cuenta_por_pagar_recepcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cuenta_por_pagar
    ADD CONSTRAINT fk_cuenta_por_pagar_recepcion_id FOREIGN KEY (recepcion_id) REFERENCES public.recepcion(recepcion_id);


--
-- Name: devolucion_proveedor_detalle fk_devolucion_proveedor_detalle_devolucion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor_detalle
    ADD CONSTRAINT fk_devolucion_proveedor_detalle_devolucion_id FOREIGN KEY (devolucion_id) REFERENCES public.devolucion_proveedor(devolucion_id);


--
-- Name: devolucion_proveedor_detalle fk_devolucion_proveedor_detalle_recepcion_detalle_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor_detalle
    ADD CONSTRAINT fk_devolucion_proveedor_detalle_recepcion_detalle_id FOREIGN KEY (recepcion_detalle_id) REFERENCES public.recepcion_detalle(recepcion_detalle_id);


--
-- Name: devolucion_proveedor fk_devolucion_proveedor_proveedor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor
    ADD CONSTRAINT fk_devolucion_proveedor_proveedor_id FOREIGN KEY (proveedor_id) REFERENCES public.proveedor(proveedor_id);


--
-- Name: devolucion_proveedor fk_devolucion_proveedor_recepcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.devolucion_proveedor
    ADD CONSTRAINT fk_devolucion_proveedor_recepcion_id FOREIGN KEY (recepcion_id) REFERENCES public.recepcion(recepcion_id);


--
-- Name: direccion_cliente fk_direccion_cliente_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.direccion_cliente
    ADD CONSTRAINT fk_direccion_cliente_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: direccion_cliente fk_direccion_cliente_zona_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.direccion_cliente
    ADD CONSTRAINT fk_direccion_cliente_zona_id FOREIGN KEY (zona_id) REFERENCES public.zona_cobertura(zona_id);


--
-- Name: empleado fk_empleado_cargo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.empleado
    ADD CONSTRAINT fk_empleado_cargo_id FOREIGN KEY (cargo_id) REFERENCES public.cargo(cargo_id);


--
-- Name: gasto_operativo fk_gasto_operativo_asiento_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_asiento_id FOREIGN KEY (asiento_id) REFERENCES public.asiento_contable(asiento_id);


--
-- Name: gasto_operativo fk_gasto_operativo_categoria_gasto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_categoria_gasto_id FOREIGN KEY (categoria_gasto_id) REFERENCES public.categoria_gasto(categoria_gasto_id);


--
-- Name: gasto_operativo fk_gasto_operativo_metodo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_metodo_id FOREIGN KEY (metodo_id) REFERENCES public.metodo_pago(metodo_id);


--
-- Name: gasto_operativo fk_gasto_operativo_proveedor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_proveedor_id FOREIGN KEY (proveedor_id) REFERENCES public.proveedor(proveedor_id);


--
-- Name: gasto_operativo fk_gasto_operativo_turno_caja_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_turno_caja_id FOREIGN KEY (turno_caja_id) REFERENCES public.turno_caja(turno_caja_id);


--
-- Name: gasto_operativo fk_gasto_operativo_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gasto_operativo
    ADD CONSTRAINT fk_gasto_operativo_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: horario_empleado fk_horario_empleado_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horario_empleado
    ADD CONSTRAINT fk_horario_empleado_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: horario_empleado fk_horario_empleado_turno_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.horario_empleado
    ADD CONSTRAINT fk_horario_empleado_turno_id FOREIGN KEY (turno_id) REFERENCES public.turno(turno_id);


--
-- Name: insumo fk_insumo_unidad_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.insumo
    ADD CONSTRAINT fk_insumo_unidad_id FOREIGN KEY (unidad_id) REFERENCES public.unidad_medida(unidad_id);


--
-- Name: kardex_movimiento fk_kardex_devolucion; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_devolucion FOREIGN KEY (devolucion_id) REFERENCES public.devolucion_proveedor(devolucion_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_bodega_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_bodega_id FOREIGN KEY (bodega_id) REFERENCES public.bodega(bodega_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_lote_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_lote_id FOREIGN KEY (lote_id) REFERENCES public.lote_insumo(lote_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_merma_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_merma_id FOREIGN KEY (merma_id) REFERENCES public.merma(merma_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: kardex_movimiento fk_kardex_movimiento_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.kardex_movimiento
    ADD CONSTRAINT fk_kardex_movimiento_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: log_error fk_log_error_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_error
    ADD CONSTRAINT fk_log_error_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: log_evento fk_log_evento_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_evento
    ADD CONSTRAINT fk_log_evento_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: log_evento fk_log_evento_sesion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_evento
    ADD CONSTRAINT fk_log_evento_sesion_id FOREIGN KEY (sesion_id) REFERENCES public.sesion_usuario(sesion_id);


--
-- Name: log_evento fk_log_evento_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.log_evento
    ADD CONSTRAINT fk_log_evento_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: lote_insumo fk_lote_insumo_bodega_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lote_insumo
    ADD CONSTRAINT fk_lote_insumo_bodega_id FOREIGN KEY (bodega_id) REFERENCES public.bodega(bodega_id);


--
-- Name: lote_insumo fk_lote_insumo_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lote_insumo
    ADD CONSTRAINT fk_lote_insumo_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: lote_insumo fk_lote_recepcion_det; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.lote_insumo
    ADD CONSTRAINT fk_lote_recepcion_det FOREIGN KEY (recepcion_detalle_id) REFERENCES public.recepcion_detalle(recepcion_detalle_id);


--
-- Name: merma fk_merma_bodega_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.merma
    ADD CONSTRAINT fk_merma_bodega_id FOREIGN KEY (bodega_id) REFERENCES public.bodega(bodega_id);


--
-- Name: merma fk_merma_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.merma
    ADD CONSTRAINT fk_merma_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: merma fk_merma_lote_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.merma
    ADD CONSTRAINT fk_merma_lote_id FOREIGN KEY (lote_id) REFERENCES public.lote_insumo(lote_id);


--
-- Name: merma fk_merma_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.merma
    ADD CONSTRAINT fk_merma_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: movimiento_bancario fk_movimiento_bancario_cuenta_bancaria_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.movimiento_bancario
    ADD CONSTRAINT fk_movimiento_bancario_cuenta_bancaria_id FOREIGN KEY (cuenta_bancaria_id) REFERENCES public.cuenta_bancaria(cuenta_bancaria_id);


--
-- Name: opcion_modificador fk_opcion_modificador_grupo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.opcion_modificador
    ADD CONSTRAINT fk_opcion_modificador_grupo_id FOREIGN KEY (grupo_id) REFERENCES public.grupo_modificador(grupo_id);


--
-- Name: orden_compra_detalle fk_orden_compra_detalle_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra_detalle
    ADD CONSTRAINT fk_orden_compra_detalle_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: orden_compra_detalle fk_orden_compra_detalle_orden_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra_detalle
    ADD CONSTRAINT fk_orden_compra_detalle_orden_id FOREIGN KEY (orden_id) REFERENCES public.orden_compra(orden_id);


--
-- Name: orden_compra fk_orden_compra_proveedor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra
    ADD CONSTRAINT fk_orden_compra_proveedor_id FOREIGN KEY (proveedor_id) REFERENCES public.proveedor(proveedor_id);


--
-- Name: orden_compra fk_orden_compra_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.orden_compra
    ADD CONSTRAINT fk_orden_compra_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: pago fk_pago_metodo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago
    ADD CONSTRAINT fk_pago_metodo_id FOREIGN KEY (metodo_id) REFERENCES public.metodo_pago(metodo_id);


--
-- Name: pago fk_pago_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago
    ADD CONSTRAINT fk_pago_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: pago_proveedor fk_pago_proveedor_cxp_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago_proveedor
    ADD CONSTRAINT fk_pago_proveedor_cxp_id FOREIGN KEY (cxp_id) REFERENCES public.cuenta_por_pagar(cxp_id);


--
-- Name: pago fk_pago_turno_caja_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago
    ADD CONSTRAINT fk_pago_turno_caja_id FOREIGN KEY (turno_caja_id) REFERENCES public.turno_caja(turno_caja_id);


--
-- Name: pago_proveedor fk_pagoprov_metodo; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pago_proveedor
    ADD CONSTRAINT fk_pagoprov_metodo FOREIGN KEY (metodo_id) REFERENCES public.metodo_pago(metodo_id);


--
-- Name: pedido fk_pedido_direccion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_direccion_id FOREIGN KEY (direccion_id) REFERENCES public.direccion_cliente(direccion_id);


--
-- Name: pedido_estado_historial fk_pedido_estado_historial_estado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido_estado_historial
    ADD CONSTRAINT fk_pedido_estado_historial_estado_id FOREIGN KEY (estado_id) REFERENCES public.estado_pedido(estado_id);


--
-- Name: pedido_estado_historial fk_pedido_estado_historial_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido_estado_historial
    ADD CONSTRAINT fk_pedido_estado_historial_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: pedido_estado_historial fk_pedido_estado_historial_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido_estado_historial
    ADD CONSTRAINT fk_pedido_estado_historial_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: pedido fk_pedido_estado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_estado_id FOREIGN KEY (estado_id) REFERENCES public.estado_pedido(estado_id);


--
-- Name: pedido fk_pedido_mesa_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_mesa_id FOREIGN KEY (mesa_id) REFERENCES public.mesa(mesa_id);


--
-- Name: pedido fk_pedido_promocion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_promocion_id FOREIGN KEY (promocion_id) REFERENCES public.promocion(promocion_id);


--
-- Name: pedido fk_pedido_repartidor_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_repartidor_id FOREIGN KEY (repartidor_id) REFERENCES public.repartidor(repartidor_id);


--
-- Name: pedido fk_pedido_turno_caja; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_turno_caja FOREIGN KEY (turno_caja_id) REFERENCES public.turno_caja(turno_caja_id);


--
-- Name: pedido fk_pedido_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: pedido fk_pedido_zona_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedido
    ADD CONSTRAINT fk_pedido_zona_id FOREIGN KEY (zona_id) REFERENCES public.zona_cobertura(zona_id);


--
-- Name: pedidodetalle_modificador fk_pedidodetalle_modificador_opcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle_modificador
    ADD CONSTRAINT fk_pedidodetalle_modificador_opcion_id FOREIGN KEY (opcion_id) REFERENCES public.opcion_modificador(opcion_id);


--
-- Name: pedidodetalle_modificador fk_pedidodetalle_modificador_pedidodetalle_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle_modificador
    ADD CONSTRAINT fk_pedidodetalle_modificador_pedidodetalle_id FOREIGN KEY (pedidodetalle_id) REFERENCES public.pedidodetalle(pedidodetalle_id);


--
-- Name: pedidodetalle fk_pedidodetalle_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle
    ADD CONSTRAINT fk_pedidodetalle_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: pedidodetalle fk_pedidodetalle_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pedidodetalle
    ADD CONSTRAINT fk_pedidodetalle_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: permiso fk_permiso_modulo; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.permiso
    ADD CONSTRAINT fk_permiso_modulo FOREIGN KEY (modulo_id) REFERENCES public.modulo(modulo_id) ON DELETE RESTRICT;


--
-- Name: producto fk_producto_categoria_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto
    ADD CONSTRAINT fk_producto_categoria_id FOREIGN KEY (categoria_id) REFERENCES public.categoria(categoria_id);


--
-- Name: producto_etiqueta fk_producto_etiqueta_etiqueta_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_etiqueta
    ADD CONSTRAINT fk_producto_etiqueta_etiqueta_id FOREIGN KEY (etiqueta_id) REFERENCES public.etiqueta(etiqueta_id);


--
-- Name: producto_etiqueta fk_producto_etiqueta_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_etiqueta
    ADD CONSTRAINT fk_producto_etiqueta_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: producto_grupo_modificador fk_producto_grupo_modificador_grupo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_grupo_modificador
    ADD CONSTRAINT fk_producto_grupo_modificador_grupo_id FOREIGN KEY (grupo_id) REFERENCES public.grupo_modificador(grupo_id);


--
-- Name: producto_grupo_modificador fk_producto_grupo_modificador_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto_grupo_modificador
    ADD CONSTRAINT fk_producto_grupo_modificador_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: producto fk_producto_impuesto; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.producto
    ADD CONSTRAINT fk_producto_impuesto FOREIGN KEY (impuesto_id) REFERENCES public.impuesto(impuesto_id);


--
-- Name: promocion fk_promocion_categoria_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.promocion
    ADD CONSTRAINT fk_promocion_categoria_id FOREIGN KEY (categoria_id) REFERENCES public.categoria(categoria_id);


--
-- Name: promocion_dia fk_promocion_dia_promocion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.promocion_dia
    ADD CONSTRAINT fk_promocion_dia_promocion_id FOREIGN KEY (promocion_id) REFERENCES public.promocion(promocion_id);


--
-- Name: promocion fk_promocion_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.promocion
    ADD CONSTRAINT fk_promocion_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: propina fk_propina_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.propina
    ADD CONSTRAINT fk_propina_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: propina fk_propina_pedido_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.propina
    ADD CONSTRAINT fk_propina_pedido_id FOREIGN KEY (pedido_id) REFERENCES public.pedido(pedido_id);


--
-- Name: propina fk_propina_rol_pago_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.propina
    ADD CONSTRAINT fk_propina_rol_pago_id FOREIGN KEY (rol_pago_id) REFERENCES public.rol_pago(rol_pago_id);


--
-- Name: recepcion fk_recepcion_bodega_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion
    ADD CONSTRAINT fk_recepcion_bodega_id FOREIGN KEY (bodega_id) REFERENCES public.bodega(bodega_id);


--
-- Name: recepcion_detalle fk_recepcion_detalle_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion_detalle
    ADD CONSTRAINT fk_recepcion_detalle_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: recepcion_detalle fk_recepcion_detalle_orden_detalle_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion_detalle
    ADD CONSTRAINT fk_recepcion_detalle_orden_detalle_id FOREIGN KEY (orden_detalle_id) REFERENCES public.orden_compra_detalle(orden_detalle_id);


--
-- Name: recepcion_detalle fk_recepcion_detalle_recepcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion_detalle
    ADD CONSTRAINT fk_recepcion_detalle_recepcion_id FOREIGN KEY (recepcion_id) REFERENCES public.recepcion(recepcion_id);


--
-- Name: recepcion fk_recepcion_orden_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion
    ADD CONSTRAINT fk_recepcion_orden_id FOREIGN KEY (orden_id) REFERENCES public.orden_compra(orden_id);


--
-- Name: recepcion fk_recepcion_recibido_por; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.recepcion
    ADD CONSTRAINT fk_recepcion_recibido_por FOREIGN KEY (recibido_por) REFERENCES public.usuario(usuario_id);


--
-- Name: receta_detalle fk_receta_detalle_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta_detalle
    ADD CONSTRAINT fk_receta_detalle_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: receta_detalle fk_receta_detalle_receta_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta_detalle
    ADD CONSTRAINT fk_receta_detalle_receta_id FOREIGN KEY (receta_id) REFERENCES public.receta(receta_id);


--
-- Name: receta fk_receta_opcion_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta
    ADD CONSTRAINT fk_receta_opcion_id FOREIGN KEY (opcion_id) REFERENCES public.opcion_modificador(opcion_id);


--
-- Name: receta fk_receta_producto_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.receta
    ADD CONSTRAINT fk_receta_producto_id FOREIGN KEY (producto_id) REFERENCES public.producto(producto_id);


--
-- Name: repartidor fk_repartidor_empleado; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.repartidor
    ADD CONSTRAINT fk_repartidor_empleado FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: rol_pago_detalle fk_rol_pago_detalle_rol_pago_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago_detalle
    ADD CONSTRAINT fk_rol_pago_detalle_rol_pago_id FOREIGN KEY (rol_pago_id) REFERENCES public.rol_pago(rol_pago_id);


--
-- Name: rol_pago_detalle fk_rol_pago_detalle_rubro_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago_detalle
    ADD CONSTRAINT fk_rol_pago_detalle_rubro_id FOREIGN KEY (rubro_id) REFERENCES public.rubro_nomina(rubro_id);


--
-- Name: rol_pago fk_rol_pago_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago
    ADD CONSTRAINT fk_rol_pago_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: rol_pago fk_rol_pago_periodo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_pago
    ADD CONSTRAINT fk_rol_pago_periodo_id FOREIGN KEY (periodo_id) REFERENCES public.periodo_nomina(periodo_id);


--
-- Name: rol_permiso fk_rp_permiso; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_permiso
    ADD CONSTRAINT fk_rp_permiso FOREIGN KEY (permiso_id) REFERENCES public.permiso(permiso_id) ON DELETE RESTRICT;


--
-- Name: rol_permiso fk_rp_rol; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.rol_permiso
    ADD CONSTRAINT fk_rp_rol FOREIGN KEY (rol_id) REFERENCES public.rol(rol_id) ON DELETE RESTRICT;


--
-- Name: sesion_usuario fk_sesion_usuario_usuario_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sesion_usuario
    ADD CONSTRAINT fk_sesion_usuario_usuario_id FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id);


--
-- Name: stock_insumo fk_stock_insumo_bodega_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stock_insumo
    ADD CONSTRAINT fk_stock_insumo_bodega_id FOREIGN KEY (bodega_id) REFERENCES public.bodega(bodega_id);


--
-- Name: stock_insumo fk_stock_insumo_insumo_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stock_insumo
    ADD CONSTRAINT fk_stock_insumo_insumo_id FOREIGN KEY (insumo_id) REFERENCES public.insumo(insumo_id);


--
-- Name: turno_caja fk_turno_caja_caja_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.turno_caja
    ADD CONSTRAINT fk_turno_caja_caja_id FOREIGN KEY (caja_id) REFERENCES public.caja(caja_id);


--
-- Name: turno_caja fk_turno_caja_empleado_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.turno_caja
    ADD CONSTRAINT fk_turno_caja_empleado_id FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: usuario_rol fk_ur_asignador; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario_rol
    ADD CONSTRAINT fk_ur_asignador FOREIGN KEY (asignado_por) REFERENCES public.usuario(usuario_id) ON DELETE RESTRICT;


--
-- Name: usuario_rol fk_ur_rol; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario_rol
    ADD CONSTRAINT fk_ur_rol FOREIGN KEY (rol_id) REFERENCES public.rol(rol_id) ON DELETE RESTRICT;


--
-- Name: usuario_rol fk_ur_usuario; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario_rol
    ADD CONSTRAINT fk_ur_usuario FOREIGN KEY (usuario_id) REFERENCES public.usuario(usuario_id) ON DELETE RESTRICT;


--
-- Name: usuario fk_usuario_empleado; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT fk_usuario_empleado FOREIGN KEY (empleado_id) REFERENCES public.empleado(empleado_id);


--
-- Name: usuario fk_usuario_rol_id; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usuario
    ADD CONSTRAINT fk_usuario_rol_id FOREIGN KEY (rol_id) REFERENCES public.rol(rol_id);


--
-- PostgreSQL database dump complete
--

-- Restore schema lookup for Prisma migration bookkeeping.
SET search_path TO public;

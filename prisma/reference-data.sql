COPY public.bodega (bodega_id, nombre, tipo, activa) FROM stdin;
1	Cocina (línea)	COCINA	t
2	Bodega seca	SECA	t
3	Cámara refrigerada	REFRIGERADA	t
\.
COPY public.caja (caja_id, nombre, ubicacion, activa) FROM stdin;
1	Caja principal POS	Local Av. 6 de Diciembre y Whymper	t
\.
COPY public.cargo (cargo_id, nombre, area, salario_referencial) FROM stdin;
1	Administrador	ADMINISTRATIVA	900.00
2	Parrillero	COCINA	520.00
3	Cajero	SERVICIO	490.00
4	Motorizado	LOGISTICA	482.00
5	Ayudante de cocina	COCINA	482.00
\.
COPY public.categoria (categoria_id, nombre, slug, descripcion, orden, activa) FROM stdin;
1	Hamburguesas	hamburguesas	\N	1	t
2	Acompañamientos	acompanamientos	\N	2	t
3	Alitas	alitas	\N	3	t
4	Bebidas	bebidas	\N	4	t
5	Postres y malteadas	postres-malteadas	\N	5	t
6	Combos y promos	combos-promos	\N	6	t
\.
COPY public.categoria_gasto (categoria_gasto_id, nombre, cuenta_id) FROM stdin;
1	Servicios básicos	62
2	Gas y suministros	63
3	Sueldos y salarios	61
\.
COPY public.combo_componente (combo_id, producto_id, cantidad) FROM stdin;
7	1	1
7	3	1
7	5	1
8	1	2
8	3	2
8	4	1
\.
COPY public.cuenta_contable (cuenta_id, padre_id, codigo, nombre, tipo, naturaleza, acepta_movimiento) FROM stdin;
1	\N	1	ACTIVO	ACTIVO	DEUDORA	f
2	\N	2	PASIVO	PASIVO	ACREEDORA	f
3	\N	3	PATRIMONIO	PATRIMONIO	ACREEDORA	f
4	\N	4	INGRESOS	INGRESO	ACREEDORA	f
5	\N	5	COSTOS	COSTO	DEUDORA	f
6	\N	6	GASTOS	GASTO	DEUDORA	f
11	1	1.1.01	Caja	ACTIVO	DEUDORA	t
12	1	1.1.02	Bancos	ACTIVO	DEUDORA	t
13	1	1.1.03	Inventario de insumos	ACTIVO	DEUDORA	t
14	1	1.1.04	Crédito tributario IVA	ACTIVO	DEUDORA	t
21	2	2.1.01	Proveedores por pagar	PASIVO	ACREEDORA	t
22	2	2.1.02	IVA por pagar	PASIVO	ACREEDORA	t
23	2	2.1.03	Propinas por pagar	PASIVO	ACREEDORA	t
24	2	2.1.04	Sueldos por pagar	PASIVO	ACREEDORA	t
31	3	3.1.01	Capital social	PATRIMONIO	ACREEDORA	t
41	4	4.1.01	Ventas de alimentos y bebidas	INGRESO	ACREEDORA	t
51	5	5.1.01	Costo de ventas	COSTO	DEUDORA	t
52	5	5.1.02	Mermas y desperdicios	COSTO	DEUDORA	t
61	6	6.1.01	Sueldos y salarios	GASTO	DEUDORA	t
62	6	6.1.02	Servicios básicos	GASTO	DEUDORA	t
63	6	6.1.03	Gas y suministros de cocina	GASTO	DEUDORA	t
\.
COPY public.empleado (empleado_id, cargo_id, cedula, nombres, apellidos, email, telefono, fecha_nacimiento, fecha_ingreso, estado, actualizado_en) FROM stdin;
1	1	QA00000001	Ejemplo	Administrador	\N	\N	\N	2026-11-28	SUSPENDIDO	2026-11-28 19:11:12.595
2	2	QA00000002	Ejemplo	Parrillero	\N	\N	\N	2026-11-28	SUSPENDIDO	2026-11-28 19:11:12.595
3	3	QA00000003	Ejemplo	Cajero	\N	\N	\N	2026-11-28	SUSPENDIDO	2026-11-28 19:11:12.595
4	4	QA00000004	Ejemplo	Motorizado	\N	\N	\N	2026-11-28	SUSPENDIDO	2026-11-28 19:11:12.595
\.
COPY public.estado_pedido (estado_id, codigo, nombre, orden, es_final) FROM stdin;
1	PENDIENTE	Pendiente de pago	1	f
2	CONFIRMADO	Confirmado	2	f
3	EN_PREPARACION	En preparación	3	f
4	LISTO	Listo	4	f
5	EN_CAMINO	En camino	5	f
6	ENTREGADO	Entregado	6	t
7	CANCELADO	Cancelado	7	t
\.
COPY public.etiqueta (etiqueta_id, nombre, color_hex) FROM stdin;
1	Favorita	#E8590C
2	Picante	#C92A2A
3	Mejor precio	#2B8A3E
\.
COPY public.grupo_modificador (grupo_id, nombre, tipo_seleccion, min_selecciones, max_selecciones) FROM stdin;
1	Salsa de alitas	UNICA	1	1
2	Sabor de gaseosa	UNICA	1	1
\.
COPY public.impuesto (impuesto_id, codigo, nombre, porcentaje, codigo_sri, activo) FROM stdin;
1	IVA15	IVA 15%	15.00	4	t
2	IVA0	IVA 0%	0.00	0	t
\.
COPY public.insumo (insumo_id, unidad_id, codigo, nombre, stock_minimo, costo_promedio, dias_vida_util, perecible, activo, actualizado_en) FROM stdin;
1	1	INS-CARNE	Carne de res molida	3000.000	0.0095	4	t	t	2026-11-28 18:57:12.531
2	3	INS-PAN	Pan de hamburguesa artesanal	40.000	0.2800	4	t	t	2026-11-28 18:57:12.531
3	3	INS-QUESO	Queso cheddar (lonja)	50.000	0.1500	30	t	t	2026-11-28 18:57:12.531
4	1	INS-LECH	Lechuga	800.000	0.0040	5	t	t	2026-11-28 18:57:12.531
5	1	INS-TOM	Tomate	800.000	0.0025	6	t	t	2026-11-28 18:57:12.531
6	1	INS-TOC	Tocino ahumado	400.000	0.0160	15	t	t	2026-11-28 18:57:12.531
7	2	INS-SBRASA	Salsa Brasa	800.000	0.0060	20	t	t	2026-11-28 18:57:12.531
8	1	INS-PAPA	Papa pelada	5000.000	0.0016	7	t	t	2026-11-28 18:57:12.531
9	2	INS-SPIC	Salsa picante	800.000	0.0080	20	t	t	2026-11-28 18:57:12.531
10	3	INS-ALITA	Alita de pollo	80.000	0.3000	5	t	t	2026-11-28 18:57:12.531
11	2	INS-SBUF	Salsa búfalo	600.000	0.0070	20	t	t	2026-11-28 18:57:12.531
12	2	INS-SMIEL	Salsa miel mostaza	600.000	0.0070	20	t	t	2026-11-28 18:57:12.531
13	3	INS-COLA	Gaseosa cola 350 ml	24.000	0.4000	180	f	t	2026-11-28 18:57:12.531
14	3	INS-NAR	Gaseosa naranja 350 ml	24.000	0.4000	180	f	t	2026-11-28 18:57:12.531
15	3	INS-LIM	Gaseosa limón 350 ml	24.000	0.4000	180	f	t	2026-11-28 18:57:12.531
16	1	INS-HELV	Helado de vainilla	1000.000	0.0060	60	t	t	2026-11-28 18:57:12.531
17	2	INS-LECHE	Leche entera	1200.000	0.0012	7	t	t	2026-11-28 18:57:12.531
18	2	INS-ACE	Aceite vegetal	2000.000	0.0025	180	f	t	2026-11-28 18:57:12.531
\.
COPY public.mesa (mesa_id, numero, capacidad, area, estado) FROM stdin;
1	1	2	SALON	LIBRE
2	2	4	SALON	LIBRE
3	3	4	SALON	LIBRE
4	4	6	TERRAZA	LIBRE
\.
COPY public.metodo_pago (metodo_id, codigo, nombre, tipo, codigo_sri, activo) FROM stdin;
1	EFECTIVO	Efectivo	EFECTIVO	01	t
2	TARJETA_WEB	Tarjeta (pasarela web)	TARJETA	19	t
3	TARJETA_POS	Tarjeta (datáfono)	TARJETA	19	t
4	TRANSFERENCIA	Transferencia bancaria	TRANSFERENCIA	20	t
\.
COPY public.modulo (modulo_id, codigo, nombre, descripcion, activo, creado_en) FROM stdin;
1	SEGURIDAD	Seguridad	Usuarios, roles, permisos y auditoria	t	2026-11-28 16:04:35.990351
2	TALENTO_HUMANO	Talento Humano	Empleados, contratos, asistencia y nomina	t	2026-11-28 16:04:35.990351
3	COMPRAS	Compras	Proveedores, compras y recepciones	t	2026-11-28 16:04:35.990351
4	VENTAS	Ventas	Productos, pedidos, ventas y promociones	t	2026-11-28 16:04:35.990351
5	INVENTARIO	Inventario	Insumos, bodegas, stock y kardex	t	2026-11-28 16:04:35.990351
6	CONTABILIDAD	Contabilidad y Finanzas	Contabilidad, gastos y finanzas	t	2026-11-28 16:04:35.990351
7	ECOMMERCE	Tienda Virtual	Catalogo, carrito y pedidos del cliente	t	2026-11-28 16:04:35.990351
\.
COPY public.opcion_modificador (opcion_id, grupo_id, nombre, precio_adicional, activa) FROM stdin;
1	1	Búfalo	0.00	t
2	1	Miel mostaza	0.00	t
3	2	Cola	0.00	t
4	2	Naranja	0.00	t
5	2	Limón	0.00	t
\.
COPY public.permiso (permiso_id, modulo_id, codigo, nombre, descripcion, activo, creado_en) FROM stdin;
1	1	seguridad.usuarios.consultar	Consultar Usuarios	Permiso para consultar en usuarios	t	2026-11-28 16:04:35.990351
2	1	seguridad.usuarios.crear	Crear Usuarios	Permiso para crear en usuarios	t	2026-11-28 16:04:35.990351
3	1	seguridad.usuarios.editar	Editar Usuarios	Permiso para editar en usuarios	t	2026-11-28 16:04:35.990351
4	1	seguridad.usuarios.desactivar	Desactivar Usuarios	Permiso para desactivar en usuarios	t	2026-11-28 16:04:35.990351
5	1	seguridad.roles.consultar	Consultar Roles	Permiso para consultar en roles	t	2026-11-28 16:04:35.990351
6	1	seguridad.roles.crear	Crear Roles	Permiso para crear en roles	t	2026-11-28 16:04:35.990351
7	1	seguridad.roles.editar	Editar Roles	Permiso para editar en roles	t	2026-11-28 16:04:35.990351
8	1	seguridad.roles.asignar	Asignar Roles	Permiso para asignar en roles	t	2026-11-28 16:04:35.990351
9	1	seguridad.permisos.consultar	Consultar Permisos	Permiso para consultar en permisos	t	2026-11-28 16:04:35.990351
10	1	seguridad.permisos.asignar	Asignar Permisos	Permiso para asignar en permisos	t	2026-11-28 16:04:35.990351
11	1	seguridad.permisos.revocar	Revocar Permisos	Permiso para revocar en permisos	t	2026-11-28 16:04:35.990351
12	1	seguridad.auditoria.consultar	Consultar Auditoria	Permiso para consultar en auditoria	t	2026-11-28 16:04:35.990351
13	1	seguridad.auditoria.exportar	Exportar Auditoria	Permiso para exportar en auditoria	t	2026-11-28 16:04:35.990351
14	1	seguridad.sesiones.consultar	Consultar Sesiones	Permiso para consultar en sesiones	t	2026-11-28 16:04:35.990351
15	1	seguridad.sesiones.revocar	Revocar Sesiones	Permiso para revocar en sesiones	t	2026-11-28 16:04:35.990351
16	1	seguridad.logs.consultar	Consultar Logs	Permiso para consultar en logs	t	2026-11-28 16:04:35.990351
17	2	talento_humano.empleados.consultar	Consultar Empleados	Permiso para consultar en empleados	t	2026-11-28 16:04:35.990351
18	2	talento_humano.empleados.crear	Crear Empleados	Permiso para crear en empleados	t	2026-11-28 16:04:35.990351
19	2	talento_humano.empleados.editar	Editar Empleados	Permiso para editar en empleados	t	2026-11-28 16:04:35.990351
20	2	talento_humano.empleados.desactivar	Desactivar Empleados	Permiso para desactivar en empleados	t	2026-11-28 16:04:35.990351
21	2	talento_humano.cargos.consultar	Consultar Cargos	Permiso para consultar en cargos	t	2026-11-28 16:04:35.990351
22	2	talento_humano.cargos.crear	Crear Cargos	Permiso para crear en cargos	t	2026-11-28 16:04:35.990351
23	2	talento_humano.cargos.editar	Editar Cargos	Permiso para editar en cargos	t	2026-11-28 16:04:35.990351
24	2	talento_humano.contratos.consultar	Consultar Contratos	Permiso para consultar en contratos	t	2026-11-28 16:04:35.990351
25	2	talento_humano.contratos.crear	Crear Contratos	Permiso para crear en contratos	t	2026-11-28 16:04:35.990351
26	2	talento_humano.contratos.editar	Editar Contratos	Permiso para editar en contratos	t	2026-11-28 16:04:35.990351
27	2	talento_humano.contratos.aprobar	Aprobar Contratos	Permiso para aprobar en contratos	t	2026-11-28 16:04:35.990351
28	2	talento_humano.asistencia.consultar	Consultar Asistencia	Permiso para consultar en asistencia	t	2026-11-28 16:04:35.990351
29	2	talento_humano.asistencia.registrar	Registrar Asistencia	Permiso para registrar en asistencia	t	2026-11-28 16:04:35.990351
30	2	talento_humano.asistencia.editar	Editar Asistencia	Permiso para editar en asistencia	t	2026-11-28 16:04:35.990351
31	2	talento_humano.horarios.consultar	Consultar Horarios	Permiso para consultar en horarios	t	2026-11-28 16:04:35.990351
32	2	talento_humano.horarios.crear	Crear Horarios	Permiso para crear en horarios	t	2026-11-28 16:04:35.990351
33	2	talento_humano.horarios.editar	Editar Horarios	Permiso para editar en horarios	t	2026-11-28 16:04:35.990351
34	2	talento_humano.vacaciones.consultar	Consultar Vacaciones	Permiso para consultar en vacaciones	t	2026-11-28 16:04:35.990351
35	2	talento_humano.vacaciones.solicitar	Solicitar Vacaciones	Permiso para solicitar en vacaciones	t	2026-11-28 16:04:35.990351
36	2	talento_humano.vacaciones.aprobar	Aprobar Vacaciones	Permiso para aprobar en vacaciones	t	2026-11-28 16:04:35.990351
37	2	talento_humano.nomina.consultar	Consultar Nomina	Permiso para consultar en nomina	t	2026-11-28 16:04:35.990351
38	2	talento_humano.nomina.crear	Crear Nomina	Permiso para crear en nomina	t	2026-11-28 16:04:35.990351
39	2	talento_humano.nomina.editar	Editar Nomina	Permiso para editar en nomina	t	2026-11-28 16:04:35.990351
40	2	talento_humano.nomina.aprobar	Aprobar Nomina	Permiso para aprobar en nomina	t	2026-11-28 16:04:35.990351
41	2	talento_humano.reportes.consultar	Consultar Reportes	Permiso para consultar en reportes	t	2026-11-28 16:04:35.990351
42	2	talento_humano.reportes.exportar	Exportar Reportes	Permiso para exportar en reportes	t	2026-11-28 16:04:35.990351
43	3	compras.proveedores.consultar	Consultar Proveedores	Permiso para consultar en proveedores	t	2026-11-28 16:04:35.990351
44	3	compras.proveedores.crear	Crear Proveedores	Permiso para crear en proveedores	t	2026-11-28 16:04:35.990351
45	3	compras.proveedores.editar	Editar Proveedores	Permiso para editar en proveedores	t	2026-11-28 16:04:35.990351
46	3	compras.proveedores.desactivar	Desactivar Proveedores	Permiso para desactivar en proveedores	t	2026-11-28 16:04:35.990351
47	3	compras.ordenes.consultar	Consultar Ordenes	Permiso para consultar en ordenes	t	2026-11-28 16:04:35.990351
48	3	compras.ordenes.crear	Crear Ordenes	Permiso para crear en ordenes	t	2026-11-28 16:04:35.990351
49	3	compras.ordenes.editar	Editar Ordenes	Permiso para editar en ordenes	t	2026-11-28 16:04:35.990351
50	3	compras.ordenes.aprobar	Aprobar Ordenes	Permiso para aprobar en ordenes	t	2026-11-28 16:04:35.990351
51	3	compras.ordenes.cancelar	Cancelar Ordenes	Permiso para cancelar en ordenes	t	2026-11-28 16:04:35.990351
52	3	compras.recepciones.consultar	Consultar Recepciones	Permiso para consultar en recepciones	t	2026-11-28 16:04:35.990351
53	3	compras.recepciones.registrar	Registrar Recepciones	Permiso para registrar en recepciones	t	2026-11-28 16:04:35.990351
54	3	compras.recepciones.aprobar	Aprobar Recepciones	Permiso para aprobar en recepciones	t	2026-11-28 16:04:35.990351
55	3	compras.devoluciones.consultar	Consultar Devoluciones	Permiso para consultar en devoluciones	t	2026-11-28 16:04:35.990351
56	3	compras.devoluciones.crear	Crear Devoluciones	Permiso para crear en devoluciones	t	2026-11-28 16:04:35.990351
57	3	compras.devoluciones.aprobar	Aprobar Devoluciones	Permiso para aprobar en devoluciones	t	2026-11-28 16:04:35.990351
58	3	compras.costos.consultar	Consultar Costos	Permiso para consultar en costos	t	2026-11-28 16:04:35.990351
59	3	compras.reportes.consultar	Consultar Reportes	Permiso para consultar en reportes	t	2026-11-28 16:04:35.990351
60	3	compras.reportes.exportar	Exportar Reportes	Permiso para exportar en reportes	t	2026-11-28 16:04:35.990351
61	4	ventas.productos.consultar	Consultar Productos	Permiso para consultar en productos	t	2026-11-28 16:04:35.990351
62	4	ventas.productos.crear	Crear Productos	Permiso para crear en productos	t	2026-11-28 16:04:35.990351
63	4	ventas.productos.editar	Editar Productos	Permiso para editar en productos	t	2026-11-28 16:04:35.990351
64	4	ventas.productos.eliminar	Eliminar Productos	Permiso para eliminar en productos	t	2026-11-28 16:04:35.990351
65	4	ventas.categorias.consultar	Consultar Categorias	Permiso para consultar en categorias	t	2026-11-28 16:04:35.990351
66	4	ventas.categorias.crear	Crear Categorias	Permiso para crear en categorias	t	2026-11-28 16:04:35.990351
67	4	ventas.categorias.editar	Editar Categorias	Permiso para editar en categorias	t	2026-11-28 16:04:35.990351
68	4	ventas.categorias.eliminar	Eliminar Categorias	Permiso para eliminar en categorias	t	2026-11-28 16:04:35.990351
69	4	ventas.precios.consultar	Consultar Precios	Permiso para consultar en precios	t	2026-11-28 16:04:35.990351
70	4	ventas.precios.editar	Editar Precios	Permiso para editar en precios	t	2026-11-28 16:04:35.990351
71	4	ventas.promociones.consultar	Consultar Promociones	Permiso para consultar en promociones	t	2026-11-28 16:04:35.990351
72	4	ventas.promociones.crear	Crear Promociones	Permiso para crear en promociones	t	2026-11-28 16:04:35.990351
73	4	ventas.promociones.editar	Editar Promociones	Permiso para editar en promociones	t	2026-11-28 16:04:35.990351
74	4	ventas.promociones.desactivar	Desactivar Promociones	Permiso para desactivar en promociones	t	2026-11-28 16:04:35.990351
75	4	ventas.pedidos.consultar	Consultar Pedidos	Permiso para consultar en pedidos	t	2026-11-28 16:04:35.990351
76	4	ventas.pedidos.crear	Crear Pedidos	Permiso para crear en pedidos	t	2026-11-28 16:04:35.990351
77	4	ventas.pedidos.editar	Editar Pedidos	Permiso para editar en pedidos	t	2026-11-28 16:04:35.990351
78	4	ventas.pedidos.cancelar	Cancelar Pedidos	Permiso para cancelar en pedidos	t	2026-11-28 16:04:35.990351
79	4	ventas.pagos.consultar	Consultar Pagos	Permiso para consultar en pagos	t	2026-11-28 16:04:35.990351
80	4	ventas.pagos.registrar	Registrar Pagos	Permiso para registrar en pagos	t	2026-11-28 16:04:35.990351
81	4	ventas.comprobantes.consultar	Consultar Comprobantes	Permiso para consultar en comprobantes	t	2026-11-28 16:04:35.990351
82	4	ventas.comprobantes.emitir	Emitir Comprobantes	Permiso para emitir en comprobantes	t	2026-11-28 16:04:35.990351
83	4	ventas.comprobantes.anular	Anular Comprobantes	Permiso para anular en comprobantes	t	2026-11-28 16:04:35.990351
84	4	ventas.devoluciones.consultar	Consultar Devoluciones	Permiso para consultar en devoluciones	t	2026-11-28 16:04:35.990351
85	4	ventas.devoluciones.crear	Crear Devoluciones	Permiso para crear en devoluciones	t	2026-11-28 16:04:35.990351
86	4	ventas.devoluciones.aprobar	Aprobar Devoluciones	Permiso para aprobar en devoluciones	t	2026-11-28 16:04:35.990351
87	4	ventas.reportes.consultar	Consultar Reportes	Permiso para consultar en reportes	t	2026-11-28 16:04:35.990351
88	4	ventas.reportes.exportar	Exportar Reportes	Permiso para exportar en reportes	t	2026-11-28 16:04:35.990351
89	5	inventario.bodegas.consultar	Consultar Bodegas	Permiso para consultar en bodegas	t	2026-11-28 16:04:35.990351
90	5	inventario.bodegas.crear	Crear Bodegas	Permiso para crear en bodegas	t	2026-11-28 16:04:35.990351
91	5	inventario.bodegas.editar	Editar Bodegas	Permiso para editar en bodegas	t	2026-11-28 16:04:35.990351
92	5	inventario.bodegas.desactivar	Desactivar Bodegas	Permiso para desactivar en bodegas	t	2026-11-28 16:04:35.990351
93	5	inventario.insumos.consultar	Consultar Insumos	Permiso para consultar en insumos	t	2026-11-28 16:04:35.990351
94	5	inventario.insumos.crear	Crear Insumos	Permiso para crear en insumos	t	2026-11-28 16:04:35.990351
95	5	inventario.insumos.editar	Editar Insumos	Permiso para editar en insumos	t	2026-11-28 16:04:35.990351
96	5	inventario.insumos.desactivar	Desactivar Insumos	Permiso para desactivar en insumos	t	2026-11-28 16:04:35.990351
97	5	inventario.stock.consultar	Consultar Stock	Permiso para consultar en stock	t	2026-11-28 16:04:35.990351
98	5	inventario.movimientos.consultar	Consultar Movimientos	Permiso para consultar en movimientos	t	2026-11-28 16:04:35.990351
99	5	inventario.movimientos.registrar	Registrar Movimientos	Permiso para registrar en movimientos	t	2026-11-28 16:04:35.990351
100	5	inventario.movimientos.aprobar	Aprobar Movimientos	Permiso para aprobar en movimientos	t	2026-11-28 16:04:35.990351
101	5	inventario.lotes.consultar	Consultar Lotes	Permiso para consultar en lotes	t	2026-11-28 16:04:35.990351
102	5	inventario.lotes.registrar	Registrar Lotes	Permiso para registrar en lotes	t	2026-11-28 16:04:35.990351
103	5	inventario.lotes.editar	Editar Lotes	Permiso para editar en lotes	t	2026-11-28 16:04:35.990351
104	5	inventario.ajustes.consultar	Consultar Ajustes	Permiso para consultar en ajustes	t	2026-11-28 16:04:35.990351
105	5	inventario.ajustes.crear	Crear Ajustes	Permiso para crear en ajustes	t	2026-11-28 16:04:35.990351
106	5	inventario.ajustes.aprobar	Aprobar Ajustes	Permiso para aprobar en ajustes	t	2026-11-28 16:04:35.990351
107	5	inventario.mermas.consultar	Consultar Mermas	Permiso para consultar en mermas	t	2026-11-28 16:04:35.990351
108	5	inventario.mermas.registrar	Registrar Mermas	Permiso para registrar en mermas	t	2026-11-28 16:04:35.990351
109	5	inventario.mermas.aprobar	Aprobar Mermas	Permiso para aprobar en mermas	t	2026-11-28 16:04:35.990351
110	5	inventario.recetas.consultar	Consultar Recetas	Permiso para consultar en recetas	t	2026-11-28 16:04:35.990351
111	5	inventario.recetas.crear	Crear Recetas	Permiso para crear en recetas	t	2026-11-28 16:04:35.990351
112	5	inventario.recetas.editar	Editar Recetas	Permiso para editar en recetas	t	2026-11-28 16:04:35.990351
113	5	inventario.kardex.consultar	Consultar Kardex	Permiso para consultar en kardex	t	2026-11-28 16:04:35.990351
114	5	inventario.kardex.exportar	Exportar Kardex	Permiso para exportar en kardex	t	2026-11-28 16:04:35.990351
115	5	inventario.reportes.consultar	Consultar Reportes	Permiso para consultar en reportes	t	2026-11-28 16:04:35.990351
116	5	inventario.reportes.exportar	Exportar Reportes	Permiso para exportar en reportes	t	2026-11-28 16:04:35.990351
117	6	contabilidad.cuentas.consultar	Consultar Cuentas	Permiso para consultar en cuentas	t	2026-11-28 16:04:35.990351
118	6	contabilidad.cuentas.crear	Crear Cuentas	Permiso para crear en cuentas	t	2026-11-28 16:04:35.990351
119	6	contabilidad.cuentas.editar	Editar Cuentas	Permiso para editar en cuentas	t	2026-11-28 16:04:35.990351
120	6	contabilidad.asientos.consultar	Consultar Asientos	Permiso para consultar en asientos	t	2026-11-28 16:04:35.990351
121	6	contabilidad.asientos.crear	Crear Asientos	Permiso para crear en asientos	t	2026-11-28 16:04:35.990351
122	6	contabilidad.asientos.editar	Editar Asientos	Permiso para editar en asientos	t	2026-11-28 16:04:35.990351
123	6	contabilidad.asientos.aprobar	Aprobar Asientos	Permiso para aprobar en asientos	t	2026-11-28 16:04:35.990351
124	6	contabilidad.asientos.anular	Anular Asientos	Permiso para anular en asientos	t	2026-11-28 16:04:35.990351
125	6	contabilidad.gastos.consultar	Consultar Gastos	Permiso para consultar en gastos	t	2026-11-28 16:04:35.990351
126	6	contabilidad.gastos.registrar	Registrar Gastos	Permiso para registrar en gastos	t	2026-11-28 16:04:35.990351
127	6	contabilidad.gastos.aprobar	Aprobar Gastos	Permiso para aprobar en gastos	t	2026-11-28 16:04:35.990351
128	6	contabilidad.pagos.consultar	Consultar Pagos	Permiso para consultar en pagos	t	2026-11-28 16:04:35.990351
129	6	contabilidad.pagos.registrar	Registrar Pagos	Permiso para registrar en pagos	t	2026-11-28 16:04:35.990351
130	6	contabilidad.pagos.aprobar	Aprobar Pagos	Permiso para aprobar en pagos	t	2026-11-28 16:04:35.990351
131	6	contabilidad.bancos.consultar	Consultar Bancos	Permiso para consultar en bancos	t	2026-11-28 16:04:35.990351
132	6	contabilidad.bancos.registrar	Registrar Bancos	Permiso para registrar en bancos	t	2026-11-28 16:04:35.990351
133	6	contabilidad.bancos.conciliar	Conciliar Bancos	Permiso para conciliar en bancos	t	2026-11-28 16:04:35.990351
134	6	contabilidad.caja.consultar	Consultar Caja	Permiso para consultar en caja	t	2026-11-28 16:04:35.990351
135	6	contabilidad.caja.abrir	Abrir Caja	Permiso para abrir en caja	t	2026-11-28 16:04:35.990351
136	6	contabilidad.caja.cerrar	Cerrar Caja	Permiso para cerrar en caja	t	2026-11-28 16:04:35.990351
137	6	contabilidad.periodos.consultar	Consultar Periodos	Permiso para consultar en periodos	t	2026-11-28 16:04:35.990351
138	6	contabilidad.periodos.abrir	Abrir Periodos	Permiso para abrir en periodos	t	2026-11-28 16:04:35.990351
139	6	contabilidad.periodos.cerrar	Cerrar Periodos	Permiso para cerrar en periodos	t	2026-11-28 16:04:35.990351
140	6	contabilidad.reportes.consultar	Consultar Reportes	Permiso para consultar en reportes	t	2026-11-28 16:04:35.990351
141	6	contabilidad.reportes.exportar	Exportar Reportes	Permiso para exportar en reportes	t	2026-11-28 16:04:35.990351
142	7	ecommerce.catalogo.consultar	Consultar Catalogo	Permiso para consultar en catalogo	t	2026-11-28 16:04:35.990351
143	7	ecommerce.carrito.consultar_propio	Consultar_Propio Carrito	Permiso para consultar_propio en carrito	t	2026-11-28 16:04:35.990351
144	7	ecommerce.carrito.gestionar_propio	Gestionar_Propio Carrito	Permiso para gestionar_propio en carrito	t	2026-11-28 16:04:35.990351
145	7	ecommerce.pedidos.crear	Crear Pedidos	Permiso para crear en pedidos	t	2026-11-28 16:04:35.990351
146	7	ecommerce.pedidos.consultar_propios	Consultar_Propios Pedidos	Permiso para consultar_propios en pedidos	t	2026-11-28 16:04:35.990351
147	7	ecommerce.perfil.consultar_propio	Consultar_Propio Perfil	Permiso para consultar_propio en perfil	t	2026-11-28 16:04:35.990351
148	7	ecommerce.perfil.editar_propio	Editar_Propio Perfil	Permiso para editar_propio en perfil	t	2026-11-28 16:04:35.990351
149	7	ecommerce.direcciones.consultar_propias	Consultar_Propias Direcciones	Permiso para consultar_propias en direcciones	t	2026-11-28 16:04:35.990351
150	7	ecommerce.direcciones.gestionar_propias	Gestionar_Propias Direcciones	Permiso para gestionar_propias en direcciones	t	2026-11-28 16:04:35.990351
\.
COPY public.producto (producto_id, categoria_id, impuesto_id, sku, nombre, slug, descripcion, tipo, precio, stock, tiempo_preparacion_min, imagen_url, disponible_web, disponible_local, activo, creado_en, actualizado_en) FROM stdin;
1	1	1	HAM-001	La Urbana	la-urbana	Hamburguesa artesanal de res con queso, lechuga, tomate y salsa Brasa.	SIMPLE	7.50	0	15	https://images.unsplash.com/photo-1568901346375-23c9450c58cd?w=800&q=80	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
2	1	1	HAM-002	Doble Fuego	doble-fuego	Doble carne, doble queso, tocino y salsa picante.	SIMPLE	9.90	0	15	https://images.unsplash.com/photo-1550547660-d9450f859349?w=800&q=80	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
3	2	1	ACO-001	Papas Bravas	papas-bravas	Papas fritas con salsa picante.	SIMPLE	3.25	0	15	https://images.unsplash.com/photo-1573080496219-bb080dd4f877?w=800&q=80	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
4	3	1	ALI-001	Alitas 8 piezas	alitas-8-piezas	Ocho alitas con la salsa que elijas.	SIMPLE	6.80	0	15	https://images.pexels.com/photos/5805611/pexels-photo-5805611.jpeg?w=800	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
5	4	1	BEB-001	Gaseosa fría	gaseosa-fria	Gaseosa bien fría, elige tu sabor.	SIMPLE	1.50	0	2	https://images.unsplash.com/photo-1622483767028-3f66f32aef97?w=800&q=80	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
6	5	1	POS-002	Milkshake de vainilla	milkshake-vainilla	Malteada cremosa de vainilla.	SIMPLE	3.50	0	5	https://images.unsplash.com/photo-1572490122747-3968b75cc699?w=800&q=80	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
7	6	1	CMB-001	Combo Clásico	combo-clasico	La Urbana + Papas Bravas + Gaseosa.	COMBO	10.90	0	15	https://images.pexels.com/photos/27469754/pexels-photo-27469754.jpeg?w=800	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
8	6	1	CMB-002	Plan de panas	plan-de-panas	Paquete grupal: 2 La Urbana + 2 Papas Bravas + Alitas 8 piezas.	COMBO	24.90	0	25	https://images.pexels.com/photos/27897606/pexels-photo-27897606.jpeg?w=800	t	t	t	2026-11-28 18:57:12.531	2026-11-28 18:57:12.531
\.
COPY public.producto_etiqueta (producto_id, etiqueta_id) FROM stdin;
1	1
2	2
3	2
7	3
8	3
\.
COPY public.producto_grupo_modificador (producto_id, grupo_id, orden) FROM stdin;
4	1	1
8	1	1
5	2	1
7	2	1
\.
COPY public.promocion (promocion_id, nombre, codigo, tipo, valor, producto_id, categoria_id, monto_minimo, fecha_inicio, fecha_fin, hora_inicio, hora_fin, usos_maximos, usos_actuales, activa, actualizado_en) FROM stdin;
1	Martes de brasa	\N	PRECIO_ESPECIAL	6.90	1	\N	0.00	2026-01-01	\N	\N	\N	\N	0	t	2026-11-28 18:57:12.531
2	Bienvenida panas	PANAS10	PORCENTAJE	10.00	\N	\N	15.00	2026-11-01	2026-12-31	\N	\N	500	0	t	2026-11-28 18:57:12.531
\.
COPY public.promocion_dia (promocion_id, dia_semana) FROM stdin;
1	2
\.
COPY public.proveedor (proveedor_id, ruc, razon_social, contacto, email, telefono, direccion, dias_credito, activo) FROM stdin;
1	QA00000000001	Proveedor de ejemplo A	\N	\N	\N	\N	15	f
2	QA00000000002	Proveedor de ejemplo B	\N	\N	\N	\N	30	f
\.
COPY public.receta (receta_id, producto_id, opcion_id, rendimiento, activa) FROM stdin;
1	1	\N	1.00	t
2	2	\N	1.00	t
3	3	\N	1.00	t
4	4	\N	1.00	t
5	6	\N	1.00	t
6	\N	1	1.00	t
7	\N	2	1.00	t
8	\N	3	1.00	t
9	\N	4	1.00	t
10	\N	5	1.00	t
\.
COPY public.receta_detalle (receta_id, insumo_id, cantidad, merma_pct) FROM stdin;
1	1	150.0000	0.00
1	2	1.0000	0.00
1	3	1.0000	0.00
1	4	20.0000	0.00
1	5	30.0000	0.00
1	7	20.0000	0.00
2	1	300.0000	0.00
2	2	1.0000	0.00
2	3	2.0000	0.00
2	6	30.0000	0.00
2	9	25.0000	0.00
2	5	20.0000	0.00
3	8	250.0000	5.00
3	18	30.0000	0.00
3	9	30.0000	0.00
4	10	8.0000	0.00
4	18	40.0000	0.00
5	16	200.0000	0.00
5	17	150.0000	0.00
6	11	40.0000	0.00
7	12	40.0000	0.00
8	13	1.0000	0.00
9	14	1.0000	0.00
10	15	1.0000	0.00
\.
COPY public.rol (rol_id, nombre, descripcion) FROM stdin;
1	SUPER_ADMIN	\N
2	ADMIN_TALENTO_HUMANO	\N
3	EMPLEADO_TALENTO_HUMANO	\N
4	ADMIN_COMPRAS	\N
5	EMPLEADO_COMPRAS	\N
6	ADMIN_VENTAS	\N
7	EMPLEADO_VENTAS	\N
8	ADMIN_INVENTARIO	\N
9	EMPLEADO_INVENTARIO	\N
10	ADMIN_CONTABILIDAD	\N
11	EMPLEADO_CONTABILIDAD	\N
12	CLIENTE	\N
\.
COPY public.rol_permiso (rol_id, permiso_id, asignado_en) FROM stdin;
1	1	2026-11-28 16:19:32.350399
1	2	2026-11-28 16:19:32.350399
1	3	2026-11-28 16:19:32.350399
1	4	2026-11-28 16:19:32.350399
1	5	2026-11-28 16:19:32.350399
1	6	2026-11-28 16:19:32.350399
1	7	2026-11-28 16:19:32.350399
1	8	2026-11-28 16:19:32.350399
1	9	2026-11-28 16:19:32.350399
1	10	2026-11-28 16:19:32.350399
1	11	2026-11-28 16:19:32.350399
1	12	2026-11-28 16:19:32.350399
1	13	2026-11-28 16:19:32.350399
1	14	2026-11-28 16:19:32.350399
1	15	2026-11-28 16:19:32.350399
1	16	2026-11-28 16:19:32.350399
1	17	2026-11-28 16:19:32.350399
1	18	2026-11-28 16:19:32.350399
1	19	2026-11-28 16:19:32.350399
1	20	2026-11-28 16:19:32.350399
1	21	2026-11-28 16:19:32.350399
1	22	2026-11-28 16:19:32.350399
1	23	2026-11-28 16:19:32.350399
1	24	2026-11-28 16:19:32.350399
1	25	2026-11-28 16:19:32.350399
1	26	2026-11-28 16:19:32.350399
1	27	2026-11-28 16:19:32.350399
1	28	2026-11-28 16:19:32.350399
1	29	2026-11-28 16:19:32.350399
1	30	2026-11-28 16:19:32.350399
1	31	2026-11-28 16:19:32.350399
1	32	2026-11-28 16:19:32.350399
1	33	2026-11-28 16:19:32.350399
1	34	2026-11-28 16:19:32.350399
1	35	2026-11-28 16:19:32.350399
1	36	2026-11-28 16:19:32.350399
1	37	2026-11-28 16:19:32.350399
1	38	2026-11-28 16:19:32.350399
1	39	2026-11-28 16:19:32.350399
1	40	2026-11-28 16:19:32.350399
1	41	2026-11-28 16:19:32.350399
1	42	2026-11-28 16:19:32.350399
1	43	2026-11-28 16:19:32.350399
1	44	2026-11-28 16:19:32.350399
1	45	2026-11-28 16:19:32.350399
1	46	2026-11-28 16:19:32.350399
1	47	2026-11-28 16:19:32.350399
1	48	2026-11-28 16:19:32.350399
1	49	2026-11-28 16:19:32.350399
1	50	2026-11-28 16:19:32.350399
1	51	2026-11-28 16:19:32.350399
1	52	2026-11-28 16:19:32.350399
1	53	2026-11-28 16:19:32.350399
1	54	2026-11-28 16:19:32.350399
1	55	2026-11-28 16:19:32.350399
1	56	2026-11-28 16:19:32.350399
1	57	2026-11-28 16:19:32.350399
1	58	2026-11-28 16:19:32.350399
1	59	2026-11-28 16:19:32.350399
1	60	2026-11-28 16:19:32.350399
1	61	2026-11-28 16:19:32.350399
1	62	2026-11-28 16:19:32.350399
1	63	2026-11-28 16:19:32.350399
1	64	2026-11-28 16:19:32.350399
1	65	2026-11-28 16:19:32.350399
1	66	2026-11-28 16:19:32.350399
1	67	2026-11-28 16:19:32.350399
1	68	2026-11-28 16:19:32.350399
1	69	2026-11-28 16:19:32.350399
1	70	2026-11-28 16:19:32.350399
1	71	2026-11-28 16:19:32.350399
1	72	2026-11-28 16:19:32.350399
1	73	2026-11-28 16:19:32.350399
1	74	2026-11-28 16:19:32.350399
1	75	2026-11-28 16:19:32.350399
1	76	2026-11-28 16:19:32.350399
1	77	2026-11-28 16:19:32.350399
1	78	2026-11-28 16:19:32.350399
1	79	2026-11-28 16:19:32.350399
1	80	2026-11-28 16:19:32.350399
1	81	2026-11-28 16:19:32.350399
1	82	2026-11-28 16:19:32.350399
1	83	2026-11-28 16:19:32.350399
1	84	2026-11-28 16:19:32.350399
1	85	2026-11-28 16:19:32.350399
1	86	2026-11-28 16:19:32.350399
1	87	2026-11-28 16:19:32.350399
1	88	2026-11-28 16:19:32.350399
1	89	2026-11-28 16:19:32.350399
1	90	2026-11-28 16:19:32.350399
1	91	2026-11-28 16:19:32.350399
1	92	2026-11-28 16:19:32.350399
1	93	2026-11-28 16:19:32.350399
1	94	2026-11-28 16:19:32.350399
1	95	2026-11-28 16:19:32.350399
1	96	2026-11-28 16:19:32.350399
1	97	2026-11-28 16:19:32.350399
1	98	2026-11-28 16:19:32.350399
1	99	2026-11-28 16:19:32.350399
1	100	2026-11-28 16:19:32.350399
1	101	2026-11-28 16:19:32.350399
1	102	2026-11-28 16:19:32.350399
1	103	2026-11-28 16:19:32.350399
1	104	2026-11-28 16:19:32.350399
1	105	2026-11-28 16:19:32.350399
1	106	2026-11-28 16:19:32.350399
1	107	2026-11-28 16:19:32.350399
1	108	2026-11-28 16:19:32.350399
1	109	2026-11-28 16:19:32.350399
1	110	2026-11-28 16:19:32.350399
1	111	2026-11-28 16:19:32.350399
1	112	2026-11-28 16:19:32.350399
1	113	2026-11-28 16:19:32.350399
1	114	2026-11-28 16:19:32.350399
1	115	2026-11-28 16:19:32.350399
1	116	2026-11-28 16:19:32.350399
1	117	2026-11-28 16:19:32.350399
1	118	2026-11-28 16:19:32.350399
1	119	2026-11-28 16:19:32.350399
1	120	2026-11-28 16:19:32.350399
1	121	2026-11-28 16:19:32.350399
1	122	2026-11-28 16:19:32.350399
1	123	2026-11-28 16:19:32.350399
1	124	2026-11-28 16:19:32.350399
1	125	2026-11-28 16:19:32.350399
1	126	2026-11-28 16:19:32.350399
1	127	2026-11-28 16:19:32.350399
1	128	2026-11-28 16:19:32.350399
1	129	2026-11-28 16:19:32.350399
1	130	2026-11-28 16:19:32.350399
1	131	2026-11-28 16:19:32.350399
1	132	2026-11-28 16:19:32.350399
1	133	2026-11-28 16:19:32.350399
1	134	2026-11-28 16:19:32.350399
1	135	2026-11-28 16:19:32.350399
1	136	2026-11-28 16:19:32.350399
1	137	2026-11-28 16:19:32.350399
1	138	2026-11-28 16:19:32.350399
1	139	2026-11-28 16:19:32.350399
1	140	2026-11-28 16:19:32.350399
1	141	2026-11-28 16:19:32.350399
1	142	2026-11-28 16:19:32.350399
1	143	2026-11-28 16:19:32.350399
1	144	2026-11-28 16:19:32.350399
1	145	2026-11-28 16:19:32.350399
1	146	2026-11-28 16:19:32.350399
1	147	2026-11-28 16:19:32.350399
1	148	2026-11-28 16:19:32.350399
1	149	2026-11-28 16:19:32.350399
1	150	2026-11-28 16:19:32.350399
2	42	2026-11-28 16:19:45.110543
2	41	2026-11-28 16:19:45.110543
2	40	2026-11-28 16:19:45.110543
2	39	2026-11-28 16:19:45.110543
2	38	2026-11-28 16:19:45.110543
2	37	2026-11-28 16:19:45.110543
2	36	2026-11-28 16:19:45.110543
2	35	2026-11-28 16:19:45.110543
2	34	2026-11-28 16:19:45.110543
2	33	2026-11-28 16:19:45.110543
2	32	2026-11-28 16:19:45.110543
2	31	2026-11-28 16:19:45.110543
2	30	2026-11-28 16:19:45.110543
2	29	2026-11-28 16:19:45.110543
2	28	2026-11-28 16:19:45.110543
2	27	2026-11-28 16:19:45.110543
2	26	2026-11-28 16:19:45.110543
2	25	2026-11-28 16:19:45.110543
2	24	2026-11-28 16:19:45.110543
2	23	2026-11-28 16:19:45.110543
2	22	2026-11-28 16:19:45.110543
2	21	2026-11-28 16:19:45.110543
2	20	2026-11-28 16:19:45.110543
2	19	2026-11-28 16:19:45.110543
2	18	2026-11-28 16:19:45.110543
2	17	2026-11-28 16:19:45.110543
4	60	2026-11-28 16:19:45.110543
4	59	2026-11-28 16:19:45.110543
4	58	2026-11-28 16:19:45.110543
4	57	2026-11-28 16:19:45.110543
4	56	2026-11-28 16:19:45.110543
4	55	2026-11-28 16:19:45.110543
4	54	2026-11-28 16:19:45.110543
4	53	2026-11-28 16:19:45.110543
4	52	2026-11-28 16:19:45.110543
4	51	2026-11-28 16:19:45.110543
4	50	2026-11-28 16:19:45.110543
4	49	2026-11-28 16:19:45.110543
4	48	2026-11-28 16:19:45.110543
4	47	2026-11-28 16:19:45.110543
4	46	2026-11-28 16:19:45.110543
4	45	2026-11-28 16:19:45.110543
4	44	2026-11-28 16:19:45.110543
4	43	2026-11-28 16:19:45.110543
6	88	2026-11-28 16:19:45.110543
6	87	2026-11-28 16:19:45.110543
6	86	2026-11-28 16:19:45.110543
6	85	2026-11-28 16:19:45.110543
6	84	2026-11-28 16:19:45.110543
6	83	2026-11-28 16:19:45.110543
6	82	2026-11-28 16:19:45.110543
6	81	2026-11-28 16:19:45.110543
6	80	2026-11-28 16:19:45.110543
6	79	2026-11-28 16:19:45.110543
6	78	2026-11-28 16:19:45.110543
6	77	2026-11-28 16:19:45.110543
6	76	2026-11-28 16:19:45.110543
6	75	2026-11-28 16:19:45.110543
6	74	2026-11-28 16:19:45.110543
6	73	2026-11-28 16:19:45.110543
6	72	2026-11-28 16:19:45.110543
6	71	2026-11-28 16:19:45.110543
6	70	2026-11-28 16:19:45.110543
6	69	2026-11-28 16:19:45.110543
6	68	2026-11-28 16:19:45.110543
6	67	2026-11-28 16:19:45.110543
6	66	2026-11-28 16:19:45.110543
6	65	2026-11-28 16:19:45.110543
6	64	2026-11-28 16:19:45.110543
6	63	2026-11-28 16:19:45.110543
6	62	2026-11-28 16:19:45.110543
6	61	2026-11-28 16:19:45.110543
8	116	2026-11-28 16:19:45.110543
8	115	2026-11-28 16:19:45.110543
8	114	2026-11-28 16:19:45.110543
8	113	2026-11-28 16:19:45.110543
8	112	2026-11-28 16:19:45.110543
8	111	2026-11-28 16:19:45.110543
8	110	2026-11-28 16:19:45.110543
8	109	2026-11-28 16:19:45.110543
8	108	2026-11-28 16:19:45.110543
8	107	2026-11-28 16:19:45.110543
8	106	2026-11-28 16:19:45.110543
8	105	2026-11-28 16:19:45.110543
8	104	2026-11-28 16:19:45.110543
8	103	2026-11-28 16:19:45.110543
8	102	2026-11-28 16:19:45.110543
8	101	2026-11-28 16:19:45.110543
8	100	2026-11-28 16:19:45.110543
8	99	2026-11-28 16:19:45.110543
8	98	2026-11-28 16:19:45.110543
8	97	2026-11-28 16:19:45.110543
8	96	2026-11-28 16:19:45.110543
8	95	2026-11-28 16:19:45.110543
8	94	2026-11-28 16:19:45.110543
8	93	2026-11-28 16:19:45.110543
8	92	2026-11-28 16:19:45.110543
8	91	2026-11-28 16:19:45.110543
8	90	2026-11-28 16:19:45.110543
8	89	2026-11-28 16:19:45.110543
10	141	2026-11-28 16:19:45.110543
10	140	2026-11-28 16:19:45.110543
10	139	2026-11-28 16:19:45.110543
10	138	2026-11-28 16:19:45.110543
10	137	2026-11-28 16:19:45.110543
10	136	2026-11-28 16:19:45.110543
10	135	2026-11-28 16:19:45.110543
10	134	2026-11-28 16:19:45.110543
10	133	2026-11-28 16:19:45.110543
10	132	2026-11-28 16:19:45.110543
10	131	2026-11-28 16:19:45.110543
10	130	2026-11-28 16:19:45.110543
10	129	2026-11-28 16:19:45.110543
10	128	2026-11-28 16:19:45.110543
10	127	2026-11-28 16:19:45.110543
10	126	2026-11-28 16:19:45.110543
10	125	2026-11-28 16:19:45.110543
10	124	2026-11-28 16:19:45.110543
10	123	2026-11-28 16:19:45.110543
10	122	2026-11-28 16:19:45.110543
10	121	2026-11-28 16:19:45.110543
10	120	2026-11-28 16:19:45.110543
10	119	2026-11-28 16:19:45.110543
10	118	2026-11-28 16:19:45.110543
10	117	2026-11-28 16:19:45.110543
3	35	2026-11-28 16:19:53.454738
3	31	2026-11-28 16:19:53.454738
3	29	2026-11-28 16:19:53.454738
3	28	2026-11-28 16:19:53.454738
3	21	2026-11-28 16:19:53.454738
3	17	2026-11-28 16:19:53.454738
5	56	2026-11-28 16:19:53.454738
5	53	2026-11-28 16:19:53.454738
5	52	2026-11-28 16:19:53.454738
5	49	2026-11-28 16:19:53.454738
5	48	2026-11-28 16:19:53.454738
5	47	2026-11-28 16:19:53.454738
5	44	2026-11-28 16:19:53.454738
5	43	2026-11-28 16:19:53.454738
7	82	2026-11-28 16:19:53.454738
7	80	2026-11-28 16:19:53.454738
7	77	2026-11-28 16:19:53.454738
7	76	2026-11-28 16:19:53.454738
7	75	2026-11-28 16:19:53.454738
7	71	2026-11-28 16:19:53.454738
7	69	2026-11-28 16:19:53.454738
7	65	2026-11-28 16:19:53.454738
7	61	2026-11-28 16:19:53.454738
9	113	2026-11-28 16:19:53.454738
9	110	2026-11-28 16:19:53.454738
9	108	2026-11-28 16:19:53.454738
9	105	2026-11-28 16:19:53.454738
9	102	2026-11-28 16:19:53.454738
9	101	2026-11-28 16:19:53.454738
9	99	2026-11-28 16:19:53.454738
9	98	2026-11-28 16:19:53.454738
9	97	2026-11-28 16:19:53.454738
9	93	2026-11-28 16:19:53.454738
9	89	2026-11-28 16:19:53.454738
11	131	2026-11-28 16:19:53.454738
11	129	2026-11-28 16:19:53.454738
11	126	2026-11-28 16:19:53.454738
11	122	2026-11-28 16:19:53.454738
11	121	2026-11-28 16:19:53.454738
11	120	2026-11-28 16:19:53.454738
11	117	2026-11-28 16:19:53.454738
12	142	2026-11-28 16:19:59.951001
12	143	2026-11-28 16:19:59.951001
12	144	2026-11-28 16:19:59.951001
12	145	2026-11-28 16:19:59.951001
12	146	2026-11-28 16:19:59.951001
12	147	2026-11-28 16:19:59.951001
12	148	2026-11-28 16:19:59.951001
12	149	2026-11-28 16:19:59.951001
12	150	2026-11-28 16:19:59.951001
\.
COPY public.rubro_nomina (rubro_id, codigo, nombre, tipo) FROM stdin;
1	SUELDO	Sueldo base	INGRESO
2	COMISION	Comisión por entregas	INGRESO
3	PROPINA	Propinas	INGRESO
4	HORAS_EXTRA	Horas extra	INGRESO
5	IESS_PERSONAL	Aporte personal IESS 9,45%	EGRESO
6	ANTICIPO	Anticipo de sueldo	EGRESO
\.
COPY public.turno (turno_id, nombre, hora_inicio, hora_fin) FROM stdin;
1	Turno A (apertura)	12:00:00	17:30:00
2	Turno B (cierre)	17:00:00	22:30:00
3	Turno completo	12:00:00	22:30:00
\.
COPY public.unidad_medida (unidad_id, codigo, nombre, tipo) FROM stdin;
1	g	Gramo	PESO
2	ml	Mililitro	VOLUMEN
3	und	Unidad	UNIDAD
\.
COPY public.zona_cobertura (zona_id, nombre, sectores, costo_envio, pedido_minimo, tiempo_estimado_min, activa) FROM stdin;
1	Zona 1 · Whymper / La Floresta / Mariscal	Whymper, La Floresta, Mariscal Sucre	1.50	8.00	20	t
2	Zona 2 · La Carolina / Iñaquito / Jipijapa	La Carolina, Iñaquito, Jipijapa, Rumipamba	2.00	10.00	30	t
3	Zona 3 · Quito norte	Bellavista, El Batán, Cotocollao	3.00	12.00	40	t
\.
SELECT pg_catalog.setval('public.asiento_contable_asiento_id_seq', 4, true);
SELECT pg_catalog.setval('public.asiento_detalle_asiento_detalle_id_seq', 8, true);
SELECT pg_catalog.setval('public.asistencia_asistencia_id_seq', 1, false);
SELECT pg_catalog.setval('public.auditoria_cambio_auditoria_id_seq', 51, true);
SELECT pg_catalog.setval('public.bodega_bodega_id_seq', 3, true);
SELECT pg_catalog.setval('public.caja_caja_id_seq', 1, true);
SELECT pg_catalog.setval('public.cargo_cargo_id_seq', 5, true);
SELECT pg_catalog.setval('public.carrito_carrito_id_seq', 1, false);
SELECT pg_catalog.setval('public.carrito_item_carrito_item_id_seq', 1, false);
SELECT pg_catalog.setval('public.categoria_categoria_id_seq', 6, true);
SELECT pg_catalog.setval('public.categoria_gasto_categoria_gasto_id_seq', 3, true);
SELECT pg_catalog.setval('public.comprobante_comprobante_id_seq', 1, false);
SELECT pg_catalog.setval('public.comprobante_detalle_comprobante_detalle_id_seq', 1, false);
SELECT pg_catalog.setval('public.conciliacion_conciliacion_id_seq', 1, false);
SELECT pg_catalog.setval('public.contrato_contrato_id_seq', 1, false);
SELECT pg_catalog.setval('public.cuenta_bancaria_cuenta_bancaria_id_seq', 1, false);
SELECT pg_catalog.setval('public.cuenta_contable_cuenta_id_seq', 63, true);
SELECT pg_catalog.setval('public.cuenta_por_pagar_cxp_id_seq', 1, false);
SELECT pg_catalog.setval('public.devolucion_proveedor_detalle_devolucion_detalle_id_seq', 1, false);
SELECT pg_catalog.setval('public.devolucion_proveedor_devolucion_id_seq', 1, false);
SELECT pg_catalog.setval('public.direccion_cliente_direccion_id_seq', 1, false);
SELECT pg_catalog.setval('public.empleado_empleado_id_seq', 4, true);
SELECT pg_catalog.setval('public.estado_pedido_estado_id_seq', 7, true);
SELECT pg_catalog.setval('public.etiqueta_etiqueta_id_seq', 3, true);
SELECT pg_catalog.setval('public.gasto_operativo_gasto_id_seq', 1, false);
SELECT pg_catalog.setval('public.grupo_modificador_grupo_id_seq', 2, true);
SELECT pg_catalog.setval('public.horario_empleado_horario_id_seq', 1, false);
SELECT pg_catalog.setval('public.impuesto_impuesto_id_seq', 2, true);
SELECT pg_catalog.setval('public.insumo_insumo_id_seq', 18, true);
SELECT pg_catalog.setval('public.kardex_movimiento_kardex_id_seq', 12, true);
SELECT pg_catalog.setval('public.log_error_log_error_id_seq', 1, false);
SELECT pg_catalog.setval('public.log_evento_evento_id_seq', 1, false);
SELECT pg_catalog.setval('public.lote_insumo_lote_id_seq', 36, true);
SELECT pg_catalog.setval('public.merma_merma_id_seq', 1, false);
SELECT pg_catalog.setval('public.mesa_mesa_id_seq', 4, true);
SELECT pg_catalog.setval('public.metodo_pago_metodo_id_seq', 4, true);
SELECT pg_catalog.setval('public.modulo_modulo_id_seq', 7, true);
SELECT pg_catalog.setval('public.movimiento_bancario_movimiento_id_seq', 1, false);
SELECT pg_catalog.setval('public.opcion_modificador_opcion_id_seq', 5, true);
SELECT pg_catalog.setval('public.orden_compra_detalle_orden_detalle_id_seq', 1, false);
SELECT pg_catalog.setval('public.orden_compra_orden_id_seq', 1, false);
SELECT pg_catalog.setval('public.pago_pago_id_seq', 1, false);
SELECT pg_catalog.setval('public.pago_proveedor_pago_proveedor_id_seq', 1, false);
SELECT pg_catalog.setval('public.pedido_estado_historial_historial_id_seq', 10, true);
SELECT pg_catalog.setval('public.pedido_pedido_id_seq', 5, true);
SELECT pg_catalog.setval('public.pedidodetalle_pedidodetalle_id_seq', 6, true);
SELECT pg_catalog.setval('public.periodo_nomina_periodo_id_seq', 1, false);
SELECT pg_catalog.setval('public.permiso_permiso_id_seq', 300, true);
SELECT pg_catalog.setval('public.producto_producto_id_seq', 8, true);
SELECT pg_catalog.setval('public.promocion_promocion_id_seq', 2, true);
SELECT pg_catalog.setval('public.propina_propina_id_seq', 1, false);
SELECT pg_catalog.setval('public.proveedor_proveedor_id_seq', 2, true);
SELECT pg_catalog.setval('public.recepcion_detalle_recepcion_detalle_id_seq', 1, false);
SELECT pg_catalog.setval('public.recepcion_recepcion_id_seq', 1, false);
SELECT pg_catalog.setval('public.receta_receta_id_seq', 10, true);
SELECT pg_catalog.setval('public.repartidor_repartidor_id_seq', 1, false);
SELECT pg_catalog.setval('public.rol_pago_detalle_rol_pago_detalle_id_seq', 1, false);
SELECT pg_catalog.setval('public.rol_pago_rol_pago_id_seq', 1, false);
SELECT pg_catalog.setval('public.rol_rol_id_seq', 13, true);
SELECT pg_catalog.setval('public.rubro_nomina_rubro_id_seq', 6, true);
SELECT pg_catalog.setval('public.turno_caja_turno_caja_id_seq', 1, false);
SELECT pg_catalog.setval('public.turno_turno_id_seq', 3, true);
SELECT pg_catalog.setval('public.unidad_medida_unidad_id_seq', 3, true);
SELECT pg_catalog.setval('public.usuario_usuario_id_seq', 12, true);
SELECT pg_catalog.setval('public.zona_cobertura_zona_id_seq', 3, true);

# Brasa Urbana - Documentacion final
## 1. Objetivo y arquitectura
Reto 2 Full Stack MVC: catalogo, carrito persistente, autenticacion, pedidos y administracion ERP. Navegador HTML5/CSS3/JS modular -> Fetch HTTPS -> Express routes -> middleware -> controllers -> Prisma -> PostgreSQL. Frontend models gestiona datos, views renderiza, controllers coordina eventos. Backend models/prisma.js centraliza acceso; routes/api.js define contratos; controllers/auth.js, productos.js, pedidos.js y admin.js ejecutan operaciones; middleware/security.js valida sesiones y roles.
## 2. Tecnologias
Node local 24.19.0, npm 12.2.1, Git 2.55.0.windows.3; CI Node 22 y 24. PostgreSQL local 18.6, Render 18. Prisma 7.10.1. Frontend sin framework SPA; parse5 y postcss para pruebas. Versiones exactas resueltas en package-lock.json. Playwright 1.65.1 y axe-core 4.14.1 para navegador.
## 3. Desarrollo y migracion
1. Separar frontend y backend del proyecto original, conservar archivos historicos fuera de repositorios activos.
2. Importar SQL ERP en base local nueva; introspectar Prisma, generar cliente y validar esquema.
3. Crear baseline 20261128000000_baseline con 76 tablas, 6 vistas, 18 funciones y 27 triggers. Probar en base temporal; registrar baseline local existente sin reset.
4. Extraer 32 tablas de referencia a prisma/reference-data.sql; seed sin usuarios de acceso ni pedidos.
5. Implementar API, autenticacion bcrypt/JWT, roles CLIENTE y SUPER_ADMIN, carrito localStorage, checkout transaccional, historial y panel ERP.
6. Crear repositorios independientes frontendFinal (publico) y backendFinal (privado), rama main. No publicar .env.
## 4. CI - integracion continua
GitHub Actions en ambos repositorios: push/PR main y ejecucion manual. Matriz Node 22/24, checkout, setup-node, npm ci, npm ls, pruebas y npm audit. Backend usa PostgreSQL 18 desechable, prisma generate, validate, migrate deploy, seed y pruebas HTTP/roles. Frontend valida HTML, CSS, recursos, estructura MVC y cliente Fetch. Backend 320 pruebas por version, frontend 10 por version. No sumar estas ejecuciones a las 376 comprobaciones de produccion.
- Backend CI aprobado: https://github.com/luzu1202/backendFinal/actions/runs/46206045041 (038148fdf4197e7dcb345e5b31004c1056b14e47).
- Frontend CI y Pages aprobados: https://github.com/luzu1202/frontendFinal/actions/runs/46212874915 (873cb442d7b6c02d0fdfd3c657a5ec4f24c82f06).
## 5. CD - despliegue continuo paso a paso
1. Crear proyecto Final en Render y PostgreSQL brasa-urbana-db, Ohio, plan gratuito, motor 18. Sin Blueprint. Respaldar instancia anterior antes de eliminarla.
2. Autorizar temporalmente IP propia, configurar DATABASE_URL externa con sslmode=require sin mostrarla, ejecutar prisma migrate status, migrate deploy y db seed. Cerrar acceso externo tras pruebas.
3. Crear Web Service brasa-urbana-backend desde backendFinal/main. Build: npm ci --include=dev && npx prisma generate. Start: npm start. Health: /api/health. Variables privadas DATABASE_URL interna, JWT_SECRET, NODE_ENV=production, NODE_VERSION=24.19.0; CORS_ORIGIN=https://luzu1202.github.io. PORT gestionado por Render.
4. Activar autoDeployTrigger checksPass. Primer despliegue manual solo tras CI aprobado. Migraciones futuras deben ejecutarse separadamente antes de desplegar porque predeploy no esta disponible en plan gratuito.
5. Habilitar Pages mediante Actions. Job deploy depende de validate, solo main no PR; copiar recursos a dist, generar .nojekyll, configurar Pages, subir artefacto y desplegar.
6. Configurar variable publica API_BASE_URL=https://brasa-urbana-backend.onrender.com/api. Workflow valida HTTPS e inyecta config en dist; local usa /api. No exponer secretos.
7. Verificar Pages HTTP 200, catalogo 200 con 8 productos, health ok, preflight 204 y CORS origen autorizado. Despliegues posteriores esperan CI.
## 6. API y persistencia
Ver README para los 17 contratos base y roles; ERP-API.md y anexo generado para las 76 rutas adicionales. Cada modelo Prisma corresponde a una tabla; schema.prisma unico contiene 76 bloques model. No se afirma que existan 76 archivos schema separados. ERP lectura con proyeccion de campos permitidos, maximo 100 filas; si no hay campos permitidos retorna arreglo vacio sin consulta. No es CRUD de todas las tablas. Producto CRUD con baja logica; pedidos y detalles en transaccion, total calculado en servidor. Stock no se descuenta como parte de este flujo; no hay cobro real.
## 7. Incidencias y soluciones
- Dependencia effect vulnerable: override 3.22.5; auditoria local sin vulnerabilidades conocidas.
- Prisma P1014 en CI por search_path vacio de dump: restaurar public al final de baseline, CI aprobado. Posible diferencia checksum en base local previamente registrada; no se modifico esa base.
- Render limite una BD gratuita y disco personalizado no admitido: respaldo previo y nueva instancia gratuita independiente.
- Seed ECONNRESET: conexion externa TLS sslmode=require; usuario confirmo seed correcto.
- PowerShell alteraba comillas de Node inline: scripts .mjs independientes.
- Contraste insuficiente detectado por axe: corregir dos colores CSS, CI y Pages aprobados, repetir auditoria sin infracciones.
- Prueba de restriccion admin esperaba redireccion: corregir expectativa a mensaje y panel oculto, repeticion exitosa sin modificar aplicacion.
- Aviso Actions checkout/setup-node v4 por runtime Node20: no bloqueante; actualizar en mantenimiento futuro.
## 8. Pruebas reales
API: 87 publicas, 246 autenticadas, 21 escritura = 354. Navegador: 5 catalogo/responsive, 8 carrito/login, 8 cliente (incluye repeticion de restriccion), 1 axe admin = 22. Total 376 comprobaciones aprobadas tras correcciones; no todas en primera ejecucion. Archivos originales conservados.
- docs/evidencias/produccion/{public,auth,write}-results.json: HTTP, JWT, roles, 76 rutas, producto y pedido.
- docs/evidencias/navegador/public-browser-results.json, cart-browser-results.json, client-browser-results.json, client-admin-retest.json: resultados; el archivo cliente original conserva fallo de expectativa.
- axe-home/login/checkout/receipt/history/admin.json: cero infracciones en estados auditados tras correccion. No certificacion WCAG.
- desktop.png, tablet.png, mobile.png, cart-persist.png, login-required.png, client-receipt.png, client-history.png, client-admin-denied.png: capturas reales.
- Evidencia SQL y panel admin observada en conversacion; no afirmar que esas capturas esten en ZIP.
## 9. Seguridad OWASP
Control de acceso: JWT HS256, sesion vigente, rol y filtro historial; 401/403 probados. Criptografia: bcrypt costo 12, expiracion JWT 2h, HTTPS. Inyeccion: Prisma, validacion express-validator, allowlist escritura. Configuracion: CORS exacto, Helmet, limite JSON, errores sin stack, no-store. Autenticacion: rate limit 10/min y logout revoca sesion. Proyeccion ERP excluye campos sensibles. No pentest exhaustivo; usuario DB propietario, minimo privilegio dedicado pendiente. No incluir credenciales ni JWT en entrega.
## 10. Rubrica original (10 criterios de 10 puntos)
Autoevaluacion de evidencia, no calificacion oficial.
| Criterio | Evidencia | Limite |
|---|---|---|
| MVC frontend | models/views/controllers/assets, CI | revisar acoplamientos |
| MVC backend | routes/controllers/models/middleware | revisar separacion fina |
| Persistencia Prisma | baseline, seed, pedidos y producto QA | checksum local posible |
| REST | 10 rutas minimas, 76 ERP adicionales | ERP solo lectura |
| JWT | login, me, logout, 401 | no pentest |
| Roles | 76 rutas cliente 403, panel oculto | SUPER_ADMIN/CLIENTE |
| OWASP | cinco riesgos mitigados | minimo privilegio pendiente |
| Frontend API | catalogo, carrito, checkout, historial | no pago real |
| Accesibilidad | axe, teclado, responsive | estados parciales |
| README | instalacion, arquitectura, API, seguridad, evidencias | verificar ZIP final |
Siete pruebas minimas: login admin JWT, crear producto admin, cliente POST 403, catalogo visible, carrito persistente, pedido en BD, admin lista pedidos: respaldadas por resultados API/navegador y observaciones SQL. La rubrica permite otro motor relacional aunque una frase menciona SQL Server; se eligio PostgreSQL.
## 11. Estado final
Health ok, 8 productos, Render PostgreSQL disponible, ipAllowList vacia. Cuentas QA desactivadas segun usuario; no consulta SQL independiente posterior. Producto QA inactivo; pedidos QA conservados. BD gratuita vence 29 dic 2026 UTC (28 dic Ecuador). No se ha enviado al profesor.
## 12. Checklist
- [x] Prompt 1 PostgreSQL y migraciones
- [x] Prompt 2 backend Render
- [x] Prompt 3 API produccion
- [x] Prompt 4 frontend Pages
- [x] Prompt 5 pruebas integrales
- [x] Prompt 6 documentacion
- [ ] Confirmar nombre y apellido para ZIP oficial y entregar

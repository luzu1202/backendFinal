# Brasa Urbana | Plataforma Full Stack MVC

Proyecto academico Reto 2 - Desarrollo en Plataformas. Sistema de comercio electronico para un restaurante de comida rapida, integrado con un ERP relacional. Permite consultar el menu, gestionar un carrito persistente, registrar clientes, confirmar pedidos y administrar productos y registros del ERP.

## Tecnologias

- HTML5, CSS3 y JavaScript modular (Fetch API).
- Node.js 22.18+ (probado con Node 24), Express 5 y Prisma 7 con adaptador PostgreSQL.
- PostgreSQL 18 (version local probada), bcrypt, JWT, Helmet, CORS y express-validator.

## Arquitectura MVC

    frontend/
      models/       API y estado del carrito
      views/        Presentacion de productos y tablas administrativas
      controllers/ Eventos, navegacion y flujos de usuario
      assets/       Estilos e imagenes
    backend/
      routes/       Contratos HTTP y validaciones
      controllers/ Operaciones de autenticacion, productos, pedidos y ERP
      models/       Cliente Prisma y acceso a PostgreSQL
      middleware/   JWT, roles, validacion y errores
      prisma/       Esquema, migraciones y seed
      test/         Pruebas automatizadas
    bdd/            SQL inicial y scripts auxiliares
    docs/           Documentacion y archivos historicos

Flujo: navegador -> Fetch -> rutas Express -> middleware -> controlador -> Prisma -> PostgreSQL -> JSON -> interfaz. El servidor Express tambien sirve el frontend, por lo que no se requiere un segundo servidor local.

## Instalacion local

Requisitos: Node.js 22.18 o superior, npm y PostgreSQL 18. Crear una base vacia llamada brasa_urbana_erp con un usuario autorizado para crear objetos y la extension pgcrypto.

Desde la raiz del proyecto con frontend y backend como carpetas hermanas:

    cd backend
    npm ci
    copy .env.example .env

En Linux/macOS usar cp en lugar de copy. Editar .env con la URL de PostgreSQL, un JWT_SECRET aleatorio de al menos 32 caracteres, CORS_ORIGIN=http://localhost:3000 y PORT=3000. No publicar .env.

Para una base nueva:

    npx prisma generate
    npx prisma migrate deploy
    npx prisma db seed
    npm start

Abrir http://localhost:3000. El seed carga datos de referencia desde prisma/reference-data.sql; no crea cuentas de acceso ni pedidos de prueba. Registrar clientes desde la interfaz. Para provisionar el primer administrador, registrar una cuenta propia y solicitar al responsable autorizado de la BD que asigne el rol SUPER_ADMIN a esa cuenta concreta; no habilitar cuentas de terceros ni publicar contrasenas.

Para una base ya importada, verificar primero que su estructura coincide con la migracion inicial. Solo entonces registrar la baseline con:

    npx prisma migrate resolve --applied 20261128000000_baseline
    npx prisma migrate status

No ejecutar migrate reset en bases con datos. No importar el SQL completo sobre una base ya migrada.

## API REST

| Metodo | Endpoint | Acceso | Resultado habitual |
|---|---|---|---|
| POST | /api/auth/register | Publico | 201 |
| POST | /api/auth/login | Publico | 200, JWT |
| GET | /api/auth/me | Autenticado | 200 |
| POST | /api/auth/logout | Autenticado | 204 |
| GET | /api/productos | Publico | 200 |
| GET | /api/productos/:id | Publico | 200 |
| POST | /api/productos | SUPER_ADMIN | 201 |
| PUT | /api/productos/:id | SUPER_ADMIN | 200 |
| DELETE | /api/productos/:id | SUPER_ADMIN | 204 |
| POST | /api/pedidos | Autenticado | 201 |
| GET | /api/pedidos/mis-pedidos | Autenticado | 200 |
| GET | /api/pedidos | SUPER_ADMIN | 200 |
| GET | /api/catalogos | Publico | 200 |
| GET | /api/admin/productos | SUPER_ADMIN | 200 |
| GET | /api/admin/tablas | SUPER_ADMIN | 200 |
| GET | /api/admin/tablas/:table | SUPER_ADMIN | 200 |
| GET | /api/health | Publico | 200 |

Las rutas protegidas requieren Authorization: Bearer TOKEN. Los clientes registrados reciben el rol CLIENTE. El ERP contiene otros roles de referencia; el panel web se restringe a SUPER_ADMIN. DELETE desactiva el producto sin borrar su historial. PUT permite reactivarlo con activo=true. El SKU se genera en el servidor por categoria (HAM, ACO, ALI, BEB, POS, CMB).

Ejemplos reproducibles (sin credenciales reales):

    curl http://localhost:3000/api/productos
    curl -i http://localhost:3000/api/pedidos
    curl -i http://localhost:3000/api/productos/abc

El segundo ejemplo devuelve 401 y el tercero 400. Para probar un pedido autenticado, enviar JSON con tipo_servicio RETIRO e items con producto_id y cantidad. El servidor calcula precios y totales desde la BD, no desde valores enviados por el cliente.

## Persistencia

La baseline incluye 76 tablas, 6 vistas, 18 funciones y 27 triggers. Las entidades principales son usuario, rol, producto, categoria, pedido y pedidodetalle. El carrito se conserva en localStorage; el pedido y sus detalles se guardan en una transaccion PostgreSQL. El panel permite consultar las tablas ERP en modo lectura, con campos sensibles excluidos y limite de 100 filas.

## Seguridad OWASP

| Riesgo | Mitigacion |
|---|---|
| Control de acceso roto | JWT verificado, sesion vigente, rol SUPER_ADMIN en rutas administrativas y filtro por usuario en historial propio |
| Fallos criptograficos | Hash bcrypt de contrasenas, secreto JWT fuera del repositorio, expiracion del token |
| Inyeccion | Prisma con parametros, validacion de tipos y limites, campos permitidos para escritura |
| Configuracion insegura | Helmet, CORS con origen configurado, limite JSON, respuestas API sin cache y errores sin stack trace |
| Fallos de autenticacion | Limite de intentos de login/registro, revocacion de sesion al cerrar sesion |

El token se guarda en sessionStorage. No registrar tokens ni contrasenas en capturas. HTTPS activo en GitHub Pages y Render. npm audit reporto cero vulnerabilidades conocidas en la revision local; esto no garantiza ausencia de todos los riesgos.

## Accesibilidad

HTML semantico, idioma espanol, etiquetas de formularios, foco visible, mensajes de estado, dialogo de detalle y tablas adaptables. Las paginas secundarias incluyen enlace para saltar al contenido. Axe no detecto infracciones en las pantallas auditadas; se verifico el enlace de salto por teclado. No constituye certificacion WCAG.

## Pruebas y evidencias

Desde backend:

    npm test
    npm run db:validate
    npm audit
    npx prisma migrate status


Resultado final: backend CI 320 pruebas por version Node 22 y 24; frontend CI 10 por version. Produccion: 354 comprobaciones API y 22 navegador, aprobadas tras correcciones autorizadas. Evidencias originales en la carpeta local del proyecto, no publicadas en este repositorio. Ver [documentacion final](docs/DOCUMENTACION-FINAL.md) y [catalogo ERP](ERP-API.md).

## Produccion

- Frontend: https://luzu1202.github.io/frontendFinal/
- API: https://brasa-urbana-backend.onrender.com/api
- Repositorios: https://github.com/luzu1202/frontendFinal y https://github.com/luzu1202/backendFinal (privado).
- PostgreSQL 18 en Render, conexion interna, acceso externo cerrado.
- 76 rutas GET /api/admin/erp/{modelo}, solo SUPER_ADMIN, lectura limitada.

## Entrega

Incluir frontend, backend, README, docs, migraciones, seed, lockfiles y .env.example. Excluir .env, node_modules, .git y credenciales. Nombre requerido Reto2_Apellido_Nombre.zip. Consultar limitaciones y checklist en docs/DOCUMENTACION-FINAL.md.
# PlacetaEDU

Campus online del Departamento de Educación de Grupo de La Placeta: formación accesible, acompañada y orientada a oportunidades reales.

**Estado:** activo (v0.1.0, fase 1: sitio público y base de datos propuesta) · **Nivel DEVAI:** nivel 2 (decidido en `docs/decisions/0002-nivel-devai.md`) · **Manual DEVAI:** 2.0

## Finalidad y funcionalidades
- Registro con Google o PlacetaID. Roles: estudiante e instructor (un instructor también puede cursar).
- Cursos abiertos gratuitos, cursos por convenio con un centro (código de inscripción) y cursos con matrícula Cisco Networking Academy.
- Actividades de teoría, vídeo, imágenes, cuestionarios y laboratorios. Certificados oficiales en PDF.
- Textos legales para España y la UE (`src/legal/`) y centro de ayuda multipágina (`src/ayuda/`).
- Certificados PDF: `scripts/pdf.mjs` genera el PDF y `npm run build` crea una muestra en `dist/ejemplo/`.
- Campus virtual de demostración (`src/demo/`): carrusel de cursos con «+» y código de inscripción, calendario, notificaciones (incluido el alta en Cisco), calificaciones, certificados y entorno de curso con examen protegido. Diseño en `docs/CAMPUS.md`.
- Diseño: solo colores planos y las imágenes originales de marca (roseta, sello y logo de Cisco) sin modificar.

**Hecho en v0.1.0:** sitio público (inicio, catálogo, textos legales), portadas de curso, cabeceras de seguridad, esquema SQL con RLS (propuesto) y CI.
**Campus (`campus.html`):** funciona con Supabase configurado (migraciones 0001–0009 y semillas); sin él enlaza la demostración.
**Pendiente:** bancos de examen de los cursos, panel de administración conectado, emisión de certificados desde el servidor y pagos (ver `docs/TECH-DEBT.md`).

## Tecnologías
Node.js >= 22 (`.nvmrc`), HTML y CSS estáticos, generador propio sin dependencias (`scripts/build.mjs`), PostgreSQL con Supabase (RLS). Sin dependencias npm de ejecución ni de desarrollo.

## Instalación y ejecución
```bash
nvm use            # Node 22
npm run check      # lint + build + pruebas
npm run build      # genera dist/
```
Para verlo en local: sirve `dist/` con cualquier servidor estático.

## Comandos
| Comando | Qué hace |
|---|---|
| `npm run lint` | Reglas de seguridad y calidad (XSS, CSP, terceros, secretos) |
| `npm run build` | Genera `dist/` (páginas, portadas SVG, cabeceras) |
| `npm test` | Pruebas (`node:test`): estructura, accesibilidad básica, legal, CSP, RLS |
| `npm run check` | Los tres anteriores |
| `node scripts/gen-contenidos.mjs` | Regenera `supabase/seed-contenidos.sql` desde `supabase/contenidos/` |
| `npm run test:db` | Migraciones y permisos en un PostgreSQL **local y desechable** (`PGHOST`, `PGUSER`) |

## API para Placeta Joven
`GET /pathways` devuelve los cursos exclusivos de Placeta Joven (JSON, solo lectura, sin datos personales). Detalle en `docs/API.md`.

## Correo (Gmail API)
Cola con prioridades y tope de 2.000 al día, recordatorios por inactividad, certificado, alta Cisco y notas de módulo. Detalle en `docs/EMAIL.md`.

## Cuentas temporales de Office
En los cursos de Office, cuenta `@edu.laplaceta.org` de Microsoft 365 (Office web, sin correo ni Teams) mientras dura el curso, con alta y borrado automáticos. Detalle en `docs/OFFICE-TEMP.md`.

## Panel de administración
Gestión de usuarios, cursos, convenios, matrículas, altas Cisco, exámenes, certificados, avisos, auditoría y ajustes, con MFA y registro inmutable. Detalle en `docs/ADMIN.md`.

## Despliegue
Vercel (`vercel.json`): preview desde `devai`, producción desde `main`. Pasos y condiciones en `docs/DEPLOYMENT.md`.

## Variables de entorno
Solo nombres, en `.env.example`: `PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (solo servidor), `PAYMENT_PROVIDER_WEBHOOK_SECRET` y las de Office temporal (`MS_*`, `OFFICE_TEMP_*`, solo servidor). La fase 1 no las usa.

## Estructura
`src/` sitio (páginas, `legal/`, `partials/`, `css/`, `img/`, `data/courses.json`) · `scripts/` build y lint · `tests/` · `supabase/migrations/` · `docs/` · `.github/`.

## Integraciones
Google y PlacetaID (acceso), Cisco Networking Academy (matrícula y certificados Cisco), Microsoft 365 (cuentas temporales de Office), proveedor de pagos por definir. Detalle en `docs/ARCHITECTURE.md`.

## Documentación
`docs/ARCHITECTURE.md` · `docs/DATABASE.md` · `docs/OFFICE-TEMP.md` · `docs/SECURITY-MODEL.md` · `docs/DEPLOYMENT.md` · `docs/TECH-DEBT.md` · `docs/decisions/` · `docs/releases/` · `docs/audits/` · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

## Responsables técnicos y de seguridad
| Técnico | Identificación DIP | Rol |
|---|---|---|
| Mikel Alegre Marcos | DIP-23749931M | Responsable técnico y de seguridad |

Contacto: malegre@laplaceta.org. Este repositorio debe ser **privado**: si se hace público, sustituir el DIP por un contacto institucional (Art. 38).

Para notificar una vulnerabilidad, consulta [SECURITY.md](SECURITY.md).

## Correo
Conexión y prueba de Gmail: `npm run gmail:conectar` y `npm run gmail:probar` (ver `docs/EMAIL.md`).

## Acceso
Acceso y registro propios: ver `docs/ACCESO.md`.

## App Android

Código en `android/`; compilación y publicación en [docs/ANDROID.md](docs/ANDROID.md).

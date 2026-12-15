# Dotaciones temporales de Microsoft 365 (edu.laplaceta.org)
Pasos pendientes, en orden: `docs/OFFICE-TEMP-TRASPASO.md`.
**Estado:** código y pruebas listos sobre la base real (`api/_lib/office/`, `tests/office-temp.test.mjs`). Microsoft ya está configurado en parte (dominio verificado, aplicación, permisos, credencial y SKU comprobados: `docs/OFFICE-TEMP-TRASPASO.md`). **No verificado contra Supabase ni de punta a punta:** `0033_office_temp.sql` no se ha aplicado y falta la prueba de humo (TECH-035).

## Qué hace
Una persona con matrícula activa en un curso con `courses.requiere_office_temp = true` recibe una cuenta `nombre.apellido@edu.laplaceta.org` con las aplicaciones web de Office y OneDrive con cuota mínima (solo para poder guardar), sin correo (Exchange), sin Teams y sin roles de administración. La cuenta se borra, y la licencia queda libre, cuando se emite su certificado, termina o se cancela su matrícula o cierra el curso.

## Piezas
| Archivo | Función |
|---|---|
| `supabase/migrations/0033_office_temp.sql` | `courses.requiere_office_temp`, `courses.ends_at`, tabla `dotaciones_office_temp` con RLS (la persona y administración leen) y funciones del servidor `office_temp_*` (las únicas que escriben). Base compartida: `supabase/compartida/actualizar-0033.sql` |
| `api/_lib/office/graph.mjs` | Microsoft Graph: token de aplicación, reintentos con backoff y `Retry-After`, usuarios y licencias |
| `api/_lib/office/servicio.mjs` | Reglas de negocio: `alta`, `baja`, `barrido` |
| `api/_lib/office/repo.mjs` | Llamadas a las funciones `office_temp_*` con las cabeceras de `api/_lib/supabase.mjs` (base propia o esquema `placetaedu` con `edu_server`) |
| `api/_lib/office/correo.mjs` | Envío directo por Gmail (`api/_lib/email/`), sin `email_outbox`, para no guardar la contraseña en la cola |
| `api/_lib/office/config.mjs` | Variables de entorno (nombres en `.env.example`) |
| `api/cron/office-temp.mjs` | Cron con `CRON_SECRET`: ejecuta el `barrido` (diario en Vercel; horario con `.github/workflows/office-temp.yml` si `OFFICE_TEMP_WORKER_ENABLED=true`) |
| `scripts/office-temp.mjs` | `licencias`, `barrido`, `alta`, `baja` para la operación manual |
| `scripts/pdf.mjs` → `dotacionOfficePdf` | PDF de alta con usuario, contraseña inicial, condiciones y aviso de borrado |

## Flujo
**Alta** (`alta(enrollment_id)`): la hace el barrido con las matrículas activas de cursos con Office que aún no tienen dotación (`office_temp_altas_nuevas`, 20 por pasada), o a mano con `scripts/office-temp.mjs alta`.
1. Comprueba: curso con `requiere_office_temp`, matrícula activa, curso no cerrado y correo verificado (el de la cuenta de Google con la que entra, `users.google_sub`) con el perfil activo.
2. Si ya tiene una dotación vigente (`pendiente`, `activa` o `error`) para **otro** curso, no crea nada (`ya_tiene_dotacion`). La base de datos lo garantiza con el índice único parcial `dotaciones_office_temp_una_vigente`, también si llegan dos altas a la vez.
3. Comprueba licencias libres del SKU configurado (`sin_licencias` si no quedan).
4. Reserva un UPN libre (en la BD y en Microsoft) y guarda la fila en `pendiente` **antes** de llamar a Microsoft.
5. `POST /users` con `usageLocation` y cambio de contraseña obligatorio, y `POST /users/{id}/assignLicense` con `disabledPlans` (Exchange por defecto). Estado `activa`.
6. Genera el PDF, envía el correo al correo personal y marca `pdf_generado` y `correo_enviado`.

Es **idempotente**: si algo falla, la fila queda en `error` (o `activa` sin correo) con `ultimo_error` e `intentos`, y al repetir se reanuda donde se quedó sin crear otra cuenta ni mandar dos correos. Como la contraseña no se guarda en ningún sitio, si hay que reenviar el correo se genera una nueva.

**Baja** (`baja({ usuarioId, cursoId, motivo })`, la hace el barrido con lo que devuelve `office_temp_para_baja`, o a mano): quita la licencia, borra el usuario, lo purga de la papelera (`OFFICE_TEMP_PURGE`, por defecto sí) y marca `borrada` con `fecha_baja` y `motivo_baja`. Rechaza borrar cualquier cuenta que no sea `@edu.laplaceta.org` y comprueba que el id de Microsoft corresponde al UPN guardado. Correo de despedida opcional (`OFFICE_TEMP_GOODBYE_EMAIL`).

**Barrido** (`/api/cron/office-temp` o `node --env-file=.env.local scripts/office-temp.mjs barrido`): borra las dotaciones vigentes con certificado emitido (no revocado), curso cerrado (`courses.ends_at`) o matrícula terminada o cancelada; después reintenta las altas a medias y da las nuevas. Las convocatorias copian `requiere_office_temp` y `ends_at` del curso base: ajustar `ends_at` en cada convocatoria.

## Configuración en Microsoft (la hace una persona con cuenta de administración)
Estado de cada paso en `docs/OFFICE-TEMP-TRASPASO.md`. Pasos, por este orden:
1. **Licencias para ONG.** En el centro de administración de Microsoft 365 (Facturación → Productos), comprobar qué concesiones o licencias para organizaciones sin ánimo de lucro tiene el Grupo, cuántas quedan libres y su `skuPartNumber` (por ejemplo, Microsoft 365 Business Basic aparece como `O365_BUSINESS_ESSENTIALS`). La oferta para ONG cambia a menudo: **confirmar las condiciones vigentes y si permiten dar licencias a estudiantes que no son personal ni voluntariado** antes de usarlas. No se asumen precios ni cupos.
2. **Dominio** `edu.laplaceta.org`: Configuración → Dominios → Agregar dominio, y crear en el DNS de `laplaceta.org` el registro TXT de verificación que indique Microsoft. No hace falta MX (no hay correo).
3. **Unidad administrativa de administración restringida** (Entra ID → Unidades administrativas) llamada, por ejemplo, «PlacetaEDU dotaciones», con pertenencia dinámica `user.userPrincipalName -endsWith "@edu.laplaceta.org"`. Así las cuentas de estudiantes quedan separadas del resto del Grupo.
4. **Registro de aplicación** (Entra ID → Registros de aplicaciones → Nuevo registro), «PlacetaEDU Office temporal», un solo inquilino, sin URI de redirección. Permisos de **aplicación** de Microsoft Graph con consentimiento de administrador:
   - `User.ReadWrite.All` (crear, cambiar contraseña y borrar usuarios),
   - `LicenseAssignment.ReadWrite.All` (asignar y quitar licencias y leer `subscribedSkus`),
   - `User.DeleteRestore.All` (solo si se purga la papelera).
   Recomendado (mínimo privilegio): en vez de `User.ReadWrite.All` en todo el tenant, asignar a la aplicación el rol **Administrador de usuarios** y **Administrador de licencias** solo en la unidad administrativa del paso 3, y probar que el alta funciona con ese ámbito.
5. **Credencial:** preferible un certificado; si se usa secreto de cliente, caducidad de 6 meses como máximo y aviso de renovación. Se guarda solo en el gestor de secretos del servidor, nunca en el repositorio ni en el chat.
6. **Inicio de sesión de las cuentas:** revisar los valores predeterminados de seguridad o el acceso condicional. Si se exige MFA, el estudiante tendrá que registrar un método al primer acceso: decidirlo y explicarlo en el PDF.
7. **Restricciones** para las cuentas de la unidad administrativa: sin roles, sin acceso a Teams ni a sitios de SharePoint del Grupo, uso compartido externo desactivado, y que no aparezcan en la libreta de direcciones.
8. **Planes de servicio:** con `node --env-file=.env.local scripts/office-temp.mjs licencias` (ya con las variables cargadas) se comprueba que los nombres de `OFFICE_TEMP_DISABLED_PLANS` existen en el SKU. Si no existen, el alta falla con un error claro en vez de dar una licencia completa.

## OneDrive con cuota mínima (decidido)
Word, Excel y PowerPoint en la web guardan los documentos en OneDrive; sin él no se pueden crear ni guardar archivos. **Decisión del responsable (2026-12-15): OneDrive activo con cuota mínima**, sin compartir, y borrado con la cuenta al terminar el curso. Por eso `OFFICE_TEMP_DISABLED_PLANS` desactiva `EXCHANGE_S_STANDARD` (correo) y `TEAMS1` (Teams, decidido el 2026-12-15) y deja OneDrive.

Lo que hay que configurar a mano (el código no lo hace: Graph no gestiona cuotas de OneDrive):
- **Cuota por cuenta, no por tenant.** El límite de almacenamiento predeterminado del centro de administración de SharePoint se aplica a **todo** el Grupo, personal incluido: no bajarlo. Fijar la cuota en cada OneDrive de estudiante con **100 MB** (decidido el 2026-12-15) mediante `scripts/onedrive-cuota.ps1`, que solo toca los OneDrive cuya URL termina en `_edu_laplaceta_org`, aplica la cuota (aviso al 80 %) y desactiva el uso compartido. Lo ejecuta una persona con rol de administración de SharePoint, a mano o como tarea programada diaria, porque el OneDrive se crea al primer acceso del estudiante. Probar primero con `-WhatIf`.
- **Sin compartir:** lo hace el mismo script en esos OneDrive, sin cambiar la opción de todo el tenant.
- **Borrado:** al borrar el usuario, su OneDrive pasa a la retención de OneDrive del tenant (30 días por defecto) y después se elimina. Revisar que ninguna directiva de retención lo conserve más.
- Si se prefiere no tener OneDrive, basta con añadir `SHAREPOINTSTANDARD` a `OFFICE_TEMP_DISABLED_PLANS`, sabiendo que no se podrá guardar.

## Seguridad y datos personales
- La contraseña inicial viaja en el correo y en el PDF, como se pidió. No se guarda en la BD, ni en la cola de correo, ni en registros (el cron solo registra recuentos e ids). Alternativa más segura a valorar: mostrarla solo dentro del campus autenticado.
- Licencias: se usan las de la concesión para ONG (Business Basic), cuyas condiciones las reservan a personal; el responsable asumió ese riesgo el 2026-12-15 para 10–20 cuentas al año (TECH-036).
- Sin Entra ID P1 no hay unidad administrativa: la aplicación tiene `User.ReadWrite.All` en todo el tenant (TECH-037).
- Se crea en Microsoft una cuenta con el nombre del estudiante: Microsoft es encargado del tratamiento (posible transferencia internacional). La política de privacidad tiene la fila con **PENDIENTE**. Con menores de 14 años, revisar el consentimiento (LOPDGDD art. 7) antes de activarlo en cursos por convenio.
- Las claves (`MS_CLIENT_SECRET`, la de Supabase y las de Gmail) solo en el servidor (variables de Vercel o `.env.local`).

## Prueba de humo (antes de producción)
1 estudiante de prueba: alta → PDF y correo recibidos → entrar en office.com y cambiar la contraseña → crear, guardar y descargar un documento de Word y uno de Excel → comprobar que no hay Outlook, que, tras ejecutar `scripts/onedrive-cuota.ps1`, OneDrive tiene 100 MB y no permite compartir fuera → emitir certificado → comprobar que la cuenta ya no existe y que la licencia vuelve a estar libre → `barrido` sin errores.

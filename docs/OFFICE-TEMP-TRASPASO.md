# Traspaso: puesta en marcha de las cuentas temporales de Office
Documento para continuar el trabajo en una sesión local con acceso al ordenador del responsable. Rama: `feat/office-temp`, sobre `feat/fase1-m1-m2-m4` (la que corresponde a la base de producción, esquema `placetaedu`). Sin fusionar. La rama anterior `claude/inspiring-volta-0qauj1` partía de una `devai` antigua y queda sustituida. Guía técnica completa: `docs/OFFICE-TEMP.md`.

## Instrucciones para el asistente de la sesión local
Copia esto como primer mensaje del chat local:

> Trabaja en el repositorio PlacetaEDU, rama `feat/office-temp`. Lee `AGENTS.md`, `docs/OFFICE-TEMP.md` y `docs/OFFICE-TEMP-TRASPASO.md` y sigue las fases de este último en orden. Usa mi ordenador y el navegador para el centro de administración de Microsoft 365, Entra ID y SharePoint. Cuando haga falta iniciar sesión, registrarse, aprobar MFA o introducir una clave, para y espérame: nunca me pidas contraseñas ni secretos por el chat, los escribo yo en el navegador o en el gestor de secretos. Antes de cada cambio en el tenant o en la base de datos, dime qué vas a cambiar y espera mi «sí». Marca cada casilla al terminarla y apunta los valores no secretos (ids, nombres de SKU) en la sección «Datos recogidos».

## Qué está hecho (no repetir)
- Código: `api/_lib/office/` (Graph, reglas, funciones de Supabase, correo por Gmail, configuración), cron `api/cron/office-temp.mjs`, herramienta `scripts/office-temp.mjs`, `scripts/pdf.mjs` → `dotacionOfficePdf`, `scripts/onedrive-cuota.ps1`.
- Migración `supabase/migrations/0033_office_temp.sql` y su reversión; para la base compartida, `supabase/compartida/actualizar-0033.sql` (también dentro de `actualizar-todo.sql`). **Sin aplicar.** El primer intento (2026-12-15, la antigua `0003`) falló sin aplicar nada porque buscaba `public.courses`.
- Pruebas: `npm test` → 219/219 (22 del módulo, con dobles de Microsoft, de la BD, de Gmail y del cron).
- Política de privacidad con la fila de Microsoft y garantías **PENDIENTE**.

## Decisiones ya tomadas
| Tema | Decisión |
|---|---|
| Correo (Exchange/Outlook) y Teams | Desactivados (`OFFICE_TEMP_DISABLED_PLANS=EXCHANGE_S_STANDARD,TEAMS1`; Teams decidido el 2026-12-15) |
| OneDrive | Activo, **100 MB** por alumno, sin compartir (Office en la web lo necesita para guardar) |
| Cuentas | `nombre.apellido@edu.laplaceta.org`, una vigente por alumno, contraseña temporal con cambio obligatorio |
| Baja | Al emitir certificado, terminar o cancelar la matrícula o cerrar el curso; se purga de la papelera |
| Entrega de credenciales | PDF + correo al correo personal por Gmail, al momento y sin pasar por `email_outbox` (la contraseña no se guarda) |

## Reglas que no se saltan (AGENTS.md)
- Nada de secretos en el repositorio, en el chat ni en registros.
- No aplicar migraciones, no desplegar, no fusionar a `main` ni cambiar producción sin aprobación explícita del responsable.
- No añadir dependencias sin verificar existencia, mantenimiento y licencia.
- No quitar marcadores PENDIENTE de los textos legales sin datos reales verificados por una persona.
- No inventar precios, cupos de licencias ni datos fiscales.

## Fase 1 · Microsoft 365 para ONG (navegador, cuenta de administración)
- [x] **PAUSA:** el responsable inicia sesión en admin.microsoft.com con su cuenta de administración global.
- [x] Facturación → Licencias (2026-12-15): Microsoft 365 Business Basic, 300 en total, 6 asignadas, 294 libres. También Copilot Studio Viral Trial y Power Automate Free (no sirven). `skuPartNumber` confirmado con la aplicación: `O365_BUSINESS_ESSENTIALS`.
- [x] Condiciones del programa para ONG revisadas (2026-12-15, microsoft.com/es-es/nonprofits/eligibility): las ofertas de **subvención** solo son para empleados asalariados y personal ejecutivo no remunerado; los voluntarios, solo ofertas con descuento; **«Beneficiarios, miembros, donantes» no pueden recibir ninguna oferta para ONG**. Los alumnos son beneficiarios, así que según esas condiciones las 294 Business Basic libres no son para ellos.
  **Decisión del responsable (2026-12-15):** seguir con Business Basic de la subvención para un número reducido de alumnos registrados en la asociación (previsión: 10-20 al año), asumiendo el riesgo de incumplir las condiciones del programa para ONG (que Microsoft revise o retire la subvención del Grupo). Revisar si se pasa a licencias propias para alumnos (comerciales o de educación).

## Fase 2 · Dominio edu.laplaceta.org
- [x] Configuración → Dominios → Agregar dominio → `edu.laplaceta.org` (2026-12-15).
- [x] **PAUSA:** crear en el DNS de `laplaceta.org` el TXT de verificación que indique Microsoft (el responsable entra en su proveedor DNS). Sin MX: no hay correo. Hecho en Spaceship (2026-12-15): `edu` era un CNAME a Vercel, incompatible con el TXT; se cambió por `A 216.198.79.1` (la IP de Vercel de `@` y `www`) + `TXT MS=ms77437843`. Propagado.
- [x] Verificar el dominio en Microsoft (2026-12-15, 22:50; servicios sin conectar: ni correo ni registros MX). Propagado a las 22:48. La web de PlacetaEDU sigue respondiendo en `edu.laplaceta.org`.

## Fase 3 · Entra ID (entra.microsoft.com)
- [ ] ~~Unidad administrativa **«PlacetaEDU dotaciones»**, de administración restringida, pertenencia dinámica `user.userPrincipalName -endsWith "@edu.laplaceta.org"`.~~ **No disponible (2026-12-15):** Entra rechaza crearla (tres intentos, sin detalle). Las unidades de administración restringida y la pertenencia dinámica requieren Microsoft Entra ID P1, que Business Basic no incluye. Sin P1 la separación depende de que el código solo toque cuentas `@edu.laplaceta.org` (ya lo comprueba `baja`) y de los permisos de la aplicación. Si se compra P1, retomar este paso.
- [x] Registro de aplicación **«PlacetaEDU Office temporal»** (creado 2026-12-15, sin permisos ni credencial todavía), un solo inquilino, sin redirección. Anotar `Tenant ID` y `Client ID`.
- [x] (2026-12-15, consentimiento concedido; sin unidad administrativa cubren todo el tenant) Permisos de aplicación de Microsoft Graph: `User.ReadWrite.All`, `LicenseAssignment.ReadWrite.All`, `User.DeleteRestore.All` → **conceder consentimiento de administrador** (pedir «sí» antes).
- [ ] Mejor opción de mínimo privilegio, si funciona: asignar a la aplicación los roles Administrador de usuarios y Administrador de licencias **solo en la unidad administrativa** y comprobar en la Fase 7 que el alta funciona así.
- [x] (2026-12-15: secreto de cliente de 180 días; el token de aplicación y `GET /subscribedSkus` funcionan) Credencial: certificado (preferible) o secreto de cliente de 6 meses como máximo. **PAUSA:** el responsable lo copia directamente al gestor de secretos del servidor; el asistente no lo ve.
- [x] (2026-12-15: el tenant tiene Entra ID gratuito y **valores predeterminados de seguridad activados**; sin P1 no se puede excluir a los alumnos sin desactivarlos para todo el Grupo. Decisión del responsable: mantenerlos. Los alumnos pueden posponer el registro 14 días; línea añadida al PDF) Revisar valores predeterminados de seguridad / acceso condicional: ¿se pedirá MFA a los alumnos? Decidir con el responsable y, si se pide, añadir una línea al PDF (`scripts/pdf.mjs`, condiciones de uso).
- [ ] Restringir las cuentas de la unidad: sin roles, ocultas de la libreta de direcciones, sin acceso a Teams ni a sitios de SharePoint del Grupo.

## Fase 4 · SharePoint / OneDrive
- [ ] Anotar la URL de administración (`https://<tenant>-admin.sharepoint.com`).
- [ ] **No** bajar el límite de almacenamiento predeterminado del tenant (afectaría al personal).
- [ ] Instalar el módulo `Microsoft.Online.SharePoint.PowerShell` en el ordenador (pedir «sí»; es de Microsoft).
- [ ] Revisar que ninguna directiva de retención conserve los OneDrive de alumnos más de 30 días tras el borrado.

## Fase 5 · Base de datos (Supabase, esquema `placetaedu`)
- [ ] Revisar `supabase/compartida/actualizar-0033.sql` con el responsable. Copia de seguridad previa. No hay entorno de pruebas: se aplica en producción (decisión del responsable, 2026-12-15), con «sí» explícito, pegándolo en el SQL Editor. Es todo o nada y comprueba que 0032 está aplicada y 0033 no.
- [ ] Comprobar: `select count(*) from placetaedu.dotaciones_office_temp;` devuelve 0 y `courses` tiene `requiere_office_temp` y `ends_at`.
- [ ] Marcar un curso de prueba con `requiere_office_temp = true` y `ends_at`.

## Fase 6 · Correo
- [x] Resuelto con el Gmail que ya usa la plataforma (`GMAIL_*`): `api/_lib/office/correo.mjs` envía el correo de alta con el PDF directamente, sin guardarlo en `email_outbox`.

## Fase 7 · Prueba de humo (entorno de pruebas)
Con las variables de `.env.example` en `.env.local` (no versionado) o en Vercel:
- [ ] `node --env-file=.env.local scripts/office-temp.mjs licencias` → el SKU existe, hay licencias libres y `EXCHANGE_S_STANDARD` está en sus planes.
- [ ] Inscribir a 1 alumno de prueba y `node --env-file=.env.local scripts/office-temp.mjs alta <enrollment_id>` → llega el correo con el PDF.
- [ ] **PAUSA:** el responsable entra en office.com con esa cuenta, cambia la contraseña, crea, guarda y descarga un Word y un Excel, y comprueba que no hay Outlook.
- [ ] `./scripts/onedrive-cuota.ps1 -AdminUrl <url> -WhatIf`, luego sin `-WhatIf` (con «sí»). Comprobar 100 MB y que no se puede compartir.
- [ ] `node --env-file=.env.local scripts/office-temp.mjs baja <usuario_id> <curso_id> certificado_emitido` → la cuenta ya no existe y la licencia vuelve a estar libre.
- [ ] `node --env-file=.env.local scripts/office-temp.mjs barrido` sin errores.
- [ ] Apuntar el resultado en `docs/OFFICE-TEMP.md` (fecha, qué se probó, qué falló).

## Fase 8 · Automatizar
- [x] Código: el cron `/api/cron/office-temp` da las altas de matrículas nuevas y borra las terminadas (con certificado, curso cerrado o matrícula terminada o cancelada). Diario en Vercel (`vercel.json`).
- [ ] Variables en Vercel: `MS_TENANT_ID`, `MS_CLIENT_ID`, `MS_CLIENT_SECRET` (la escribe el responsable), `OFFICE_TEMP_SKU=O365_BUSINESS_ESSENTIALS`. El resto tiene valores por defecto.
- [ ] Opcional, para no esperar un día: variable de repositorio `OFFICE_TEMP_WORKER_ENABLED=true` (`.github/workflows/office-temp.yml`, cada hora; usa `SITE_URL` y `CRON_SECRET`).
- [ ] Programar `scripts/onedrive-cuota.ps1` una vez al día.

## Fase 9 · Legal y cierre
- [ ] Completar con datos reales la fila de Microsoft en `src/legal/privacidad.html` (garantías de transferencia) y revisar el consentimiento de menores (TECH-036). Solo con datos verificados por una persona.
- [ ] Actualizar `CHANGELOG.md`, `docs/TECH-DEBT.md` y este documento.
- [ ] `npm run check`, commit convencional y push a la rama. La fusión la decide el responsable.

## Datos recogidos (sin secretos)
| Dato | Valor |
|---|---|
| Tenant ID | `e37193f7-833d-45ae-ade4-a439d489cf60` |
| Client ID de la aplicación | `db312cb6-988b-4286-a7be-4aa40f980bf5` (objeto `3e1dbbdc-47f5-4159-8bb6-75983296eb8d`) |
| `OFFICE_TEMP_SKU` | `O365_BUSINESS_ESSENTIALS` (skuId `3b555118-da6a-4418-894f-7df1e2096870`); contiene `EXCHANGE_S_STANDARD`, `SHAREPOINTSTANDARD`, `SHAREPOINTWAC` y `TEAMS1` (comprobado con la aplicación, 2026-12-15) |
| Licencias libres (fecha) | Business Basic (subvención ONG): 294 de 300 (2026-12-15). Según las condiciones del programa no son para alumnos; uso asumido por el responsable. |
| URL de administración de SharePoint | |
| ¿MFA para alumnos? | Valores predeterminados de seguridad activos (se mantienen): registro de MFA posponible 14 días; explicado en el PDF |
| Proveedor de correo | Gmail de la plataforma (`GMAIL_SENDER`) |

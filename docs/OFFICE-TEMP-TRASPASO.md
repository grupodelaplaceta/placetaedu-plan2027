# Traspaso: puesta en marcha de las cuentas temporales de Office
Documento para continuar el trabajo en una sesión local con acceso al ordenador del responsable. Rama: `claude/inspiring-volta-0qauj1` (sin fusionar). Guía técnica completa: `docs/OFFICE-TEMP.md`.

## Instrucciones para el asistente de la sesión local
Copia esto como primer mensaje del chat local:

> Trabaja en el repositorio PlacetaEDU, rama `claude/inspiring-volta-0qauj1`. Lee `AGENTS.md`, `docs/OFFICE-TEMP.md` y `docs/OFFICE-TEMP-TRASPASO.md` y sigue las fases de este último en orden. Usa mi ordenador y el navegador para el centro de administración de Microsoft 365, Entra ID y SharePoint. Cuando haga falta iniciar sesión, registrarse, aprobar MFA o introducir una clave, para y espérame: nunca me pidas contraseñas ni secretos por el chat, los escribo yo en el navegador o en el gestor de secretos. Antes de cada cambio en el tenant o en la base de datos, dime qué vas a cambiar y espera mi «sí». Marca cada casilla al terminarla y apunta los valores no secretos (ids, nombres de SKU) en la sección «Datos recogidos».

## Qué está hecho (no repetir)
- Código: `server/office-temp/` (Graph, reglas, Supabase, configuración, CLI), `scripts/pdf.mjs` → `dotacionOfficePdf`, `scripts/onedrive-cuota.ps1`.
- Migración `supabase/migrations/0003_office_temp.sql` y su reversión. **Sin aplicar.**
- Pruebas: `npm run check` → 50/50 (16 del módulo, con dobles de Microsoft y de la BD).
- Política de privacidad con la fila de Microsoft y garantías **PENDIENTE**.

## Decisiones ya tomadas
| Tema | Decisión |
|---|---|
| Correo (Exchange/Outlook) | Desactivado (`OFFICE_TEMP_DISABLED_PLANS=EXCHANGE_S_STANDARD`) |
| OneDrive | Activo, **100 MB** por alumno, sin compartir (Office en la web lo necesita para guardar) |
| Cuentas | `nombre.apellido@edu.laplaceta.org`, una vigente por alumno, contraseña temporal con cambio obligatorio |
| Baja | Al emitir certificado, terminar o cancelar la matrícula o cerrar el curso; se purga de la papelera |
| Entrega de credenciales | PDF + correo al correo personal (la contraseña no se guarda) |

## Reglas que no se saltan (AGENTS.md)
- Nada de secretos en el repositorio, en el chat ni en registros.
- No aplicar migraciones, no desplegar, no fusionar a `main` ni cambiar producción sin aprobación explícita del responsable.
- No añadir dependencias sin verificar existencia, mantenimiento y licencia.
- No quitar marcadores PENDIENTE de los textos legales sin datos reales verificados por una persona.
- No inventar precios, cupos de licencias ni datos fiscales.

## Fase 1 · Microsoft 365 para ONG (navegador, cuenta de administración)
- [ ] **PAUSA:** el responsable inicia sesión en admin.microsoft.com con su cuenta de administración global.
- [ ] Facturación → Productos: anotar qué licencias hay, cuántas libres y el `skuPartNumber` de la que se usará (p. ej. Business Basic = `O365_BUSINESS_ESSENTIALS`).
- [ ] Confirmar en las condiciones vigentes del programa para ONG que esas licencias pueden darse a estudiantes que no son personal ni voluntariado. Si no está claro, parar y consultarlo antes de seguir.

## Fase 2 · Dominio edu.laplaceta.org
- [ ] Configuración → Dominios → Agregar dominio → `edu.laplaceta.org`.
- [ ] **PAUSA:** crear en el DNS de `laplaceta.org` el TXT de verificación que indique Microsoft (el responsable entra en su proveedor DNS). Sin MX: no hay correo.
- [ ] Verificar el dominio en Microsoft.

## Fase 3 · Entra ID (entra.microsoft.com)
- [ ] Unidad administrativa **«PlacetaEDU dotaciones»**, de administración restringida, pertenencia dinámica `user.userPrincipalName -endsWith "@edu.laplaceta.org"`.
- [ ] Registro de aplicación **«PlacetaEDU Office temporal»**, un solo inquilino, sin redirección. Anotar `Tenant ID` y `Client ID`.
- [ ] Permisos de aplicación de Microsoft Graph: `User.ReadWrite.All`, `LicenseAssignment.ReadWrite.All`, `User.DeleteRestore.All` → **conceder consentimiento de administrador** (pedir «sí» antes).
- [ ] Mejor opción de mínimo privilegio, si funciona: asignar a la aplicación los roles Administrador de usuarios y Administrador de licencias **solo en la unidad administrativa** y comprobar en la Fase 7 que el alta funciona así.
- [ ] Credencial: certificado (preferible) o secreto de cliente de 6 meses como máximo. **PAUSA:** el responsable lo copia directamente al gestor de secretos del servidor; el asistente no lo ve.
- [ ] Revisar valores predeterminados de seguridad / acceso condicional: ¿se pedirá MFA a los alumnos? Decidir con el responsable y, si se pide, añadir una línea al PDF (`scripts/pdf.mjs`, condiciones de uso).
- [ ] Restringir las cuentas de la unidad: sin roles, ocultas de la libreta de direcciones, sin acceso a Teams ni a sitios de SharePoint del Grupo.

## Fase 4 · SharePoint / OneDrive
- [ ] Anotar la URL de administración (`https://<tenant>-admin.sharepoint.com`).
- [ ] **No** bajar el límite de almacenamiento predeterminado del tenant (afectaría al personal).
- [ ] Instalar el módulo `Microsoft.Online.SharePoint.PowerShell` en el ordenador (pedir «sí»; es de Microsoft).
- [ ] Revisar que ninguna directiva de retención conserve los OneDrive de alumnos más de 30 días tras el borrado.

## Fase 5 · Base de datos (Supabase)
- [ ] Revisar `0003_office_temp.sql` con el responsable. Copia de seguridad previa.
- [ ] **Aplicar solo en un entorno de pruebas** y con «sí» explícito. Producción, más adelante y con nueva aprobación.
- [ ] Marcar un curso de prueba con `requiere_office_temp = true` y `ends_at`.

## Fase 6 · Correo (TECH-018, bloquea el envío)
- [ ] Elegir proveedor de correo transaccional con el responsable (UE, RGPD, SPF/DKIM/DMARC en el dominio remitente). Redactar un ADR en `docs/decisions/`.
- [ ] Implementar la función `correo({ para, asunto, texto, adjuntos })` y sustituir `correoNoConfigurado` en `server/office-temp/cli.mjs`. Preferir la API HTTP del proveedor con `fetch` (sin dependencias). Añadir pruebas.

## Fase 7 · Prueba de humo (entorno de pruebas)
Con las variables de `.env.example` cargadas desde el gestor de secretos (nunca en un archivo versionado):
- [ ] `node server/office-temp/cli.mjs licencias` → el SKU existe, hay licencias libres y `EXCHANGE_S_STANDARD` está en sus planes.
- [ ] Inscribir a 1 alumno de prueba y `node server/office-temp/cli.mjs alta <enrollment_id>` → llega el correo con el PDF.
- [ ] **PAUSA:** el responsable entra en office.com con esa cuenta, cambia la contraseña, crea, guarda y descarga un Word y un Excel, y comprueba que no hay Outlook.
- [ ] `./scripts/onedrive-cuota.ps1 -AdminUrl <url> -WhatIf`, luego sin `-WhatIf` (con «sí»). Comprobar 100 MB y que no se puede compartir.
- [ ] `node server/office-temp/cli.mjs baja <usuario_id> <curso_id> certificado_emitido` → la cuenta ya no existe y la licencia vuelve a estar libre.
- [ ] `node server/office-temp/cli.mjs barrido` sin errores.
- [ ] Apuntar el resultado en `docs/OFFICE-TEMP.md` (fecha, qué se probó, qué falló).

## Fase 8 · Automatizar (TECH-019, depende del despliegue TECH-017)
- [ ] Llamar a `alta` cuando una matrícula de un curso de Office pase a `active`, y a `baja` al emitir certificado o terminar o cancelar la matrícula.
- [ ] Programar `barrido` una vez al día y `scripts/onedrive-cuota.ps1` una vez al día.

## Fase 9 · Legal y cierre
- [ ] Completar con datos reales la fila de Microsoft en `src/legal/privacidad.html` (garantías de transferencia) y revisar el consentimiento de menores (TECH-021). Solo con datos verificados por una persona.
- [ ] Actualizar `CHANGELOG.md`, `docs/TECH-DEBT.md` y este documento.
- [ ] `npm run check`, commit convencional y push a la rama. La fusión la decide el responsable.

## Datos recogidos (sin secretos)
| Dato | Valor |
|---|---|
| Tenant ID | |
| Client ID de la aplicación | |
| `OFFICE_TEMP_SKU` | |
| Licencias libres (fecha) | |
| URL de administración de SharePoint | |
| ¿MFA para alumnos? | |
| Proveedor de correo | |

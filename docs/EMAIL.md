# Correo con la API de Gmail
Estado: base completa y probada con simulaciones (103 pruebas). **No se ha probado contra Gmail real**: faltan tus credenciales y un envío de prueba (TECH-022).

## Qué envía
| Correo | Cuándo | Prioridad | Adjunto |
|---|---|---|---|
| Certificado | Al emitirse (`issue_certificate`) | 1 · urgente | PDF firmado por Mikel Alegre Marcos, presidente de Grupo de La Placeta |
| Alta en Cisco Networking Academy | Cuando un administrador la registra (`staff_cisco_update` con `active`) | 1 · urgente | — |
| Notas finales de módulo | Automáticas al completar el módulo, o manuales cuando las publica el instructor (`set_module_grade`), según `courses.grading_mode` | 2 · normal | — |
| Recordatorio de inactividad | Cada 10 días sin actividad en un curso activo, hasta 3 veces | 3 · aplazable | — |
Todos llevan versión HTML de marca (colores planos, tablas, móvil, siempre modo claro) y versión de texto. Vista previa en el panel de administración (sección Correos) y en `dist/ejemplo/correos/`.

## Tope de 2.000 al día y aplazamiento
La cola es la tabla `email_outbox`. En cada ejecución `claim_email_batch` reserva los correos que caben en una **ventana de 24 horas**: nunca más de `EMAIL_DAILY_LIMIT` (máximo 2000). Salen primero los urgentes y después los normales; los recordatorios solo usan lo que queda tras reservar `EMAIL_RESERVE_URGENT` (400 por defecto) para urgentes. Lo que no cabe **se queda en cola y sale otro día**. Si Gmail responde que se ha agotado el cupo, el proceso se detiene y devuelve lo pendiente a la cola (reintento a las 6 h). Los fallos transitorios se reintentan hasta 5 veces con espera creciente.

## Credenciales (las pones tú en el entorno)
`GMAIL_CLIENT_ID`, `GMAIL_CLIENT_SECRET`, `GMAIL_REFRESH_TOKEN`, `GMAIL_SENDER` (por ejemplo `PlacetaEDU <correo@tudominio>`; debe ser la cuenta autorizada o un alias suyo). Además: `PUBLIC_SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (solo servidor, solo para este proceso), `PUBLIC_SITE_URL`, `CRON_SECRET` y `EMAIL_LINK_SECRET` (cadenas largas aleatorias). Ver `.env.example`.

Cómo obtener el token de refresco: en Google Cloud, activa la API de Gmail, crea un cliente OAuth de tipo aplicación web, configura la pantalla de consentimiento con el ámbito `gmail.send` y autoriza la cuenta emisora con el OAuth 2.0 Playground (usando tus propias credenciales). En Google Workspace, una pantalla de consentimiento **interna** evita que el token caduque a los 7 días, como ocurre en modo de pruebas. Los límites reales dependen del tipo de cuenta (Workspace admite 2.000 al día; una cuenta gratuita, menos): ajusta `EMAIL_DAILY_LIMIT`.

## Cómo se ejecuta
`GET` o `POST /api/cron/email` con `Authorization: Bearer $CRON_SECRET`: genera los recordatorios pendientes, reserva un lote (40 por ejecución, con pausa entre envíos por el límite de ritmo de Gmail) y envía. Dos opciones para programarlo: Vercel Cron (Pro) o el workflow `.github/workflows/email-worker.yml` (cada 15 minutos; se activa con la variable `EMAIL_WORKER_ENABLED`). Con 40 por ejecución y 15 minutos de intervalo caben 3.840 al día: más que el tope.

## Recordatorios y baja
Se envían a quien tiene un curso activo (`enrollments.status = 'active'`), cuenta activa y recordatorios no desactivados, tras `REMINDER_DAYS` días sin actividad y como máximo `REMINDER_MAX` veces; cualquier actividad reinicia la cuenta. Llevan enlace y cabeceras de baja (`List-Unsubscribe` con *One-Click*): `GET /api/email/baja` solo muestra la confirmación (los escáneres de correo abren enlaces) y el `POST` aplica la baja. La persona puede reactivarlos (`profiles.email_reminders`). Los correos de certificado, Cisco y notas no se pueden desactivar: son del servicio.
Privacidad: sin píxeles de seguimiento ni enlaces con rastreo.

## Certificados en PDF
Firma de Mikel Alegre Marcos y cargo; lo de Cisco (texto y logo) solo en cursos Cisco; sin marca de muestra. Si el grupo es de un convenio con logo, el PDF lleva el logo de la entidad arriba y «Realizado en colaboración con …»; el centro y su logo se guardan al emitir, así que no cambian si luego se edita el convenio. La firma está en `assets/pdf/firma.png` (privado): no se copia a `dist/` y las muestras públicas salen sin firma.

## Logos de los centros
Se suben al crear el convenio (PNG o JPEG, hasta 1 MB, entre 64 y 4.000 px, sin CMYK ni proporciones extremas). Se valida el contenido real, no la extensión (`src/js/logos.js`), y el bucket privado `center-logos` aplica el mismo límite y tipos. Solo administración o el instructor del grupo pueden subirlos.

## Pendiente
Entregabilidad (SPF, DKIM, DMARC del dominio emisor; TECH-021) · prueba real con Gmail (TECH-022) · pantalla de consentimiento y caducidad del token (TECH-023) · subida real de logos a Supabase Storage desde el panel con sesión (TECH-024) · correo de errores de alta Cisco, si se quiere.

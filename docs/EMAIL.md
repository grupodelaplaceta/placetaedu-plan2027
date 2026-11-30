# Correo con la API de Gmail
Estado: cola probada de punta a punta contra un PostgreSQL desechable y envío probado con respuestas simuladas. **No se ha probado contra Gmail real**: faltan las credenciales y un envío de prueba (TECH-022). `0010_correo.sql` está propuesta, pendiente de aprobación.

## Qué envía
| Correo | Cuándo | Prioridad | Adjunto |
|---|---|---|---|
| Certificado | Al emitirse (`issue_certificate`) | 1 · urgente | PDF firmado por Mikel Alegre Marcos, presidente de Grupo de La Placeta |
| Alta en Cisco Networking Academy | Cuando un administrador la registra (`staff_cisco_update` con `active`) | 1 · urgente | — |
| Notas finales de módulo | Automáticas al completar el módulo, o manuales cuando las publica el instructor (`set_module_grade`), según `courses.grading_mode` | 2 · normal | — |
| Aviso del campus (`0024`) | Con cada aviso nuevo (comunicados, PostBecas, matrículas, certificado revocado, Cisco en trámite o con error) | 2 · normal | — |
| Matrícula confirmada (`0025`) | Al activarse una matrícula | 2 | — |
| Calificación final (`0025`) | Cuando todo lo evaluable tiene nota y no hay exámenes por revisar | 2 | — |
| Boletín de cursos nuevos (`0025`, promocional) | Máximo uno al mes, con 3 o más cursos nuevos, solo a quien activó las novedades | 3 | — |
| Mensaje manual (`0025`) | Administración → Correos: persona, instructores, curso, centro o todos (máximo 500) | 2 (3 si es promocional) | — |
| Recordatorio de inactividad | Cada 10 días sin actividad en un curso activo, hasta 3 veces | 3 · aplazable | — |
Todos llevan versión HTML de marca (colores planos, tablas, móvil, siempre modo claro) y versión de texto. Vista previa en el panel de administración (sección Correos) y en `dist/ejemplo/correos/`.

**Ojo:** nada llama todavía a `issue_certificate` desde la web: el certificado y su correo solo se generan si el servidor o un administrador ejecutan esa función.

## Tope de 2.000 al día y aplazamiento
La cola es la tabla `email_outbox`. En cada ejecución `claim_email_batch` reserva los correos que caben en una **ventana de 24 horas**: nunca más de `EMAIL_DAILY_LIMIT` (máximo 2000). Salen primero los urgentes y después los normales; los recordatorios solo usan lo que queda tras reservar `EMAIL_RESERVE_URGENT` (400 por defecto) para urgentes. Lo que no cabe **se queda en cola y sale otro día**. Si Gmail responde que se ha agotado el cupo, el proceso se detiene y devuelve lo pendiente a la cola (reintento a las 6 h). Los fallos transitorios se reintentan hasta 5 veces con espera creciente.

## Credenciales (las pones tú en el entorno)
`GMAIL_CLIENT_ID`, `GMAIL_CLIENT_SECRET`, `GMAIL_REFRESH_TOKEN`, `GMAIL_SENDER` (por ejemplo `PlacetaEDU <correo@tudominio>`; debe ser la cuenta autorizada o un alias suyo). Además: `PUBLIC_SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (solo servidor, solo para este proceso), `PUBLIC_SITE_URL`, `CRON_SECRET` y `EMAIL_LINK_SECRET` (cadenas largas aleatorias). Ver `.env.example`.

## Conectar la cuenta (en tu ordenador)
1. En Google Cloud, crea un proyecto y activa la **Gmail API**.
2. Configura la pantalla de consentimiento con el ámbito `gmail.send`. En Google Workspace elige uso **interno**. Si es externa, publícala «En producción»: en modo «Pruebas» el token de refresco caduca a los 7 días (Google puede pedir verificación de la aplicación).
3. Crea un cliente OAuth de tipo **Aplicación de escritorio**.
4. Copia `.env.example` a `.env.local`, deja solo las variables de correo que vayas a usar y escribe `GMAIL_CLIENT_ID`, `GMAIL_CLIENT_SECRET` y `GMAIL_SENDER`.
5. `npm run gmail:conectar`: abre la dirección que muestra y autoriza la cuenta emisora. El token se guarda en `.env.local`, junto con `CRON_SECRET` y `EMAIL_LINK_SECRET` si estaban vacíos. Requiere Node 22.9 o posterior.
6. `npm run gmail:probar` comprueba las credenciales sin enviar. `npm run gmail:probar -- --a tu@correo` envía los cuatro correos con datos ficticios y asunto `[PRUEBA]` (certificado marcado como muestra y sin firma).
7. Copia las variables en el entorno del servidor (panel de Vercel). No subas `.env.local` ni pegues su contenido en chats.

Las imágenes de los correos salen de `PUBLIC_SITE_URL`: hasta que el sitio esté publicado no se verán. Los límites reales dependen del tipo de cuenta (una cuenta gratuita admite menos que Workspace): ajusta `EMAIL_DAILY_LIMIT`.

## Fallos
- Cupo de Gmail agotado: se detiene y lo pendiente se reintenta a las 6 h.
- Credenciales o permisos rechazados (401/403 que no sean de cupo): se detiene, no se descarta ningún correo y se reintenta a la hora.
- Tiempo de ejecución (`EMAIL_BUDGET_MS`, 45 s): lo pendiente sale en la siguiente ejecución.
- Si un correo sale pero no se puede anotar como enviado, se detiene; a los 15 minutos vuelve a la cola y **podría llegar repetido**. Lo mismo puede ocurrir si se corta la conexión después de que Gmail lo acepte.

## Cómo se ejecuta
- Al entrar en el campus o avanzar, y al enviar un aviso desde administración: `POST /api/cron/email` con la sesión (solo desde el propio sitio).
- Una vez al día por Vercel Cron (05:30 UTC).
- Administración → «Enviar aviso» → **Enviar correos pendientes** muestra el resultado y el motivo del fallo.
- En base compartida no hace falta `SUPABASE_SERVICE_ROLE_KEY`.

`GET` o `POST /api/cron/email` con `Authorization: Bearer $CRON_SECRET`: genera los recordatorios pendientes, reserva un lote (40 por ejecución, con pausa entre envíos por el límite de ritmo de Gmail) y envía. Dos opciones para programarlo: Vercel Cron (Pro) o el workflow `.github/workflows/email-worker.yml` (cada 15 minutos; se activa con la variable `EMAIL_WORKER_ENABLED`). Con 40 por ejecución y 15 minutos de intervalo caben 3.840 al día: más que el tope.

## Recordatorios y baja
Se envían a quien tiene un curso activo (`enrollments.status = 'active'`), cuenta activa y recordatorios no desactivados, tras `REMINDER_DAYS` días sin actividad y como máximo `REMINDER_MAX` veces; cualquier actividad reinicia la cuenta. Con `0010`, un recordatorio en cola se cancela si la persona se da de baja, deja el curso o vuelve a entrar. Llevan enlace y cabeceras de baja (`List-Unsubscribe` con *One-Click*): `GET /api/email/baja` solo muestra la confirmación (los escáneres de correo abren enlaces) y el `POST` aplica la baja. La persona puede reactivarlos (`profiles.email_reminders`). Los correos de certificado, Cisco y notas no se pueden desactivar: son del servicio.
Privacidad: sin píxeles de seguimiento ni enlaces con rastreo.

## Certificados en PDF
Firma de Mikel Alegre Marcos y cargo; lo de Cisco (texto y logo) solo en cursos Cisco; sin marca de muestra. Si el grupo es de un convenio con logo, el PDF lleva el logo de la entidad arriba y «Realizado en colaboración con …»; el centro y su logo se guardan al emitir, así que no cambian si luego se edita el convenio. La firma está en `assets/pdf/firma.png` (privado): no se copia a `dist/` y las muestras públicas salen sin firma.

## Logos de los centros
Se suben al crear el convenio (PNG o JPEG, hasta 1 MB, entre 64 y 4.000 px, sin CMYK ni proporciones extremas). Se valida el contenido real, no la extensión (`src/js/logos.js`), y el bucket privado `center-logos` aplica el mismo límite y tipos. Solo administración o el instructor del grupo pueden subirlos.

## Pendiente
Entregabilidad (SPF, DKIM, DMARC del dominio emisor; TECH-021) · prueba real con Gmail (TECH-022) · pantalla de consentimiento y caducidad del token (TECH-023) · subida real de logos a Supabase Storage desde el panel con sesión (TECH-024) · correo de errores de alta Cisco, si se quiere.

## Promociones y legalidad (borrador, revisar con una persona responsable)
- Consentimiento previo y opcional: casilla desmarcada en el registro, pregunta única en «Mis cursos» a quien no ha decidido y cambio en Campus → Avisos; fecha guardada y auditada. Baja en cada correo (un clic) y en el campus.
- Asunto con «Publicidad» y remitente identificado. Fijar `EMAIL_LEGAL_IDENTITY` con nombre, NIF y domicilio verificados.
- Los mensajes «de servicio» no deben contener publicidad. A los centros solo se les escribe a su correo de contacto con mensajes de servicio.
- Pendiente: comprobar el consentimiento de menores de 14 años (hoy solo se advierte).

## Apariencia
Modo claro y oscuro (Apple Mail, Outlook y otros; Gmail aplica su propia inversión). Plus Jakarta Sans y Sora se cargan desde `/fonts/` donde el programa lo permite; si no, Arial.

El boletín destaca el primer curso y coloca el resto de dos en dos (apilados en móvil). Incluye la miniatura de cada curso desde `/img/miniaturas/<slug>.png`; si falta, se sirve `generica.png`. Para un curso nuevo del catálogo: `npm run build && python3 scripts/miniaturas.py`.

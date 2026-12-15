# Changelog
Formato [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y versionado semántico.

## [Sin publicar]

- **Cuentas temporales de Office** (`0033_office_temp.sql`, propuesta): en los cursos con `requiere_office_temp`, cada persona matriculada recibe una cuenta `@edu.laplaceta.org` de Microsoft 365 con Office web, sin correo ni Teams y con OneDrive de 100 MB sin compartir. Le llega por correo con un PDF (usuario, contraseña inicial y aviso de borrado); la contraseña no se guarda. La cuenta se borra al emitirse el certificado, al terminar o cancelarse la matrícula o al cierre del curso (`courses.ends_at`). Cron diario `/api/cron/office-temp`, flujo horario opcional `.github/workflows/office-temp.yml` y herramienta `scripts/office-temp.mjs`. Base compartida: `supabase/compartida/actualizar-0033.sql` (o `actualizar-todo.sql`). Guía en `docs/OFFICE-TEMP.md` y estado de la configuración de Microsoft en `docs/OFFICE-TEMP-TRASPASO.md`.
- Microsoft Graph: una credencial rechazada al pedir el token falla al momento como `invalid_client`, sin reintentos.
- Fila de Microsoft en la política de privacidad, con garantías PENDIENTE.

- **Fase 1 de nuevos microcursos** (borrador pendiente de revisión pedagógica; ver `docs/decisions/0009-fase1-microcursos-m1-m2-m4.md`): `verificar-antes-de-compartir` (VER-01), `contrasenas-y-doble-verificacion` (CTR-01, con el laboratorio existente LAB-CIB-02) e `ia-generativa-pedir-bien-revisar-mejor` (IAG-01). Cada uno: 3 módulos corregidos automáticamente y examen final (banco de 30, se muestran 10, 2 intentos), pesos 25/25/25/25. Convocatoria 1: 15 plazas, inscripción hasta el 01-02-2027, PostBeca de 100 Pz como máximo por persona (25 Pz por cada una de las 4 partes aprobadas). Contenido en `supabase/contenidos/`; hay que aplicar los seeds y crear el fondo de cada convocatoria desde administración.
- **Curso «Placeta One para la administración»** (`placeta-one-administracion`, ONE-01): curso por convenio, solo con código de inscripción, de 5 módulos con tests y examen final de 20 preguntas. Nace como borrador (campo `interno`) y administración lo publica tras revisarlo. Sale en el catálogo de la web y en el del campus («Cursos con código de inscripción»), pero solo se entra con código. Convocatoria 1 con 7 plazas y PostBeca de 227 Pz por completar el curso. Contenido en `supabase/contenidos/`; requiere crear un grupo con su código desde administración.
- PostBeca: PlacetaEDU deja de impedir que cobre la persona que firma ante Placeta One (`RESPONSABLE_DIP`); si el banco lo rechaza, se muestra su respuesta.
- **PostBeca para todas las matrículas** (`0032_pagos_para_todos.sql`, propuesta): los pagos automáticos ya no se saltan la matrícula de la cuenta administradora que los activó; cobran todas las personas. Único límite que queda: la persona que firma ante Placeta One (`RESPONSABLE_DIP`) no puede ser beneficiaria del banco. El cobro manual desde el panel no cambia.
- PostBeca: al pulsar **Sincronizar** en una matrícula que no entra en los pagos, administración ve el motivo concreto (pagos desactivados, es la cuenta que los activó, fondo puesto en el curso base y no en la convocatoria, fondo compartido, sin PlacetaID, sin cuenta elegida…) en lugar de «No hay nada que hacer» (`0031_postbeca_motivo.sql`, solo lectura). Diagnóstico para la base compartida: `supabase/compartida/diagnostico-postbeca.sql`.
- **Certificado automático** (`0030_certificado_y_pagos.sql`, propuesta, ADR 0008): se emite en el momento en que se supera el curso (cuestionario, laboratorio o examen) y llega por correo; un barrido en el cron de correos recoge los pendientes. El curso muestra «¡Curso superado!» con el código y los enlaces.
- **Curso en solo lectura** con el certificado vigente: se puede repasar todo, pero el servidor ya no admite cuestionarios, laboratorios, examen ni marcas de unidad (`P0003`, 409 en `/api/laboratorio`). Soporte y Cisco siguen abiertos; revocar el certificado reabre el curso.
- **PostBeca al momento**: la plaza se apunta en la PostBeca al matricularse (con su fondo y máximo) y se confirma en Placeta One enseguida; cada módulo aprobado se paga en ese instante en lugar del viernes siguiente, con aviso de cada pago. Los pagos programados de antes se cancelan y se pagan ya. SQL: `supabase/aplicar-0030.sql` (public) y `supabase/compartida/actualizar-0030.sql` (o `actualizar-todo.sql`).
- Contenidos: la teoría cubre todo lo que se pregunta (dominio real de un enlace, mensajes legítimos, revisar permisos, por qué actualizar, copia desconectada, ejemplo de SI). Al volver a aplicar los contenidos, las convocatorias ya creadas reciben la teoría nueva; lo evaluable no cambia.
- SQL listo para Supabase: `supabase/aplicar-0027-0029.sql` (esquema public, todo o nada) y, para la base compartida, `actualizar-0027`/`0028`/`0029`, `actualizar-todo.sql` hasta 0029 y `actualizar-contenidos.sql`.
- **PostBeca solo con PlacetaID**: sin PlacetaID vinculado (o sin entrar con él) no se muestran importes ni condiciones de PostBeca en el campus, en los contenidos ni en la web pública; en su lugar, la invitación «¿Formas parte de Grupo de La Placeta? Podrías ganar Placetas» con el aviso legal y enlace a Condiciones de uso, apartado 4. El menú pasa a «PlacetaID». Los vouchers ya ganados se siguen mostrando a su titular.
- Interfaz: en el curso, la invitación, Cisco opcional y Soporte van en una fila bajo el contenido; tablas de teoría ajustadas al ancho; los cursos propios con Cisco opcional se etiquetan «Incluye Cisco».
- **Soporte al estudiante** (`0029_soporte_cisco.sql`, propuesta, ADR 0007): chat por curso; administración responde desde Administración → **Soporte** (aviso en el campus y por correo) y recibe un correo si un mensaje lleva más de 24 h sin respuesta.
- **Cisco a petición**: en las convocatorias con Cisco incluido, la persona solicita el alta (correo registrado y nombre legal confirmados); administración recibe un correo, la da de alta en NetAcad con ese correo y el sistema envía las instrucciones de acceso (con indicaciones opcionales).
- Nuevo **Curso 01 · Ciberseguridad y protección de datos** (15 h, 5 módulos): 5 actividades, laboratorios interactivos LAB-CIB-01/02/03 corregidos en el servidor (claves solo en el servidor), examen final de 20 preguntas; PostBeca 300 Pz (100 + 200 por «Conciencia digital» de Cisco); convocatoria 1 con 10 plazas. Fuentes: INCIBE, AEPD, EUR-Lex y BOE.
- Corrección: las tablas nuevas de 0027 y 0028 referenciaban `auth.users`; desde 0011 las cuentas están en `public.users`.
- **Convocatorias** (`0028_curso_excel.sql`, propuesta, ADR 0006): cada edición de un curso es una copia publicada con sus plazas, fecha límite de inscripción y fondo de PostBeca; matrículas, notas y certificados no se mezclan. Administración → **Convocatorias** para crearlas, ampliar plazas o cerrar la inscripción.
- Nuevo microcurso **Cómo crear presupuestos en Excel** (EXC-01): 4 módulos, ejercicios autocorregidos (10/15/15), laboratorio LAB-EXC-01 (40) y test final (20); PostBeca de 100 Pz; convocatoria 1 con 10 plazas. Fuentes (Microsoft Support y LibreOffice) enlazadas con autoría y avisos de marcas. Se retiran (archivan) los 11 cursos anteriores.
- **LAB-EXC-01 corregido en el servidor** (`/api/laboratorio`): recalcula el libro .xlsx, exige fórmulas que respondan a cambios de datos, rúbrica de 100 puntos con comentarios, mejor nota, 20 entregas al día y detección de archivos copiados. Plantilla en `/descargas/LAB-EXC-01_plantilla.xlsx`.
- Despliegue: las 6 rutas de `/api/auth/*` se sirven desde una sola función (`api/auth.mjs` + reescritura) para caber en el límite de 12 funciones del plan Hobby de Vercel. Las URLs no cambian. Test que impide volver a superar el límite.
- Catálogo y portada: portadas más bajas en móvil (menos scroll), contraste AA en la etiqueta de cuestionario y encabezados en orden.
- Administración → **Curso con IA** (sistema DEVAI): se describe el curso en un prompt y se genera teoría, vídeo (guion), diagramas, laboratorios, cuestionarios y examen. Validación estricta, vista previa y guardado como **borrador** (nunca publica). También admite pegar JSON de otra IA. Requiere `ANTHROPIC_API_KEY` y `0027_cursos_ia.sql` (propuesta, sin aplicar ni probar en Postgres).
- Pantalla del curso en el campus: índice a la izquierda con unidad actual y completadas, cabecera con progreso, botones Anterior y Siguiente (la pantalla vuelve arriba al cambiar de unidad) y, en móvil, la unidad antes que el índice. Cuestionarios en tarjetas.
- PostBeca en cualquier curso con fondo, no solo en los de Placeta Joven. Los de Placeta Joven se cobran **solo** en la cuenta Joven, que se elige aparte. Requiere `0026_cuenta_joven.sql` (propuesta, sin aplicar) y la actualización `0101` de Placeta One.
- Acceso de revisión de Google Play: mantener 10 s el botón de PlacetaID en la app (cerrado salvo `REVISION_HASTA`).
- Identificador de la app: `org.laplaceta.org` (exigido por Play Console).
- App 26.27.1 (antes 1.1.0, sin publicar): API 36, AAB para Google Play sin autoactualización, control de versión en la web, acceso con aspecto de app, página de eliminación de cuenta y textos legales ampliados.
- App Android `org.laplaceta.edu` 1.0.0: icono, pantalla de inicio, modo sin conexión, actualizaciones verificadas y acceso con Google por el navegador (`docs/ANDROID.md`).
- Correos con modo oscuro y tipografías de marca; matrícula, calificación final, boletín mensual con consentimiento (registro, campus y avisos) y envío manual desde administración. El boletín muestra las miniaturas de los cursos. `0025_correos.sql` propuesta, sin aplicar.
- PlacetaID v27: el retorno trae un código que el servidor canjea (nueva variable `PLACETAID_CLIENT_SECRET`). La elección de cuenta usa el comprobante de identidad de PlacetaID en el selector de Placeta One.
- Los avisos del campus se envían también por correo (plantilla propia, envío al usar el campus y a diario) y cada persona puede quitarlos de su historial. `0024_avisos_correo.sql` propuesta, sin aplicar.
- El retorno de PlacetaID indica por qué falla (y registra solo los nombres de los parámetros).
- CSP: se permite el manifiesto propio (`manifest-src 'self'`).
- PostBecas automáticas: reserva del máximo al empezar, pago de lo aprobado el viernes siguiente, resto al acabar y baja tras cancelación y 60 días sin actividad. Sustituye asignar y pagar a mano. `0023_pagos_automaticos.sql` propuesta, sin aplicar.
- Ante Placeta One firma siempre `RESPONSABLE_DIP`; administración ya no necesita PlacetaID propio para asignar o pagar. `0022_responsable.sql` propuesta, sin aplicar.
- Cisco deja de contar suelto: parte propia hasta 300 Pz y 200 Pz más si el curso incluye Cisco (máximo 500 Pz). `0021_cisco_incluido.sql` propuesta, sin aplicar.
- Pantallas de carga al entrar y al salir a Google o PlacetaID, indicador en cada sección y en los botones en espera.
- Liquidación automática de PostBecas los viernes, activable por administración; avisos y resumen con máximo y recibido. `0020_liquidacion_viernes.sql` propuesta, sin aplicar.
- Corregido: se asignaba el curso entero aunque el fondo pagara al asignar; ahora solo lo aprobado y se anota el autopago (`0019_autopago_postbeca.sql`, propuesta). Acceso por la pasarela de PlacetaID v27; el selector admite la dirección por defecto de Placeta One; el aviso de PlacetaID no se repite al recargar.
- Voucher de 30 días para reclamar la PostBeca si no hay DIP vinculado. `0018_vouchers_postbeca.sql` propuesta, sin aplicar.
- PostBecas en dos pasos (asignar y pagar) y tipo de curso: Microcurso, Curso o Programa. `0017_asignacion_postbeca.sql` propuesta, sin aplicar.
- La PostBeca se paga por módulos y examen final aprobados (máximo 300 Pz por curso) y 200 Pz por curso Cisco confirmado. `0016_postbeca_modulos.sql` propuesta, sin aplicar.
- Cada curso de Placeta Joven guarda su fondo PostBecas y un importe habitual; los pagos lo usan. `0015_fondos_curso.sql` propuesta, sin aplicar.
- PlacetaID: vincular el DIP y entrar en la misma cuenta. Elección de cuenta con Placeta One. Pago de PostBecas desde el panel y marca manual de Placeta Joven. `0014_postbecas.sql` propuesta, sin aplicar; `actualizar-todo.sql` para instalaciones existentes. Ver `docs/POSTBECAS.md`.
- Campus en móvil con aspecto de aplicación (barra inferior y hoja «Más») e instalable en la pantalla de inicio (manifiesto, sin modo sin conexión).
- Móvil: menú del campus compacto, tablas apiladas, controles táctiles mayores; corregidos los iconos gigantes del menú de la demo. Iconos de Placeta Joven en oscuro y etiqueta «Gratis con Placeta Joven y con PostBeca» con logotipo más pequeño.
- Sello del pie en inversa; miniaturas de Placeta Joven sobre una roseta verde; NIF G27566900 y correo junta@laplaceta.org en los textos legales (siguen en borrador).
- Iconos redibujados (un icono distinto por curso, relleno suave) e iconos en el menú del campus.
- Centros adscritos e instructores por centro o por curso, gestionados desde el panel. `0013_centros.sql` propuesta, sin aplicar.
- Cursos exclusivos de Placeta Joven con miniaturas en sus colores y su logotipo como marca en el campus, marcados como gratuitos con Postbeca. El abono de Placetas no está implementado.
- Panel de administración en el campus con verificación en dos pasos propia (TOTP). `0012_admin_mfa.sql` propuesta, sin aplicar.
- El campus con cuentas adopta el diseño de la demostración: menú lateral, tarjetas con portada, avisos y tabla de certificados.
### Base compartida (propuesta)
- Instalación en el esquema `placetaedu` con roles limitados, sin `service_role`. Ver `docs/BASE-COMPARTIDA.md`.
### Acceso propio (propuesta)
- Acceso con Google sin Supabase Auth, sesión en cookie y registro con nombre, apellidos y fecha de nacimiento. `0011_acceso_propio.sql` sin aprobar ni aplicar.
### Correo (Gmail)
- `npm run gmail:conectar` y `npm run gmail:probar` para conectar la cuenta y enviar correos de ejemplo.
- Pruebas de la cola de punta a punta en la base de datos.
- Corregido: un problema de permisos descartaba los correos; un fallo al anotar marcaba como fallido un correo enviado; un fallo al leer el logo no se reintentaba; sin límite de tiempo por ejecución.
- `0010_correo.sql` (propuesta, sin aprobar): los recordatorios vuelven a generarse tras una nueva inactividad, se cancelan si ya no proceden y el tope diario resiste ejecuciones simultáneas.
### Placeta Joven
- Componente `<placeta-cursos>`, especificación OpenAPI, página de ejemplo y `npm run serve` para probar la API en local.
### Campus autenticado
- Calendario de plazos próximos y borradores de contenido para Primeros pasos con IA y Ofimática para el día a día.
- El instructor crea el examen final de sus cursos y ve el nombre en las revisiones. `0009_editor_examenes.sql` aprobada, sin aplicar.
- Examen final en el campus y panel de instructor (alumnado, notas, revisión de intentos, grupos con código). `0008_instructor.sql` aprobada, sin aplicar.
- `campus.html`: mis cursos, alta en cursos abiertos y por código, unidades, cuestionarios, progreso, nota, avisos y certificados.
- `0007_cuestionarios.sql` (aprobada, sin aplicar): corrección en el servidor, 5 intentos al día, claves inaccesibles.
- Primer curso con contenido (borrador): Seguridad digital básica, en `supabase/contenidos/`.
- Tipografías Sora y Plus Jakarta Sans (OFL) autoalojadas en la web e incrustadas en los certificados PDF.
### Seguridad
- Propuesta `0006_endurecimiento.sql` (aprobada, sin aplicar): nadie puede ponerse nota; el instructor no ve ni cambia la aportación interna ni mueve su grupo a otro curso; las cuentas suspendidas no pueden matricularse ni examinarse; aforo sin carreras.

### Corregido
- `exam_finish` fallaba siempre por un error de tipos: ningún examen podía entregarse (corregido en `0008`).
- `0001_init.sql` no se podía aplicar (`text = text[]` en `enroll_open_course` y en la política `courses_select`).
- En `0006`: se aplican las notas mínimas por actividad y examen; no se emiten certificados de cursos sin nada evaluado; los intentos caducados puntúan lo respondido a tiempo.

### Verificación
- Página pública `verificar.html` para comprobar certificados (de muestra mientras no haya Supabase).
- `npm run test:db`: migraciones y permisos probados en un PostgreSQL desechable.
### Cambiado
- Las aportaciones de las entidades dejan de mostrarse en el sitio: son donativas, a criterio de la entidad, para fines asociativos y no las paga el estudiante. Se gestionan solo en administración.
- Alta en Cisco manual por el equipo de PlacetaEDU: cola de solicitudes, registro de alta o error con aviso a la persona (`staff_cisco_update`, `cisco_queue`), vista «Equipo PlacetaEDU» en la demostración y textos de ayuda y legales actualizados.
- Configuración de despliegue en Vercel (`vercel.json`), Node 22.x, `robots.txt` cerrado hasta publicar y guía en `docs/DEPLOYMENT.md`.
- Interfaz en superficies de color sólido y sin bordes (el certificado conserva su marco).
- Las miniaturas de curso salen de una única fuente (`coverHtml`) y son idénticas en catálogo, campus, notificaciones, certificados y curso; prueba automática que lo comprueba.
- Cuestionarios rehechos: 5 preguntas, aviso si faltan respuestas, explicación de cada una, nota, repetición y unidad completada al aprobar. Examen con banco de 14 preguntas, avance y registro al salir de la pantalla.
- Cálculo de notas aislado en `src/js/calificar.js` con 8 pruebas unitarias.
- El sitio y el campus se muestran siempre en modo claro, con independencia del tema del dispositivo.

### Añadido
- Base de la API de Gmail: cliente OAuth, constructor MIME, cuatro plantillas de marca (recordatorio, certificado, alta Cisco, notas de módulo), cola con prioridades y tope diario de 2.000, recordatorios cada 10 días de inactividad con baja y migración `0005_email.sql`.
- Certificados firmados por el presidente de Grupo de La Placeta, con logo y aviso de la entidad en cursos por convenio (subida de logos validada: PNG o JPEG, 1 MB). La referencia a Cisco solo aparece en cursos Cisco.
- Páginas de detalle de cada curso (temario, objetivos, evaluación, cómo apuntarse) y portadas SVG autónomas.
- API pública `/pathways` para Placeta Joven (cursos exclusivos), con CORS por lista, clave opcional, ETag y datos de Supabase o incluidos.
- Panel de administración de demostración y migración `0003_admin.sql` (MFA, auditoría inmutable, funciones `admin_*`).
- Cliente de Supabase sin dependencias con PKCE (`src/js/supabase-lite.js`), acceso con Google o PlacetaID, `supabase/seed.sql` y `config.toml`.
- Certificados PDF con tipografías de marca incrustables, textos que se ajustan al espacio y un PDF de muestra por certificado.
- Campus virtual de demostración: carrusel de cursos, calendario, notificaciones, calificaciones y entorno de curso con pantalla de carga, todos los tipos de contenido y examen final protegido.
- Migración `0002_campus.sql` (módulos, notificaciones, alta Cisco, exámenes con claves en servidor, notas ponderadas) y `docs/CAMPUS.md`.
- Diseño en colores planos (sin degradados ni sombras, con regla de lint), portadas con la roseta original del logo y logo de Cisco Networking Academy.
- Certificado de muestra en portada y generador de certificados PDF (`scripts/pdf.mjs`) con PDF de ejemplo.
- Centro de ayuda multipágina (8 páginas) y campus virtual de demostración con vistas de estudiante e instructor.
- Aportación de las entidades por convenio: donativa, interna y no pública; matrícula Cisco según tipo de curso.
- Responsable técnico y de seguridad, nivel DEVAI 2 (ADR 0002) y fuentes públicas del Grupo (`docs/LEGAL-SOURCES.md`).
- Campo `profiles.dip` para la identidad de PlacetaID.
- Sitio público: inicio comercial, catálogo con portadas, acceso provisional y páginas legales (aviso legal, privacidad, cookies, condiciones, accesibilidad).
- Generador estático, lint de seguridad y pruebas sin dependencias.
- Esquema SQL propuesto con RLS y su reversión.
- Cabeceras de seguridad (`_headers`), CI, CodeQL y Dependabot.
- Documentación y gobierno del proyecto según el Manual DEVAI.

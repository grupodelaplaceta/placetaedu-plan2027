# Campus virtual: diseño funcional
Estado: prototipo visual y funcional con datos ficticios (`src/demo/campus.html`, `src/demo/curso.html`, `src/js/campus-demo.js`) y modelo de datos propuesto (`supabase/migrations/0002_campus.sql`, sin ejecutar). La lógica real irá en el servidor (fase 2).

## Pantalla de inicio
1. **Mis cursos:** carrusel horizontal bajo el nombre. Cada tarjeta muestra portada, modalidad y origen (por ejemplo «Cisco NetAcademy» o el centro), título y progreso. El progreso se muestra en porcentaje o en unidades según `courses.progress_mode`.
2. **Tarjeta «+»:** ofrece ver el catálogo o introducir un código de inscripción. El código se canjea con `redeem_enrollment_code` y da de alta en el curso del grupo; si lo paga el centro por convenio, se avisa en notificaciones.
3. **Calendario de tareas:** entregas (`due_at`), cierres de unidad (`closes_at`) y exámenes. Origen de datos: vista `my_calendar`.
4. **Notificaciones:** estado del alta en Cisco (confirmada con sus datos, pendiente o con error), matrícula, plazos, certificados y exámenes. Origen: `notifications` y `cisco_enrollments`, escritos solo por el servidor.
5. **Calificaciones** y **Certificados** (PDF con código de verificación), más catálogo y ayuda. Desde `0030` el certificado se emite solo al superar el curso (disparadores de nota y examen, más un barrido en el cron de correos) y el curso queda en **solo lectura** para esa persona: el servidor rechaza cuestionarios, laboratorios, marcas de unidad y nuevos intentos de examen (`P0003`). Soporte y Cisco siguen abiertos; revocar el certificado reabre el curso.

## Entorno del curso
Pantalla de carga con la roseta original animada (colores planos, respeta «reducir movimiento»). A la izquierda, módulos, unidades y el examen final con su estado; a la derecha, el contenido abierto: teoría, vídeo con transcripción, imágenes con texto alternativo, cuestionarios, laboratorio con entrega y examen.

## Laboratorios corregidos automáticamente (`0028`)
Una unidad de laboratorio con `content.autocorreccion` (hoy `LAB-EXC-01`) muestra un formulario para subir un .xlsx (máximo 2 MB). `POST /api/laboratorio?actividad=<id>` comprueba la matrícula (`lab_contexto`), recalcula el libro (`api/_lib/lab/`), aplica la rúbrica y guarda el intento (`lab_registra`): mejor nota, mínimo de la actividad, 20 entregas al día y archivos copiados marcados como `copia`. No se guarda el archivo, solo su SHA-256. Plantilla y libros de prueba: `python3 scripts/lab-excel.py`.

## Laboratorios interactivos (LAB-CIB-*)
El enunciado sale de `api/_lib/lab/ciber.mjs` (`publico`) al generar los contenidos; las claves (`clave`) solo viven en el servidor. El campus envía `{ respuestas }` en JSON a `/api/laboratorio` (máximo 32 KB) y muestra la nota por criterios: explicación en lo acertado y pista en lo fallado.

## Soporte al estudiante (`0029`)
Dentro de cada curso hay un desplegable «Soporte al estudiante» con el historial y un formulario. Administración responde en Administración → Soporte; lo que espera más de 24 h se marca y se avisa por correo a cada admin.

## Cisco opcional (`0029`)
En convocatorias con Cisco incluido, el panel «Curso Cisco opcional» muestra el estado y, si faltan, el correo registrado y el nombre legal. La solicitud llega a Altas Cisco y por correo a administración.

## Convocatorias y plazas (`0028`)
El catálogo del campus muestra cada convocatoria publicada con plazas libres (`course_seats`), PostBeca y fecha límite. Completa o cerrada, no deja apuntarse; quien ya tiene plaza sigue entrando.

## Cálculo de notas
`course_grade(enrollment)`: media ponderada de las actividades evaluables (`graded`, `weight`) y del examen (mejor intento no invalidado).
- Media = Σ(nota × peso) / Σ(pesos con nota). Mientras falten notas es provisional.
- Aprobado = todas las notas presentes y media ≥ `courses.passing_grade` (nota mínima de cada curso).
- Se puede exigir además una nota mínima por actividad o por examen (`min_score`).
- La media de un grupo y los aprobados se calculan con la misma función sobre cada matrícula.

## Examen final: protecciones
Ningún control del navegador evita el fraude por sí solo. Las protecciones que cuentan son del servidor; las del navegador disuaden y dejan rastro.
| Capa | Medida |
|---|---|
| Servidor | Solo se abre con todas las unidades obligatorias completas (`exam_unlocked`) |
| Servidor | Intentos limitados y un único intento abierto (`max_attempts`, índice único) |
| Servidor | El tiempo y la nota los fija el servidor (`deadline_at`, `exam_finish`); las respuestas tardías no cuentan |
| Servidor | Banco de preguntas más amplio que el examen; selección y orden de respuestas por intento |
| Servidor | Las respuestas correctas viven en `exam_answer_keys`, sin ningún permiso para clientes |
| Servidor | Una pregunta cada vez (`exam_question`); no se entrega el examen entero |
| Servidor | Registro de eventos y revisión por el instructor (`review`: pendiente, válido, inválido); un intento inválido no cuenta |
| Navegador | Cambios de pestaña o de ventana, copiar, pegar y menú contextual se bloquean o se registran; aviso al salir |
| Navegador | Declaración de honestidad antes de empezar |
| Pendiente | Identidad reforzada (reautenticar con PlacetaID), límites por IP y dispositivo (TECH-015) |
Límite conocido: no se puede impedir que alguien use un segundo dispositivo. Para exámenes de alto valor, combinar con supervisión del centro.

## Cisco: alta manual por el equipo
La alta en Cisco Networking Academy **la tramita a mano el equipo de PlacetaEDU** (rol `admin`); no hay integración automática con Cisco.
1. Al matricularse en un curso Cisco, un disparador crea la solicitud (`cisco_enrollments`, estado `pending`) y avisa a la persona.
2. El equipo ve la cola en la vista «Equipo PlacetaEDU» (`cisco_queue`: nombre, correo, DIP, curso y fecha) y da de alta a la persona en Cisco.
3. Lo registra con `staff_cisco_update`: **alta hecha** (obliga a indicar usuario y clase de Cisco) o **error** (obliga a indicar el motivo). Cada cambio genera la notificación correspondiente.
4. Solo `admin` puede escribir; la persona solo ve su propio estado. El correo se guarda en `profiles.email` porque el equipo lo necesita para el alta.
Pendientes: plazo objetivo y plantillas de mensajes de error (TECH-016); MFA obligatorio para el rol `admin`.

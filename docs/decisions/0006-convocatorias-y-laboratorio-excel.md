# 0006 · Convocatorias, microcurso de presupuestos en Excel y laboratorio corregido en servidor
Fecha: 2026-12-04 · Estado: **propuesta, pendiente de aprobación humana** (migración `0028_curso_excel.sql`)

## Contexto
La persona responsable pidió retirar los cursos actuales, publicar el microcurso «Cómo crear presupuestos en Excel» (EXC-01) con PostBeca de 100 Pz y un máximo de 10 plazas, y organizarlo por **convocatorias ligadas a plazas y PostBecas** para poder repetir cursos sin mezclar certificados. El laboratorio LAB-EXC-01 debe corregirse automáticamente comprobando fórmulas, no solo cifras.

## Decisión
- **Convocatoria = copia publicada del curso base** (`courses.convocatoria_de`, `convocatoria`, `max_seats`, `inscripcion_hasta`, `postbeca_prevista`). El curso base queda en borrador y guarda el contenido. Cada convocatoria tiene sus propias matrículas, notas, fondo de PostBeca (`course_funds`, uno por convocatoria) y certificados, con el código en el título («· Convocatoria 1»). Así el circuito de pagos (0014–0026) no cambia.
- `enroll_open_course` bloquea el curso al dar de alta y comprueba plazas y fecha límite (sin carreras entre dos altas simultáneas).
- **Cursos anteriores archivados**, no borrados: se conservan matrículas, notas y certificados (verificables).
- **LAB-EXC-01**: el servidor (`api/laboratorio.mjs`) lee el .xlsx sin dependencias, **recalcula el libro con un evaluador propio** y aplica la rúbrica. Para detectar cifras escritas a mano cambia datos de entrada (40 inscripciones y alquiler de 400 €) y exige que totales, saldo, porcentaje y SI se actualicen. Se guarda la nota, la corrección y la huella SHA-256 del archivo (no el archivo); el mismo archivo entregado por otra persona no cuenta y queda en el registro (`lab.copia`).
- La rúbrica del documento original sumaba 95: «Formato y presentación» pasa de 5 a 10 e incluye diferenciar ingresos y gastos con colores. El resultado esperado del documento (220 € de gastos) era un error; el correcto es 290 € y lo recoge el propio documento al final.

## Ampliación (mismo día)
- Curso 01 «Ciberseguridad y protección de datos» con laboratorios interactivos LAB-CIB-01/02/03 (respuestas en JSON, sin huella de archivo: respuestas iguales no son copia) y examen de 20 preguntas copiado en cada convocatoria.
- Las convocatorias de cursos con Cisco incluido admiten alta directa (`enroll_open_course`).

## Riesgos y límites
- No se ha probado contra el Supabase real: solo en PostgreSQL 16 desechable (`scripts/test-db.sh` y `test-db-compartida.sh`, incluida la reversión).
- El evaluador cubre el subconjunto de funciones del curso (SUM, IF, ROUND, AVERAGE, MIN, MAX, COUNT, PRODUCT, IFERROR, AND, OR); otras fórmulas válidas pueden no puntuar.
- El fondo de PostBeca de cada convocatoria lo elige administración en «Cursos» (hace falta un fondo de Placeta One por convocatoria).
- Revisión pedagógica de los contenidos y segunda persona revisora (Art. 55): pendientes.

Nombre y cargo de quien aprueba: PENDIENTE.

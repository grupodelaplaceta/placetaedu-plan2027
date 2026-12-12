# 0009 · Fase 1 de nuevos microcursos (M1, M2, M4)

Estado: **propuesta**. Aprobación: PENDIENTE (nombre y cargo de quien aprueba por escrito; no se rellenan aquí).

## Contexto
La presidencia de la junta pidió añadir tres microcursos de la propuesta «PlacetaEDU: nuevos minicursos, cursos y formaciones», con convocatoria y PostBeca propias.

## Decisión
- Tres microcursos: VER-01, CTR-01 e IAG-01, de acceso abierto, 15 plazas cada uno, inscripción hasta el 14-12-2026.
- Evaluación 100 % automática: tests por módulo, laboratorio interactivo existente (LAB-CIB-02) y examen final de banco de preguntas. Pesos 25/25/25/25 y mínimo de 50 por parte.
- PostBeca: según `docs/POSTBECAS.md`, importe fijo por parte aprobada; 100 Pz como máximo por persona (4 partes x 25 Pz), mínimo 0 Pz (el fondo de PlacetaEDU no exige mínimo), 15 beneficiarias o beneficiarios como máximo. Total máximo por curso 1.500 Pz y 4.500 Pz en la fase.
- Los laboratorios de VER-01 e IAG-01 se resuelven como casos prácticos con corrección automática; un laboratorio interactivo propio exigiría cambios en el corrector y la interfaz.

## Pendiente (requiere personas autorizadas)
- Revisión pedagógica del contenido.
- Aplicar los seeds en Supabase y crear el fondo de cada convocatoria en administración.
- Confirmar rama de producción y despliegue. El repositorio es público: las respuestas de los tests son visibles en `supabase/contenidos/`.

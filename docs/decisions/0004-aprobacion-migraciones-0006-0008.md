# 0004 · Aprobación de las migraciones 0006 a 0008
Fecha: 2026-11-29 · Estado: aprobadas

## Decisión
La persona usuaria que encargó el trabajo respondió «aprobado» en la conversación con el asistente, tras pedirse la revisión de `0006_endurecimiento.sql`, `0007_cuestionarios.sql` y `0008_instructor.sql`. Se integran en `devai`.
Nombre y cargo de quien aprueba: PENDIENTE de anotar por una persona.

## Alcance
- Cubre el contenido de las tres migraciones (permisos y RLS).
- No equivale a haberlas aplicado: solo se han probado en PostgreSQL desechable con un sustituto de Supabase.
- No autoriza fusionar a `main`, desplegar ni usar claves de producción.
- Sigue pendiente la revisión por una segunda persona (Art. 55) y la prueba en un Supabase real (TECH-006).

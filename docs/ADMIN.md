# Panel de administración
Demostración en `src/demo/admin.html` (datos ficticios, en memoria). El modelo real está en `supabase/migrations/0003_admin.sql` (**sin ejecutar: No verificado**).

## Secciones
Resumen (indicadores y asuntos que requieren atención) · Usuarios y roles · Cursos (crear, publicar, archivar) · Convenios y grupos (códigos y aportación interna) · Matrículas y aportaciones de las entidades · Altas Cisco · Exámenes (revisión de incidencias) · Certificados (revocar) · Avisos (envío a grupos) · Auditoría · Ajustes.

## Reglas de seguridad
| Regla | Cómo se aplica |
|---|---|
| Solo administración, con MFA | Toda función `admin_*` llama a `require_admin()`: rol `admin` y `aal2` en el JWT |
| Todo queda registrado | Cada función llama a `write_audit()`; `audit_log` rechaza `update`, `delete` y `truncate` con un disparador |
| Sin acciones por la espalda | No hay políticas de escritura en tablas sensibles; solo escriben las funciones |
| No quedarse sin administración | No se puede quitar el propio rol ni el del último administrador, ni suspenderse a uno mismo |
| Acciones destructivas con motivo | Suspender, cancelar matrícula, revocar certificado e invalidar exámenes piden motivo y confirmación |
| Aportaciones internas | `donation_cents_per_student` (0 o 1 a 5 €) solo lo ve administración; no sale en el sitio ni en la API |
| Cuentas suspendidas | Políticas restrictivas en matrículas, progreso, intentos y respuestas |

## Pendiente
Roles de equipo con menos privilegios (por ejemplo, solo Cisco o solo exámenes) para no repartir `admin` (TECH-019); doble aprobación para conceder `admin` (TECH-019); pruebas de autorización de todas las funciones con una base real (TECH-006).

## Centros e instructores (`0013`, propuesta)
- Instructor de centro: miembro de un centro activo; crea grupos de los cursos que el centro ofrece. El grupo lleva el nombre del centro.
- Instructor de plataforma: asignado a cursos sueltos; crea grupos con un nombre libre (nunca el de un centro adscrito).
- Cada instructor ve y califica actividades de sus grupos. Contenido y exámenes siguen siendo del responsable del curso o de administración.
- Al quitar una asignación o desactivar un centro se pierde el acceso a esos grupos y sus códigos dejan de admitir altas; las matrículas se conservan.

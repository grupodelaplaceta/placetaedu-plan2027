# Base de datos
Fuente de verdad: `supabase/migrations/0001_init.sql` (**propuesta, sin ejecutar: No verificado**).
Tablas: `profiles`, `user_roles`, `courses`, `activities`, `groups`, `enrollments`, `activity_progress`, `donations`, `certificates` y, desde las migraciones 0002 a 0004, módulos, notificaciones, alta Cisco, exámenes, `audit_log` y `app_settings`. Todas con RLS.
- Identidad: `profiles.dip` guarda el DIP de PlacetaID (clave del ecosistema del Grupo); nulo hasta integrar el acceso.
- Roles: todo usuario nuevo es `student` (trigger). `instructor` y `admin` solo los concede el servidor.
- Códigos de inscripción: solo se guarda el hash SHA-256; se canjean con `redeem_enrollment_code`.
- Aportación de las entidades: donativo a criterio de la entidad, acordado con PlacetaEDU y para fines asociativos. **No la paga el estudiante y no es pública.** Se guarda por grupo (`groups.donation_cents_per_student`: 0 o de 100 a 500 céntimos, valor interno) y se cobra a la entidad en `donations`. La matrícula Cisco depende del tipo de curso (`courses.cisco_matricula`).
- Audiencias: `courses.audience` (`public` o `placeta_joven`). Los cursos exclusivos solo se ven con `profiles.programs` que incluya `placeta_joven` y por la API.
- Altas de matrícula, pagos y certificados: sin política de escritura para clientes; escribe el servidor o funciones `SECURITY DEFINER` con `search_path` fijado.
- Verificación pública de certificados: `verify_certificate(code)` devuelve solo curso, titular y fecha.
Reversión: `0001_init.down.sql` (destructiva; copia previa y aprobación humana).
- Cuentas temporales de Office (`0033_office_temp.sql`, **propuesta sin aplicar**): `courses.requiere_office_temp`, `courses.ends_at` (cada convocatoria copia los del curso base: ajustar `ends_at` en cada una) y `dotaciones_office_temp`. Una sola dotación vigente por persona (índice único parcial); la persona y administración leen, solo escriben las funciones del servidor `office_temp_*`. La contraseña no se guarda. Detalle en `docs/OFFICE-TEMP.md`.

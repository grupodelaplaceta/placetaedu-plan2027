# Acceso y registro (sin Supabase Auth)
Estado: **propuesta** (`0011_acceso_propio.sql`, sin aprobar ni aplicar). Probado con PostgreSQL desechable, Google simulado e interfaz simulada; **no** contra Google ni Supabase reales.

## Funcionamiento
1. `GET /api/auth/google` redirige a Google (código, PKCE, state y nonce).
2. `GET /api/auth/callback` valida la identidad, crea o recupera la cuenta en `public.users` y deja una cookie HttpOnly de 7 días. En `public.sessions` solo se guarda el resumen SHA-256.
3. `GET /api/auth/sesion` entrega un token de 10 minutos (`sub` = cuenta) con el que el navegador consulta la base de datos; RLS sigue aplicando. `POST` cierra la sesión (solo desde el propio sitio).
4. La primera vez se piden nombre, apellidos, fecha de nacimiento y aceptación de condiciones (`complete_registration`). Sin registro no hay matrícula.

Puede registrarse cualquier cuenta de Google con correo verificado. Menores de 14 años: bloqueados hasta definir el consentimiento de la tutela.

## Configuración
- Google Cloud: cliente OAuth de tipo **Aplicación web**; redirección `PUBLIC_SITE_URL/api/auth/callback` (en local, `http://localhost:3000/api/auth/callback`).
- Variables (`.env.example`): `PUBLIC_SITE_URL`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` y la clave de firma.
- Clave de firma: `SUPABASE_JWT_SECRET` (secreto heredado, HS256) o `SUPABASE_JWT_PRIVATE_JWK` (clave P-256 con `kid`, importada en las claves de firma de Supabase). Supabase retirará las claves heredadas: preferir la segunda. `PUBLIC_SUPABASE_ANON_KEY` admite la clave `sb_publishable_…` y `SUPABASE_SERVICE_ROLE_KEY` la clave `sb_secret_…`. **Sin verificar contra un proyecto real.** La clave permite suplantar a cualquiera: solo en el servidor.
- Aplicar `0001`–`0011` en orden.
- Local: `npm run build:local && npm run serve`, y abrir `http://localhost:3000/campus.html`.

## Pendiente
- Vincular el DIP: debe verificarse con PlacetaID; nadie puede escribirlo por su cuenta. Hasta entonces no se asigna `placeta_joven`.
- Recuperar el segundo factor: borrar la fila de la persona en `mfa` desde el SQL Editor.
- Límite de peticiones en `/api/auth/*`, borrado de cuenta y revisión legal de los datos de registro.

## Panel de administración
Requiere `0012_admin_mfa.sql` (propuesta) y `MFA_SECRET_KEY`. En una base compartida ya instalada: `supabase/compartida/actualizar-0012.sql`.

Primer administrador (SQL Editor; esquema `placetaedu` en base compartida):
```sql
insert into placetaedu.user_roles (user_id, role)
select id, 'admin' from placetaedu.users where lower(email) = lower('CORREO') on conflict do nothing;
```
Configurar el segundo factor justo después: hasta entonces, quien entre con esa cuenta de Google podría registrar la clave. Cinco intentos bloquean 15 minutos; la elevación dura 1 hora.

El panel cubre resumen, usuarios y roles, estado de cursos, matrículas y certificados, altas Cisco, avisos y registro. No incluye aportaciones, ajustes, edición de grupos ni revisión de exámenes.

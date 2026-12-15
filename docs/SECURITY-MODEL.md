# Modelo de seguridad (Nivel 2)
- **Navegador:** CSP estricta (`src/_headers`), sin scripts ni estilos inline, sin terceros; fuentes autoalojadas (RGPD).
- **Autorización:** denegar por defecto; RLS en toda tabla; permisos concedidos tabla a tabla.
- **Códigos de inscripción:** hash en BD, comparación en servidor, límite de intentos en la API (pendiente, TECH-005).
- **Roles privilegiados:** MFA obligatorio para `admin` e `instructor` (N2 exige admin) cuando exista el campus.
- **Datos personales:** minimización; menores de 14 años con consentimiento de tutores (LOPDGDD art. 7). Sin datos reales en pruebas.
- **Secretos:** nunca en el repositorio; `service_role` solo en servidor.
## Equipo PlacetaEDU (rol `admin`)
Puede ver la cola de altas Cisco con nombre, correo y DIP, y registrar altas y errores. Es el rol más sensible: MFA obligatorio, mínimo número de personas y revisión periódica de quién lo tiene.
## Correo
Las credenciales de Gmail y la clave `service_role` solo existen como variables de entorno del servidor. El endpoint de envío exige un secreto (comparación en tiempo constante), el de baja usa enlaces firmados con HMAC y confirmación por `POST`, las plantillas escapan todo dato dinámico, y la construcción de cabeceras rechaza saltos de línea (inyección). Detalle en `docs/EMAIL.md`.
## Cuentas temporales de Microsoft 365
La aplicación de Entra ID tiene `User.ReadWrite.All` en todo el tenant: sin Entra ID P1 no hay unidad administrativa restringida (TECH-037). Por eso el código solo borra cuentas de `@edu.laplaceta.org` cuyo id coincide con el UPN guardado. La contraseña inicial va solo en el correo y el PDF, nunca en la base de datos ni en la cola de correo; los registros del cron solo llevan recuentos e ids. El servidor usa únicamente las funciones `office_temp_*` (sin acceso a tablas). Detalle en `docs/OFFICE-TEMP.md`.
## Exámenes
Las respuestas correctas no salen del servidor, el tiempo y la nota los calcula el servidor y los intentos quedan registrados. Detalle en `docs/CAMPUS.md`.
## Pruebas de autorización pendientes (TECH-006)
Cada rol (anónimo, estudiante, instructor, administrador) contra cada tabla y función: lectura de datos ajenos (IDOR), canje con código caducado o completo, escritura directa en `enrollments`, `payments`, `certificates` y `user_roles`.

# Arquitectura
**Fase 1 (esta versión):** sitio estático generado en build (`scripts/build.mjs`), sin JavaScript en el navegador ni recursos de terceros.
**Fase 2:** campus autenticado sobre Supabase (Auth, PostgreSQL con RLS, Storage privado) y funciones de servidor para pagos y certificados.

Flujo previsto: navegador -> Supabase Auth (Google / PlacetaID) -> API con RLS -> funciones `redeem_enrollment_code` y `enroll_open_course`. Los pagos y los certificados los escribe solo el servidor con `service_role`.

Versiones y soporte: Node 22 (LTS). PostgreSQL gestionado por Supabase. Revisar fin de soporte cada trimestre (Art. 39).
Integraciones: Google OAuth, PlacetaID (protocolo por confirmar, se asume OIDC), Cisco Networking Academy (proceso de matrícula por definir), proveedor de pagos (ADR pendiente).
Modalidades: `open` (gratis), `convenio` (código de grupo; la aportación donativa de la entidad se acuerda aparte y es interna) y `cisco` (matrícula Cisco incluida por convenio).

Cuentas temporales de Office (`api/_lib/office/`, sin dependencias): una aplicación de Entra ID crea y borra cuentas `@edu.laplaceta.org` con Microsoft Graph. El cron `/api/cron/office-temp` (diario en Vercel, horario opcional con GitHub Actions) da las altas de las matrículas nuevas, reintenta las fallidas y borra las que han terminado; usa solo las funciones `office_temp_*` de la base y envía el correo de alta directamente por Gmail. Ver `docs/OFFICE-TEMP.md`.

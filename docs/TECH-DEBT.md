# Deuda técnica y decisiones pendientes
| ID | Descripción | Prioridad | Referencia |
|---|---|---|---|
| TECH-001 | Typecheck: no hay TypeScript todavía. Al añadir JavaScript de campus, adoptar TypeScript estricto (requiere aprobar dependencia). | Media | Art. 9 |
| TECH-002 | Autenticación (Google y PlacetaID) con Supabase Auth y PKCE. Requiere aprobar `@supabase/supabase-js` con versión fijada y esperar el enfriamiento de 14 días. | Alta | Art. 14, 23 |
| TECH-003 | Fijar por SHA las acciones de `.github/workflows/`. No se inventan SHAs sin red. | Alta (bloquea publicar) | Art. 24 |
| TECH-004 | Autoalojar Sora y Plus Jakarta Sans (OFL) en `src/fonts/`. Hasta entonces se usa la pila de sistema. | Media | Art. 26 |
| TECH-005 | Límite de intentos del canje de códigos y rate limiting en la API. | Alta | Art. 19 |
| TECH-006 | Pruebas de RLS por rol: `npm run test:db` cubre los casos críticos en PostgreSQL 16 con un sustituto de Supabase. Falta repetirlas en un proyecto Supabase real, ampliar cobertura y añadirlas a CI. | Alta (bloquea publicar) | Art. 57 |
| TECH-007 | Aportaciones de las entidades: forma de cobro (transferencia u otra), justificantes y tratamiento fiscal de los donativos. La aportación es interna, donativa y no la paga el estudiante. Matrícula Cisco según tipo de curso. | Media | Art. 13 |
| TECH-008 | Certificados: existen el generador PDF y la página `verificar.html`. Falta emitirlos desde el servidor con datos reales, imprimir la dirección de verificación en el PDF y sus tipografías de marca. | Media | Art. 53 |
| TECH-009 | Auditoría WCAG 2.2 AA con axe y revisión manual. | Media | Art. 42 |
| TECH-010 | Medir LCP/INP/CLS con Lighthouse; no se afirma rendimiento sin medida. | Media | Art. 41 |
| TECH-015 | Examen real en servidor: banco de preguntas, intentos, tiempo y corrección según `docs/CAMPUS.md`; reautenticación y límites por IP o dispositivo; pruebas de autorización de las funciones `exam_*`. | Alta | Art. 19, 57 |
| TECH-016 | Alta Cisco manual: fijar el plazo objetivo del equipo, quién la tramita y las plantillas de errores; MFA obligatorio para `admin`. | Media | Art. 13, 55 |
| TECH-017 | Primer despliegue en Vercel por una persona autorizada, con protección de previews y comprobación de cabeceras. Decidir región de funciones y de Supabase (UE) para la fase 2. | Alta | Art. 54, 56 |
| TECH-018 | Límite de peticiones (rate limiting) para `/pathways` y para el canje de códigos en el borde de Vercel. | Alta | Art. 19 |
| TECH-019 | Roles de equipo con mínimo privilegio y doble aprobación para conceder `admin`. | Media | Art. 55 |
| TECH-020 | Incrustar las tipografías Sora y Plus Jakarta Sans en los certificados: faltan los archivos TTF estáticos en `assets/fonts/` (ver `assets/fonts/README.md`). | Media | Art. 26 |
| TECH-021 | Entregabilidad del correo: SPF, DKIM y DMARC del dominio emisor, y alias de envío en Gmail. | Alta | Art. 26 |
| TECH-022 | Probar el envío con credenciales reales de Gmail (certificado con PDF, alta Cisco, notas, recordatorio) y revisar cómo se ve en Gmail, Outlook y móvil. | Alta | Art. 57 |
| TECH-023 | Pantalla de consentimiento interna de Google (el token de refresco no debe caducar) y rotación de credenciales. | Media | Art. 21 |
| TECH-024 | Subida real de logos de centros a Supabase Storage desde el panel (hoy solo en memoria en la demostración) y pruebas de las políticas de `center-logos`. | Media | Art. 22 |
| TECH-011 | Integrar PlacetaID (plid26, `id.laplaceta.org`): alta como solicitante, `client_id`, `redirect_uri` y uso del DIP como identidad. | Alta | Art. 14 |
| TECH-012 | Exponer la API que Placeta Joven espera de PlacetaEDU (`GET /pathways`; PlacetaEDU es la fuente de verdad de cursos, actividades, progreso y certificados). | Media | Art. 13 |
| TECH-013 | Recompensas en Pz y becas sobre la matrícula: dependen de Banco de La Placeta y RSP. Al activarlas, reevaluar a nivel 3 (ADR 0002). | Alta | Art. 6 |
| TECH-014 | Alinear los textos legales (UE y España) con los vigentes del Grupo en el BOLP, preferiblemente consumiéndolos desde su fuente en el build. Falta la dirección o el formato del BOLP. Ver `docs/LEGAL-SOURCES.md`. | Alta (bloquea publicar) | Art. 26 |
| TECH-025 | Los códigos de certificado tienen 24 bits y `verify_certificate` es anónima y devuelve el nombre: limitar peticiones y valorar códigos más largos antes de publicar. | Alta | Art. 19 |
| TECH-026 | Corrección en servidor de cuestionarios (hoy la nota solo la puede fijar el instructor o administración con `set_activity_score`). | Alta | Art. 19 |
| TECH-027 | Un instructor puede publicar cursos de cualquier modalidad y audiencia: decidir si requiere aprobación. Tope de correo sin bloqueo ante ejecuciones simultáneas de `claim_email_batch`. | Media | Art. 55 |

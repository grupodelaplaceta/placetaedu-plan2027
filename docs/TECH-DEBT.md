# Deuda técnica y decisiones pendientes
| ID | Descripción | Prioridad | Referencia |
|---|---|---|---|
| TECH-001 | Typecheck: no hay TypeScript todavía. Al añadir JavaScript de campus, adoptar TypeScript estricto (requiere aprobar dependencia). | Media | Art. 9 |
| TECH-002 | Acceso con Google propio (`docs/ACCESO.md`): falta probarlo con Google y Supabase reales, clave de firma incluida, y limitar peticiones. PlacetaID pendiente. | Alta | Art. 14, 23 |
| TECH-003 | Fijar por SHA las acciones de `.github/workflows/`. No se inventan SHAs sin red. | Alta (bloquea publicar) | Art. 24 |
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
| TECH-021 | Entregabilidad del correo: SPF, DKIM y DMARC del dominio emisor, y alias de envío en Gmail. | Alta | Art. 26 |
| TECH-022 | Probar el envío con credenciales reales de Gmail (`npm run gmail:conectar` y `gmail:probar`) (certificado con PDF, alta Cisco, notas, recordatorio) y revisar cómo se ve en Gmail, Outlook y móvil. | Alta | Art. 57 |
| TECH-023 | Pantalla de consentimiento interna de Google (el token de refresco no debe caducar) y rotación de credenciales. | Media | Art. 21 |
| TECH-024 | Subida real de logos de centros a Supabase Storage desde el panel (hoy solo en memoria en la demostración) y pruebas de las políticas de `center-logos`. | Media | Art. 22 |
| TECH-011 | PlacetaID programado (`0014`): falta registrar el retorno, probarlo en real y que PlacetaID emita códigos de un solo uso ligados a la aplicación. | Alta | Art. 14 |
| TECH-030 | `profiles.programs` se marca a mano en administración: PlacetaID no informa Placeta Joven. | Media | Art. 14 |
| TECH-012 | Exponer la API que Placeta Joven espera de PlacetaEDU (`GET /pathways`; PlacetaEDU es la fuente de verdad de cursos, actividades, progreso y certificados). | Media | Art. 13 |
| TECH-013 | PostBecas programadas (`0014`): falta probar con Placeta One real, reglas de importe y presupuesto 2026-2027. Antes de activar, reevaluar a nivel 3 (ADR 0002) y revisar privacidad. Recompensas y becas sobre la matrícula: sin implementar. | Alta (bloquea publicar) | Art. 6 |
| TECH-014 | Alinear los textos legales (UE y España) con los vigentes del Grupo en el BOLP, preferiblemente consumiéndolos desde su fuente en el build. Falta la dirección o el formato del BOLP. Ver `docs/LEGAL-SOURCES.md`. | Alta (bloquea publicar) | Art. 26 |
| TECH-025 | Los códigos de certificado tienen 24 bits y `verify_certificate` es anónima y devuelve el nombre: limitar peticiones y valorar códigos más largos antes de publicar. | Alta | Art. 19 |
| TECH-027 | Un instructor puede publicar cursos de cualquier modalidad y audiencia: decidir si requiere aprobación. El bloqueo del tope de correo está en `0010` (propuesta, sin prueba de concurrencia). | Media | Art. 55 |
| TECH-028 | Campus: faltan entrega de laboratorios, administración, creación de cursos y contenidos por el instructor, edición de un examen ya guardado (se reescribe entero) y bancos de preguntas reales. | Alta | Art. 13 |
| TECH-029 | Contenidos: los cursos abiertos y por convenio (incluidos los de Placeta Joven) tienen borrador, sin revisión pedagógica, imágenes ni vídeos. Los cursos Cisco no tienen contenido. | Alta (bloquea publicar) | Art. 13 |
| TECH-031 | Certificados: solo emisión manual desde administración; sin emisión automática. | Media | Art. 13 |
| TECH-032 | Segundo factor propio (`0012`, propuesta): falta probarlo en real, códigos de recuperación y revisión de seguridad. | Alta | Art. 23 |
| TECH-033 | Registro: revisión legal de la fecha de nacimiento y la edad mínima, consentimiento para menores de 14, registrar la versión de condiciones aceptada y borrado de cuenta. | Alta (bloquea publicar) | Art. 21 |
| TECH-035 | Cuentas temporales de Office: aplicar `0033`, completar la configuración del tenant (ocultar cuentas en la libreta de direcciones, OneDrive de 100 MB sin compartir con `scripts/onedrive-cuota.ps1`, sitios de SharePoint del Grupo) y prueba de humo real con una persona de prueba. Ver `docs/OFFICE-TEMP-TRASPASO.md`. | Alta (bloquea Office temporal) | Art. 57, 58 |
| TECH-036 | Microsoft como encargado del tratamiento en la política de privacidad (garantías de transferencia) y consentimiento de menores para cuentas de Office. Uso de licencias de la concesión para ONG con estudiantes, asumido por el responsable el 2026-12-15. | Alta (bloquea Office temporal) | Art. 26 |
| TECH-037 | La aplicación de Office tiene `User.ReadWrite.All` en todo el tenant (sin Entra ID P1 no hay unidad administrativa restringida). Mitigado en el código (solo borra `@edu.laplaceta.org` con id y UPN coincidentes). Con P1, limitarla a una unidad administrativa. | Media | Art. 21, 23 |
| TECH-034 | Base compartida: la clave de firma JWT en el servidor permite suplantar cualquier rol de todas las aplicaciones. Migrar a conexión restringida o a un proyecto propio. | Alta (bloquea publicar) | Art. 21 |

- PostBecas: las funciones de asignar y pagar de `0014`–`0020` quedan sin uso (retirarlas en una migración). Sin reclamación de lo pagado hasta que Placeta One tenga ruta. Antes de pagos reales: reevaluar nivel DEVAI y probar contra Placeta One real.

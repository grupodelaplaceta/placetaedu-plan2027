# Ficha de Google Play · PlacetaEDU 26.27.1

Paquete `org.laplaceta.org` · versionCode 262701 · idioma: español (España) · categoría propuesta: Educación.

## Nombre (máx. 30)
PlacetaEDU

## Descripción breve (máx. 80)
Tu campus digital: cursos, progreso y certificados verificables.

## Descripción completa (máx. 4000)
PlacetaEDU es el campus de formación del Departamento de Educación de Grupo de La Placeta. Lleva tus cursos contigo y aprende competencias digitales a tu ritmo.

QUÉ PUEDES HACER
• Apuntarte a cursos abiertos: inteligencia artificial, seguridad digital, ofimática y más.
• Unirte al grupo de tu centro con un código de inscripción.
• Retomar cada curso donde lo dejaste y ver tu progreso.
• Estudiar lecciones por unidades y comprobar lo aprendido con cuestionarios y exámenes.
• Consultar entregas y exámenes en tu calendario.
• Recibir avisos de tus cursos.
• Obtener certificados con código de verificación y comprobar su autenticidad.

PARA ESTUDIANTES E INSTRUCTORES
Los instructores hacen seguimiento de sus grupos y califican desde el mismo campus.

TU CUENTA
Entra con Google o con PlacetaID. El acceso con Google se completa en tu navegador. Las comunicaciones promocionales solo se envían si las activas.

ANTES DE EMPEZAR
Necesitas conexión a internet. La disponibilidad, los requisitos y las condiciones de cada curso se indican en su ficha. Algunos cursos se ofrecen por convenio con centros o incluyen programas de terceros con sus propias condiciones. Los certificados de PlacetaEDU no equivalen a una titulación oficial del sistema educativo, salvo que el curso lo indique expresamente.

Condiciones: https://edu.laplaceta.org/legal/condiciones.html
Privacidad: https://edu.laplaceta.org/legal/privacidad.html
Eliminar tu cuenta: https://edu.laplaceta.org/legal/eliminar-cuenta.html

## Novedades de esta versión (máx. 500)
Primera versión en Google Play: tu campus con acceso rápido, calendario, cuestionarios y certificados verificables.

## Datos de contacto y enlaces
- Correo: junta@laplaceta.org
- Sitio web: https://edu.laplaceta.org
- Política de privacidad: https://edu.laplaceta.org/legal/privacidad.html
- Eliminación de cuenta: https://edu.laplaceta.org/legal/eliminar-cuenta.html
- Vídeo: ninguno (opcional)

## Recursos gráficos
| Campo de Play Console | Archivos |
|---|---|
| Icono | `icono-512.png` |
| Gráfico de funciones | `grafico-destacado-1024x500.png` |
| Teléfono | `telefono/` (7, 1440×2560) |
| Tablet 7" | `tablet-7/` (7, 1440×2560) |
| Tablet 10" | `tablet-10/` (7, 1440×2560) |

Son pantallas de la app (web en modo app) renderizadas en un marco de dispositivo, con datos ficticios.

## Seguridad de los datos (borrador: confirmarlo con una persona responsable)
- Recoge datos: sí. Cifrados en tránsito: sí. Se puede pedir su eliminación: sí.
- Información personal: nombre, correo, identificadores de usuario (incluido el DIP si se vincula PlacetaID), fecha de nacimiento (otros datos).
- Información financiera (opcional, PostBeca): cuenta (IBAN) y pagos.
- Actividad en la app: progreso, respuestas, calificaciones y registros del examen.
- Publicidad y analítica: no.
- «Compartidos»: revisar según la definición de Google (Cisco, centros, Placeta One; los encargados del tratamiento no cuentan).

## Contenido de la aplicación (lo decide el titular)
- **Acceso a la app:** requiere cuenta. Usar «Acceso de revisión» (abajo).
- **Anuncios:** no.
- **Clasificación de contenido:** contestar el cuestionario.
- **Público objetivo:** si incluye menores de 13 años se aplica la política de Familias; revisar antes de marcarlo.
- **Funciones financieras / PostBeca:** declarar con revisión jurídica.

## Acceso de revisión (Play Console → Contenido de la aplicación → Acceso a la aplicación)
Activarlo en Vercel con `REVISION_HASTA=AAAA-MM-DD` y volver a desplegar. Texto para «Instrucciones» (en inglés):

> No username or password needed. On the first screen, press and hold the "Continuar con PlacetaID" button for 10 seconds. You will be signed in to a test student account. The first time, fill in any name, any adult date of birth, accept the terms and tap "Terminar registro".

La cuenta es de estudiante, la sesión dura 2 horas y no recibe correos. Quien conozca el gesto (el repositorio es público) puede entrar mientras esté activo: no darle roles ni datos reales y vaciar la variable al terminar. Las actualizaciones de la app vuelven a revisarse: reactivarlo entonces.

## Antes de enviar
1. Publicar la web (enlaces de privacidad y eliminación, acceso con Google y `version.json`).
2. Completar los datos PENDIENTE de los textos legales.
3. Subir el AAB primero a prueba interna. Cuentas personales creadas después del 13/11/2023: prueba cerrada con 12 personas durante 14 días antes de producción.
4. Con Play App Signing, añadir la huella de firma de Play en `src/.well-known/assetlinks.json`.

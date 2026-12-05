# PlacetaID, cuenta y PostBecas
Estado: **propuesta** (`0014_postbecas.sql`). Probado con PostgreSQL desechable y servicios simulados; **no** contra PlacetaID ni Placeta One reales.

## Recorrido
1. La persona entra con Google y en «PostBeca» pulsa **Vincular PlacetaID**. El acceso usa PlacetaID v27 (`PLACETAID_LOGIN_URL`, `service=general`): vuelve con un código de un solo uso que el servidor canjea en `/api/public/exchange` con la clave de la aplicación, y guarda el DIP (un DIP por cuenta). Desde entonces puede entrar también con PlacetaID en esa misma cuenta; PlacetaID nunca crea cuentas.
2. **Elegir cuenta** abre el selector de Placeta One. El servidor recoge el IBAN, comprueba que el DIP coincide y lo guarda cifrado.
3. En **Cursos**, administración guarda el **fondo** de cada curso con PostBeca y la **PostBeca total** del curso (`0015`).
4. Un administrador activa los **pagos automáticos** en **PostBecas** (con segundo factor).

## Convocatorias (`0028`)
Cada convocatoria es un curso propio (copia del curso base), así que lleva **su propio fondo** en «Cursos». La PostBeca prevista de la convocatoria se propone como importe al elegir el fondo. Ejemplo: EXC-01, 100 Pz en 4 módulos calificados = 25 Pz por módulo aprobado.

Curso 01 (ciberseguridad): modalidad Cisco con parte propia de 100 Pz + 200 Pz de Cisco = 300 Pz; en su fondo de Placeta One el máximo por persona debe admitir 300 Pz. El alta en Cisco es opcional y a petición (`0029`).

## Cuánto se paga (`0016`)
- Solo dan PostBeca los cursos con fondo guardado (cualquier curso, lo decide administración).
- **Cuenta de cobro** (`0026`): los cursos de Placeta Joven se pagan solo en la **cuenta Joven** (se elige aparte; sin ella no se envía nada). Los demás, en la cuenta general. Si una matrícula está inscrita en el banco con otra cuenta y queda dinero por cobrar, se da de baja y se vuelve a inscribir con la correcta. Placeta One necesita su actualización `0101` para aceptar cuentas Joven, y el selector del portal debe tener autorizado el tipo `joven`.
- **Parte propia:** máximo 300 Pz por curso, a partes iguales entre sus módulos con actividades obligatorias o calificadas y su examen final. Solo se pagan las partes aprobadas.
- **Cisco** nunca va suelto: un curso que lo incluye suma 200 Pz a su parte propia (máximo 500 Pz, `0021`). Administración comprueba en Cisco que se ha superado y lo confirma en **PostBecas** (nadie confirma el suyo).
- Calcula el servidor, redondeando a la baja. Un módulo solo de teoría se aprueba al marcarlo como hecho.
- El mínimo o máximo por persona del fondo en Placeta One puede rechazar un pago.

## Vouchers y mínimo del fondo (`0018`)
Quien aprueba una parte de un curso con fondo sin DIP vinculado recibe un voucher (código, aviso e instrucciones en «PostBeca») válido 30 días. Vincular PlacetaID a tiempo lo reclama; la cuenta puede elegirse después. Caducado sin vincular, esa matrícula ya no se puede asignar. Los fondos de PlacetaEDU llevan **mínimo 0** (quien suspende cobra 0); si un fondo exige un mínimo obligatorio, lo aplica Placeta One al asignar.

## Pagos automáticos (`0023`)
Sustituyen a los botones de asignar y pagar y a la liquidación de los viernes (`0017`–`0020`).

| Momento | Qué hace PlacetaEDU en Placeta One |
|---|---|
| Matrícula (desde `0030`) | La base apunta la plaza al instante (`postbeca_sync` «pendiente», con el fondo y el máximo de ese momento) y el campus sincroniza enseguida |
| Matrícula con PlacetaID, cuenta y fondo | Inscribe con el máximo del curso (reserva, no paga) y avisa «plaza reservada» |
| Algo aprobado (desde `0030`) | `emitir` sin fecha lo que falte, **al momento**, y avisa del pago |
| Todas las partes aprobadas | `emitir` sin fecha el resto |
| Pago programado de antes de `0030` | Se cancela y se paga ya |
| Aprobado que baja (examen anulado) | No se paga nada más (lo pagado no vuelve) |
| Matrícula cancelada y 60 días sin actividad | Baja del beneficiario. **No se reclama lo pagado**: Placeta One no tiene esa ruta |

- Condiciones del fondo: uno por curso, pago **manual** y máximo por persona suficiente (300 o 500 Pz). La caducidad ya no es obligatoria (no se programa nada).
- La plaza apuntada conserva su fondo aunque después cambie el del curso.
- Lo pagado se lee siempre del banco; la clave de idempotencia depende de ese estado.
- Se ejecuta al avanzar en un curso o abrir «PostBeca», con el botón **Sincronizar** y una vez al día (`/api/cron/postbecas`, 05:00 UTC, `CRON_SECRET`; hasta 100 matrículas y 45 s).
- Cobran todas las personas matriculadas, también administradoras (desde `0032`); también quien firma ante Placeta One (`RESPONSABLE_DIP`): PlacetaEDU ya no la excluye y, si Placeta One lo rechazara, se muestra su respuesta.
- Si una matrícula no entra en los pagos, **Sincronizar** muestra el motivo (`postbeca_motivo`, `0031`). Diagnóstico de todas a la vez: `supabase/compartida/diagnostico-postbeca.sql` (solo lectura).
- 4xx del banco: «rechazada» con el motivo; 429, 5xx o sin respuesta: «sin confirmar» y se repite.
- Desactivar detiene nuevas operaciones; **lo ya programado en Placeta One se paga igualmente**. Quien activó no entra en los pagos y debe seguir siendo administrador.
- Los alumnos no pueden darse de baja solos: la matrícula la cancela administración.
- Clave: `postbecas:leer`, `postbecas:beneficiarios` y `postbecas:emitir`.
- Tipo de curso: Microcurso, Curso o Programa (Cisco).

## Responsable ante Placeta One (`0022`)
`RESPONSABLE_DIP` (solo servidor) es el `dip_actor` de todas las asignaciones y pagos: necesita `presupuestar` y `ejecutar` en la administración y también puede cobrar (si Placeta One lo impide, la regla está allí). En Placeta One todo consta a su nombre; quién pulsó queda en el registro de PlacetaEDU.

## Puesta en marcha
1. Copia de seguridad y ejecutar `supabase/compartida/actualizar-todo.sql` (aplica lo que falte de `0012`–`0026`; se puede repetir; solo en el esquema `placetaedu`).
2. Variables: `MFA_SECRET_KEY`, `PLACETAID_CLIENT_ID`, `PLACETAID_CLIENT_SECRET`, `PLACETAONE_API_KEY` (`cuentas:solicitar`), `POSTBECAS_API_KEY` (`postbecas:leer`, `postbecas:beneficiarios`, `postbecas:emitir`), `PLACETAONE_URL` si no es `https://one.laplaceta.org`. Nombres exactos de permisos: los de Placeta One.
3. PlacetaID: registrar el retorno `https://edu.laplaceta.org/api/auth/placetaid/callback`, autorizar la aplicación y poner el dato **DIP → Obligatorio**.
4. Placeta One: autorizar el portal `https://edu.laplaceta.org` en el selector.

## Riesgos conocidos
- **Elegir cuenta** usa el comprobante de identidad (`identity_proof`, 8 horas) del canje; requiere los cambios correspondientes en PlacetaID y Placeta One. Si caduca, hay que pulsar «Actualizar PlacetaID».
- El selector se ha programado según su documentación, sin ver su código.
- Cambiar `MFA_SECRET_KEY` obliga a volver a vincular PlacetaID, elegir cuenta y configurar el segundo factor.
- Antes de activar pagos: revisar el nivel DEVAI (ADR 0002 pide nivel 3) y el texto de privacidad.

# PlacetaID, cuenta y PostBecas
Estado: **propuesta** (`0014_postbecas.sql`). Probado con PostgreSQL desechable y servicios simulados; **no** contra PlacetaID ni Placeta One reales.

## Recorrido
1. La persona entra con Google y en «PostBeca» pulsa **Vincular PlacetaID**. El acceso usa la pasarela de PlacetaID v27 (`PLACETAID_LOGIN_URL`, `service=general`) y el servidor comprueba el token en `PLACETAID_URL` + `/api/auth/session` (**sin confirmar para v27**) y guarda el DIP (un DIP por cuenta). Desde entonces puede entrar también con PlacetaID en esa misma cuenta; PlacetaID nunca crea cuentas.
2. **Elegir cuenta** abre el selector de Placeta One. El servidor recoge el IBAN, comprueba que el DIP coincide y lo guarda cifrado.
3. En **Cursos**, administración guarda el **fondo** de cada curso Placeta Joven y la **PostBeca total** del curso (`0015`).
4. Administración (con segundo factor) paga en **PostBecas**. Nada se paga solo.

## Cuánto se paga (`0016`)
- Solo dan PostBeca los cursos con fondo guardado (cualquier curso, lo decide administración).
- **Parte propia:** máximo 300 Pz por curso, a partes iguales entre sus módulos con actividades obligatorias o calificadas y su examen final. Solo se pagan las partes aprobadas; se puede pagar antes de terminar y después la diferencia.
- **Cisco** nunca va suelto: un curso que lo incluye suma 200 Pz a su parte propia (máximo 500 Pz, `0021`). Administración comprueba en Cisco que se ha superado y lo confirma en **PostBecas** (nadie confirma el suyo).
- Calcula el servidor, redondeando a la baja. Un módulo solo de teoría se aprueba al marcarlo como hecho.
- El mínimo o máximo por persona del fondo en Placeta One puede rechazar un pago.

## Vouchers y mínimo del fondo (`0018`)
Quien aprueba una parte de un curso con fondo sin DIP vinculado recibe un voucher (código, aviso e instrucciones en «PostBeca») válido 30 días. Vincular PlacetaID a tiempo lo reclama; la cuenta puede elegirse después. Caducado sin vincular, esa matrícula ya no se puede asignar. Los fondos de PlacetaEDU llevan **mínimo 0** (quien suspende cobra 0); si un fondo exige un mínimo obligatorio, lo aplica Placeta One al asignar.

## Asignar y pagar (`0017`, `0019`)
- Se asigna **solo lo aprobado** (normalmente al acabar el curso; antes, con confirmación expresa). El total en el fondo es la suma de las matrículas de la persona; solo se amplía.
- Fondo con pago **al asignar** (recomendado): Placeta One paga en la misma operación y PlacetaEDU lo anota como pagado. Configurar ese modo en el fondo exige `ejecutar`/`postbecas:emitir`.
- Fondo **manual**: tras asignar se paga con «Pagar» (`Idempotency-Key: pedu-<matrícula>-<intento>`). Fondo **en fecha**: paga Placeta One ese día.
- **Liquidación de los viernes** (`0020`): un administrador la activa en **PostBecas**; cada viernes a las 09:00 UTC el cron `/api/cron/postbecas` (`CRON_SECRET`) asigna lo aprobado y pendiente en fondos «al asignar», firmando con `RESPONSABLE_DIP`. Se detiene si quien la activó deja de ser administrador. No se paga a sí mismo. Hasta 200 matrículas y 45 s por ejecución; lo que no quepa queda para el viernes siguiente. La persona recibe un aviso con lo recibido y el máximo.
- Sin activar, asignar lo hace a mano una persona con segundo factor.
- La clave necesita `postbecas:leer` y `postbecas:beneficiarios` (y `postbecas:emitir` para pagos manuales). Sin respuesta o con 429/5xx queda sin confirmar y repetir no duplica.
- Tipo de curso: Microcurso, Curso o Programa (Cisco).

## Responsable ante Placeta One (`0022`)
`RESPONSABLE_DIP` (solo servidor) es el `dip_actor` de todas las asignaciones y pagos: necesita `presupuestar` y `ejecutar` en la administración y no puede cobrar becas. En Placeta One todo consta a su nombre; quién pulsó queda en el registro de PlacetaEDU.

## Puesta en marcha
1. Copia de seguridad y ejecutar `supabase/compartida/actualizar-todo.sql` (aplica lo que falte de `0012`–`0022`; se puede repetir; solo en el esquema `placetaedu`).
2. Variables: `MFA_SECRET_KEY`, `PLACETAID_CLIENT_ID`, `PLACETAONE_API_KEY` (`cuentas:solicitar`), `POSTBECAS_API_KEY` (`postbecas:leer`, `postbecas:beneficiarios`, `postbecas:emitir`), `PLACETAONE_URL` si no es `https://one.laplaceta.org`. Nombres exactos de permisos: los de Placeta One.
3. PlacetaID: registrar el retorno `https://edu.laplaceta.org/api/auth/placetaid/callback`.
4. Placeta One: autorizar el portal `https://edu.laplaceta.org` en el selector.

## Riesgos conocidos
- El token de PlacetaID dura 5 días, viaja en la dirección de retorno y no está ligado a una aplicación: otro portal que lo tenga podría usarlo aquí para entrar. Debe resolverse en PlacetaID (código de un solo uso y audiencia).
- El selector se ha programado según su documentación, sin ver su código.
- Cambiar `MFA_SECRET_KEY` obliga a volver a vincular PlacetaID, elegir cuenta y configurar el segundo factor.
- Antes de activar pagos: revisar el nivel DEVAI (ADR 0002 pide nivel 3) y el texto de privacidad.

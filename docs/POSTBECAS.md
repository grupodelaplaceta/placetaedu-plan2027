# PlacetaID, cuenta y PostBecas
Estado: **propuesta** (`0014_postbecas.sql`). Probado con PostgreSQL desechable y servicios simulados; **no** contra PlacetaID ni Placeta One reales.

## Recorrido
1. La persona entra con Google y en «PostBeca» pulsa **Vincular PlacetaID**. El servidor comprueba el token en `/api/auth/session` y guarda el DIP (un DIP por cuenta). Desde entonces puede entrar también con PlacetaID en esa misma cuenta; PlacetaID nunca crea cuentas.
2. **Elegir cuenta** abre el selector de Placeta One. El servidor recoge el IBAN, comprueba que el DIP coincide y lo guarda cifrado.
3. En **Cursos**, administración guarda el **fondo** de cada curso Placeta Joven y, si quiere, el importe habitual (`0015`).
4. Administración (con segundo factor y su propio PlacetaID vinculado) paga en **PostBecas** las matrículas superadas: salen con el fondo del curso y su importe; revisa y confirma. Nada se paga solo.

Placeta Joven se marca a mano en **Usuarios** (PlacetaID no lo informa).

## Pagos sin duplicados
El total asignado se guarda antes de pedirlo y la emisión lleva `Idempotency-Key: pedu-<matrícula>-<intento>`. Si no hay respuesta o hay un error 429/5xx, queda «Sin confirmar» y se repite con el mismo fondo e importe. Un rechazo del banco permite corregir. Placeta One aplica mínimos, máximos, titularidad de la cuenta y prohibición de autoconcesión.

## Puesta en marcha
1. Copia de seguridad y ejecutar `supabase/compartida/actualizar-todo.sql` (aplica lo que falte de `0012`–`0015`; se puede repetir; solo en el esquema `placetaedu`).
2. Variables: `MFA_SECRET_KEY`, `PLACETAID_CLIENT_ID`, `PLACETAONE_API_KEY` (`cuentas:solicitar`), `POSTBECAS_API_KEY` (`postbecas:leer`, `postbecas:beneficiarios`, `postbecas:emitir`), `PLACETAONE_URL` si no es `https://one.laplaceta.org`. Nombres exactos de permisos: los de Placeta One.
3. PlacetaID: registrar el retorno `https://edu.laplaceta.org/api/auth/placetaid/callback`.
4. Placeta One: autorizar el portal `https://edu.laplaceta.org` en el selector.

## Riesgos conocidos
- El token de PlacetaID dura 5 días, viaja en la dirección de retorno y no está ligado a una aplicación: otro portal que lo tenga podría usarlo aquí para entrar. Debe resolverse en PlacetaID (código de un solo uso y audiencia).
- El selector se ha programado según su documentación, sin ver su código.
- Cambiar `MFA_SECRET_KEY` obliga a volver a vincular PlacetaID, elegir cuenta y configurar el segundo factor.
- Antes de activar pagos: revisar el nivel DEVAI (ADR 0002 pide nivel 3) y el texto de privacidad.

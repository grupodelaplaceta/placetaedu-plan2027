# Fuentes de los textos legales
**Estado:** los textos de `src/legal/` son borradores redactados desde la normativa española y de la UE. **No he podido consultar los textos legales vigentes del Grupo de La Placeta.**
Según el README público de Placeta Joven, esos textos se sirven desde el BOLP y no aparecen en buscadores. Hace falta que una persona facilite la dirección o el contenido para alinear: titular y datos registrales, responsable y DPD, bases jurídicas, plazos de conservación, tratamiento de menores y condiciones de pago.
## BOLP
El BOLP es la fuente oficial de los textos legales del Grupo (UE y España) y de valores normativos que consumen otros servicios (por ejemplo, Placeta Joven carga sus términos y su privacidad desde el BOLP con `legal.js`). No he podido localizarlo con buscadores, así que **falta su dirección o el formato de sus documentos**.
Propuesta: que PlacetaEDU use la misma fuente y no una copia. `scripts/build.mjs` descargaría el texto vigente en cada build y lo insertaría en las páginas de `src/legal/`, de modo que nunca difieran. Hasta entonces, los borradores de `src/legal/` se mantienen.
## Datos recogidos de fuentes públicas (a confirmar)
| Dato | Fuente | Uso |
|---|---|---|
| Avenida Pallaresos, Urb. Sant Salvador 10, Portal 113, 43130 Tarragona; junta@laplaceta.org | Ficha pública de Placeta Junior en Google Play | Domicilio y contacto provisionales |
| Acceso con PlacetaID (plid26) en id.laplaceta.org; DIP como identidad | README público de Placeta Joven | `profiles.dip`, TECH-011 |
| Placeta Junior se dirige a menores de 6 a 14 años | Ficha pública en Google Play | Refuerza la cautela con menores en privacidad |
| Pagos con Lemon Squeezy; Vercel y Supabase | README público de Placeta Joven | Proveedores previstos, por confirmar |

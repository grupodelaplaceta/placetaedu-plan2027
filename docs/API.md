# API pública de cursos
Solo lectura, sin datos personales. Pensada para que otras webs del Grupo (Placeta Joven) muestren cursos de PlacetaEDU.

## Endpoints
| Método y ruta | Descripción |
|---|---|
| `GET /pathways` | Cursos exclusivos de Placeta Joven (por defecto) |
| `GET /pathways?audience=public` | Catálogo público |
| `GET /pathways/{slug}` | Detalle de un curso (temario incluido) |
Parámetros: `audience` (`placeta_joven` o `public`), `modality` (`open`, `convenio`, `cisco`), `limit` (1 a 100, por defecto 50) y `offset`. Entradas no válidas devuelven `400`; un curso inexistente, `404`.

## Respuesta (resumen)
```json
{"version":1,"source":"supabase","audience":"placeta_joven","total":3,"count":3,"limit":50,"offset":0,
 "pathways":[{"id":"primer-empleo-digital","slug":"primer-empleo-digital","title":"…","summary":"…","description":"…",
   "modality":"open","modality_label":"Curso abierto","hours":10,"units":5,"level":"Introductorio","audience":"placeta_joven",
   "objectives":["…"],"passing_grade":50,"progress_mode":"percent","certificate":true,
   "cover":{"tone":"a","glyph":"person","url":"https://…/covers/primer-empleo-digital.svg"},
   "syllabus":[{"title":"…","units":[{"title":"…","kind":"Teoría"}]}],
   "links":{"self":"https://…/pathways/primer-empleo-digital","enroll":"https://…/acceder.html?programa=placeta_joven&curso=primer-empleo-digital"}}]}
```
`source` es `supabase` o `static` (datos incluidos en el despliegue, si Supabase no está configurado o no responde).

## Miniaturas
`cover.url` es un SVG autónomo con la roseta original incrustada; es la misma miniatura que ve el estudiante en el catálogo y en el campus. La web consumidora debe permitir `img-src` de este dominio.

## Seguridad
- **CORS** solo para los orígenes de `ALLOWED_ORIGINS` (lista separada por comas).
- **Clave opcional** `PLACETAJOVEN_API_KEY`: si está definida, se exige `Authorization: Bearer …` (comparación en tiempo constante). Úsala solo desde el servidor de la web consumidora: una clave en el navegador es pública.
- Caché: `s-maxage=300` y `stale-while-revalidate=600`, con `ETag` y `304`.
- Los cursos exclusivos solo se devuelven con `audience=placeta_joven`; el RPC `pathways_public` no toca datos personales (lo comprueba un test).
- Pendiente: límite de peticiones en el borde (TECH-018) y probar el despliegue en Vercel (la ruta `/api/pathways` y las reescrituras de `vercel.json` no se han ejecutado allí).

## Variables
`PUBLIC_SITE_URL`, `ALLOWED_ORIGINS`, `PLACETAJOVEN_API_KEY` (opcional), `PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`.

# API pública de cursos

Solo lectura, sin autenticación, sin datos personales. Son ficheros estáticos generados en `npm run build` (`scripts/api.mjs`) y servidos por la CDN: no hay cómputo ni base de datos por petición.

| Recurso | Descripción |
|---|---|
| `GET /api/v1/cursos.json` | Todos los cursos y las modalidades con su total |
| `GET /api/v1/programas/{id}.json` | Cursos de una modalidad: `placeta-joven` o `administracion` |
| `GET /api/v1/cursos/{id}.json` | Un curso |
| `GET /api/v1/portadas/{id}.svg` | Portada 640×400 con la roseta original, sin scripts ni recursos externos |
| `GET /api/v1/openapi.json` | Especificación OpenAPI 3.1 |

## Modalidades
- `placeta-joven`: Exclusiva Placeta Joven.
- `administracion`: Formaciones Administración del Grupo de La Placeta.

Cada curso declara su modalidad en `src/data/courses.json` (`programa`); las modalidades se definen en `src/data/programas.json`. El build falla si un curso usa una modalidad o un acceso desconocidos. Ver TECH-013: la asignación definitiva está pendiente de confirmar.

## Seguridad y consumo
- Solo `GET`, `HEAD` y `OPTIONS`; CORS abierto sin credenciales (`Access-Control-Allow-Credentials` no se envía).
- Caché `public, max-age=300, s-maxage=3600, stale-while-revalidate=86400`.
- Los JSON solo incluyen los campos documentados (prueba automática en `tests/api.test.mjs`).
- Los precios proceden de `scripts/api.mjs` (`ACCESO`) y repiten los textos ya publicados; no se inventan importes.

## Incrustar en otra web
```html
<script type="module" src="https://DOMINIO-DE-PLACETAEDU/js/placeta-cursos.js"></script>
<placeta-cursos programa="placeta-joven" limit="6"></placeta-cursos>
```
Atributos opcionales: `programa`, `limit` (1–50), `titulo-nivel` (2–5), `api` (origen alternativo). Si la web anfitriona usa CSP, debe permitir ese origen en `script-src`, `connect-src` e `img-src`.

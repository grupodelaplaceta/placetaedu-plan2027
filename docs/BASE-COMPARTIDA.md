# Instalación en una base de datos compartida
Estado: **propuesta**, sin aprobar ni ejecutar en un Supabase real.

## Qué hace
`supabase/compartida/instalar.sql` (generado; `node scripts/gen-compartida.mjs`) instala `0001`–`0011` y las semillas en el esquema `placetaedu`, crea los roles `edu_user` (personas) y `edu_server` (solo sus funciones) y los concede a `authenticator`. No escribe en `public`, `auth` ni `storage`.

## Riesgo asumido
El servidor necesita la **clave de firma JWT** del proyecto. Quien la obtenga puede firmar un token de **cualquier rol**, incluido `service_role`, y acceder a los datos de todas las aplicaciones (finanzas, PlacetaID, menores). Los roles limitan errores del código, **no** el robo de la clave. Alternativa recomendada y descartada por ahora: conexión PostgreSQL con usuario restringido.

`edu_user` y `edu_server` también pueden ejecutar las funciones de `public` concedidas a `PUBLIC` (como cualquier rol, incluido el anónimo): conviene revisarlas.

## Antes de ejecutar
1. Copia de seguridad reciente y comprobada.
2. Revisión de quien administra la base.
3. Decidir quién puede ver las variables de Vercel.

## Pasos
1. Ejecutar `instalar.sql` en el SQL Editor. Si falla, no queda nada instalado.
2. En Supabase, añadir `placetaedu` a los esquemas expuestos de la Data API, **sin quitar** los que ya haya.
3. Variables: `PUBLIC_SUPABASE_SCHEMA=placetaedu`, `PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_JWT_SECRET` (o `SUPABASE_JWT_PRIVATE_JWK`). **No** configurar `SUPABASE_SERVICE_ROLE_KEY`.
4. Redesplegar y probar el acceso.

## Límites
Sin logos de centros (usarían `storage`): los certificados salen sin logo. Las migraciones futuras deben aplicarse trasladadas al esquema (el generador solo crea instalaciones nuevas). Desinstalar borra datos: requiere una decisión aparte.

## Pruebas
`npm run test:db:compartida` en un PostgreSQL desechable con tablas ajenas simuladas. No cubre la API de Supabase ni la admisión de los roles propios por su pasarela.

## Actualización 0012 (panel de administración)
En una instalación ya hecha, tras una copia de seguridad, ejecutar en el SQL Editor `supabase/compartida/actualizar-todo.sql`: aplica solo lo que falte de `0012`–`0033`, se puede repetir y es todo o nada. Los archivos `actualizar-00NN.sql` sueltos hacen lo mismo paso a paso. Ver [ACCESO.md](ACCESO.md) y [POSTBECAS.md](POSTBECAS.md).

## Actualización 0027–0029 y cursos nuevos
- Esquema **public** (Supabase estándar): `supabase/aplicar-0027-0029.sql` aplica 0027, 0028 y 0029 y después los cursos y contenidos, en una sola transacción. Exige estar en 0026 y no se aplica dos veces.
- Esquema **placetaedu** (compartida): `actualizar-todo.sql` (hasta 0030) y después `actualizar-contenidos.sql` (se puede repetir).
- **0030** (certificado automático, solo lectura y PostBeca al momento): en public, `supabase/aplicar-0030.sql` después de 0029; en la compartida va dentro de `actualizar-todo.sql` (o `actualizar-0030.sql` suelto).
- Probado en PostgreSQL 16 desechable partiendo de una base en 0026 con los cursos anteriores (`test-db-compartida.sh actualizacion` y una prueba equivalente en public).

## Actualización 0033 (cuentas temporales de Office)
Tras una copia de seguridad, `supabase/compartida/actualizar-0033.sql` (o `actualizar-todo.sql`, que ya la incluye). Requiere 0032. Las funciones `office_temp_*` solo las ejecuta `edu_server`; la tabla nueva solo la lee `edu_user` en sus propias filas. Reversión: `0033_office_temp.down.sql` trasladado a `placetaedu` (antes, dar de baja las cuentas vivas en Microsoft).

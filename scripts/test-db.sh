#!/usr/bin/env bash
# Aplica migraciones y semilla en una base DESECHABLE local, ejecuta las pruebas de autorizacion y prueba las reversiones.
# Uso: PGHOST=localhost PGUSER=postgres scripts/test-db.sh   (necesita psql y permiso para crear bases y roles)
set -euo pipefail
cd "$(dirname "$0")/.."
case "${PGHOST:-}" in localhost|127.0.0.1|/*) ;; *) echo "PGHOST debe ser local (localhost, 127.0.0.1 o un socket). No se usa contra servidores remotos." >&2; exit 2;; esac
DB="placetaedu_test_$$"
q() { PGOPTIONS='-c client_min_messages=warning' psql -X -q -v ON_ERROR_STOP=1 "$@"; }
limpia() { q -d postgres -c "drop database if exists $DB" -c 'drop role if exists anon' -c 'drop role if exists authenticated' -c 'drop role if exists service_role' >/dev/null; }
q -d postgres -c 'select 1' >/dev/null || { echo "No se puede conectar con PostgreSQL." >&2; exit 2; }
if [ "$(q -d postgres -Atc "select count(*) from pg_roles where rolname in ('anon','authenticated','service_role')")" != 0 ]; then
  echo "Ya existen roles de Supabase en este servidor: usa un PostgreSQL desechable." >&2; exit 2; fi
q -d postgres -c "create database $DB"; trap limpia EXIT
q -d "$DB" -f tests/db/supabase-stub.sql
for f in $(ls supabase/migrations/*.sql | grep -v '\.down\.sql$'); do echo "aplica $f"; q -d "$DB" -f "$f"; done
q -d "$DB" -f supabase/seed.sql -f supabase/seed-contenidos.sql >/dev/null
q -d "$DB" -f supabase/seed-contenidos.sql >/dev/null   # idempotente
echo "reversion y reaplicacion de 0011 (sin cuentas)"
q -d "$DB" -f supabase/migrations/0031_postbeca_motivo.down.sql -f supabase/migrations/0030_certificado_y_pagos.down.sql -f supabase/migrations/0026_cuenta_joven.down.sql -f supabase/migrations/0025_correos.down.sql -f supabase/migrations/0024_avisos_correo.down.sql -f supabase/migrations/0023_pagos_automaticos.down.sql -f supabase/migrations/0022_responsable.down.sql -f supabase/migrations/0021_cisco_incluido.down.sql -f supabase/migrations/0020_liquidacion_viernes.down.sql -f supabase/migrations/0019_autopago_postbeca.down.sql -f supabase/migrations/0018_vouchers_postbeca.down.sql -f supabase/migrations/0017_asignacion_postbeca.down.sql -f supabase/migrations/0016_postbeca_modulos.down.sql -f supabase/migrations/0015_fondos_curso.down.sql -f supabase/migrations/0014_postbecas.down.sql -f supabase/migrations/0013_centros.down.sql -f supabase/migrations/0012_admin_mfa.down.sql -f supabase/migrations/0011_acceso_propio.down.sql -f supabase/migrations/0011_acceso_propio.sql -f supabase/migrations/0012_admin_mfa.sql -f supabase/migrations/0013_centros.sql -f supabase/migrations/0014_postbecas.sql -f supabase/migrations/0015_fondos_curso.sql -f supabase/migrations/0016_postbeca_modulos.sql -f supabase/migrations/0017_asignacion_postbeca.sql -f supabase/migrations/0018_vouchers_postbeca.sql -f supabase/migrations/0019_autopago_postbeca.sql -f supabase/migrations/0020_liquidacion_viernes.sql -f supabase/migrations/0021_cisco_incluido.sql -f supabase/migrations/0022_responsable.sql -f supabase/migrations/0023_pagos_automaticos.sql -f supabase/migrations/0024_avisos_correo.sql -f supabase/migrations/0025_correos.sql -f supabase/migrations/0026_cuenta_joven.sql -f supabase/migrations/0030_certificado_y_pagos.sql -f supabase/migrations/0031_postbeca_motivo.sql
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f tests/db/seguridad.sql 2>&1 >/dev/null | sed 's/^psql:[^ ]* NOTICE:  //'
echo "reversion y reaplicacion de 0030 a 0027"
q -d "$DB" -f supabase/migrations/0031_postbeca_motivo.down.sql -f supabase/migrations/0030_certificado_y_pagos.down.sql -f supabase/migrations/0029_soporte_cisco.down.sql -f supabase/migrations/0028_curso_excel.down.sql -f supabase/migrations/0027_cursos_ia.down.sql -f supabase/migrations/0027_cursos_ia.sql -f supabase/migrations/0028_curso_excel.sql -f supabase/migrations/0029_soporte_cisco.sql -f supabase/migrations/0030_certificado_y_pagos.sql -f supabase/migrations/0031_postbeca_motivo.sql
echo "reversion y reaplicacion de 0010 a 0006"
q -d "$DB" -f supabase/migrations/0031_postbeca_motivo.down.sql -f supabase/migrations/0030_certificado_y_pagos.down.sql -f supabase/migrations/0010_correo.down.sql -f supabase/migrations/0009_editor_examenes.down.sql -f supabase/migrations/0008_instructor.down.sql -f supabase/migrations/0007_cuestionarios.down.sql -f supabase/migrations/0006_endurecimiento.down.sql -f supabase/migrations/0006_endurecimiento.sql -f supabase/migrations/0007_cuestionarios.sql -f supabase/migrations/0008_instructor.sql -f supabase/migrations/0009_editor_examenes.sql -f supabase/migrations/0010_correo.sql

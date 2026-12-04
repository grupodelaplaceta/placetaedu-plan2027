#!/usr/bin/env bash
# Instala en una base DESECHABLE con tablas ajenas, repite las pruebas de autorizacion en el esquema propio
# y comprueba que public, auth y storage no cambian. Uso: PGHOST=localhost PGUSER=postgres scripts/test-db-compartida.sh
set -euo pipefail
cd "$(dirname "$0")/.."
case "${PGHOST:-}" in localhost|127.0.0.1|/*) ;; *) echo "PGHOST debe ser local." >&2; exit 2;; esac
DB="placetaedu_comp_$$"; TMP=$(mktemp -d)
q() { PGOPTIONS='-c client_min_messages=warning' psql -X -q -v ON_ERROR_STOP=1 "$@"; }
if [ "$(q -d postgres -Atc "select count(*) from pg_roles where rolname in ('anon','authenticated','service_role','authenticator','edu_user','edu_server')")" != 0 ]; then
  echo "Ya existen roles de Supabase: usa un PostgreSQL desechable." >&2; exit 2; fi
q -d postgres -c "create database $DB"
trap 'q -d postgres -c "drop database if exists $DB" -c "drop role if exists anon" -c "drop role if exists authenticated" -c "drop role if exists service_role" -c "drop role if exists edu_user" -c "drop role if exists edu_server" -c "drop role if exists authenticator" >/dev/null; rm -rf "$TMP"' EXIT
q -d "$DB" -f tests/db/supabase-stub.sql -f tests/db/ajenas.sql
foto() { pg_dump -d "$DB" --schema-only -n public -n auth -n storage | grep -v '^\\\(un\)\?restrict'; q -d "$DB" -Atc 'select * from public.profiles; select * from public.audit_log; select count(*) from auth.users'; }
foto > "$TMP/antes"
if [ "${1:-}" = actualizacion ]; then   # instalacion anterior (0001-0011) mas la actualizacion
  node -e "import('./scripts/gen-compartida.mjs').then(m=>process.stdout.write(m.genera('0011')))" > "$TMP/anterior.sql"
  q -d "$DB" -f "$TMP/anterior.sql" -f supabase/compartida/actualizar-0012.sql -f supabase/compartida/actualizar-todo.sql -f supabase/compartida/actualizar-todo.sql -f supabase/compartida/actualizar-contenidos.sql -f supabase/compartida/actualizar-contenidos.sql >/dev/null
else q -d "$DB" -f supabase/compartida/instalar.sql >/dev/null; fi
foto > "$TMP/despues"
diff "$TMP/antes" "$TMP/despues" || { echo "FALLA: la instalacion ha modificado public, auth o storage" >&2; exit 1; }
echo "ok: public, auth y storage sin cambios"
if q -d "$DB" -f supabase/compartida/instalar.sql >/dev/null 2>&1; then echo "FALLA: se instalo dos veces" >&2; exit 1; fi
echo "ok: no se instala dos veces"
q -d "$DB" -f tests/db/compartida.sql >/dev/null 2>&1 || { q -d "$DB" -f tests/db/compartida.sql; exit 1; }
q -d "$DB" -f supabase/compartida/diagnostico-postbeca.sql >/dev/null   # el diagnostico de PostBeca funciona sobre la compartida
echo "ok: aislamiento de roles"
node -e "import('./scripts/gen-compartida.mjs').then(m=>{const fs=require('fs');process.stdout.write('set search_path = placetaedu, extensions;\n'+m.traslada(fs.readFileSync('tests/db/seguridad.sql','utf8')))})" > "$TMP/seguridad.sql"
q -d "$DB" -c 'grant usage on schema placetaedu to anon'
psql -X -q -v ON_ERROR_STOP=1 -d "$DB" -f "$TMP/seguridad.sql" 2>&1 >/dev/null | sed 's/^psql:[^ ]* NOTICE:  //'

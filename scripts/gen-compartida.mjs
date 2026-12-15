// Genera la instalacion en un esquema propio ("placetaedu") para una base de datos COMPARTIDA con otras aplicaciones.
// Parte de las migraciones y las traslada: public -> esquema propio, roles propios y ninguna escritura en public, auth ni storage.
//   node scripts/gen-compartida.mjs   ->  supabase/compartida/instalar.sql
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const lee = (f) => readFileSync(join(ROOT, f), 'utf8');
function corta(sql, desde, hasta, nuevo = '') {
  const a = sql.indexOf(desde), b = hasta === null ? sql.length : sql.indexOf(hasta, a);
  if (a < 0 || b < 0) throw new Error(`No se encuentra el fragmento: ${desde}`);
  return sql.slice(0, a) + nuevo + sql.slice(hasta === null ? sql.length : b);
}
export const traslada = (sql) => sql
  .replace(/references auth\.users/gi, 'references placetaedu.users')
  .replace(/\bauth\.(uid|jwt|role)\(/g, 'placetaedu.$1(')
  .replace(/\bpublic\./g, 'placetaedu.')
  .replace(/\bschema public\b/g, 'schema placetaedu')
  .replace(/\bauthenticated\b/g, 'edu_user')
  .replace(/\bservice_role\b/g, 'edu_server');

const CUENTAS = `create table placetaedu.users (
  id uuid primary key default gen_random_uuid(),
  google_sub text unique check (char_length(google_sub) between 1 and 255),
  email text,
  name text check (char_length(name) <= 120),
  created_at timestamptz not null default now(),
  last_login_at timestamptz
);`;

function ajusta(nombre, sql) {
  if (nombre.startsWith('0001')) sql = corta(sql, 'create trigger on_auth_user_created', 'execute function', '') .replace(/^execute function public\.handle_new_user\(\);\n/m, '');
  if (nombre.startsWith('0005')) sql = corta(sql, '-- Logos de los centros', '-- Permisos y RLS');
  if (nombre.startsWith('0011')) {   // la tabla de cuentas ya existe y no hay nada que copiar ni repuntar
    sql = corta(sql, 'create table public.users (', 'create unique index users_email_unico');
    sql = corta(sql, 'insert into public.users (id, email) select', 'create function public.handle_new_account');
  }
  return sql;
}

const FUNCIONES_SERVIDOR = ['auth_session_aal(text)', 'auth_mfa_start(text, text)', 'auth_mfa_attempt(text)', 'auth_mfa_success(text, bigint)'];
const SERVIDOR_0014 = ['auth_placetaid_link(text, text, text, timestamptz)', 'auth_placetaid_login(text, text, timestamptz, text, int)', 'auth_account_context(text)', 'auth_selector_set(text, text)', 'auth_account_save(text, text, text, text)', 'postbeca_admin(text)', 'postbeca_list(text)', 'postbeca_claim(text, uuid, uuid, numeric)', 'postbeca_update(text, uuid, text, numeric, uuid, text)'];
const vigentes0014 = (hasta) => SERVIDOR_0014.filter((f) => hasta < '0026' || !/^auth_(selector_set|account_save)\(/.test(f));
const SERVIDOR_0017 = ['postbeca_list(text)', 'postbeca_assign(text, uuid)', 'postbeca_assigned_result(text, uuid, text, uuid, text)'];
const vigentes0017 = (hasta) => SERVIDOR_0017.filter((f) => hasta < '0019' || !f.startsWith('postbeca_assigned_result'));
const SERVIDOR_0019 = ['postbeca_assigned_result(text, uuid, text, uuid, text, text)'];
const SERVIDOR_0020 = ['postbeca_auto_set(text, boolean)', 'postbeca_auto_state(text)', 'postbeca_cron_list()', 'postbeca_cron_assign(uuid)', 'postbeca_cron_result(uuid, text, uuid, text, text)'];
const SERVIDOR_0021 = ['postbeca_list(text)'];
const SERVIDOR_0023 = ['postbeca_sync_cron()', 'postbeca_sync_own(text)', 'postbeca_sync_admin(text, uuid)', 'postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text)', 'postbeca_panel(text)'];
const SERVIDOR_0025 = ['email_set_news(uuid, boolean)', 'enqueue_course_digest(int, int)'];
const SERVIDOR_0026 = ['auth_selector_set(text, text, boolean)', 'auth_account_save(text, text, text, text, text)'];
const SERVIDOR_0027 = ['curso_ia_actor(text)', 'curso_ia_cuota(text)', 'curso_ia_guarda(text, jsonb)'];
const SERVIDOR_0028 = ['lab_contexto(text, uuid)', 'lab_registra(text, uuid, numeric, jsonb, text)'];
const SERVIDOR_0029 = ['support_escalate()'];
const SERVIDOR_0030 = ['certificate_sweep()'];
const SERVIDOR_0031 = ['postbeca_motivo(text, uuid)'];
const SERVIDOR_0032 = ['postbeca_pagos_para_todos()'];
const SERVIDOR_0033 = ['office_temp_matricula(uuid)', 'office_temp_alumno(uuid)', 'office_temp_vigente(uuid)', 'office_temp_upn_usado(text)', 'office_temp_crea(uuid, uuid, uuid, text, text)',
  'office_temp_actualiza(uuid, jsonb)', 'office_temp_altas_nuevas()', 'office_temp_altas_pendientes()', 'office_temp_para_baja()'];
const servidor = { '0027': SERVIDOR_0027, '0028': SERVIDOR_0028, '0029': SERVIDOR_0029, '0030': SERVIDOR_0030, '0031': SERVIDOR_0031, '0032': SERVIDOR_0032, '0033': SERVIDOR_0033, '0012': FUNCIONES_SERVIDOR, '0014': SERVIDOR_0014, '0015': ['postbeca_list(text)'], '0016': ['postbeca_list(text)'], '0017': SERVIDOR_0017, '0019': SERVIDOR_0019, '0020': SERVIDOR_0020, '0021': SERVIDOR_0021, '0023': SERVIDOR_0023, '0025': SERVIDOR_0025, '0026': SERVIDOR_0026 };
const ajustaPermisos = (n) => (servidor[n] ? `revoke execute on function ${servidor[n].map((f) => 'placetaedu.' + f).join(', ')} from edu_user;\n` : '');
// Marca de version: una tabla o indice, o una funcion si lleva parentesis.
const existe = (m) => (m.includes('(') ? `to_regprocedure('placetaedu.${m}')` : `to_regclass('placetaedu.${m}')`);
// Un solo archivo que aplica las actualizaciones que falten, sin tocar las ya aplicadas.
export function completa() {
  const bloques = Object.entries(ACTUALIZACIONES).map(([n, [archivo, que, , nueva]]) => `-- ===== ${n} (${que})
do $m${n}$ begin
  if ${existe(nueva)} is null then
    execute $q${n}$
set local search_path = placetaedu, extensions;
${traslada(lee(`supabase/migrations/${archivo}`))}
${ajustaPermisos(n)}$q${n}$;
    raise notice 'Aplicada ${n}';
  else raise notice '${n} ya estaba aplicada';
  end if;
end $m${n}$;`);
  return revisa(`-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion completa del esquema "placetaedu" (ya instalado). Solo crea lo que falte. Todo o nada. Se puede repetir.
begin;
do $$ begin if to_regclass('placetaedu.sessions') is null then raise exception 'PlacetaEDU no esta instalado: ejecuta instalar.sql'; end if; end $$;
${bloques.join('\n')}
commit;
`);
}
// Actualizacion de una instalacion compartida ya hecha con 0001-0011.
const ACTUALIZACIONES = {
  '0012': ['0012_admin_mfa.sql', 'segundo factor y panel', 'sessions', 'mfa'],
  '0013': ['0013_centros.sql', 'centros e instructores', 'mfa', 'centers'],
  '0014': ['0014_postbecas.sql', 'PlacetaID y PostBecas', 'centers', 'postbecas'],
  '0015': ['0015_fondos_curso.sql', 'fondo de cada curso', 'postbecas', 'course_funds'],
  '0016': ['0016_postbeca_modulos.sql', 'PostBeca por modulos', 'course_funds', 'postbecas_matricula_estado'],
  '0017': ['0017_asignacion_postbeca.sql', 'asignar y pagar, tipos de curso', 'postbecas_matricula_estado', 'postbeca_assigned'],
  '0018': ['0018_vouchers_postbeca.sql', 'vouchers de 30 dias', 'postbeca_assigned', 'postbeca_vouchers'],
  '0019': ['0019_autopago_postbeca.sql', 'autopago al asignar', 'postbeca_vouchers', 'postbecas_autopago'],
  '0020': ['0020_liquidacion_viernes.sql', 'liquidacion de los viernes', 'postbecas_autopago', 'postbeca_auto'],
  '0021': ['0021_cisco_incluido.sql', 'Cisco incluido en el curso', 'postbeca_auto', 'course_funds_fondo'],
  '0022': ['0022_responsable.sql', 'responsable unico ante Placeta One', 'course_funds_fondo', 'postbeca_auto_actor'],
  '0023': ['0023_pagos_automaticos.sql', 'pagos automaticos', 'postbeca_auto_actor', 'postbeca_sync'],
  '0024': ['0024_avisos_correo.sql', 'avisos por correo', 'postbeca_sync', 'email_outbox_avisos'],
  '0025': ['0025_correos.sql', 'correos y boletin', 'email_outbox_avisos', 'email_outbox_boletin'],
  '0026': ['0026_cuenta_joven.sql', 'cuenta Joven para la PostBeca', 'email_outbox_boletin', 'bank_accounts_joven'],
  '0027': ['0027_cursos_ia.sql', 'cursos con IA', 'bank_accounts_joven', 'curso_ia_usos'],
  '0028': ['0028_curso_excel.sql', 'convocatorias, plazas y laboratorios', 'curso_ia_usos', 'lab_attempts'],
  '0029': ['0029_soporte_cisco.sql', 'soporte y Cisco a peticion', 'lab_attempts', 'support_threads'],
  '0030': ['0030_certificado_y_pagos.sql', 'certificado automatico, solo lectura y PostBeca al momento', 'support_threads', 'postbeca_sync_reservada'],
  '0031': ['0031_postbeca_motivo.sql', 'motivo de PostBeca sin pagos', 'postbeca_sync_reservada', 'postbeca_motivo(text, uuid)'],
  '0032': ['0032_pagos_para_todos.sql', 'PostBeca para todas las matriculas', 'postbeca_motivo(text, uuid)', 'postbeca_pagos_para_todos()'],
  '0033': ['0033_office_temp.sql', 'cuentas temporales de Office', 'postbeca_pagos_para_todos()', 'dotaciones_office_temp']
};
// Cursos y contenidos (semillas): se pueden repetir; crean los cursos nuevos y sus primeras convocatorias.
export function contenidos() {
  const cuerpo = ['seed.sql', 'seed-contenidos.sql'].map((f) => `\n-- ===== ${f}\n${traslada(lee(`supabase/${f}`)).replace(/^\s*(begin|commit);\s*$/gim, '')}`).join('\n');
  return revisa(`-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Cursos, contenidos y convocatorias del esquema "placetaedu". Requiere 0029. Se puede repetir. Todo o nada.
begin;
do $$ begin if to_regclass('placetaedu.support_threads') is null then raise exception 'Aplica antes actualizar-todo.sql (hasta 0029)'; end if; end $$;
set local search_path = placetaedu, extensions;
${cuerpo}
commit;
`);
}
export function actualizacion(n) {
  const [archivo, que, previa, nueva] = ACTUALIZACIONES[n];
  const sql = traslada(lee(`supabase/migrations/${archivo}`));
  return revisa(`-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion ${n} (${que}) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if ${existe(previa)} is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if ${existe(nueva)} is not null then raise exception 'La actualizacion ${n} ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
${sql}
${ajustaPermisos(n)}commit;
`);
}
function revisa(salida) {
  const resto = salida.replace(/^\s*--.*$/gm, '').replace(/--[^'\n]*$/gm, '');
  const prohibido = /\bpublic\.|\bauth\.|\bstorage\.|\bauthenticated\b|\bservice_role\b/.exec(resto);
  if (prohibido) throw new Error(`La instalacion compartida aun menciona "${prohibido[0]}"`);
  return salida;
}

export function genera(hasta = '9999') {
  const migraciones = readdirSync(join(ROOT, 'supabase/migrations')).filter((f) => f.endsWith('.sql') && !f.endsWith('.down.sql') && f.slice(0, 4) <= hasta).sort();
  // Las semillas actuales necesitan las columnas de 0028: una instalacion anterior (pruebas de actualizacion) va sin ellas.
  const semillas = hasta >= '0028' ? [['seed.sql', lee('supabase/seed.sql')], ['seed-contenidos.sql', lee('supabase/seed-contenidos.sql')]] : [];
  const cuerpo = [...migraciones.map((f) => [f, ajusta(f, lee(`supabase/migrations/${f}`))]), ...semillas]
    .map(([f, s]) => `\n-- ===== ${f}\n${traslada(s).replace(/^\s*(begin|commit);\s*$/gim, '')}`).join('\n');
  const salida = `-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- PlacetaEDU en el esquema "placetaedu" de una base COMPARTIDA. ESTADO: propuesta, pendiente de aprobacion y revision.
-- Antes: copia de seguridad reciente y revision de quien administra la base. Todo o nada (una sola transaccion).
begin;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'placetaedu') then raise exception 'El esquema placetaedu ya existe: no se instala nada'; end if;
  if exists (select 1 from pg_roles where rolname in ('edu_user', 'edu_server')) then raise exception 'Los roles edu_user o edu_server ya existen: no se instala nada'; end if;
end $$;
create role edu_user nologin noinherit;
create role edu_server nologin noinherit;
grant edu_user, edu_server to authenticator;            -- la API puede adoptar estos roles segun el token
create schema placetaedu;
grant usage on schema placetaedu to edu_user, edu_server, anon;
grant usage on schema extensions to edu_user, edu_server;
set local search_path = placetaedu, extensions;
-- Identidad leida del token, sin depender del esquema auth.
create function placetaedu.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function placetaedu.uid() returns uuid language sql stable as $$ select nullif(placetaedu.jwt() ->> 'sub', '')::uuid $$;
create function placetaedu.role() returns text language sql stable as $$ select placetaedu.jwt() ->> 'role' $$;
grant execute on function placetaedu.jwt(), placetaedu.uid(), placetaedu.role() to edu_user, edu_server, anon;
-- Equivale a los permisos por defecto que daban las migraciones en "public"; despues cada una los recorta y RLS filtra filas.
alter default privileges in schema placetaedu grant all on tables to edu_user;
alter default privileges in schema placetaedu grant execute on functions to edu_user;
${CUENTAS}
${cuerpo}

-- ===== cierre de permisos
revoke execute on all functions in schema placetaedu from public;
grant execute on function placetaedu.jwt(), placetaedu.uid(), placetaedu.role() to edu_user, edu_server, anon;
-- El servidor solo ejecuta sus funciones; no lee ni escribe tablas.
grant execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text),
  placetaedu.enqueue_inactivity_reminders(int, int), placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(),
  placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean),
  placetaedu.issue_certificate(uuid) to edu_server;
${hasta >= '0012' ? `grant execute on function ${FUNCIONES_SERVIDOR.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
revoke execute on function ${FUNCIONES_SERVIDOR.map((f) => 'placetaedu.' + f).join(', ')} from edu_user;` : ''}
${hasta >= '0014' ? `grant execute on function ${vigentes0014(hasta).map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
revoke execute on function ${vigentes0014(hasta).map((f) => 'placetaedu.' + f).join(', ')} from edu_user;` : ''}
${hasta >= '0017' ? `grant execute on function ${vigentes0017(hasta).map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
revoke execute on function ${vigentes0017(hasta).map((f) => 'placetaedu.' + f).join(', ')} from edu_user;` : ''}
${hasta >= '0019' ? `grant execute on function ${SERVIDOR_0019.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0019')}` : ''}
${hasta >= '0020' ? `grant execute on function ${SERVIDOR_0020.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0020')}` : ''}
${hasta >= '0021' ? `grant execute on function ${SERVIDOR_0021.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0021')}` : ''}
${hasta >= '0023' ? `grant execute on function ${SERVIDOR_0023.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0023')}` : ''}
${hasta >= '0025' ? `grant execute on function ${SERVIDOR_0025.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0025')}` : ''}
${hasta >= '0026' ? `grant execute on function ${SERVIDOR_0026.map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos('0026')}` : ''}
${['0027', '0028', '0029', '0030', '0031', '0032', '0033'].filter((n) => hasta >= n).map((n) => `grant execute on function ${servidor[n].map((f) => 'placetaedu.' + f).join(', ')} to edu_server;
${ajustaPermisos(n)}`).join('\n')}
revoke execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text),
  placetaedu.enqueue_inactivity_reminders(int, int), placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(),
  placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean) from edu_user;
commit;
`;
  return revisa(salida);
}
if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  writeFileSync(join(ROOT, 'supabase/compartida/instalar.sql'), genera());
  writeFileSync(join(ROOT, 'supabase/compartida/actualizar-todo.sql'), completa());
  for (const n of Object.keys(ACTUALIZACIONES)) writeFileSync(join(ROOT, `supabase/compartida/actualizar-${n}.sql`), actualizacion(n));
  writeFileSync(join(ROOT, 'supabase/compartida/actualizar-contenidos.sql'), contenidos());
  // Base en el esquema public (Supabase estandar): 0027-0029 y semillas en un solo archivo, todo o nada.
  const pub = ['migrations/0027_cursos_ia.sql', 'migrations/0028_curso_excel.sql', 'migrations/0029_soporte_cisco.sql', 'seed.sql', 'seed-contenidos.sql']
    .map((f) => `\n-- ===== ${f}\n${lee(`supabase/${f}`).replace(/^\s*(begin|commit);\s*$/gim, '')}`).join('\n');
  writeFileSync(join(ROOT, 'supabase/aplicar-0027-0029.sql'), `-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- PlacetaEDU en el esquema public: aplica 0027 (cursos con IA), 0028 (convocatorias, plazas, laboratorios y retirada de los cursos
-- anteriores) y 0029 (soporte y Cisco a peticion), y despues los cursos y contenidos. Requiere 0001-0026. Todo o nada.
-- ESTADO: propuesta pendiente de aprobacion humana (ADR 0006 y 0007). Antes: copia de seguridad.
begin;
do $$ begin
  if to_regclass('public.bank_accounts_joven') is null then raise exception 'Falta aplicar hasta 0026'; end if;
  if to_regclass('public.support_threads') is not null then raise exception '0029 ya esta aplicada: para actualizar contenidos ejecuta solo seed.sql y seed-contenidos.sql'; end if;
end $$;
${pub}
commit;
`);
  writeFileSync(join(ROOT, 'supabase/aplicar-0030.sql'), `-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- PlacetaEDU en el esquema public: aplica 0030 (certificado automatico, curso en solo lectura y PostBeca al momento). Requiere 0029. Todo o nada.
-- ESTADO: propuesta pendiente de aprobacion humana (ADR 0008). Antes: copia de seguridad.
begin;
do $$ begin
  if to_regclass('public.support_threads') is null then raise exception 'Falta aplicar hasta 0029 (aplicar-0027-0029.sql)'; end if;
  if to_regclass('public.postbeca_sync_reservada') is not null then raise exception '0030 ya esta aplicada'; end if;
end $$;
${lee('supabase/migrations/0030_certificado_y_pagos.sql').replace(/^\s*(begin|commit);\s*$/gim, '')}
commit;
`);
}

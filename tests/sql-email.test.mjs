import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const sql = readFileSync(join(ROOT, 'supabase/migrations/0005_email.sql'), 'utf8');
const quita = (s) => s.replace(/--.*$/gm, '');

test('cola: tope diario de 2000 en ventana de 24 h y reserva solo para lo aplazable', () => {
  assert.match(sql, /daily_limit < 1 or daily_limit > 2000/);
  assert.match(sql, /status in \('sending', 'sent'\) and coalesce\(o\.sent_at, o\.claimed_at\) > now\(\) - interval '24 hours'/);
  assert.match(sql, /usados \+ orden\.rn <= daily_limit and \(orden\.priority < 3 or usados \+ orden\.rn <= daily_limit - reserve\)/);
  assert.match(sql, /order by o\.priority, o\.created_at/); assert.match(sql, /reserve >= daily_limit/);
});
test('cola: las funciones del servidor exigen service_role y no se conceden a clientes', () => {
  for (const f of ['claim_email_batch', 'email_requeue_stuck', 'email_mark', 'email_release', 'email_set_reminders', 'enqueue_inactivity_reminders']) {
    const cuerpo = quita(sql).split(new RegExp(`create function public\\.${f}\\b`))[1].split('end $$;')[0];
    assert.match(cuerpo, /auth\.role\(\), ''\) <> 'service_role'/, f);
  }
  const grants = quita(sql).split('\n').filter((l) => /^grant /i.test(l)).join('\n');
  assert.ok(!/claim_email_batch|email_mark|email_release|email_set_reminders|enqueue_inactivity|queue_email/.test(grants), 'no se conceden a clientes');
  assert.match(sql, /alter table public\.email_outbox enable row level security/); assert.ok(!/create policy [^;]*on public\.email_outbox for (insert|update|delete)/.test(sql));
});
test('recordatorios: cada N dias de inactividad, maximo, solo cuentas activas y sin baja, deduplicados', () => {
  const f = quita(sql).split('create function public.enqueue_inactivity_reminders')[1].split('end $$;')[0];
  for (const s of ["e.status = 'active'", "pr.status = 'active'", 'pr.email_reminders', 'e.last_activity_at <= now() - make_interval(days => dias)', 'last_reminder_at', 'e.reminders_sent < maximo', "'reminder:' || id", 'on conflict (dedupe_key) do nothing']) assert.ok(f.includes(s), s);
  assert.match(sql, /dias int default 10, maximo int default 3/); assert.match(sql, /create trigger activity_touch after insert or update on public\.activity_progress/);
  assert.match(sql, /last_activity_at = now\(\), reminders_sent = 0/);
});
test('correos transaccionales: certificado (urgente), alta Cisco (urgente) y notas de modulo', () => {
  assert.match(sql, /'certificado', 1::smallint/); assert.match(sql, /'cisco_alta', 1::smallint/); assert.match(sql, /'notas_modulo', 2::smallint/);
  assert.match(sql, /create trigger certificate_email after insert on public\.certificates/); assert.match(sql, /create trigger module_grade_email after insert on public\.module_grades/);
  assert.match(sql, /if nuevo = 'active' then\s+perform public\.queue_email/); assert.match(sql, /'cisco', c\.modality = 'cisco'/);
});
test('notas de modulo: automaticas o manuales segun el curso', () => {
  assert.match(sql, /grading_mode text not null default 'auto' check \(grading_mode in \('auto', 'manual'\)\)/);
  assert.match(sql, /<> 'auto' then return new/); assert.match(sql, /<> 'manual' then raise exception/); assert.match(sql, /if total > 0 and total = hechas then/);
  assert.match(sql, /if not public\.is_course_owner\(c\.id\) then perform public\.require_admin\(\)/);
});
test('certificados: emision solo servidor/administracion y datos del centro guardados al emitir', () => {
  const f = quita(sql).split('create function public.issue_certificate')[1].split('end $$;')[0];
  assert.match(f, /<> 'service_role' then perform public\.require_admin\(\)/); assert.match(f, /if not g\.passed then raise exception/); assert.match(f, /grp\.center_name, grp\.center_logo_path/);
  assert.match(sql, /add column center_name text,\s+-- instantanea/); assert.match(sql, /unique_violation/);
});
test('logos de centros: bucket privado PNG/JPEG de 1 MB, ruta por grupo y permisos solo admin o instructor del grupo', () => {
  assert.match(sql, /values \('center-logos', 'center-logos', false, 1048576, array\['image\/png', 'image\/jpeg'\]\)/);
  assert.match(sql, /center_logo_path like 'groups\/' \|\| id::text \|\| '\/%'/);
  for (const op of ['select', 'insert', 'update', 'delete']) { const p = quita(sql).split(`create policy center_logos_${op} on storage.objects`)[1].split(';')[0]; assert.match(p, /public\.has_role\('admin'\)/); assert.match(p, /g\.instructor_id = auth\.uid\(\)/); assert.ok(!/public\s*=\s*true/.test(p)); }
});
test('migracion 0005 reversible y sin credenciales', () => {
  const down = readFileSync(join(ROOT, 'supabase/migrations/0005_email.down.sql'), 'utf8');
  for (const s of ['drop table if exists public.email_outbox, public.module_grades', 'drop function if exists public.email_set_reminders', "drop policy if exists center_logos_select"]) assert.ok(down.includes(s), s);
  assert.ok(!/GMAIL_|client_secret|refresh_token/i.test(sql));
});

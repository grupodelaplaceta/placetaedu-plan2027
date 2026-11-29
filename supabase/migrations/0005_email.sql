-- PlacetaEDU · correo (Gmail API): cola con prioridades y tope diario, recordatorios por inactividad, certificados con firma y
-- logo de la entidad, altas Cisco y notas de modulo. ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0005_email.down.sql.
-- El envio real lo hace api/cron/email.mjs con la clave service_role (solo servidor). La cola no guarda credenciales de Gmail.

alter table public.profiles add column email_reminders boolean not null default true;
alter table public.courses add column grading_mode text not null default 'auto' check (grading_mode in ('auto', 'manual'));
alter table public.groups add column center_logo_path text
  check (center_logo_path is null or (center_logo_path ~ '^groups/[0-9a-f-]{36}/[A-Za-z0-9._-]{1,80}$' and center_logo_path like 'groups/' || id::text || '/%'));
alter table public.enrollments
  add column last_activity_at timestamptz not null default now(),
  add column reminders_sent int not null default 0,
  add column last_reminder_at timestamptz;
alter table public.certificates
  add column final_score numeric(5,2), add column min_score numeric(5,2), add column modality text,
  add column center_name text,                        -- instantanea al emitir: no cambia si la entidad se edita despues
  add column center_logo_path text;

create table public.module_grades (
  enrollment_id uuid not null references public.enrollments (id) on delete cascade,
  module_id uuid not null references public.modules (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  mode text not null check (mode in ('auto', 'manual')),
  comment text check (char_length(comment) <= 500),
  graded_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  primary key (enrollment_id, module_id)
);
create table public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  template text not null check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo')),
  priority smallint not null check (priority between 1 and 3),     -- 1 urgente, 2 normal, 3 aplazable (recordatorios)
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'cancelled')),
  attempts int not null default 0,
  not_before timestamptz not null default now(),
  claimed_at timestamptz, sent_at timestamptz, error text check (char_length(error) <= 300),
  dedupe_key text unique,
  created_at timestamptz not null default now()
);
create index on public.email_outbox (status, priority, created_at);
create index on public.email_outbox (sent_at);

-- Cola
create function public.queue_email(uid uuid, tpl text, prio smallint, datos jsonb, dedupe text) returns void
language sql security definer set search_path = '' as $$
  insert into public.email_outbox (user_id, template, priority, payload, dedupe_key)
  select uid, tpl, prio, datos, dedupe from public.profiles p where p.id = uid and p.email is not null
  on conflict (dedupe_key) do nothing;
$$;

-- Actividad: reinicia la cuenta de inactividad
create function public.touch_activity() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.enrollments set last_activity_at = now(), reminders_sent = 0, last_reminder_at = null
   where user_id = new.user_id and course_id = (select a.course_id from public.activities a where a.id = new.activity_id);
  return new;
end $$;
create trigger activity_touch after insert or update on public.activity_progress for each row execute function public.touch_activity();

-- Notas de modulo: automaticas (cuando todas las actividades evaluables tienen nota) o manuales (las publica el instructor)
create function public.auto_module_grade() returns trigger
language plpgsql security definer set search_path = '' as $$
declare a public.activities; e public.enrollments; total int; hechas int; media numeric;
begin
  select * into a from public.activities where id = new.activity_id;
  if a.module_id is null or not a.graded then return new; end if;
  if (select grading_mode from public.courses where id = a.course_id) <> 'auto' then return new; end if;
  select * into e from public.enrollments where user_id = new.user_id and course_id = a.course_id and status in ('active', 'completed');
  if not found then return new; end if;
  select count(*), count(p.score), sum(p.score * x.weight) / nullif(sum(x.weight), 0) into total, hechas, media
    from public.activities x left join public.activity_progress p on p.activity_id = x.id and p.user_id = new.user_id
   where x.module_id = a.module_id and x.graded and x.weight > 0;
  if total > 0 and total = hechas then
    insert into public.module_grades (enrollment_id, module_id, score, mode) values (e.id, a.module_id, round(media, 2), 'auto') on conflict do nothing;
  end if;
  return new;
end $$;
create trigger activity_module_grade after insert or update of score on public.activity_progress for each row execute function public.auto_module_grade();

create function public.set_module_grade(eid uuid, mid uuid, nota numeric, comentario text) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; c public.courses;
begin
  select * into e from public.enrollments where id = eid;
  select c2.* into c from public.courses c2 join public.modules m on m.course_id = c2.id where m.id = mid and c2.id = e.course_id;
  if not found then raise exception 'Matricula o modulo no validos' using errcode = 'P0002'; end if;
  if c.grading_mode <> 'manual' then raise exception 'Este curso califica los modulos automaticamente' using errcode = 'P0001'; end if;
  if not public.is_course_owner(c.id) then perform public.require_admin(); end if;
  insert into public.module_grades (enrollment_id, module_id, score, mode, comment, graded_by) values (eid, mid, nota, 'manual', left(comentario, 500), auth.uid())
  on conflict (enrollment_id, module_id) do update set score = excluded.score, comment = excluded.comment, graded_by = auth.uid();
  perform public.write_audit('modulegrade.set', 'enrollment', eid::text, jsonb_build_object('module', mid, 'score', nota));
end $$;

create function public.on_module_grade() returns trigger
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; datos jsonb;
begin
  select * into e from public.enrollments where id = new.enrollment_id;
  select jsonb_build_object('curso', c.title, 'modulo', m.title, 'nota', new.score, 'minimo', c.passing_grade, 'modo', new.mode, 'comentario', new.comment,
           'instructor', (select display_name from public.profiles where id = new.graded_by),
           'actividades', coalesce((select jsonb_agg(jsonb_build_object('titulo', x.title, 'peso', x.weight, 'nota', p.score) order by x.position)
              from public.activities x left join public.activity_progress p on p.activity_id = x.id and p.user_id = e.user_id
             where x.module_id = m.id and x.graded and x.weight > 0), '[]'::jsonb))
    into datos from public.modules m join public.courses c on c.id = m.course_id where m.id = new.module_id;
  perform public.queue_email(e.user_id, 'notas_modulo', 2::smallint, datos, 'modgrade:' || new.enrollment_id || ':' || new.module_id);
  return new;
end $$;
create trigger module_grade_email after insert on public.module_grades for each row execute function public.on_module_grade();

-- Nota del curso sin comprobar permisos (uso interno) y version con permisos (clientes)
create function public.grade_of(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from public.enrollments where id = eid),
  items as (
    select a.weight, p.score from e join public.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join public.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from public.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid')
      from e join public.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0), bool_and(score is not null),
         bool_and(score is not null) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join public.courses c on c.id = e.course_id),
         (select c.passing_grade from e join public.courses c on c.id = e.course_id)
    from items;
$$;
create or replace function public.course_grade(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  select g.* from public.grade_of(eid) g
   where exists (select 1 from public.enrollments e where e.id = eid and (e.user_id = auth.uid() or public.is_course_owner(e.course_id) or public.has_role('admin')));
$$;

-- Certificados: se emiten desde el servidor o un administrador; guardan el centro y su logo al emitirse
create function public.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; g record; c public.courses; pr public.profiles; grp public.groups; cid uuid; intento int := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' then perform public.require_admin(); end if;
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select id into cid from public.certificates where enrollment_id = eid; if found then return cid; end if;
  select * into g from public.grade_of(eid);
  if not g.passed then raise exception 'La persona no ha superado el curso' using errcode = 'P0001'; end if;
  select * into c from public.courses where id = e.course_id;
  select * into pr from public.profiles where id = e.user_id;
  select * into grp from public.groups where id = e.group_id;
  loop
    begin
      insert into public.certificates (enrollment_id, user_id, course_id, holder_name, verification_code, final_score, min_score, modality, center_name, center_logo_path)
      values (eid, e.user_id, e.course_id, pr.display_name, 'PEDU-' || to_char(now(), 'YYYY') || '-' || upper(encode(extensions.gen_random_bytes(3), 'hex')),
              g.average, g.passing_grade, c.modality::text, grp.center_name, grp.center_logo_path) returning id into cid;
      exit;
    exception when unique_violation then intento := intento + 1; if intento > 3 then raise; end if;
    end;
  end loop;
  update public.enrollments set status = 'completed' where id = eid;
  return cid;
end $$;
create function public.on_certificate() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.courses;
begin
  select * into c from public.courses where id = new.course_id;
  perform public.queue_email(new.user_id, 'certificado', 1::smallint, jsonb_build_object(
    'nombre_certificado', new.holder_name, 'curso', c.title, 'horas', c.hours, 'fecha', to_char(new.issued_at, 'YYYY-MM-DD'), 'codigo', new.verification_code,
    'nota', new.final_score, 'minimo', new.min_score,
    'modalidad', case c.modality when 'cisco' then 'Curso Cisco Networking Academy' when 'convenio' then 'Curso por convenio' else 'Curso abierto' end,
    'cisco', c.modality = 'cisco', 'entidad', new.center_name, 'logo_path', new.center_logo_path), 'cert:' || new.id);
  return new;
end $$;
create trigger certificate_email after insert on public.certificates for each row execute function public.on_certificate();

-- Alta Cisco registrada por un administrador: ademas de la notificacion, correo urgente
create or replace function public.staff_cisco_update(eid uuid, nuevo public.cisco_status, usuario text, clase text, mensaje text)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; t text;
begin
  perform public.require_admin();
  select * into e from public.enrollments where id = eid;
  select title into t from public.courses where id = e.course_id;
  if not found or t is null then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  if nuevo = 'active' and (usuario is null or clase is null) then raise exception 'Faltan usuario y clase de Cisco' using errcode = 'P0001'; end if;
  if nuevo = 'error' and (mensaje is null or char_length(mensaje) = 0) then raise exception 'Indica el motivo del error' using errcode = 'P0001'; end if;
  update public.cisco_enrollments set status = nuevo, cisco_username = usuario, class_ref = clase,
         error_message = case when nuevo = 'error' then mensaje end, updated_at = now() where enrollment_id = eid;
  insert into public.notifications (user_id, kind, title, body, data)
  select e.user_id,
         case nuevo when 'active' then 'cisco_enrolled' when 'error' then 'cisco_error' else 'cisco_pending' end::public.notification_kind,
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»' when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.' when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
  if nuevo = 'active' then
    perform public.queue_email(e.user_id, 'cisco_alta', 1::smallint, jsonb_build_object('curso', t, 'usuario', usuario, 'clase', clase, 'fecha', to_char(now(), 'YYYY-MM-DD')), 'cisco:' || eid || ':' || to_char(now(), 'YYYYMMDDHH24MISS'));
  end if;
  perform public.write_audit('cisco.' || nuevo, 'enrollment', eid::text, jsonb_build_object('clase', clase));
end $$;

-- Recordatorios: cada N dias de inactividad en un curso activo, hasta un maximo, y solo a quien no se ha dado de baja
create function public.enqueue_inactivity_reminders(dias int default 10, maximo int default 3) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  with cand as (
    select e.id, e.user_id, e.reminders_sent, c.title, c.slug,
           (select count(*) from public.activities a where a.course_id = e.course_id and a.required) as total,
           (select count(*) from public.activity_progress p join public.activities a on a.id = p.activity_id where a.course_id = e.course_id and a.required and p.user_id = e.user_id) as hechas,
           (select a.title from public.activities a left join public.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
             where a.course_id = e.course_id and a.required and p.activity_id is null order by a.position limit 1) as siguiente,
           (select jsonb_build_object('titulo', a.title, 'fecha', to_char(coalesce(a.due_at, a.closes_at), 'YYYY-MM-DD')) from public.activities a
             where a.course_id = e.course_id and coalesce(a.due_at, a.closes_at) > now()
               and not exists (select 1 from public.activity_progress p where p.activity_id = a.id and p.user_id = e.user_id)
             order by coalesce(a.due_at, a.closes_at) limit 1) as plazo
      from public.enrollments e join public.courses c on c.id = e.course_id join public.profiles pr on pr.id = e.user_id
     where e.status = 'active' and pr.status = 'active' and pr.email_reminders and pr.email is not null
       and e.last_activity_at <= now() - make_interval(days => dias)
       and coalesce(e.last_reminder_at, 'epoch'::timestamptz) <= now() - make_interval(days => dias)
       and e.reminders_sent < maximo),
  ins as (
    insert into public.email_outbox (user_id, template, priority, payload, dedupe_key)
    select user_id, 'recordatorio', 3, jsonb_build_object('curso', title, 'slug', slug, 'dias', dias, 'hechas', hechas, 'total', total, 'siguiente', siguiente, 'plazo', plazo),
           'reminder:' || id || ':' || (reminders_sent + 1) from cand
    on conflict (dedupe_key) do nothing returning dedupe_key),
  upd as (
    update public.enrollments e set reminders_sent = e.reminders_sent + 1, last_reminder_at = now() from cand
     where e.id = cand.id and exists (select 1 from ins where ins.dedupe_key = 'reminder:' || cand.id || ':' || (cand.reminders_sent + 1)) returning 1)
  select count(*) into n from upd;
  return n;
end $$;

-- Reserva de envios con tope en ventana de 24 horas: los urgentes caben hasta el tope; los aplazables, solo hasta (tope - reserva)
create function public.claim_email_batch(max_n int, daily_limit int, reserve int)
returns table (id uuid, template text, priority smallint, user_id uuid, to_email text, display_name text, payload jsonb, attempts int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare usados int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if daily_limit < 1 or daily_limit > 2000 or reserve < 0 or reserve >= daily_limit or max_n < 1 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
  select count(*) into usados from public.email_outbox o where o.status in ('sending', 'sent') and coalesce(o.sent_at, o.claimed_at) > now() - interval '24 hours';
  return query
  with orden as (
    select o.id, o.priority, row_number() over (order by o.priority, o.created_at) as rn
      from public.email_outbox o where o.status = 'queued' and o.not_before <= now()),
  pick as (
    select orden.id from orden
     where orden.rn <= max_n and usados + orden.rn <= daily_limit and (orden.priority < 3 or usados + orden.rn <= daily_limit - reserve)),
  upd as (
    update public.email_outbox o set status = 'sending', claimed_at = now(), attempts = o.attempts + 1
      from pick where o.id = pick.id and o.status = 'queued' returning o.*)
  select u.id, u.template, u.priority, u.user_id, p.email, p.display_name, u.payload, u.attempts
    from upd u join public.profiles p on p.id = u.user_id order by u.priority, u.created_at;
end $$;
create function public.email_requeue_stuck() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update public.email_outbox set status = 'queued', claimed_at = null, attempts = greatest(attempts - 1, 0) where status = 'sending' and claimed_at < now() - interval '15 minutes';
  get diagnostics n = row_count; return n;
end $$;
create function public.email_mark(eid uuid, st text, err text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if st not in ('sent', 'failed', 'retry') then raise exception 'Estado no valido' using errcode = 'P0001'; end if;
  update public.email_outbox set status = case st when 'retry' then 'queued' else st end, sent_at = case when st = 'sent' then now() end,
         claimed_at = case when st = 'retry' then null else claimed_at end,
         not_before = case when st = 'retry' then now() + least(attempts, 5) * interval '15 minutes' else not_before end, error = left(err, 300)
   where id = eid and status = 'sending';
end $$;
create function public.email_release(eid uuid, hasta timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update public.email_outbox set status = 'queued', claimed_at = null, attempts = greatest(attempts - 1, 0), not_before = hasta where id = eid and status = 'sending';
end $$;
create function public.email_set_reminders(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update public.profiles set email_reminders = activo where id = uid;
end $$;

-- Logos de los centros (se muestran en el certificado): bucket privado, PNG o JPEG, 1 MB
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('center-logos', 'center-logos', false, 1048576, array['image/png', 'image/jpeg']) on conflict (id) do nothing;
create policy center_logos_select on storage.objects for select to authenticated using (bucket_id = 'center-logos' and (public.has_role('admin')
  or exists (select 1 from public.groups g where g.instructor_id = auth.uid() and name like 'groups/' || g.id::text || '/%')));
create policy center_logos_insert on storage.objects for insert to authenticated with check (bucket_id = 'center-logos' and (public.has_role('admin')
  or exists (select 1 from public.groups g where g.instructor_id = auth.uid() and name like 'groups/' || g.id::text || '/%')));
create policy center_logos_update on storage.objects for update to authenticated using (bucket_id = 'center-logos' and (public.has_role('admin')
  or exists (select 1 from public.groups g where g.instructor_id = auth.uid() and name like 'groups/' || g.id::text || '/%')));
create policy center_logos_delete on storage.objects for delete to authenticated using (bucket_id = 'center-logos' and (public.has_role('admin')
  or exists (select 1 from public.groups g where g.instructor_id = auth.uid() and name like 'groups/' || g.id::text || '/%')));

-- Permisos y RLS
revoke all on public.module_grades, public.email_outbox from anon, authenticated;
revoke all on function public.queue_email(uuid, text, smallint, jsonb, text), public.touch_activity(), public.auto_module_grade(), public.on_module_grade(), public.on_certificate(),
  public.grade_of(uuid), public.issue_certificate(uuid), public.set_module_grade(uuid, uuid, numeric, text), public.enqueue_inactivity_reminders(int, int),
  public.claim_email_batch(int, int, int), public.email_requeue_stuck(), public.email_mark(uuid, text, text), public.email_release(uuid, timestamptz), public.email_set_reminders(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.set_module_grade(uuid, uuid, numeric, text), public.issue_certificate(uuid) to authenticated;   -- ambas comprueban el rol dentro
grant select on public.module_grades, public.email_outbox to authenticated;
grant update (email_reminders) on public.profiles to authenticated;
alter table public.module_grades enable row level security;
alter table public.email_outbox enable row level security;
create policy module_grades_select on public.module_grades for select to authenticated using (public.has_role('admin') or exists (
  select 1 from public.enrollments e where e.id = enrollment_id and (e.user_id = auth.uid() or public.is_course_owner(e.course_id))));
create policy outbox_select_admin on public.email_outbox for select to authenticated using (public.has_role('admin'));
-- email_outbox: sin politicas de escritura; solo el servidor (service_role) y las funciones anteriores.

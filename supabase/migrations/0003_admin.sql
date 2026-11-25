-- PlacetaEDU · administracion: usuarios y roles, cursos, convenios, matriculas, pagos, examenes, certificados,
-- avisos, ajustes y auditoria. ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0003_admin.down.sql.
-- Reglas: todo cambio administrativo pasa por una funcion que exige rol admin con MFA (aal2) y deja rastro en audit_log.

alter table public.profiles
  add column status text not null default 'active' check (status in ('active', 'suspended')),
  add column suspended_reason text check (char_length(suspended_reason) <= 300);
alter table public.certificates
  add column revoked_at timestamptz,
  add column revoked_reason text check (char_length(revoked_reason) <= 300);

create table public.audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users (id) on delete set null,
  action text not null check (char_length(action) between 3 and 80),
  entity text not null,
  entity_id text,
  detail jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
create index on public.audit_log (at desc);
create index on public.audit_log (actor_id);
create function public.audit_immutable() returns trigger language plpgsql set search_path = '' as $$
begin raise exception 'El registro de auditoria es inmutable' using errcode = '42501'; end $$;
create trigger audit_no_change before update or delete on public.audit_log for each row execute function public.audit_immutable();
create trigger audit_no_truncate before truncate on public.audit_log for each statement execute function public.audit_immutable();

create table public.app_settings (
  key text primary key check (key ~ '^[a-z0-9_.]{3,60}$'),
  value jsonb not null,
  updated_by uuid references auth.users (id),
  updated_at timestamptz not null default now()
);

-- Ayudantes internos (sin permisos para clientes)
create function public.is_active_user() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select status = 'active' from public.profiles where id = auth.uid()), false);
$$;
create function public.require_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.has_role('admin') then raise exception 'Solo administracion' using errcode = '42501'; end if;
  if coalesce(auth.jwt() ->> 'aal', '') <> 'aal2' then raise exception 'Se requiere verificacion en dos pasos (MFA)' using errcode = '42501'; end if;
end $$;
create function public.write_audit(a text, e text, eid text, d jsonb default '{}'::jsonb) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (auth.uid(), a, e, eid, coalesce(d, '{}'::jsonb));
$$;

-- Usuarios y roles
create function public.admin_grant_role(uid uuid, r public.app_role) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  insert into public.user_roles (user_id, role) values (uid, r) on conflict do nothing;
  perform public.write_audit('role.grant', 'user', uid::text, jsonb_build_object('role', r));
end $$;
create function public.admin_revoke_role(uid uuid, r public.app_role) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if r = 'student' then raise exception 'El rol student es implicito' using errcode = 'P0001'; end if;
  if r = 'admin' and (uid = auth.uid() or (select count(*) from public.user_roles where role = 'admin') <= 1) then
    raise exception 'No se puede quitar tu propio rol ni el del ultimo administrador' using errcode = 'P0001'; end if;
  delete from public.user_roles where user_id = uid and role = r;
  perform public.write_audit('role.revoke', 'user', uid::text, jsonb_build_object('role', r));
end $$;
create function public.admin_set_user_status(uid uuid, st text, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if uid = auth.uid() then raise exception 'No puedes suspender tu propia cuenta' using errcode = 'P0001'; end if;
  if st not in ('active', 'suspended') then raise exception 'Estado no valido' using errcode = 'P0001'; end if;
  if st = 'suspended' and coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update public.profiles set status = st, suspended_reason = case when st = 'suspended' then left(motivo, 300) end where id = uid;
  perform public.write_audit('user.' || st, 'user', uid::text, jsonb_build_object('motivo', motivo));
end $$;

-- Cursos, convenios y matriculas
create function public.admin_set_course_status(cid uuid, st public.publish_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  update public.courses set status = st where id = cid;
  if not found then raise exception 'Curso no encontrado' using errcode = 'P0002'; end if;
  perform public.write_audit('course.status', 'course', cid::text, jsonb_build_object('status', st));
end $$;
create function public.admin_update_group(gid uuid, donacion_cents int, seats int, expira timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();   -- la aportacion donativa (0 o 100 a 500 centimos, valor interno) la valida la restriccion de la tabla
  update public.groups set donation_cents_per_student = donacion_cents, max_seats = seats, expires_at = expira where id = gid;
  if not found then raise exception 'Grupo no encontrado' using errcode = 'P0002'; end if;
  perform public.write_audit('group.update', 'group', gid::text, jsonb_build_object('donacion_cents', donacion_cents, 'seats', seats, 'expires_at', expira));
end $$;
create function public.admin_cancel_enrollment(eid uuid, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments;
begin
  perform public.require_admin();
  if coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update public.enrollments set status = 'cancelled' where id = eid returning * into e;
  if not found then raise exception 'Matricula no encontrada' using errcode = 'P0002'; end if;
  insert into public.notifications (user_id, kind, title, body) values (e.user_id, 'enrollment', 'Tu matricula ha sido cancelada', left(motivo, 900));
  perform public.write_audit('enrollment.cancel', 'enrollment', eid::text, jsonb_build_object('motivo', motivo));
end $$;
create function public.admin_mark_donation(did uuid, st public.payment_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  update public.donations set status = st where id = did;
  if not found then raise exception 'Aportacion no encontrada' using errcode = 'P0002'; end if;
  perform public.write_audit('donation.' || st, 'donation', did::text, '{}'::jsonb);
end $$;

-- Examenes y certificados
create function public.admin_review_attempt(aid uuid, rv public.review_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  update public.exam_attempts set review = rv where id = aid;
  if not found then raise exception 'Intento no encontrado' using errcode = 'P0002'; end if;
  perform public.write_audit('exam.review', 'attempt', aid::text, jsonb_build_object('review', rv));
end $$;
create function public.admin_revoke_certificate(cid uuid, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  perform public.require_admin();
  if coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update public.certificates set revoked_at = now(), revoked_reason = left(motivo, 300) where id = cid and revoked_at is null returning user_id into u;
  if not found then raise exception 'Certificado no encontrado o ya revocado' using errcode = 'P0002'; end if;
  insert into public.notifications (user_id, kind, title, body) values (u, 'certificate', 'Un certificado tuyo ha sido revocado', left(motivo, 900));
  perform public.write_audit('certificate.revoke', 'certificate', cid::text, jsonb_build_object('motivo', motivo));
end $$;
create or replace function public.verify_certificate(code text)
returns table (valid boolean, course_title text, holder_name text, issued_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select ce.revoked_at is null, c.title, ce.holder_name, ce.issued_at
    from public.certificates ce join public.courses c on c.id = ce.course_id
   where ce.verification_code = code;
$$;

-- Avisos y ajustes
create function public.admin_broadcast(titulo text, texto text, curso uuid, grupo uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare n int; ids uuid[];
begin
  perform public.require_admin();
  if char_length(coalesce(titulo, '')) not between 3 and 200 or char_length(coalesce(texto, '')) not between 3 and 1000 then
    raise exception 'Titulo o texto no validos' using errcode = 'P0001'; end if;
  select array_agg(distinct uid) into ids from (
    select e.user_id as uid from public.enrollments e where grupo is not null and e.group_id = grupo
    union all select e.user_id from public.enrollments e where grupo is null and curso is not null and e.course_id = curso
    union all select p.id from public.profiles p where grupo is null and curso is null and p.status = 'active') q;
  n := coalesce(array_length(ids, 1), 0);
  if n > 5000 then raise exception 'Demasiados destinatarios' using errcode = 'P0001'; end if;
  insert into public.notifications (user_id, kind, title, body) select unnest(ids), 'system', titulo, texto;
  perform public.write_audit('notification.broadcast', 'notification', null, jsonb_build_object('titulo', titulo, 'curso', curso, 'grupo', grupo, 'destinatarios', n));
  return n;
end $$;
create function public.admin_set_setting(k text, v jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  insert into public.app_settings (key, value, updated_by) values (k, v, auth.uid())
  on conflict (key) do update set value = excluded.value, updated_by = auth.uid(), updated_at = now();
  perform public.write_audit('setting.set', 'setting', k, jsonb_build_object('value', v));
end $$;

-- El alta en Cisco (0002) pasa a exigir tambien MFA y a dejar auditoria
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
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»'
                    when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.'
                    when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
  perform public.write_audit('cisco.' || nuevo, 'enrollment', eid::text, jsonb_build_object('clase', clase));
end $$;

create view public.admin_stats with (security_invoker = true) as
  select (select count(*) from public.profiles) as users,
         (select count(*) from public.user_roles where role = 'instructor') as instructors,
         (select count(*) from public.courses where status = 'published') as courses,
         (select count(*) from public.enrollments where status = 'active') as active_enrollments,
         (select count(*) from public.cisco_enrollments where status = 'pending') as cisco_pending,
         (select count(*) from public.cisco_enrollments where status = 'error') as cisco_errors,
         (select count(*) from public.exam_attempts a where a.review = 'pending' and a.status in ('submitted', 'expired')
            and exists (select 1 from public.exam_events v where v.attempt_id = a.id)) as exams_to_review,
         (select count(*) from public.donations where status = 'pending') as donations_pending;

-- Permisos y RLS
revoke all on public.audit_log, public.app_settings, public.admin_stats from anon, authenticated;
revoke all on function public.audit_immutable(), public.is_active_user(), public.require_admin(), public.write_audit(text, text, text, jsonb),
  public.admin_grant_role(uuid, public.app_role), public.admin_revoke_role(uuid, public.app_role), public.admin_set_user_status(uuid, text, text),
  public.admin_set_course_status(uuid, public.publish_status), public.admin_update_group(uuid, int, int, timestamptz),
  public.admin_cancel_enrollment(uuid, text), public.admin_mark_donation(uuid, public.payment_status),
  public.admin_review_attempt(uuid, public.review_status), public.admin_revoke_certificate(uuid, text),
  public.admin_broadcast(text, text, uuid, uuid), public.admin_set_setting(text, jsonb) from public, anon, authenticated;
grant execute on function public.admin_grant_role(uuid, public.app_role), public.admin_revoke_role(uuid, public.app_role), public.admin_set_user_status(uuid, text, text),
  public.admin_set_course_status(uuid, public.publish_status), public.admin_update_group(uuid, int, int, timestamptz),
  public.admin_cancel_enrollment(uuid, text), public.admin_mark_donation(uuid, public.payment_status),
  public.admin_review_attempt(uuid, public.review_status), public.admin_revoke_certificate(uuid, text),
  public.admin_broadcast(text, text, uuid, uuid), public.admin_set_setting(text, jsonb) to authenticated;
-- is_active_user se usa en politicas restrictivas, que se evaluan con los permisos de quien consulta
grant execute on function public.is_active_user() to authenticated;
grant select on public.audit_log, public.app_settings, public.admin_stats to authenticated;

alter table public.audit_log enable row level security;
alter table public.app_settings enable row level security;
create policy audit_select_admin on public.audit_log for select to authenticated using (public.has_role('admin'));
create policy settings_select_admin on public.app_settings for select to authenticated using (public.has_role('admin'));
create policy roles_select_admin on public.user_roles for select to authenticated using (public.has_role('admin'));
create policy groups_select_admin on public.groups for select to authenticated using (public.has_role('admin'));
create policy donations_select_admin on public.donations for select to authenticated using (public.has_role('admin'));
create policy certificates_select_admin on public.certificates for select to authenticated using (public.has_role('admin'));
create policy attempts_select_admin on public.exam_attempts for select to authenticated using (public.has_role('admin'));
create policy events_select_admin on public.exam_events for select to authenticated using (public.has_role('admin'));
-- Cuentas suspendidas: sin acceso a su actividad (politicas restrictivas, se suman a las existentes)
create policy suspended_enrollments on public.enrollments as restrictive for all to authenticated using (public.is_active_user() or public.has_role('admin'));
create policy suspended_progress on public.activity_progress as restrictive for all to authenticated using (public.is_active_user() or public.has_role('admin'));
create policy suspended_attempts on public.exam_attempts as restrictive for all to authenticated using (public.is_active_user() or public.has_role('admin'));
create policy suspended_answers on public.exam_answers as restrictive for all to authenticated using (public.is_active_user() or public.has_role('admin'));
-- audit_log y app_settings: sin politicas de escritura; solo escriben las funciones admin_*.

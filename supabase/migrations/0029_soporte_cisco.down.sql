-- Reversion de 0029_soporte_cisco.sql: quita el soporte y vuelve al alta Cisco automatica.
drop view if exists public.cisco_queue;
create view public.cisco_queue with (security_invoker = true) as
  select c.enrollment_id, c.status, c.requested_at, c.updated_at, c.error_message,
         p.display_name as student, p.email, p.dip, co.title as course_title, e.group_id
    from public.cisco_enrollments c
    join public.enrollments e on e.id = c.enrollment_id
    join public.profiles p on p.id = e.user_id
    join public.courses co on co.id = e.course_id;
revoke all on public.cisco_queue from anon;
grant select on public.cisco_queue to authenticated;
create or replace function public.on_enrollment_cisco() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  select title into t from public.courses where id = new.course_id and modality = 'cisco';
  if t is not null then
    insert into public.cisco_enrollments (enrollment_id, status, requested_at) values (new.id, 'pending', now()) on conflict do nothing;
    insert into public.notifications (user_id, kind, title, body)
    values (new.user_id, 'cisco_pending', 'Hemos recibido tu solicitud de alta en Cisco',
            'El equipo de PlacetaEDU tramitará tu alta en «' || t || '» y te avisaremos aquí cuando esté hecha.');
  end if;
  return new;
end $$;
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
drop function if exists public.cisco_solicita(uuid, boolean);
drop function if exists public.my_cisco(uuid);
alter table public.cisco_enrollments drop column if exists consent_at, drop column if exists contact_email, drop column if exists legal_name;
drop function if exists public.support_escalate();
drop function if exists public.admin_support_threads();
drop function if exists public.admin_support_close(uuid);
drop function if exists public.admin_support_reply(uuid, text);
drop function if exists public.support_send(uuid, text);
drop table if exists public.support_messages;
drop table if exists public.support_threads;

-- Reversion de 0025. Elimina de la cola los correos de las plantillas nuevas y los consentimientos guardados.
drop trigger enrollment_email on public.enrollments;
drop trigger activity_zfinal on public.activity_progress;
drop trigger attempt_final on public.exam_attempts;
drop function public.on_enrollment_active(), public.check_final_grade(uuid, uuid), public.on_progress_final(), public.on_attempt_final(),
  public.my_email_news(), public.set_my_email_news(boolean), public.email_set_news(uuid, boolean), public.enqueue_course_digest(int, int),
  public.admin_send_mail(text, uuid, text, text, boolean), public.admin_center_contacts(), public.admin_set_center_contact(uuid, text);
delete from public.email_outbox where template in ('matricula', 'nota_final', 'boletin', 'mensaje') or user_id is null;
create or replace function public.claim_email_batch(max_n int, daily_limit int, reserve int)
returns table (id uuid, template text, priority smallint, user_id uuid, to_email text, display_name text, payload jsonb, attempts int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare usados int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if daily_limit < 1 or daily_limit > 2000 or reserve < 0 or reserve >= daily_limit or max_n < 1 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
  -- Una sola reserva a la vez: dos ejecuciones simultaneas no pueden superar el tope.
  perform pg_advisory_xact_lock(hashtext('placetaedu.email_claim'));
  -- Recordatorios que ya no proceden: baja, cuenta inactiva, curso no activo o actividad posterior.
  update public.email_outbox o set status = 'cancelled'
   where o.status = 'queued' and o.template = 'recordatorio' and not exists (
     select 1 from public.enrollments e join public.profiles pr on pr.id = e.user_id
      where e.id::text = split_part(o.dedupe_key, ':', 2) and e.status = 'active' and pr.status = 'active' and pr.email_reminders
        and e.last_activity_at <= o.created_at);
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

drop index public.email_outbox_boletin;
alter table public.email_outbox drop constraint email_outbox_destino, drop column to_email, alter column user_id set not null;
alter table public.email_outbox drop constraint email_outbox_template_check;
alter table public.email_outbox add constraint email_outbox_template_check check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo', 'aviso'));
alter table public.courses drop column announced_at;
alter table public.centers drop column contact_email;
alter table public.profiles drop column email_news, drop column email_news_at;

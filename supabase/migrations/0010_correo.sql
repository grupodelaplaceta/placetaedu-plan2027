-- PlacetaEDU · correccion de la cola de correo. ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0010_correo.down.sql.
-- 1) Tras volver a entrar, una nueva inactividad no generaba recordatorios (clave de duplicado repetida).
-- 2) Un recordatorio en cola se enviaba aunque la persona se hubiera dado de baja o hubiera vuelto a entrar.
-- 3) Dos ejecuciones simultaneas podian superar el tope diario.
-- create or replace conserva los permisos fijados en 0005.
create or replace function public.enqueue_inactivity_reminders(dias int default 10, maximo int default 3) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  with cand as (
    select e.id, e.user_id, e.reminders_sent, e.last_activity_at, c.title, c.slug,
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
           'reminder:' || id || ':' || (reminders_sent + 1) || ':' || extract(epoch from last_activity_at)::bigint from cand
    on conflict (dedupe_key) do nothing returning dedupe_key),
  upd as (
    update public.enrollments e set reminders_sent = e.reminders_sent + 1, last_reminder_at = now() from cand
     where e.id = cand.id and exists (select 1 from ins where ins.dedupe_key = 'reminder:' || cand.id || ':' || (cand.reminders_sent + 1) || ':' || extract(epoch from cand.last_activity_at)::bigint) returning 1)
  select count(*) into n from upd;
  return n;
end $$;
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
create or replace function public.email_set_reminders(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update public.profiles set email_reminders = activo where id = uid;
  if not activo then update public.email_outbox set status = 'cancelled' where user_id = uid and template = 'recordatorio' and status = 'queued'; end if;
end $$;

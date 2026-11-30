-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0025 (correos y boletin) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.email_outbox_avisos') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.email_outbox_boletin') is not null then raise exception 'La actualizacion 0025 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · correos de matricula y calificacion final, boletin de cursos nuevos (solo con consentimiento) y envio manual.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0025_correos.down.sql.
alter table placetaedu.profiles add column email_news boolean not null default false, add column email_news_at timestamptz;
alter table placetaedu.centers add column contact_email text check (contact_email is null or contact_email ~ '^[^@[:space:]<>",;]+@[^@[:space:]<>",;]+[.][^@[:space:]<>",;]+$');
alter table placetaedu.courses add column announced_at timestamptz;
update placetaedu.courses set announced_at = now() where status = 'published';   -- lo ya publicado no es novedad
alter table placetaedu.email_outbox drop constraint email_outbox_template_check;
alter table placetaedu.email_outbox add constraint email_outbox_template_check check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo', 'aviso', 'matricula', 'nota_final', 'boletin', 'mensaje'));
alter table placetaedu.email_outbox alter column user_id drop not null, add column to_email text;
alter table placetaedu.email_outbox add constraint email_outbox_destino check (user_id is not null or to_email is not null);
create index email_outbox_boletin on placetaedu.email_outbox (created_at) where template = 'boletin';

-- Matricula confirmada
create function placetaedu.on_enrollment_active() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'active' and (tg_op = 'INSERT' or old.status not in ('active', 'completed')) then
    perform placetaedu.queue_email(new.user_id, 'matricula', 2::smallint,
      (select jsonb_build_object('curso', c.title, 'horas', c.hours, 'fecha', to_char(now(), 'YYYY-MM-DD')) from placetaedu.courses c where c.id = new.course_id),
      'matricula:' || new.id || ':' || to_char(now(), 'YYYYMMDD'));
  end if;
  return new;
end $$;
create trigger enrollment_email after insert or update of status on placetaedu.enrollments for each row execute function placetaedu.on_enrollment_active();

-- Calificacion final: cuando todo lo evaluable tiene nota y no queda ningun examen por revisar. Como mucho un correo por resultado.
create function placetaedu.check_final_grade(uid uuid, curso uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; g record;
begin
  select * into e from placetaedu.enrollments where user_id = uid and course_id = curso and status in ('active', 'completed');
  if not found then return; end if;
  if exists (select 1 from placetaedu.exam_attempts t join placetaedu.exams x on x.id = t.exam_id where x.course_id = curso and t.user_id = uid and (t.status = 'in_progress' or t.review = 'pending')) then return; end if;
  select * into g from placetaedu.grade_of(e.id);
  if g.complete is not true then return; end if;
  perform placetaedu.queue_email(uid, 'nota_final', 2::smallint,
    (select jsonb_build_object('curso', c.title, 'nota', g.average, 'minimo', g.passing_grade, 'superado', g.passed) from placetaedu.courses c where c.id = curso),
    'final:' || e.id || ':' || g.passed);
end $$;
create function placetaedu.on_progress_final() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.score is not null then perform placetaedu.check_final_grade(new.user_id, (select course_id from placetaedu.activities where id = new.activity_id)); end if;
  return new;
end $$;
create trigger activity_zfinal after insert or update of score on placetaedu.activity_progress for each row execute function placetaedu.on_progress_final();
create function placetaedu.on_attempt_final() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.check_final_grade(new.user_id, (select course_id from placetaedu.exams where id = new.exam_id));
  return new;
end $$;
create trigger attempt_final after update of status, score, review on placetaedu.exam_attempts for each row execute function placetaedu.on_attempt_final();

-- Consentimiento para novedades y promociones (desmarcado por defecto)
create function placetaedu.my_email_news() returns boolean
language sql stable security definer set search_path = '' as $$ select coalesce((select email_news from placetaedu.profiles where id = placetaedu.uid()), false) $$;
create function placetaedu.set_my_email_news(activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if placetaedu.uid() is null then raise exception 'Sin sesion' using errcode = '42501'; end if;
  update placetaedu.profiles set email_news = activo, email_news_at = now() where id = placetaedu.uid();
  perform placetaedu.write_audit(case when activo then 'email.news.on' else 'email.news.off' end, 'user', placetaedu.uid()::text, '{}'::jsonb);
end $$;
create function placetaedu.email_set_news(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.profiles set email_news = activo, email_news_at = now() where id = uid;
end $$;

-- Boletin: como mucho cada 'dias' dias, y solo con al menos 'minimo' cursos nuevos publicados
create function placetaedu.enqueue_course_digest(minimo int default 3, dias int default 30) returns int
language plpgsql security definer set search_path = '' as $$
declare cursos jsonb; ids uuid[]; n int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('placetaedu.boletin'));
  if exists (select 1 from placetaedu.email_outbox where template = 'boletin' and created_at > now() - make_interval(days => greatest(dias, 28))) then return 0; end if;
  select array_agg(c.id), jsonb_agg(jsonb_build_object('titulo', c.title, 'resumen', c.summary, 'slug', c.slug) order by c.title)
    into ids, cursos from placetaedu.courses c where c.status = 'published' and c.announced_at is null;
  if coalesce(array_length(ids, 1), 0) < greatest(minimo, 3) then return 0; end if;
  insert into placetaedu.email_outbox (user_id, template, priority, payload, dedupe_key)
  select p.id, 'boletin', 3, jsonb_build_object('cursos', cursos, 'comercial', true), 'boletin:' || to_char(now(), 'YYYYMMDD') || ':' || p.id
    from placetaedu.profiles p where p.status = 'active' and p.email_news and p.email is not null
  on conflict (dedupe_key) do nothing;
  get diagnostics n = row_count;
  if n > 0 then update placetaedu.courses set announced_at = now() where id = any (ids); end if;
  return n;
end $$;

-- Envio manual desde administracion. Las promociones solo llegan a quien ha dado su consentimiento.
create function placetaedu.admin_send_mail(destino text, elemento uuid, asunto text, texto text, comercial boolean) returns int
language plpgsql security definer set search_path = '' as $$
declare n int; ids uuid[]; externo text; centro text; envio uuid := gen_random_uuid(); datos jsonb;
begin
  perform placetaedu.require_admin();
  if char_length(coalesce(trim(asunto), '')) not between 3 and 150 or char_length(coalesce(trim(texto), '')) not between 3 and 4000 or comercial is null then
    raise exception 'Asunto o texto no validos' using errcode = 'P0001'; end if;
  if destino in ('persona', 'curso', 'centro') and elemento is null then raise exception 'Elige el destinatario' using errcode = 'P0001'; end if;
  select array_agg(distinct q.uid) into ids from (
    select elemento as uid where destino = 'persona'
    union all select r.user_id from placetaedu.user_roles r where destino = 'instructores' and r.role = 'instructor'
    union all select p.id from placetaedu.profiles p where destino = 'todos'
    union all select e.user_id from placetaedu.enrollments e where destino = 'curso' and e.course_id = elemento and e.status in ('active', 'completed')
    union all select i.user_id from placetaedu.center_instructors i where destino = 'centro' and i.center_id = elemento) q
    join placetaedu.profiles p on p.id = q.uid and p.status = 'active' and p.email is not null and (not comercial or p.email_news);
  if destino not in ('persona', 'instructores', 'todos', 'curso', 'centro') then raise exception 'Destino no valido' using errcode = 'P0001'; end if;
  if destino = 'centro' and not comercial then select contact_email, name into externo, centro from placetaedu.centers where id = elemento and active; end if;
  if coalesce(array_length(ids, 1), 0) > 500 then raise exception 'Demasiados destinatarios (maximo 500 por envio)' using errcode = 'P0001'; end if;
  datos := jsonb_build_object('asunto', trim(asunto), 'texto', trim(texto), 'comercial', comercial);
  insert into placetaedu.email_outbox (user_id, template, priority, payload, dedupe_key)
  select u, 'mensaje', case when comercial then 3 else 2 end, datos, 'msg:' || envio || ':' || u from unnest(coalesce(ids, '{}')) u;
  get diagnostics n = row_count;
  if externo is not null then
    insert into placetaedu.email_outbox (to_email, template, priority, payload, dedupe_key)
    values (externo, 'mensaje', 2, datos || jsonb_build_object('destinatario', centro), 'msg:' || envio || ':centro');
    n := n + 1;
  end if;
  perform placetaedu.write_audit('email.send', 'email', envio::text, jsonb_build_object('destino', destino, 'elemento', elemento, 'asunto', trim(asunto), 'comercial', comercial, 'destinatarios', n));
  return n;
end $$;
create function placetaedu.admin_center_contacts() returns table (id uuid, name text, contact_email text)
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select c.id, c.name, c.contact_email from placetaedu.centers c where c.active order by c.name;
end $$;
create function placetaedu.admin_set_center_contact(centro uuid, correo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.centers set contact_email = nullif(trim(correo), '') where id = centro;
  if not found then raise exception 'Centro no valido' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('center.contact', 'center', centro::text, '{}'::jsonb);
end $$;

create or replace function placetaedu.claim_email_batch(max_n int, daily_limit int, reserve int)
returns table (id uuid, template text, priority smallint, user_id uuid, to_email text, display_name text, payload jsonb, attempts int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare usados int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if daily_limit < 1 or daily_limit > 2000 or reserve < 0 or reserve >= daily_limit or max_n < 1 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
  -- Una sola reserva a la vez: dos ejecuciones simultaneas no pueden superar el tope.
  perform pg_advisory_xact_lock(hashtext('placetaedu.email_claim'));
  -- Recordatorios que ya no proceden: baja, cuenta inactiva, curso no activo o actividad posterior.
  update placetaedu.email_outbox o set status = 'cancelled'
   where o.status = 'queued' and o.template = 'recordatorio' and not exists (
     select 1 from placetaedu.enrollments e join placetaedu.profiles pr on pr.id = e.user_id
      where e.id::text = split_part(o.dedupe_key, ':', 2) and e.status = 'active' and pr.status = 'active' and pr.email_reminders
        and e.last_activity_at <= o.created_at);
  -- Promociones de quien ha retirado el consentimiento despues de encolarlas.
  update placetaedu.email_outbox o set status = 'cancelled' from placetaedu.profiles pr
   where o.user_id = pr.id and o.status = 'queued' and (o.template = 'boletin' or o.payload ->> 'comercial' = 'true') and not pr.email_news;
  select count(*) into usados from placetaedu.email_outbox o where o.status in ('sending', 'sent') and coalesce(o.sent_at, o.claimed_at) > now() - interval '24 hours';
  return query
  with orden as (
    select o.id, o.priority, row_number() over (order by o.priority, o.created_at) as rn
      from placetaedu.email_outbox o where o.status = 'queued' and o.not_before <= now()),
  pick as (
    select orden.id from orden
     where orden.rn <= max_n and usados + orden.rn <= daily_limit and (orden.priority < 3 or usados + orden.rn <= daily_limit - reserve)),
  upd as (
    update placetaedu.email_outbox o set status = 'sending', claimed_at = now(), attempts = o.attempts + 1
      from pick where o.id = pick.id and o.status = 'queued' returning o.*)
  select u.id, u.template, u.priority, u.user_id, coalesce(p.email, u.to_email), coalesce(p.display_name, u.payload ->> 'destinatario'), u.payload, u.attempts
    from upd u left join placetaedu.profiles p on p.id = u.user_id order by u.priority, u.created_at;
end $$;

revoke all on function placetaedu.on_enrollment_active(), placetaedu.check_final_grade(uuid, uuid), placetaedu.on_progress_final(), placetaedu.on_attempt_final(),
  placetaedu.my_email_news(), placetaedu.set_my_email_news(boolean), placetaedu.email_set_news(uuid, boolean), placetaedu.enqueue_course_digest(int, int),
  placetaedu.admin_send_mail(text, uuid, text, text, boolean), placetaedu.admin_center_contacts(), placetaedu.admin_set_center_contact(uuid, text) from public, anon, edu_user;
grant execute on function placetaedu.my_email_news(), placetaedu.set_my_email_news(boolean), placetaedu.admin_send_mail(text, uuid, text, text, boolean),
  placetaedu.admin_center_contacts(), placetaedu.admin_set_center_contact(uuid, text) to edu_user;
grant execute on function placetaedu.email_set_news(uuid, boolean), placetaedu.enqueue_course_digest(int, int) to edu_server;

revoke execute on function placetaedu.email_set_news(uuid, boolean), placetaedu.enqueue_course_digest(int, int) from edu_user;
commit;

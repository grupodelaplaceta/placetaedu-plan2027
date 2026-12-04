-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0029 (soporte y Cisco a peticion) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.lab_attempts') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.support_threads') is not null then raise exception 'La actualizacion 0029 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · chat de soporte por curso y alta en Cisco a peticion del alumnado.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0007). Sin aplicar en Supabase.
-- Reversion: 0029_soporte_cisco.down.sql.

-- 1. Soporte: un hilo por persona y curso. Escribe el alumnado matriculado; responde administracion.
-- Si un mensaje pasa 24 horas sin respuesta, se avisa por correo a administracion (y cada 24 horas mientras siga sin respuesta).
create table placetaedu.support_threads (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references placetaedu.courses (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  status text not null default 'abierto' check (status in ('abierto', 'cerrado')),
  pending_since timestamptz,            -- primer mensaje del alumno aun sin respuesta
  escalated_at timestamptz,             -- ultimo aviso por correo a administracion
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (course_id, user_id)
);
create index on placetaedu.support_threads (pending_since) where pending_since is not null;
create table placetaedu.support_messages (
  id bigint generated always as identity primary key,
  thread_id uuid not null references placetaedu.support_threads (id) on delete cascade,
  author_id uuid references placetaedu.users (id) on delete set null,
  from_staff boolean not null,
  body text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index on placetaedu.support_messages (thread_id, created_at);
alter table placetaedu.support_threads enable row level security;
alter table placetaedu.support_messages enable row level security;
revoke all on placetaedu.support_threads, placetaedu.support_messages from anon, edu_user;
grant select on placetaedu.support_threads, placetaedu.support_messages to edu_user;
create policy support_threads_select on placetaedu.support_threads for select to edu_user using (user_id = placetaedu.uid() or placetaedu.has_role('admin'));
create policy support_messages_select on placetaedu.support_messages for select to edu_user
  using (exists (select 1 from placetaedu.support_threads t where t.id = thread_id and (t.user_id = placetaedu.uid() or placetaedu.has_role('admin'))));

create function placetaedu.support_send(cid uuid, texto text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare tid uuid; recientes int; t text := btrim(coalesce(texto, ''));
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  if char_length(t) not between 1 and 2000 then raise exception 'Escribe un mensaje de hasta 2000 caracteres' using errcode = 'P0001'; end if;
  if not exists (select 1 from placetaedu.enrollments where course_id = cid and user_id = placetaedu.uid() and status in ('active', 'completed')) then
    raise exception 'Solo puedes escribir a soporte de tus cursos' using errcode = '42501'; end if;
  select count(*) into recientes from placetaedu.support_messages m join placetaedu.support_threads h on h.id = m.thread_id
   where h.user_id = placetaedu.uid() and not m.from_staff and m.created_at > now() - interval '1 hour';
  if recientes >= 20 then raise exception 'Has enviado muchos mensajes en poco tiempo. Espera un poco.' using errcode = 'P0001'; end if;
  insert into placetaedu.support_threads (course_id, user_id) values (cid, placetaedu.uid())
  on conflict (course_id, user_id) do update set status = 'abierto', updated_at = now() returning id into tid;
  insert into placetaedu.support_messages (thread_id, author_id, from_staff, body) values (tid, placetaedu.uid(), false, t);
  update placetaedu.support_threads set pending_since = coalesce(pending_since, now()), updated_at = now() where id = tid;
  return tid;
end $$;

create function placetaedu.admin_support_reply(tid uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare h placetaedu.support_threads; c text; t text := btrim(coalesce(texto, '')); mid bigint;   -- mid: id del mensaje, para el registro
begin
  perform placetaedu.require_admin();
  if char_length(t) not between 1 and 2000 then raise exception 'Escribe una respuesta de hasta 2000 caracteres' using errcode = 'P0001'; end if;
  select * into h from placetaedu.support_threads where id = tid;
  if not found then raise exception 'Conversacion no valida' using errcode = 'P0002'; end if;
  select title into c from placetaedu.courses where id = h.course_id;
  insert into placetaedu.support_messages (thread_id, author_id, from_staff, body) values (tid, placetaedu.uid(), true, t) returning id into mid;
  update placetaedu.support_threads set pending_since = null, escalated_at = null, updated_at = now() where id = tid;
  -- El aviso tambien sale por correo (trigger de notificaciones, 0024).
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  values (h.user_id, 'system', 'Soporte ha respondido: «' || c || '»', left(t, 900), jsonb_build_object('curso', h.course_id, 'soporte', tid));
  perform placetaedu.write_audit('support.reply', 'support', tid::text, jsonb_build_object('mensaje', mid));
end $$;

create function placetaedu.admin_support_close(tid uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.support_threads set status = 'cerrado', pending_since = null, escalated_at = null, updated_at = now() where id = tid;
  if not found then raise exception 'Conversacion no valida' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('support.close', 'support', tid::text, '{}'::jsonb);
end $$;

create function placetaedu.admin_support_threads() returns table (id uuid, curso text, alumno text, correo text, estado text, pendiente_desde timestamptz,
  avisado timestamptz, mensajes int, ultimo text, actualizado timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select h.id, c.title, coalesce(nullif(btrim(r.first_name || ' ' || r.last_name), ''), p.display_name), p.email, h.status, h.pending_since, h.escalated_at,
    (select count(*)::int from placetaedu.support_messages m where m.thread_id = h.id),
    (select left(m.body, 160) from placetaedu.support_messages m where m.thread_id = h.id order by m.created_at desc limit 1), h.updated_at
    from placetaedu.support_threads h join placetaedu.courses c on c.id = h.course_id join placetaedu.profiles p on p.id = h.user_id
    left join placetaedu.registrations r on r.user_id = h.user_id
   order by (h.pending_since is null), h.pending_since, h.updated_at desc;
end $$;

-- Lo llama el servidor al procesar la cola de correo (cron y cada accion del campus). Devuelve cuantos hilos ha avisado.
create function placetaedu.support_escalate() returns int
language plpgsql security definer set search_path = '' as $$
declare h record; n int := 0; dirigido int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  for h in select t.id, t.pending_since, c.title, coalesce(nullif(btrim(r.first_name || ' ' || r.last_name), ''), p.display_name) as alumno
             from placetaedu.support_threads t join placetaedu.courses c on c.id = t.course_id join placetaedu.profiles p on p.id = t.user_id
             left join placetaedu.registrations r on r.user_id = t.user_id
            where t.status = 'abierto' and t.pending_since < now() - interval '24 hours'
              and (t.escalated_at is null or t.escalated_at < now() - interval '24 hours')
            for update of t skip locked loop
    select count(*) into dirigido from (
      select placetaedu.queue_email(a.user_id, 'aviso', 1::smallint,
        jsonb_build_object('titulo', 'Soporte sin responder desde hace más de 24 horas', 'texto',
          h.alumno || ' escribió a soporte del curso «' || h.title || '» el ' || to_char(h.pending_since at time zone 'Europe/Madrid', 'DD/MM/YYYY "a las" HH24:MI') ||
          ' y todavía no tiene respuesta.' || chr(10) || 'Respóndele en Administración → Soporte.'),
        'soporte-24h:' || h.id || ':' || a.user_id || ':' || to_char(now(), 'YYYYMMDDHH24'))
        from placetaedu.user_roles a join placetaedu.profiles p on p.id = a.user_id and p.status = 'active' and p.email is not null
       where a.role = 'admin') q;
    update placetaedu.support_threads set escalated_at = now() where id = h.id;
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function placetaedu.support_send(uuid, text), placetaedu.admin_support_reply(uuid, text), placetaedu.admin_support_close(uuid), placetaedu.admin_support_threads(), placetaedu.support_escalate() from public, anon;
grant execute on function placetaedu.support_send(uuid, text), placetaedu.admin_support_reply(uuid, text), placetaedu.admin_support_close(uuid), placetaedu.admin_support_threads() to edu_user;
revoke all on function placetaedu.support_escalate() from edu_user;
grant execute on function placetaedu.support_escalate() to edu_server;

-- 2. Cisco a peticion: en las convocatorias con Cisco incluido el alta no se crea al matricularse; la pide la persona
-- (con su correo registrado y su nombre legal), administracion recibe un correo, la da de alta en NetAcad y el sistema
-- le envia a la persona el correo con las instrucciones de acceso.
alter table placetaedu.cisco_enrollments add column legal_name text check (char_length(legal_name) <= 130),
  add column contact_email text check (contact_email is null or contact_email ~ '^[^@[:space:]<>",;]+@[^@[:space:]<>",;]+[.][^@[:space:]<>",;]+$'),
  add column consent_at timestamptz;

create or replace function placetaedu.on_enrollment_cisco() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  -- Cursos Cisco de siempre: alta automatica. Convocatorias con Cisco incluido: solo si la persona lo solicita (cisco_solicita).
  select title into t from placetaedu.courses where id = new.course_id and modality = 'cisco' and convocatoria_de is null;
  if t is not null then
    insert into placetaedu.cisco_enrollments (enrollment_id, status, requested_at) values (new.id, 'pending', now()) on conflict do nothing;
    insert into placetaedu.notifications (user_id, kind, title, body)
    values (new.user_id, 'cisco_pending', 'Hemos recibido tu solicitud de alta en Cisco',
            'El equipo de PlacetaEDU tramitará tu alta en «' || t || '» y te avisaremos aquí cuando esté hecha.');
  end if;
  return new;
end $$;

-- Requisitos y estado para la pantalla del curso.
create function placetaedu.my_cisco(eid uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare e placetaedu.enrollments; k placetaedu.cisco_enrollments; correo text; nombre text;
begin
  select * into e from placetaedu.enrollments where id = eid and user_id = placetaedu.uid();
  if not found then return null; end if;
  if not exists (select 1 from placetaedu.courses where id = e.course_id and modality = 'cisco') then return null; end if;
  select * into k from placetaedu.cisco_enrollments where enrollment_id = eid;
  select p.email into correo from placetaedu.profiles p where p.id = placetaedu.uid();
  select btrim(r.first_name || ' ' || r.last_name) into nombre from placetaedu.registrations r where r.user_id = placetaedu.uid();
  return jsonb_build_object('estado', coalesce(k.status::text, 'sin_solicitar'), 'solicitada', k.requested_at, 'usuario', k.cisco_username, 'clase', k.class_ref,
    'error', k.error_message, 'correo', correo, 'nombre', nombre, 'pasado', exists (select 1 from placetaedu.cisco_passed x where x.enrollment_id = eid));
end $$;

create function placetaedu.cisco_solicita(eid uuid, confirmo boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; c placetaedu.courses; correo text; nombre text; actual placetaedu.cisco_status;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into e from placetaedu.enrollments where id = eid and user_id = placetaedu.uid() and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select * into c from placetaedu.courses where id = e.course_id;
  if c.modality <> 'cisco' then raise exception 'Este curso no incluye Cisco' using errcode = 'P0001'; end if;
  if confirmo is not true then raise exception 'Confirma que tu nombre es el legal y que el correo es tuyo' using errcode = 'P0001'; end if;
  select p.email into correo from placetaedu.profiles p where p.id = placetaedu.uid() and p.status = 'active';
  if correo is null or correo !~ '^[^@[:space:]<>",;]+@[^@[:space:]<>",;]+[.][^@[:space:]<>",;]+$' or correo ~ '[.]invalid$' then
    raise exception 'Necesitas un correo registrado en tu cuenta para el alta en Cisco' using errcode = 'P0001'; end if;
  select btrim(r.first_name || ' ' || r.last_name) into nombre from placetaedu.registrations r where r.user_id = placetaedu.uid();
  if nombre is null or char_length(nombre) < 3 then raise exception 'Completa tu nombre y apellidos legales en tu cuenta' using errcode = 'P0001'; end if;
  select status into actual from placetaedu.cisco_enrollments where enrollment_id = eid;
  if actual = 'active' then raise exception 'Ya tienes el alta en Cisco' using errcode = 'P0001'; end if;
  if actual in ('pending', 'requested') then raise exception 'Tu solicitud ya está en trámite' using errcode = 'P0001'; end if;
  insert into placetaedu.cisco_enrollments (enrollment_id, status, requested_at, legal_name, contact_email, consent_at)
  values (eid, 'pending', now(), nombre, correo, now())
  on conflict (enrollment_id) do update set status = 'pending', requested_at = now(), legal_name = excluded.legal_name, contact_email = excluded.contact_email,
    consent_at = now(), error_message = null, updated_at = now();
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  values (placetaedu.uid(), 'cisco_pending', 'Solicitud de alta en Cisco enviada', 'Administración te dará de alta en Cisco Networking Academy y te enviará por correo las instrucciones de acceso.', jsonb_build_object('curso', c.id));
  perform placetaedu.queue_email(a.user_id, 'aviso', 1::smallint,
    jsonb_build_object('titulo', 'Nueva solicitud de alta en Cisco', 'texto',
      'Nombre legal: ' || nombre || chr(10) || 'Correo registrado: ' || correo || chr(10) || 'Curso: ' || c.title || chr(10) ||
      'Da de alta a esta persona en Cisco Networking Academy con ese correo y confírmalo en Administración → Altas Cisco: el sistema le enviará las instrucciones de acceso.'),
    'cisco-solicitud:' || eid || ':' || a.user_id || ':' || to_char(now(), 'YYYYMMDDHH24MISS'))
    from placetaedu.user_roles a join placetaedu.profiles p on p.id = a.user_id and p.status = 'active' and p.email is not null where a.role = 'admin';
  perform placetaedu.write_audit('cisco.request', 'enrollment', eid::text, jsonb_build_object('curso', c.id));
end $$;
revoke all on function placetaedu.my_cisco(uuid), placetaedu.cisco_solicita(uuid, boolean) from public, anon;
grant execute on function placetaedu.my_cisco(uuid), placetaedu.cisco_solicita(uuid, boolean) to edu_user;

-- El alta queda hecha con el correo de la persona; el correo de instrucciones puede llevar indicaciones de administracion.
create or replace function placetaedu.staff_cisco_update(eid uuid, nuevo placetaedu.cisco_status, usuario text, clase text, mensaje text)
returns void language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; t text; k placetaedu.cisco_enrollments;
begin
  perform placetaedu.require_admin();
  select * into e from placetaedu.enrollments where id = eid;
  select title into t from placetaedu.courses where id = e.course_id;
  if not found or t is null then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select * into k from placetaedu.cisco_enrollments where enrollment_id = eid;
  if nuevo = 'active' and (usuario is null or clase is null) then raise exception 'Faltan usuario y clase de Cisco' using errcode = 'P0001'; end if;
  if nuevo = 'active' and k.contact_email is not null and lower(usuario) <> lower(k.contact_email) then
    raise exception 'El usuario de Cisco debe ser el correo registrado de la persona (%)', k.contact_email using errcode = 'P0001'; end if;
  if nuevo = 'error' and (mensaje is null or char_length(mensaje) = 0) then raise exception 'Indica el motivo del error' using errcode = 'P0001'; end if;
  update placetaedu.cisco_enrollments set status = nuevo, cisco_username = usuario, class_ref = clase,
         error_message = case when nuevo = 'error' then mensaje end, updated_at = now() where enrollment_id = eid;
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  select e.user_id,
         case nuevo when 'active' then 'cisco_enrolled' when 'error' then 'cisco_error' else 'cisco_pending' end::placetaedu.notification_kind,
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»' when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy. Te hemos enviado por correo las instrucciones de acceso.' when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
  if nuevo = 'active' then
    perform placetaedu.queue_email(e.user_id, 'cisco_alta', 1::smallint, jsonb_build_object('curso', t, 'usuario', usuario, 'clase', clase, 'fecha', to_char(now(), 'YYYY-MM-DD'),
      'instrucciones', nullif(left(btrim(coalesce(mensaje, '')), 1500), '')), 'cisco:' || eid || ':' || to_char(now(), 'YYYYMMDDHH24MISS'));
  end if;
  perform placetaedu.write_audit('cisco.' || nuevo, 'enrollment', eid::text, jsonb_build_object('clase', clase));
end $$;

create or replace view placetaedu.cisco_queue with (security_invoker = true) as
  select c.enrollment_id, c.status, c.requested_at, c.updated_at, c.error_message,
         p.display_name as student, p.email, p.dip, co.title as course_title, e.group_id, c.legal_name, c.contact_email, c.consent_at
    from placetaedu.cisco_enrollments c
    join placetaedu.enrollments e on e.id = c.enrollment_id
    join placetaedu.profiles p on p.id = e.user_id
    join placetaedu.courses co on co.id = e.course_id;

revoke execute on function placetaedu.support_escalate() from edu_user;
commit;

-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion completa del esquema "placetaedu" (ya instalado). Solo crea lo que falte. Todo o nada. Se puede repetir.
begin;
do $$ begin if to_regclass('placetaedu.sessions') is null then raise exception 'PlacetaEDU no esta instalado: ejecuta instalar.sql'; end if; end $$;
-- ===== 0012 (segundo factor y panel)
do $m0012$ begin
  if to_regclass('placetaedu.mfa') is null then
    execute $q0012$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · segundo factor propio (TOTP) para administracion y listados del panel.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0012_admin_mfa.down.sql.
create table placetaedu.mfa (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  secret_enc text not null check (char_length(secret_enc) between 20 and 300),   -- cifrado por el servidor (AES-GCM)
  confirmed_at timestamptz,
  last_step bigint not null default 0,       -- un codigo no se puede reutilizar
  attempts int not null default 0,
  locked_until timestamptz
);
alter table placetaedu.sessions add column mfa_until timestamptz;

-- Cuenta de administracion de una sesion viva (nulo si no lo es). Uso interno.
create function placetaedu.mfa_admin_of(hash text) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from placetaedu.sessions s join placetaedu.user_roles r on r.user_id = s.user_id and r.role = 'admin'
    join placetaedu.profiles p on p.id = s.user_id and p.status = 'active'
   where s.token_hash = hash and s.expires_at > now();
$$;
create function placetaedu.auth_session_aal(hash text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return placetaedu.mfa_admin_of(hash) is not null and exists (select 1 from placetaedu.sessions where token_hash = hash and mfa_until > now());
end $$;
-- Guarda una clave nueva mientras no este confirmada. Devuelve falso si ya hay una confirmada.
create function placetaedu.auth_mfa_start(hash text, secreto text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  insert into placetaedu.mfa (user_id, secret_enc) values (uid, secreto)
  on conflict (user_id) do update set secret_enc = excluded.secret_enc, last_step = 0 where placetaedu.mfa.confirmed_at is null;
  return found;
end $$;
-- Cuenta el intento ANTES de comprobar el codigo: cinco seguidos bloquean 15 minutos.
create function placetaedu.auth_mfa_attempt(hash text) returns table (secret_enc text, last_step bigint, locked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid; m placetaedu.mfa;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  select * into m from placetaedu.mfa where user_id = uid for update;
  if not found then return; end if;
  if m.locked_until > now() then return query select null::text, 0::bigint, true; return; end if;
  update placetaedu.mfa set attempts = case when attempts >= 4 then 0 else attempts + 1 end,
         locked_until = case when attempts >= 4 then now() + interval '15 minutes' end where user_id = uid;
  return query select m.secret_enc, m.last_step, false;
end $$;
create function placetaedu.auth_mfa_success(hash text, step bigint) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then return false; end if;
  update placetaedu.mfa set last_step = step, attempts = 0, locked_until = null, confirmed_at = coalesce(confirmed_at, now()) where user_id = uid and last_step < step;
  if not found then return false; end if;
  update placetaedu.sessions set mfa_until = now() + interval '1 hour' where token_hash = hash;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'mfa.verified', 'user', uid::text);
  return true;
end $$;

-- Listados del panel (exigen administracion con segundo factor)
create function placetaedu.admin_users() returns table (id uuid, name text, email text, status text, roles text[], created_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select p.id, p.display_name, p.email, p.status, array(select r.role::text from placetaedu.user_roles r where r.user_id = p.id order by 1), p.created_at
    from placetaedu.profiles p order by p.created_at desc limit 500;
end $$;
create function placetaedu.admin_enrollments() returns table (id uuid, student text, email text, course text, status text, passed boolean, certificate_id uuid, code text, revoked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select e.id, p.display_name, p.email, c.title, e.status::text, coalesce(g.passed, false), ce.id, ce.verification_code, ce.revoked_at is not null
    from placetaedu.enrollments e join placetaedu.profiles p on p.id = e.user_id join placetaedu.courses c on c.id = e.course_id
    left join placetaedu.certificates ce on ce.enrollment_id = e.id left join lateral placetaedu.grade_of(e.id) g on true
   order by e.created_at desc limit 500;
end $$;

alter table placetaedu.mfa enable row level security;
revoke all on placetaedu.mfa from public, anon, edu_user;
revoke all on function placetaedu.mfa_admin_of(text), placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint),
  placetaedu.admin_users(), placetaedu.admin_enrollments() from public, anon, edu_user;
grant execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) to edu_server;
grant execute on function placetaedu.admin_users(), placetaedu.admin_enrollments() to edu_user;

revoke execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) from edu_user;
$q0012$;
    raise notice 'Aplicada 0012';
  else raise notice '0012 ya estaba aplicada';
  end if;
end $m0012$;
-- ===== 0013 (centros e instructores)
do $m0013$ begin
  if to_regclass('placetaedu.centers') is null then
    execute $q0013$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · centros adscritos e instructores por centro o por curso.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0013_centros.down.sql.
create table placetaedu.centers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 160),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index centers_name on placetaedu.centers (lower(name));
create table placetaedu.center_instructors (center_id uuid not null references placetaedu.centers (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade, primary key (center_id, user_id));
create table placetaedu.center_courses (center_id uuid not null references placetaedu.centers (id) on delete cascade,
  course_id uuid not null references placetaedu.courses (id) on delete cascade, primary key (center_id, course_id));
create table placetaedu.course_instructors (course_id uuid not null references placetaedu.courses (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade, primary key (course_id, user_id));
alter table placetaedu.groups add column center_id uuid references placetaedu.centers (id);

-- Puede impartir: instructor activo y, segun el caso, miembro de un centro activo que ofrece el curso, o responsable o asignado al curso.
create function placetaedu.can_teach(cid uuid, centro uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select placetaedu.is_active_user() and placetaedu.has_role('instructor') and case when centro is null
    then placetaedu.is_course_owner(cid) or exists (select 1 from placetaedu.course_instructors where course_id = cid and user_id = placetaedu.uid())
    else exists (select 1 from placetaedu.centers c join placetaedu.center_instructors i on i.center_id = c.id and i.user_id = placetaedu.uid()
                   join placetaedu.center_courses k on k.center_id = c.id and k.course_id = cid where c.id = centro and c.active) end;
$$;
create function placetaedu.teaches_group(gid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.groups g where g.id = gid and g.instructor_id = placetaedu.uid() and placetaedu.can_teach(g.course_id, g.center_id));
$$;

-- El nombre de un centro adscrito solo lo lleva un grupo de ese centro (sale en el certificado).
create function placetaedu.group_center_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.center_id is not null then select name into new.center_name from placetaedu.centers where id = new.center_id;
  elsif exists (select 1 from placetaedu.centers where lower(name) = lower(trim(new.center_name))) then
    raise exception 'Ese nombre es de un centro adscrito' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger group_center_name before insert or update of center_name, center_id on placetaedu.groups for each row execute function placetaedu.group_center_name();
-- Un codigo deja de admitir altas si el instructor pierde la asignacion o el centro se desactiva.
create function placetaedu.group_still_valid() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from placetaedu.groups g left join placetaedu.centers c on c.id = g.center_id
              where g.id = new.group_id and (not coalesce(c.active, true)
                or (g.center_id is not null and not exists (select 1 from placetaedu.center_instructors i where i.center_id = g.center_id and i.user_id = g.instructor_id))
                or (g.center_id is not null and not exists (select 1 from placetaedu.center_courses k where k.center_id = g.center_id and k.course_id = g.course_id)))) then
    raise exception 'Este grupo ya no admite inscripciones' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger group_still_valid before insert or update of group_id on placetaedu.enrollments for each row when (new.group_id is not null) execute function placetaedu.group_still_valid();

create or replace function placetaedu.instructor_roster()
returns table (enrollment_id uuid, course_id uuid, course_title text, center_name text, student text, units_done bigint, units_total bigint,
               average numeric, passed boolean, can_grade boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if placetaedu.uid() is null or not placetaedu.is_active_user() or not placetaedu.has_role('instructor') then
    raise exception 'Solo instructores' using errcode = '42501'; end if;
  return query
  select e.id, c.id, c.title, g.center_name, p.display_name,
         (select count(*) from placetaedu.activity_progress ap join placetaedu.activities a on a.id = ap.activity_id where a.course_id = c.id and a.required and ap.user_id = e.user_id),
         (select count(*) from placetaedu.activities a where a.course_id = c.id and a.required),
         gr.average, gr.passed, coalesce(c.owner_id = placetaedu.uid(), false) or coalesce(placetaedu.teaches_group(g.id), false)
    from placetaedu.enrollments e
    join placetaedu.courses c on c.id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id
    left join placetaedu.groups g on g.id = e.group_id
    cross join lateral placetaedu.grade_of(e.id) gr
   where e.status in ('active', 'completed') and e.user_id <> placetaedu.uid() and (c.owner_id = placetaedu.uid() or placetaedu.teaches_group(g.id))
   order by c.title, g.center_name, p.display_name;
end $$;

create or replace function placetaedu.set_activity_score(eid uuid, aid uuid, nota numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments;
begin
  select * into e from placetaedu.enrollments where id = eid and status in ('active', 'completed');
  if not found or not exists (select 1 from placetaedu.activities a where a.id = aid and a.course_id = e.course_id and a.graded) then
    raise exception 'Matricula o actividad no validas' using errcode = 'P0002'; end if;
  if not ((placetaedu.is_course_owner(e.course_id) or coalesce(placetaedu.teaches_group(e.group_id), false)) and placetaedu.is_active_user()) then perform placetaedu.require_admin(); end if;
  if e.user_id = placetaedu.uid() then raise exception 'No puedes calificarte' using errcode = '42501'; end if;
  if nota is null or nota not between 0 and 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  insert into placetaedu.activity_progress (user_id, activity_id, score) values (e.user_id, aid, nota)
  on conflict (user_id, activity_id) do update set score = excluded.score;
  perform placetaedu.write_audit('activity.score', 'enrollment', eid::text, jsonb_build_object('activity', aid, 'score', nota));
end $$;

drop policy enrollments_select on placetaedu.enrollments;
create policy enrollments_select on placetaedu.enrollments for select to edu_user
  using (user_id = placetaedu.uid() or placetaedu.is_course_owner(course_id) or placetaedu.teaches_group(group_id));
drop policy groups_update_instructor on placetaedu.groups;
create policy groups_update_instructor on placetaedu.groups for update to edu_user
  using (placetaedu.teaches_group(id)) with check (instructor_id = placetaedu.uid());
grant select (center_id) on placetaedu.groups to edu_user;

drop function placetaedu.create_group(uuid, text, int);
create function placetaedu.create_group(cid uuid, centro text, plazas int default null, centro_id uuid default null) returns text
language plpgsql security definer set search_path = '' as $$
declare codigo text;
begin
  if placetaedu.uid() is null or not coalesce(placetaedu.can_teach(cid, centro_id), false) then
    raise exception 'No impartes este curso' using errcode = '42501'; end if;
  if centro_id is not null then select name into centro from placetaedu.centers where id = centro_id; end if;
  centro := trim(coalesce(centro, ''));
  if char_length(centro) not between 2 and 160 or (plazas is not null and plazas not between 1 and 1000) then
    raise exception 'Centro o plazas no validos' using errcode = 'P0001'; end if;
  codigo := 'PE-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
  insert into placetaedu.groups (course_id, instructor_id, center_name, center_id, code_hash, max_seats)
  values (cid, placetaedu.uid(), centro, centro_id, encode(extensions.digest(codigo, 'sha256'), 'hex'), plazas);
  return codigo;
end $$;

-- Cursos que puedo impartir (centro nulo: como instructor de la plataforma)
create function placetaedu.my_teaching() returns table (course_id uuid, course_title text, center_id uuid, center_name text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.title, null::uuid, null::text from placetaedu.courses c where placetaedu.can_teach(c.id, null)
  union all
  select c.id, c.title, z.id, z.name from placetaedu.centers z join placetaedu.center_courses k on k.center_id = z.id join placetaedu.courses c on c.id = k.course_id
   where placetaedu.can_teach(c.id, z.id)
  order by 2, 4 nulls first;
$$;

create function placetaedu.admin_centers() returns table (id uuid, name text, active boolean, instructors uuid[], courses uuid[])
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select c.id, c.name, c.active, array(select i.user_id from placetaedu.center_instructors i where i.center_id = c.id),
    array(select k.course_id from placetaedu.center_courses k where k.center_id = c.id) from placetaedu.centers c order by c.name;
end $$;
create function placetaedu.admin_course_instructors() returns table (course_id uuid, user_id uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select ci.course_id, ci.user_id from placetaedu.course_instructors ci;
end $$;
create function placetaedu.admin_create_center(nombre text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  nombre := trim(coalesce(nombre, ''));
  insert into placetaedu.centers (name) values (nombre);
  perform placetaedu.write_audit('center.create', 'center', nombre, null);
end $$;
create function placetaedu.admin_set_center_active(centro uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.centers set active = activo where id = centro;
  if not found then raise exception 'Centro no valido' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('center.active', 'center', centro::text, jsonb_build_object('active', activo));
end $$;
create function placetaedu.admin_center_instructor(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if asignar and not exists (select 1 from placetaedu.user_roles where user_id = elemento and role = 'instructor') then
    raise exception 'Primero dale el rol de instructor' using errcode = 'P0001'; end if;
  if asignar then insert into placetaedu.center_instructors (center_id, user_id) values (destino, elemento) on conflict do nothing;
  else delete from placetaedu.center_instructors where center_id = destino and user_id = elemento; end if;
  perform placetaedu.write_audit('center_instructor', 'center', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;
create function placetaedu.admin_center_course(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if asignar then insert into placetaedu.center_courses (center_id, course_id) values (destino, elemento) on conflict do nothing;
  else delete from placetaedu.center_courses where center_id = destino and course_id = elemento; end if;
  perform placetaedu.write_audit('center_course', 'center', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;
create function placetaedu.admin_course_instructor(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if asignar and not exists (select 1 from placetaedu.user_roles where user_id = elemento and role = 'instructor') then
    raise exception 'Primero dale el rol de instructor' using errcode = 'P0001'; end if;
  if asignar then insert into placetaedu.course_instructors (course_id, user_id) values (destino, elemento) on conflict do nothing;
  else delete from placetaedu.course_instructors where course_id = destino and user_id = elemento; end if;
  perform placetaedu.write_audit('course_instructor', 'course', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;

alter table placetaedu.centers enable row level security;
alter table placetaedu.center_instructors enable row level security;
alter table placetaedu.center_courses enable row level security;
alter table placetaedu.course_instructors enable row level security;
revoke all on placetaedu.centers, placetaedu.center_instructors, placetaedu.center_courses, placetaedu.course_instructors from public, anon, edu_user;
revoke all on function placetaedu.group_center_name(), placetaedu.group_still_valid(), placetaedu.can_teach(uuid, uuid), placetaedu.teaches_group(uuid), placetaedu.create_group(uuid, text, int, uuid), placetaedu.my_teaching(), placetaedu.admin_centers(), placetaedu.admin_course_instructors(), placetaedu.admin_create_center(text), placetaedu.admin_set_center_active(uuid, boolean), placetaedu.admin_center_instructor(uuid, uuid, boolean), placetaedu.admin_center_course(uuid, uuid, boolean), placetaedu.admin_course_instructor(uuid, uuid, boolean) from public, anon, edu_user;
grant execute on function placetaedu.can_teach(uuid, uuid), placetaedu.teaches_group(uuid), placetaedu.create_group(uuid, text, int, uuid), placetaedu.my_teaching(), placetaedu.admin_centers(), placetaedu.admin_course_instructors(), placetaedu.admin_create_center(text), placetaedu.admin_set_center_active(uuid, boolean), placetaedu.admin_center_instructor(uuid, uuid, boolean), placetaedu.admin_center_course(uuid, uuid, boolean), placetaedu.admin_course_instructor(uuid, uuid, boolean) to edu_user;   -- comprueban el rol dentro

$q0013$;
    raise notice 'Aplicada 0013';
  else raise notice '0013 ya estaba aplicada';
  end if;
end $m0013$;
-- ===== 0014 (PlacetaID y PostBecas)
do $m0014$ begin
  if to_regclass('placetaedu.postbecas') is null then
    execute $q0014$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · vinculacion con PlacetaID (DIP verificado), cuenta elegida en Placeta One y PostBecas.
-- ESTADO: propuesta, pendiente de aprobacion humana (y de revision del nivel DEVAI, ADR 0002). Reversion: 0014_postbecas.down.sql.
create table placetaedu.placetaid_links (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  dip text not null unique check (dip ~ '^[0-9]{8}[A-Z]$'),   -- un DIP, una cuenta
  token_enc text not null check (char_length(token_enc) <= 8000),   -- cifrado por el servidor
  token_expires timestamptz not null,
  linked_at timestamptz not null default now()
);
create table placetaedu.bank_accounts (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  selector_id text check (char_length(selector_id) <= 100),       -- solicitud abierta en Placeta One
  iban_enc text check (char_length(iban_enc) <= 400),
  iban_mask text check (char_length(iban_mask) <= 40),
  chosen_at timestamptz
);
create table placetaedu.postbecas (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  user_id uuid not null references placetaedu.users (id),
  fondo uuid not null,
  importe numeric(12,2) not null check (importe > 0),
  objetivo numeric(12,2),                    -- total asignado que se pide al banco (fijo para poder repetir)
  beneficiario uuid,
  intento int not null default 1,
  estado text not null default 'procesando' check (estado in ('procesando', 'emitida', 'rechazada')),
  detalle text,
  actor_id uuid not null references placetaedu.users (id),
  updated_at timestamptz not null default now()
);
-- Un solo pago en curso por persona: el total asignado en el fondo es por persona.
create unique index postbecas_en_curso on placetaedu.postbecas (user_id) where estado = 'procesando';

create function placetaedu.session_user_id(hash text) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from placetaedu.sessions s join placetaedu.profiles p on p.id = s.user_id and p.status = 'active' where s.token_hash = hash and s.expires_at > now();
$$;
create function placetaedu.auth_placetaid_link(hash text, nuevo_dip text, token text, caduca timestamptz) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; actual text;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.session_user_id(hash);
  if uid is null then return 'sin_sesion'; end if;
  select dip into actual from placetaedu.placetaid_links where user_id = uid;
  if actual <> nuevo_dip then return 'otro_dip'; end if;
  if exists (select 1 from placetaedu.placetaid_links where dip = nuevo_dip and user_id <> uid)
     or exists (select 1 from placetaedu.profiles where dip = nuevo_dip and id <> uid) then return 'dip_en_uso'; end if;
  insert into placetaedu.placetaid_links (user_id, dip, token_enc, token_expires) values (uid, nuevo_dip, token, caduca)
  on conflict (user_id) do update set token_enc = excluded.token_enc, token_expires = excluded.token_expires;
  update placetaedu.profiles set dip = nuevo_dip where id = uid;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'placetaid.link', 'user', uid::text);
  return 'ok';
end $$;
-- Entrar con PlacetaID: solo en una cuenta que ya lo tenga vinculado.
create function placetaedu.auth_placetaid_login(quien text, token text, caduca timestamptz, nuevo_hash text, horas int) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select l.user_id into uid from placetaedu.placetaid_links l join placetaedu.profiles p on p.id = l.user_id and p.status = 'active' where l.dip = quien;
  if uid is null then return false; end if;
  update placetaedu.placetaid_links set token_enc = token, token_expires = caduca where user_id = uid;
  insert into placetaedu.sessions (token_hash, user_id, expires_at) values (nuevo_hash, uid, now() + make_interval(hours => least(greatest(horas, 1), 720)));
  update placetaedu.users set last_login_at = now() where id = uid;
  return true;
end $$;
create function placetaedu.auth_account_context(hash text) returns table (user_id uuid, dip text, token_enc text, vigente boolean, selector_id text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select l.user_id, l.dip, l.token_enc, l.token_expires > now(), b.selector_id
    from placetaedu.placetaid_links l left join placetaedu.bank_accounts b on b.user_id = l.user_id where l.user_id = placetaedu.session_user_id(hash);
end $$;
create function placetaedu.auth_selector_set(hash text, solicitud text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select user_id into uid from placetaedu.placetaid_links where user_id = placetaedu.session_user_id(hash);
  if uid is null then return false; end if;
  insert into placetaedu.bank_accounts (user_id, selector_id) values (uid, solicitud) on conflict (user_id) do update set selector_id = excluded.selector_id;
  return true;
end $$;
create function placetaedu.auth_account_save(hash text, solicitud text, iban text, mascara text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid := placetaedu.session_user_id(hash);
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.bank_accounts set iban_enc = iban, iban_mask = mascara, chosen_at = now(), selector_id = null where user_id = uid and selector_id = solicitud;
  if not found then return false; end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'account.choose', 'user', uid::text);
  return true;
end $$;
create function placetaedu.my_placetaid() returns table (vinculado boolean, dip_oculto text, cuenta text)
language sql stable security definer set search_path = '' as $$
  select l.user_id is not null, case when l.dip is not null then '•••••' || right(l.dip, 4) end, b.iban_mask
    from (select placetaedu.uid() as id) yo left join placetaedu.placetaid_links l on l.user_id = yo.id left join placetaedu.bank_accounts b on b.user_id = yo.id;
$$;

-- Administracion con segundo factor, comprobada sobre la sesion; devuelve su DIP verificado.
create function placetaedu.postbeca_admin(hash text) returns table (user_id uuid, dip text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid := placetaedu.mfa_admin_of(hash);
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if uid is null or not exists (select 1 from placetaedu.sessions where token_hash = hash and mfa_until > now()) then
    raise exception 'Solo administracion con segundo factor' using errcode = '42501'; end if;
  return query select uid, (select l.dip from placetaedu.placetaid_links l where l.user_id = uid);
end $$;
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.grade_of(e.id) g left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
-- Reserva el pago de una matricula. Si ya estaba en curso se repite con el mismo fondo e importe.
create function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id and c.audience = 'placeta_joven'
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null cross join lateral placetaedu.grade_of(en.id) g
   where en.id = eid and en.status in ('active', 'completed') and g.passed;
  if e.id is null then raise exception 'La matricula no esta lista: curso superado, PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if x.estado = 'emitida' then raise exception 'Esta PostBeca ya esta emitida' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.enrollment_id is null then
    insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, nuevo_fondo, nuevo_importe, a.user_id) returning * into x;
  elsif x.estado = 'rechazada' then
    update placetaedu.postbecas set fondo = nuevo_fondo, importe = nuevo_importe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
     where enrollment_id = eid returning * into x;
  elsif x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then
    raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001';
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create function placetaedu.postbeca_update(hash text, eid uuid, nuevo_estado text, nuevo_objetivo numeric, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  update placetaedu.postbecas set estado = nuevo_estado, objetivo = coalesce(objetivo, nuevo_objetivo), beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'procesando';
  if not found then raise exception 'Pago no encontrado' using errcode = 'P0002'; end if;
  if nuevo_estado <> 'procesando' then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, 'postbeca.' || nuevo_estado, 'enrollment', eid::text);
  end if;
end $$;

-- Programa Placeta Joven: lo marca administracion mientras PlacetaID no lo informe.
create function placetaedu.admin_set_placeta_joven(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.profiles set programs = case when activo then array_append(array_remove(programs, 'placeta_joven'), 'placeta_joven') else array_remove(programs, 'placeta_joven') end where id = uid;
  if not found then raise exception 'Cuenta no valida' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('program.placeta_joven', 'user', uid::text, jsonb_build_object('active', activo));
end $$;
create function placetaedu.admin_placeta_joven() returns setof uuid
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select id from placetaedu.profiles where 'placeta_joven' = any (programs);
end $$;

alter table placetaedu.placetaid_links enable row level security;
alter table placetaedu.bank_accounts enable row level security;
alter table placetaedu.postbecas enable row level security;
revoke all on placetaedu.placetaid_links, placetaedu.bank_accounts, placetaedu.postbecas from public, anon, edu_user;
revoke all on function placetaedu.session_user_id(text), placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text), placetaedu.my_placetaid(), placetaedu.admin_set_placeta_joven(uuid, boolean), placetaedu.admin_placeta_joven() from public, anon, edu_user;
grant execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) to edu_server;
grant execute on function placetaedu.my_placetaid(), placetaedu.admin_set_placeta_joven(uuid, boolean), placetaedu.admin_placeta_joven() to edu_user;

revoke execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) from edu_user;
$q0014$;
    raise notice 'Aplicada 0014';
  else raise notice '0014 ya estaba aplicada';
  end if;
end $m0014$;
-- ===== 0015 (fondo de cada curso)
do $m0015$ begin
  if to_regclass('placetaedu.course_funds') is null then
    execute $q0015$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · fondo PostBecas (y su importe habitual) de cada curso de Placeta Joven.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0015_fondos_curso.down.sql.
create table placetaedu.course_funds (
  course_id uuid primary key references placetaedu.courses (id) on delete cascade,
  fondo uuid not null,                                   -- identificador del fondo en Placeta One
  importe numeric(12,2) check (importe > 0),             -- importe propuesto al pagar; opcional
  updated_at timestamptz not null default now()
);
alter table placetaedu.course_funds enable row level security;
revoke all on placetaedu.course_funds from public, anon, edu_user;

-- fondo nulo: quita el fondo del curso.
create function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if not exists (select 1 from placetaedu.courses where id = cid and audience = 'placeta_joven') then raise exception 'Solo los cursos de Placeta Joven tienen fondo' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
create function placetaedu.admin_course_funds() returns table (course_id uuid, fondo uuid, importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select f.course_id, f.fondo, f.importe from placetaedu.course_funds f;
end $$;
revoke all on function placetaedu.admin_set_course_fund(uuid, uuid, numeric), placetaedu.admin_course_funds() from public, anon, edu_user;
grant execute on function placetaedu.admin_set_course_fund(uuid, uuid, numeric), placetaedu.admin_course_funds() to edu_user;

drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.grade_of(e.id) g left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;

revoke execute on function placetaedu.postbeca_list(text) from edu_user;
$q0015$;
    raise notice 'Aplicada 0015';
  else raise notice '0015 ya estaba aplicada';
  end if;
end $m0015$;
-- ===== 0016 (PostBeca por modulos)
do $m0016$ begin
  if to_regclass('placetaedu.postbecas_matricula_estado') is null then
    execute $q0016$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · la PostBeca se reparte por partes (modulos y examen final): solo las aprobadas.
-- Cisco: 200 Pz por curso superado (lo confirma administracion). Cursos propios: 300 Pz como maximo.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0016_postbeca_modulos.down.sql.
alter table placetaedu.postbecas add column pagado numeric(12,2) not null default 0;   -- total ya emitido de esa matricula
update placetaedu.postbecas set pagado = importe where estado = 'emitida';
create index postbecas_matricula_estado on placetaedu.postbecas (estado);

create table placetaedu.cisco_passed (   -- el certificado lo expide Cisco: administracion confirma que se ha superado
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  confirmed_by uuid not null references placetaedu.users (id),
  confirmed_at timestamptz not null default now()
);
alter table placetaedu.cisco_passed enable row level security;
revoke all on placetaedu.cisco_passed from public, anon, edu_user;
create function placetaedu.admin_cisco_passed(eid uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if not exists (select 1 from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.modality = 'cisco'
                  where e.id = eid and e.status in ('active', 'completed') and e.user_id <> placetaedu.uid()) then
    raise exception 'Matricula Cisco no valida (nadie confirma la suya)' using errcode = 'P0001'; end if;
  insert into placetaedu.cisco_passed (enrollment_id, confirmed_by) values (eid, placetaedu.uid()) on conflict do nothing;
  perform placetaedu.write_audit('cisco.passed', 'enrollment', eid::text, '{}'::jsonb);
end $$;
revoke all on function placetaedu.admin_cisco_passed(uuid) from public, anon, edu_user;
grant execute on function placetaedu.admin_cisco_passed(uuid) to edu_user;

-- Partes de un curso. Propios: cada modulo con actividades obligatorias o calificadas y cada examen final.
-- Un modulo se aprueba con todas hechas y las calificadas con la nota minima. Cisco: una sola parte.
create function placetaedu.module_progress(eid uuid) returns table (aprobados int, total int)
language sql stable security definer set search_path = '' as $$
  with e as (select en.id, en.user_id, c.id as course_id, c.modality, c.passing_grade from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id where en.id = eid),
  partes as (
    select bool_and(p.activity_id is not null and (not a.graded or coalesce(p.score, -1) >= coalesce(a.min_score, e.passing_grade))) as ok
      from e join placetaedu.activities a on a.course_id = e.course_id and a.module_id is not null and (a.required or a.graded)
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
     where e.modality <> 'cisco' group by a.module_id
    union all
    select exists (select 1 from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired')
                    and t.review <> 'invalid' and t.score >= coalesce(x.min_score, e.passing_grade))
      from e join placetaedu.exams x on x.course_id = e.course_id where e.modality <> 'cisco'
    union all
    select exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id) from e where e.modality = 'cisco')
  select (count(*) filter (where ok))::int, count(*)::int from partes;
$$;
-- Total que reparte un curso: nulo si no tiene fondo.
create function placetaedu.postbeca_total(cid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select case when c.modality = 'cisco' then 200 else least(f.importe, 300) end
    from placetaedu.course_funds f join placetaedu.courses c on c.id = f.course_id where f.course_id = cid;
$$;
-- Lo que falta por pagar (nunca negativo; redondeo a la baja).
create function placetaedu.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select trunc(placetaedu.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2)
      from placetaedu.enrollments e cross join lateral placetaedu.module_progress(e.id) m where e.id = eid), 0)
    - coalesce((select x.pagado from placetaedu.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
revoke all on function placetaedu.module_progress(uuid), placetaedu.postbeca_total(uuid), placetaedu.postbeca_due(uuid) from public, anon, edu_user;

-- Cualquier curso puede tener fondo: lo decide administracion.
create or replace function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform placetaedu.require_admin();
  select modality into modo from placetaedu.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if modo = 'cisco' then nuevo_importe := 200;
    elsif nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco'
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and ((f.course_id is not null and (m.aprobados > 0 or c.modality = 'cisco')) or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;
create or replace function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas; f uuid; debe numeric;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
    debe := placetaedu.postbeca_due(eid);
    if f is null or f <> nuevo_fondo then raise exception 'Usa el fondo guardado en el curso' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update placetaedu.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create or replace function placetaedu.postbeca_update(hash text, eid uuid, nuevo_estado text, nuevo_objetivo numeric, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  update placetaedu.postbecas set estado = nuevo_estado, objetivo = coalesce(objetivo, nuevo_objetivo), beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now(),
         pagado = pagado + case when nuevo_estado = 'emitida' then importe else 0 end
   where enrollment_id = eid and estado = 'procesando';
  if not found then raise exception 'Pago no encontrado' using errcode = 'P0002'; end if;
  if nuevo_estado <> 'procesando' then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, 'postbeca.' || nuevo_estado, 'enrollment', eid::text);
  end if;
end $$;


revoke execute on function placetaedu.postbeca_list(text) from edu_user;
$q0016$;
    raise notice 'Aplicada 0016';
  else raise notice '0016 ya estaba aplicada';
  end if;
end $m0016$;
-- ===== 0017 (asignar y pagar, tipos de curso)
do $m0017$ begin
  if to_regclass('placetaedu.postbeca_assigned') is null then
    execute $q0017$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · asignar y pagar son dos pasos; tipo de curso (microcurso, curso, programa).
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0017_asignacion_postbeca.down.sql.
alter table placetaedu.courses add column tipo text check (tipo in ('microcurso', 'curso', 'programa'));   -- nulo: curso (Cisco: programa)
create function placetaedu.admin_set_course_type(cid uuid, nuevo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.courses set tipo = nuevo where id = cid;
  if not found then raise exception 'Curso no valido' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('course.type', 'course', cid::text, jsonb_build_object('tipo', nuevo));
end $$;
create function placetaedu.admin_course_types() returns table (course_id uuid, tipo text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select c.id, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end) from placetaedu.courses c;
end $$;
revoke all on function placetaedu.admin_set_course_type(uuid, text), placetaedu.admin_course_types() from public, anon, edu_user;
grant execute on function placetaedu.admin_set_course_type(uuid, text), placetaedu.admin_course_types() to edu_user;

create table placetaedu.postbeca_assigned (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  user_id uuid not null references placetaedu.users (id),
  fondo uuid not null,
  importe numeric(12,2) not null check (importe > 0),     -- lo que se pide asignar a esta matricula
  confirmado numeric(12,2) not null default 0,            -- lo que el banco ha aceptado
  estado text not null default 'pendiente' check (estado in ('pendiente', 'asignada', 'rechazada')),
  beneficiario uuid,
  detalle text,
  actor_id uuid not null references placetaedu.users (id),
  updated_at timestamptz not null default now()
);
alter table placetaedu.postbeca_assigned enable row level security;
revoke all on placetaedu.postbeca_assigned from public, anon, edu_user;

-- Reserva la asignacion y devuelve el total que debe tener la persona en ese fondo (figura una sola vez por fondo).
create function placetaedu.postbeca_assign(hash text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  n := placetaedu.postbeca_total(e.course_id);
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, a.user_id)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create function placetaedu.postbeca_assigned_result(hash text, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.postbeca_admin(hash);
  update placetaedu.postbeca_assigned set estado = nuevo_estado, confirmado = case when nuevo_estado = 'asignada' then importe else confirmado end,
         beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'pendiente';
  if not found then raise exception 'Asignacion no encontrada' using errcode = 'P0002'; end if;
end $$;
revoke all on function placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) to edu_server;

create or replace function placetaedu.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select trunc(coalesce((select nullif(a.confirmado, 0) from placetaedu.postbeca_assigned a where a.enrollment_id = e.id), placetaedu.postbeca_total(e.course_id)) * m.aprobados / nullif(m.total, 0), 2)
      from placetaedu.enrollments e cross join lateral placetaedu.module_progress(e.id) m where e.id = eid), 0)
    - coalesce((select x.pagado from placetaedu.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end)
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;
create or replace function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas; f uuid; debe numeric;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select s.fondo into f from placetaedu.postbeca_assigned s where s.enrollment_id = eid and s.confirmado > 0;
    if f is null then raise exception 'Asigna antes la PostBeca' using errcode = 'P0001'; end if;
    debe := placetaedu.postbeca_due(eid);
    if f <> nuevo_fondo then raise exception 'Usa el fondo en el que se asigno' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update placetaedu.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;

revoke execute on function placetaedu.postbeca_list(text), placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) from edu_user;
$q0017$;
    raise notice 'Aplicada 0017';
  else raise notice '0017 ya estaba aplicada';
  end if;
end $m0017$;
-- ===== 0018 (vouchers de 30 dias)
do $m0018$ begin
  if to_regclass('placetaedu.postbeca_vouchers') is null then
    execute $q0018$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · voucher de 30 dias: quien aprueba algo con PostBeca sin DIP vinculado debe vincular PlacetaID en ese plazo.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0018_vouchers_postbeca.down.sql.
create table placetaedu.postbeca_vouchers (
  enrollment_id uuid primary key references placetaedu.enrollments (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  codigo text not null unique default 'PB-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 days',
  claimed_at timestamptz
);
alter table placetaedu.postbeca_vouchers enable row level security;
revoke all on placetaedu.postbeca_vouchers from public, anon, edu_user;

create function placetaedu.voucher_check(eid uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare e record; v placetaedu.postbeca_vouchers;
begin
  select en.id, en.user_id, c.title into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.course_funds f on f.course_id = c.id
   where en.id = eid and en.status in ('active', 'completed') and not exists (select 1 from placetaedu.placetaid_links l where l.user_id = en.user_id);
  if e.id is null or (select m.aprobados from placetaedu.module_progress(eid) m) = 0 then return; end if;
  insert into placetaedu.postbeca_vouchers (enrollment_id, user_id) values (eid, e.user_id) on conflict do nothing returning * into v;
  if v.enrollment_id is null then return; end if;
  insert into placetaedu.notifications (user_id, kind, title, body, data) values (e.user_id, 'system', 'Tienes una PostBeca por reclamar',
    'Voucher ' || v.codigo || ' de «' || e.title || '». Antes del ' || to_char(v.expires_at at time zone 'Europe/Madrid', 'DD/MM/YYYY HH24:MI')
    || ': entra en «PostBeca», vincula tu PlacetaID y elige tu cuenta.', jsonb_build_object('voucher', v.codigo));
end $$;
create function placetaedu.on_voucher_progress() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'activity_progress' then
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.activities a on a.course_id = e.course_id where a.id = new.activity_id and e.user_id = new.user_id;
  elsif tg_table_name = 'exam_attempts' then
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.exams x on x.course_id = e.course_id where x.id = new.exam_id and e.user_id = new.user_id;
  elsif tg_table_name = 'cisco_passed' then
    perform placetaedu.voucher_check(new.enrollment_id);
  else
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e where e.course_id = new.course_id;
  end if;
  return null;
end $$;
create trigger voucher_actividad after insert or update on placetaedu.activity_progress for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_examen after insert or update on placetaedu.exam_attempts for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_cisco after insert on placetaedu.cisco_passed for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_fondo after insert or update on placetaedu.course_funds for each row execute function placetaedu.on_voucher_progress();

-- Vincular PlacetaID a tiempo reclama los vouchers vigentes.
create function placetaedu.on_voucher_claim() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update placetaedu.postbeca_vouchers set claimed_at = now() where user_id = new.user_id and claimed_at is null and expires_at > now();
  return null;
end $$;
create trigger voucher_reclamo after insert on placetaedu.placetaid_links for each row execute function placetaedu.on_voucher_claim();
-- Un voucher caducado sin reclamar impide asignar esa beca.
create function placetaedu.on_voucher_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = new.enrollment_id and v.claimed_at is null and v.expires_at <= now()) then
    raise exception 'El voucher de esta beca ha caducado' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger voucher_vigente before insert on placetaedu.postbeca_assigned for each row execute function placetaedu.on_voucher_guard();

create function placetaedu.my_vouchers() returns table (curso text, codigo text, caduca timestamptz, estado text)
language sql stable security definer set search_path = '' as $$
  select c.title, v.codigo, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end
    from placetaedu.postbeca_vouchers v join placetaedu.enrollments e on e.id = v.enrollment_id join placetaedu.courses c on c.id = e.course_id
   where v.user_id = placetaedu.uid() order by v.expires_at;
$$;
create function placetaedu.admin_vouchers() returns table (enrollment_id uuid, caduca timestamptz, estado text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select v.enrollment_id, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end from placetaedu.postbeca_vouchers v;
end $$;
revoke all on function placetaedu.voucher_check(uuid), placetaedu.on_voucher_progress(), placetaedu.on_voucher_claim(), placetaedu.on_voucher_guard(), placetaedu.my_vouchers(), placetaedu.admin_vouchers() from public, anon, edu_user;
grant execute on function placetaedu.my_vouchers(), placetaedu.admin_vouchers() to edu_user;
-- Quien ya habia aprobado algo recibe su voucher ahora.
select placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id;

$q0018$;
    raise notice 'Aplicada 0018';
  else raise notice '0018 ya estaba aplicada';
  end if;
end $m0018$;
-- ===== 0019 (autopago al asignar)
do $m0019$ begin
  if to_regclass('placetaedu.postbecas_autopago') is null then
    execute $q0019$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · se asigna solo lo aprobado y, si el fondo paga al asignar, queda anotado como pagado.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0019_autopago_postbeca.down.sql.
create or replace function placetaedu.postbeca_assign(hash text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  select trunc(placetaedu.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2) into n from placetaedu.module_progress(eid) m;
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, a.user_id)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
-- Pendiente de pago manual: lo asignado y no emitido.
create or replace function placetaedu.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select s.confirmado from placetaedu.postbeca_assigned s where s.enrollment_id = eid), 0)
    - coalesce((select x.pagado from placetaedu.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
create index postbecas_autopago on placetaedu.postbeca_assigned (estado);
drop function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text);
create function placetaedu.postbeca_assigned_result(hash text, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record; s placetaedu.postbeca_assigned;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  update placetaedu.postbeca_assigned set estado = nuevo_estado, confirmado = case when nuevo_estado = 'asignada' then importe else confirmado end,
         beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'pendiente' returning * into s;
  if s.enrollment_id is null then raise exception 'Asignacion no encontrada' using errcode = 'P0002'; end if;
  -- Fondo que paga al asignar: lo asignado ya esta cobrado.
  if nuevo_estado = 'asignada' and modo = 'al_asignar' then
    insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, estado, pagado, actor_id) values (eid, s.user_id, s.fondo, s.confirmado, 'emitida', s.confirmado, a.user_id)
    on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'emitida', pagado = excluded.pagado, detalle = null, actor_id = excluded.actor_id, updated_at = now();
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.autopago', 'enrollment', eid::text, jsonb_build_object('total', s.confirmado));
  end if;
end $$;
revoke all on function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text, text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text, text) to edu_server;

revoke execute on function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text, text) from edu_user;
$q0019$;
    raise notice 'Aplicada 0019';
  else raise notice '0019 ya estaba aplicada';
  end if;
end $m0019$;
-- ===== 0020 (liquidacion de los viernes)
do $m0020$ begin
  if to_regclass('placetaedu.postbeca_auto') is null then
    execute $q0020$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · liquidacion de los viernes: se asigna (y el fondo paga) lo aprobado y pendiente, a nombre de quien la activa.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0020_liquidacion_viernes.down.sql.
create table placetaedu.postbeca_auto (
  unica boolean primary key default true check (unica),
  actor_id uuid not null references placetaedu.users (id),
  activada timestamptz not null default now()
);
alter table placetaedu.postbeca_auto enable row level security;
revoke all on placetaedu.postbeca_auto from public, anon, edu_user;

create function placetaedu.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  if quien_dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  select trunc(placetaedu.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2) into n from placetaedu.module_progress(eid) m;
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create function placetaedu.postbeca_result_core(actor uuid, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare s placetaedu.postbeca_assigned; t text; maximo numeric; m record;
begin
  update placetaedu.postbeca_assigned set estado = nuevo_estado, confirmado = case when nuevo_estado = 'asignada' then importe else confirmado end,
         beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'pendiente' returning * into s;
  if s.enrollment_id is null then raise exception 'Asignacion no encontrada' using errcode = 'P0002'; end if;
  -- Fondo que paga al asignar: lo asignado ya esta cobrado.
  if nuevo_estado = 'asignada' and modo = 'al_asignar' then
    insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, estado, pagado, actor_id) values (eid, s.user_id, s.fondo, s.confirmado, 'emitida', s.confirmado, actor)
    on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'emitida', pagado = excluded.pagado, detalle = null, actor_id = excluded.actor_id, updated_at = now();
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (actor, 'postbeca.autopago', 'enrollment', eid::text, jsonb_build_object('total', s.confirmado));
    select c.title, placetaedu.postbeca_total(c.id) into t, maximo from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id where en.id = eid;
    select * into m from placetaedu.module_progress(eid);
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (s.user_id, 'system', 'PostBeca enviada',
      case when m.aprobados = m.total then 'Curso «' || t || '» completado: has recibido el resto. Total ' || s.confirmado || ' de un máximo de ' || maximo || ' Pz.'
      else '«' || t || '»: llevas recibidos ' || s.confirmado || ' Pz de un máximo de ' || maximo || ' Pz. El resto llegará al aprobar lo que falta.' end,
      jsonb_build_object('total', s.confirmado, 'maximo', maximo));
  end if;
end $$;
create or replace function placetaedu.postbeca_assign(hash text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  return query select * from placetaedu.postbeca_assign_core(a.user_id, a.dip, eid);
end $$;
create or replace function placetaedu.postbeca_assigned_result(hash text, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  perform placetaedu.postbeca_result_core(a.user_id, eid, nuevo_estado, nuevo_beneficiario, texto, modo);
end $$;

create function placetaedu.postbeca_auto_set(hash text, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if activo and a.dip is null then raise exception 'Vincula tu PlacetaID antes de activar la liquidacion' using errcode = 'P0001'; end if;
  delete from placetaedu.postbeca_auto where unica;
  if activo then insert into placetaedu.postbeca_auto (actor_id) values (a.user_id); end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, case when activo then 'postbeca.auto_on' else 'postbeca.auto_off' end, 'user', a.user_id::text);
end $$;
create function placetaedu.postbeca_auto_state(hash text) returns table (nombre text, activada timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select p.display_name, x.activada from placetaedu.postbeca_auto x join placetaedu.profiles p on p.id = x.actor_id;
end $$;
-- Quien autorizo, solo si sigue siendo administrador activo con DIP. Uso interno.
create function placetaedu.postbeca_cron_actor() returns table (user_id uuid, dip text)
language sql stable security definer set search_path = '' as $$
  select x.actor_id, l.dip from placetaedu.postbeca_auto x join placetaedu.user_roles r on r.user_id = x.actor_id and r.role = 'admin'
    join placetaedu.profiles p on p.id = x.actor_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = x.actor_id;
$$;
create function placetaedu.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = e.user_id
    join placetaedu.bank_accounts b on b.user_id = e.user_id and b.iban_enc is not null cross join lateral placetaedu.module_progress(e.id) m
    left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip <> a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or trunc(placetaedu.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2) > s.confirmado)
     and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create function placetaedu.postbeca_cron_assign(eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then raise exception 'La liquidacion automatica no esta activada' using errcode = '42501'; end if;
  return query select * from placetaedu.postbeca_assign_core(a.user_id, a.dip, eid);
end $$;
create function placetaedu.postbeca_cron_result(eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then raise exception 'La liquidacion automatica no esta activada' using errcode = '42501'; end if;
  perform placetaedu.postbeca_result_core(a.user_id, eid, nuevo_estado, nuevo_beneficiario, texto, modo);
end $$;
-- Lo que ve cada persona: maximo del curso, recibido y lo que falta.
create function placetaedu.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean)
language sql stable security definer set search_path = '' as $$
  select c.title, placetaedu.postbeca_total(c.id), trunc(placetaedu.postbeca_total(c.id) * m.aprobados / nullif(m.total, 0), 2), coalesce(x.pagado, 0), m.aprobados = m.total
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.postbecas x on x.enrollment_id = e.id
   where e.user_id = placetaedu.uid() and e.status in ('active', 'completed') order by c.title;
$$;
revoke all on function placetaedu.postbeca_assign_core(uuid, text, uuid), placetaedu.postbeca_result_core(uuid, uuid, text, uuid, text, text), placetaedu.postbeca_cron_actor(), placetaedu.postbeca_auto_set(text, boolean), placetaedu.postbeca_auto_state(text), placetaedu.postbeca_cron_list(), placetaedu.postbeca_cron_assign(uuid), placetaedu.postbeca_cron_result(uuid, text, uuid, text, text), placetaedu.my_postbecas() from public, anon, edu_user;
grant execute on function placetaedu.postbeca_auto_set(text, boolean), placetaedu.postbeca_auto_state(text), placetaedu.postbeca_cron_list(), placetaedu.postbeca_cron_assign(uuid), placetaedu.postbeca_cron_result(uuid, text, uuid, text, text) to edu_server;
grant execute on function placetaedu.my_postbecas() to edu_user;

revoke execute on function placetaedu.postbeca_auto_set(text, boolean), placetaedu.postbeca_auto_state(text), placetaedu.postbeca_cron_list(), placetaedu.postbeca_cron_assign(uuid), placetaedu.postbeca_cron_result(uuid, text, uuid, text, text) from edu_user;
$q0020$;
    raise notice 'Aplicada 0020';
  else raise notice '0020 ya estaba aplicada';
  end if;
end $m0020$;
-- ===== 0021 (Cisco incluido en el curso)
do $m0021$ begin
  if to_regclass('placetaedu.course_funds_fondo') is null then
    execute $q0021$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · Cisco nunca va suelto: curso propio hasta 300 Pz; si incluye Cisco, 200 Pz mas (hasta 500 Pz).
-- El importe guardado en el curso pasa a ser siempre el de la parte propia.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0021_cisco_incluido.down.sql.
create index course_funds_fondo on placetaedu.course_funds (fondo);
update placetaedu.course_funds f set importe = 300, updated_at = now() from placetaedu.courses c where c.id = f.course_id and c.modality = 'cisco';
create or replace function placetaedu.module_progress(eid uuid) returns table (aprobados int, total int)
language sql stable security definer set search_path = '' as $$
  with e as (select en.id, en.user_id, c.id as course_id, c.modality, c.passing_grade from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id where en.id = eid),
  partes as (
    select bool_and(p.activity_id is not null and (not a.graded or coalesce(p.score, -1) >= coalesce(a.min_score, e.passing_grade))) as ok
      from e join placetaedu.activities a on a.course_id = e.course_id and a.module_id is not null and (a.required or a.graded)
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
     group by a.module_id
    union all
    select exists (select 1 from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired')
                    and t.review <> 'invalid' and t.score >= coalesce(x.min_score, e.passing_grade))
      from e join placetaedu.exams x on x.course_id = e.course_id
    union all
    select exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id) from e where e.modality = 'cisco')
  select (count(*) filter (where ok))::int, count(*)::int from partes;
$$;
create or replace function placetaedu.postbeca_total(cid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select least(f.importe, 300) + case when c.modality = 'cisco' then 200 else 0 end
    from placetaedu.course_funds f join placetaedu.courses c on c.id = f.course_id where f.course_id = cid;
$$;
-- Ganado: la parte propia (hasta 300 Pz) a partes iguales entre sus modulos y examenes; si incluye Cisco, 200 Pz mas al superarlo.
create function placetaedu.postbeca_earned(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select case when c.modality = 'cisco'
           then coalesce(trunc(least(f.importe, 300) * (m.aprobados - k.ok) / nullif(m.total - 1, 0), 2), 0) + 200 * k.ok
           else trunc(least(f.importe, 300) * m.aprobados / nullif(m.total, 0), 2) end
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    cross join lateral placetaedu.module_progress(e.id) m
    cross join lateral (select count(*)::int as ok from placetaedu.cisco_passed x where x.enrollment_id = e.id) k
   where e.id = eid;
$$;
revoke all on function placetaedu.postbeca_earned(uuid) from public, anon, edu_user;
create or replace function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform placetaedu.require_admin();
  select modality into modo from placetaedu.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
create or replace function placetaedu.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  if quien_dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  n := placetaedu.postbeca_earned(eid);
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create or replace function placetaedu.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = e.user_id
    join placetaedu.bank_accounts b on b.user_id = e.user_id and b.iban_enc is not null cross join lateral placetaedu.module_progress(e.id) m
    left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip <> a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or placetaedu.postbeca_earned(e.id) > s.confirmado)
     and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create or replace function placetaedu.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean)
language sql stable security definer set search_path = '' as $$
  select c.title, placetaedu.postbeca_total(c.id), placetaedu.postbeca_earned(e.id), coalesce(x.pagado, 0), m.aprobados = m.total
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.postbecas x on x.enrollment_id = e.id
   where e.user_id = placetaedu.uid() and e.status in ('active', 'completed') order by c.title;
$$;
drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text, ganado numeric, cisco_ok boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end), placetaedu.postbeca_earned(e.id), exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id)
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;

revoke execute on function placetaedu.postbeca_list(text) from edu_user;
$q0021$;
    raise notice 'Aplicada 0021';
  else raise notice '0021 ya estaba aplicada';
  end if;
end $m0021$;
-- ===== 0022 (responsable unico ante Placeta One)
do $m0022$ begin
  if to_regclass('placetaedu.postbeca_auto_actor') is null then
    execute $q0022$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · ante Placeta One firma siempre el responsable configurado en el servidor (RESPONSABLE_DIP):
-- quien administra ya no necesita vincular su PlacetaID para asignar, pagar o activar la liquidacion.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0022_responsable.down.sql.
create index postbeca_auto_actor on placetaedu.postbeca_auto (actor_id);
create or replace function placetaedu.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  n := placetaedu.postbeca_earned(eid);
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create or replace function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas; f uuid; debe numeric;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select s.fondo into f from placetaedu.postbeca_assigned s where s.enrollment_id = eid and s.confirmado > 0;
    if f is null then raise exception 'Asigna antes la PostBeca' using errcode = 'P0001'; end if;
    debe := placetaedu.postbeca_due(eid);
    if f <> nuevo_fondo then raise exception 'Usa el fondo en el que se asigno' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update placetaedu.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create or replace function placetaedu.postbeca_auto_set(hash text, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  delete from placetaedu.postbeca_auto where unica;
  if activo then insert into placetaedu.postbeca_auto (actor_id) values (a.user_id); end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, case when activo then 'postbeca.auto_on' else 'postbeca.auto_off' end, 'user', a.user_id::text);
end $$;
create or replace function placetaedu.postbeca_cron_actor() returns table (user_id uuid, dip text)
language sql stable security definer set search_path = '' as $$
  select x.actor_id, l.dip from placetaedu.postbeca_auto x join placetaedu.user_roles r on r.user_id = x.actor_id and r.role = 'admin'
    join placetaedu.profiles p on p.id = x.actor_id and p.status = 'active' left join placetaedu.placetaid_links l on l.user_id = x.actor_id;
$$;
create or replace function placetaedu.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = e.user_id
    join placetaedu.bank_accounts b on b.user_id = e.user_id and b.iban_enc is not null cross join lateral placetaedu.module_progress(e.id) m
    left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip is distinct from a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or placetaedu.postbeca_earned(e.id) > s.confirmado)
     and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;

$q0022$;
    raise notice 'Aplicada 0022';
  else raise notice '0022 ya estaba aplicada';
  end if;
end $m0022$;
-- ===== 0023 (pagos automaticos)
do $m0023$ begin
  if to_regclass('placetaedu.postbeca_sync') is null then
    execute $q0023$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · pagos automaticos: al empezar se inscribe con el maximo; lo aprobado se programa para el viernes siguiente;
-- al acabar se paga el resto al momento; matricula cancelada y 60 dias sin actividad: baja en el fondo (no se reclama lo pagado).
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0023_pagos_automaticos.down.sql.
create table placetaedu.postbeca_sync (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  fondo uuid,                                   -- fondo donde esta inscrita (no cambia aunque cambie el del curso)
  estado text not null check (estado in ('ok', 'pendiente', 'rechazada', 'baja')),
  maximo numeric(12,2) not null default 0,
  ganado numeric(12,2) not null default 0,
  pagado numeric(12,2) not null default 0,
  programado numeric(12,2) not null default 0,
  fecha date,
  avisado boolean not null default false,
  detalle text,
  updated_at timestamptz not null default now()
);
alter table placetaedu.postbeca_sync enable row level security;
revoke all on placetaedu.postbeca_sync from public, anon, edu_user;

-- Trabajo pendiente. Solo con los pagos activados; quien los activo no entra.
create function placetaedu.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, b.iban_enc, coalesce(s.fondo, f.fondo), placetaedu.postbeca_total(c.id), coalesce(placetaedu.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from placetaedu.postbeca_cron_actor() a
    cross join placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    join placetaedu.profiles p on p.id = e.user_id join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral placetaedu.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and b.iban_enc is not null
         and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> placetaedu.postbeca_total(c.id)
              or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0) or (s.programado > 0 and s.fecha <= current_date)))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at < now() - interval '60 seconds' or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;
create function placetaedu.postbeca_sync_cron() returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select * from placetaedu.postbeca_work(null, null);
end $$;
create function placetaedu.postbeca_sync_own(hash text) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare quien uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  quien := placetaedu.session_user_id(hash);
  if quien is null then raise exception 'Sin sesion' using errcode = '42501'; end if;
  return query select * from placetaedu.postbeca_work(quien, null);
end $$;
create function placetaedu.postbeca_sync_admin(hash text, eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  if eid is null then raise exception 'Falta la matricula' using errcode = 'P0001'; end if;
  return query select * from placetaedu.postbeca_work(null, eid);
end $$;
-- Anota lo que ha dicho el banco. Los valores nulos conservan lo anterior.
create function placetaedu.postbeca_sync_result(eid uuid, nuevo_estado text, nuevo_fondo uuid, nuevo_maximo numeric, nuevo_ganado numeric, nuevo_pagado numeric, nuevo_programado numeric, nueva_fecha date, acabado boolean, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare antes placetaedu.postbeca_sync; s placetaedu.postbeca_sync; quien uuid; t text;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into antes from placetaedu.postbeca_sync where enrollment_id = eid for update;
  insert into placetaedu.postbeca_sync as x (enrollment_id, fondo, estado, maximo, ganado, pagado, programado, fecha, detalle)
  values (eid, nuevo_fondo, nuevo_estado, nuevo_maximo, nuevo_ganado, coalesce(nuevo_pagado, 0), coalesce(nuevo_programado, 0), nueva_fecha, left(texto, 300))
  on conflict (enrollment_id) do update set fondo = coalesce(excluded.fondo, x.fondo), estado = excluded.estado, maximo = excluded.maximo, ganado = excluded.ganado,
    pagado = coalesce(nuevo_pagado, x.pagado), programado = coalesce(nuevo_programado, x.programado),
    fecha = case when nuevo_programado is null then x.fecha else nueva_fecha end, detalle = excluded.detalle, updated_at = now()
  returning * into s;
  select e.user_id, c.title into quien, t from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id where e.id = eid;
  if nuevo_estado = 'ok' and acabado and s.pagado >= s.ganado and s.ganado > 0 and not s.avisado then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca enviada',
      'Curso «' || t || '» completado: has recibido ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.', jsonb_build_object('total', s.pagado, 'maximo', s.maximo));
    update placetaedu.postbeca_sync set avisado = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and s.programado > coalesce(antes.programado, 0) then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca preparada',
      '«' || t || '»: ' || s.programado || ' Pz preparados para el ' || to_char(s.fecha, 'DD/MM/YYYY') || '. Máximo del curso: ' || s.maximo || ' Pz.', jsonb_build_object('programado', s.programado, 'maximo', s.maximo));
  end if;
  if antes.estado is distinct from nuevo_estado or antes.pagado is distinct from s.pagado or antes.programado is distinct from s.programado then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (null, 'postbeca.sync_' || nuevo_estado, 'enrollment', eid::text,
      jsonb_build_object('pagado', s.pagado, 'programado', s.programado));
  end if;
end $$;
create function placetaedu.postbeca_panel(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, aprobados int, modulos int, maximo numeric, ganado numeric, pagado numeric, programado numeric, fecha date, estado text, detalle text, cisco boolean, cisco_ok boolean, cancelada boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), m.aprobados, m.total, placetaedu.postbeca_total(c.id),
      coalesce(placetaedu.postbeca_earned(e.id), 0), coalesce(s.pagado, 0), coalesce(s.programado, 0), s.fecha, s.estado, s.detalle,
      c.modality = 'cisco', exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id), e.status = 'cancelled'
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    left join placetaedu.course_funds f on f.course_id = c.id
   where (e.status in ('active', 'completed') and f.course_id is not null) or s.enrollment_id is not null
   order by (s.estado = 'rechazada') desc nulls last, p.display_name limit 500;
end $$;
drop function placetaedu.my_postbecas();
create function placetaedu.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean, preparado numeric, fecha date)
language sql stable security definer set search_path = '' as $$
  select c.title, placetaedu.postbeca_total(c.id), placetaedu.postbeca_earned(e.id), coalesce(s.pagado, x.pagado, 0), m.total > 0 and m.aprobados = m.total, coalesce(s.programado, 0), s.fecha
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
   where e.user_id = placetaedu.uid() and e.status in ('active', 'completed') order by c.title;
$$;
revoke all on function placetaedu.my_postbecas() from public, anon, edu_user;
grant execute on function placetaedu.my_postbecas() to edu_user;
create or replace function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform placetaedu.require_admin();
  select modality into modo from placetaedu.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.course_funds o where o.fondo = nuevo_fondo and o.course_id <> cid) then
    raise exception 'Ese fondo ya es de otro curso: cada curso necesita el suyo' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
revoke all on function placetaedu.postbeca_work(uuid, uuid), placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) to edu_server;

revoke execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) from edu_user;
$q0023$;
    raise notice 'Aplicada 0023';
  else raise notice '0023 ya estaba aplicada';
  end if;
end $m0023$;
-- ===== 0024 (avisos por correo)
do $m0024$ begin
  if to_regclass('placetaedu.email_outbox_avisos') is null then
    execute $q0024$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · cada aviso del campus se envia tambien por correo, y cada persona puede quitar avisos de su historial.
-- Cambia permisos: concede borrar SOLO los avisos propios. ESTADO: propuesta, pendiente de aprobacion humana.
-- Reversion: 0024_avisos_correo.down.sql.
alter table placetaedu.email_outbox drop constraint email_outbox_template_check;
alter table placetaedu.email_outbox add constraint email_outbox_template_check check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo', 'aviso'));
create index email_outbox_avisos on placetaedu.email_outbox (user_id) where template = 'aviso';

-- El alta Cisco confirmada ya tiene su propio correo. Los avisos anteriores a esta actualizacion no se envian.
create function placetaedu.on_notification() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind::text <> 'cisco_enrolled' then
    perform placetaedu.queue_email(new.user_id, 'aviso', 2::smallint, jsonb_build_object('titulo', new.title, 'texto', new.body), 'aviso:' || new.id);
  end if;
  return new;
end $$;
revoke all on function placetaedu.on_notification() from public, anon, edu_user;
create trigger notification_email after insert on placetaedu.notifications for each row execute function placetaedu.on_notification();

grant delete on placetaedu.notifications to edu_user;
create policy notifications_delete_own on placetaedu.notifications for delete to edu_user using (user_id = placetaedu.uid());

$q0024$;
    raise notice 'Aplicada 0024';
  else raise notice '0024 ya estaba aplicada';
  end if;
end $m0024$;
-- ===== 0025 (correos y boletin)
do $m0025$ begin
  if to_regclass('placetaedu.email_outbox_boletin') is null then
    execute $q0025$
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
$q0025$;
    raise notice 'Aplicada 0025';
  else raise notice '0025 ya estaba aplicada';
  end if;
end $m0025$;
-- ===== 0026 (cuenta Joven para la PostBeca)
do $m0026$ begin
  if to_regclass('placetaedu.bank_accounts_joven') is null then
    execute $q0026$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · PostBeca de Placeta Joven siempre a la cuenta Joven: fuera de ella ese dinero no se puede usar alli.
-- Los demas cursos con fondo tambien dan PostBeca y se cobran en la cuenta general elegida.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0026_cuenta_joven.down.sql.
alter table placetaedu.bank_accounts add column iban_joven_enc text check (char_length(iban_joven_enc) <= 400),
  add column joven_mask text check (char_length(joven_mask) <= 20),
  add column selector_joven boolean not null default false;
create index bank_accounts_joven on placetaedu.bank_accounts (user_id) where iban_joven_enc is not null;

-- La cuenta donde se cobra una matricula. Nunca hay alternativa para Placeta Joven.
create function placetaedu.postbeca_iban(eid uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case when c.audience = 'placeta_joven' then b.iban_joven_enc else b.iban_enc end
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.bank_accounts b on b.user_id = e.user_id
   where e.id = eid;
$$;

create or replace function placetaedu.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  select en.id, en.user_id, en.course_id, l.dip, placetaedu.postbeca_iban(eid) as iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and placetaedu.postbeca_iban(eid) is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  n := placetaedu.postbeca_earned(eid);
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create or replace function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas; f uuid; debe numeric;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  select en.id, en.user_id, en.course_id, l.dip, placetaedu.postbeca_iban(eid) as iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and placetaedu.postbeca_iban(eid) is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select s.fondo into f from placetaedu.postbeca_assigned s where s.enrollment_id = eid and s.confirmado > 0;
    if f is null then raise exception 'Asigna antes la PostBeca' using errcode = 'P0001'; end if;
    debe := placetaedu.postbeca_due(eid);
    if f <> nuevo_fondo then raise exception 'Usa el fondo en el que se asigno' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update placetaedu.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create or replace function placetaedu.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from placetaedu.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = e.user_id
    join placetaedu.bank_accounts b on b.user_id = e.user_id and placetaedu.postbeca_iban(e.id) is not null cross join lateral placetaedu.module_progress(e.id) m
    left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip is distinct from a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or placetaedu.postbeca_earned(e.id) > s.confirmado)
     and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create or replace function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text, ganado numeric, cisco_ok boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and placetaedu.postbeca_iban(e.id) is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end), placetaedu.postbeca_earned(e.id), exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id)
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
create or replace function placetaedu.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, placetaedu.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), placetaedu.postbeca_total(c.id), coalesce(placetaedu.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from placetaedu.postbeca_cron_actor() a
    cross join placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    join placetaedu.profiles p on p.id = e.user_id join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral placetaedu.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and placetaedu.postbeca_iban(e.id) is not null
         and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> placetaedu.postbeca_total(c.id)
              or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0) or (s.programado > 0 and s.fecha <= current_date)))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at < now() - interval '60 seconds' or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;
create or replace function placetaedu.postbeca_panel(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, aprobados int, modulos int, maximo numeric, ganado numeric, pagado numeric, programado numeric, fecha date, estado text, detalle text, cisco boolean, cisco_ok boolean, cancelada boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and placetaedu.postbeca_iban(e.id) is not null), m.aprobados, m.total, placetaedu.postbeca_total(c.id),
      coalesce(placetaedu.postbeca_earned(e.id), 0), coalesce(s.pagado, 0), coalesce(s.programado, 0), s.fecha, s.estado, s.detalle,
      c.modality = 'cisco', exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id), e.status = 'cancelled'
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    left join placetaedu.course_funds f on f.course_id = c.id
   where (e.status in ('active', 'completed') and f.course_id is not null) or s.enrollment_id is not null
   order by (s.estado = 'rechazada') desc nulls last, p.display_name limit 500;
end $$;

drop function placetaedu.auth_selector_set(text, text);
create function placetaedu.auth_selector_set(hash text, solicitud text, joven boolean default false) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select user_id into uid from placetaedu.placetaid_links where user_id = placetaedu.session_user_id(hash);
  if uid is null then return false; end if;
  insert into placetaedu.bank_accounts (user_id, selector_id, selector_joven) values (uid, solicitud, coalesce(joven, false))
  on conflict (user_id) do update set selector_id = excluded.selector_id, selector_joven = excluded.selector_joven;
  return true;
end $$;
-- El tipo lo dice Placeta One. Una cuenta Joven queda como cuenta Joven; si se pidio solo esa, la general no cambia.
drop function placetaedu.auth_account_save(text, text, text, text);
create function placetaedu.auth_account_save(hash text, solicitud text, iban text, mascara text, tipo text default null) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid := placetaedu.session_user_id(hash);
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.bank_accounts b set
    iban_enc = case when b.selector_joven then b.iban_enc else iban end,
    iban_mask = case when b.selector_joven then b.iban_mask else mascara end,
    iban_joven_enc = case when tipo = 'joven' then iban else b.iban_joven_enc end,
    joven_mask = case when tipo = 'joven' then mascara else b.joven_mask end,
    chosen_at = now(), selector_id = null, selector_joven = false
   where b.user_id = uid and b.selector_id = solicitud and (not b.selector_joven or coalesce(tipo, '') = 'joven');
  if not found then return false; end if;
  -- Se revisan sus matriculas para cobrar en la cuenta que corresponde.
  update placetaedu.postbeca_sync s set estado = 'pendiente', updated_at = now() - interval '1 hour'
    from placetaedu.enrollments e where e.id = s.enrollment_id and e.user_id = uid and s.estado <> 'baja';
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (uid, 'account.choose', 'user', uid::text, jsonb_build_object('joven', coalesce(tipo, '') = 'joven'));
  return true;
end $$;
create function placetaedu.my_cuenta_joven() returns text
language sql stable security definer set search_path = '' as $$
  select b.joven_mask from placetaedu.bank_accounts b where b.user_id = placetaedu.uid();
$$;
-- Que cursos publicados dan PostBeca (los que tienen fondo) y hasta cuanto. No muestra el fondo.
create function placetaedu.postbeca_courses() returns table (course_id uuid, slug text, maximo numeric)
language sql stable security definer set search_path = '' as $$
  select c.id, c.slug, placetaedu.postbeca_total(c.id) from placetaedu.courses c join placetaedu.course_funds f on f.course_id = c.id where c.status = 'published';
$$;
revoke all on function placetaedu.postbeca_iban(uuid), placetaedu.auth_selector_set(text, text, boolean), placetaedu.auth_account_save(text, text, text, text, text),
  placetaedu.my_cuenta_joven(), placetaedu.postbeca_courses() from public, anon, edu_user;
grant execute on function placetaedu.auth_selector_set(text, text, boolean), placetaedu.auth_account_save(text, text, text, text, text) to edu_server;
grant execute on function placetaedu.my_cuenta_joven() to edu_user;
grant execute on function placetaedu.postbeca_courses() to anon, edu_user;

revoke execute on function placetaedu.auth_selector_set(text, text, boolean), placetaedu.auth_account_save(text, text, text, text, text) from edu_user;
$q0026$;
    raise notice 'Aplicada 0026';
  else raise notice '0026 ya estaba aplicada';
  end if;
end $m0026$;
-- ===== 0027 (cursos con IA)
do $m0027$ begin
  if to_regclass('placetaedu.curso_ia_usos') is null then
    execute $q0027$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · cursos nuevos con IA: la API valida el curso y esta funcion lo crea como BORRADOR de forma atomica.
-- ESTADO: pendiente de aprobacion (docs/decisions/0006), sin aplicar en Supabase; revisar y probar en PostgreSQL desechable.
-- Reversion: 0027_cursos_ia.down.sql. Solo la usa el servidor (edu_server); quien llama se identifica con el hash de su sesion.

create table placetaedu.curso_ia_usos (
  id bigint generated always as identity primary key,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  at timestamptz not null default now()
);
create index on placetaedu.curso_ia_usos (user_id, at);
alter table placetaedu.curso_ia_usos enable row level security;   -- sin politicas: solo edu_server

-- Quien puede crear cursos: administracion con segundo factor, o instructores. Devuelve su id o nulo.
create function placetaedu.curso_ia_actor(hash text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select s.user_id into uid from placetaedu.sessions s join placetaedu.profiles p on p.id = s.user_id and p.status = 'active'
   where s.token_hash = hash and s.expires_at > now();
  if uid is null then return null; end if;
  if exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'admin') then
    return case when placetaedu.auth_session_aal(hash) then uid end;
  end if;
  if exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'instructor') then return uid; end if;
  return null;
end $$;

-- Limite diario: 40 generaciones administracion, 10 instructores.
create function placetaedu.curso_ia_cuota(hash text) returns int
language plpgsql security definer set search_path = '' as $$
declare uid uuid; limite int; usados int;
begin
  uid := placetaedu.curso_ia_actor(hash);
  if uid is null then raise exception 'No autorizado' using errcode = '42501'; end if;
  limite := case when exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'admin') then 40 else 10 end;
  perform pg_advisory_xact_lock(hashtextextended('curso_ia:' || uid::text, 0));
  select count(*) into usados from placetaedu.curso_ia_usos where user_id = uid and at > now() - interval '24 hours';
  if usados >= limite then raise exception 'Has llegado al limite diario de cursos con IA (%)', limite using errcode = 'P0001'; end if;
  insert into placetaedu.curso_ia_usos (user_id) values (uid);
  return limite - usados - 1;
end $$;

-- spec: curso validado por la API (api/_lib/cursos/esquema.mjs, funcion aGuardar). Crea curso, modulos, unidades,
-- cuestionarios con clave, examen y registro de auditoria, todo en BORRADOR y a nombre de quien lo crea.
create function placetaedu.curso_ia_guarda(hash text, spec jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare uid uuid; cid uuid; mid uuid; aid uuid; qid uuid; eid uuid; m jsonb; u jsonb; q jsonb; pos int := 0; mi int := 0; qi int;
        ids text[] := array['a','b','c','d','e','f']; total numeric := 0; graded boolean;
begin
  uid := placetaedu.curso_ia_actor(hash);
  if uid is null then raise exception 'No autorizado' using errcode = '42501'; end if;
  if jsonb_typeof(spec -> 'modulos') is distinct from 'array' or jsonb_array_length(spec -> 'modulos') not between 1 and 12 then
    raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  insert into placetaedu.courses (slug, title, summary, modality, status, hours, owner_id, description, objectives, syllabus, audience)
  values (spec ->> 'slug', spec ->> 'titulo', spec ->> 'resumen', 'open', 'draft', (spec ->> 'horas')::int, uid, coalesce(spec ->> 'descripcion', ''),
          spec -> 'objetivos', spec -> 'temario', 'public') returning id into cid;
  for m in select * from jsonb_array_elements(spec -> 'modulos') loop
    insert into placetaedu.modules (course_id, position, title) values (cid, mi, m ->> 'titulo') returning id into mid;
    mi := mi + 1;
    for u in select * from jsonb_array_elements(m -> 'unidades') loop
      graded := (u ->> 'kind') in ('quiz', 'lab');
      insert into placetaedu.activities (course_id, module_id, position, kind, title, content, required, graded, weight, min_score)
      values (cid, mid, pos, (u ->> 'kind')::placetaedu.activity_kind, u ->> 'titulo',
              case when u ->> 'kind' = 'quiz' then '{}'::jsonb else jsonb_build_object('bloques', u -> 'bloques') end,
              true, graded, (u ->> 'peso')::numeric, case when graded then 60 end) returning id into aid;
      total := total + (u ->> 'peso')::numeric;
      pos := pos + 1;
      if u ->> 'kind' = 'quiz' then
        qi := 0;
        for q in select * from jsonb_array_elements(u -> 'preguntas') loop
          insert into placetaedu.quiz_questions (activity_id, position, prompt, options)
          values (aid, qi, q ->> 'p', (select jsonb_agg(jsonb_build_object('id', ids[o.i::int], 'text', o.t) order by o.i) from jsonb_array_elements_text(q -> 'o') with ordinality as o(t, i)))
          returning id into qid;
          insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values (qid, ids[(q ->> 'ok')::int + 1], coalesce(q ->> 'e', ''));
          qi := qi + 1;
        end loop;
      end if;
    end loop;
  end loop;
  if spec ? 'examen' then
    total := total + (spec -> 'examen' ->> 'peso')::numeric;
    insert into placetaedu.exams (course_id, duration_minutes, question_count, max_attempts, weight, min_score)
    values (cid, (spec -> 'examen' ->> 'minutos')::int, (spec -> 'examen' ->> 'por_intento')::int, (spec -> 'examen' ->> 'intentos')::int, (spec -> 'examen' ->> 'peso')::numeric, 60)
    returning id into eid;
    for q in select * from jsonb_array_elements(spec -> 'examen' -> 'preguntas') loop
      insert into placetaedu.exam_questions (exam_id, prompt, options)
      values (eid, q ->> 'p', (select jsonb_agg(jsonb_build_object('id', ids[o.i::int], 'text', o.t) order by o.i) from jsonb_array_elements_text(q -> 'o') with ordinality as o(t, i)))
      returning id into qid;
      insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values (qid, ids[(q ->> 'ok')::int + 1]);
    end loop;
  end if;
  if total > 100.01 then raise exception 'Los pesos suman mas de 100' using errcode = 'P0001'; end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail)
  values (uid, 'course.ai_draft', 'course', cid::text, jsonb_build_object('unidades', pos, 'origen', coalesce(spec -> 'origen', '{}'::jsonb)));
  return cid;
end $$;

revoke all on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) from public, anon, edu_user;
grant execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) to edu_server;

revoke execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) from edu_user;
$q0027$;
    raise notice 'Aplicada 0027';
  else raise notice '0027 ya estaba aplicada';
  end if;
end $m0027$;
-- ===== 0028 (convocatorias, plazas y laboratorios)
do $m0028$ begin
  if to_regclass('placetaedu.lab_attempts') is null then
    execute $q0028$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · convocatorias (plazas, plazo y PostBeca por edicion), laboratorio corregido
-- automaticamente (LAB-EXC-01) y retirada de los cursos anteriores (se ARCHIVAN, no se borran: matriculas,
-- notas y certificados se conservan).
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI). Sin aplicar ni probar en Supabase.
-- Reversion: 0028_curso_excel.down.sql. El curso base, sus contenidos y la primera convocatoria llegan con las semillas.

-- 1. Convocatorias. Un curso base (en borrador, con el contenido) se publica por convocatorias: cada una es una copia
-- del curso con su codigo, sus plazas, su fecha limite de inscripcion y su propio fondo de PostBeca (course_funds).
-- Asi cada edicion tiene matriculas, notas, pagos y certificados separados: el certificado lleva la convocatoria en el titulo.
alter table placetaedu.courses add column max_seats int check (max_seats > 0),
  add column convocatoria_de uuid references placetaedu.courses (id) on delete restrict,
  add column convocatoria text check (convocatoria ~ '^[0-9A-Za-z-]{1,20}$'),
  add column inscripcion_hasta timestamptz,
  add column postbeca_prevista numeric(12,2) check (postbeca_prevista > 0 and postbeca_prevista <= 300),
  add constraint courses_convocatoria check ((convocatoria_de is null) = (convocatoria is null));
create unique index courses_convocatoria_unica on placetaedu.courses (convocatoria_de, lower(convocatoria)) where convocatoria_de is not null;

create or replace function placetaedu.enroll_open_course(cid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid; c placetaedu.courses; ocupadas int;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into c from placetaedu.courses where id = cid for update;   -- serializa las altas del mismo curso
  if not found then return null; end if;
  if not exists (select 1 from placetaedu.enrollments where course_id = cid and user_id = placetaedu.uid()) then
    if c.inscripcion_hasta is not null and c.inscripcion_hasta < now() then raise exception 'La inscripcion de esta convocatoria esta cerrada' using errcode = 'P0001'; end if;
    if c.max_seats is not null then
      select count(*) into ocupadas from placetaedu.enrollments where course_id = cid and status in ('pending_payment', 'active', 'completed');
      if ocupadas >= c.max_seats then raise exception 'Convocatoria completa: no quedan plazas' using errcode = 'P0001'; end if;
    end if;
  end if;
  insert into placetaedu.enrollments (course_id, user_id, status)
  select c.id, placetaedu.uid(), 'active'
   where (c.modality = 'open' or (c.modality = 'cisco' and c.convocatoria_de is not null))   -- las convocatorias con Cisco incluido tambien admiten alta directa
     and c.status = 'published'
     and (c.audience = 'public' or c.audience::text = any ((select p.programs from placetaedu.profiles p where p.id = placetaedu.uid())::text[]))
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

-- Plazas libres de un curso publicado (para el catalogo). Nulo si no tiene limite.
create function placetaedu.course_seats(cid uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when c.max_seats is null then null else jsonb_build_object('max', c.max_seats,
    'libres', greatest(c.max_seats - (select count(*) from placetaedu.enrollments e where e.course_id = c.id and e.status in ('pending_payment', 'active', 'completed')), 0)) end
  from placetaedu.courses c where c.id = cid and c.status = 'published';
$$;
revoke all on function placetaedu.course_seats(uuid) from public;
grant execute on function placetaedu.course_seats(uuid) to edu_user;

-- Copia el curso base con modulos, unidades, cuestionarios (con su clave) y examen. Uso interno (semilla y administracion).
create function placetaedu.convocatoria_crea(base uuid, codigo text, plazas int, hasta timestamptz, postbeca numeric) returns uuid
language plpgsql security definer set search_path = '' as $$
declare b placetaedu.courses; nid uuid := gen_random_uuid(); x record; y record; nuevo uuid; mapa jsonb := '{}'::jsonb; ex uuid;
begin
  select * into b from placetaedu.courses where id = base;
  if not found or b.convocatoria_de is not null then raise exception 'Curso base no valido' using errcode = 'P0001'; end if;
  if codigo is null or codigo !~ '^[0-9A-Za-z-]{1,20}$' then raise exception 'Codigo de convocatoria no valido' using errcode = 'P0001'; end if;
  if plazas is null or plazas not between 1 and 1000 then raise exception 'Numero de plazas no valido' using errcode = 'P0001'; end if;
  insert into placetaedu.courses select (jsonb_populate_record(null::placetaedu.courses, to_jsonb(b) || jsonb_build_object(
    'id', nid, 'slug', left(b.slug, 70) || '-' || lower(codigo), 'title', left(b.title, 130) || ' · Convocatoria ' || codigo, 'status', 'published',
    'convocatoria_de', b.id, 'convocatoria', codigo, 'max_seats', plazas, 'inscripcion_hasta', hasta, 'postbeca_prevista', coalesce(postbeca, b.postbeca_prevista),
    'created_at', now(), 'announced_at', null))).*;
  for x in select * from placetaedu.modules where course_id = base loop
    nuevo := gen_random_uuid(); mapa := mapa || jsonb_build_object(x.id::text, nuevo);
    insert into placetaedu.modules select (jsonb_populate_record(null::placetaedu.modules, to_jsonb(x) || jsonb_build_object('id', nuevo, 'course_id', nid))).*;
  end loop;
  for x in select * from placetaedu.activities where course_id = base loop
    nuevo := gen_random_uuid();
    insert into placetaedu.activities select (jsonb_populate_record(null::placetaedu.activities, to_jsonb(x) || jsonb_build_object('id', nuevo, 'course_id', nid, 'module_id', mapa ->> (to_jsonb(x) ->> 'module_id')))).*;
    insert into placetaedu.quiz_questions select (jsonb_populate_record(null::placetaedu.quiz_questions, to_jsonb(q) || jsonb_build_object('id', gen_random_uuid(), 'activity_id', nuevo))).*
      from placetaedu.quiz_questions q where q.activity_id = x.id;
  end loop;
  -- claves: se enlazan por posicion dentro de cada actividad copiada
  insert into placetaedu.quiz_answer_keys select (jsonb_populate_record(null::placetaedu.quiz_answer_keys, to_jsonb(k) || jsonb_build_object('question_id', nq.id))).*
    from placetaedu.activities na join placetaedu.activities oa on oa.course_id = base and oa.position = na.position
    join placetaedu.quiz_questions oq on oq.activity_id = oa.id join placetaedu.quiz_answer_keys k on k.question_id = oq.id
    join placetaedu.quiz_questions nq on nq.activity_id = na.id and nq.position = oq.position
   where na.course_id = nid;
  select * into x from placetaedu.exams where course_id = base;   -- como mucho un examen por curso
  if found then
    ex := gen_random_uuid();
    insert into placetaedu.exams select (jsonb_populate_record(null::placetaedu.exams, to_jsonb(x) || jsonb_build_object('id', ex, 'course_id', nid))).*;
    for y in select q.*, k.correct_option_id as clave from placetaedu.exam_questions q left join placetaedu.exam_answer_keys k on k.question_id = q.id where q.exam_id = x.id loop
      nuevo := gen_random_uuid();
      insert into placetaedu.exam_questions select (jsonb_populate_record(null::placetaedu.exam_questions, (to_jsonb(y) - 'clave') || jsonb_build_object('id', nuevo, 'exam_id', ex))).*;
      if y.clave is not null then insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values (nuevo, y.clave); end if;
    end loop;
  end if;
  return nid;
end $$;
revoke all on function placetaedu.convocatoria_crea(uuid, text, int, timestamptz, numeric) from public, anon, edu_user;

create function placetaedu.admin_crea_convocatoria(base uuid, codigo text, plazas int, hasta timestamptz, postbeca numeric) returns uuid
language plpgsql security definer set search_path = '' as $$
declare nid uuid;
begin
  perform placetaedu.require_admin();
  nid := placetaedu.convocatoria_crea(base, codigo, plazas, hasta, postbeca);
  perform placetaedu.write_audit('course.convocatoria', 'course', nid::text, jsonb_build_object('base', base, 'codigo', codigo, 'plazas', plazas, 'hasta', hasta, 'postbeca', postbeca));
  return nid;
end $$;

-- Cambiar plazas (nunca por debajo de las ocupadas) o la fecha limite de inscripcion de una convocatoria.
create function placetaedu.admin_ajusta_convocatoria(cid uuid, plazas int, hasta timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare ocupadas int;
begin
  perform placetaedu.require_admin();
  if not exists (select 1 from placetaedu.courses where id = cid and convocatoria_de is not null) then raise exception 'No es una convocatoria' using errcode = 'P0001'; end if;
  select count(*) into ocupadas from placetaedu.enrollments where course_id = cid and status in ('pending_payment', 'active', 'completed');
  if plazas is null or plazas not between 1 and 1000 or plazas < ocupadas then raise exception 'Plazas no validas: hay % ocupadas', ocupadas using errcode = 'P0001'; end if;
  update placetaedu.courses set max_seats = plazas, inscripcion_hasta = hasta where id = cid;
  perform placetaedu.write_audit('course.convocatoria_ajuste', 'course', cid::text, jsonb_build_object('plazas', plazas, 'hasta', hasta));
end $$;

create function placetaedu.admin_convocatorias() returns table (id uuid, base uuid, curso text, codigo text, estado text, plazas int, ocupadas int, hasta timestamptz,
  postbeca_prevista numeric, fondo uuid, importe numeric, certificados int, creada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select c.id, c.convocatoria_de, b.title, c.convocatoria, c.status::text, c.max_seats,
    (select count(*)::int from placetaedu.enrollments e where e.course_id = c.id and e.status in ('pending_payment', 'active', 'completed')),
    c.inscripcion_hasta, c.postbeca_prevista, f.fondo, f.importe, (select count(*)::int from placetaedu.certificates k where k.course_id = c.id), c.created_at
    from placetaedu.courses c join placetaedu.courses b on b.id = c.convocatoria_de left join placetaedu.course_funds f on f.course_id = c.id
   order by b.title, c.created_at;
end $$;
revoke all on function placetaedu.admin_crea_convocatoria(uuid, text, int, timestamptz, numeric), placetaedu.admin_ajusta_convocatoria(uuid, int, timestamptz), placetaedu.admin_convocatorias() from public, anon;
grant execute on function placetaedu.admin_crea_convocatoria(uuid, text, int, timestamptz, numeric), placetaedu.admin_ajusta_convocatoria(uuid, int, timestamptz), placetaedu.admin_convocatorias() to edu_user;

-- 2. Laboratorios corregidos por el servidor (content.autocorreccion): archivo .xlsx (LAB-EXC-01) o respuestas de un laboratorio interactivo (LAB-CIB-*).
create table placetaedu.lab_attempts (
  id bigint generated always as identity primary key,
  activity_id uuid not null references placetaedu.activities (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  passed boolean not null,
  detail jsonb not null default '[]'::jsonb check (jsonb_typeof(detail) = 'array'),
  file_sha256 text check (file_sha256 is null or file_sha256 ~ '^[0-9a-f]{64}$'),   -- solo entregas de archivo (.xlsx); nulo en laboratorios interactivos
  copia boolean not null default false,   -- el mismo archivo ya lo entrego otra persona: no cuenta y se revisa
  at timestamptz not null default now()
);
create index on placetaedu.lab_attempts (user_id, activity_id, at);
create index on placetaedu.lab_attempts (activity_id, file_sha256);
alter table placetaedu.lab_attempts enable row level security;
revoke all on placetaedu.lab_attempts from anon, edu_user;
grant select on placetaedu.lab_attempts to edu_user;
create policy lab_attempts_select_own on placetaedu.lab_attempts for select to edu_user
  using (user_id = placetaedu.uid() or placetaedu.has_role('admin') or exists (select 1 from placetaedu.activities a where a.id = activity_id and placetaedu.is_course_owner(a.course_id)));

-- Comprueba que quien entrega (por el hash de su sesion) esta matriculado y que la actividad se corrige sola.
-- Devuelve el tipo de correccion (por ejemplo, LAB-EXC-01). Maximo 20 entregas en 24 horas.
create function placetaedu.lab_contexto(hash text, aid uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a placetaedu.activities; usados int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.session_user_id(hash);
  if uid is null then raise exception 'Sin sesion' using errcode = '28000'; end if;
  select * into a from placetaedu.activities where id = aid and kind = 'lab' and graded and content ? 'autocorreccion';
  if not found then raise exception 'Esta actividad no se corrige automaticamente' using errcode = 'P0002'; end if;
  if not exists (select 1 from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id
                  where e.course_id = a.course_id and e.user_id = uid and e.status in ('active', 'completed') and c.status = 'published') then
    raise exception 'No estas matriculado en este curso' using errcode = '42501'; end if;
  select count(*) into usados from placetaedu.lab_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;

-- Guarda la entrega corregida por la API. Se conserva la mejor nota; con la minima, la unidad queda completada.
create function placetaedu.lab_registra(hash text, aid uuid, nota numeric, detalle jsonb, sha text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a placetaedu.activities; minimo numeric; pasa boolean; copia boolean;
begin
  perform placetaedu.lab_contexto(hash, aid);
  uid := placetaedu.session_user_id(hash);
  if nota is null or nota < 0 or nota > 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  select * into a from placetaedu.activities where id = aid;
  select coalesce(a.min_score, c.passing_grade) into minimo from placetaedu.courses c where c.id = a.course_id;
  perform pg_advisory_xact_lock(hashtextextended('lab:' || uid::text || aid::text, 0));
  copia := sha is not null and exists (select 1 from placetaedu.lab_attempts t where t.activity_id = aid and t.file_sha256 = sha and t.user_id <> uid);
  pasa := not copia and nota >= minimo;
  insert into placetaedu.lab_attempts (activity_id, user_id, score, passed, detail, file_sha256, copia) values (aid, uid, round(nota, 2), pasa, coalesce(detalle, '[]'::jsonb), sha, copia);
  if pasa then
    insert into placetaedu.activity_progress (user_id, activity_id, score) values (uid, aid, round(nota, 2))
    on conflict (user_id, activity_id) do update set score = greatest(placetaedu.activity_progress.score, excluded.score);
  end if;
  if copia then perform placetaedu.write_audit('lab.copia', 'activity', aid::text, jsonb_build_object('user', uid, 'sha256', sha)); end if;
  return jsonb_build_object('score', round(nota, 2), 'minimum', minimo, 'passed', pasa, 'copia', copia);
end $$;
revoke all on function placetaedu.lab_contexto(text, uuid), placetaedu.lab_registra(text, uuid, numeric, jsonb, text) from public, anon, edu_user;
grant execute on function placetaedu.lab_contexto(text, uuid), placetaedu.lab_registra(text, uuid, numeric, jsonb, text) to edu_server;

-- 3. Retirada de los cursos anteriores del catalogo (archivados: siguen sus matriculas, notas y certificados).
update placetaedu.courses set status = 'archived'
 where owner_id is null and slug in ('fundamentos-de-redes', 'ciberseguridad-esencial', 'python-esencial', 'primeros-pasos-con-ia', 'ofimatica-para-el-dia-a-dia',
   'seguridad-digital-basica', 'introduccion-a-la-programacion', 'competencia-digital-para-el-empleo', 'primer-empleo-digital', 'marca-personal-online', 'emprendimiento-digital');

revoke execute on function placetaedu.lab_contexto(text, uuid), placetaedu.lab_registra(text, uuid, numeric, jsonb, text) from edu_user;
$q0028$;
    raise notice 'Aplicada 0028';
  else raise notice '0028 ya estaba aplicada';
  end if;
end $m0028$;
-- ===== 0029 (soporte y Cisco a peticion)
do $m0029$ begin
  if to_regclass('placetaedu.support_threads') is null then
    execute $q0029$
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
$q0029$;
    raise notice 'Aplicada 0029';
  else raise notice '0029 ya estaba aplicada';
  end if;
end $m0029$;
-- ===== 0030 (certificado automatico, solo lectura y PostBeca al momento)
do $m0030$ begin
  if to_regclass('placetaedu.postbeca_sync_reservada') is null then
    execute $q0030$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · certificado automatico, curso en solo lectura tras certificar y PostBeca al momento.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Sin aplicar en Supabase.
-- Reversion: 0030_certificado_y_pagos.down.sql.

-- 1. Certificado automatico. El nucleo es el de issue_certificate (0006) sin la comprobacion de rol:
--    lo llaman administracion (issue_certificate) y los disparadores de nota (certificate_auto).
create function placetaedu.certificate_core(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; g record; c placetaedu.courses; pr placetaedu.profiles; grp placetaedu.groups; cid uuid; intento int := 0;
begin
  select * into e from placetaedu.enrollments where id = eid and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select id into cid from placetaedu.certificates where enrollment_id = eid; if found then return cid; end if;
  select * into g from placetaedu.grade_of(eid);
  if g.passed is not true then raise exception 'La persona no ha superado el curso' using errcode = 'P0001'; end if;
  select * into c from placetaedu.courses where id = e.course_id;
  select * into pr from placetaedu.profiles where id = e.user_id;
  select * into grp from placetaedu.groups where id = e.group_id;
  loop
    begin
      insert into placetaedu.certificates (enrollment_id, user_id, course_id, holder_name, verification_code, final_score, min_score, modality, center_name, center_logo_path)
      values (eid, e.user_id, e.course_id, pr.display_name, 'PEDU-' || to_char(now(), 'YYYY') || '-' || upper(encode(extensions.gen_random_bytes(3), 'hex')),
              g.average, g.passing_grade, c.modality::text, grp.center_name, grp.center_logo_path) returning id into cid;
      exit;
    exception when unique_violation then intento := intento + 1; if intento > 3 then raise; end if;
    end;
  end loop;
  update placetaedu.enrollments set status = 'completed' where id = eid;
  return cid;
end $$;

create or replace function placetaedu.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then perform placetaedu.require_admin(); end if;
  return placetaedu.certificate_core(eid);
end $$;

-- Emite si la matricula ya esta superada. Nunca hace fallar la entrega que lo dispara: si algo va mal, lo recoge el barrido.
create function placetaedu.certificate_auto(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare cid uuid;
begin
  if eid is null then return null; end if;
  select id into cid from placetaedu.certificates where enrollment_id = eid; if found then return cid; end if;
  if not exists (select 1 from placetaedu.enrollments where id = eid and status in ('active', 'completed')) then return null; end if;
  if (select g.passed from placetaedu.grade_of(eid) g) is not true then return null; end if;
  begin
    return placetaedu.certificate_core(eid);
  exception when others then
    raise warning 'certificado automatico de %: %', eid, sqlerrm;
    return null;
  end;
end $$;

create function placetaedu.certificate_from_progress() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.certificate_auto(e.id)
     from placetaedu.activities a join placetaedu.enrollments e on e.course_id = a.course_id and e.user_id = new.user_id
    where a.id = new.activity_id;
  return null;
end $$;
create trigger progress_certificado after insert or update of score on placetaedu.activity_progress
  for each row execute function placetaedu.certificate_from_progress();

create function placetaedu.certificate_from_exam() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('submitted', 'expired') then
    perform placetaedu.certificate_auto(e.id)
       from placetaedu.exams x join placetaedu.enrollments e on e.course_id = x.course_id and e.user_id = new.user_id
      where x.id = new.exam_id;
  end if;
  return null;
end $$;
create trigger exam_certificado after update of status, score, review on placetaedu.exam_attempts
  for each row execute function placetaedu.certificate_from_exam();

-- Barrido del servidor (cron de correos): matriculas superadas sin certificado, tambien las de antes de esta migracion.
create function placetaedu.certificate_sweep() returns int
language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  for r in select e.id from placetaedu.enrollments e
            where e.status in ('active', 'completed') and not exists (select 1 from placetaedu.certificates c where c.enrollment_id = e.id)
            order by e.last_activity_at desc nulls last limit 500 loop
    if placetaedu.certificate_auto(r.id) is not null then n := n + 1; end if;
    exit when n >= 50;
  end loop;
  return n;
end $$;

-- 2. Curso en solo lectura con el certificado vigente: se puede repasar, pero no entregar.
--    Lo emitido en la misma transaccion (issued_at = now()) no cierra la entrega que lo ha provocado.
--    Instructores y administracion (otra persona) pueden seguir corrigiendo; un certificado revocado reabre el curso.
create function placetaedu.course_closed(uid uuid, cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.certificates c join placetaedu.enrollments e on e.id = c.enrollment_id
                  where c.user_id = uid and e.course_id = cid and c.revoked_at is null and c.issued_at < now());
$$;
create function placetaedu.course_closed_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare cid uuid;
begin
  if placetaedu.uid() is not null and placetaedu.uid() <> new.user_id then return new; end if;
  if tg_table_name = 'exam_attempts' then select course_id into cid from placetaedu.exams where id = new.exam_id;
  else select course_id into cid from placetaedu.activities where id = new.activity_id; end if;
  if placetaedu.course_closed(new.user_id, cid) then
    raise exception 'Ya tienes el certificado de este curso: queda en solo lectura' using errcode = 'P0003';
  end if;
  return new;
end $$;
create trigger progress_cerrado before insert or update on placetaedu.activity_progress for each row execute function placetaedu.course_closed_guard();
create trigger quiz_cerrado before insert on placetaedu.quiz_attempts for each row execute function placetaedu.course_closed_guard();
create trigger exam_cerrado before insert on placetaedu.exam_attempts for each row execute function placetaedu.course_closed_guard();
create trigger lab_cerrado before insert on placetaedu.lab_attempts for each row execute function placetaedu.course_closed_guard();

-- El laboratorio lo avisa antes de corregir (sin gastar entregas).
create or replace function placetaedu.lab_contexto(hash text, aid uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a placetaedu.activities; usados int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.session_user_id(hash);
  if uid is null then raise exception 'Sin sesion' using errcode = '28000'; end if;
  select * into a from placetaedu.activities where id = aid and kind = 'lab' and graded and content ? 'autocorreccion';
  if not found then raise exception 'Esta actividad no se corrige automaticamente' using errcode = 'P0002'; end if;
  if not exists (select 1 from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id
                  where e.course_id = a.course_id and e.user_id = uid and e.status in ('active', 'completed') and c.status = 'published') then
    raise exception 'No estas matriculado en este curso' using errcode = '42501'; end if;
  if placetaedu.course_closed(uid, a.course_id) then
    raise exception 'Ya tienes el certificado de este curso: queda en solo lectura' using errcode = 'P0003'; end if;
  select count(*) into usados from placetaedu.lab_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;

-- 3. PostBeca. La plaza se apunta al matricularse (con el fondo y el maximo de ese momento) y se confirma
--    en Placeta One en la primera sincronizacion; cada modulo aprobado se paga al momento (api/postbecas.mjs).
alter table placetaedu.postbeca_sync add column reservada_at timestamptz, add column reserva_avisada boolean not null default false;
create index postbeca_sync_reservada on placetaedu.postbeca_sync (reservada_at) where reservada_at is not null;   -- tambien marca de la version (base compartida)

create function placetaedu.postbeca_reserva() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'active' then
    insert into placetaedu.postbeca_sync (enrollment_id, fondo, estado, maximo, detalle, reservada_at)
    select new.id, f.fondo, 'pendiente', coalesce(placetaedu.postbeca_total(f.course_id), 0),
           'Plaza apuntada al matricularse: se confirma en Placeta One al sincronizar.', now()
      from placetaedu.course_funds f where f.course_id = new.course_id
    on conflict (enrollment_id) do nothing;
  end if;
  return null;
end $$;
create trigger enrollment_reserva after insert on placetaedu.enrollments for each row execute function placetaedu.postbeca_reserva();

-- Igual que 0026, pero una plaza recien apuntada (sin intentos todavia) se confirma enseguida desde el navegador.
create or replace function placetaedu.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, placetaedu.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), placetaedu.postbeca_total(c.id), coalesce(placetaedu.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from placetaedu.postbeca_cron_actor() a
    cross join placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    join placetaedu.profiles p on p.id = e.user_id join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral placetaedu.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and placetaedu.postbeca_iban(e.id) is not null
         and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> placetaedu.postbeca_total(c.id)
              or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0) or s.programado > 0))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at = s.reservada_at or s.updated_at < now() - interval '60 seconds'
          or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;

-- Anota lo que ha dicho el banco y avisa: plaza confirmada, cada pago parcial y el pago final.
create or replace function placetaedu.postbeca_sync_result(eid uuid, nuevo_estado text, nuevo_fondo uuid, nuevo_maximo numeric, nuevo_ganado numeric, nuevo_pagado numeric, nuevo_programado numeric, nueva_fecha date, acabado boolean, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare antes placetaedu.postbeca_sync; s placetaedu.postbeca_sync; quien uuid; t text;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into antes from placetaedu.postbeca_sync where enrollment_id = eid for update;
  insert into placetaedu.postbeca_sync as x (enrollment_id, fondo, estado, maximo, ganado, pagado, programado, fecha, detalle)
  values (eid, nuevo_fondo, nuevo_estado, nuevo_maximo, nuevo_ganado, coalesce(nuevo_pagado, 0), coalesce(nuevo_programado, 0), nueva_fecha, left(texto, 300))
  on conflict (enrollment_id) do update set fondo = coalesce(excluded.fondo, x.fondo), estado = excluded.estado, maximo = excluded.maximo, ganado = excluded.ganado,
    pagado = coalesce(nuevo_pagado, x.pagado), programado = coalesce(nuevo_programado, x.programado),
    fecha = case when nuevo_programado is null then x.fecha else nueva_fecha end, detalle = excluded.detalle, updated_at = now()
  returning * into s;
  select e.user_id, c.title into quien, t from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id where e.id = eid;
  if nuevo_estado = 'ok' and acabado and s.pagado >= s.ganado and s.ganado > 0 and not s.avisado then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca enviada',
      'Curso «' || t || '» completado: has recibido ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.', jsonb_build_object('total', s.pagado, 'maximo', s.maximo));
    update placetaedu.postbeca_sync set avisado = true, reserva_avisada = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and s.pagado > coalesce(antes.pagado, 0) then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca: pago enviado',
      '«' || t || '»: te hemos enviado ' || (s.pagado - coalesce(antes.pagado, 0)) || ' Pz por lo que has aprobado. Llevas ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.',
      jsonb_build_object('pago', s.pagado - coalesce(antes.pagado, 0), 'total', s.pagado, 'maximo', s.maximo));
    update placetaedu.postbeca_sync set reserva_avisada = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and not s.reserva_avisada and s.maximo > 0 then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca: plaza reservada',
      '«' || t || '»: tu plaza en la PostBeca está guardada en Placeta One, hasta ' || s.maximo || ' Pz. Cobrarás cada parte en cuanto la apruebes.', jsonb_build_object('maximo', s.maximo));
    update placetaedu.postbeca_sync set reserva_avisada = true where enrollment_id = eid;
  end if;
  if antes.estado is distinct from nuevo_estado or antes.pagado is distinct from s.pagado or antes.programado is distinct from s.programado then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (null, 'postbeca.sync_' || nuevo_estado, 'enrollment', eid::text,
      jsonb_build_object('pagado', s.pagado, 'programado', s.programado));
  end if;
end $$;

-- Permisos: los nucleos y disparadores no se llaman desde el cliente; el barrido es del servidor.
revoke all on function placetaedu.certificate_core(uuid), placetaedu.certificate_auto(uuid), placetaedu.certificate_from_progress(), placetaedu.certificate_from_exam(),
  placetaedu.certificate_sweep(), placetaedu.course_closed_guard(), placetaedu.postbeca_reserva() from public, anon, edu_user;
revoke all on function placetaedu.course_closed(uuid, uuid) from public, anon;
grant execute on function placetaedu.course_closed(uuid, uuid) to edu_user;
grant execute on function placetaedu.certificate_sweep() to edu_server;

revoke execute on function placetaedu.certificate_sweep() from edu_user;
$q0030$;
    raise notice 'Aplicada 0030';
  else raise notice '0030 ya estaba aplicada';
  end if;
end $m0030$;
-- ===== 0031 (motivo de PostBeca sin pagos)
do $m0031$ begin
  if to_regprocedure('placetaedu.postbeca_motivo(text, uuid)') is null then
    execute $q0031$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · PostBeca: dice por que una matricula no entra en los pagos (antes solo «No hay nada que hacer»).
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Solo lectura: no cambia datos ni permisos de tablas.
-- Reversion: 0031_postbeca_motivo.down.sql.
create function placetaedu.postbeca_motivo(hash text, eid uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare e record; a record; f placetaedu.course_funds; s placetaedu.postbeca_sync;
begin
  perform placetaedu.postbeca_admin(hash);
  select en.id, en.user_id, en.status, en.course_id, c.title, c.audience, c.convocatoria_de, p.status as perfil into e
    from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id join placetaedu.profiles p on p.id = en.user_id where en.id = eid;
  if not found then return 'La matrícula no existe.'; end if;
  select * into a from placetaedu.postbeca_cron_actor() limit 1;
  if not found then
    if exists (select 1 from placetaedu.postbeca_auto) then return 'Los pagos se activaron con una cuenta que ya no es administradora activa: desactívalos y vuelve a activarlos.'; end if;
    return 'Los pagos automáticos están desactivados: actívalos arriba («Activar pagos»).';
  end if;
  if a.user_id = e.user_id then return 'Esta matrícula es de quien activó los pagos, y quien los gestiona no puede cobrarlos. Prueba con otra cuenta o activa los pagos desde otra cuenta administradora.'; end if;
  select * into f from placetaedu.course_funds where course_id = e.course_id;
  if not found then
    if e.convocatoria_de is not null and exists (select 1 from placetaedu.course_funds where course_id = e.convocatoria_de) then
      return 'El fondo está puesto en el curso base, no en esta convocatoria («' || e.title || '»): asígnalo a la convocatoria en Convocatorias o Cursos.'; end if;
    return 'El curso «' || e.title || '» no tiene fondo de PostBeca asignado.';
  end if;
  if exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> e.course_id) then
    return 'El fondo está asignado también a otro curso: cada curso (o convocatoria) necesita su propio fondo.'; end if;
  if not exists (select 1 from placetaedu.placetaid_links l where l.user_id = e.user_id) then return 'La persona no tiene PlacetaID vinculado.'; end if;
  if e.perfil <> 'active' then return 'La cuenta de la persona no está activa.'; end if;
  if e.status not in ('active', 'completed') then
    select * into s from placetaedu.postbeca_sync where enrollment_id = eid;
    if e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja' then return 'Matrícula cancelada: la baja en el fondo se hace a los 60 días sin actividad.'; end if;
    return 'La matrícula no está activa.';
  end if;
  if placetaedu.postbeca_iban(eid) is null then
    if e.audience = 'placeta_joven' then return 'Curso de Placeta Joven: la persona debe elegir su cuenta Joven en «PlacetaID y PostBeca».'; end if;
    return 'La persona no ha elegido cuenta de Placeta One en «PlacetaID y PostBeca».';
  end if;
  if exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = eid and v.claimed_at is null and v.expires_at <= now()) then
    return 'El voucher de 30 días caducó sin vincular PlacetaID: esta matrícula ya no cobra.'; end if;
  return null;   -- deberia entrar: el problema esta en Placeta One (se vera al sincronizar)
end $$;
revoke all on function placetaedu.postbeca_motivo(text, uuid) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_motivo(text, uuid) to edu_server;

revoke execute on function placetaedu.postbeca_motivo(text, uuid) from edu_user;
$q0031$;
    raise notice 'Aplicada 0031';
  else raise notice '0031 ya estaba aplicada';
  end if;
end $m0031$;
-- ===== 0032 (PostBeca para todas las matriculas)
do $m0032$ begin
  if to_regprocedure('placetaedu.postbeca_pagos_para_todos()') is null then
    execute $q0032$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · PostBeca para todas las personas matriculadas, tambien administradoras.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Requiere 0031.
-- Antes se saltaban las matriculas de la cuenta que activo los pagos. Ahora cobran todas; solo queda el limite del banco:
-- quien firma ante Placeta One (RESPONSABLE_DIP) no puede ser beneficiario (api/postbecas.mjs). El cobro manual no cambia.
-- Reversion: 0032_pagos_para_todos.down.sql.
create or replace function placetaedu.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, placetaedu.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), placetaedu.postbeca_total(c.id), coalesce(placetaedu.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from placetaedu.postbeca_cron_actor() a
    cross join placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    join placetaedu.profiles p on p.id = e.user_id join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral placetaedu.module_progress(e.id) m
   where (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and placetaedu.postbeca_iban(e.id) is not null
         and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> placetaedu.postbeca_total(c.id)
              or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0) or s.programado > 0))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at = s.reservada_at or s.updated_at < now() - interval '60 seconds'
          or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;

create or replace function placetaedu.postbeca_motivo(hash text, eid uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare e record; a record; f placetaedu.course_funds; s placetaedu.postbeca_sync;
begin
  perform placetaedu.postbeca_admin(hash);
  select en.id, en.user_id, en.status, en.course_id, c.title, c.audience, c.convocatoria_de, p.status as perfil into e
    from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id join placetaedu.profiles p on p.id = en.user_id where en.id = eid;
  if not found then return 'La matrícula no existe.'; end if;
  select * into a from placetaedu.postbeca_cron_actor() limit 1;
  if not found then
    if exists (select 1 from placetaedu.postbeca_auto) then return 'Los pagos se activaron con una cuenta que ya no es administradora activa: desactívalos y vuelve a activarlos.'; end if;
    return 'Los pagos automáticos están desactivados: actívalos arriba («Activar pagos»).';
  end if;
  select * into f from placetaedu.course_funds where course_id = e.course_id;
  if not found then
    if e.convocatoria_de is not null and exists (select 1 from placetaedu.course_funds where course_id = e.convocatoria_de) then
      return 'El fondo está puesto en el curso base, no en esta convocatoria («' || e.title || '»): asígnalo a la convocatoria en Convocatorias o Cursos.'; end if;
    return 'El curso «' || e.title || '» no tiene fondo de PostBeca asignado.';
  end if;
  if exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> e.course_id) then
    return 'El fondo está asignado también a otro curso: cada curso (o convocatoria) necesita su propio fondo.'; end if;
  if not exists (select 1 from placetaedu.placetaid_links l where l.user_id = e.user_id) then return 'La persona no tiene PlacetaID vinculado.'; end if;
  if e.perfil <> 'active' then return 'La cuenta de la persona no está activa.'; end if;
  if e.status not in ('active', 'completed') then
    select * into s from placetaedu.postbeca_sync where enrollment_id = eid;
    if e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja' then return 'Matrícula cancelada: la baja en el fondo se hace a los 60 días sin actividad.'; end if;
    return 'La matrícula no está activa.';
  end if;
  if placetaedu.postbeca_iban(eid) is null then
    if e.audience = 'placeta_joven' then return 'Curso de Placeta Joven: la persona debe elegir su cuenta Joven en «PlacetaID y PostBeca».'; end if;
    return 'La persona no ha elegido cuenta de Placeta One en «PlacetaID y PostBeca».';
  end if;
  if exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = eid and v.claimed_at is null and v.expires_at <= now()) then
    return 'El voucher de 30 días caducó sin vincular PlacetaID: esta matrícula ya no cobra.'; end if;
  return null;   -- deberia entrar: el problema esta en Placeta One (se vera al sincronizar)
end $$;

-- Marca de version (la base compartida la usa para saber si 0032 esta aplicada).
create function placetaedu.postbeca_pagos_para_todos() returns boolean language sql immutable as $$ select true $$;
revoke all on function placetaedu.postbeca_pagos_para_todos() from public, anon, edu_user;
grant execute on function placetaedu.postbeca_pagos_para_todos() to edu_server;

revoke execute on function placetaedu.postbeca_pagos_para_todos() from edu_user;
$q0032$;
    raise notice 'Aplicada 0032';
  else raise notice '0032 ya estaba aplicada';
  end if;
end $m0032$;
-- ===== 0033 (cuentas temporales de Office)
do $m0033$ begin
  if to_regclass('placetaedu.dotaciones_office_temp') is null then
    execute $q0033$
set local search_path = placetaedu, extensions;
-- PlacetaEDU · dotaciones temporales de Microsoft 365 (cuentas @edu.laplaceta.org con Office web) para cursos de Office.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI). Sin aplicar en Supabase. Reversion: 0033_office_temp.down.sql.
-- La contrasena inicial no se guarda en ningun sitio: solo va en el correo y el PDF de alta. Detalle en docs/OFFICE-TEMP.md.
-- El servidor solo usa las funciones office_temp_* (sin acceso a tablas); la persona y administracion leen sus filas.

-- 1. Cursos que dan cuenta temporal y fecha de cierre (red de seguridad del barrido diario).
--    Las convocatorias copian estas columnas del curso base: ends_at se ajusta en cada convocatoria.
alter table placetaedu.courses
  add column requiere_office_temp boolean not null default false,
  add column ends_at timestamptz;

create type placetaedu.office_temp_estado as enum ('pendiente', 'activa', 'borrada', 'error');
create type placetaedu.office_temp_motivo_baja as enum ('certificado_emitido', 'curso_finalizado', 'baja_manual', 'caducidad');

create table placetaedu.dotaciones_office_temp (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references placetaedu.users (id) on delete restrict,      -- no se pierde la traza si hay cuenta viva
  curso_id uuid not null references placetaedu.courses (id) on delete restrict,
  enrollment_id uuid not null references placetaedu.enrollments (id) on delete restrict,
  email_personal text not null check (char_length(email_personal) between 3 and 254),
  upn_microsoft text not null unique check (upn_microsoft ~ '^[a-z0-9]+(\.[a-z0-9]+)*@[a-z0-9.-]+$'),
  microsoft_user_id uuid unique,
  estado placetaedu.office_temp_estado not null default 'pendiente',
  fecha_alta timestamptz not null default now(),
  fecha_baja timestamptz,
  motivo_baja placetaedu.office_temp_motivo_baja,
  pdf_generado boolean not null default false,
  correo_enviado boolean not null default false,
  intentos int not null default 0 check (intentos >= 0),
  ultimo_error text check (char_length(ultimo_error) <= 500),
  updated_at timestamptz not null default now(),
  check ((estado = 'borrada') = (fecha_baja is not null and motivo_baja is not null))
);
-- Una sola dotacion vigente por persona (de este u otro curso), aunque lleguen dos altas a la vez; 'error' cuenta como vigente.
create unique index dotaciones_office_temp_una_vigente
  on placetaedu.dotaciones_office_temp (usuario_id) where estado in ('pendiente', 'activa', 'error');
create index dotaciones_office_temp_curso on placetaedu.dotaciones_office_temp (curso_id, estado);
create index dotaciones_office_temp_matricula on placetaedu.dotaciones_office_temp (enrollment_id);

alter table placetaedu.dotaciones_office_temp enable row level security;
revoke all on placetaedu.dotaciones_office_temp from anon, edu_user;
grant select (id, curso_id, upn_microsoft, estado, fecha_alta, fecha_baja, motivo_baja) on placetaedu.dotaciones_office_temp to edu_user;
create policy dotaciones_office_temp_select_own on placetaedu.dotaciones_office_temp
  for select to edu_user using (usuario_id = placetaedu.uid() or placetaedu.has_role('admin'));
-- Sin politicas de insert, update ni delete: solo escriben las funciones del servidor.

-- 2. Funciones del servidor (api/_lib/office/repo.mjs).
create function placetaedu.office_temp_matricula(eid uuid)
returns table (id uuid, usuario_id uuid, curso_id uuid, estado text, titulo text, requiere_office_temp boolean, ends_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, e.course_id, e.status::text, c.title, c.requiere_office_temp, c.ends_at
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id where e.id = eid;
$$;

-- Correo personal verificado: el de la cuenta de Google con la que entra (users.google_sub).
create function placetaedu.office_temp_alumno(uid uuid)
returns table (email text, email_verificado boolean, nombre text)
language sql stable security definer set search_path = '' as $$
  select u.email, u.google_sub is not null and u.email is not null and coalesce(p.status::text, 'active') = 'active', coalesce(p.display_name, u.name)
    from placetaedu.users u left join placetaedu.profiles p on p.id = u.id where u.id = uid;
$$;

create function placetaedu.office_temp_vigente(uid uuid) returns setof placetaedu.dotaciones_office_temp
language sql stable security definer set search_path = '' as $$
  select * from placetaedu.dotaciones_office_temp where usuario_id = uid and estado in ('pendiente', 'activa', 'error') limit 1;
$$;

create function placetaedu.office_temp_upn_usado(upn text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.dotaciones_office_temp where lower(upn_microsoft) = lower(upn));
$$;

-- Alta en estado pendiente. Si la persona ya tiene una vigente, falla con unique_violation (409 en la API).
create function placetaedu.office_temp_crea(uid uuid, cid uuid, eid uuid, mail text, upn text) returns placetaedu.dotaciones_office_temp
language plpgsql security definer set search_path = '' as $$
declare d placetaedu.dotaciones_office_temp;
begin
  if not exists (select 1 from placetaedu.enrollments where id = eid and user_id = uid and course_id = cid) then
    raise exception 'Matricula no valida' using errcode = 'P0002';
  end if;
  insert into placetaedu.dotaciones_office_temp (usuario_id, curso_id, enrollment_id, email_personal, upn_microsoft)
  values (uid, cid, eid, mail, lower(upn)) returning * into d;
  return d;
end $$;

-- Cambios de estado. Solo admite estas claves; las demas se ignoran.
create function placetaedu.office_temp_actualiza(did uuid, cambios jsonb) returns placetaedu.dotaciones_office_temp
language plpgsql security definer set search_path = '' as $$
declare d placetaedu.dotaciones_office_temp;
begin
  update placetaedu.dotaciones_office_temp set
    microsoft_user_id = case when cambios ? 'microsoft_user_id' then (cambios ->> 'microsoft_user_id')::uuid else microsoft_user_id end,
    estado = case when cambios ? 'estado' then (cambios ->> 'estado')::placetaedu.office_temp_estado else estado end,
    fecha_baja = case when cambios ? 'fecha_baja' then (cambios ->> 'fecha_baja')::timestamptz else fecha_baja end,
    motivo_baja = case when cambios ? 'motivo_baja' then (cambios ->> 'motivo_baja')::placetaedu.office_temp_motivo_baja else motivo_baja end,
    pdf_generado = case when cambios ? 'pdf_generado' then (cambios ->> 'pdf_generado')::boolean else pdf_generado end,
    correo_enviado = case when cambios ? 'correo_enviado' then (cambios ->> 'correo_enviado')::boolean else correo_enviado end,
    intentos = case when cambios ? 'intentos' then (cambios ->> 'intentos')::int else intentos end,
    ultimo_error = case when cambios ? 'ultimo_error' then left(cambios ->> 'ultimo_error', 500) else ultimo_error end,
    updated_at = now()
  where id = did returning * into d;
  if not found then raise exception 'Dotacion no encontrada' using errcode = 'P0002'; end if;
  return d;
end $$;

-- Matriculas activas de cursos con Office que aun no tienen dotacion (alta automatica en el barrido).
create function placetaedu.office_temp_altas_nuevas() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select e.id from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id
   where c.requiere_office_temp and e.status = 'active' and (c.ends_at is null or c.ends_at > now())
     and not exists (select 1 from placetaedu.dotaciones_office_temp d where d.enrollment_id = e.id)
     and not exists (select 1 from placetaedu.dotaciones_office_temp d where d.usuario_id = e.user_id and d.estado in ('pendiente', 'activa', 'error'))
   order by e.created_at limit 20;
$$;

-- Altas a medias para reintentar: error, activa sin correo o pendiente parada mas de 15 minutos.
create function placetaedu.office_temp_altas_pendientes() returns setof placetaedu.dotaciones_office_temp
language sql stable security definer set search_path = '' as $$
  select * from placetaedu.dotaciones_office_temp
   where estado = 'error' or (estado = 'activa' and not correo_enviado)
      or (estado = 'pendiente' and updated_at < now() - interval '15 minutes')
   order by updated_at limit 20;
$$;

-- Vigentes que ya deben borrarse: certificado emitido, curso cerrado o matricula terminada.
create function placetaedu.office_temp_para_baja() returns table (dotacion jsonb, motivo text)
language sql stable security definer set search_path = '' as $$
  select to_jsonb(d), case
           when exists (select 1 from placetaedu.certificates x where x.enrollment_id = d.enrollment_id and x.revoked_at is null) then 'certificado_emitido'
           when c.ends_at is not null and c.ends_at <= now() then 'curso_finalizado'
           when e.status = 'completed' then 'curso_finalizado'
           else 'baja_manual' end
    from placetaedu.dotaciones_office_temp d join placetaedu.courses c on c.id = d.curso_id join placetaedu.enrollments e on e.id = d.enrollment_id
   where d.estado in ('activa', 'error', 'pendiente')
     and (exists (select 1 from placetaedu.certificates x where x.enrollment_id = d.enrollment_id and x.revoked_at is null)
          or (c.ends_at is not null and c.ends_at <= now()) or e.status in ('completed', 'cancelled'))
   order by d.updated_at limit 50;
$$;

revoke all on function placetaedu.office_temp_matricula(uuid), placetaedu.office_temp_alumno(uuid), placetaedu.office_temp_vigente(uuid), placetaedu.office_temp_upn_usado(text),
  placetaedu.office_temp_crea(uuid, uuid, uuid, text, text), placetaedu.office_temp_actualiza(uuid, jsonb), placetaedu.office_temp_altas_nuevas(),
  placetaedu.office_temp_altas_pendientes(), placetaedu.office_temp_para_baja() from public, anon, edu_user;
grant execute on function placetaedu.office_temp_matricula(uuid), placetaedu.office_temp_alumno(uuid), placetaedu.office_temp_vigente(uuid), placetaedu.office_temp_upn_usado(text),
  placetaedu.office_temp_crea(uuid, uuid, uuid, text, text), placetaedu.office_temp_actualiza(uuid, jsonb), placetaedu.office_temp_altas_nuevas(),
  placetaedu.office_temp_altas_pendientes(), placetaedu.office_temp_para_baja() to edu_server;

revoke execute on function placetaedu.office_temp_matricula(uuid), placetaedu.office_temp_alumno(uuid), placetaedu.office_temp_vigente(uuid), placetaedu.office_temp_upn_usado(text), placetaedu.office_temp_crea(uuid, uuid, uuid, text, text), placetaedu.office_temp_actualiza(uuid, jsonb), placetaedu.office_temp_altas_nuevas(), placetaedu.office_temp_altas_pendientes(), placetaedu.office_temp_para_baja() from edu_user;
$q0033$;
    raise notice 'Aplicada 0033';
  else raise notice '0033 ya estaba aplicada';
  end if;
end $m0033$;
commit;

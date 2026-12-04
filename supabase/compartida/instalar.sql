-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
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
create table placetaedu.users (
  id uuid primary key default gen_random_uuid(),
  google_sub text unique check (char_length(google_sub) between 1 and 255),
  email text,
  name text check (char_length(name) <= 120),
  created_at timestamptz not null default now(),
  last_login_at timestamptz
);

-- ===== 0001_init.sql
-- PlacetaEDU · esquema inicial con RLS (DEVAI Art. 22).
-- ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Requiere revision humana
-- antes de aplicarse en cualquier entorno. Reversion: 0001_init.down.sql.
create extension if not exists pgcrypto with schema extensions;

create type placetaedu.app_role as enum ('student', 'instructor', 'admin');
create type placetaedu.course_modality as enum ('open', 'convenio', 'cisco');
create type placetaedu.course_audience as enum ('public', 'placeta_joven');
create type placetaedu.publish_status as enum ('draft', 'published', 'archived');
create type placetaedu.activity_kind as enum ('theory', 'video', 'image', 'lab', 'quiz');
create type placetaedu.enrollment_status as enum ('pending_payment', 'active', 'completed', 'cancelled');
create type placetaedu.payment_status as enum ('pending', 'paid', 'failed', 'refunded');

create table placetaedu.profiles (
  id uuid primary key references placetaedu.users (id) on delete cascade,
  dip text unique,                          -- identificador PlacetaID (plid26); se rellena al integrar el acceso
  display_name text not null check (char_length(display_name) between 1 and 120),
  avatar_url text,
  programs text[] not null default '{}',     -- programas del Grupo a los que pertenece (p. ej. placeta_joven), segun PlacetaID
  created_at timestamptz not null default now()
);
create table placetaedu.user_roles (
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  role placetaedu.app_role not null,
  granted_at timestamptz not null default now(),
  primary key (user_id, role)
);
create table placetaedu.courses (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,80}$'),
  title text not null check (char_length(title) between 3 and 160),
  summary text not null check (char_length(summary) <= 600),
  modality placetaedu.course_modality not null,
  status placetaedu.publish_status not null default 'draft',
  hours int check (hours > 0),
  owner_id uuid references placetaedu.users (id),   -- nulo: curso de la plataforma
  description text not null default '',
  objectives jsonb not null default '[]'::jsonb,
  syllabus jsonb not null default '[]'::jsonb,   -- [{title, units:[{title, kind}]}]
  tone text check (tone in ('a', 'b', 'c', 'd')),
  glyph text,
  audience placetaedu.course_audience not null default 'public',
  cisco_course_ref text,
  cisco_matricula text,                     -- la matricula Cisco depende del tipo de curso (descripcion por definir)
  created_at timestamptz not null default now()
);
create table placetaedu.activities (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references placetaedu.courses (id) on delete cascade,
  position int not null check (position >= 0),
  kind placetaedu.activity_kind not null,
  title text not null check (char_length(title) between 1 and 200),
  content jsonb not null default '{}'::jsonb,
  unique (course_id, position)
);
create table placetaedu.groups (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references placetaedu.courses (id) on delete cascade,
  instructor_id uuid not null references placetaedu.users (id),
  center_name text not null check (char_length(center_name) between 2 and 160),
  code_hash text not null unique,           -- sha256 del codigo; el codigo en claro no se guarda
  max_seats int check (max_seats > 0),
  -- Aportacion donativa de la entidad, a su criterio y acordada con PlacetaEDU (fines asociativos). NO la paga el estudiante
  -- y NO es publica. Valor interno: 0 o entre 100 y 500 centimos por estudiante.
  donation_cents_per_student int not null default 0 check (donation_cents_per_student = 0 or donation_cents_per_student between 100 and 500),
  currency char(3) not null default 'EUR',
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
create table placetaedu.enrollments (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references placetaedu.courses (id) on delete cascade,
  group_id uuid references placetaedu.groups (id) on delete set null,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  status placetaedu.enrollment_status not null,
  created_at timestamptz not null default now(),
  unique (course_id, user_id)
);
create table placetaedu.activity_progress (
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  activity_id uuid not null references placetaedu.activities (id) on delete cascade,
  completed_at timestamptz not null default now(),
  score numeric(5,2) check (score between 0 and 100),
  primary key (user_id, activity_id)
);
create table placetaedu.donations (                       -- aportaciones donativas de las entidades (no de estudiantes)
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references placetaedu.groups (id) on delete restrict,
  amount_cents int not null check (amount_cents >= 0),
  currency char(3) not null default 'EUR',
  status placetaedu.payment_status not null default 'pending',
  provider text not null default 'transferencia',
  provider_ref text,
  note text check (char_length(note) <= 300),
  created_at timestamptz not null default now(),
  unique (provider, provider_ref)
);
create table placetaedu.certificates (
  id uuid primary key default gen_random_uuid(),
  enrollment_id uuid not null unique references placetaedu.enrollments (id) on delete restrict,
  user_id uuid not null references placetaedu.users (id),
  course_id uuid not null references placetaedu.courses (id),
  holder_name text not null,
  verification_code text not null unique,
  issued_at timestamptz not null default now(),
  pdf_path text
);
create index on placetaedu.enrollments (user_id);
create index on placetaedu.enrollments (group_id);
create index on placetaedu.activities (course_id);
create index on placetaedu.groups (course_id);

-- Funciones auxiliares (SECURITY DEFINER con search_path fijado, Art. 22)
create function placetaedu.has_role(r placetaedu.app_role) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.user_roles where user_id = placetaedu.uid() and role = r);
$$;
create function placetaedu.is_course_owner(cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.courses where id = cid and owner_id = placetaedu.uid());
$$;
create function placetaedu.is_enrolled(cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.enrollments
    where course_id = cid and user_id = placetaedu.uid() and status in ('active', 'completed'));
$$;
create function placetaedu.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into placetaedu.profiles (id, display_name)
  values (new.id, left(coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1), 'Estudiante'), 120));
  insert into placetaedu.user_roles (user_id, role) values (new.id, 'student');
  return new;
end $$;

-- Apuntarse a un curso abierto (unica via de alta sin codigo)
create function placetaedu.enroll_open_course(cid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  insert into placetaedu.enrollments (course_id, user_id, status)
  select c.id, placetaedu.uid(), 'active' from placetaedu.courses c
   where c.id = cid and c.modality = 'open' and c.status = 'published'
     and (c.audience = 'public' or c.audience::text = any ((select p.programs from placetaedu.profiles p where p.id = placetaedu.uid())::text[]))
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

-- Unirse con codigo de inscripcion. El limite de intentos se aplica en la capa de API (Art. 19).
create function placetaedu.redeem_enrollment_code(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare g placetaedu.groups; c placetaedu.courses; eid uuid; seats int;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into g from placetaedu.groups
   where code_hash = encode(extensions.digest(upper(trim(code)), 'sha256'), 'hex')
     and (expires_at is null or expires_at > now());
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  select * into c from placetaedu.courses where id = g.course_id and status = 'published';
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  if g.max_seats is not null then
    select count(*) into seats from placetaedu.enrollments where group_id = g.id;
    if seats >= g.max_seats then raise exception 'Grupo completo' using errcode = 'P0001'; end if;
  end if;
  insert into placetaedu.enrollments (course_id, group_id, user_id, status)
  values (c.id, g.id, placetaedu.uid(), 'active')
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

-- Verificacion publica de certificados: devuelve solo lo imprescindible
create function placetaedu.verify_certificate(code text)
returns table (valid boolean, course_title text, holder_name text, issued_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select true, c.title, ce.holder_name, ce.issued_at
    from placetaedu.certificates ce join placetaedu.courses c on c.id = ce.course_id
   where ce.verification_code = code;
$$;

-- Permisos minimos: se retira todo y se concede por tabla
revoke all on all tables in schema placetaedu from anon, edu_user;
revoke all on all functions in schema placetaedu from public, anon, edu_user;
grant execute on function placetaedu.enroll_open_course(uuid), placetaedu.redeem_enrollment_code(text) to edu_user;
grant execute on function placetaedu.verify_certificate(text) to anon, edu_user;
grant execute on function placetaedu.has_role(placetaedu.app_role), placetaedu.is_course_owner(uuid), placetaedu.is_enrolled(uuid) to edu_user;
grant select on placetaedu.profiles, placetaedu.user_roles, placetaedu.courses, placetaedu.activities, placetaedu.groups,
  placetaedu.enrollments, placetaedu.activity_progress, placetaedu.certificates to edu_user;
grant update (display_name, avatar_url) on placetaedu.profiles to edu_user;
grant insert, update on placetaedu.courses, placetaedu.activities, placetaedu.groups to edu_user;
grant insert, update on placetaedu.activity_progress to edu_user;

alter table placetaedu.profiles enable row level security;
alter table placetaedu.user_roles enable row level security;
alter table placetaedu.courses enable row level security;
alter table placetaedu.activities enable row level security;
alter table placetaedu.groups enable row level security;
alter table placetaedu.enrollments enable row level security;
alter table placetaedu.activity_progress enable row level security;
alter table placetaedu.donations enable row level security;
alter table placetaedu.certificates enable row level security;

create policy profiles_select_own on placetaedu.profiles for select to edu_user using (id = placetaedu.uid());
create policy profiles_update_own on placetaedu.profiles for update to edu_user using (id = placetaedu.uid()) with check (id = placetaedu.uid());
create policy roles_select_own on placetaedu.user_roles for select to edu_user using (user_id = placetaedu.uid());

create policy courses_select on placetaedu.courses for select to edu_user
  using ((status = 'published' and (audience = 'public' or audience::text = any ((select p.programs from placetaedu.profiles p where p.id = placetaedu.uid())::text[]))) or owner_id = placetaedu.uid() or placetaedu.has_role('admin'));
create policy courses_insert_instructor on placetaedu.courses for insert to edu_user
  with check (owner_id = placetaedu.uid() and placetaedu.has_role('instructor'));
create policy courses_update_owner on placetaedu.courses for update to edu_user
  using (owner_id = placetaedu.uid()) with check (owner_id = placetaedu.uid());

create policy activities_select on placetaedu.activities for select to edu_user
  using (placetaedu.is_course_owner(course_id) or placetaedu.is_enrolled(course_id));
create policy activities_write_owner on placetaedu.activities for insert to edu_user with check (placetaedu.is_course_owner(course_id));
create policy activities_update_owner on placetaedu.activities for update to edu_user
  using (placetaedu.is_course_owner(course_id)) with check (placetaedu.is_course_owner(course_id));

create policy groups_select_instructor on placetaedu.groups for select to edu_user using (instructor_id = placetaedu.uid());
create policy groups_insert_instructor on placetaedu.groups for insert to edu_user
  with check (instructor_id = placetaedu.uid() and placetaedu.has_role('instructor') and placetaedu.is_course_owner(course_id));
create policy groups_update_instructor on placetaedu.groups for update to edu_user
  using (instructor_id = placetaedu.uid()) with check (instructor_id = placetaedu.uid());

create policy enrollments_select on placetaedu.enrollments for select to edu_user
  using (user_id = placetaedu.uid() or placetaedu.is_course_owner(course_id)
         or exists (select 1 from placetaedu.groups g where g.id = group_id and g.instructor_id = placetaedu.uid()));

create policy progress_select_own on placetaedu.activity_progress for select to edu_user using (user_id = placetaedu.uid());
create policy progress_insert_own on placetaedu.activity_progress for insert to edu_user
  with check (user_id = placetaedu.uid() and exists (
    select 1 from placetaedu.activities a where a.id = activity_id and placetaedu.is_enrolled(a.course_id)));
create policy progress_update_own on placetaedu.activity_progress for update to edu_user
  using (user_id = placetaedu.uid()) with check (user_id = placetaedu.uid());

create policy certificates_select_own on placetaedu.certificates for select to edu_user using (user_id = placetaedu.uid());
-- Sin politicas de insert/update/delete en enrollments, donations, certificates ni user_roles:
-- solo escribe el servidor (edu_server) o las funciones SECURITY DEFINER anteriores.


-- ===== 0002_campus.sql
-- PlacetaEDU · campus: modulos, progreso, calendario, notificaciones, Cisco, examenes y notas.
-- ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0002_campus.down.sql.
-- Principio del examen: el navegador nunca recibe las respuestas correctas ni decide el tiempo ni la nota.

alter table placetaedu.profiles add column email text;                  -- el equipo lo necesita para el alta manual en Cisco
create or replace function placetaedu.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into placetaedu.profiles (id, display_name, email)
  values (new.id, left(coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1), 'Estudiante'), 120), new.email);
  insert into placetaedu.user_roles (user_id, role) values (new.id, 'student');
  return new;
end $$;

alter table placetaedu.courses
  add column passing_grade numeric(5,2) not null default 50 check (passing_grade between 0 and 100),
  add column progress_mode text not null default 'percent' check (progress_mode in ('percent', 'units'));

create table placetaedu.modules (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references placetaedu.courses (id) on delete cascade,
  position int not null check (position >= 0),
  title text not null check (char_length(title) between 1 and 200),
  unique (course_id, position)
);
alter table placetaedu.activities
  add column module_id uuid references placetaedu.modules (id) on delete set null,
  add column required boolean not null default true,
  add column graded boolean not null default false,
  add column weight numeric(5,2) not null default 0 check (weight between 0 and 100),
  add column min_score numeric(5,2) check (min_score between 0 and 100),
  add column opens_at timestamptz,
  add column due_at timestamptz,
  add column closes_at timestamptz;

create type placetaedu.notification_kind as enum
  ('cisco_enrolled', 'cisco_pending', 'cisco_error', 'enrollment', 'deadline', 'certificate', 'exam', 'system');
create type placetaedu.cisco_status as enum ('pending', 'requested', 'active', 'error');
create type placetaedu.attempt_status as enum ('in_progress', 'submitted', 'expired', 'invalidated');
create type placetaedu.review_status as enum ('pending', 'valid', 'invalid');

create table placetaedu.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  kind placetaedu.notification_kind not null,
  title text not null check (char_length(title) <= 200),
  body text not null check (char_length(body) <= 1000),
  data jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index on placetaedu.notifications (user_id, created_at desc);

create table placetaedu.cisco_enrollments (
  id uuid primary key default gen_random_uuid(),
  enrollment_id uuid not null unique references placetaedu.enrollments (id) on delete cascade,
  status placetaedu.cisco_status not null default 'pending',
  cisco_username text,
  class_ref text,
  error_code text,
  error_message text check (char_length(error_message) <= 500),
  requested_at timestamptz,
  updated_at timestamptz not null default now()
);

create table placetaedu.exams (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null unique references placetaedu.courses (id) on delete cascade,
  title text not null default 'Examen final',
  duration_minutes int not null check (duration_minutes between 1 and 360),
  question_count int not null check (question_count > 0),
  max_attempts int not null default 1 check (max_attempts between 1 and 10),
  weight numeric(5,2) not null check (weight between 0 and 100),
  min_score numeric(5,2) check (min_score between 0 and 100),
  opens_at timestamptz,
  closes_at timestamptz
);
create table placetaedu.exam_questions (
  id uuid primary key default gen_random_uuid(),
  exam_id uuid not null references placetaedu.exams (id) on delete cascade,
  prompt text not null,
  options jsonb not null check (jsonb_typeof(options) = 'array')   -- [{"id":"a","text":"..."}]; la clave de respuesta vive en otra tabla
);
create table placetaedu.exam_answer_keys (                               -- NUNCA accesible desde el cliente
  question_id uuid primary key references placetaedu.exam_questions (id) on delete cascade,
  correct_option_id text not null
);
create table placetaedu.exam_attempts (
  id uuid primary key default gen_random_uuid(),
  exam_id uuid not null references placetaedu.exams (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  started_at timestamptz not null default now(),
  deadline_at timestamptz not null,
  submitted_at timestamptz,
  question_order uuid[] not null,
  status placetaedu.attempt_status not null default 'in_progress',
  score numeric(5,2) check (score between 0 and 100),
  review placetaedu.review_status not null default 'pending'
);
create unique index exam_one_open_attempt on placetaedu.exam_attempts (exam_id, user_id) where status = 'in_progress';
create table placetaedu.exam_answers (
  attempt_id uuid not null references placetaedu.exam_attempts (id) on delete cascade,
  question_id uuid not null references placetaedu.exam_questions (id) on delete cascade,
  option_id text not null,
  answered_at timestamptz not null default now(),
  primary key (attempt_id, question_id)
);
create table placetaedu.exam_events (
  id bigint generated always as identity primary key,
  attempt_id uuid not null references placetaedu.exam_attempts (id) on delete cascade,
  kind text not null check (kind in ('tab_hidden', 'window_blur', 'copy', 'paste', 'cut', 'context_menu', 'fullscreen_exit', 'offline')),
  at timestamptz not null default now()
);
create index on placetaedu.exam_events (attempt_id);

-- Progreso por matricula (unidades obligatorias completadas)
create view placetaedu.course_progress with (security_invoker = true) as
  select e.id as enrollment_id, e.course_id, e.user_id,
         count(a.id) filter (where a.required) as units_total,
         count(p.activity_id) filter (where a.required) as units_done
    from placetaedu.enrollments e
    join placetaedu.activities a on a.course_id = e.course_id
    left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
   group by e.id;

-- Calendario: entregas y cierres pendientes de mis matriculas activas
create view placetaedu.my_calendar with (security_invoker = true) as
  select a.id, a.course_id, c.title as course_title, a.title,
         coalesce(a.due_at, a.closes_at) as at,
         case when a.due_at is not null then 'entrega' else 'cierre' end as kind
    from placetaedu.activities a
    join placetaedu.courses c on c.id = a.course_id
    join placetaedu.enrollments e on e.course_id = a.course_id and e.user_id = placetaedu.uid() and e.status = 'active'
   where coalesce(a.due_at, a.closes_at) is not null
     and not exists (select 1 from placetaedu.activity_progress p where p.activity_id = a.id and p.user_id = placetaedu.uid())
  union all
  select x.id, x.course_id, c.title, x.title, x.closes_at, 'examen'
    from placetaedu.exams x
    join placetaedu.courses c on c.id = x.course_id
    join placetaedu.enrollments e on e.course_id = x.course_id and e.user_id = placetaedu.uid() and e.status = 'active'
   where x.closes_at is not null;

-- Funciones de examen (SECURITY DEFINER, search_path fijado)
create function placetaedu.exam_unlocked(eid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (
    select 1 from placetaedu.exams x
      join placetaedu.activities a on a.course_id = x.course_id and a.required
     where x.id = eid
       and not exists (select 1 from placetaedu.activity_progress p where p.activity_id = a.id and p.user_id = placetaedu.uid()));
$$;

create function placetaedu.start_exam_attempt(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare x placetaedu.exams; aid uuid; usados int; orden uuid[];
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into x from placetaedu.exams where id = eid;
  if not found or not placetaedu.is_enrolled(x.course_id) then raise exception 'Examen no disponible' using errcode = 'P0002'; end if;
  if (x.opens_at is not null and now() < x.opens_at) or (x.closes_at is not null and now() > x.closes_at) then
    raise exception 'Fuera de plazo' using errcode = 'P0001'; end if;
  if not placetaedu.exam_unlocked(eid) then raise exception 'Completa antes las unidades obligatorias' using errcode = 'P0001'; end if;
  select id into aid from placetaedu.exam_attempts where exam_id = eid and user_id = placetaedu.uid() and status = 'in_progress' and deadline_at > now();
  if aid is not null then return aid; end if;                        -- reanudar el intento abierto
  update placetaedu.exam_attempts set status = 'expired' where exam_id = eid and user_id = placetaedu.uid() and status = 'in_progress';
  select count(*) into usados from placetaedu.exam_attempts where exam_id = eid and user_id = placetaedu.uid();
  if usados >= x.max_attempts then raise exception 'Sin intentos disponibles' using errcode = 'P0001'; end if;
  select array_agg(id) into orden from (select id from placetaedu.exam_questions where exam_id = eid order by random() limit x.question_count) q;
  if orden is null or array_length(orden, 1) < x.question_count then raise exception 'Banco de preguntas insuficiente' using errcode = 'P0001'; end if;
  insert into placetaedu.exam_attempts (exam_id, user_id, deadline_at, question_order)
  values (eid, placetaedu.uid(), now() + make_interval(mins => x.duration_minutes), orden) returning id into aid;
  return aid;
end $$;

create function placetaedu.exam_question(aid uuid, n int)
returns table (question_id uuid, prompt text, options jsonb, total int, deadline_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select q.id, q.prompt,
         (select jsonb_agg(o order by md5(a.id::text || (o ->> 'id'))) from jsonb_array_elements(q.options) o),
         array_length(a.question_order, 1), a.deadline_at
    from placetaedu.exam_attempts a
    join placetaedu.exam_questions q on q.id = a.question_order[n]
   where a.id = aid and a.user_id = placetaedu.uid() and a.status = 'in_progress' and a.deadline_at > now();
$$;

create function placetaedu.exam_answer(aid uuid, qid uuid, oid text) returns void
language plpgsql security definer set search_path = '' as $$
declare a placetaedu.exam_attempts;
begin
  select * into a from placetaedu.exam_attempts where id = aid and user_id = placetaedu.uid() and status = 'in_progress' and deadline_at > now();
  if not found or not (qid = any (a.question_order)) then raise exception 'Intento no valido' using errcode = 'P0001'; end if;
  insert into placetaedu.exam_answers (attempt_id, question_id, option_id) values (aid, qid, oid)
  on conflict (attempt_id, question_id) do update set option_id = excluded.option_id, answered_at = now();
end $$;

create function placetaedu.exam_log_event(aid uuid, k text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into placetaedu.exam_events (attempt_id, kind)
  select aid, k from placetaedu.exam_attempts where id = aid and user_id = placetaedu.uid() and status = 'in_progress';
end $$;

create function placetaedu.exam_finish(aid uuid) returns numeric
language plpgsql security definer set search_path = '' as $$
declare a placetaedu.exam_attempts; ok int; nota numeric;
begin
  select * into a from placetaedu.exam_attempts where id = aid and user_id = placetaedu.uid() and status = 'in_progress';
  if not found then raise exception 'Intento no valido' using errcode = 'P0001'; end if;
  select count(*) into ok from placetaedu.exam_answers an join placetaedu.exam_answer_keys k on k.question_id = an.question_id and k.correct_option_id = an.option_id
   where an.attempt_id = aid and an.answered_at <= a.deadline_at;
  nota := round(100.0 * ok / array_length(a.question_order, 1), 2);
  update placetaedu.exam_attempts set submitted_at = now(), score = nota, status = case when now() > a.deadline_at then 'expired' else 'submitted' end where id = aid;
  return nota;
end $$;

-- Nota del curso: media ponderada de actividades evaluables y examen (mejor intento no invalidado)
create function placetaedu.course_grade(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from placetaedu.enrollments where id = eid and (user_id = placetaedu.uid() or placetaedu.is_course_owner(course_id))),
  items as (
    select a.weight, p.score from e join placetaedu.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid')
      from e join placetaedu.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0),
         bool_and(score is not null),
         bool_and(score is not null) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id),
         (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id)
    from items;
$$;

-- Alta en Cisco: la tramita A MANO el equipo de PlacetaEDU (rol admin). No hay integracion automatica.
create function placetaedu.on_enrollment_cisco() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  select title into t from placetaedu.courses where id = new.course_id and modality = 'cisco';
  if t is not null then
    insert into placetaedu.cisco_enrollments (enrollment_id, status, requested_at) values (new.id, 'pending', now()) on conflict do nothing;
    insert into placetaedu.notifications (user_id, kind, title, body)
    values (new.user_id, 'cisco_pending', 'Hemos recibido tu solicitud de alta en Cisco',
            'El equipo de PlacetaEDU tramitará tu alta en «' || t || '» y te avisaremos aquí cuando esté hecha.');
  end if;
  return new;
end $$;
create trigger enrollment_cisco after insert on placetaedu.enrollments
  for each row execute function placetaedu.on_enrollment_cisco();

create function placetaedu.staff_cisco_update(eid uuid, nuevo placetaedu.cisco_status, usuario text, clase text, mensaje text)
returns void language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; t text;
begin
  if not placetaedu.has_role('admin') then raise exception 'Solo el equipo de PlacetaEDU' using errcode = '42501'; end if;
  select * into e from placetaedu.enrollments where id = eid;
  select title into t from placetaedu.courses where id = e.course_id;
  if not found or t is null then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  if nuevo = 'active' and (usuario is null or clase is null) then raise exception 'Faltan usuario y clase de Cisco' using errcode = 'P0001'; end if;
  if nuevo = 'error' and (mensaje is null or char_length(mensaje) = 0) then raise exception 'Indica el motivo del error' using errcode = 'P0001'; end if;
  update placetaedu.cisco_enrollments set status = nuevo, cisco_username = usuario, class_ref = clase,
         error_message = case when nuevo = 'error' then mensaje end, updated_at = now() where enrollment_id = eid;
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  select e.user_id,
         case nuevo when 'active' then 'cisco_enrolled' when 'error' then 'cisco_error' else 'cisco_pending' end::placetaedu.notification_kind,
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»'
                    when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.'
                    when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
end $$;

create view placetaedu.cisco_queue with (security_invoker = true) as
  select c.enrollment_id, c.status, c.requested_at, c.updated_at, c.error_message,
         p.display_name as student, p.email, p.dip, co.title as course_title, e.group_id
    from placetaedu.cisco_enrollments c
    join placetaedu.enrollments e on e.id = c.enrollment_id
    join placetaedu.profiles p on p.id = e.user_id
    join placetaedu.courses co on co.id = e.course_id;

-- Permisos y RLS
revoke all on placetaedu.modules, placetaedu.notifications, placetaedu.cisco_enrollments, placetaedu.exams, placetaedu.exam_questions,
  placetaedu.exam_answer_keys, placetaedu.exam_attempts, placetaedu.exam_answers, placetaedu.exam_events, placetaedu.course_progress, placetaedu.my_calendar, placetaedu.cisco_queue
  from anon, edu_user;
revoke all on function placetaedu.on_enrollment_cisco(), placetaedu.staff_cisco_update(uuid, placetaedu.cisco_status, text, text, text), placetaedu.exam_unlocked(uuid), placetaedu.start_exam_attempt(uuid), placetaedu.exam_question(uuid, int),
  placetaedu.exam_answer(uuid, uuid, text), placetaedu.exam_log_event(uuid, text), placetaedu.exam_finish(uuid), placetaedu.course_grade(uuid)
  from public, anon, edu_user;
grant execute on function placetaedu.staff_cisco_update(uuid, placetaedu.cisco_status, text, text, text), placetaedu.exam_unlocked(uuid), placetaedu.start_exam_attempt(uuid), placetaedu.exam_question(uuid, int),
  placetaedu.exam_answer(uuid, uuid, text), placetaedu.exam_log_event(uuid, text), placetaedu.exam_finish(uuid), placetaedu.course_grade(uuid)
  to edu_user;
grant select on placetaedu.modules, placetaedu.exams, placetaedu.cisco_enrollments, placetaedu.exam_attempts, placetaedu.exam_answers,
  placetaedu.exam_events, placetaedu.course_progress, placetaedu.my_calendar, placetaedu.notifications, placetaedu.cisco_queue to edu_user;
grant update (read_at) on placetaedu.notifications to edu_user;
grant update (review) on placetaedu.exam_attempts to edu_user;
-- exam_questions y exam_answer_keys: sin ningun permiso para clientes (solo funciones y edu_server)

alter table placetaedu.modules enable row level security;
alter table placetaedu.notifications enable row level security;
alter table placetaedu.cisco_enrollments enable row level security;
alter table placetaedu.exams enable row level security;
alter table placetaedu.exam_questions enable row level security;
alter table placetaedu.exam_answer_keys enable row level security;
alter table placetaedu.exam_attempts enable row level security;
alter table placetaedu.exam_answers enable row level security;
alter table placetaedu.exam_events enable row level security;

create policy modules_select on placetaedu.modules for select to edu_user using (placetaedu.is_course_owner(course_id) or placetaedu.is_enrolled(course_id));
create policy notifications_select_own on placetaedu.notifications for select to edu_user using (user_id = placetaedu.uid());
create policy notifications_update_own on placetaedu.notifications for update to edu_user using (user_id = placetaedu.uid()) with check (user_id = placetaedu.uid());
create policy cisco_select_own on placetaedu.cisco_enrollments for select to edu_user
  using (placetaedu.has_role('admin') or exists (select 1 from placetaedu.enrollments e where e.id = enrollment_id and (e.user_id = placetaedu.uid() or placetaedu.is_course_owner(e.course_id))));
create policy exams_select on placetaedu.exams for select to edu_user using (placetaedu.is_course_owner(course_id) or placetaedu.is_enrolled(course_id));
create policy attempts_select on placetaedu.exam_attempts for select to edu_user
  using (user_id = placetaedu.uid() or exists (select 1 from placetaedu.exams x where x.id = exam_id and placetaedu.is_course_owner(x.course_id)));
create policy attempts_review_owner on placetaedu.exam_attempts for update to edu_user
  using (exists (select 1 from placetaedu.exams x where x.id = exam_id and placetaedu.is_course_owner(x.course_id)))
  with check (exists (select 1 from placetaedu.exams x where x.id = exam_id and placetaedu.is_course_owner(x.course_id)));
create policy answers_select on placetaedu.exam_answers for select to edu_user
  using (exists (select 1 from placetaedu.exam_attempts t where t.id = attempt_id and t.user_id = placetaedu.uid()));
create policy events_select on placetaedu.exam_events for select to edu_user
  using (exists (select 1 from placetaedu.exam_attempts t join placetaedu.exams x on x.id = t.exam_id
                  where t.id = attempt_id and (t.user_id = placetaedu.uid() or placetaedu.is_course_owner(x.course_id))));
-- Sin politicas para exam_questions ni exam_answer_keys; sin insert en notifications, cisco_enrollments, intentos, respuestas ni eventos desde clientes.
-- El equipo (admin) ve la cola de altas Cisco con los datos minimos de cada estudiante.
create policy profiles_select_admin on placetaedu.profiles for select to edu_user using (placetaedu.has_role('admin'));
create policy enrollments_select_admin on placetaedu.enrollments for select to edu_user using (placetaedu.has_role('admin'));


-- ===== 0003_admin.sql
-- PlacetaEDU · administracion: usuarios y roles, cursos, convenios, matriculas, pagos, examenes, certificados,
-- avisos, ajustes y auditoria. ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0003_admin.down.sql.
-- Reglas: todo cambio administrativo pasa por una funcion que exige rol admin con MFA (aal2) y deja rastro en audit_log.

alter table placetaedu.profiles
  add column status text not null default 'active' check (status in ('active', 'suspended')),
  add column suspended_reason text check (char_length(suspended_reason) <= 300);
alter table placetaedu.certificates
  add column revoked_at timestamptz,
  add column revoked_reason text check (char_length(revoked_reason) <= 300);

create table placetaedu.audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references placetaedu.users (id) on delete set null,
  action text not null check (char_length(action) between 3 and 80),
  entity text not null,
  entity_id text,
  detail jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
create index on placetaedu.audit_log (at desc);
create index on placetaedu.audit_log (actor_id);
create function placetaedu.audit_immutable() returns trigger language plpgsql set search_path = '' as $$
begin raise exception 'El registro de auditoria es inmutable' using errcode = '42501'; end $$;
create trigger audit_no_change before update or delete on placetaedu.audit_log for each row execute function placetaedu.audit_immutable();
create trigger audit_no_truncate before truncate on placetaedu.audit_log for each statement execute function placetaedu.audit_immutable();

create table placetaedu.app_settings (
  key text primary key check (key ~ '^[a-z0-9_.]{3,60}$'),
  value jsonb not null,
  updated_by uuid references placetaedu.users (id),
  updated_at timestamptz not null default now()
);

-- Ayudantes internos (sin permisos para clientes)
create function placetaedu.is_active_user() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select status = 'active' from placetaedu.profiles where id = placetaedu.uid()), false);
$$;
create function placetaedu.require_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if placetaedu.uid() is null or not placetaedu.has_role('admin') then raise exception 'Solo administracion' using errcode = '42501'; end if;
  if coalesce(placetaedu.jwt() ->> 'aal', '') <> 'aal2' then raise exception 'Se requiere verificacion en dos pasos (MFA)' using errcode = '42501'; end if;
end $$;
create function placetaedu.write_audit(a text, e text, eid text, d jsonb default '{}'::jsonb) returns void
language sql security definer set search_path = '' as $$
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (placetaedu.uid(), a, e, eid, coalesce(d, '{}'::jsonb));
$$;

-- Usuarios y roles
create function placetaedu.admin_grant_role(uid uuid, r placetaedu.app_role) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  insert into placetaedu.user_roles (user_id, role) values (uid, r) on conflict do nothing;
  perform placetaedu.write_audit('role.grant', 'user', uid::text, jsonb_build_object('role', r));
end $$;
create function placetaedu.admin_revoke_role(uid uuid, r placetaedu.app_role) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if r = 'student' then raise exception 'El rol student es implicito' using errcode = 'P0001'; end if;
  if r = 'admin' and (uid = placetaedu.uid() or (select count(*) from placetaedu.user_roles where role = 'admin') <= 1) then
    raise exception 'No se puede quitar tu propio rol ni el del ultimo administrador' using errcode = 'P0001'; end if;
  delete from placetaedu.user_roles where user_id = uid and role = r;
  perform placetaedu.write_audit('role.revoke', 'user', uid::text, jsonb_build_object('role', r));
end $$;
create function placetaedu.admin_set_user_status(uid uuid, st text, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if uid = placetaedu.uid() then raise exception 'No puedes suspender tu propia cuenta' using errcode = 'P0001'; end if;
  if st not in ('active', 'suspended') then raise exception 'Estado no valido' using errcode = 'P0001'; end if;
  if st = 'suspended' and coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update placetaedu.profiles set status = st, suspended_reason = case when st = 'suspended' then left(motivo, 300) end where id = uid;
  perform placetaedu.write_audit('user.' || st, 'user', uid::text, jsonb_build_object('motivo', motivo));
end $$;

-- Cursos, convenios y matriculas
create function placetaedu.admin_set_course_status(cid uuid, st placetaedu.publish_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.courses set status = st where id = cid;
  if not found then raise exception 'Curso no encontrado' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('course.status', 'course', cid::text, jsonb_build_object('status', st));
end $$;
create function placetaedu.admin_update_group(gid uuid, donacion_cents int, seats int, expira timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();   -- la aportacion donativa (0 o 100 a 500 centimos, valor interno) la valida la restriccion de la tabla
  update placetaedu.groups set donation_cents_per_student = donacion_cents, max_seats = seats, expires_at = expira where id = gid;
  if not found then raise exception 'Grupo no encontrado' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('group.update', 'group', gid::text, jsonb_build_object('donacion_cents', donacion_cents, 'seats', seats, 'expires_at', expira));
end $$;
create function placetaedu.admin_cancel_enrollment(eid uuid, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments;
begin
  perform placetaedu.require_admin();
  if coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update placetaedu.enrollments set status = 'cancelled' where id = eid returning * into e;
  if not found then raise exception 'Matricula no encontrada' using errcode = 'P0002'; end if;
  insert into placetaedu.notifications (user_id, kind, title, body) values (e.user_id, 'enrollment', 'Tu matricula ha sido cancelada', left(motivo, 900));
  perform placetaedu.write_audit('enrollment.cancel', 'enrollment', eid::text, jsonb_build_object('motivo', motivo));
end $$;
create function placetaedu.admin_mark_donation(did uuid, st placetaedu.payment_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.donations set status = st where id = did;
  if not found then raise exception 'Aportacion no encontrada' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('donation.' || st, 'donation', did::text, '{}'::jsonb);
end $$;

-- Examenes y certificados
create function placetaedu.admin_review_attempt(aid uuid, rv placetaedu.review_status) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.exam_attempts set review = rv where id = aid;
  if not found then raise exception 'Intento no encontrado' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('exam.review', 'attempt', aid::text, jsonb_build_object('review', rv));
end $$;
create function placetaedu.admin_revoke_certificate(cid uuid, motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  perform placetaedu.require_admin();
  if coalesce(motivo, '') = '' then raise exception 'Indica el motivo' using errcode = 'P0001'; end if;
  update placetaedu.certificates set revoked_at = now(), revoked_reason = left(motivo, 300) where id = cid and revoked_at is null returning user_id into u;
  if not found then raise exception 'Certificado no encontrado o ya revocado' using errcode = 'P0002'; end if;
  insert into placetaedu.notifications (user_id, kind, title, body) values (u, 'certificate', 'Un certificado tuyo ha sido revocado', left(motivo, 900));
  perform placetaedu.write_audit('certificate.revoke', 'certificate', cid::text, jsonb_build_object('motivo', motivo));
end $$;
create or replace function placetaedu.verify_certificate(code text)
returns table (valid boolean, course_title text, holder_name text, issued_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select ce.revoked_at is null, c.title, ce.holder_name, ce.issued_at
    from placetaedu.certificates ce join placetaedu.courses c on c.id = ce.course_id
   where ce.verification_code = code;
$$;

-- Avisos y ajustes
create function placetaedu.admin_broadcast(titulo text, texto text, curso uuid, grupo uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare n int; ids uuid[];
begin
  perform placetaedu.require_admin();
  if char_length(coalesce(titulo, '')) not between 3 and 200 or char_length(coalesce(texto, '')) not between 3 and 1000 then
    raise exception 'Titulo o texto no validos' using errcode = 'P0001'; end if;
  select array_agg(distinct uid) into ids from (
    select e.user_id as uid from placetaedu.enrollments e where grupo is not null and e.group_id = grupo
    union all select e.user_id from placetaedu.enrollments e where grupo is null and curso is not null and e.course_id = curso
    union all select p.id from placetaedu.profiles p where grupo is null and curso is null and p.status = 'active') q;
  n := coalesce(array_length(ids, 1), 0);
  if n > 5000 then raise exception 'Demasiados destinatarios' using errcode = 'P0001'; end if;
  insert into placetaedu.notifications (user_id, kind, title, body) select unnest(ids), 'system', titulo, texto;
  perform placetaedu.write_audit('notification.broadcast', 'notification', null, jsonb_build_object('titulo', titulo, 'curso', curso, 'grupo', grupo, 'destinatarios', n));
  return n;
end $$;
create function placetaedu.admin_set_setting(k text, v jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  insert into placetaedu.app_settings (key, value, updated_by) values (k, v, placetaedu.uid())
  on conflict (key) do update set value = excluded.value, updated_by = placetaedu.uid(), updated_at = now();
  perform placetaedu.write_audit('setting.set', 'setting', k, jsonb_build_object('value', v));
end $$;

-- El alta en Cisco (0002) pasa a exigir tambien MFA y a dejar auditoria
create or replace function placetaedu.staff_cisco_update(eid uuid, nuevo placetaedu.cisco_status, usuario text, clase text, mensaje text)
returns void language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; t text;
begin
  perform placetaedu.require_admin();
  select * into e from placetaedu.enrollments where id = eid;
  select title into t from placetaedu.courses where id = e.course_id;
  if not found or t is null then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  if nuevo = 'active' and (usuario is null or clase is null) then raise exception 'Faltan usuario y clase de Cisco' using errcode = 'P0001'; end if;
  if nuevo = 'error' and (mensaje is null or char_length(mensaje) = 0) then raise exception 'Indica el motivo del error' using errcode = 'P0001'; end if;
  update placetaedu.cisco_enrollments set status = nuevo, cisco_username = usuario, class_ref = clase,
         error_message = case when nuevo = 'error' then mensaje end, updated_at = now() where enrollment_id = eid;
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  select e.user_id,
         case nuevo when 'active' then 'cisco_enrolled' when 'error' then 'cisco_error' else 'cisco_pending' end::placetaedu.notification_kind,
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»'
                    when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.'
                    when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
  perform placetaedu.write_audit('cisco.' || nuevo, 'enrollment', eid::text, jsonb_build_object('clase', clase));
end $$;

create view placetaedu.admin_stats with (security_invoker = true) as
  select (select count(*) from placetaedu.profiles) as users,
         (select count(*) from placetaedu.user_roles where role = 'instructor') as instructors,
         (select count(*) from placetaedu.courses where status = 'published') as courses,
         (select count(*) from placetaedu.enrollments where status = 'active') as active_enrollments,
         (select count(*) from placetaedu.cisco_enrollments where status = 'pending') as cisco_pending,
         (select count(*) from placetaedu.cisco_enrollments where status = 'error') as cisco_errors,
         (select count(*) from placetaedu.exam_attempts a where a.review = 'pending' and a.status in ('submitted', 'expired')
            and exists (select 1 from placetaedu.exam_events v where v.attempt_id = a.id)) as exams_to_review,
         (select count(*) from placetaedu.donations where status = 'pending') as donations_pending;

-- Permisos y RLS
revoke all on placetaedu.audit_log, placetaedu.app_settings, placetaedu.admin_stats from anon, edu_user;
revoke all on function placetaedu.audit_immutable(), placetaedu.is_active_user(), placetaedu.require_admin(), placetaedu.write_audit(text, text, text, jsonb),
  placetaedu.admin_grant_role(uuid, placetaedu.app_role), placetaedu.admin_revoke_role(uuid, placetaedu.app_role), placetaedu.admin_set_user_status(uuid, text, text),
  placetaedu.admin_set_course_status(uuid, placetaedu.publish_status), placetaedu.admin_update_group(uuid, int, int, timestamptz),
  placetaedu.admin_cancel_enrollment(uuid, text), placetaedu.admin_mark_donation(uuid, placetaedu.payment_status),
  placetaedu.admin_review_attempt(uuid, placetaedu.review_status), placetaedu.admin_revoke_certificate(uuid, text),
  placetaedu.admin_broadcast(text, text, uuid, uuid), placetaedu.admin_set_setting(text, jsonb) from public, anon, edu_user;
grant execute on function placetaedu.admin_grant_role(uuid, placetaedu.app_role), placetaedu.admin_revoke_role(uuid, placetaedu.app_role), placetaedu.admin_set_user_status(uuid, text, text),
  placetaedu.admin_set_course_status(uuid, placetaedu.publish_status), placetaedu.admin_update_group(uuid, int, int, timestamptz),
  placetaedu.admin_cancel_enrollment(uuid, text), placetaedu.admin_mark_donation(uuid, placetaedu.payment_status),
  placetaedu.admin_review_attempt(uuid, placetaedu.review_status), placetaedu.admin_revoke_certificate(uuid, text),
  placetaedu.admin_broadcast(text, text, uuid, uuid), placetaedu.admin_set_setting(text, jsonb) to edu_user;
-- is_active_user se usa en politicas restrictivas, que se evaluan con los permisos de quien consulta
grant execute on function placetaedu.is_active_user() to edu_user;
grant select on placetaedu.audit_log, placetaedu.app_settings, placetaedu.admin_stats to edu_user;

alter table placetaedu.audit_log enable row level security;
alter table placetaedu.app_settings enable row level security;
create policy audit_select_admin on placetaedu.audit_log for select to edu_user using (placetaedu.has_role('admin'));
create policy settings_select_admin on placetaedu.app_settings for select to edu_user using (placetaedu.has_role('admin'));
create policy roles_select_admin on placetaedu.user_roles for select to edu_user using (placetaedu.has_role('admin'));
create policy groups_select_admin on placetaedu.groups for select to edu_user using (placetaedu.has_role('admin'));
create policy donations_select_admin on placetaedu.donations for select to edu_user using (placetaedu.has_role('admin'));
create policy certificates_select_admin on placetaedu.certificates for select to edu_user using (placetaedu.has_role('admin'));
create policy attempts_select_admin on placetaedu.exam_attempts for select to edu_user using (placetaedu.has_role('admin'));
create policy events_select_admin on placetaedu.exam_events for select to edu_user using (placetaedu.has_role('admin'));
-- Cuentas suspendidas: sin acceso a su actividad (politicas restrictivas, se suman a las existentes)
create policy suspended_enrollments on placetaedu.enrollments as restrictive for all to edu_user using (placetaedu.is_active_user() or placetaedu.has_role('admin'));
create policy suspended_progress on placetaedu.activity_progress as restrictive for all to edu_user using (placetaedu.is_active_user() or placetaedu.has_role('admin'));
create policy suspended_attempts on placetaedu.exam_attempts as restrictive for all to edu_user using (placetaedu.is_active_user() or placetaedu.has_role('admin'));
create policy suspended_answers on placetaedu.exam_answers as restrictive for all to edu_user using (placetaedu.is_active_user() or placetaedu.has_role('admin'));
-- audit_log y app_settings: sin politicas de escritura; solo escriben las funciones admin_*.


-- ===== 0004_api.sql
-- PlacetaEDU · API publica de solo lectura (catalogo y cursos exclusivos de Placeta Joven).
-- ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0004_api.down.sql.
-- Solo expone datos de catalogo de cursos publicados: nada personal. Sin acceso directo a tablas para anon.
create function placetaedu.pathways_public(aud placetaedu.course_audience default 'placeta_joven')
returns table (slug text, title text, summary text, description text, modality placetaedu.course_modality, hours int,
               audience placetaedu.course_audience, tone text, glyph text, objectives jsonb, syllabus jsonb, units int,
               passing_grade numeric, updated_note text)
language sql stable security definer set search_path = '' as $$
  select c.slug, c.title, c.summary, c.description, c.modality, c.hours, c.audience, c.tone, c.glyph, c.objectives, c.syllabus,
         coalesce((select sum(jsonb_array_length(m -> 'units'))::int from jsonb_array_elements(c.syllabus) m), 0),
         c.passing_grade, null::text
    from placetaedu.courses c
   where c.status = 'published' and c.audience = aud
   order by c.title;
$$;
revoke all on function placetaedu.pathways_public(placetaedu.course_audience) from public;
grant execute on function placetaedu.pathways_public(placetaedu.course_audience) to anon, edu_user;


-- ===== 0005_email.sql
-- PlacetaEDU · correo (Gmail API): cola con prioridades y tope diario, recordatorios por inactividad, certificados con firma y
-- logo de la entidad, altas Cisco y notas de modulo. ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0005_email.down.sql.
-- El envio real lo hace api/cron/email.mjs con la clave edu_server (solo servidor). La cola no guarda credenciales de Gmail.

alter table placetaedu.profiles add column email_reminders boolean not null default true;
alter table placetaedu.courses add column grading_mode text not null default 'auto' check (grading_mode in ('auto', 'manual'));
alter table placetaedu.groups add column center_logo_path text
  check (center_logo_path is null or (center_logo_path ~ '^groups/[0-9a-f-]{36}/[A-Za-z0-9._-]{1,80}$' and center_logo_path like 'groups/' || id::text || '/%'));
alter table placetaedu.enrollments
  add column last_activity_at timestamptz not null default now(),
  add column reminders_sent int not null default 0,
  add column last_reminder_at timestamptz;
alter table placetaedu.certificates
  add column final_score numeric(5,2), add column min_score numeric(5,2), add column modality text,
  add column center_name text,                        -- instantanea al emitir: no cambia si la entidad se edita despues
  add column center_logo_path text;

create table placetaedu.module_grades (
  enrollment_id uuid not null references placetaedu.enrollments (id) on delete cascade,
  module_id uuid not null references placetaedu.modules (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  mode text not null check (mode in ('auto', 'manual')),
  comment text check (char_length(comment) <= 500),
  graded_by uuid references placetaedu.users (id),
  created_at timestamptz not null default now(),
  primary key (enrollment_id, module_id)
);
create table placetaedu.email_outbox (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references placetaedu.users (id) on delete cascade,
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
create index on placetaedu.email_outbox (status, priority, created_at);
create index on placetaedu.email_outbox (sent_at);

-- Cola
create function placetaedu.queue_email(uid uuid, tpl text, prio smallint, datos jsonb, dedupe text) returns void
language sql security definer set search_path = '' as $$
  insert into placetaedu.email_outbox (user_id, template, priority, payload, dedupe_key)
  select uid, tpl, prio, datos, dedupe from placetaedu.profiles p where p.id = uid and p.email is not null
  on conflict (dedupe_key) do nothing;
$$;

-- Actividad: reinicia la cuenta de inactividad
create function placetaedu.touch_activity() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update placetaedu.enrollments set last_activity_at = now(), reminders_sent = 0, last_reminder_at = null
   where user_id = new.user_id and course_id = (select a.course_id from placetaedu.activities a where a.id = new.activity_id);
  return new;
end $$;
create trigger activity_touch after insert or update on placetaedu.activity_progress for each row execute function placetaedu.touch_activity();

-- Notas de modulo: automaticas (cuando todas las actividades evaluables tienen nota) o manuales (las publica el instructor)
create function placetaedu.auto_module_grade() returns trigger
language plpgsql security definer set search_path = '' as $$
declare a placetaedu.activities; e placetaedu.enrollments; total int; hechas int; media numeric;
begin
  select * into a from placetaedu.activities where id = new.activity_id;
  if a.module_id is null or not a.graded then return new; end if;
  if (select grading_mode from placetaedu.courses where id = a.course_id) <> 'auto' then return new; end if;
  select * into e from placetaedu.enrollments where user_id = new.user_id and course_id = a.course_id and status in ('active', 'completed');
  if not found then return new; end if;
  select count(*), count(p.score), sum(p.score * x.weight) / nullif(sum(x.weight), 0) into total, hechas, media
    from placetaedu.activities x left join placetaedu.activity_progress p on p.activity_id = x.id and p.user_id = new.user_id
   where x.module_id = a.module_id and x.graded and x.weight > 0;
  if total > 0 and total = hechas then
    insert into placetaedu.module_grades (enrollment_id, module_id, score, mode) values (e.id, a.module_id, round(media, 2), 'auto') on conflict do nothing;
  end if;
  return new;
end $$;
create trigger activity_module_grade after insert or update of score on placetaedu.activity_progress for each row execute function placetaedu.auto_module_grade();

create function placetaedu.set_module_grade(eid uuid, mid uuid, nota numeric, comentario text) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; c placetaedu.courses;
begin
  select * into e from placetaedu.enrollments where id = eid;
  select c2.* into c from placetaedu.courses c2 join placetaedu.modules m on m.course_id = c2.id where m.id = mid and c2.id = e.course_id;
  if not found then raise exception 'Matricula o modulo no validos' using errcode = 'P0002'; end if;
  if c.grading_mode <> 'manual' then raise exception 'Este curso califica los modulos automaticamente' using errcode = 'P0001'; end if;
  if not placetaedu.is_course_owner(c.id) then perform placetaedu.require_admin(); end if;
  insert into placetaedu.module_grades (enrollment_id, module_id, score, mode, comment, graded_by) values (eid, mid, nota, 'manual', left(comentario, 500), placetaedu.uid())
  on conflict (enrollment_id, module_id) do update set score = excluded.score, comment = excluded.comment, graded_by = placetaedu.uid();
  perform placetaedu.write_audit('modulegrade.set', 'enrollment', eid::text, jsonb_build_object('module', mid, 'score', nota));
end $$;

create function placetaedu.on_module_grade() returns trigger
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; datos jsonb;
begin
  select * into e from placetaedu.enrollments where id = new.enrollment_id;
  select jsonb_build_object('curso', c.title, 'modulo', m.title, 'nota', new.score, 'minimo', c.passing_grade, 'modo', new.mode, 'comentario', new.comment,
           'instructor', (select display_name from placetaedu.profiles where id = new.graded_by),
           'actividades', coalesce((select jsonb_agg(jsonb_build_object('titulo', x.title, 'peso', x.weight, 'nota', p.score) order by x.position)
              from placetaedu.activities x left join placetaedu.activity_progress p on p.activity_id = x.id and p.user_id = e.user_id
             where x.module_id = m.id and x.graded and x.weight > 0), '[]'::jsonb))
    into datos from placetaedu.modules m join placetaedu.courses c on c.id = m.course_id where m.id = new.module_id;
  perform placetaedu.queue_email(e.user_id, 'notas_modulo', 2::smallint, datos, 'modgrade:' || new.enrollment_id || ':' || new.module_id);
  return new;
end $$;
create trigger module_grade_email after insert on placetaedu.module_grades for each row execute function placetaedu.on_module_grade();

-- Nota del curso sin comprobar permisos (uso interno) y version con permisos (clientes)
create function placetaedu.grade_of(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from placetaedu.enrollments where id = eid),
  items as (
    select a.weight, p.score from e join placetaedu.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid')
      from e join placetaedu.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0), bool_and(score is not null),
         bool_and(score is not null) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id),
         (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id)
    from items;
$$;
create or replace function placetaedu.course_grade(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  select g.* from placetaedu.grade_of(eid) g
   where exists (select 1 from placetaedu.enrollments e where e.id = eid and (e.user_id = placetaedu.uid() or placetaedu.is_course_owner(e.course_id) or placetaedu.has_role('admin')));
$$;

-- Certificados: se emiten desde el servidor o un administrador; guardan el centro y su logo al emitirse
create function placetaedu.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; g record; c placetaedu.courses; pr placetaedu.profiles; grp placetaedu.groups; cid uuid; intento int := 0;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then perform placetaedu.require_admin(); end if;
  select * into e from placetaedu.enrollments where id = eid and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select id into cid from placetaedu.certificates where enrollment_id = eid; if found then return cid; end if;
  select * into g from placetaedu.grade_of(eid);
  if not g.passed then raise exception 'La persona no ha superado el curso' using errcode = 'P0001'; end if;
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
create function placetaedu.on_certificate() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c placetaedu.courses;
begin
  select * into c from placetaedu.courses where id = new.course_id;
  perform placetaedu.queue_email(new.user_id, 'certificado', 1::smallint, jsonb_build_object(
    'nombre_certificado', new.holder_name, 'curso', c.title, 'horas', c.hours, 'fecha', to_char(new.issued_at, 'YYYY-MM-DD'), 'codigo', new.verification_code,
    'nota', new.final_score, 'minimo', new.min_score,
    'modalidad', case c.modality when 'cisco' then 'Curso Cisco Networking Academy' when 'convenio' then 'Curso por convenio' else 'Curso abierto' end,
    'cisco', c.modality = 'cisco', 'entidad', new.center_name, 'logo_path', new.center_logo_path), 'cert:' || new.id);
  return new;
end $$;
create trigger certificate_email after insert on placetaedu.certificates for each row execute function placetaedu.on_certificate();

-- Alta Cisco registrada por un administrador: ademas de la notificacion, correo urgente
create or replace function placetaedu.staff_cisco_update(eid uuid, nuevo placetaedu.cisco_status, usuario text, clase text, mensaje text)
returns void language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; t text;
begin
  perform placetaedu.require_admin();
  select * into e from placetaedu.enrollments where id = eid;
  select title into t from placetaedu.courses where id = e.course_id;
  if not found or t is null then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  if nuevo = 'active' and (usuario is null or clase is null) then raise exception 'Faltan usuario y clase de Cisco' using errcode = 'P0001'; end if;
  if nuevo = 'error' and (mensaje is null or char_length(mensaje) = 0) then raise exception 'Indica el motivo del error' using errcode = 'P0001'; end if;
  update placetaedu.cisco_enrollments set status = nuevo, cisco_username = usuario, class_ref = clase,
         error_message = case when nuevo = 'error' then mensaje end, updated_at = now() where enrollment_id = eid;
  insert into placetaedu.notifications (user_id, kind, title, body, data)
  select e.user_id,
         case nuevo when 'active' then 'cisco_enrolled' when 'error' then 'cisco_error' else 'cisco_pending' end::placetaedu.notification_kind,
         case nuevo when 'active' then 'Ya estás dado de alta en «' || t || '»' when 'error' then 'Tu alta en «' || t || '» necesita una corrección' else 'Tu alta en «' || t || '» sigue en trámite' end,
         case nuevo when 'active' then 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.' when 'error' then left(mensaje, 900) else 'Seguimos tramitándola.' end,
         jsonb_build_object('usuario', usuario, 'clase', clase);
  if nuevo = 'active' then
    perform placetaedu.queue_email(e.user_id, 'cisco_alta', 1::smallint, jsonb_build_object('curso', t, 'usuario', usuario, 'clase', clase, 'fecha', to_char(now(), 'YYYY-MM-DD')), 'cisco:' || eid || ':' || to_char(now(), 'YYYYMMDDHH24MISS'));
  end if;
  perform placetaedu.write_audit('cisco.' || nuevo, 'enrollment', eid::text, jsonb_build_object('clase', clase));
end $$;

-- Recordatorios: cada N dias de inactividad en un curso activo, hasta un maximo, y solo a quien no se ha dado de baja
create function placetaedu.enqueue_inactivity_reminders(dias int default 10, maximo int default 3) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  with cand as (
    select e.id, e.user_id, e.reminders_sent, c.title, c.slug,
           (select count(*) from placetaedu.activities a where a.course_id = e.course_id and a.required) as total,
           (select count(*) from placetaedu.activity_progress p join placetaedu.activities a on a.id = p.activity_id where a.course_id = e.course_id and a.required and p.user_id = e.user_id) as hechas,
           (select a.title from placetaedu.activities a left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
             where a.course_id = e.course_id and a.required and p.activity_id is null order by a.position limit 1) as siguiente,
           (select jsonb_build_object('titulo', a.title, 'fecha', to_char(coalesce(a.due_at, a.closes_at), 'YYYY-MM-DD')) from placetaedu.activities a
             where a.course_id = e.course_id and coalesce(a.due_at, a.closes_at) > now()
               and not exists (select 1 from placetaedu.activity_progress p where p.activity_id = a.id and p.user_id = e.user_id)
             order by coalesce(a.due_at, a.closes_at) limit 1) as plazo
      from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles pr on pr.id = e.user_id
     where e.status = 'active' and pr.status = 'active' and pr.email_reminders and pr.email is not null
       and e.last_activity_at <= now() - make_interval(days => dias)
       and coalesce(e.last_reminder_at, 'epoch'::timestamptz) <= now() - make_interval(days => dias)
       and e.reminders_sent < maximo),
  ins as (
    insert into placetaedu.email_outbox (user_id, template, priority, payload, dedupe_key)
    select user_id, 'recordatorio', 3, jsonb_build_object('curso', title, 'slug', slug, 'dias', dias, 'hechas', hechas, 'total', total, 'siguiente', siguiente, 'plazo', plazo),
           'reminder:' || id || ':' || (reminders_sent + 1) from cand
    on conflict (dedupe_key) do nothing returning dedupe_key),
  upd as (
    update placetaedu.enrollments e set reminders_sent = e.reminders_sent + 1, last_reminder_at = now() from cand
     where e.id = cand.id and exists (select 1 from ins where ins.dedupe_key = 'reminder:' || cand.id || ':' || (cand.reminders_sent + 1)) returning 1)
  select count(*) into n from upd;
  return n;
end $$;

-- Reserva de envios con tope en ventana de 24 horas: los urgentes caben hasta el tope; los aplazables, solo hasta (tope - reserva)
create function placetaedu.claim_email_batch(max_n int, daily_limit int, reserve int)
returns table (id uuid, template text, priority smallint, user_id uuid, to_email text, display_name text, payload jsonb, attempts int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare usados int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if daily_limit < 1 or daily_limit > 2000 or reserve < 0 or reserve >= daily_limit or max_n < 1 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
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
  select u.id, u.template, u.priority, u.user_id, p.email, p.display_name, u.payload, u.attempts
    from upd u join placetaedu.profiles p on p.id = u.user_id order by u.priority, u.created_at;
end $$;
create function placetaedu.email_requeue_stuck() returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.email_outbox set status = 'queued', claimed_at = null, attempts = greatest(attempts - 1, 0) where status = 'sending' and claimed_at < now() - interval '15 minutes';
  get diagnostics n = row_count; return n;
end $$;
create function placetaedu.email_mark(eid uuid, st text, err text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if st not in ('sent', 'failed', 'retry') then raise exception 'Estado no valido' using errcode = 'P0001'; end if;
  update placetaedu.email_outbox set status = case st when 'retry' then 'queued' else st end, sent_at = case when st = 'sent' then now() end,
         claimed_at = case when st = 'retry' then null else claimed_at end,
         not_before = case when st = 'retry' then now() + least(attempts, 5) * interval '15 minutes' else not_before end, error = left(err, 300)
   where id = eid and status = 'sending';
end $$;
create function placetaedu.email_release(eid uuid, hasta timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.email_outbox set status = 'queued', claimed_at = null, attempts = greatest(attempts - 1, 0), not_before = hasta where id = eid and status = 'sending';
end $$;
create function placetaedu.email_set_reminders(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.profiles set email_reminders = activo where id = uid;
end $$;

-- Permisos y RLS
revoke all on placetaedu.module_grades, placetaedu.email_outbox from anon, edu_user;
revoke all on function placetaedu.queue_email(uuid, text, smallint, jsonb, text), placetaedu.touch_activity(), placetaedu.auto_module_grade(), placetaedu.on_module_grade(), placetaedu.on_certificate(),
  placetaedu.grade_of(uuid), placetaedu.issue_certificate(uuid), placetaedu.set_module_grade(uuid, uuid, numeric, text), placetaedu.enqueue_inactivity_reminders(int, int),
  placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(), placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean)
  from public, anon, edu_user;
grant execute on function placetaedu.set_module_grade(uuid, uuid, numeric, text), placetaedu.issue_certificate(uuid) to edu_user;   -- ambas comprueban el rol dentro
grant select on placetaedu.module_grades, placetaedu.email_outbox to edu_user;
grant update (email_reminders) on placetaedu.profiles to edu_user;
alter table placetaedu.module_grades enable row level security;
alter table placetaedu.email_outbox enable row level security;
create policy module_grades_select on placetaedu.module_grades for select to edu_user using (placetaedu.has_role('admin') or exists (
  select 1 from placetaedu.enrollments e where e.id = enrollment_id and (e.user_id = placetaedu.uid() or placetaedu.is_course_owner(e.course_id))));
create policy outbox_select_admin on placetaedu.email_outbox for select to edu_user using (placetaedu.has_role('admin'));
-- email_outbox: sin politicas de escritura; solo el servidor (edu_server) y las funciones anteriores.


-- ===== 0006_endurecimiento.sql
-- PlacetaEDU · endurecimiento de permisos y correccion de calificaciones.
-- ESTADO: aprobada (docs/decisions/0004), sin aplicar en Supabase; probada solo en PostgreSQL desechable.
-- Reversion: 0006_endurecimiento.down.sql.

-- 1. Nadie se pone su propia nota: el cliente solo puede marcar una unidad como hecha.
revoke insert, update on placetaedu.activity_progress from edu_user;
grant insert (user_id, activity_id) on placetaedu.activity_progress to edu_user;

create function placetaedu.set_activity_score(eid uuid, aid uuid, nota numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments;
begin
  select * into e from placetaedu.enrollments where id = eid and status in ('active', 'completed');
  if not found or not exists (select 1 from placetaedu.activities a where a.id = aid and a.course_id = e.course_id and a.graded) then
    raise exception 'Matricula o actividad no validas' using errcode = 'P0002'; end if;
  if not (placetaedu.is_course_owner(e.course_id) and placetaedu.is_active_user()) then perform placetaedu.require_admin(); end if;
  if e.user_id = placetaedu.uid() then raise exception 'No puedes calificarte' using errcode = '42501'; end if;
  if nota is null or nota not between 0 and 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  insert into placetaedu.activity_progress (user_id, activity_id, score) values (e.user_id, aid, nota)
  on conflict (user_id, activity_id) do update set score = excluded.score;
  perform placetaedu.write_audit('activity.score', 'enrollment', eid::text, jsonb_build_object('activity', aid, 'score', nota));
end $$;

-- 2. Grupos: el instructor no ve ni cambia la aportacion interna, ni mueve el grupo a otro curso.
revoke select, insert, update on placetaedu.groups from edu_user;
grant select (id, course_id, instructor_id, center_name, code_hash, max_seats, expires_at, created_at, center_logo_path) on placetaedu.groups to edu_user;
grant insert (course_id, instructor_id, center_name, code_hash, max_seats, expires_at, center_logo_path) on placetaedu.groups to edu_user;
grant update (center_name, code_hash, max_seats, expires_at, center_logo_path) on placetaedu.groups to edu_user;
create function placetaedu.admin_groups() returns setof placetaedu.groups
language plpgsql stable security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select * from placetaedu.groups order by created_at desc;
end $$;

-- 3. Cuentas suspendidas: las funciones SECURITY DEFINER se saltan RLS, asi que se comprueba al escribir.
create function placetaedu.block_suspended() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if placetaedu.uid() is not null and not placetaedu.is_active_user() and not placetaedu.has_role('admin') then
    raise exception 'Cuenta suspendida' using errcode = '42501'; end if;
  return new;
end $$;
create trigger suspended_enroll before insert on placetaedu.enrollments for each row execute function placetaedu.block_suspended();
create trigger suspended_attempt before insert or update on placetaedu.exam_attempts for each row execute function placetaedu.block_suspended();
create trigger suspended_answer before insert or update on placetaedu.exam_answers for each row execute function placetaedu.block_suspended();

-- 4. Un intento caducado sin entregar puntua lo respondido a tiempo (antes quedaba sin nota).
create function placetaedu.score_expired_attempt() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'expired' and new.score is null then
    select round(100.0 * count(*) / array_length(new.question_order, 1), 2) into new.score
      from placetaedu.exam_answers an join placetaedu.exam_answer_keys k on k.question_id = an.question_id and k.correct_option_id = an.option_id
     where an.attempt_id = new.id and an.answered_at <= new.deadline_at;
    new.submitted_at := coalesce(new.submitted_at, new.deadline_at);
  end if;
  return new;
end $$;
create trigger attempt_expired before update on placetaedu.exam_attempts for each row execute function placetaedu.score_expired_attempt();

-- 5. Notas minimas por actividad y por examen (documentadas en docs/CAMPUS.md y no aplicadas).
create or replace function placetaedu.grade_of(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from placetaedu.enrollments where id = eid),
  items as (
    select a.weight, p.score, a.min_score from e join placetaedu.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid'), x.min_score
      from e join placetaedu.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0), bool_and(score is not null),
         bool_and(score is not null) and bool_and(min_score is null or coalesce(score, 0) >= min_score) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id),
         (select c.passing_grade from e join placetaedu.courses c on c.id = e.course_id)
    from items;
$$;

-- 6. Sin nada evaluable, "passed" es nulo: antes se emitia el certificado.
create or replace function placetaedu.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e placetaedu.enrollments; g record; c placetaedu.courses; pr placetaedu.profiles; grp placetaedu.groups; cid uuid; intento int := 0;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then perform placetaedu.require_admin(); end if;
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

-- 7. Aforo: sin carreras entre canjes y sin contar matriculas canceladas.
create or replace function placetaedu.redeem_enrollment_code(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare g placetaedu.groups; c placetaedu.courses; eid uuid; seats int;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into g from placetaedu.groups
   where code_hash = encode(extensions.digest(upper(trim(code)), 'sha256'), 'hex')
     and (expires_at is null or expires_at > now())
   for update;                                           -- serializa los canjes del mismo grupo (aforo)
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  select * into c from placetaedu.courses where id = g.course_id and status = 'published';
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  if g.max_seats is not null then
    select count(*) into seats from placetaedu.enrollments where group_id = g.id and status <> 'cancelled';
    if seats >= g.max_seats then raise exception 'Grupo completo' using errcode = 'P0001'; end if;
  end if;
  insert into placetaedu.enrollments (course_id, group_id, user_id, status)
  values (c.id, g.id, placetaedu.uid(), 'active')
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

revoke all on function placetaedu.set_activity_score(uuid, uuid, numeric), placetaedu.admin_groups(), placetaedu.block_suspended(), placetaedu.score_expired_attempt()
  from public, anon, edu_user;
grant execute on function placetaedu.set_activity_score(uuid, uuid, numeric), placetaedu.admin_groups() to edu_user;   -- comprueban el rol dentro


-- ===== 0007_cuestionarios.sql
-- PlacetaEDU · cuestionarios corregidos en el servidor.
-- ESTADO: aprobada (docs/decisions/0004), sin aplicar en Supabase; probada solo en PostgreSQL desechable.
-- Las respuestas correctas nunca se entregan al navegador.
create table placetaedu.quiz_questions (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references placetaedu.activities (id) on delete cascade,
  position int not null check (position >= 0),
  prompt text not null check (char_length(prompt) between 3 and 500),
  options jsonb not null check (jsonb_typeof(options) = 'array'),     -- [{"id":"a","text":"..."}]
  unique (activity_id, position)
);
create table placetaedu.quiz_answer_keys (                                  -- NUNCA accesible desde el cliente
  question_id uuid primary key references placetaedu.quiz_questions (id) on delete cascade,
  correct_option_id text not null,
  explanation text not null default '' check (char_length(explanation) <= 600)
);
create table placetaedu.quiz_attempts (
  id bigint generated always as identity primary key,
  activity_id uuid not null references placetaedu.activities (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  passed boolean not null,
  at timestamptz not null default now()
);
create index on placetaedu.quiz_attempts (user_id, activity_id, at);

create function placetaedu.quiz_activity(aid uuid) returns placetaedu.activities
language plpgsql stable security definer set search_path = '' as $$
declare a placetaedu.activities;
begin
  select * into a from placetaedu.activities where id = aid and kind = 'quiz';
  if not found or placetaedu.uid() is null or not placetaedu.is_active_user() or not placetaedu.is_enrolled(a.course_id) then
    raise exception 'Cuestionario no disponible' using errcode = 'P0002'; end if;
  if (a.opens_at is not null and now() < a.opens_at) or (a.closes_at is not null and now() > a.closes_at) then
    raise exception 'Fuera de plazo' using errcode = 'P0001'; end if;
  return a;
end $$;

create function placetaedu.quiz_get(aid uuid) returns table (question_id uuid, prompt text, options jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform placetaedu.quiz_activity(aid);
  return query select q.id, q.prompt, q.options from placetaedu.quiz_questions q where q.activity_id = aid order by q.position;
end $$;

-- answers: {"<id de pregunta>": "<id de opcion>"}. Maximo 5 intentos en 24 horas. Se conserva la mejor nota.
-- La explicacion solo se devuelve de las preguntas acertadas, o de todas al aprobar.
create function placetaedu.quiz_submit(aid uuid, answers jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a placetaedu.activities; total int; ok int; nota numeric; minimo numeric; pasa boolean; usados int; detalle jsonb;
begin
  a := placetaedu.quiz_activity(aid);
  if answers is null or jsonb_typeof(answers) <> 'object' then raise exception 'Respuestas no validas' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended(placetaedu.uid()::text || aid::text, 0));
  select count(*) into usados from placetaedu.quiz_attempts where user_id = placetaedu.uid() and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 5 then raise exception 'Has agotado los 5 intentos de hoy. Repasa y vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  select count(*), count(*) filter (where answers ->> q.id::text = k.correct_option_id) into total, ok
    from placetaedu.quiz_questions q join placetaedu.quiz_answer_keys k on k.question_id = q.id where q.activity_id = aid;
  if total = 0 then raise exception 'El cuestionario no tiene preguntas' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.quiz_questions q where q.activity_id = aid and not answers ? q.id::text) then
    raise exception 'Responde todas las preguntas' using errcode = 'P0001'; end if;
  nota := round(100.0 * ok / total, 2);
  select coalesce(a.min_score, c.passing_grade) into minimo from placetaedu.courses c where c.id = a.course_id;
  pasa := nota >= minimo;
  insert into placetaedu.quiz_attempts (activity_id, user_id, score, passed) values (aid, placetaedu.uid(), nota, pasa);
  if pasa then
    insert into placetaedu.activity_progress (user_id, activity_id, score) values (placetaedu.uid(), aid, nota)
    on conflict (user_id, activity_id) do update set score = greatest(placetaedu.activity_progress.score, excluded.score);
  end if;
  select jsonb_agg(jsonb_build_object('question_id', q.id, 'correct', answers ->> q.id::text = k.correct_option_id,
           'explanation', case when pasa or answers ->> q.id::text = k.correct_option_id then k.explanation end) order by q.position) into detalle
    from placetaedu.quiz_questions q join placetaedu.quiz_answer_keys k on k.question_id = q.id where q.activity_id = aid;
  return jsonb_build_object('score', nota, 'minimum', minimo, 'passed', pasa, 'attempts_left', 4 - usados, 'results', detalle);
end $$;

-- Marcar como hecha a mano solo vale para unidades que no se evaluan: un cuestionario se completa aprobandolo.
create function placetaedu.is_self_completable(aid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from placetaedu.activities where id = aid and kind <> 'quiz' and not graded);
$$;
create policy progress_self_only on placetaedu.activity_progress as restrictive for insert to edu_user
  with check (placetaedu.is_self_completable(activity_id));

revoke all on placetaedu.quiz_questions, placetaedu.quiz_answer_keys, placetaedu.quiz_attempts from anon, edu_user;
revoke all on function placetaedu.quiz_activity(uuid), placetaedu.quiz_get(uuid), placetaedu.quiz_submit(uuid, jsonb), placetaedu.is_self_completable(uuid) from public, anon, edu_user;
grant execute on function placetaedu.quiz_get(uuid), placetaedu.quiz_submit(uuid, jsonb), placetaedu.is_self_completable(uuid) to edu_user;
grant select on placetaedu.quiz_attempts to edu_user;
alter table placetaedu.quiz_questions enable row level security;
alter table placetaedu.quiz_answer_keys enable row level security;
alter table placetaedu.quiz_attempts enable row level security;
create policy quiz_attempts_select_own on placetaedu.quiz_attempts for select to edu_user using (user_id = placetaedu.uid());


-- ===== 0008_instructor.sql
-- PlacetaEDU · panel de instructor: alumnado, actividades por calificar, intentos de examen y grupos con codigo.
-- ESTADO: aprobada (docs/decisions/0004), sin aplicar en Supabase; probada solo en PostgreSQL desechable.
-- Reversion: 0008_instructor.down.sql.

-- Alumnado de mis grupos y de mis cursos. Solo nombre y avance: ni correo ni DIP.
create function placetaedu.instructor_roster()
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
         gr.average, gr.passed, coalesce(c.owner_id = placetaedu.uid(), false)
    from placetaedu.enrollments e
    join placetaedu.courses c on c.id = e.course_id
    join placetaedu.profiles p on p.id = e.user_id
    left join placetaedu.groups g on g.id = e.group_id
    cross join lateral placetaedu.grade_of(e.id) gr
   where e.status in ('active', 'completed') and e.user_id <> placetaedu.uid() and (c.owner_id = placetaedu.uid() or g.instructor_id = placetaedu.uid())
   order by c.title, g.center_name, p.display_name;
end $$;

-- Grupo nuevo en un curso propio. El codigo se devuelve una sola vez; solo se guarda su huella.
create function placetaedu.create_group(cid uuid, centro text, plazas int default null) returns text
language plpgsql security definer set search_path = '' as $$
declare codigo text;
begin
  if placetaedu.uid() is null or not placetaedu.is_active_user() or not placetaedu.has_role('instructor') or not placetaedu.is_course_owner(cid) then
    raise exception 'Solo el instructor del curso' using errcode = '42501'; end if;
  centro := trim(coalesce(centro, ''));
  if char_length(centro) not between 2 and 160 or (plazas is not null and plazas not between 1 and 1000) then
    raise exception 'Centro o plazas no validos' using errcode = 'P0001'; end if;
  codigo := 'PE-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
  insert into placetaedu.groups (course_id, instructor_id, center_name, code_hash, max_seats)
  values (cid, placetaedu.uid(), centro, encode(extensions.digest(codigo, 'sha256'), 'hex'), plazas);
  return codigo;
end $$;

-- Correccion: exam_finish fallaba siempre (asignaba texto a una columna attempt_status) y ningun examen podia entregarse.
create or replace function placetaedu.exam_finish(aid uuid) returns numeric
language plpgsql security definer set search_path = '' as $$
declare a placetaedu.exam_attempts; ok int; nota numeric;
begin
  select * into a from placetaedu.exam_attempts where id = aid and user_id = placetaedu.uid() and status = 'in_progress';
  if not found then raise exception 'Intento no valido' using errcode = 'P0001'; end if;
  select count(*) into ok from placetaedu.exam_answers an join placetaedu.exam_answer_keys k on k.question_id = an.question_id and k.correct_option_id = an.option_id
   where an.attempt_id = aid and an.answered_at <= a.deadline_at;
  nota := round(100.0 * ok / array_length(a.question_order, 1), 2);
  update placetaedu.exam_attempts set submitted_at = now(), score = nota, status = (case when now() > a.deadline_at then 'expired' else 'submitted' end)::placetaedu.attempt_status where id = aid;
  return nota;
end $$;

revoke all on function placetaedu.instructor_roster(), placetaedu.create_group(uuid, text, int) from public, anon, edu_user;
grant execute on function placetaedu.instructor_roster(), placetaedu.create_group(uuid, text, int) to edu_user;   -- comprueban el rol dentro


-- ===== 0009_editor_examenes.sql
-- PlacetaEDU · el responsable de un curso (o administracion con MFA) crea o sustituye su examen final.
-- ESTADO: aprobada (docs/decisions/0005), sin aplicar en Supabase; probada solo en PostgreSQL desechable.
-- Reversion: 0009_editor_examenes.down.sql.

-- preguntas: [{"prompt":"...","options":["...","..."],"correct":0}]
create function placetaedu.save_exam(cid uuid, minutos int, por_intento int, intentos int, peso numeric, preguntas jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid; qid uuid; q jsonb; total int; n int; opciones jsonb;
begin
  if placetaedu.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  if not (placetaedu.is_course_owner(cid) and placetaedu.has_role('instructor') and placetaedu.is_active_user()) then perform placetaedu.require_admin(); end if;
  if preguntas is null or jsonb_typeof(preguntas) <> 'array' then raise exception 'Preguntas no validas' using errcode = 'P0001'; end if;
  total := jsonb_array_length(preguntas);
  if total not between 1 and 200 or por_intento is null or por_intento not between 1 and total
     or minutos is null or minutos not between 1 and 360 or intentos is null or intentos not between 1 and 10
     or peso is null or peso <= 0 or peso > 100 then
    raise exception 'Revisa la duracion, los intentos, el peso y el numero de preguntas' using errcode = 'P0001'; end if;
  perform 1 from placetaedu.courses where id = cid for update;
  if not found then raise exception 'Curso no encontrado' using errcode = 'P0002'; end if;
  select id into eid from placetaedu.exams where course_id = cid for update;
  if eid is not null and exists (select 1 from placetaedu.exam_attempts where exam_id = eid) then
    raise exception 'El examen ya tiene intentos y no se puede sustituir' using errcode = 'P0001'; end if;
  insert into placetaedu.exams (course_id, duration_minutes, question_count, max_attempts, weight)
  values (cid, minutos, por_intento, intentos, peso)
  on conflict (course_id) do update set duration_minutes = excluded.duration_minutes, question_count = excluded.question_count,
    max_attempts = excluded.max_attempts, weight = excluded.weight
  returning id into eid;
  delete from placetaedu.exam_questions where exam_id = eid;
  for q in select * from jsonb_array_elements(preguntas) loop
    if jsonb_typeof(q -> 'options') is distinct from 'array' or jsonb_typeof(q -> 'correct') is distinct from 'number'
       or char_length(trim(coalesce(q ->> 'prompt', ''))) not between 3 and 500 then
      raise exception 'Pregunta no valida' using errcode = 'P0001'; end if;
    n := jsonb_array_length(q -> 'options');
    if n not between 2 and 6 or (q ->> 'correct') !~ '^[0-5]$' or (q ->> 'correct')::int >= n
       or exists (select 1 from jsonb_array_elements_text(q -> 'options') t where char_length(trim(coalesce(t, ''))) not between 1 and 300) then
      raise exception 'Cada pregunta necesita de 2 a 6 opciones y una correcta' using errcode = 'P0001'; end if;
    select jsonb_agg(jsonb_build_object('id', chr(96 + i::int), 'text', trim(t)) order by i) into opciones
      from jsonb_array_elements_text(q -> 'options') with ordinality as o(t, i);
    insert into placetaedu.exam_questions (exam_id, prompt, options) values (eid, trim(q ->> 'prompt'), opciones) returning id into qid;
    insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values (qid, chr(97 + (q ->> 'correct')::int));
  end loop;
  perform placetaedu.write_audit('exam.save', 'course', cid::text, jsonb_build_object('preguntas', total));
  return eid;
end $$;
revoke all on function placetaedu.save_exam(uuid, int, int, int, numeric, jsonb) from public, anon, edu_user;
grant execute on function placetaedu.save_exam(uuid, int, int, int, numeric, jsonb) to edu_user;   -- comprueba el rol dentro


-- ===== 0010_correo.sql
-- PlacetaEDU · correccion de la cola de correo. ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0010_correo.down.sql.
-- 1) Tras volver a entrar, una nueva inactividad no generaba recordatorios (clave de duplicado repetida).
-- 2) Un recordatorio en cola se enviaba aunque la persona se hubiera dado de baja o hubiera vuelto a entrar.
-- 3) Dos ejecuciones simultaneas podian superar el tope diario.
-- create or replace conserva los permisos fijados en 0005.
create or replace function placetaedu.enqueue_inactivity_reminders(dias int default 10, maximo int default 3) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  with cand as (
    select e.id, e.user_id, e.reminders_sent, e.last_activity_at, c.title, c.slug,
           (select count(*) from placetaedu.activities a where a.course_id = e.course_id and a.required) as total,
           (select count(*) from placetaedu.activity_progress p join placetaedu.activities a on a.id = p.activity_id where a.course_id = e.course_id and a.required and p.user_id = e.user_id) as hechas,
           (select a.title from placetaedu.activities a left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
             where a.course_id = e.course_id and a.required and p.activity_id is null order by a.position limit 1) as siguiente,
           (select jsonb_build_object('titulo', a.title, 'fecha', to_char(coalesce(a.due_at, a.closes_at), 'YYYY-MM-DD')) from placetaedu.activities a
             where a.course_id = e.course_id and coalesce(a.due_at, a.closes_at) > now()
               and not exists (select 1 from placetaedu.activity_progress p where p.activity_id = a.id and p.user_id = e.user_id)
             order by coalesce(a.due_at, a.closes_at) limit 1) as plazo
      from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles pr on pr.id = e.user_id
     where e.status = 'active' and pr.status = 'active' and pr.email_reminders and pr.email is not null
       and e.last_activity_at <= now() - make_interval(days => dias)
       and coalesce(e.last_reminder_at, 'epoch'::timestamptz) <= now() - make_interval(days => dias)
       and e.reminders_sent < maximo),
  ins as (
    insert into placetaedu.email_outbox (user_id, template, priority, payload, dedupe_key)
    select user_id, 'recordatorio', 3, jsonb_build_object('curso', title, 'slug', slug, 'dias', dias, 'hechas', hechas, 'total', total, 'siguiente', siguiente, 'plazo', plazo),
           'reminder:' || id || ':' || (reminders_sent + 1) || ':' || extract(epoch from last_activity_at)::bigint from cand
    on conflict (dedupe_key) do nothing returning dedupe_key),
  upd as (
    update placetaedu.enrollments e set reminders_sent = e.reminders_sent + 1, last_reminder_at = now() from cand
     where e.id = cand.id and exists (select 1 from ins where ins.dedupe_key = 'reminder:' || cand.id || ':' || (cand.reminders_sent + 1) || ':' || extract(epoch from cand.last_activity_at)::bigint) returning 1)
  select count(*) into n from upd;
  return n;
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
  select u.id, u.template, u.priority, u.user_id, p.email, p.display_name, u.payload, u.attempts
    from upd u join placetaedu.profiles p on p.id = u.user_id order by u.priority, u.created_at;
end $$;
create or replace function placetaedu.email_set_reminders(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.profiles set email_reminders = activo where id = uid;
  if not activo then update placetaedu.email_outbox set status = 'cancelled' where user_id = uid and template = 'recordatorio' and status = 'queued'; end if;
end $$;


-- ===== 0011_acceso_propio.sql
-- PlacetaEDU · acceso propio sin Supabase Auth. ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0011_acceso_propio.down.sql.
-- Las cuentas viven en placetaedu.users. El servidor identifica a la persona (Google) y firma un token corto con "sub" = users.id,
-- por lo que placetaedu.uid() y las politicas RLS existentes siguen valiendo. auth.users deja de usarse.
create unique index users_email_unico on placetaedu.users (lower(email)) where google_sub is null and email is not null;
create table placetaedu.sessions (
  token_hash text primary key check (token_hash ~ '^[0-9a-f]{64}$'),   -- SHA-256: el token real solo esta en la cookie
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index on placetaedu.sessions (user_id);

create function placetaedu.handle_new_account() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into placetaedu.profiles (id, display_name, email)
  values (new.id, left(coalesce(nullif(trim(new.name), ''), nullif(split_part(new.email, '@', 1), ''), 'Estudiante'), 120), new.email);
  insert into placetaedu.user_roles (user_id, role) values (new.id, 'student');
  return new;
end $$;
create trigger on_account_created after insert on placetaedu.users for each row execute function placetaedu.handle_new_account();

-- Solo el servidor. El correo debe llegar ya verificado por el proveedor.
create function placetaedu.auth_google_login(sub text, mail text, nombre text, hash text, horas int) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if coalesce(sub, '') = '' or coalesce(mail, '') = '' or horas not between 1 and 720 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
  update placetaedu.users u set email = mail, last_login_at = now() where u.google_sub = sub returning u.id into uid;
  if uid is null then   -- cuenta anterior sin proveedor: se enlaza por correo una sola vez
    update placetaedu.users u set google_sub = sub, last_login_at = now() where u.google_sub is null and lower(u.email) = lower(mail) returning u.id into uid;
  end if;
  if uid is null then
    insert into placetaedu.users (google_sub, email, name, last_login_at) values (sub, mail, left(nombre, 120), now())
    on conflict (google_sub) do update set last_login_at = now() returning id into uid;
  end if;
  update placetaedu.profiles set email = mail where id = uid;
  delete from placetaedu.sessions where expires_at <= now();
  insert into placetaedu.sessions (token_hash, user_id, expires_at) values (hash, uid, now() + make_interval(hours => horas));
  return uid;
end $$;
create function placetaedu.auth_session(hash text) returns table (user_id uuid, email text, name text)
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select u.id, u.email, p.display_name from placetaedu.sessions s join placetaedu.users u on u.id = s.user_id join placetaedu.profiles p on p.id = u.id
    where s.token_hash = hash and s.expires_at > now();
end $$;
create function placetaedu.auth_logout(hash text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  delete from placetaedu.sessions where token_hash = hash;
end $$;

-- Ningun cliente lee ni escribe cuentas o sesiones.
alter table placetaedu.users enable row level security;
alter table placetaedu.sessions enable row level security;
revoke all on placetaedu.users, placetaedu.sessions from public, anon, edu_user;
revoke all on function placetaedu.handle_new_account(), placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text) from public, anon, edu_user;
grant execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text) to edu_server;

-- Registro: datos que la persona facilita la primera vez. Tabla aparte: solo la ven ella y administracion.
-- El DIP (profiles.dip) no se pide aqui: se vinculara mas adelante tras verificarlo con PlacetaID.
create table placetaedu.registrations (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  first_name text not null check (char_length(first_name) between 1 and 60),
  last_name text not null check (char_length(last_name) between 1 and 59),
  birth_date date not null,
  terms_accepted_at timestamptz not null default now()
);
create function placetaedu.complete_registration(nombre text, apellidos text, nacimiento date, acepta boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare uid uuid := placetaedu.uid(); n text := regexp_replace(trim(coalesce(nombre, '')), '\s+', ' ', 'g'); a text := regexp_replace(trim(coalesce(apellidos, '')), '\s+', ' ', 'g');
begin
  if uid is null or not exists (select 1 from placetaedu.users where id = uid) then raise exception 'No autenticado' using errcode = '28000'; end if;
  if char_length(n) not between 1 and 60 or char_length(a) not between 1 and 59 or (n || a) ~ '[<>[:cntrl:]]' then raise exception 'Revisa el nombre y los apellidos' using errcode = 'P0001'; end if;
  if nacimiento is null or nacimiento < date '1900-01-01' or nacimiento > current_date then raise exception 'Revisa la fecha de nacimiento' using errcode = 'P0001'; end if;
  -- Menores de 14 anos: requieren consentimiento de quien ejerce la tutela, que aun no esta implementado (revision legal pendiente).
  if nacimiento > (current_date - interval '14 years')::date then raise exception 'Todavía no podemos registrar a menores de 14 años' using errcode = 'P0001'; end if;
  if acepta is not true then raise exception 'Debes aceptar las condiciones y la política de privacidad' using errcode = 'P0001'; end if;
  insert into placetaedu.registrations (user_id, first_name, last_name, birth_date) values (uid, n, a, nacimiento) on conflict do nothing;
  if not found then raise exception 'Ya estás registrado' using errcode = 'P0001'; end if;
  update placetaedu.profiles set display_name = n || ' ' || a where id = uid;
end $$;
create function placetaedu.require_registration() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.user_id = placetaedu.uid() and not exists (select 1 from placetaedu.registrations where user_id = new.user_id) then
    raise exception 'Completa tu registro antes de apuntarte' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger enrollment_registration before insert on placetaedu.enrollments for each row execute function placetaedu.require_registration();
alter table placetaedu.registrations enable row level security;
revoke all on placetaedu.registrations from public, anon, edu_user;
grant select on placetaedu.registrations to edu_user;
create policy registrations_select on placetaedu.registrations for select to edu_user using (user_id = placetaedu.uid() or placetaedu.has_role('admin'));
revoke all on function placetaedu.complete_registration(text, text, date, boolean), placetaedu.require_registration() from public, anon, edu_user;
grant execute on function placetaedu.complete_registration(text, text, date, boolean) to edu_user;


-- ===== 0012_admin_mfa.sql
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


-- ===== 0013_centros.sql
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


-- ===== 0014_postbecas.sql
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


-- ===== 0015_fondos_curso.sql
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


-- ===== 0016_postbeca_modulos.sql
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



-- ===== 0017_asignacion_postbeca.sql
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


-- ===== 0018_vouchers_postbeca.sql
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


-- ===== 0019_autopago_postbeca.sql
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


-- ===== 0020_liquidacion_viernes.sql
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


-- ===== 0021_cisco_incluido.sql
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


-- ===== 0022_responsable.sql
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


-- ===== 0023_pagos_automaticos.sql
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


-- ===== 0024_avisos_correo.sql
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


-- ===== 0025_correos.sql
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


-- ===== 0026_cuenta_joven.sql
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


-- ===== 0027_cursos_ia.sql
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


-- ===== 0028_curso_excel.sql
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
   where c.modality = 'open' and c.status = 'published'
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

-- 2. Laboratorios corregidos por el servidor a partir de un archivo .xlsx (content.autocorreccion).
create table placetaedu.lab_xlsx_attempts (
  id bigint generated always as identity primary key,
  activity_id uuid not null references placetaedu.activities (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  passed boolean not null,
  detail jsonb not null default '[]'::jsonb check (jsonb_typeof(detail) = 'array'),
  file_sha256 text not null check (file_sha256 ~ '^[0-9a-f]{64}$'),
  copia boolean not null default false,   -- el mismo archivo ya lo entrego otra persona: no cuenta y se revisa
  at timestamptz not null default now()
);
create index on placetaedu.lab_xlsx_attempts (user_id, activity_id, at);
create index on placetaedu.lab_xlsx_attempts (activity_id, file_sha256);
alter table placetaedu.lab_xlsx_attempts enable row level security;
revoke all on placetaedu.lab_xlsx_attempts from anon, edu_user;
grant select on placetaedu.lab_xlsx_attempts to edu_user;
create policy lab_xlsx_attempts_select_own on placetaedu.lab_xlsx_attempts for select to edu_user
  using (user_id = placetaedu.uid() or placetaedu.has_role('admin') or exists (select 1 from placetaedu.activities a where a.id = activity_id and placetaedu.is_course_owner(a.course_id)));

-- Comprueba que quien entrega (por el hash de su sesion) esta matriculado y que la actividad se corrige sola.
-- Devuelve el tipo de correccion (por ejemplo, LAB-EXC-01). Maximo 20 entregas en 24 horas.
create function placetaedu.lab_xlsx_contexto(hash text, aid uuid) returns text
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
  select count(*) into usados from placetaedu.lab_xlsx_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;

-- Guarda la entrega corregida por la API. Se conserva la mejor nota; con la minima, la unidad queda completada.
create function placetaedu.lab_xlsx_registra(hash text, aid uuid, nota numeric, detalle jsonb, sha text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a placetaedu.activities; minimo numeric; pasa boolean; copia boolean;
begin
  perform placetaedu.lab_xlsx_contexto(hash, aid);
  uid := placetaedu.session_user_id(hash);
  if nota is null or nota < 0 or nota > 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  select * into a from placetaedu.activities where id = aid;
  select coalesce(a.min_score, c.passing_grade) into minimo from placetaedu.courses c where c.id = a.course_id;
  perform pg_advisory_xact_lock(hashtextextended('lab:' || uid::text || aid::text, 0));
  copia := exists (select 1 from placetaedu.lab_xlsx_attempts t where t.activity_id = aid and t.file_sha256 = sha and t.user_id <> uid);
  pasa := not copia and nota >= minimo;
  insert into placetaedu.lab_xlsx_attempts (activity_id, user_id, score, passed, detail, file_sha256, copia) values (aid, uid, round(nota, 2), pasa, coalesce(detalle, '[]'::jsonb), sha, copia);
  if pasa then
    insert into placetaedu.activity_progress (user_id, activity_id, score) values (uid, aid, round(nota, 2))
    on conflict (user_id, activity_id) do update set score = greatest(placetaedu.activity_progress.score, excluded.score);
  end if;
  if copia then perform placetaedu.write_audit('lab.copia', 'activity', aid::text, jsonb_build_object('user', uid, 'sha256', sha)); end if;
  return jsonb_build_object('score', round(nota, 2), 'minimum', minimo, 'passed', pasa, 'copia', copia);
end $$;
revoke all on function placetaedu.lab_xlsx_contexto(text, uuid), placetaedu.lab_xlsx_registra(text, uuid, numeric, jsonb, text) from public, anon, edu_user;
grant execute on function placetaedu.lab_xlsx_contexto(text, uuid), placetaedu.lab_xlsx_registra(text, uuid, numeric, jsonb, text) to edu_server;

-- 3. Retirada de los cursos anteriores del catalogo (archivados: siguen sus matriculas, notas y certificados).
update placetaedu.courses set status = 'archived'
 where owner_id is null and slug in ('fundamentos-de-redes', 'ciberseguridad-esencial', 'python-esencial', 'primeros-pasos-con-ia', 'ofimatica-para-el-dia-a-dia',
   'seguridad-digital-basica', 'introduccion-a-la-programacion', 'competencia-digital-para-el-empleo', 'primer-empleo-digital', 'marca-personal-online', 'emprendimiento-digital');


-- ===== seed.sql
-- Generado por scripts/gen-seed.mjs desde src/data/courses.json. No editar a mano.
-- Cursos de la plataforma (sin propietario). Se aplica despues de las migraciones.
insert into placetaedu.courses
  (slug, title, summary, description, modality, status, hours, audience, tone, glyph, objectives, syllabus, passing_grade, progress_mode, tipo, postbeca_prevista)
values
('presupuestos-excel', 'Cómo crear presupuestos en Excel', 'Microcurso práctico: organiza ingresos y gastos, calcula con fórmulas y entrega un presupuesto que se corrige automáticamente.', 'Aprende a crear, organizar, calcular y presentar presupuestos con una hoja de cálculo: fórmulas, operaciones, tablas de ingresos y gastos, saldo y porcentaje de gasto. Terminas con el laboratorio LAB-EXC-01, el presupuesto de un evento ficticio que la plataforma corrige al subirlo comprobando las fórmulas, no solo las cifras. Funciona con Microsoft Excel o con LibreOffice Calc.', 'open'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 3, 'public'::placetaedu.course_audience, 'b', 'sheet', '["Identificar los elementos principales de una hoja de cálculo","Introducir, organizar y dar formato a datos","Aplicar fórmulas y operaciones matemáticas","Crear tablas de ingresos y gastos","Calcular presupuestos, saldos y desviaciones","Elaborar un presupuesto completo y comprensible"]'::jsonb, '[{"title":"Introducción a las hojas de cálculo","units":[{"title":"Qué es una hoja de cálculo","kind":"Teoría"},{"title":"Crear, organizar y dar formato","kind":"Teoría"},{"title":"Ejercicio 1: identifica los elementos","kind":"Cuestionario"},{"title":"Actividad: completa tu primer presupuesto","kind":"Laboratorio"}]},{"title":"Fórmulas y operaciones","units":[{"title":"Fórmulas y operaciones básicas","kind":"Teoría"},{"title":"Funciones y referencias","kind":"Teoría"},{"title":"Ejercicios 2, 3 y 4","kind":"Cuestionario"}]},{"title":"Tablas de ingresos y gastos","units":[{"title":"Qué es un presupuesto","kind":"Teoría"},{"title":"Estructura de un presupuesto","kind":"Imágenes"},{"title":"Ejercicios 5 y 6","kind":"Cuestionario"}]},{"title":"Práctica final","units":[{"title":"Caso práctico: jornada deportiva","kind":"Teoría"},{"title":"LAB-EXC-01: presupuesto de un evento","kind":"Laboratorio"},{"title":"Test final","kind":"Cuestionario"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'microcurso', 100),
('fundamentos-de-redes', 'Fundamentos de redes', 'Entiende cómo se conectan los dispositivos e internet y monta tu primera red en un laboratorio práctico.', 'Un recorrido por los conceptos esenciales de las redes de ordenadores: cómo viaja la información, cómo se direccionan los equipos y qué servicios hacen posible internet. Incluye laboratorios con Packet Tracer y se prepara con Cisco Networking Academy.', 'cisco'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 40, 'public'::placetaedu.course_audience, 'c', 'network', '["Explicar cómo se comunican los dispositivos en una red","Configurar direcciones IP y comprobar la conectividad","Montar y probar una red local sencilla"]'::jsonb, '[{"title":"Introducción a las redes","units":[{"title":"Qué es una red","kind":"Teoría"},{"title":"Cómo viaja un mensaje","kind":"Vídeo"},{"title":"Topologías de red","kind":"Imágenes"},{"title":"Conceptos básicos","kind":"Cuestionario"}]},{"title":"Direccionamiento","units":[{"title":"Direcciones IP","kind":"Teoría"},{"title":"Tu primera red en Packet Tracer","kind":"Laboratorio"},{"title":"Direccionamiento","kind":"Cuestionario"}]},{"title":"Servicios de red","units":[{"title":"DNS y DHCP","kind":"Teoría"},{"title":"Cómo funciona DNS","kind":"Vídeo"}]}]'::jsonb, 60, 'units', null, null),
('ciberseguridad-esencial', 'Ciberseguridad esencial', 'Protege cuentas, dispositivos y datos. Aprende a detectar amenazas habituales y a responder con criterio.', 'Una introducción práctica a la seguridad informática: tipos de amenazas, buenas prácticas de protección de cuentas y dispositivos y primeros pasos para responder a un incidente. Se prepara con Cisco Networking Academy.', 'cisco'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 30, 'public'::placetaedu.course_audience, 'c', 'shield', '["Reconocer las amenazas y ataques más comunes","Proteger cuentas, contraseñas y dispositivos","Aplicar medidas básicas ante un incidente"]'::jsonb, '[{"title":"Amenazas y riesgos","units":[{"title":"El panorama de la ciberseguridad","kind":"Teoría"},{"title":"Tipos de ataques","kind":"Vídeo"},{"title":"Ingeniería social","kind":"Imágenes"},{"title":"Identifica la amenaza","kind":"Cuestionario"}]},{"title":"Protección","units":[{"title":"Contraseñas y doble factor","kind":"Teoría"},{"title":"Seguridad del dispositivo","kind":"Laboratorio"},{"title":"Protección de datos","kind":"Cuestionario"}]},{"title":"Respuesta","units":[{"title":"Qué hacer ante un incidente","kind":"Teoría"},{"title":"Simulacro de incidente","kind":"Laboratorio"}]}]'::jsonb, 60, 'units', null, null),
('python-esencial', 'Python esencial', 'Aprende a programar desde cero con Python: variables, decisiones, bucles y funciones con ejercicios guiados.', 'Un primer curso de programación con Python pensado para empezar desde cero. Cada unidad combina explicación y práctica con ejercicios guiados. Se prepara con Cisco Networking Academy.', 'cisco'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 35, 'public'::placetaedu.course_audience, 'c', 'terminal', '["Escribir programas sencillos en Python","Usar decisiones, bucles y funciones","Depurar errores habituales"]'::jsonb, '[{"title":"Primeros pasos","units":[{"title":"Qué es programar","kind":"Teoría"},{"title":"Tu primer programa","kind":"Laboratorio"},{"title":"Variables y tipos","kind":"Cuestionario"}]},{"title":"Control del flujo","units":[{"title":"Decisiones","kind":"Teoría"},{"title":"Bucles","kind":"Vídeo"},{"title":"Ejercicios de bucles","kind":"Laboratorio"}]},{"title":"Funciones","units":[{"title":"Definir funciones","kind":"Teoría"},{"title":"Mini proyecto","kind":"Laboratorio"},{"title":"Repaso","kind":"Cuestionario"}]}]'::jsonb, 60, 'units', null, null),
('primeros-pasos-con-ia', 'Primeros pasos con IA', 'Qué es la inteligencia artificial, cómo usarla en tu día a día y cómo comprobar lo que te responde.', 'Un curso breve y gratuito para entender qué hace y qué no hace la inteligencia artificial, usarla con criterio en estudios y trabajo y contrastar sus respuestas.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 8, 'public'::placetaedu.course_audience, 'a', 'spark', '["Entender qué es y cómo funciona la IA generativa","Formular peticiones claras y útiles","Verificar la información y proteger tus datos"]'::jsonb, '[{"title":"Qué es la IA","units":[{"title":"Conceptos básicos","kind":"Teoría"},{"title":"Ejemplos del día a día","kind":"Vídeo"}]},{"title":"Usarla bien","units":[{"title":"Cómo pedir las cosas","kind":"Teoría"},{"title":"Practica con ejemplos","kind":"Laboratorio"},{"title":"Usar la IA con criterio","kind":"Cuestionario"}]},{"title":"Riesgos","units":[{"title":"Errores, sesgos y privacidad","kind":"Teoría"},{"title":"Comprueba lo aprendido","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null),
('ofimatica-para-el-dia-a-dia', 'Ofimática para el día a día', 'Documentos, hojas de cálculo y presentaciones para estudiar, trabajar y gestionar tus trámites.', 'Aprende a crear y dar formato a documentos, organizar datos en hojas de cálculo y preparar presentaciones claras. Curso gratuito y abierto.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 12, 'public'::placetaedu.course_audience, 'b', 'doc', '["Crear documentos bien estructurados","Organizar y calcular datos en una hoja de cálculo","Preparar una presentación clara"]'::jsonb, '[{"title":"Documentos","units":[{"title":"Estructura y formato","kind":"Teoría"},{"title":"Prácticas con textos","kind":"Laboratorio"}]},{"title":"Hojas de cálculo","units":[{"title":"Celdas y fórmulas","kind":"Teoría"},{"title":"Tu primera hoja","kind":"Laboratorio"},{"title":"Repaso","kind":"Cuestionario"}]},{"title":"Presentaciones","units":[{"title":"Diseño de diapositivas","kind":"Imágenes"},{"title":"Presenta con claridad","kind":"Vídeo"}]}]'::jsonb, 50, 'percent', null, null),
('seguridad-digital-basica', 'Seguridad digital básica', 'Contraseñas, privacidad y estafas en línea: hábitos sencillos que te protegen desde hoy.', 'Un curso corto y gratuito con hábitos sencillos para proteger tus cuentas, tu privacidad y tu dinero frente a las estafas más frecuentes en internet.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 6, 'public'::placetaedu.course_audience, 'd', 'lock', '["Crear y gestionar contraseñas seguras","Detectar mensajes y webs fraudulentas","Configurar la privacidad de tus cuentas"]'::jsonb, '[{"title":"Cuentas seguras","units":[{"title":"Contraseñas y gestores","kind":"Teoría"},{"title":"Doble verificación","kind":"Vídeo"}]},{"title":"Estafas en línea","units":[{"title":"Phishing y fraudes","kind":"Imágenes"},{"title":"Detecta el fraude","kind":"Cuestionario"}]},{"title":"Privacidad","units":[{"title":"Ajustes de privacidad","kind":"Laboratorio"},{"title":"Repaso final","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null),
('introduccion-a-la-programacion', 'Introducción a la programación', 'Lógica, variables y bucles con ejercicios guiados. Un curso para tu grupo con acompañamiento del instructor.', 'Un curso para grupos de centros con convenio: pensamiento lógico, variables, condiciones y bucles con ejercicios guiados y acompañamiento de un instructor.', 'convenio'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 30, 'public'::placetaedu.course_audience, 'b', 'code', '["Pensar un problema paso a paso","Usar variables, condiciones y bucles","Resolver ejercicios de forma autónoma"]'::jsonb, '[{"title":"Lógica","units":[{"title":"Pensamiento computacional","kind":"Teoría"},{"title":"Algoritmos con lápiz y papel","kind":"Imágenes"},{"title":"Repaso","kind":"Cuestionario"}]},{"title":"Primeros programas","units":[{"title":"Variables","kind":"Teoría"},{"title":"Condiciones","kind":"Vídeo"},{"title":"Ejercicio de bucles","kind":"Laboratorio"}]},{"title":"Proyecto","units":[{"title":"Mini proyecto","kind":"Laboratorio"},{"title":"Presentación del proyecto","kind":"Teoría"}]}]'::jsonb, 50, 'units', null, null),
('competencia-digital-para-el-empleo', 'Competencia digital para el empleo', 'Herramientas, comunicación y búsqueda de oportunidades en entornos digitales reales.', 'Un curso para grupos de centros con convenio que trabaja las competencias digitales útiles en el empleo: herramientas colaborativas, comunicación profesional y búsqueda de oportunidades.', 'convenio'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 20, 'public'::placetaedu.course_audience, 'a', 'screen', '["Usar herramientas digitales de trabajo colaborativo","Comunicarte con claridad en entornos profesionales","Buscar y gestionar oportunidades en línea"]'::jsonb, '[{"title":"Trabajo digital","units":[{"title":"Herramientas colaborativas","kind":"Teoría"},{"title":"Organiza tu trabajo","kind":"Laboratorio"}]},{"title":"Comunicación","units":[{"title":"Correo y mensajería profesional","kind":"Teoría"},{"title":"Videollamadas eficaces","kind":"Vídeo"},{"title":"Repaso","kind":"Cuestionario"}]},{"title":"Oportunidades","units":[{"title":"Perfil profesional en línea","kind":"Imágenes"},{"title":"Búsqueda de empleo","kind":"Teoría"},{"title":"Tu plan de acción","kind":"Laboratorio"}]}]'::jsonb, 50, 'units', null, null),
('primer-empleo-digital', 'Primer empleo digital', 'Prepara tu primera búsqueda de empleo: currículum, entrevista y presencia profesional en línea.', 'Curso exclusivo para la comunidad de Placeta Joven. Te ayuda a preparar tu currículum, afrontar una entrevista y cuidar tu presencia profesional en internet.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 10, 'placeta_joven'::placetaedu.course_audience, 'a', 'briefcase', '["Redactar un currículum claro","Preparar una entrevista de trabajo","Cuidar tu imagen profesional en línea"]'::jsonb, '[{"title":"Tu candidatura","units":[{"title":"El currículum","kind":"Teoría"},{"title":"Tu carta de presentación","kind":"Laboratorio"}]},{"title":"La entrevista","units":[{"title":"Cómo prepararla","kind":"Vídeo"},{"title":"Simulacro","kind":"Laboratorio"},{"title":"Repaso","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null),
('marca-personal-online', 'Marca personal en línea', 'Construye una presencia digital coherente y segura para estudiar, trabajar y emprender.', 'Curso exclusivo para la comunidad de Placeta Joven sobre cómo construir una presencia digital coherente, segura y alineada con tus objetivos.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 8, 'placeta_joven'::placetaedu.course_audience, 'b', 'megaphone', '["Definir qué quieres comunicar","Crear perfiles coherentes","Gestionar tu privacidad y reputación"]'::jsonb, '[{"title":"Qué quieres comunicar","units":[{"title":"Define tu mensaje","kind":"Teoría"},{"title":"Tu propuesta","kind":"Laboratorio"}]},{"title":"Presencia y seguridad","units":[{"title":"Perfiles y portfolio","kind":"Imágenes"},{"title":"Privacidad y reputación","kind":"Teoría"},{"title":"Repaso","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null),
('emprendimiento-digital', 'Emprendimiento digital', 'De la idea al plan: valida una propuesta, organiza tus recursos y da tus primeros pasos.', 'Curso exclusivo para la comunidad de Placeta Joven para convertir una idea en un plan sencillo: propuesta de valor, recursos y primeros pasos.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 12, 'placeta_joven'::placetaedu.course_audience, 'd', 'rocket', '["Formular y validar una idea","Organizar recursos y tareas","Elaborar un plan de primeros pasos"]'::jsonb, '[{"title":"La idea","units":[{"title":"Propuesta de valor","kind":"Teoría"},{"title":"Valida tu idea","kind":"Laboratorio"}]},{"title":"El plan","units":[{"title":"Recursos y tareas","kind":"Teoría"},{"title":"Plan de primeros pasos","kind":"Laboratorio"},{"title":"Repaso","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null)
on conflict (slug) do update set
  title = excluded.title, summary = excluded.summary, description = excluded.description, modality = excluded.modality, hours = excluded.hours,
  audience = excluded.audience, tone = excluded.tone, glyph = excluded.glyph, objectives = excluded.objectives, syllabus = excluded.syllabus,
  passing_grade = excluded.passing_grade, progress_mode = excluded.progress_mode,
  tipo = coalesce(excluded.tipo, placetaedu.courses.tipo), postbeca_prevista = coalesce(excluded.postbeca_prevista, placetaedu.courses.postbeca_prevista);


-- ===== seed-contenidos.sql
-- Generado por scripts/gen-contenidos.mjs. No editar a mano. Se aplica despues de seed.sql.
-- BORRADOR DIDACTICO: requiere revision pedagogica antes de publicarse.

insert into placetaedu.modules (id, course_id, position, title) values ('443c890e-6f39-55ae-8a03-b845a9d3d359', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), 0, 'Trabajo digital') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('80975dcf-6709-51f9-8093-9be0789b58d1', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '443c890e-6f39-55ae-8a03-b845a9d3d359', 0, 'theory', 'Herramientas colaborativas', '{"bloques":[{"p":"Los servicios en la nube permiten trabajar sobre archivos compartidos desde distintos equipos."},{"ul":["Usa nombres de archivo claros.","Comparte solo con quien lo necesite.","Elige entre permiso de lectura, comentario o edición.","Revisa el historial de versiones antes de sobrescribir."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d0e06627-18a5-58ba-8e1a-1f1a80688c8e', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '443c890e-6f39-55ae-8a03-b845a9d3d359', 1, 'lab', 'Organiza tu trabajo', '{"bloques":[{"p":"Practica con documentos ficticios."},{"ul":["Crea una carpeta con una estructura sencilla.","Comparte un documento con permiso de comentario.","Responde a un comentario.","Retira el acceso al terminar."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('852a0a4e-f41d-57b6-8cf4-59de9a05b35e', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), 1, 'Comunicación') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('37e130be-9cb7-5eee-828f-80e203badcfd', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '852a0a4e-f41d-57b6-8cf4-59de9a05b35e', 2, 'theory', 'Correo y mensajería profesional', '{"bloques":[{"p":"Un mensaje profesional es claro, breve y respetuoso."},{"ul":["Asunto concreto.","Saludo y motivo en las primeras líneas.","Qué necesitas y para cuándo.","Despedida y nombre.","Revisa destinatarios y adjuntos antes de enviar."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('631be056-f354-5e8a-8cae-3e115f920446', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '852a0a4e-f41d-57b6-8cf4-59de9a05b35e', 3, 'video', 'Videollamadas eficaces', '{"bloques":[{"p":"Una reunión funciona mejor cuando se prepara."},{"ul":["Prueba audio y conexión antes.","Silencia el micrófono cuando no hables.","Pide permiso antes de grabar.","Cierra con acuerdos y responsables."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('e81f9dca-2047-57f1-8d35-9cb37ea5c68a', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '852a0a4e-f41d-57b6-8cf4-59de9a05b35e', 4, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3f466c51-10bc-529b-8487-558b3d11c4ac', 'e81f9dca-2047-57f1-8d35-9cb37ea5c68a', 0, 'Alguien solo debe leer un documento. ¿Qué permiso das?', '[{"id":"a","text":"Lectura"},{"id":"b","text":"Edición"},{"id":"c","text":"Propiedad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3f466c51-10bc-529b-8487-558b3d11c4ac', 'a', 'Concede el mínimo necesario.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9a6fc18f-3099-5b05-8b8b-ba888fb17e0b', 'e81f9dca-2047-57f1-8d35-9cb37ea5c68a', 1, '¿Qué asunto de correo es mejor?', '[{"id":"a","text":"Hola"},{"id":"b","text":"Solicitud de tutoría sobre el proyecto"},{"id":"c","text":"Urgente!!!"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9a6fc18f-3099-5b05-8b8b-ba888fb17e0b', 'b', 'Dice de qué trata el mensaje.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7cfd1b6d-aaac-5a87-8c88-08f201f40534', 'e81f9dca-2047-57f1-8d35-9cb37ea5c68a', 2, '¿Qué haces antes de grabar una reunión?', '[{"id":"a","text":"Pedir permiso e informar"},{"id":"b","text":"Nada"},{"id":"c","text":"Apagar la cámara de otros"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7cfd1b6d-aaac-5a87-8c88-08f201f40534', 'a', 'Las personas deben saberlo y consentir cuando corresponda.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('82961e5d-8434-5eea-861c-aca7ed854840', 'e81f9dca-2047-57f1-8d35-9cb37ea5c68a', 3, 'Una oferta pide pagar para ser contratado. ¿Qué indica?', '[{"id":"a","text":"Posible fraude"},{"id":"b","text":"Una gran empresa"},{"id":"c","text":"Mayor sueldo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('82961e5d-8434-5eea-861c-aca7ed854840', 'a', 'Es una señal de alarma habitual.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('50444611-1c56-58d5-8f56-625e720a0d2a', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), 2, 'Oportunidades') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('a5fc64da-77e5-5df9-87eb-61ead572e992', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '50444611-1c56-58d5-8f56-625e720a0d2a', 5, 'image', 'Perfil profesional en línea', '{"bloques":[{"p":"Un perfil profesional resume lo que sabes hacer."},{"ul":["Titular claro.","Formación y experiencia reales.","Ejemplos de trabajos que puedas publicar.","Revisa qué datos son visibles."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('2c57d4b2-b774-5d86-8f62-b35289aec2ee', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '50444611-1c56-58d5-8f56-625e720a0d2a', 6, 'theory', 'Búsqueda de empleo', '{"bloques":[{"p":"Combina varias vías para encontrar oportunidades."},{"ul":["Servicios públicos de empleo.","Webs oficiales de las empresas.","Portales de empleo reconocidos.","Centro educativo y contactos."]},{"p":"Desconfía de ofertas que pidan dinero por adelantado o datos bancarios antes de contratarte."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('ae5301c7-82a7-5391-8e3d-260fc388ee65', (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo'), '50444611-1c56-58d5-8f56-625e720a0d2a', 7, 'lab', 'Tu plan de acción', '{"bloques":[{"p":"Prepara un plan para las próximas dos semanas."},{"ul":["El puesto o sector que te interesa.","Dónde vas a buscar.","Cuántas candidaturas adaptarás.","Cuándo revisarás los resultados."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('a587e371-17f9-5f26-8ed7-060a494b5997', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 0, 'La idea') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('5392d1d8-be37-597c-8974-1f6f739cbaf5', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 'a587e371-17f9-5f26-8ed7-060a494b5997', 0, 'theory', 'Propuesta de valor', '{"bloques":[{"p":"Una propuesta de valor explica qué problema resuelves, a quién y por qué tu solución ayuda."},{"ul":["Describe a la persona usuaria.","Describe su problema.","Explica tu solución en una frase.","Compárala con lo que usa hoy."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('5f4a8f91-46fe-5c3e-8ee9-a81c7d8a3071', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 'a587e371-17f9-5f26-8ed7-060a494b5997', 1, 'lab', 'Valida tu idea', '{"bloques":[{"p":"Comprueba tus suposiciones antes de invertir."},{"ul":["Escribe qué tendría que ser cierto.","Pregunta a varias personas por experiencias reales.","Prueba una versión sencilla.","Anota también lo que contradiga tu idea."]},{"p":"Pide consentimiento y recoge solo los datos necesarios."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('c06667ce-04cb-5b6a-8290-7c50c499ca39', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 1, 'El plan') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d46f7d7b-ef8e-5ef5-87fb-1923592d4f85', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 'c06667ce-04cb-5b6a-8290-7c50c499ca39', 2, 'theory', 'Recursos y tareas', '{"bloques":[{"p":"Un plan convierte la idea en acciones."},{"ul":["Lista tareas pequeñas.","Asigna responsable y fecha.","Anota recursos y costes estimados.","Identifica riesgos."]},{"p":"Antes de iniciar una actividad económica, consulta las obligaciones legales y fiscales en fuentes oficiales."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('8b7611c2-4d12-5bb2-8b12-1d806fdcb047', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 'c06667ce-04cb-5b6a-8290-7c50c499ca39', 3, 'lab', 'Plan de primeros pasos', '{"bloques":[{"p":"Prepara un plan de cuatro semanas para tu idea ficticia o real."},{"ul":["Un objetivo medible.","Tareas por semana.","Cómo sabrás si funciona.","Cuándo decidirás seguir, cambiar o parar."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('9e9dc7d0-0aa1-563d-8ba7-f5d71eeea725', (select id from placetaedu.courses where slug = 'emprendimiento-digital'), 'c06667ce-04cb-5b6a-8290-7c50c499ca39', 4, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('29771b92-2cf6-556f-8d69-429323ea89b2', '9e9dc7d0-0aa1-563d-8ba7-f5d71eeea725', 0, '¿Qué explica una propuesta de valor?', '[{"id":"a","text":"Qué problema resuelves y para quién"},{"id":"b","text":"El color del logotipo"},{"id":"c","text":"La contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('29771b92-2cf6-556f-8d69-429323ea89b2', 'a', 'Es el centro de la idea.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('57398281-55ca-52f3-87d9-9847ae3c3df1', '9e9dc7d0-0aa1-563d-8ba7-f5d71eeea725', 1, '¿Cuál es una buena forma de validar?', '[{"id":"a","text":"Probar una versión sencilla con personas usuarias"},{"id":"b","text":"Gastar todo el presupuesto primero"},{"id":"c","text":"No preguntar"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('57398281-55ca-52f3-87d9-9847ae3c3df1', 'a', 'Permite aprender con poco coste.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7227723f-3e82-5527-8b08-e4d4cd5cb451', '9e9dc7d0-0aa1-563d-8ba7-f5d71eeea725', 2, '¿Qué necesita una tarea en un plan?', '[{"id":"a","text":"Responsable y fecha"},{"id":"b","text":"Un secreto"},{"id":"c","text":"Nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7227723f-3e82-5527-8b08-e4d4cd5cb451', 'a', 'Así se puede seguir.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('f5c95fc3-5654-5e51-8e88-c7c58cdb0a0f', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 0, 'Lógica') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('daa1febb-7a56-5dae-8858-ad4bf87ced2d', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 'f5c95fc3-5654-5e51-8e88-c7c58cdb0a0f', 0, 'theory', 'Pensamiento computacional', '{"bloques":[{"p":"Programar es escribir instrucciones precisas para que un ordenador resuelva un problema."},{"ul":["Entender qué se pide.","Dividirlo en pasos pequeños.","Escribir los pasos.","Probar y corregir."]},{"p":"Un algoritmo es esa secuencia ordenada de pasos."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('ba90c00c-1d6c-55eb-894e-18021b14f08c', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 'f5c95fc3-5654-5e51-8e88-c7c58cdb0a0f', 1, 'image', 'Algoritmos con lápiz y papel', '{"bloques":[{"p":"Escribe en lenguaje corriente los pasos de estas tareas."},{"ul":["Calcular la media de tres números.","Decidir si un número es par.","Encontrar el mayor de una lista."]},{"p":"Pide a otra persona que siga tus pasos al pie de la letra y corrige lo que resulte ambiguo."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d1492f39-da55-5262-8d59-cc4235d9af41', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 'f5c95fc3-5654-5e51-8e88-c7c58cdb0a0f', 2, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ef6a0231-a02c-59e7-8036-2e89a830348c', 'd1492f39-da55-5262-8d59-cc4235d9af41', 0, '¿Qué es un algoritmo?', '[{"id":"a","text":"Una secuencia ordenada de pasos"},{"id":"b","text":"Un tipo de pantalla"},{"id":"c","text":"Un cable"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ef6a0231-a02c-59e7-8036-2e89a830348c', 'a', 'Describe cómo resolver un problema paso a paso.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('94a9dda2-ace6-52b6-8dac-d6cf65ebf7ea', 'd1492f39-da55-5262-8d59-cc4235d9af41', 1, '¿Para qué sirve una variable?', '[{"id":"a","text":"Para guardar un valor con un nombre"},{"id":"b","text":"Para apagar el equipo"},{"id":"c","text":"Para decorar"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('94a9dda2-ace6-52b6-8dac-d6cf65ebf7ea', 'a', 'Permite usar y cambiar ese valor.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9b0fcc62-90b4-5a84-8941-c44211a47484', 'd1492f39-da55-5262-8d59-cc4235d9af41', 2, '¿Cuánto suma un bucle que añade 1, 2 y 3 a un total que empieza en 0?', '[{"id":"a","text":"3"},{"id":"b","text":"6"},{"id":"c","text":"123"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9b0fcc62-90b4-5a84-8941-c44211a47484', 'b', '0+1+2+3 son 6.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e20296af-7f44-5078-8257-54a217ce09c3', 'd1492f39-da55-5262-8d59-cc4235d9af41', 3, '¿Qué causa un bucle sin fin?', '[{"id":"a","text":"Una condición que nunca deja de cumplirse"},{"id":"b","text":"Un nombre corto"},{"id":"c","text":"Usar números"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e20296af-7f44-5078-8257-54a217ce09c3', 'a', 'Algo dentro del bucle debe acercarlo a su final.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('70815dd4-3b68-50e3-8e44-21986980d288', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 1, 'Primeros programas') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('0ae97e64-59a2-575c-8a7a-a553b0445263', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), '70815dd4-3b68-50e3-8e44-21986980d288', 3, 'theory', 'Variables', '{"bloques":[{"p":"Una variable es un nombre que guarda un valor que puede cambiar. Los ejemplos usan pseudocódigo."},{"ul":["nota = 7 guarda el número 7.","nota = nota + 1 hace que pase a valer 8.","Elige nombres que expliquen qué contienen."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('db84aa6b-cbef-52fd-875c-90209742ac94', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), '70815dd4-3b68-50e3-8e44-21986980d288', 4, 'video', 'Condiciones', '{"bloques":[{"p":"Una condición decide qué instrucciones se ejecutan."},{"ul":["Si nota es mayor o igual que 5, mostrar «Aprobado».","En caso contrario, mostrar «Repasar».","Prueba los valores límite: 4, 5 y 6."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('604cade9-ebcd-5053-8900-2339f597e837', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), '70815dd4-3b68-50e3-8e44-21986980d288', 5, 'lab', 'Ejercicio de bucles', '{"bloques":[{"p":"Un bucle repite instrucciones."},{"ul":["«Para cada» recorre los elementos de una lista.","«Mientras» repite hasta que deja de cumplirse una condición.","La condición debe poder dejar de cumplirse, o el bucle no terminará."]},{"p":"Escribe en pseudocódigo y prueba a mano cada solución."},{"ul":["Suma los números del 1 al 10.","Cuenta cuántas notas de una lista son mayores o iguales que 5.","Repite una pregunta hasta recibir una respuesta válida."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('1cca4f2e-01b0-5572-874d-3caed36419dd', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), 2, 'Proyecto') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('a552ad85-3903-5737-839d-38cd0145ec1f', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), '1cca4f2e-01b0-5572-874d-3caed36419dd', 6, 'lab', 'Mini proyecto', '{"bloques":[{"p":"Diseña en pseudocódigo una calculadora de notas con datos inventados."},{"ul":["Guarda una lista de notas.","Recórrela con un bucle y calcula la media.","Indica con una condición si se aprueba.","Prueba qué ocurre si la lista está vacía."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1d04dbd1-fb3a-551d-89a2-0cacd7dad46d', (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion'), '1cca4f2e-01b0-5572-874d-3caed36419dd', 7, 'theory', 'Presentación del proyecto', '{"bloques":[{"p":"Explica tu proyecto a otras personas."},{"ul":["Qué problema resuelve.","Cómo funcionan sus pasos.","Qué pruebas hiciste.","Qué mejorarías."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('c4878f77-c714-5036-869a-f92a98bd9435', (select id from placetaedu.courses where slug = 'marca-personal-online'), 0, 'Qué quieres comunicar') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d2214897-d621-52d9-8460-be4ea589d930', (select id from placetaedu.courses where slug = 'marca-personal-online'), 'c4878f77-c714-5036-869a-f92a98bd9435', 0, 'theory', 'Define tu mensaje', '{"bloques":[{"p":"Tu presencia en línea comunica quién eres a nivel profesional."},{"ul":["Qué sabes hacer.","Qué te interesa.","A quién quieres dirigirte.","Qué prefieres mantener en privado."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c4dca031-bb8f-51f9-853e-9ce355b75a7f', (select id from placetaedu.courses where slug = 'marca-personal-online'), 'c4878f77-c714-5036-869a-f92a98bd9435', 1, 'lab', 'Tu propuesta', '{"bloques":[{"p":"Redacta una presentación de dos frases."},{"ul":["Di a qué te dedicas o qué estudias.","Añade qué aportas con un ejemplo.","Evita exageraciones.","Léela en voz alta y simplifícala."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('3f08b91d-5452-56b9-899b-b4ecd292229e', (select id from placetaedu.courses where slug = 'marca-personal-online'), 1, 'Presencia y seguridad') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d0ccb15a-3d58-594d-8807-d3e00394dabf', (select id from placetaedu.courses where slug = 'marca-personal-online'), '3f08b91d-5452-56b9-899b-b4ecd292229e', 2, 'image', 'Perfiles y portfolio', '{"bloques":[{"p":"Un portfolio reúne muestras de tu trabajo."},{"ul":["Pocas piezas y bien explicadas.","Tu papel en cada proyecto.","Solo contenido que tengas derecho a publicar.","Mensaje coherente entre perfiles."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('cefa4882-55be-5123-8e4c-eccf60836975', (select id from placetaedu.courses where slug = 'marca-personal-online'), '3f08b91d-5452-56b9-899b-b4ecd292229e', 3, 'theory', 'Privacidad y reputación', '{"bloques":[{"p":"Lo publicado puede copiarse y permanecer."},{"ul":["Revisa quién ve cada publicación.","Pide permiso antes de publicar a otras personas.","Busca tu nombre de vez en cuando.","Responde con calma o denuncia las suplantaciones."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('18d83ed1-05e9-5d7f-8fe3-003b3959be51', (select id from placetaedu.courses where slug = 'marca-personal-online'), '3f08b91d-5452-56b9-899b-b4ecd292229e', 4, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('61362fd8-0de5-5ad5-8633-1c3e6d603809', '18d83ed1-05e9-5d7f-8fe3-003b3959be51', 0, '¿Qué debe tener un portfolio?', '[{"id":"a","text":"Muestras propias explicadas"},{"id":"b","text":"Trabajos de otros como tuyos"},{"id":"c","text":"Todos tus archivos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('61362fd8-0de5-5ad5-8633-1c3e6d603809', 'a', 'Calidad, autoría y contexto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c43e164f-1aa8-5d36-84cb-9abb8a719848', '18d83ed1-05e9-5d7f-8fe3-003b3959be51', 1, 'Antes de publicar una foto de otra persona, ¿qué haces?', '[{"id":"a","text":"Pedir permiso"},{"id":"b","text":"Etiquetarla sin avisar"},{"id":"c","text":"Añadir su dirección"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c43e164f-1aa8-5d36-84cb-9abb8a719848', 'a', 'Su imagen es un dato personal.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4e8392a2-6a70-5372-851e-c86096b0e5a0', '18d83ed1-05e9-5d7f-8fe3-003b3959be51', 2, '¿Qué ayuda a una presencia coherente?', '[{"id":"a","text":"Un mensaje claro y compatible entre perfiles"},{"id":"b","text":"Cambiar de nombre cada día"},{"id":"c","text":"Publicar datos privados"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4e8392a2-6a70-5372-851e-c86096b0e5a0', 'a', 'Facilita entender qué ofreces.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('067f300a-c2e5-5799-804c-03e1339c9d6e', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), 0, 'Documentos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d70dde2f-9450-54e9-87b8-b1f9a4f0fb4b', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), '067f300a-c2e5-5799-804c-03e1339c9d6e', 0, 'theory', 'Estructura y formato', '{"bloques":[{"p":"Un documento bien estructurado se lee y se modifica con facilidad."},{"ul":["Usa los estilos de título en lugar de agrandar letras a mano.","Escribe párrafos cortos con una idea principal.","Usa listas para pasos o elementos paralelos.","Añade texto alternativo a las imágenes importantes."]},{"p":"Con estilos puedes generar un índice automático y cambiar el aspecto de todo el documento a la vez."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('70e55a5b-2870-56cf-8867-1fce36798d8e', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), '067f300a-c2e5-5799-804c-03e1339c9d6e', 1, 'lab', 'Prácticas con textos', '{"bloques":[{"p":"Crea un documento de una página sobre una actividad que conozcas."},{"ul":["Pon un título y dos subtítulos con estilos.","Incluye una lista.","Genera el índice.","Revisa la ortografía y expórtalo a PDF."]},{"p":"Usa datos inventados: no incluyas información personal."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('217694ab-fb39-520d-8989-e57388cff05f', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), 1, 'Hojas de cálculo') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('bec475b2-3828-5477-888d-d3246155b0df', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), '217694ab-fb39-520d-8989-e57388cff05f', 2, 'theory', 'Celdas y fórmulas', '{"bloques":[{"p":"Una hoja de cálculo organiza datos en filas y columnas. Cada celda tiene una referencia, como B2."},{"h":"Fórmulas"},{"ul":["Empiezan por el signo =.","=B2+B3 suma dos celdas.","=SUMA(B2:B10) suma un rango.","=PROMEDIO(B2:B10) calcula la media."]},{"p":"Los nombres de las funciones y el separador pueden cambiar según el programa y el idioma. Usa referencias en vez de escribir las cifras dentro de la fórmula: así el resultado se actualiza solo."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('7f7094d6-f6df-5417-8aa1-17b2dd46672a', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), '217694ab-fb39-520d-8989-e57388cff05f', 3, 'lab', 'Tu primera hoja', '{"bloques":[{"p":"Prepara un presupuesto ficticio."},{"ul":["Columna A: concepto. Columna B: importe.","Escribe al menos cinco gastos.","Calcula el total con SUMA y la media con PROMEDIO.","Cambia un importe y comprueba que los resultados se actualizan."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1ec2caa2-4c87-54c7-83ef-e5ea49854f3e', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), '217694ab-fb39-520d-8989-e57388cff05f', 4, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fb7daadc-e931-5a52-8ba8-d1f0ee7e2aef', '1ec2caa2-4c87-54c7-83ef-e5ea49854f3e', 0, '¿Cómo empieza una fórmula?', '[{"id":"a","text":"Con ="},{"id":"b","text":"Con #"},{"id":"c","text":"Con un punto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fb7daadc-e931-5a52-8ba8-d1f0ee7e2aef', 'a', 'El signo = indica que la celda calcula.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ee318280-c977-5133-8934-aa7928ddbe47', '1ec2caa2-4c87-54c7-83ef-e5ea49854f3e', 1, '¿Qué hace =SUMA(B2:B4)?', '[{"id":"a","text":"Suma B2 y B4 solamente"},{"id":"b","text":"Suma B2, B3 y B4"},{"id":"c","text":"Cuenta las letras"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ee318280-c977-5133-8934-aa7928ddbe47', 'b', 'Los dos puntos indican un rango completo.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9641f32e-aa84-5099-8c7e-14b7d62f456e', '1ec2caa2-4c87-54c7-83ef-e5ea49854f3e', 2, '¿Para qué sirven los estilos de título?', '[{"id":"a","text":"Para dar estructura y permitir un índice"},{"id":"b","text":"Para ocultar el texto"},{"id":"c","text":"Para proteger con contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9641f32e-aa84-5099-8c7e-14b7d62f456e', 'a', 'Marcan la jerarquía del documento.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2ddc8ed4-f8c0-50c5-8994-bad186e07995', '1ec2caa2-4c87-54c7-83ef-e5ea49854f3e', 3, '¿Por qué usar referencias a celdas?', '[{"id":"a","text":"Para que el resultado se actualice al cambiar los datos"},{"id":"b","text":"Para que ocupe más"},{"id":"c","text":"Para cambiar el color"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2ddc8ed4-f8c0-50c5-8994-bad186e07995', 'a', 'La fórmula se recalcula con los nuevos valores.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('f4d83651-8da0-5283-8f7a-8a3ada761590', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), 2, 'Presentaciones') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d90290de-1a0d-5342-86c4-1abed7617925', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), 'f4d83651-8da0-5283-8f7a-8a3ada761590', 5, 'image', 'Diseño de diapositivas', '{"bloques":[{"p":"Una diapositiva apoya lo que cuentas; no lo sustituye."},{"ul":["Una idea por diapositiva.","Pocas palabras y letra grande.","Buen contraste entre texto y fondo.","Imágenes propias o con licencia que permita usarlas.","No transmitas información solo con el color."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('fef15518-0a28-5fbe-8bf9-bf2fd1b29dc6', (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia'), 'f4d83651-8da0-5283-8f7a-8a3ada761590', 6, 'video', 'Presenta con claridad', '{"bloques":[{"p":"Prepara la exposición pensando en quien escucha."},{"ul":["Empieza diciendo de qué vas a hablar y por qué importa.","Sigue un orden: introducción, desarrollo y cierre.","Ensaya en voz alta y controla el tiempo.","Termina con la idea principal y abre preguntas."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('e91347b2-85a7-5cdc-8bf6-d92fe87686f4', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 0, 'Introducción a las hojas de cálculo') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f5d8a594-a53b-50e7-83d7-89c3ee233c48', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'e91347b2-85a7-5cdc-8bf6-d92fe87686f4', 0, 'theory', 'Qué es una hoja de cálculo', '{"bloques":[{"p":"Una hoja de cálculo es una herramienta digital para introducir, organizar, modificar y calcular información en una cuadrícula de filas y columnas. Con Microsoft Excel, o con una alternativa compatible como LibreOffice Calc, puedes hacer operaciones, ordenar datos, preparar presupuestos y representar la información en gráficos."},{"h":"Conceptos fundamentales"},{"tabla":{"cabecera":["Concepto","Explicación"],"filas":[["Libro","Archivo de Excel que contiene una o varias hojas."],["Hoja","Espacio de trabajo organizado en celdas."],["Fila","Conjunto horizontal identificado por números (1, 2, 3…)."],["Columna","Conjunto vertical identificado por letras (A, B, C…)."],["Celda","Intersección entre una fila y una columna."],["Referencia","Dirección de una celda, como A1 o C5."],["Rango","Conjunto de celdas, como A1:A10."]]}},{"diagrama":{"tipo":"jerarquia","titulo":"De qué está hecho un libro","alt":"Un libro contiene hojas; cada hoja contiene filas y columnas; su cruce es una celda.","nodos":["Libro","Hoja","Filas y columnas","Celda"]}},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Tareas básicas en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/basic-tasks-in-excel"},{"titulo":"Documentación de LibreOffice en español (Guía de iniciación, capítulo Calc)","autor":"The Document Foundation","url":"https://documentation.libreoffice.org/es","nota":"Alternativa libre y gratuita compatible con .xlsx."}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('22f49e3f-894e-5f52-8f9b-99b5eff826e5', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'e91347b2-85a7-5cdc-8bf6-d92fe87686f4', 1, 'theory', 'Crear, organizar y dar formato', '{"bloques":[{"h":"Crear un libro"},{"ol":["Abre Excel (o LibreOffice Calc).","Elige «Libro en blanco».","Localiza filas, columnas y la celda activa.","Escribe datos en varias celdas.","Guarda con Archivo → Guardar como.","Ponle un nombre claro al archivo."]},{"h":"Qué tipos de datos puedes introducir"},{"ul":["Texto: conceptos, nombres y categorías.","Números: cantidades, precios y unidades.","Fechas: de compra o de vencimiento.","Moneda: cantidades en euros.","Porcentajes: impuestos, descuentos o incrementos."]},{"h":"Formato para un presupuesto claro"},{"ul":["Encabezados diferenciados y en negrita.","Bordes para separar secciones.","Formato moneda (€) en precios e importes.","Formato porcentaje (%) donde corresponda.","Un color distinto para ingresos y para gastos.","Columnas con el ancho ajustado al contenido.","Totales en negrita."]},{"aviso":"El formato cambia cómo se ve un número, no su valor: 0,716 con formato porcentaje se muestra como 71,60 %."},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Descripción general de las tablas de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/overview-of-excel-tables"},{"titulo":"Dar formato a una tabla de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/format-an-excel-table"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('76935948-0801-51af-8345-a9ecfaf297bc', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'e91347b2-85a7-5cdc-8bf6-d92fe87686f4', 2, 'quiz', 'Ejercicio 1: identifica los elementos', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('861e8061-a224-5227-8cb3-b976359a7b80', '76935948-0801-51af-8345-a9ecfaf297bc', 0, '¿Qué representa A1?', '[{"id":"a","text":"Una celda"},{"id":"b","text":"Un rango"},{"id":"c","text":"Una columna"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('861e8061-a224-5227-8cb3-b976359a7b80', 'a', 'A1 es la celda de la columna A y la fila 1.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4b0ff733-a206-5d0b-8fe4-f50dd141b4b2', '76935948-0801-51af-8345-a9ecfaf297bc', 1, '¿Qué representa B5?', '[{"id":"a","text":"Una fila"},{"id":"b","text":"Una celda"},{"id":"c","text":"Una hoja"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4b0ff733-a206-5d0b-8fe4-f50dd141b4b2', 'b', 'B5 es la celda de la columna B y la fila 5.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('af67290a-da75-56c2-89d5-6989a0349b5b', '76935948-0801-51af-8345-a9ecfaf297bc', 2, '¿Qué representa A1:A10?', '[{"id":"a","text":"Una celda"},{"id":"b","text":"Una fila"},{"id":"c","text":"Un rango"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('af67290a-da75-56c2-89d5-6989a0349b5b', 'c', 'Los dos puntos unen la primera y la última celda de un rango.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('19bd628b-19a7-5ead-8f3a-35dbf1af59b0', '76935948-0801-51af-8345-a9ecfaf297bc', 3, '¿Qué representa la letra C?', '[{"id":"a","text":"Una columna"},{"id":"b","text":"Una fila"},{"id":"c","text":"Un libro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('19bd628b-19a7-5ead-8f3a-35dbf1af59b0', 'a', 'Las columnas se identifican con letras.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fbba281f-3916-57e0-8342-5167da27f67b', '76935948-0801-51af-8345-a9ecfaf297bc', 4, '¿Qué representa el número 8 en el borde de la hoja?', '[{"id":"a","text":"Una columna"},{"id":"b","text":"Una fila"},{"id":"c","text":"Un rango"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fbba281f-3916-57e0-8342-5167da27f67b', 'b', 'Las filas se identifican con números.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('982fbaba-07dd-56c7-8df6-91b6a4750bb0', '76935948-0801-51af-8345-a9ecfaf297bc', 5, '¿Qué es un libro de Excel?', '[{"id":"a","text":"Una celda con texto"},{"id":"b","text":"El archivo, que contiene una o varias hojas"},{"id":"c","text":"Una fórmula guardada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('982fbaba-07dd-56c7-8df6-91b6a4750bb0', 'b', 'El libro es el archivo completo; dentro están las hojas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('bdb1d206-2b7c-5161-8158-1390db3e4d53', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'e91347b2-85a7-5cdc-8bf6-d92fe87686f4', 3, 'lab', 'Actividad: completa tu primer presupuesto', '{"bloques":[{"laboratorio":{"objetivo":"Crear tu primer libro y dar formato a una tabla sencilla de material.","materiales":["Microsoft Excel o LibreOffice Calc","Unos 10 minutos"],"pasos":["Crea un libro y guárdalo como Mi_primer_presupuesto.xlsx.","Escribe los encabezados Concepto, Cantidad y Precio unitario.","Añade: Cuadernos (5 a 2,50 €), Bolígrafos (10 a 0,80 €) y Carpetas (3 a 1,50 €).","Aplica formato de tabla, moneda en los precios y negrita en los encabezados.","Añade una columna Total con =B2*C2 y cópiala hacia abajo."],"entrega":"Práctica libre: no se entrega. Márcala como hecha cuando la termines.","criterios":["Encabezados diferenciados","Precios en formato moneda","Totales calculados con fórmula (12,50 €, 8,00 € y 4,50 €)"]}}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('cfa911a1-63b0-5cde-856d-fc8d98aa3b8e', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 1, 'Fórmulas y operaciones') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('2cafebef-b012-56f6-8853-a4cddc9b7c0b', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'cfa911a1-63b0-5cde-856d-fc8d98aa3b8e', 4, 'theory', 'Fórmulas y operaciones básicas', '{"bloques":[{"p":"Las fórmulas hacen cálculos automáticamente con números, operadores y referencias a otras celdas. Todas empiezan con el signo igual (=). Si cambias un dato, el resultado se recalcula solo."},{"tabla":{"cabecera":["Operación","Símbolo","Ejemplo"],"filas":[["Suma","+","=A1+B1"],["Resta","-","=A1-B1"],["Multiplicación","*","=A1*B1"],["División","/","=A1/B1"],["Porcentaje","%","=A1*10%"]]}},{"h":"Ejemplo aplicado a un presupuesto"},{"p":"Compras 10 unidades de un producto de 5 €. Con la cantidad en B2 y el precio en C2, escribe en D2:"},{"codigo":{"lenguaje":"fórmula","texto":"=B2*C2"}},{"p":"El resultado es 50 €. Usa siempre referencias a celdas en lugar de escribir las cifras dentro de la fórmula: así el presupuesto se actualiza solo."},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Información general sobre fórmulas en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/overview-of-formulas-in-excel"},{"titulo":"Crear una fórmula simple en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/create-a-simple-formula-in-excel"},{"titulo":"Usar Excel como calculadora","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/use-excel-as-your-calculator"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f43393bd-38ae-5bec-8269-b2a844c8aa6f', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'cfa911a1-63b0-5cde-856d-fc8d98aa3b8e', 5, 'theory', 'Funciones y referencias', '{"bloques":[{"p":"Las funciones hacen operaciones habituales sin escribir cada cálculo a mano."},{"tabla":{"cabecera":["Función","Utilidad","Ejemplo"],"filas":[["SUMA","Sumar cantidades","=SUMA(B2:B10)"],["PROMEDIO","Calcular una media","=PROMEDIO(B2:B10)"],["MAX","Valor máximo","=MAX(B2:B10)"],["MIN","Valor mínimo","=MIN(B2:B10)"],["CONTAR","Contar celdas con números","=CONTAR(B2:B10)"],["SI","Comprobar una condición","=SI(B2>100;\"Superado\";\"Correcto\")"]]}},{"aviso":"Los nombres de las funciones y el separador cambian según el idioma: en español se escribe =SUMA(B2:B10) y =SI(B2>100;\"Sí\";\"No\"); en inglés, =SUM(B2:B10) y =IF(B2>100,\"Yes\",\"No\"). El archivo .xlsx guarda la fórmula igual en ambos casos."},{"h":"Tipos de referencia"},{"ul":["Relativa (A1): cambia al copiar la fórmula a otra celda.","Absoluta ($A$1): se queda fija al copiar.","Mixta ($A1 o A$1): fija solo la columna o solo la fila."]},{"h":"Cálculos de un presupuesto"},{"ul":["Total de gastos: suma de todos los importes de gasto.","Total de ingresos: suma de todas las entradas.","Saldo: ingresos menos gastos.","Porcentaje de gasto: gastos divididos entre ingresos."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Función SUMA","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/sum-function"},{"titulo":"SI (función SI)","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/if-function"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('ca1af40f-ce6f-5167-8922-47d7e4dba498', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'cfa911a1-63b0-5cde-856d-fc8d98aa3b8e', 6, 'quiz', 'Ejercicios 2, 3 y 4', '{}'::jsonb, true, 15, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e004c4fd-afed-5ff3-8040-abd08cc546af', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 0, '¿Qué fórmula calcula 25 + 35 y qué resultado da?', '[{"id":"a","text":"=25+35 → 60"},{"id":"b","text":"25+35 → 60 (sin =)"},{"id":"c","text":"=25*35 → 875"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e004c4fd-afed-5ff3-8040-abd08cc546af', 'a', 'Toda fórmula empieza por = y 25 + 35 = 60.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ad7c72fb-c6cc-5afd-8f4f-c3c07b5425c8', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 1, '¿Cuánto da =100-45?', '[{"id":"a","text":"145"},{"id":"b","text":"55"},{"id":"c","text":"45"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ad7c72fb-c6cc-5afd-8f4f-c3c07b5425c8', 'b', '100 − 45 = 55.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ef188851-74d5-59ed-8911-d8db6fede072', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 2, '¿Qué fórmula multiplica 12 por 8?', '[{"id":"a","text":"=12x8"},{"id":"b","text":"=12*8"},{"id":"c","text":"=12·8"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ef188851-74d5-59ed-8911-d8db6fede072', 'b', 'En las hojas de cálculo se multiplica con el asterisco: =12*8 da 96.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('6b7a6b8c-a637-5df5-8e97-fbe7bdc7ce65', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 3, '¿Cuánto da =150/5?', '[{"id":"a","text":"30"},{"id":"b","text":"750"},{"id":"c","text":"155"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('6b7a6b8c-a637-5df5-8e97-fbe7bdc7ce65', 'a', '150 ÷ 5 = 30.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('490b7cd4-f7d3-538e-8a31-757a2e985c3c', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 4, '¿Cómo calculas el 21 % de 200 y cuánto da?', '[{"id":"a","text":"=200+21% → 200,21"},{"id":"b","text":"=200*21% → 42"},{"id":"c","text":"=200/21 → 9,52"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('490b7cd4-f7d3-538e-8a31-757a2e985c3c', 'b', 'Multiplicar por 21 % es multiplicar por 0,21: 200 × 0,21 = 42.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ef8b96b8-9057-5df1-8e2d-50314952564b', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 5, 'En B2:B6 tienes 15, 25, 30, 10 y 20. ¿Qué devuelve =SUMA(B2:B6)?', '[{"id":"a","text":"100"},{"id":"b","text":"20"},{"id":"c","text":"5"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ef8b96b8-9057-5df1-8e2d-50314952564b', 'a', '15 + 25 + 30 + 10 + 20 = 100.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('86d024a1-ba77-51f5-8297-8cd28255b81c', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 6, 'Con esos mismos valores, ¿qué devuelve =PROMEDIO(B2:B6)?', '[{"id":"a","text":"25"},{"id":"b","text":"20"},{"id":"c","text":"30"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('86d024a1-ba77-51f5-8297-8cd28255b81c', 'b', 'La suma es 100 y hay 5 valores: 100 ÷ 5 = 20.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('15ac5118-ae8f-5269-8748-d92f5f5538ea', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 7, '¿Qué devuelven =MAX(B2:B6) y =MIN(B2:B6)?', '[{"id":"a","text":"30 y 10"},{"id":"b","text":"25 y 15"},{"id":"c","text":"100 y 5"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('15ac5118-ae8f-5269-8748-d92f5f5538ea', 'a', 'El mayor de los valores es 30 y el menor, 10.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7d421cb3-806a-5adc-87af-28e9de2b8248', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 8, '¿Qué devuelve =CONTAR(B2:B6)?', '[{"id":"a","text":"100"},{"id":"b","text":"5"},{"id":"c","text":"6"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7d421cb3-806a-5adc-87af-28e9de2b8248', 'b', 'Hay cinco celdas con números.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('108dc377-d619-57a7-8b87-c6150b0ffcee', 'ca1af40f-ce6f-5167-8922-47d7e4dba498', 9, 'El saldo está en B10. ¿Qué fórmula muestra «Presupuesto suficiente» si es 0 o más y «Presupuesto excedido» si es negativo?', '[{"id":"a","text":"=SI(B10>=0;\"Presupuesto suficiente\";\"Presupuesto excedido\")"},{"id":"b","text":"=SI(B10>0;\"Presupuesto excedido\";\"Presupuesto suficiente\")"},{"id":"c","text":"=SUMA(B10;\"Presupuesto suficiente\")"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('108dc377-d619-57a7-8b87-c6150b0ffcee', 'a', 'SI(condición; valor si se cumple; valor si no). La condición B10>=0 incluye el saldo cero.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('4a3a5bb0-e560-541b-8a6f-9594206d2180', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 2, 'Tablas de ingresos y gastos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('42660c10-31ed-5ec8-8cdc-5cf1b7d6311c', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '4a3a5bb0-e560-541b-8a6f-9594206d2180', 7, 'theory', 'Qué es un presupuesto', '{"bloques":[{"p":"Un presupuesto prevé y controla los ingresos y gastos de una actividad, proyecto, evento u organización. Sirve para saber cuánto dinero se necesita, cuánto se espera ingresar y cuál será el resultado económico."},{"h":"Ingresos: lo que se recibe"},{"ul":["Inscripciones","Patrocinios","Donaciones","Subvenciones","Venta de entradas","Aportaciones de colaboradores"]},{"h":"Gastos: lo que se paga"},{"ul":["Alquiler de instalaciones","Materiales","Alimentación","Transporte","Publicidad","Premios","Servicios externos"]},{"h":"Tabla de gastos"},{"tabla":{"cabecera":["Concepto","Unidades","Precio unitario","Total"],"filas":[["Camisetas","20","8 €","160 €"],["Agua","10","3 €","30 €"],["Material","1","45 €","45 €"]]}},{"p":"La columna Total se calcula con una fórmula: en D2, =B2*C2, y se copia hacia abajo. La tabla de ingresos usa la misma estructura."},{"h":"Resumen económico"},{"tabla":{"cabecera":["Indicador","Cálculo"],"filas":[["Total ingresos","=SUMA(D2:D10) en la tabla de ingresos"],["Total gastos","=SUMA(D2:D10) en la tabla de gastos"],["Resultado (saldo)","Ingresos − gastos"],["Porcentaje de gasto","Gastos ÷ ingresos"],["Margen económico","Resultado ÷ ingresos"]]}},{"h":"Presentación recomendada"},{"ul":["Una hoja para ingresos, otra para gastos y una tercera para el resumen.","Filtros en las tablas.","Totales destacados.","Un gráfico que compare ingresos y gastos."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Crear un gráfico de principio a fin","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/create-a-chart-from-start-to-finish"},{"titulo":"Descripción general de las tablas de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/overview-of-excel-tables"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('3145654c-034c-5186-8093-42005578f49b', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '4a3a5bb0-e560-541b-8a6f-9594206d2180', 8, 'image', 'Estructura de un presupuesto', '{"bloques":[{"p":"Así se conectan las tres hojas del presupuesto: cada total sale de su tabla y el resumen solo hace referencia a esos totales."},{"diagrama":{"tipo":"flujo","titulo":"Del dato al resultado","alt":"Unidades por precio dan cada importe; la suma de importes da los totales; el resumen calcula saldo, porcentaje y estado.","nodos":["Unidades × precio","Importe de cada fila","SUMA de importes","Resumen: saldo, % y estado"]}},{"diagrama":{"tipo":"estrella","titulo":"Las tres hojas del libro","alt":"La hoja Resumen en el centro, conectada con Ingresos, Gastos y el gráfico.","nodos":["Resumen","Ingresos","Gastos","Gráfico"]}}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('8e7828d3-6307-56b9-862b-411af83e85b8', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '4a3a5bb0-e560-541b-8a6f-9594206d2180', 9, 'quiz', 'Ejercicios 5 y 6', '{}'::jsonb, true, 15, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a236ff32-5d48-52a7-8fe8-51319ecffc7d', '8e7828d3-6307-56b9-862b-411af83e85b8', 0, 'El patrocinio de una empresa es…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a236ff32-5d48-52a7-8fe8-51319ecffc7d', 'a', 'Es dinero que recibe la actividad.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('101713f4-e77d-5f0c-8e93-b955c2bb8807', '8e7828d3-6307-56b9-862b-411af83e85b8', 1, 'La compra de material es…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('101713f4-e77d-5f0c-8e93-b955c2bb8807', 'b', 'Es dinero que se paga.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('98032155-595b-5a73-863f-33359bb36875', '8e7828d3-6307-56b9-862b-411af83e85b8', 2, 'Las inscripciones de participantes son…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('98032155-595b-5a73-863f-33359bb36875', 'a', 'Las paga quien participa y las recibe la organización.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a128eeab-24a0-5cf2-80ea-d1bcaadaf3fb', '8e7828d3-6307-56b9-862b-411af83e85b8', 3, 'El alquiler de una sala es…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a128eeab-24a0-5cf2-80ea-d1bcaadaf3fb', 'b', 'Es un coste de la actividad.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('0ba2a267-f493-55fd-8445-bc7577f410b7', '8e7828d3-6307-56b9-862b-411af83e85b8', 4, 'Una donación recibida es…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('0ba2a267-f493-55fd-8445-bc7577f410b7', 'a', 'Es dinero que entra.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('88a37dc0-49af-509f-89b5-6be41cf0fd54', '8e7828d3-6307-56b9-862b-411af83e85b8', 5, 'La compra de medallas es…', '[{"id":"a","text":"Un ingreso"},{"id":"b","text":"Un gasto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('88a37dc0-49af-509f-89b5-6be41cf0fd54', 'b', 'Es un coste: los premios se pagan.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a386902e-8b1b-59de-830e-ea5fa1bc3a01', '8e7828d3-6307-56b9-862b-411af83e85b8', 6, 'Ejercicio 6. Ingresos: 25 inscripciones de 4 €, dos patrocinadores de 40 € y donaciones de 35 €. ¿Cuánto suman?', '[{"id":"a","text":"215 €"},{"id":"b","text":"175 €"},{"id":"c","text":"255 €"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a386902e-8b1b-59de-830e-ea5fa1bc3a01', 'a', '25 × 4 = 100; 2 × 40 = 80; 100 + 80 + 35 = 215 €.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c21c5391-1827-565d-8727-4e26058d05a0', '8e7828d3-6307-56b9-862b-411af83e85b8', 7, 'Gastos: material 45 €, alquiler 30 €, agua 15 € y premios 25 €. ¿Cuánto suman?', '[{"id":"a","text":"105 €"},{"id":"b","text":"115 €"},{"id":"c","text":"125 €"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c21c5391-1827-565d-8727-4e26058d05a0', 'b', '45 + 30 + 15 + 25 = 115 €.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('6e406820-25e3-53bd-8025-74533d7e122a', '8e7828d3-6307-56b9-862b-411af83e85b8', 8, '¿Cuál es el saldo final?', '[{"id":"a","text":"100 €"},{"id":"b","text":"−100 €"},{"id":"c","text":"330 €"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('6e406820-25e3-53bd-8025-74533d7e122a', 'a', 'Ingresos − gastos = 215 − 115 = 100 €.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('31dcc651-9dfc-5e4e-8ba2-db8b9f01e7aa', '8e7828d3-6307-56b9-862b-411af83e85b8', 9, '¿Qué porcentaje de los ingresos se gasta?', '[{"id":"a","text":"46,51 %"},{"id":"b","text":"53,49 %"},{"id":"c","text":"115 %"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('31dcc651-9dfc-5e4e-8ba2-db8b9f01e7aa', 'b', '115 ÷ 215 = 0,5349, es decir, 53,49 %.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9034b54d-0afb-5272-8f36-a2575988b9c7', '8e7828d3-6307-56b9-862b-411af83e85b8', 10, '¿La actividad tiene superávit o déficit?', '[{"id":"a","text":"Superávit"},{"id":"b","text":"Déficit"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9034b54d-0afb-5272-8f36-a2575988b9c7', 'a', 'El saldo es positivo (100 €), así que hay superávit.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('506a842d-96c3-5846-84ad-436dda4a102f', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 3, 'Práctica final') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('9f8a3dc5-0c1b-5a65-8115-9f973a8edbd3', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '506a842d-96c3-5846-84ad-436dda4a102f', 10, 'theory', 'Caso práctico: jornada deportiva', '{"bloques":[{"p":"Una organización juvenil prepara una jornada deportiva para 30 participantes. Vas a construir su presupuesto desde cero con lo aprendido en los módulos anteriores."},{"h":"Ingresos previstos"},{"tabla":{"cabecera":["Concepto","Unidades","Precio"],"filas":[["Inscripciones","30","6 €"],["Patrocinador A","1","100 €"],["Patrocinador B","1","75 €"],["Donaciones","1","50 €"]]}},{"h":"Gastos previstos"},{"tabla":{"cabecera":["Concepto","Unidades","Precio unitario"],"filas":[["Alquiler de instalaciones","1","80 €"],["Material deportivo","1","65 €"],["Agua","30","0,50 €"],["Medallas","30","1,50 €"],["Publicidad","1","25 €"],["Alimentación","30","2 €"]]}},{"h":"Requisitos"},{"ul":["Tres hojas: Ingresos, Gastos y Resumen.","Importes calculados con fórmula (unidades × precio).","Totales con SUMA.","Saldo, porcentaje de gasto y estado (Superávit o Déficit) con SI.","Formato moneda y porcentaje; ingresos y gastos con colores distintos.","Un gráfico que compare ingresos y gastos.","Nada escrito a mano si se puede calcular."]},{"aviso":"Para comprobar tu trabajo: si todo está bien, los ingresos suman 405 € y los gastos 290 €, el saldo es 115 € (superávit) y se gasta el 71,60 % de los ingresos."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1d91f0da-52e9-54e9-8cdc-0ddce8395345', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '506a842d-96c3-5846-84ad-436dda4a102f', 11, 'lab', 'LAB-EXC-01: presupuesto de un evento', '{"autocorreccion":"LAB-EXC-01","bloques":[{"laboratorio":{"objetivo":"Demostrar que sabes elaborar un presupuesto funcional y automatizado: la plataforma corrige tu archivo al subirlo.","materiales":["Microsoft Excel o LibreOffice Calc (guarda en formato .xlsx)","La plantilla del laboratorio (opcional)","Los datos del caso práctico"],"pasos":["Descarga la plantilla o crea un libro vacío.","Crea las hojas Ingresos, Gastos y Resumen.","Introduce todos los ingresos y gastos del caso práctico (concepto, unidades y precio).","En la columna Total, calcula cada importe con una fórmula y cópiala hacia abajo.","En Resumen, calcula los totales con SUMA, el saldo, el porcentaje de gasto y el estado con SI.","Aplica formato moneda y porcentaje y colorea distinto ingresos y gastos.","Inserta un gráfico de columnas que compare ingresos y gastos.","Guarda como LAB-EXC-01_Apellidos.xlsx y súbelo aquí."],"entrega":"Sube el archivo .xlsx (máximo 2 MB). Verás la nota y qué mejorar al momento. Puedes volver a entregarlo: cuenta la mejor nota.","criterios":["Superado: 50 puntos","Satisfactorio: 70 puntos","Notable: 85 puntos","Excelente: 95 puntos"]}},{"descarga":{"texto":"Descargar la plantilla LAB-EXC-01 (.xlsx)","href":"/descargas/LAB-EXC-01_plantilla.xlsx"}},{"h":"Cómo se corrige"},{"tabla":{"cabecera":["Criterio","Puntos"],"filas":[["Existencia de las tres hojas","10"],["Registro correcto de ingresos","10"],["Registro correcto de gastos","10"],["Fórmulas de importes","15"],["Cálculo de ingresos totales (SUMA)","10"],["Cálculo de gastos totales (SUMA)","10"],["Cálculo del saldo","10"],["Porcentaje de gasto","5"],["Función SI para el estado","5"],["Gráfico comparativo","5"],["Formato y presentación (moneda, porcentaje y colores)","10"],["Total","100"]]}},{"aviso":"La plataforma recalcula tu libro y cambia algunos datos (más inscripciones y un alquiler más caro) para comprobar que los totales, el saldo y el estado se actualizan solos. Un resultado escrito a mano no puntúa. Si dos personas entregan el mismo archivo, la entrega no cuenta y se revisa."},{"p":"Se guardan la nota, la corrección y una huella del archivo (SHA-256) para detectar copias. El archivo no se guarda."}]}'::jsonb, true, 40, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('84c1ae80-7774-57bb-840e-ddbaccbf5a56', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '506a842d-96c3-5846-84ad-436dda4a102f', 12, 'quiz', 'Test final', '{}'::jsonb, true, 20, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('5848703d-8398-5add-8d48-2221f99b3629', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 0, '¿Qué es una celda en Excel?', '[{"id":"a","text":"Un archivo completo"},{"id":"b","text":"La intersección de una fila y una columna"},{"id":"c","text":"Una hoja de cálculo"},{"id":"d","text":"Una fórmula"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('5848703d-8398-5add-8d48-2221f99b3629', 'b', 'Cada celda está donde se cruzan una fila y una columna.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b2ef6493-d197-5b29-867a-3714c64a095f', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 1, '¿Con qué símbolo comienzan las fórmulas?', '[{"id":"a","text":"+"},{"id":"b","text":"$"},{"id":"c","text":"="},{"id":"d","text":"%"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b2ef6493-d197-5b29-867a-3714c64a095f', 'c', 'El signo = indica que la celda calcula.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e0ec1ce3-6a8e-5c34-85ed-b0f3be151a28', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 2, '¿Qué fórmula multiplica B2 por C2?', '[{"id":"a","text":"=B2+C2"},{"id":"b","text":"=B2*C2"},{"id":"c","text":"=B2/C2"},{"id":"d","text":"=B2-C2"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e0ec1ce3-6a8e-5c34-85ed-b0f3be151a28', 'b', 'El asterisco es el operador de multiplicación.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2115fe4c-b121-5baf-8aa7-12022bccbb6b', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 3, '¿Qué función permite sumar un rango de celdas?', '[{"id":"a","text":"PROMEDIO"},{"id":"b","text":"CONTAR"},{"id":"c","text":"SUMA"},{"id":"d","text":"MAX"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2115fe4c-b121-5baf-8aa7-12022bccbb6b', 'c', 'SUMA suma todos los números del rango.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('12975015-b7ae-5626-8bc0-1630dbb50871', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 4, '¿Qué representa A1:A10?', '[{"id":"a","text":"Una fila"},{"id":"b","text":"Una columna"},{"id":"c","text":"Un rango de celdas"},{"id":"d","text":"Una función"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('12975015-b7ae-5626-8bc0-1630dbb50871', 'c', 'Es el rango de A1 a A10.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('03550fca-c903-5040-8754-b84fee0eae7a', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 5, '¿Qué es un ingreso en un presupuesto?', '[{"id":"a","text":"Una compra"},{"id":"b","text":"Una cantidad recibida"},{"id":"c","text":"Un alquiler"},{"id":"d","text":"Una deuda"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('03550fca-c903-5040-8754-b84fee0eae7a', 'b', 'Los ingresos son el dinero que entra.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7957f568-41e4-580a-81d1-29f74cecc91d', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 6, 'Si ingresamos 300 € y gastamos 200 €, ¿cuál es el saldo?', '[{"id":"a","text":"500 €"},{"id":"b","text":"100 €"},{"id":"c","text":"200 €"},{"id":"d","text":"−100 €"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7957f568-41e4-580a-81d1-29f74cecc91d', 'b', 'Saldo = ingresos − gastos = 300 − 200 = 100 €.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('90eb322e-2e97-572d-8bc7-5f86bd6863ae', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 7, '¿Qué función muestra un resultado según una condición?', '[{"id":"a","text":"SI"},{"id":"b","text":"SUMA"},{"id":"c","text":"MAX"},{"id":"d","text":"CONTAR"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('90eb322e-2e97-572d-8bc7-5f86bd6863ae', 'a', 'SI devuelve un valor si se cumple la condición y otro si no.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('0439db08-1f8c-5fb6-84f0-299531249141', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 8, '¿Qué referencia permanece fija al copiar una fórmula?', '[{"id":"a","text":"A1"},{"id":"b","text":"A$1"},{"id":"c","text":"$A$1"},{"id":"d","text":"A:A"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('0439db08-1f8c-5fb6-84f0-299531249141', 'c', 'Con $ delante de la columna y de la fila, la referencia es absoluta.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('aec83d1f-9652-57ba-8262-9024fd2d5c36', '84c1ae80-7774-57bb-840e-ddbaccbf5a56', 9, '¿Qué debe contener un presupuesto completo?', '[{"id":"a","text":"Solo los gastos"},{"id":"b","text":"Solo los ingresos"},{"id":"c","text":"Ingresos, gastos y resultado económico"},{"id":"d","text":"Únicamente un gráfico"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('aec83d1f-9652-57ba-8262-9024fd2d5c36', 'c', 'Un presupuesto compara lo que entra, lo que sale y el resultado.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('cbb8c196-09c2-5c21-80e4-bee87d016bdd', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '506a842d-96c3-5846-84ad-436dda4a102f', 13, 'theory', 'Fuentes, créditos y avisos legales', '{"bloques":[{"h":"Autoría"},{"p":"Contenido del curso, ejercicios, laboratorio y corrección automática: Departamento de Educación de Grupo de La Placeta (PlacetaEDU). Los casos y las cifras de los ejercicios son ficticios."},{"h":"Fuentes consultadas y recursos complementarios"},{"p":"Los recursos externos se enlazan, no se copian: pertenecen a sus titulares y se rigen por sus propias condiciones. Son complementarios y no sustituyen a las actividades evaluables."},{"fuentes":[{"titulo":"Tareas básicas en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/basic-tasks-in-excel","nota":"Módulo 1"},{"titulo":"Descripción general de las tablas de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/overview-of-excel-tables","nota":"Módulos 1 y 3"},{"titulo":"Dar formato a una tabla de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/format-an-excel-table","nota":"Módulo 1"},{"titulo":"Información general sobre fórmulas en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/overview-of-formulas-in-excel","nota":"Módulo 2"},{"titulo":"Crear una fórmula simple en Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/create-a-simple-formula-in-excel","nota":"Módulo 2"},{"titulo":"Usar Excel como calculadora","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/use-excel-as-your-calculator","nota":"Módulo 2"},{"titulo":"Función SUMA","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/sum-function","nota":"Módulos 2 y 4"},{"titulo":"SI (función SI)","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/if-function","nota":"Módulos 2 y 4"},{"titulo":"Crear un gráfico de principio a fin","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/create-a-chart-from-start-to-finish","nota":"Módulos 3 y 4"},{"titulo":"Documentación de LibreOffice en español (Guía de iniciación, capítulo Calc)","autor":"The Document Foundation","url":"https://documentation.libreoffice.org/es","nota":"Alternativa libre y gratuita compatible con .xlsx."}]},{"h":"Marcas"},{"p":"Microsoft y Excel son marcas comerciales del grupo de empresas Microsoft. LibreOffice es una marca registrada de The Document Foundation. Se citan solo para identificar los programas: este curso no está patrocinado, avalado ni afiliado a Microsoft ni a The Document Foundation."},{"h":"Programas y licencias"},{"p":"Puedes hacer el curso con cualquier hoja de cálculo que guarde en .xlsx. PlacetaEDU no proporciona licencias de Microsoft 365; LibreOffice es gratuito y de código abierto."},{"h":"Tus datos en el laboratorio"},{"p":"Al entregar el laboratorio se guardan tu nota, la corrección y la huella SHA-256 del archivo para detectar entregas copiadas. El archivo no se almacena. Más información en la política de privacidad de PlacetaEDU."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'presupuestos-excel') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'presupuestos-excel'), '1', 10, null, 100); end if; end $$;
insert into placetaedu.modules (id, course_id, position, title) values ('7c391aef-942d-5d61-822e-5e642f8b77f5', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), 0, 'Tu candidatura') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('b42cfafa-2884-58f1-8051-7daac013e1a3', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), '7c391aef-942d-5d61-822e-5e642f8b77f5', 0, 'theory', 'El currículum', '{"bloques":[{"p":"El currículum resume lo que puedes aportar a un puesto."},{"ul":["Datos de contacto imprescindibles.","Formación y experiencia, incluidas prácticas y voluntariado.","Competencias con ejemplos.","Una página bien ordenada suele bastar al empezar."]},{"p":"No inventes datos. Evita incluir información personal que no sea necesaria."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('a58bd349-bd4d-5150-883e-27da109b632c', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), '7c391aef-942d-5d61-822e-5e642f8b77f5', 1, 'lab', 'Tu carta de presentación', '{"bloques":[{"p":"Escribe una carta breve para un puesto ficticio."},{"ul":["Por qué te interesa.","Dos ejemplos de lo que aportas.","Disponibilidad y forma de contacto.","Pide a alguien que la revise."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('dbd69baf-bf1d-523b-8873-ec48a077ac25', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), 1, 'La entrevista') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('dd02fb40-6c2f-5778-8a6a-9862186d1d95', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), 'dbd69baf-bf1d-523b-8873-ec48a077ac25', 2, 'video', 'Cómo prepararla', '{"bloques":[{"p":"Preparar una entrevista reduce los nervios."},{"ul":["Infórmate sobre la entidad y el puesto.","Prepara ejemplos: situación, qué hiciste y resultado.","Piensa una pregunta para quien te entreviste.","Comprueba hora, lugar o enlace."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('0e7c733a-49ff-5f78-8c70-d292abe631cd', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), 'dbd69baf-bf1d-523b-8873-ec48a077ac25', 3, 'lab', 'Simulacro', '{"bloques":[{"p":"Ensaya con una persona de confianza."},{"ul":["Preséntate en un minuto.","Explica una dificultad que resolviste.","Responde qué te gustaría aprender.","Pide comentarios y repite."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d80d4037-e278-5555-8a1e-c983023ab962', (select id from placetaedu.courses where slug = 'primer-empleo-digital'), 'dbd69baf-bf1d-523b-8873-ec48a077ac25', 4, 'quiz', 'Repaso', '{}'::jsonb, true, 100, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('002cf44d-e3a9-5388-87dc-57b74139726b', 'd80d4037-e278-5555-8a1e-c983023ab962', 0, '¿Qué haces si no tienes experiencia laboral?', '[{"id":"a","text":"Inventarla"},{"id":"b","text":"Destacar formación, prácticas, voluntariado y proyectos"},{"id":"c","text":"Dejarlo en blanco"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('002cf44d-e3a9-5388-87dc-57b74139726b', 'b', 'También muestran lo que sabes hacer.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('bfba8399-d359-5a69-8a79-9ff80500919c', 'd80d4037-e278-5555-8a1e-c983023ab962', 1, '¿Cómo respaldas una competencia?', '[{"id":"a","text":"Con un ejemplo concreto"},{"id":"b","text":"Escribiéndola en mayúsculas"},{"id":"c","text":"Repitiéndola"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('bfba8399-d359-5a69-8a79-9ff80500919c', 'a', 'Un ejemplo la hace creíble.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('54785939-081e-5fd6-84cd-ad3c273fc4e5', 'd80d4037-e278-5555-8a1e-c983023ab962', 2, '¿Qué conviene hacer antes de la entrevista?', '[{"id":"a","text":"Informarte sobre el puesto"},{"id":"b","text":"Llegar sin saber dónde es"},{"id":"c","text":"Memorizar respuestas ajenas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('54785939-081e-5fd6-84cd-ad3c273fc4e5', 'a', 'Podrás relacionar lo que sabes con lo que piden.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('d0a0ebf8-f5e4-58e8-84e4-e75c1212eeec', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 0, 'Qué es la IA') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('01e76a9a-f4dc-57ab-878c-c5e0340d61f6', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 'd0a0ebf8-f5e4-58e8-84e4-e75c1212eeec', 0, 'theory', 'Conceptos básicos', '{"bloques":[{"p":"La inteligencia artificial (IA) es un conjunto de técnicas con las que un programa realiza tareas como reconocer imágenes, traducir o redactar."},{"h":"IA generativa"},{"p":"Los asistentes de texto generativos se han entrenado con grandes cantidades de texto. Producen respuestas prediciendo qué palabras encajan a continuación."},{"ul":["Pueden redactar, resumir, explicar y proponer ideas.","No comprenden como una persona ni saben por sí mismos si algo es verdad.","Una respuesta segura y bien escrita puede estar equivocada."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f19e042a-3a7c-5ae3-83b9-d28f4c43c14f', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 'd0a0ebf8-f5e4-58e8-84e4-e75c1212eeec', 1, 'video', 'Ejemplos del día a día', '{"bloques":[{"p":"Muchas herramientas habituales usan IA, a menudo sin anunciarlo."},{"ul":["Filtros de correo no deseado.","Recomendaciones de música o vídeos.","Traducción automática y subtítulos.","Asistentes que redactan o resumen textos."]},{"h":"Para pensar"},{"p":"Elige dos herramientas que uses. ¿Qué datos tuyos necesitan y qué ocurre si se equivocan?"}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('2ee0ff3c-f757-56bd-8d13-341b75c8fb87', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 1, 'Usarla bien') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('e31366f5-42ab-55a0-81df-b6616112e0dd', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), '2ee0ff3c-f757-56bd-8d13-341b75c8fb87', 2, 'theory', 'Cómo pedir las cosas', '{"bloques":[{"p":"Una petición clara ayuda a obtener una respuesta útil."},{"ul":["Contexto: para qué lo necesitas y a quién va dirigido.","Tarea: qué quieres exactamente.","Formato: extensión, lista, tabla o tono.","Ejemplo: muestra cómo es un buen resultado."]},{"h":"Ejemplo"},{"p":"En lugar de «háblame del reciclaje», prueba: «Explica en cinco puntos cómo separar residuos en casa, para un cartel dirigido a niños»."},{"p":"Si la respuesta no sirve, concreta qué falta y vuelve a pedirlo."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('98b157c5-2e82-5b43-816b-40482f79bfae', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), '2ee0ff3c-f757-56bd-8d13-341b75c8fb87', 3, 'lab', 'Practica con ejemplos', '{"bloques":[{"p":"Usa un asistente que tu centro o tú podáis utilizar. Si no tienes ninguno, escribe las peticiones en un documento."},{"ul":["Pide una explicación de un tema que domines y anota los errores.","Mejora la petición añadiendo destinatario y formato.","Compara las dos respuestas.","Comprueba un dato en una fuente fiable."]},{"p":"No introduzcas nombres, contraseñas, datos de salud ni documentos privados."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('b70f1b6d-3470-5ccf-8730-26eab669921d', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), '2ee0ff3c-f757-56bd-8d13-341b75c8fb87', 4, 'quiz', 'Usar la IA con criterio', '{}'::jsonb, true, 50, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('890ca81f-3905-5df7-8664-4dfb3ed98523', 'b70f1b6d-3470-5ccf-8730-26eab669921d', 0, '¿Qué hace un asistente de texto generativo?', '[{"id":"a","text":"Consulta siempre una base de verdades"},{"id":"b","text":"Genera texto prediciendo qué encaja a continuación"},{"id":"c","text":"Piensa igual que una persona"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('890ca81f-3905-5df7-8664-4dfb3ed98523', 'b', 'Genera texto probable, que no siempre es verdadero.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ea7cebe5-6a65-5478-8c5d-4eadba469a8d', 'b70f1b6d-3470-5ccf-8730-26eab669921d', 1, '¿Qué petición es más útil?', '[{"id":"a","text":"Cosas de historia"},{"id":"b","text":"Resume en 100 palabras las causas de este hecho, para alumnado de 14 años"},{"id":"c","text":"Hazlo bien"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ea7cebe5-6a65-5478-8c5d-4eadba469a8d', 'b', 'Concreta tarea, extensión y destinatario.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('faeacec1-43b4-5261-84c1-e93738c86538', 'b70f1b6d-3470-5ccf-8730-26eab669921d', 2, 'La respuesta incluye una cifra importante. ¿Qué haces?', '[{"id":"a","text":"La compruebo en una fuente fiable"},{"id":"b","text":"La copio porque suena segura"},{"id":"c","text":"Pido que la ponga en negrita"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('faeacec1-43b4-5261-84c1-e93738c86538', 'a', 'El tono seguro no garantiza que el dato sea correcto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fa5cca1a-775f-5258-876e-eecf1da0810d', 'b70f1b6d-3470-5ccf-8730-26eab669921d', 3, '¿Qué no conviene escribir en un asistente?', '[{"id":"a","text":"Una duda de gramática"},{"id":"b","text":"Los datos médicos de otra persona"},{"id":"c","text":"Una receta inventada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fa5cca1a-775f-5258-876e-eecf1da0810d', 'b', 'Los datos personales y sensibles deben protegerse.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('bc17b729-4e8b-591a-870f-aed1a980727d', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 2, 'Riesgos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('6d614228-a538-5fcc-89b8-57f690210f6a', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 'bc17b729-4e8b-591a-870f-aed1a980727d', 5, 'theory', 'Errores, sesgos y privacidad', '{"bloques":[{"p":"La IA puede inventar datos, citas o fuentes que parecen reales."},{"h":"Sesgos"},{"p":"Si los datos de entrenamiento reflejan prejuicios, las respuestas pueden repetirlos. Pregúntate quién falta o qué se da por supuesto."},{"h":"Privacidad y honestidad"},{"ul":["Comparte solo lo imprescindible.","Revisa las condiciones y los ajustes de datos de la herramienta.","Indica que has usado IA cuando tu centro o tu trabajo lo pidan.","Las decisiones importantes necesitan revisión humana."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d781890d-ffbf-57b0-8f45-87c5064f0f10', (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia'), 'bc17b729-4e8b-591a-870f-aed1a980727d', 6, 'quiz', 'Comprueba lo aprendido', '{}'::jsonb, true, 50, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('de42381f-0b85-5814-8191-afa22c23f668', 'd781890d-ffbf-57b0-8f45-87c5064f0f10', 0, 'La IA cita un libro que no encuentras en ninguna parte. ¿Qué es lo más probable?', '[{"id":"a","text":"Que sea un libro secreto"},{"id":"b","text":"Que haya inventado la referencia"},{"id":"c","text":"Que tu búsqueda sea ilegal"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('de42381f-0b85-5814-8191-afa22c23f668', 'b', 'Puede generar referencias falsas con aspecto real.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('78aed8db-0cb9-5a03-8a91-033d93c0f571', 'd781890d-ffbf-57b0-8f45-87c5064f0f10', 1, '¿De dónde puede venir un sesgo?', '[{"id":"a","text":"De los datos con los que se entrenó"},{"id":"b","text":"Del color de la pantalla"},{"id":"c","text":"De la batería"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('78aed8db-0cb9-5a03-8a91-033d93c0f571', 'a', 'Los datos de entrenamiento pueden contener prejuicios.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2fd41a6d-1c0c-585d-82ea-fd604bc0303c', 'd781890d-ffbf-57b0-8f45-87c5064f0f10', 2, '¿Quién responde de un trabajo hecho con ayuda de IA?', '[{"id":"a","text":"Nadie"},{"id":"b","text":"La persona que lo presenta"},{"id":"c","text":"El teclado"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2fd41a6d-1c0c-585d-82ea-fd604bc0303c', 'b', 'Revisar y responder del resultado sigue siendo cosa tuya.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('afe1007d-ec81-5658-8e00-390a28baa397', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 0, 'Cuentas seguras') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('0ed8e905-6a7c-53e1-8f16-39b1715a4299', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 'afe1007d-ec81-5658-8e00-390a28baa397', 0, 'theory', 'Contraseñas y gestores', '{"bloques":[{"p":"Tu contraseña es la llave de tu cuenta. Si usas la misma en varios sitios y uno de ellos sufre una filtración, quien la consiga puede probarla en todos los demás."},{"h":"Qué hace fuerte a una contraseña"},{"ul":["Que sea larga: una frase de varias palabras al azar es fácil de recordar y difícil de adivinar.","Que sea única: una distinta para cada cuenta.","Que no contenga datos tuyos, como nombres, fechas o tu mascota."]},{"h":"Gestores de contraseñas"},{"p":"Un gestor genera y guarda contraseñas distintas para cada servicio. Solo necesitas recordar una contraseña principal, que debe ser larga y no usarse en ningún otro sitio."},{"h":"Practica"},{"p":"Elige tu cuenta de correo y comprueba que su contraseña no la usas en ningún otro servicio. El correo es prioritario porque sirve para recuperar las demás cuentas. No escribas tu contraseña en PlacetaEDU ni se la digas a nadie."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('cce912e8-8539-594d-8d3d-60a6df878315', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 'afe1007d-ec81-5658-8e00-390a28baa397', 1, 'video', 'Doble verificación', '{"bloques":[{"p":"La doble verificación pide una segunda prueba además de la contraseña. Aunque alguien averigüe tu contraseña, le faltará esa segunda prueba."},{"h":"Formas habituales"},{"ul":["Aplicación de autenticación que genera códigos temporales.","Llave de seguridad física o clave de acceso (passkey) en tu dispositivo.","Código por SMS: protege menos que las anteriores, pero es mejor que nada."]},{"h":"Cuidado"},{"p":"Nadie legítimo te pedirá que le dictes un código de verificación. Si te lo piden por teléfono o mensaje, es un intento de fraude. Guarda también los códigos de recuperación en un lugar seguro."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('30fef219-b0fb-5aaa-8b4b-f6b09e6e89b8', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 1, 'Estafas en línea') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('e3b070bd-c669-5d10-8a09-193820fe5a88', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), '30fef219-b0fb-5aaa-8b4b-f6b09e6e89b8', 2, 'image', 'Phishing y fraudes', '{"bloques":[{"p":"El phishing es un engaño: un mensaje que se hace pasar por alguien de confianza para que entregues datos, dinero o acceso."},{"h":"Señales de alarma"},{"ul":["Prisa o amenaza: «tu cuenta se cerrará hoy».","Premios o devoluciones que no esperabas.","Dirección del remitente o enlace que no coincide con la entidad real.","Petición de contraseñas, códigos o datos bancarios."]},{"h":"Ejemplo ficticio"},{"p":"«Tu paquete está retenido. Paga la tasa en las próximas dos horas en paquetes-envio.ejemplo». Hay urgencia, un pago inesperado y un dominio extraño."},{"h":"Qué hacer"},{"p":"No pulses el enlace. Entra en el servicio escribiendo tú la dirección o usando su aplicación oficial. Si ya diste datos, cambia la contraseña y avisa a tu banco si hay datos de pago. En España puedes consultar el servicio 017 de INCIBE."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('5784778c-d2fd-5a18-8075-acc6aa6f19aa', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), '30fef219-b0fb-5aaa-8b4b-f6b09e6e89b8', 3, 'quiz', 'Detecta el fraude', '{}'::jsonb, true, 50, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('cf3a89a8-73e0-574d-8477-65d3ae4cc5ba', '5784778c-d2fd-5a18-8075-acc6aa6f19aa', 0, 'Recibes un SMS que exige pagar en una hora para no perder un paquete. ¿Qué haces?', '[{"id":"a","text":"Pago rápido para no perderlo"},{"id":"b","text":"Compruebo el envío en la web oficial, sin usar el enlace"},{"id":"c","text":"Respondo pidiendo más datos"},{"id":"d","text":"Reenvío el enlace a un amigo para que lo pruebe"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('cf3a89a8-73e0-574d-8477-65d3ae4cc5ba', 'b', 'La urgencia es una señal de fraude. Comprueba la información por un canal que tú elijas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b542f8fe-b13f-5bcd-886c-d9326f8ce019', '5784778c-d2fd-5a18-8075-acc6aa6f19aa', 1, 'Alguien que dice ser de tu banco te pide el código que acaba de llegarte. ¿Qué haces?', '[{"id":"a","text":"Se lo doy si sabe mi nombre"},{"id":"b","text":"Le doy solo la mitad"},{"id":"c","text":"No se lo doy y cuelgo"},{"id":"d","text":"Lo envío por correo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b542f8fe-b13f-5bcd-886c-d9326f8ce019', 'c', 'Los códigos de verificación son personales. Ninguna entidad legítima te los pide.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('209d6f99-7432-5d59-86ca-a1c90cfb2949', '5784778c-d2fd-5a18-8075-acc6aa6f19aa', 2, '¿Cuál de estas es una señal típica de phishing?', '[{"id":"a","text":"Un enlace cuyo dominio no es el de la entidad"},{"id":"b","text":"Un mensaje que no te pide nada"},{"id":"c","text":"Una carta con tu horario de clase"},{"id":"d","text":"Un recordatorio que tú programaste"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('209d6f99-7432-5d59-86ca-a1c90cfb2949', 'a', 'Revisa siempre a qué dominio lleva el enlace.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a72214ee-bd0f-5b97-8f67-96e2b94de590', '5784778c-d2fd-5a18-8075-acc6aa6f19aa', 3, 'Has introducido tu contraseña en una web falsa. ¿Qué es lo primero?', '[{"id":"a","text":"Esperar a ver si pasa algo"},{"id":"b","text":"Borrar el historial"},{"id":"c","text":"Cambiar esa contraseña desde la web auténtica"},{"id":"d","text":"Apagar el router una semana"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a72214ee-bd0f-5b97-8f67-96e2b94de590', 'c', 'Cambia la contraseña cuanto antes, también donde la hayas repetido, y activa la doble verificación.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('b0682b80-83d2-5861-8521-0ffb45848360', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 2, 'Privacidad') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('90a5a535-ae3e-5b00-8849-f5fc1b8df41a', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 'b0682b80-83d2-5861-8521-0ffb45848360', 4, 'lab', 'Ajustes de privacidad', '{"bloques":[{"p":"En este laboratorio revisas una cuenta tuya, una red social o de correo, y reduces la información que compartes."},{"h":"Pasos"},{"ul":["Abre los ajustes de privacidad y comprueba quién puede ver tus publicaciones y tus datos de contacto.","Revisa qué aplicaciones de terceros tienen acceso y retira las que no uses.","Consulta las sesiones abiertas y cierra las que no reconozcas.","Desactiva la ubicación en las publicaciones si no la necesitas."]},{"p":"No hace falta que envíes capturas ni datos. Marca la unidad como hecha cuando termines."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('83af3858-0630-57d4-8277-8f2483ce9ac7', (select id from placetaedu.courses where slug = 'seguridad-digital-basica'), 'b0682b80-83d2-5861-8521-0ffb45848360', 5, 'quiz', 'Repaso final', '{}'::jsonb, true, 50, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('10654acf-06c2-5536-8a55-344dca9aadd4', '83af3858-0630-57d4-8277-8f2483ce9ac7', 0, '¿Qué práctica protege mejor tus cuentas?', '[{"id":"a","text":"Una contraseña corta que cambias cada semana"},{"id":"b","text":"Una contraseña larga y distinta en cada cuenta"},{"id":"c","text":"La misma contraseña muy complicada en todas"},{"id":"d","text":"Apuntarla en el perfil público"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('10654acf-06c2-5536-8a55-344dca9aadd4', 'b', 'Longitud y no repetirla evitan que una filtración afecte a todas tus cuentas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('bf3c37eb-982c-5554-81bf-b48901970a31', '83af3858-0630-57d4-8277-8f2483ce9ac7', 1, '¿Para qué sirve la doble verificación?', '[{"id":"a","text":"Para entrar sin contraseña en cualquier equipo"},{"id":"b","text":"Para exigir una segunda prueba además de la contraseña"},{"id":"c","text":"Para ir más rápido en internet"},{"id":"d","text":"Para ocultar tu nombre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('bf3c37eb-982c-5554-81bf-b48901970a31', 'b', 'Añade una barrera aunque conozcan tu contraseña.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('91b0a85c-d31f-5612-8382-91bdffab6757', '83af3858-0630-57d4-8277-8f2483ce9ac7', 2, '¿Qué haces con una aplicación antigua que aún tiene acceso a tu cuenta?', '[{"id":"a","text":"Retirarle el acceso"},{"id":"b","text":"Dejarla por si acaso"},{"id":"c","text":"Compartirle tu contraseña"},{"id":"d","text":"Hacerla pública"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('91b0a85c-d31f-5612-8382-91bdffab6757', 'a', 'Cada acceso de más es un riesgo de más.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f973e229-0584-5717-839e-cd31a3df5ee2', '83af3858-0630-57d4-8277-8f2483ce9ac7', 3, '¿Qué cuenta conviene proteger primero?', '[{"id":"a","text":"La de un juego que ya no usas"},{"id":"b","text":"La de correo, porque permite recuperar otras"},{"id":"c","text":"Ninguna es más importante"},{"id":"d","text":"La de una tienda visitada una vez"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f973e229-0584-5717-839e-cd31a3df5ee2', 'b', 'Quien controla tu correo puede restablecer otras contraseñas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;


-- ===== cierre de permisos
revoke execute on all functions in schema placetaedu from public;
grant execute on function placetaedu.jwt(), placetaedu.uid(), placetaedu.role() to edu_user, edu_server, anon;
-- El servidor solo ejecuta sus funciones; no lee ni escribe tablas.
grant execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text),
  placetaedu.enqueue_inactivity_reminders(int, int), placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(),
  placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean),
  placetaedu.issue_certificate(uuid) to edu_server;
grant execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) to edu_server;
revoke execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) from edu_user;
grant execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) to edu_server;
revoke execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) from edu_user;
grant execute on function placetaedu.postbeca_list(text), placetaedu.postbeca_assign(text, uuid) to edu_server;
revoke execute on function placetaedu.postbeca_list(text), placetaedu.postbeca_assign(text, uuid) from edu_user;
grant execute on function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text, text) to edu_server;
revoke execute on function placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text, text) from edu_user;

grant execute on function placetaedu.postbeca_auto_set(text, boolean), placetaedu.postbeca_auto_state(text), placetaedu.postbeca_cron_list(), placetaedu.postbeca_cron_assign(uuid), placetaedu.postbeca_cron_result(uuid, text, uuid, text, text) to edu_server;
revoke execute on function placetaedu.postbeca_auto_set(text, boolean), placetaedu.postbeca_auto_state(text), placetaedu.postbeca_cron_list(), placetaedu.postbeca_cron_assign(uuid), placetaedu.postbeca_cron_result(uuid, text, uuid, text, text) from edu_user;

grant execute on function placetaedu.postbeca_list(text) to edu_server;
revoke execute on function placetaedu.postbeca_list(text) from edu_user;

grant execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) to edu_server;
revoke execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) from edu_user;

grant execute on function placetaedu.email_set_news(uuid, boolean), placetaedu.enqueue_course_digest(int, int) to edu_server;
revoke execute on function placetaedu.email_set_news(uuid, boolean), placetaedu.enqueue_course_digest(int, int) from edu_user;

grant execute on function placetaedu.auth_selector_set(text, text, boolean), placetaedu.auth_account_save(text, text, text, text, text) to edu_server;
revoke execute on function placetaedu.auth_selector_set(text, text, boolean), placetaedu.auth_account_save(text, text, text, text, text) from edu_user;

revoke execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text),
  placetaedu.enqueue_inactivity_reminders(int, int), placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(),
  placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean) from edu_user;
commit;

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


-- ===== 0029_soporte_cisco.sql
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


-- ===== 0030_certificado_y_pagos.sql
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


-- ===== 0031_postbeca_motivo.sql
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


-- ===== 0032_pagos_para_todos.sql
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


-- ===== 0033_office_temp.sql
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


-- ===== seed.sql
-- Generado por scripts/gen-seed.mjs desde src/data/courses.json. No editar a mano.
-- Cursos de la plataforma (sin propietario). Se aplica despues de las migraciones.
insert into placetaedu.courses
  (slug, title, summary, description, modality, status, hours, audience, tone, glyph, objectives, syllabus, passing_grade, progress_mode, tipo, postbeca_prevista)
values
('presupuestos-excel', 'Cómo crear presupuestos en Excel', 'Microcurso práctico: organiza ingresos y gastos, calcula con fórmulas y entrega un presupuesto que se corrige automáticamente.', 'Aprende a crear, organizar, calcular y presentar presupuestos con una hoja de cálculo: fórmulas, operaciones, tablas de ingresos y gastos, saldo y porcentaje de gasto. Terminas con el laboratorio LAB-EXC-01, el presupuesto de un evento ficticio que la plataforma corrige al subirlo comprobando las fórmulas, no solo las cifras. Funciona con Microsoft Excel o con LibreOffice Calc.', 'open'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 3, 'public'::placetaedu.course_audience, 'b', 'sheet', '["Identificar los elementos principales de una hoja de cálculo","Introducir, organizar y dar formato a datos","Aplicar fórmulas y operaciones matemáticas","Crear tablas de ingresos y gastos","Calcular presupuestos, saldos y desviaciones","Elaborar un presupuesto completo y comprensible"]'::jsonb, '[{"title":"Introducción a las hojas de cálculo","units":[{"title":"Qué es una hoja de cálculo","kind":"Teoría"},{"title":"Crear, organizar y dar formato","kind":"Teoría"},{"title":"Ejercicio 1: identifica los elementos","kind":"Cuestionario"},{"title":"Actividad: completa tu primer presupuesto","kind":"Laboratorio"}]},{"title":"Fórmulas y operaciones","units":[{"title":"Fórmulas y operaciones básicas","kind":"Teoría"},{"title":"Funciones y referencias","kind":"Teoría"},{"title":"Ejercicios 2, 3 y 4","kind":"Cuestionario"}]},{"title":"Tablas de ingresos y gastos","units":[{"title":"Qué es un presupuesto","kind":"Teoría"},{"title":"Estructura de un presupuesto","kind":"Imágenes"},{"title":"Ejercicios 5 y 6","kind":"Cuestionario"}]},{"title":"Práctica final","units":[{"title":"Caso práctico: jornada deportiva","kind":"Teoría"},{"title":"LAB-EXC-01: presupuesto de un evento","kind":"Laboratorio"},{"title":"Test final","kind":"Cuestionario"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'microcurso', 100),
('ciberseguridad-proteccion-datos', 'Ciberseguridad y protección de datos', 'Detecta fraudes, protege tus cuentas y dispositivos y responde a incidentes con laboratorios interactivos. Incluye la opción del curso Cisco «Conciencia digital».', 'Un curso práctico para protegerte en internet y proteger los datos de los demás: fundamentos de ciberseguridad, malware y phishing, cuentas y dispositivos seguros, privacidad y protección de datos (RGPD) y respuesta a incidentes. Tres laboratorios interactivos corregidos al momento, actividades y un examen final de 20 preguntas. Puedes completar, además, el curso gratuito «Conciencia digital» de Cisco Networking Academy.', 'cisco'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 15, 'public'::placetaedu.course_audience, 'c', 'shield', '["Explicar qué protege la ciberseguridad y cómo se produce un ataque","Reconocer malware, phishing y otras técnicas de ingeniería social","Configurar cuentas y dispositivos de forma segura","Conocer y ejercer los derechos de protección de datos","Actuar ante incidentes y brechas de datos con el orden correcto"]'::jsonb, '[{"title":"Fundamentos de ciberseguridad","units":[{"title":"Qué es la ciberseguridad","kind":"Teoría"},{"title":"Capas de protección","kind":"Imágenes"},{"title":"Riesgos, amenazas y vulnerabilidades","kind":"Teoría"},{"title":"Test del módulo 1","kind":"Cuestionario"}]},{"title":"Malware, phishing y amenazas","units":[{"title":"Tipos de malware","kind":"Teoría"},{"title":"Phishing e ingeniería social","kind":"Teoría"},{"title":"Actividad: reconoce amenazas","kind":"Cuestionario"},{"title":"Actividad: identifica fraudes","kind":"Cuestionario"},{"title":"LAB-CIB-01: identificación de phishing","kind":"Laboratorio"}]},{"title":"Protección de cuentas y dispositivos","units":[{"title":"Contraseñas, gestores y verificación en dos pasos","kind":"Teoría"},{"title":"Dispositivos seguros","kind":"Teoría"},{"title":"Actividad: analiza permisos","kind":"Cuestionario"},{"title":"LAB-CIB-02: configuración segura","kind":"Laboratorio"}]},{"title":"Privacidad y protección de datos","units":[{"title":"Tus datos y tus derechos","kind":"Teoría"},{"title":"Privacidad en redes y huella digital","kind":"Teoría"},{"title":"Brechas de datos en una asociación","kind":"Teoría"},{"title":"Test del módulo 4","kind":"Cuestionario"}]},{"title":"Evaluación práctica","units":[{"title":"Cómo responder a un incidente","kind":"Teoría"},{"title":"LAB-CIB-03: resolución de incidentes simulados","kind":"Laboratorio"},{"title":"Curso Cisco: Conciencia digital","kind":"Teoría"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'curso', 100),
('placeta-one-administracion', 'Placeta One para la administración', 'Formación para el personal de la administración: cuentas, permisos, operaciones, fondos, becas y bonos en Placeta One. Solo con código de inscripción; 7 plazas con PostBeca.', 'Curso interno para el personal de la administración del Grupo de La Placeta que trabaja con Placeta One: quién decide qué, identificadores (PlacetaID, DIP y CIP), cuentas y permisos, operaciones y seguridad, fondos y PostBecas, bonos y subvenciones, nóminas y documentos. Cinco módulos con tests y un examen final de 20 preguntas. La inscripción es solo con el código que te da tu instructor o la administración.', 'convenio'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 8, 'public'::placetaedu.course_audience, 'a', 'briefcase', '["Explicar qué decide Placeta One y qué muestra cada banca","Distinguir PlacetaID, DIP y CIP y usarlos bien","Conceder permisos con criterio y proteger las claves de API","Operar con seguridad y dejar rastro en la auditoría","Crear y controlar fondos, becas y bonos"]'::jsonb, '[{"title":"Placeta One y su entorno","units":[{"title":"Qué es Placeta One","kind":"Teoría"},{"title":"Quién es quién: PlacetaID, DIP y CIP","kind":"Teoría"},{"title":"Test del módulo 1","kind":"Cuestionario"}]},{"title":"Personas, cuentas y permisos","units":[{"title":"Cuentas y roles","kind":"Teoría"},{"title":"Permisos y funciones por cargo","kind":"Teoría"},{"title":"Claves de API y permisos mínimos","kind":"Teoría"},{"title":"Test del módulo 2","kind":"Cuestionario"}]},{"title":"Operaciones y seguridad","units":[{"title":"Operaciones: confirmar, rechazar y revisar","kind":"Teoría"},{"title":"Seguridad: sesiones, claves y datos","kind":"Teoría"},{"title":"Auditoría: dejar rastro de lo que se hace","kind":"Teoría"},{"title":"Test del módulo 3","kind":"Cuestionario"}]},{"title":"Fondos, becas, bonos y subvenciones","units":[{"title":"Fondos y PostBecas","kind":"Teoría"},{"title":"Bonos y subvenciones","kind":"Teoría"},{"title":"Dotar, ampliar y cerrar con control","kind":"Teoría"},{"title":"Test del módulo 4","kind":"Cuestionario"}]},{"title":"Nóminas, documentos y casos","units":[{"title":"Nóminas, presupuestos y organigrama","kind":"Teoría"},{"title":"Contratos, documentos y privacidad","kind":"Teoría"},{"title":"Casos prácticos de la administración","kind":"Teoría"},{"title":"Test del módulo 5","kind":"Cuestionario"},{"title":"Fuentes, créditos y avisos","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'curso', 227),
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
('emprendimiento-digital', 'Emprendimiento digital', 'De la idea al plan: valida una propuesta, organiza tus recursos y da tus primeros pasos.', 'Curso exclusivo para la comunidad de Placeta Joven para convertir una idea en un plan sencillo: propuesta de valor, recursos y primeros pasos.', 'open'::placetaedu.course_modality, 'archived'::placetaedu.publish_status, 12, 'placeta_joven'::placetaedu.course_audience, 'd', 'rocket', '["Formular y validar una idea","Organizar recursos y tareas","Elaborar un plan de primeros pasos"]'::jsonb, '[{"title":"La idea","units":[{"title":"Propuesta de valor","kind":"Teoría"},{"title":"Valida tu idea","kind":"Laboratorio"}]},{"title":"El plan","units":[{"title":"Recursos y tareas","kind":"Teoría"},{"title":"Plan de primeros pasos","kind":"Laboratorio"},{"title":"Repaso","kind":"Cuestionario"}]}]'::jsonb, 50, 'percent', null, null),
('verificar-antes-de-compartir', 'Verificar antes de compartir', 'Microcurso para detectar bulos, comprobar fuentes e imágenes y actuar con criterio antes de reenviar. Todo se corrige automáticamente.', 'Aprende a distinguir error y desinformación, a frenar los sesgos que nos hacen creer y compartir, a contrastar fuentes con lectura lateral, a revisar imágenes, vídeos, gráficas y contenido creado con IA, y a corregir sin pelear. Cada módulo termina con un test o caso práctico de corrección automática y un examen final. Los casos son ficticios.', 'open'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 4, 'public'::placetaedu.course_audience, 'a', 'shield', '["Distinguir información errónea, desinformación y contenido sacado de contexto","Reconocer los sesgos y las emociones que favorecen compartir sin comprobar","Contrastar una fuente con lectura lateral","Comprobar imágenes, vídeos, gráficas y contenido creado con IA","Actuar y corregir de forma responsable ante un bulo"]'::jsonb, '[{"title":"Desinformación y sesgos","units":[{"title":"Desinformación, bulos y errores","kind":"Teoría"},{"title":"Sesgos y emociones que nos engañan","kind":"Teoría"},{"title":"Test del módulo 1","kind":"Cuestionario"}]},{"title":"Comprobar fuentes y contenidos","units":[{"title":"Lectura lateral y fuentes","kind":"Teoría"},{"title":"Imágenes, vídeos, gráficas y contenido de IA","kind":"Teoría"},{"title":"Actividad: comprueba estos casos","kind":"Cuestionario"}]},{"title":"Actuar con criterio","units":[{"title":"Qué hacer cuando descubres un bulo","kind":"Teoría"},{"title":"Caso práctico: la cadena del grupo","kind":"Cuestionario"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'microcurso', 100),
('contrasenas-y-doble-verificacion', 'Contraseñas, doble verificación y gestores', 'Microcurso práctico: crea contraseñas fuertes, usa un gestor, activa la doble verificación y configura un móvil de prueba con corrección automática.', 'Aprende qué hace fuerte a una contraseña, cómo usar un gestor, qué hacer ante una filtración, qué tipos de doble verificación existen y cómo recuperar el acceso. Terminas con el laboratorio LAB-CIB-02 sobre una cuenta y un móvil ficticios, corregido al instante. No se usa ninguna cuenta real.', 'open'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 4, 'public'::placetaedu.course_audience, 'c', 'lock', '["Crear y gestionar contraseñas largas y únicas","Usar un gestor de contraseñas y reaccionar ante una filtración","Elegir y activar la doble verificación adecuada","Preparar la recuperación del acceso","Configurar bloqueo, copias y permisos de un móvil"]'::jsonb, '[{"title":"Contraseñas y gestores","units":[{"title":"Qué hace fuerte a una contraseña","kind":"Teoría"},{"title":"Gestores de contraseñas y filtraciones","kind":"Teoría"},{"title":"Test del módulo 1","kind":"Cuestionario"}]},{"title":"Doble verificación y recuperación","units":[{"title":"Segundo factor: tipos y límites","kind":"Teoría"},{"title":"Recuperar y proteger el acceso","kind":"Teoría"},{"title":"Test del módulo 2","kind":"Cuestionario"}]},{"title":"Laboratorio de configuración","units":[{"title":"Antes del laboratorio: qué vas a configurar","kind":"Teoría"},{"title":"LAB-CIB-02: configuración segura","kind":"Laboratorio"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'microcurso', 100),
('ia-generativa-pedir-bien-revisar-mejor', 'IA generativa: pedir bien y revisar mejor', 'Microcurso para usar asistentes de IA con criterio: pedir con claridad, proteger tus datos y comprobar lo que responde. Corrección automática.', 'Entiende qué hace y qué no hace la IA generativa, cómo pedir con objetivo, contexto, condiciones y formato, qué datos no introducir y cómo comprobar hechos, citas y cuentas antes de usar un resultado. No requiere cuenta en ninguna herramienta: los casos y textos son ficticios.', 'open'::placetaedu.course_modality, 'draft'::placetaedu.publish_status, 4, 'public'::placetaedu.course_audience, 'd', 'spark', '["Explicar con sencillez cómo funciona un asistente de IA y sus límites","Proteger los datos personales y confidenciales al usarlo","Redactar peticiones claras y mejorarlas paso a paso","Comprobar datos, citas, enlaces y cuentas","Decidir qué usar, qué corregir y qué descartar"]'::jsonb, '[{"title":"Qué es la IA generativa","units":[{"title":"Qué es y cómo funciona la IA generativa","kind":"Teoría"},{"title":"Privacidad, límites y uso responsable","kind":"Teoría"},{"title":"Test del módulo 1","kind":"Cuestionario"}]},{"title":"Pedir bien","units":[{"title":"Pedir bien: instrucción, contexto y formato","kind":"Teoría"},{"title":"Plantillas y errores frecuentes al pedir","kind":"Teoría"},{"title":"Test del módulo 2","kind":"Cuestionario"}]},{"title":"Revisar mejor","units":[{"title":"Comprobar hechos, datos y citas","kind":"Teoría"},{"title":"Sesgos, estilo propio y decisión final","kind":"Teoría"},{"title":"Caso práctico: el texto con errores","kind":"Cuestionario"},{"title":"Fuentes, créditos y avisos legales","kind":"Teoría"}]}]'::jsonb, 60, 'percent', 'microcurso', 100)
on conflict (slug) do update set
  title = excluded.title, summary = excluded.summary, description = excluded.description, modality = excluded.modality, hours = excluded.hours,
  audience = excluded.audience, tone = excluded.tone, glyph = excluded.glyph, objectives = excluded.objectives, syllabus = excluded.syllabus,
  passing_grade = excluded.passing_grade, progress_mode = excluded.progress_mode,
  tipo = coalesce(excluded.tipo, placetaedu.courses.tipo), postbeca_prevista = coalesce(excluded.postbeca_prevista, placetaedu.courses.postbeca_prevista);


-- ===== seed-contenidos.sql
-- Generado por scripts/gen-contenidos.mjs. No editar a mano. Se aplica despues de seed.sql.
-- BORRADOR DIDACTICO: requiere revision pedagogica antes de publicarse.

insert into placetaedu.modules (id, course_id, position, title) values ('8d20d526-b219-5ecb-8562-87f5006174e9', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 0, 'Fundamentos de ciberseguridad') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('78f7a9cb-d4b7-5e6d-8092-a8b07c5d629f', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '8d20d526-b219-5ecb-8562-87f5006174e9', 0, 'theory', 'Qué es la ciberseguridad', '{"bloques":[{"p":"La ciberseguridad es el conjunto de hábitos, herramientas y procedimientos que protegen la información y los dispositivos frente a accesos no autorizados, robos, daños o interrupciones. No es solo cosa de técnicos: la mayoría de los incidentes empiezan con un descuido de una persona."},{"h":"Tres propiedades que hay que proteger"},{"tabla":{"cabecera":["Propiedad","Qué significa","Ejemplo de ataque"],"filas":[["Confidencialidad","Solo accede quien debe","Alguien lee tu correo con tu contraseña robada"],["Integridad","La información no se altera sin permiso","Cambian el IBAN de una factura"],["Disponibilidad","Puedes usarla cuando la necesitas","Un ransomware cifra los archivos"]]}},{"h":"Por qué te afecta"},{"ul":["Tus cuentas valen dinero: se venden, se usan para estafar a tus contactos o para pedir préstamos a tu nombre.","Tus dispositivos guardan fotos, documentos, contraseñas y acceso al banco.","En una asociación o empresa, un fallo tuyo puede exponer los datos de otras personas."]},{"aviso":"Si tienes dudas o crees que has sufrido un incidente, en España puedes llamar gratis al 017, la línea de ayuda en ciberseguridad de INCIBE (también por WhatsApp en el 900 116 117 y por Telegram en @INCIBE017). Es confidencial."},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Tu Ayuda en Ciberseguridad (017)","autor":"INCIBE","url":"https://www.incibe.es/linea-de-ayuda-en-ciberseguridad"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('9b51a94f-8e38-5388-83d0-dcfe5f902f7b', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '8d20d526-b219-5ecb-8562-87f5006174e9', 1, 'image', 'Capas de protección', '{"bloques":[{"p":"Ninguna medida es perfecta. La seguridad funciona por capas: si una falla, la siguiente frena el ataque."},{"diagrama":{"tipo":"anillo","titulo":"Defensa en capas","alt":"Capas de protección alrededor de tus datos: personas, cuentas, dispositivos, red y copias.","nodos":["Tus datos","Hábitos y atención","Cuentas (contraseña y 2FA)","Dispositivo actualizado","Red y Wi-Fi","Copias de seguridad"]}},{"diagrama":{"tipo":"flujo","titulo":"Cómo suele empezar un ataque","alt":"Mensaje engañoso, clic, robo de credenciales o malware, y uso de la cuenta o del equipo.","nodos":["Mensaje engañoso","Clic o descarga","Robo de claves o malware","Uso de tu cuenta o de tu equipo"]}}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('aa86b96b-db2b-521b-83d2-a13d4271d60b', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '8d20d526-b219-5ecb-8562-87f5006174e9', 2, 'theory', 'Riesgos, amenazas y vulnerabilidades', '{"bloques":[{"tabla":{"cabecera":["Concepto","Definición","Ejemplo"],"filas":[["Amenaza","Algo o alguien que puede causar daño","Un grupo que envía phishing masivo"],["Vulnerabilidad","Debilidad que la amenaza puede aprovechar","Usar la misma contraseña en todo"],["Riesgo","Probabilidad de que ocurra por el impacto que tendría","Alto: contraseña repetida y cuenta del banco"],["Incidente","El daño ya se ha producido","Alguien ha entrado en tu correo"]]}},{"p":"Reducir el riesgo es cerrar vulnerabilidades (actualizar, usar contraseñas únicas, activar la verificación en dos pasos) y limitar el impacto (copias de seguridad, permisos mínimos)."},{"h":"Tipos de atacante"},{"ul":["Delincuencia organizada que busca dinero (fraudes, ransomware).","Personas oportunistas que aprovechan descuidos.","Alguien de tu entorno con acceso a tus dispositivos."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4ea72890-30c7-589c-878f-87529fef3754', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '8d20d526-b219-5ecb-8562-87f5006174e9', 3, 'quiz', 'Test del módulo 1', '{}'::jsonb, true, 4, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('de3b2189-10fb-566d-8895-7d23730f3210', '4ea72890-30c7-589c-878f-87529fef3754', 0, '¿Qué propiedad se pierde si alguien lee tus mensajes sin permiso?', '[{"id":"a","text":"Integridad"},{"id":"b","text":"Confidencialidad"},{"id":"c","text":"Disponibilidad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('de3b2189-10fb-566d-8895-7d23730f3210', 'b', 'La confidencialidad garantiza que solo accede quien debe.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('91b036e3-bc05-50f6-8c03-627e96e16918', '4ea72890-30c7-589c-878f-87529fef3754', 1, 'Un ransomware cifra los archivos de la asociación. ¿Qué propiedad ataca sobre todo?', '[{"id":"a","text":"Disponibilidad"},{"id":"b","text":"Confidencialidad"},{"id":"c","text":"Ninguna"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('91b036e3-bc05-50f6-8c03-627e96e16918', 'a', 'Impide usar la información cuando se necesita.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fb32f070-e32d-5a2f-8f17-cd92abada6c7', '4ea72890-30c7-589c-878f-87529fef3754', 2, 'Usar la misma contraseña en todos los servicios es…', '[{"id":"a","text":"Una amenaza"},{"id":"b","text":"Una vulnerabilidad"},{"id":"c","text":"Un incidente"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fb32f070-e32d-5a2f-8f17-cd92abada6c7', 'b', 'Es una debilidad que un atacante puede aprovechar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4b2a307e-c35b-55b5-8f71-0273aebd9edd', '4ea72890-30c7-589c-878f-87529fef3754', 3, '¿Qué significa «defensa en capas»?', '[{"id":"a","text":"Usar un único antivirus muy bueno"},{"id":"b","text":"Combinar varias medidas para que, si una falla, otra frene el ataque"},{"id":"c","text":"Cambiar de móvil cada año"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4b2a307e-c35b-55b5-8f71-0273aebd9edd', 'b', 'Ninguna medida es perfecta por sí sola.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('83782187-8037-5b92-8e43-fec896490ded', '4ea72890-30c7-589c-878f-87529fef3754', 4, '¿Qué servicio público y gratuito te asesora en España ante un problema de ciberseguridad?', '[{"id":"a","text":"El 112"},{"id":"b","text":"El 017 de INCIBE"},{"id":"c","text":"El 091 solo por correo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('83782187-8037-5b92-8e43-fec896490ded', 'b', 'El 017 es la línea de ayuda en ciberseguridad de INCIBE, gratuita y confidencial.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('5f770cfb-b21f-543b-80f6-26dafd02d53a', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 1, 'Malware, phishing y amenazas') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('949bf9d9-35a6-5ef4-80dd-e4f88c9fdbbc', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '5f770cfb-b21f-543b-80f6-26dafd02d53a', 4, 'theory', 'Tipos de malware', '{"bloques":[{"p":"Malware es cualquier programa malicioso. Suele llegar por adjuntos, descargas de sitios no oficiales, memorias USB o aplicaciones falsas."},{"tabla":{"cabecera":["Tipo","Qué hace","Señal típica"],"filas":[["Virus y gusanos","Se copian e infectan otros archivos o equipos","El equipo va lento o hace cosas solo"],["Troyano","Se disfraza de programa útil y abre una puerta trasera","Has instalado algo «gratis» de origen dudoso"],["Ransomware","Cifra tus archivos y pide un rescate","Archivos con extensión rara y nota de rescate"],["Spyware y keyloggers","Espían lo que haces o escribes","Accesos a tus cuentas que no reconoces"],["Adware","Llena de publicidad el navegador","Ventanas y pestañas que se abren solas"],["Botnet","Usa tu equipo para atacar a otros","Consumo alto de red sin motivo"]]}},{"h":"Cómo prevenirlo"},{"ul":["Instala apps solo desde las tiendas oficiales o la web del fabricante.","Mantén el sistema y las apps actualizados.","No abras adjuntos inesperados, sobre todo comprimidos o con macros.","Haz copias de seguridad: son la mejor defensa ante el ransomware."]},{"aviso":"Ante un ransomware no se recomienda pagar: no garantiza recuperar los archivos y financia a los delincuentes. Aísla el equipo y pide ayuda (017)."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('50316781-f321-542b-80ca-ccacd8755212', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '5f770cfb-b21f-543b-80f6-26dafd02d53a', 5, 'theory', 'Phishing e ingeniería social', '{"bloques":[{"p":"La ingeniería social engaña a las personas para que hagan algo que beneficia al atacante: entregar una contraseña, pagar, abrir un archivo. El phishing es su forma más común: un mensaje que suplanta a alguien de confianza."},{"tabla":{"cabecera":["Variante","Canal","Ejemplo"],"filas":[["Phishing","Correo","«Su cuenta será bloqueada, verifique sus datos»"],["Smishing","SMS o mensajería","«Tu paquete está retenido, paga 1,99 €»"],["Vishing","Llamada","Un falso técnico del banco te pide el código"],["Fraude del CEO","Correo o mensajería","La «presidencia» pide una transferencia urgente"],["Spoofing","Cualquiera","El remitente parece real, pero está falsificado"]]}},{"h":"Señales de alarma"},{"ul":["El remitente o el dominio no coinciden con el oficial (fíjate en guiones, letras cambiadas o dominios largos).","Urgencia o amenaza: «en 2 horas», «último aviso».","Te pide contraseñas, códigos, datos bancarios o un pago.","Enlaces que, al pasar el ratón o mantener pulsado, llevan a otro dominio. Lee el dominio de derecha a izquierda.","Adjuntos que no esperabas.","Premios o chollos que no has pedido.","Saludo genérico y faltas de ortografía."]},{"h":"Cómo leer el dominio real de un enlace"},{"p":"El dominio que manda es el que va justo antes de la primera barra «/». Léelo de derecha a izquierda: en https://banconebula.example.login-seguro.example/acceso el dominio real es login-seguro.example, no banconebula.example. En el ordenador, pasa el ratón por encima del enlace; en el móvil, mantenlo pulsado para verlo antes de abrirlo."},{"h":"Señales de un mensaje legítimo"},{"ul":["Llega cuando lo esperas: por ejemplo, el código que acabas de pedir al iniciar sesión.","Viene del dominio oficial y te llama por tu nombre.","No te pide contraseñas, códigos ni pagos, y no te mete prisa.","Si tienes dudas, igualmente compruébalo entrando tú en la web o la app oficial."]},{"h":"Qué hacer"},{"ol":["No hagas clic ni respondas.","Comprueba por otro canal: escribe tú la dirección oficial o llama al número de siempre.","Si ya has metido la contraseña, cámbiala enseguida y activa la verificación en dos pasos.","Si has dado datos bancarios, llama a tu banco.","Pide consejo al 017 y, si hay delito, denuncia."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Phishing: qué es y cómo evitarlo","autor":"INCIBE","url":"https://www.incibe.es/ciudadania/tematicas/ingenieria-social-fraudes-online/phishing"},{"titulo":"Cómo identificar un correo electrónico malicioso (infografía)","autor":"INCIBE","url":"https://www.incibe.es/ciudadania/formacion/infografias/como-identificar-un-correo-electronico-malicioso"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('e84eefda-7f7a-5bf2-863e-3eabb10f5d17', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '5f770cfb-b21f-543b-80f6-26dafd02d53a', 6, 'quiz', 'Actividad: reconoce amenazas', '{}'::jsonb, true, 4, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7e3d3d17-782e-5e5f-86a2-2fbc8bad93c5', 'e84eefda-7f7a-5bf2-863e-3eabb10f5d17', 0, 'Tus archivos aparecen con una extensión extraña y un mensaje pide criptomonedas. ¿Qué es?', '[{"id":"a","text":"Adware"},{"id":"b","text":"Ransomware"},{"id":"c","text":"Un fallo del disco"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7e3d3d17-782e-5e5f-86a2-2fbc8bad93c5', 'b', 'El ransomware cifra los archivos y pide un rescate.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('dea50dcd-59a5-59c9-86c0-79f36a2dc3d9', 'e84eefda-7f7a-5bf2-863e-3eabb10f5d17', 1, 'Instalaste un «editor de vídeo gratis» de una web desconocida y ahora hay accesos raros a tu correo. ¿Qué tipo de malware es más probable?', '[{"id":"a","text":"Troyano con spyware"},{"id":"b","text":"Gusano de red"},{"id":"c","text":"Ninguno"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('dea50dcd-59a5-59c9-86c0-79f36a2dc3d9', 'a', 'Un troyano se disfraza de programa útil y puede robar datos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c279d1b4-ce24-586f-85d0-dd9d7fcfedc2', 'e84eefda-7f7a-5bf2-863e-3eabb10f5d17', 2, 'Te llaman «del banco», saben tu nombre y te piden el código que acaba de llegarte por SMS. ¿Qué técnica es?', '[{"id":"a","text":"Vishing"},{"id":"b","text":"Spoofing de correo"},{"id":"c","text":"Adware"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c279d1b4-ce24-586f-85d0-dd9d7fcfedc2', 'a', 'Es ingeniería social por teléfono; el banco nunca te pedirá ese código.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4931e396-47a9-55e0-8521-b948858257e9', 'e84eefda-7f7a-5bf2-863e-3eabb10f5d17', 3, 'El navegador abre pestañas de publicidad sin parar. ¿Qué es lo más probable?', '[{"id":"a","text":"Ransomware"},{"id":"b","text":"Adware"},{"id":"c","text":"Phishing"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4931e396-47a9-55e0-8521-b948858257e9', 'b', 'El adware inunda de publicidad.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3c64f03f-77d3-5dd0-815f-b9c96bc40735', 'e84eefda-7f7a-5bf2-863e-3eabb10f5d17', 4, '¿Cuál es la mejor defensa para recuperarte de un ransomware?', '[{"id":"a","text":"Pagar rápido"},{"id":"b","text":"Tener copias de seguridad desconectadas"},{"id":"c","text":"Reiniciar muchas veces"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3c64f03f-77d3-5dd0-815f-b9c96bc40735', 'b', 'Con copias aisladas puedes restaurar sin pagar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '5f770cfb-b21f-543b-80f6-26dafd02d53a', 7, 'quiz', 'Actividad: identifica fraudes', '{}'::jsonb, true, 4, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('89224ec5-4adf-5557-8487-c216e10cc4b1', '4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', 0, 'Un correo de «soporte@banconebula-seguridad.example» te pide verificar tu clave. El banco usa banconebula.example. ¿Qué es?', '[{"id":"a","text":"Legítimo: menciona al banco"},{"id":"b","text":"Fraude: el dominio no es el oficial"},{"id":"c","text":"No se puede saber"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('89224ec5-4adf-5557-8487-c216e10cc4b1', 'b', 'Un dominio parecido no es el oficial: es una señal clásica de phishing.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('67bf37ef-9b1f-559d-8bd3-8062884b9419', '4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', 1, '¿A qué dominio lleva realmente este enlace: https://banconebula.example.login-seguro.example/acceso?', '[{"id":"a","text":"banconebula.example"},{"id":"b","text":"login-seguro.example"},{"id":"c","text":"acceso"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('67bf37ef-9b1f-559d-8bd3-8062884b9419', 'b', 'El dominio que manda es el último antes de la primera barra: login-seguro.example.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('179c79f4-3a21-591f-8ede-5100cf3bf929', '4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', 2, 'Un SMS dice: «Has ganado un vale de 500 €, rellena tus datos en 10 minutos». ¿Qué señales tiene?', '[{"id":"a","text":"Premio y urgencia"},{"id":"b","text":"Ninguna"},{"id":"c","text":"Solo faltas de ortografía"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('179c79f4-3a21-591f-8ede-5100cf3bf929', 'a', 'Premios que no has pedido y prisa: dos señales de fraude.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('400e528d-d24c-539b-8347-b2809b469204', '4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', 3, 'La «presidenta» de tu asociación te escribe desde un correo gratuito pidiendo una transferencia urgente y que no la llames. ¿Qué haces?', '[{"id":"a","text":"Haces la transferencia"},{"id":"b","text":"Compruebas llamándola al número de siempre"},{"id":"c","text":"Respondes al correo pidiendo el IBAN"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('400e528d-d24c-539b-8347-b2809b469204', 'b', 'Es el fraude del CEO: comprueba siempre por otro canal.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b2753066-9e8d-58ae-80f2-c572dec5d516', '4961e7a2-ae4d-5cb7-8eb7-ad6e0f4ab99b', 4, 'Tu proveedor de correo te envía, justo al iniciar sesión, un código y el aviso «no lo compartas». ¿Qué es?', '[{"id":"a","text":"Probablemente legítimo"},{"id":"b","text":"Seguro que es fraude"},{"id":"c","text":"Malware"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b2753066-9e8d-58ae-80f2-c572dec5d516', 'a', 'Llega cuando lo esperas, no tiene enlaces ni te pide nada.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('e863228a-f89c-56f3-8f54-3faa7148828c', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '5f770cfb-b21f-543b-80f6-26dafd02d53a', 8, 'lab', 'LAB-CIB-01: identificación de phishing', '{"autocorreccion":"LAB-CIB-01","interactivo":{"tipo":"clasificar","contexto":"Trabajas como voluntaria en la Asociación Placeta (dominio asociacion-placeta.example) y eres clienta de Banco Nébula (dominio banconebula.example). Acabas de iniciar sesión en la app del banco. Revisa tu bandeja: clasifica cada mensaje y, si es fraudulento, marca las señales que lo delatan.","indicadores":[{"id":"remitente","texto":"El remitente o su dirección no corresponden a quien dice ser"},{"id":"urgencia","texto":"Urgencia, amenaza o un plazo muy corto"},{"id":"enlace","texto":"El enlace lleva a un dominio distinto del oficial"},{"id":"adjunto","texto":"Adjunto inesperado o peligroso"},{"id":"datos","texto":"Pide contraseñas, códigos, datos bancarios o un pago"},{"id":"premio","texto":"Premio, regalo u oferta demasiado buena"},{"id":"saludo","texto":"Saludo genérico o errores de redacción"}],"mensajes":[{"id":"m1","canal":"SMS","de":"Rayo Envíos (+34 6xx xxx 412)","asunto":"","texto":"RAYO: tu paquete está retenido en aduanas. Paga 1,99 € antes de 24 h o será devuelto: https://rayo-envios.pago-seguro.example/xT9"},{"id":"m2","canal":"Correo","de":"Banco Nébula <avisos@banconebula.example>","asunto":"Tu extracto de noviembre","texto":"Hola, Marta: tu extracto mensual ya está disponible en tu área de cliente. Por seguridad, este correo no incluye enlaces: entra desde la app o escribiendo banconebula.example en el navegador."},{"id":"m3","canal":"Correo","de":"Soporte Nébula <soporte@banconebula-seguridad.example>","asunto":"URGENTE: acceso inusual a su cuenta","texto":"Estimado cliente, hemos detectado un acceso inusual. Su cuenta sera bloqueada en 2 horas si no verifica sus datos y su clave de firma: [Verificar ahora] → https://banconebula.verificacion-clientes.example/login"},{"id":"m4","canal":"Correo","de":"Coordinación <coordinacion@asociacion-placeta.example>","asunto":"Turnos de diciembre","texto":"Hola, Marta: como hablamos en la reunión del lunes, te adjunto el calendario de turnos (turnos_diciembre.pdf). Si algo no te cuadra, lo vemos el jueves."},{"id":"m5","canal":"Correo","de":"Presidencia Asociación <presidencia.placeta@correo-gratis.example>","asunto":"Transferencia hoy","texto":"Necesito que hagas hoy mismo una transferencia de 2.400 € a un proveedor nuevo. Estoy en una reunión y no puedo atender el teléfono, así que no me llames. Te paso el IBAN en el siguiente correo."},{"id":"m6","canal":"Correo","de":"Gran Sorteo <premios@super-sorteo.example>","asunto":"¡Has ganado un móvil!","texto":"¡Enhorabuena! Has sido seleccionada entre miles de participantes. Abre el formulario adjunto (premio.zip) e introduce tus datos y tu tarjeta para pagar el envío."},{"id":"m7","canal":"SMS","de":"NEBULA","asunto":"","texto":"Tu código para entrar en la app es 482913. No lo compartas con nadie: Banco Nébula nunca te lo pedirá por teléfono ni por mensaje."},{"id":"m8","canal":"Correo","de":"Mensajería Plaza <notificaciones@mensajeria-plaza.example>","asunto":"Su buzon esta lleno","texto":"Querido usuario, su buzon a superado el limite. Haga clic para ampliar el espacio gratis antes de 24h o perdera sus mensajes: http://mensajeria-plaza.example.amplia-buzon.example/"}]},"bloques":[{"laboratorio":{"objetivo":"Distinguir mensajes legítimos de fraudes y explicar qué señales los delatan.","materiales":["La bandeja simulada de esta unidad (8 mensajes ficticios)"],"pasos":["Lee el contexto: quién eres y qué dominios son los oficiales.","Para cada mensaje, decide si es legítimo o fraudulento.","Si es fraudulento, marca todas las señales que lo delatan.","Envía y revisa la corrección; puedes repetirlo."],"entrega":"Se corrige al enviar. Cuenta la mejor nota.","criterios":["Clasificación correcta: 60 % de cada mensaje fraudulento y el 100 % de uno legítimo","Señales: 40 % de cada mensaje fraudulento, según aciertos y fallos","Superado con 50 puntos"]}},{"aviso":"Todos los mensajes, nombres y dominios (.example) son ficticios y se han creado para practicar."}]}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('3da34522-fe7a-5824-8e3f-8e66a0903c61', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 2, 'Protección de cuentas y dispositivos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('62ecb845-c445-5145-89a0-95fd15a74d99', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '3da34522-fe7a-5824-8e3f-8e66a0903c61', 9, 'theory', 'Contraseñas, gestores y verificación en dos pasos', '{"bloques":[{"h":"Contraseñas que protegen"},{"ul":["Largas: mejor una frase de varias palabras al azar que una palabra con símbolos.","Únicas: una distinta para cada servicio. Si una se filtra, las demás siguen a salvo.","Secretas: nadie te la pedirá de verdad, ni el banco ni el soporte técnico."]},{"p":"Un gestor de contraseñas las crea y las recuerda por ti. Solo tienes que recordar una contraseña maestra fuerte."},{"h":"Verificación en dos pasos (2FA)"},{"tabla":{"cabecera":["Método","Seguridad","Comentario"],"filas":[["Llave de seguridad física","Muy alta","Resiste el phishing"],["App autenticadora","Alta","Genera códigos en tu móvil"],["SMS","Media","Mejor que nada, pero puede interceptarse o desviarse"],["Sin 2FA","Baja","Basta con robar la contraseña"]]}},{"p":"Guarda los códigos de recuperación en el gestor de contraseñas o impresos en un lugar seguro: te salvan si pierdes el móvil."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4ca19605-5632-5a06-8490-23e4dfe0180d', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '3da34522-fe7a-5824-8e3f-8e66a0903c61', 10, 'theory', 'Dispositivos seguros', '{"bloques":[{"ul":["Bloqueo de pantalla con PIN largo y bloqueo automático en poco tiempo.","Actualizaciones automáticas del sistema y de las apps: corrigen fallos de seguridad que los atacantes ya conocen, sin depender de que te acuerdes.","Cifrado del dispositivo activado (en muchos móviles viene activado con el PIN).","Copias de seguridad automáticas: al menos una fuera del dispositivo (en la nube) y otra desconectada, en un disco que solo conectas para copiar. Así resisten un robo, una avería o un ransomware.","Apps solo de tiendas oficiales y con los permisos imprescindibles.","Wi-Fi pública: evita operaciones sensibles o usa los datos móviles.","Revisa las sesiones abiertas de tus cuentas y cierra las que no reconozcas."]},{"h":"Permisos de las apps"},{"p":"Cada permiso es una puerta. Concede solo lo que la app necesita para funcionar, y si es posible «solo mientras se usa»."},{"p":"Revisa de vez en cuando los permisos concedidos: las apps se actualizan y acumulan permisos que ya no necesitan. Quita los que no uses."},{"tabla":{"cabecera":["Permiso","Cuándo tiene sentido","Señal de alarma"],"filas":[["Ubicación","Mapas, transporte","Una linterna o un juego que la pide"],["Contactos","Mensajería","Un editor de fotos que los pide"],["Micrófono y cámara","Videollamadas","Un juego sin función de voz"],["Accesibilidad o acceso completo","Ayudas técnicas de confianza","Un teclado o app desconocida: puede leer lo que escribes"]]}}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '3da34522-fe7a-5824-8e3f-8e66a0903c61', 11, 'quiz', 'Actividad: analiza permisos', '{}'::jsonb, true, 4, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('481d2271-76fe-5495-87e3-20733a2bbe94', '9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', 0, 'Una app de linterna pide acceso a tus contactos. ¿Qué haces?', '[{"id":"a","text":"Permitir"},{"id":"b","text":"Denegar"},{"id":"c","text":"Permitir solo hoy"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('481d2271-76fe-5495-87e3-20733a2bbe94', 'b', 'Una linterna no necesita tus contactos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e9a16a48-7ac0-5fcd-8c4e-11a1d27f6182', '9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', 1, 'Una app de mapas pide tu ubicación. ¿Qué opción es la más adecuada?', '[{"id":"a","text":"Permitir siempre"},{"id":"b","text":"Solo mientras se usa"},{"id":"c","text":"Denegar siempre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e9a16a48-7ac0-5fcd-8c4e-11a1d27f6182', 'b', 'La necesita para guiarte, pero no a todas horas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('47e7989d-3627-5216-84fe-cf44f1bb8815', '9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', 2, 'Un teclado de otra empresa pide «acceso completo». ¿Qué riesgo tiene?', '[{"id":"a","text":"Ninguno"},{"id":"b","text":"Podría leer todo lo que escribes, incluidas contraseñas"},{"id":"c","text":"Gasta más batería"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('47e7989d-3627-5216-84fe-cf44f1bb8815', 'b', 'Con acceso completo puede ver lo que tecleas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ba480d45-7612-5fbd-810d-5c1a3a209eca', '9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', 3, 'Un juego de puzles pide el micrófono y no tiene chat de voz. ¿Qué haces?', '[{"id":"a","text":"Denegar"},{"id":"b","text":"Permitir"},{"id":"c","text":"Desinstalar el sistema"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ba480d45-7612-5fbd-810d-5c1a3a209eca', 'a', 'No lo necesita para funcionar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3f2fbfa6-97af-5ad2-8879-030c7963e4a8', '9ebfbac6-b071-5fae-8b25-6eaaf6f9a417', 4, '¿Por qué conviene revisar de vez en cuando los permisos concedidos?', '[{"id":"a","text":"Porque las apps cambian y acumulan permisos que ya no necesitan"},{"id":"b","text":"No hace falta"},{"id":"c","text":"Para que el móvil vaya más rápido"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3f2fbfa6-97af-5ad2-8879-030c7963e4a8', 'a', 'Los permisos que no se usan son puertas abiertas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('21d00ec9-fab0-5d18-8064-d5f936b8e1e1', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '3da34522-fe7a-5824-8e3f-8e66a0903c61', 12, 'lab', 'LAB-CIB-02: configuración segura', '{"autocorreccion":"LAB-CIB-02","interactivo":{"tipo":"configurar","contexto":"Configura de forma segura el móvil y la cuenta de prueba «Placeta Demo». Nada de esto toca tus cuentas reales.","ajustes":[{"id":"c1","titulo":"Nueva contraseña de la cuenta","opciones":[["a","Placeta2024"],["b","M4rta1990!"],["c","tortuga-faro-lluvia-cometa-17"],["d","123456aA"]]},{"id":"c2","titulo":"Verificación en dos pasos","opciones":[["a","Desactivada"],["b","Código por SMS"],["c","App autenticadora"],["d","Llave de seguridad física"]]},{"id":"c3","titulo":"Dónde guardas los códigos de recuperación","opciones":[["a","En un correo que me envío a mí misma"],["b","En el gestor de contraseñas o impresos en un lugar seguro"],["c","En una nota del móvil"],["d","No los guardo"]]},{"id":"c4","titulo":"Bloqueo de pantalla del móvil","opciones":[["a","Ninguno"],["b","Deslizar"],["c","Patrón de 4 puntos"],["d","PIN de 6 o más cifras (con huella o cara)"]]},{"id":"c5","titulo":"Bloqueo automático tras inactividad","opciones":[["a","Nunca"],["b","30 minutos"],["c","1 minuto"]]},{"id":"c6","titulo":"Actualizaciones del sistema y de las apps","opciones":[["a","Manuales, cuando me acuerde"],["b","Automáticas"]]},{"id":"c7","titulo":"Copias de seguridad","opciones":[["a","Ninguna"],["b","Solo en el propio móvil"],["c","Automáticas en la nube y otra copia en un disco externo"]]},{"id":"c8","titulo":"Cifrado del dispositivo","opciones":[["a","Desactivado"],["b","Activado"]]},{"id":"c10","titulo":"Sesiones abiertas: «Este móvil (Tarragona, ahora)», «Portátil de casa (Tarragona, ayer)» y «Navegador desconocido (otro país, hace 2 h)»","opciones":[["a","No hacer nada"],["b","Cerrar todas las sesiones, incluida esta"],["c","Cerrar la sesión desconocida y cambiar la contraseña"]]}],"permisos":{"titulo":"Permisos que piden las apps","opciones":[["permitir","Permitir siempre"],["uso","Solo mientras se usa"],["denegar","Denegar"]],"apps":[{"id":"p1","app":"Linterna","permiso":"Contactos"},{"id":"p2","app":"Mapas","permiso":"Ubicación"},{"id":"p3","app":"Juego de puzles","permiso":"Micrófono"},{"id":"p4","app":"Videollamadas","permiso":"Cámara"},{"id":"p5","app":"Teclado de otra empresa","permiso":"Acceso completo (puede leer lo que escribes)"},{"id":"p6","app":"App del banco","permiso":"Notificaciones"}]}},"bloques":[{"laboratorio":{"objetivo":"Dejar una cuenta y un móvil de prueba configurados de forma segura y justificar cada decisión.","materiales":["El panel de configuración simulado de esta unidad"],"pasos":["Elige la contraseña más segura.","Configura la verificación en dos pasos y dónde guardas los códigos de recuperación.","Ajusta bloqueo, actualizaciones, copias y cifrado del móvil.","Decide qué permisos das a cada app.","Resuelve la sesión desconocida.","Envía y revisa la corrección."],"entrega":"Se corrige al enviar. Cuenta la mejor nota.","criterios":["10 ajustes con el mismo peso; algunas opciones intermedias puntúan a medias","Superado con 50 puntos"]}},{"aviso":"Es una simulación: no escribas contraseñas reales en ningún sitio del curso."}]}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.modules (id, course_id, position, title) values ('d805dad3-b0fa-55d0-81a2-eebe73211c4b', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 3, 'Privacidad y protección de datos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('3ea229c1-31ef-55a6-8756-30c077771cfd', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'd805dad3-b0fa-55d0-81a2-eebe73211c4b', 13, 'theory', 'Tus datos y tus derechos', '{"bloques":[{"p":"Un dato personal es cualquier información sobre una persona identificada o identificable: nombre, teléfono, dirección, foto, DNI, ubicación o una dirección IP. En la Unión Europea los protege el Reglamento General de Protección de Datos (RGPD) y, en España, también la Ley Orgánica 3/2018 (LOPDGDD). La autoridad de control es la Agencia Española de Protección de Datos (AEPD)."},{"h":"Tus derechos"},{"tabla":{"cabecera":["Derecho","Para qué sirve"],"filas":[["Acceso","Saber qué datos tuyos tratan, para qué y con quién los comparten"],["Rectificación","Corregir o completar datos inexactos"],["Supresión («derecho al olvido»)","Pedir que borren tus datos cuando proceda"],["Oposición","Pedir que dejen de usarlos, por ejemplo para publicidad"],["Limitación del tratamiento","Que los conserven sin usarlos mientras se resuelve una reclamación"],["Portabilidad","Recibir tus datos en un formato que puedas llevar a otro servicio"],["No ser objeto de decisiones automatizadas","Que una decisión importante sobre ti no la tome solo un algoritmo"]]}},{"p":"Los derechos se ejercen ante quien trata tus datos (el «responsable»). Si no te atiende, puedes reclamar ante la AEPD."},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Conoce tus derechos","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/derechos-y-deberes/conoce-tus-derechos"},{"titulo":"Protección de datos: guía para el ciudadano","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/guias/guia-ciudadano.pdf"},{"titulo":"Reglamento (UE) 2016/679, General de Protección de Datos (RGPD)","autor":"Unión Europea · EUR-Lex","url":"https://eur-lex.europa.eu/eli/reg/2016/679/oj?locale=es"},{"titulo":"Ley Orgánica 3/2018, de Protección de Datos Personales y garantía de los derechos digitales","autor":"Boletín Oficial del Estado","url":"https://www.boe.es/eli/es/lo/2018/12/05/3/con"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('6bdc4704-c760-595e-8948-74c42f2d6e01', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'd805dad3-b0fa-55d0-81a2-eebe73211c4b', 14, 'theory', 'Privacidad en redes y huella digital', '{"bloques":[{"ul":["Revisa quién ve tus publicaciones, tu lista de amigos y tu foto de perfil.","No publiques datos que permitan localizarte o suplantarte: dirección, horarios, DNI, billetes o matrículas.","Desactiva la ubicación en las fotos que compartes.","Piensa antes de publicar fotos de otras personas, y más si son menores: pide permiso.","Busca tu nombre de vez en cuando para saber qué hay sobre ti.","Borra cuentas que ya no uses."]},{"aviso":"Lo que publicas puede copiarse y quedarse en internet aunque lo borres después."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4803f440-ddb3-59f9-81ee-c562ff38d553', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'd805dad3-b0fa-55d0-81a2-eebe73211c4b', 15, 'theory', 'Brechas de datos en una asociación', '{"bloques":[{"p":"Una brecha de datos personales es cualquier incidente que provoca la pérdida, destrucción, alteración o acceso no autorizado a datos personales: un portátil robado, un correo enviado a quien no debía o un ransomware."},{"ol":["Avisar enseguida a la persona responsable de los datos (y a la persona delegada de protección de datos, si la hay).","Limitar el daño: pedir el borrado, cambiar contraseñas, aislar equipos.","Valorar el riesgo para las personas afectadas.","Si hay riesgo, la organización responsable debe notificarlo a la AEPD sin dilación y como máximo en 72 horas desde que lo sabe (artículo 33 del RGPD).","Si el riesgo es alto, comunicarlo también a las personas afectadas (artículo 34).","Documentar siempre la brecha y las medidas tomadas, aunque no haga falta notificarla."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Notificación de brechas de datos personales a la autoridad de control","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/derechos-y-deberes/cumple-tus-deberes/medidas-de-cumplimiento/brechas-de-datos-personales-notificacion"},{"titulo":"Reglamento (UE) 2016/679, General de Protección de Datos (RGPD)","autor":"Unión Europea · EUR-Lex","url":"https://eur-lex.europa.eu/eli/reg/2016/679/oj?locale=es"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('86d41223-f201-58e9-85c2-482af8465f45', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'd805dad3-b0fa-55d0-81a2-eebe73211c4b', 16, 'quiz', 'Test del módulo 4', '{}'::jsonb, true, 4, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4dcdf9fa-3fa2-58c6-813d-e4f870ac517f', '86d41223-f201-58e9-85c2-482af8465f45', 0, '¿Cuál de estos es un dato personal?', '[{"id":"a","text":"La temperatura de hoy"},{"id":"b","text":"El número de teléfono de una socia"},{"id":"c","text":"El precio de un libro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4dcdf9fa-3fa2-58c6-813d-e4f870ac517f', 'b', 'Identifica o permite identificar a una persona.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9d094f18-f0c1-5c36-86e6-c1bab504c848', '86d41223-f201-58e9-85c2-482af8465f45', 1, 'Quieres saber qué datos tuyos guarda una tienda online. ¿Qué derecho ejerces?', '[{"id":"a","text":"Portabilidad"},{"id":"b","text":"Acceso"},{"id":"c","text":"Oposición"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9d094f18-f0c1-5c36-86e6-c1bab504c848', 'b', 'El derecho de acceso te permite conocer qué datos tratan.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3b159ca9-adca-5758-842e-09654ce2b0b1', '86d41223-f201-58e9-85c2-482af8465f45', 2, '¿Ante quién se ejercen primero los derechos?', '[{"id":"a","text":"Ante la AEPD"},{"id":"b","text":"Ante quien trata tus datos (el responsable)"},{"id":"c","text":"Ante la policía"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3b159ca9-adca-5758-842e-09654ce2b0b1', 'b', 'Primero ante el responsable; si no atiende, puedes reclamar a la AEPD.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4f97d7d5-0e88-5e7a-83cc-e5faf97f904a', '86d41223-f201-58e9-85c2-482af8465f45', 3, 'Una organización sufre una brecha con riesgo para las personas. ¿En qué plazo máximo debe notificarla a la AEPD?', '[{"id":"a","text":"72 horas desde que tiene constancia"},{"id":"b","text":"30 días"},{"id":"c","text":"No hay plazo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4f97d7d5-0e88-5e7a-83cc-e5faf97f904a', 'a', 'El artículo 33 del RGPD fija un máximo de 72 horas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d92d620e-88c4-5a41-8506-4ca5dff1c3d3', '86d41223-f201-58e9-85c2-482af8465f45', 4, '¿Qué conviene hacer antes de publicar una foto de grupo de una actividad?', '[{"id":"a","text":"Publicarla sin más"},{"id":"b","text":"Pedir permiso a quienes salen, con especial cuidado si hay menores"},{"id":"c","text":"Recortar solo tu cara"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d92d620e-88c4-5a41-8506-4ca5dff1c3d3', 'b', 'Las imágenes de personas son datos personales.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('f6c261c7-c58d-5675-851d-5e55e2d4db4a', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 4, 'Evaluación práctica') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4b66735a-d4c8-535c-84e5-3ac52069a7ad', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'f6c261c7-c58d-5675-851d-5e55e2d4db4a', 17, 'theory', 'Cómo responder a un incidente', '{"bloques":[{"diagrama":{"tipo":"flujo","titulo":"Respuesta a un incidente","alt":"Detectar, contener, avisar, recuperar y aprender.","nodos":["Detectar","Contener (cortar el acceso o aislar)","Avisar y pedir ayuda","Recuperar desde copias","Aprender y documentar"]}},{"ul":["Mantén la calma y no borres pruebas: haz capturas y anota horas.","Corta el acceso del atacante: cambia contraseñas desde un dispositivo de confianza, cierra sesiones, desconecta el equipo de la red.","Avisa a quien corresponda: tu banco, la persona responsable de tu organización, tus contactos.","Pide asesoramiento al 017 de INCIBE y denuncia si hay delito.","Si hay datos personales de terceros en riesgo, la organización responsable valora notificar a la AEPD en 72 horas."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Tu Ayuda en Ciberseguridad (017)","autor":"INCIBE","url":"https://www.incibe.es/linea-de-ayuda-en-ciberseguridad"},{"titulo":"Notificación de brechas de datos personales a la autoridad de control","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/derechos-y-deberes/cumple-tus-deberes/medidas-de-cumplimiento/brechas-de-datos-personales-notificacion"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('d791a745-efd2-5722-8c5e-cc8f3ed8832c', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'f6c261c7-c58d-5675-851d-5e55e2d4db4a', 18, 'lab', 'LAB-CIB-03: resolución de incidentes simulados', '{"autocorreccion":"LAB-CIB-03","interactivo":{"tipo":"incidentes","contexto":"Resuelve tres incidentes simulados en la Asociación Placeta. En cada uno elige la primera acción, ordena los pasos y marca a quién hay que avisar.","casos":[{"id":"i1","titulo":"Cuenta de correo comprometida","situacion":"Ayer escribiste tu contraseña del correo personal en una página que parecía de tu proveedor. Hoy varios amigos te dicen que les has enviado mensajes raros con un enlace.","primera":[["a","Borrar los mensajes enviados para que nadie los vea"],["b","Cambiar la contraseña desde un dispositivo de confianza y cerrar las sesiones abiertas"],["c","Esperar a ver si deja de pasar"],["d","Responder al mensaje raro pidiendo explicaciones"]],"pasos":[{"id":"s3","texto":"Revisar reglas de reenvío y los datos de recuperación de la cuenta"},{"id":"s1","texto":"Cambiar la contraseña y cerrar las sesiones abiertas"},{"id":"s5","texto":"Avisar a tus contactos de que no abran el enlace"},{"id":"s2","texto":"Activar la verificación en dos pasos"},{"id":"s4","texto":"Cambiar la contraseña en otros servicios donde la repetías"}],"avisar":[["contactos","Tus contactos"],["incibe","La línea 017 de INCIBE, para pedir consejo"],["aepd","La Agencia Española de Protección de Datos (AEPD)"],["nadie","Nadie: es un asunto privado"]]},{"id":"i2","titulo":"Ransomware en el portátil de la asociación","situacion":"Al encender el portátil de la asociación, donde está la base de datos de socios, aparece un mensaje: los archivos están cifrados y piden un pago en criptomonedas en 48 horas.","primera":[["a","Pagar el rescate para recuperar los archivos cuanto antes"],["b","Reiniciar el portátil varias veces"],["c","Desconectar el portátil de la red (wifi y cable) sin borrar nada"],["d","Conectar el disco de copias para restaurar ya"]],"pasos":[{"id":"s4","texto":"Pedir ayuda especializada y denunciar"},{"id":"s2","texto":"Avisar a la persona responsable de la asociación"},{"id":"s5","texto":"Restaurar desde una copia limpia tras desinfectar o reinstalar"},{"id":"s1","texto":"Aislar el equipo de la red"},{"id":"s3","texto":"Conservar pruebas: foto del mensaje, hora y qué estaba abierto"}],"avisar":[["responsable","La persona responsable de la asociación"],["incibe","La línea 017 de INCIBE"],["policia","Policía o Guardia Civil (denuncia)"],["aepd","La AEPD, si hay riesgo para los datos de los socios (lo notifica la asociación)"],["atacante","Los atacantes, para negociar"]]},{"id":"i3","titulo":"Datos enviados a quien no debía","situacion":"Una voluntaria ha enviado por error la lista completa de socios (nombres, teléfonos y direcciones) a una dirección de correo externa que no conoce.","primera":[["a","Avisar enseguida a la persona responsable de la asociación"],["b","No decir nada y borrarlo de «Enviados»"],["c","Reenviar la lista a la dirección correcta"],["d","Publicar una disculpa en las redes de la asociación con la lista adjunta"]],"pasos":[{"id":"s4","texto":"Notificar a la AEPD en un máximo de 72 horas si hay riesgo para las personas"},{"id":"s1","texto":"Avisar a la persona responsable"},{"id":"s3","texto":"Valorar el riesgo para los socios afectados"},{"id":"s5","texto":"Comunicarlo a los socios si el riesgo es alto y documentar la brecha"},{"id":"s2","texto":"Pedir al destinatario que borre el correo y lo confirme"}],"avisar":[["responsable","La persona responsable de la asociación"],["destinatario","El destinatario del correo, para pedirle que lo borre"],["aepd","La AEPD, si hay riesgo para las personas"],["redes","Los seguidores en redes sociales"]]}]},"bloques":[{"laboratorio":{"objetivo":"Decidir con criterio qué hacer, en qué orden y a quién avisar en tres incidentes realistas.","materiales":["Los tres casos simulados de esta unidad"],"pasos":["Lee cada caso.","Elige la primera acción.","Ordena los pasos del primero al último.","Marca a quién hay que avisar.","Envía y revisa la corrección."],"entrega":"Se corrige al enviar. Cuenta la mejor nota.","criterios":["Primera acción: 40 % de cada caso","Orden de los pasos: 40 %, según los pares en el orden correcto","A quién avisar: 20 %, según aciertos y fallos","Superado con 50 puntos"]}}]}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('6010953e-50e5-5321-84ab-aaff11f60a82', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'f6c261c7-c58d-5675-851d-5e55e2d4db4a', 19, 'theory', 'Curso Cisco: Conciencia digital', '{"bloques":[{"p":"Este curso incluye la opción de hacer, además, el curso gratuito «Conciencia digital» (Digital Awareness) de Cisco Networking Academy, desarrollado con OpenEDG. Es en línea, a tu ritmo, de unas 6 horas, para principiantes y disponible en español. Al superarlo se obtiene la insignia digital que expide Cisco."},{"h":"Qué trabaja"},{"ul":["Cómo las tecnologías digitales ayudan en la vida diaria.","Funciones básicas de los dispositivos más comunes.","Buscar y navegar por contenido digital de forma eficaz y responsable.","Gestionar la presencia en línea.","Protegerse del phishing y del malware."]},{"placetaid":{"si":[{"h":"Cómo cuenta para tu PostBeca"},{"ul":["La parte propia de este curso es de hasta 100 Pz, repartida entre sus módulos y el examen final que apruebes.","Si además superas «Conciencia digital», se suman 200 Pz: hasta 300 Pz en total.","El alta en Cisco la tramita el equipo de PlacetaEDU tras tu matrícula; verás el estado en tus avisos. Administración comprueba en Cisco que lo has superado y lo confirma.","Para cobrar necesitas PlacetaID y una cuenta vinculadas. Los pagos dependen del presupuesto del fondo."]}],"no":[{"h":"¿Formas parte de Grupo de La Placeta?"},{"p":"Podrías ganar Placetas. Vincula tu PlacetaID en «PlacetaID» para ver las condiciones. Sujeto a presupuesto y a las bases de la PostBeca (Condiciones de uso, apartado 4)."}]}},{"aviso":"El curso de Cisco es opcional: puedes aprobar este curso y obtener su certificado sin hacerlo. El certificado y la insignia de Cisco los expide Cisco con sus condiciones."},{"h":"Enlaces"},{"fuentes":[{"titulo":"Catálogo de cursos de Cisco Networking Academy","autor":"Cisco","url":"https://www.netacad.com/catalogs/learn","nota":"Busca «Conciencia digital» (Digital Awareness)"},{"titulo":"OpenEDG Digital Literacy","autor":"OpenEDG","url":"https://openedg.org/digital-literacy"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('0241b773-4a62-5e38-8927-8c9e808b98be', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'f6c261c7-c58d-5675-851d-5e55e2d4db4a', 20, 'theory', 'Fuentes, créditos y avisos legales', '{"bloques":[{"h":"Autoría"},{"p":"Contenido, actividades, laboratorios interactivos, examen y corrección automática: Departamento de Educación de Grupo de La Placeta (PlacetaEDU). Los casos, mensajes, personas, entidades y dominios de los ejercicios son ficticios (los dominios .example están reservados para ejemplos)."},{"h":"Fuentes consultadas y recursos complementarios"},{"p":"Los recursos externos se enlazan, no se copian: pertenecen a sus titulares y se rigen por sus condiciones. El texto oficial de las normas es el publicado en EUR-Lex y en el BOE; este curso no es asesoramiento jurídico."},{"fuentes":[{"titulo":"Tu Ayuda en Ciberseguridad (017)","autor":"INCIBE","url":"https://www.incibe.es/linea-de-ayuda-en-ciberseguridad"},{"titulo":"Phishing: qué es y cómo evitarlo","autor":"INCIBE","url":"https://www.incibe.es/ciudadania/tematicas/ingenieria-social-fraudes-online/phishing"},{"titulo":"Cómo identificar un correo electrónico malicioso (infografía)","autor":"INCIBE","url":"https://www.incibe.es/ciudadania/formacion/infografias/como-identificar-un-correo-electronico-malicioso"},{"titulo":"Conoce tus derechos","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/derechos-y-deberes/conoce-tus-derechos"},{"titulo":"Protección de datos: guía para el ciudadano","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/guias/guia-ciudadano.pdf"},{"titulo":"Notificación de brechas de datos personales a la autoridad de control","autor":"Agencia Española de Protección de Datos (AEPD)","url":"https://www.aepd.es/derechos-y-deberes/cumple-tus-deberes/medidas-de-cumplimiento/brechas-de-datos-personales-notificacion"},{"titulo":"Reglamento (UE) 2016/679, General de Protección de Datos (RGPD)","autor":"Unión Europea · EUR-Lex","url":"https://eur-lex.europa.eu/eli/reg/2016/679/oj?locale=es"},{"titulo":"Ley Orgánica 3/2018, de Protección de Datos Personales y garantía de los derechos digitales","autor":"Boletín Oficial del Estado","url":"https://www.boe.es/eli/es/lo/2018/12/05/3/con"},{"titulo":"Catálogo de cursos de Cisco Networking Academy","autor":"Cisco","url":"https://www.netacad.com/catalogs/learn","nota":"Busca «Conciencia digital» (Digital Awareness)"},{"titulo":"OpenEDG Digital Literacy","autor":"OpenEDG","url":"https://openedg.org/digital-literacy"}]},{"h":"Marcas"},{"p":"Cisco y Cisco Networking Academy son marcas de Cisco Systems, Inc. y/o sus filiales. OpenEDG es una marca de su titular. Se citan solo para identificar el curso complementario; PlacetaEDU no está avalado por ellas salvo en lo que establezcan sus propios acuerdos de academia."},{"h":"Tus datos en los laboratorios"},{"p":"En los laboratorios interactivos se guardan tu nota y la corrección por criterios. Más información en la política de privacidad de PlacetaEDU."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('4deedbb5-4ee0-557e-83a8-fe24c77249b9', (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), 'Examen final', 30, 20, 2, 50, 50) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('0d471fbf-78a3-566a-8c24-d466638436f3', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué significa que un sistema mantiene la integridad de la información?', '[{"id":"a","text":"Que siempre está disponible"},{"id":"b","text":"Que no se altera sin autorización"},{"id":"c","text":"Que nadie la lee"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('0d471fbf-78a3-566a-8c24-d466638436f3', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('357c9db7-0282-5cd9-869d-72ae5c832e51', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué es una vulnerabilidad?', '[{"id":"a","text":"Un ataque en curso"},{"id":"b","text":"Una debilidad que puede aprovecharse"},{"id":"c","text":"Un tipo de antivirus"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('357c9db7-0282-5cd9-869d-72ae5c832e51', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('9dd02535-cad4-55d3-8395-37f065df9147', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué tipo de malware cifra archivos y pide un rescate?', '[{"id":"a","text":"Adware"},{"id":"b","text":"Ransomware"},{"id":"c","text":"Gusano"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('9dd02535-cad4-55d3-8395-37f065df9147', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('551d4613-2fbb-5cc3-8caa-9870aa4670b7', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', 'Un programa «gratuito» que abre una puerta trasera en tu equipo es…', '[{"id":"a","text":"Un troyano"},{"id":"b","text":"Un cortafuegos"},{"id":"c","text":"Una copia de seguridad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('551d4613-2fbb-5cc3-8caa-9870aa4670b7', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('9b84e348-0578-52b1-8b80-68d643484125', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', 'Ante un ransomware en un portátil, ¿qué haces primero?', '[{"id":"a","text":"Pagar"},{"id":"b","text":"Aislar el equipo de la red"},{"id":"c","text":"Conectar el disco de copias"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('9b84e348-0578-52b1-8b80-68d643484125', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8503d73c-6369-5fc5-8f31-1b0b26d9339b', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué es el smishing?', '[{"id":"a","text":"Phishing por SMS o mensajería"},{"id":"b","text":"Un virus de correo"},{"id":"c","text":"Un tipo de contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8503d73c-6369-5fc5-8f31-1b0b26d9339b', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('b57e449f-569f-5af4-89fe-935541ef18aa', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿A qué dominio lleva https://pagos.example.cuenta-verificada.example/inicio?', '[{"id":"a","text":"pagos.example"},{"id":"b","text":"cuenta-verificada.example"},{"id":"c","text":"inicio"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('b57e449f-569f-5af4-89fe-935541ef18aa', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('ae27337b-dd96-5cdd-85f6-d84b9409b48b', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Cuál es una señal típica de phishing?', '[{"id":"a","text":"Te llaman por tu nombre y no piden nada"},{"id":"b","text":"Urgencia y petición de contraseñas o pagos"},{"id":"c","text":"Viene de un contacto que esperabas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('ae27337b-dd96-5cdd-85f6-d84b9409b48b', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('317ea7e0-fe8c-52b9-81a9-68720be1a54e', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', 'Una petición urgente de transferencia de la «dirección» desde un correo gratuito. ¿Qué haces?', '[{"id":"a","text":"La haces"},{"id":"b","text":"Compruebas por otro canal"},{"id":"c","text":"Respondes con el IBAN"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('317ea7e0-fe8c-52b9-81a9-68720be1a54e', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('778751ab-47cf-5e3f-8945-b6e0c162a8d8', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué contraseña es más segura?', '[{"id":"a","text":"Verano2024!"},{"id":"b","text":"tortuga-faro-lluvia-cometa-17"},{"id":"c","text":"123456aA"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('778751ab-47cf-5e3f-8945-b6e0c162a8d8', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('826fbec6-894a-59a1-82ba-9c4f370aa4be', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué método de verificación en dos pasos resiste mejor el phishing?', '[{"id":"a","text":"SMS"},{"id":"b","text":"Llave de seguridad física"},{"id":"c","text":"Pregunta secreta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('826fbec6-894a-59a1-82ba-9c4f370aa4be', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4c3189dd-e1c2-5505-83b2-835023760c72', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Dónde es mejor guardar los códigos de recuperación de una cuenta?', '[{"id":"a","text":"En un correo a ti misma"},{"id":"b","text":"En un gestor de contraseñas o impresos en un lugar seguro"},{"id":"c","text":"En una nota del móvil"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4c3189dd-e1c2-5505-83b2-835023760c72', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('275d51cb-8240-5323-8121-d978d2b2bacb', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', 'Una linterna pide acceso a tus contactos. ¿Qué haces?', '[{"id":"a","text":"Permitir"},{"id":"b","text":"Denegar"},{"id":"c","text":"Permitir siempre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('275d51cb-8240-5323-8121-d978d2b2bacb', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('38ff87ab-3a04-5655-8c50-5d24b0863be6', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Por qué activar las actualizaciones automáticas?', '[{"id":"a","text":"Corrigen fallos de seguridad sin depender de tu memoria"},{"id":"b","text":"Hacen el móvil más bonito"},{"id":"c","text":"No sirven para nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('38ff87ab-3a04-5655-8c50-5d24b0863be6', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('9d3e88e9-1b11-5af9-8907-a7d620f5dd98', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Cuál es una copia de seguridad que resiste un robo o un ransomware?', '[{"id":"a","text":"Una copia en el mismo móvil"},{"id":"b","text":"Copias automáticas en la nube y otra en un disco externo desconectado"},{"id":"c","text":"Ninguna"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('9d3e88e9-1b11-5af9-8907-a7d620f5dd98', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('50977222-5e01-55cc-8628-4e0e3919af63', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Cuál de estos datos es personal?', '[{"id":"a","text":"El correo electrónico de una persona"},{"id":"b","text":"El horario de un museo"},{"id":"c","text":"El tipo de interés de un banco"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('50977222-5e01-55cc-8628-4e0e3919af63', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('90f28d80-45e2-5c5b-8a95-d22fd36d191f', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué derecho te permite corregir un dato tuyo que está mal?', '[{"id":"a","text":"Acceso"},{"id":"b","text":"Rectificación"},{"id":"c","text":"Portabilidad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('90f28d80-45e2-5c5b-8a95-d22fd36d191f', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('c2803f47-fb5b-58e4-84e1-72b4661decac', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué organismo es la autoridad de protección de datos en España?', '[{"id":"a","text":"INCIBE"},{"id":"b","text":"La AEPD"},{"id":"c","text":"La DGT"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('c2803f47-fb5b-58e4-84e1-72b4661decac', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('b6d9b11e-b100-532b-83a4-58e6af2d9453', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', 'Si una brecha de datos supone riesgo para las personas, ¿cuánto tiempo tiene la organización para notificarla a la AEPD?', '[{"id":"a","text":"Un máximo de 72 horas"},{"id":"b","text":"Un mes"},{"id":"c","text":"Un año"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('b6d9b11e-b100-532b-83a4-58e6af2d9453', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('a7fd8b0b-ed4a-543a-8c62-d8c2839a91f2', '4deedbb5-4ee0-557e-83a8-fe24c77249b9', '¿Qué servicio gratuito y confidencial de INCIBE te asesora ante un problema de ciberseguridad?', '[{"id":"a","text":"El 017"},{"id":"b","text":"El 016"},{"id":"c","text":"El 010"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('a7fd8b0b-ed4a-543a-8c62-d8c2839a91f2', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'ciberseguridad-proteccion-datos'), '1', 10, null, 100); end if; end $$;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'competencia-digital-para-el-empleo') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
insert into placetaedu.modules (id, course_id, position, title) values ('c013443a-1eb8-50ea-8b70-6f2618f7c01c', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 0, 'Contraseñas y gestores') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f758a908-2730-5d91-882e-16812213a61a', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'c013443a-1eb8-50ea-8b70-6f2618f7c01c', 0, 'theory', 'Qué hace fuerte a una contraseña', '{"bloques":[{"p":"Tu contraseña es la llave de tu cuenta. Si usas la misma en varios sitios y uno de ellos sufre una filtración, quien la consiga puede probarla en todos los demás."},{"h":"Lo que importa"},{"ul":["Que sea larga: una frase de varias palabras al azar, de 16 caracteres o más, es fácil de recordar y muy difícil de adivinar.","Que sea única: una distinta para cada cuenta.","Que no contenga datos tuyos: nombres, fechas, el nombre de tu mascota o tu equipo.","Que solo la cambies cuando haya motivo (sospecha o filtración), no cada pocas semanas por costumbre."]},{"h":"Larga mejor que «rara»"},{"p":"Sustituir letras por números o símbolos («P4ssw0rd!») apenas ayuda: los programas de adivinación ya prueban esos trucos. Cuatro o cinco palabras sin relación entre sí, separadas por guiones, resisten mucho más. Un ejemplo ficticio: pinguino-reloj-nube-tren-52. No lo uses: los ejemplos publicados ya no son secretos."},{"h":"Contraseñas que no debes usar"},{"ul":["Secuencias como 123456 o qwerty.","La palabra «contraseña» o el nombre del servicio.","Tu nombre o tu fecha de nacimiento.","La misma que ya usas en otra cuenta."]},{"aviso":"No escribas ninguna contraseña real en PlacetaEDU ni se la digas a nadie. En los ejercicios solo se usan cuentas y contraseñas ficticias."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('34388734-cfe1-5622-8de3-49df02506c0b', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'c013443a-1eb8-50ea-8b70-6f2618f7c01c', 1, 'theory', 'Gestores de contraseñas y filtraciones', '{"bloques":[{"p":"Recordar decenas de contraseñas largas y distintas es imposible. Para eso existen los gestores de contraseñas."},{"h":"Qué hace un gestor"},{"ul":["Genera contraseñas largas y aleatorias para cada servicio.","Las guarda cifradas y las rellena por ti.","Solo necesitas recordar una contraseña principal: larga, única y que no uses en ningún otro sitio."]},{"p":"Hay gestores integrados en los navegadores y en el móvil, y aplicaciones independientes, algunas gratuitas. Elige uno de un proveedor conocido, activa la doble verificación en él y guarda aparte su clave de recuperación."},{"h":"Filtraciones"},{"p":"A veces una empresa sufre un ataque y se publican datos de sus usuarias y usuarios. No es culpa tuya, pero sí puedes reaccionar rápido."},{"ol":["Comprueba en un servicio fiable de filtraciones (por ejemplo, Have I Been Pwned) si tu correo aparece. Solo escribe el correo, nunca tu contraseña.","Si aparece, cambia la contraseña de ese servicio y de cualquier otro donde la repitieras.","Activa la doble verificación en esas cuentas."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4b4fa50a-ffb4-585a-841a-ac70e1ddf428', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'c013443a-1eb8-50ea-8b70-6f2618f7c01c', 2, 'quiz', 'Test del módulo 1', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('86188cb9-ce68-54fc-8ea6-1b6fd724b45a', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 0, '¿Qué contraseña es más resistente?', '[{"id":"a","text":"P4ssw0rd!"},{"id":"b","text":"luna-bicicleta-queso-nube-48"},{"id":"c","text":"12345678"},{"id":"d","text":"Marta1990"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('86188cb9-ce68-54fc-8ea6-1b6fd724b45a', 'b', 'Larga, de palabras sin relación: resiste más que los trucos de sustitución.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4b0cdcf1-7e25-5739-89ba-79c34c0c1bb5', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 1, 'Reutilizar la misma contraseña en varias cuentas es peligroso porque…', '[{"id":"a","text":"Si se filtra en un sitio, pueden probarla en todos los demás"},{"id":"b","text":"Los gestores no la aceptan"},{"id":"c","text":"Se olvida más rápido"},{"id":"d","text":"Caduca antes"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4b0cdcf1-7e25-5739-89ba-79c34c0c1bb5', 'a', 'Una filtración en un servicio compromete todos los que comparten la contraseña.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4db9221e-9a97-5f6d-850d-98c7b1357e53', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 2, '¿Cuándo conviene cambiar una contraseña?', '[{"id":"a","text":"Nunca"},{"id":"b","text":"Cuando hay sospecha de acceso o filtración"},{"id":"c","text":"Cada semana por costumbre"},{"id":"d","text":"Solo en vacaciones"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4db9221e-9a97-5f6d-850d-98c7b1357e53', 'b', 'El cambio tiene sentido cuando hay un motivo.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('488d0d01-7d88-5aac-8a44-7df0a077850e', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 3, '¿Qué ventaja tiene un gestor de contraseñas?', '[{"id":"a","text":"Que las publica para recuperarlas"},{"id":"b","text":"Que te permite usar una sola contraseña para todo"},{"id":"c","text":"Que genera y guarda contraseñas distintas y solo recuerdas una principal"},{"id":"d","text":"Que evita tener que usar la doble verificación"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('488d0d01-7d88-5aac-8a44-7df0a077850e', 'c', 'Resuelve el problema de recordar muchas contraseñas largas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('570abfdf-5c0e-5afe-8ca2-082106bb8ef5', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 4, 'La contraseña principal del gestor debe ser…', '[{"id":"a","text":"Larga, única y no usada en otro sitio"},{"id":"b","text":"Tu fecha de nacimiento"},{"id":"c","text":"Corta para no olvidarla"},{"id":"d","text":"Igual que la del correo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('570abfdf-5c0e-5afe-8ca2-082106bb8ef5', 'a', 'Es la llave de todas las demás.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('304df571-006f-5e82-8560-42a0a466a424', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 5, '¿Qué debes escribir en un servicio de comprobación de filtraciones?', '[{"id":"a","text":"Solo tu correo"},{"id":"b","text":"Tu contraseña"},{"id":"c","text":"Tu DNI y tu contraseña"},{"id":"d","text":"Tu número de tarjeta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('304df571-006f-5e82-8560-42a0a466a424', 'a', 'Nunca se introduce una contraseña en estos servicios: solo el correo.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('1d27f0df-698a-5ae6-8900-f915e10fdb05', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 6, 'Tu correo aparece en una filtración de un servicio donde repetías contraseña. ¿Qué haces?', '[{"id":"a","text":"Nada"},{"id":"b","text":"Borro el correo"},{"id":"c","text":"Cambio esa contraseña y las de otras cuentas donde la repetía, y activo la doble verificación"},{"id":"d","text":"Espero a que me avisen"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('1d27f0df-698a-5ae6-8900-f915e10fdb05', 'c', 'Se corrige la reutilización y se refuerza el acceso.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d9b2c7e3-687d-5e2e-8a36-1823e9400a14', '4b4fa50a-ffb4-585a-841a-ac70e1ddf428', 7, '¿Cuál de estas contraseñas contiene datos personales y debe evitarse?', '[{"id":"a","text":"tren-nube-reloj-silla-83"},{"id":"b","text":"pinguino-faro-tinta-sol-61"},{"id":"c","text":"arbol-viento-lapiz-mar-27"},{"id":"d","text":"lucia2008"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d9b2c7e3-687d-5e2e-8a36-1823e9400a14', 'd', 'Un nombre con un año es fácil de adivinar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('2d1a2b2e-1304-538e-8d4c-3be0c0350412', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 1, 'Doble verificación y recuperación') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('b700875c-4058-591b-8ce5-363ce12e1ed3', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), '2d1a2b2e-1304-538e-8d4c-3be0c0350412', 3, 'theory', 'Segundo factor: tipos y límites', '{"bloques":[{"p":"La doble verificación (o autenticación en dos pasos) pide una segunda prueba además de la contraseña. Aunque alguien averigüe tu contraseña, le falta esa segunda prueba."},{"h":"Tres clases de prueba"},{"ul":["Algo que sabes: la contraseña.","Algo que tienes: tu móvil o una llave de seguridad.","Algo que eres: tu huella o tu cara en el dispositivo."]},{"tabla":{"cabecera":["Método","Protección","Observaciones"],"filas":[["Código por SMS","Básica","Mejor que nada, pero se puede interceptar o desviar al cambiar la tarjeta SIM."],["Aplicación autenticadora","Buena","Genera códigos temporales en tu móvil; no depende de la red."],["Llave de seguridad o clave de acceso (passkey)","Muy buena","Resiste mejor el phishing porque solo funciona en el sitio real."],["Códigos de recuperación","Emergencia","Se guardan fuera del móvil y sirven si lo pierdes."]]}},{"h":"Cuidado"},{"ul":["Nadie legítimo te pedirá que le dictes un código de verificación. Si te lo piden por teléfono o mensaje, es un fraude.","Si te llegan avisos de aprobación que no has pedido, recházalos y cambia la contraseña: alguien la tiene."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('444812b4-baaa-5174-82d2-932f17833f68', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), '2d1a2b2e-1304-538e-8d4c-3be0c0350412', 4, 'theory', 'Recuperar y proteger el acceso', '{"bloques":[{"p":"La doble verificación protege, pero también puede dejarte fuera si pierdes el móvil. Prepara la recuperación antes de necesitarla."},{"h":"Qué guardar y dónde"},{"ul":["Los códigos de recuperación, en el gestor de contraseñas o impresos en un lugar seguro, no en un correo que te envías.","Un correo de recuperación protegido con su propia doble verificación.","Un segundo método (por ejemplo, otra llave o una app en otro dispositivo) si el servicio lo permite."]},{"h":"Revisa tus sesiones"},{"p":"Muchos servicios muestran los dispositivos con sesión abierta. Cierra los que no reconozcas y revisa de vez en cuando los avisos de acceso."},{"h":"Si crees que han entrado en tu cuenta"},{"ol":["Cambia la contraseña desde un dispositivo de confianza y cierra todas las sesiones.","Activa o revisa la doble verificación.","Revisa el correo y el teléfono de recuperación y las reglas de reenvío.","Avisa a tus contactos por si han recibido mensajes raros.","Si hay dinero o datos en riesgo, pide ayuda a INCIBE en el 017."]},{"aviso":"No pruebes estos pasos en cuentas de otras personas ni en cuentas reales dentro de los ejercicios: usa siempre la cuenta de prueba."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('815c9d81-5d16-52af-887f-35131e8aa2fb', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), '2d1a2b2e-1304-538e-8d4c-3be0c0350412', 5, 'quiz', 'Test del módulo 2', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fd274b04-faee-5d21-878d-6fa3b7b0981c', '815c9d81-5d16-52af-887f-35131e8aa2fb', 0, '¿Qué método de doble verificación es el más resistente al phishing?', '[{"id":"a","text":"Llave de seguridad o clave de acceso"},{"id":"b","text":"Código por SMS"},{"id":"c","text":"Pregunta secreta"},{"id":"d","text":"Ninguno"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fd274b04-faee-5d21-878d-6fa3b7b0981c', 'a', 'Solo funciona en el sitio real, por lo que resiste mejor el engaño.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3fe8330b-61ca-5a53-8c82-5a0b1cca731b', '815c9d81-5d16-52af-887f-35131e8aa2fb', 1, 'Alguien te llama y te pide que le dictes el código que acabas de recibir. ¿Qué haces?', '[{"id":"a","text":"Se lo digo si es del banco"},{"id":"b","text":"Se lo digo si parece amable"},{"id":"c","text":"Cuelgo: nadie legítimo pide ese código"},{"id":"d","text":"Se lo envío por mensaje"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3fe8330b-61ca-5a53-8c82-5a0b1cca731b', 'c', 'Pedir el código es una señal de fraude.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('5e263022-9f42-5b51-8817-021b543e936e', '815c9d81-5d16-52af-887f-35131e8aa2fb', 2, '¿Dónde conviene guardar los códigos de recuperación?', '[{"id":"a","text":"En una red social"},{"id":"b","text":"En una nota del móvil sin proteger"},{"id":"c","text":"En un correo que me envío a mí misma"},{"id":"d","text":"En el gestor de contraseñas o impresos en un lugar seguro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('5e263022-9f42-5b51-8817-021b543e936e', 'd', 'Deben seguir accesibles si pierdes el móvil, pero no estar al alcance de cualquiera.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4afda880-1175-5bc6-86ff-aa74087c2f86', '815c9d81-5d16-52af-887f-35131e8aa2fb', 3, 'Te llegan avisos de aprobación de inicio de sesión que no has pedido. ¿Qué haces?', '[{"id":"a","text":"Reinicio el móvil"},{"id":"b","text":"Los ignoro"},{"id":"c","text":"Los apruebo para que paren"},{"id":"d","text":"Los rechazo y cambio la contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4afda880-1175-5bc6-86ff-aa74087c2f86', 'd', 'Alguien conoce tu contraseña y está intentando entrar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('beb4884e-993a-5290-8918-d5da00aab1d1', '815c9d81-5d16-52af-887f-35131e8aa2fb', 4, '¿Qué ventaja tiene una aplicación autenticadora sobre el SMS?', '[{"id":"a","text":"No depende de la red móvil y resiste mejor el desvío de la SIM"},{"id":"b","text":"Es más lenta"},{"id":"c","text":"Es siempre gratuita"},{"id":"d","text":"No necesita móvil"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('beb4884e-993a-5290-8918-d5da00aab1d1', 'a', 'Evita riesgos de interceptación del SMS.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f937dfe4-f4c8-5119-8a70-5f446586f3de', '815c9d81-5d16-52af-887f-35131e8aa2fb', 5, 'Sospechas que han entrado en tu cuenta. ¿Qué haces primero?', '[{"id":"a","text":"Esperar a ver"},{"id":"b","text":"Avisar solo en redes"},{"id":"c","text":"Cambiar la contraseña desde un dispositivo de confianza y cerrar las sesiones abiertas"},{"id":"d","text":"Borrar la cuenta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f937dfe4-f4c8-5119-8a70-5f446586f3de', 'c', 'Se recupera el control antes de nada.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('118151b4-8422-549f-8928-10d0bd6d219b', '815c9d81-5d16-52af-887f-35131e8aa2fb', 6, '¿Por qué es importante proteger también el correo de recuperación?', '[{"id":"a","text":"Porque guarda fotos"},{"id":"b","text":"No es importante"},{"id":"c","text":"Porque sirve para restablecer otras cuentas"},{"id":"d","text":"Porque es gratuito"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('118151b4-8422-549f-8928-10d0bd6d219b', 'c', 'Quien controle el correo puede restablecer otras cuentas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a016a618-8be7-5ad6-8fcd-6426d921d11f', '815c9d81-5d16-52af-887f-35131e8aa2fb', 7, 'Ves una sesión abierta desde un navegador desconocido en otro país. ¿Qué haces?', '[{"id":"a","text":"La dejo por si acaso"},{"id":"b","text":"La cierro y cambio la contraseña"},{"id":"c","text":"Espero a mañana"},{"id":"d","text":"Nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a016a618-8be7-5ad6-8fcd-6426d921d11f', 'b', 'Una sesión desconocida es una señal de acceso no autorizado.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('fd920715-bedd-5127-8ec2-72552163fbfe', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 2, 'Laboratorio de configuración') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c3b13a9d-551c-54f8-8c5d-356f7bc3193c', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'fd920715-bedd-5127-8ec2-72552163fbfe', 6, 'theory', 'Antes del laboratorio: qué vas a configurar', '{"bloques":[{"p":"En el laboratorio configurarás una cuenta de prueba («Placeta Demo») y un móvil ficticio. Nada de esto toca tus cuentas reales. Estos son los criterios que debes aplicar."},{"h":"Cuenta"},{"ul":["Contraseña larga y única, mejor una frase de varias palabras al azar.","Doble verificación con aplicación autenticadora o llave física; el SMS es mejor que nada.","Códigos de recuperación en el gestor o en papel bien guardado.","Revisa las sesiones abiertas y cierra las que no reconozcas."]},{"h":"Móvil"},{"ul":["Bloqueo de pantalla con un PIN de varias cifras (con huella o cara), no con un patrón corto ni «deslizar».","Bloqueo automático tras poco tiempo de inactividad: cuanto menos tiempo quede abierto sin ti, mejor.","Actualizaciones automáticas: corrigen fallos que ya se están aprovechando.","Copias de seguridad automáticas, en la nube y en otro lugar, no solo en el propio móvil.","Cifrado del dispositivo activado."]},{"h":"Permisos de las apps"},{"p":"Una app debe tener solo los permisos que necesita para su función. Si una linterna pide tus contactos o un teclado de otra empresa pide acceso completo, algo no cuadra. Cuando un permiso se necesita solo al usar la app, elige «solo mientras se usa»."},{"p":"Cada ajuste vale una parte de la nota. Si fallas alguno, el laboratorio te da una pista y puedes volver a intentarlo."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('58de7c7a-f02b-5be5-892b-68f8c31918b8', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'fd920715-bedd-5127-8ec2-72552163fbfe', 7, 'lab', 'LAB-CIB-02: configuración segura', '{"autocorreccion":"LAB-CIB-02","interactivo":{"tipo":"configurar","contexto":"Configura de forma segura el móvil y la cuenta de prueba «Placeta Demo». Nada de esto toca tus cuentas reales.","ajustes":[{"id":"c1","titulo":"Nueva contraseña de la cuenta","opciones":[["a","Placeta2024"],["b","M4rta1990!"],["c","tortuga-faro-lluvia-cometa-17"],["d","123456aA"]]},{"id":"c2","titulo":"Verificación en dos pasos","opciones":[["a","Desactivada"],["b","Código por SMS"],["c","App autenticadora"],["d","Llave de seguridad física"]]},{"id":"c3","titulo":"Dónde guardas los códigos de recuperación","opciones":[["a","En un correo que me envío a mí misma"],["b","En el gestor de contraseñas o impresos en un lugar seguro"],["c","En una nota del móvil"],["d","No los guardo"]]},{"id":"c4","titulo":"Bloqueo de pantalla del móvil","opciones":[["a","Ninguno"],["b","Deslizar"],["c","Patrón de 4 puntos"],["d","PIN de 6 o más cifras (con huella o cara)"]]},{"id":"c5","titulo":"Bloqueo automático tras inactividad","opciones":[["a","Nunca"],["b","30 minutos"],["c","1 minuto"]]},{"id":"c6","titulo":"Actualizaciones del sistema y de las apps","opciones":[["a","Manuales, cuando me acuerde"],["b","Automáticas"]]},{"id":"c7","titulo":"Copias de seguridad","opciones":[["a","Ninguna"],["b","Solo en el propio móvil"],["c","Automáticas en la nube y otra copia en un disco externo"]]},{"id":"c8","titulo":"Cifrado del dispositivo","opciones":[["a","Desactivado"],["b","Activado"]]},{"id":"c10","titulo":"Sesiones abiertas: «Este móvil (Tarragona, ahora)», «Portátil de casa (Tarragona, ayer)» y «Navegador desconocido (otro país, hace 2 h)»","opciones":[["a","No hacer nada"],["b","Cerrar todas las sesiones, incluida esta"],["c","Cerrar la sesión desconocida y cambiar la contraseña"]]}],"permisos":{"titulo":"Permisos que piden las apps","opciones":[["permitir","Permitir siempre"],["uso","Solo mientras se usa"],["denegar","Denegar"]],"apps":[{"id":"p1","app":"Linterna","permiso":"Contactos"},{"id":"p2","app":"Mapas","permiso":"Ubicación"},{"id":"p3","app":"Juego de puzles","permiso":"Micrófono"},{"id":"p4","app":"Videollamadas","permiso":"Cámara"},{"id":"p5","app":"Teclado de otra empresa","permiso":"Acceso completo (puede leer lo que escribes)"},{"id":"p6","app":"App del banco","permiso":"Notificaciones"}]}},"bloques":[{"p":"Laboratorio interactivo corregido al momento. Configura la cuenta y el móvil de prueba y comprueba tu resultado. Puedes repetirlo; cuenta tu mejor intento."}]}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('bd1f65bd-3013-5aa1-85c0-77bf75f123a9', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'fd920715-bedd-5127-8ec2-72552163fbfe', 8, 'theory', 'Fuentes, créditos y avisos legales', '{"bloques":[{"h":"Autoría"},{"p":"Contenido, ejercicios y corrección automática: Departamento de Educación de Grupo de La Placeta (PlacetaEDU). Borrador didáctico pendiente de revisión pedagógica. Las cuentas, los dominios y los casos son ficticios; en el laboratorio no se usa ninguna cuenta real."},{"h":"Fuentes y recursos complementarios"},{"p":"Los recursos externos se enlazan, no se copian: pertenecen a sus titulares y se rigen por sus propias condiciones. Son complementarios y no sustituyen a las actividades evaluables."},{"fuentes":[{"titulo":"Oficina de Seguridad del Internauta","autor":"INCIBE","url":"https://www.osi.es"},{"titulo":"Digital Identity Guidelines: Authentication and Lifecycle Management (SP 800-63B)","autor":"NIST","url":"https://pages.nist.gov/800-63-3/sp800-63b.html"},{"titulo":"Have I Been Pwned","autor":"Troy Hunt","url":"https://haveibeenpwned.com","nota":"Escribe solo tu correo, nunca una contraseña."},{"titulo":"Más que una contraseña","autor":"CISA","url":"https://www.cisa.gov/MFA"}]},{"h":"Aviso"},{"p":"Este curso ofrece hábitos básicos de seguridad y no sustituye el asesoramiento profesional. Los Pz son la unidad de cuenta interna de La Placeta y no son dinero real."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('0d08a168-a75c-5409-886f-0310b19546bd', (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), 'Examen final', 15, 10, 2, 25, 50) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('78825575-5802-5603-8005-1bb18285bd36', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué es lo más importante en una contraseña?', '[{"id":"a","text":"Que sea larga y única"},{"id":"b","text":"Que incluya tu nombre"},{"id":"c","text":"Que tenga muchos símbolos raros"},{"id":"d","text":"Que sea corta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('78825575-5802-5603-8005-1bb18285bd36', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('a7964891-119c-5f6e-8a22-4d97e53b788d', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué es una frase de contraseña?', '[{"id":"a","text":"Un refrán"},{"id":"b","text":"Una frase famosa"},{"id":"c","text":"Varias palabras al azar, largas y fáciles de recordar"},{"id":"d","text":"Tu lema"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('a7964891-119c-5f6e-8a22-4d97e53b788d', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('96bfcef9-403a-58da-8e2a-5d1c2b5dac7b', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Cuándo se cambia una contraseña?', '[{"id":"a","text":"Cada día"},{"id":"b","text":"Nunca"},{"id":"c","text":"Cada vez que se enciende el ordenador"},{"id":"d","text":"Cuando hay sospecha de acceso o filtración"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('96bfcef9-403a-58da-8e2a-5d1c2b5dac7b', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('98f4129c-4b71-5311-8583-c95c0ab00b61', '0d08a168-a75c-5409-886f-0310b19546bd', 'Reutilizar contraseñas…', '[{"id":"a","text":"Facilita que una filtración afecte a varias cuentas"},{"id":"b","text":"Es más seguro"},{"id":"c","text":"Es obligatorio"},{"id":"d","text":"No tiene riesgos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('98f4129c-4b71-5311-8583-c95c0ab00b61', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('e16916c7-1f1d-5ceb-8a01-3a892d6e1d4e', '0d08a168-a75c-5409-886f-0310b19546bd', 'Un gestor de contraseñas…', '[{"id":"a","text":"Genera y guarda contraseñas distintas"},{"id":"b","text":"Publica tus claves"},{"id":"c","text":"Sustituye a la doble verificación"},{"id":"d","text":"Las envía por correo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('e16916c7-1f1d-5ceb-8a01-3a892d6e1d4e', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('9dad815e-8556-5106-89ed-fb80bbc90210', '0d08a168-a75c-5409-886f-0310b19546bd', 'La contraseña principal de un gestor debe ser…', '[{"id":"a","text":"La de tu correo"},{"id":"b","text":"Tu fecha de nacimiento"},{"id":"c","text":"Larga y única"},{"id":"d","text":"Muy corta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('9dad815e-8556-5106-89ed-fb80bbc90210', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('3899667e-667d-5d34-8672-94af160558c7', '0d08a168-a75c-5409-886f-0310b19546bd', 'En un servicio de filtraciones escribes…', '[{"id":"a","text":"Tu dirección"},{"id":"b","text":"Tu tarjeta"},{"id":"c","text":"Solo tu correo"},{"id":"d","text":"Tu contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('3899667e-667d-5d34-8672-94af160558c7', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('3a421c65-0b9b-5abf-8e7f-aef6b8bbfec0', '0d08a168-a75c-5409-886f-0310b19546bd', 'Si tu correo aparece en una filtración, lo primero es…', '[{"id":"a","text":"Cerrar el correo"},{"id":"b","text":"Cambiar la contraseña y activar la doble verificación"},{"id":"c","text":"Cambiar de móvil"},{"id":"d","text":"Esperar"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('3a421c65-0b9b-5abf-8e7f-aef6b8bbfec0', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4df30b7b-5384-50b5-82ad-f0ea5c335e09', '0d08a168-a75c-5409-886f-0310b19546bd', 'La doble verificación consiste en…', '[{"id":"a","text":"Cambiar la contraseña dos veces"},{"id":"b","text":"Usar dos correos"},{"id":"c","text":"Escribir la contraseña dos veces"},{"id":"d","text":"Pedir una segunda prueba además de la contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4df30b7b-5384-50b5-82ad-f0ea5c335e09', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('2dce115b-ad3f-5d24-8692-0635f6894b7e', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué es «algo que tienes»?', '[{"id":"a","text":"Tu correo"},{"id":"b","text":"Tu contraseña"},{"id":"c","text":"Tu nombre"},{"id":"d","text":"Tu móvil o una llave de seguridad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('2dce115b-ad3f-5d24-8692-0635f6894b7e', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4a6101cb-0ba7-54e2-8e4d-e45633141dba', '0d08a168-a75c-5409-886f-0310b19546bd', 'El SMS como segundo factor…', '[{"id":"a","text":"Es mejor que nada, pero protege menos que otras opciones"},{"id":"b","text":"Es obligatorio"},{"id":"c","text":"No funciona nunca"},{"id":"d","text":"Es el más seguro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4a6101cb-0ba7-54e2-8e4d-e45633141dba', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('d15c6582-ad12-56bf-8386-509772c3b7ac', '0d08a168-a75c-5409-886f-0310b19546bd', 'Una llave de seguridad o clave de acceso…', '[{"id":"a","text":"Se comparte con amistades"},{"id":"b","text":"Pide el código a quien llama"},{"id":"c","text":"Resiste mejor el phishing"},{"id":"d","text":"Es menos segura que el SMS"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('d15c6582-ad12-56bf-8386-509772c3b7ac', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('e3ac469d-0d34-5c76-8f26-67c56e0cfd47', '0d08a168-a75c-5409-886f-0310b19546bd', 'Alguien te pide el código de verificación por teléfono. ¿Qué haces?', '[{"id":"a","text":"Se lo doy"},{"id":"b","text":"Cuelgo: es un fraude"},{"id":"c","text":"Se lo envío por mensaje"},{"id":"d","text":"Se lo digo si es amable"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('e3ac469d-0d34-5c76-8f26-67c56e0cfd47', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('287bbfae-e6c3-55f5-8f4b-12167580c00b', '0d08a168-a75c-5409-886f-0310b19546bd', 'Los códigos de recuperación sirven para…', '[{"id":"a","text":"Cobrar premios"},{"id":"b","text":"Cambiar de operador"},{"id":"c","text":"Entrar si pierdes el segundo factor"},{"id":"d","text":"Ver tus contraseñas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('287bbfae-e6c3-55f5-8f4b-12167580c00b', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('2e938ca4-fd97-51fd-8051-c169b65bf6c7', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Dónde se guardan los códigos de recuperación?', '[{"id":"a","text":"En un correo a ti misma"},{"id":"b","text":"En el gestor o en papel bien guardado"},{"id":"c","text":"En el escritorio"},{"id":"d","text":"En una red social"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('2e938ca4-fd97-51fd-8051-c169b65bf6c7', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('aa4a2270-20b9-54a3-8265-35b152671400', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué haces con una sesión abierta que no reconoces?', '[{"id":"a","text":"La ignoro"},{"id":"b","text":"La comparto"},{"id":"c","text":"La cierro y cambio la contraseña"},{"id":"d","text":"La guardo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('aa4a2270-20b9-54a3-8265-35b152671400', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('0c25fc24-b23b-5e03-833f-2156fd930d9e', '0d08a168-a75c-5409-886f-0310b19546bd', 'Alguien ha entrado en tu cuenta. ¿Qué haces primero?', '[{"id":"a","text":"Borro mis datos"},{"id":"b","text":"Culpo a un amigo"},{"id":"c","text":"Recupero el control: nueva contraseña y cerrar sesiones"},{"id":"d","text":"Espero"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('0c25fc24-b23b-5e03-833f-2156fd930d9e', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('61163b13-5f11-5c0b-8513-fc8cb3c314d4', '0d08a168-a75c-5409-886f-0310b19546bd', 'El correo de recuperación debe…', '[{"id":"a","text":"Ser compartido"},{"id":"b","text":"No usarse nunca"},{"id":"c","text":"Estar abierto en todos los dispositivos"},{"id":"d","text":"Estar protegido con su propia doble verificación"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('61163b13-5f11-5c0b-8513-fc8cb3c314d4', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('84475189-92db-54a9-880a-85331145ee85', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué bloqueo de pantalla es más seguro?', '[{"id":"a","text":"Deslizar"},{"id":"b","text":"Ninguno"},{"id":"c","text":"PIN de seis o más cifras con huella o cara"},{"id":"d","text":"Patrón de cuatro puntos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('84475189-92db-54a9-880a-85331145ee85', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('c5be5283-0829-573a-8f31-2508d3c06055', '0d08a168-a75c-5409-886f-0310b19546bd', 'El bloqueo automático conviene…', '[{"id":"a","text":"Con poco tiempo de inactividad"},{"id":"b","text":"Nunca"},{"id":"c","text":"Solo de noche"},{"id":"d","text":"A los 30 minutos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('c5be5283-0829-573a-8f31-2508d3c06055', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('d6dc13a7-306c-5c67-80dc-58213f92fc64', '0d08a168-a75c-5409-886f-0310b19546bd', 'Las actualizaciones automáticas…', '[{"id":"a","text":"Borran las copias"},{"id":"b","text":"Corrigen fallos de seguridad sin depender de tu memoria"},{"id":"c","text":"Gastan batería sin utilidad"},{"id":"d","text":"Son peligrosas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('d6dc13a7-306c-5c67-80dc-58213f92fc64', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('998a0c9c-6038-5b94-8cfb-9c74bba26cfb', '0d08a168-a75c-5409-886f-0310b19546bd', 'Una buena copia de seguridad es…', '[{"id":"a","text":"Manual una vez al año"},{"id":"b","text":"Solo en el propio móvil"},{"id":"c","text":"Automática, fuera del dispositivo y con otra copia"},{"id":"d","text":"Ninguna"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('998a0c9c-6038-5b94-8cfb-9c74bba26cfb', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('0531c256-5146-5eeb-85a9-3262f68a0233', '0d08a168-a75c-5409-886f-0310b19546bd', 'El cifrado del dispositivo…', '[{"id":"a","text":"Acelera el móvil"},{"id":"b","text":"No hace falta"},{"id":"c","text":"Protege tus datos si lo pierdes"},{"id":"d","text":"Borra los datos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('0531c256-5146-5eeb-85a9-3262f68a0233', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8ffba6c6-4940-5ff6-830a-ffe63bfd80d0', '0d08a168-a75c-5409-886f-0310b19546bd', 'Una linterna pide acceso a tus contactos. ¿Qué haces?', '[{"id":"a","text":"Lo ignoro"},{"id":"b","text":"Lo permito"},{"id":"c","text":"Lo deniego: no lo necesita"},{"id":"d","text":"Lo permito siempre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8ffba6c6-4940-5ff6-830a-ffe63bfd80d0', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('76fb75aa-955c-5434-80bd-01956ed3f4c7', '0d08a168-a75c-5409-886f-0310b19546bd', 'Un permiso que solo se necesita al usar la app se concede…', '[{"id":"a","text":"Nunca"},{"id":"b","text":"Solo mientras se usa"},{"id":"c","text":"Siempre"},{"id":"d","text":"A todas las apps"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('76fb75aa-955c-5434-80bd-01956ed3f4c7', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('cdedaf65-f46c-5a45-8a70-8c60e925fcd4', '0d08a168-a75c-5409-886f-0310b19546bd', 'Un teclado de otra empresa pide acceso completo. ¿Qué implica?', '[{"id":"a","text":"Que puede leer lo que escribes"},{"id":"b","text":"Que es gratuito"},{"id":"c","text":"Que mejora la batería"},{"id":"d","text":"Nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('cdedaf65-f46c-5a45-8a70-8c60e925fcd4', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('d4bba42a-db80-56f3-89ee-29c5e239ec56', '0d08a168-a75c-5409-886f-0310b19546bd', 'Si te llegan avisos de aprobación de acceso que no has pedido…', '[{"id":"a","text":"Los reenvío"},{"id":"b","text":"Los apruebo"},{"id":"c","text":"Los ignoro"},{"id":"d","text":"Los rechazo y cambio la contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('d4bba42a-db80-56f3-89ee-29c5e239ec56', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('844e039f-ffe9-5fee-8893-c15a15261ec1', '0d08a168-a75c-5409-886f-0310b19546bd', 'Una contraseña como «Lucia2008» es…', '[{"id":"a","text":"Muy segura"},{"id":"b","text":"Única"},{"id":"c","text":"Larga"},{"id":"d","text":"Fácil de adivinar por contener datos personales"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('844e039f-ffe9-5fee-8893-c15a15261ec1', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('aeaef34d-f255-5cb0-8f1a-6d08fe10e6d0', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Es obligatorio cambiar las contraseñas cada pocas semanas?', '[{"id":"a","text":"No: se cambian cuando hay motivo"},{"id":"b","text":"Sí, cada día"},{"id":"c","text":"Sí, cada semana"},{"id":"d","text":"Siempre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('aeaef34d-f255-5cb0-8f1a-6d08fe10e6d0', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('41475956-ef52-5f28-8daa-ce1616c81f5c', '0d08a168-a75c-5409-886f-0310b19546bd', '¿Qué haces con las contraseñas reales en un ejercicio de PlacetaEDU?', '[{"id":"a","text":"Las comparto"},{"id":"b","text":"Las publico"},{"id":"c","text":"No las escribo: uso solo cuentas ficticias"},{"id":"d","text":"Las escribo para comprobar"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('41475956-ef52-5f28-8daa-ce1616c81f5c', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'contrasenas-y-doble-verificacion'), '1', 15, '2027-02-01T23:59:00+01:00', 100); end if; end $$;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'emprendimiento-digital') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'emprendimiento-digital') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
insert into placetaedu.modules (id, course_id, position, title) values ('7985a35d-9b9e-577b-8001-44983f29231c', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), 0, 'Qué es la IA generativa') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('65b63819-6701-574a-8b9b-064ddc6e08fa', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '7985a35d-9b9e-577b-8001-44983f29231c', 0, 'theory', 'Qué es y cómo funciona la IA generativa', '{"bloques":[{"p":"Un asistente de IA generativa produce textos, imágenes u otros contenidos a partir de lo que le pides. Para usarlo bien conviene entender, sin tecnicismos, qué hace por dentro."},{"h":"Predice, no consulta"},{"p":"Un modelo de lenguaje se entrena con enormes cantidades de texto y aprende qué palabras suelen seguir a otras. Al responder, construye una respuesta que suena coherente. No es un buscador ni una enciclopedia: no «sabe» si lo que escribe es verdad."},{"h":"Qué hace bien"},{"ul":["Resumir, reformular y cambiar el tono de un texto.","Proponer ideas, esquemas y borradores.","Explicar un tema de varias maneras y con ejemplos.","Ayudar a ordenar tareas o preparar preguntas."]},{"h":"Dónde falla"},{"ul":["Inventa datos, citas, enlaces y referencias con mucha seguridad (las llamadas «alucinaciones»).","Puede quedarse desfasado: no conoce lo ocurrido después de su entrenamiento, salvo que tenga acceso a búsqueda.","Puede repetir sesgos de los textos con los que aprendió.","Puede fallar en cuentas y razonamientos largos."]},{"aviso":"Que una respuesta suene segura no significa que sea correcta. La responsabilidad de lo que uses es tuya, no de la herramienta."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('999ab7b5-b53e-5181-8e77-e778d7ca6802', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '7985a35d-9b9e-577b-8001-44983f29231c', 1, 'theory', 'Privacidad, límites y uso responsable', '{"bloques":[{"p":"Lo que escribes en un asistente puede almacenarse y, según el servicio y sus ajustes, usarse para mejorarlo. Trátalo como si escribieras en un lugar semipúblico."},{"h":"Qué no introducir"},{"ul":["Datos personales tuyos o de otras personas: DNI, direcciones, teléfonos, salud.","Contraseñas, claves o códigos.","Documentos confidenciales de tu trabajo o de tu asociación.","Imágenes o conversaciones privadas de terceros."]},{"p":"Si necesitas ayuda con un texto que contiene datos, sustitúyelos antes por datos genéricos: «Persona A», «Entidad X», «cantidad X»."},{"h":"Uso responsable"},{"ul":["Revisa y asume lo que publicas: eres quien responde.","Si el uso de IA es relevante (trabajos, normas de una convocatoria), indícalo con honestidad.","No hagas pasar por tuyo algo que no has revisado ni entendido.","Respeta los derechos de autor y de imagen: no pidas imitar a personas concretas ni suplantarlas."]},{"h":"Revisa los ajustes"},{"p":"Muchos servicios permiten desactivar el uso de tus conversaciones para entrenar o borrar el historial. Mira las opciones de privacidad de la herramienta que uses."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('595ba732-7005-5154-88a6-2f482ae36037', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '7985a35d-9b9e-577b-8001-44983f29231c', 2, 'quiz', 'Test del módulo 1', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('29344619-05db-5d6e-8dda-c9d68e6814c1', '595ba732-7005-5154-88a6-2f482ae36037', 0, '¿Cómo genera un modelo de lenguaje sus respuestas?', '[{"id":"a","text":"Llamando a una persona experta"},{"id":"b","text":"Prediciendo qué palabras encajan según lo aprendido"},{"id":"c","text":"Consultando una base de datos de hechos verificados"},{"id":"d","text":"Copiando una página web concreta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('29344619-05db-5d6e-8dda-c9d68e6814c1', 'b', 'Construye texto probable, no consulta hechos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2ca6149b-c29a-5d0e-85a2-4bc7b76c14a3', '595ba732-7005-5154-88a6-2f482ae36037', 1, 'Una «alucinación» de la IA es…', '[{"id":"a","text":"Un fallo del ordenador"},{"id":"b","text":"Una imagen borrosa"},{"id":"c","text":"Un dato o cita inventada presentada con seguridad"},{"id":"d","text":"Un anuncio"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2ca6149b-c29a-5d0e-85a2-4bc7b76c14a3', 'c', 'Son contenidos falsos expresados con aparente seguridad.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4a3a8678-f1e4-5019-8241-b9b686a5e68c', '595ba732-7005-5154-88a6-2f482ae36037', 2, '¿Para qué tarea es más adecuada la IA generativa?', '[{"id":"a","text":"Como única fuente para una decisión médica"},{"id":"b","text":"Para proponer un borrador que luego revisarás"},{"id":"c","text":"Para certificar datos legales"},{"id":"d","text":"Para sustituir una fuente oficial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4a3a8678-f1e4-5019-8241-b9b686a5e68c', 'b', 'Es útil como apoyo, no como fuente final.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('dea943be-2fe8-5391-83f6-f6120b58ced0', '595ba732-7005-5154-88a6-2f482ae36037', 3, 'Una respuesta suena muy segura. ¿Qué implica?', '[{"id":"a","text":"Que está verificada"},{"id":"b","text":"Que es oficial"},{"id":"c","text":"Que es correcta"},{"id":"d","text":"Nada sobre su exactitud"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('dea943be-2fe8-5391-83f6-f6120b58ced0', 'd', 'El tono seguro no es prueba de acierto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('9be897ae-374b-576c-8c1d-fc474103f958', '595ba732-7005-5154-88a6-2f482ae36037', 4, '¿Qué NO deberías escribir en un asistente de IA?', '[{"id":"a","text":"Tu DNI y datos de salud"},{"id":"b","text":"Una petición de resumen de un texto público"},{"id":"c","text":"Una pregunta general sobre un tema"},{"id":"d","text":"Una idea para un cartel genérico"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('9be897ae-374b-576c-8c1d-fc474103f958', 'a', 'Los datos personales y sensibles no deben introducirse.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('8b5dddcf-10a5-5640-833e-c54922a46d77', '595ba732-7005-5154-88a6-2f482ae36037', 5, 'Necesitas ayuda con un correo que contiene nombres reales. ¿Qué haces?', '[{"id":"a","text":"Lo envío primero por redes"},{"id":"b","text":"Lo pego tal cual"},{"id":"c","text":"Sustituyo los nombres y datos por marcadores genéricos"},{"id":"d","text":"Añado más datos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('8b5dddcf-10a5-5640-833e-c54922a46d77', 'c', 'Se anonimiza antes de introducir el texto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7ad21029-63a5-5f22-8103-1688aefd32bd', '595ba732-7005-5154-88a6-2f482ae36037', 6, '¿Por qué una IA puede desconocer algo reciente?', '[{"id":"a","text":"Porque se entrena hasta una fecha y luego no aprende sola"},{"id":"b","text":"Porque ignora lo nuevo a propósito"},{"id":"c","text":"Porque está estropeada"},{"id":"d","text":"Porque no tiene memoria"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7ad21029-63a5-5f22-8103-1688aefd32bd', 'a', 'Tiene una fecha de corte, salvo que busque en la web.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('7d694407-f2a4-5f9b-8e66-b7a7b27aed04', '595ba732-7005-5154-88a6-2f482ae36037', 7, 'Si publicas un texto con ayuda de IA y contiene un error, ¿quién responde?', '[{"id":"a","text":"El fabricante siempre"},{"id":"b","text":"Quien lo publica"},{"id":"c","text":"Nadie"},{"id":"d","text":"La herramienta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('7d694407-f2a4-5f9b-8e66-b7a7b27aed04', 'b', 'La responsabilidad de lo que usas es tuya.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('8ddfc5e5-ef83-5883-853e-157e4a597097', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), 1, 'Pedir bien') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('0a959730-909d-56c0-80c7-c74c9ae18325', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '8ddfc5e5-ef83-5883-853e-157e4a597097', 3, 'theory', 'Pedir bien: instrucción, contexto y formato', '{"bloques":[{"p":"La calidad de la respuesta depende mucho de lo que pides. Una petición vaga recibe una respuesta genérica; una petición clara recibe una respuesta útil."},{"h":"Cinco ingredientes"},{"ol":["Objetivo: qué quieres conseguir y para qué.","Contexto: a quién va dirigido y qué situación hay.","Condiciones: extensión, tono, qué incluir o evitar.","Formato: lista, tabla, correo, esquema.","Material: el texto o los datos con los que debe trabajar (sin datos personales)."]},{"tabla":{"cabecera":["Petición vaga","Petición clara"],"filas":[["Escribe un cartel","Redacta el texto de un cartel de 40 palabras para un taller gratuito de cocina en una asociación vecinal ficticia; tono cercano; incluye fecha y lugar como marcadores"],["Resume esto","Resume en cinco puntos para personas que no conocen el tema, con un lenguaje sencillo"],["Dame ideas","Dame diez ideas de actividades para una tarde de domingo con personas mayores; para cada una indica material necesario y duración"]]}},{"h":"Conversa y mejora"},{"p":"No hace falta acertar a la primera. Pide cambios concretos: «hazlo más corto», «usa frases más sencillas», «añade un ejemplo», «cámbialo a una lista». Es más eficaz corregir en pasos que repetir la petición entera."},{"h":"Pide que se explique"},{"p":"Puedes pedir que indique qué supuestos ha hecho, qué datos le faltan o qué partes no está seguro. Una buena herramienta debe admitir sus límites; si no lo hace, desconfía."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('702ffaf3-d4e4-5f14-8073-d960a0a48df2', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '8ddfc5e5-ef83-5883-853e-157e4a597097', 4, 'theory', 'Plantillas y errores frecuentes al pedir', '{"bloques":[{"h":"Una plantilla básica"},{"p":"Actúa como [rol]. Necesito [objetivo] para [público]. Contexto: [situación]. Condiciones: [extensión, tono, qué evitar]. Formato: [lista, tabla…]. Si te falta información, pregúntamela antes de responder."},{"h":"Errores frecuentes"},{"ul":["Pedir demasiado a la vez: mejor dividir en pasos.","No dar contexto: la respuesta será genérica.","Pegar datos personales o confidenciales.","Fiarse de la primera respuesta sin comprobarla.","Pedir citas o enlaces sin comprobar después que existen."]},{"h":"Cuando no responde bien"},{"ul":["Reformula con más contexto y un ejemplo del resultado que esperas.","Divide la tarea en partes más pequeñas.","Pídele que te haga preguntas antes de responder.","Si sigue fallando, quizá la herramienta no sirva para esa tarea."]},{"aviso":"En los ejercicios usa solo textos ficticios o públicos. No pegues documentos reales con datos de personas."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '8ddfc5e5-ef83-5883-853e-157e4a597097', 5, 'quiz', 'Test del módulo 2', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e7c8d64b-b1be-5b95-8195-bcfdd1cf67a4', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 0, '¿Qué petición es más clara?', '[{"id":"a","text":"Cartel"},{"id":"b","text":"Redacta un cartel de 40 palabras para un taller gratuito de cocina, tono cercano, con fecha y lugar como marcadores"},{"id":"c","text":"Haz lo que sea"},{"id":"d","text":"Escribe algo sobre cocina"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e7c8d64b-b1be-5b95-8195-bcfdd1cf67a4', 'b', 'Incluye objetivo, público, condiciones y formato.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('61b74573-263b-54db-88c0-7a91ea1d1e93', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 1, '¿Cuál NO es un ingrediente de una buena petición?', '[{"id":"a","text":"Contexto"},{"id":"b","text":"Formato"},{"id":"c","text":"Un dato personal de otra persona"},{"id":"d","text":"Objetivo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('61b74573-263b-54db-88c0-7a91ea1d1e93', 'c', 'Los datos personales no deben incluirse.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('24063a03-4320-51fc-815a-47a7065a3707', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 2, 'La respuesta es demasiado larga. ¿Qué haces?', '[{"id":"a","text":"Empiezo otra conversación"},{"id":"b","text":"Pido que la acorte a cinco líneas manteniendo lo esencial"},{"id":"c","text":"La uso tal cual"},{"id":"d","text":"Cambio de tema"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('24063a03-4320-51fc-815a-47a7065a3707', 'b', 'Se corrige con instrucciones concretas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4cac170a-7ba6-519e-8171-ab715827cc00', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 3, 'Para que la IA pregunte lo que le falta, puedes añadir…', '[{"id":"a","text":"«Sé breve»"},{"id":"b","text":"«Responde rápido»"},{"id":"c","text":"«No hagas preguntas»"},{"id":"d","text":"«Si te falta información, pregúntamela antes de responder»"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4cac170a-7ba6-519e-8171-ab715827cc00', 'd', 'Ayuda a evitar suposiciones.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('6b5cc6f2-78d0-5766-8057-fad893b4f7a4', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 4, '¿Qué es mejor ante una tarea muy grande?', '[{"id":"a","text":"Evitarla"},{"id":"b","text":"Dividirla en pasos"},{"id":"c","text":"Pedirlo todo en un mensaje"},{"id":"d","text":"Repetirla igual"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('6b5cc6f2-78d0-5766-8057-fad893b4f7a4', 'b', 'En pasos suele salir mejor.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d9191cf0-0b60-5b5a-8fdf-4a95095c6686', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 5, 'Una petición dice «Resume esto». ¿Qué le falta?', '[{"id":"a","text":"Nada"},{"id":"b","text":"Público, extensión y formato"},{"id":"c","text":"Un color"},{"id":"d","text":"Un título"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d9191cf0-0b60-5b5a-8fdf-4a95095c6686', 'b', 'Faltan condiciones que orienten la respuesta.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('042803ba-687a-5c04-8e30-911b00b484f8', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 6, '¿Por qué pedir que indique sus supuestos?', '[{"id":"a","text":"No sirve"},{"id":"b","text":"Para que parezca más inteligente"},{"id":"c","text":"Para detectar qué ha dado por hecho sin saberlo"},{"id":"d","text":"Para alargar la respuesta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('042803ba-687a-5c04-8e30-911b00b484f8', 'c', 'Ayuda a detectar errores o vacíos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('495d52db-8a2a-53c8-8dca-ac78adbe6e02', '13ac8e29-3b3b-5054-8473-a47ed9cd9c8a', 7, 'Pides a la IA enlaces a fuentes. ¿Qué haces con ellos?', '[{"id":"a","text":"Los doy por buenos"},{"id":"b","text":"Compruebo que existen y dicen lo que afirma"},{"id":"c","text":"Los publico sin abrir"},{"id":"d","text":"Los borro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('495d52db-8a2a-53c8-8dca-ac78adbe6e02', 'b', 'Pueden estar inventados.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('166bb8bc-9229-527d-8b70-d94002396500', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), 2, 'Revisar mejor') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1edc4bfb-0d65-570b-8973-eb463d08d552', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '166bb8bc-9229-527d-8b70-d94002396500', 6, 'theory', 'Comprobar hechos, datos y citas', '{"bloques":[{"p":"Revisar es la mitad del trabajo. Una respuesta de IA es un borrador: hasta que la compruebas, no sabes si es correcta."},{"h":"Qué comprobar siempre"},{"ul":["Nombres, fechas, cifras y leyes.","Citas textuales y enlaces: pueden estar inventados.","Cuentas: repítelas tú o con una hoja de cálculo.","Afirmaciones sobre salud, dinero o derechos: contrástalas con fuentes oficiales."]},{"h":"Cómo comprobar"},{"ol":["Elige las afirmaciones importantes.","Búscalas en una fuente fiable e independiente.","Compara: ¿coincide? Si no encuentras la fuente, trátalo como no confirmado.","Corrige el texto antes de usarlo."]},{"h":"Señales de alerta"},{"ul":["Citas con autor, título y año demasiado perfectos que no encuentras.","Cifras exactas sin fuente.","Respuestas distintas si repites la pregunta.","Un tono tajante sobre un tema discutido."]},{"p":"Cuanto mayor sea el riesgo de equivocarse (salud, dinero, derechos), mayor debe ser la comprobación."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('dda58410-adfc-5cd6-8acc-e8a54c4901e6', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '166bb8bc-9229-527d-8b70-d94002396500', 7, 'theory', 'Sesgos, estilo propio y decisión final', '{"bloques":[{"h":"Sesgos"},{"p":"Los modelos aprenden de textos humanos y pueden reproducir estereotipos. Si un resultado generaliza sobre un grupo de personas, replantéalo y pide una versión neutra."},{"h":"Tu voz"},{"p":"Un texto de IA suele sonar genérico. Revísalo: quita lo que sobra, añade ejemplos tuyos y ajusta el tono a quien lo va a leer."},{"h":"Decisión final"},{"ul":["Para temas de salud, legales o económicos, la IA no sustituye a un profesional.","Si no entiendes algo de lo que has recibido, no lo uses.","Guarda la fuente original de lo que compruebes."]},{"h":"Lista final de revisión"},{"ol":["¿He quitado los datos personales antes de pedir?","¿He comprobado las cifras, citas y enlaces importantes?","¿Suena a mí y es adecuado para quien lo lee?","¿Puedo explicar y defender lo que publico?"]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('7f3d9a94-905a-53a9-8201-957967a2553b', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '166bb8bc-9229-527d-8b70-d94002396500', 8, 'quiz', 'Caso práctico: el texto con errores', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fd82abd5-7be3-5352-89cf-63589ea348c6', '7f3d9a94-905a-53a9-8201-957967a2553b', 0, 'Pides un resumen de un tema y la IA incluye «según el estudio de López y Pérez, 2021». ¿Qué haces?', '[{"id":"a","text":"Cambio el año"},{"id":"b","text":"Lo cito sin más"},{"id":"c","text":"Busco el estudio para comprobar que existe y dice eso"},{"id":"d","text":"Lo borro y lo invento yo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fd82abd5-7be3-5352-89cf-63589ea348c6', 'c', 'Las citas pueden estar inventadas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('dfc26dec-98d9-5ccc-8744-40fcb80fcf1f', '7f3d9a94-905a-53a9-8201-957967a2553b', 1, 'La IA afirma que una ayuda tiene un plazo concreto. ¿Qué haces?', '[{"id":"a","text":"Lo reenvío"},{"id":"b","text":"Espero"},{"id":"c","text":"Lo compruebo en la web oficial de la entidad que la convoca"},{"id":"d","text":"Lo comparto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('dfc26dec-98d9-5ccc-8744-40fcb80fcf1f', 'c', 'Las fechas y plazos se contrastan en la fuente oficial.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('97a46c58-b9d6-566b-8e0e-d240ed20a34b', '7f3d9a94-905a-53a9-8201-957967a2553b', 2, 'La IA suma mal una tabla. ¿Qué haces?', '[{"id":"a","text":"Aprovecho el resultado"},{"id":"b","text":"Repito la cuenta con una hoja de cálculo"},{"id":"c","text":"Le pregunto en otra conversación"},{"id":"d","text":"Nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('97a46c58-b9d6-566b-8e0e-d240ed20a34b', 'b', 'Las cuentas se verifican.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4ae494f8-8708-545c-8578-60f1c6c75443', '7f3d9a94-905a-53a9-8201-957967a2553b', 3, 'Un texto de IA generaliza sobre «las personas de cierto origen». ¿Qué haces?', '[{"id":"a","text":"Lo guardo"},{"id":"b","text":"Lo reescribo sin estereotipos"},{"id":"c","text":"Lo reenvío"},{"id":"d","text":"Lo publico"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4ae494f8-8708-545c-8578-60f1c6c75443', 'b', 'Hay que detectar y corregir los sesgos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2fa1b6be-748c-55d7-86f7-43557436b8c3', '7f3d9a94-905a-53a9-8201-957967a2553b', 4, 'Repites la misma pregunta y recibes dos cifras distintas. ¿Qué indica?', '[{"id":"a","text":"Que no es una fuente fiable para ese dato y hay que comprobarlo"},{"id":"b","text":"Que ambas son correctas"},{"id":"c","text":"Nada"},{"id":"d","text":"Que la herramienta es nueva"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2fa1b6be-748c-55d7-86f7-43557436b8c3', 'a', 'La inconsistencia es señal de alerta.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('aa13ccd6-31b7-5fa1-8360-42ae32734b6b', '7f3d9a94-905a-53a9-8201-957967a2553b', 5, 'El texto es correcto pero suena genérico. ¿Qué haces?', '[{"id":"a","text":"Lo borro"},{"id":"b","text":"Pido otro igual"},{"id":"c","text":"Lo publico"},{"id":"d","text":"Lo adapto con ejemplos propios y mi tono"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('aa13ccd6-31b7-5fa1-8360-42ae32734b6b', 'd', 'Se personaliza y se asume.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('6aa9db12-6db8-5aca-8ab0-daf61fe5328f', '7f3d9a94-905a-53a9-8201-957967a2553b', 6, 'Un amigo te pasa un diagnóstico generado por IA. ¿Qué le aconsejas?', '[{"id":"a","text":"Ignorar sus síntomas"},{"id":"b","text":"Compartirlo"},{"id":"c","text":"Seguirlo"},{"id":"d","text":"Consultar con un profesional sanitario"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('6aa9db12-6db8-5aca-8ab0-daf61fe5328f', 'd', 'La salud requiere atención profesional.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c64c22d6-0e6f-58f7-89b0-216c43077045', '7f3d9a94-905a-53a9-8201-957967a2553b', 7, '¿Qué dato puedes incluir en una petición a la IA?', '[{"id":"a","text":"Un texto con nombres sustituidos por «Persona A»"},{"id":"b","text":"Tu contraseña"},{"id":"c","text":"El DNI de un vecino"},{"id":"d","text":"Un informe confidencial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c64c22d6-0e6f-58f7-89b0-216c43077045', 'a', 'Se anonimiza antes de pegar el texto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('eee8ccb7-47fd-57bf-858a-66a1628a66e2', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '166bb8bc-9229-527d-8b70-d94002396500', 9, 'theory', 'Fuentes, créditos y avisos legales', '{"bloques":[{"h":"Autoría"},{"p":"Contenido, ejercicios y corrección automática: Departamento de Educación de Grupo de La Placeta (PlacetaEDU). Borrador didáctico pendiente de revisión pedagógica. No se utiliza ninguna herramienta ni cuenta real: los casos y textos son ficticios."},{"h":"Fuentes y recursos complementarios"},{"p":"Los recursos externos se enlazan, no se copian: pertenecen a sus titulares y se rigen por sus propias condiciones. Son complementarios y no sustituyen a las actividades evaluables."},{"fuentes":[{"titulo":"Reglamento (UE) 2024/1689 de Inteligencia Artificial","autor":"Unión Europea","url":"https://eur-lex.europa.eu/eli/reg/2024/1689/oj"},{"titulo":"Guía sobre IA y protección de datos","autor":"Agencia Española de Protección de Datos","url":"https://www.aepd.es"},{"titulo":"Marco de gestión de riesgos de la IA (AI RMF 1.0)","autor":"NIST","url":"https://www.nist.gov/itl/ai-risk-management-framework"},{"titulo":"Recomendación sobre la ética de la inteligencia artificial","autor":"UNESCO","url":"https://www.unesco.org/en/artificial-intelligence/recommendation-ethics"}]},{"h":"Aviso"},{"p":"Este curso no recomienda ningún producto. No sustituye el consejo profesional de salud, jurídico o financiero. Los Pz son la unidad de cuenta interna de La Placeta y no son dinero real."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('1de5bccd-75f9-556e-8338-7a2d9dae1986', (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), 'Examen final', 15, 10, 2, 25, 50) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('a802cd7f-7ee5-5b01-8056-d7c3c14ec7b9', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Un modelo de lenguaje…', '[{"id":"a","text":"Predice texto probable a partir de lo aprendido"},{"id":"b","text":"Verifica cada dato"},{"id":"c","text":"Solo busca en internet"},{"id":"d","text":"Es un humano"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('a802cd7f-7ee5-5b01-8056-d7c3c14ec7b9', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('e07a0b20-fdd6-5261-833d-84d7fdbabe15', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Una alucinación es…', '[{"id":"a","text":"Un virus"},{"id":"b","text":"Un error de pantalla"},{"id":"c","text":"Un contenido inventado dicho con seguridad"},{"id":"d","text":"Un anuncio"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('e07a0b20-fdd6-5261-833d-84d7fdbabe15', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('b7563894-ee1f-5397-85f6-911c3e9268ce', '1de5bccd-75f9-556e-8338-7a2d9dae1986', '¿Qué haces con una cita que da la IA?', '[{"id":"a","text":"La subo"},{"id":"b","text":"La traduzco"},{"id":"c","text":"La publico"},{"id":"d","text":"Compruebo que existe"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('b7563894-ee1f-5397-85f6-911c3e9268ce', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8726525f-c69d-5848-8e4d-929b98242c5b', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'El tono seguro de una respuesta…', '[{"id":"a","text":"No prueba que sea correcta"},{"id":"b","text":"Es oficial"},{"id":"c","text":"La hace correcta"},{"id":"d","text":"La verifica"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8726525f-c69d-5848-8e4d-929b98242c5b', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('dd8c22db-e121-530d-88be-7e72ac7237d1', '1de5bccd-75f9-556e-8338-7a2d9dae1986', '¿Qué no debes escribir?', '[{"id":"a","text":"Un texto público"},{"id":"b","text":"Una idea de cartel"},{"id":"c","text":"Datos personales o contraseñas"},{"id":"d","text":"Un tema general"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('dd8c22db-e121-530d-88be-7e72ac7237d1', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('59147454-b22c-54de-8244-6d1113eef70f', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Para usar un texto con datos reales…', '[{"id":"a","text":"Lo pego igual"},{"id":"b","text":"Añado más datos"},{"id":"c","text":"Sustituyo los datos por marcadores genéricos"},{"id":"d","text":"Lo mando por redes"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('59147454-b22c-54de-8244-6d1113eef70f', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4dca32df-f8be-5aec-8a1c-903d65df3e6c', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'La IA puede desconocer lo reciente porque…', '[{"id":"a","text":"Odia lo nuevo"},{"id":"b","text":"Tiene una fecha de corte de su entrenamiento"},{"id":"c","text":"Se apaga"},{"id":"d","text":"Le falta batería"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4dca32df-f8be-5aec-8a1c-903d65df3e6c', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('30e3aa37-dd32-5f93-8098-05bc443f80c5', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Si publicas algo con un error de la IA, responde…', '[{"id":"a","text":"El navegador"},{"id":"b","text":"Quien lo publica"},{"id":"c","text":"La herramienta"},{"id":"d","text":"Nadie"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('30e3aa37-dd32-5f93-8098-05bc443f80c5', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4d798654-27bf-530b-84c4-aa6840c1a8a4', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Una petición clara incluye…', '[{"id":"a","text":"Un emoji"},{"id":"b","text":"Objetivo, contexto, condiciones y formato"},{"id":"c","text":"Solo una palabra"},{"id":"d","text":"Una amenaza"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4d798654-27bf-530b-84c4-aa6840c1a8a4', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('1413c496-2883-5218-8f4c-9b878a41f82a', '1de5bccd-75f9-556e-8338-7a2d9dae1986', '¿Qué mejora más el resultado?', '[{"id":"a","text":"Escribir más rápido"},{"id":"b","text":"Dar contexto y público"},{"id":"c","text":"Repetir lo mismo"},{"id":"d","text":"Usar mayúsculas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('1413c496-2883-5218-8f4c-9b878a41f82a', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('6df11432-24a6-5844-8024-b5bd69a14b49', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Si la respuesta es larga…', '[{"id":"a","text":"Cierro"},{"id":"b","text":"Empiezo otra"},{"id":"c","text":"Pido que la acorte con una condición concreta"},{"id":"d","text":"La uso igual"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('6df11432-24a6-5844-8024-b5bd69a14b49', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('46d7c46e-1ffa-5287-8baf-ddfeca6324c4', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Para evitar suposiciones puedes pedir…', '[{"id":"a","text":"Que adivine"},{"id":"b","text":"Que pregunte lo que le falta antes de responder"},{"id":"c","text":"Que responda rápido"},{"id":"d","text":"Que no explique"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('46d7c46e-1ffa-5287-8baf-ddfeca6324c4', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('ff9c709e-6484-5c90-83ce-85d6393c685d', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Ante una tarea muy grande…', '[{"id":"a","text":"Me rindo"},{"id":"b","text":"La pido entera"},{"id":"c","text":"La repito"},{"id":"d","text":"La divido en pasos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('ff9c709e-6484-5c90-83ce-85d6393c685d', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('61fd4a87-3e75-5fec-8a67-c872057ac949', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Pedir enlaces a fuentes obliga a…', '[{"id":"a","text":"Ignorarlos"},{"id":"b","text":"Comprobar que existen y dicen eso"},{"id":"c","text":"Traducirlos"},{"id":"d","text":"Publicarlos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('61fd4a87-3e75-5fec-8a67-c872057ac949', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('2c8ad9d7-4af7-599e-870b-7d18e80dd190', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Una plantilla de petición suele empezar por…', '[{"id":"a","text":"Nada"},{"id":"b","text":"El rol, el objetivo y el público"},{"id":"c","text":"Un saludo"},{"id":"d","text":"Un número"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('2c8ad9d7-4af7-599e-870b-7d18e80dd190', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('d3a1b99d-fed0-5544-8422-45d1abdda848', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Un error frecuente es…', '[{"id":"a","text":"Revisar"},{"id":"b","text":"Dar contexto"},{"id":"c","text":"Fiarse de la primera respuesta sin comprobar"},{"id":"d","text":"Pedir formato"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('d3a1b99d-fed0-5544-8422-45d1abdda848', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('c4d5f2fb-4b4a-5afb-80b6-a21c13e9fbf8', '1de5bccd-75f9-556e-8338-7a2d9dae1986', '¿Qué debes comprobar siempre?', '[{"id":"a","text":"El número de líneas"},{"id":"b","text":"El color del texto"},{"id":"c","text":"Cifras, fechas, nombres, leyes y citas"},{"id":"d","text":"Las comas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('c4d5f2fb-4b4a-5afb-80b6-a21c13e9fbf8', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('30ad0ef1-3e77-5ddd-811d-e12bd0d3fc01', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Si no encuentras la fuente de un dato…', '[{"id":"a","text":"Lo trato como no confirmado"},{"id":"b","text":"Lo traduzco"},{"id":"c","text":"Lo uso"},{"id":"d","text":"Lo comparto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('30ad0ef1-3e77-5ddd-811d-e12bd0d3fc01', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('7d332a5a-627b-5984-812d-8810651f52bc', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Una cifra exacta sin fuente es…', '[{"id":"a","text":"Oficial"},{"id":"b","text":"Correcta"},{"id":"c","text":"Una garantía"},{"id":"d","text":"Una señal de alerta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('7d332a5a-627b-5984-812d-8810651f52bc', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('e6ffab2e-142b-554f-874a-e705ceea7446', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Si repites una pregunta y las respuestas difieren…', '[{"id":"a","text":"Nada"},{"id":"b","text":"Elijo la que me gusta"},{"id":"c","text":"Compruebo en una fuente fiable"},{"id":"d","text":"Hago la media"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('e6ffab2e-142b-554f-874a-e705ceea7446', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('98e12b2b-ad04-56fc-8383-4b097e95f8b7', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'La comprobación debe ser mayor cuando…', '[{"id":"a","text":"El texto es corto"},{"id":"b","text":"Hay riesgo (salud, dinero, derechos)"},{"id":"c","text":"Es gratis"},{"id":"d","text":"Es de noche"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('98e12b2b-ad04-56fc-8383-4b097e95f8b7', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('0e34283f-6a14-58eb-8a11-edea484aa95a', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Un resultado generaliza sobre un grupo de personas. ¿Qué haces?', '[{"id":"a","text":"Lo ignoro"},{"id":"b","text":"Lo envío"},{"id":"c","text":"Lo reescribo sin estereotipos"},{"id":"d","text":"Lo publico"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('0e34283f-6a14-58eb-8a11-edea484aa95a', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('17fa86a4-339b-5806-8d37-1b0952db9e97', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Un texto de IA suena genérico. ¿Qué haces?', '[{"id":"a","text":"Lo publico"},{"id":"b","text":"Lo adapto con mi estilo y ejemplos"},{"id":"c","text":"Pido el mismo"},{"id":"d","text":"Lo borro"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('17fa86a4-339b-5806-8d37-1b0952db9e97', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('207a01a3-987a-5a04-8d68-e84251f5b124', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Para decisiones de salud, legales o económicas…', '[{"id":"a","text":"Lo echo a suertes"},{"id":"b","text":"Consulto a un profesional"},{"id":"c","text":"Confío en la IA"},{"id":"d","text":"Pregunto a un amigo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('207a01a3-987a-5a04-8d68-e84251f5b124', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('7c3f2293-bf8b-5668-8f39-c725dcc3453e', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Si no entiendes algo de lo recibido…', '[{"id":"a","text":"Lo publico"},{"id":"b","text":"No lo uso"},{"id":"c","text":"Lo uso"},{"id":"d","text":"Lo reenvío"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('7c3f2293-bf8b-5668-8f39-c725dcc3453e', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('245d4815-400c-5b99-8527-533750f71078', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Puedes indicar que usaste IA…', '[{"id":"a","text":"Siempre en rojo"},{"id":"b","text":"Cuando sea relevante o se pida"},{"id":"c","text":"Nunca"},{"id":"d","text":"Solo si se enfada alguien"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('245d4815-400c-5b99-8527-533750f71078', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('25ba5c63-ae68-5641-8416-45a35cd633ae', '1de5bccd-75f9-556e-8338-7a2d9dae1986', '¿Puedes pedir que suplante a una persona concreta?', '[{"id":"a","text":"No: respeto derechos y evito suplantaciones"},{"id":"b","text":"Si es amiga"},{"id":"c","text":"Sí"},{"id":"d","text":"Si es famosa"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('25ba5c63-ae68-5641-8416-45a35cd633ae', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('be746de2-c595-5c9d-80d5-b287e92e4c63', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Los ajustes de privacidad sirven para…', '[{"id":"a","text":"Cambiar el color"},{"id":"b","text":"Limitar el uso de tus conversaciones o borrarlas"},{"id":"c","text":"Nada"},{"id":"d","text":"Aumentar el volumen"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('be746de2-c595-5c9d-80d5-b287e92e4c63', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('2390ef32-6c3f-5fb6-865b-cb4cc24db104', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Para cuentas importantes…', '[{"id":"a","text":"Redondeo"},{"id":"b","text":"Lo dejo"},{"id":"c","text":"Confío en la IA"},{"id":"d","text":"Repito el cálculo con una hoja de cálculo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('2390ef32-6c3f-5fb6-865b-cb4cc24db104', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8814ec96-fb6e-594e-8587-6d2d2a9390d2', '1de5bccd-75f9-556e-8338-7a2d9dae1986', 'Antes de publicar, la mejor pregunta es…', '[{"id":"a","text":"¿Es largo?"},{"id":"b","text":"¿Puedo explicar y defender esto?"},{"id":"c","text":"¿Es bonito?"},{"id":"d","text":"¿Tiene emojis?"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8814ec96-fb6e-594e-8587-6d2d2a9390d2', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'ia-generativa-pedir-bien-revisar-mejor'), '1', 15, '2027-02-01T23:59:00+01:00', 100); end if; end $$;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'introduccion-a-la-programacion') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'marca-personal-online') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'marca-personal-online') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'ofimatica-para-el-dia-a-dia') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
insert into placetaedu.modules (id, course_id, position, title) values ('7e1e6b18-a5bf-56dd-8111-b307aa3fd69f', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 0, 'Placeta One y su entorno') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('6e20585d-012f-5cb1-8ee6-c1cdd9a80b97', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '7e1e6b18-a5bf-56dd-8111-b307aa3fd69f', 0, 'theory', 'Qué es Placeta One', '{"bloques":[{"p":"Placeta One es el sistema que decide en el Grupo de La Placeta: mantiene las cuentas, los saldos, los límites, los permisos, los impuestos y las reglas de cada producto. Las webs y aplicaciones de banca no deciden nada por su cuenta: muestran y ejecutan lo que decide Placeta One."},{"diagrama":{"tipo":"flujo","titulo":"Quién decide qué","alt":"La persona usa la banca; la banca envía la operación a Placeta One; Placeta One la acepta o la rechaza y la banca muestra su respuesta.","nodos":["Persona","Web o app de banca","Placeta One decide","Resultado visible"]}},{"h":"Tres reglas que conviene recordar"},{"ul":["Si el texto de una banca y el de Placeta One discrepan, prevalece el de Placeta One.","La banca nunca concede lo que Placeta One niega ni oculta un rechazo: muestra su mensaje.","Ninguna operación se ejecuta sin la confirmación de la persona."]},{"aviso":"Los Placetas (Pz) son la unidad de cuenta de la comunidad de La Placeta: no son dinero real ni se canjean por euros. Los bancos internos no son entidades de crédito ni de pago, no captan depósitos reales ni se presentan como entidad supervisada."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1ff2a4c4-ddbf-5882-80be-7e926990a2bf', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '7e1e6b18-a5bf-56dd-8111-b307aa3fd69f', 1, 'theory', 'Quién es quién: PlacetaID, DIP y CIP', '{"bloques":[{"p":"Placeta One reconoce a las personas y a las entidades con identificadores distintos. Confundirlos es el error más habitual al configurar pagos y permisos."},{"tabla":{"cabecera":["Dato","Qué identifica","Para qué sirve"],"filas":[["PlacetaID","La cuenta de acceso de una persona","Entrar en la banca y en los servicios del Grupo. El acceso vuelve siempre a la web del banco."],["DIP","El documento de identidad de La Placeta de una persona","Que Placeta One la reconozca, le dé permisos y le pague."],["CIP","Una entidad (por ejemplo, una administración)","Saber a quién pertenecen los fondos y las cuentas institucionales."]]}},{"aviso":"Un CIP identifica a una entidad, no a una persona. Quien autoriza una operación debe figurar siempre con su DIP: el banco comprueba que esa persona tenga permiso en la administración."},{"h":"Hora oficial"},{"p":"La hora oficial es la de España peninsular. Las fechas y los plazos que muestran la banca, las nóminas o los fondos son los de Placeta One en esa hora."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f9e2cc2d-b79f-521f-8065-48d541c7fed8', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '7e1e6b18-a5bf-56dd-8111-b307aa3fd69f', 2, 'quiz', 'Test del módulo 1', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e3390470-9c93-553c-884b-3d21cfbc72cd', 'f9e2cc2d-b79f-521f-8065-48d541c7fed8', 0, '¿Quién decide el saldo permitido, los límites y los permisos?', '[{"id":"a","text":"La web de banca"},{"id":"b","text":"Placeta One"},{"id":"c","text":"La persona usuaria"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e3390470-9c93-553c-884b-3d21cfbc72cd', 'b', 'La banca muestra y ejecuta; decide Placeta One.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b62d78c8-cbb4-5b2f-85c6-b5dee0939d59', 'f9e2cc2d-b79f-521f-8065-48d541c7fed8', 1, 'Una web de banca y Placeta One discrepan en una regla. ¿Cuál prevalece?', '[{"id":"a","text":"La de la web de banca"},{"id":"b","text":"La más reciente"},{"id":"c","text":"La de Placeta One"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b62d78c8-cbb4-5b2f-85c6-b5dee0939d59', 'c', 'En caso de discrepancia prevalece Placeta One.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2ac45b58-473f-5cad-856c-cc5e0b696af1', 'f9e2cc2d-b79f-521f-8065-48d541c7fed8', 2, '¿Qué identifica un CIP?', '[{"id":"a","text":"A una persona"},{"id":"b","text":"A una entidad"},{"id":"c","text":"A una cuenta personal"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2ac45b58-473f-5cad-856c-cc5e0b696af1', 'b', 'El CIP es de la entidad, por ejemplo una administración.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a546c393-8669-5202-80f1-569426fadd80', 'f9e2cc2d-b79f-521f-8065-48d541c7fed8', 3, '¿Qué dato debe usarse para registrar quién autoriza una operación?', '[{"id":"a","text":"El CIP de la entidad"},{"id":"b","text":"El DIP de la persona"},{"id":"c","text":"El nombre de la web"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a546c393-8669-5202-80f1-569426fadd80', 'b', 'Quien autoriza es una persona y se identifica con su DIP.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('edc1e165-b0b2-575d-85ce-d7b8917980f8', 'f9e2cc2d-b79f-521f-8065-48d541c7fed8', 4, '¿Qué son los Placetas (Pz)?', '[{"id":"a","text":"Euros digitales"},{"id":"b","text":"Dinero real canjeable"},{"id":"c","text":"La unidad de cuenta de la comunidad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('edc1e165-b0b2-575d-85ce-d7b8917980f8', 'c', 'Son una unidad de cuenta ficticia: no se canjean por euros.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('fe6ee846-2463-5820-8dc4-4ebfd343b288', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 1, 'Personas, cuentas y permisos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('50ef0dd4-a765-5bf4-8dca-8f6610ed3545', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'fe6ee846-2463-5820-8dc4-4ebfd343b288', 3, 'theory', 'Cuentas y roles', '{"bloques":[{"p":"En Placeta One cada cuenta tiene personas con un rol. El rol determina lo que cada una puede ver y hacer en esa cuenta."},{"tabla":{"cabecera":["Rol","Idea general"],"filas":[["Titular","Es la persona o entidad a quien pertenece la cuenta."],["Cotitular","Comparte la titularidad de la cuenta."],["Autorizado","Opera en la cuenta dentro de lo que se le permite."],["Lector","Consulta, pero no opera."]]}},{"h":"Tipos de cuenta que verás"},{"ul":["Personal y junior, para personas.","Placeta Joven, con sus propias reglas de edad y estado.","Empresa e institucional, para entidades y administraciones."]},{"aviso":"Las funciones disponibles dependen del tipo de cuenta, de los permisos de la persona y de las condiciones de la entidad. Comprueba siempre el tipo de cuenta antes de prometer un pago o un producto."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c4fce564-941d-562c-821f-40369b04b188', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'fe6ee846-2463-5820-8dc4-4ebfd343b288', 4, 'theory', 'Permisos y funciones por cargo', '{"bloques":[{"p":"Una administración reparte el trabajo con permisos. Dos de ellos se usan sobre todo en dotaciones y pagos:"},{"tabla":{"cabecera":["Permiso","Permite"],"filas":[["presupuestar","Reservar y asignar dinero: crear un fondo, asignar o ampliar una dotación."],["ejecutar","Mover el dinero: emitir o pagar lo asignado."]]}},{"p":"Separar estos dos permisos es una buena práctica de control interno: quien decide cuánto se asigna no tiene por qué ser quien lo paga."},{"h":"Funciones por cargo"},{"p":"Algunas funciones corresponden a un nombramiento vigente en un puesto del organigrama («por cargo»). Si la persona deja el cargo, deja también de tener esas funciones: revisa los permisos cuando haya cambios."},{"ol":["Identifica el puesto y la persona nombrada.","Concede solo los permisos que necesita.","Anota quién los concedió y por qué.","Revísalos periódicamente y retira los que sobren."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('06c9df57-bb07-5133-85aa-15a8d0a0e74f', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'fe6ee846-2463-5820-8dc4-4ebfd343b288', 5, 'theory', 'Claves de API y permisos mínimos', '{"bloques":[{"p":"Las aplicaciones conectadas a Placeta One (por ejemplo, un campus de formación o una web de banca) usan claves de API. Cada clave lleva una lista de permisos que limita lo que puede hacer."},{"h":"Buenas prácticas"},{"ul":["Da a cada clave solo los permisos que necesita (principio de mínimo privilegio).","Usa una clave distinta por aplicación y revócala si se sospecha de un uso indebido.","No pegues claves en correos, chats ni capturas.","Al editar los permisos de una clave en el panel, la lista se sustituye entera: deja escritos también los permisos que ya tenía."]},{"aviso":"Un permiso que falta no da error visible hasta que alguien intenta operar: si de pronto una web de banca rechaza a todos sus clientes, revisa primero los permisos de su clave."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('537c5d29-e2df-5787-8a33-43b2e4349f20', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'fe6ee846-2463-5820-8dc4-4ebfd343b288', 6, 'quiz', 'Test del módulo 2', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('377b1384-3eeb-5d79-8524-b84af22201e2', '537c5d29-e2df-5787-8a33-43b2e4349f20', 0, '¿Qué rol consulta una cuenta pero no opera?', '[{"id":"a","text":"Titular"},{"id":"b","text":"Autorizado"},{"id":"c","text":"Lector"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('377b1384-3eeb-5d79-8524-b84af22201e2', 'c', 'El lector solo consulta.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('18e2f3ee-0f2a-5672-887c-ed94592f6ec3', '537c5d29-e2df-5787-8a33-43b2e4349f20', 1, '¿Qué permiso se necesita para pagar lo ya asignado?', '[{"id":"a","text":"presupuestar"},{"id":"b","text":"ejecutar"},{"id":"c","text":"lector"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('18e2f3ee-0f2a-5672-887c-ed94592f6ec3', 'b', 'Ejecutar mueve el dinero; presupuestar lo reserva y asigna.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fa0a92d7-2ac4-573b-885d-f4004e17fe3c', '537c5d29-e2df-5787-8a33-43b2e4349f20', 2, '¿Por qué conviene separar presupuestar y ejecutar?', '[{"id":"a","text":"Para ir más lento"},{"id":"b","text":"Para que quien asigna no sea siempre quien paga"},{"id":"c","text":"Porque Placeta One lo exige a todos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fa0a92d7-2ac4-573b-885d-f4004e17fe3c', 'b', 'Es una medida de control interno.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d08a71d2-04b2-5ada-8801-fa6976c55f70', '537c5d29-e2df-5787-8a33-43b2e4349f20', 3, 'Al editar los permisos de una clave de API en el panel, ¿qué ocurre con la lista?', '[{"id":"a","text":"Se añade a la anterior"},{"id":"b","text":"Se sustituye entera"},{"id":"c","text":"Se mantiene sin cambios"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d08a71d2-04b2-5ada-8801-fa6976c55f70', 'b', 'Hay que dejar escritos también los permisos que ya tenía.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('6e7e56d9-48ab-5d47-8bc0-31378d496dbf', '537c5d29-e2df-5787-8a33-43b2e4349f20', 4, 'Una persona deja un cargo. ¿Qué debe hacerse con sus funciones por cargo?', '[{"id":"a","text":"Nada: se conservan"},{"id":"b","text":"Retirarlas"},{"id":"c","text":"Pasarlas a su cuenta personal"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('6e7e56d9-48ab-5d47-8bc0-31378d496dbf', 'b', 'Las funciones por cargo se pierden con el nombramiento: revisa los permisos.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('d2d8552c-d2bd-5a5a-8c35-cdb8f3cf2964', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 2, 'Operaciones y seguridad') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('845eed00-2e79-5207-88eb-4a1c1b0129be', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'd2d8552c-d2bd-5a5a-8c35-cdb8f3cf2964', 7, 'theory', 'Operaciones: confirmar, rechazar y revisar', '{"bloques":[{"p":"Toda operación pasa por Placeta One, que comprueba saldo, límites, permisos y reglas del producto. Si algo no encaja, la operación se rechaza y se muestra el motivo."},{"diagrama":{"tipo":"flujo","titulo":"De la petición al resultado","alt":"Se pide la operación, se confirma, Placeta One valida saldo, límites y permisos y la acepta o la rechaza.","nodos":["Petición","Confirmación de la persona","Validación en Placeta One","Aceptada o rechazada"]}},{"h":"Qué hacer ante un rechazo"},{"ol":["Lee el mensaje completo: describe la causa.","Comprueba saldo, límites y permisos de quien opera.","Revisa que la cuenta de destino sea la correcta.","No repitas la operación una y otra vez: puede duplicarse un pago.","Si no lo resuelves, escala al equipo de Placeta One con el mensaje exacto, sin claves."]},{"aviso":"Antes de reintentar un pago, consulta los movimientos: un reintento pensado para corregir un fallo puede convertirse en un pago doble."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('a1258f77-1a09-5344-8dfe-297809c8c5d9', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'd2d8552c-d2bd-5a5a-8c35-cdb8f3cf2964', 8, 'theory', 'Seguridad: sesiones, claves y datos', '{"bloques":[{"ul":["Se entra únicamente con PlacetaID.","Controla las sesiones abiertas y ciérralas en equipos compartidos.","No compartas claves de acceso ni las escribas en documentos.","Cada contrato o autorización firmada se guarda con su huella y no se puede modificar ni borrar.","Trabaja con la mínima exposición de datos: comparte solo lo imprescindible."]},{"aviso":"En un equipo compartido, cierra la sesión siempre. La información de otra persona nunca debe quedar visible para quien use el equipo después."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('7cd3437a-8328-514b-8830-5c789c2b91b9', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'd2d8552c-d2bd-5a5a-8c35-cdb8f3cf2964', 9, 'theory', 'Auditoría: dejar rastro de lo que se hace', '{"bloques":[{"p":"La auditoría registra quién hizo qué y cuándo. Para que sirva, quien opera debe hacerlo siempre con su propia identidad."},{"ul":["Usa tu cuenta y tu permiso, no los de otra persona.","Escribe referencias claras en pagos y asignaciones.","Guarda los justificantes y las autorizaciones firmadas.","Si una aplicación opera en nombre de varias personas, comprueba que conserve el registro de quién pulsó cada botón."]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('b23542de-97e8-5489-8df7-6a0dc8667dbe', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'd2d8552c-d2bd-5a5a-8c35-cdb8f3cf2964', 10, 'quiz', 'Test del módulo 3', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3c60929e-4f0a-5772-83f5-bc4ab71e7ec2', 'b23542de-97e8-5489-8df7-6a0dc8667dbe', 0, 'Una operación es rechazada. ¿Qué haces primero?', '[{"id":"a","text":"Repetirla varias veces"},{"id":"b","text":"Leer el motivo que muestra Placeta One"},{"id":"c","text":"Pedir la clave a otra persona"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3c60929e-4f0a-5772-83f5-bc4ab71e7ec2', 'b', 'El mensaje describe la causa.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f90a4121-908e-5af0-8967-f62069377f85', 'b23542de-97e8-5489-8df7-6a0dc8667dbe', 1, '¿Por qué no se debe repetir un pago sin comprobar los movimientos?', '[{"id":"a","text":"Porque se bloquea la cuenta"},{"id":"b","text":"Porque puede duplicarse"},{"id":"c","text":"Porque cambia el DIP"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f90a4121-908e-5af0-8967-f62069377f85', 'b', 'Un reintento sin comprobar puede ser un pago doble.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d1adc723-8047-5df5-8e1f-5cf2a15350c2', 'b23542de-97e8-5489-8df7-6a0dc8667dbe', 2, 'Terminas de trabajar en un equipo compartido. ¿Qué haces?', '[{"id":"a","text":"Dejar la sesión abierta"},{"id":"b","text":"Cerrar la sesión"},{"id":"c","text":"Guardar la clave en el navegador"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d1adc723-8047-5df5-8e1f-5cf2a15350c2', 'b', 'Cierra siempre la sesión.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('dbc7fac4-483f-5dff-8892-918d7a462b36', 'b23542de-97e8-5489-8df7-6a0dc8667dbe', 3, '¿Qué requisito hace útil la auditoría?', '[{"id":"a","text":"Operar siempre con tu propia identidad"},{"id":"b","text":"Compartir una cuenta común"},{"id":"c","text":"Borrar el historial cada semana"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('dbc7fac4-483f-5dff-8892-918d7a462b36', 'a', 'Si todos operan con la misma cuenta no se sabe quién hizo qué.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c104369e-63a0-54bf-8447-776aca39aadc', 'b23542de-97e8-5489-8df7-6a0dc8667dbe', 4, 'Al pedir ayuda por un error, ¿qué debes enviar?', '[{"id":"a","text":"El mensaje exacto, sin claves"},{"id":"b","text":"Tu clave de acceso"},{"id":"c","text":"Una captura con todos los datos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c104369e-63a0-54bf-8447-776aca39aadc', 'a', 'El mensaje exacto ayuda; las claves nunca se comparten.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('bcbaa16c-9d3c-5caf-8bc6-518779d7359a', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 3, 'Fondos, becas, bonos y subvenciones') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c17c720b-b641-5c8a-8142-0311a12ce34c', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'bcbaa16c-9d3c-5caf-8bc6-518779d7359a', 11, 'theory', 'Fondos y PostBecas', '{"bloques":[{"p":"Una administración puede crear fondos para pagar becas. Un fondo reserva una dotación en la cuenta de la administración y paga a los beneficiarios que se inscriban en él."},{"ol":["Crear el fondo: la dotación queda reservada en la cuenta de la administración.","Inscribir a la persona beneficiaria con su DIP y su cuenta.","Asignar el importe de la beca.","Pagar: se emite lo asignado, según la forma de pago del fondo."]},{"h":"Forma de pago del fondo"},{"tabla":{"cabecera":["Forma","Qué ocurre"],"filas":[["manual","Hay que emitir a mano."],["al asignar","Placeta One paga en cuanto se asigna la beca y, al activarla, paga también lo pendiente de las personas ya inscritas."],["en fecha","Lo asignado se paga automáticamente el día fijado."]]}},{"h":"Caducidad y cierre"},{"p":"La caducidad es opcional y marca el último día de validez. Después no se inscribe, amplía ni emite; el fondo se cierra y se libera lo no emitido. El cierre manual hace lo mismo y no se puede reabrir."},{"aviso":"El pago automático actúa en nombre de quien lo autorizó. Antes de activarlo, comprueba el importe pendiente y que quien lo autoriza tenga permiso de ejecutar."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('362680c0-9077-59f0-8555-274430d2cd25', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'bcbaa16c-9d3c-5caf-8bc6-518779d7359a', 12, 'theory', 'Bonos y subvenciones', '{"bloques":[{"p":"Un bono es una ayuda que la entidad publica y que la gente solicita desde la web del banco."},{"tabla":{"cabecera":["Campo al publicar","Qué decide"],"filas":[["Entidad que paga","Quién financia el bono."],["Importe por persona","Cuánto cobra cada solicitante."],["Presupuesto","Total reservado: marca cuántas personas pueden cobrar."],["Plazo","Desde cuándo y hasta cuándo se puede solicitar."],["Aprobación","Automática (se cobra al pedirlo) o manual."],["Quién puede pedirlo","Todos, o solo clientes nuevos desde una fecha."]]}},{"h":"Reglas que se aplican"},{"ul":["Un bono por persona (DIP); si se rechaza, no puede volver a pedirlo.","Solo lo ven los clientes del mismo banco que la entidad que paga.","Se cobra en una cuenta personal o junior propia; las cuentas Placeta Joven no pueden.","Al cerrar el bono se libera lo no pagado."]},{"aviso":"En un bono «de bienvenida», la fecha de cliente nuevo se cuenta desde que la cuenta se creó en este sistema: pon una fecha posterior a cualquier migración de cuentas o se cobrará como cliente nuevo a quien no lo es."},{"p":"Las subvenciones siguen la misma lógica (convocatoria, solicitud, resolución y pago) y se administran desde el mismo panel, con los permisos correspondientes."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('983a0ff1-033b-5343-8a0f-5c58e33b432f', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'bcbaa16c-9d3c-5caf-8bc6-518779d7359a', 13, 'theory', 'Dotar, ampliar y cerrar con control', '{"bloques":[{"h":"Lista de comprobación antes de dotar un fondo o un bono"},{"ol":["¿Está aprobado el gasto por quien corresponde?","¿Hay saldo suficiente en la cuenta de la administración?","¿Tiene fecha de caducidad o de cierre?","¿Quién presupuesta y quién ejecuta?","¿Qué pasa con lo que no se use?"]},{"h":"Informes"},{"p":"La administración dispone de informes mensuales y las personas beneficiarias pueden pedir información de lo asignado, pagado, pendiente y reclamado. Responde dentro del plazo y guarda copia de lo entregado."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c730c74a-a4be-567e-89ba-c9a30e068017', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'bcbaa16c-9d3c-5caf-8bc6-518779d7359a', 14, 'quiz', 'Test del módulo 4', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2b06aa42-6662-5030-852d-8d46a2450a8b', 'c730c74a-a4be-567e-89ba-c9a30e068017', 0, '¿Qué ocurre con la dotación al crear un fondo?', '[{"id":"a","text":"Se gasta al instante"},{"id":"b","text":"Queda reservada en la cuenta de la administración"},{"id":"c","text":"Se transfiere al beneficiario"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2b06aa42-6662-5030-852d-8d46a2450a8b', 'b', 'La dotación queda reservada.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('077e73bb-13fd-5741-8df7-7e7dd5db0245', 'c730c74a-a4be-567e-89ba-c9a30e068017', 1, 'Un fondo con pago «al asignar» paga…', '[{"id":"a","text":"Cuando se emite a mano"},{"id":"b","text":"En cuanto se asigna la beca"},{"id":"c","text":"Al cerrar el fondo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('077e73bb-13fd-5741-8df7-7e7dd5db0245', 'b', 'Placeta One paga al asignar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f4e1239d-74f9-57f9-8569-1fba6c59a472', 'c730c74a-a4be-567e-89ba-c9a30e068017', 2, '¿Qué ocurre al cerrar un fondo?', '[{"id":"a","text":"Se reabre mañana"},{"id":"b","text":"Se libera lo no emitido"},{"id":"c","text":"Se duplica la dotación"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f4e1239d-74f9-57f9-8569-1fba6c59a472', 'b', 'El cierre libera lo no emitido y no se reabre.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('2380c7f7-5609-5b15-8054-3b4fd1d1e668', 'c730c74a-a4be-567e-89ba-c9a30e068017', 3, '¿Cuántos bonos puede cobrar una misma persona (DIP)?', '[{"id":"a","text":"Uno"},{"id":"b","text":"Todos los que quiera"},{"id":"c","text":"Dos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('2380c7f7-5609-5b15-8054-3b4fd1d1e668', 'a', 'Un bono por persona.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a16aabc9-ef75-50f1-8d7f-4c0eef7a1058', 'c730c74a-a4be-567e-89ba-c9a30e068017', 4, '¿Qué cuentas no pueden cobrar un bono según las reglas del curso?', '[{"id":"a","text":"Personal"},{"id":"b","text":"Junior"},{"id":"c","text":"Placeta Joven"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a16aabc9-ef75-50f1-8d7f-4c0eef7a1058', 'c', 'Las cuentas Placeta Joven no pueden cobrarlo.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b4a9f149-b37c-5720-83b6-8d6f7ba964a7', 'c730c74a-a4be-567e-89ba-c9a30e068017', 5, 'En un bono «de bienvenida», ¿qué fecha hay que vigilar?', '[{"id":"a","text":"La del plazo de solicitud"},{"id":"b","text":"La de creación de la cuenta en el sistema"},{"id":"c","text":"La del cierre del bono"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b4a9f149-b37c-5720-83b6-8d6f7ba964a7', 'b', 'Las cuentas migradas cuentan con la fecha en que se crearon en el sistema.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('14e9de1d-8cac-59c6-8706-db2e7f02e9f7', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 4, 'Nóminas, documentos y casos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('1df1bde7-64ad-527e-80b6-c301e2bea2da', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '14e9de1d-8cac-59c6-8706-db2e7f02e9f7', 15, 'theory', 'Nóminas, presupuestos y organigrama', '{"bloques":[{"p":"Las entidades con cuenta de empresa o institucional pueden organizar desde Placeta One sus nóminas, sus presupuestos y su organigrama."},{"ul":["Nóminas: se pagan a partir de lo configurado para cada puesto; revisa importes y cuentas antes de ejecutar.","Presupuestos: se planifican por partidas y se contrastan con lo gastado.","Organigrama: los puestos y los nombramientos vigentes dan las funciones «por cargo»."]},{"aviso":"Cada impuesto, comisión o retención aplicable es el que fija Placeta One: no los calcules por tu cuenta ni pongas cifras de memoria."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f71153d4-1da7-52b7-8b22-55726bfb5697', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '14e9de1d-8cac-59c6-8706-db2e7f02e9f7', 16, 'theory', 'Contratos, documentos y privacidad', '{"bloques":[{"ul":["Los contratos y autorizaciones se leen y firman desde la banca.","Se guarda una copia con su huella, que impide modificarlos.","Cada persona puede descargar una copia de sus datos.","Comparte solo lo necesario y solo con quien corresponda."]},{"p":"Los textos de las cláusulas de contratos y los textos legales de las aplicaciones son plantillas pendientes de revisión jurídica: no los presentes como definitivos."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('fc9e5023-f5af-5575-8f26-fcd98d7adf72', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '14e9de1d-8cac-59c6-8706-db2e7f02e9f7', 17, 'theory', 'Casos prácticos de la administración', '{"bloques":[{"p":"Casos ficticios para pensar cómo se aplicarían las reglas del curso. Los nombres, importes y fechas son inventados."},{"h":"Caso 1 · La beca que no llega"},{"p":"Una persona beneficiaria completó el curso y no ha cobrado. ¿Qué compruebas? Que el fondo esté activo y no haya caducado, que tenga DIP y cuenta elegida, que haya saldo en el fondo y que quien autoriza tenga permiso de ejecutar. Si todo está bien, mira el mensaje de Placeta One."},{"h":"Caso 2 · El bono duplicado"},{"p":"Dos personas piden el mismo bono con el mismo DIP. Un bono por persona: la segunda solicitud se rechaza."},{"h":"Caso 3 · La clave que deja de funcionar"},{"p":"Tras editar los permisos de una clave en el panel, una web de banca deja de dejar entrar a sus clientes. Se sustituyó la lista entera y faltan permisos: vuelve a añadirlos todos."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('de852e33-8ae1-5717-837d-f413955bccc9', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '14e9de1d-8cac-59c6-8706-db2e7f02e9f7', 18, 'quiz', 'Test del módulo 5', '{}'::jsonb, true, 10, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('21a9bbc4-b239-57b5-8393-ba8fa4d9895b', 'de852e33-8ae1-5717-837d-f413955bccc9', 0, '¿Quién fija impuestos y comisiones aplicables?', '[{"id":"a","text":"Cada persona usuaria"},{"id":"b","text":"Placeta One"},{"id":"c","text":"La web de banca"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('21a9bbc4-b239-57b5-8393-ba8fa4d9895b', 'b', 'Son los de Placeta One.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('4facdca8-7fef-5a8e-8a5d-f1249de00973', 'de852e33-8ae1-5717-837d-f413955bccc9', 1, '¿Qué impide modificar un contrato firmado?', '[{"id":"a","text":"Su huella guardada"},{"id":"b","text":"Que esté en papel"},{"id":"c","text":"Un permiso del lector"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('4facdca8-7fef-5a8e-8a5d-f1249de00973', 'a', 'Se guarda con su huella.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d21412ff-7dae-5621-83a7-84c3997a80c6', 'de852e33-8ae1-5717-837d-f413955bccc9', 2, 'Una beca no llega a la persona. ¿Qué compruebas primero?', '[{"id":"a","text":"Su edad"},{"id":"b","text":"El fondo, el DIP, la cuenta y el permiso"},{"id":"c","text":"El color de la web"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d21412ff-7dae-5621-83a7-84c3997a80c6', 'b', 'Fondo activo, DIP, cuenta elegida y permiso de ejecutar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('0aa3b319-2f3f-5b80-82fe-52373bf030cf', 'de852e33-8ae1-5717-837d-f413955bccc9', 3, '¿Qué son los textos de cláusulas de contratos de las aplicaciones?', '[{"id":"a","text":"Definitivos"},{"id":"b","text":"Plantillas pendientes de revisión jurídica"},{"id":"c","text":"Obligatorios para toda entidad"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('0aa3b319-2f3f-5b80-82fe-52373bf030cf', 'b', 'Se indican como plantillas en revisión.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f7c030ec-6479-5bad-897d-a1167597ea09', 'de852e33-8ae1-5717-837d-f413955bccc9', 4, 'Una clave de API deja de funcionar tras editar sus permisos. ¿Qué haces?', '[{"id":"a","text":"Reinstalar la aplicación"},{"id":"b","text":"Volver a añadir todos los permisos necesarios"},{"id":"c","text":"Cambiar el DIP"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f7c030ec-6479-5bad-897d-a1167597ea09', 'b', 'Al guardar se sustituye la lista entera.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('4051877b-79a9-5c55-8198-e0b44dd4dedb', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), '14e9de1d-8cac-59c6-8706-db2e7f02e9f7', 19, 'theory', 'Fuentes, créditos y avisos', '{"bloques":[{"h":"Autoría y estado"},{"p":"Contenido elaborado por el Departamento de Educación de Grupo de La Placeta (PlacetaEDU) a partir de la documentación interna de Placeta One y del Código Normativo Interno. Es un borrador didáctico: antes de publicarse lo revisa quien responda de Placeta One."},{"p":"Los casos, personas, importes y fechas de los ejercicios son ficticios. Las reglas pueden cambiar: ante cualquier duda, prevalece lo que Placeta One decida y publique."},{"aviso":"Este curso es solo para formación interna de la administración. No contiene claves, DIP reales ni datos de personas."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('ec3bc37d-073d-5f84-800d-0f68793f1868', (select id from placetaedu.courses where slug = 'placeta-one-administracion'), 'Examen final', 30, 20, 2, 50, 50) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4089590d-ab1f-567e-8c1f-a8c3201f9dff', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Quién decide las reglas de las cuentas, los saldos y los permisos?', '[{"id":"a","text":"La web de banca"},{"id":"b","text":"Placeta One"},{"id":"c","text":"La persona usuaria"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4089590d-ab1f-567e-8c1f-a8c3201f9dff', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('df441759-51a7-5abd-8679-b30163916a30', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Si el texto de una banca y el de Placeta One discrepan, prevalece…', '[{"id":"a","text":"El de la banca"},{"id":"b","text":"El de Placeta One"},{"id":"c","text":"El más corto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('df441759-51a7-5abd-8679-b30163916a30', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('304a8991-5a9c-59fc-82d5-afa8e19f93f8', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué es un CIP?', '[{"id":"a","text":"Un código de pago"},{"id":"b","text":"El identificador de una entidad"},{"id":"c","text":"Una contraseña"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('304a8991-5a9c-59fc-82d5-afa8e19f93f8', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('3397ffed-6e63-5b4b-8195-e7ff05c09dc2', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué dato identifica a la persona que autoriza una operación?', '[{"id":"a","text":"Su DIP"},{"id":"b","text":"El CIP"},{"id":"c","text":"Su correo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('3397ffed-6e63-5b4b-8195-e7ff05c09dc2', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8cae5a72-240d-549f-88d6-eb0896ed630d', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué son los Placetas?', '[{"id":"a","text":"Dinero real"},{"id":"b","text":"Una unidad de cuenta ficticia"},{"id":"c","text":"Una tarjeta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8cae5a72-240d-549f-88d6-eb0896ed630d', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('5ef85b0e-64e0-53eb-807f-f8506547e1fa', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué rol solo puede consultar una cuenta?', '[{"id":"a","text":"Autorizado"},{"id":"b","text":"Cotitular"},{"id":"c","text":"Lector"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('5ef85b0e-64e0-53eb-807f-f8506547e1fa', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('78c6cf0f-9a8c-5fea-8c99-f1320b74f901', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué permiso reserva y asigna dinero?', '[{"id":"a","text":"ejecutar"},{"id":"b","text":"presupuestar"},{"id":"c","text":"leer"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('78c6cf0f-9a8c-5fea-8c99-f1320b74f901', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('755c38ca-8d94-5dac-87bd-adeeb443ea9f', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué permiso emite o paga lo asignado?', '[{"id":"a","text":"ejecutar"},{"id":"b","text":"presupuestar"},{"id":"c","text":"lector"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('755c38ca-8d94-5dac-87bd-adeeb443ea9f', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('09a12a99-f449-56bb-8931-4025ce974998', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué principio se aplica a los permisos de una clave de API?', '[{"id":"a","text":"Los máximos posibles"},{"id":"b","text":"Los mínimos necesarios"},{"id":"c","text":"Todos por defecto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('09a12a99-f449-56bb-8931-4025ce974998', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('51ac2810-407e-5fea-8ef6-629324c1e036', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Una persona deja un cargo. Sus funciones por cargo…', '[{"id":"a","text":"Se conservan siempre"},{"id":"b","text":"Dejan de corresponderle"},{"id":"c","text":"Pasan a su cuenta personal"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('51ac2810-407e-5fea-8ef6-629324c1e036', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('11aebcfd-f152-5276-85d4-0781413f7380', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Una operación es rechazada. Lo primero es…', '[{"id":"a","text":"Repetirla varias veces"},{"id":"b","text":"Leer el motivo"},{"id":"c","text":"Cambiar de cuenta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('11aebcfd-f152-5276-85d4-0781413f7380', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('1c27a9f9-0f9d-5430-85ab-9f647aba1f8d', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Antes de reintentar un pago conviene…', '[{"id":"a","text":"Consultar los movimientos"},{"id":"b","text":"Pedir otra clave"},{"id":"c","text":"Cerrar la cuenta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('1c27a9f9-0f9d-5430-85ab-9f647aba1f8d', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('5ffe450e-21bd-5409-8bb3-bd42f2e169c3', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué haces al terminar en un equipo compartido?', '[{"id":"a","text":"Dejar la sesión abierta"},{"id":"b","text":"Cerrar la sesión"},{"id":"c","text":"Guardar la clave"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('5ffe450e-21bd-5409-8bb3-bd42f2e169c3', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('f3c9ceb1-7a06-51f5-8041-5ef59af8b883', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Para que la auditoría sirva, cada persona debe…', '[{"id":"a","text":"Usar su propia identidad"},{"id":"b","text":"Compartir una cuenta"},{"id":"c","text":"Borrar el historial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('f3c9ceb1-7a06-51f5-8041-5ef59af8b883', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('b2ad383c-fe80-5699-8d0f-a5e33671be04', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Al crear un fondo, la dotación…', '[{"id":"a","text":"Se paga ya"},{"id":"b","text":"Queda reservada"},{"id":"c","text":"Se pierde"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('b2ad383c-fe80-5699-8d0f-a5e33671be04', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('30d77bfc-4963-5ed6-85ee-25b4feb73019', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Un fondo con pago «al asignar» paga…', '[{"id":"a","text":"Al cerrar"},{"id":"b","text":"En cuanto se asigna la beca"},{"id":"c","text":"Cuando se pida a mano"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('30d77bfc-4963-5ed6-85ee-25b4feb73019', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('314622b1-17cb-5495-8726-5a1c2e5e0c0a', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Al cerrar un fondo…', '[{"id":"a","text":"Se reabre"},{"id":"b","text":"Se libera lo no emitido"},{"id":"c","text":"Se duplica"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('314622b1-17cb-5495-8726-5a1c2e5e0c0a', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('112fdf2e-67a2-5417-8aea-40ef18e44fdb', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Un bono por persona significa…', '[{"id":"a","text":"Uno por DIP"},{"id":"b","text":"Uno por cuenta"},{"id":"c","text":"Ilimitados"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('112fdf2e-67a2-5417-8aea-40ef18e44fdb', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('c13b6fe2-8ac0-5461-8891-e009e2676c4a', 'ec3bc37d-073d-5f84-800d-0f68793f1868', '¿Qué cuentas no pueden cobrar un bono según el curso?', '[{"id":"a","text":"Personal"},{"id":"b","text":"Junior"},{"id":"c","text":"Placeta Joven"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('c13b6fe2-8ac0-5461-8891-e009e2676c4a', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('03bab0be-4b1b-536a-8749-741042cdccfb', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'En un bono de bienvenida hay que vigilar…', '[{"id":"a","text":"La fecha de creación de la cuenta en el sistema"},{"id":"b","text":"El color de la tarjeta"},{"id":"c","text":"El número de tarjetas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('03bab0be-4b1b-536a-8749-741042cdccfb', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('56e3b389-d23f-5a81-810d-b629495d64f9', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Los impuestos aplicables los fija…', '[{"id":"a","text":"Quien opera"},{"id":"b","text":"Placeta One"},{"id":"c","text":"La web de banca"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('56e3b389-d23f-5a81-810d-b629495d64f9', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('7f5d960b-c154-5d60-8c1f-55067669b721', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Los contratos firmados se guardan…', '[{"id":"a","text":"Sin huella"},{"id":"b","text":"Con huella y sin poder modificarse"},{"id":"c","text":"Solo en papel"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('7f5d960b-c154-5d60-8c1f-55067669b721', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('e441c3cd-be51-57fe-85ec-98ea6e7d78e9', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Los textos de cláusulas de contratos son…', '[{"id":"a","text":"Definitivos"},{"id":"b","text":"Plantillas pendientes de revisión jurídica"},{"id":"c","text":"Opcionales"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('e441c3cd-be51-57fe-85ec-98ea6e7d78e9', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('f32ea8c1-c06c-539f-817b-39bd8d0d49e5', 'ec3bc37d-073d-5f84-800d-0f68793f1868', 'Si tras editar los permisos de una clave nadie entra en la banca…', '[{"id":"a","text":"Se añaden de nuevo los permisos necesarios"},{"id":"b","text":"Se cambia el DIP"},{"id":"c","text":"Se reinstala la aplicación"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('f32ea8c1-c06c-539f-817b-39bd8d0d49e5', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'placeta-one-administracion') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'placeta-one-administracion') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'placeta-one-administracion') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'placeta-one-administracion'), '1', 7, null, 227); end if; end $$;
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
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f43393bd-38ae-5bec-8269-b2a844c8aa6f', (select id from placetaedu.courses where slug = 'presupuestos-excel'), 'cfa911a1-63b0-5cde-856d-fc8d98aa3b8e', 5, 'theory', 'Funciones y referencias', '{"bloques":[{"p":"Las funciones hacen operaciones habituales sin escribir cada cálculo a mano."},{"tabla":{"cabecera":["Función","Utilidad","Ejemplo"],"filas":[["SUMA","Sumar cantidades","=SUMA(B2:B10)"],["PROMEDIO","Calcular una media","=PROMEDIO(B2:B10)"],["MAX","Valor máximo","=MAX(B2:B10)"],["MIN","Valor mínimo","=MIN(B2:B10)"],["CONTAR","Contar celdas con números","=CONTAR(B2:B10)"],["SI","Comprobar una condición","=SI(B2>100;\"Superado\";\"Correcto\")"]]}},{"aviso":"Los nombres de las funciones y el separador cambian según el idioma: en español se escribe =SUMA(B2:B10) y =SI(B2>100;\"Sí\";\"No\"); en inglés, =SUM(B2:B10) y =IF(B2>100,\"Yes\",\"No\"). El archivo .xlsx guarda la fórmula igual en ambos casos."},{"p":"Ejemplo de SI aplicado a un presupuesto, con el saldo en B10:"},{"codigo":{"lenguaje":"fórmula","texto":"=SI(B10>=0;\"Presupuesto suficiente\";\"Presupuesto excedido\")"}},{"p":"La condición B10>=0 incluye el saldo cero: si se cumple, muestra el primer texto; si no, el segundo."},{"h":"Tipos de referencia"},{"ul":["Relativa (A1): cambia al copiar la fórmula a otra celda.","Absoluta ($A$1): se queda fija al copiar.","Mixta ($A1 o A$1): fija solo la columna o solo la fila."]},{"h":"Cálculos de un presupuesto"},{"ul":["Total de gastos: suma de todos los importes de gasto.","Total de ingresos: suma de todas las entradas.","Saldo: ingresos menos gastos.","Porcentaje de gasto: gastos divididos entre ingresos."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Función SUMA","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/sum-function"},{"titulo":"SI (función SI)","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/functions/if-function"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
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
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('42660c10-31ed-5ec8-8cdc-5cf1b7d6311c', (select id from placetaedu.courses where slug = 'presupuestos-excel'), '4a3a5bb0-e560-541b-8a6f-9594206d2180', 7, 'theory', 'Qué es un presupuesto', '{"bloques":[{"p":"Un presupuesto prevé y controla los ingresos y gastos de una actividad, proyecto, evento u organización. Sirve para saber cuánto dinero se necesita, cuánto se espera ingresar y cuál será el resultado económico."},{"h":"Ingresos: lo que se recibe"},{"ul":["Inscripciones","Patrocinios","Donaciones","Subvenciones","Venta de entradas","Aportaciones de colaboradores"]},{"h":"Gastos: lo que se paga"},{"ul":["Alquiler de instalaciones","Materiales","Alimentación","Transporte","Publicidad","Premios y medallas","Servicios externos"]},{"h":"Tabla de gastos"},{"tabla":{"cabecera":["Concepto","Unidades","Precio unitario","Total"],"filas":[["Camisetas","20","8 €","160 €"],["Agua","10","3 €","30 €"],["Material","1","45 €","45 €"]]}},{"p":"La columna Total se calcula con una fórmula: en D2, =B2*C2, y se copia hacia abajo. La tabla de ingresos usa la misma estructura."},{"h":"Resumen económico"},{"tabla":{"cabecera":["Indicador","Cálculo"],"filas":[["Total ingresos","=SUMA(D2:D10) en la tabla de ingresos"],["Total gastos","=SUMA(D2:D10) en la tabla de gastos"],["Resultado (saldo)","Ingresos − gastos"],["Porcentaje de gasto","Gastos ÷ ingresos"],["Margen económico","Resultado ÷ ingresos"]]}},{"p":"Si el resultado (ingresos − gastos) es positivo o cero, hay superávit; si es negativo, hay déficit."},{"h":"Presentación recomendada"},{"ul":["Una hoja para ingresos, otra para gastos y una tercera para el resumen.","Filtros en las tablas.","Totales destacados.","Un gráfico que compare ingresos y gastos."]},{"h":"Fuentes de esta unidad"},{"fuentes":[{"titulo":"Crear un gráfico de principio a fin","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/get-started/create-a-chart-from-start-to-finish"},{"titulo":"Descripción general de las tablas de Excel","autor":"Microsoft Support","url":"https://support.microsoft.com/es-es/excel/overview-of-excel-tables"}]}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'presupuestos-excel') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'presupuestos-excel') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'primer-empleo-digital') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'primer-empleo-digital') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'primeros-pasos-con-ia') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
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
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'seguridad-digital-basica') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'seguridad-digital-basica') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
insert into placetaedu.modules (id, course_id, position, title) values ('7d2ff55f-584e-505e-8f0b-f51a6c73f645', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), 0, 'Desinformación y sesgos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('00e41a5b-2be3-5647-885d-4139d2f0e762', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '7d2ff55f-584e-505e-8f0b-f51a6c73f645', 0, 'theory', 'Desinformación, bulos y errores', '{"bloques":[{"p":"No toda información falsa nace igual. A veces alguien se equivoca; otras, alguien la fabrica a propósito para engañar, ganar clics o provocar miedo. Distinguirlo ayuda a decidir qué hacer."},{"h":"Tres ideas que conviene separar"},{"ul":["Información errónea: es falsa o inexacta, pero quien la comparte cree que es cierta.","Desinformación: es falsa y se difunde a propósito para engañar o manipular.","Información real usada para dañar: datos ciertos sacados de contexto o filtrados para perjudicar a alguien."]},{"h":"Por qué circula tan deprisa"},{"p":"Lo que provoca rabia, miedo o sorpresa se comparte más y más rápido que lo que deja indiferente. Quien fabrica un bulo lo sabe y lo diseña para que lo reenvíes antes de pensar."},{"h":"Formatos habituales"},{"ul":["Cadenas de mensajes que piden «reenviar a todos tus contactos».","Titulares exagerados que el texto de la noticia no confirma.","Imágenes reales con un pie de foto falso.","Capturas de pantalla inventadas, que son muy fáciles de fabricar.","Vídeos recortados que cambian el sentido de lo que se dijo.","Gráficas con ejes manipulados."]},{"p":"Todos los casos de este curso son ficticios y no se refieren a personas ni entidades reales."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('55e92476-bfdf-59c8-8f8b-e085901606aa', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '7d2ff55f-584e-505e-8f0b-f51a6c73f645', 1, 'theory', 'Sesgos y emociones que nos engañan', '{"bloques":[{"p":"Creer un bulo no es cuestión de inteligencia. Nuestro cerebro usa atajos que funcionan casi siempre y que quien engaña aprovecha."},{"h":"Sesgo de confirmación"},{"p":"Tendemos a creer lo que encaja con lo que ya pensamos y a dudar de lo que no. Por eso conviene comprobar con más cuidado justo lo que nos da la razón."},{"h":"Efecto de repetición"},{"p":"Cuantas más veces vemos algo, más cierto nos parece, aunque sea falso. Que lo comparta mucha gente no es una prueba."},{"h":"Urgencia y falsa autoridad"},{"p":"Frases como «reenvía antes de que lo borren» o «un médico de un hospital importante lo ha confirmado», sin nombre ni enlace, buscan que actúes sin comprobar."},{"h":"Tres preguntas para frenar"},{"ul":["¿Qué sentimiento me provoca? Si es muy fuerte, frena.","¿Quién gana si lo creo y lo comparto?","¿Lo comparto porque es verdad o porque me gustaría que lo fuera?"]},{"p":"Una regla práctica: antes de compartir, haz una pausa de 30 segundos y pregúntate quién lo dice, qué prueba aporta y qué dicen otras fuentes fiables."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('8c73fe5d-d637-564e-8cdb-6ee556787017', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '7d2ff55f-584e-505e-8f0b-f51a6c73f645', 2, 'quiz', 'Test del módulo 1', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('aa7e50e4-2da2-555f-84f3-74b35ac6031f', '8c73fe5d-d637-564e-8cdb-6ee556787017', 0, 'Una amiga reenvía de buena fe una receta falsa que «cura» una enfermedad. ¿Qué es?', '[{"id":"a","text":"Desinformación: se difunde a propósito"},{"id":"b","text":"Publicidad"},{"id":"c","text":"Una noticia verdadera"},{"id":"d","text":"Información errónea: es falsa, pero ella cree que es cierta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('aa7e50e4-2da2-555f-84f3-74b35ac6031f', 'd', 'Es información errónea: falsa, pero compartida sin intención de engañar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('ea1b85ec-fbde-50df-892d-9bb09263a77a', '8c73fe5d-d637-564e-8cdb-6ee556787017', 1, 'Alguien inventa un mensaje falso para cobrar por clics. ¿Qué es?', '[{"id":"a","text":"Una opinión"},{"id":"b","text":"Un error inocente"},{"id":"c","text":"Desinformación"},{"id":"d","text":"Información errónea"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('ea1b85ec-fbde-50df-892d-9bb09263a77a', 'c', 'Se crea a propósito para engañar u obtener un beneficio: desinformación.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('73056508-2c86-54eb-885e-5cee6eb79408', '8c73fe5d-d637-564e-8cdb-6ee556787017', 2, '¿Por qué los bulos se difunden tan rápido?', '[{"id":"a","text":"Porque siempre son verdaderos"},{"id":"b","text":"Porque solo los ven pocas personas"},{"id":"c","text":"Porque provocan emociones fuertes y se reenvían sin pensar"},{"id":"d","text":"Porque los revisan antes de publicarlos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('73056508-2c86-54eb-885e-5cee6eb79408', 'c', 'Rabia, miedo o sorpresa empujan a compartir antes de comprobar.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('20bc44a1-afd7-5753-8f97-ac18a9c1317f', '8c73fe5d-d637-564e-8cdb-6ee556787017', 3, 'El sesgo de confirmación es la tendencia a…', '[{"id":"a","text":"Creer lo que encaja con lo que ya pensamos"},{"id":"b","text":"Olvidar lo que leemos"},{"id":"c","text":"Comprobar siempre dos fuentes"},{"id":"d","text":"Dudar de todo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('20bc44a1-afd7-5753-8f97-ac18a9c1317f', 'a', 'Aceptamos con facilidad lo que nos da la razón.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e0e25f41-9349-57e6-8c31-b5ef1e20cb78', '8c73fe5d-d637-564e-8cdb-6ee556787017', 4, '«Lo han compartido 50.000 personas.» ¿Qué demuestra eso?', '[{"id":"a","text":"Nada sobre si es verdad"},{"id":"b","text":"Que es verdad"},{"id":"c","text":"Que lo ha comprobado un experto"},{"id":"d","text":"Que es oficial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e0e25f41-9349-57e6-8c31-b5ef1e20cb78', 'a', 'La popularidad no es una prueba: los bulos también se comparten mucho.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('35854b22-db82-5c00-873f-87bd4f402f6d', '8c73fe5d-d637-564e-8cdb-6ee556787017', 5, 'Recibes un mensaje alarmante. ¿Qué haces primero?', '[{"id":"a","text":"Lo publico en mis redes"},{"id":"b","text":"Lo borro sin leerlo"},{"id":"c","text":"Lo reenvío por si acaso"},{"id":"d","text":"Hago una pausa y compruebo quién lo dice y qué prueba aporta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('35854b22-db82-5c00-873f-87bd4f402f6d', 'd', 'La pausa y la comprobación son el primer paso.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('b4fc5ef9-baf6-5dce-8667-7115c27b6802', '8c73fe5d-d637-564e-8cdb-6ee556787017', 6, '¿Cuál de estas frases es señal típica de una cadena engañosa?', '[{"id":"a","text":"«Fuente: nota oficial con enlace»"},{"id":"b","text":"«Más datos en el informe adjunto»"},{"id":"c","text":"«Publicado el 3 de mayo por el ayuntamiento»"},{"id":"d","text":"«Reenvía a todos tus contactos antes de que lo borren»"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('b4fc5ef9-baf6-5dce-8667-7115c27b6802', 'd', 'La prisa y la orden de reenviar a todos son señales de alarma.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('eb9f4ac7-6401-5e79-8031-c4c0bee477da', '8c73fe5d-d637-564e-8cdb-6ee556787017', 7, 'Una foto real aparece con un pie de foto que no le corresponde. ¿Qué ocurre?', '[{"id":"a","text":"No tiene importancia"},{"id":"b","text":"Sigue siendo una información fiable"},{"id":"c","text":"Es siempre una fotografía manipulada con IA"},{"id":"d","text":"Una imagen real se usa para engañar al cambiarle el contexto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('eb9f4ac7-6401-5e79-8031-c4c0bee477da', 'd', 'Las imágenes reales con un pie falso son uno de los engaños más habituales.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('02d5b379-d0cf-591b-8ff8-61f645fb016c', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), 1, 'Comprobar fuentes y contenidos') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('91889808-aed0-526a-8b7d-715413df4530', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '02d5b379-d0cf-591b-8ff8-61f645fb016c', 3, 'theory', 'Lectura lateral y fuentes', '{"bloques":[{"p":"Los verificadores profesionales no se quedan leyendo la misma página para decidir si es fiable: abren otras pestañas y miran qué dicen de ella otras fuentes. Se llama lectura lateral."},{"h":"Tres preguntas para empezar"},{"ol":["¿Quién está detrás? Busca el nombre de la persona o la entidad y qué dicen de ella fuentes independientes.","¿Qué prueba aporta? Busca datos, documentos o testigos que puedas comprobar, no solo opiniones.","¿Qué dicen otras fuentes fiables? Si algo es importante y cierto, lo habrán contado más medios o instituciones."]},{"h":"Fuente primaria y fuente secundaria"},{"p":"La fuente primaria es el origen: el documento, el comunicado, la sentencia o los datos. La secundaria cuenta lo que dice la primaria. Cuanto más cerca llegues del origen, menos riesgo de que algo se haya deformado por el camino."},{"h":"Fecha y contexto"},{"p":"Una noticia real de hace años puede circular como si fuera de hoy. Comprueba la fecha de la publicación original y si el contexto coincide."},{"tabla":{"cabecera":["Señal","Qué indica","Qué hacer"],"filas":[["Sin autor ni fecha","Poca responsabilidad editorial","Busca la misma noticia en otras fuentes"],["Titular que no coincide con el texto","Se busca el clic","Lee el texto entero antes de compartir"],["Sin enlaces a datos o documentos","No se puede comprobar","Busca la fuente original"],["Dirección parecida a la de un medio conocido","Posible imitación","Escribe tú la dirección oficial del medio"]]}},{"p":"Que una web tenga aspecto profesional no la hace fiable: el diseño de un medio se puede copiar en minutos."},{"p":"Existen organizaciones dedicadas a verificar, como Maldita.es o Newtral en España. Antes de compartir algo viral, mira si ya lo han comprobado."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('c06b0411-7b49-5e02-8797-f4395022e31d', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '02d5b379-d0cf-591b-8ff8-61f645fb016c', 4, 'theory', 'Imágenes, vídeos, gráficas y contenido de IA', '{"bloques":[{"h":"Imágenes"},{"p":"Con una búsqueda inversa de imágenes (por ejemplo, con Google Lens o TinEye) puedes ver dónde apareció antes una foto. Si es de hace años o de otro lugar, el pie de foto es falso."},{"h":"Vídeos"},{"p":"Un recorte puede cambiar el sentido de lo que se dijo. Busca el vídeo completo, quién lo grabó y cuándo."},{"h":"Gráficas"},{"p":"Mira el eje, las unidades, la fuente y el periodo. Ejemplo ficticio: dos barras parecen una el doble que la otra porque el eje empieza en 98 y no en 0, cuando en realidad la diferencia es de un 2 %."},{"h":"Capturas de pantalla"},{"p":"Son muy fáciles de inventar. Busca la publicación original en la cuenta o el medio que se cita."},{"h":"Contenido creado con IA"},{"p":"Hoy se pueden crear imágenes, voces y vídeos falsos muy realistas. Los fallos clásicos, como manos extrañas o texto ilegible, ya no son fiables. Lo que ayuda es comprobar el contexto: quién lo publicó primero, si otras fuentes lo confirman y si la cuenta es de confianza."},{"p":"Ningún detector de contenido generado con IA es totalmente fiable: úsalo como una pista más, nunca como prueba única."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f757b004-9e84-5860-8fbc-94834eb2460b', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '02d5b379-d0cf-591b-8ff8-61f645fb016c', 5, 'quiz', 'Actividad: comprueba estos casos', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('28ef3521-e6b4-5cde-87c8-417a75b817d1', 'f757b004-9e84-5860-8fbc-94834eb2460b', 0, 'Te llega: «Han cerrado el parque por un virus». ¿Qué haces primero?', '[{"id":"a","text":"Busco si lo confirma la web o el comunicado oficial de quien gestiona el parque"},{"id":"b","text":"Lo reenvío al grupo"},{"id":"c","text":"Pregunto en un grupo de desconocidos"},{"id":"d","text":"Espero a ver si se repite"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('28ef3521-e6b4-5cde-87c8-417a75b817d1', 'a', 'Se contrasta con la fuente primaria u oficial.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f52f3b7f-b59b-52fe-8f24-a875f0effa69', 'f757b004-9e84-5860-8fbc-94834eb2460b', 1, 'Una foto viral de una inundación «de hoy» aparece en una búsqueda inversa publicada hace seis años en otra ciudad. ¿Qué concluyes?', '[{"id":"a","text":"No se puede concluir nada"},{"id":"b","text":"Es seguramente de IA"},{"id":"c","text":"Es una foto reutilizada fuera de contexto"},{"id":"d","text":"Es de hoy, pero la han reeditado"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f52f3b7f-b59b-52fe-8f24-a875f0effa69', 'c', 'Una fecha y un lugar anteriores desmienten el pie de foto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('5cacd18b-ff4e-524c-8cd0-7d8238e26ca3', 'f757b004-9e84-5860-8fbc-94834eb2460b', 2, 'En una gráfica ficticia, el eje vertical empieza en 98 en vez de en 0. ¿Qué efecto tiene?', '[{"id":"a","text":"Oculta el título"},{"id":"b","text":"Hace que los datos sean más exactos"},{"id":"c","text":"Hace parecer enormes unas diferencias pequeñas"},{"id":"d","text":"No cambia nada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('5cacd18b-ff4e-524c-8cd0-7d8238e26ca3', 'c', 'Un eje truncado exagera visualmente las diferencias.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c66efb74-942a-503f-84fb-34bf0c0a9e68', 'f757b004-9e84-5860-8fbc-94834eb2460b', 3, 'La web «diario-actualidad.example» copia el diseño de un medio conocido y no tiene autor ni fecha. ¿Qué haces?', '[{"id":"a","text":"Confío si tiene muchos anuncios"},{"id":"b","text":"La comparto para que otros lo comprueben"},{"id":"c","text":"La considero fiable por su diseño"},{"id":"d","text":"Escribo yo la dirección oficial del medio y compruebo si la noticia aparece allí"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c66efb74-942a-503f-84fb-34bf0c0a9e68', 'd', 'Las imitaciones se detectan yendo a la dirección oficial.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('d1a81139-c634-5a73-8e32-55737f310187', 'f757b004-9e84-5860-8fbc-94834eb2460b', 4, 'La lectura lateral consiste en…', '[{"id":"a","text":"Compartir y esperar comentarios"},{"id":"b","text":"Leer la página muy despacio"},{"id":"c","text":"Abrir otras pestañas para ver qué dicen otras fuentes sobre esa fuente"},{"id":"d","text":"Leer solo el titular"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('d1a81139-c634-5a73-8e32-55737f310187', 'c', 'No se juzga una fuente por lo que dice de sí misma.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('3d34cb29-2b64-5eea-8873-ac78d9e050c4', 'f757b004-9e84-5860-8fbc-94834eb2460b', 5, 'Ves una captura de pantalla en la que un famoso ficticio dice algo grave. ¿Qué haces?', '[{"id":"a","text":"La comparto: parece auténtica"},{"id":"b","text":"Busco la publicación original en su cuenta o en un medio fiable"},{"id":"c","text":"Le pregunto a mis amigos qué opinan"},{"id":"d","text":"La guardo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('3d34cb29-2b64-5eea-8873-ac78d9e050c4', 'b', 'Una captura no prueba nada hasta encontrar el original.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('90dc2a84-ff39-5d3f-897b-5ac88ab17415', 'f757b004-9e84-5860-8fbc-94834eb2460b', 6, 'Un detector de IA marca una imagen como «98 % real». ¿Qué significa?', '[{"id":"a","text":"Que es falsa"},{"id":"b","text":"Que es seguro que es real"},{"id":"c","text":"Que es una pista, pero no una prueba definitiva"},{"id":"d","text":"Que ya está verificada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('90dc2a84-ff39-5d3f-897b-5ac88ab17415', 'c', 'Ningún detector es totalmente fiable: hay que comprobar también el contexto.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('c770c697-70b2-570d-8719-207379c386f7', 'f757b004-9e84-5860-8fbc-94834eb2460b', 7, 'Un titular alarmista dice una cosa y el texto dice la contraria. ¿Qué haces?', '[{"id":"a","text":"Comparto el titular"},{"id":"b","text":"Lo borro y no pienso más"},{"id":"c","text":"Comparto el texto sin leerlo"},{"id":"d","text":"Leo el texto entero y no comparto por el titular"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('c770c697-70b2-570d-8719-207379c386f7', 'd', 'El titular no confirma lo que dice la noticia: hay que leerla.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.modules (id, course_id, position, title) values ('1fbe28ea-a70a-53c4-83d1-9cbc267688eb', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), 2, 'Actuar con criterio') on conflict (id) do update set title = excluded.title;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('f852b2d1-bf00-5382-8eda-4679ad1e005f', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '1fbe28ea-a70a-53c4-83d1-9cbc267688eb', 6, 'theory', 'Qué hacer cuando descubres un bulo', '{"bloques":[{"p":"Descubrir que algo es falso es solo el principio. Lo que hagas después decide si el bulo se frena o sigue circulando."},{"h":"Qué hacer"},{"ul":["No lo reenvíes «por si acaso», ni siquiera para avisar sin explicar.","Si ya lo compartiste, corrígelo en el mismo sitio y añade el enlace a la comprobación.","Si es dañino, usa el botón de denuncia de la plataforma.","Si es una estafa que pide dinero o datos, no respondas y consulta a INCIBE en el 017."]},{"h":"Cómo corregir sin pelear"},{"ol":["Si puedes, responde en privado a la persona que lo compartió.","Aporta el enlace a la comprobación, no solo tu opinión.","Reconoce que es fácil caer: a todo el mundo le ha pasado."]},{"h":"Cuándo no compartir aunque sea verdad"},{"p":"No compartas datos privados, imágenes de menores ni acusaciones contra una persona sin pruebas, aunque te parezcan ciertos. Verdadero no significa que se pueda difundir."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('832e666d-b94f-56e8-8d1e-483b9344f99e', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '1fbe28ea-a70a-53c4-83d1-9cbc267688eb', 7, 'quiz', 'Caso práctico: la cadena del grupo', '{}'::jsonb, true, 25, 50) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('e6e844e1-c4a1-54ec-8c03-06b55cc022e8', '832e666d-b94f-56e8-8d1e-483b9344f99e', 0, 'Lucía recibe en el grupo de la asociación (ficticia) un mensaje: «¡Alerta! Hay un fraude en los pagos del mercado. Reenvíalo a todos». No cita ninguna fuente. ¿Qué hace primero?', '[{"id":"a","text":"Lo reenvía a todos sus contactos"},{"id":"b","text":"Lo publica en redes"},{"id":"c","text":"Lo borra sin decir nada"},{"id":"d","text":"Pregunta a quien lo envió de dónde sale y busca un aviso oficial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('e6e844e1-c4a1-54ec-8c03-06b55cc022e8', 'd', 'Primero se busca el origen y una fuente fiable.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('41f9ee69-999f-5c15-8ba2-3a202b79c7b8', '832e666d-b94f-56e8-8d1e-483b9344f99e', 1, 'Lucía busca y no encuentra ningún aviso oficial. ¿Qué conclusión es razonable?', '[{"id":"a","text":"Es cierto porque nadie lo desmiente"},{"id":"b","text":"Es falso con total seguridad"},{"id":"c","text":"No está confirmado: no lo reenvía y sigue buscando"},{"id":"d","text":"Da igual"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('41f9ee69-999f-5c15-8ba2-3a202b79c7b8', 'c', 'Sin confirmación no se difunde; tampoco se afirma que sea falso sin pruebas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('a171a1a9-21e2-5dc8-8c17-b0fcd4972c9c', '832e666d-b94f-56e8-8d1e-483b9344f99e', 2, 'Un compañero responde: «Yo lo compartí ayer». ¿Cómo debería corregirlo Lucía?', '[{"id":"a","text":"En privado o con tono amable, con el enlace a la comprobación"},{"id":"b","text":"En público, burlándose"},{"id":"c","text":"No corregirlo nunca"},{"id":"d","text":"Bloqueándolo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('a171a1a9-21e2-5dc8-8c17-b0fcd4972c9c', 'a', 'Se corrige sin humillar y con pruebas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f6712e01-6e49-53f0-842d-ca7b77cc1f70', '832e666d-b94f-56e8-8d1e-483b9344f99e', 3, 'Lucía descubre que el mensaje ya lo compartió ella misma. ¿Qué hace?', '[{"id":"a","text":"Acusa a quien se lo envió"},{"id":"b","text":"Nada, ya pasó"},{"id":"c","text":"Lo corrige en el grupo con el enlace a la comprobación"},{"id":"d","text":"Borra su mensaje sin avisar"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f6712e01-6e49-53f0-842d-ca7b77cc1f70', 'c', 'Corregir en el mismo sitio frena la difusión.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f0fd35ea-de1d-563a-8f99-dc969a0e9033', '832e666d-b94f-56e8-8d1e-483b9344f99e', 4, 'El mensaje incluye el nombre de una vecina «sospechosa». ¿Qué debe hacer?', '[{"id":"a","text":"Preguntar quién es en la calle"},{"id":"b","text":"Compartirlo para proteger a la gente"},{"id":"c","text":"No difundirlo: acusar a una persona sin pruebas es dañino"},{"id":"d","text":"Subir una foto de la vecina"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f0fd35ea-de1d-563a-8f99-dc969a0e9033', 'c', 'No se señala a nadie sin pruebas.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('0572fd31-1581-570f-85b5-b3897fbf7992', '832e666d-b94f-56e8-8d1e-483b9344f99e', 5, 'Alguien sugiere denunciar el mensaje. ¿Cuándo tiene sentido?', '[{"id":"a","text":"Solo si lo han visto muchos"},{"id":"b","text":"Nunca"},{"id":"c","text":"Solo si es verdad"},{"id":"d","text":"Si es dañino o es una estafa, usando la denuncia de la plataforma"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('0572fd31-1581-570f-85b5-b3897fbf7992', 'd', 'Las plataformas tienen mecanismos de denuncia para contenido dañino.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('fe7ce462-7981-5943-82b9-c660a7067a5b', '832e666d-b94f-56e8-8d1e-483b9344f99e', 6, 'El mensaje pide hacer una transferencia para «proteger los fondos». ¿Qué es?', '[{"id":"a","text":"Una noticia"},{"id":"b","text":"Un aviso legítimo"},{"id":"c","text":"Un trámite de la asociación"},{"id":"d","text":"Un posible fraude: no se responde y se consulta a INCIBE (017)"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('fe7ce462-7981-5943-82b9-c660a7067a5b', 'd', 'Pedir dinero con urgencia es una señal de estafa.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.quiz_questions (id, activity_id, position, prompt, options) values ('f1d8d4f2-53f9-59a7-86a1-0af673ccbfe8', '832e666d-b94f-56e8-8d1e-483b9344f99e', 7, 'Lucía quiere evitar que le vuelva a pasar. ¿Qué hábito le ayuda más?', '[{"id":"a","text":"Fiarse de lo que más circula"},{"id":"b","text":"Compartir solo lo que coincide con su opinión"},{"id":"c","text":"Dejar de usar mensajería"},{"id":"d","text":"Hacer una pausa de 30 segundos y comprobar quién lo dice y qué prueba aporta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values ('f1d8d4f2-53f9-59a7-86a1-0af673ccbfe8', 'd', 'La pausa y la comprobación son el hábito más eficaz.') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;
insert into placetaedu.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('159d4008-d10d-5647-8f09-118cfb68be8f', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '1fbe28ea-a70a-53c4-83d1-9cbc267688eb', 8, 'theory', 'Fuentes, créditos y avisos legales', '{"bloques":[{"h":"Autoría"},{"p":"Contenido, ejercicios y corrección automática: Departamento de Educación de Grupo de La Placeta (PlacetaEDU). Borrador didáctico pendiente de revisión pedagógica. Los casos, personas, webs y cifras son ficticios."},{"h":"Fuentes y recursos complementarios"},{"p":"Los recursos externos se enlazan, no se copian: pertenecen a sus titulares y se rigen por sus propias condiciones. Son complementarios y no sustituyen a las actividades evaluables."},{"fuentes":[{"titulo":"Alfabetización mediática e informacional","autor":"UNESCO","url":"https://www.unesco.org/en/media-information-literacy"},{"titulo":"Código de principios de la Red Internacional de Verificación de Datos (IFCN)","autor":"Poynter","url":"https://ifcncodeofprinciples.poynter.org/"},{"titulo":"Maldita.es","autor":"Maldita.es","url":"https://maldita.es"},{"titulo":"Newtral","autor":"Newtral","url":"https://www.newtral.es"},{"titulo":"Observatorio Europeo de Medios Digitales (EDMO)","autor":"Unión Europea","url":"https://edmo.eu"},{"titulo":"Civic Online Reasoning","autor":"Stanford Graduate School of Education","url":"https://cor.inquirygroup.org"}]},{"h":"Aviso"},{"p":"Este curso enseña a comprobar información, no sustituye el consejo profesional de salud, jurídico o financiero. Los Pz son la unidad de cuenta interna de La Placeta y no son dinero real."}]}'::jsonb, false, 0, null) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('ac7e91ce-e3d1-555e-8044-20ceab0dd443', (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), 'Examen final', 15, 10, 2, 25, 50) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('82171df6-3806-5267-8c40-a1e3fc8739d9', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Qué es la desinformación?', '[{"id":"a","text":"Una noticia antigua"},{"id":"b","text":"Cualquier opinión distinta de la mía"},{"id":"c","text":"Información falsa difundida a propósito para engañar"},{"id":"d","text":"Una errata sin importancia"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('82171df6-3806-5267-8c40-a1e3fc8739d9', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('9ccf4979-a653-5fa3-8594-0c7617246d82', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Qué es la información errónea?', '[{"id":"a","text":"Información siempre fabricada a propósito"},{"id":"b","text":"Una noticia verdadera"},{"id":"c","text":"Una broma"},{"id":"d","text":"Información falsa compartida por quien cree que es cierta"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('9ccf4979-a653-5fa3-8594-0c7617246d82', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('610dd221-0057-56b3-80bf-c9da0910a359', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Un contenido que provoca mucha rabia suele…', '[{"id":"a","text":"Compartirse deprisa, por lo que conviene frenar y comprobar"},{"id":"b","text":"Ser siempre verdadero"},{"id":"c","text":"Ser más fiable"},{"id":"d","text":"Estar verificado"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('610dd221-0057-56b3-80bf-c9da0910a359', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('56fce2d8-df64-5126-89ef-65dbd151a8fa', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'El efecto de repetición hace que…', '[{"id":"a","text":"Comprobemos más"},{"id":"b","text":"Dudemos de todo"},{"id":"c","text":"Lo repetido nos parezca más cierto"},{"id":"d","text":"Olvidemos lo que leemos"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('56fce2d8-df64-5126-89ef-65dbd151a8fa', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('82fb9ccf-9377-5b8d-86b6-9697a8c4c568', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Antes de compartir, la pausa recomendada es de…', '[{"id":"a","text":"No hace falta"},{"id":"b","text":"30 segundos para comprobar quién lo dice y qué prueba aporta"},{"id":"c","text":"Un mes"},{"id":"d","text":"Solo si es de un desconocido"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('82fb9ccf-9377-5b8d-86b6-9697a8c4c568', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('88de9370-bc60-5390-856b-d4a22becdb14', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'La lectura lateral es…', '[{"id":"a","text":"Comparar tamaños de letra"},{"id":"b","text":"Leer en el móvil"},{"id":"c","text":"Abrir otras pestañas para ver qué dicen otras fuentes sobre la fuente"},{"id":"d","text":"Leer solo la barra lateral"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('88de9370-bc60-5390-856b-d4a22becdb14', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('481f206f-2fcc-5610-8745-467bbabc0f07', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una fuente primaria es…', '[{"id":"a","text":"Un resumen de un resumen"},{"id":"b","text":"Un titular"},{"id":"c","text":"Un comentario en redes"},{"id":"d","text":"El documento, comunicado o dato original"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('481f206f-2fcc-5610-8745-467bbabc0f07', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('1b376d2e-934f-55b7-8f21-3012a7b5800e', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una noticia real de hace años circula como si fuera de hoy. ¿Qué comprobarías?', '[{"id":"a","text":"El tamaño de la foto"},{"id":"b","text":"La fecha de la publicación original"},{"id":"c","text":"El número de comentarios"},{"id":"d","text":"El color de la web"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('1b376d2e-934f-55b7-8f21-3012a7b5800e', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('918af289-53e1-53f6-8287-6a47871bc758', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una web imita el diseño de un medio conocido. ¿Qué haces?', '[{"id":"a","text":"La comparto"},{"id":"b","text":"Me fío del logo"},{"id":"c","text":"Escribo yo la dirección oficial del medio y compruebo allí"},{"id":"d","text":"Cuento los anuncios"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('918af289-53e1-53f6-8287-6a47871bc758', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('6dba068e-2069-56bc-80ee-c10355e98100', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Para qué sirve una búsqueda inversa de imágenes?', '[{"id":"a","text":"Para mejorar su calidad"},{"id":"b","text":"Para saber quién la ha visto"},{"id":"c","text":"Para borrarla"},{"id":"d","text":"Para ver dónde apareció antes una foto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('6dba068e-2069-56bc-80ee-c10355e98100', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('f58e6991-e206-5d5a-8650-53c320f5e3c7', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Un vídeo recortado puede…', '[{"id":"a","text":"Ser más breve y exacto"},{"id":"b","text":"Cambiar el sentido de lo que se dijo"},{"id":"c","text":"Ser siempre más fiable"},{"id":"d","text":"No afectar al contenido"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('f58e6991-e206-5d5a-8650-53c320f5e3c7', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('2a015456-ad1b-573d-8d7e-c11f3c382b43', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una gráfica con el eje vertical empezando en un valor alto…', '[{"id":"a","text":"No cambia nada"},{"id":"b","text":"Es más clara"},{"id":"c","text":"Es más exacta"},{"id":"d","text":"Exagera visualmente las diferencias"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('2a015456-ad1b-573d-8d7e-c11f3c382b43', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('df982796-c374-56c1-8a5d-a42e478f5c6e', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una captura de pantalla de una publicación…', '[{"id":"a","text":"Siempre es un documento oficial"},{"id":"b","text":"No se puede falsificar"},{"id":"c","text":"Puede inventarse con facilidad; busca la publicación original"},{"id":"d","text":"Es una prueba definitiva"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('df982796-c374-56c1-8a5d-a42e478f5c6e', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('4b1182ba-5612-5574-885c-cc89c5c84285', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Los detectores de contenido creado con IA…', '[{"id":"a","text":"Siempre aciertan"},{"id":"b","text":"Detectan el 100 %"},{"id":"c","text":"No son totalmente fiables y son solo una pista"},{"id":"d","text":"Son obligatorios"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('4b1182ba-5612-5574-885c-cc89c5c84285', 'c') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('8ad6c5f1-795b-5749-807d-37e5b4dbd9bb', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Un mensaje dice «reenvía a todos antes de que lo borren». ¿Qué señal es?', '[{"id":"a","text":"Una garantía"},{"id":"b","text":"Un dato verificado"},{"id":"c","text":"Una orden oficial"},{"id":"d","text":"Urgencia típica de una cadena engañosa"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('8ad6c5f1-795b-5749-807d-37e5b4dbd9bb', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('bb1f731b-87ff-5c4a-8828-6fd22f7e29c0', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Que 50.000 personas compartan algo demuestra…', '[{"id":"a","text":"Nada sobre su veracidad"},{"id":"b","text":"Que es oficial"},{"id":"c","text":"Que es verdad"},{"id":"d","text":"Que es nuevo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('bb1f731b-87ff-5c4a-8828-6fd22f7e29c0', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('48152ed3-7c7d-5e87-83d9-1c6fcd7225e1', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Si descubres que compartiste un bulo, lo mejor es…', '[{"id":"a","text":"Corregirlo en el mismo sitio con un enlace a la comprobación"},{"id":"b","text":"Dejarlo"},{"id":"c","text":"Borrarlo sin decir nada"},{"id":"d","text":"Culpar a otra persona"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('48152ed3-7c7d-5e87-83d9-1c6fcd7225e1', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('52b59a61-ad27-55ad-8452-7e837a54f655', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Para corregir a alguien que compartió un bulo…', '[{"id":"a","text":"Bloquéalo siempre"},{"id":"b","text":"Aporta la comprobación con tono amable, mejor en privado"},{"id":"c","text":"Búrlate en público"},{"id":"d","text":"Ignóralo"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('52b59a61-ad27-55ad-8452-7e837a54f655', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('08c4e5ee-ee58-53a5-8b88-3ac9ef034e57', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Una estafa que pide dinero o datos con urgencia…', '[{"id":"a","text":"Es oficial"},{"id":"b","text":"No se responde y se puede consultar a INCIBE en el 017"},{"id":"c","text":"Se comparte"},{"id":"d","text":"Se responde enseguida"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('08c4e5ee-ee58-53a5-8b88-3ac9ef034e57', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('1b335c5a-d11d-55fa-85df-4e993c6475eb', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Debes compartir una acusación contra una persona sin pruebas aunque te parezca cierta?', '[{"id":"a","text":"Sí, si es de noche"},{"id":"b","text":"Sí, si me parece verdad"},{"id":"c","text":"Sí, si la comparte mucha gente"},{"id":"d","text":"No: puede dañarla y no está comprobada"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('1b335c5a-d11d-55fa-85df-4e993c6475eb', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('a16418fa-25cf-584e-8cd3-2697bfc90663', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Qué pregunta ayuda a detectar manipulación?', '[{"id":"a","text":"¿Quién gana si lo creo y lo comparto?"},{"id":"b","text":"¿Es largo?"},{"id":"c","text":"¿Cuántos «me gusta» tiene?"},{"id":"d","text":"¿Tiene colores?"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('a16418fa-25cf-584e-8cd3-2697bfc90663', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('f1c468af-1331-5b15-8786-95ff782340e9', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Cuál es una buena señal de fiabilidad?', '[{"id":"a","text":"No tiene autor"},{"id":"b","text":"Cita datos o documentos que puedes comprobar"},{"id":"c","text":"Pide reenviar"},{"id":"d","text":"Usa mayúsculas"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('f1c468af-1331-5b15-8786-95ff782340e9', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('dc252e56-c288-54db-839e-3ff755261a33', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Un titular dice una cosa y el texto, otra. ¿Qué haces?', '[{"id":"a","text":"Comento el titular"},{"id":"b","text":"Comparto el titular"},{"id":"c","text":"Comparto sin leer"},{"id":"d","text":"Leo el texto y no comparto por el titular"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('dc252e56-c288-54db-839e-3ff755261a33', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('574bfa46-75c9-544f-8da4-49313200128d', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Qué es el sesgo de confirmación?', '[{"id":"a","text":"Olvidar noticias"},{"id":"b","text":"Creer con facilidad lo que encaja con lo que ya pensamos"},{"id":"c","text":"Confiar en desconocidos"},{"id":"d","text":"Dudar siempre"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('574bfa46-75c9-544f-8da4-49313200128d', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('7029c3ee-cd2e-51f0-8e3d-2808c2c66bdb', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Los verificadores como Maldita.es o Newtral sirven para…', '[{"id":"a","text":"Cobrar a quien comparte"},{"id":"b","text":"Comprobar si algo viral ya está verificado"},{"id":"c","text":"Crear bulos"},{"id":"d","text":"Borrar publicaciones"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('7029c3ee-cd2e-51f0-8e3d-2808c2c66bdb', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('19ce744f-be5b-5f06-8f52-1b39f9f945bc', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'En un grupo de la asociación llega una alerta sin fuente. Lo primero es…', '[{"id":"a","text":"Publicar una foto"},{"id":"b","text":"Reenviarla"},{"id":"c","text":"Ignorar a todos"},{"id":"d","text":"Preguntar de dónde sale y buscar un aviso oficial"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('19ce744f-be5b-5f06-8f52-1b39f9f945bc', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('5e59b17d-eb07-5ce5-895b-c6d261c24b81', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Cuándo no se debe compartir algo aunque sea verdad?', '[{"id":"a","text":"Si son datos privados o imágenes de menores"},{"id":"b","text":"Si es de otro país"},{"id":"c","text":"Si es de ayer"},{"id":"d","text":"Si es corto"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('5e59b17d-eb07-5ce5-895b-c6d261c24b81', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('cd5bbb66-a3c3-561d-8b90-ed23b063376e', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Las voces y vídeos generados con IA…', '[{"id":"a","text":"Pueden ser muy realistas: se comprueba el contexto y la fuente"},{"id":"b","text":"Se reconocen siempre por las manos"},{"id":"c","text":"No existen"},{"id":"d","text":"Son siempre legales y fiables"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('cd5bbb66-a3c3-561d-8b90-ed23b063376e', 'a') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('fa9a36d2-2d2c-5445-8834-966cea67bf76', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', 'Ante un dato de salud urgente sin fuente, lo mejor es…', '[{"id":"a","text":"Aplicarlo ya"},{"id":"b","text":"Reenviarlo a familiares"},{"id":"c","text":"Publicarlo"},{"id":"d","text":"No difundirlo y contrastarlo con fuentes sanitarias oficiales"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('fa9a36d2-2d2c-5445-8834-966cea67bf76', 'd') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
insert into placetaedu.exam_questions (id, exam_id, prompt, options) values ('da0c7f2f-d651-5fe4-864c-52af336550a9', 'ac7e91ce-e3d1-555e-8044-20ceab0dd443', '¿Qué hábito reduce más el riesgo de compartir un bulo?', '[{"id":"a","text":"Compartir lo que más circula"},{"id":"b","text":"Pausar y comprobar antes de compartir"},{"id":"c","text":"Seguir solo a quien opina como yo"},{"id":"d","text":"Responder rápido"}]'::jsonb) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;
insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values ('da0c7f2f-d651-5fe4-864c-52af336550a9', 'b') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;
update placetaedu.activities n set content = b.content, title = b.title from placetaedu.activities b, placetaedu.courses cv where cv.convocatoria_de = (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir') and n.course_id = cv.id and b.course_id = (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir') and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;
do $$ begin if not exists (select 1 from placetaedu.courses where convocatoria_de = (select id from placetaedu.courses where slug = 'verificar-antes-de-compartir') and lower(convocatoria) = lower('1')) then perform placetaedu.convocatoria_crea((select id from placetaedu.courses where slug = 'verificar-antes-de-compartir'), '1', 15, '2027-02-01T23:59:00+01:00', 100); end if; end $$;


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

grant execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) to edu_server;
revoke execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) from edu_user;

grant execute on function placetaedu.lab_contexto(text, uuid), placetaedu.lab_registra(text, uuid, numeric, jsonb, text) to edu_server;
revoke execute on function placetaedu.lab_contexto(text, uuid), placetaedu.lab_registra(text, uuid, numeric, jsonb, text) from edu_user;

grant execute on function placetaedu.support_escalate() to edu_server;
revoke execute on function placetaedu.support_escalate() from edu_user;

grant execute on function placetaedu.certificate_sweep() to edu_server;
revoke execute on function placetaedu.certificate_sweep() from edu_user;

grant execute on function placetaedu.postbeca_motivo(text, uuid) to edu_server;
revoke execute on function placetaedu.postbeca_motivo(text, uuid) from edu_user;

grant execute on function placetaedu.postbeca_pagos_para_todos() to edu_server;
revoke execute on function placetaedu.postbeca_pagos_para_todos() from edu_user;

grant execute on function placetaedu.office_temp_matricula(uuid), placetaedu.office_temp_alumno(uuid), placetaedu.office_temp_vigente(uuid), placetaedu.office_temp_upn_usado(text), placetaedu.office_temp_crea(uuid, uuid, uuid, text, text), placetaedu.office_temp_actualiza(uuid, jsonb), placetaedu.office_temp_altas_nuevas(), placetaedu.office_temp_altas_pendientes(), placetaedu.office_temp_para_baja() to edu_server;
revoke execute on function placetaedu.office_temp_matricula(uuid), placetaedu.office_temp_alumno(uuid), placetaedu.office_temp_vigente(uuid), placetaedu.office_temp_upn_usado(text), placetaedu.office_temp_crea(uuid, uuid, uuid, text, text), placetaedu.office_temp_actualiza(uuid, jsonb), placetaedu.office_temp_altas_nuevas(), placetaedu.office_temp_altas_pendientes(), placetaedu.office_temp_para_baja() from edu_user;

revoke execute on function placetaedu.auth_google_login(text, text, text, text, int), placetaedu.auth_session(text), placetaedu.auth_logout(text),
  placetaedu.enqueue_inactivity_reminders(int, int), placetaedu.claim_email_batch(int, int, int), placetaedu.email_requeue_stuck(),
  placetaedu.email_mark(uuid, text, text), placetaedu.email_release(uuid, timestamptz), placetaedu.email_set_reminders(uuid, boolean) from edu_user;
commit;

-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0013 (centros e instructores) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.mfa') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.centers') is not null then raise exception 'La actualizacion 0013 ya esta aplicada'; end if;
end $$;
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

commit;

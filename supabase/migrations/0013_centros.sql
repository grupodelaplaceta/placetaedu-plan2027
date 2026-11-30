-- PlacetaEDU · centros adscritos e instructores por centro o por curso.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0013_centros.down.sql.
create table public.centers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 160),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index centers_name on public.centers (lower(name));
create table public.center_instructors (center_id uuid not null references public.centers (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade, primary key (center_id, user_id));
create table public.center_courses (center_id uuid not null references public.centers (id) on delete cascade,
  course_id uuid not null references public.courses (id) on delete cascade, primary key (center_id, course_id));
create table public.course_instructors (course_id uuid not null references public.courses (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade, primary key (course_id, user_id));
alter table public.groups add column center_id uuid references public.centers (id);

-- Puede impartir: instructor activo y, segun el caso, miembro de un centro activo que ofrece el curso, o responsable o asignado al curso.
create function public.can_teach(cid uuid, centro uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_active_user() and public.has_role('instructor') and case when centro is null
    then public.is_course_owner(cid) or exists (select 1 from public.course_instructors where course_id = cid and user_id = auth.uid())
    else exists (select 1 from public.centers c join public.center_instructors i on i.center_id = c.id and i.user_id = auth.uid()
                   join public.center_courses k on k.center_id = c.id and k.course_id = cid where c.id = centro and c.active) end;
$$;
create function public.teaches_group(gid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.groups g where g.id = gid and g.instructor_id = auth.uid() and public.can_teach(g.course_id, g.center_id));
$$;

-- El nombre de un centro adscrito solo lo lleva un grupo de ese centro (sale en el certificado).
create function public.group_center_name() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.center_id is not null then select name into new.center_name from public.centers where id = new.center_id;
  elsif exists (select 1 from public.centers where lower(name) = lower(trim(new.center_name))) then
    raise exception 'Ese nombre es de un centro adscrito' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger group_center_name before insert or update of center_name, center_id on public.groups for each row execute function public.group_center_name();
-- Un codigo deja de admitir altas si el instructor pierde la asignacion o el centro se desactiva.
create function public.group_still_valid() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.groups g left join public.centers c on c.id = g.center_id
              where g.id = new.group_id and (not coalesce(c.active, true)
                or (g.center_id is not null and not exists (select 1 from public.center_instructors i where i.center_id = g.center_id and i.user_id = g.instructor_id))
                or (g.center_id is not null and not exists (select 1 from public.center_courses k where k.center_id = g.center_id and k.course_id = g.course_id)))) then
    raise exception 'Este grupo ya no admite inscripciones' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger group_still_valid before insert or update of group_id on public.enrollments for each row when (new.group_id is not null) execute function public.group_still_valid();

create or replace function public.instructor_roster()
returns table (enrollment_id uuid, course_id uuid, course_title text, center_name text, student text, units_done bigint, units_total bigint,
               average numeric, passed boolean, can_grade boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.is_active_user() or not public.has_role('instructor') then
    raise exception 'Solo instructores' using errcode = '42501'; end if;
  return query
  select e.id, c.id, c.title, g.center_name, p.display_name,
         (select count(*) from public.activity_progress ap join public.activities a on a.id = ap.activity_id where a.course_id = c.id and a.required and ap.user_id = e.user_id),
         (select count(*) from public.activities a where a.course_id = c.id and a.required),
         gr.average, gr.passed, coalesce(c.owner_id = auth.uid(), false) or coalesce(public.teaches_group(g.id), false)
    from public.enrollments e
    join public.courses c on c.id = e.course_id
    join public.profiles p on p.id = e.user_id
    left join public.groups g on g.id = e.group_id
    cross join lateral public.grade_of(e.id) gr
   where e.status in ('active', 'completed') and e.user_id <> auth.uid() and (c.owner_id = auth.uid() or public.teaches_group(g.id))
   order by c.title, g.center_name, p.display_name;
end $$;

create or replace function public.set_activity_score(eid uuid, aid uuid, nota numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments;
begin
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found or not exists (select 1 from public.activities a where a.id = aid and a.course_id = e.course_id and a.graded) then
    raise exception 'Matricula o actividad no validas' using errcode = 'P0002'; end if;
  if not ((public.is_course_owner(e.course_id) or coalesce(public.teaches_group(e.group_id), false)) and public.is_active_user()) then perform public.require_admin(); end if;
  if e.user_id = auth.uid() then raise exception 'No puedes calificarte' using errcode = '42501'; end if;
  if nota is null or nota not between 0 and 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  insert into public.activity_progress (user_id, activity_id, score) values (e.user_id, aid, nota)
  on conflict (user_id, activity_id) do update set score = excluded.score;
  perform public.write_audit('activity.score', 'enrollment', eid::text, jsonb_build_object('activity', aid, 'score', nota));
end $$;

drop policy enrollments_select on public.enrollments;
create policy enrollments_select on public.enrollments for select to authenticated
  using (user_id = auth.uid() or public.is_course_owner(course_id) or public.teaches_group(group_id));
drop policy groups_update_instructor on public.groups;
create policy groups_update_instructor on public.groups for update to authenticated
  using (public.teaches_group(id)) with check (instructor_id = auth.uid());
grant select (center_id) on public.groups to authenticated;

drop function public.create_group(uuid, text, int);
create function public.create_group(cid uuid, centro text, plazas int default null, centro_id uuid default null) returns text
language plpgsql security definer set search_path = '' as $$
declare codigo text;
begin
  if auth.uid() is null or not coalesce(public.can_teach(cid, centro_id), false) then
    raise exception 'No impartes este curso' using errcode = '42501'; end if;
  if centro_id is not null then select name into centro from public.centers where id = centro_id; end if;
  centro := trim(coalesce(centro, ''));
  if char_length(centro) not between 2 and 160 or (plazas is not null and plazas not between 1 and 1000) then
    raise exception 'Centro o plazas no validos' using errcode = 'P0001'; end if;
  codigo := 'PE-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
  insert into public.groups (course_id, instructor_id, center_name, center_id, code_hash, max_seats)
  values (cid, auth.uid(), centro, centro_id, encode(extensions.digest(codigo, 'sha256'), 'hex'), plazas);
  return codigo;
end $$;

-- Cursos que puedo impartir (centro nulo: como instructor de la plataforma)
create function public.my_teaching() returns table (course_id uuid, course_title text, center_id uuid, center_name text)
language sql stable security definer set search_path = '' as $$
  select c.id, c.title, null::uuid, null::text from public.courses c where public.can_teach(c.id, null)
  union all
  select c.id, c.title, z.id, z.name from public.centers z join public.center_courses k on k.center_id = z.id join public.courses c on c.id = k.course_id
   where public.can_teach(c.id, z.id)
  order by 2, 4 nulls first;
$$;

create function public.admin_centers() returns table (id uuid, name text, active boolean, instructors uuid[], courses uuid[])
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select c.id, c.name, c.active, array(select i.user_id from public.center_instructors i where i.center_id = c.id),
    array(select k.course_id from public.center_courses k where k.center_id = c.id) from public.centers c order by c.name;
end $$;
create function public.admin_course_instructors() returns table (course_id uuid, user_id uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select ci.course_id, ci.user_id from public.course_instructors ci;
end $$;
create function public.admin_create_center(nombre text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  nombre := trim(coalesce(nombre, ''));
  insert into public.centers (name) values (nombre);
  perform public.write_audit('center.create', 'center', nombre, null);
end $$;
create function public.admin_set_center_active(centro uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  update public.centers set active = activo where id = centro;
  if not found then raise exception 'Centro no valido' using errcode = 'P0002'; end if;
  perform public.write_audit('center.active', 'center', centro::text, jsonb_build_object('active', activo));
end $$;
create function public.admin_center_instructor(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if asignar and not exists (select 1 from public.user_roles where user_id = elemento and role = 'instructor') then
    raise exception 'Primero dale el rol de instructor' using errcode = 'P0001'; end if;
  if asignar then insert into public.center_instructors (center_id, user_id) values (destino, elemento) on conflict do nothing;
  else delete from public.center_instructors where center_id = destino and user_id = elemento; end if;
  perform public.write_audit('center_instructor', 'center', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;
create function public.admin_center_course(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if asignar then insert into public.center_courses (center_id, course_id) values (destino, elemento) on conflict do nothing;
  else delete from public.center_courses where center_id = destino and course_id = elemento; end if;
  perform public.write_audit('center_course', 'center', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;
create function public.admin_course_instructor(destino uuid, elemento uuid, asignar boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if asignar and not exists (select 1 from public.user_roles where user_id = elemento and role = 'instructor') then
    raise exception 'Primero dale el rol de instructor' using errcode = 'P0001'; end if;
  if asignar then insert into public.course_instructors (course_id, user_id) values (destino, elemento) on conflict do nothing;
  else delete from public.course_instructors where course_id = destino and user_id = elemento; end if;
  perform public.write_audit('course_instructor', 'course', destino::text, jsonb_build_object('item', elemento, 'assigned', asignar));
end $$;

alter table public.centers enable row level security;
alter table public.center_instructors enable row level security;
alter table public.center_courses enable row level security;
alter table public.course_instructors enable row level security;
revoke all on public.centers, public.center_instructors, public.center_courses, public.course_instructors from public, anon, authenticated;
revoke all on function public.group_center_name(), public.group_still_valid(), public.can_teach(uuid, uuid), public.teaches_group(uuid), public.create_group(uuid, text, int, uuid), public.my_teaching(), public.admin_centers(), public.admin_course_instructors(), public.admin_create_center(text), public.admin_set_center_active(uuid, boolean), public.admin_center_instructor(uuid, uuid, boolean), public.admin_center_course(uuid, uuid, boolean), public.admin_course_instructor(uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.can_teach(uuid, uuid), public.teaches_group(uuid), public.create_group(uuid, text, int, uuid), public.my_teaching(), public.admin_centers(), public.admin_course_instructors(), public.admin_create_center(text), public.admin_set_center_active(uuid, boolean), public.admin_center_instructor(uuid, uuid, boolean), public.admin_center_course(uuid, uuid, boolean), public.admin_course_instructor(uuid, uuid, boolean) to authenticated;   -- comprueban el rol dentro

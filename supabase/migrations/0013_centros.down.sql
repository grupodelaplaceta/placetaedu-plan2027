-- Reversion de 0013. Se pierden centros y asignaciones; los grupos conservan el nombre del centro.
drop trigger group_still_valid on public.enrollments;
drop trigger group_center_name on public.groups;
drop policy enrollments_select on public.enrollments;
create policy enrollments_select on public.enrollments for select to authenticated
  using (user_id = auth.uid() or public.is_course_owner(course_id)
         or exists (select 1 from public.groups g where g.id = group_id and g.instructor_id = auth.uid()));
drop policy groups_update_instructor on public.groups;
create policy groups_update_instructor on public.groups for update to authenticated
  using (instructor_id = auth.uid()) with check (instructor_id = auth.uid());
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
         gr.average, gr.passed, coalesce(c.owner_id = auth.uid(), false)
    from public.enrollments e
    join public.courses c on c.id = e.course_id
    join public.profiles p on p.id = e.user_id
    left join public.groups g on g.id = e.group_id
    cross join lateral public.grade_of(e.id) gr
   where e.status in ('active', 'completed') and e.user_id <> auth.uid() and (c.owner_id = auth.uid() or g.instructor_id = auth.uid())
   order by c.title, g.center_name, p.display_name;
end $$;

create or replace function public.set_activity_score(eid uuid, aid uuid, nota numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments;
begin
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found or not exists (select 1 from public.activities a where a.id = aid and a.course_id = e.course_id and a.graded) then
    raise exception 'Matricula o actividad no validas' using errcode = 'P0002'; end if;
  if not (public.is_course_owner(e.course_id) and public.is_active_user()) then perform public.require_admin(); end if;
  if e.user_id = auth.uid() then raise exception 'No puedes calificarte' using errcode = '42501'; end if;
  if nota is null or nota not between 0 and 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  insert into public.activity_progress (user_id, activity_id, score) values (e.user_id, aid, nota)
  on conflict (user_id, activity_id) do update set score = excluded.score;
  perform public.write_audit('activity.score', 'enrollment', eid::text, jsonb_build_object('activity', aid, 'score', nota));
end $$;

drop function public.create_group(uuid, text, int, uuid), public.my_teaching(), public.admin_centers(), public.admin_course_instructors(), public.admin_create_center(text),
  public.admin_set_center_active(uuid, boolean), public.admin_center_instructor(uuid, uuid, boolean), public.admin_center_course(uuid, uuid, boolean), public.admin_course_instructor(uuid, uuid, boolean),
  public.teaches_group(uuid), public.can_teach(uuid, uuid), public.group_center_name(), public.group_still_valid();
alter table public.groups drop column center_id;
drop table public.center_instructors, public.center_courses, public.course_instructors, public.centers;
create function public.create_group(cid uuid, centro text, plazas int default null) returns text
language plpgsql security definer set search_path = '' as $$
declare codigo text;
begin
  if auth.uid() is null or not public.is_active_user() or not public.has_role('instructor') or not public.is_course_owner(cid) then
    raise exception 'Solo el instructor del curso' using errcode = '42501'; end if;
  centro := trim(coalesce(centro, ''));
  if char_length(centro) not between 2 and 160 or (plazas is not null and plazas not between 1 and 1000) then
    raise exception 'Centro o plazas no validos' using errcode = 'P0001'; end if;
  codigo := 'PE-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
  insert into public.groups (course_id, instructor_id, center_name, code_hash, max_seats)
  values (cid, auth.uid(), centro, encode(extensions.digest(codigo, 'sha256'), 'hex'), plazas);
  return codigo;
end $$;
revoke all on function public.create_group(uuid, text, int) from public, anon, authenticated;
grant execute on function public.create_group(uuid, text, int) to authenticated;

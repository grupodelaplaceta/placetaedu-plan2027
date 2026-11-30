-- PlacetaEDU · Cisco nunca va suelto: curso propio hasta 300 Pz; si incluye Cisco, 200 Pz mas (hasta 500 Pz).
-- El importe guardado en el curso pasa a ser siempre el de la parte propia.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0021_cisco_incluido.down.sql.
create index course_funds_fondo on public.course_funds (fondo);
update public.course_funds f set importe = 300, updated_at = now() from public.courses c where c.id = f.course_id and c.modality = 'cisco';
create or replace function public.module_progress(eid uuid) returns table (aprobados int, total int)
language sql stable security definer set search_path = '' as $$
  with e as (select en.id, en.user_id, c.id as course_id, c.modality, c.passing_grade from public.enrollments en join public.courses c on c.id = en.course_id where en.id = eid),
  partes as (
    select bool_and(p.activity_id is not null and (not a.graded or coalesce(p.score, -1) >= coalesce(a.min_score, e.passing_grade))) as ok
      from e join public.activities a on a.course_id = e.course_id and a.module_id is not null and (a.required or a.graded)
      left join public.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
     group by a.module_id
    union all
    select exists (select 1 from public.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired')
                    and t.review <> 'invalid' and t.score >= coalesce(x.min_score, e.passing_grade))
      from e join public.exams x on x.course_id = e.course_id
    union all
    select exists (select 1 from public.cisco_passed k where k.enrollment_id = e.id) from e where e.modality = 'cisco')
  select (count(*) filter (where ok))::int, count(*)::int from partes;
$$;
create or replace function public.postbeca_total(cid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select least(f.importe, 300) + case when c.modality = 'cisco' then 200 else 0 end
    from public.course_funds f join public.courses c on c.id = f.course_id where f.course_id = cid;
$$;
-- Ganado: la parte propia (hasta 300 Pz) a partes iguales entre sus modulos y examenes; si incluye Cisco, 200 Pz mas al superarlo.
create function public.postbeca_earned(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select case when c.modality = 'cisco'
           then coalesce(trunc(least(f.importe, 300) * (m.aprobados - k.ok) / nullif(m.total - 1, 0), 2), 0) + 200 * k.ok
           else trunc(least(f.importe, 300) * m.aprobados / nullif(m.total, 0), 2) end
    from public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    cross join lateral public.module_progress(e.id) m
    cross join lateral (select count(*)::int as ok from public.cisco_passed x where x.enrollment_id = e.id) k
   where e.id = eid;
$$;
revoke all on function public.postbeca_earned(uuid) from public, anon, authenticated;
create or replace function public.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform public.require_admin();
  select modality into modo from public.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from public.course_funds where course_id = cid;
  else
    if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into public.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform public.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
create or replace function public.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s public.postbeca_assigned;
begin
  if quien_dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from public.enrollments en
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from public.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  n := public.postbeca_earned(eid);
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from public.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into public.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from public.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create or replace function public.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from public.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from public.enrollments e join public.course_funds f on f.course_id = e.course_id
    join public.profiles p on p.id = e.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = e.user_id
    join public.bank_accounts b on b.user_id = e.user_id and b.iban_enc is not null cross join lateral public.module_progress(e.id) m
    left join public.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip <> a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or public.postbeca_earned(e.id) > s.confirmado)
     and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create or replace function public.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean)
language sql stable security definer set search_path = '' as $$
  select c.title, public.postbeca_total(c.id), public.postbeca_earned(e.id), coalesce(x.pagado, 0), m.aprobados = m.total
    from public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    cross join lateral public.module_progress(e.id) m left join public.postbecas x on x.enrollment_id = e.id
   where e.user_id = auth.uid() and e.status in ('active', 'completed') order by c.title;
$$;
drop function public.postbeca_list(text);
create function public.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text, ganado numeric, cisco_ok boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), public.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end), public.postbeca_earned(e.id), exists (select 1 from public.cisco_passed k where k.enrollment_id = e.id)
    from public.enrollments e join public.courses c on c.id = e.course_id join public.profiles p on p.id = e.user_id
    cross join lateral public.module_progress(e.id) m left join public.placetaid_links l on l.user_id = e.user_id left join public.bank_accounts b on b.user_id = e.user_id
    left join public.postbecas x on x.enrollment_id = e.id left join public.course_funds f on f.course_id = c.id left join public.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (public.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function public.postbeca_list(text) from public, anon, authenticated;
grant execute on function public.postbeca_list(text) to service_role;

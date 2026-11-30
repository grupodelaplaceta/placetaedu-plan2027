-- PlacetaEDU · fondo PostBecas (y su importe habitual) de cada curso de Placeta Joven.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0015_fondos_curso.down.sql.
create table public.course_funds (
  course_id uuid primary key references public.courses (id) on delete cascade,
  fondo uuid not null,                                   -- identificador del fondo en Placeta One
  importe numeric(12,2) check (importe > 0),             -- importe propuesto al pagar; opcional
  updated_at timestamptz not null default now()
);
alter table public.course_funds enable row level security;
revoke all on public.course_funds from public, anon, authenticated;

-- fondo nulo: quita el fondo del curso.
create function public.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_admin();
  if not exists (select 1 from public.courses where id = cid and audience = 'placeta_joven') then raise exception 'Solo los cursos de Placeta Joven tienen fondo' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from public.course_funds where course_id = cid;
  else
    if nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into public.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform public.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
create function public.admin_course_funds() returns table (course_id uuid, fondo uuid, importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select f.course_id, f.fondo, f.importe from public.course_funds f;
end $$;
revoke all on function public.admin_set_course_fund(uuid, uuid, numeric), public.admin_course_funds() from public, anon, authenticated;
grant execute on function public.admin_set_course_fund(uuid, uuid, numeric), public.admin_course_funds() to authenticated;

drop function public.postbeca_list(text);
create function public.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe
    from public.enrollments e join public.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join public.profiles p on p.id = e.user_id
    cross join lateral public.grade_of(e.id) g left join public.placetaid_links l on l.user_id = e.user_id left join public.bank_accounts b on b.user_id = e.user_id
    left join public.postbecas x on x.enrollment_id = e.id left join public.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
revoke all on function public.postbeca_list(text) from public, anon, authenticated;
grant execute on function public.postbeca_list(text) to service_role;

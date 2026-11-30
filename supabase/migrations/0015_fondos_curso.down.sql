-- Reversion de 0015. Se pierden los fondos asignados a los cursos.
drop function public.admin_set_course_fund(uuid, uuid, numeric), public.admin_course_funds(), public.postbeca_list(text);
drop table public.course_funds;
create function public.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle
    from public.enrollments e join public.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join public.profiles p on p.id = e.user_id
    cross join lateral public.grade_of(e.id) g left join public.placetaid_links l on l.user_id = e.user_id left join public.bank_accounts b on b.user_id = e.user_id
    left join public.postbecas x on x.enrollment_id = e.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
revoke all on function public.postbeca_list(text) from public, anon, authenticated;
grant execute on function public.postbeca_list(text) to service_role;

-- Reversion de 0023.
drop function public.postbeca_panel(text), public.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), public.postbeca_sync_admin(text, uuid), public.postbeca_sync_own(text), public.postbeca_sync_cron(), public.postbeca_work(uuid, uuid);
drop function public.my_postbecas();
create function public.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean)
language sql stable security definer set search_path = '' as $$
  select c.title, public.postbeca_total(c.id), public.postbeca_earned(e.id), coalesce(x.pagado, 0), m.aprobados = m.total
    from public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    cross join lateral public.module_progress(e.id) m left join public.postbecas x on x.enrollment_id = e.id
   where e.user_id = auth.uid() and e.status in ('active', 'completed') order by c.title;
$$;
revoke all on function public.my_postbecas() from public, anon, authenticated;
grant execute on function public.my_postbecas() to authenticated;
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
drop table public.postbeca_sync;

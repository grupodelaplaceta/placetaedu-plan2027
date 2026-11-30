-- Reversion de 0017. Se pierden los tipos de curso y el registro de asignaciones (siguen en el banco).
create or replace function public.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select trunc(public.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2)
      from public.enrollments e cross join lateral public.module_progress(e.id) m where e.id = eid), 0)
    - coalesce((select x.pagado from public.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
drop function public.postbeca_list(text), public.postbeca_assign(text, uuid), public.postbeca_assigned_result(text, uuid, text, uuid, text), public.admin_set_course_type(uuid, text), public.admin_course_types();
create function public.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), public.postbeca_due(e.id), c.modality = 'cisco'
    from public.enrollments e join public.courses c on c.id = e.course_id join public.profiles p on p.id = e.user_id
    cross join lateral public.module_progress(e.id) m left join public.placetaid_links l on l.user_id = e.user_id left join public.bank_accounts b on b.user_id = e.user_id
    left join public.postbecas x on x.enrollment_id = e.id left join public.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and ((f.course_id is not null and (m.aprobados > 0 or c.modality = 'cisco')) or x.enrollment_id is not null) order by (public.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function public.postbeca_list(text) from public, anon, authenticated;
grant execute on function public.postbeca_list(text) to service_role;
revoke all on function public.postbeca_list(text) from public, anon, authenticated;
grant execute on function public.postbeca_list(text) to service_role;
create or replace function public.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x public.postbecas; f uuid; debe numeric;
begin
  select * into a from public.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from public.enrollments en join public.courses c on c.id = en.course_id
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from public.postbecas where enrollment_id = eid for update;
  if exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select cf.fondo into f from public.course_funds cf where cf.course_id = e.course_id;
    debe := public.postbeca_due(eid);
    if f is null or f <> nuevo_fondo then raise exception 'Usa el fondo guardado en el curso' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into public.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update public.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
drop table public.postbeca_assigned;
alter table public.courses drop column tipo;

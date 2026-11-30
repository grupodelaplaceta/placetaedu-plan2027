-- Reversion de 0016. Se pierde el acumulado pagado por matricula.
drop function public.postbeca_list(text), public.postbeca_due(uuid), public.postbeca_total(uuid), public.module_progress(uuid), public.admin_cisco_passed(uuid);
drop table public.cisco_passed;
create or replace function public.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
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
create or replace function public.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x public.postbecas;
begin
  select * into a from public.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, l.dip, b.iban_enc into e from public.enrollments en join public.courses c on c.id = en.course_id and c.audience = 'placeta_joven'
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null cross join lateral public.grade_of(en.id) g
   where en.id = eid and en.status in ('active', 'completed') and g.passed;
  if e.id is null then raise exception 'La matricula no esta lista: curso superado, PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from public.postbecas where enrollment_id = eid for update;
  if x.estado = 'emitida' then raise exception 'Esta PostBeca ya esta emitida' using errcode = 'P0001'; end if;
  if exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.enrollment_id is null then
    insert into public.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, nuevo_fondo, nuevo_importe, a.user_id) returning * into x;
  elsif x.estado = 'rechazada' then
    update public.postbecas set fondo = nuevo_fondo, importe = nuevo_importe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
     where enrollment_id = eid returning * into x;
  elsif x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then
    raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001';
  end if;
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create or replace function public.postbeca_update(hash text, eid uuid, nuevo_estado text, nuevo_objetivo numeric, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from public.postbeca_admin(hash);
  update public.postbecas set estado = nuevo_estado, objetivo = coalesce(objetivo, nuevo_objetivo), beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'procesando';
  if not found then raise exception 'Pago no encontrado' using errcode = 'P0002'; end if;
  if nuevo_estado <> 'procesando' then
    insert into public.audit_log (actor_id, action, entity, entity_id) values (a.user_id, 'postbeca.' || nuevo_estado, 'enrollment', eid::text);
  end if;
end $$;

drop index public.postbecas_matricula_estado;
alter table public.postbecas drop column pagado;

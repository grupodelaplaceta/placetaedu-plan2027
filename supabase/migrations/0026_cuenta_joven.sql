-- PlacetaEDU · PostBeca de Placeta Joven siempre a la cuenta Joven: fuera de ella ese dinero no se puede usar alli.
-- Los demas cursos con fondo tambien dan PostBeca y se cobran en la cuenta general elegida.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0026_cuenta_joven.down.sql.
alter table public.bank_accounts add column iban_joven_enc text check (char_length(iban_joven_enc) <= 400),
  add column joven_mask text check (char_length(joven_mask) <= 20),
  add column selector_joven boolean not null default false;
create index bank_accounts_joven on public.bank_accounts (user_id) where iban_joven_enc is not null;

-- La cuenta donde se cobra una matricula. Nunca hay alternativa para Placeta Joven.
create function public.postbeca_iban(eid uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case when c.audience = 'placeta_joven' then b.iban_joven_enc else b.iban_enc end
    from public.enrollments e join public.courses c on c.id = e.course_id join public.bank_accounts b on b.user_id = e.user_id
   where e.id = eid;
$$;

create or replace function public.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s public.postbeca_assigned;
begin
  select en.id, en.user_id, en.course_id, l.dip, public.postbeca_iban(eid) as iban_enc into e from public.enrollments en
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and public.postbeca_iban(eid) is not null where en.id = eid and en.status in ('active', 'completed');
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
create or replace function public.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x public.postbecas; f uuid; debe numeric;
begin
  select * into a from public.postbeca_admin(hash);
  select en.id, en.user_id, en.course_id, l.dip, public.postbeca_iban(eid) as iban_enc into e from public.enrollments en join public.courses c on c.id = en.course_id
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and public.postbeca_iban(eid) is not null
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
    select s.fondo into f from public.postbeca_assigned s where s.enrollment_id = eid and s.confirmado > 0;
    if f is null then raise exception 'Asigna antes la PostBeca' using errcode = 'P0001'; end if;
    debe := public.postbeca_due(eid);
    if f <> nuevo_fondo then raise exception 'Usa el fondo en el que se asigno' using errcode = 'P0001'; end if;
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
    join public.bank_accounts b on b.user_id = e.user_id and public.postbeca_iban(e.id) is not null cross join lateral public.module_progress(e.id) m
    left join public.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip is distinct from a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or public.postbeca_earned(e.id) > s.confirmado)
     and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create or replace function public.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text, ganado numeric, cisco_ok boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and public.postbeca_iban(e.id) is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), public.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end), public.postbeca_earned(e.id), exists (select 1 from public.cisco_passed k where k.enrollment_id = e.id)
    from public.enrollments e join public.courses c on c.id = e.course_id join public.profiles p on p.id = e.user_id
    cross join lateral public.module_progress(e.id) m left join public.placetaid_links l on l.user_id = e.user_id left join public.bank_accounts b on b.user_id = e.user_id
    left join public.postbecas x on x.enrollment_id = e.id left join public.course_funds f on f.course_id = c.id left join public.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (public.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
create or replace function public.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, public.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), public.postbeca_total(c.id), coalesce(public.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from public.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from public.postbeca_cron_actor() a
    cross join public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    join public.profiles p on p.id = e.user_id join public.placetaid_links l on l.user_id = e.user_id
    left join public.bank_accounts b on b.user_id = e.user_id left join public.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral public.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and public.postbeca_iban(e.id) is not null
         and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> public.postbeca_total(c.id)
              or s.ganado <> coalesce(public.postbeca_earned(e.id), 0) or (s.programado > 0 and s.fecha <= current_date)))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at < now() - interval '60 seconds' or s.ganado <> coalesce(public.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;
create or replace function public.postbeca_panel(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, aprobados int, modulos int, maximo numeric, ganado numeric, pagado numeric, programado numeric, fecha date, estado text, detalle text, cisco boolean, cisco_ok boolean, cancelada boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and public.postbeca_iban(e.id) is not null), m.aprobados, m.total, public.postbeca_total(c.id),
      coalesce(public.postbeca_earned(e.id), 0), coalesce(s.pagado, 0), coalesce(s.programado, 0), s.fecha, s.estado, s.detalle,
      c.modality = 'cisco', exists (select 1 from public.cisco_passed k where k.enrollment_id = e.id), e.status = 'cancelled'
    from public.enrollments e join public.courses c on c.id = e.course_id join public.profiles p on p.id = e.user_id
    cross join lateral public.module_progress(e.id) m left join public.placetaid_links l on l.user_id = e.user_id
    left join public.bank_accounts b on b.user_id = e.user_id left join public.postbeca_sync s on s.enrollment_id = e.id
    left join public.course_funds f on f.course_id = c.id
   where (e.status in ('active', 'completed') and f.course_id is not null) or s.enrollment_id is not null
   order by (s.estado = 'rechazada') desc nulls last, p.display_name limit 500;
end $$;

drop function public.auth_selector_set(text, text);
create function public.auth_selector_set(hash text, solicitud text, joven boolean default false) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select user_id into uid from public.placetaid_links where user_id = public.session_user_id(hash);
  if uid is null then return false; end if;
  insert into public.bank_accounts (user_id, selector_id, selector_joven) values (uid, solicitud, coalesce(joven, false))
  on conflict (user_id) do update set selector_id = excluded.selector_id, selector_joven = excluded.selector_joven;
  return true;
end $$;
-- El tipo lo dice Placeta One. Una cuenta Joven queda como cuenta Joven; si se pidio solo esa, la general no cambia.
drop function public.auth_account_save(text, text, text, text);
create function public.auth_account_save(hash text, solicitud text, iban text, mascara text, tipo text default null) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid := public.session_user_id(hash);
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update public.bank_accounts b set
    iban_enc = case when b.selector_joven then b.iban_enc else iban end,
    iban_mask = case when b.selector_joven then b.iban_mask else mascara end,
    iban_joven_enc = case when tipo = 'joven' then iban else b.iban_joven_enc end,
    joven_mask = case when tipo = 'joven' then mascara else b.joven_mask end,
    chosen_at = now(), selector_id = null, selector_joven = false
   where b.user_id = uid and b.selector_id = solicitud and (not b.selector_joven or coalesce(tipo, '') = 'joven');
  if not found then return false; end if;
  -- Se revisan sus matriculas para cobrar en la cuenta que corresponde.
  update public.postbeca_sync s set estado = 'pendiente', updated_at = now() - interval '1 hour'
    from public.enrollments e where e.id = s.enrollment_id and e.user_id = uid and s.estado <> 'baja';
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (uid, 'account.choose', 'user', uid::text, jsonb_build_object('joven', coalesce(tipo, '') = 'joven'));
  return true;
end $$;
create function public.my_cuenta_joven() returns text
language sql stable security definer set search_path = '' as $$
  select b.joven_mask from public.bank_accounts b where b.user_id = auth.uid();
$$;
-- Que cursos publicados dan PostBeca (los que tienen fondo) y hasta cuanto. No muestra el fondo.
create function public.postbeca_courses() returns table (course_id uuid, slug text, maximo numeric)
language sql stable security definer set search_path = '' as $$
  select c.id, c.slug, public.postbeca_total(c.id) from public.courses c join public.course_funds f on f.course_id = c.id where c.status = 'published';
$$;
revoke all on function public.postbeca_iban(uuid), public.auth_selector_set(text, text, boolean), public.auth_account_save(text, text, text, text, text),
  public.my_cuenta_joven(), public.postbeca_courses() from public, anon, authenticated;
grant execute on function public.auth_selector_set(text, text, boolean), public.auth_account_save(text, text, text, text, text) to service_role;
grant execute on function public.my_cuenta_joven() to authenticated;
grant execute on function public.postbeca_courses() to anon, authenticated;

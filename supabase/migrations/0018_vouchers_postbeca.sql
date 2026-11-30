-- PlacetaEDU · voucher de 30 dias: quien aprueba algo con PostBeca sin DIP vinculado debe vincular PlacetaID en ese plazo.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0018_vouchers_postbeca.down.sql.
create table public.postbeca_vouchers (
  enrollment_id uuid primary key references public.enrollments (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  codigo text not null unique default 'PB-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 days',
  claimed_at timestamptz
);
alter table public.postbeca_vouchers enable row level security;
revoke all on public.postbeca_vouchers from public, anon, authenticated;

create function public.voucher_check(eid uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare e record; v public.postbeca_vouchers;
begin
  select en.id, en.user_id, c.title into e from public.enrollments en join public.courses c on c.id = en.course_id
    join public.course_funds f on f.course_id = c.id
   where en.id = eid and en.status in ('active', 'completed') and not exists (select 1 from public.placetaid_links l where l.user_id = en.user_id);
  if e.id is null or (select m.aprobados from public.module_progress(eid) m) = 0 then return; end if;
  insert into public.postbeca_vouchers (enrollment_id, user_id) values (eid, e.user_id) on conflict do nothing returning * into v;
  if v.enrollment_id is null then return; end if;
  insert into public.notifications (user_id, kind, title, body, data) values (e.user_id, 'system', 'Tienes una PostBeca por reclamar',
    'Voucher ' || v.codigo || ' de «' || e.title || '». Antes del ' || to_char(v.expires_at at time zone 'Europe/Madrid', 'DD/MM/YYYY HH24:MI')
    || ': entra en «PostBeca», vincula tu PlacetaID y elige tu cuenta.', jsonb_build_object('voucher', v.codigo));
end $$;
create function public.on_voucher_progress() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'activity_progress' then
    perform public.voucher_check(e.id) from public.enrollments e join public.activities a on a.course_id = e.course_id where a.id = new.activity_id and e.user_id = new.user_id;
  elsif tg_table_name = 'exam_attempts' then
    perform public.voucher_check(e.id) from public.enrollments e join public.exams x on x.course_id = e.course_id where x.id = new.exam_id and e.user_id = new.user_id;
  elsif tg_table_name = 'cisco_passed' then
    perform public.voucher_check(new.enrollment_id);
  else
    perform public.voucher_check(e.id) from public.enrollments e where e.course_id = new.course_id;
  end if;
  return null;
end $$;
create trigger voucher_actividad after insert or update on public.activity_progress for each row execute function public.on_voucher_progress();
create trigger voucher_examen after insert or update on public.exam_attempts for each row execute function public.on_voucher_progress();
create trigger voucher_cisco after insert on public.cisco_passed for each row execute function public.on_voucher_progress();
create trigger voucher_fondo after insert or update on public.course_funds for each row execute function public.on_voucher_progress();

-- Vincular PlacetaID a tiempo reclama los vouchers vigentes.
create function public.on_voucher_claim() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.postbeca_vouchers set claimed_at = now() where user_id = new.user_id and claimed_at is null and expires_at > now();
  return null;
end $$;
create trigger voucher_reclamo after insert on public.placetaid_links for each row execute function public.on_voucher_claim();
-- Un voucher caducado sin reclamar impide asignar esa beca.
create function public.on_voucher_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = new.enrollment_id and v.claimed_at is null and v.expires_at <= now()) then
    raise exception 'El voucher de esta beca ha caducado' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger voucher_vigente before insert on public.postbeca_assigned for each row execute function public.on_voucher_guard();

create function public.my_vouchers() returns table (curso text, codigo text, caduca timestamptz, estado text)
language sql stable security definer set search_path = '' as $$
  select c.title, v.codigo, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end
    from public.postbeca_vouchers v join public.enrollments e on e.id = v.enrollment_id join public.courses c on c.id = e.course_id
   where v.user_id = auth.uid() order by v.expires_at;
$$;
create function public.admin_vouchers() returns table (enrollment_id uuid, caduca timestamptz, estado text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select v.enrollment_id, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end from public.postbeca_vouchers v;
end $$;
revoke all on function public.voucher_check(uuid), public.on_voucher_progress(), public.on_voucher_claim(), public.on_voucher_guard(), public.my_vouchers(), public.admin_vouchers() from public, anon, authenticated;
grant execute on function public.my_vouchers(), public.admin_vouchers() to authenticated;
-- Quien ya habia aprobado algo recibe su voucher ahora.
select public.voucher_check(e.id) from public.enrollments e join public.course_funds f on f.course_id = e.course_id;

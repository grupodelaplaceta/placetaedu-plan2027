-- PlacetaEDU · segundo factor propio (TOTP) para administracion y listados del panel.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0012_admin_mfa.down.sql.
create table public.mfa (
  user_id uuid primary key references public.users (id) on delete cascade,
  secret_enc text not null check (char_length(secret_enc) between 20 and 300),   -- cifrado por el servidor (AES-GCM)
  confirmed_at timestamptz,
  last_step bigint not null default 0,       -- un codigo no se puede reutilizar
  attempts int not null default 0,
  locked_until timestamptz
);
alter table public.sessions add column mfa_until timestamptz;

-- Cuenta de administracion de una sesion viva (nulo si no lo es). Uso interno.
create function public.mfa_admin_of(hash text) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from public.sessions s join public.user_roles r on r.user_id = s.user_id and r.role = 'admin'
    join public.profiles p on p.id = s.user_id and p.status = 'active'
   where s.token_hash = hash and s.expires_at > now();
$$;
create function public.auth_session_aal(hash text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return public.mfa_admin_of(hash) is not null and exists (select 1 from public.sessions where token_hash = hash and mfa_until > now());
end $$;
-- Guarda una clave nueva mientras no este confirmada. Devuelve falso si ya hay una confirmada.
create function public.auth_mfa_start(hash text, secreto text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := public.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  insert into public.mfa (user_id, secret_enc) values (uid, secreto)
  on conflict (user_id) do update set secret_enc = excluded.secret_enc, last_step = 0 where public.mfa.confirmed_at is null;
  return found;
end $$;
-- Cuenta el intento ANTES de comprobar el codigo: cinco seguidos bloquean 15 minutos.
create function public.auth_mfa_attempt(hash text) returns table (secret_enc text, last_step bigint, locked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid; m public.mfa;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := public.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  select * into m from public.mfa where user_id = uid for update;
  if not found then return; end if;
  if m.locked_until > now() then return query select null::text, 0::bigint, true; return; end if;
  update public.mfa set attempts = case when attempts >= 4 then 0 else attempts + 1 end,
         locked_until = case when attempts >= 4 then now() + interval '15 minutes' end where user_id = uid;
  return query select m.secret_enc, m.last_step, false;
end $$;
create function public.auth_mfa_success(hash text, step bigint) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := public.mfa_admin_of(hash);
  if uid is null then return false; end if;
  update public.mfa set last_step = step, attempts = 0, locked_until = null, confirmed_at = coalesce(confirmed_at, now()) where user_id = uid and last_step < step;
  if not found then return false; end if;
  update public.sessions set mfa_until = now() + interval '1 hour' where token_hash = hash;
  insert into public.audit_log (actor_id, action, entity, entity_id) values (uid, 'mfa.verified', 'user', uid::text);
  return true;
end $$;

-- Listados del panel (exigen administracion con segundo factor)
create function public.admin_users() returns table (id uuid, name text, email text, status text, roles text[], created_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select p.id, p.display_name, p.email, p.status, array(select r.role::text from public.user_roles r where r.user_id = p.id order by 1), p.created_at
    from public.profiles p order by p.created_at desc limit 500;
end $$;
create function public.admin_enrollments() returns table (id uuid, student text, email text, course text, status text, passed boolean, certificate_id uuid, code text, revoked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_admin();
  return query select e.id, p.display_name, p.email, c.title, e.status::text, coalesce(g.passed, false), ce.id, ce.verification_code, ce.revoked_at is not null
    from public.enrollments e join public.profiles p on p.id = e.user_id join public.courses c on c.id = e.course_id
    left join public.certificates ce on ce.enrollment_id = e.id left join lateral public.grade_of(e.id) g on true
   order by e.created_at desc limit 500;
end $$;

alter table public.mfa enable row level security;
revoke all on public.mfa from public, anon, authenticated;
revoke all on function public.mfa_admin_of(text), public.auth_session_aal(text), public.auth_mfa_start(text, text), public.auth_mfa_attempt(text), public.auth_mfa_success(text, bigint),
  public.admin_users(), public.admin_enrollments() from public, anon, authenticated;
grant execute on function public.auth_session_aal(text), public.auth_mfa_start(text, text), public.auth_mfa_attempt(text), public.auth_mfa_success(text, bigint) to service_role;
grant execute on function public.admin_users(), public.admin_enrollments() to authenticated;

-- PlacetaEDU · acceso propio sin Supabase Auth. ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0011_acceso_propio.down.sql.
-- Las cuentas viven en public.users. El servidor identifica a la persona (Google) y firma un token corto con "sub" = users.id,
-- por lo que auth.uid() y las politicas RLS existentes siguen valiendo. auth.users deja de usarse.
create table public.users (
  id uuid primary key default gen_random_uuid(),
  google_sub text unique check (char_length(google_sub) between 1 and 255),
  email text,
  name text check (char_length(name) <= 120),
  created_at timestamptz not null default now(),
  last_login_at timestamptz
);
create unique index users_email_unico on public.users (lower(email)) where google_sub is null and email is not null;
create table public.sessions (
  token_hash text primary key check (token_hash ~ '^[0-9a-f]{64}$'),   -- SHA-256: el token real solo esta en la cookie
  user_id uuid not null references public.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index on public.sessions (user_id);

insert into public.users (id, email) select id, email from auth.users;
do $$
declare r record;
begin
  for r in select c.conname, c.conrelid::regclass as tabla, pg_get_constraintdef(c.oid) as def
             from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace
            where c.contype = 'f' and c.confrelid = 'auth.users'::regclass and n.nspname = 'public'
  loop
    execute format('alter table %s drop constraint %I', r.tabla, r.conname);
    execute format('alter table %s add constraint %I %s', r.tabla, r.conname, replace(r.def, 'REFERENCES auth.users', 'REFERENCES public.users'));
  end loop;
end $$;

drop trigger on_auth_user_created on auth.users;
create function public.handle_new_account() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name, email)
  values (new.id, left(coalesce(nullif(trim(new.name), ''), nullif(split_part(new.email, '@', 1), ''), 'Estudiante'), 120), new.email);
  insert into public.user_roles (user_id, role) values (new.id, 'student');
  return new;
end $$;
create trigger on_account_created after insert on public.users for each row execute function public.handle_new_account();

-- Solo el servidor. El correo debe llegar ya verificado por el proveedor.
create function public.auth_google_login(sub text, mail text, nombre text, hash text, horas int) returns uuid
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if coalesce(sub, '') = '' or coalesce(mail, '') = '' or horas not between 1 and 720 then raise exception 'Parametros no validos' using errcode = 'P0001'; end if;
  update public.users u set email = mail, last_login_at = now() where u.google_sub = sub returning u.id into uid;
  if uid is null then   -- cuenta anterior sin proveedor: se enlaza por correo una sola vez
    update public.users u set google_sub = sub, last_login_at = now() where u.google_sub is null and lower(u.email) = lower(mail) returning u.id into uid;
  end if;
  if uid is null then
    insert into public.users (google_sub, email, name, last_login_at) values (sub, mail, left(nombre, 120), now())
    on conflict (google_sub) do update set last_login_at = now() returning id into uid;
  end if;
  update public.profiles set email = mail where id = uid;
  delete from public.sessions where expires_at <= now();
  insert into public.sessions (token_hash, user_id, expires_at) values (hash, uid, now() + make_interval(hours => horas));
  return uid;
end $$;
create function public.auth_session(hash text) returns table (user_id uuid, email text, name text)
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select u.id, u.email, p.display_name from public.sessions s join public.users u on u.id = s.user_id join public.profiles p on p.id = u.id
    where s.token_hash = hash and s.expires_at > now();
end $$;
create function public.auth_logout(hash text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  delete from public.sessions where token_hash = hash;
end $$;

-- Ningun cliente lee ni escribe cuentas o sesiones.
alter table public.users enable row level security;
alter table public.sessions enable row level security;
revoke all on public.users, public.sessions from public, anon, authenticated;
revoke all on function public.handle_new_account(), public.auth_google_login(text, text, text, text, int), public.auth_session(text), public.auth_logout(text) from public, anon, authenticated;
grant execute on function public.auth_google_login(text, text, text, text, int), public.auth_session(text), public.auth_logout(text) to service_role;

-- Registro: datos que la persona facilita la primera vez. Tabla aparte: solo la ven ella y administracion.
-- El DIP (profiles.dip) no se pide aqui: se vinculara mas adelante tras verificarlo con PlacetaID.
create table public.registrations (
  user_id uuid primary key references public.users (id) on delete cascade,
  first_name text not null check (char_length(first_name) between 1 and 60),
  last_name text not null check (char_length(last_name) between 1 and 59),
  birth_date date not null,
  terms_accepted_at timestamptz not null default now()
);
create function public.complete_registration(nombre text, apellidos text, nacimiento date, acepta boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); n text := regexp_replace(trim(coalesce(nombre, '')), '\s+', ' ', 'g'); a text := regexp_replace(trim(coalesce(apellidos, '')), '\s+', ' ', 'g');
begin
  if uid is null or not exists (select 1 from public.users where id = uid) then raise exception 'No autenticado' using errcode = '28000'; end if;
  if char_length(n) not between 1 and 60 or char_length(a) not between 1 and 59 or (n || a) ~ '[<>[:cntrl:]]' then raise exception 'Revisa el nombre y los apellidos' using errcode = 'P0001'; end if;
  if nacimiento is null or nacimiento < date '1900-01-01' or nacimiento > current_date then raise exception 'Revisa la fecha de nacimiento' using errcode = 'P0001'; end if;
  -- Menores de 14 anos: requieren consentimiento de quien ejerce la tutela, que aun no esta implementado (revision legal pendiente).
  if nacimiento > (current_date - interval '14 years')::date then raise exception 'Todavía no podemos registrar a menores de 14 años' using errcode = 'P0001'; end if;
  if acepta is not true then raise exception 'Debes aceptar las condiciones y la política de privacidad' using errcode = 'P0001'; end if;
  insert into public.registrations (user_id, first_name, last_name, birth_date) values (uid, n, a, nacimiento) on conflict do nothing;
  if not found then raise exception 'Ya estás registrado' using errcode = 'P0001'; end if;
  update public.profiles set display_name = n || ' ' || a where id = uid;
end $$;
create function public.require_registration() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.user_id = auth.uid() and not exists (select 1 from public.registrations where user_id = new.user_id) then
    raise exception 'Completa tu registro antes de apuntarte' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger enrollment_registration before insert on public.enrollments for each row execute function public.require_registration();
alter table public.registrations enable row level security;
revoke all on public.registrations from public, anon, authenticated;
grant select on public.registrations to authenticated;
create policy registrations_select on public.registrations for select to authenticated using (user_id = auth.uid() or public.has_role('admin'));
revoke all on function public.complete_registration(text, text, date, boolean), public.require_registration() from public, anon, authenticated;
grant execute on function public.complete_registration(text, text, date, boolean) to authenticated;

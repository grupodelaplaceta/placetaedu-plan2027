-- Reversion de 0011. Se detiene si hay cuentas creadas despues (no existen en auth.users): exportarlas o decidir antes que hacer.
do $$
declare r record;
begin
  if exists (select 1 from public.users u where not exists (select 1 from auth.users a where a.id = u.id)) then
    raise exception 'Hay cuentas sin equivalente en auth.users: no se revierte';
  end if;
  for r in select c.conname, c.conrelid::regclass as tabla, pg_get_constraintdef(c.oid) as def
             from pg_constraint c where c.contype = 'f' and c.confrelid = 'public.users'::regclass and c.conrelid not in ('public.sessions'::regclass, 'public.registrations'::regclass)
  loop
    execute format('alter table %s drop constraint %I', r.tabla, r.conname);
    execute format('alter table %s add constraint %I %s', r.tabla, r.conname, regexp_replace(r.def, 'REFERENCES (public\.)?users', 'REFERENCES auth.users'));
  end loop;
end $$;
drop trigger enrollment_registration on public.enrollments;
drop table public.registrations;
drop function public.require_registration(), public.complete_registration(text, text, date, boolean);
drop function public.auth_google_login(text, text, text, text, int), public.auth_session(text), public.auth_logout(text);
drop table public.sessions;
drop table public.users;
drop function public.handle_new_account();
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- Reversion de 0012. Se pierden las claves del segundo factor.
drop function public.admin_users(), public.admin_enrollments(), public.auth_session_aal(text), public.auth_mfa_start(text, text), public.auth_mfa_attempt(text), public.auth_mfa_success(text, bigint), public.mfa_admin_of(text);
alter table public.sessions drop column mfa_until;
drop table public.mfa;

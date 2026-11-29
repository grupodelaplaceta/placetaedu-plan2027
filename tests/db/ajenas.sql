-- Simula las otras aplicaciones de la base compartida (datos ficticios).
create role authenticator noinherit nologin;
create table public.profiles (id int primary key, dato text); insert into public.profiles values (1, 'ajeno');
create table public.audit_log (id int primary key); insert into public.audit_log values (1);
create table public.banks (id int primary key); alter table public.banks enable row level security;

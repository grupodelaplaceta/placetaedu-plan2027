-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0015 (fondo de cada curso) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.postbecas') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.course_funds') is not null then raise exception 'La actualizacion 0015 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · fondo PostBecas (y su importe habitual) de cada curso de Placeta Joven.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0015_fondos_curso.down.sql.
create table placetaedu.course_funds (
  course_id uuid primary key references placetaedu.courses (id) on delete cascade,
  fondo uuid not null,                                   -- identificador del fondo en Placeta One
  importe numeric(12,2) check (importe > 0),             -- importe propuesto al pagar; opcional
  updated_at timestamptz not null default now()
);
alter table placetaedu.course_funds enable row level security;
revoke all on placetaedu.course_funds from public, anon, edu_user;

-- fondo nulo: quita el fondo del curso.
create function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if not exists (select 1 from placetaedu.courses where id = cid and audience = 'placeta_joven') then raise exception 'Solo los cursos de Placeta Joven tienen fondo' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
create function placetaedu.admin_course_funds() returns table (course_id uuid, fondo uuid, importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select f.course_id, f.fondo, f.importe from placetaedu.course_funds f;
end $$;
revoke all on function placetaedu.admin_set_course_fund(uuid, uuid, numeric), placetaedu.admin_course_funds() from public, anon, edu_user;
grant execute on function placetaedu.admin_set_course_fund(uuid, uuid, numeric), placetaedu.admin_course_funds() to edu_user;

drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.grade_of(e.id) g left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;

revoke execute on function placetaedu.postbeca_list(text) from edu_user;
commit;

-- PlacetaEDU · convocatorias (plazas, plazo y PostBeca por edicion), laboratorio corregido
-- automaticamente (LAB-EXC-01) y retirada de los cursos anteriores (se ARCHIVAN, no se borran: matriculas,
-- notas y certificados se conservan).
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI). Sin aplicar ni probar en Supabase.
-- Reversion: 0028_curso_excel.down.sql. El curso base, sus contenidos y la primera convocatoria llegan con las semillas.

-- 1. Convocatorias. Un curso base (en borrador, con el contenido) se publica por convocatorias: cada una es una copia
-- del curso con su codigo, sus plazas, su fecha limite de inscripcion y su propio fondo de PostBeca (course_funds).
-- Asi cada edicion tiene matriculas, notas, pagos y certificados separados: el certificado lleva la convocatoria en el titulo.
alter table public.courses add column max_seats int check (max_seats > 0),
  add column convocatoria_de uuid references public.courses (id) on delete restrict,
  add column convocatoria text check (convocatoria ~ '^[0-9A-Za-z-]{1,20}$'),
  add column inscripcion_hasta timestamptz,
  add column postbeca_prevista numeric(12,2) check (postbeca_prevista > 0 and postbeca_prevista <= 300),
  add constraint courses_convocatoria check ((convocatoria_de is null) = (convocatoria is null));
create unique index courses_convocatoria_unica on public.courses (convocatoria_de, lower(convocatoria)) where convocatoria_de is not null;

create or replace function public.enroll_open_course(cid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid; c public.courses; ocupadas int;
begin
  if auth.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into c from public.courses where id = cid for update;   -- serializa las altas del mismo curso
  if not found then return null; end if;
  if not exists (select 1 from public.enrollments where course_id = cid and user_id = auth.uid()) then
    if c.inscripcion_hasta is not null and c.inscripcion_hasta < now() then raise exception 'La inscripcion de esta convocatoria esta cerrada' using errcode = 'P0001'; end if;
    if c.max_seats is not null then
      select count(*) into ocupadas from public.enrollments where course_id = cid and status in ('pending_payment', 'active', 'completed');
      if ocupadas >= c.max_seats then raise exception 'Convocatoria completa: no quedan plazas' using errcode = 'P0001'; end if;
    end if;
  end if;
  insert into public.enrollments (course_id, user_id, status)
  select c.id, auth.uid(), 'active'
   where (c.modality = 'open' or (c.modality = 'cisco' and c.convocatoria_de is not null))   -- las convocatorias con Cisco incluido tambien admiten alta directa
     and c.status = 'published'
     and (c.audience = 'public' or c.audience::text = any ((select p.programs from public.profiles p where p.id = auth.uid())::text[]))
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

-- Plazas libres de un curso publicado (para el catalogo). Nulo si no tiene limite.
create function public.course_seats(cid uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when c.max_seats is null then null else jsonb_build_object('max', c.max_seats,
    'libres', greatest(c.max_seats - (select count(*) from public.enrollments e where e.course_id = c.id and e.status in ('pending_payment', 'active', 'completed')), 0)) end
  from public.courses c where c.id = cid and c.status = 'published';
$$;
revoke all on function public.course_seats(uuid) from public;
grant execute on function public.course_seats(uuid) to authenticated;

-- Copia el curso base con modulos, unidades, cuestionarios (con su clave) y examen. Uso interno (semilla y administracion).
create function public.convocatoria_crea(base uuid, codigo text, plazas int, hasta timestamptz, postbeca numeric) returns uuid
language plpgsql security definer set search_path = '' as $$
declare b public.courses; nid uuid := gen_random_uuid(); x record; y record; nuevo uuid; mapa jsonb := '{}'::jsonb; ex uuid;
begin
  select * into b from public.courses where id = base;
  if not found or b.convocatoria_de is not null then raise exception 'Curso base no valido' using errcode = 'P0001'; end if;
  if codigo is null or codigo !~ '^[0-9A-Za-z-]{1,20}$' then raise exception 'Codigo de convocatoria no valido' using errcode = 'P0001'; end if;
  if plazas is null or plazas not between 1 and 1000 then raise exception 'Numero de plazas no valido' using errcode = 'P0001'; end if;
  insert into public.courses select (jsonb_populate_record(null::public.courses, to_jsonb(b) || jsonb_build_object(
    'id', nid, 'slug', left(b.slug, 70) || '-' || lower(codigo), 'title', left(b.title, 130) || ' · Convocatoria ' || codigo, 'status', 'published',
    'convocatoria_de', b.id, 'convocatoria', codigo, 'max_seats', plazas, 'inscripcion_hasta', hasta, 'postbeca_prevista', coalesce(postbeca, b.postbeca_prevista),
    'created_at', now(), 'announced_at', null))).*;
  for x in select * from public.modules where course_id = base loop
    nuevo := gen_random_uuid(); mapa := mapa || jsonb_build_object(x.id::text, nuevo);
    insert into public.modules select (jsonb_populate_record(null::public.modules, to_jsonb(x) || jsonb_build_object('id', nuevo, 'course_id', nid))).*;
  end loop;
  for x in select * from public.activities where course_id = base loop
    nuevo := gen_random_uuid();
    insert into public.activities select (jsonb_populate_record(null::public.activities, to_jsonb(x) || jsonb_build_object('id', nuevo, 'course_id', nid, 'module_id', mapa ->> (to_jsonb(x) ->> 'module_id')))).*;
    insert into public.quiz_questions select (jsonb_populate_record(null::public.quiz_questions, to_jsonb(q) || jsonb_build_object('id', gen_random_uuid(), 'activity_id', nuevo))).*
      from public.quiz_questions q where q.activity_id = x.id;
  end loop;
  -- claves: se enlazan por posicion dentro de cada actividad copiada
  insert into public.quiz_answer_keys select (jsonb_populate_record(null::public.quiz_answer_keys, to_jsonb(k) || jsonb_build_object('question_id', nq.id))).*
    from public.activities na join public.activities oa on oa.course_id = base and oa.position = na.position
    join public.quiz_questions oq on oq.activity_id = oa.id join public.quiz_answer_keys k on k.question_id = oq.id
    join public.quiz_questions nq on nq.activity_id = na.id and nq.position = oq.position
   where na.course_id = nid;
  select * into x from public.exams where course_id = base;   -- como mucho un examen por curso
  if found then
    ex := gen_random_uuid();
    insert into public.exams select (jsonb_populate_record(null::public.exams, to_jsonb(x) || jsonb_build_object('id', ex, 'course_id', nid))).*;
    for y in select q.*, k.correct_option_id as clave from public.exam_questions q left join public.exam_answer_keys k on k.question_id = q.id where q.exam_id = x.id loop
      nuevo := gen_random_uuid();
      insert into public.exam_questions select (jsonb_populate_record(null::public.exam_questions, (to_jsonb(y) - 'clave') || jsonb_build_object('id', nuevo, 'exam_id', ex))).*;
      if y.clave is not null then insert into public.exam_answer_keys (question_id, correct_option_id) values (nuevo, y.clave); end if;
    end loop;
  end if;
  return nid;
end $$;
revoke all on function public.convocatoria_crea(uuid, text, int, timestamptz, numeric) from public, anon, authenticated;

create function public.admin_crea_convocatoria(base uuid, codigo text, plazas int, hasta timestamptz, postbeca numeric) returns uuid
language plpgsql security definer set search_path = '' as $$
declare nid uuid;
begin
  perform public.require_admin();
  nid := public.convocatoria_crea(base, codigo, plazas, hasta, postbeca);
  perform public.write_audit('course.convocatoria', 'course', nid::text, jsonb_build_object('base', base, 'codigo', codigo, 'plazas', plazas, 'hasta', hasta, 'postbeca', postbeca));
  return nid;
end $$;

-- Cambiar plazas (nunca por debajo de las ocupadas) o la fecha limite de inscripcion de una convocatoria.
create function public.admin_ajusta_convocatoria(cid uuid, plazas int, hasta timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare ocupadas int;
begin
  perform public.require_admin();
  if not exists (select 1 from public.courses where id = cid and convocatoria_de is not null) then raise exception 'No es una convocatoria' using errcode = 'P0001'; end if;
  select count(*) into ocupadas from public.enrollments where course_id = cid and status in ('pending_payment', 'active', 'completed');
  if plazas is null or plazas not between 1 and 1000 or plazas < ocupadas then raise exception 'Plazas no validas: hay % ocupadas', ocupadas using errcode = 'P0001'; end if;
  update public.courses set max_seats = plazas, inscripcion_hasta = hasta where id = cid;
  perform public.write_audit('course.convocatoria_ajuste', 'course', cid::text, jsonb_build_object('plazas', plazas, 'hasta', hasta));
end $$;

create function public.admin_convocatorias() returns table (id uuid, base uuid, curso text, codigo text, estado text, plazas int, ocupadas int, hasta timestamptz,
  postbeca_prevista numeric, fondo uuid, importe numeric, certificados int, creada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_admin();
  return query select c.id, c.convocatoria_de, b.title, c.convocatoria, c.status::text, c.max_seats,
    (select count(*)::int from public.enrollments e where e.course_id = c.id and e.status in ('pending_payment', 'active', 'completed')),
    c.inscripcion_hasta, c.postbeca_prevista, f.fondo, f.importe, (select count(*)::int from public.certificates k where k.course_id = c.id), c.created_at
    from public.courses c join public.courses b on b.id = c.convocatoria_de left join public.course_funds f on f.course_id = c.id
   order by b.title, c.created_at;
end $$;
revoke all on function public.admin_crea_convocatoria(uuid, text, int, timestamptz, numeric), public.admin_ajusta_convocatoria(uuid, int, timestamptz), public.admin_convocatorias() from public, anon;
grant execute on function public.admin_crea_convocatoria(uuid, text, int, timestamptz, numeric), public.admin_ajusta_convocatoria(uuid, int, timestamptz), public.admin_convocatorias() to authenticated;

-- 2. Laboratorios corregidos por el servidor (content.autocorreccion): archivo .xlsx (LAB-EXC-01) o respuestas de un laboratorio interactivo (LAB-CIB-*).
create table public.lab_attempts (
  id bigint generated always as identity primary key,
  activity_id uuid not null references public.activities (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  passed boolean not null,
  detail jsonb not null default '[]'::jsonb check (jsonb_typeof(detail) = 'array'),
  file_sha256 text check (file_sha256 is null or file_sha256 ~ '^[0-9a-f]{64}$'),   -- solo entregas de archivo (.xlsx); nulo en laboratorios interactivos
  copia boolean not null default false,   -- el mismo archivo ya lo entrego otra persona: no cuenta y se revisa
  at timestamptz not null default now()
);
create index on public.lab_attempts (user_id, activity_id, at);
create index on public.lab_attempts (activity_id, file_sha256);
alter table public.lab_attempts enable row level security;
revoke all on public.lab_attempts from anon, authenticated;
grant select on public.lab_attempts to authenticated;
create policy lab_attempts_select_own on public.lab_attempts for select to authenticated
  using (user_id = auth.uid() or public.has_role('admin') or exists (select 1 from public.activities a where a.id = activity_id and public.is_course_owner(a.course_id)));

-- Comprueba que quien entrega (por el hash de su sesion) esta matriculado y que la actividad se corrige sola.
-- Devuelve el tipo de correccion (por ejemplo, LAB-EXC-01). Maximo 20 entregas en 24 horas.
create function public.lab_contexto(hash text, aid uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a public.activities; usados int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := public.session_user_id(hash);
  if uid is null then raise exception 'Sin sesion' using errcode = '28000'; end if;
  select * into a from public.activities where id = aid and kind = 'lab' and graded and content ? 'autocorreccion';
  if not found then raise exception 'Esta actividad no se corrige automaticamente' using errcode = 'P0002'; end if;
  if not exists (select 1 from public.enrollments e join public.courses c on c.id = e.course_id
                  where e.course_id = a.course_id and e.user_id = uid and e.status in ('active', 'completed') and c.status = 'published') then
    raise exception 'No estas matriculado en este curso' using errcode = '42501'; end if;
  select count(*) into usados from public.lab_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;

-- Guarda la entrega corregida por la API. Se conserva la mejor nota; con la minima, la unidad queda completada.
create function public.lab_registra(hash text, aid uuid, nota numeric, detalle jsonb, sha text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a public.activities; minimo numeric; pasa boolean; copia boolean;
begin
  perform public.lab_contexto(hash, aid);
  uid := public.session_user_id(hash);
  if nota is null or nota < 0 or nota > 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  select * into a from public.activities where id = aid;
  select coalesce(a.min_score, c.passing_grade) into minimo from public.courses c where c.id = a.course_id;
  perform pg_advisory_xact_lock(hashtextextended('lab:' || uid::text || aid::text, 0));
  copia := sha is not null and exists (select 1 from public.lab_attempts t where t.activity_id = aid and t.file_sha256 = sha and t.user_id <> uid);
  pasa := not copia and nota >= minimo;
  insert into public.lab_attempts (activity_id, user_id, score, passed, detail, file_sha256, copia) values (aid, uid, round(nota, 2), pasa, coalesce(detalle, '[]'::jsonb), sha, copia);
  if pasa then
    insert into public.activity_progress (user_id, activity_id, score) values (uid, aid, round(nota, 2))
    on conflict (user_id, activity_id) do update set score = greatest(public.activity_progress.score, excluded.score);
  end if;
  if copia then perform public.write_audit('lab.copia', 'activity', aid::text, jsonb_build_object('user', uid, 'sha256', sha)); end if;
  return jsonb_build_object('score', round(nota, 2), 'minimum', minimo, 'passed', pasa, 'copia', copia);
end $$;
revoke all on function public.lab_contexto(text, uuid), public.lab_registra(text, uuid, numeric, jsonb, text) from public, anon, authenticated;
grant execute on function public.lab_contexto(text, uuid), public.lab_registra(text, uuid, numeric, jsonb, text) to service_role;

-- 3. Retirada de los cursos anteriores del catalogo (archivados: siguen sus matriculas, notas y certificados).
update public.courses set status = 'archived'
 where owner_id is null and slug in ('fundamentos-de-redes', 'ciberseguridad-esencial', 'python-esencial', 'primeros-pasos-con-ia', 'ofimatica-para-el-dia-a-dia',
   'seguridad-digital-basica', 'introduccion-a-la-programacion', 'competencia-digital-para-el-empleo', 'primer-empleo-digital', 'marca-personal-online', 'emprendimiento-digital');

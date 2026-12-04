-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0027 (cursos con IA) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.bank_accounts_joven') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.curso_ia_usos') is not null then raise exception 'La actualizacion 0027 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · cursos nuevos con IA: la API valida el curso y esta funcion lo crea como BORRADOR de forma atomica.
-- ESTADO: pendiente de aprobacion (docs/decisions/0006), sin aplicar en Supabase; revisar y probar en PostgreSQL desechable.
-- Reversion: 0027_cursos_ia.down.sql. Solo la usa el servidor (edu_server); quien llama se identifica con el hash de su sesion.

create table placetaedu.curso_ia_usos (
  id bigint generated always as identity primary key,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  at timestamptz not null default now()
);
create index on placetaedu.curso_ia_usos (user_id, at);
alter table placetaedu.curso_ia_usos enable row level security;   -- sin politicas: solo edu_server

-- Quien puede crear cursos: administracion con segundo factor, o instructores. Devuelve su id o nulo.
create function placetaedu.curso_ia_actor(hash text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select s.user_id into uid from placetaedu.sessions s join placetaedu.profiles p on p.id = s.user_id and p.status = 'active'
   where s.token_hash = hash and s.expires_at > now();
  if uid is null then return null; end if;
  if exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'admin') then
    return case when placetaedu.auth_session_aal(hash) then uid end;
  end if;
  if exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'instructor') then return uid; end if;
  return null;
end $$;

-- Limite diario: 40 generaciones administracion, 10 instructores.
create function placetaedu.curso_ia_cuota(hash text) returns int
language plpgsql security definer set search_path = '' as $$
declare uid uuid; limite int; usados int;
begin
  uid := placetaedu.curso_ia_actor(hash);
  if uid is null then raise exception 'No autorizado' using errcode = '42501'; end if;
  limite := case when exists (select 1 from placetaedu.user_roles r where r.user_id = uid and r.role = 'admin') then 40 else 10 end;
  perform pg_advisory_xact_lock(hashtextextended('curso_ia:' || uid::text, 0));
  select count(*) into usados from placetaedu.curso_ia_usos where user_id = uid and at > now() - interval '24 hours';
  if usados >= limite then raise exception 'Has llegado al limite diario de cursos con IA (%)', limite using errcode = 'P0001'; end if;
  insert into placetaedu.curso_ia_usos (user_id) values (uid);
  return limite - usados - 1;
end $$;

-- spec: curso validado por la API (api/_lib/cursos/esquema.mjs, funcion aGuardar). Crea curso, modulos, unidades,
-- cuestionarios con clave, examen y registro de auditoria, todo en BORRADOR y a nombre de quien lo crea.
create function placetaedu.curso_ia_guarda(hash text, spec jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare uid uuid; cid uuid; mid uuid; aid uuid; qid uuid; eid uuid; m jsonb; u jsonb; q jsonb; pos int := 0; mi int := 0; qi int;
        ids text[] := array['a','b','c','d','e','f']; total numeric := 0; graded boolean;
begin
  uid := placetaedu.curso_ia_actor(hash);
  if uid is null then raise exception 'No autorizado' using errcode = '42501'; end if;
  if jsonb_typeof(spec -> 'modulos') is distinct from 'array' or jsonb_array_length(spec -> 'modulos') not between 1 and 12 then
    raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  insert into placetaedu.courses (slug, title, summary, modality, status, hours, owner_id, description, objectives, syllabus, audience)
  values (spec ->> 'slug', spec ->> 'titulo', spec ->> 'resumen', 'open', 'draft', (spec ->> 'horas')::int, uid, coalesce(spec ->> 'descripcion', ''),
          spec -> 'objetivos', spec -> 'temario', 'public') returning id into cid;
  for m in select * from jsonb_array_elements(spec -> 'modulos') loop
    insert into placetaedu.modules (course_id, position, title) values (cid, mi, m ->> 'titulo') returning id into mid;
    mi := mi + 1;
    for u in select * from jsonb_array_elements(m -> 'unidades') loop
      graded := (u ->> 'kind') in ('quiz', 'lab');
      insert into placetaedu.activities (course_id, module_id, position, kind, title, content, required, graded, weight, min_score)
      values (cid, mid, pos, (u ->> 'kind')::placetaedu.activity_kind, u ->> 'titulo',
              case when u ->> 'kind' = 'quiz' then '{}'::jsonb else jsonb_build_object('bloques', u -> 'bloques') end,
              true, graded, (u ->> 'peso')::numeric, case when graded then 60 end) returning id into aid;
      total := total + (u ->> 'peso')::numeric;
      pos := pos + 1;
      if u ->> 'kind' = 'quiz' then
        qi := 0;
        for q in select * from jsonb_array_elements(u -> 'preguntas') loop
          insert into placetaedu.quiz_questions (activity_id, position, prompt, options)
          values (aid, qi, q ->> 'p', (select jsonb_agg(jsonb_build_object('id', ids[o.i::int], 'text', o.t) order by o.i) from jsonb_array_elements_text(q -> 'o') with ordinality as o(t, i)))
          returning id into qid;
          insert into placetaedu.quiz_answer_keys (question_id, correct_option_id, explanation) values (qid, ids[(q ->> 'ok')::int + 1], coalesce(q ->> 'e', ''));
          qi := qi + 1;
        end loop;
      end if;
    end loop;
  end loop;
  if spec ? 'examen' then
    total := total + (spec -> 'examen' ->> 'peso')::numeric;
    insert into placetaedu.exams (course_id, duration_minutes, question_count, max_attempts, weight, min_score)
    values (cid, (spec -> 'examen' ->> 'minutos')::int, (spec -> 'examen' ->> 'por_intento')::int, (spec -> 'examen' ->> 'intentos')::int, (spec -> 'examen' ->> 'peso')::numeric, 60)
    returning id into eid;
    for q in select * from jsonb_array_elements(spec -> 'examen' -> 'preguntas') loop
      insert into placetaedu.exam_questions (exam_id, prompt, options)
      values (eid, q ->> 'p', (select jsonb_agg(jsonb_build_object('id', ids[o.i::int], 'text', o.t) order by o.i) from jsonb_array_elements_text(q -> 'o') with ordinality as o(t, i)))
      returning id into qid;
      insert into placetaedu.exam_answer_keys (question_id, correct_option_id) values (qid, ids[(q ->> 'ok')::int + 1]);
    end loop;
  end if;
  if total > 100.01 then raise exception 'Los pesos suman mas de 100' using errcode = 'P0001'; end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail)
  values (uid, 'course.ai_draft', 'course', cid::text, jsonb_build_object('unidades', pos, 'origen', coalesce(spec -> 'origen', '{}'::jsonb)));
  return cid;
end $$;

revoke all on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) from public, anon, edu_user;
grant execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) to edu_server;

revoke execute on function placetaedu.curso_ia_actor(text), placetaedu.curso_ia_cuota(text), placetaedu.curso_ia_guarda(text, jsonb) from edu_user;
commit;

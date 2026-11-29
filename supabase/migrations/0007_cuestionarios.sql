-- PlacetaEDU · cuestionarios corregidos en el servidor.
-- ESTADO: propuesta probada solo en PostgreSQL desechable. Requiere revision y aprobacion humana. Reversion: 0007_cuestionarios.down.sql.
-- Las respuestas correctas nunca se entregan al navegador.
create table public.quiz_questions (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activities (id) on delete cascade,
  position int not null check (position >= 0),
  prompt text not null check (char_length(prompt) between 3 and 500),
  options jsonb not null check (jsonb_typeof(options) = 'array'),     -- [{"id":"a","text":"..."}]
  unique (activity_id, position)
);
create table public.quiz_answer_keys (                                  -- NUNCA accesible desde el cliente
  question_id uuid primary key references public.quiz_questions (id) on delete cascade,
  correct_option_id text not null,
  explanation text not null default '' check (char_length(explanation) <= 600)
);
create table public.quiz_attempts (
  id bigint generated always as identity primary key,
  activity_id uuid not null references public.activities (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  score numeric(5,2) not null check (score between 0 and 100),
  passed boolean not null,
  at timestamptz not null default now()
);
create index on public.quiz_attempts (user_id, activity_id, at);

create function public.quiz_activity(aid uuid) returns public.activities
language plpgsql stable security definer set search_path = '' as $$
declare a public.activities;
begin
  select * into a from public.activities where id = aid and kind = 'quiz';
  if not found or auth.uid() is null or not public.is_active_user() or not public.is_enrolled(a.course_id) then
    raise exception 'Cuestionario no disponible' using errcode = 'P0002'; end if;
  if (a.opens_at is not null and now() < a.opens_at) or (a.closes_at is not null and now() > a.closes_at) then
    raise exception 'Fuera de plazo' using errcode = 'P0001'; end if;
  return a;
end $$;

create function public.quiz_get(aid uuid) returns table (question_id uuid, prompt text, options jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.quiz_activity(aid);
  return query select q.id, q.prompt, q.options from public.quiz_questions q where q.activity_id = aid order by q.position;
end $$;

-- answers: {"<id de pregunta>": "<id de opcion>"}. Maximo 5 intentos en 24 horas. Se conserva la mejor nota.
-- La explicacion solo se devuelve de las preguntas acertadas, o de todas al aprobar.
create function public.quiz_submit(aid uuid, answers jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a public.activities; total int; ok int; nota numeric; minimo numeric; pasa boolean; usados int; detalle jsonb;
begin
  a := public.quiz_activity(aid);
  if answers is null or jsonb_typeof(answers) <> 'object' then raise exception 'Respuestas no validas' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || aid::text, 0));
  select count(*) into usados from public.quiz_attempts where user_id = auth.uid() and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 5 then raise exception 'Has agotado los 5 intentos de hoy. Repasa y vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  select count(*), count(*) filter (where answers ->> q.id::text = k.correct_option_id) into total, ok
    from public.quiz_questions q join public.quiz_answer_keys k on k.question_id = q.id where q.activity_id = aid;
  if total = 0 then raise exception 'El cuestionario no tiene preguntas' using errcode = 'P0001'; end if;
  if exists (select 1 from public.quiz_questions q where q.activity_id = aid and not answers ? q.id::text) then
    raise exception 'Responde todas las preguntas' using errcode = 'P0001'; end if;
  nota := round(100.0 * ok / total, 2);
  select coalesce(a.min_score, c.passing_grade) into minimo from public.courses c where c.id = a.course_id;
  pasa := nota >= minimo;
  insert into public.quiz_attempts (activity_id, user_id, score, passed) values (aid, auth.uid(), nota, pasa);
  if pasa then
    insert into public.activity_progress (user_id, activity_id, score) values (auth.uid(), aid, nota)
    on conflict (user_id, activity_id) do update set score = greatest(public.activity_progress.score, excluded.score);
  end if;
  select jsonb_agg(jsonb_build_object('question_id', q.id, 'correct', answers ->> q.id::text = k.correct_option_id,
           'explanation', case when pasa or answers ->> q.id::text = k.correct_option_id then k.explanation end) order by q.position) into detalle
    from public.quiz_questions q join public.quiz_answer_keys k on k.question_id = q.id where q.activity_id = aid;
  return jsonb_build_object('score', nota, 'minimum', minimo, 'passed', pasa, 'attempts_left', 4 - usados, 'results', detalle);
end $$;

-- Marcar como hecha a mano solo vale para unidades que no se evaluan: un cuestionario se completa aprobandolo.
create function public.is_self_completable(aid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.activities where id = aid and kind <> 'quiz' and not graded);
$$;
create policy progress_self_only on public.activity_progress as restrictive for insert to authenticated
  with check (public.is_self_completable(activity_id));

revoke all on public.quiz_questions, public.quiz_answer_keys, public.quiz_attempts from anon, authenticated;
revoke all on function public.quiz_activity(uuid), public.quiz_get(uuid), public.quiz_submit(uuid, jsonb), public.is_self_completable(uuid) from public, anon, authenticated;
grant execute on function public.quiz_get(uuid), public.quiz_submit(uuid, jsonb), public.is_self_completable(uuid) to authenticated;
grant select on public.quiz_attempts to authenticated;
alter table public.quiz_questions enable row level security;
alter table public.quiz_answer_keys enable row level security;
alter table public.quiz_attempts enable row level security;
create policy quiz_attempts_select_own on public.quiz_attempts for select to authenticated using (user_id = auth.uid());

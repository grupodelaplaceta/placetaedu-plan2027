-- Reversion de 0007_cuestionarios.sql. DESTRUCTIVA (se pierden preguntas e intentos): copia previa y aprobacion humana.
drop policy if exists progress_self_only on public.activity_progress;
drop function if exists public.is_self_completable(uuid), public.quiz_submit(uuid, jsonb), public.quiz_get(uuid), public.quiz_activity(uuid);
drop table if exists public.quiz_attempts, public.quiz_answer_keys, public.quiz_questions;

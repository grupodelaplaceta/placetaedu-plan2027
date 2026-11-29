-- Reversion de 0009_editor_examenes.sql (los examenes creados se conservan).
drop function if exists public.save_exam(uuid, int, int, int, numeric, jsonb);

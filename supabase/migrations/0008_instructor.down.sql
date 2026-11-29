-- Reversion de 0008_instructor.sql. exam_finish conserva la correccion (la version anterior no funcionaba).
drop function if exists public.create_group(uuid, text, int), public.instructor_roster();

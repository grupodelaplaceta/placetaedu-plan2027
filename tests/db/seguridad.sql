-- Pruebas de autorizacion contra una base PostgreSQL desechable. Cada bloque falla con una excepcion si algo no se cumple.
create function public.t_como(uid uuid, extra jsonb default '{}') returns void language sql as $$
  select set_config('request.jwt.claims', (jsonb_build_object('sub', uid, 'role', 'authenticated') || extra)::text, false) $$;
create function public.t_falla(q text) returns boolean language plpgsql as $$
begin execute q; return false; exception when others then return true; end $$;
grant execute on function public.t_como(uuid, jsonb), public.t_falla(text) to authenticated, anon;
create function public.t_ok(c boolean, m text) returns void language plpgsql as $$
begin if c is not true then raise exception 'FALLA: %', m; end if; raise notice 'ok: %', m; end $$;
grant execute on function public.t_ok(boolean, text) to authenticated, anon;

insert into public.users (id, email) values ('00000000-0000-0000-0000-00000000000a', 'alumna@ejemplo.org'),
  ('00000000-0000-0000-0000-00000000000b', 'profe@ejemplo.org'), ('00000000-0000-0000-0000-00000000000c', 'baja@ejemplo.org');
insert into public.user_roles values ('00000000-0000-0000-0000-00000000000b', 'instructor');
insert into public.registrations (user_id, first_name, last_name, birth_date) select id, 'Persona', 'De Prueba', date '2000-01-01' from public.users;
update public.profiles set status = 'suspended' where id = '00000000-0000-0000-0000-00000000000c';
insert into public.courses (id, slug, title, summary, modality, status, owner_id) values
  ('10000000-0000-0000-0000-000000000001', 'curso-prueba', 'Curso de prueba', 's', 'open', 'published', '00000000-0000-0000-0000-00000000000b'),
  ('10000000-0000-0000-0000-000000000002', 'curso-ajeno', 'Curso ajeno', 's', 'cisco', 'published', null),
  ('10000000-0000-0000-0000-000000000003', 'sin-notas', 'Sin evaluables', 's', 'open', 'published', null);
-- Los cursos retirados del catalogo (0028) siguen sirviendo como datos de prueba: se vuelven a publicar solo aqui.
update public.courses set status = 'published' where status = 'archived' and owner_id is null;
insert into public.activities (id, course_id, position, kind, title, graded, weight, min_score) values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 0, 'quiz', 'Test', true, 50, 40),
  ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', 1, 'lab', 'Lab', true, 50, null),
  ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 2, 'theory', 'Teoria', false, 0, null);
insert into public.groups (id, course_id, instructor_id, center_name, code_hash, donation_cents_per_student) values
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000b', 'Centro', 'x', 300);

set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(enroll_open_course('10000000-0000-0000-0000-000000000001') is not null, 'una estudiante se apunta a un curso abierto');
select t_ok(t_falla($q$insert into activity_progress (user_id, activity_id, score) values (auth.uid(), '20000000-0000-0000-0000-000000000001', 100)$q$), 'la estudiante no puede ponerse nota al insertar');
insert into activity_progress (user_id, activity_id) values (auth.uid(), '20000000-0000-0000-0000-000000000003');
select t_ok(true, 'la estudiante puede marcar una unidad como hecha');
select t_ok(t_falla($q$update activity_progress set score = 100 where user_id = auth.uid()$q$), 'la estudiante no puede cambiar su nota');
select t_ok(t_falla($q$select set_activity_score((select id from enrollments limit 1), '20000000-0000-0000-0000-000000000001', 100)$q$), 'la estudiante no puede calificar');
select t_ok(t_falla('select * from exam_answer_keys'), 'las claves del examen no son legibles');

select t_como('00000000-0000-0000-0000-00000000000b');
select t_ok(t_falla($q$select donation_cents_per_student from groups$q$), 'el instructor no ve la aportacion interna');
select t_ok((select count(*) from (select center_name from groups) g) = 1, 'el instructor ve su grupo');
select t_ok(t_falla($q$update groups set donation_cents_per_student = 0$q$), 'el instructor no cambia la aportacion');
select t_ok(t_falla($q$update groups set course_id = '10000000-0000-0000-0000-000000000002'$q$), 'el instructor no puede mover su grupo a un curso ajeno');
select t_ok(t_falla('select * from admin_groups()'), 'el instructor no usa la vista de administracion');
select set_activity_score((select id from enrollments where user_id = '00000000-0000-0000-0000-00000000000a'), '20000000-0000-0000-0000-000000000001', 30);
select set_activity_score((select id from enrollments where user_id = '00000000-0000-0000-0000-00000000000a'), '20000000-0000-0000-0000-000000000002', 100);
select t_ok((select not passed and average = 65 from course_grade((select id from enrollments where user_id = '00000000-0000-0000-0000-00000000000a'))), 'la nota minima por actividad impide aprobar aunque la media llegue');

select t_como('00000000-0000-0000-0000-00000000000c');
select t_ok(t_falla($q$select enroll_open_course('10000000-0000-0000-0000-000000000001')$q$), 'una cuenta suspendida no puede matricularse');

select t_como('00000000-0000-0000-0000-00000000000a');
select enroll_open_course('10000000-0000-0000-0000-000000000003');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select t_ok(t_falla($q$select issue_certificate((select id from enrollments where course_id = '10000000-0000-0000-0000-000000000003'))$q$), 'no se emite certificado de un curso sin nada evaluado');
select set_config('request.jwt.claims', '', false);

insert into public.exams (id, course_id, duration_minutes, question_count, weight) values ('40000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 10, 1, 50);
insert into public.exam_questions (id, exam_id, prompt, options) values ('50000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', 'p', '[{"id":"a","text":"a"}]');
insert into public.exam_answer_keys values ('50000000-0000-0000-0000-000000000001', 'a');
insert into public.exam_attempts (id, exam_id, user_id, started_at, deadline_at, question_order) values ('60000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-00000000000a', now() - interval '1 hour', now() - interval '50 minutes', '{50000000-0000-0000-0000-000000000001}');
insert into public.exam_answers values ('60000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', 'a', now() - interval '55 minutes');
update public.exam_attempts set status = 'expired' where id = '60000000-0000-0000-0000-000000000001';
select t_ok((select score = 100 from exam_attempts where id = '60000000-0000-0000-0000-000000000001'), 'un intento caducado puntua lo respondido a tiempo');

set role anon; select set_config('request.jwt.claims', '', false);
select t_ok((select count(*) = 0 from verify_certificate('PEDU-2026-000000')), 'un codigo inexistente no devuelve nada');
select t_ok(t_falla('select * from profiles'), 'anon no lee perfiles');
reset role;

-- Cuestionarios corregidos en servidor (curso real de la semilla de contenidos)
set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select enroll_open_course((select id from courses where slug = 'seguridad-digital-basica'));
create temp table quiz as select a.id from activities a join courses c on c.id = a.course_id where c.slug = 'seguridad-digital-basica' and a.kind = 'quiz' order by a.position limit 1;
select t_ok((select count(*) = 4 from quiz_get((select id from quiz))), 'el cuestionario entrega sus preguntas');
select t_ok(t_falla('select * from quiz_answer_keys'), 'las claves del cuestionario no son legibles');
select t_ok(t_falla($q$insert into activity_progress (user_id, activity_id) values (auth.uid(), (select id from quiz))$q$), 'un cuestionario no se marca como hecho a mano');
select t_ok(t_falla($q$select quiz_submit((select id from quiz), '{}')$q$), 'hay que responder todo');
create temp table mal as select jsonb_object_agg(question_id, 'z') r from quiz_get((select id from quiz));
select t_ok((select not (x ->> 'passed')::boolean and x -> 'results' -> 0 ->> 'explanation' is null from (select quiz_submit((select id from quiz), (select r from mal)) x) s), 'suspender no revela la explicacion');
select t_ok(not exists (select 1 from activity_progress where activity_id = (select id from quiz)), 'suspender no completa la unidad');
reset role;
create temp table bien as select jsonb_object_agg(q.id, k.correct_option_id) r from quiz_questions q join quiz_answer_keys k on k.question_id = q.id where q.activity_id = (select id from quiz);
grant select on bien to authenticated;
set role authenticated;
select t_ok((quiz_submit((select id from quiz), (select r from bien)) ->> 'score')::numeric = 100, 'acertar todo puntua 100');
select t_ok((select score = 100 from activity_progress where activity_id = (select id from quiz)), 'aprobar guarda la nota');
select quiz_submit((select id from quiz), (select r from mal)) from generate_series(1, 3);
select t_ok((select score = 100 from activity_progress where activity_id = (select id from quiz)), 'se conserva la mejor nota');
select t_ok(t_falla($q$select quiz_submit((select id from quiz), (select r from bien))$q$), 'maximo 5 intentos al dia');
select t_como('00000000-0000-0000-0000-00000000000c');
select t_ok(t_falla($q$select * from quiz_get((select id from quiz))$q$), 'sin matricula o suspendida no hay cuestionario');
reset role;

-- Panel de instructor y examen de principio a fin
set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(t_falla('select * from instructor_roster()'), 'una estudiante no ve listados de alumnado');
select t_ok(t_falla($q$select create_group('10000000-0000-0000-0000-000000000001', 'Centro X')$q$), 'una estudiante no crea grupos');
select t_como('00000000-0000-0000-0000-00000000000b');
select t_ok((select count(*) = 1 and bool_and(can_grade) from instructor_roster()), 'el instructor ve solo el alumnado de sus cursos');
select t_ok(t_falla($q$select create_group('10000000-0000-0000-0000-000000000002', 'Centro X')$q$), 'no crea grupos en cursos ajenos');
create temp table codigo as select create_group('10000000-0000-0000-0000-000000000001', 'Centro X', 5) c;
reset role; grant select on codigo to authenticated;
insert into public.users (id, email) values ('00000000-0000-0000-0000-00000000000d', 'nueva@ejemplo.org');
insert into public.registrations (user_id, first_name, last_name, birth_date) values ('00000000-0000-0000-0000-00000000000d', 'Persona', 'Nueva', date '2000-01-01');
insert into public.exam_questions (id, exam_id, prompt, options) values ('50000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000001', 'q', '[{"id":"a","text":"a"}]') on conflict do nothing;
insert into public.exam_answer_keys values ('50000000-0000-0000-0000-000000000002', 'a');
set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000d');
select t_ok(redeem_enrollment_code((select lower(c) from codigo)) is not null, 'el codigo generado sirve para unirse');
select t_ok(t_falla($q$select start_exam_attempt('40000000-0000-0000-0000-000000000001')$q$), 'el examen no se abre sin completar unidades');
reset role;
insert into public.activity_progress (user_id, activity_id) select '00000000-0000-0000-0000-00000000000d', id from public.activities where course_id = '10000000-0000-0000-0000-000000000001';
set role authenticated;
create temp table intento as select start_exam_attempt('40000000-0000-0000-0000-000000000001') id;
select exam_answer(id, (select question_id from exam_question(id, 1)), 'a') from intento;
select exam_log_event(id, 'tab_hidden') from intento;
select t_ok((select exam_finish(id) = 100 from intento), 'examen respondido y corregido en el servidor');
select t_ok(t_falla($q$select start_exam_attempt('40000000-0000-0000-0000-000000000001')$q$), 'sin mas intentos');
select t_como('00000000-0000-0000-0000-00000000000b');
update exam_attempts set review = 'invalid' where id = (select id from intento);
select t_ok((select review = 'invalid' from exam_attempts where id = (select id from intento)), 'el instructor revisa el intento');
reset role;

-- Editor de examenes
set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(t_falla($q$select save_exam('10000000-0000-0000-0000-000000000001', 10, 1, 1, 50, '[{"prompt":"abc","options":["a","b"],"correct":0}]')$q$), 'una estudiante no crea examenes');
select t_como('00000000-0000-0000-0000-00000000000b');
select t_ok(t_falla($q$select save_exam('10000000-0000-0000-0000-000000000002', 10, 1, 1, 50, '[{"prompt":"abc","options":["a","b"],"correct":0}]')$q$), 'no crea examenes en cursos ajenos');
select t_ok(t_falla($q$select save_exam('10000000-0000-0000-0000-000000000001', 10, 1, 1, 50, '[{"prompt":"abc","options":["a","b"],"correct":0}]')$q$), 'no sustituye un examen con intentos');
reset role;
update public.courses set owner_id = '00000000-0000-0000-0000-00000000000b' where id = '10000000-0000-0000-0000-000000000003';
set role authenticated;
select t_ok(t_falla($q$select save_exam('10000000-0000-0000-0000-000000000003', 10, 1, 1, 50, '[{"prompt":"abc","options":["a","b"],"correct":2}]')$q$), 'rechaza una respuesta fuera de rango');
select t_ok(t_falla($q$select save_exam('10000000-0000-0000-0000-000000000003', 10, 2, 1, 50, '[{"prompt":"abc","options":["a","b"],"correct":0}]')$q$), 'rechaza un banco insuficiente');
select save_exam('10000000-0000-0000-0000-000000000003', 10, 1, 1, 50, '[{"prompt":"abc","options":["no","si"],"correct":1}]');
select save_exam('10000000-0000-0000-0000-000000000003', 15, 1, 2, 50, '[{"prompt":"abc","options":["no","si"],"correct":1}]');
reset role;
select t_ok((select count(*) = 1 and bool_and(k.correct_option_id = 'b' and x.duration_minutes = 15) from exams x join exam_questions q on q.exam_id = x.id join exam_answer_keys k on k.question_id = q.id where x.course_id = '10000000-0000-0000-0000-000000000003'), 'crea y sustituye el examen con su clave');

set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok((select count(*) >= 0 from my_calendar), 'el alumnado puede consultar su calendario');
reset role;
select t_ok((select count(distinct a.course_id) >= 3 from quiz_questions q join activities a on a.id = q.activity_id), 'tres cursos con cuestionarios');

-- Correo: de punta a punta (disparadores, cola, topes y funciones del servidor)
insert into public.users (id, email) values ('00000000-0000-0000-0000-0000000000d1', 'marta@ejemplo.org'), ('00000000-0000-0000-0000-0000000000e1', 'admin@ejemplo.org');
insert into public.user_roles values ('00000000-0000-0000-0000-0000000000e1', 'admin');
insert into public.courses (id, slug, title, summary, modality, status, hours) values
  ('10000000-0000-0000-0000-0000000000a1', 'correo-notas', 'Correo y notas', 's', 'open', 'published', 10),
  ('10000000-0000-0000-0000-0000000000a2', 'correo-cisco', 'Redes de prueba', 's', 'cisco', 'published', 20);
insert into public.modules (id, course_id, position, title) values ('50000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-0000000000a1', 0, 'Modulo uno');
insert into public.activities (id, course_id, module_id, position, kind, title, graded, weight) values
  ('20000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-0000000000a1', '50000000-0000-0000-0000-000000000001', 0, 'lab', 'Practica', true, 100);
insert into public.enrollments (id, course_id, user_id, status) values
  ('60000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000d1', 'active'),
  ('60000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000d1', 'active');
delete from public.email_outbox;
insert into public.activity_progress (user_id, activity_id, score) values ('00000000-0000-0000-0000-0000000000d1', '20000000-0000-0000-0000-0000000000a1', 80);
select t_ok((select count(*) = 1 from email_outbox where template = 'notas_modulo' and priority = 2 and payload ->> 'modulo' = 'Modulo uno'), 'la nota de modulo entra en la cola');
select t_ok((select count(*) = 1 from email_outbox where template = 'nota_final' and payload ->> 'superado' = 'true'), 'la calificacion final genera un correo');
delete from email_outbox where template = 'nota_final';
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select t_ok(issue_certificate('60000000-0000-0000-0000-000000000001') is not null, 'el servidor emite el certificado');
select issue_certificate('60000000-0000-0000-0000-000000000001');
select t_ok((select count(*) = 1 from email_outbox where template = 'certificado' and priority = 1 and payload ->> 'codigo' like 'PEDU-%'), 'un solo correo de certificado aunque se pida dos veces');
select t_como('00000000-0000-0000-0000-0000000000e1', '{"aal":"aal2"}');
select staff_cisco_update('60000000-0000-0000-0000-000000000002', 'active', 'marta@ejemplo.org', 'Clase 1', null);
select t_ok((select count(*) = 1 from email_outbox where template = 'cisco_alta' and priority = 1), 'el alta Cisco entra en la cola');

set role authenticated;
select t_como('00000000-0000-0000-0000-0000000000d1');
select t_ok(t_falla('select * from claim_email_batch(10, 100, 0)'), 'un cliente no reclama correos');
select t_ok(t_falla($q$select email_set_reminders(auth.uid(), false)$q$), 'un cliente no usa la funcion de baja del servidor');
select t_ok((select count(*) = 0 from email_outbox), 'un cliente no lee la cola');
reset role;

select set_config('request.jwt.claims', '{"role":"service_role"}', false);
-- tope diario y prioridades
create temp table lote as select * from claim_email_batch(10, 2, 0);
select t_ok((select count(*) = 2 and bool_and(priority = 1) from lote), 'el tope se respeta y salen primero los urgentes');
select t_ok((select count(*) = 0 from claim_email_batch(10, 2, 0)), 'con el tope agotado no se reclama nada mas');
select email_mark((select id from lote order by id limit 1), 'sent', null);
select email_release((select id from lote order by id desc limit 1), now() + interval '6 hours');
select t_ok((select count(*) = 1 from email_outbox where status = 'queued' and attempts = 0 and not_before > now() + interval '5 hours'), 'liberar devuelve a la cola sin gastar intento');
create temp table lote2 as select * from claim_email_batch(10, 100, 0);
select t_ok((select count(*) = 1 from lote2), 'lo aplazado no sale antes de tiempo');
select email_mark((select id from lote2), 'retry', 'fallo');
select t_ok((select status = 'queued' and not_before > now() and error = 'fallo' from email_outbox where id = (select id from lote2)), 'el reintento espera');
update email_outbox set not_before = now() where status = 'queued';
select count(*) from claim_email_batch(10, 100, 0);
update email_outbox set claimed_at = now() - interval '20 minutes' where status = 'sending';
select t_ok(email_requeue_stuck() = 2, 'recupera los envios atascados');
delete from email_outbox;

-- recordatorios
update enrollments set status = 'cancelled' where user_id <> '00000000-0000-0000-0000-0000000000d1';
update enrollments set last_activity_at = now() - interval '11 days' where id = '60000000-0000-0000-0000-000000000002';
select t_ok(enqueue_inactivity_reminders(10, 3) = 1, 'genera el recordatorio por inactividad');
select t_ok(enqueue_inactivity_reminders(10, 3) = 0, 'no lo duplica');
insert into email_outbox (user_id, template, priority, status, sent_at) values ('00000000-0000-0000-0000-0000000000d1', 'certificado', 1, 'sent', now());
select t_ok((select count(*) = 0 from claim_email_batch(10, 2, 1)), 'los recordatorios respetan la reserva para urgentes');
delete from email_outbox where template = 'certificado';
update email_outbox set status = 'sent', sent_at = now() - interval '11 days';
-- vuelve a entrar y se queda inactiva otra vez: debe poder avisarse de nuevo
update enrollments set reminders_sent = 0, last_reminder_at = null, last_activity_at = now() - interval '10 days 1 hour' where id = '60000000-0000-0000-0000-000000000002';
select t_ok(enqueue_inactivity_reminders(10, 3) = 1, 'tras volver a entrar, una nueva inactividad genera otro aviso');
select email_set_reminders('00000000-0000-0000-0000-0000000000d1', false);
select t_ok((select count(*) = 0 from claim_email_batch(10, 100, 0)), 'tras darse de baja no sale el recordatorio que estaba en cola');
select t_ok((select count(*) = 1 from email_outbox where status = 'cancelled'), 'queda cancelado');
select email_set_reminders('00000000-0000-0000-0000-0000000000d1', true);
update enrollments set reminders_sent = 0, last_reminder_at = null, last_activity_at = now() - interval '12 days' where id = '60000000-0000-0000-0000-000000000002';
select t_ok(enqueue_inactivity_reminders(10, 3) = 1, 'al reactivarlos vuelve a avisar');
update enrollments set last_activity_at = now() where id = '60000000-0000-0000-0000-000000000002';
select t_ok((select count(*) = 0 from claim_email_batch(10, 100, 0)), 'si ha vuelto a entrar, el aviso pendiente no sale');

-- Acceso propio (0011)
select t_ok((select count(*) = 0 from pg_constraint where contype = 'f' and confrelid = 'auth.users'::regclass), 'ninguna tabla depende ya de auth.users');
set role authenticated;
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(t_falla('select * from users'), 'un cliente no lee las cuentas');
select t_ok(t_falla('select * from sessions'), 'un cliente no lee las sesiones');
select t_ok(t_falla($q$select auth_google_login('x', 'x@ejemplo.org', 'x', repeat('a', 64), 1)$q$), 'un cliente no abre sesiones');
select t_ok(t_falla($q$select * from auth_session(repeat('a', 64))$q$), 'un cliente no consulta sesiones');
reset role;
set role anon;
select t_ok(t_falla($q$select auth_logout(repeat('a', 64))$q$), 'anon no cierra sesiones');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
create temp table nueva as select auth_google_login('g-1', 'Google@ejemplo.org', 'Persona Nueva', repeat('a', 64), 168) as id;
select t_ok((select name = 'Persona Nueva' and user_id = (select id from nueva) from auth_session(repeat('a', 64))), 'el acceso crea cuenta, ficha y sesion');
select t_ok(auth_google_login('g-1', 'otro@ejemplo.org', 'x', repeat('b', 64), 168) = (select id from nueva), 'la misma identidad de Google es la misma cuenta');
select t_ok(auth_google_login('g-2', 'ALUMNA@ejemplo.org', 'x', repeat('c', 64), 168) = '00000000-0000-0000-0000-00000000000a', 'una cuenta anterior se enlaza por correo');
select t_ok(auth_google_login('g-3', 'alumna@ejemplo.org', 'x', repeat('d', 64), 168) <> '00000000-0000-0000-0000-00000000000a', 'una cuenta ya enlazada no se toma por correo');
select auth_logout(repeat('a', 64));
select t_ok((select count(*) = 0 from auth_session(repeat('a', 64))), 'cerrar sesion la invalida');
reset role;
select t_ok((select count(*) = 1 from user_roles where user_id = (select id from nueva) and role = 'student'), 'la cuenta nueva es estudiante');
update sessions set expires_at = now() - interval '1 second';
select t_ok((select count(*) = 0 from auth_session(repeat('b', 64))), 'una sesion caducada no vale');

-- Registro
insert into public.users (id, email) values ('00000000-0000-0000-0000-0000000000f1', 'sinregistro@ejemplo.org');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000000f1');
select t_ok(t_falla($q$select enroll_open_course('10000000-0000-0000-0000-000000000001')$q$), 'sin registro no hay matricula');
select t_ok(t_falla($q$insert into registrations values (auth.uid(), 'a', 'b', '2000-01-01')$q$), 'el registro solo pasa por la funcion del servidor');
select t_ok(t_falla($q$select complete_registration('Ana', 'Prueba', (current_date - interval '13 years')::date, true)$q$), 'rechaza menores de 14');
select t_ok(t_falla($q$select complete_registration('Ana', 'Prueba', '2000-01-01', false)$q$), 'exige aceptar las condiciones');
select t_ok(t_falla($q$select complete_registration('<b>', 'Prueba', '2000-01-01', true)$q$), 'rechaza nombres no validos');
select complete_registration('  Ana   Maria ', 'Prueba', '2000-01-01', true);
select t_ok((select display_name = 'Ana Maria Prueba' from profiles where id = auth.uid()), 'el registro fija el nombre');
select t_ok(enroll_open_course('10000000-0000-0000-0000-000000000001') is not null, 'registrada, ya puede apuntarse');
select t_ok(t_falla($q$select complete_registration('Otra', 'Persona', '2000-01-01', true)$q$), 'no se registra dos veces');
select t_ok(t_falla($q$update profiles set dip = '00000000T' where id = auth.uid()$q$), 'nadie se asigna un DIP');
select t_ok((select count(*) = 1 from registrations), 'solo ve su propio registro');
select t_como('00000000-0000-0000-0000-00000000000b');
select t_ok((select count(*) = 0 from registrations where user_id <> auth.uid()), 'el instructor no ve fechas de nacimiento');
reset role;

-- Segundo factor y panel (0012)
insert into public.sessions (token_hash, user_id, expires_at) values (repeat('e', 64), '00000000-0000-0000-0000-0000000000e1', now() + interval '1 hour'),
  (repeat('f', 64), '00000000-0000-0000-0000-00000000000a', now() + interval '1 hour');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000000e1');
select t_ok(t_falla('select * from admin_users()'), 'sin segundo factor no hay listados');
select t_ok(t_falla($q$select auth_mfa_start(repeat('e', 64), repeat('x', 40))$q$), 'un cliente no configura el segundo factor');
select t_ok(t_falla($q$select auth_mfa_success(repeat('e', 64), 5)$q$), 'un cliente no se eleva');
select t_ok(t_falla('select * from mfa'), 'las claves no se leen');
select t_como('00000000-0000-0000-0000-00000000000a', '{"aal":"aal2"}');
select t_ok(t_falla('select * from admin_enrollments()'), 'quien no administra no ve el panel aunque tenga aal2');
select t_como('00000000-0000-0000-0000-0000000000e1', '{"aal":"aal2"}');
select t_ok((select count(*) > 0 from admin_users()) and (select count(*) > 0 from admin_enrollments()), 'administracion verificada ve usuarios y matriculas');
select t_ok((select users > 0 from admin_stats), 'y el resumen');
select t_ok((select count(*) >= 0 from cisco_queue) and (select count(*) > 0 from audit_log), 'y la cola Cisco y el registro');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(t_falla($q$select auth_mfa_start(repeat('f', 64), repeat('x', 40))$q$), 'solo cuentas de administracion configuran el segundo factor');
select t_ok(not auth_session_aal(repeat('e', 64)), 'la sesion empieza sin elevar');
select t_ok(auth_mfa_start(repeat('e', 64), repeat('x', 40)), 'se guarda la clave');
select t_ok(auth_mfa_success(repeat('e', 64), 100) and auth_session_aal(repeat('e', 64)), 'un codigo correcto eleva la sesion');
select t_ok(not auth_mfa_success(repeat('e', 64), 100), 'un codigo no se reutiliza');
select t_ok(not auth_mfa_start(repeat('e', 64), repeat('y', 40)), 'una clave confirmada no se sustituye');
select count(*) from generate_series(1, 5), lateral auth_mfa_attempt(repeat('e', 64));
select auth_mfa_attempt(repeat('e', 64)) from generate_series(1, 5);
select t_ok((select locked from auth_mfa_attempt(repeat('e', 64))), 'tras cinco intentos se bloquea');
reset role;
update public.sessions set mfa_until = now() - interval '1 second';
select t_ok(not auth_session_aal(repeat('e', 64)), 'la elevacion caduca');

-- Centros adscritos e instructores (0013). a: estudiante; se crean dos instructores nuevos.
insert into public.users (id, google_sub, email, name) values
  ('00000000-0000-0000-0000-000000000131', 'g131', 'c1@ejemplo.org', 'Instructor Centro'),
  ('00000000-0000-0000-0000-000000000132', 'g132', 'c2@ejemplo.org', 'Instructora Plataforma'),
  ('00000000-0000-0000-0000-000000000133', 'g133', 'c3@ejemplo.org', 'Alumno De Centro');
insert into public.registrations (user_id, first_name, last_name, birth_date, terms_accepted_at)
  select id, 'Nombre', 'Ficticio', date '2000-01-01', now() from public.users where id::text like '%-00000000013_';
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000000e1', '{"aal":"aal2"}');
select t_ok(t_falla($q$select admin_center_instructor(gen_random_uuid(), '00000000-0000-0000-0000-000000000131', true)$q$), 'solo instructores se asignan');
select admin_grant_role('00000000-0000-0000-0000-000000000131', 'instructor');
select admin_grant_role('00000000-0000-0000-0000-000000000132', 'instructor');
select admin_create_center('Centro Adscrito Ficticio');
create temp table z as select id from admin_centers() where name = 'Centro Adscrito Ficticio';
grant select on z to authenticated;
select admin_center_instructor((select id from z), '00000000-0000-0000-0000-000000000131', true);
select admin_center_course((select id from z), (select id from courses where slug = 'introduccion-a-la-programacion'), true);
select admin_course_instructor((select id from courses where slug = 'competencia-digital-para-el-empleo'), '00000000-0000-0000-0000-000000000132', true);
select t_como('00000000-0000-0000-0000-000000000131');
select t_ok(t_falla($q$select admin_create_center('Otro')$q$), 'un instructor no crea centros');
select t_ok(t_falla('select * from center_instructors'), 'las asignaciones no se leen directamente');
select t_ok((select count(*) = 1 and bool_and(center_name = 'Centro Adscrito Ficticio') from my_teaching()), 'el instructor de centro ve solo lo de su centro');
select t_ok(t_falla($q$select create_group((select id from courses where slug = 'competencia-digital-para-el-empleo'), 'X centro', null, (select id from z))$q$), 'no crea grupos de cursos que el centro no ofrece');
select t_ok(t_falla($q$select create_group((select id from courses where slug = 'introduccion-a-la-programacion'), 'X centro')$q$), 'ni fuera de su centro');
create temp table cz as select create_group((select id from courses where slug = 'introduccion-a-la-programacion'), 'ignorado', 5, (select id from z)) c;
grant select on cz to authenticated;
select t_ok((select center_name = 'Centro Adscrito Ficticio' from groups where center_id = (select id from z)), 'el grupo lleva el nombre del centro');
select t_como('00000000-0000-0000-0000-000000000132');
select t_ok(t_falla($q$select create_group((select id from courses where slug = 'competencia-digital-para-el-empleo'), 'centro adscrito ficticio')$q$), 'nadie usa el nombre de un centro adscrito');
select t_ok(create_group((select id from courses where slug = 'competencia-digital-para-el-empleo'), 'Grupo de plataforma') like 'PE-%', 'la instructora asignada crea grupos de su curso');
select t_ok(t_falla($q$select create_group((select id from courses where slug = 'introduccion-a-la-programacion'), 'Otro', null, (select id from z))$q$), 'no usa un centro ajeno');
select t_como('00000000-0000-0000-0000-000000000133');
select redeem_enrollment_code((select c from cz));
select t_como('00000000-0000-0000-0000-000000000131');
select t_ok((select count(*) = 1 and bool_and(can_grade) from instructor_roster()), 've y califica al alumnado de su grupo');
select t_como('00000000-0000-0000-0000-0000000000e1', '{"aal":"aal2"}');
select admin_set_center_active((select id from z), false);
select t_como('00000000-0000-0000-0000-000000000131');
select t_ok((select count(*) = 0 from instructor_roster()) and (select count(*) = 0 from my_teaching()), 'con el centro desactivado pierde el acceso');
select t_ok((select count(*) = 0 from enrollments where user_id = '00000000-0000-0000-0000-000000000133'), 'y deja de ver sus matriculas');
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(t_falla($q$select redeem_enrollment_code((select c from cz))$q$), 'el codigo deja de admitir altas');
select t_como('00000000-0000-0000-0000-0000000000e1', '{"aal":"aal2"}');
select admin_set_center_active((select id from z), true);
select t_como('00000000-0000-0000-0000-00000000000a');
select t_ok(redeem_enrollment_code((select c from cz)) is not null, 'al reactivar el centro vuelve a admitirlas');
reset role;

-- PlacetaID y PostBecas (0014)
update public.sessions set mfa_until = now() + interval '1 hour' where token_hash = repeat('e', 64);
insert into public.sessions (token_hash, user_id, expires_at) values (repeat('9', 64), '00000000-0000-0000-0000-000000000133', now() + interval '1 hour');
set role authenticated;
select t_como('00000000-0000-0000-0000-000000000133');
select t_ok(t_falla('select * from placetaid_links') and t_falla('select * from bank_accounts') and t_falla('select * from postbecas'), 'vinculos, cuentas y pagos no se leen');
select t_ok(t_falla($q$select auth_placetaid_link(repeat('9', 64), '12345678A', 'x', now())$q$), 'un cliente no se asigna un DIP');
select t_ok((select not vinculado from my_placetaid()), 'sin vinculo');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(auth_placetaid_link(repeat('9', 64), '12345678A', 'cifrado', now() + interval '1 day') = 'ok', 'vincula el DIP');
select t_ok(auth_placetaid_link(repeat('9', 64), '87654321B', 'cifrado', now()) = 'otro_dip', 'no cambia de DIP');
select t_ok(auth_placetaid_link(repeat('f', 64), '12345678A', 'cifrado', now()) = 'dip_en_uso', 'un DIP, una cuenta');
select t_ok(auth_placetaid_login('12345678A', 'c', now() + interval '1 day', repeat('8', 64), 24), 'entra con PlacetaID en la cuenta vinculada');
select t_ok(not auth_placetaid_login('11111111Z', 'c', now(), repeat('7', 64), 24), 'un DIP sin vincular no entra');
select t_ok(auth_selector_set(repeat('9', 64), 'sol-1') and not auth_account_save(repeat('9', 64), 'otra', 'x', 'x') and auth_account_save(repeat('9', 64), 'sol-1', 'iban', 'PZ••01'), 'solo guarda la cuenta de su solicitud');
select t_ok(t_falla($q$select * from postbeca_list(repeat('9', 64))$q$), 'solo administracion verificada ve las PostBecas');
select t_ok((select count(*) >= 0 from postbeca_list(repeat('e', 64))), 'administracion las lista');
select t_ok(t_falla($q$select * from postbeca_claim(repeat('e', 64), gen_random_uuid(), gen_random_uuid(), 10)$q$), 'no paga sin DIP del administrador');
select auth_placetaid_link(repeat('e', 64), '99999999E', 'c', now() + interval '1 day');
reset role;
-- matricula superada en un curso de Placeta Joven sin actividades obligatorias de prueba
create temp table pj as select id from courses where slug = 'primer-empleo-digital';
insert into enrollments (course_id, user_id, status) select id, '00000000-0000-0000-0000-000000000133', 'completed' from pj;
insert into activity_progress (user_id, activity_id, score) select '00000000-0000-0000-0000-000000000133', a.id, 100 from activities a, pj where a.course_id = pj.id on conflict (user_id, activity_id) do update set score = 100;
create temp table m as select e.id from enrollments e, pj where e.course_id = pj.id and e.user_id = '00000000-0000-0000-0000-000000000133';
grant select on m to service_role;
select t_ok((select passed from grade_of((select id from m))), 'matricula de prueba superada');
set role service_role;
select t_ok(not exists (select 1 from postbeca_list(repeat('e', 64)) where enrollment_id = (select id from m)), 'sin fondo en el curso no hay nada que pagar');
reset role;
insert into course_funds (course_id, fondo, importe) select id, '40000000-0000-0000-0000-000000000001', 10 from pj;
set role service_role;
select t_ok((select not listo from postbeca_list(repeat('e', 64)) where enrollment_id = (select id from m)), 'con la cuenta general no basta en Placeta Joven');
select t_ok(auth_selector_set(repeat('9', 64), 'sol-j', true) and auth_account_save(repeat('9', 64), 'sol-j', 'iban', 'PZ••02', 'joven'), 'elige su cuenta Joven');
reset role;
set role service_role;
select t_ok((select listo and pendiente = 0 and curso_fondo = '40000000-0000-0000-0000-000000000001' and curso_importe = 10 from postbeca_list(repeat('e', 64)) where enrollment_id = (select id from m)), 'lista el fondo del curso');
select t_ok(t_falla($q$select * from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 10)$q$), 'no paga sin asignar');
select t_ok((select total = 10 and dip = '12345678A' from postbeca_assign(repeat('e', 64), (select id from m))), 'asigna lo aprobado');
select t_ok((select total = 10 from postbeca_assign(repeat('e', 64), (select id from m))), 'repetir la asignacion no suma dos veces');
select postbeca_assigned_result(repeat('e', 64), (select id from m), 'asignada', null, null, 'manual');
select t_ok((select importe = 10 and intento = 1 and dip = '12345678A' and actor_dip = '99999999E' from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 10)), 'reserva el pago');
select t_ok((select intento = 1 from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 10)), 'repetir usa el mismo intento');
select t_ok(t_falla($q$select * from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 20)$q$), 'no cambia el importe de un pago sin confirmar');
select t_ok(t_falla($q$select * from postbeca_assign(repeat('e', 64), (select id from m))$q$), 'no reasigna con un pago sin confirmar');
select postbeca_update(repeat('e', 64), (select id from m), 'rechazada', null, null, 'sin saldo');
select t_ok((select intento = 2 and importe = 10 from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 10)), 'tras un rechazo se puede repetir');
select postbeca_update(repeat('e', 64), (select id from m), 'emitida', null, gen_random_uuid(), null);
select t_ok(t_falla($q$select * from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 10)$q$), 'una PostBeca emitida no se repite');
reset role;
-- reparto por modulos: se quita lo hecho en un modulo y se sube el importe del curso
delete from activity_progress where user_id = '00000000-0000-0000-0000-000000000133' and activity_id in (select a.id from activities a, pj where a.course_id = pj.id and a.module_id = (select a2.module_id from activities a2, pj p2 where a2.course_id = p2.id and (a2.required or a2.graded) order by a2.position desc limit 1));
update course_funds set importe = 100 where course_id = (select id from pj);
select t_ok((select aprobados = total - 1 and total > 1 from module_progress((select id from m))), 'cuenta solo los modulos aprobados');
create temp table debe as select trunc(100.0 * aprobados / total, 2) as n from module_progress((select id from m));
grant select on debe to service_role;
set role service_role;
select t_ok((select total = (select n from debe) and total < 100 from postbeca_assign(repeat('e', 64), (select id from m))), 'solo asigna la parte aprobada, no el curso entero');
select postbeca_assigned_result(repeat('e', 64), (select id from m), 'asignada', null, null, 'al_asignar');
select t_ok((select pendiente = 0 and pagado = (select n from debe) and asignado = (select n from debe) from postbeca_list(repeat('e', 64)) where enrollment_id = (select id from m)), 'con autopago queda anotado como pagado');
select t_ok(t_falla($q$select * from postbeca_claim(repeat('e', 64), (select id from m), '40000000-0000-0000-0000-000000000001', 1)$q$), 'tras el autopago no se vuelve a pagar');
reset role;
-- topes: el examen final es una parte mas; propios max. 300; Cisco 200 al confirmarlo administracion
update course_funds set importe = 900 where course_id = (select id from pj);
select t_ok(postbeca_total((select id from pj)) = 300, 'un curso propio no pasa de 300');
create temp table antes as select total from module_progress((select id from m));
insert into exams (course_id, title, duration_minutes, question_count, weight) select id, 'Final de prueba', 10, 1, 10 from pj;
select t_ok((select total = (select total + 1 from antes) from module_progress((select id from m))), 'el examen final es una parte');
create temp table cc as select id from courses where modality = 'cisco' and convocatoria_de is null and not exists (select 1 from exams x where x.course_id = courses.id) limit 1;
insert into enrollments (course_id, user_id, status) select id, '00000000-0000-0000-0000-000000000133', 'active' from cc on conflict do nothing;
create temp table cm as select e.id from enrollments e, cc where e.course_id = cc.id and e.user_id = '00000000-0000-0000-0000-000000000133';
insert into course_funds (course_id, fondo) select id, '40000000-0000-0000-0000-000000000001' from cc;
select t_ok(postbeca_due((select id from cm)) = 0, 'Cisco sin confirmar no suma');
insert into cisco_passed (enrollment_id, confirmed_by) select id, '00000000-0000-0000-0000-000000000133' from cm;
select t_ok((select aprobados = 1 from module_progress((select id from cm))) and postbeca_earned((select id from cm)) = 200 and postbeca_total((select id from cc)) = 500, 'Cisco superado suma 200 sobre un maximo de 500');
update course_funds set importe = 120 where course_id = (select id from cc);
select t_ok(postbeca_total((select id from cc)) = 320, 'la parte propia va aparte de Cisco');
insert into exams (course_id, title, duration_minutes, question_count, weight) select id, 'Final propio', 10, 1, 10 from cc;
select t_ok((select aprobados = 1 and total >= 2 from module_progress((select id from cm))) and postbeca_earned((select id from cm)) = 200, 'la parte propia sin aprobar no suma');
insert into exam_attempts (exam_id, user_id, status, score, deadline_at, question_order) select x.id, '00000000-0000-0000-0000-000000000133', 'submitted', 100, now(), '{}' from exams x, cc where x.course_id = cc.id and x.title = 'Final propio';
select t_ok((select postbeca_earned(cm.id) = 200 + trunc(120.0 * (m.aprobados - 1) / (m.total - 1), 2) and m.aprobados = 2 from cm, lateral module_progress(cm.id) m), 'y aprobada suma su parte');
grant select on cm to authenticated;
set role authenticated;
select t_ok(t_falla($q$select admin_cisco_passed((select id from cm))$q$), 'un alumno no se confirma Cisco');
reset role;
-- vouchers: sin DIP vinculado, 30 dias para reclamar
create temp table sd as select p.id from profiles p where not exists (select 1 from placetaid_links l where l.user_id = p.id) and not exists (select 1 from enrollments e, cc where e.user_id = p.id and e.course_id = cc.id) limit 1;
insert into enrollments (course_id, user_id, status) select cc.id, sd.id, 'active' from cc, sd;
create temp table vm as select e.id, e.user_id from enrollments e, cc, sd where e.course_id = cc.id and e.user_id = sd.id;
select t_ok(not exists (select 1 from postbeca_vouchers v, vm where v.enrollment_id = vm.id), 'sin nada aprobado no hay voucher');
insert into cisco_passed (enrollment_id, confirmed_by) select id, '00000000-0000-0000-0000-000000000133' from vm;
select t_ok((select v.claimed_at is null and v.expires_at between now() + interval '29 days' and now() + interval '31 days' from postbeca_vouchers v, vm where v.enrollment_id = vm.id), 'aprobar sin DIP deja un voucher de 30 dias');
select t_ok(exists (select 1 from notifications n, vm where n.user_id = vm.user_id and n.data ? 'voucher'), 'con aviso e instrucciones');
update postbeca_vouchers set expires_at = now() - interval '1 minute' where enrollment_id = (select id from vm);
select t_ok(t_falla($q$insert into postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) select id, user_id, gen_random_uuid(), 200, user_id from vm$q$), 'un voucher caducado no se asigna');
insert into placetaid_links (user_id, dip, token_enc, token_expires) select user_id, '22222222J', 'c', now() from vm;
select t_ok((select claimed_at is null from postbeca_vouchers v, vm where v.enrollment_id = vm.id), 'vincular tarde no lo reclama');
delete from placetaid_links where dip = '22222222J';
update postbeca_vouchers set expires_at = now() + interval '1 day' where enrollment_id = (select id from vm);
insert into placetaid_links (user_id, dip, token_enc, token_expires) select user_id, '22222222J', 'c', now() from vm;
select t_ok((select claimed_at is not null from postbeca_vouchers v, vm where v.enrollment_id = vm.id), 'vincular a tiempo lo reclama');
-- 0022: quien administra no necesita PlacetaID (firma el responsable del servidor)
begin;
delete from placetaid_links where dip = '99999999E';
set local role service_role;
select postbeca_auto_set(repeat('e', 64), true);
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select t_ok((select count(*) >= 0 from postbeca_cron_list()) and (select count(*) = 1 from postbeca_auto_state(repeat('e', 64))), 'se activa sin PlacetaID propio');
rollback;
-- liquidacion de los viernes
set role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select t_ok((select count(*) = 0 from postbeca_cron_list()), 'sin activar no se liquida nada');
select t_ok(t_falla($q$select * from postbeca_cron_assign((select id from m))$q$), 'ni se asigna');
select postbeca_auto_set(repeat('e', 64), true);
select t_ok((select count(*) = 1 from postbeca_auto_state(repeat('e', 64))), 'queda activada a nombre de quien la activa');
reset role;
update course_funds set importe = 300 where course_id = (select id from pj);
insert into bank_accounts (user_id, iban_enc, iban_joven_enc) select user_id, 'iban', 'iban' from enrollments where id = (select id from m) on conflict (user_id) do update set iban_enc = 'iban', iban_joven_enc = 'iban';
create temp table am as select id from m; grant select on am to service_role;
set role service_role;
select t_ok(exists (select 1 from postbeca_cron_list() where enrollment_id = (select id from am)), 'lista lo aprobado pendiente');
select t_ok((select total > 0 and actor_dip = '99999999E' from postbeca_cron_assign((select id from am))), 'asigna a nombre de quien activo');
select postbeca_cron_result((select id from am), 'asignada', null, null, 'al_asignar');
select t_ok(not exists (select 1 from postbeca_cron_list() where enrollment_id = (select id from am)), 'lo liquidado no se repite');
reset role;
select t_ok(exists (select 1 from notifications where title = 'PostBeca enviada' and (data ->> 'maximo')::numeric = 300), 'avisa con el maximo del curso');
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000133"}', false);
select t_ok((select bool_or(maximo = 300 and recibido > 0) from my_postbecas()), 'cada persona ve maximo y recibido');
select t_ok(t_falla($q$select * from postbeca_cron_list()$q$), 'un alumno no liquida');
reset role;

-- 0023: pagos automaticos
select postbeca_auto_set(repeat('e', 64), true) from (select set_config('request.jwt.claims', '{"role":"service_role"}', false)) z;
set role service_role;
select t_ok(exists (select 1 from postbeca_sync_cron() where enrollment_id = (select id from am) and maximo = 300 and ganado > 0 and not abandono), 'lista lo que hay que reservar');
create temp table amg as select ganado from postbeca_sync_cron() where enrollment_id = (select id from am);
select postbeca_sync_result((select id from am), 'ok', '40000000-0000-0000-0000-000000000001', 300, (select ganado from amg), (select ganado from amg), 0, null, false, null);
select t_ok(not exists (select 1 from postbeca_sync_cron() where enrollment_id = (select id from am)), 'al dia no se repite');
select t_ok(exists (select 1 from postbeca_sync_admin(repeat('e', 64), (select id from am))), 'administracion puede repetirla');
select t_ok((select pagado > 0 and programado = 0 and estado = 'ok' from postbeca_panel(repeat('e', 64)) where enrollment_id = (select id from am)), 'se ve en el panel');
reset role;
select t_ok(exists (select 1 from notifications where title = 'PostBeca: pago enviado'), 'avisa de cada pago al momento');
update enrollments set status = 'cancelled', last_activity_at = now() - interval '59 days' where id = (select id from am);
set role service_role;
select t_ok(not exists (select 1 from postbeca_sync_cron() where enrollment_id = (select id from am)), 'antes de 60 dias no hay baja');
reset role;
update enrollments set last_activity_at = now() - interval '61 days' where id = (select id from am);
set role service_role;
select t_ok((select abandono from postbeca_sync_cron() where enrollment_id = (select id from am)), 'cancelada y 60 dias sin actividad: baja');
reset role;
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000133"}', false);
select t_ok(t_falla($q$select * from postbeca_sync_cron()$q$), 'un alumno no liquida');
select t_ok(t_falla($q$select postbeca_sync_result((select id from am), 'ok', null, 1, 1, 1, 0, null, true, null)$q$), 'ni anota pagos');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select postbeca_auto_set(repeat('e', 64), false);
set role service_role;
select t_ok((select count(*) = 0 from postbeca_sync_cron()), 'desactivados no hay trabajo');
reset role;

-- 0024: avisos por correo y borrado del historial propio
insert into notifications (user_id, kind, title, body) values ('00000000-0000-0000-0000-000000000133', 'system', 'Aviso de prueba 0024', 'Texto');
select t_ok((select count(*) = 1 from email_outbox where template = 'aviso' and priority = 2 and payload ->> 'titulo' = 'Aviso de prueba 0024'), 'cada aviso entra en la cola de correo');
insert into notifications (user_id, kind, title, body) values ('00000000-0000-0000-0000-000000000133', 'cisco_enrolled', 'Alta 0024', 'Texto');
select t_ok(not exists (select 1 from email_outbox where payload ->> 'titulo' = 'Alta 0024'), 'el alta Cisco no se duplica');
create temp table av as select id from notifications where title = 'Aviso de prueba 0024'; grant select on av to authenticated;
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-00000000000a"}', false);
delete from notifications where id = (select id from av);
reset role;
select t_ok(exists (select 1 from notifications where id = (select id from av)), 'nadie borra avisos ajenos');
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000133"}', false);
delete from notifications where id = (select id from av);
reset role;
select t_ok(not exists (select 1 from notifications where id = (select id from av)), 'cada persona quita los suyos');

-- 0025: matricula, boletin con consentimiento y envio manual
select t_ok(exists (select 1 from email_outbox where template = 'matricula'), 'la matricula activa genera correo');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
update courses set announced_at = now();
select t_ok(enqueue_course_digest() = 0, 'sin tres cursos nuevos no hay boletin');
update courses set announced_at = null where id in (select id from courses where status = 'published' limit 3);
select t_ok((select count(*) from courses where status = 'published' and announced_at is null) < 3 or enqueue_course_digest() = (select count(*)::int from profiles where status = 'active' and email_news and email is not null), 'boletin solo a quien consiente');
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000133"}', false);
do $$ begin
  perform admin_send_mail('todos', null, 'Asunto', 'Texto de prueba', false); raise exception 'sin permiso';
exception when insufficient_privilege then null; end $$;
select set_my_email_news(true);
select t_ok(my_email_news(), 'cada persona activa sus novedades');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select email_set_news('00000000-0000-0000-0000-000000000133', false);
select t_ok(not (select email_news from profiles where id = '00000000-0000-0000-0000-000000000133'), 'la baja retira el consentimiento');
insert into users (id, email) values ('00000000-0000-0000-0000-0000000000f5', 'envio@ejemplo.org'), ('00000000-0000-0000-0000-0000000000f6', 'jefa@ejemplo.org');
insert into user_roles values ('00000000-0000-0000-0000-0000000000f6', 'admin');
insert into centers (id, name, contact_email) values ('70000000-0000-0000-0000-0000000000f5', 'Centro de envios', 'centro@ejemplo.org');
select t_como('00000000-0000-0000-0000-0000000000f6', '{"aal":"aal2"}');
select t_ok(admin_send_mail('persona', '00000000-0000-0000-0000-0000000000f5', 'Asunto', 'Texto', false) = 1, 'envio de servicio a una persona');
select t_ok(admin_send_mail('persona', '00000000-0000-0000-0000-0000000000f5', 'Asunto', 'Texto', true) = 0, 'sin consentimiento no hay promocion');
select t_ok(admin_send_mail('centro', '70000000-0000-0000-0000-0000000000f5', 'Asunto', 'Texto', false) = 1, 'el centro recibe en su correo');
select t_ok(admin_send_mail('centro', '70000000-0000-0000-0000-0000000000f5', 'Asunto', 'Texto', true) = 0, 'al centro no se le envia publicidad');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
select t_ok(exists (select 1 from claim_email_batch(200, 2000, 0) where to_email = 'centro@ejemplo.org' and display_name = 'Centro de envios'), 'la cola entrega el correo externo');

-- 0026: la PostBeca de Placeta Joven solo va a la cuenta Joven; los demas cursos con fondo, a la general
reset role;
update bank_accounts set iban_enc = 'general', iban_joven_enc = null, joven_mask = null where user_id = '00000000-0000-0000-0000-000000000133';
select t_ok(postbeca_iban((select id from m)) is null, 'sin cuenta Joven no hay a donde pagar: nunca la general');
update bank_accounts set iban_joven_enc = 'joven' where user_id = '00000000-0000-0000-0000-000000000133';
select t_ok(postbeca_iban((select id from m)) = 'joven', 'Placeta Joven cobra en la cuenta Joven');
update courses set audience = 'public' where id = (select course_id from enrollments where id = (select id from m));
select t_ok(postbeca_iban((select id from m)) = 'general', 'un curso no exclusivo cobra en la cuenta general');
update courses set audience = 'placeta_joven' where id = (select course_id from enrollments where id = (select id from m));
select t_ok(exists (select 1 from postbeca_courses() where maximo > 0), 'se sabe que cursos tienen PostBeca');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
update bank_accounts set iban_enc = 'general', iban_joven_enc = null, selector_id = 's-joven', selector_joven = true where user_id = '00000000-0000-0000-0000-000000000133';
insert into sessions (token_hash, user_id, expires_at) select repeat('6', 64), '00000000-0000-0000-0000-000000000133', now() + interval '1 hour';
set role service_role;
select t_ok(not auth_account_save(repeat('6', 64), 's-joven', 'otra', 'x', 'personal') and not auth_account_save(repeat('6', 64), 's-joven', 'otra', 'x'), 'pidiendo la Joven no vale otra');
select t_ok(auth_account_save(repeat('6', 64), 's-joven', 'jov', 'PZ••77', 'joven'), 'guarda la cuenta Joven');
reset role;
select t_ok((select iban_enc = 'general' and iban_joven_enc = 'jov' from bank_accounts where user_id = '00000000-0000-0000-0000-000000000133'), 'sin tocar la general');
set role service_role;
select t_ok(auth_selector_set(repeat('6', 64), 's-general') and auth_account_save(repeat('6', 64), 's-general', 'per', 'PZ••88', 'personal'), 'cambia la general');
reset role;
select t_ok((select iban_enc = 'per' and iban_joven_enc = 'jov' from bank_accounts where user_id = '00000000-0000-0000-0000-000000000133'), 'sin tocar la Joven');
set role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000133"}', false);
select t_ok(my_cuenta_joven() = 'PZ••77', 've su cuenta Joven oculta');
select t_ok(t_falla($q$select postbeca_iban((select id from m))$q$), 'no lee ibanes');
reset role;

-- 0028: convocatorias (copias del curso base con plazas, plazo y PostBeca), alta con limite y laboratorio corregido en servidor
create temp table cb as select id from courses where slug = 'presupuestos-excel';
create temp table cv as select id from courses where convocatoria_de = (select id from cb) and convocatoria = '1';
select t_ok((select status = 'draft' from courses where id = (select id from cb)), 'el curso base queda en borrador');
select t_ok((select max_seats = 10 and status = 'published' and postbeca_prevista = 100 and title like '%Convocatoria 1' from courses where id = (select id from cv)), 'la convocatoria 1 tiene 10 plazas, PostBeca 100 y esta publicada');
select t_ok((select count(*) from activities where course_id = (select id from cv)) = (select count(*) from activities where course_id = (select id from cb)) and (select count(*) from modules where course_id = (select id from cv)) = 4, 'copia modulos y unidades');
select t_ok((select count(*) from quiz_answer_keys k join quiz_questions q on q.id = k.question_id join activities a on a.id = q.activity_id where a.course_id = (select id from cv))
  = (select count(*) from quiz_answer_keys k join quiz_questions q on q.id = k.question_id join activities a on a.id = q.activity_id where a.course_id = (select id from cb)), 'copia preguntas y claves');
select t_ok((select count(*) = 0 from activities a join modules m on m.id = a.module_id where a.course_id = (select id from cv) and m.course_id <> a.course_id), 'cada unidad cuelga de un modulo de su convocatoria');
select t_ok((select count(*) = 1 from activities where course_id = (select id from cv) and graded and content ->> 'autocorreccion' = 'LAB-EXC-01' and weight = 40 and min_score = 50), 'el laboratorio se corrige solo, pesa 40 y pide 50');
select t_ok((select sum(weight) = 100 from activities where course_id = (select id from cv)), 'los pesos suman 100');
create temp table lab as select id from activities where course_id = (select id from cv) and content ? 'autocorreccion';
insert into public.users (id, email) select ('00000000-0000-0000-0000-0000000e00' || lpad(g::text, 2, '0'))::uuid, 'plaza' || g || '@ejemplo.org' from generate_series(1, 12) g;
insert into public.registrations (user_id, first_name, last_name, birth_date) select id, 'Plaza', 'De Prueba', date '2000-01-01' from public.users where email like 'plaza%';
insert into public.user_roles values ('00000000-0000-0000-0000-0000000e0012', 'admin');
grant select on cb, cv, lab to authenticated, service_role;
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0001');
select t_ok(enroll_open_course((select id from cb)) is null, 'el curso base no admite matriculas');
do $$ begin for g in 1..10 loop perform t_como(('00000000-0000-0000-0000-0000000e00' || lpad(g::text, 2, '0'))::uuid); perform enroll_open_course((select id from cv)); end loop; end $$;
select t_como('00000000-0000-0000-0000-0000000e0011');
select t_ok(t_falla($q$select enroll_open_course((select id from cv))$q$), 'la plaza 11 no entra: convocatoria completa');
select t_ok((select (course_seats((select id from cv)) ->> 'libres')::int = 0), 'quedan 0 plazas');
select t_como('00000000-0000-0000-0000-0000000e0001');
select t_ok(not t_falla($q$select enroll_open_course((select id from cv))$q$), 'quien ya tiene plaza puede volver a entrar');
select t_ok(t_falla($q$select admin_crea_convocatoria((select id from cb), '2', 5, null, null)$q$), 'solo administracion crea convocatorias');
select t_como('00000000-0000-0000-0000-0000000e0012', '{"aal":"aal2"}');
select t_ok(admin_crea_convocatoria((select id from cb), '2', 5, now() - interval '1 minute', 80) is not null, 'administracion crea la convocatoria 2');
select t_ok(t_falla($q$select admin_crea_convocatoria((select id from cb), '2', 5, null, null)$q$), 'no repite codigo');
select t_ok(t_falla($q$select admin_crea_convocatoria((select id from cv), '3', 5, null, null)$q$), 'una convocatoria no es curso base');
select t_ok(t_falla($q$select admin_ajusta_convocatoria((select id from cv), 9, null)$q$), 'no baja plazas por debajo de las ocupadas');
select admin_ajusta_convocatoria((select id from cv), 11, null);
select t_ok((select count(*) = 2 from admin_convocatorias() where base = (select id from cb)), 'lista las convocatorias');
select t_como('00000000-0000-0000-0000-0000000e0011');
select t_ok(t_falla($q$select enroll_open_course((select id from courses where convocatoria_de = (select id from cb) and convocatoria = '2'))$q$), 'con la inscripcion cerrada no entra');
select t_ok(enroll_open_course((select id from cv)) is not null, 'al ampliar plazas entra la 11');
select t_ok(t_falla($q$select lab_registra(repeat('1', 64), (select id from lab), 100, '[]', repeat('a', 64))$q$), 'un cliente no registra notas de laboratorio');
select t_ok(t_falla($q$insert into activity_progress (user_id, activity_id) values (auth.uid(), (select id from lab))$q$), 'el laboratorio no se marca como hecho a mano');
reset role;
insert into public.sessions (token_hash, user_id, expires_at) values (repeat('1', 64), '00000000-0000-0000-0000-0000000e0001', now() + interval '1 hour'),
  (repeat('2', 64), '00000000-0000-0000-0000-0000000e0002', now() + interval '1 hour'), (repeat('3', 64), '00000000-0000-0000-0000-0000000e0012', now() + interval '1 hour');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(lab_contexto(repeat('1', 64), (select id from lab)) = 'LAB-EXC-01', 'la API sabe que corrector usar');
select t_ok(t_falla($q$select lab_contexto(repeat('3', 64), (select id from lab))$q$), 'sin matricula no se entrega');
select t_ok(t_falla($q$select lab_contexto(repeat('1', 64), (select id from activities where course_id = (select id from cv) and kind = 'theory' limit 1))$q$), 'solo actividades con correccion automatica');
select t_ok((lab_registra(repeat('1', 64), (select id from lab), 40, '[]', repeat('b', 64)) ->> 'passed')::boolean is false, 'con 40 no supera');
select t_ok((lab_registra(repeat('1', 64), (select id from lab), 82.5, '[{"id":"hojas"}]', repeat('a', 64)) ->> 'passed')::boolean, 'con 82,5 supera');
select t_ok((lab_registra(repeat('1', 64), (select id from lab), 60, '[]', repeat('c', 64)) ->> 'passed')::boolean, 'otra entrega peor');
select t_ok((lab_registra(repeat('2', 64), (select id from lab), 100, '[]', repeat('a', 64)) ->> 'copia')::boolean, 'el mismo archivo de otra persona es copia');
reset role;
select t_ok((select score = 82.5 from activity_progress where user_id = '00000000-0000-0000-0000-0000000e0001' and activity_id = (select id from lab)), 'se conserva la mejor nota');
select t_ok((select count(*) = 0 from activity_progress where user_id = '00000000-0000-0000-0000-0000000e0002' and activity_id = (select id from lab)), 'la copia no cuenta');
select t_ok((select count(*) = 1 from audit_log where action = 'lab.copia'), 'la copia queda registrada para revisarla');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0002');
select t_ok((select count(*) = 1 from lab_attempts), 'cada persona ve solo sus entregas');
reset role;

-- 0028/0029: curso de ciberseguridad (Cisco incluido), alta Cisco a peticion y chat de soporte con aviso a las 24 h
create temp table cic as select id from courses where slug = 'ciberseguridad-proteccion-datos-1';
grant select on cic to authenticated, service_role;
update public.profiles p set email = u.email from public.users u where u.id = p.id and u.email like 'plaza%';
select t_ok((select modality = 'cisco' and max_seats = 10 and postbeca_prevista = 100 from courses where id = (select id from cic)), 'la convocatoria de ciberseguridad incluye Cisco y 10 plazas');
select t_ok((select count(*) = 20 from exam_questions q join exams x on x.id = q.exam_id where x.course_id = (select id from cic))
  and (select count(*) = 20 from exam_answer_keys k join exam_questions q on q.id = k.question_id join exams x on x.id = q.exam_id where x.course_id = (select id from cic)), 'copia el examen de 20 preguntas con su clave');
select t_ok((select sum(a.weight) + (select weight from exams where course_id = (select id from cic)) = 100 from activities a where a.course_id = (select id from cic)), 'actividades y examen suman 100');
select t_ok((select count(*) = 3 from activities where course_id = (select id from cic) and content ? 'interactivo' and graded), 'tres laboratorios interactivos calificados');
select t_ok((select count(*) = 0 from activities where course_id = (select id from cic) and (content::text like '%"fraude":%' or content::text like '%"senales":%')), 'las claves de los laboratorios no estan en el contenido');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0003');
select t_ok(enroll_open_course((select id from cic)) is not null, 'una convocatoria con Cisco admite alta directa');
reset role;
create temp table cie as select e.id from enrollments e where e.course_id = (select id from cic) and e.user_id = '00000000-0000-0000-0000-0000000e0003';
grant select on cie to authenticated, service_role;
select t_ok((select count(*) = 0 from cisco_enrollments where enrollment_id = (select id from cie)), 'en una convocatoria con Cisco el alta no se crea sola');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0003');
select t_ok(my_cisco((select id from cie)) ->> 'estado' = 'sin_solicitar', 'la persona ve que puede solicitarla');
select t_ok(t_falla($q$select cisco_solicita((select id from cie), false)$q$), 'sin confirmar nombre y correo no se solicita');
select cisco_solicita((select id from cie), true);
select t_ok(my_cisco((select id from cie)) ->> 'estado' = 'pending', 'solicitud en tramite');
select t_ok(t_falla($q$select cisco_solicita((select id from cie), true)$q$), 'no se duplica');
select t_como('00000000-0000-0000-0000-0000000e0004');
select t_ok(t_falla($q$select cisco_solicita((select id from cie), true)$q$), 'nadie la solicita por otra persona');
reset role;
select t_ok((select legal_name = 'Plaza De Prueba' and contact_email = 'plaza3@ejemplo.org' and consent_at is not null from cisco_enrollments where enrollment_id = (select id from cie)), 'guarda nombre legal, correo y consentimiento');
select t_ok((select count(*) = 1 from email_outbox where user_id = '00000000-0000-0000-0000-0000000e0012' and template = 'aviso' and payload ->> 'titulo' = 'Nueva solicitud de alta en Cisco'), 'administracion recibe el correo de la solicitud');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0012', '{"aal":"aal2"}');
select t_ok(t_falla($q$select staff_cisco_update((select id from cie), 'active', 'otro@ejemplo.org', 'C1', null)$q$), 'el usuario de Cisco debe ser el correo registrado');
select staff_cisco_update((select id from cie), 'active', 'plaza3@ejemplo.org', 'PEDU-CIB-1', 'La clase empieza el lunes.');
reset role;
select t_ok((select count(*) = 1 from email_outbox where user_id = '00000000-0000-0000-0000-0000000e0003' and template = 'cisco_alta' and payload ->> 'instrucciones' = 'La clase empieza el lunes.' and payload ->> 'usuario' = 'plaza3@ejemplo.org'), 'la persona recibe el correo con las instrucciones de acceso');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0011');
select t_ok(t_falla($q$select support_send((select id from cic), 'Hola')$q$), 'solo se escribe a soporte de tus cursos');
select t_como('00000000-0000-0000-0000-0000000e0003');
select t_ok(t_falla($q$select support_send((select id from cic), '   ')$q$), 'sin mensajes vacios');
select t_ok(support_send((select id from cic), '¿Cuándo empieza la convocatoria?') is not null, 'el alumnado escribe a soporte');
select support_send((select id from cic), 'Otra duda');
select t_ok((select count(*) = 2 from support_messages), 've sus mensajes');
select t_ok(t_falla($q$insert into support_messages (thread_id, from_staff, body) values ((select id from support_threads limit 1), true, 'falso')$q$), 'nadie escribe como soporte desde el cliente');
select t_ok(t_falla($q$select admin_support_threads()$q$), 'solo administracion lista el soporte');
select t_como('00000000-0000-0000-0000-0000000e0002');
select t_ok((select count(*) = 0 from support_messages) and (select count(*) = 0 from support_threads), 'nadie ve el soporte ajeno');
select t_ok(t_falla($q$select support_escalate()$q$), 'un cliente no lanza los avisos');
reset role;
update support_threads set pending_since = now() - interval '25 hours';
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(support_escalate() = 1, 'a las 24 h sin respuesta se avisa a administracion');
select t_ok(support_escalate() = 0, 'y no se repite hasta pasadas otras 24 h');
select t_ok((lab_registra(repeat('1', 64), (select id from lab), 70, '[]', null) ->> 'copia')::boolean is false, 'las entregas sin archivo nunca son copia');
reset role;
select t_ok((select count(*) = 1 from email_outbox where user_id = '00000000-0000-0000-0000-0000000e0012' and payload ->> 'titulo' = 'Soporte sin responder desde hace más de 24 horas'), 'el aviso llega por correo a administracion');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0012', '{"aal":"aal2"}');
select t_ok((select count(*) = 1 from admin_support_threads() where pendiente_desde is not null), 'administracion ve lo pendiente');
select admin_support_reply((select id from support_threads limit 1), 'Empieza el lunes 11.');
select t_ok((select count(*) = 1 from admin_support_threads() where pendiente_desde is null), 'al responder deja de estar pendiente');
reset role;
select t_ok((select count(*) = 1 from email_outbox where user_id = '00000000-0000-0000-0000-0000000e0003' and payload ->> 'titulo' like 'Soporte ha respondido%'), 'la persona recibe la respuesta por correo');

-- 0030: certificado automatico, curso en solo lectura y PostBeca apuntada al matricularse
create function public.t_codigo(q text) returns text language plpgsql as $$
begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
grant execute on function public.t_codigo(text) to authenticated, service_role;
create temp table cnt as select e.id as eid from enrollments e where e.course_id = (select id from cv) and e.user_id = '00000000-0000-0000-0000-0000000e0001';
create temp table qz as select a.id from activities a where a.course_id = (select id from cv) and a.graded and a.weight > 0 and a.id <> (select id from lab) order by a.position;
grant select on cnt, qz to authenticated, service_role;
select t_ok((select count(*) >= 1 from qz) and not exists (select 1 from exams where course_id = (select id from cv)), 'el microcurso de Excel tiene cuestionarios y laboratorio, sin examen');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
insert into activity_progress (user_id, activity_id, score) select '00000000-0000-0000-0000-0000000e0001', id, 90 from qz where id <> (select max(id::text)::uuid from qz) on conflict (user_id, activity_id) do update set score = 90;
select t_ok(not exists (select 1 from certificates where enrollment_id = (select eid from cnt)), 'sin aprobarlo todo no hay certificado');
insert into activity_progress (user_id, activity_id, score) values ('00000000-0000-0000-0000-0000000e0001', (select max(id::text)::uuid from qz), 95);
select t_ok(exists (select 1 from certificates where enrollment_id = (select eid from cnt) and revoked_at is null and final_score > 0), 'al aprobar lo ultimo el certificado se emite solo');
select t_ok((select status = 'completed' from enrollments where id = (select eid from cnt)), 'la matricula queda completada');
select t_ok((select count(*) = 1 from email_outbox where user_id = '00000000-0000-0000-0000-0000000e0001' and template = 'certificado'), 'y llega el correo del certificado');
update certificates set issued_at = now() - interval '1 minute' where enrollment_id = (select eid from cnt);
create temp table qr as select jsonb_object_agg(q.id::text, k.correct_option_id) as r from quiz_questions q join quiz_answer_keys k on k.question_id = q.id where q.activity_id = (select max(id::text)::uuid from qz);
grant select on qr to authenticated;
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0001');
select t_ok(t_codigo($q$select quiz_submit((select max(id::text)::uuid from qz), (select r from qr))$q$) = 'P0003', 'con el certificado no se repiten cuestionarios');
select t_ok(t_codigo($q$insert into activity_progress (user_id, activity_id) values (auth.uid(), (select id from activities where course_id = (select id from cv) and kind = 'theory' order by position desc limit 1))$q$) = 'P0003', 'ni se marcan unidades');
select t_ok(course_closed(auth.uid(), (select id from cv)), 'el campus sabe que el curso esta en solo lectura');
select t_ok(support_send((select id from cv), 'Tengo el certificado, ¿y ahora?') is not null, 'soporte sigue abierto');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(t_codigo($q$select lab_contexto(repeat('1', 64), (select id from lab))$q$) = 'P0003', 'ni se entregan laboratorios');
select t_ok(t_codigo($q$select lab_registra(repeat('1', 64), (select id from lab), 100, '[]', null)$q$) = 'P0003', 'ni se registran');
select t_ok(certificate_sweep() >= 0, 'el servidor barre lo que falte');
reset role;
select t_como('00000000-0000-0000-0000-0000000e0012', '{"aal":"aal2"}');
update activity_progress set score = 92 where user_id = '00000000-0000-0000-0000-0000000e0001' and activity_id = (select max(id::text)::uuid from qz);
select t_ok((select score = 92 from activity_progress where user_id = '00000000-0000-0000-0000-0000000e0001' and activity_id = (select max(id::text)::uuid from qz)), 'el equipo docente puede corregir');
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0003');
select t_ok(t_falla($q$select certificate_sweep()$q$) and t_falla($q$select certificate_core((select eid from cnt))$q$), 'el alumnado no emite certificados');
reset role;
update certificates set revoked_at = now() where enrollment_id = (select eid from cnt);
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(lab_contexto(repeat('1', 64), (select id from lab)) = 'LAB-EXC-01', 'un certificado revocado reabre el curso');
reset role;
-- PostBeca: la plaza se apunta al matricularse y conserva su fondo
insert into course_funds (course_id, fondo, importe) values ((select id from cic), '60000000-0000-0000-0000-000000000001', 100);
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0004');
select enroll_open_course((select id from cic));
reset role;
create temp table rs as select s.* from postbeca_sync s join enrollments e on e.id = s.enrollment_id where e.user_id = '00000000-0000-0000-0000-0000000e0004' and e.course_id = (select id from cic);
grant select on rs to service_role;
select t_ok((select count(*) = 1 from rs where estado = 'pendiente' and maximo = 300 and fondo = '60000000-0000-0000-0000-000000000001' and reservada_at is not null), 'al matricularse queda apuntada en la PostBeca con su maximo (100 + 200 de Cisco)');
update course_funds set fondo = '60000000-0000-0000-0000-000000000002' where course_id = (select id from cic);
select t_ok((select fondo = '60000000-0000-0000-0000-000000000001' from postbeca_sync where enrollment_id = (select enrollment_id from rs)), 'cambiar el fondo del curso no le quita la plaza');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select postbeca_sync_result((select enrollment_id from rs), 'ok', null, 300, 0, 0, 0, null, false, null);
select postbeca_sync_result((select enrollment_id from rs), 'ok', null, 300, 0, 0, 0, null, false, null);
reset role;
select t_ok((select count(*) = 1 from notifications where user_id = '00000000-0000-0000-0000-0000000e0004' and title = 'PostBeca: plaza reservada'), 'avisa una vez de la plaza confirmada');
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select postbeca_sync_result((select enrollment_id from rs), 'ok', null, 300, 50, 50, 0, null, false, null);
reset role;
select t_ok((select count(*) = 1 from notifications where user_id = '00000000-0000-0000-0000-0000000e0004' and title = 'PostBeca: pago enviado' and (data ->> 'pago')::numeric = 50), 'y de cada pago en cuanto se envia');

-- 0031: motivo concreto cuando una matricula no entra en los pagos
insert into enrollments (course_id, user_id, status) values ((select id from cic), '00000000-0000-0000-0000-0000000000e1', 'active');
create temp table mo as select (select enrollment_id from rs) as alumna, (select eid from cnt) as excel,
  (select id from enrollments where user_id = '00000000-0000-0000-0000-0000000000e1' and course_id = (select id from cic)) as admin;
grant select on mo to service_role, authenticated;
select set_config('request.jwt.claims', '{"role":"service_role"}', false);
set role service_role;
select t_ok(postbeca_motivo(repeat('e', 64), (select alumna from mo)) like '%desactivados%', 'motivo: pagos desactivados');
select postbeca_auto_set(repeat('e', 64), true);
select t_ok(postbeca_motivo(repeat('e', 64), (select alumna from mo)) like '%PlacetaID%', 'motivo: sin PlacetaID');
select t_ok(postbeca_motivo(repeat('e', 64), (select admin from mo)) not like '%quien activó%', 'quien activa los pagos tambien puede cobrar');
reset role;
insert into course_funds (course_id, fondo, importe) values ((select id from cb), '60000000-0000-0000-0000-000000000003', 100);
set role service_role;
select t_ok(postbeca_motivo(repeat('e', 64), (select excel from mo)) like '%curso base%', 'motivo: fondo en el curso base y no en la convocatoria');
select postbeca_auto_set(repeat('e', 64), false);
reset role;
set role authenticated;
select t_como('00000000-0000-0000-0000-0000000e0004');
select t_ok(t_falla($q$select postbeca_motivo(repeat('e', 64), (select alumna from mo))$q$), 'el alumnado no consulta motivos');
reset role;

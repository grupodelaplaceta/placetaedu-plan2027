-- PlacetaEDU · diagnostico de PostBeca (base compartida, esquema "placetaedu"). SOLO LECTURA: no cambia nada.
-- Una fila por matricula de curso con fondo (o de su curso base) y que falta para que entre en los pagos.
with actor as (
  select x.actor_id from placetaedu.postbeca_auto x
    join placetaedu.user_roles r on r.user_id = x.actor_id and r.role = 'admin'
    join placetaedu.profiles p on p.id = x.actor_id and p.status = 'active'
)
select p.display_name as persona, c.title as curso, e.status as matricula,
  case
    when not exists (select 1 from placetaedu.postbeca_auto) then 'Pagos automaticos desactivados'
    when not exists (select 1 from actor) then 'Pagos activados por una cuenta que ya no es admin activa: desactivar y volver a activar'
    when e.user_id = (select actor_id from actor) then 'Es la cuenta que activo los pagos: no puede cobrar'
    when f.course_id is null and fb.course_id is not null then 'El fondo esta en el curso base, no en esta convocatoria'
    when f.course_id is null then 'El curso no tiene fondo'
    when exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id) then 'El fondo lo comparten varios cursos'
    when l.user_id is null then 'Sin PlacetaID vinculado'
    when p.status <> 'active' then 'Cuenta no activa'
    when e.status not in ('active', 'completed') then 'Matricula no activa'
    when (case when c.audience = 'placeta_joven' then b.iban_joven_enc else b.iban_enc end) is null then 'No ha elegido cuenta de Placeta One'
    else 'OK: deberia entrar (si falla, mirar la columna detalle)'
  end as motivo,
  s.estado, s.pagado, s.detalle
from placetaedu.enrollments e
join placetaedu.courses c on c.id = e.course_id
join placetaedu.profiles p on p.id = e.user_id
left join placetaedu.course_funds f on f.course_id = c.id
left join placetaedu.course_funds fb on fb.course_id = c.convocatoria_de
left join placetaedu.placetaid_links l on l.user_id = e.user_id
left join placetaedu.bank_accounts b on b.user_id = e.user_id
left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
where f.course_id is not null or fb.course_id is not null or s.enrollment_id is not null
order by c.title, p.display_name;

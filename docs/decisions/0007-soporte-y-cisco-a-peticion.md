# 0007 · Chat de soporte por curso y alta en Cisco a petición
Fecha: 2026-12-04 · Estado: **propuesta, pendiente de aprobación humana** (migración `0029_soporte_cisco.sql`)

## Contexto
La persona responsable pidió: un chat por curso para escribir a soporte, con respuesta de administración y aviso por correo a administración si pasan 24 horas sin respuesta; y que el alta en Cisco la tramite un admin solo si la persona opta por ella, con correo registrado y nombre legal, y que el admin le envíe por correo las instrucciones de acceso a NetAcad con su correo.

## Decisión
- **Soporte**: un hilo por persona y curso (`support_threads`, `support_messages`). Escribe solo quien está matriculado (`support_send`, máximo 20 mensajes por hora); responde administración con segundo factor (`admin_support_reply`), lo que crea un aviso en el campus que también sale por correo. Nadie escribe directamente en las tablas.
- **24 horas**: `support_escalate` (solo servidor) se ejecuta cada vez que se procesa la cola de correo (cron diario y cada acción del campus) y escribe a cada admin con correo si un hilo lleva más de 24 h sin respuesta; repite cada 24 h mientras siga igual.
- **Cisco a petición**: en las convocatorias con Cisco incluido ya no se crea el alta al matricularse. La persona la solicita (`cisco_solicita`) confirmando que su nombre es el legal y que el correo es suyo; se guardan nombre legal, correo y fecha del consentimiento, y cada admin recibe un correo. Al confirmar el alta (`staff_cisco_update`) el usuario de Cisco **debe ser** ese correo; la persona recibe el correo `cisco_alta` con los pasos de acceso y, si las hay, indicaciones de administración. Los cursos Cisco de siempre mantienen el alta automática.
- La PostBeca del curso 01 queda en 300 Pz: 100 de la parte propia (fondo de la convocatoria) + 200 al confirmar administración que se ha superado «Conciencia digital» (mecanismo de `0021`).

## Riesgos y límites
- Probado solo en PostgreSQL 16 desechable (`test-db.sh`, `test-db-compartida.sh`, incluida la reversión de 0029 a 0027).
- «Correo registrado» es el correo de la cuenta (Google o PlacetaID); no se envía un código de verificación adicional.
- Los pasos de acceso a NetAcad del correo son generales; administración puede añadir indicaciones concretas.
- Con el plan Hobby de Vercel el cron es diario: el aviso de 24 h depende también de la actividad del campus, así que puede llegar con retraso en días sin uso.

Nombre y cargo de quien aprueba: PENDIENTE.

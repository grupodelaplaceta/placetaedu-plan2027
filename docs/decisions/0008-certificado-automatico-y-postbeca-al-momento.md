# 0008 · Certificado automático, curso en solo lectura y PostBeca al momento
Fecha: 2026-12-04 · Estado: **propuesta, pendiente de aprobación humana** (migración `0030_certificado_y_pagos.sql`)

## Contexto
La persona responsable pidió: que el certificado se emita automáticamente al superar el curso (sin un tiempo muerto en el que no se sabe qué hacer); que, con el certificado, el curso quede en solo lectura; y que la PostBeca se envíe a Placeta One en el instante en que se aprueba un módulo o el curso, apuntando la plaza ya en la matrícula para garantizar el dinero.

## Decisión
- **Certificado automático**: `certificate_core` (el núcleo de `issue_certificate`, sin comprobación de rol) se llama desde disparadores tras cada nota (`activity_progress`) y tras entregar o puntuar el examen (`exam_attempts`). Si la matrícula está superada (`grade_of`), se emite en la misma transacción y sale el correo `certificado`. Un fallo no anula la entrega: queda para `certificate_sweep`, que se ejecuta con la cola de correo y emite también los pendientes de antes de 0030 (hasta 50 por pasada). `issue_certificate` sigue disponible para administración.
- **Solo lectura**: con un certificado vigente emitido antes de la transacción actual, el servidor rechaza (`P0003`) nuevos intentos de cuestionario, de examen y de laboratorio y nuevas marcas o notas propias de unidad. Instructores y administración (otra persona) pueden seguir corrigiendo. Un certificado revocado reabre el curso. Soporte y la solicitud de Cisco siguen abiertos. El campus muestra el aviso con el código y los enlaces, y desactiva las entregas.
- **PostBeca en la matrícula**: un disparador apunta la plaza (`postbeca_sync` «pendiente», con el fondo y el máximo de ese momento, que ya no cambian aunque cambie el fondo del curso). El campus sincroniza enseguida y, con PlacetaID y cuenta, Placeta One inscribe a la persona con el máximo (reserva del dinero). Aviso «plaza reservada».
- **Pago al momento**: `api/postbecas.mjs` ya no programa para el viernes: emite sin fecha lo aprobado que falte, en cada sincronización (al aprobar un cuestionario, un laboratorio o el examen, al marcar unidades y una vez al día). Cancela y paga ya lo que quedara programado de antes. Aviso «PostBeca: pago enviado» con lo enviado y el acumulado.

## Riesgos y límites
- Probado solo en PostgreSQL 16 desechable (`test-db.sh` con reversión de 0030, `test-db-compartida.sh` instalación y actualización).
- El certificado automático usa el nombre visible del perfil, como la emisión manual: administración puede revocarlo si hay un error.
- El barrido emitirá, al aplicar 0030, los certificados de matrículas ya superadas que no se emitieron a mano (con su correo).
- Sin PlacetaID o sin cuenta la plaza queda apuntada en PlacetaEDU, pero Placeta One no reserva el dinero hasta que se completen.
- Pagar por módulo multiplica las órdenes `emitir` (una por módulo) y los avisos por correo.

Nombre y cargo de quien aprueba: PENDIENTE.

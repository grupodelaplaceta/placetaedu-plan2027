// Laboratorios interactivos del curso de ciberseguridad (LAB-CIB-01/02/03), corregidos en el servidor.
// `publico` va al contenido de la unidad (lo ve el alumnado); `clave` solo existe aqui. Todas las entidades, dominios
// (.example, reservado) y mensajes son ficticios: no imitan a ninguna organizacion real.
// Las pistas se muestran en lo que falla; la explicacion completa, solo en lo acertado (como en los cuestionarios).

const INDICADORES = [
  ['remitente', 'El remitente o su dirección no corresponden a quien dice ser'],
  ['urgencia', 'Urgencia, amenaza o un plazo muy corto'],
  ['enlace', 'El enlace lleva a un dominio distinto del oficial'],
  ['adjunto', 'Adjunto inesperado o peligroso'],
  ['datos', 'Pide contraseñas, códigos, datos bancarios o un pago'],
  ['premio', 'Premio, regalo u oferta demasiado buena'],
  ['saludo', 'Saludo genérico o errores de redacción'],
];

const L1 = {
  id: 'LAB-CIB-01', tipo: 'clasificar',
  publico: {
    contexto: 'Trabajas como voluntaria en la Asociación Placeta (dominio asociacion-placeta.example) y eres clienta de Banco Nébula (dominio banconebula.example). Acabas de iniciar sesión en la app del banco. Revisa tu bandeja: clasifica cada mensaje y, si es fraudulento, marca las señales que lo delatan.',
    indicadores: INDICADORES.map(([id, texto]) => ({ id, texto })),
    mensajes: [
      { id: 'm1', canal: 'SMS', de: 'Rayo Envíos (+34 6xx xxx 412)', asunto: '', texto: 'RAYO: tu paquete está retenido en aduanas. Paga 1,99 € antes de 24 h o será devuelto: https://rayo-envios.pago-seguro.example/xT9' },
      { id: 'm2', canal: 'Correo', de: 'Banco Nébula <avisos@banconebula.example>', asunto: 'Tu extracto de noviembre', texto: 'Hola, Marta: tu extracto mensual ya está disponible en tu área de cliente. Por seguridad, este correo no incluye enlaces: entra desde la app o escribiendo banconebula.example en el navegador.' },
      { id: 'm3', canal: 'Correo', de: 'Soporte Nébula <soporte@banconebula-seguridad.example>', asunto: 'URGENTE: acceso inusual a su cuenta', texto: 'Estimado cliente, hemos detectado un acceso inusual. Su cuenta sera bloqueada en 2 horas si no verifica sus datos y su clave de firma: [Verificar ahora] → https://banconebula.verificacion-clientes.example/login' },
      { id: 'm4', canal: 'Correo', de: 'Coordinación <coordinacion@asociacion-placeta.example>', asunto: 'Turnos de diciembre', texto: 'Hola, Marta: como hablamos en la reunión del lunes, te adjunto el calendario de turnos (turnos_diciembre.pdf). Si algo no te cuadra, lo vemos el jueves.' },
      { id: 'm5', canal: 'Correo', de: 'Presidencia Asociación <presidencia.placeta@correo-gratis.example>', asunto: 'Transferencia hoy', texto: 'Necesito que hagas hoy mismo una transferencia de 2.400 € a un proveedor nuevo. Estoy en una reunión y no puedo atender el teléfono, así que no me llames. Te paso el IBAN en el siguiente correo.' },
      { id: 'm6', canal: 'Correo', de: 'Gran Sorteo <premios@super-sorteo.example>', asunto: '¡Has ganado un móvil!', texto: '¡Enhorabuena! Has sido seleccionada entre miles de participantes. Abre el formulario adjunto (premio.zip) e introduce tus datos y tu tarjeta para pagar el envío.' },
      { id: 'm7', canal: 'SMS', de: 'NEBULA', asunto: '', texto: 'Tu código para entrar en la app es 482913. No lo compartas con nadie: Banco Nébula nunca te lo pedirá por teléfono ni por mensaje.' },
      { id: 'm8', canal: 'Correo', de: 'Mensajería Plaza <notificaciones@mensajeria-plaza.example>', asunto: 'Su buzon esta lleno', texto: 'Querido usuario, su buzon a superado el limite. Haga clic para ampliar el espacio gratis antes de 24h o perdera sus mensajes: http://mensajeria-plaza.example.amplia-buzon.example/' },
    ],
  },
  clave: {
    m1: { fraude: true, senales: ['urgencia', 'enlace', 'datos'], pista: 'Mira a qué dominio lleva el enlace y qué te pide.', explica: 'Smishing de paquetería: pago pequeño, prisa y un enlace a un dominio que no es el de la empresa.' },
    m2: { fraude: false, senales: [], pista: 'Comprueba el dominio del remitente y si te pide algo.', explica: 'Legítimo: dominio oficial, te llama por tu nombre y no incluye enlaces ni pide datos.' },
    m3: { fraude: true, senales: ['remitente', 'urgencia', 'enlace', 'datos', 'saludo'], pista: 'Fíjate en el dominio del remitente, en el plazo y en lo que pide.', explica: 'Phishing bancario: dominio parecido pero falso, amenaza de bloqueo, pide la clave y el saludo es genérico.' },
    m4: { fraude: false, senales: [], pista: 'Piensa si el adjunto lo esperabas y si el dominio es el de tu asociación.', explica: 'Legítimo: dominio de la asociación, te llama por tu nombre y el adjunto se acordó en una reunión.' },
    m5: { fraude: true, senales: ['remitente', 'urgencia', 'datos'], pista: 'Una petición de dinero urgente desde un correo gratuito merece una llamada de comprobación.', explica: 'Fraude del CEO: suplanta a la presidencia desde un correo gratuito, mete prisa, pide un pago y evita que lo compruebes.' },
    m6: { fraude: true, senales: ['remitente', 'adjunto', 'datos', 'premio'], pista: 'Un premio que no has pedido y un archivo comprimido son dos alarmas.', explica: 'Fraude del premio: un regalo que no esperabas, un adjunto comprimido y te pide la tarjeta.' },
    m7: { fraude: false, senales: [], pista: '¿Acabas de iniciar sesión? ¿Te pide que hagas algo?', explica: 'Legítimo: llega justo cuando inicias sesión, no tiene enlaces y te recuerda que no compartas el código.' },
    m8: { fraude: true, senales: ['urgencia', 'enlace', 'saludo'], pista: 'Lee el dominio del enlace de derecha a izquierda: el que manda es el último.', explica: 'Phishing de buzón: saludo genérico, faltas, prisa y un enlace cuyo dominio real es amplia-buzon.example.' },
  },
};

const L2 = {
  id: 'LAB-CIB-02', tipo: 'configurar',
  publico: {
    contexto: 'Configura de forma segura el móvil y la cuenta de prueba «Placeta Demo». Nada de esto toca tus cuentas reales.',
    ajustes: [
      { id: 'c1', titulo: 'Nueva contraseña de la cuenta', opciones: [['a', 'Placeta2024'], ['b', 'M4rta1990!'], ['c', 'tortuga-faro-lluvia-cometa-17'], ['d', '123456aA']] },
      { id: 'c2', titulo: 'Verificación en dos pasos', opciones: [['a', 'Desactivada'], ['b', 'Código por SMS'], ['c', 'App autenticadora'], ['d', 'Llave de seguridad física']] },
      { id: 'c3', titulo: 'Dónde guardas los códigos de recuperación', opciones: [['a', 'En un correo que me envío a mí misma'], ['b', 'En el gestor de contraseñas o impresos en un lugar seguro'], ['c', 'En una nota del móvil'], ['d', 'No los guardo']] },
      { id: 'c4', titulo: 'Bloqueo de pantalla del móvil', opciones: [['a', 'Ninguno'], ['b', 'Deslizar'], ['c', 'Patrón de 4 puntos'], ['d', 'PIN de 6 o más cifras (con huella o cara)']] },
      { id: 'c5', titulo: 'Bloqueo automático tras inactividad', opciones: [['a', 'Nunca'], ['b', '30 minutos'], ['c', '1 minuto']] },
      { id: 'c6', titulo: 'Actualizaciones del sistema y de las apps', opciones: [['a', 'Manuales, cuando me acuerde'], ['b', 'Automáticas']] },
      { id: 'c7', titulo: 'Copias de seguridad', opciones: [['a', 'Ninguna'], ['b', 'Solo en el propio móvil'], ['c', 'Automáticas en la nube y otra copia en un disco externo']] },
      { id: 'c8', titulo: 'Cifrado del dispositivo', opciones: [['a', 'Desactivado'], ['b', 'Activado']] },
      { id: 'c10', titulo: 'Sesiones abiertas: «Este móvil (Tarragona, ahora)», «Portátil de casa (Tarragona, ayer)» y «Navegador desconocido (otro país, hace 2 h)»', opciones: [['a', 'No hacer nada'], ['b', 'Cerrar todas las sesiones, incluida esta'], ['c', 'Cerrar la sesión desconocida y cambiar la contraseña']] },
    ],
    permisos: {
      titulo: 'Permisos que piden las apps',
      opciones: [['permitir', 'Permitir siempre'], ['uso', 'Solo mientras se usa'], ['denegar', 'Denegar']],
      apps: [
        { id: 'p1', app: 'Linterna', permiso: 'Contactos' },
        { id: 'p2', app: 'Mapas', permiso: 'Ubicación' },
        { id: 'p3', app: 'Juego de puzles', permiso: 'Micrófono' },
        { id: 'p4', app: 'Videollamadas', permiso: 'Cámara' },
        { id: 'p5', app: 'Teclado de otra empresa', permiso: 'Acceso completo (puede leer lo que escribes)' },
        { id: 'p6', app: 'App del banco', permiso: 'Notificaciones' },
      ],
    },
  },
  clave: {
    ajustes: {
      c1: { puntos: { c: 1 }, pista: 'Larga y fácil de recordar vale más que corta y «rara».', explica: 'Una frase de varias palabras al azar es larga, difícil de adivinar y fácil de recordar.' },
      c2: { puntos: { c: 1, d: 1, b: 0.5 }, pista: 'El SMS es mejor que nada, pero hay opciones más resistentes.', explica: 'Una app autenticadora o una llave física resisten mejor el robo de códigos que el SMS.' },
      c3: { puntos: { b: 1 }, pista: 'Si pierdes el acceso a tu correo o a tu móvil, ¿podrías llegar a ellos?', explica: 'En un gestor o en papel bien guardado siguen disponibles si pierdes el móvil o el correo.' },
      c4: { puntos: { d: 1, c: 0.25 }, pista: 'Un patrón corto se adivina mirando las marcas de la pantalla.', explica: 'Un PIN largo con biometría protege mucho más que un patrón corto o deslizar.' },
      c5: { puntos: { c: 1 }, pista: 'Cuanto menos tiempo quede abierto sin ti, mejor.', explica: 'Bloquear tras un minuto reduce el tiempo que el móvil queda accesible si lo pierdes.' },
      c6: { puntos: { b: 1 }, pista: 'Las actualizaciones corrigen fallos que ya se están aprovechando.', explica: 'Automáticas: los parches de seguridad llegan sin depender de tu memoria.' },
      c7: { puntos: { c: 1, b: 0.25 }, pista: 'Una copia en el mismo aparato se pierde con él.', explica: 'Varias copias, una fuera del dispositivo y automáticas: sobreviven a robos, averías y ransomware.' },
      c8: { puntos: { b: 1 }, pista: 'Si te roban el móvil, ¿se pueden leer los datos sin tu PIN?', explica: 'Con el cifrado activado, los datos no se pueden leer sin desbloquear el dispositivo.' },
      c10: { puntos: { c: 1, b: 0.5 }, pista: 'Hay una sesión que no reconoces: ciérrala y asegúrate de que no pueda volver a entrar.', explica: 'Cerrar la sesión desconocida y cambiar la contraseña corta el acceso del intruso.' },
    },
    permisos: {
      p1: { puntos: { denegar: 1 }, pista: 'Una linterna no necesita tus contactos.' },
      p2: { puntos: { uso: 1, permitir: 0.25 }, pista: 'La ubicación hace falta para navegar, pero no a todas horas.' },
      p3: { puntos: { denegar: 1 }, pista: 'Un puzle no necesita escucharte.' },
      p4: { puntos: { uso: 1, permitir: 0.5 }, pista: 'La cámara hace falta solo durante la llamada.' },
      p5: { puntos: { denegar: 1 }, pista: 'Un teclado con acceso completo podría leer tus contraseñas.' },
      p6: { puntos: { permitir: 1, uso: 1 }, pista: 'Los avisos del banco te ayudan a detectar cargos que no reconoces.' },
    },
  },
};

const PASOS = (l) => l.map(([id, texto]) => ({ id, texto }));
const L3 = {
  id: 'LAB-CIB-03', tipo: 'incidentes',
  publico: {
    contexto: 'Resuelve tres incidentes simulados en la Asociación Placeta. En cada uno elige la primera acción, ordena los pasos y marca a quién hay que avisar.',
    casos: [
      { id: 'i1', titulo: 'Cuenta de correo comprometida', situacion: 'Ayer escribiste tu contraseña del correo personal en una página que parecía de tu proveedor. Hoy varios amigos te dicen que les has enviado mensajes raros con un enlace.',
        primera: [['a', 'Borrar los mensajes enviados para que nadie los vea'], ['b', 'Cambiar la contraseña desde un dispositivo de confianza y cerrar las sesiones abiertas'], ['c', 'Esperar a ver si deja de pasar'], ['d', 'Responder al mensaje raro pidiendo explicaciones']],
        pasos: PASOS([['s3', 'Revisar reglas de reenvío y los datos de recuperación de la cuenta'], ['s1', 'Cambiar la contraseña y cerrar las sesiones abiertas'], ['s5', 'Avisar a tus contactos de que no abran el enlace'], ['s2', 'Activar la verificación en dos pasos'], ['s4', 'Cambiar la contraseña en otros servicios donde la repetías']]),
        avisar: [['contactos', 'Tus contactos'], ['incibe', 'La línea 017 de INCIBE, para pedir consejo'], ['aepd', 'La Agencia Española de Protección de Datos (AEPD)'], ['nadie', 'Nadie: es un asunto privado']] },
      { id: 'i2', titulo: 'Ransomware en el portátil de la asociación', situacion: 'Al encender el portátil de la asociación, donde está la base de datos de socios, aparece un mensaje: los archivos están cifrados y piden un pago en criptomonedas en 48 horas.',
        primera: [['a', 'Pagar el rescate para recuperar los archivos cuanto antes'], ['b', 'Reiniciar el portátil varias veces'], ['c', 'Desconectar el portátil de la red (wifi y cable) sin borrar nada'], ['d', 'Conectar el disco de copias para restaurar ya']],
        pasos: PASOS([['s4', 'Pedir ayuda especializada y denunciar'], ['s2', 'Avisar a la persona responsable de la asociación'], ['s5', 'Restaurar desde una copia limpia tras desinfectar o reinstalar'], ['s1', 'Aislar el equipo de la red'], ['s3', 'Conservar pruebas: foto del mensaje, hora y qué estaba abierto']]),
        avisar: [['responsable', 'La persona responsable de la asociación'], ['incibe', 'La línea 017 de INCIBE'], ['policia', 'Policía o Guardia Civil (denuncia)'], ['aepd', 'La AEPD, si hay riesgo para los datos de los socios (lo notifica la asociación)'], ['atacante', 'Los atacantes, para negociar']] },
      { id: 'i3', titulo: 'Datos enviados a quien no debía', situacion: 'Una voluntaria ha enviado por error la lista completa de socios (nombres, teléfonos y direcciones) a una dirección de correo externa que no conoce.',
        primera: [['a', 'Avisar enseguida a la persona responsable de la asociación'], ['b', 'No decir nada y borrarlo de «Enviados»'], ['c', 'Reenviar la lista a la dirección correcta'], ['d', 'Publicar una disculpa en las redes de la asociación con la lista adjunta']],
        pasos: PASOS([['s4', 'Notificar a la AEPD en un máximo de 72 horas si hay riesgo para las personas'], ['s1', 'Avisar a la persona responsable'], ['s3', 'Valorar el riesgo para los socios afectados'], ['s5', 'Comunicarlo a los socios si el riesgo es alto y documentar la brecha'], ['s2', 'Pedir al destinatario que borre el correo y lo confirme']]),
        avisar: [['responsable', 'La persona responsable de la asociación'], ['destinatario', 'El destinatario del correo, para pedirle que lo borre'], ['aepd', 'La AEPD, si hay riesgo para las personas'], ['redes', 'Los seguidores en redes sociales']] },
    ],
  },
  clave: {
    i1: { primera: 'b', orden: ['s1', 's2', 's3', 's4', 's5'], avisar: ['contactos', 'incibe'], pista: 'Primero corta el acceso del intruso; después, refuerza y avisa.', explica: 'Recuperar el control (contraseña y sesiones) va primero; luego 2FA, revisar reenvíos y avisar. La AEPD no interviene en una cuenta personal.' },
    i2: { primera: 'c', orden: ['s1', 's2', 's3', 's4', 's5'], avisar: ['responsable', 'incibe', 'policia', 'aepd'], pista: 'Evita que se extienda y no conectes nada más al equipo.', explica: 'Aislar evita que se propague; no se paga; se conservan pruebas, se pide ayuda y se denuncia. Con datos de socios en riesgo, la asociación debe notificar a la AEPD.' },
    i3: { primera: 'a', orden: ['s1', 's2', 's3', 's4', 's5'], avisar: ['responsable', 'destinatario', 'aepd'], pista: 'Es una brecha de datos: quien decide y notifica es la persona responsable, y hay plazo.', explica: 'Es una brecha de datos personales: avisar a la responsable, limitar el daño, valorar el riesgo y notificar a la AEPD en 72 horas si lo hay (art. 33 RGPD).' },
  },
};

export const LABS = { [L1.id]: L1, [L2.id]: L2, [L3.id]: L3 };
export const publico = (id) => ({ tipo: LABS[id].tipo, ...LABS[id].publico });

const jaccard = (a, b) => { const A = new Set(a), B = new Set(b); if (!A.size && !B.size) return 1; return [...A].filter((x) => B.has(x)).length / new Set([...A, ...B]).size; };
const r2 = (n) => Math.round(n * 100) / 100;
const nivel = (n) => (n >= 95 ? 'excelente' : n >= 85 ? 'notable' : n >= 70 ? 'satisfactorio' : n >= 50 ? 'superado' : 'no superado');
const fin = (id, criterios) => {
  const nota = r2(criterios.reduce((s, c) => s + c.puntos, 0));
  return { lab: id, nota, superado: nota >= 50, nivel: nivel(nota), criterios };
};
// Reparte 100 entre n criterios con dos decimales y suma exacta.
const maximos = (n) => Array.from({ length: n }, (_, i) => (i < n - 1 ? r2(100 / n) : r2(100 - r2(100 / n) * (n - 1))));
const err = (codigo) => Object.assign(new Error(codigo), { codigo });

function corrige1(r) {
  const ms = L1.publico.mensajes, mx = maximos(ms.length), validos = new Set(INDICADORES.map(([i]) => i));
  return fin(L1.id, ms.map((m, i) => {
    const k = L1.clave[m.id], a = r?.[m.id] || {};
    const fraude = a.fraude === true ? true : a.fraude === false ? false : null;
    const senales = Array.isArray(a.senales) ? [...new Set(a.senales.filter((x) => validos.has(x)))] : [];
    let p = 0;
    if (fraude === k.fraude) p = k.fraude ? 0.6 + 0.4 * jaccard(senales, k.senales) : 1;
    const ok = p >= 0.999;
    return { id: m.id, criterio: `${m.canal} de ${m.de.replace(/\s*<.*>$/, '')}`, max: mx[i], puntos: r2(mx[i] * p),
      detalle: fraude === null ? 'Sin clasificar.' : ok ? k.explica : fraude !== k.fraude ? `Clasificación incorrecta. Pista: ${k.pista}` : `Bien clasificado, pero revisa las señales. Pista: ${k.pista}` };
  }));
}

function corrige2(r) {
  const aj = L2.publico.ajustes, n = aj.length + 1, mx = maximos(n);
  const crit = aj.map((x, i) => {
    const k = L2.clave.ajustes[x.id], v = r?.ajustes?.[x.id], p = k.puntos[v] ?? 0;
    return { id: x.id, criterio: x.titulo.replace(/:.*$/, ''), max: mx[i], puntos: r2(mx[i] * p), detalle: v == null ? 'Sin elegir.' : p >= 1 ? k.explica : `Se puede mejorar. Pista: ${k.pista}` };
  });
  const apps = L2.publico.permisos.apps, fallos = [];
  const sum = apps.reduce((s, a) => { const k = L2.clave.permisos[a.id], p = k.puntos[r?.permisos?.[a.id]] ?? 0; if (p < 1) fallos.push(`${a.app}: ${k.pista}`); return s + p; }, 0);
  crit.push({ id: 'permisos', criterio: 'Permisos de las apps', max: mx[n - 1], puntos: r2(mx[n - 1] * sum / apps.length), detalle: fallos.length ? `Revisa: ${fallos.join(' ')}` : 'Cada app tiene solo los permisos que necesita.' });
  return fin(L2.id, crit);
}

// Orden: proporcion de pares en el orden correcto (10 pares con 5 pasos).
function pares(dado, bueno) {
  if (!Array.isArray(dado) || dado.length !== bueno.length || new Set(dado).size !== bueno.length || !dado.every((x) => bueno.includes(x))) return 0;
  let bien = 0, total = 0;
  for (let i = 0; i < bueno.length; i++) for (let j = i + 1; j < bueno.length; j++) { total++; if (dado.indexOf(bueno[i]) < dado.indexOf(bueno[j])) bien++; }
  return bien / total;
}
function corrige3(r) {
  const cs = L3.publico.casos, mx = maximos(cs.length);
  return fin(L3.id, cs.map((c, i) => {
    const k = L3.clave[c.id], a = r?.[c.id] || {};
    const validos = new Set(c.avisar.map(([x]) => x));
    const avisar = Array.isArray(a.avisar) ? a.avisar.filter((x) => validos.has(x)) : [];
    const p = (a.primera === k.primera ? 0.4 : 0) + 0.4 * pares(a.orden, k.orden) + 0.2 * jaccard(avisar, k.avisar);
    return { id: c.id, criterio: c.titulo, max: mx[i], puntos: r2(mx[i] * p), detalle: p >= 0.999 ? k.explica : `Puedes mejorar. Pista: ${k.pista}` };
  }));
}

const CORRECTORES = { [L1.id]: corrige1, [L2.id]: corrige2, [L3.id]: corrige3 };
export function corrigeInteractivo(id, respuestas) {
  if (!CORRECTORES[id]) throw err('sin_corrector');
  if (!respuestas || typeof respuestas !== 'object' || Array.isArray(respuestas)) throw err('respuestas_no_validas');
  return CORRECTORES[id](respuestas);
}

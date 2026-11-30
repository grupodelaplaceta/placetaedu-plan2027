// Comprueba la conexion con Gmail y, si se indica una direccion, envia correos de ejemplo (datos ficticios, certificado marcado como muestra).
//   npm run gmail:probar                         solo comprueba las credenciales, no envia nada
//   npm run gmail:probar -- --a tu@correo        envia los nueve correos a esa direccion
//   ... --plantilla certificado                  solo uno: recordatorio, certificado, cisco_alta o notas_modulo
// No usa la base de datos ni la cola.
import { pathToFileURL } from 'node:url';
import { createGmail, gmailConfigurado } from '../api/_lib/email/gmail.mjs';
import { buildMime, rawGmail } from '../api/_lib/email/mime.mjs';
import { render, PLANTILLAS } from '../api/_lib/email/templates.mjs';
import { certificadoPdf } from './pdf.mjs';

const hoy = () => new Date().toISOString().slice(0, 10);
export function ejemplo(plantilla, site) {
  const base = { nombre: 'Persona de Ejemplo', curso: 'Curso de ejemplo', site, fecha: hoy() };
  const datos = {
    recordatorio: { dias: 10, hechas: 2, total: 8, siguiente: 'Unidad de ejemplo' },
    certificado: { codigo: 'PEDU-0000-MUESTRA', nota: 80, minimo: 50 },
    cisco_alta: { usuario: 'ejemplo@ejemplo.org', clase: 'Clase de ejemplo' },
    aviso: { titulo: 'Aviso de ejemplo', texto: 'Este es un aviso de ejemplo.' },
    matricula: { curso: 'Fundamentos de redes', horas: 20, fecha: '2026-11-30' },
    nota_final: { curso: 'Fundamentos de redes', nota: 82, minimo: 60, superado: true },
    boletin: { comercial: true, urlBaja: '#baja', cursos: [{ titulo: 'Fundamentos de redes', resumen: 'Cómo se conectan los equipos.', slug: 'fundamentos-de-redes' }, { titulo: 'Seguridad digital', resumen: 'Protege tus cuentas.', slug: 'seguridad-digital-basica' }, { titulo: 'Programación inicial', resumen: 'Tus primeros programas.', slug: 'introduccion-a-la-programacion' }] },
    mensaje: { asunto: 'Reunión de instructores', texto: 'Nos vemos el viernes.', comercial: false },
    notas_modulo: { modulo: 'Modulo de ejemplo', nota: 75, minimo: 50, modo: 'auto', actividades: [{ titulo: 'Actividad de ejemplo', peso: 100, nota: 75 }] }
  }[plantilla];
  const d = { ...base, ...datos }, r = render(plantilla, d);
  const adjuntos = plantilla !== 'certificado' ? [] : [{ filename: r.attachmentName, contentType: 'application/pdf',
    data: certificadoPdf({ nombre: d.nombre, curso: d.curso, horas: 10, fecha: d.fecha, codigo: d.codigo, nota: d.nota, minimo: d.minimo, modalidad: 'Curso abierto', cisco: false, muestra: true, firma: false, entidad: null }) }];
  return { ...r, subject: `[PRUEBA] ${r.subject}`, adjuntos };
}
export async function prueba(args, env = process.env, { fetchImpl = globalThis.fetch, log = console.log } = {}) {
  const valor = (n) => { const i = args.indexOf(n); if (i < 0) return null; const v = args[i + 1]; if (!v || v.startsWith('--')) throw new Error(`Falta el valor de ${n}`); return v; };
  const a = valor('--a'), una = valor('--plantilla');
  if (args.length !== [a, una].filter(Boolean).length * 2) throw new Error('Uso: npm run gmail:probar -- [--a correo] [--plantilla nombre]');
  if (una && !Object.hasOwn(PLANTILLAS, una)) throw new Error(`Plantilla desconocida. Disponibles: ${Object.keys(PLANTILLAS).join(', ')}`);
  if (!gmailConfigurado(env)) throw new Error(`Faltan en .env.local: ${['GMAIL_CLIENT_ID', 'GMAIL_CLIENT_SECRET', 'GMAIL_REFRESH_TOKEN', 'GMAIL_SENDER'].filter((k) => !env[k]).join(', ')}`);
  const gmail = createGmail(env, { fetchImpl });
  await gmail.accessToken();
  log('Credenciales correctas: Google ha renovado el acceso.');
  if (!a) { log('No se ha enviado nada. Para enviar los ejemplos anade: -- --a tu@correo'); return 0; }
  const site = String(env.PUBLIC_SITE_URL || 'https://edu.example.org').replace(/\/$/, '');
  let n = 0;
  for (const p of una ? [una] : Object.keys(PLANTILLAS)) {
    const m = ejemplo(p, site);
    await gmail.send(rawGmail(buildMime({ from: env.GMAIL_SENDER, to: a, subject: m.subject, text: m.text, html: m.html, attachments: m.adjuntos })));
    log(`Enviado: ${p}`); n++;
  }
  return n;
}
if (import.meta.url === pathToFileURL(process.argv[1] || '').href) prueba(process.argv.slice(2)).catch((e) => { console.error(e.message); process.exitCode = 1; });

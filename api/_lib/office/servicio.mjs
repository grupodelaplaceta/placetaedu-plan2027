// Logica de negocio de las dotaciones temporales de Microsoft 365 (docs/OFFICE-TEMP.md).
// Todas las dependencias se inyectan (repo, graph, pdf, correo) para poder probarlo sin red.
import { randomInt } from 'node:crypto';
import { GraphError } from './graph.mjs';

const MOTIVOS = new Set(['certificado_emitido', 'curso_finalizado', 'baja_manual', 'caducidad']);

/** nombre.apellido en ASCII y minusculas: «Íñigo de la Peña» -> «inigo.pena». */
export function baseUpn(nombre) {
  const t = String(nombre || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .split(/\s+/).map((x) => x.replace(/[^a-z0-9]/g, '')).filter(Boolean);
  const partes = t.length > 1 ? [t[0], t[t.length - 1]] : t;
  return (partes.join('.') || 'alumno').slice(0, 56).replace(/\.$/, '');
}

const GRUPOS = ['ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!#%+-=?@'];
/** Contrasena temporal de 16 caracteres con los cuatro tipos (politica de Entra ID). Nunca se guarda. */
export function passwordTemporal(n = 16) {
  const todos = GRUPOS.join('');
  const c = GRUPOS.map((g) => g[randomInt(g.length)]);
  while (c.length < n) c.push(todos[randomInt(todos.length)]);
  for (let i = c.length - 1; i > 0; i--) { const j = randomInt(i + 1); [c[i], c[j]] = [c[j], c[i]]; }
  return c.join('');
}

const texto = (e) => String(e?.message || e).slice(0, 500);

/**
 * @param {{ repo: object, graph: object, pdf: (d: object) => Buffer, correo: (m: object) => Promise<void>,
 *           config: { dominio: string, sku: string, planesDeshabilitados: string[], usageLocation: string,
 *                     purgar?: boolean, correoBaja?: boolean, urlOffice?: string }, ahora?: () => Date }} deps
 */
export function crearServicio({ repo, graph, pdf, correo, config, ahora = () => new Date() }) {
  const dominio = config.dominio.toLowerCase();
  const esNuestro = (upn) => typeof upn === 'string' && upn.toLowerCase().endsWith('@' + dominio);

  async function licencia() {
    const sku = (await graph.licencias()).find((s) => s.skuPartNumber === config.sku);
    if (!sku) throw new Error(`La licencia ${config.sku} no existe en el tenant`);
    const planes = new Map(sku.servicePlans.map((p) => [p.servicePlanName, p.servicePlanId]));
    const faltan = config.planesDeshabilitados.filter((p) => !planes.has(p));
    if (faltan.length) throw new Error(`Planes de servicio no encontrados en ${config.sku}: ${faltan.join(', ')}`);
    return { skuId: sku.skuId, libres: sku.libres, disabledPlans: config.planesDeshabilitados.map((p) => planes.get(p)) };
  }

  async function upnLibre(nombre) {
    const base = baseUpn(nombre);
    for (let i = 1; i <= 50; i++) {
      const upn = `${i === 1 ? base : base + i}@${dominio}`;
      if (!(await repo.upnUsado(upn)) && !(await graph.buscarUsuario(upn))) return upn;
    }
    throw new Error('No se encontro un nombre de cuenta libre');
  }

  /** Alta (o reanudacion) para una matricula. Idempotente: se puede repetir sin duplicar cuentas ni correos. */
  async function alta(enrollmentId) {
    const m = await repo.matricula(enrollmentId);
    if (!m) return { resultado: 'matricula_no_encontrada' };
    if (!m.curso.requiere_office_temp) return { resultado: 'no_aplica' };
    if (m.estado !== 'active') return { resultado: 'matricula_no_activa' };
    if (m.curso.ends_at && new Date(m.curso.ends_at) <= ahora()) return { resultado: 'curso_cerrado' };
    const al = await repo.alumno(m.usuario_id);
    if (!al || !al.email || !al.email_verificado) return { resultado: 'alumno_no_validado' };

    let d = await repo.vigente(m.usuario_id);
    if (d && d.enrollment_id !== enrollmentId) return { resultado: 'ya_tiene_dotacion', dotacion: d.id };
    if (d && d.estado === 'activa' && d.correo_enviado) return { resultado: 'ya_activa', dotacion: d.id };

    const lic = await licencia();
    if (!d) {
      if (lic.libres <= 0) return { resultado: 'sin_licencias' };
      try {
        d = await repo.crear({ usuario_id: m.usuario_id, curso_id: m.curso_id, enrollment_id: enrollmentId, email_personal: al.email, upn_microsoft: await upnLibre(al.nombre), estado: 'pendiente' });
      } catch (e) {
        if (!e.conflicto) throw e;
        const otra = await repo.vigente(m.usuario_id); // otra alta simultanea gano la carrera
        return { resultado: otra && otra.enrollment_id === enrollmentId ? 'en_curso' : 'ya_tiene_dotacion', dotacion: otra?.id };
      }
    }

    let password = null;
    try {
      if (!d.microsoft_user_id) {
        const existe = await graph.buscarUsuario(d.upn_microsoft); // creado en un intento anterior que no llego a guardarse
        if (existe) d = await repo.actualizar(d.id, { microsoft_user_id: existe.id });
        else {
          password = passwordTemporal();
          const u = await graph.crearUsuario({ upn: d.upn_microsoft, nombre: al.nombre, password, usageLocation: config.usageLocation });
          d = await repo.actualizar(d.id, { microsoft_user_id: u.id });
        }
      }
      if (d.estado !== 'activa') {
        await graph.asignarLicencia(d.microsoft_user_id, lic.skuId, lic.disabledPlans);
        d = await repo.actualizar(d.id, { estado: 'activa', ultimo_error: null });
      }
      if (!d.correo_enviado) {
        if (!password) { password = passwordTemporal(); await graph.cambiarPassword(d.microsoft_user_id, password); }
        const datos = { nombre: al.nombre, curso: m.curso.titulo, upn: d.upn_microsoft, password, fecha: ahora().toISOString().slice(0, 10), finCurso: m.curso.ends_at ? String(m.curso.ends_at).slice(0, 10) : null, urlOffice: config.urlOffice || 'https://www.office.com' };
        const doc = pdf(datos);
        if (!d.pdf_generado) d = await repo.actualizar(d.id, { pdf_generado: true });
        await correo({ para: al.email, ...correoAlta(datos), adjuntos: [{ nombre: 'cuenta-office-temporal.pdf', tipo: 'application/pdf', contenido: doc }] });
        d = await repo.actualizar(d.id, { correo_enviado: true });
      }
      return { resultado: 'activa', dotacion: d.id, upn: d.upn_microsoft };
    } catch (e) {
      await repo.actualizar(d.id, { estado: d.estado === 'activa' ? 'activa' : 'error', intentos: (d.intentos || 0) + 1, ultimo_error: texto(e) });
      return { resultado: 'error', dotacion: d.id, error: texto(e) };
    } finally { password = null; }
  }

  /** Baja: quita la licencia, borra la cuenta y marca la dotacion como borrada. Idempotente. */
  async function baja({ usuarioId, cursoId, motivo }) {
    if (!MOTIVOS.has(motivo)) throw new Error('Motivo de baja no valido: ' + motivo);
    const d = await repo.vigente(usuarioId);
    if (!d || d.curso_id !== cursoId) return { resultado: 'sin_dotacion' };
    return bajaDe(d, motivo);
  }

  async function bajaDe(d, motivo) {
    if (!esNuestro(d.upn_microsoft)) throw new Error(`Se rechaza borrar ${d.upn_microsoft}: no pertenece a @${dominio}`);
    try {
      let id = d.microsoft_user_id;
      if (!id) id = (await graph.buscarUsuario(d.upn_microsoft))?.id || null;
      if (id) {
        const u = await graph.buscarUsuario(id);
        if (u && u.userPrincipalName?.toLowerCase() !== d.upn_microsoft.toLowerCase()) throw new Error('El id de Microsoft no corresponde al UPN guardado');
        if (u) {
          const { skuId } = await licencia();
          await graph.quitarLicencia(id, skuId).catch((e) => { if (!(e instanceof GraphError && e.status === 400)) throw e; }); // 400: ya no la tenia
          await graph.borrarUsuario(id);
        }
        if (config.purgar !== false) await graph.purgarUsuario(id);
      }
      await repo.actualizar(d.id, { estado: 'borrada', fecha_baja: ahora().toISOString(), motivo_baja: motivo, ultimo_error: null });
      if (config.correoBaja && d.correo_enviado) {
        await correo({ para: d.email_personal, ...correoBaja({ upn: d.upn_microsoft, motivo }) }).catch(() => {}); // aviso opcional: no bloquea la baja
      }
      return { resultado: 'borrada', dotacion: d.id };
    } catch (e) {
      await repo.actualizar(d.id, { intentos: (d.intentos || 0) + 1, ultimo_error: texto(e) });
      return { resultado: 'error', dotacion: d.id, error: texto(e) };
    }
  }

  /** Trabajo programado: borra dotaciones de cursos cerrados o matriculas terminadas, da las altas nuevas y reintenta las fallidas. */
  async function barrido() {
    const res = { borradas: 0, altas: 0, errores: [] };
    for (const { dotacion, motivo } of await repo.paraBaja(ahora())) {
      const r = await bajaDe(dotacion, motivo);
      if (r.resultado === 'borrada') res.borradas++; else res.errores.push(r);
    }
    const matriculas = [...(await repo.altasPendientes()).map((d) => d.enrollment_id), ...(repo.altasNuevas ? await repo.altasNuevas() : [])];
    for (const eid of new Set(matriculas)) {
      const r = await alta(eid);
      if (r.resultado === 'activa') res.altas++; else if (r.resultado === 'error') res.errores.push(r);
    }
    return res;
  }

  return { alta, baja, barrido, licencia };
}

export function correoAlta({ nombre, curso, upn, password, finCurso, urlOffice }) {
  return {
    asunto: `Tu cuenta temporal de Office para «${curso}»`,
    texto: [
      `Hola, ${nombre}:`, '',
      `Para las prácticas del curso «${curso}» tienes una cuenta temporal de Microsoft 365 con las aplicaciones web de Office.`, '',
      `Entra en: ${urlOffice}`, `Usuario: ${upn}`, `Contraseña inicial: ${password}`,
      'Te pedirá cambiarla la primera vez que entres. No la compartas con nadie.', '',
      'IMPORTANTE: la cuenta es temporal. Se borrará, con todo su contenido, cuando termines el curso o se emita tu certificado' +
        (finCurso ? ` (y, como muy tarde, al cierre del curso el ${finCurso})` : '') + '.',
      'Descarga en tu equipo cualquier trabajo que quieras conservar antes de esa fecha: después no se puede recuperar.', '',
      'La cuenta no tiene correo electrónico. Úsala solo para el curso.', '',
      'Adjuntamos un PDF con estos datos y las condiciones de uso.', '',
      'PlacetaEDU · Departamento de Educación · Grupo de La Placeta'
    ].join('\n')
  };
}

export function correoBaja({ upn, motivo }) {
  const por = { certificado_emitido: 'se ha emitido tu certificado', curso_finalizado: 'el curso ha finalizado', baja_manual: 'se ha dado de baja manualmente', caducidad: 'ha caducado' }[motivo];
  return {
    asunto: 'Tu cuenta temporal de Office se ha dado de baja',
    texto: `Hola:\n\nComo ${por}, la cuenta temporal ${upn} se ha eliminado y ya no se puede usar.\n\nPlacetaEDU · Departamento de Educación · Grupo de La Placeta`
  };
}

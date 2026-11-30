// App Android: se identifica en el agente de usuario como «PlacetaEDUApp/26.27.1 (262701; tienda)».
// La web adopta el aspecto de aplicacion y comprueba si esa version sigue vigente.
const app = /PlacetaEDUApp\/([\d.]+)(?: \((\d+); (directo|tienda)\))?/.exec(navigator.userAgent);
if (app) arranca(app[1], Number(app[2] || 1));

function nodo(etiqueta, clase, texto) {
  const e = document.createElement(etiqueta);
  e.className = clase;
  if (texto) e.textContent = texto;
  return e;
}
function actualizar() {
  const a = nodo('a', 'btn main', 'Actualizar');
  a.href = '/app/actualizar.html';
  return a;
}
async function arranca(nombre, codigo) {
  document.documentElement.classList.add('en-app');
  if (location.pathname === '/' || location.pathname === '/index.html') { location.replace('/campus.html'); return; }
  const acceso = document.getElementById('c-acceso');
  const linea = acceso ? acceso.appendChild(nodo('p', 'app-version', `Versión ${nombre}`)) : null;
  if (!document.querySelector('.campus-real')) {
    const volver = nodo('button', 'app-volver', '← Volver');
    volver.type = 'button';
    volver.addEventListener('click', () => { if (history.length > 1) history.back(); else location.assign('/campus.html'); });
    document.body.prepend(volver);
  }
  let v;
  try {
    const r = await fetch('/app/version.json', { cache: 'no-store' });
    if (!r.ok) return;
    v = await r.json();
  } catch { return; }   // sin respuesta no se bloquea a nadie
  if (codigo < v.minimo) {
    const tapa = nodo('div', 'app-caducada');
    tapa.setAttribute('role', 'alertdialog');
    tapa.setAttribute('aria-label', 'Actualización necesaria');
    tapa.append(nodo('h2', '', 'Actualiza la app'), nodo('p', '', `La versión ${nombre} ya no está vigente. Instala la ${v.versionName} para seguir.`), actualizar());
    for (const hijo of document.body.children) hijo.inert = true;
    document.body.append(tapa);
  } else if (codigo < v.versionCode) {
    const aviso = nodo('div', 'app-nueva');
    aviso.setAttribute('role', 'status');
    aviso.append(nodo('span', '', `Hay una versión nueva (${v.versionName}).`), actualizar());
    document.getElementById('contenido')?.prepend(aviso);
    if (linea) linea.textContent = `Versión ${nombre} · hay una nueva`;
  } else if (linea) linea.textContent = `Versión ${nombre} · al día`;
}

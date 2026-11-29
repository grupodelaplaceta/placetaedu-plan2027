// Validacion de logos de centros (PNG o JPEG, hasta 1 MB). Se comprueba el contenido real, no solo la extension.
// Misma regla que el bucket center-logos de Supabase (supabase/migrations/0005_email.sql). Sin DOM.
(function (root) {
  'use strict';
  var MAX = 1048576, MIN_LADO = 64, MAX_LADO = 4000, MAX_PROPORCION = 6;
  function tipo(b) {
    if (b.length > 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47 && b[4] === 0x0d && b[5] === 0x0a && b[6] === 0x1a && b[7] === 0x0a) return 'image/png';
    if (b.length > 4 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'image/jpeg';
    return null;
  }
  function dimensiones(b, t) {
    if (t === 'image/png') { if (b.length < 24) return null; return { ancho: ((b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19]) >>> 0, alto: ((b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23]) >>> 0, componentes: 3 }; }
    var p = 2;
    while (p + 9 < b.length) {
      if (b[p] !== 0xff) { p++; continue; }
      var m = b[p + 1];
      if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) return { alto: (b[p + 5] << 8) | b[p + 6], ancho: (b[p + 7] << 8) | b[p + 8], componentes: b[p + 9] };
      p += 2 + ((b[p + 2] << 8) | b[p + 3]);
    }
    return null;
  }
  function validar(bytes, mimeDeclarado, tamano) {
    var n = tamano != null ? tamano : bytes.length;
    if (!n) return { ok: false, error: 'El archivo está vacío.' };
    if (n > MAX) return { ok: false, error: 'El logo pesa más de 1 MB. Reduce su tamaño.' };
    var t = tipo(bytes);
    if (!t) return { ok: false, error: 'Formato no válido: sube un PNG o un JPEG.' };
    if (mimeDeclarado && mimeDeclarado !== t) return { ok: false, error: 'El contenido del archivo no coincide con su extensión.' };
    var d = dimensiones(bytes, t);
    if (!d || !d.ancho || !d.alto) return { ok: false, error: 'No se puede leer el tamaño de la imagen.' };
    if (d.componentes === 4) return { ok: false, error: 'JPEG en CMYK no admitido: expórtalo en RGB.' };
    if (d.ancho < MIN_LADO || d.alto < MIN_LADO / 2) return { ok: false, error: 'El logo es demasiado pequeño (mínimo ' + MIN_LADO + ' px de ancho).' };
    if (d.ancho > MAX_LADO || d.alto > MAX_LADO) return { ok: false, error: 'El logo es demasiado grande (máximo ' + MAX_LADO + ' px por lado).' };
    if (Math.max(d.ancho / d.alto, d.alto / d.ancho) > MAX_PROPORCION) return { ok: false, error: 'Proporción no válida: el logo es demasiado alargado.' };
    return { ok: true, tipo: t, ancho: d.ancho, alto: d.alto };
  }
  var api = { validar: validar, tipo: tipo, dimensiones: dimensiones, MAX: MAX };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.Logos = api;
})(typeof window !== 'undefined' ? window : globalThis);

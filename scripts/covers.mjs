// Iconos propios (trazo redondeado y relleno suave) para cursos y menus. La roseta de marca NO se dibuja aqui: se usa el archivo original img/rosette-edu.png.
const G = {
  more: '<circle cx="20" cy="50" r="8" fill="currentColor"/><circle cx="50" cy="50" r="8" fill="currentColor"/><circle cx="80" cy="50" r="8" fill="currentColor"/>',
  network: '<rect x="36" y="10" width="28" height="22" rx="6" fill="currentColor" fill-opacity=".18"/><rect x="8" y="66" width="28" height="22" rx="6" fill="currentColor" fill-opacity=".18"/><rect x="64" y="66" width="28" height="22" rx="6" fill="currentColor" fill-opacity=".18"/><path d="M50 32v17M22 66V49h56v17"/><circle cx="50" cy="49" r="5" fill="currentColor" stroke="none"/>',
  shield: '<path d="M50 9 83 21v27c0 21-14 35-33 43-19-8-33-22-33-43V21z" fill="currentColor" fill-opacity=".18"/><path d="m35 49 11 11 20-22"/>',
  spark: '<path d="M42 18c3 22 10 29 32 32-22 3-29 10-32 32-3-22-10-29-32-32 22-3 29-10 32-32z" fill="currentColor" fill-opacity=".18"/><path d="M76 10v22M65 21h22"/><circle cx="78" cy="78" r="6" fill="currentColor" stroke="none"/>',
  sheet: '<rect x="10" y="12" width="80" height="76" rx="8" fill="currentColor" fill-opacity=".18"/><path d="M10 32h80M36 12v76M10 52h80M10 70h80"/><path d="M52 78V64M64 78V58M76 78V46" stroke-width="7"/>',
  doc: '<path d="M22 10h38l18 18v62H22z" fill="currentColor" fill-opacity=".18"/><path d="M60 10v18h18M34 46h32v30H34zM34 61h32M50 46v30"/>',
  lock: '<rect x="20" y="42" width="60" height="46" rx="10" fill="currentColor" fill-opacity=".18"/><path d="M33 42V30a17 17 0 0 1 34 0v12M50 66v9"/><circle cx="50" cy="61" r="6" fill="currentColor" stroke="none"/>',
  code: '<rect x="8" y="16" width="84" height="68" rx="10" fill="currentColor" fill-opacity=".18"/><path d="M8 34h84M34 48 22 59l12 11M66 48l12 11-12 11M56 45 44 73"/>',
  person: '<circle cx="50" cy="31" r="18" fill="currentColor" fill-opacity=".18"/><path d="M17 89c1-23 15-32 33-32s32 9 33 32z" fill="currentColor" fill-opacity=".18"/>',
  terminal: '<rect x="9" y="16" width="82" height="68" rx="10" fill="currentColor" fill-opacity=".18"/><path d="m25 36 15 14-15 14M49 66h26"/>',
  screen: '<rect x="9" y="15" width="82" height="54" rx="8" fill="currentColor" fill-opacity=".18"/><path d="M50 69v17M32 86h36M34 42l11 11 22-23"/>',
  briefcase: '<rect x="10" y="30" width="80" height="56" rx="10" fill="currentColor" fill-opacity=".18"/><path d="M35 30V19a6 6 0 0 1 6-6h18a6 6 0 0 1 6 6v11M10 52c24 12 56 12 80 0M50 54v13"/>',
  megaphone: '<path d="M14 39h18l40-23v64L32 59H14z" fill="currentColor" fill-opacity=".18"/><path d="m28 60 7 26h13l-6-22M83 37c6 6 6 16 0 22"/>',
  rocket: '<path d="M50 8c18 13 24 32 17 56H33C26 40 32 21 50 8z" fill="currentColor" fill-opacity=".18"/><circle cx="50" cy="35" r="8"/><path d="M34 49 18 63v17l17-10M66 49l16 14v17L65 70M50 74v17"/>',
  book: '<path d="M50 24C38 15 24 14 12 17v62c12-3 26-2 38 7 12-9 26-10 38-7V17c-12-3-26-2-38 7z" fill="currentColor" fill-opacity=".18"/><path d="M50 24v62"/>',
  plus: '<circle cx="50" cy="50" r="39" fill="currentColor" fill-opacity=".18"/><path d="M50 32v36M32 50h36"/>',
  calendar: '<rect x="13" y="20" width="74" height="68" rx="10" fill="currentColor" fill-opacity=".18"/><path d="M13 40h74M32 10v18M68 10v18M32 57h8M58 57h8M32 72h8M58 72h8"/>',
  bell: '<path d="M24 66V43a26 26 0 0 1 52 0v23l9 11H15z" fill="currentColor" fill-opacity=".18"/><path d="M40 86c4 7 16 7 20 0"/>',
  award: '<circle cx="50" cy="38" r="28" fill="currentColor" fill-opacity=".18"/><path d="m38 38 9 9 17-18M32 61l-8 29 26-13 26 13-8-29"/>',
  board: '<rect x="12" y="14" width="76" height="50" rx="8" fill="currentColor" fill-opacity=".18"/><path d="M28 34h44M28 47h27M50 64v10M32 90l18-16 18 16"/>',
  sliders: '<path d="M14 25h72M14 50h72M14 75h72"/><circle cx="64" cy="25" r="10" fill="currentColor"/><circle cx="34" cy="50" r="10" fill="currentColor"/><circle cx="58" cy="75" r="10" fill="currentColor"/>',
  help: '<circle cx="50" cy="50" r="39" fill="currentColor" fill-opacity=".18"/><path d="M38 39c1-17 25-17 25-1 0 10-13 10-13 22"/><circle cx="50" cy="73" r="5" fill="currentColor" stroke="none"/>'
};
export const glyphInner = (name) => { if (!G[name]) throw new Error('Icono desconocido: ' + name); return G[name]; };
export const glyph = (name) => { if (!G[name]) throw new Error('Icono desconocido: ' + name); return glyphSvg(name); };
const glyphSvg = (name) => `<svg class="glyph" viewBox="0 0 100 100" width="96" height="96" aria-hidden="true" focusable="false">${G[name]}</svg>`;

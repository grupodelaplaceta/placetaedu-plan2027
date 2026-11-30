# Graficos de la ficha de Google Play: capturas reales de la web en modo app, con datos ficticios, sobre la marca.
# Requiere Playwright y Pillow (no son dependencias del proyecto). Uso: npm run build && python3 scripts/play-graficos.py SALIDA
import base64, functools, http.server, json, sys, threading
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

R = Path(__file__).resolve().parent.parent
SAL = Path(sys.argv[1]); SAL.mkdir(parents=True, exist_ok=True)
CURSOS = json.loads((R / 'src/data/courses.json').read_text())
K = json.loads((R / 'supabase/contenidos/seguridad-digital-basica.json').read_text())['unidades']
ID = lambda n: f'10000000-0000-0000-0000-{n:012d}'
ELEGIDOS = ['primeros-pasos-con-ia', 'seguridad-digital-basica', 'ofimatica-para-el-dia-a-dia', 'introduccion-a-la-programacion', 'competencia-digital-para-el-empleo']
cursos = [dict(next(c for c in CURSOS if c['slug'] == s), id=ID(i + 1), status='published') for i, s in enumerate(ELEGIDOS)]
acts = [{'id': ID(100 + i), 'course_id': ID(2), 'module_id': ID(50), 'position': i, 'kind': k, 'title': t, 'content': c, 'required': True, 'graded': k == 'quiz'} for i, (k, t, c) in enumerate([
    ('theory', 'Contraseñas y gestores', {'bloques': K['Contraseñas y gestores']['bloques']}), ('quiz', 'Detecta el fraude', {})])]
preguntas = [{'question_id': f'q{i}', 'prompt': x['q'], 'options': [{'id': 'abcd'[n], 'text': t} for n, t in enumerate(x['o'])]} for i, x in enumerate(K['Detecta el fraude']['preguntas'])]

def api(r):
    u = r.request.url.split('.invalid')[1]
    if '/registrations' in u: d = [{'user_id': ID(9)}]
    elif '/enrollments' in u: d = [{'id': ID(200 + i), 'status': 'active', 'course_id': c['id'], 'courses': c} for i, c in enumerate(cursos[:3])]
    elif '/activities' in u: d = acts
    elif '/activity_progress' in u: d = [{'activity_id': ID(100), 'score': None}]
    elif '/profiles' in u: d = [{'display_name': 'Marta Puig', 'email_news_at': '2026-11-01'}]
    elif 'course_grade' in u: d = [{'average': 86, 'graded_weight': 50, 'passing_grade': 50}]
    elif '/modules' in u: d = [{'id': ID(50), 'title': 'Cuentas seguras'}]
    elif 'quiz_get' in u: d = preguntas
    elif '/certificates' in u: d = [{'verification_code': 'PEDU-2026-EJEMPLO1', 'issued_at': '2026-11-20T10:00:00Z', 'revoked_at': None, 'courses': {'title': 'Primeros pasos con IA'}},
                                    {'verification_code': 'PEDU-2026-EJEMPLO2', 'issued_at': '2026-10-02T10:00:00Z', 'revoked_at': None, 'courses': {'title': 'Ofimática para el día a día'}}]
    elif 'verify_certificate' in u: d = [{'valid': True, 'holder_name': 'Marta Puig', 'course_title': 'Primeros pasos con IA', 'issued_at': '2026-11-20'}]
    elif '/courses' in u: d = cursos
    elif 'my_calendar' in u: d = [{'course_id': ID(2), 'course_title': 'Seguridad digital básica', 'title': t, 'at': f, 'kind': k} for t, f, k in [('Detecta el fraude', '2026-12-04T17:00:00Z', 'due'), ('Examen final', '2026-12-11T17:00:00Z', 'exam')]]
    else: d = []
    r.fulfill(status=200, headers={'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,PATCH'}, json=d)

class Mudo(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Mudo, directory=str(R / 'dist')))
threading.Thread(target=srv.serve_forever, daemon=True).start()
URL = f'http://127.0.0.1:{srv.server_port}/'
uri = lambda b: 'data:image/png;base64,' + base64.b64encode(b).decode()
LOGO = uri((R / 'src/img/logo.png').read_bytes()); ROSETA = uri((R / 'src/img/rosette-edu.png').read_bytes())
VERSION = json.loads((R / 'src/app/version.json').read_text())

def captura(b, ancho, alto, escala):
    pg = b.new_page(viewport={'width': ancho, 'height': alto}, device_scale_factor=escala, user_agent=f"Mozilla/5.0 PlacetaEDUApp/{VERSION['versionName']} ({VERSION['versionCode']}; tienda)")
    pg.route('**/js/config.js', lambda r: r.fulfill(content_type='text/javascript', body="export default {supabaseUrl:'https://simulado.invalid',anonKey:'ficticia'};"))
    pg.route('https://simulado.invalid/**', api); pg.route('**/api/postbecas', lambda r: r.fulfill(json={'ok': True}))
    dentro = [False]
    pg.route('**/api/auth/sesion', lambda r: r.fulfill(json={'user': {'id': ID(9)}, 'access_token': 'f', 'expires_in': 600}) if dentro[0] else r.fulfill(json={}, status=401))
    foto = {}
    def toma(n, desde=None):
        pg.wait_for_load_state('networkidle'); pg.evaluate('document.fonts.ready'); pg.wait_for_timeout(700)
        pg.evaluate('document.activeElement && document.activeElement.blur()')
        if desde:   # deja el contenido principal arriba, bajo la barra superior
            desde.evaluate("e=>scrollTo({top:e.getBoundingClientRect().top+scrollY-108,behavior:'instant'})"); pg.wait_for_timeout(300)
        foto[n] = pg.screenshot()
    estrecho = ancho < 700
    pg.goto(URL + 'campus.html'); pg.get_by_role('button', name='Continuar con Google').wait_for(); toma('acceso')
    dentro[0] = True; pg.goto(URL + 'campus.html?v=1'); pg.get_by_text('Hola, Marta').wait_for(); pg.get_by_role('link', name='Continuar', exact=True).first.wait_for(); toma('inicio')
    for h, n, t in [('catalogo', 'catalogo', 'Cursos abiertos'), ('calendario', 'calendario', 'Examen final')]:
        pg.evaluate('h=>location.hash=h', h); pg.get_by_text(t).first.wait_for(); toma(n, pg.get_by_text(t).first if n == 'catalogo' and estrecho else None)
    pg.evaluate('h=>location.hash=h', f'curso/{ID(2)}/{ID(100)}'); titulo = pg.get_by_role('heading', name='Contraseñas y gestores').first; titulo.wait_for(); toma('leccion', titulo if estrecho else None)
    pg.evaluate('h=>location.hash=h', f'curso/{ID(2)}/{ID(101)}'); pg.locator('fieldset').first.wait_for(); pg.get_by_text('Compruebo el envío en la web oficial').click()
    toma('test', pg.get_by_role('heading', name='Detecta el fraude').first)
    pg.goto(URL + 'verificar.html?codigo=PEDU-2026-0A7F3C'); pg.get_by_text('Marta Puig').wait_for(); toma('certificado')
    pg.close(); return foto

PANTALLAS = [  # archivo, titular, resaltado, texto, fondo, tinta, acento
    ('inicio', 'Sigue donde', 'lo dejaste', 'Tus cursos y tu progreso, siempre a mano', '#260f5f', '#ffffff', '#6c75ff'),
    ('catalogo', 'Aprende', 'lo digital', 'IA, seguridad, ofimática, programación y más', '#6c75ff', '#ffffff', '#120845'),
    ('leccion', 'Lecciones', 'claras', 'Avanza a tu ritmo, unidad a unidad', '#f1f0ff', '#1b0a5e', '#6c75ff'),
    ('test', 'Ponte', 'a prueba', 'Cuestionarios para comprobar lo aprendido', '#150a45', '#ffffff', '#6c75ff'),
    ('certificado', 'Certificados', 'verificables', 'Compruébalos al momento con su código', '#6c75ff', '#ffffff', '#120845'),
    ('calendario', 'Que no se', 'te pase', 'Entregas y exámenes en tu calendario', '#f1f0ff', '#1b0a5e', '#6c75ff'),
    ('acceso', 'Tu campus,', 'en el bolsillo', 'Entra con Google o PlacetaID', '#260f5f', '#ffffff', '#6c75ff')]
LEGAL = 'Pantallas con datos ficticios. La disponibilidad y las condiciones de cada curso se indican en su ficha. Los certificados de PlacetaEDU no equivalen a una titulación oficial. Condiciones y privacidad en edu.laplaceta.org'
BASE = "@font-face{font-family:Sora;src:url(fonts/Sora-Variable.woff2);font-weight:100 800}@font-face{font-family:PJ;src:url(fonts/PlusJakartaSans-Variable.woff2);font-weight:200 800}*{margin:0;padding:0;box-sizing:border-box}body{overflow:hidden;-webkit-font-smoothing:antialiased}"

# Aparatos (en el lienzo de 1080x1920): ancho y alto de la pantalla, marco, radios y barras
TEL = dict(w=640, h=1320, marco=18, r=78, estado=58, gesto=34, camara=True)
TAB = dict(w=840, h=1300, marco=30, r=46, estado=40, gesto=26, camara=False)

def pinta(pg, html, ancho, alto, destino):
    (R / 'dist/_play.html').write_text(f'<!DOCTYPE html><meta charset="utf-8"><style>{BASE}</style>{html}')
    pg.set_viewport_size({'width': ancho, 'height': alto}); pg.goto(URL + f'_play.html?{destino.parent.name}-{destino.name}'); pg.evaluate('document.fonts.ready'); pg.wait_for_load_state('networkidle'); pg.wait_for_timeout(150)
    pg.screenshot(path=str(destino)); Image.open(destino).convert('RGB').save(destino, optimize=True)

def aparato(foto, d, x, y):
    w, h, m, r = d['w'], d['h'], d['marco'], d['r']
    W, H = w + 2 * m, h + 2 * m
    iconos = '<svg width="112" height="22" viewBox="0 0 112 22" fill="#fff"><path d="M0 18h5v4H0zM8 13h5v9H8zM16 7h5v15h-5zM24 1h5v21h-5z"/><path d="M38 8q16-14 32 0L54 22z"/><rect x="80" y="4" width="27" height="15" rx="4"/><rect x="108" y="8" width="4" height="7" rx="2"/></svg>'
    camara = f'<div style="position:absolute;left:{W // 2 - 15}px;top:{m + 14}px;width:30px;height:30px;border-radius:50%;background:#05030c;border:6px solid #171227"></div>' if d['camara'] else ''
    botones = ''.join(f'<div style="position:absolute;left:{l}px;top:{t}px;width:10px;height:{a}px;border-radius:5px;background:#4b4568"></div>' for l, t, a in [(W - 3, 250, 90), (W - 3, 380, 170)]) if d['camara'] else ''
    return f"""<div style="position:absolute;left:{x}px;top:{y}px;width:{W}px;height:{H}px">{botones}
<div style="position:absolute;inset:0;border-radius:{r}px;background:#8d87ad"></div><div style="position:absolute;inset:3px;border-radius:{r - 3}px;background:#2b2641"></div><div style="position:absolute;inset:7px;border-radius:{r - 7}px;background:#07050f"></div>
<div style="position:absolute;left:{m}px;top:{m}px;width:{w}px;height:{h}px;border-radius:{r - m}px;overflow:hidden;background:#f1f0ff">
<div style="height:{d['estado']}px;background:#260f5f;color:#fff;font:700 {int(d['estado'] * .42)}px PJ;display:flex;align-items:center;justify-content:space-between;padding:0 {40 if d['camara'] else 26}px"><span>9:41</span><span style="display:flex;transform:scale(.8);transform-origin:right">{iconos}</span></div>
<img src="{uri(foto)}" style="display:block;width:{w}px;height:{h - d['estado'] - d['gesto']}px">
<div style="height:{d['gesto']}px;background:#260f5f;display:flex;align-items:center;justify-content:center"><div style="width:{w // 3}px;height:7px;border-radius:4px;background:#fff"></div></div></div>{camara}</div>"""

def cartel(foto, titular, resaltado, texto, fondo, tinta, acento, d, i):
    claro = fondo == '#f1f0ff'
    forma = '#e4e5ff' if claro else ('#7d85ff' if fondo == '#6c75ff' else '#32187a')
    W = d['w'] + 2 * d['marco']
    circulos = f'<div style="position:absolute;width:620px;height:620px;border-radius:50%;background:{forma};{"left:-300px" if i % 2 else "right:-300px"};top:720px"></div><div style="position:absolute;width:300px;height:300px;border-radius:50%;background:{forma};{"right:-130px" if i % 2 else "left:-130px"};top:-110px"></div>'
    return f"""<body style="width:1080px;height:1920px;background:{fondo};color:{tinta};font-family:PJ;position:relative">{circulos}
<div style="position:absolute;top:50px;left:0;right:0;display:flex;justify-content:center"><div style="background:#fff;border-radius:99px;padding:13px 30px;display:flex"><img src="{LOGO}" style="height:58px"></div></div>
<h1 style="position:absolute;top:164px;left:40px;right:40px;text-align:center;font:800 108px/1.02 Sora;letter-spacing:-.045em">{titular}<br><span style="color:{acento}">{resaltado}</span></h1>
<p style="position:absolute;top:412px;left:60px;right:60px;text-align:center;font:600 36px/1.3 PJ">{texto}</p>
{aparato(foto, d, (1080 - W) // 2, 488)}
<p style="position:absolute;bottom:14px;left:90px;right:90px;text-align:center;font:500 15px/1.35 PJ">{LEGAL}</p></body>"""

with sync_playwright() as p:
    b = p.chromium.launch(); lienzo = b.new_page()
    ESCALA = 4 / 3   # salida 1440x2560, nitida y dentro de los limites de Play
    for carpeta, ancho_css, d in [('telefono', 390, TEL), ('tablet-7', 600, TAB), ('tablet-10', 800, TAB)]:
        alto = d['h'] - d['estado'] - d['gesto']
        fotos = captura(b, ancho_css, round(ancho_css * alto / d['w']), d['w'] * ESCALA / ancho_css)
        (SAL / carpeta).mkdir(parents=True, exist_ok=True)
        hoja = b.new_page(device_scale_factor=ESCALA)
        for i, (n, *resto) in enumerate(PANTALLAS, 1):
            pinta(hoja, cartel(fotos[n], *resto, d, i), 1080, 1920, SAL / carpeta / f'{i}-{n}.png')
        hoja.close()
    pinta(lienzo, f'''<body style="width:1024px;height:500px;background:#260f5f;color:#fff;position:relative">
<div style="position:absolute;left:64px;top:62px;background:#fff;border-radius:22px;padding:18px 28px;display:flex"><img src="{LOGO}" style="height:74px"></div>
<h1 style="position:absolute;left:64px;top:218px;font:800 62px/1.08 Sora;letter-spacing:-.035em">Aprende lo digital.<br><span style="color:#b9bdff">Demuéstralo.</span></h1>
<p style="position:absolute;left:64px;top:388px;font:600 25px PJ">Cursos, progreso y certificados en tu móvil</p>
<div style="position:absolute;right:-70px;top:60px;width:380px;height:380px;border-radius:50%;background:#6c75ff"></div>
<div style="position:absolute;right:0;top:100px;width:300px;height:300px;border-radius:50%;background:#fff;display:flex;align-items:center;justify-content:center"><img src="{ROSETA}" style="width:240px"></div></body>''', 1024, 500, SAL / 'grafico-destacado-1024x500.png')
    pinta(lienzo, f'<body style="width:512px;height:512px;background:#fff;display:flex;align-items:center;justify-content:center"><img src="{ROSETA}" style="width:400px"></body>', 512, 512, SAL / 'icono-512.png')
    b.close()
(R / 'dist/_play.html').unlink(); srv.shutdown()
print('ok', SAL)

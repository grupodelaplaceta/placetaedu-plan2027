"""Genera las miniaturas PNG de los correos a partir de las portadas SVG (los programas de correo no muestran SVG).
Uso: npm run build && python3 scripts/miniaturas.py   (necesita Playwright; no es dependencia del proyecto)."""
from pathlib import Path
from playwright.sync_api import sync_playwright

raiz = Path(__file__).resolve().parent.parent
destino = raiz / 'src/img/miniaturas'
roseta = (raiz / 'src/img/rosette-edu.png').resolve().as_uri()
with sync_playwright() as p:
    navegador = p.chromium.launch()
    pagina = navegador.new_page(viewport={'width': 480, 'height': 300}, device_scale_factor=2)
    for svg in sorted((raiz / 'dist/covers').glob('*.svg')):
        pagina.goto(svg.as_uri())
        pagina.screenshot(path=destino / f'{svg.stem}.png')
    # Portada generica: cursos creados despues, sin miniatura propia.
    generica = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 300" width="480" height="300"><rect width="480" height="300" fill="#e4e5ff"/>'
                f'<image x="129" y="39" width="222" height="222" href="{roseta}"/></svg>')
    temporal = raiz / 'dist/covers/_generica.svg'
    temporal.write_text(generica)
    pagina.goto(temporal.as_uri())
    pagina.wait_for_load_state('networkidle')
    pagina.screenshot(path=destino / 'generica.png')
    temporal.unlink()
    navegador.close()

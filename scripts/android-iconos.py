# Genera el icono y el logo de la app a partir de los originales de la web (sin modificarlos). Requiere Pillow.
from pathlib import Path
from PIL import Image

R = Path(__file__).resolve().parent.parent
res = R / 'android/res'
roseta = Image.open(R / 'src/img/rosette-edu.png').convert('RGBA')

def lienzo(lado, ancho, fondo):
    im = Image.new('RGBA', (lado, lado), fondo)
    r = roseta.resize((ancho, round(ancho * roseta.height / roseta.width)), Image.LANCZOS)
    im.alpha_composite(r, ((lado - r.width) // 2, (lado - r.height) // 2))
    return im

lienzo(432, 258, (0, 0, 0, 0)).save(res / 'mipmap-xxxhdpi/ic_frente.png')   # icono adaptable (Android 8+)
lienzo(192, 168, (255, 255, 255, 255)).save(res / 'mipmap-xxxhdpi/ic_launcher.png')   # Android 7
Image.open(R / 'src/img/logo.png').save(res / 'drawable-nodpi/logo.png')

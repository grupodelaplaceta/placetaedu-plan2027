# Genera la plantilla de LAB-EXC-01 (src/descargas) y los libros de prueba del corrector (tests/fixtures/lab).
# Uso: python3 scripts/lab-excel.py   (requiere openpyxl)
from openpyxl import Workbook
from openpyxl.chart import BarChart, Reference
from openpyxl.styles import Font, PatternFill, Alignment
import os, sys
RAIZ = os.path.join(os.path.dirname(__file__), '..')
ING = [('Inscripciones', 30, 6), ('Patrocinador A', 1, 100), ('Patrocinador B', 1, 75), ('Donaciones', 1, 50)]
GAS = [('Alquiler de instalaciones', 1, 80), ('Material deportivo', 1, 65), ('Agua', 30, 0.5), ('Medallas', 30, 1.5), ('Publicidad', 1, 25), ('Alimentación', 30, 2)]
EUR = '#,##0.00 "€"'
CAB = ['Concepto', 'Unidades', 'Precio unitario', 'Total']

def hoja(ws, filas, color, modo):
    ws.append(CAB)
    for c in ws[1]:
        c.font = Font(bold=True)
        if modo != 'plantilla': c.font = Font(bold=True, color='FFFFFF'); c.fill = PatternFill('solid', fgColor=color)   # en la plantilla, el color lo pone el alumnado
    for i, (n, u, p) in enumerate(filas, start=2):
        if modo == 'plantilla': ws.append([None, None, None, None]); continue
        total = u * p if modo == 'manual' else f'=B{i}*C{i}'
        ws.append([n, u, p, total])
        ws.cell(i, 3).number_format = EUR; ws.cell(i, 4).number_format = EUR
    for l, a in zip('ABCD', (28, 11, 16, 14)): ws.column_dimensions[l].width = a

def libro(modo, ruta):
    wb = Workbook(); wi = wb.active; wi.title = 'Ingresos'
    hoja(wi, ING, '1B7F3B', modo)
    wg = wb.create_sheet('Gastos'); hoja(wg, GAS, 'B3261E', modo)
    wr = wb.create_sheet('Resumen')
    wr['A1'] = 'Nombre del evento'; wr['B1'] = 'Jornada deportiva' if modo != 'plantilla' else None
    etiquetas = ['Ingresos totales', 'Gastos totales', 'Saldo', 'Porcentaje de gasto', 'Estado']
    for i, t in enumerate(etiquetas, start=2): wr.cell(i, 1, t).font = Font(bold=True)
    wr.column_dimensions['A'].width = 24; wr.column_dimensions['B'].width = 18
    if modo == 'formulas':
        wr['B2'] = '=SUM(Ingresos!D2:D5)'; wr['B3'] = '=SUM(Gastos!D2:D7)'; wr['B4'] = '=B2-B3'; wr['B5'] = '=B3/B2'; wr['B6'] = '=IF(B4>=0,"Superávit","Déficit")'
    elif modo == 'manual':
        wr['B2'] = 405; wr['B3'] = 290; wr['B4'] = 115; wr['B5'] = 0.716; wr['B6'] = 'Superávit'
    elif modo == 'mitad':
        wr['B2'] = '=Ingresos!D2+Ingresos!D3+Ingresos!D4+Ingresos!D5'; wr['B3'] = 290; wr['B4'] = '=B2-B3'; wr['B5'] = '=B3/B2'; wr['B6'] = 'Superávit'
    for r in (2, 3, 4): wr.cell(r, 2).number_format = EUR
    wr['B5'].number_format = '0.00%'
    if modo in ('formulas',):
        g = BarChart(); g.title = 'Ingresos y gastos'; g.y_axis.title = 'Euros'
        g.add_data(Reference(wr, min_col=2, min_row=2, max_row=3)); g.set_categories(Reference(wr, min_col=1, min_row=2, max_row=3))
        wr.add_chart(g, 'D2')
    if modo == 'plantilla':
        wr['A8'] = 'Instrucciones: completa Ingresos y Gastos con los datos del caso práctico, calcula cada Total con una fórmula (unidades × precio) y rellena el resumen con SUMA, el saldo, el porcentaje y una fórmula SI. Añade un gráfico de ingresos y gastos.'
        wr['A8'].alignment = Alignment(wrap_text=True); wr.merge_cells('A8:F12')
    wb.save(ruta)

libro('plantilla', os.path.join(RAIZ, 'src/descargas/LAB-EXC-01_plantilla.xlsx'))
if '--solo-plantilla' not in sys.argv:
    for m in ('formulas', 'manual', 'mitad'): libro(m, os.path.join(RAIZ, f'tests/fixtures/lab/{m}.xlsx'))
print('ok')

#!/usr/bin/env python3
# Parser del PDF «Consulta clientes» (pdftotext -bbox). La tabla es ancha y el
# PDF la parte en 3 bandas de columnas que corren seguidas (la 2.ª y la 3.ª
# empiezan con su encabezado a mitad de página). Se juntan por número de fila.
#   uso: python3 -I parse_clientes.py <clientes_bbox.html> <salida.csv>
import csv
import html
import re
import sys
from collections import defaultdict

src, out = sys.argv[1], sys.argv[2]
txt = open(src, encoding='utf-8').read()
pages = txt.split('<page ')[1:]
word_re = re.compile(r'xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</word>')

lines = []  # (page, y, [(x0, x1, text)])
for pi, pg in enumerate(pages, 1):
    by_y = defaultdict(list)
    for m in word_re.finditer(pg):
        x0, y0, x1, _, t = m.groups()
        by_y[round(float(y0), 1)].append((float(x0), float(x1), html.unescape(t)))
    for y in sorted(by_y):
        lines.append((pi, y, sorted(by_y[y])))

def text(ws):
    return ' '.join(w[2] for w in ws)

# Encabezados de cada banda
HDR = {
    1: lambda ws: text(ws).startswith('Código Código Barras'),
    2: lambda ws: text(ws).startswith('Escalera Piso Puerta'),
    3: lambda ws: 'Pedidos' in text(ws) and 'Ped.' in text(ws),
}
band = 0
hdr_cols = {}
rows = {1: [], 2: [], 3: []}
skipped = []
for pi, y, ws in lines:
    t = text(ws)
    hit = next((b for b, f in HDR.items() if f(ws)), None)
    if hit:
        band = hit
        hdr_cols[band] = [(round(w[0]), w[2]) for w in ws]
        continue
    if band == 0:
        continue
    # pie de página (número de página centrado) y fecha / título
    if re.fullmatch(r'\d{1,4}', t) and 300 < ws[0][0] < 520:
        continue
    if t in ('Consulta clientes',) or re.fullmatch(r'\d{1,2}/\d{1,2}/\d{4}', t) and ws[0][0] > 700:
        continue
    rows[band].append((pi, y, ws))

for b in (1, 2, 3):
    print(f'banda {b}: {len(rows[b])} líneas · encabezado {hdr_cols.get(b)}')

def is_num(s):
    return re.fullmatch(r'\d+', s) is not None

def anchor1(ws):
    return any(w[0] < 100 and is_num(w[2]) for w in ws)

DATE = re.compile(r'\d{1,2}/\d{1,2}/\d{4}')
def anchor2(ws):
    return any(600 < w[0] < 650 and w[2] in ('S', 'N') for w in ws)

def anchor3(ws):
    return any(w[0] < 140 and is_num(w[2]) for w in ws)

A = {1: anchor1, 2: anchor2, 3: anchor3}
for b in (1, 2, 3):
    an = [r for r in rows[b] if A[b](r[2])]
    no = [r for r in rows[b] if not A[b](r[2])]
    print(f'banda {b}: anclas {len(an)} · continuaciones {len(no)}')
    for pi, y, ws in no[:6]:
        print('   ', pi, y, [(round(w[0]), w[2]) for w in ws])

if '--ctx' in sys.argv:
    for b in (2, 1):
        rs = rows[b]
        idx = [i for i, r in enumerate(rs) if not A[b](r[2])][:3]
        for i in idx:
            print(f'-- banda {b}')
            for pi, y, ws in rs[max(0, i - 2): i + 3]:
                print('   ', pi, y, [(round(w[0]), round(w[1]), w[2]) for w in ws])

# Columnas por x (de los encabezados y los datos).
COLS = {
    1: [('codigo', 0, 100), ('barras', 100, 165), ('telefono', 165, 229),
        ('nombre', 229, 300), ('apellido', 300, 438), ('email', 438, 518),
        ('direccion', 518, 710), ('numero', 710, 745), ('edificio', 745, 999)],
    2: [('escalera', 0, 80), ('piso', 80, 130), ('puerta', 130, 180),
        ('nif', 180, 232), ('razon_social', 232, 370), ('puntos', 370, 386),
        ('f_alta', 386, 445), ('ult_compra', 445, 520), ('oferta', 520, 600),
        ('vivienda', 600, 700), ('publicidad', 700, 999)],
    3: [('ped_parcial', 0, 90), ('pedidos', 90, 150), ('puntos3', 150, 999)],
}

def to_rows(b):
    out = []
    for pi, y, ws in rows[b]:
        if A[b](ws):
            out.append({k: [] for k, _, _ in COLS[b]} | {'_pag': pi})
        elif not out:
            raise SystemExit(f'banda {b}: continuación sin fila, pág {pi}')
        r = out[-1]
        for x0, x1, t in ws:
            col = next(k for k, a, z in COLS[b] if a <= x0 < z)
            r[col].append(t)
    return [{k: (' '.join(v) if isinstance(v, list) else v) for k, v in r.items()} for r in out]

if '--csv' in sys.argv:
    b1, b2, b3 = to_rows(1), to_rows(2), to_rows(3)
    assert len(b1) == len(b2) == len(b3), (len(b1), len(b2), len(b3))
    campos = [k for b in (1, 2, 3) for k, _, _ in COLS[b]]
    with open(out, 'w', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, fieldnames=['fila'] + campos)
        w.writeheader()
        for i, (r1, r2, r3) in enumerate(zip(b1, b2, b3), 1):
            row = {'fila': i}
            for r in (r1, r2, r3):
                row.update({k: v for k, v in r.items() if k != '_pag'})
            w.writerow(row)
    print('filas', len(b1), '→', out)

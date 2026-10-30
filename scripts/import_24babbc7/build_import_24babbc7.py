#!/usr/bin/env python3
# Arma los .sql de la carga de bebidas de RIQA a partir de catalogo.py y de
# las plantillas _tpl_*.sql. Para cambiar un precio o un nombre: edita
# catalogo.py y vuelve a correr esto. No edites los .sql.

import csv
import os
import unicodedata
from collections import Counter

from catalogo import CATEGORIAS, OMITIR, productos

HERE = os.path.dirname(os.path.abspath(__file__))


def q(s):
    return "'" + s.replace("'", "''") + "'"


def norm(s):
    s = ' '.join(s.lower().split())
    return ''.join(c for c in unicodedata.normalize('NFD', s)
                   if unicodedata.category(c) != 'Mn')


def revisar(ps):
    # Ningún código ni nombre (corregido o del CSV) puede caer en dos
    # renglones: el import abortaría.
    dueno = {}
    for p in ps:
        for k in {p['code'], norm(p['name']), norm(p['nombre_csv'])}:
            assert k not in dueno, f'«{k}» es de {dueno[k]} y de {p["code"]}'
            dueno[k] = p['code']


def lista_diagnostico(ps):
    return ',\n'.join(f'    ({q(p["code"])}, {q(p["name"])}, {q(p["nombre_csv"])})' for p in ps)


def lista_categorias():
    return ',\n'.join(f'  ({q(n)}, {pos}, {q(area)})' for n, pos, area in CATEGORIAS)


def lista_productos(ps):
    return ',\n'.join(f'  ({q(p["code"])}, {q(p["name"])}, {q(p["nombre_csv"])}, '
                      f'{q(p["categoria"])}, {p["price"]:.2f}, {p["posicion"]})' for p in ps)


def render(tpl, out, marcas):
    txt = open(os.path.join(HERE, tpl), encoding='utf-8').read()
    for marca, valor in marcas.items():
        linea = f'--@@{marca}@@'
        assert txt.count(linea) == 1, (tpl, marca)
        txt = txt.replace(linea, valor)
    assert '--@@' not in txt, (tpl, 'marca sin reemplazar')
    open(os.path.join(HERE, out), 'w', encoding='utf-8').write(txt)


def revision_csv(ps):
    with open(os.path.join(HERE, 'catalogo_revision.csv'), 'w', newline='',
              encoding='utf-8') as f:
        w = csv.writer(f)
        w.writerow(['codigo', 'nombre_csv', 'nombre_caja', 'categoria', 'area',
                    'precio_csv', 'precio_caja', 'base_sin_impuestos', 'nota'])
        for p in ps:
            notas = []
            if p['name'] != p['nombre_csv']:
                notas.append('nombre corregido')
            if p['price'] != p['precio_csv']:
                notas.append('precio redondeado')
            if p['existente']:
                notas.append('ya estaba en el catálogo')
            w.writerow([p['code'], p['nombre_csv'], p['name'], p['categoria'], p['area'],
                        f'{p["precio_csv"]:.2f}', f'{p["price"]:.2f}',
                        f'{p["price"] / 1.28:.2f}', '; '.join(notas)])
        for code, motivo in OMITIR.items():
            w.writerow([code, '', '', '', '', '', '', '', 'NO SE CARGA: ' + motivo])


if __name__ == '__main__':
    ps = productos()
    revisar(ps)
    render('_tpl_diagnostico.sql', '00_diagnostico.sql', {'LISTA': lista_diagnostico(ps)})
    render('_tpl_import.sql', 'IMPORT_COMPLETO.sql', {
        'CATEGORIAS': lista_categorias(),
        'PRODUCTOS': lista_productos(ps),
    })
    render('_tpl_rollback.sql', '99_rollback.sql', {
        'CODIGOS': ',\n'.join('    ' + q(p['code']) for p in ps if not p['existente']),
        'NOMBRES_CATEGORIAS': ',\n'.join('    ' + q(c[0]) for c in CATEGORIAS),
    })
    revision_csv(ps)
    print(f'ok: {len(ps)} productos ({sum(p["existente"] for p in ps)} ya existían) → '
          f'00_diagnostico.sql, IMPORT_COMPLETO.sql, 99_rollback.sql, catalogo_revision.csv')

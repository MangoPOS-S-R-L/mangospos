#!/usr/bin/env python3
# Arma los .sql de la FASE 2 de RIQA FOOD (comida, bebidas y botellas) a
# partir de catalogo_fase2.py y de las plantillas _tpl_*_fase2.sql. Para
# cambiar un precio, una categoría o un nombre: edita catalogo_fase2.py y
# vuelve a correr esto. No edites los .sql.

import csv
import os
import unicodedata
from collections import Counter

from catalogo import productos as productos_fase1
from catalogo_fase2 import CATEGORIAS, OMITIR, productos

HERE = os.path.dirname(os.path.abspath(__file__))


def q(s):
    return "'" + s.replace("'", "''") + "'"


def norm(s):
    s = ' '.join(s.lower().split())
    return ''.join(c for c in unicodedata.normalize('NFD', s)
                   if unicodedata.category(c) != 'Mn')


def revisar(ps):
    # Ningún código ni nombre (corregido, del CSV o alias) puede caer en dos
    # renglones, ni en un trago de la fase 1: el import abortaría o pisaría.
    dueno = {}
    for p in ps:
        for k in {p['code'], norm(p['name']), norm(p['nombre_csv'])} | ({norm(p['alias'])} if p['alias'] else set()):
            assert k not in dueno, f'«{k}» es de {dueno[k]} y de {p["code"]}'
            dueno[k] = p['code']
    for p in productos_fase1():
        for k in {p['code'], norm(p['name']), norm(p['nombre_csv'])}:
            assert k not in dueno, f'«{k}» de la fase 1 choca con {dueno[k]}'


def lista_diagnostico(ps):
    return ',\n'.join(f'    ({q(p["code"])}, {q(p["name"])}, {q(p["nombre_csv"])}, {q(p["alias"])})'
                      for p in ps)


def lista_categorias():
    return ',\n'.join(f'  ({q(n)}, {pos}, {q(area)})' for n, pos, area in CATEGORIAS)


def lista_productos(ps):
    filas = []
    for p in ps:
        costo = f'{p["cost"]:.2f}' if p['cost'] is not None else 'null'
        filas.append(f'  ({q(p["code"])}, {q(p["name"])}, {q(p["nombre_csv"])}, {q(p["alias"])}, '
                     f'{q(p["categoria"])}, {p["price"]:.2f}, {costo}, {p["posicion"]})')
    return ',\n'.join(filas)


def resumen(ps):
    por_cat = Counter(p['categoria'] for p in ps)
    cocina = sum(1 for p in ps if p['area'] == 'cocina')
    lineas = [f'--   {len(ps)} productos en {len(CATEGORIAS)} categorías: {cocina} de comida '
              f'(van a la COCINA) y {len(ps) - cocina} bebidas (van al BAR).']
    for n, _, area in CATEGORIAS:
        lineas.append(f'--     {n:<22} {por_cat[n]:>3}  → {area}')
    return '\n'.join(lineas)


def render(tpl, out, marcas):
    txt = open(os.path.join(HERE, tpl), encoding='utf-8').read()
    for marca, valor in marcas.items():
        linea = f'--@@{marca}@@'
        assert txt.count(linea) == 1, (tpl, marca)
        txt = txt.replace(linea, valor)
    assert '--@@' not in txt, (tpl, 'marca sin reemplazar')
    open(os.path.join(HERE, out), 'w', encoding='utf-8').write(txt)


def revision_csv(ps):
    with open(os.path.join(HERE, 'catalogo_fase2_revision.csv'), 'w', newline='',
              encoding='utf-8') as f:
        w = csv.writer(f)
        w.writerow(['codigo', 'archivo', 'nombre_csv', 'nombre_caja', 'categoria', 'area',
                    'precio_csv', 'precio_caja', 'costo', 'nota', 'duda'])
        for p in ps:
            notas = []
            if p['code'] != p['code_csv']:
                notas.append(f'código cambiado (era {p["code_csv"]})')
            if p['name'] != p['nombre_csv']:
                notas.append('nombre corregido')
            if p['price'] != p['precio_csv']:
                notas.append('precio redondeado')
            if p['existente']:
                notas.append(f'ya estaba en el catálogo como {p["alias"] or p["name"]}')
            w.writerow([p['code'], p['fuente'], p['nombre_csv'], p['name'], p['categoria'], p['area'],
                        f'{p["precio_csv"]:.2f}', f'{p["price"]:.2f}',
                        f'{p["cost"]:.2f}' if p['cost'] is not None else '',
                        '; '.join(notas), p['duda']])
        for (fuente, code), motivo in OMITIR.items():
            w.writerow([code, fuente, '', '', '', '', '', '', '', 'NO SE CARGA: ' + motivo, ''])


if __name__ == '__main__':
    ps = productos()
    revisar(ps)
    render('_tpl_diagnostico_fase2.sql', '00_diagnostico_fase2.sql', {'LISTA': lista_diagnostico(ps)})
    render('_tpl_import_fase2.sql', 'IMPORT_FASE2.sql', {
        'RESUMEN': resumen(ps),
        'CATEGORIAS': lista_categorias(),
        'PRODUCTOS': lista_productos(ps),
    })
    render('_tpl_rollback_fase2.sql', '99_rollback_fase2.sql', {
        'CODIGOS': ',\n'.join('    ' + q(p['code']) for p in ps if not p['existente']),
        'NOMBRES_CATEGORIAS': ',\n'.join('    ' + q(c[0]) for c in CATEGORIAS),
    })
    revision_csv(ps)
    print(f'ok: {len(ps)} productos ({sum(p["existente"] for p in ps)} ya existían), '
          f'{sum(p["price"] != p["precio_csv"] for p in ps)} precios redondeados, '
          f'{sum(p["name"] != p["nombre_csv"] for p in ps)} nombres corregidos, '
          f'{sum(bool(p["duda"]) for p in ps)} dudas → 00_diagnostico_fase2.sql, '
          f'IMPORT_FASE2.sql, 99_rollback_fase2.sql, catalogo_fase2_revision.csv')

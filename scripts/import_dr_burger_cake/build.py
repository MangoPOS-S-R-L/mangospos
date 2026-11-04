#!/usr/bin/env python3
# Arma los .sql de las cargas de menú de Dr. Burger y Dr. Cake a partir de
# catalogo_dr_burger.py, catalogo_dr_cake.py y las plantillas _tpl_*.sql
# (las de EL RINCÓN DE ADDA, import_8cb85c65, con la Ley y el bar opcionales).
# Para cambiar un precio, una categoría, un nombre o un modificador: edita el
# catálogo y vuelve a correr esto. No edites los .sql.
#
#   00_diagnostico.sql            los DOS negocios en una sola consulta
#   IMPORT_<NEGOCIO>.sql          la carga de cada negocio
#   99_rollback_<negocio>.sql     la deshace
#   revision_<negocio>.csv        una fila por producto, para revisar

import csv
import os
import unicodedata
from collections import Counter
from decimal import ROUND_HALF_UP, Decimal

import catalogo_dr_burger
import catalogo_dr_cake
from comun import productos

HERE = os.path.dirname(os.path.abspath(__file__))
CATALOGOS = [catalogo_dr_burger, catalogo_dr_cake]


def q(s):
    return "'" + s.replace("'", "''") + "'"


def norm(s):
    s = ' '.join(s.lower().split())
    return ''.join(c for c in unicodedata.normalize('NFD', s)
                   if unicodedata.category(c) != 'Mn')


def d2(x):
    return Decimal(str(x)).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)


def revisar(cat, ps):
    # Ningún nombre (ni nombre de la carta usado para emparejar) puede caer en
    # dos productos: el import abortaría.
    dueno = {}
    for p in ps:
        for k in {norm(p['name']), norm(p['alias'])}:
            assert k not in dueno, f'«{k}» es de {dueno[k]} y de {p["name"]}'
            dueno[k] = p['name']
    for g, _, ops in cat.GRUPOS:
        c = Counter(norm(o[0]) for o in ops)
        assert max(c.values()) == 1, f'opción repetida en {g}'
    c = Counter(norm(g[0]) for g in cat.GRUPOS)
    assert max(c.values()) == 1, 'grupo repetido'
    neg = cat.NEGOCIO
    ej = next(p for p in ps if p['name'] == neg['ejemplo'])
    prod, opcion = neg['ejemplo_mod']
    ejm = next(p for p in ps if p['name'] == prod)
    grupos = {g[0]: ops for g, _, ops in ((x, None, x[2]) for x in cat.GRUPOS)}
    assert any(o[0] == opcion for g in ejm['grupos'] for o in grupos[g]), neg['ejemplo_mod']
    for s in (neg['ejemplo'], prod, opcion):
        assert "'" not in s, s
    return ej, ejm, opcion, next(o[1] for g in ejm['grupos'] for o in grupos[g]
                                 if o[0] == opcion)


def ejemplo(precio, con_ley):
    p = d2(precio)
    if con_ley:
        base = p / Decimal('1.28')
        return (f'base {d2(base)} + ITBIS {d2(base * Decimal("0.18"))} + '
                f'Ley {d2(base * Decimal("0.10"))} = {p}')
    base = p / Decimal('1.18')
    return f'base {d2(base)} + ITBIS {d2(base * Decimal("0.18"))} = {p}'


def lista_categorias(cat):
    return ',\n'.join(f'  ({q(n)}, {pos}, {q(area)}, {"true" if beb else "false"})'
                      for n, pos, area, beb in cat.CATEGORIAS)


def lista_productos(ps):
    filas = []
    for p in ps:
        desc = q(p['desc']) if p['desc'] else 'null'
        filas.append(f'  ({q(p["name"])}, {q(p["alias"])}, {q(p["categoria"])}, '
                     f'{p["price"]:.2f}, {desc}, {p["posicion"]})')
    return ',\n'.join(filas)


def lista_grupos(cat):
    return ',\n'.join(f'  ({q(n)}, {q(t)}, {i})' for i, (n, t, _) in enumerate(cat.GRUPOS, 1))


def lista_opciones(cat):
    filas = []
    for g, _, ops in cat.GRUPOS:
        for i, (n, d) in enumerate(ops, 1):
            filas.append(f'  ({q(g)}, {q(n)}, {d:.2f}, {i})')
    return ',\n'.join(filas)


def lista_asignaciones(ps):
    filas = []
    for p in ps:
        for i, g in enumerate(p['grupos'], 1):
            filas.append(f'  ({q(p["name"])}, {q(g)}, {i})')
    return ',\n'.join(filas)


def resumen(cat, ps):
    por_cat = Counter(p['categoria'] for p in ps)
    cocina = sum(1 for p in ps if p['area'] == 'cocina')
    lineas = [f'--   {len(ps)} productos en {len(cat.CATEGORIAS)} categorías: {cocina} van a la '
              f'COCINA y {len(ps) - cocina} al BAR.',
              f'--   {len(cat.GRUPOS)} grupos de modificadores, enlazados '
              f'{sum(len(p["grupos"]) for p in ps)} veces.']
    for n, _, area, _ in cat.CATEGORIAS:
        lineas.append(f'--     {n:<22} {por_cat[n]:>3}  → {area}')
    lineas.append(f'--   NO se cargan (la carta no trae precio): {", ".join(cat.SIN_PRECIO)}.')
    return '\n'.join(lineas)


def render(tpl, out, marcas, valores):
    txt = open(os.path.join(HERE, tpl), encoding='utf-8').read()
    for marca, valor in marcas.items():
        linea = f'--@@{marca}@@'
        assert txt.count(linea) == 1, (tpl, marca)
        txt = txt.replace(linea, valor)
    assert '--@@' not in txt, (tpl, 'marca sin reemplazar')
    for k, v in valores.items():
        assert k in txt, (tpl, k)
        txt = txt.replace(k, v)
    sobra = [w for w in valores if w in txt]
    assert not sobra and '__' + 'NOMBRE__' not in txt, (tpl, sobra)
    open(os.path.join(HERE, out), 'w', encoding='utf-8').write(txt)


def revision_csv(clave, ps):
    with open(os.path.join(HERE, f'revision_{clave}.csv'), 'w', newline='',
              encoding='utf-8') as f:
        w = csv.writer(f)
        w.writerow(['categoria', 'area', 'nombre_caja', 'nombre_carta', 'precio',
                    'modificadores', 'descripcion', 'duda'])
        for p in ps:
            w.writerow([p['categoria'], p['area'], p['name'], p['impreso'],
                        f'{p["price"]:.2f}', ' + '.join(p['grupos']), p['desc'], p['duda']])


if __name__ == '__main__':
    diag = []
    for cat in CATALOGOS:
        neg = cat.NEGOCIO
        ps = productos(cat)
        ej, ejm, opcion, delta = revisar(cat, ps)
        con_ley = neg['con_ley']
        assert con_ley in (True, False), 'con_ley tiene que ser True o False'
        impuestos = 'ITBIS 18% + Ley 10%' if con_ley else 'ITBIS 18%'
        total = d2(ejm['price']) + d2(delta)
        valores = {
            '__BUSINESS__': neg['id'],
            '__NOMBRE__': neg['nombre'],
            '__FUENTE__': neg['fuente'],
            '__CON_LEY__': 'true' if con_ley else 'false',
            '__IMPUESTOS_TXT__': impuestos,
            '__EJ_TXT__': f'{ej["name"]} ${ej["price"]:,.2f} = '
                          + ejemplo(ej['price'], con_ley).replace(f' = {d2(ej["price"])}', '') + '.',
            '__EJ_PRODUCTO__': ej['name'],
            '__EJ_PRECIO__': f'{ej["price"]:.2f}',
            '__EJ_ESPERADO__': ejemplo(ej['price'], con_ley),
            '__EJ_MOD_TXT__': f'{ejm["name"]} {opcion}',
            '__EJ_MOD_PRODUCTO__': ejm['name'],
            '__EJ_MOD_OPCION__': opcion,
            '__EJ_MOD_ESPERADO__': f'{d2(ejm["price"])} + {d2(delta)} = {total}',
            '__EJ_MOD_TOTAL__': f'{total}',
        }
        sufijo = neg['clave']
        render('_tpl_import.sql', f'IMPORT_{sufijo.upper()}.sql', {
            'RESUMEN': resumen(cat, ps),
            'CATEGORIAS': lista_categorias(cat),
            'PRODUCTOS': lista_productos(ps),
            'GRUPOS': lista_grupos(cat),
            'OPCIONES': lista_opciones(cat),
            'ASIGNACIONES': lista_asignaciones(ps),
        }, valores)
        render('_tpl_rollback.sql', f'99_rollback_{sufijo}.sql', {
            'NOMBRES': ',\n'.join('    ' + q(p['name']) for p in ps if not p['existente']),
            'NOMBRES_GRUPOS': ',\n'.join('    ' + q(g[0]) for g in cat.GRUPOS),
            'NOMBRES_CATEGORIAS': ',\n'.join('    ' + q(c[0]) for c in cat.CATEGORIAS),
        }, {k: valores[k] for k in ('__BUSINESS__', '__NOMBRE__')})
        revision_csv(sufijo, ps)
        diag += [f'    ({q(neg["nombre"])}, {q(p["name"])}, {q(p["alias"])})' for p in ps]
        cocina = sum(1 for p in ps if p['area'] == 'cocina')
        print(f'{neg["nombre"]}: {len(ps)} productos ({cocina} cocina, {len(ps) - cocina} bar), '
              f'{len(cat.GRUPOS)} grupos, {impuestos} incluidos, '
              f'{len(cat.SIN_PRECIO)} sin precio no se cargan')
    render('_tpl_diagnostico.sql', '00_diagnostico.sql', {'LISTA': ',\n'.join(diag)}, {})
    print('ok → 00_diagnostico.sql, IMPORT_DR_BURGER.sql, IMPORT_DR_CAKE.sql, '
          '99_rollback_*.sql, revision_*.csv')

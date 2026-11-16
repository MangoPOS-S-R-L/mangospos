#!/usr/bin/env python3
# Arma los .sql de la carga del menú del negocio f20cd0d2 a partir de
# catalogo.py y las plantillas _tpl_*.sql (copiadas de import_a8d229b0, Edgar's;
# el diagnóstico suma clientes y combos). Sin modificadores.
# Para cambiar un precio, una categoría o un nombre: edita catalogo.py y
# vuelve a correr esto. No edites los .sql.
#
#   00_diagnostico.sql   solo lee; correr primero
#   IMPORT_A8D229B0.sql  la carga
#   99_rollback.sql      la deshace
#   revision.csv         una fila por producto, para revisar

import csv
import os
import unicodedata
from collections import Counter
from decimal import ROUND_HALF_UP, Decimal

import catalogo as cat
from comun import productos

HERE = os.path.dirname(os.path.abspath(__file__))


def q(s):
    return "'" + s.replace("'", "''") + "'"


def norm(s):
    s = ' '.join(s.lower().split())
    return ''.join(c for c in unicodedata.normalize('NFD', s)
                   if unicodedata.category(c) != 'Mn')


def d2(x):
    return Decimal(str(x)).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)


def revisar(ps):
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
    if cat.GRUPOS:
        c = Counter(norm(g[0]) for g in cat.GRUPOS)
        assert max(c.values()) == 1, 'grupo repetido'
    neg = cat.NEGOCIO
    ej = next(p for p in ps if p['name'] == neg['ejemplo'])
    assert "'" not in neg['ejemplo'], neg['ejemplo']
    if neg['ejemplo_mod'] is None:
        assert not cat.GRUPOS, 'con modificadores hace falta ejemplo_mod'
        return ej, None
    prod, opcion = neg['ejemplo_mod']
    ejm = next(p for p in ps if p['name'] == prod)
    grupos = {g[0]: g[2] for g in cat.GRUPOS}
    delta = next((o[1] for g in ejm['grupos'] for o in grupos[g] if o[0] == opcion), None)
    assert delta is not None, neg['ejemplo_mod']
    for s in (prod, opcion):
        assert "'" not in s, s
    return ej, (ejm, opcion, delta)


def ejemplo(precio, con_ley):
    p = d2(precio)
    if con_ley:
        base = p / Decimal('1.28')
        return (f'base {d2(base)} + ITBIS {d2(base * Decimal("0.18"))} + '
                f'Ley {d2(base * Decimal("0.10"))} = {p}')
    base = p / Decimal('1.18')
    return f'base {d2(base)} + ITBIS {d2(base * Decimal("0.18"))} = {p}'


# Las listas vacías van como un select sin filas: `values` vacío no compila.
def filas_o_vacio(filas, tipos):
    if filas:
        return 'values\n' + ',\n'.join(filas)
    return 'select ' + ', '.join(f'null::{t}' for t in tipos) + ' where false'


def lista_categorias():
    return ',\n'.join(f'  ({q(n)}, {pos}, {q(area)}, {"true" if beb else "false"})'
                      for n, pos, area, beb in cat.CATEGORIAS)


def lista_productos(ps):
    filas = []
    for p in ps:
        desc = q(p['desc']) if p['desc'] else 'null'
        filas.append(f'  ({q(p["name"])}, {q(p["alias"])}, {q(p["categoria"])}, '
                     f'{p["price"]:.2f}, {desc}, {p["posicion"]})')
    return ',\n'.join(filas)


def lista_grupos():
    return filas_o_vacio([f'  ({q(n)}, {q(t)}, {i})'
                          for i, (n, t, _) in enumerate(cat.GRUPOS, 1)],
                         ('text', 'text', 'int'))


def lista_opciones():
    filas = []
    for g, _, ops in cat.GRUPOS:
        for i, (n, d) in enumerate(ops, 1):
            filas.append(f'  ({q(g)}, {q(n)}, {d:.2f}, {i})')
    return filas_o_vacio(filas, ('text', 'text', 'numeric', 'int'))


def lista_asignaciones(ps):
    filas = []
    for p in ps:
        for i, g in enumerate(p['grupos'], 1):
            filas.append(f'  ({q(p["name"])}, {q(g)}, {i})')
    return filas_o_vacio(filas, ('text', 'text', 'int'))


def fila_ej_mod(ej_mod):
    # Fila 19 del reporte: un producto con su modificador. Sin modificadores en
    # la carta no aplica, pero la fila queda para que el reporte siga en 19.
    if ej_mod is None:
        return ("  union all\n"
                "  select 19, 'Ejemplo con modificador', 'no aplica',\n"
                "         'no aplica (la carta no trae modificadores)', true")
    ejm, opcion, delta = ej_mod
    total = d2(ejm['price']) + d2(delta)
    prod = ejm['name']
    return f"""  union all
  select 19, 'Ejemplo: {prod} {opcion}',
         (select format('%s + %s = %s', i.price, m.price_delta, i.price + m.price_delta)
          from items i
          join public.menu_item_groups y on y.menu_item_id = i.id
          join public.modifiers m on m.group_id = y.group_id and m.is_active
          where i.renglon = '{prod}' and m.name = '{opcion}'),
         '{d2(ejm["price"])} + {d2(delta)} = {total}',
         coalesce((select i.price + m.price_delta = {total}
                   from items i
                   join public.menu_item_groups y on y.menu_item_id = i.id
                   join public.modifiers m on m.group_id = y.group_id and m.is_active
                   where i.renglon = '{prod}' and m.name = '{opcion}'), false)"""


def resumen(ps):
    por_cat = Counter(p['categoria'] for p in ps)
    cocina = sum(1 for p in ps if p['area'] == 'cocina')
    lineas = [f'--   {len(ps)} productos en {len(cat.CATEGORIAS)} categorías: {cocina} van a la '
              f'COCINA y {len(ps) - cocina} al BAR.',
              f'--   {len(cat.GRUPOS)} grupos de modificadores, enlazados '
              f'{sum(len(p["grupos"]) for p in ps)} veces.']
    for n, _, area, _ in cat.CATEGORIAS:
        lineas.append(f'--     {n:<22} {por_cat[n]:>3}  → {area}')
    lineas.append(f'--   NO se cargan: {", ".join(cat.SIN_PRECIO)}.')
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


def revision_csv(ps):
    with open(os.path.join(HERE, 'revision.csv'), 'w', newline='', encoding='utf-8') as f:
        w = csv.writer(f)
        w.writerow(['categoria', 'area', 'nombre_caja', 'nombre_carta', 'precio',
                    'modificadores', 'descripcion', 'duda'])
        for p in ps:
            w.writerow([p['categoria'], p['area'], p['name'], p['impreso'],
                        f'{p["price"]:.2f}', ' + '.join(p['grupos']), p['desc'], p['duda']])


def insumos(neg, ps):
    # INSUMOS de catalogo.py: (nombre, sku, costo, clase, nombre del archivo).
    ins = cat.INSUMOS
    assert all(len(i) == 5 and i[3] in ('simple', 'supply') and i[2] > 0 for i in ins), ins
    for col in (0, 1):
        c = Counter(norm(i[col]) for i in ins)
        assert max(c.values()) == 1, f'insumo repetido: {c.most_common(1)}'
    # Un nombre de insumo no puede ser también un producto de la venta.
    venta = {norm(p['name']) for p in ps} | {norm(p['alias']) for p in ps}
    choque = [i[0] for i in ins if norm(i[0]) in venta or norm(i[4]) in venta]
    assert not choque, f'insumo y producto con el mismo nombre: {choque}'
    clases = Counter(i[3] for i in ins)
    resumen_ins = '\n'.join(
        [f'--   {len(ins)} insumos: {clases["simple"]} de cocina y {clases["supply"]} gastables.'] +
        [f'--     {n:<26} sku {s:<10} costo {c:>8,.2f}  {k}' for n, s, c, k, _ in ins])
    filas = ',\n'.join(f'  ({q(n)}, {q(s)}, {c:.2f}, {q(k)}, {q(imp)}, {i})'
                        for i, (n, s, c, k, imp) in enumerate(ins, 1))
    base = {'__BUSINESS__': neg['id'], '__NOMBRE__': neg['nombre']}
    render('_tpl_insumos.sql', f'IMPORT_INSUMOS_{neg["clave"].upper()}.sql',
           {'RESUMEN': resumen_ins, 'INSUMOS': filas},
           base | {'__FUENTE__': neg['fuente'], '__CUANTOS__': str(len(ins))})
    render('_tpl_rollback_insumos.sql', '99_rollback_insumos.sql',
           {'LISTA': ',\n'.join(f'    ({q(s)}, {q(n)})' for n, s, _, _, _ in ins)}, base)


if __name__ == '__main__':
    neg = cat.NEGOCIO
    ps = productos(cat)
    ej, ej_mod = revisar(ps)
    con_ley = neg['con_ley']
    assert con_ley in (True, False), 'con_ley tiene que ser True o False'
    impuestos = 'ITBIS 18% + Ley 10%' if con_ley else 'ITBIS 18%'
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
    }
    render('_tpl_import.sql', f'IMPORT_{neg["clave"].upper()}.sql', {
        'RESUMEN': resumen(ps),
        'CATEGORIAS': lista_categorias(),
        'PRODUCTOS': lista_productos(ps),
        'GRUPOS': lista_grupos(),
        'OPCIONES': lista_opciones(),
        'ASIGNACIONES': lista_asignaciones(ps),
        'FILA_EJ_MOD': fila_ej_mod(ej_mod),
    }, valores)
    render('_tpl_rollback.sql', '99_rollback.sql', {
        'NOMBRES': ',\n'.join('    ' + q(p['name']) for p in ps if not p['existente']),
        'NOMBRES_GRUPOS': ',\n'.join('    ' + q(g[0]) for g in cat.GRUPOS),
        'NOMBRES_CATEGORIAS': ',\n'.join('    ' + q(c[0]) for c in cat.CATEGORIAS),
    }, {k: valores[k] for k in ('__BUSINESS__', '__NOMBRE__')})
    render('_tpl_diagnostico.sql', '00_diagnostico.sql', {
        'LISTA': ',\n'.join(f'    ({q(neg["nombre"])}, {q(p["name"])}, {q(p["alias"])})'
                            for p in ps),
        'LISTA_INSUMOS': ',\n'.join(f'    ({q(n)}, {q(imp)})'
                                     for n, _, _, _, imp in cat.INSUMOS),
    }, {'__BUSINESS__': neg['id'], '__NOMBRE__': neg['nombre'],
        '__NEGOCIO_Q__': q(neg['nombre'])})
    revision_csv(ps)
    insumos(neg, ps)
    cocina = sum(1 for p in ps if p['area'] == 'cocina')
    print(f'{neg["nombre"]}: {len(ps)} productos ({cocina} cocina, {len(ps) - cocina} bar), '
          f'{len(cat.GRUPOS)} grupos, {impuestos} incluidos, '
          f'{len(cat.SIN_PRECIO)} no se cargan')
    print(f'{len(cat.INSUMOS)} insumos '
          f'({sum(1 for i in cat.INSUMOS if i[3] == "supply")} gastables)')
    print(f'ok → 00_diagnostico.sql, IMPORT_{neg["clave"].upper()}.sql, '
          f'IMPORT_INSUMOS_{neg["clave"].upper()}.sql, 99_rollback.sql, '
          '99_rollback_insumos.sql, revision.csv')

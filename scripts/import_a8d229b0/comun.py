# Piezas del catálogo (copia de import_dr_burger_cake/comun.py, mismo formato
# que import_8cb85c65/catalogo.py de EL RINCÓN DE ADDA).


# Producto: (nombre en la caja, precio, descripción, grupos, nombre de la carta
# si es distinto, duda para el dueño).
# El nombre de la carta TAMBIÉN sirve para emparejar con un producto que ya
# exista (y se renombra), salvo con alias=False. alias='TEXTO' empareja con
# ese nombre exacto del catálogo actual.
# existente=True: el producto ya estaba antes de la carga (creado a mano en la
# app); el rollback NO lo borra.
def P(nombre, precio, desc='', grupos=(), impreso=None, duda='', alias=True,
      existente=False):
    if isinstance(alias, str):
        al = alias
    else:
        al = (impreso or nombre) if alias else nombre
    return dict(name=nombre, price=precio, desc=desc, grupos=list(grupos),
                impreso=impreso or nombre, duda=duda, alias=al, existente=existente)


def productos(cat):
    """Lista plana de productos de un módulo de catálogo, con su categoría,
    área y posición. Valida que todo cuadre."""
    area = {c[0]: c[2] for c in cat.CATEGORIAS}
    assert all(len(c) == 4 and c[3] in (True, False) for c in cat.CATEGORIAS), \
        'CATEGORIAS: (nombre, posición, área, bebida)'
    grupos = {g[0] for g in cat.GRUPOS}
    assert set(cat.CARTA) == set(area), 'CARTA y CATEGORIAS no cuadran'
    out = []
    for nombre_cat, ps in cat.CARTA.items():
        for i, p in enumerate(ps, start=1):
            assert all(g in grupos for g in p['grupos']), (p['name'], p['grupos'])
            assert p['price'] > 0, f'{p["name"]} sin precio: va en SIN_PRECIO'
            out.append(dict(p, categoria=nombre_cat, area=area[nombre_cat], posicion=i))
    nombres = [p['name'].lower() for p in out]
    assert len(nombres) == len(set(nombres)), 'nombre repetido en la carta'
    usados = {g for p in out for g in p['grupos']}
    assert usados == grupos, f'grupos sin usar: {grupos - usados}'
    return out

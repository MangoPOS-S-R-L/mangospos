#!/usr/bin/env python3
# Arma la carga de CLIENTES del negocio f20cd0d2 a partir de
# fuente/clientes.csv (salida de parse_clientes.py sobre el PDF «Consulta
# clientes» del sistema anterior, 10/11/2026).
#
#   python3 parse_clientes.py <clientes_bbox.html> fuente/clientes.csv --csv
#   python3 clientes.py
#
# Sale:
#   IMPORT_CLIENTES_<k>_de_<n>.sql   la carga, en partes (el SQL Editor no
#                                    aguanta un archivo de 2 MB)
#   99_rollback_clientes.sql         la deshace (aborta si algún cliente ya se usó)
#   revision_clientes.csv            una fila por cliente, para revisar
#
# OJO: fuente/clientes.csv, los IMPORT_CLIENTES_*.sql y revision_clientes.csv
# llevan nombres, teléfonos y RNC de ~11 mil personas. Están en .gitignore:
# no se suben al repo.
#
# Reglas:
#   - Una fila del archivo = un cliente. El sistema anterior repite el mismo
#     código con otra persona y otro teléfono (p. ej. 102850: LAURA VISONO y
#     CINTHIA GONZALEZ): son clientes distintos.
#   - Nombre = Nombre + Apellido. Sin nombre: la razón social; sin las dos:
#     «Cliente <teléfono>». Sin nombre, razón social, teléfono ni RNC: no se carga.
#   - Teléfono: solo si es un número RD de 10 dígitos (809/829/849). Si no, va
#     a las notas como incompleto.
#   - RNC/cédula (tax_id): solo con 9 u 11 dígitos. El PDF corta la columna y
#     muchas cédulas salen con 10: van a las notas, NO al RNC (un RNC malo
#     hace rechazar el comprobante fiscal).
#   - Razón social → legal_name.
#   - Dirección: calle + número + edificio + escalera/piso/puerta. «CALLE NO
#     EXISTENTE» no es una dirección.
#   - Notas: «Sistema anterior: cód. …» + pedidos, alta y última compra. El
#     rollback reconoce los clientes de la carga por ese comienzo.
#   - Dos filas con el mismo nombre, teléfono y RNC: se carga una.
#   - Ya en el negocio (mismo nombre y mismo teléfono): no se duplica. Así la
#     carga se puede volver a correr.

import csv
import os
import re
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
BUSINESS = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971'
PARTE = 2500
MARCA = 'Sistema anterior: cód. '


def q(s):
    return 'null' if s is None else "'" + s.replace("'", "''") + "'"


def norm(s):
    s = ' '.join((s or '').lower().split())
    return ''.join(c for c in unicodedata.normalize('NFD', s) if unicodedata.category(c) != 'Mn')


def limpio(s):
    return ' '.join((s or '').split())


def digitos(s):
    return re.sub(r'\D', '', s or '')


def fecha(s):
    m = re.match(r'(\d{1,2})/(\d{1,2})/(\d{4})', s or '')
    return f'{int(m[1]):02d}/{int(m[2]):02d}/{m[3]}' if m else None


def cliente(r):
    notas = []
    tel = digitos(r['telefono'])
    if tel and not re.fullmatch(r'(809|829|849)\d{7}', tel):
        notas.append(f'tel. incompleto en el archivo: {tel}')
        tel = None
    tel = tel or None

    nif = digitos(r['nif'])
    if nif and len(nif) not in (9, 11):
        notas.append(f'RNC/cédula incompleto en el archivo: {nif}')
        nif = None
    nif = nif or None

    razon = limpio(r['razon_social']) or None
    nombre = limpio(f"{r['nombre']} {r['apellido']}")
    if not nombre:
        nombre = razon or (f'Cliente {tel}' if tel else None)
    if not nombre:
        nombre = f'Cliente RNC {nif}' if nif else None
    if not nombre:
        return None

    calle = limpio(r['direccion'])
    if 'CALLE NO EXISTENTE' in calle.upper():
        calle = ''
    num = limpio(r['numero'])
    partes = [calle]
    if num and num.upper() not in ('S/N', 'SN', '0'):
        partes.append(f'#{num}')
    partes.append(limpio(r['edificio']))
    for etiqueta, campo in (('Esc.', 'escalera'), ('Piso', 'piso'), ('Puerta', 'puerta')):
        if limpio(r[campo]):
            partes.append(f'{etiqueta} {limpio(r[campo])}')
    direccion = ', '.join(p for p in partes if p) or None

    ped = int(r['pedidos'] or 0)
    texto = [f"{MARCA}{r['codigo']}", f'{ped} pedido{"" if ped == 1 else "s"}']
    if fecha(r['f_alta']):
        texto.append(f'cliente desde {fecha(r["f_alta"])}')
    if fecha(r['ult_compra']):
        texto.append(f'última compra {fecha(r["ult_compra"])}')
    notas = ' · '.join(texto + notas)

    return dict(fila=int(r['fila']), name=nombre, phone=tel, tax_id=nif,
                legal_name=razon, address=direccion, notes=notas)


def cargar():
    filas = list(csv.DictReader(open(os.path.join(HERE, 'fuente', 'clientes.csv'), encoding='utf-8')))
    out, sin_datos, repetidos, vistos = [], 0, 0, set()
    for r in filas:
        c = cliente(r)
        if c is None:
            sin_datos += 1
            continue
        k = (norm(c['name']), c['phone'] or '', c['tax_id'] or '')
        if k in vistos:
            repetidos += 1
            continue
        vistos.add(k)
        out.append(c)
    return filas, out, sin_datos, repetidos


TPL = """-- ============================================================================
-- CLIENTES del negocio f20cd0d2 — PARTE {k} DE {n} (filas {a}–{b} del archivo)
-- Business {biz}
--
-- Fuente: «Consulta clientes» del sistema anterior (10/11/2026). Este archivo
-- lo arma clientes.py (scripts/import_f20cd0d2). No lo edites a mano.
--
-- CÓMO CORRERLO
--   Corre las {n} partes en orden, una por una: pega el archivo entero en el
--   SQL Editor y dale Run. La tabla del final es el reporte.
--   Se puede volver a correr: un cliente con el mismo nombre y teléfono que
--   ya esté en el negocio no se duplica.
--
-- TODO O NADA: una transacción. Si algo no cuadra, revierte la parte entera.
-- Diagnóstico de prod (10-nov): el negocio no tenía clientes; la tabla no
-- tiene reglas de unicidad; triggers: updated_at (solo UPDATE) e historial.
-- ============================================================================

begin;
set local lock_timeout = '5s';
set local statement_timeout = '180s';
-- Historial de cambios: customers tiene trg_zz_change_history y anotaría
-- {total} «cliente creado» sin usuario. fn_change_history_record ya ignora lo
-- que siembra el sistema (request.path con /rpc/fn_seed_). Una carga desde el
-- sistema anterior es eso. Solo vale dentro de esta transacción.
set local "request.path" = '/rpc/fn_seed_import_clientes_f20cd0d2';

drop table if exists pg_temp._cli_rep;
create temp table _cli_rep (orden int, concepto text, valor text);
create temp table _cli (
  fila       int primary key,
  name       text not null,
  phone      text,
  tax_id     text,
  legal_name text,
  address    text,
  notes      text not null
) on commit drop;

create or replace function pg_temp.k(text) returns text language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(coalesce($1, '')), '\\s+', ' ', 'g')),
                   'áéíóúüñ', 'aeiouun')
$f$;

insert into _cli (fila, name, phone, tax_id, legal_name, address, notes) values
{filas};

do $chk$
declare
  v_n int;
begin
  if not exists (select 1 from public.businesses where id = '{biz}') then
    raise exception 'El negocio {biz} no existe.';
  end if;
  select count(*) into v_n from _cli;
  if v_n <> {cuantos} then
    raise exception 'La parte {k} debía traer {cuantos} clientes y trae %.', v_n;
  end if;
end
$chk$;

-- Lo que ya hay en el negocio, con la misma llave que la carga.
create temp table _cli_ya on commit drop as
select distinct pg_temp.k(x.name) as k,
       coalesce(regexp_replace(x.phone, '\\D', '', 'g'), '') as tel
from public.customers x
where x.business_id = '{biz}';

insert into _cli_rep
select 1, 'Parte', '{k} de {n} (filas {a}–{b} del archivo)'
union all
select 2, 'Clientes en esta parte', count(*)::text from _cli
union all
select 4, 'Ya estaban (mismo nombre y teléfono): no se duplican',
       count(*)::text
from _cli c
where exists (select 1 from _cli_ya y
              where y.k = pg_temp.k(c.name) and y.tel = coalesce(c.phone, ''))
union all
select 5, 'Teléfono ya usado en el negocio por OTRO nombre (se cargan igual)',
       count(*)::text
from _cli c
where c.phone is not null
  and not exists (select 1 from _cli_ya y
                  where y.k = pg_temp.k(c.name) and y.tel = c.phone)
  and exists (select 1 from _cli_ya y where y.tel = c.phone);

with nuevos as (
  insert into public.customers (business_id, name, phone, tax_id, legal_name, address, notes)
  select '{biz}', c.name, c.phone, c.tax_id, c.legal_name, c.address, c.notes
  from _cli c
  where not exists (select 1 from _cli_ya y
                    where y.k = pg_temp.k(c.name) and y.tel = coalesce(c.phone, ''))
  order by c.fila
  returning 1
)
insert into _cli_rep select 3, 'Cargados ahora', count(*)::text from nuevos;

-- Comprobación: cada cliente de la parte quedó en el negocio.
do $ver$
declare
  v_faltan int;
begin
  select count(*) into v_faltan
  from _cli c
  where not exists (
    select 1 from public.customers x
    where x.business_id = '{biz}'
      and pg_temp.k(x.name) = pg_temp.k(c.name)
      and coalesce(regexp_replace(x.phone, '\\D', '', 'g'), '') = coalesce(c.phone, ''));
  if v_faltan > 0 then
    raise exception 'Faltan % clientes de la parte {k} después de la carga.', v_faltan;
  end if;
  raise notice 'OK: parte {k} de {n}. Commit.';
end
$ver$;

insert into _cli_rep
select 6, 'Clientes del negocio ahora', count(*)::text
from public.customers where business_id = '{biz}'
union all
select 7, 'Del sistema anterior en el negocio (el archivo trae {total}; al terminar '
       || 'deben ser {total} menos los que ya estaban)',
       count(*)::text
from public.customers
where business_id = '{biz}' and notes like '{marca}%';

commit;

select concepto, valor from pg_temp._cli_rep order by orden;
"""

ROLLBACK = """-- ============================================================================
-- CLIENTES del negocio f20cd0d2 — ROLLBACK
-- Business {biz}
--
-- Borra los clientes de la carga (las notas empiezan con «{marca}»).
-- ABORTA sin borrar nada si alguno ya se usó (venta, comprobante, crédito,
-- puntos…): cualquier tabla con customer_id que lo apunte.
-- Este archivo lo arma clientes.py. No lo edites a mano.
-- ============================================================================

begin;
set local lock_timeout = '5s';
set local statement_timeout = '180s';

do $rb$
declare
  v_ids   uuid[];
  v_t     record;
  v_usado int;
  v_total int := 0;
  v_donde text := '';
begin
  select array_agg(id) into v_ids
  from public.customers
  where business_id = '{biz}' and notes like '{marca}%';
  if v_ids is null then
    raise notice 'No hay clientes de la carga. Nada que borrar.';
    return;
  end if;

  for v_t in
    select c.table_schema, c.table_name
    from information_schema.columns c
    join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name
     and t.table_type = 'BASE TABLE'
    where c.table_schema = 'public' and c.column_name = 'customer_id'
  loop
    execute format('select count(*) from %I.%I where customer_id = any($1)',
                   v_t.table_schema, v_t.table_name)
      into v_usado using v_ids;
    if v_usado > 0 then
      v_total := v_total + v_usado;
      v_donde := v_donde || format(' %s=%s', v_t.table_name, v_usado);
    end if;
  end loop;

  if v_total > 0 then
    raise exception 'No se borra nada: hay clientes de la carga ya usados (%).', btrim(v_donde);
  end if;

  delete from public.customers where id = any(v_ids);
  raise notice 'Rollback: % clientes de la carga borrados.', cardinality(v_ids);
end
$rb$;

commit;
"""


if __name__ == '__main__':
    filas, cs, sin_datos, repetidos = cargar()
    total = len(cs)
    partes = [cs[i:i + PARTE] for i in range(0, total, PARTE)]
    n = len(partes)
    for viejo in os.listdir(HERE):
        if viejo.startswith('IMPORT_CLIENTES_') and viejo.endswith('.sql'):
            os.remove(os.path.join(HERE, viejo))
    for k, p in enumerate(partes, 1):
        valores = ',\n'.join(
            f"  ({c['fila']}, {q(c['name'])}, {q(c['phone'])}, {q(c['tax_id'])}, "
            f"{q(c['legal_name'])}, {q(c['address'])}, {q(c['notes'])})" for c in p)
        sql = TPL.format(k=k, n=n, a=p[0]['fila'], b=p[-1]['fila'], biz=BUSINESS,
                         filas=valores, cuantos=len(p), total=total, marca=MARCA)
        open(os.path.join(HERE, f'IMPORT_CLIENTES_{k}_de_{n}.sql'), 'w', encoding='utf-8').write(sql)
    open(os.path.join(HERE, '99_rollback_clientes.sql'), 'w', encoding='utf-8').write(
        ROLLBACK.format(biz=BUSINESS, marca=MARCA))
    with open(os.path.join(HERE, 'revision_clientes.csv'), 'w', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, fieldnames=['fila', 'name', 'phone', 'tax_id', 'legal_name',
                                          'address', 'notes'])
        w.writeheader()
        w.writerows(cs)
    print(f'archivo: {len(filas)} filas · se cargan {total} · sin ningún dato: {sin_datos} · '
          f'repetidos (mismo nombre, tel. y RNC): {repetidos}')
    print(f'  con teléfono {sum(1 for c in cs if c["phone"])} · con RNC/cédula '
          f'{sum(1 for c in cs if c["tax_id"])} · con razón social '
          f'{sum(1 for c in cs if c["legal_name"])} · con dirección '
          f'{sum(1 for c in cs if c["address"])}')
    print(f'ok → {n} partes IMPORT_CLIENTES_k_de_{n}.sql, 99_rollback_clientes.sql, '
          'revision_clientes.csv')

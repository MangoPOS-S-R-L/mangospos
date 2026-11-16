#!/usr/bin/env python3
"""Genera 20_separar_insumos.sql (FOOD SHOP) a partir de revision_insumos.csv.

Uso: python3 -I build_20_separar_insumos.py [revision_insumos.csv] [20_separar_insumos.sql]

El SQL separa:
  - los productos que COMPARTEN insumo (lo calcula la base al correr);
  - las filas del CSV con accion SEPARAR (MISMO y REVISAR no se tocan).
Filas DUEÑO del CSV: fijan qué producto se queda con un insumo compartido
(producto = el que se queda, insumo_actual = el insumo).
No edites el .sql a mano salvo la línea v_aplicar: cambia el CSV y vuelve a
correr esto.
"""
import csv
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
SRC = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "revision_insumos.csv"
DST = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else AQUI / "20_separar_insumos.sql"


def q(s):
    return "null" if s in (None, "") else "'" + s.replace("'", "''") + "'"


def main():
    filas = list(csv.DictReader(open(SRC, encoding="utf-8-sig")))
    sep = [r for r in filas if r["accion"].strip().upper() == "SEPARAR"]
    duenos = [r for r in filas if r["accion"].strip().upper() in ("DUEÑO", "DUENO")]
    if not duenos:
        valores_duenos = "    (null::text, null::text)"
    else:
        valores_duenos = ",\n".join(
            f"    ({q(r['producto'])}, {q(r['insumo_actual'])})" for r in duenos
        )
    if not sep:
        valores = "    (0, null::text, null::text, null::text)"
    else:
        valores = ",\n".join(
            f"    ({r['n']}, {q(r['producto'])}, {q(r['insumo_actual'])}, {q(r['insumo_destino'].strip())})"
            for r in sep
        )
    acciones = {}
    for r in filas:
        a = r["accion"].strip().upper()
        acciones[a] = acciones.get(a, 0) + 1
    sql = PLANTILLA.replace("@@VALORES@@", valores) \
                   .replace("@@DUENOS@@", valores_duenos) \
                   .replace("@@N_SEP@@", str(len(sep))) \
                   .replace("@@RESUMEN_CSV@@", " · ".join(f"{k} {v}" for k, v in sorted(acciones.items())))
    DST.write_text(sql, encoding="utf-8")
    # Variante que APLICA: idéntica salvo la línea v_aplicar y un aviso arriba.
    linea = "  v_aplicar constant boolean := false;   -- ← PASO 2: cambiar a true para APLICAR"
    assert sql.count(linea) == 1
    aplicar = sql.replace(linea, "  v_aplicar constant boolean := true;    -- ESTE ARCHIVO APLICA") \
                 .replace("-- PASO 1: correr TAL CUAL (v_aplicar = false): sale el PLAN y no cambia nada.",
                          "-- *** ESTE ARCHIVO APLICA LOS CAMBIOS (v_aplicar = true). ***\n"
                          "-- Correrlo solo después de revisar el plan de 20_separar_insumos.sql.\n"
                          "-- PASO 1 (ya hecho): 20_separar_insumos.sql sin aplicar mostró el PLAN.")
    dst_aplicar = DST.with_name(DST.stem + "_APLICAR.sql")
    dst_aplicar.write_text(aplicar, encoding="utf-8")
    print(f"{DST.name}: {len(sep)} filas SEPARAR del CSV ({acciones})")


PLANTILLA = r"""-- ============================================================================
-- FOOD SHOP f054fbc2 — SEPARAR INSUMOS COMPARTIDOS (CAMBIA DATOS si v_aplicar)
--
-- GENERADO por build_20_separar_insumos.py desde revision_insumos.csv
-- (@@RESUMEN_CSV@@). No editar a mano salvo la línea v_aplicar.
--
-- Problema (08-nov): al marcar «Inventariable», fn_menu_item_set_inventory_tracked
-- enlazó cada producto al primer insumo con su mismo SKU. Los SKU repetidos
-- (códigos cortados a 11 dígitos) dejaron ~199 productos descontando del
-- insumo de OTRO: CORONA descuenta de «CORONITA 210 ML», los 5 FRUIT PARADISE
-- de «CEREZA», etc.
--
-- Qué hace (solo productos activos, inventariables, SIN receta):
--   1. Cada insumo compartido se queda con el producto indicado en una fila
--      DUEÑO del CSV; si no hay, con el que se llama igual; si ninguno, con el
--      de más palabras en común. Los demás se separan.
--   2. Se separan también las @@N_SEP@@ filas SEPARAR del CSV (el insumo era otro producto).
--   3. Destino de cada separado: el insumo indicado en el CSV; si no, un insumo
--      LIBRE del negocio con su mismo nombre (CORONA → «CORONA.»); si no hay,
--      uno NUEVO con su nombre (unidad y empaque copiados del que usaba, sin
--      SKU ni código de barras, existencia 0 en la bodega principal).
-- Existencia: NO se mueve. El insumo compartido conserva la suya; los
-- separados arrancan con la que ya tenga su insumo (o 0). Después hay que
-- hacer CONTEO FÍSICO de la lista que sale al final.
-- No toca recetas, precios, ventas ni movimientos pasados. No borra nada.
--
-- PASO 1: correr TAL CUAL (v_aplicar = false): sale el PLAN y no cambia nada.
-- PASO 2: revisar el plan; cambiar v_aplicar a true y volver a correr.
-- Respaldo: public.zz_backup_insumos_sophisticated_20261108 (RLS, sin
-- políticas). Deshacer: 21_deshacer_separar_insumos.sql.
-- Se detiene sin cambiar nada si al final quedaría un insumo compartido o si
-- una fila del CSV encuentra más de un producto.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

create table if not exists public.zz_backup_insumos_sophisticated_20261108 (
  id       bigserial primary key,
  corrida  timestamptz not null,
  tipo     text not null,   -- corrida | plan | menu_item | insumo_creado | stock_creado (+ _deshecho)
  ref_id   uuid not null,
  datos    jsonb not null
);
alter table public.zz_backup_insumos_sophisticated_20261108 enable row level security;

do $sep$
declare
  v_aplicar constant boolean := false;   -- ← PASO 2: cambiar a true para APLICAR
  v_biz     constant uuid := 'f054fbc2-3fb7-4e34-a020-11341ff11d84';
  v_corrida constant timestamptz := clock_timestamp();
  v_wh   uuid;
  v_new  uuid;
  v_txt  text;
  r      record;
begin
  create or replace function pg_temp.clave(t text) returns text
  language sql immutable as $f$
    select regexp_replace(translate(lower(coalesce(t, '')), 'áéíóúüñàèìòù',
                                    'aeiouunaeiou'), '[^a-z0-9]+', '', 'g')
  $f$;
  create or replace function pg_temp.tok(t text) returns text[]
  language sql immutable as $f$
    select string_to_array(btrim(regexp_replace(
             translate(lower(coalesce(t, '')), 'áéíóúüñàèìòù', 'aeiouunaeiou'),
             '[^a-z0-9]+', ' ', 'g')), ' ')
  $f$;

  if not exists (select 1 from public.businesses where id = v_biz) then
    raise exception 'No encuentro FOOD SHOP. No se cambió nada.';
  end if;

  insert into public.zz_backup_insumos_sophisticated_20261108 (corrida, tipo, ref_id, datos)
  values (v_corrida, 'corrida', v_biz, jsonb_build_object('aplicar', v_aplicar));

  -- Productos que descuentan por enlace directo (sin receta).
  create temp table t_p on commit drop as
  select m.id, m.name, m.cost, m.inventory_item_id as inv_id, pg_temp.clave(m.name) as k
  from public.menu_items m
  where m.business_id = v_biz and m.is_active and m.is_inventory_tracked
    and m.inventory_item_id is not null
    and not exists (select 1 from public.recipes rc
                    join public.recipe_ingredients ri on ri.recipe_id = rc.id
                    where rc.menu_item_id = m.id);

  create temp table t_i on commit drop as
  select i.id, i.name, coalesce(i.is_active, true) as is_active, i.created_at,
         pg_temp.clave(i.name) as k,
         exists (select 1 from public.inventory_stock s where s.item_id = i.id) as tiene_fila
  from public.inventory_items i
  where i.business_id = v_biz;

  -- 1. Grupos compartidos y su dueño (filas DUEÑO del CSV mandan).
  create temp table t_duenio on commit drop as
  select * from (values
@@DUENOS@@
  ) v(producto, insumo)
  where v.producto is not null;

  create temp table t_owner on commit drop as
  select distinct on (p.inv_id) p.inv_id, p.id as owner_id
  from t_p p
  join t_i i on i.id = p.inv_id
  where p.inv_id in (select inv_id from t_p group by inv_id having count(*) > 1)
  order by p.inv_id,
           exists (select 1 from t_duenio d
                   where pg_temp.clave(d.producto) = p.k
                     and pg_temp.clave(d.insumo) = i.k) desc,
           (p.k = i.k) desc,
           cardinality(array(select unnest(pg_temp.tok(p.name))
                             intersect select unnest(pg_temp.tok(i.name)))) desc,
           p.name;

  create temp table t_sep (
    id uuid primary key, name text, cost numeric, k text, inv_antes uuid,
    motivo text, destino_pedido text, destino_id uuid, destino_tipo text
  ) on commit drop;

  insert into t_sep (id, name, cost, k, inv_antes, motivo)
  select p.id, p.name, p.cost, p.k, p.inv_id, 'compartido'
  from t_p p
  join t_owner o on o.inv_id = p.inv_id
  where p.id <> o.owner_id;

  -- 2. Filas SEPARAR del CSV (por nombre del producto + nombre del insumo actual).
  create temp table t_csv on commit drop as
  select * from (values
@@VALORES@@
  ) v(n, producto, insumo_actual, insumo_destino)
  where v.producto is not null;

  select string_agg(format('fila %s %s (%s productos)', c.n, c.producto, x.cnt), ' | ')
    into v_txt
  from t_csv c
  cross join lateral (
    select count(*) as cnt from t_p p join t_i i on i.id = p.inv_id
    where p.k = pg_temp.clave(c.producto) and i.k = pg_temp.clave(c.insumo_actual)
  ) x
  where x.cnt > 1;
  if v_txt is not null then
    raise exception 'Fila del CSV con más de un producto: %. No se cambió nada.', v_txt;
  end if;

  insert into t_sep (id, name, cost, k, inv_antes, motivo, destino_pedido)
  select p.id, p.name, p.cost, p.k, p.inv_id, 'revision', nullif(c.insumo_destino, '')
  from t_csv c
  join t_p p on p.k = pg_temp.clave(c.producto)
  join t_i i on i.id = p.inv_id and i.k = pg_temp.clave(c.insumo_actual)
  on conflict (id) do update set motivo = 'revision', destino_pedido = excluded.destino_pedido;

  -- 3. Destino. a) el pedido en el CSV.
  select string_agg(format('%s → «%s» (%s)', s.name, s.destino_pedido, x.cnt), ' | ')
    into v_txt
  from t_sep s
  cross join lateral (select count(*) as cnt from t_i i
                      where i.is_active and i.k = pg_temp.clave(s.destino_pedido)) x
  where s.destino_pedido is not null and x.cnt <> 1;
  if v_txt is not null then
    raise exception 'Insumo destino del CSV inexistente o repetido: %. No se cambió nada.', v_txt;
  end if;

  update t_sep s
     set destino_id = i.id, destino_tipo = 'indicado en el CSV'
  from t_i i
  where s.destino_pedido is not null and i.is_active and i.k = pg_temp.clave(s.destino_pedido);

  -- b) un insumo LIBRE con su mismo nombre: activo, distinto del que deja y
  --    que no use ningún producto que se queda donde está.
  update t_sep s
     set destino_id = c.id, destino_tipo = 'existente libre'
  from (
    select distinct on (s2.id) s2.id as sep_id, i.id
    from t_sep s2
    join t_i i on i.is_active and i.k = s2.k and i.id <> s2.inv_antes
    where s2.destino_id is null
      and not exists (select 1 from t_p p
                      where p.inv_id = i.id
                        and p.id not in (select id from t_sep))
    order by s2.id, i.tiene_fila desc, i.created_at, i.id
  ) c
  where c.sep_id = s.id;

  -- Dos separados no pueden caer en el mismo insumo existente.
  update t_sep s
     set destino_id = null, destino_tipo = null
  where s.destino_tipo = 'existente libre'
    and exists (select 1 from t_sep o
                where o.destino_id = s.destino_id and o.id < s.id);

  -- c) el resto, insumo NUEVO.
  update t_sep set destino_tipo = 'nuevo' where destino_id is null;

  select string_agg(distinct s.name, ' | ') into v_txt
  from t_sep s
  join t_sep o on o.k = s.k and o.id <> s.id
  where s.destino_tipo = 'nuevo' and o.destino_tipo = 'nuevo';
  if v_txt is not null then
    raise exception 'Dos productos crearían insumos con el mismo nombre: %. No se cambió nada.', v_txt;
  end if;

  -- Invariante: al final ningún insumo queda con más de un producto.
  select string_agg(format('«%s» (%s)', i.name, f.n), ' | ') into v_txt
  from (
    select coalesce(s.destino_id, case when s.id is null then p.inv_id end) as inv, count(*) as n
    from t_p p
    left join t_sep s on s.id = p.id
    group by 1
  ) f
  join t_i i on i.id = f.inv
  where f.inv is not null and f.n > 1;
  if v_txt is not null then
    raise exception 'Quedarían insumos compartidos: %. No se cambió nada.', v_txt;
  end if;

  -- Plan (se guarda siempre, para el reporte).
  insert into public.zz_backup_insumos_sophisticated_20261108 (corrida, tipo, ref_id, datos)
  select v_corrida, 'plan', s.id,
         jsonb_build_object(
           'producto', s.name, 'motivo', s.motivo,
           'insumo_antes', ia.name, 'insumo_antes_id', s.inv_antes,
           'queda_con', (select p.name from t_owner o join t_p p on p.id = o.owner_id
                         where o.inv_id = s.inv_antes),
           'destino_tipo', s.destino_tipo,
           'destino', coalesce(idest.name, s.name))
  from t_sep s
  join t_i ia on ia.id = s.inv_antes
  left join t_i idest on idest.id = s.destino_id;

  if not v_aplicar then
    return;
  end if;

  select w.id into v_wh
  from public.warehouses w
  where w.business_id = v_biz and coalesce(w.is_active, true)
    and w.name is distinct from '__IN_TRANSIT__'
  order by w.is_main desc nulls last, w.created_at asc nulls first
  limit 1;
  if v_wh is null then
    raise exception 'FOOD SHOP no tiene bodega activa. No se cambió nada.';
  end if;

  for r in select * from t_sep order by name loop
    insert into public.zz_backup_insumos_sophisticated_20261108 (corrida, tipo, ref_id, datos)
    select v_corrida, 'menu_item', m.id, to_jsonb(m)
    from public.menu_items m where m.id = r.id;

    if r.destino_tipo = 'nuevo' then
      -- Copia del insumo que usaba (unidad, empaque, costeo, clasificación,
      -- mínimos…), con su nombre, sin SKU ni código y con id nuevo.
      insert into public.inventory_items
      select (jsonb_populate_record(
                null::public.inventory_items,
                (to_jsonb(src) - 'sku' - 'barcode')
                || jsonb_build_object(
                     'id', gen_random_uuid(),
                     'name', r.name,
                     'cost', coalesce(nullif(r.cost, 0), src.cost, 0),
                     'is_active', true,
                     'created_at', now(),
                     'updated_at', now())
             )).*
      from public.inventory_items src
      where src.id = r.inv_antes
      returning id into v_new;

      insert into public.zz_backup_insumos_sophisticated_20261108 (corrida, tipo, ref_id, datos)
      values (v_corrida, 'insumo_creado', v_new, jsonb_build_object('producto', r.name));
    else
      v_new := r.destino_id;
    end if;

    -- Fila de existencia en la bodega principal (como hace la app al crear
    -- un insumo), para que se vea en Insumos con esa bodega elegida.
    insert into public.inventory_stock (warehouse_id, item_id, quantity)
    values (v_wh, v_new, 0)
    on conflict (warehouse_id, item_id) do nothing;
    if found then
      insert into public.zz_backup_insumos_sophisticated_20261108 (corrida, tipo, ref_id, datos)
      values (v_corrida, 'stock_creado', v_new, jsonb_build_object('warehouse_id', v_wh));
    end if;

    update public.menu_items set inventory_item_id = v_new where id = r.id;
  end loop;
end
$sep$;

-- ── Reporte de ESTA corrida (una sola tabla) ───────────────────────────────
with ult as (
  select max(corrida) as corrida
  from public.zz_backup_insumos_sophisticated_20261108 where tipo = 'corrida'
),
c as (
  select b.* from public.zz_backup_insumos_sophisticated_20261108 b, ult
  where b.corrida = ult.corrida
),
pl as (select datos as d from c where tipo = 'plan'),
r(orden, seccion, total, item, detalle) as (
  select 0, '0 Estado', null::bigint,
         case when (select (datos->>'aplicar')::boolean from c where tipo = 'corrida')
              then 'APLICADO' else 'SOLO PLAN (no se cambió nada)' end,
         format('%s productos se separan · %s a un insumo existente · %s insumos nuevos',
                (select count(*) from pl),
                (select count(*) from pl where d->>'destino_tipo' <> 'nuevo'),
                (select count(*) from pl where d->>'destino_tipo' = 'nuevo'))
  union all
  select 1, '1 Insumo compartido', count(*) over (), d->>'insumo_antes',
         format('queda con «%s» · se van: %s', d->>'queda_con',
                string_agg(format('%s → «%s» (%s)', d->>'producto', d->>'destino', d->>'destino_tipo'),
                           ' | ' order by d->>'producto'))
  from pl where d->>'motivo' = 'compartido'
  group by d->>'insumo_antes', d->>'queda_con'
  union all
  select 2, '2 Revisión (CSV)', count(*) over (), d->>'producto',
         format('dejaba «%s» → «%s» (%s)', d->>'insumo_antes', d->>'destino', d->>'destino_tipo')
  from pl where d->>'motivo' = 'revision'
  union all
  select 3, '3 Para CONTEO FÍSICO', count(*) over (), x.insumo, x.por
  from (
    select d->>'destino' as insumo, 'producto ' || (d->>'producto') as por from pl
    union
    select d->>'insumo_antes', coalesce('se queda con ' || (d->>'queda_con'), 'queda libre (ningún producto lo usa)') from pl
  ) x
)
select seccion, total, item, detalle
from r
order by orden, item;
"""

if __name__ == "__main__":
    main()

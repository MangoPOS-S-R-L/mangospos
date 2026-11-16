#!/usr/bin/env python3
"""Genera 12_igualar.sql a partir de revision_pares.csv.

Uso: python3 -I build_12_igualar.py [revision_pares.csv] [12_igualar.sql]

Toma del CSV:
  - sección 1 con accion IGUALAR: renombra fs_id y gb_id a nombre_final
    (y, si trae categoria_final, mueve los dos a esa categoría);
  - sección 2 con accion MOVER: mueve fs_id(s) y gb_id(s) a categoria_final.
Todo lo demás (NO, DEJAR, REVISAR) no se toca.
No edites 12_igualar.sql a mano: cambia el CSV y vuelve a correr esto.
"""
import csv
import pathlib
import sys

AQUI = pathlib.Path(__file__).resolve().parent
SRC = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else AQUI / "revision_pares.csv"
DST = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else AQUI / "12_igualar.sql"


def q(s):
    return "null" if s in (None, "") else "'" + s.replace("'", "''") + "'"


def main():
    filas = list(csv.DictReader(open(SRC, encoding="utf-8-sig")))
    dec = []  # (n, negocio, id, nombre_antes, nombre_final, categoria_final)
    for r in filas:
        sec, acc = r["seccion"][:1], r["accion"].strip().upper()
        if sec == "1" and acc == "IGUALAR":
            final = r["nombre_final"].strip().upper()
            if not final:
                sys.exit(f"Fila {r['n']}: IGUALAR sin nombre_final")
            cat = r["categoria_final"].strip() or None
            dec.append((r["n"], "FOOD SHOP", r["fs_id"], r["fs_nombre"], final, cat))
            dec.append((r["n"], "GASTROBAR", r["gb_id"], r["gb_nombre"], final, cat))
        elif sec == "2" and acc == "MOVER":
            cat = r["categoria_final"].strip()
            if not cat:
                sys.exit(f"Fila {r['n']}: MOVER sin categoria_final")
            for neg, ids, nom in (("FOOD SHOP", r["fs_id"], r["fs_nombre"]),
                                  ("GASTROBAR", r["gb_id"], r["gb_nombre"])):
                for i in filter(None, ids.split(",")):
                    dec.append((r["n"], neg, i.strip(), nom, None, cat))
    ids = [d[2] for d in dec]
    if len(ids) != len(set(ids)):
        sys.exit("Un producto aparece en más de una decisión")
    valores = ",\n".join(
        f"    ({n}, {q(neg)}, {q(i)}::uuid, {q(antes)}, {q(final)}, {q(cat)})"
        for n, neg, i, antes, final, cat in dec
    )
    n_nombre = sum(1 for d in dec if d[4])
    n_cat = sum(1 for d in dec if d[5])
    sql = PLANTILLA.replace("@@VALORES@@", valores) \
                   .replace("@@N_NOMBRE@@", str(n_nombre)) \
                   .replace("@@N_CAT@@", str(n_cat))
    DST.write_text(sql, encoding="utf-8")
    print(f"{DST.name}: {len(dec)} productos · {n_nombre} con nombre final · {n_cat} con categoría final")


PLANTILLA = r"""-- ============================================================================
-- Sophisticated Management — IGUALAR PRODUCTOS ENTRE NEGOCIOS (CAMBIA DATOS)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- GENERADO por build_12_igualar.py desde revision_pares.csv (decisiones del
-- 08-nov-2026). No editar a mano: cambiar el CSV y volver a generar.
--
-- Qué hace, por id de producto:
--   - @@N_NOMBRE@@ productos toman el nombre acordado (el mismo producto se llama
--     igual en los dos negocios);
--   - @@N_CAT@@ productos pasan a la categoría acordada.
-- NO toca precios, impuestos, áreas, inventario ni el nombre de los insumos.
--
-- Mejor correrlo DESPUÉS de 10_aplicar_limpieza.sql (sirve también antes:
-- reconoce las categorías por su nombre viejo o nuevo).
-- Se detiene sin cambiar nada si: falta un producto o ya no es de su negocio;
-- alguien le cambió el nombre desde el comparador; el nombre nuevo ya lo usa
-- OTRO producto activo del mismo negocio; o la categoría destino no existe o
-- está repetida.
-- Respaldo: public.zz_backup_igualar_sophisticated_20261108 (RLS encendido,
-- sin políticas). Deshacer: 13_deshacer_igualar.sql. Re-ejecutarlo no hace daño.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

create table if not exists public.zz_backup_igualar_sophisticated_20261108 (
  id       bigserial primary key,
  corrida  timestamptz not null,
  tipo     text not null,   -- corrida | menu_item (+ _deshecho)
  negocio  text not null,
  ref_id   uuid not null,
  datos    jsonb not null   -- la fila ANTES del cambio
);
alter table public.zz_backup_igualar_sophisticated_20261108 enable row level security;

do $igualar$
declare
  v_corrida constant timestamptz := clock_timestamp();
  v_txt text;
begin
  create or replace function pg_temp.clave(t text) returns text
  language sql immutable as $f$
    select regexp_replace(
             translate(lower(coalesce(t, '')), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                               'aeiouunaeiouaeiouunaeiou'),
             '[^a-z0-9]+', '', 'g')
  $f$;
  -- Categoría: nombre viejo y nombre corregido por 10 cuentan como la misma.
  create or replace function pg_temp.cat_k(t text) returns text
  language sql immutable as $f$
    select case pg_temp.clave(t)
             when 'bebidasalcoholica'    then 'bebidasalcoholicas'
             when 'bebidashidratanteses' then 'bebidashidratantes'
             when 'cigarilloselectr'     then 'cigarrilloselectronicos'
             when 'cervezasartesan'      then 'cervezasartesanales'
             when 'cervezasnacional'     then 'cervezasnacionales'
             when 'cockteles'            then 'cocteles'
             when 'productoslacte'       then 'productoslacteos'
             when 'aguas'                then 'aguasyhielo'
             else pg_temp.clave(t) end
  $f$;

  create temp table t_biz on commit drop as
  select * from (values
    ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
    ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
  ) v(negocio, id);

  create temp table t_dec on commit drop as
  select v.*, b.id as business_id
  from (values
@@VALORES@@
  ) v(n, negocio, id, nombre_antes, nombre_final, categoria_final)
  join t_biz b on b.negocio = v.negocio;

  insert into public.zz_backup_igualar_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  values (v_corrida, 'corrida', 'AMBOS', '00000000-0000-0000-0000-000000000000',
          '{}'::jsonb);

  -- 1. Cada producto existe y es de su negocio.
  select string_agg(format('fila %s %s %s', d.n, d.negocio, d.nombre_antes), ' | ')
    into v_txt
  from t_dec d
  left join public.menu_items mi on mi.id = d.id and mi.business_id = d.business_id
  where mi.id is null;
  if v_txt is not null then
    raise exception 'No encuentro estos productos en su negocio: %. No se cambió nada.', v_txt;
  end if;

  -- 2. Nadie le cambió el nombre desde el comparador (o ya tiene el final).
  select string_agg(format('fila %s %s: «%s» ahora se llama «%s»',
                           d.n, d.negocio, d.nombre_antes, mi.name), ' | ')
    into v_txt
  from t_dec d
  join public.menu_items mi on mi.id = d.id
  where pg_temp.clave(mi.name) not in (pg_temp.clave(d.nombre_antes),
                                       pg_temp.clave(coalesce(d.nombre_final, d.nombre_antes)));
  if v_txt is not null then
    raise exception 'Cambiaron nombres desde el comparador: %. Volver a correr 05. No se cambió nada.', v_txt;
  end if;

  -- 3. El nombre nuevo no lo usa OTRO producto activo del mismo negocio.
  select string_agg(format('%s: «%s» ya es de «%s»', d.negocio, d.nombre_final, o.name), ' | ')
    into v_txt
  from t_dec d
  join public.menu_items o
    on o.business_id = d.business_id and o.is_active and o.id <> d.id
   and pg_temp.clave(o.name) = pg_temp.clave(d.nombre_final)
  where d.nombre_final is not null
    and o.id not in (select id from t_dec where nombre_final is not null);
  if v_txt is not null then
    raise exception 'Nombre repetido: %. No se cambió nada.', v_txt;
  end if;

  -- 4. Categoría destino: una sola activa en el negocio.
  create temp table t_dest on commit drop as
  select d.id, d.n, d.negocio, d.categoria_final,
         (select array_agg(c.id) from public.categories c
          where c.business_id = d.business_id and c.is_active
            and pg_temp.cat_k(c.name) = pg_temp.cat_k(d.categoria_final)) as cats
  from t_dec d
  where d.categoria_final is not null;

  select string_agg(format('fila %s %s → %s (%s)', n, negocio, categoria_final,
                           coalesce(cardinality(cats), 0)), ' | ')
    into v_txt
  from t_dest
  where coalesce(cardinality(cats), 0) <> 1;
  if v_txt is not null then
    raise exception 'Categoría destino inexistente o repetida: %. No se cambió nada.', v_txt;
  end if;

  -- Respaldo y cambios (solo lo que de verdad cambia).
  create temp table t_cambio on commit drop as
  select d.id, d.negocio,
         coalesce(d.nombre_final, mi.name) as name_despues,
         coalesce(t.cats[1], mi.category_id) as cat_despues
  from t_dec d
  join public.menu_items mi on mi.id = d.id
  left join t_dest t on t.id = d.id
  where coalesce(d.nombre_final, mi.name) is distinct from mi.name
     or coalesce(t.cats[1], mi.category_id) is distinct from mi.category_id;

  insert into public.zz_backup_igualar_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  select v_corrida, 'menu_item', c.negocio, c.id, to_jsonb(mi)
  from t_cambio c
  join public.menu_items mi on mi.id = c.id;

  update public.menu_items mi
     set name = c.name_despues,
         category_id = c.cat_despues
  from t_cambio c
  where mi.id = c.id;
end
$igualar$;

-- ── Reporte de ESTA corrida (una sola tabla) ───────────────────────────────
with ult as (
  select max(corrida) as corrida
  from public.zz_backup_igualar_sophisticated_20261108
  where tipo = 'corrida'
),
x as (
  select b.negocio, b.datos as antes, to_jsonb(m) as ahora
  from public.zz_backup_igualar_sophisticated_20261108 b
  join ult on b.corrida = ult.corrida
  join public.menu_items m on m.id = b.ref_id
  where b.tipo = 'menu_item'
),
r(negocio, orden, cambio, total, ejemplos) as (
  select negocio, 1, 'Nombre', count(*),
         string_agg(format('%s → %s', antes->>'name', ahora->>'name'), ' | '
                    order by ahora->>'name')
  from x where antes->>'name' is distinct from ahora->>'name'
  group by negocio
  union all
  select x.negocio, 2, 'Categoría', count(*),
         string_agg(format('%s: %s → %s', x.ahora->>'name', ca.name, cn.name), ' | '
                    order by x.ahora->>'name')
  from x
  left join public.categories ca on ca.id = (x.antes->>'category_id')::uuid
  left join public.categories cn on cn.id = (x.ahora->>'category_id')::uuid
  where x.antes->>'category_id' is distinct from x.ahora->>'category_id'
  group by x.negocio
  union all
  select 'AMBOS', 0, 'Productos cambiados en esta corrida', count(*), '—'
  from x
)
select negocio, cambio, total, ejemplos
from r
order by orden, negocio;
"""

if __name__ == "__main__":
    main()

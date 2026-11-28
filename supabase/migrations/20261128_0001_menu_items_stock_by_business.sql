-- =============================================================================
-- 20261128_0001 — Existencias por negocio: la vista dejaba de responder
-- =============================================================================
--
-- EL PROBLEMA (medido en prod el 28-nov-2026 con pg_stat_statements):
--   · `v_menu_items_stock` sin filtro: 1,446,291 llamadas, promedio 1,059 ms,
--     máximo 7,997 ms (el corte es statement_timeout = 8 s). La pide la
--     pantalla de Ventas en CADA cambio de existencia, en cada equipo, sin
--     filtrar por negocio. La vista es security_invoker: la base arma las
--     existencias de TODA la plataforma (recetas de todos los negocios +
--     fn_pos_stock_warehouses por cada producto con inventario) y RLS tira
--     lo ajeno al final. ≈ 2.5 h de CPU de la base por día, concentradas en
--     la hora pico.
--   · `get_products_catalog`: 16,727 llamadas, promedio 2,222 ms, máximo
--     7,998 ms → «Error cargando productos. El servidor tardó demasiado».
--     Embebe la misma vista; filtra por menu_item_id DESPUÉS de armar el
--     conteo de recetas de toda la plataforma.
--
-- QUÉ HACE:
--   1. `get_menu_items_stock(_business_id)`: la MISMA cuenta de la vista
--      (receta 1:1 o vínculo directo, bodegas de fn_pos_stock_warehouses,
--      floor(existencia / insumo por unidad)), pero con el negocio filtrado
--      desde el primer paso. Revisa el acceso una vez (como el catálogo).
--   2. La vista pasa a ser una envoltura de esa función sobre los negocios
--      del usuario (`current_user_business_ids()`). Mismas columnas, mismos
--      tipos: los equipos con versiones viejas, que la piden sin filtro,
--      ahora calculan solo lo suyo. Sin JWT (SQL Editor, cron) o con
--      service_role: todos los negocios, como antes.
--   3. `get_products_catalog`: mismo cuerpo vivo (leído con
--      pg_get_functiondef el 28-nov), solo cambia de dónde sale el stock.
--
-- NO CAMBIA: qué existencia se muestra ni qué se puede vender. La prueba
-- local compara la vista vieja contra la nueva fila por fila.
--
-- IDEMPOTENTE. ROLLBACK: 20261128_0001_menu_items_stock_by_business_ROLLBACK.sql
-- =============================================================================

begin;

-- Paso 0 (protección): si alguna función de la base viva lee la vista, se
-- avisa. La vista conserva columnas y tipos, así que sigue funcionando; el
-- aviso es para revisar si esa función corre sin JWT y esperaba todos los
-- negocios (lo sigue recibiendo: sin JWT la vista devuelve todo).
do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as fn
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prokind = 'f'
       and p.proname <> 'get_products_catalog'
       and pg_get_functiondef(p.oid) ilike '%v_menu_items_stock%'
  loop
    raise notice 'También lee v_menu_items_stock: %', r.fn;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 1. La cuenta, por negocio
-- ---------------------------------------------------------------------------

create or replace function public.get_menu_items_stock(_business_id uuid)
returns table (
  menu_item_id         uuid,
  inventory_item_id    uuid,
  unit                 text,
  available_units      numeric,
  raw_ingredient_stock numeric,
  ingredient_per_unit  numeric
)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if auth.role() != 'service_role' then
    if not exists (
      select 1 from public.current_user_business_ids() as cub(bid)
       where cub.bid = _business_id
    ) then
      raise exception 'access denied' using errcode = '42501';
    end if;
  end if;

  return query
  with items as (
    -- Solo productos con inventario del negocio: todo lo demás sale de acá.
    select mi.id, mi.business_id, mi.inventory_item_id as direct_item_id
      from public.menu_items mi
     where mi.business_id = _business_id
       and coalesce(mi.is_inventory_tracked, false) = true
  ),
  ingredients as (
    select r.menu_item_id as item_id, ri.inventory_item_id as ing_id,
           ri.quantity as qty
      from items i
      join public.recipes r on r.menu_item_id = i.id
      join public.recipe_ingredients ri on ri.recipe_id = r.id
     where ri.inventory_item_id is not null
       and coalesce(ri.quantity, 0::numeric) > 0::numeric
  ),
  ingredient_counts as (
    select g.item_id, count(*) as n
      from ingredients g
     group by g.item_id
  ),
  links as (
    -- Receta de UN insumo…
    select g.item_id, g.ing_id, g.qty as per_unit_qty
      from ingredients g
      join ingredient_counts c on c.item_id = g.item_id
     where c.n = 1
    union all
    -- …o vínculo directo, si el producto no tiene receta.
    select i.id, i.direct_item_id, 1::numeric
      from items i
     where i.direct_item_id is not null
       and not exists (
         select 1 from public.recipes r where r.menu_item_id = i.id
       )
  )
  select
    i.id,
    l.ing_id,
    ii.unit,
    floor(coalesce(sum(ist.quantity), 0::numeric)
          / nullif(l.per_unit_qty, 0::numeric)),
    coalesce(sum(ist.quantity), 0::numeric),
    l.per_unit_qty
  from items i
  join links l on l.item_id = i.id
  join public.inventory_items ii on ii.id = l.ing_id
  -- Las bodegas que ve este producto. Se resuelve UNA vez por fila.
  left join lateral (
    select public.fn_pos_stock_warehouses(i.business_id, i.id) as ids
  ) ws on true
  left join public.inventory_stock ist
    on ist.item_id = l.ing_id
   -- ids NULL = negocio sin nada configurado: suma todas, como siempre.
   and (ws.ids is null or ist.warehouse_id = any(ws.ids))
  group by i.id, l.ing_id, ii.unit, l.per_unit_qty;
end;
$$;

comment on function public.get_menu_items_stock(uuid) is
  'Existencia vendible de cada producto con inventario de UN negocio (la '
  'cuenta de v_menu_items_stock, filtrada desde el inicio). La vista y '
  'get_products_catalog salen de acá.';

revoke all on function public.get_menu_items_stock(uuid) from public, anon;
grant execute on function public.get_menu_items_stock(uuid)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. La vista: misma forma, solo los negocios del usuario
-- ---------------------------------------------------------------------------

create or replace view public.v_menu_items_stock
with (security_invoker = on) as
select s.menu_item_id,
       s.inventory_item_id,
       s.unit,
       s.available_units,
       s.raw_ingredient_stock,
       s.ingredient_per_unit
  from (
    select cub.bid as business_id
      from public.current_user_business_ids() as cub(bid)
    union
    -- Sin JWT (SQL Editor, cron) o service_role: todos, como antes.
    select b.id
      from public.businesses b
     where coalesce(auth.role(), 'service_role') = 'service_role'
  ) scope
  cross join lateral public.get_menu_items_stock(scope.business_id) s;

grant select on public.v_menu_items_stock to authenticated;

-- ---------------------------------------------------------------------------
-- 3. El catálogo de la pantalla Productos
-- ---------------------------------------------------------------------------

create or replace function public.get_products_catalog(_business_id uuid)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  result jsonb;
begin
  if auth.role() != 'service_role' then
    if not exists (
      select 1 from current_user_business_ids() as cub(bid)
      where cub.bid = _business_id
    ) then
      raise exception 'access denied' using errcode = '42501';
    end if;
  end if;

  with
  cats as (
    select c.id, c.name, to_jsonb(c) as row_data
    from categories c
    where c.business_id = _business_id
  ),
  mns as (
    select m.id, m.name, to_jsonb(m) as row_data
    from menus m
    where m.business_id = _business_id
  ),
  base_products as (
    select mi.id, mi.created_at, to_jsonb(mi) as row_data, mi.category_id
    from menu_items mi
    where mi.business_id = _business_id
  ),
  product_cat as (
    select bp.id as product_id, jsonb_build_object('name', c.name) as cat_data
    from base_products bp
    left join categories c on c.id = bp.category_id
  ),
  product_links as (
    select ml.item_id,
      jsonb_agg(jsonb_build_object('menu_id', ml.menu_id,
        'menus', jsonb_build_object('name', m.name)) order by ml.menu_id) as links
    from menu_item_links ml
    left join menus m on m.id = ml.menu_id
    where ml.item_id in (select id from base_products)
    group by ml.item_id
  ),
  product_taxes as (
    select mit.item_id,
      jsonb_agg(jsonb_build_object('tax_id', mit.tax_id,
        'taxes', jsonb_build_object('rate', t.rate, 'name', t.name)) order by mit.tax_id) as taxes_arr
    from menu_item_taxes mit
    left join taxes t on t.id = mit.tax_id
    where mit.item_id in (select id from base_products)
    group by mit.item_id
  ),
  -- 20261128_0001: antes leía v_menu_items_stock (toda la plataforma) y
  -- filtraba después; ahora solo este negocio.
  product_stock as (
    select vs.menu_item_id,
      jsonb_build_object('menu_item_id', vs.menu_item_id, 'available_units', vs.available_units,
        'unit', vs.unit, 'inventory_item_id', vs.inventory_item_id) as stock_data
    from public.get_menu_items_stock(_business_id) vs
  ),
  products_full as (
    select
      bp.row_data
        || jsonb_build_object('categories', pc.cat_data)
        || jsonb_build_object('menu_item_links', coalesce(pl.links, '[]'::jsonb))
        || jsonb_build_object('menu_item_taxes', coalesce(pt.taxes_arr, '[]'::jsonb))
        || case when ps.stock_data is not null
             then jsonb_build_object('stock', ps.stock_data) else '{}'::jsonb end
        as product,
      bp.created_at
    from base_products bp
    left join product_cat pc on pc.product_id = bp.id
    left join product_links pl on pl.item_id = bp.id
    left join product_taxes pt on pt.item_id = bp.id
    left join product_stock ps on ps.menu_item_id = bp.id
  )
  select jsonb_build_object(
    'products', coalesce((select jsonb_agg(product order by created_at desc) from products_full), '[]'::jsonb),
    'categories', coalesce((select jsonb_agg(row_data order by name) from cats), '[]'::jsonb),
    'menus', coalesce((select jsonb_agg(row_data order by name) from mns), '[]'::jsonb)
  ) into result;

  return result;
end;
$function$;

commit;

-- =============================================================================
-- VERIFICACIÓN (después de aplicar, como una consulta aparte).
-- Penda: debe tardar cientos de ms, no segundos, y dar las mismas filas.
-- =============================================================================
-- select count(*) as productos_con_existencia,
--        sum(available_units) as unidades
--   from public.get_menu_items_stock('35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6');

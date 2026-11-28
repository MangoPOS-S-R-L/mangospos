-- =============================================================================
-- ROLLBACK de 20261128_0001 — vuelve la vista de toda la plataforma y el
-- catálogo tal como estaban vivos el 28-nov-2026 (pg_get_functiondef).
-- =============================================================================

begin;

-- 1. La vista de 20260901_0006 (igual a la viva del 28-nov).
create or replace view public.v_menu_items_stock
with (security_invoker = on) as
with recipe_ingredient_counts as (
  select r.menu_item_id, count(*) as ingredient_count
  from public.recipes r
  join public.recipe_ingredients ri on ri.recipe_id = r.id
  where ri.inventory_item_id is not null
    and coalesce(ri.quantity, 0::numeric) > 0::numeric
  group by r.menu_item_id
), one_ingredient_recipes as (
  select r.menu_item_id, ri.inventory_item_id, ri.quantity as per_unit_qty
  from public.recipes r
  join public.recipe_ingredients ri on ri.recipe_id = r.id
  join recipe_ingredient_counts c on c.menu_item_id = r.menu_item_id
  where c.ingredient_count = 1
    and ri.inventory_item_id is not null
    and coalesce(ri.quantity, 0::numeric) > 0::numeric
), item_links as (
  select menu_item_id, inventory_item_id, per_unit_qty
  from one_ingredient_recipes
  union all
  select mi_1.id, mi_1.inventory_item_id, 1::numeric
  from public.menu_items mi_1
  where mi_1.inventory_item_id is not null
    and not exists (
      select 1 from public.recipes r where r.menu_item_id = mi_1.id
    )
)
select
  mi.id                 as menu_item_id,
  il.inventory_item_id,
  ii.unit,
  floor(coalesce(sum(ist.quantity), 0::numeric)
        / nullif(il.per_unit_qty, 0::numeric)) as available_units,
  coalesce(sum(ist.quantity), 0::numeric)      as raw_ingredient_stock,
  il.per_unit_qty                              as ingredient_per_unit
from public.menu_items mi
join item_links il on il.menu_item_id = mi.id
join public.inventory_items ii on ii.id = il.inventory_item_id
-- Las bodegas que ve este producto. Se resuelve UNA vez por fila.
left join lateral (
  select public.fn_pos_stock_warehouses(mi.business_id, mi.id) as ids
) ws on true
left join public.inventory_stock ist
  on ist.item_id = il.inventory_item_id
 -- ids NULL = negocio sin nada configurado: suma todas, como siempre.
 and (ws.ids is null or ist.warehouse_id = any(ws.ids))
where coalesce(mi.is_inventory_tracked, false) = true
group by mi.id, il.inventory_item_id, ii.unit, il.per_unit_qty;

grant select on public.v_menu_items_stock to authenticated;

-- 2. El catálogo como estaba vivo.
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
  product_stock as (
    select vs.menu_item_id,
      jsonb_build_object('menu_item_id', vs.menu_item_id, 'available_units', vs.available_units,
        'unit', vs.unit, 'inventory_item_id', vs.inventory_item_id) as stock_data
    from v_menu_items_stock vs
    where vs.menu_item_id in (select id from base_products)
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

-- 3. Ya nadie la usa.
drop function if exists public.get_menu_items_stock(uuid);

commit;

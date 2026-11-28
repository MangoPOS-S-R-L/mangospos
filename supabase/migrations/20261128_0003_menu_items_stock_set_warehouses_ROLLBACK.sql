-- =============================================================================
-- ROLLBACK de 20261128_0003 — vuelve get_menu_items_stock a resolver las
-- bodegas producto por producto (versión de 20261128_0001) y los comentarios
-- de fn_pos_stock_warehouses / fn_resolve_area_warehouse a los de antes.
-- =============================================================================

begin;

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

comment on function public.fn_pos_stock_warehouses(uuid, uuid) is
  'Bodegas de las que sale un producto, en orden de cascada. Un elemento si '
  'resuelve por área; las marcadas shows_in_pos si no; NULL = todas. Se '
  'llama una vez por producto en el auto-86, así que evita evaluar el '
  'resolvedor de área dos veces.';

comment on function public.fn_resolve_area_warehouse(uuid, uuid) is
  'La bodega del área de producción de un producto, o NULL si no tiene área, '
  'si el área no tiene bodega, o si la bandera warehouse_sections_enabled '
  'está apagada. Separada de fn_resolve_consumption_warehouse para poder '
  'distinguir "resolvió por área" de "cayó en las bodegas del punto de '
  'venta".';

commit;

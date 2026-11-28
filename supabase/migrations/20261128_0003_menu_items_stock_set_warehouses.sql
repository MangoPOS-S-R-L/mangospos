-- =============================================================================
-- 20261128_0003 — Existencias: las bodegas de todos los productos de una vez
-- =============================================================================
--
-- EL PROBLEMA (medido en prod el 28-nov-2026, Penda, después de 0001):
--   get_menu_items_stock tardaba 3,892 ms; llamar fn_pos_stock_warehouses
--   para cada producto con inventario, SOLO eso, tardaba 4,402 ms (2,143
--   llamadas, ~2 ms cada una: dos funciones SECURITY DEFINER anidadas, cada
--   una con sus consultas). Es todo el tiempo de la pantalla Productos y de
--   las existencias de Ventas en los negocios grandes.
--
-- QUÉ HACE: get_menu_items_stock resuelve las bodegas en conjunto, con la
--   MISMA regla de fn_pos_stock_warehouses + fn_resolve_area_warehouse
--   (cuerpos vivos leídos el 28-nov, iguales a 20260902_0003 / 20260901_0006):
--     (1) negocio con secciones por área → la bodega de producción activa
--         del área del producto (N:M; si no tiene ninguna, el código legacy),
--         la primera por display_order, nombre, id;
--     (2) si no resolvió → las bodegas marcadas para el punto de venta;
--     (3) si no hay ninguna → NULL = todas.
--   Mismas columnas, misma firma: la vista y get_products_catalog no cambian.
--
-- NO TOCA fn_pos_stock_warehouses ni fn_resolve_area_warehouse (las usa el
--   auto-86 al vender, producto por producto). La regla queda en dos lugares:
--   el comentario de cada función lo dice; quien cambie una, cambia la otra.
--   La prueba local compara la vista de antes contra esta, fila por fila.
--
-- IDEMPOTENTE. ROLLBACK: 20261128_0003_menu_items_stock_set_warehouses_ROLLBACK.sql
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
  with cfg as (
    select
      coalesce(
        (select bs.warehouse_sections_enabled
           from public.business_settings bs
          where bs.business_id = _business_id),
        false
      ) as sections,
      -- (2) Las marcadas para el punto de venta, en orden de cascada.
      --     array_agg sobre cero filas = NULL → caso (3), todas.
      (select array_agg(w.id order by w.is_main desc,
                                      w.created_at asc nulls first,
                                      w.id asc)
         from public.warehouses w
        where w.business_id = _business_id
          and coalesce(w.is_active, true)
          and w.shows_in_pos) as pos_ids
  ),
  items as (
    -- Solo productos con inventario del negocio: todo lo demás sale de acá.
    select mi.id, mi.inventory_item_id as direct_item_id, mi.print_area_code
      from public.menu_items mi
     where mi.business_id = _business_id
       and coalesce(mi.is_inventory_tracked, false) = true
  ),
  -- (1) Áreas del producto: las N:M; si no tiene ninguna, el código legacy.
  item_areas as (
    select mipa.menu_item_id as item_id, mipa.print_area_id as area_id
      from items i
      join public.menu_item_print_areas mipa on mipa.menu_item_id = i.id
    union all
    select i.id, pa2.id
      from items i
      join public.print_areas pa2
        on pa2.business_id = _business_id
       and pa2.code = i.print_area_code
     where i.print_area_code is not null
       and not exists (
         select 1 from public.menu_item_print_areas x
          where x.menu_item_id = i.id
       )
  ),
  area_warehouse as (
    select distinct on (ia.item_id) ia.item_id, w.id as wid
      from item_areas ia
      join public.print_areas pa on pa.id = ia.area_id
      join public.warehouses w on w.production_area_id = pa.id
     where w.business_id = _business_id
       and coalesce(w.is_active, true)
       and w.warehouse_type = 'production'
     order by ia.item_id,
              coalesce(pa.display_order, 0) asc, pa.name asc, w.id asc
  ),
  item_warehouses as (
    select i.id as item_id,
           coalesce(
             case when c.sections and aw.wid is not null
                  then array[aw.wid] end,
             c.pos_ids
           ) as ids
      from items i
      cross join cfg c
      left join area_warehouse aw on aw.item_id = i.id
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
      join ingredient_counts ic on ic.item_id = g.item_id
     where ic.n = 1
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
  join item_warehouses iw on iw.item_id = i.id
  left join public.inventory_stock ist
    on ist.item_id = l.ing_id
   -- ids NULL = negocio sin nada configurado: suma todas, como siempre.
   and (iw.ids is null or ist.warehouse_id = any(iw.ids))
  group by i.id, l.ing_id, ii.unit, l.per_unit_qty;
end;
$$;

comment on function public.get_menu_items_stock(uuid) is
  'Existencia vendible de cada producto con inventario de UN negocio (la '
  'cuenta de v_menu_items_stock). Resuelve las bodegas en conjunto con la '
  'regla de fn_pos_stock_warehouses (20261128_0003): si cambia una, cambia '
  'la otra. La vista y get_products_catalog salen de acá.';

comment on function public.fn_pos_stock_warehouses(uuid, uuid) is
  'Bodegas de las que sale un producto, en orden de cascada. Un elemento si '
  'resuelve por área; las marcadas shows_in_pos si no; NULL = todas. La usa '
  'el auto-86 producto por producto. get_menu_items_stock aplica la MISMA '
  'regla en conjunto (20261128_0003): si cambia una, cambia la otra.';

comment on function public.fn_resolve_area_warehouse(uuid, uuid) is
  'La bodega del área de producción de un producto, o NULL si no tiene área, '
  'si el área no tiene bodega, o si la bandera warehouse_sections_enabled '
  'está apagada. Separada de fn_resolve_consumption_warehouse para poder '
  'distinguir "resolvió por área" de "cayó en las bodegas del punto de '
  'venta". get_menu_items_stock aplica la MISMA regla en conjunto '
  '(20261128_0003): si cambia una, cambia la otra.';

commit;

-- =============================================================================
-- VERIFICACIÓN (consulta aparte): Penda debe bajar de ~3,900 ms.
-- =============================================================================
-- with t0 as materialized (select clock_timestamp() as t),
-- s as materialized (
--   select count(*) as filas, sum(x.available_units) as unidades
--   from t0 cross join lateral public.get_menu_items_stock(
--     case when t0.t is not null then '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid end) x
-- ),
-- t1 as materialized (select clock_timestamp() as t from s)
-- select s.filas, s.unidades, round(extract(epoch from t1.t - t0.t) * 1000) as ms
-- from s, t0, t1;

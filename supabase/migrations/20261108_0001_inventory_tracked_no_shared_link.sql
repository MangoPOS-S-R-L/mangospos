-- =============================================================================
-- 20261108_0001 — fn_menu_item_set_inventory_tracked: un insumo por producto
-- =============================================================================
--
-- Caso (FOOD SHOP f054fbc2, 08-nov-2026): «CORONA está inventariable pero no
-- sale como insumo». Al marcar «Inventariable», la versión 20260613_0002
-- buscaba un insumo del negocio con el MISMO SKU o el MISMO nombre y enlazaba
-- el más viejo, AUNQUE YA LO USARA OTRO PRODUCTO. Con SKU repetidos (códigos
-- de barras cortados a 11 dígitos que comparten sabores y tamaños) 199
-- productos quedaron descontando del insumo de otro (CORONA → «CORONITA
-- 210 ML»; 5 FRUIT PARADISE → «CEREZA»). Los datos se separaron con
-- scripts/normalizar_catalogo_sophisticated/20_separar_insumos*.sql.
-- Además, al apagar y volver a prender «Inventariable» la función no miraba
-- el enlace que el producto ya tenía: buscaba otra vez por SKU y podía
-- devolverlo al insumo compartido.
--
-- Nueva regla para el producto TERMINADO (sin receta), en este orden:
--   a) Si ya tiene enlace a un insumo activo del negocio que no usa otro
--      producto activo → lo conserva.
--   b) Un insumo LIBRE (ningún otro producto lo tiene enlazado) con su mismo
--      nombre.
--   c) Un insumo LIBRE con su mismo SKU, solo si ese SKU es único en los dos
--      lados: un solo insumo activo y un solo producto del negocio lo tienen.
--      Así sigue enlazando con el insumo que creó Compras (PRESIDENTE REGULAR
--      PEQUEÑA → «PRESIDENTE REGULAR 355ML») y deja de hacerlo con los
--      códigos repetidos.
--   d) Si no, crea un insumo con su nombre. El SKU solo se copia si nadie
--      más lo usa (ni insumo ni otro producto).
-- Un candado por negocio (pg_advisory_xact_lock) evita que dos productos
-- marcados a la vez tomen el mismo insumo libre.
--
-- Sin cambios: firma (4 args), SECURITY DEFINER, chequeo de rol, ruta por
-- RECETA (paso 1), desactivar, stock inicial y el JSON de respuesta.
-- Reescrito sobre la definición VIVA leída con pg_get_functiondef el
-- 08-nov-2026 (idéntica a 20260613_0002). Rollback:
-- 20261108_0001_inventory_tracked_no_shared_link_ROLLBACK.sql.
-- =============================================================================

begin;

create or replace function public.fn_menu_item_set_inventory_tracked(
  p_menu_item_id uuid,
  p_tracked boolean,
  p_initial_stock numeric default 0,
  p_warehouse_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_business_id uuid;
  v_role text;
  v_item_name text;
  v_item_sku text;
  v_item_cost numeric;
  v_unit text;
  v_inventory_item_id uuid;
  v_warehouse_id uuid;
  v_movement_inserted boolean := false;
  v_via_recipe boolean := false;
  v_sku text;
begin
  if p_menu_item_id is null then
    raise exception 'MISSING_REQUIRED_PARAMS';
  end if;

  select mi.business_id, mi.name, mi.sku, coalesce(mi.cost, 0)
    into v_business_id, v_item_name, v_item_sku, v_item_cost
  from public.menu_items mi
  where mi.id = p_menu_item_id;

  if v_business_id is null then
    raise exception 'MENU_ITEM_NOT_FOUND';
  end if;

  v_role := public.user_business_role(auth.uid(), v_business_id);
  if coalesce(v_role, '') not in ('owner', 'admin', 'manager') then
    raise exception 'INSUFFICIENT_ROLE';
  end if;

  -- Desactivar: solo baja el flag (preserva histórico y el enlace).
  if not p_tracked then
    update public.menu_items
       set is_inventory_tracked = false
     where id = p_menu_item_id;

    return jsonb_build_object(
      'menu_item_id', p_menu_item_id,
      'is_inventory_tracked', false,
      'inventory_item_id', null,
      'initial_stock_recorded', 0
    );
  end if;

  -- Activar: marcar el flag.
  update public.menu_items
     set is_inventory_tracked = true
   where id = p_menu_item_id;

  -- 1) ¿Ya está linkeado vía RECETA existente? Se respeta: consume por la
  --    ruta de recetas; NO seteamos link directo.
  select ri.inventory_item_id
    into v_inventory_item_id
  from public.recipes r
  join public.recipe_ingredients ri on ri.recipe_id = r.id
  where r.menu_item_id = p_menu_item_id
    and ri.inventory_item_id is not null
    and coalesce(ri.quantity, 0) > 0
  order by ri.id
  limit 1;

  if v_inventory_item_id is not null then
    v_via_recipe := true;
  else
    -- 2) Producto TERMINADO (sin receta): un insumo PROPIO por enlace directo.
    -- Candado por negocio: dos activaciones a la vez no toman el mismo libre.
    perform pg_advisory_xact_lock(
      hashtext('fn_menu_item_set_inventory_tracked:' || v_business_id::text));

    v_sku := nullif(btrim(coalesce(v_item_sku, '')), '');

    -- 2a) Conservar el enlace actual si es suyo.
    select i.id, coalesce(i.unit, 'unidad')
      into v_inventory_item_id, v_unit
    from public.menu_items mi
    join public.inventory_items i on i.id = mi.inventory_item_id
    where mi.id = p_menu_item_id
      and i.business_id = v_business_id
      and coalesce(i.is_active, true)
      and not exists (select 1 from public.menu_items o
                      where o.inventory_item_id = i.id
                        and o.id <> p_menu_item_id
                        and coalesce(o.is_active, true));

    -- 2b) Insumo libre con su mismo nombre.
    if v_inventory_item_id is null then
      select i.id, coalesce(i.unit, 'unidad')
        into v_inventory_item_id, v_unit
      from public.inventory_items i
      where i.business_id = v_business_id
        and coalesce(i.is_active, true)
        and lower(btrim(i.name)) = lower(btrim(v_item_name))
        and not exists (select 1 from public.menu_items o
                        where o.inventory_item_id = i.id
                          and o.id <> p_menu_item_id)
      order by i.created_at asc
      limit 1;
    end if;

    -- 2c) Insumo libre con su mismo SKU, solo si el SKU es único en los dos lados.
    if v_inventory_item_id is null and v_sku is not null
       and (select count(*) from public.menu_items o
            where o.business_id = v_business_id
              and nullif(btrim(o.sku), '') = v_sku) = 1
       and (select count(*) from public.inventory_items j
            where j.business_id = v_business_id
              and coalesce(j.is_active, true)
              and nullif(btrim(j.sku), '') = v_sku) = 1
    then
      select i.id, coalesce(i.unit, 'unidad')
        into v_inventory_item_id, v_unit
      from public.inventory_items i
      where i.business_id = v_business_id
        and coalesce(i.is_active, true)
        and nullif(btrim(i.sku), '') = v_sku
        and not exists (select 1 from public.menu_items o
                        where o.inventory_item_id = i.id
                          and o.id <> p_menu_item_id);
    end if;

    -- 2d) Crear uno nuevo. El SKU solo si nadie más lo usa.
    if v_inventory_item_id is null then
      insert into public.inventory_items (
        business_id, sku, name, unit, cost, is_active
      )
      values (
        v_business_id,
        case
          when v_sku is null then null
          when exists (select 1 from public.inventory_items j
                       where j.business_id = v_business_id
                         and nullif(btrim(j.sku), '') = v_sku) then null
          when exists (select 1 from public.menu_items o
                       where o.business_id = v_business_id
                         and o.id <> p_menu_item_id
                         and nullif(btrim(o.sku), '') = v_sku) then null
          else v_sku
        end,
        v_item_name,
        'unidad',
        v_item_cost,
        true
      )
      returning id, unit into v_inventory_item_id, v_unit;
    end if;

    update public.menu_items
       set inventory_item_id = v_inventory_item_id
     where id = p_menu_item_id;
  end if;

  -- Stock inicial: si se proveyó, registrar movimiento purchase.
  if coalesce(p_initial_stock, 0) > 0 then
    v_warehouse_id := p_warehouse_id;
    if v_warehouse_id is null then
      select id into v_warehouse_id
      from public.warehouses
      where business_id = v_business_id
        and coalesce(is_active, true)
        and name is distinct from '__IN_TRANSIT__'
      order by is_main desc nulls last, created_at asc nulls first
      limit 1;
    end if;

    if v_warehouse_id is not null then
      perform public.fn_inventory_record_movement(
        p_business_id    => v_business_id,
        p_warehouse_id   => v_warehouse_id,
        p_item_id        => v_inventory_item_id,
        p_movement_type  => 'purchase'::public.movement_type,
        p_quantity       => p_initial_stock,
        p_cost_per_unit  => v_item_cost,
        p_reference_id   => p_menu_item_id,
        p_reference_type => 'initial_stock',
        p_notes          => concat(
          'Stock inicial al activar tracking del producto "', v_item_name, '"'
        )
      );
      v_movement_inserted := true;
    end if;
  end if;

  return jsonb_build_object(
    'menu_item_id',           p_menu_item_id,
    'is_inventory_tracked',   true,
    'inventory_item_id',      v_inventory_item_id,
    'linked_via',             case when v_via_recipe then 'recipe' else 'direct' end,
    'warehouse_id',           v_warehouse_id,
    'initial_stock_recorded', case when v_movement_inserted then p_initial_stock else 0 end
  );
end;
$function$;

commit;

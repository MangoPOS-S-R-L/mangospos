-- =============================================================================
-- 20261123_0003 — Fusionar insumos duplicados (DH P4)
-- =============================================================================
--
-- PROBLEMA. El mismo insumo existe dos veces (el conteo no encontró el código
-- y se dio de alta otro, o se creó a mano con otro nombre). Cada copia tiene
-- su existencia, sus recetas y sus compras; inventario y costo quedan
-- partidos y no hay forma, desde la app, de juntarlos.
--
-- QUÉ HACE. Dos funciones:
--   · fn_inventory_items_merge_preview(queda, sale): qué tiene cada uno, qué
--     se va a mover y qué lo impide (blockers) o conviene revisar (warnings).
--   · fn_inventory_items_merge(queda, sale, factor, motivo): en UNA
--     transacción
--       1. si las unidades son distintas, convierte «sale» a la unidad de
--          «queda» con fn_inventory_item_change_unit (20261123_0001; el
--          factor es cuántas unidades de «queda» hay en 1 de «sale»);
--       2. pasa la existencia almacén por almacén con dos ajustes (−q en
--          «sale», +q en «queda», reference_type 'item_merge');
--       3. apunta a «queda» las recetas (sumando si la receta ya lo tenía),
--          los modificadores, la receta de producción, los productos que lo
--          venden directo, las compras pendientes, los suplidores y las
--          presentaciones;
--       4. completa en «queda» lo que le falte (código de barras, SKU,
--          suplidor preferido, empaque de compra, mínimos) y toma el costo
--          del que se compró más recientemente;
--       5. desactiva «sale». Su historial (movimientos, compras recibidas,
--          conteos cerrados) se queda donde está: es lo que pasó.
--
-- REQUIERE 20261123_0001. IDEMPOTENTE. Reversa:
-- 20261123_0003_inventory_items_merge_ROLLBACK.sql (quita las funciones; las
-- fusiones hechas no se deshacen).
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $$
begin
  if to_regprocedure('public.fn_inventory_item_change_unit(uuid,text,numeric,text)') is null then
    raise exception 'Falta 20261123_0001 (cambio de unidad): aplícala primero. No se aplicó nada.';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 1. Vista previa
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_items_merge_preview(
  p_keep uuid,
  p_drop uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_keep     public.inventory_items;
  v_drop     public.inventory_items;
  v_keep_j   jsonb;
  v_drop_j   jsonb;
  v_dep      jsonb;
  v_blockers text[] := '{}';
  v_warnings text[] := '{}';
  v_codes    text;
  v_n        bigint;
  v_kb       text;
  v_db       text;
begin
  if p_keep is null or p_drop is null or p_keep = p_drop then
    raise exception 'INVENTORY_MERGE_INVALID: elige dos insumos distintos';
  end if;

  select * into v_keep from public.inventory_items where id = p_keep;
  select * into v_drop from public.inventory_items where id = p_drop;
  if v_keep.id is null or v_drop.id is null
     or (auth.uid() is not null
         and not public.user_has_business_access(auth.uid(), v_keep.business_id)) then
    raise exception 'INVENTORY_ITEM_NOT_FOUND';
  end if;
  if v_keep.business_id <> v_drop.business_id then
    raise exception 'INVENTORY_MERGE_INVALID: los dos insumos tienen que ser del mismo negocio';
  end if;

  -- Lo que depende de «sale» (y lo que impide moverlo) es lo mismo que mira
  -- el cambio de unidad.
  v_dep := public.fn_inventory_item_unit_dependents(p_drop);
  select coalesce(array_agg(value), '{}') into v_blockers
    from jsonb_array_elements_text(v_dep -> 'blockers');

  v_keep_j := to_jsonb(v_keep);
  v_drop_j := to_jsonb(v_drop);

  if not coalesce(v_keep.is_active, true) then
    v_blockers := v_blockers || format('«%s» está inactivo: actívalo o fusiona al revés', v_keep.name);
  end if;

  -- Conteos abiertos: lo contado de uno quedaría sin la existencia del otro.
  select string_agg(distinct s.code, ', ' order by s.code) into v_codes
    from public.physical_count_lines l
    join public.physical_count_sessions s on s.id = l.session_id
   where l.item_id in (p_keep, p_drop)
     and s.status in ('draft', 'in_progress');
  if v_codes is not null then
    v_blockers := v_blockers || format('Hay un conteo abierto con estos insumos (%s): termínalo o anúlalo primero', v_codes);
  end if;

  if coalesce((v_keep_j ->> 'tracks_lots')::boolean, false)
     or coalesce((v_drop_j ->> 'tracks_lots')::boolean, false) then
    v_blockers := v_blockers || 'Uno de los dos lleva lotes: la fusión no reparte existencia en lotes'::text;
  end if;

  if public.fn_column_exists('recipes', 'inventory_item_id') then
    execute 'select count(*) from public.recipes where inventory_item_id in ($1, $2)'
      into v_n using p_keep, p_drop;
    if v_n > 1 then
      v_blockers := v_blockers || 'Los dos tienen receta de producción: borra la que sobra primero'::text;
    end if;
    -- La receta de producción de uno usa al otro: al fusionar se usaría a sí mismo.
    execute $q$
      select count(*)
        from public.recipes r
        join public.recipe_ingredients ri on ri.recipe_id = r.id
       where (r.inventory_item_id = $1 and ri.inventory_item_id = $2)
          or (r.inventory_item_id = $2 and ri.inventory_item_id = $1)
    $q$ into v_n using p_keep, p_drop;
    if v_n > 0 then
      v_blockers := v_blockers || 'La receta de producción de uno usa al otro como ingrediente: corrígela primero'::text;
    end if;
  end if;

  v_kb := nullif(btrim(coalesce(v_keep_j ->> 'barcode', '')), '');
  v_db := nullif(btrim(coalesce(v_drop_j ->> 'barcode', '')), '');
  if v_kb is not null and v_db is not null and v_kb <> v_db then
    v_warnings := v_warnings || format('El código %s de «%s» no pasa: «%s» ya tiene %s. Si escanean %s, no lo va a encontrar.',
                                       v_db, v_drop.name, v_keep.name, v_kb, v_db);
  end if;
  if public.fn_inventory_unit_key(v_keep.unit) <> public.fn_inventory_unit_key(v_drop.unit)
     and coalesce((v_dep ->> 'direct_products')::bigint, 0) > 0 then
    v_warnings := v_warnings || format('«%s» se vende directo como producto: solo se puede fusionar si 1 %s = 1 %s.',
                                       v_drop.name, coalesce(nullif(btrim(v_drop.unit), ''), 'unidad'),
                                       coalesce(nullif(btrim(v_keep.unit), ''), 'unidad'));
  end if;

  return jsonb_build_object(
    'keep', jsonb_build_object(
      'id', v_keep.id, 'name', v_keep.name, 'unit', v_keep.unit, 'cost', v_keep.cost,
      'is_active', v_keep.is_active,
      'barcode', v_kb, 'sku', nullif(btrim(coalesce(v_keep_j ->> 'sku', '')), ''),
      'conversion_unit', v_keep_j ->> 'conversion_unit',
      'conversion_factor', v_keep_j -> 'conversion_factor',
      'stock', coalesce((select sum(quantity) from public.inventory_stock where item_id = p_keep), 0),
      'last_purchase_at', (select max(created_at) from public.inventory_movements
                            where item_id = p_keep and movement_type = 'purchase')),
    'drop', jsonb_build_object(
      'id', v_drop.id, 'name', v_drop.name, 'unit', v_drop.unit, 'cost', v_drop.cost,
      'is_active', v_drop.is_active,
      'barcode', v_db, 'sku', nullif(btrim(coalesce(v_drop_j ->> 'sku', '')), ''),
      'conversion_unit', v_drop_j ->> 'conversion_unit',
      'conversion_factor', v_drop_j -> 'conversion_factor',
      'stock', coalesce((select sum(quantity) from public.inventory_stock where item_id = p_drop), 0),
      'last_purchase_at', (select max(created_at) from public.inventory_movements
                            where item_id = p_drop and movement_type = 'purchase')),
    'same_unit', public.fn_inventory_unit_key(v_keep.unit) = public.fn_inventory_unit_key(v_drop.unit),
    'drop_stock', v_dep -> 'stock',
    'recipe_lines', v_dep -> 'recipe_lines',
    'modifier_lines', coalesce(v_dep -> 'modifier_lines', '0'::jsonb),
    'production_recipes', coalesce(v_dep -> 'production_recipes', '0'::jsonb),
    'direct_products', coalesce(v_dep -> 'direct_products', '0'::jsonb),
    'open_purchase_lines', v_dep -> 'open_purchase_lines',
    'supplier_items', coalesce(v_dep -> 'supplier_items', '0'::jsonb),
    'presentations', coalesce(v_dep -> 'presentations', '0'::jsonb),
    'blockers', to_jsonb(v_blockers),
    'warnings', to_jsonb(v_warnings)
  );
end;
$$;

comment on function public.fn_inventory_items_merge_preview(uuid, uuid) is
  'Vista previa de fn_inventory_items_merge: los dos insumos, lo que se mueve '
  'y lo que lo impide (blockers) o conviene revisar (warnings). Ver 20261123_0003.';

-- ---------------------------------------------------------------------------
-- 2. Fusionar
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_items_merge(
  p_keep   uuid,
  p_drop   uuid,
  p_factor numeric default 1,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user       uuid := auth.uid();
  v_role       text;
  v_keep       public.inventory_items;
  v_drop       public.inventory_items;
  v_keep_j     jsonb;
  v_drop_j     jsonb;
  v_prev       jsonb;
  v_f          numeric := coalesce(p_factor, 1);
  v_unit_key   text;
  v_unit       text;
  v_converted  boolean := false;
  v_note       text;
  r            record;
  v_n          bigint;
  v_movs       integer := 0;
  v_rec_merged bigint := 0;
  v_rec        bigint := 0;
  v_mod_merged bigint := 0;
  v_mod        bigint := 0;
  v_prod       bigint := 0;
  v_direct     bigint := 0;
  v_po         bigint := 0;
  v_sup        bigint := 0;
  v_sup_drop   bigint := 0;
  v_pres       bigint := 0;
  v_pres_drop  bigint := 0;
  v_keep_buy   timestamptz;
  v_drop_buy   timestamptz;
  v_cost_from  text := 'keep';
  v_moved      text[] := '{}';
begin
  if p_keep is null or p_drop is null or p_keep = p_drop then
    raise exception 'INVENTORY_MERGE_INVALID: elige dos insumos distintos';
  end if;
  if v_f <= 0 then
    raise exception 'INVENTORY_MERGE_INVALID: el factor tiene que ser mayor que 0';
  end if;

  -- Los dos, siempre en el mismo orden: dos fusiones cruzadas no se trancan.
  perform 1 from public.inventory_items
   where id in (p_keep, p_drop) order by id for update;
  select * into v_keep from public.inventory_items where id = p_keep;
  select * into v_drop from public.inventory_items where id = p_drop;
  if v_keep.id is null or v_drop.id is null then
    raise exception 'INVENTORY_ITEM_NOT_FOUND';
  end if;
  if v_keep.business_id <> v_drop.business_id then
    raise exception 'INVENTORY_MERGE_INVALID: los dos insumos tienen que ser del mismo negocio';
  end if;

  -- Mismo permiso que editar un insumo (y que cambiarle la unidad).
  if v_user is not null then
    v_role := public.user_business_role(v_user, v_keep.business_id);
    if coalesce(v_role, '') not in ('owner', 'admin')
       and not public.user_has_business_permission(
             v_keep.business_id, 'inventario.productos.crear_editar') then
      raise exception 'INVENTORY_MERGE_DENIED';
    end if;
  elsif coalesce(auth.role(), '') in ('anon', 'authenticated') then
    raise exception 'AUTH_REQUIRED';
  end if;

  v_prev := public.fn_inventory_items_merge_preview(p_keep, p_drop);
  if jsonb_array_length(v_prev -> 'blockers') > 0 then
    raise exception 'INVENTORY_MERGE_BLOCKED: %',
      (select string_agg(value, '; ') from jsonb_array_elements_text(v_prev -> 'blockers'));
  end if;

  v_unit := coalesce(nullif(btrim(v_keep.unit), ''), 'unidad');
  v_unit_key := public.fn_inventory_unit_key(v_unit);

  -- ── 1. Misma unidad que «queda» ──
  if public.fn_inventory_unit_key(v_drop.unit) <> v_unit_key then
    perform public.fn_inventory_item_change_unit(
      p_drop, v_unit, v_f, format('Fusión con «%s»', v_keep.name));
    v_converted := true;
    select * into v_drop from public.inventory_items where id = p_drop;
  elsif v_f <> 1 then
    raise exception 'INVENTORY_MERGE_FACTOR_INVALID: «%» y «%» están en la misma unidad (%); el factor tiene que ser 1. Si «%» se contaba por caja o paquete, cámbiale primero la unidad.',
      v_drop.name, v_keep.name, v_unit, v_drop.name;
  end if;

  v_keep_j := to_jsonb(v_keep);
  v_drop_j := to_jsonb(v_drop);
  v_note := format('Fusión: «%s» pasa a «%s»', v_drop.name, v_keep.name)
            || coalesce('. ' || nullif(btrim(p_reason), ''), '');

  -- ── 2. Existencia ──
  for r in
    select s.warehouse_id, s.quantity
      from public.inventory_stock s
     where s.item_id = p_drop
       and coalesce(s.quantity, 0) <> 0
  loop
    insert into public.inventory_movements (
      business_id, warehouse_id, item_id, movement_type, quantity,
      cost_per_unit, reference_id, reference_type, notes, created_by, reason_code
    ) values
      (v_keep.business_id, r.warehouse_id, p_drop, 'adjustment', -r.quantity,
       nullif(v_drop.cost, 0), p_keep, 'item_merge', v_note, v_user, 'correction'),
      (v_keep.business_id, r.warehouse_id, p_keep, 'adjustment', r.quantity,
       nullif(v_drop.cost, 0), p_drop, 'item_merge', v_note, v_user, 'correction');
    v_movs := v_movs + 1;
  end loop;

  if public.fn_column_exists('inventory_stock', 'min_stock') then
    execute $q$
      update public.inventory_stock k
         set min_stock = d.min_stock
        from public.inventory_stock d
       where k.item_id = $1 and d.item_id = $2
         and d.warehouse_id = k.warehouse_id
         and coalesce(k.min_stock, 0) = 0
         and coalesce(d.min_stock, 0) > 0
    $q$ using p_keep, p_drop;
  end if;

  -- ── 3. Recetas: si la receta ya tenía a «queda», se suma en esa línea ──
  with dup as materialized (
    select d.recipe_id, sum(d.quantity) as qty
      from public.recipe_ingredients d
     where d.inventory_item_id = p_drop
       and exists (select 1 from public.recipe_ingredients k
                    where k.recipe_id = d.recipe_id and k.inventory_item_id = p_keep)
     group by d.recipe_id
  ), target as materialized (
    -- Si «queda» está dos veces en la receta, se suma en la línea que dice su
    -- unidad (no en una mal etiquetada).
    select distinct on (k.recipe_id) k.id, dup.qty
      from public.recipe_ingredients k
      join dup on dup.recipe_id = k.recipe_id
     where k.inventory_item_id = p_keep
     order by k.recipe_id,
              (public.fn_inventory_unit_key(k.unit) in ('', v_unit_key)) desc,
              k.id
  )
  update public.recipe_ingredients ri
     set quantity = round(ri.quantity + t.qty, 6)
    from target t
   where ri.id = t.id;

  delete from public.recipe_ingredients d
   where d.inventory_item_id = p_drop
     and exists (select 1 from public.recipe_ingredients k
                  where k.recipe_id = d.recipe_id and k.inventory_item_id = p_keep);
  get diagnostics v_rec_merged = row_count;

  update public.recipe_ingredients ri
     set inventory_item_id = p_keep,
         unit = case when public.fn_inventory_unit_key(ri.unit) in ('', v_unit_key)
                     then v_unit else ri.unit end
   where ri.inventory_item_id = p_drop;
  get diagnostics v_rec = row_count;

  -- Modificadores: un insumo no se repite en el mismo modificador (índice único).
  if to_regclass('public.modifier_ingredients') is not null then
    execute $q$
      with dup as materialized (
        select d.modifier_id, sum(d.quantity) as qty
          from public.modifier_ingredients d
         where d.inventory_item_id = $2
           and exists (select 1 from public.modifier_ingredients k
                        where k.modifier_id = d.modifier_id and k.inventory_item_id = $1)
         group by d.modifier_id
      )
      update public.modifier_ingredients k
         set quantity = round(k.quantity + dup.qty, 6)
        from dup
       where k.modifier_id = dup.modifier_id and k.inventory_item_id = $1
    $q$ using p_keep, p_drop;

    execute $q$
      delete from public.modifier_ingredients d
       where d.inventory_item_id = $2
         and exists (select 1 from public.modifier_ingredients k
                      where k.modifier_id = d.modifier_id and k.inventory_item_id = $1)
    $q$ using p_keep, p_drop;
    get diagnostics v_mod_merged = row_count;

    execute $q$
      update public.modifier_ingredients
         set inventory_item_id = $1,
             unit = case when public.fn_inventory_unit_key(unit) in ('', $3)
                         then $4 else unit end
       where inventory_item_id = $2
    $q$ using p_keep, p_drop, v_unit_key, v_unit;
    get diagnostics v_mod = row_count;
  end if;

  -- Receta de producción (la vista previa ya bloqueó si los dos tienen una).
  if public.fn_column_exists('recipes', 'inventory_item_id') then
    execute 'update public.recipes set inventory_item_id = $1 where inventory_item_id = $2'
      using p_keep, p_drop;
    get diagnostics v_prod = row_count;
  end if;

  -- Productos que lo venden directo.
  if public.fn_column_exists('menu_items', 'inventory_item_id') then
    execute 'update public.menu_items set inventory_item_id = $1 where inventory_item_id = $2'
      using p_keep, p_drop;
    get diagnostics v_direct = row_count;
  end if;

  -- Compras pendientes de recibir (las recibidas son historial).
  update public.purchase_order_items poi
     set inventory_item_id = p_keep
    from public.purchase_orders po
   where po.id = poi.purchase_order_id
     and poi.inventory_item_id = p_drop
     and po.status::text in ('draft', 'sent', 'partial')
     and coalesce(poi.quantity_ordered, 0) > coalesce(poi.quantity_received, 0);
  get diagnostics v_po = row_count;

  -- ── Suplidores: uno por suplidor (índice único); se queda el de «queda» ──
  if to_regclass('public.supplier_items') is not null then
    execute $q$
      delete from public.supplier_items d
       where d.inventory_item_id = $2
         and exists (select 1 from public.supplier_items k
                      where k.inventory_item_id = $1 and k.supplier_id = d.supplier_id)
    $q$ using p_keep, p_drop;
    get diagnostics v_sup_drop = row_count;
    execute 'update public.supplier_items set inventory_item_id = $1 where inventory_item_id = $2'
      using p_keep, p_drop;
    get diagnostics v_sup = row_count;
  end if;

  -- ── Presentaciones: una por nombre y una sola «de compra» por insumo ──
  if to_regclass('public.inventory_item_presentations') is not null then
    execute $q$
      delete from public.inventory_item_presentations d
       where d.item_id = $2
         and exists (select 1 from public.inventory_item_presentations k
                      where k.item_id = $1
                        and lower(btrim(k.unit)) = lower(btrim(d.unit)))
    $q$ using p_keep, p_drop;
    get diagnostics v_pres_drop = row_count;
    execute $q$
      update public.inventory_item_presentations
         set is_purchase_default = false
       where item_id = $2 and is_purchase_default
         and exists (select 1 from public.inventory_item_presentations k
                      where k.item_id = $1 and k.is_purchase_default)
    $q$ using p_keep, p_drop;
    execute 'update public.inventory_item_presentations set item_id = $1 where item_id = $2'
      using p_keep, p_drop;
    get diagnostics v_pres = row_count;
  end if;

  -- ── 4. Completar «queda» ──
  select max(created_at) into v_keep_buy from public.inventory_movements
   where item_id = p_keep and movement_type = 'purchase';
  select max(created_at) into v_drop_buy from public.inventory_movements
   where item_id = p_drop and movement_type = 'purchase';
  if coalesce(v_drop.cost, 0) > 0
     and (coalesce(v_keep.cost, 0) <= 0
          or (v_drop_buy is not null and (v_keep_buy is null or v_drop_buy > v_keep_buy))) then
    v_cost_from := 'drop';
  end if;

  update public.inventory_items i
     set cost      = case when v_cost_from = 'drop' then v_drop.cost else i.cost end,
         min_stock = case when coalesce(i.min_stock, 0) = 0 and coalesce(v_drop.min_stock, 0) > 0
                          then v_drop.min_stock else i.min_stock end,
         max_stock = case when coalesce(i.max_stock, 0) = 0 and coalesce(v_drop.max_stock, 0) > 0
                          then v_drop.max_stock else i.max_stock end
   where i.id = p_keep;

  -- Código de barras y SKU: si «queda» no tiene, pasa el de «sale» (se le
  -- quita primero a «sale» por si hay un índice único).
  if public.fn_column_exists('inventory_items', 'barcode')
     and nullif(btrim(coalesce(v_keep_j ->> 'barcode', '')), '') is null
     and nullif(btrim(coalesce(v_drop_j ->> 'barcode', '')), '') is not null then
    execute 'update public.inventory_items set barcode = null where id = $1' using p_drop;
    execute 'update public.inventory_items set barcode = $2 where id = $1'
      using p_keep, btrim(v_drop_j ->> 'barcode');
    v_moved := v_moved || 'barcode'::text;
  end if;
  if public.fn_column_exists('inventory_items', 'sku')
     and nullif(btrim(coalesce(v_keep_j ->> 'sku', '')), '') is null
     and nullif(btrim(coalesce(v_drop_j ->> 'sku', '')), '') is not null then
    execute 'update public.inventory_items set sku = null where id = $1' using p_drop;
    execute 'update public.inventory_items set sku = $2 where id = $1'
      using p_keep, btrim(v_drop_j ->> 'sku');
    v_moved := v_moved || 'sku'::text;
  end if;
  if public.fn_column_exists('inventory_items', 'preferred_supplier_id')
     and v_keep_j ->> 'preferred_supplier_id' is null
     and v_drop_j ->> 'preferred_supplier_id' is not null then
    execute 'update public.inventory_items set preferred_supplier_id = $2 where id = $1'
      using p_keep, (v_drop_j ->> 'preferred_supplier_id')::uuid;
    v_moved := v_moved || 'preferred_supplier_id'::text;
  end if;
  if public.fn_column_exists('inventory_items', 'purchase_unit')
     and nullif(btrim(coalesce(v_keep_j ->> 'purchase_unit', '')), '') is null
     and nullif(btrim(coalesce(v_drop_j ->> 'purchase_unit', '')), '') is not null then
    execute 'update public.inventory_items set purchase_unit = $2, pack_size = $3 where id = $1'
      using p_keep, v_drop_j ->> 'purchase_unit',
            coalesce(nullif((v_drop_j ->> 'pack_size')::numeric, 0), 1);
    v_moved := v_moved || 'purchase_unit'::text;
  end if;
  if public.fn_column_exists('inventory_items', 'conversion_factor')
     and v_keep_j ->> 'conversion_unit' is null
     and v_drop_j ->> 'conversion_unit' is not null then
    execute 'update public.inventory_items set conversion_unit = $2, conversion_factor = $3 where id = $1'
      using p_keep, v_drop_j ->> 'conversion_unit', (v_drop_j ->> 'conversion_factor')::numeric;
    v_moved := v_moved || 'conversion'::text;
  end if;

  -- ── 5. «sale» queda inactivo, con la nota de adónde fue ──
  update public.inventory_items set is_active = false where id = p_drop;
  if public.fn_column_exists('inventory_items', 'description') then
    execute $q$
      update public.inventory_items
         set description = concat_ws(E'\n', nullif(btrim(description), ''), $2)
       where id = $1
    $q$ using p_drop, format('Fusionado en «%s» el %s.', v_keep.name, to_char(now(), 'DD/MM/YYYY'));
  end if;

  return jsonb_build_object(
    'keep_id',              p_keep,
    'drop_id',              p_drop,
    'factor',               v_f,
    'unit_converted',       v_converted,
    'stock_moves',          v_movs,
    'recipe_lines',         v_rec,
    'recipe_lines_summed',  v_rec_merged,
    'modifier_lines',       v_mod,
    'modifier_lines_summed', v_mod_merged,
    'production_recipes',   v_prod,
    'direct_products',      v_direct,
    'open_purchase_lines',  v_po,
    'supplier_items',       v_sup,
    'supplier_items_dropped', v_sup_drop,
    'presentations',        v_pres,
    'presentations_dropped', v_pres_drop,
    'cost_from',            v_cost_from,
    'filled',               to_jsonb(v_moved),
    'item', (select to_jsonb(i) from public.inventory_items i where i.id = p_keep)
  );
end;
$$;

comment on function public.fn_inventory_items_merge(uuid, uuid, numeric, text) is
  'Fusiona un insumo duplicado (p_drop) en otro (p_keep): convierte la unidad '
  'si hace falta (p_factor = unidades de p_keep por 1 de p_drop), pasa '
  'existencia, recetas, modificadores, productos, compras pendientes, '
  'suplidores y presentaciones, y desactiva p_drop. Ver 20261123_0003.';

revoke all on function public.fn_inventory_items_merge_preview(uuid, uuid) from public, anon;
revoke all on function public.fn_inventory_items_merge(uuid, uuid, numeric, text) from public, anon;
grant execute on function public.fn_inventory_items_merge_preview(uuid, uuid) to authenticated;
grant execute on function public.fn_inventory_items_merge(uuid, uuid, numeric, text) to authenticated;

notify pgrst, 'reload schema';

commit;

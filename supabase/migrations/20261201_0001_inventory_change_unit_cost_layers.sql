-- =============================================================================
-- 20261201_0001 — «Cambiar unidad» también en negocios con costeo por capas.
--
-- POR QUÉ: 20261123_0001 bloqueaba el cambio de unidad en todo negocio con
--   business_settings.inventory_costing_method ≠ 'last_price' («El negocio
--   usa costeo por capas (promedio/PEPS): el cambio de unidad no convierte
--   capas»). En esos negocios no había forma de pasar un insumo de ea a oz,
--   ni siquiera de «solo corregir el nombre» (factor 1). Caso: «ajo libra»
--   (01-dic).
--
--   El bloqueo tenía razón de ser: el cambio mete un ajuste de q·(f − 1) por
--   almacén, y el motor de capas (trg_inventory_cost_layers, 20260902_0012)
--   lo trataba como una entrada o salida real: un ajuste positivo creaba una
--   capa nueva y uno negativo consumía capas. Además las capas quedaban en la
--   unidad vieja con un costo «por unidad vieja».
--
-- ENTREGA:
--   1. trg_inventory_cost_layers ignora los movimientos 'unit_change'
--      (cláusula WHEN). Ese ajuste no es una entrada ni una salida: es la
--      misma existencia contada en otra unidad. El cuerpo del motor no se toca.
--   2. fn_inventory_item_unit_dependents: el costeo por capas ya NO bloquea.
--      Devuelve 'cost_layers' (capas del insumo) para la vista previa, y el
--      candado contra el UPDATE suelto de la unidad cuenta las capas.
--   3. fn_inventory_item_change_unit, con f ≠ 1, convierte también:
--        · inventory_cost_layers: quantity_in y quantity_remaining × f,
--          unit_cost ÷ f;
--        · inventory_cost_consumptions: quantity y quantity_returned × f,
--          unit_cost ÷ f.
--      El valor de cada capa y de cada consumo no cambia (salvo el redondeo
--      a 4 decimales de numeric(14,4)). Se convierten TODAS las filas del
--      insumo, abiertas y cerradas: las vistas de costo de venta y de
--      inventario valorado muestran la cantidad con la unidad ACTUAL del
--      insumo (ii.unit), y una devolución posterior recorre los consumos
--      viejos y tiene que encontrarlos en la unidad nueva y a su costo nuevo.
--      Con f = 1 no se toca nada.
--   4. fn_inventory_items_merge_preview conserva el bloqueo por capas: la
--      fusión mueve existencia con ajustes 'item_merge' y esos SÍ pasan por el
--      motor (crearían una capa al último costo de «queda»). Sin cambios para
--      la fusión.
--
-- LO QUE NO SE REESCRIBE (igual que en 20261123_0001): el kardex anterior
--   (inventory_movements, con su cost_per_unit) queda en la unidad vieja.
--   Los consumos quedan en la unidad nueva aunque su movimiento diga la vieja.
--
-- LÍMITE CONOCIDO: unit_cost de capas y consumos es numeric(14,4). Al pasar a
--   una unidad mucho más chica el costo unitario pierde precisión (RD$5/lb →
--   0.0110/g en vez de 0.011023, 0.2 %).
--
-- REQUIERE 20261123_0001 y 20261123_0003 aplicadas (los cuerpos de aquí son
--   los de esas migraciones más los cambios de arriba).
-- IDEMPOTENTE: sí. REVERSIBLE: 20261201_0001_..._ROLLBACK.sql. Los insumos ya
--   convertidos se quedan convertidos (capas y consumos en la unidad nueva,
--   coherentes con el insumo).
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $$
begin
  if to_regprocedure('public.fn_inventory_item_change_unit(uuid,text,numeric,text)') is null
     or to_regprocedure('public.fn_inventory_item_unit_dependents(uuid)') is null then
    raise exception 'Falta 20261123_0001 (cambio de unidad): aplícala primero. No se aplicó nada.';
  end if;
  if to_regprocedure('public.fn_inventory_items_merge_preview(uuid,uuid)') is null then
    raise exception 'Falta 20261123_0003 (fusión de insumos): aplícala primero. No se aplicó nada.';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 1. El motor de capas no procesa el ajuste del cambio de unidad
-- ---------------------------------------------------------------------------
-- CREATE OR REPLACE TRIGGER (PG 14+) toma un candado SHARE ROW EXCLUSIVE, no
-- el ACCESS EXCLUSIVE de DROP TRIGGER: las ventas que insertan movimientos no
-- se quedan esperando. Solo se toca si el trigger existe (20260902_0012).
do $$
begin
  if exists (
    select 1 from pg_trigger
     where tgname = 'trg_inventory_cost_layers'
       and tgrelid = 'public.inventory_movements'::regclass
       and not tgisinternal
  ) then
    execute $t$
      create or replace trigger trg_inventory_cost_layers
        after insert on public.inventory_movements
        for each row
        when (new.reference_type is distinct from 'unit_change')
        execute function public.fn_inventory_cost_layers_apply()
    $t$;
    execute $c$
      comment on trigger trg_inventory_cost_layers on public.inventory_movements is
        'Mantiene las capas de costo y escribe el costo de cada salida. Inerte '
        'mientras business_settings.inventory_costing_method sea last_price. '
        'Ignora los ajustes ''unit_change'': fn_inventory_item_change_unit '
        'convierte las capas directo (20261201_0001).'
    $c$;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Qué depende de la unidad: las capas ya no bloquean, se cuentan
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_item_unit_dependents(p_item_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_item     public.inventory_items;
  v_unit     text;
  v_out      jsonb;
  v_blockers text[] := '{}';
  v_n        bigint;
begin
  select * into v_item from public.inventory_items where id = p_item_id;
  if not found
     or (auth.uid() is not null
         and not public.user_has_business_access(auth.uid(), v_item.business_id)) then
    raise exception 'INVENTORY_ITEM_NOT_FOUND';
  end if;
  v_unit := public.fn_inventory_unit_key(v_item.unit);

  v_out := jsonb_build_object(
    'item_id', v_item.id,
    'name',    v_item.name,
    'unit',    v_item.unit,
    'cost',    v_item.cost,
    'stock', coalesce((
      select jsonb_agg(jsonb_build_object(
               'warehouse_id', s.warehouse_id,
               'warehouse',    w.name,
               'quantity',     s.quantity) order by w.name)
        from public.inventory_stock s
        join public.warehouses w on w.id = s.warehouse_id
       where s.item_id = p_item_id
         and coalesce(s.quantity, 0) <> 0), '[]'::jsonb),
    'recipe_lines', (
      select count(*) from public.recipe_ingredients ri
       where ri.inventory_item_id = p_item_id),
    -- Líneas cuya etiqueta ya NO decía la unidad del insumo (cargas por SQL
    -- o cambios de unidad anteriores a este candado). Se convierten igual
    -- (× f) pero conviene revisarlas.
    'recipe_lines_other_unit', (
      select count(*) from public.recipe_ingredients ri
       where ri.inventory_item_id = p_item_id
         and public.fn_inventory_unit_key(ri.unit) not in ('', v_unit)),
    'open_purchase_lines', (
      select count(*)
        from public.purchase_order_items poi
        join public.purchase_orders po on po.id = poi.purchase_order_id
       where poi.inventory_item_id = p_item_id
         and po.status::text in ('draft', 'sent', 'partial')
         and coalesce(poi.quantity_ordered, 0) > coalesce(poi.quantity_received, 0)),
    'open_count_lines', (
      select count(*)
        from public.physical_count_lines l
        join public.physical_count_sessions s on s.id = l.session_id
       where l.item_id = p_item_id
         and s.status in ('draft', 'in_progress'))
  );

  if to_regclass('public.modifier_ingredients') is not null then
    execute 'select count(*) from public.modifier_ingredients where inventory_item_id = $1'
      into v_n using p_item_id;
    v_out := v_out || jsonb_build_object('modifier_lines', v_n);
  end if;

  if public.fn_column_exists('recipes', 'inventory_item_id') then
    execute 'select count(*) from public.recipes where inventory_item_id = $1'
      into v_n using p_item_id;
    v_out := v_out || jsonb_build_object('production_recipes', v_n);
  end if;

  if to_regclass('public.inventory_item_presentations') is not null then
    execute 'select count(*) from public.inventory_item_presentations where item_id = $1'
      into v_n using p_item_id;
    v_out := v_out || jsonb_build_object('presentations', v_n);
  end if;

  if to_regclass('public.supplier_items') is not null then
    execute 'select count(*) from public.supplier_items where inventory_item_id = $1'
      into v_n using p_item_id;
    v_out := v_out || jsonb_build_object('supplier_items', v_n);
  end if;

  if public.fn_column_exists('menu_items', 'inventory_item_id') then
    execute 'select count(*) from public.menu_items where inventory_item_id = $1'
      into v_n using p_item_id;
    v_out := v_out || jsonb_build_object('direct_products', v_n);
  end if;

  -- ── Lo que impide cambiarla ──
  if to_regclass('public.stock_transfers') is not null then
    execute $q$
      select count(distinct st.id)
        from public.stock_transfer_items sti
        join public.stock_transfers st on st.id = sti.stock_transfer_id
       -- Por aprobar también: sus cantidades siguen en la unidad vieja y al
       -- aprobarse saldrían convertidas mal.
       where st.status in ('pending_approval', 'sent')
         and (sti.item_id = $1
              -- traslado entre sucursales: el insumo destino (si la columna existe)
              or (to_jsonb(sti) ->> 'target_item_id')::uuid = $1)
    $q$ into v_n using p_item_id;
    if v_n > 0 then
      v_blockers := v_blockers || format('%s traslado(s) por aprobar o en camino: recíbelos o anúlalos primero', v_n);
    end if;
  end if;

  if to_regclass('public.requisitions') is not null then
    execute $q$
      select count(distinct r.id)
        from public.requisition_lines rl
        join public.requisitions r on r.id = rl.requisition_id
       where rl.item_id = $1
         and r.status in ('pending', 'partial', 'dispatched')
    $q$ into v_n using p_item_id;
    if v_n > 0 then
      v_blockers := v_blockers || format('%s requisición(es) sin cerrar: ciérralas primero', v_n);
    end if;
  end if;

  if to_regclass('public.production_orders') is not null then
    execute $q$
      select count(*)
        from public.production_orders po
       where po.status in ('draft', 'in_progress')
         and (po.finished_item_id = $1
              or exists (select 1 from public.production_order_lines pl
                          where pl.production_order_id = po.id and pl.item_id = $1))
    $q$ into v_n using p_item_id;
    if v_n > 0 then
      v_blockers := v_blockers || format('%s orden(es) de producción abiertas: complétalas o anúlalas primero', v_n);
    end if;
  end if;

  if to_regclass('public.inventory_lots') is not null then
    execute $q$
      select count(*) from public.inventory_lots
       where item_id = $1 and status = 'active' and remaining_quantity > 0
    $q$ into v_n using p_item_id;
    if v_n > 0 then
      v_blockers := v_blockers || format('%s lote(s) con existencia: el cambio de unidad no convierte lotes', v_n);
    end if;
  end if;

  -- Capas de costo (promedio/PEPS/UEPS): ya no bloquean, se convierten
  -- (20261201_0001). Cuentan también las agotadas: su costo es el «último
  -- costo conocido» del motor y tiene que quedar en la unidad nueva. Se
  -- cuentan aunque el negocio haya vuelto a last_price.
  if to_regclass('public.inventory_cost_layers') is not null then
    execute 'select count(*) from public.inventory_cost_layers
              where business_id = $1 and item_id = $2'
      into v_n using v_item.business_id, p_item_id;
    v_out := v_out || jsonb_build_object('cost_layers', v_n);
  end if;

  v_out := v_out || jsonb_build_object(
    'blockers', to_jsonb(v_blockers),
    'has_dependents',
      jsonb_array_length(v_out -> 'stock') > 0
      or (v_out ->> 'recipe_lines')::bigint > 0
      or (v_out ->> 'open_purchase_lines')::bigint > 0
      or (v_out ->> 'open_count_lines')::bigint > 0
      or coalesce((v_out ->> 'modifier_lines')::bigint, 0) > 0
      or coalesce((v_out ->> 'production_recipes')::bigint, 0) > 0
      or coalesce((v_out ->> 'presentations')::bigint, 0) > 0
      or coalesce((v_out ->> 'supplier_items')::bigint, 0) > 0
      or coalesce((v_out ->> 'cost_layers')::bigint, 0) > 0
      or cardinality(v_blockers) > 0
  );
  return v_out;
end;
$$;

comment on function public.fn_inventory_item_unit_dependents(uuid) is
  'Lo que depende de la unidad de un insumo (existencia, recetas, compras '
  'pendientes, conteos abiertos, capas de costo…) y lo que impide cambiarla '
  '(blockers). Vista previa de fn_inventory_item_change_unit. Ver '
  '20261123_0001 y 20261201_0001 (las capas ya no bloquean).';


-- ---------------------------------------------------------------------------
-- 3. Cambiar la unidad: también convierte capas y consumos
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_item_change_unit(
  p_item_id  uuid,
  p_new_unit text,
  p_factor   numeric,
  p_reason   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_item      public.inventory_items;
  v_new       text := btrim(coalesce(p_new_unit, ''));
  v_f         numeric := p_factor;
  v_old       text;
  v_role      text;
  v_dep       jsonb;
  v_note      text;
  v_user      uuid := auth.uid();
  r           record;
  v_n         bigint;
  v_movs      integer := 0;
  v_recipes   bigint := 0;
  v_mods      bigint := 0;
  v_prod      bigint := 0;
  v_pres      bigint := 0;
  v_sup       bigint := 0;
  v_po        bigint := 0;
  v_counts    bigint := 0;
  v_layers    bigint := 0;
  v_cons      bigint := 0;
begin
  if v_new = '' then
    raise exception 'INVENTORY_UNIT_INVALID: la unidad nueva no puede quedar vacía';
  end if;
  if v_f is null or v_f <= 0 then
    raise exception 'INVENTORY_UNIT_FACTOR_INVALID: el factor tiene que ser mayor que 0';
  end if;

  select * into v_item from public.inventory_items where id = p_item_id for update;
  if not found then
    raise exception 'INVENTORY_ITEM_NOT_FOUND';
  end if;

  -- Mismo permiso que editar el insumo (policies ii_admin / ii_write_by_permission).
  if v_user is not null then
    v_role := public.user_business_role(v_user, v_item.business_id);
    if coalesce(v_role, '') not in ('owner', 'admin')
       and not public.user_has_business_permission(
             v_item.business_id, 'inventario.productos.crear_editar') then
      raise exception 'INVENTORY_UNIT_CHANGE_DENIED';
    end if;
  elsif coalesce(auth.role(), '') in ('anon', 'authenticated') then
    raise exception 'AUTH_REQUIRED';
  end if;

  v_old := coalesce(nullif(btrim(v_item.unit), ''), 'unidad');
  if v_old = v_new then
    raise exception 'INVENTORY_UNIT_UNCHANGED: el insumo ya está en %', v_old;
  end if;
  -- «LIBRA» → «lb» es la misma unidad con otro nombre: solo factor 1.
  if public.fn_inventory_unit_key(v_old) = public.fn_inventory_unit_key(v_new) and v_f <> 1 then
    raise exception 'INVENTORY_UNIT_FACTOR_INVALID: % y % son la misma unidad; el factor tiene que ser 1', v_old, v_new;
  end if;

  v_dep := public.fn_inventory_item_unit_dependents(p_item_id);
  if jsonb_array_length(v_dep -> 'blockers') > 0 then
    raise exception 'INVENTORY_UNIT_CHANGE_BLOCKED: %',
      (select string_agg(value, '; ') from jsonb_array_elements_text(v_dep -> 'blockers'));
  end if;
  if v_f <> 1 and coalesce((v_dep ->> 'direct_products')::bigint, 0) > 0 then
    raise exception 'INVENTORY_UNIT_CHANGE_BLOCKED: «%» se vende directo como producto (1 % por venta); cambiar la unidad cambiaría lo que descuenta cada venta',
      v_item.name, v_old;
  end if;

  v_note := format('Cambio de unidad %s → %s (1 %s = %s %s)',
                   v_old, v_new, v_old, trim_scale(v_f)::text, v_new)
            || coalesce('. ' || nullif(btrim(p_reason), ''), '');

  -- El ajuste de abajo NO puede pasar por el motor de capas: las capas se
  -- convierten aquí mismo. Si alguien recreó trg_inventory_cost_layers sin la
  -- cláusula WHEN de 20261201_0001 (re-corriendo 20260902_0012), las capas
  -- se convertirían dos veces: se frena antes de tocar nada.
  if v_f <> 1 and exists (
       select 1 from pg_trigger t
        where t.tgname = 'trg_inventory_cost_layers'
          and t.tgrelid = 'public.inventory_movements'::regclass
          and not t.tgisinternal
          and pg_get_triggerdef(t.oid) not like '%unit_change%') then
    raise exception 'INVENTORY_UNIT_CHANGE_BLOCKED: el motor de capas no ignora el ajuste del cambio de unidad; aplica de nuevo 20261201_0001';
  end if;

  -- ── Existencia: un ajuste por almacén; el trigger de siempre mueve el stock ──
  if v_f <> 1 then
    for r in
      select s.warehouse_id, s.quantity
        from public.inventory_stock s
       where s.item_id = p_item_id
         and coalesce(s.quantity, 0) <> 0
    loop
      insert into public.inventory_movements (
        business_id, warehouse_id, item_id, movement_type, quantity,
        cost_per_unit, reference_id, reference_type, notes, created_by, reason_code
      ) values (
        v_item.business_id, r.warehouse_id, p_item_id, 'adjustment',
        r.quantity * v_f - r.quantity,
        nullif(round(coalesce(v_item.cost, 0) / v_f, 6), 0),
        p_item_id, 'unit_change',
        v_note || ': ' || trim_scale(r.quantity)::text || ' ' || v_old
               || ' = ' || trim_scale(r.quantity * v_f)::text || ' ' || v_new,
        v_user, 'correction'
      );
      v_movs := v_movs + 1;
    end loop;

    -- ── Capas de costo y consumos (20261201_0001): misma mercancía, mismo
    -- valor, contada en la unidad nueva. Todas las filas del insumo, abiertas
    -- y cerradas: las vistas de costo de venta muestran la cantidad con la
    -- unidad actual del insumo, y una devolución recorre los consumos viejos.
    -- numeric(14,4) y CHECK (> 0): una cantidad que al redondear daría 0 se
    -- queda en 0.0001.
    if to_regclass('public.inventory_cost_layers') is not null then
      execute $q$
        update public.inventory_cost_layers l
           set quantity_in        = greatest(round(l.quantity_in * $2, 4), 0.0001),
               quantity_remaining = round(l.quantity_remaining * $2, 4),
               unit_cost          = round(l.unit_cost / $2, 4)
         where l.business_id = $3
           and l.item_id = $1
      $q$ using p_item_id, v_f, v_item.business_id;
      get diagnostics v_layers = row_count;
    end if;

    if to_regclass('public.inventory_cost_consumptions') is not null then
      -- Lo devuelto nunca puede pasar de lo consumido: un consumo ya devuelto
      -- completo sigue devuelto completo después de redondear.
      execute $q$
        update public.inventory_cost_consumptions c
           set quantity          = greatest(round(c.quantity * $2, 4), 0.0001),
               quantity_returned = case
                                     when c.quantity_returned >= c.quantity
                                       then greatest(round(c.quantity * $2, 4), 0.0001)
                                     else least(round(c.quantity_returned * $2, 4),
                                                greatest(round(c.quantity * $2, 4), 0.0001))
                                   end,
               unit_cost         = round(c.unit_cost / $2, 4)
         where c.business_id = $3
           and c.item_id = $1
      $q$ using p_item_id, v_f, v_item.business_id;
      get diagnostics v_cons = row_count;
    end if;

    if public.fn_column_exists('inventory_stock', 'min_stock') then
      execute 'update public.inventory_stock set min_stock = min_stock * $2
                where item_id = $1 and min_stock is not null'
        using p_item_id, v_f;
    end if;
  end if;

  -- ── El insumo (el candado lo deja pasar solo en esta transacción) ──
  perform set_config('mangopos.unit_change_item', p_item_id::text, true);

  update public.inventory_items i
     set unit          = v_new,
         cost          = case when coalesce(i.cost, 0) > 0
                              then round(i.cost / v_f, 6) else i.cost end,
         min_stock     = case when i.min_stock is null then null else i.min_stock * v_f end,
         max_stock     = case when i.max_stock is null then null else i.max_stock * v_f end,
         -- Sin empaque y unidad nueva más chica (lb → oz): la vieja queda como
         -- unidad de compra, así la próxima compra se teclea en lb.
         purchase_unit = case when nullif(btrim(i.purchase_unit), '') is null and v_f > 1
                              then v_old else i.purchase_unit end,
         pack_size     = case when nullif(btrim(i.purchase_unit), '') is null
                              then case when v_f > 1 then v_f else i.pack_size end
                              else coalesce(nullif(i.pack_size, 0), 1) * v_f end
   where i.id = p_item_id;

  -- Equivalencia propia: 1 [nueva] = factor/f [conversion_unit]. Si la
  -- equivalencia era justo a la unidad nueva, ya no hace falta.
  if public.fn_column_exists('inventory_items', 'conversion_factor') then
    execute $q$
      update public.inventory_items
         set conversion_factor = case
               when conversion_unit is null or lower(btrim(conversion_unit)) = lower($2) then null
               else conversion_factor / $3 end,
             conversion_unit = case
               when conversion_unit is null or lower(btrim(conversion_unit)) = lower($2) then null
               else conversion_unit end
       where id = $1
    $q$ using p_item_id, v_new, v_f;
  end if;

  perform set_config('mangopos.unit_change_item', '', true);

  -- ── Recetas y modificadores: misma cantidad física ──
  update public.recipe_ingredients ri
     set quantity = case when v_f = 1 then ri.quantity else round(ri.quantity * v_f, 6) end,
         unit     = case when public.fn_inventory_unit_key(ri.unit)
                                 in ('', public.fn_inventory_unit_key(v_old))
                         then v_new else ri.unit end
   where ri.inventory_item_id = p_item_id;
  get diagnostics v_recipes = row_count;

  if to_regclass('public.modifier_ingredients') is not null then
    execute $q$
      update public.modifier_ingredients
         set quantity = case when $2 = 1 then quantity else round(quantity * $2, 6) end,
             unit     = case when public.fn_inventory_unit_key(unit)
                                     in ('', public.fn_inventory_unit_key($3))
                             then $4 else unit end
       where inventory_item_id = $1
    $q$ using p_item_id, v_f, v_old, v_new;
    get diagnostics v_mods = row_count;
  end if;

  -- Con f = 1 («solo corregir el nombre») ninguna cantidad cambia.
  if v_f <> 1 then
    if public.fn_column_exists('recipes', 'inventory_item_id') then
      execute 'update public.recipes set yield_quantity = yield_quantity * $2
                where inventory_item_id = $1 and yield_quantity is not null'
        using p_item_id, v_f;
      get diagnostics v_prod = row_count;
    end if;

    -- ── Presentaciones y empaque por suplidor ──
    if to_regclass('public.inventory_item_presentations') is not null then
      execute $q$
        update public.inventory_item_presentations
           set base_qty     = base_qty * $2,
               contains_qty = case when contains_unit is null then contains_qty * $2
                                   else contains_qty end
         where item_id = $1
      $q$ using p_item_id, v_f;
      get diagnostics v_pres = row_count;
    end if;

    if to_regclass('public.supplier_items') is not null then
      -- last_price es por UNIDAD DE COMPRA: sin unidad de compra, es por unidad
      -- base y se convierte (o la vieja pasa a ser la de compra, como arriba).
      execute $q$
        update public.supplier_items
           set last_price    = case when nullif(btrim(purchase_unit), '') is null and $2 <= 1
                                    then last_price / $2 else last_price end,
               pack_size     = case when nullif(btrim(purchase_unit), '') is null
                                    then case when $2 > 1 then $2 else pack_size end
                                    else coalesce(nullif(pack_size, 0), 1) * $2 end,
               purchase_unit = case when nullif(btrim(purchase_unit), '') is null and $2 > 1
                                    then $3 else purchase_unit end
         where inventory_item_id = $1
      $q$ using p_item_id, v_f, v_old;
      get diagnostics v_sup = row_count;
    end if;

    -- ── Compras pendientes de recibir: el total de la línea no cambia ──
    update public.purchase_order_items poi
       set quantity_ordered  = poi.quantity_ordered * v_f,
           quantity_received = coalesce(poi.quantity_received, 0) * v_f,
           unit_cost         = round(poi.unit_cost / v_f, 6),
           purchase_unit     = case when nullif(btrim(poi.purchase_unit), '') is null and v_f > 1
                                    then v_old else poi.purchase_unit end,
           pack_size         = case when nullif(btrim(poi.purchase_unit), '') is null
                                    then case when v_f > 1 then v_f else poi.pack_size end
                                    else coalesce(nullif(poi.pack_size, 0), 1) * v_f end
      from public.purchase_orders po
     where po.id = poi.purchase_order_id
       and poi.inventory_item_id = p_item_id
       and po.status::text in ('draft', 'sent', 'partial')
       and coalesce(poi.quantity_ordered, 0) > coalesce(poi.quantity_received, 0);
    get diagnostics v_po = row_count;

    -- ── Conteos abiertos: lo contado se tecleó en la unidad vieja ──
    update public.physical_count_lines l
       set snapshot_quantity = l.snapshot_quantity * v_f,
           counted_quantity  = l.counted_quantity * v_f
      from public.physical_count_sessions s
     where s.id = l.session_id
       and l.item_id = p_item_id
       and s.status in ('draft', 'in_progress');
    get diagnostics v_counts = row_count;

    if v_counts > 0 and public.fn_column_exists('physical_count_lines', 'first_count_quantity') then
      execute $q$
        update public.physical_count_lines l
           set first_count_quantity = l.first_count_quantity * $2
          from public.physical_count_sessions s
         where s.id = l.session_id
           and l.item_id = $1
           and s.status in ('draft', 'in_progress')
           and l.first_count_quantity is not null
      $q$ using p_item_id, v_f;
    end if;
  end if;

  return jsonb_build_object(
    'item_id',              p_item_id,
    'old_unit',             v_old,
    'new_unit',             v_new,
    'factor',               v_f,
    'stock_adjustments',    v_movs,
    'recipe_lines',         v_recipes,
    'modifier_lines',       v_mods,
    'production_recipes',   v_prod,
    'presentations',        v_pres,
    'supplier_items',       v_sup,
    'open_purchase_lines',  v_po,
    'open_count_lines',     v_counts,
    'cost_layers',          v_layers,
    'cost_consumptions',    v_cons,
    -- La ficha ya convertida: el formulario abierto se refresca con esto.
    'item', (select to_jsonb(i) from public.inventory_items i where i.id = p_item_id)
  );
end;
$$;

comment on function public.fn_inventory_item_change_unit(uuid, text, numeric, text) is
  'Cambia la unidad base de un insumo convirtiendo existencia, costo, recetas, '
  'modificadores, empaques, compras pendientes, conteos abiertos y capas de '
  'costo con sus consumos, con el factor dado (unidades nuevas por 1 vieja). '
  'Ver 20261123_0001 y 20261201_0001.';


-- ---------------------------------------------------------------------------
-- 4. Fusión: el bloqueo por capas se queda aquí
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
  v_method   text;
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

  -- Antes venía de fn_inventory_item_unit_dependents; desde 20261201_0001 el
  -- cambio de unidad convierte las capas, pero la fusión no las mueve: sus
  -- ajustes 'item_merge' pasan por el motor y crearían una capa al último
  -- costo de «queda» en vez de llevar el costo de «sale».
  if public.fn_column_exists('business_settings', 'inventory_costing_method') then
    execute $q$
      select coalesce(max(inventory_costing_method), 'last_price')
        from public.business_settings where business_id = $1
    $q$ into v_method using v_keep.business_id;
    if coalesce(v_method, 'last_price') <> 'last_price' then
      v_blockers := v_blockers || 'El negocio usa costeo por capas (promedio/PEPS): la fusión no mueve capas'::text;
    end if;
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
  'y lo que lo impide (blockers) o conviene revisar (warnings). Ver '
  '20261123_0003 y 20261201_0001 (bloqueo por capas propio).';

-- CREATE OR REPLACE conserva los GRANT de 20261123_0001 / 0003.

notify pgrst, 'reload schema';

commit;

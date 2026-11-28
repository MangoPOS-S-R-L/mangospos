-- =============================================================================
-- 20261123_0001 — Cambiar la unidad de un insumo CONVIRTIENDO lo que depende
-- de ella, y candado para que nadie la cambie sin convertir.
--
-- POR QUÉ (La Penda, auditoría del 13-nov, puntos 1 y 3):
--   La unidad se cambiaba en el formulario del insumo como un campo más y no
--   se convertía nada. El motor de consumo descuenta
--   recipe_ingredients.quantity en la unidad ACTUAL del insumo, así que:
--     · queso de freír lb → oz: la receta «0.088 lb» pasó a descontar 0.088 oz
--       (16 veces MENOS);
--     · parmesano g → oz: «14 g» pasó a descontar 14 oz (28 veces MÁS);
--     · el costo siguió siendo «por lb» con la unidad en oz, y la existencia
--       contada en lb quedó leyéndose como oz.
--
-- ENTREGA:
--   1. fn_inventory_item_unit_dependents(item) → jsonb. Lo que depende de la
--      unidad (existencia por almacén, recetas, modificadores, compras
--      pendientes, conteos abiertos…) y lo que IMPIDE cambiarla. La app lo
--      usa para la vista previa antes de confirmar.
--   2. fn_inventory_item_change_unit(item, unidad_nueva, factor, motivo).
--      factor = cuántas unidades NUEVAS hay en 1 unidad VIEJA (lb → oz = 16;
--      «solo corregir el nombre» = 1). En una sola transacción:
--        · insumo: costo ÷ f; mínimo, máximo y empaque × f; equivalencia;
--        · existencia: un ajuste por almacén de q·(f − 1) (reference_type
--          'unit_change', reason_code 'correction': no es merma), así el
--          kardex sigue sumando lo mismo que el stock;
--        · recetas y modificadores: cantidad × f (la etiqueta pasa a la
--          unidad nueva si decía la vieja); rendimiento de la receta de
--          producción del insumo × f;
--        · presentaciones y empaque por suplidor;
--        · compras pendientes de recibir: cantidad × f, costo ÷ f (el total
--          de la línea no cambia);
--        · conteos abiertos: foto y cantidad contada × f.
--      Ninguna cantidad FÍSICA cambia: 62 lb pasan a ser 992 oz, y cada plato
--      descuenta exactamente lo mismo que antes del cambio.
--   3. Candado: trigger BEFORE UPDATE OF unit. Un UPDATE suelto de la unidad
--      solo pasa si el insumo no tiene nada que convertir (insumo recién
--      creado, sin existencia ni recetas). Si tiene, error
--      INVENTORY_UNIT_CHANGE_NEEDS_CONVERSION. Cubre los builds viejos de la
--      app, el panel y el SQL a mano. La misma unidad escrita de otra forma
--      («LIBRA» → «lb», que es lo que guarda el formulario) sí pasa.
--
-- NO CONVIERTE, BLOQUEA, mientras exista: un traslado en camino, una
--   requisición sin cerrar, una orden de producción abierta, lotes con
--   existencia, el costeo por capas (promedio/PEPS) o — si f ≠ 1 — un
--   producto de venta ligado directo (vende «1 unidad base» por venta). Son
--   documentos a medias o motores con su propia unidad: se cierran primero.
--
-- LO QUE NO SE REESCRIBE: el kardex anterior. Los movimientos viejos quedan
--   en la unidad vieja; la nota del ajuste dice desde cuándo cambia. Las
--   compras ya recibidas tampoco: «Corregir orden» de una compra anterior al
--   cambio reversaría en la unidad vieja.
--
-- Tablas opcionales (la BD viva diverge del repo): cada una se toca solo si
-- existe en el servidor.
--
-- IDEMPOTENTE: sí. REVERSIBLE: sí (_ROLLBACK quita funciones y trigger; un
-- cambio ya hecho se deshace con otro cambio de unidad de factor 1/f).
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

-- ---------------------------------------------------------------------------
-- 0. Helper: ¿existe la columna? (BD viva sin todas las migraciones)
-- ---------------------------------------------------------------------------
create or replace function public.fn_column_exists(p_table text, p_column text)
returns boolean
language sql
stable
set search_path = public
as $$
  select exists (
    select 1 from information_schema.columns
     where table_schema = 'public'
       and table_name   = p_table
       and column_name  = p_column
  );
$$;

-- ---------------------------------------------------------------------------
-- 0b. Misma unidad escrita de otra forma («LIBRA» = «lb», «gr» = «g»).
--     Espejo de lib/core/inventory/unit_catalog.dart (normalizeUnitKey +
--     código, nombre, abreviatura y alias). El formulario del insumo guarda
--     el código del catálogo, así que editar un insumo que decía «LIBRA»
--     manda «lb»: eso NO es un cambio de unidad y el candado lo deja pasar.
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_unit_key(p_unit text)
returns text
language sql
immutable
set search_path = public
as $$
  with k as (
    select btrim(regexp_replace(
             replace(translate(lower(btrim(coalesce(p_unit, ''))), 'áéíóúü', 'aeiouu'), '.', ''),
             '\s+', ' ', 'g')) as key
  )
  select coalesce(
           (select u.code
              from (values
      ('lb', 'lb'),
      ('libra', 'lb'),
      ('lbs', 'lb'),
      ('libras', 'lb'),
      ('oz', 'oz'),
      ('onza', 'oz'),
      ('onz', 'oz'),
      ('onzas', 'oz'),
      ('kg', 'kg'),
      ('kilo', 'kg'),
      ('kgs', 'kg'),
      ('kilos', 'kg'),
      ('kilogramo', 'kg'),
      ('kilogramos', 'kg'),
      ('g', 'g'),
      ('gramo', 'g'),
      ('gr', 'g'),
      ('grs', 'g'),
      ('gramos', 'g'),
      ('mg', 'mg'),
      ('miligramo', 'mg'),
      ('gal', 'gal'),
      ('galon', 'gal'),
      ('gl', 'gal'),
      ('galones', 'gal'),
      ('qt', 'qt'),
      ('cuarto', 'qt'),
      ('cuartos', 'qt'),
      ('fl oz', 'fl oz'),
      ('onza liquida', 'fl oz'),
      ('floz', 'fl oz'),
      ('oz fl', 'fl oz'),
      ('oz liquida', 'fl oz'),
      ('onzas liquidas', 'fl oz'),
      ('l', 'L'),
      ('litro', 'L'),
      ('lt', 'L'),
      ('lts', 'L'),
      ('litros', 'L'),
      ('ml', 'ml'),
      ('mililitro', 'ml'),
      ('cc', 'ml'),
      ('mililitros', 'ml'),
      ('cl', 'cl'),
      ('centilitro', 'cl'),
      ('cup', 'cup'),
      ('taza', 'cup'),
      ('tazas', 'cup'),
      ('tbsp', 'tbsp'),
      ('cucharada', 'tbsp'),
      ('cda', 'tbsp'),
      ('cdas', 'tbsp'),
      ('cucharadas', 'tbsp'),
      ('tsp', 'tsp'),
      ('cucharadita', 'tsp'),
      ('cdta', 'tsp'),
      ('cdtas', 'tsp'),
      ('cucharaditas', 'tsp'),
      ('unidad', 'unidad'),
      ('ea', 'unidad'),
      ('unidades', 'unidad'),
      ('und', 'unidad'),
      ('ud', 'unidad'),
      ('uds', 'unidad'),
      ('u', 'unidad'),
      ('each', 'unidad'),
      ('ct', 'unidad'),
      ('pieza', 'unidad'),
      ('piezas', 'unidad'),
      ('dz', 'dz'),
      ('docena', 'dz'),
      ('docenas', 'dz'),
      ('porcion', 'porcion'),
      ('porciones', 'porcion'),
      ('portion', 'porcion'),
      ('rebanada', 'rebanada'),
      ('rebanadas', 'rebanada'),
      ('slice', 'rebanada'),
      ('lonja', 'rebanada'),
      ('lonjas', 'rebanada'),
      ('caja', 'Caja'),
      ('cs', 'Caja'),
      ('cajas', 'Caja'),
      ('case', 'Caja'),
      ('caja chica', 'Caja chica'),
      ('bx', 'Caja chica'),
      ('box', 'Caja chica'),
      ('cajita', 'Caja chica'),
      ('saco', 'Saco'),
      ('bg', 'Saco'),
      ('sacos', 'Saco'),
      ('bag', 'Saco'),
      ('funda', 'Funda'),
      ('fundas', 'Funda'),
      ('bolsa', 'Funda'),
      ('bolsas', 'Funda'),
      ('paquete', 'Paquete'),
      ('pk', 'Paquete'),
      ('paquetes', 'Paquete'),
      ('paq', 'Paquete'),
      ('pack', 'Paquete'),
      ('botella', 'Botella'),
      ('btl', 'Botella'),
      ('botellas', 'Botella'),
      ('lata', 'Lata'),
      ('can', 'Lata'),
      ('latas', 'Lata'),
      ('pote', 'Pote'),
      ('jar', 'Pote'),
      ('potes', 'Pote'),
      ('frasco', 'Pote'),
      ('frascos', 'Pote'),
      ('tarro', 'Pote'),
      ('tub', 'Pote'),
      ('cubeta', 'Cubeta'),
      ('pail', 'Cubeta'),
      ('cubetas', 'Cubeta'),
      ('balde', 'Cubeta'),
      ('baldes', 'Cubeta'),
      ('bandeja', 'Bandeja'),
      ('tray', 'Bandeja'),
      ('bandejas', 'Bandeja'),
      ('carton', 'Cartón'),
      ('flat', 'Cartón'),
      ('cartones', 'Cartón'),
      ('barril', 'Barril'),
      ('keg', 'Barril'),
      ('barriles', 'Barril'),
      ('caja post-mix', 'Caja post-mix'),
      ('bib', 'Caja post-mix'),
      ('postmix', 'Caja post-mix'),
      ('bag in box', 'Caja post-mix')
                   ) as u(alias, code)
             where u.alias = k.key),
           k.key)
    from k;
$$;

comment on function public.fn_inventory_unit_key(text) is
  'Código de catálogo de una unidad escrita de cualquier forma (LIBRA → lb, '
  'gr → g, CAJAS → Caja); el texto normalizado si no está en el catálogo. '
  'Espejo de unit_catalog.dart. Ver 20261123_0001.';

-- ---------------------------------------------------------------------------
-- 1. Qué depende de la unidad del insumo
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
  v_method   text;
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

  if public.fn_column_exists('business_settings', 'inventory_costing_method') then
    execute $q$
      select coalesce(max(inventory_costing_method), 'last_price')
        from public.business_settings where business_id = $1
    $q$ into v_method using v_item.business_id;
    if coalesce(v_method, 'last_price') <> 'last_price' then
      v_blockers := v_blockers || 'El negocio usa costeo por capas (promedio/PEPS): el cambio de unidad no convierte capas'::text;
    end if;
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
      or cardinality(v_blockers) > 0
  );
  return v_out;
end;
$$;

comment on function public.fn_inventory_item_unit_dependents(uuid) is
  'Lo que depende de la unidad de un insumo (existencia, recetas, compras '
  'pendientes, conteos abiertos…) y lo que impide cambiarla (blockers). '
  'Vista previa de fn_inventory_item_change_unit. Ver 20261123_0001.';

-- ---------------------------------------------------------------------------
-- 2. Cambiar la unidad convirtiendo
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
    -- La ficha ya convertida: el formulario abierto se refresca con esto.
    'item', (select to_jsonb(i) from public.inventory_items i where i.id = p_item_id)
  );
end;
$$;

comment on function public.fn_inventory_item_change_unit(uuid, text, numeric, text) is
  'Cambia la unidad base de un insumo convirtiendo existencia, costo, recetas, '
  'modificadores, empaques, compras pendientes y conteos abiertos con el '
  'factor dado (unidades nuevas por 1 vieja). Ver 20261123_0001.';

-- ---------------------------------------------------------------------------
-- 3. Candado: la unidad no se cambia a mano si hay algo que convertir
-- ---------------------------------------------------------------------------
create or replace function public.fn_inventory_items_unit_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Misma unidad escrita de otra forma («LIBRA» → «lb»): no es un cambio.
  if public.fn_inventory_unit_key(new.unit) = public.fn_inventory_unit_key(old.unit) then
    return new;
  end if;
  if coalesce(current_setting('mangopos.unit_change_item', true), '') = old.id::text then
    return new;
  end if;
  if (public.fn_inventory_item_unit_dependents(old.id) ->> 'has_dependents')::boolean then
    raise exception 'INVENTORY_UNIT_CHANGE_NEEDS_CONVERSION: «%» tiene existencia, recetas o documentos en %. Usa «Cambiar unidad» para convertirlos.',
      old.name, coalesce(nullif(btrim(old.unit), ''), 'unidad');
  end if;
  return new;
end;
$$;

drop trigger if exists trg_inventory_items_unit_guard on public.inventory_items;
create trigger trg_inventory_items_unit_guard
  before update of unit on public.inventory_items
  for each row
  execute function public.fn_inventory_items_unit_guard();

comment on trigger trg_inventory_items_unit_guard on public.inventory_items is
  'Impide cambiar la unidad de un insumo con existencia, recetas o documentos '
  'sin convertirlos (usar fn_inventory_item_change_unit). Ver 20261123_0001.';

revoke all on function public.fn_inventory_item_unit_dependents(uuid) from public, anon;
revoke all on function public.fn_inventory_item_change_unit(uuid, text, numeric, text) from public, anon;
grant execute on function public.fn_inventory_item_unit_dependents(uuid) to authenticated;
grant execute on function public.fn_inventory_item_change_unit(uuid, text, numeric, text) to authenticated;

notify pgrst, 'reload schema';

commit;

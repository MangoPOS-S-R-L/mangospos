-- ============================================================================
-- CARGA COMPLETA DEL MENÚ NUEVO — LA BOCA LICOR STORE
-- Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_import.sql, a partir de
--   revision_cajas.csv y menu_actual_sin_par.csv (__GENERADO__).
--   No lo edites a mano: corrige las planillas (o el .py) y regenera.
-- ============================================================================
--
-- QUÉ HACE
--   __N_BOTELLAS__ productos sueltos con código de barras (las botellas del
--     archivo del sistema anterior): __N_BARCODE__ con código de barras, todos con
--     su código viejo como sku.
--   __N_CAJAS__ cajas o paquetes. Cada una descuenta N botellas de su insumo
--     (receta).
--   __N_SIN__ entran SIN inventario: cajas del menú actual sin botella asignada
--     y servicios como el delivery.
--   __N_SUELTOS__ productos que el menú actual tenía y el archivo no (snacks,
--     tequilas…). Entran sin código de barras, con sku MA-xxxxxx.
--   Todo lo demás que esté activo en el negocio SE APAGA (is_active = false).
--     Ese es el menú viejo sin códigos. No se borra nada: el historial y los
--     reportes quedan intactos, y 99_rollback.sql lo vuelve a encender.
--
-- PRECIOS E IMPUESTO
--   ITBIS 18% INCLUIDO en el precio (tax_mode = 'inclusive'), sin Ley 10%:
--   el cliente paga el precio de la planilla. menu_item_taxes es la ÚNICA
--   fuente del impuesto: sin la fila, la factura sale con ITBIS 0.00.
--
-- INVENTARIO (decisión del dueño, 18-nov)
--   Existencia en 0: después se hace un conteo físico en la app.
--   Botella y producto suelto = un insumo 1:1 (vendes 1, descuenta 1), con su
--   unidad de compra (Caja de N) para que las compras conviertan solas.
--   allow_negative_sale = true: con existencia en 0 la caja no debe esconder
--   ni trabar productos hasta que se haga el conteo.
--   inventory_mode pasa de 'none' a 'basic'.
--
-- ÁREA DE PRODUCCIÓN
--   Solo Barra (code `bar`). Se crea si no existe y TODO se rutea ahí, por los
--   DOS mecanismos (menu_item_print_areas y el legacy print_area_code).
--   Impresora de Barra: __IMPRESORA_TXT__.
--
-- CÓMO CORRERLO
--   1. 00_diagnostico.sql (solo lee).
--   2. Este archivo, ENTERO, en el SQL Editor. Va en UNA transacción: si algo
--      no cuadra, aborta y no escribe nada. La tabla del final debe decir ✓ en
--      todas las filas.
--   3. En cada caja: volver a bajar el catálogo.
--
-- SE PUEDE RE-CORRER: empareja por sku (o código de barras). Lo que ya existe
--   se actualiza; lo que falta se inserta.
-- ============================================================================

begin;

create temp table _lb (
  sku           text primary key,
  tipo          text not null check (tipo in ('botella', 'suelto', 'caja', 'sin_inventario')),
  name          text not null,
  categoria     text not null,
  price         numeric(12,2) not null check (price > 0),
  cost          numeric,
  barcode       text,
  is_bev        boolean not null,
  posicion      int not null,
  botella_sku   text,     -- caja: la botella que descuenta
  unidades      numeric,  -- caja: botellas que descuenta · botella: unidades de la caja de compra
  purchase_unit text      -- botella: 'Caja' o 'Paquete' si se compra por caja
) on commit drop;

__DATA__

create temp table _lb_categorias (
  name     text primary key,
  posicion int  not null
) on commit drop;

insert into _lb_categorias (name, posicion) values
__CATEGORIAS__;

do $$
declare
  v_business     uuid := '__BUSINESS__';
  v_total        int  := __N_TOTAL__;
  v_impresora    text := __IMPRESORA_SQL__;
  v_tax_id       uuid;
  v_menu_id      uuid;
  v_menus        int;
  v_mode         text;
  v_area_id      uuid;
  v_area_code    text;
  v_printer_id   uuid;
  v_wh_id        uuid;
  v_wh_name      text;
  v_wh_active    boolean;
  v_n            int;
  v_list         text;
  v_nuevos       int;
  v_actualizados int;
  v_insumos      int;
  v_apagados     int;
begin
  -- =========================================================================
  -- 1) GUARDAS — todo se comprueba ANTES de escribir.
  -- =========================================================================

  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;

  -- 1b) Un ITBIS 18%% activo, uno solo, y sin is_service_fee.
  select count(*) into v_n
  from public.taxes t
  where t.business_id = v_business and t.name ilike '%itbis%' and t.rate = 18
    and coalesce(t.is_active, true);
  if v_n <> 1 then
    select string_agg(format('%s %s%% (%s)', t.name, t.rate,
             case when coalesce(t.is_active, true) then 'activo' else 'INACTIVO' end), ', ')
      into v_list
    from public.taxes t where t.business_id = v_business;
    raise exception 'Hace falta exactamente UN ITBIS 18%% activo y hay % (impuestos: %).',
      v_n, coalesce(v_list, 'ninguno');
  end if;

  select t.id into v_tax_id
  from public.taxes t
  where t.business_id = v_business and t.name ilike '%itbis%' and t.rate = 18
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes where id = v_tax_id and coalesce(is_service_fee, false)) then
    raise exception 'El ITBIS tiene is_service_fee = true: la factura lo cobraría DOS veces. Apágalo antes de cargar.';
  end if;

  -- 1c) Ajustes del negocio.
  select coalesce(bs.inventory_mode, 'none') into v_mode
  from public.business_settings bs where bs.business_id = v_business;
  if not found then
    raise exception 'El negocio no tiene fila en business_settings. Entra una vez a Ajustes en la app y vuelve a correr.';
  end if;
  if exists (select 1 from public.business_settings
             where business_id = v_business and coalesce(service_fee_enabled, false)) then
    raise exception 'service_fee_enabled está en true: cobraría un 10%% por orden. Esta carga va solo con ITBIS.';
  end if;

  -- 1d) Ningún renglón calza con VARIOS productos o insumos.
  select string_agg(format('%s (%s productos)', p.sku, x.n), ', ') into v_list
  from _lb p
  cross join lateral (
    select count(*) as n from public.menu_items mi
    where mi.business_id = v_business
      and (mi.sku = p.sku or (p.barcode is not null and (mi.barcode = p.barcode or mi.sku = p.barcode)))
  ) x
  where x.n > 1;
  if v_list is not null then
    raise exception 'Códigos que ya tienen VARIOS productos, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s (%s insumos)', p.sku, x.n), ', ') into v_list
  from _lb p
  cross join lateral (
    select count(*) as n from public.inventory_items ii
    where ii.business_id = v_business
      and (ii.sku = p.sku or (p.barcode is not null and (ii.barcode = p.barcode or ii.sku = p.barcode)))
  ) x
  where p.tipo in ('botella', 'suelto') and x.n > 1;
  if v_list is not null then
    raise exception 'Códigos que ya tienen VARIOS insumos, no sé cuál usar: %', v_list;
  end if;

  -- 1e) Cada caja apunta a una botella de esta carga.
  select string_agg(c.sku, ', ') into v_list
  from _lb c
  where c.tipo = 'caja'
    and not exists (select 1 from _lb b where b.sku = c.botella_sku and b.tipo in ('botella', 'suelto'));
  if v_list is not null then
    raise exception 'Cajas sin su botella en la carga: %', v_list;
  end if;

  -- 1f) Menú: 0 se crea, 1 se reusa, más de 1 aborta.
  select count(*) into v_menus
  from public.menus where business_id = v_business and coalesce(is_active, true);
  if v_menus > 1 then
    select string_agg(name, ', ' order by created_at) into v_list
    from public.menus where business_id = v_business and coalesce(is_active, true);
    raise exception 'El negocio tiene % menús activos (%). Dime a cuál van los productos.', v_menus, v_list;
  end if;

  -- 1g) Bodega: la MISMA que escoge consume_inventory_from_order (mismo ORDER BY).
  select w.id, w.name, coalesce(w.is_active, true) into v_wh_id, v_wh_name, v_wh_active
  from public.warehouses w
  where w.business_id = v_business
  order by w.is_main desc, w.created_at asc nulls first, w.id asc
  limit 1;
  if v_wh_id is null then
    raise exception 'El negocio no tiene bodega. Créala en Inventario → Bodegas, márcala como principal y vuelve a correr.';
  end if;
  if not v_wh_active or v_wh_name = '__IN_TRANSIT__' then
    raise exception 'La bodega de la que descuenta la venta es "%" (desactivada o de tránsito).', v_wh_name;
  end if;

  -- 1h) La impresora de Barra, si se pidió una.
  if v_impresora is not null then
    select count(*), min(p.id::text)::uuid into v_n, v_printer_id
    from public.printers p
    where p.business_id = v_business and lower(btrim(p.name)) = lower(btrim(v_impresora));
    if v_n <> 1 then
      select string_agg(p.name, ', ') into v_list from public.printers p where p.business_id = v_business;
      raise exception 'La impresora "%" para Barra no existe o está repetida (impresoras del negocio: %).',
        v_impresora, coalesce(v_list, 'ninguna');
    end if;
  end if;

  -- =========================================================================
  -- 2) MENÚ Y ÁREA BARRA
  -- =========================================================================

  select id into v_menu_id
  from public.menus where business_id = v_business and coalesce(is_active, true)
  order by created_at limit 1;
  if v_menu_id is null then
    v_menu_id := gen_random_uuid();
    insert into public.menus (id, business_id, name, is_active)
    values (v_menu_id, v_business, 'Menú Principal', true);
  end if;

  select id, code into v_area_id, v_area_code
  from public.print_areas
  where business_id = v_business and code in ('bar', 'barra')
  order by case code when 'bar' then 0 else 1 end
  limit 1;
  if v_area_id is null then
    insert into public.print_areas (business_id, name, code, is_active)
    values (v_business, 'Barra', 'bar', true)
    returning id, code into v_area_id, v_area_code;
  else
    update public.print_areas set is_active = true where id = v_area_id and not is_active;
  end if;

  if v_printer_id is not null then
    insert into public.print_area_printers (
      business_id, area_id, printer_id, priority, enabled, prints_orders, prints_prebills, prints_receipts)
    select v_business, v_area_id, v_printer_id, 1, true, true, false, false
    where not exists (select 1 from public.print_area_printers x
                      where x.area_id = v_area_id and x.printer_id = v_printer_id);
    update public.print_area_printers
    set enabled = true, prints_orders = true
    where area_id = v_area_id and printer_id = v_printer_id
      and not (enabled and prints_orders);
  end if;

  -- =========================================================================
  -- 3) CATEGORÍAS — crea las que falten; las que ya existen se respetan.
  -- =========================================================================

  insert into public.categories (id, business_id, name, position, is_active)
  select gen_random_uuid(), v_business, c.name, c.posicion, true
  from _lb_categorias c
  where not exists (select 1 from public.categories x
                    where x.business_id = v_business and lower(btrim(x.name)) = lower(c.name));

  -- =========================================================================
  -- 4) PRODUCTOS — por sku o código de barras: actualiza o inserta.
  -- =========================================================================

  create temp table _lb_ids (
    sku   text primary key,
    id    uuid not null,
    nuevo boolean not null
  ) on commit drop;

  insert into _lb_ids (sku, id, nuevo)
  select p.sku, mi.id, false
  from _lb p
  join public.menu_items mi
    on mi.business_id = v_business
   and (mi.sku = p.sku or (p.barcode is not null and (mi.barcode = p.barcode or mi.sku = p.barcode)));

  select string_agg(format('%s ← %s', mi.name, z.skus), '; ') into v_list
  from (select id, string_agg(sku, ', ') as skus from _lb_ids group by id having count(*) > 1) z
  join public.menu_items mi on mi.id = z.id;
  if v_list is not null then
    raise exception 'Productos que calzan con varios renglones a la vez: %', v_list;
  end if;

  update public.menu_items mi
  set name                = p.name,
      category_id         = cat.id,
      price               = p.price,
      cost                = coalesce(p.cost, mi.cost),
      tax_mode            = 'inclusive',
      sku                 = p.sku,
      barcode             = coalesce(p.barcode, mi.barcode),
      is_beverage         = p.is_bev,
      position            = p.posicion,
      print_area_code     = v_area_code,
      allow_negative_sale = true,
      is_active           = true,
      updated_at          = now()
  from _lb_ids i
  join _lb p on p.sku = i.sku
  cross join lateral (
    select c.id from public.categories c
    where c.business_id = v_business and lower(btrim(c.name)) = lower(p.categoria)
    order by c.created_at limit 1
  ) cat
  where mi.id = i.id;
  get diagnostics v_actualizados = row_count;

  insert into public.menu_items (
    id, business_id, category_id, name, price, cost, tax_mode, sku, barcode,
    is_active, is_beverage, position, print_area_code, allow_negative_sale)
  select gen_random_uuid(), v_business, cat.id, p.name, p.price, p.cost,
         'inclusive', p.sku, p.barcode, true, p.is_bev, p.posicion, v_area_code, true
  from _lb p
  cross join lateral (
    select c.id from public.categories c
    where c.business_id = v_business and lower(btrim(c.name)) = lower(p.categoria)
    order by c.created_at limit 1
  ) cat
  where not exists (select 1 from _lb_ids i where i.sku = p.sku);
  get diagnostics v_nuevos = row_count;

  insert into _lb_ids (sku, id, nuevo)
  select p.sku, mi.id, true
  from _lb p
  join public.menu_items mi on mi.business_id = v_business and mi.sku = p.sku
  where not exists (select 1 from _lb_ids i where i.sku = p.sku);

  -- =========================================================================
  -- 5) IMPUESTO — exactamente el ITBIS.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _lb_ids i
  where mit.item_id = i.id and mit.tax_id <> v_tax_id;

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, v_tax_id from _lb_ids i
  where not exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id = v_tax_id);

  -- =========================================================================
  -- 6) ÁREA (N:M) — solo Barra. El legacy quedó escrito en el paso 4.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _lb_ids i
  where x.menu_item_id = i.id and x.print_area_id <> v_area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, v_area_id from _lb_ids i
  where not exists (select 1 from public.menu_item_print_areas x
                    where x.menu_item_id = i.id and x.print_area_id = v_area_id);

  -- =========================================================================
  -- 7) ENLACE AL MENÚ — sin esto el producto no sale en la caja.
  -- =========================================================================

  insert into public.menu_item_links (menu_id, item_id, position)
  select v_menu_id, i.id, p.posicion
  from _lb_ids i join _lb p on p.sku = i.sku
  where not exists (select 1 from public.menu_item_links l where l.menu_id = v_menu_id and l.item_id = i.id);

  -- =========================================================================
  -- 8) INVENTARIO. DML directo y no fn_menu_item_set_inventory_tracked: esa
  --    función exige auth.uid() con rol, y desde el SQL Editor es null.
  -- =========================================================================

  -- 8a) Un insumo por botella y por producto suelto: el que ya tenga enlazado,
  --     o uno que calce por sku/código; si no hay, se crea.
  create temp table _lb_insumos (
    sku     text primary key,
    item_id uuid
  ) on commit drop;

  insert into _lb_insumos (sku, item_id)
  select p.sku,
         coalesce(
           (select mi.inventory_item_id from public.menu_items mi where mi.id = i.id),
           (select ii.id from public.inventory_items ii
             where ii.business_id = v_business
               and (ii.sku = p.sku or (p.barcode is not null and (ii.barcode = p.barcode or ii.sku = p.barcode)))
             limit 1))
  from _lb p join _lb_ids i on i.sku = p.sku
  where p.tipo in ('botella', 'suelto');

  insert into public.inventory_items (
    business_id, sku, barcode, name, unit, cost, purchase_unit, pack_size, is_active)
  select v_business, p.sku, p.barcode, p.name, 'unidad', coalesce(p.cost, 0),
         p.purchase_unit, coalesce(p.unidades, 1), true
  from _lb p join _lb_insumos s on s.sku = p.sku
  where s.item_id is null;
  get diagnostics v_insumos = row_count;

  update _lb_insumos s set item_id = ii.id
  from public.inventory_items ii
  where s.item_id is null and ii.business_id = v_business and ii.sku = s.sku;

  -- Insumo 1:1: lleva el nombre del producto (si se corrige, se corrige en los dos).
  update public.inventory_items ii
  set name = p.name
  from _lb_insumos s join _lb p on p.sku = s.sku
  where ii.id = s.item_id and ii.name is distinct from p.name;

  -- Empaque de compra: también en re-corridas, por si el dueño lo corrigió.
  update public.inventory_items ii
  set purchase_unit = p.purchase_unit,
      pack_size     = coalesce(p.unidades, 1)
  from _lb_insumos s join _lb p on p.sku = s.sku
  where ii.id = s.item_id
    and (ii.purchase_unit is distinct from p.purchase_unit
         or ii.pack_size is distinct from coalesce(p.unidades, 1));

  -- 8b) Fila de existencia en 0 en la bodega de venta, para que el insumo
  --     salga en la lista y en el conteo físico.
  insert into public.inventory_stock (warehouse_id, item_id, quantity)
  select v_wh_id, s.item_id, 0 from _lb_insumos s
  where not exists (select 1 from public.inventory_stock st
                    where st.warehouse_id = v_wh_id and st.item_id = s.item_id);

  -- 8c) Botella y suelto: link directo.
  update public.menu_items mi
  set inventory_item_id = s.item_id, is_inventory_tracked = true
  from _lb_ids i join _lb_insumos s on s.sku = i.sku
  where mi.id = i.id
    and (mi.inventory_item_id is distinct from s.item_id or not coalesce(mi.is_inventory_tracked, false));

  -- 8d) Caja: receta de N botellas. consume_inventory_from_order descuenta
  --     recipe_ingredients.quantity × unidades vendidas (ruta 1, producto con receta).
  update public.menu_items mi
  set inventory_item_id = null, is_inventory_tracked = true
  from _lb_ids i join _lb p on p.sku = i.sku
  where mi.id = i.id and p.tipo = 'caja'
    and (mi.inventory_item_id is not null or not coalesce(mi.is_inventory_tracked, false));

  insert into public.recipes (menu_item_id, yield_quantity)
  select i.id, 1
  from _lb_ids i join _lb p on p.sku = i.sku
  where p.tipo = 'caja'
    and not exists (select 1 from public.recipes r where r.menu_item_id = i.id);

  delete from public.recipe_ingredients ri
  using public.recipes r, _lb_ids i, _lb p, _lb_insumos b
  where ri.recipe_id = r.id and r.menu_item_id = i.id and p.sku = i.sku
    and p.tipo = 'caja' and b.sku = p.botella_sku
    and ri.inventory_item_id <> b.item_id;

  update public.recipe_ingredients ri
  set quantity = p.unidades, unit = 'unidad'
  from public.recipes r, _lb_ids i, _lb p, _lb_insumos b
  where ri.recipe_id = r.id and r.menu_item_id = i.id and p.sku = i.sku
    and p.tipo = 'caja' and b.sku = p.botella_sku
    and ri.inventory_item_id = b.item_id
    and (ri.quantity <> p.unidades or ri.unit <> 'unidad');

  insert into public.recipe_ingredients (recipe_id, inventory_item_id, quantity, unit)
  select r.id, b.item_id, p.unidades, 'unidad'
  from _lb p
  join _lb_ids i on i.sku = p.sku
  join public.recipes r on r.menu_item_id = i.id
  join _lb_insumos b on b.sku = p.botella_sku
  where p.tipo = 'caja'
    and not exists (select 1 from public.recipe_ingredients ri
                    where ri.recipe_id = r.id and ri.inventory_item_id = b.item_id);

  -- 8e) Sin inventario: caja vieja sin botella asignada, o un servicio.
  update public.menu_items mi
  set inventory_item_id = null, is_inventory_tracked = false
  from _lb_ids i join _lb p on p.sku = i.sku
  where mi.id = i.id and p.tipo = 'sin_inventario'
    and (mi.inventory_item_id is not null or coalesce(mi.is_inventory_tracked, false));

  -- 8f) Encender el motor: en 'none' la venta no descuenta nada.
  if v_mode = 'none' then
    update public.business_settings set inventory_mode = 'basic' where business_id = v_business;
  end if;

  -- =========================================================================
  -- 9) APAGAR EL MENÚ VIEJO — todo lo activo que no viene en esta carga.
  -- =========================================================================

  update public.menu_items mi
  set is_active = false, updated_at = now()
  where mi.business_id = v_business
    and mi.is_active
    and not exists (select 1 from _lb_ids i where i.id = mi.id);
  get diagnostics v_apagados = row_count;

  -- =========================================================================
  -- 10) VERIFICACIÓN — cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _lb p
  where (select count(*) from public.menu_items mi where mi.business_id = v_business and mi.sku = p.sku) <> 1;
  if v_n > 0 or (select count(*) from _lb_ids) <> v_total
     or (select count(distinct id) from _lb_ids) <> v_total then
    raise exception '% renglones sin producto o con más de uno. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join public.menu_items mi on mi.id = i.id
  join _lb p on p.sku = i.sku
  left join public.categories c on c.id = mi.category_id
  where mi.price <> p.price or mi.tax_mode <> 'inclusive' or not mi.is_active
     or c.id is null or lower(btrim(c.name)) <> lower(p.categoria)
     or (p.barcode is not null and mi.barcode is distinct from p.barcode);
  if v_n > 0 then
    raise exception '% productos con precio, impuesto, categoría, código o estado incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  where not exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id = v_tax_id)
     or exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id <> v_tax_id);
  if v_n > 0 then
    raise exception '% productos sin ITBIS o con otro impuesto. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join public.menu_items mi on mi.id = i.id
  where mi.print_area_code is distinct from v_area_code
     or (select count(*) from public.menu_item_print_areas x where x.menu_item_id = i.id) <> 1
     or not exists (select 1 from public.menu_item_print_areas x
                    where x.menu_item_id = i.id and x.print_area_id = v_area_id);
  if v_n > 0 then
    raise exception '% productos sin Barra o con el área en desacuerdo. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  where not exists (select 1 from public.menu_item_links l where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join _lb p on p.sku = i.sku
  join public.menu_items mi on mi.id = i.id
  left join public.inventory_items ii on ii.id = mi.inventory_item_id and ii.business_id = v_business
  where p.tipo in ('botella', 'suelto')
    and (not coalesce(mi.is_inventory_tracked, false) or ii.id is null);
  if v_n > 0 then
    raise exception '% productos sin insumo: se venderían sin descontar. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from (select item_id from _lb_insumos group by item_id having count(*) > 1) z;
  if v_n > 0 then
    raise exception '% insumos compartidos por varios productos: descontarían cruzado. Revertido.', v_n;
  end if;

  -- Cada caja: inventariable, sin link directo, UNA receta con UNA línea =
  -- su botella × N.
  select count(*), string_agg(p.sku, ', ') into v_n, v_list
  from _lb p
  join _lb_ids i on i.sku = p.sku
  join public.menu_items mi on mi.id = i.id
  join _lb_insumos b on b.sku = p.botella_sku
  where p.tipo = 'caja'
    and (not coalesce(mi.is_inventory_tracked, false)
         or mi.inventory_item_id is not null
         or (select count(*) from public.recipes r where r.menu_item_id = i.id) <> 1
         or (select count(*) from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
              where r.menu_item_id = i.id) <> 1
         or not exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.inventory_item_id = b.item_id
                           and ri.quantity = p.unidades));
  if v_n > 0 then
    raise exception '% cajas sin su receta de N botellas (%). Revertido.', v_n, v_list;
  end if;

  select count(*), string_agg(mi.name, ', ') into v_n, v_list
  from public.menu_items mi
  where mi.business_id = v_business and mi.is_active
    and not exists (select 1 from _lb_ids i where i.id = mi.id);
  if v_n > 0 then
    raise exception 'Quedaron % productos activos fuera de la carga (%). Revertido.', v_n, v_list;
  end if;

  if (select inventory_mode from public.business_settings where business_id = v_business)
     not in ('basic', 'advanced') then
    raise exception 'inventory_mode no quedó en basic/advanced. Revertido.';
  end if;

  select count(*), string_agg(bc, ', ') into v_n, v_list
  from (select mi.barcode as bc from public.menu_items mi
        where mi.business_id = v_business and mi.is_active and nullif(btrim(mi.barcode), '') is not null
        group by mi.barcode having count(*) > 1) z;
  if v_n > 0 then
    raise exception 'Códigos de barras repetidos en productos activos (%). Revertido.', v_list;
  end if;

  if v_printer_id is not null and not exists (
       select 1 from public.print_area_printers x
       where x.area_id = v_area_id and x.printer_id = v_printer_id and x.enabled and x.prints_orders) then
    raise exception 'La impresora % no quedó imprimiendo comandas de Barra. Revertido.', v_impresora;
  end if;

  raise notice 'OK — % productos (% nuevos, % actualizados) · % insumos nuevos · % del menú viejo apagados · área % · bodega "%" · Commit.',
    v_total, v_nuevos, v_actualizados, v_insumos, v_apagados, v_area_code, v_wh_name;
end $$;

commit;

-- ============================================================================
-- REPORTE — todas las filas deben decir ✓
-- ============================================================================

with skus as (
  select unnest(string_to_array('__SKUS__', ',')) as sku
),
cajas as (
  select unnest(string_to_array('__SKUS_CAJA__', ',')) as sku
),
items as (
  select mi.* from public.menu_items mi
  join skus s on s.sku = mi.sku
  where mi.business_id = '__BUSINESS__'::uuid
),
itbis as (
  select t.* from public.taxes t
  where t.business_id = '__BUSINESS__'::uuid
    and t.name ilike '%itbis%' and t.rate = 18 and coalesce(t.is_active, true)
  limit 1
),
barra as (
  select a.* from public.print_areas a
  where a.business_id = '__BUSINESS__'::uuid and a.code in ('bar', 'barra')
  order by case a.code when 'bar' then 0 else 1 end limit 1
),
r(orden, concepto, encontrado, esperado, ok) as (
  select 1, 'Productos de la carga', (select count(*) from items)::text, '__N_TOTAL__',
         (select count(*) from items) = __N_TOTAL__
  union all
  select 2, 'Activos', (select count(*) filter (where is_active) from items)::text, '__N_TOTAL__',
         (select count(*) filter (where is_active) from items) = __N_TOTAL__
  union all
  select 3, 'Otros productos activos del negocio (menú viejo)',
         (select count(*) from public.menu_items mi
           where mi.business_id = '__BUSINESS__'::uuid and mi.is_active
             and mi.id not in (select id from items))::text, '0',
         (select count(*) from public.menu_items mi
           where mi.business_id = '__BUSINESS__'::uuid and mi.is_active
             and mi.id not in (select id from items)) = 0
  union all
  select 4, 'Con ITBIS incluido y SOLO el ITBIS 18%',
         (select count(*) from items i
           where i.tax_mode = 'inclusive'
             and exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id where x.item_id = i.id)
             and not exists (select 1 from public.menu_item_taxes x
                             where x.item_id = i.id and x.tax_id not in (select id from itbis)))::text,
         '__N_TOTAL__',
         (select count(*) from items i
           where i.tax_mode = 'inclusive'
             and exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id where x.item_id = i.id)
             and not exists (select 1 from public.menu_item_taxes x
                             where x.item_id = i.id and x.tax_id not in (select id from itbis))) = __N_TOTAL__
  union all
  select 5, 'Enlazados al menú de la caja',
         (select count(*) from items i where exists (select 1 from public.menu_item_links l where l.item_id = i.id))::text,
         '__N_TOTAL__',
         (select count(*) from items i where exists (select 1 from public.menu_item_links l where l.item_id = i.id)) = __N_TOTAL__
  union all
  select 6, 'En el área Barra (N:M y legacy)',
         (select count(*) from items i
           where i.print_area_code = (select code from barra)
             and exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = (select id from barra)))::text,
         '__N_TOTAL__',
         (select count(*) from items i
           where i.print_area_code = (select code from barra)
             and exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = (select id from barra))) = __N_TOTAL__
  union all
  select 7, 'Impresoras que imprimen comandas de Barra',
         coalesce((select string_agg(p.name, ', ') from public.print_area_printers x
                   join public.printers p on p.id = x.printer_id
                   where x.area_id = (select id from barra) and x.enabled and x.prints_orders), 'ninguna'),
         '__IMPRESORA_ESPERADA__',
         __IMPRESORA_OK__
  union all
  select 8, 'Botellas y sueltos con su insumo (1:1)',
         (select count(*) from items i
           where i.is_inventory_tracked and i.inventory_item_id is not null
             and i.sku not in (select sku from cajas))::text,
         '__N_INV__',
         (select count(*) from items i
           where i.is_inventory_tracked and i.inventory_item_id is not null
             and i.sku not in (select sku from cajas)) = __N_INV__
  union all
  select 9, 'Cajas que descuentan sus botellas (receta)',
         (select count(*) from items i
           where i.sku in (select sku from cajas) and i.is_inventory_tracked
             and exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.quantity > 1))::text,
         '__N_CAJAS__',
         (select count(*) from items i
           where i.sku in (select sku from cajas) and i.is_inventory_tracked
             and exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.quantity > 1)) = __N_CAJAS__
  union all
  select 10, 'Modo de inventario',
         (select inventory_mode from public.business_settings where business_id = '__BUSINESS__'::uuid),
         'basic o advanced',
         (select inventory_mode from public.business_settings where business_id = '__BUSINESS__'::uuid) in ('basic', 'advanced')
  union all
  select 11, 'Con código de barras',
         (select count(*) from items where nullif(btrim(barcode), '') is not null)::text, '__N_BARCODE__',
         (select count(*) from items where nullif(btrim(barcode), '') is not null) = __N_BARCODE__
  union all
  select 12, 'Códigos de barras repetidos (activos)',
         (select count(*) from (select barcode from public.menu_items
            where business_id = '__BUSINESS__'::uuid and is_active and nullif(btrim(barcode), '') is not null
            group by barcode having count(*) > 1) z)::text, '0',
         (select count(*) from (select barcode from public.menu_items
            where business_id = '__BUSINESS__'::uuid and is_active and nullif(btrim(barcode), '') is not null
            group by barcode having count(*) > 1) z) = 0
  union all
  select 13, 'Se pueden vender con existencia en 0 (allow_negative_sale)',
         (select count(*) from items where allow_negative_sale)::text, '__N_TOTAL__',
         (select count(*) from items where allow_negative_sale) = __N_TOTAL__
  union all
  select 14, 'ITBIS se cobra en venta rápida',
         coalesce((select case when apply_on_quick then 'sí' else 'NO' end from itbis), '—'), 'sí',
         coalesce((select apply_on_quick from itbis), false)
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;

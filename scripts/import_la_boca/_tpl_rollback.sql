-- ============================================================================
-- ROLLBACK de IMPORT_COMPLETO.sql — LA BOCA LICOR STORE
-- Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_rollback.sql (__GENERADO__).
-- ============================================================================
--
-- Deja el negocio como estaba antes de la carga:
--   * Borra los __N_TOTAL__ productos de la carga (por sku), sus recetas, sus
--     insumos y sus filas de existencia, y las categorías de la carga que
--     queden vacías.
--   * Vuelve a encender el menú viejo: todo producto apagado del negocio que
--     se creó ANTES que los de la carga.
--   * Quita la impresora de Barra que puso la carga y borra el área Barra si
--     ningún producto la usa.
--   * inventory_mode vuelve a 'none', como estaba en el diagnóstico del 18-nov.
--
-- ⚠ ABORTA SI YA SE VENDIÓ ALGO DE LA CARGA, o si un insumo ya tuvo
--   movimientos (venta, compra, ajuste, conteo): borrarlo rompería el
--   historial. En ese caso, corrige en la app en vez de deshacer.
-- ============================================================================

begin;

create temp table _lb_skus (sku text primary key) on commit drop;
insert into _lb_skus (sku)
select unnest(string_to_array('__SKUS__', ','));

do $$
declare
  v_business uuid := '__BUSINESS__';
  v_impresora text := __IMPRESORA_SQL__;
  v_desde    timestamptz;
  v_n        int;
  v_list     text;
  v_items    int;
  v_insumos  int;
  v_encendidos int;
  v_area_id  uuid;
begin
  create temp table _lb_ids on commit drop as
  select mi.id, mi.name, mi.created_at
  from public.menu_items mi join _lb_skus s on s.sku = mi.sku
  where mi.business_id = v_business;

  create temp table _lb_insumos on commit drop as
  select ii.id, ii.name
  from public.inventory_items ii join _lb_skus s on s.sku = ii.sku
  where ii.business_id = v_business;

  if not exists (select 1 from _lb_ids) then
    raise exception 'No hay productos de la carga en este negocio: nada que deshacer.';
  end if;

  -- 1) Nada vendido.
  select count(*), string_agg(i.name, ', ') into v_n, v_list
  from _lb_ids i
  where exists (select 1 from public.order_items oi where oi.product_id = i.id);
  if v_n > 0 then
    raise exception 'ABORTADO: % productos de la carga ya tienen ventas (%). Corrige en la app en vez de deshacer.', v_n, v_list;
  end if;

  -- 2) Ningún insumo con movimientos.
  select count(*), string_agg(s.name, ', ') into v_n, v_list
  from _lb_insumos s
  where exists (select 1 from public.inventory_movements m where m.item_id = s.id);
  if v_n > 0 then
    raise exception 'ABORTADO: % insumos ya tienen movimientos (%).', v_n, v_list;
  end if;

  -- 3) Ningún insumo usado por un producto o receta de fuera de la carga.
  select count(*), string_agg(s.name, ', ') into v_n, v_list
  from _lb_insumos s
  where exists (select 1 from public.menu_items mi
                where mi.inventory_item_id = s.id and mi.id not in (select id from _lb_ids))
     or exists (select 1 from public.recipe_ingredients ri
                join public.recipes r on r.id = ri.recipe_id
                where ri.inventory_item_id = s.id
                  and (r.menu_item_id is null or r.menu_item_id not in (select id from _lb_ids)));
  if v_n > 0 then
    raise exception 'ABORTADO: % insumos los usa otro producto o receta (%).', v_n, v_list;
  end if;

  -- El menú viejo = lo que se creó antes que la carga.
  select min(created_at) into v_desde from _lb_ids;

  -- 4) Borrar la carga.
  delete from public.recipe_ingredients ri
  using public.recipes r
  where ri.recipe_id = r.id and r.menu_item_id in (select id from _lb_ids);
  delete from public.recipes where menu_item_id in (select id from _lb_ids);
  delete from public.menu_item_taxes where item_id in (select id from _lb_ids);
  delete from public.menu_item_print_areas where menu_item_id in (select id from _lb_ids);
  delete from public.menu_item_links where item_id in (select id from _lb_ids);
  delete from public.menu_items where id in (select id from _lb_ids);
  get diagnostics v_items = row_count;

  delete from public.inventory_stock where item_id in (select id from _lb_insumos);
  delete from public.inventory_items where id in (select id from _lb_insumos);
  get diagnostics v_insumos = row_count;

  delete from public.categories c
  where c.business_id = v_business
    and lower(btrim(c.name)) in (select lower(x) from unnest(string_to_array('__CATEGORIAS_LISTA__', '|')) x)
    and not exists (select 1 from public.menu_items mi where mi.category_id = c.id);

  -- 5) Encender el menú viejo.
  update public.menu_items mi
  set is_active = true, updated_at = now()
  where mi.business_id = v_business and not mi.is_active and mi.created_at < v_desde;
  get diagnostics v_encendidos = row_count;

  -- 6) Barra: quitar la impresora de la carga; borrar el área si quedó sin productos.
  select id into v_area_id from public.print_areas
  where business_id = v_business and code = 'bar';
  if v_area_id is not null then
    if v_impresora is not null then
      delete from public.print_area_printers x
      using public.printers p
      where x.area_id = v_area_id and p.id = x.printer_id
        and lower(btrim(p.name)) = lower(btrim(v_impresora));
    end if;
    if not exists (select 1 from public.menu_item_print_areas where print_area_id = v_area_id)
       and not exists (select 1 from public.menu_items
                       where business_id = v_business and print_area_code = 'bar')
       and not exists (select 1 from public.print_area_printers where area_id = v_area_id) then
      delete from public.print_areas where id = v_area_id;
    end if;
  end if;

  -- 7) Inventario apagado, como antes.
  update public.business_settings set inventory_mode = 'none' where business_id = v_business;

  raise notice 'ROLLBACK OK — % productos y % insumos borrados · % productos del menú viejo encendidos.',
    v_items, v_insumos, v_encendidos;
end $$;

commit;

-- ============================================================================
-- ROLLBACK de IMPORT_COMPLETO.sql — tienda de bebidas
-- Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import_5e5b2fb6.py desde _tpl_rollback.sql.
-- ============================================================================
--
-- Borra los __N_TOTAL__ productos del reporte (emparejados por sku), sus insumos,
-- su existencia inicial y las categorías que queden vacías.
-- NO toca los productos e insumos que ya existían antes de la carga (EXISTENTES
-- en el .py, sacados del diagnóstico): esos quedan como la carga los dejó.
-- NO borra el menú ni la bodega, y NO regresa inventory_mode a 'none'.
--
-- ⚠ ABORTA SI YA SE VENDIÓ. order_items.product_id es ON DELETE RESTRICT: un
--   producto con ventas no se borra sin romper el histórico. Desactívalo.
-- ⚠ ABORTA si algún insumo ya tiene movimientos que no son la existencia
--   inicial de esta carga (venta, compra, ajuste, conteo) o si lo usa otro
--   producto.
-- ============================================================================

begin;

create temp table _p5e5_skus (sku text primary key) on commit drop;

insert into _p5e5_skus (sku)
select unnest(string_to_array(
  '__SKUS__', ','))
except
select unnest(string_to_array('__EXISTENTES__', ','));

do $$
declare
  v_business uuid := '__BUSINESS__';
  v_nota     text := 'Existencia inicial del reporte del sistema anterior (__FECHA_FUENTE__)';
  v_n        int;
  v_list     text;
  v_items    int;
  v_insumos  int;
begin
  create temp table _p5e5_ids on commit drop as
  select mi.id, mi.name
  from public.menu_items mi
  join _p5e5_skus s on s.sku = mi.sku
  where mi.business_id = v_business;

  create temp table _p5e5_insumos on commit drop as
  select ii.id, ii.name
  from public.inventory_items ii
  join _p5e5_skus s on s.sku = ii.sku
  where ii.business_id = v_business;

  -- 1) Nada vendido.
  select count(*), string_agg(i.name, ', ')
    into v_n, v_list
  from _p5e5_ids i
  where exists (select 1 from public.order_items oi where oi.product_id = i.id);

  if v_n > 0 then
    raise exception
      'ABORTADO: % productos ya tienen ventas (%). Borrarlos rompería el '
      'histórico. Desactívalos en vez de borrarlos.', v_n, v_list;
  end if;

  -- 2) Los insumos solo tienen la existencia inicial de esta carga.
  select count(distinct s.id), string_agg(distinct s.name, ', ')
    into v_n, v_list
  from _p5e5_insumos s
  join public.inventory_movements m on m.item_id = s.id
  where not (coalesce(m.reference_type, '') = 'initial_stock'
             and coalesce(m.notes, '') like v_nota || '%');

  if v_n > 0 then
    raise exception
      'ABORTADO: % insumos ya tienen movimientos además de la existencia '
      'inicial (%). Hay historia de inventario que se perdería.', v_n, v_list;
  end if;

  -- 3) Ningún producto fuera de la carga usa esos insumos.
  select string_agg(distinct s.name, ', ')
    into v_list
  from _p5e5_insumos s
  join public.menu_items mi on mi.inventory_item_id = s.id
  where mi.id not in (select id from _p5e5_ids);

  if v_list is not null then
    raise exception
      'ABORTADO: otros productos usan los insumos %. Quítaselos primero.', v_list;
  end if;

  -- 4) Productos, con sus vínculos.
  delete from public.menu_item_links       x using _p5e5_ids i where x.item_id      = i.id;
  delete from public.menu_item_print_areas x using _p5e5_ids i where x.menu_item_id = i.id;
  delete from public.menu_item_taxes       x using _p5e5_ids i where x.item_id      = i.id;
  delete from public.menu_items           mi using _p5e5_ids i where mi.id          = i.id;
  get diagnostics v_items = row_count;

  -- 5) Insumos, su existencia y su movimiento inicial.
  delete from public.inventory_stock     st using _p5e5_insumos s where st.item_id = s.id;
  delete from public.inventory_movements  m using _p5e5_insumos s
   where m.item_id = s.id
     and m.reference_type = 'initial_stock'
     and m.notes like v_nota || '%';
  delete from public.inventory_items     ii using _p5e5_insumos s where ii.id      = s.id;
  get diagnostics v_insumos = row_count;

  -- 6) Categorías de la carga, solo si quedaron vacías.
  delete from public.categories c
  where c.business_id = v_business
    and lower(btrim(c.name)) in (__CAT_NAMES_LOWER__)
    and not exists (select 1 from public.menu_items m where m.category_id = c.id);

  raise notice 'Rollback: % productos y % insumos borrados.', v_items, v_insumos;
end $$;

commit;

-- Verificación: lo que queda del negocio (si no tenía nada antes, todo en 0).
select
  (select count(*) from public.menu_items
     where business_id = '__BUSINESS__'::uuid) as productos,
  (select count(*) from public.inventory_items
     where business_id = '__BUSINESS__'::uuid) as insumos,
  (select count(*) from public.categories
     where business_id = '__BUSINESS__'::uuid) as categorias;

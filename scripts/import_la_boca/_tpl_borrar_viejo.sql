-- ============================================================================
-- BORRAR EL MENÚ VIEJO — LA BOCA LICOR STORE · Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_borrar_viejo.sql (__GENERADO__).
-- ============================================================================
--
-- IMPORT_COMPLETO.sql APAGÓ el menú viejo (is_active = false) pero no lo
-- borró, así que en la lista de productos salen dobles. Este script BORRA de
-- verdad los productos viejos:
--   * Todo producto APAGADO del negocio que no esté en la carga (sku de las
--     planillas): el menú viejo y los repetidos que una nueva corrida apagó.
--   * NO borra los que tienen ventas (el 911): se quedan apagados, para no
--     romper el historial ni los reportes.
--   * NO borra los que otra tabla usa con una FK que no permite borrar (combos,
--     modificadores de órdenes…). Se buscan en la base VIVA, no en el repo.
--   * Lo que cuelga en cascada (enlace al menú, impuestos, áreas, recetas) se va
--     con el producto.
--   * También borra los insumos que dejó una carga anterior (sku MA-…) y que
--     ya nadie usa: sin producto, sin receta y sin movimientos.
--
-- RESPALDO: antes de borrar copia los productos, sus enlaces al menú y sus
-- impuestos a respaldo.la_boca_menu_viejo_* (esquema que la API no expone).
-- Va en UNA transacción: si algo falla, no borra nada.
--
-- Después: volver a bajar el catálogo en cada caja.
--
-- ⚠ Después de esto, 99_rollback.sql ya no trae de vuelta el menú viejo (lo
--   borrado vive solo en el respaldo).
-- ============================================================================

begin;

create temp table _lb_skus (sku text primary key) on commit drop;
insert into _lb_skus (sku) select unnest(string_to_array('__SKUS__', ','));

create temp table _viejos (
  id     uuid primary key,
  name   text not null,
  motivo text            -- por qué NO se borra; null = se borra
);                       -- sin «on commit drop»: el reporte va después del commit

create temp table _insumos_sueltos (id uuid primary key, name text not null);

create schema if not exists respaldo;

do $$
declare
  v_business uuid := '__BUSINESS__';
  v_desde    timestamptz;
  r          record;
  v_n        int;
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on schema respaldo from anon, authenticated';
  end if;

  select min(mi.created_at) into v_desde
  from public.menu_items mi join _lb_skus s on s.sku = mi.sku
  where mi.business_id = v_business;
  if v_desde is null then
    raise exception 'No encuentro los productos de la carga en el negocio: corre antes IMPORT_COMPLETO.sql.';
  end if;

  insert into _viejos (id, name)
  select mi.id, mi.name
  from public.menu_items mi
  where mi.business_id = v_business
    and not mi.is_active
    and (mi.sku is null or mi.sku not in (select sku from _lb_skus));

  update _viejos v set motivo = 'tiene ventas'
  where exists (select 1 from public.order_items oi where oi.product_id = v.id);

  -- Toda FK hacia menu_items que NO borra en cascada ni deja en null.
  for r in
    select c.conrelid::regclass::text as tabla, a.attname as columna
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and c.confrelid = 'public.menu_items'::regclass
      and c.confdeltype in ('a', 'r')
      and array_length(c.conkey, 1) = 1
  loop
    execute format(
      'update _viejos v set motivo = coalesce(v.motivo || '' · '', '''') || %L
        where exists (select 1 from %s t where t.%I = v.id)',
      'lo usa ' || r.tabla, r.tabla, r.columna);
  end loop;

  -- Respaldo de lo que se borra.
  create table if not exists respaldo.la_boca_menu_viejo_items as
    select * from public.menu_items where false;
  create table if not exists respaldo.la_boca_menu_viejo_links as
    select * from public.menu_item_links where false;
  create table if not exists respaldo.la_boca_menu_viejo_taxes as
    select * from public.menu_item_taxes where false;

  insert into respaldo.la_boca_menu_viejo_items
  select mi.* from public.menu_items mi
  join _viejos v on v.id = mi.id and v.motivo is null
  where not exists (select 1 from respaldo.la_boca_menu_viejo_items x where x.id = mi.id);

  insert into respaldo.la_boca_menu_viejo_links
  select l.* from public.menu_item_links l
  join _viejos v on v.id = l.item_id and v.motivo is null;

  insert into respaldo.la_boca_menu_viejo_taxes
  select t.* from public.menu_item_taxes t
  join _viejos v on v.id = t.item_id and v.motivo is null;

  delete from public.menu_items mi
  using _viejos v
  where mi.id = v.id and v.motivo is null;
  get diagnostics v_n = row_count;

  -- Insumos que dejó una carga anterior (sku MA-…) y ya no usa nadie: sin
  -- producto, sin receta, sin movimientos ni otra tabla que los use.
  insert into _insumos_sueltos (id, name)
  select ii.id, ii.name
  from public.inventory_items ii
  where ii.business_id = v_business
    and ii.sku like 'MA-%'
    and ii.sku not in (select sku from _lb_skus)
    and not exists (select 1 from public.menu_items mi where mi.inventory_item_id = ii.id)
    and not exists (select 1 from public.recipe_ingredients ri where ri.inventory_item_id = ii.id)
    and not exists (select 1 from public.inventory_movements m where m.item_id = ii.id);

  for r in
    select c.conrelid::regclass::text as tabla, a.attname as columna
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and c.confrelid = 'public.inventory_items'::regclass
      and c.confdeltype in ('a', 'r')
      and array_length(c.conkey, 1) = 1
      and c.conrelid <> 'public.inventory_stock'::regclass
  loop
    execute format(
      'delete from _insumos_sueltos s where exists (select 1 from %s t where t.%I = s.id)',
      r.tabla, r.columna);
  end loop;

  create table if not exists respaldo.la_boca_menu_viejo_insumos as
    select * from public.inventory_items where false;
  insert into respaldo.la_boca_menu_viejo_insumos
  select ii.* from public.inventory_items ii join _insumos_sueltos s on s.id = ii.id
  where not exists (select 1 from respaldo.la_boca_menu_viejo_insumos x where x.id = ii.id);

  delete from public.inventory_stock st using _insumos_sueltos s where st.item_id = s.id and st.quantity = 0;
  delete from _insumos_sueltos s
  where exists (select 1 from public.inventory_stock st where st.item_id = s.id);
  delete from public.inventory_items ii using _insumos_sueltos s where ii.id = s.id;

  raise notice 'Borrados % productos del menú viejo y % insumos sueltos (respaldo en el esquema respaldo).',
    v_n, (select count(*) from _insumos_sueltos);
end $$;

commit;

-- ============================================================================
-- REPORTE (una sola tabla, la última: el SQL Editor solo muestra esa)
-- ============================================================================
select 1 as orden, 'Productos viejos borrados' as concepto,
       (select count(*) from _viejos where motivo is null)::text as detalle
union all
select 2, 'Viejos que se quedan apagados (no se pueden borrar)',
       coalesce((select count(*) || ': ' || string_agg(name || ' (' || motivo || ')', ', ')
                 from _viejos where motivo is not null having count(*) > 0), '0')
union all
select 3, 'Productos activos del negocio (deben ser los de la carga)',
       (select count(*) from public.menu_items
         where business_id = '__BUSINESS__'::uuid and is_active)::text
union all
select 4, 'Productos apagados que quedan en el negocio',
       (select count(*) from public.menu_items
         where business_id = '__BUSINESS__'::uuid and not is_active)::text
union all
select 5, 'Insumos sueltos de una carga anterior borrados',
       coalesce((select count(*) || ': ' || string_agg(name, ', ') from _insumos_sueltos having count(*) > 0), '0')
union all
select 6, 'Respaldo', 'respaldo.la_boca_menu_viejo_items · _links · _taxes ('
       || (select count(*) from respaldo.la_boca_menu_viejo_items) || ' productos)'
order by orden;

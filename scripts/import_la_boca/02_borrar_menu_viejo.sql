-- ============================================================================
-- BORRAR EL MENÚ VIEJO — LA BOCA LICOR STORE · Business 45f7b538-b511-4a43-a7f8-0a965e81e0c1
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_borrar_viejo.sql (18-11-2026).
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
insert into _lb_skus (sku) select unnest(string_to_array('370,79,MA-5F5AD7,42,350,2,96,97,37,358,309,109,MA-7A5C91,49,50,41,356,355,20,77,82,94,101,80,MA-625006,81,78,48,MA-C748E9,3,4,5,84,83,46,45,22,44,23,36,21,19,306,MA-042790,194,222,221,195,198,193,197,91,MA-967DEC,305,89,90,357,102,103,MA-16C5C6,92,98,106,88,MA-06CCAD,70,259,MA-481C62,MA-63CB9E,252,MA-B10E1C,257,255,256,258,254,253,251,211,209,MA-05A513,MA-79EA62,MA-C05D72,325,326,248,250,249,313,349,344,215,216,53,51,52,261,MA-7D90A6,260,262,183,182,181,180,212,247,246,245,69,MA-A25E5E,230,MA-E8AA24,MA-8E204C,MA-2094E6,MA-FF4E48,MA-529504,327,MA-49DC32,MA-D525A9,203,163,186,185,192,348,346,347,MA-2C1324,360,199,MA-66729B,169,214,162,170,164,173,174,171,323,219,218,328,361,MA-979FD6,MA-CC0AF9,316,57,58,59,61,60,28,63,38,32,33,161,17,64,25,24,62,MA-968958,18,13,16,65,MA-1F1155,226,225,224,223,178,177,176,14,187,66,67,56,40,35,43,210,12,345,330,MA-9B152D,MA-351B04,MA-55F9BC,MA-D50072,MA-9D5C76,263,15,304,303,54,26,MA-B20B8E,7,8,184,9,47,MA-6BCD05,30,29,MA-84C74B,MA-39A245,204,329,190,158,205,206,160,213,189,MA-E291BC,191,172,200,MA-BCBA5B,157,188,175,228,320,55,227,MA-61FCE6,342,39,31,MA-C70C50,165,292,156,341,MA-B11E85,27,340,202,201,243,244,168,11,MA-187381,343,6,MA-240361,302,265,MA-FC156B,MA-05FF11,229,331,333,332,362,354,351,363,352,353,217,207,208,105,85,86,87,99,95,113,75,73,122,117,116,118,131,108,125,133,110,127,130,MA-4D3B56,126,132,111,128,112,129,107,119,120,121,72,286,287,76,234,289,231,288,232,MA-BB6B3B,MA-2CA7B1,MA-364E7D,MA-61529D,233,301,115,114,315,365,366,367,368,241,242,238,240,239,237,236,235,154,311,MA-583252,155,337,MA-2A4E84,MA-D57EB6,71,141,68,148,336,339,MA-E3D869,338,153,151,152,149,150,145,MA-20F221,146,144,147,MA-19B459,278,266,277,307,267,268,136,140,MA-842634,MA-609584,MA-00FC62,137,139,138,334,142,143,1,124,74,MA-73AB2C,123,134,135,MA-1FF55D,264,MA-96CD28,274,321,MA-3A3B09,MA-439CC0,MA-65FA9C,MA-D2C71B,MA-959335,MA-7D7B5F,MA-2F98BD,MA-541BE5,MA-A64A60,MA-5D2B56,MA-48AFD0,MA-E0D372,MA-21E5B3,MA-7B330B,MA-F13D51,MA-5D553D,MA-B96ADD,MA-D4E4B2,MA-09A2AD,299,300,MA-B9DD9A,MA-E66D31,MA-520A3E,MA-128C22,MA-754306,293,MA-EF9C4D,298,314,369,296,297,MA-1960E6,324,295,310,294,317,318,319,283,282,284,MA-3724C1,276,275,359,279,MA-8F648A,280,281,MA-166548,MA-788DB6,MA-5D990D,MA-259153,364,285,269,270,271,272,290,273,312,MA-005D53,335,MA-847CAC,MA-F5D5B2,291,MA-1B4B6F,34,113-C12,1-C12,268-C12,236-C12,252-C12,257-C12,258-C12,251-C12,158-C12,205-C12,206-C12,160-C12,50-C12,82-C12,249-C12,313-C12,9-C12,164-C12,86-C12,115-C12,52-C12,180-C12,245-C12,238-C12,240-C12,237-C12,228-C12,227-C12,156-C12,201-C12,11-C12,56-C12,12-C12,57-C12,58-C12,59-C12,60-C12,63-C12,64-C12,65-C12,223-C12,14-C12,187-C12,66-C12,67-C12,79-C16,97-C16,77-C16,80-C16,83-C16,235-C20,278-C24,266-C24,277-C24,267-C24,331-C24,333-C24,332-C24,370-C24,253-C24,74-C24,2-C24,96-C24,358-C24,309-C24,109-C24,49-C24,81-C24,78-C24,3-C24,4-C24,5-C24,84-C24,46-C24,45-C24,22-C24,44-C24,23-C24,21-C24,286-C24,287-C24,154-C24,217-C24,306-C24,250-C24,185-C24,91-C24,234-C24,289-C24,231-C24,288-C24,232-C24,233-C24,305-C24,155-C24,141-C24,148-C24,142-C24,199-C24,162-C24,157-C24,89-C24,90-C24,105-C24,85-C24,357-C24,102-C24,103-C24,92-C24,106-C24,301-C24,114-C24,51-C24,246-C24,88-C24,315-C24,178-C24,177-C24,255-C6,256-C6,254-C6,248-C6,7-C6,8-C6,87-C6,247-C6,165-C6,62-C6,13-C6,68-C8,292-C8,MA-61FBE2,MA-A3BB95,MA-088449,MA-F2F381,MA-EBF3E5,MA-48AD8E,219-C12,241-C12,202-C12,243-C12,226-C12,225-C12,224-C12,204-C6,190-C6,209-C6,213-C6,203-C6,163-C6,200-C6,218-C6,242-C6,239-C6,244-C6,168-C6,210-C6,176-C6,269-C10,270-C10,271-C10,272-C10,273-C10,192-C10,136-C12,137-C12,139-C12,138-C12,124-C12,122-C12,123-C12,117-C12,118-C12,131-C12,125-C12,133-C12,127-C12,130-C12,126-C12,132-C12,128-C12,129-C12,121-C12,145-C12,146-C12,143-C12,144-C12,147-C12,135-C12,140-C20,99-C24,119-C24,153-C4,151-C4,152-C4,149-C4,150-C4,134-C4,MA-83077E,356-C6,355-C6,94-C6,101-C6,194-C6,221-C6,195-C6,198-C6,193-C6,197-C6,95-C6,98-C6,116-C6,108-C6,110-C6,111-C6,112-C6,107-C6,229-C6,120-C6', ','));

create temp table _viejos (
  id     uuid primary key,
  name   text not null,
  motivo text            -- por qué NO se borra; null = se borra
);                       -- sin «on commit drop»: el reporte va después del commit

create temp table _insumos_sueltos (id uuid primary key, name text not null);

create schema if not exists respaldo;

do $$
declare
  v_business uuid := '45f7b538-b511-4a43-a7f8-0a965e81e0c1';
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
         where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and is_active)::text
union all
select 4, 'Productos apagados que quedan en el negocio',
       (select count(*) from public.menu_items
         where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and not is_active)::text
union all
select 5, 'Insumos sueltos de una carga anterior borrados',
       coalesce((select count(*) || ': ' || string_agg(name, ', ') from _insumos_sueltos having count(*) > 0), '0')
union all
select 6, 'Respaldo', 'respaldo.la_boca_menu_viejo_items · _links · _taxes ('
       || (select count(*) from respaldo.la_boca_menu_viejo_items) || ' productos)'
order by orden;

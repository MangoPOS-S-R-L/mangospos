-- =============================================================================
-- LA PENDA EXPRESS · CONTEO DEL 02-NOV — PASO 1: PREPARAR
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- ESCRIBE SOLO la tabla del plan (`_penda_c0211_plan`). NO toca stock, NO
-- crea insumos. Arma dos cosas:
--
-- A) CIERRE TARDÍO (tipo 'cierre_tardio'). Los 4 conteos (PC-2026-000013..16)
--    se contaron y teclearon el 02-nov DURANTE LA VENTA, pero se cerraron el
--    04-nov ~10:35. Al cerrar, `fn_physical_count_complete` deja cada renglón
--    en «lo contado» contra el stock VIVO: lo que se movió entre el conteo y
--    el cierre (ventas de FoodShop/Cocina, compras del Principal) quedó
--    pisado. Corrección por renglón = lo movido DESPUÉS de teclearlo y ANTES
--    de cerrar (la venta de las 9:00 de algo contado a las 11:00 ya no estaba
--    en el anaquel; la de las 15:00, sí cuenta).
--
-- B) HOJAS EN PAPEL (tipo 'hoja'). «PRODUCTOS QUE NO ESTAN EN INVENTARIO» de
--    Junior y Alfonsina y de Winifer → almacén FoodShop. 19 ya existían (la
--    pistola del conteo no los encontró) y 5 son nuevos (se crean en el PASO 2
--    con costo 0, sin producto de venta: el producto se crea en la app cuando
--    tengan precio). Momento del conteo = último renglón tecleado de FoodShop
--    (PC-2026-000015). Delta = contado + lo movido en FoodShop después de ese
--    momento − existencia de hoy.
--    FUERA: los 2 sándwiches (se hacen cada día: lo del 02-nov ya no existe)
--    y el Trident potecito fresa (la hoja trae el código en la columna de la
--    cantidad: no hay cantidad).
--    Si un insumo de las hojas YA se contó en la app (PC-15), no se pisa:
--    queda como 'hoja_omitida'.
--
-- Al final: resumen. Detalle:
--   select * from public._penda_c0211_plan order by tipo, code, abs(valor) desc;
-- =============================================================================

do $$
declare
  v_biz uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_fs  record;
  v_n   int;
  v_txt text;
begin
  if to_regclass('public._penda_c0211_plan') is not null then
    raise exception 'Ya existe _penda_c0211_plan. Si NO se aplicó: drop table public._penda_c0211_plan; y correr de nuevo.';
  end if;

  if (select count(*) from public.physical_count_sessions
       where business_id = v_biz
         and code in ('PC-2026-000013', 'PC-2026-000014', 'PC-2026-000015', 'PC-2026-000016')
         and status = 'completed') <> 4 then
    raise exception 'Se esperaban los 4 conteos del 02-nov cerrados. No se tocó nada.';
  end if;

  select s.id as session_id, s.code, s.warehouse_id, w.name as almacen,
         max(l.updated_at) as contado_en
    into v_fs
    from public.physical_count_sessions s
    join public.warehouses w on w.id = s.warehouse_id
    join public.physical_count_lines l on l.session_id = s.id and l.counted_quantity is not null
   where s.business_id = v_biz and s.code = 'PC-2026-000015'
   group by s.id, s.code, s.warehouse_id, w.name;
  if v_fs.almacen is distinct from 'FoodShop' then
    raise exception 'PC-2026-000015 no es del almacén FoodShop (%). No se tocó nada.', v_fs.almacen;
  end if;

  create table public._penda_c0211_plan (
    tipo          text not null,
    session_id    uuid not null,
    code          text not null,
    warehouse_id  uuid not null,
    almacen       text not null,
    line_id       uuid,
    item_id       uuid,          -- null = insumo nuevo (lo crea el PASO 2)
    insumo        text not null,
    unit          text,
    barcode_nuevo text,
    fuente        text,
    contado       numeric,
    contado_en    timestamptz,
    completed_at  timestamptz,
    ventas        numeric not null default 0,
    compras       numeric not null default 0,
    traslados     numeric not null default 0,
    otros         numeric not null default 0,
    stock_antes   numeric,
    delta         numeric,       -- null = no se aplica (omitida)
    costo         numeric not null default 0,
    valor         numeric,
    nota          text,
    creado_en     timestamptz not null default now(),
    mov_id        uuid,
    aplicado_en   timestamptz
  );

  ---------------------------------------------------------------------------
  -- A) Cierre tardío
  ---------------------------------------------------------------------------
  insert into public._penda_c0211_plan (
    tipo, session_id, code, warehouse_id, almacen, line_id, item_id, insumo, unit,
    contado, contado_en, completed_at, ventas, compras, traslados, otros,
    delta, costo, valor)
  with l as materialized (
    select s.id as session_id, s.code, s.warehouse_id, w.name as almacen, s.completed_at,
           l.id as line_id, l.item_id, i.name as insumo, i.unit,
           l.counted_quantity as contado,
           least(l.updated_at, s.completed_at)          as contado_en,
           coalesce(nullif(l.unit_cost, 0), i.cost, 0)  as costo
      from public.physical_count_sessions s
      join public.warehouses w           on w.id = s.warehouse_id
      join public.physical_count_lines l on l.session_id = s.id
      join public.inventory_items i      on i.id = l.item_id
     where s.business_id = v_biz
       and s.code in ('PC-2026-000013', 'PC-2026-000014', 'PC-2026-000015', 'PC-2026-000016')
       and l.counted_quantity is not null
  ),
  mv as materialized (
    select l.line_id,
           sum(m.quantity) filter (where m.movement_type::text = 'sale')         as ventas,
           sum(m.quantity) filter (where m.movement_type::text = 'purchase')     as compras,
           sum(m.quantity) filter (where m.movement_type::text like 'transfer%') as traslados,
           sum(m.quantity) filter (where m.movement_type::text not in ('sale', 'purchase')
                                     and m.movement_type::text not like 'transfer%') as otros,
           sum(m.quantity)                                                        as neto
      from l
      join public.inventory_movements m
        on m.business_id  = v_biz
       and m.warehouse_id = l.warehouse_id
       and m.item_id      = l.item_id
       and m.created_at   > l.contado_en
       and m.created_at   < l.completed_at
       and coalesce(m.reference_type, '') <> 'physical_count'
     group by l.line_id
  )
  select 'cierre_tardio', l.session_id, l.code, l.warehouse_id, l.almacen, l.line_id,
         l.item_id, l.insumo, l.unit, l.contado, l.contado_en, l.completed_at,
         coalesce(mv.ventas, 0), coalesce(mv.compras, 0),
         coalesce(mv.traslados, 0), coalesce(mv.otros, 0),
         mv.neto, l.costo, round(mv.neto * l.costo, 2)
    from l
    join mv on mv.line_id = l.line_id
   where abs(mv.neto) >= 0.0001;

  ---------------------------------------------------------------------------
  -- B) Hojas en papel → FoodShop
  ---------------------------------------------------------------------------
  create temp table _hojas (fuente text, renglon int, item_id uuid, nombre_nuevo text,
                            barcode text, contado numeric) on commit drop;
  insert into _hojas values
    ('JUNIOR Y ALFONSINA',  1, '285c593d-e370-4fab-a96e-ae89038917b5', null, null,  6),  -- OCEAN SPRAY-GRANBERRY 64 FL
    ('JUNIOR Y ALFONSINA',  2, '49c5ec05-0cb6-426e-9413-1d980a96503f', null, null,  4),  -- AGUA PERRIER GRAND 750ML
    ('JUNIOR Y ALFONSINA',  3, '72c2500f-f416-42e2-9934-3e28c9427d39', null, null, 10),  -- S. ICE CAFFEINE STRAW BERRY CITRUS 16OZ
    ('JUNIOR Y ALFONSINA',  4, 'aa9d81da-67cf-4ba8-984d-665b581cdd54', null, null, 14),  -- CAFEINE ICE TROPICAL PUNCH
    ('JUNIOR Y ALFONSINA',  5, 'b41043dc-b617-495f-a806-cdc07fe2a5fb', null, null,  5),  -- S. ICE CAFFEINE WATERMELON LEMONADE
    ('JUNIOR Y ALFONSINA',  6, '6c844b90-1a98-42ba-8a92-583ca5069775', null, null,  3),  -- okis vainilla (OIKOS)
    ('JUNIOR Y ALFONSINA',  7, null, 'MORDISCO ORIGINAL',          '7506306417571',  3),
    ('JUNIOR Y ALFONSINA',  8, '75b5f9a1-ac93-436e-b750-77ecef6d08e6', null, null,  6),  -- BOLT RASPBERRY 60G
    ('JUNIOR Y ALFONSINA',  9, '1d43c971-c9c9-4525-b738-d0f126b0985e', null, null,  4),  -- BESTIE BAR MANZANA (Happytot apple)
    ('JUNIOR Y ALFONSINA', 10, 'fdb4dea7-a26c-4d32-81f7-1f33b0cc0abf', null, null,  1),  -- BESTIE BAR BANANA
    ('JUNIOR Y ALFONSINA', 11, '259adafb-2319-43ff-98a2-a7194ac67feb', null, null, 41),  -- GALLETA OREO FRESA VAINILLA
    ('JUNIOR Y ALFONSINA', 12, 'edd049fa-e89f-45e0-ad21-3d7d03152017', null, null,  7),  -- ALMENDRAS ENTERAS NATURAL 4OZ
    ('JUNIOR Y ALFONSINA', 13, '45febbc5-d541-43bc-819b-8e1cbdf93c65', null, null,  9),  -- SEMILLAS MARAÑON TOSTADO SALADO 4OZ
    ('JUNIOR Y ALFONSINA', 14, '3587ea09-d3d9-4f43-bfda-47f7b195c225', null, null, 11),  -- PISTACHO TOSTADO SALADO
    ('JUNIOR Y ALFONSINA', 15, '2637c3f5-b5fd-4ba8-9515-513266003fb8', null, null,  7),  -- MANI CON PASA
    ('JUNIOR Y ALFONSINA', 16, 'fc752c07-10a0-47f4-b89c-bb525497cdd6', null, null,  6),  -- NUECES Y UVAA SECAS MIXTAS
    ('JUNIOR Y ALFONSINA', 17, '46e6903b-952b-4573-8349-0a68d0c00649', null, null,  3),  -- NUECES MIXTAS & CHOC. 7OZ
    ('WINIFER',             1, '3118c199-ed20-4d62-83bc-896db1ecaefe', null, null, 30),  -- GALLETAS DE COCO MARTIN PEQUEÑA
    ('WINIFER',             2, '249b4513-f5f8-4797-ac66-5228acdcf044', null, null,  4),  -- GALLETAS JENGIBRE PEQUEÑA MARTIN
    ('WINIFER',             3, null, 'CERVEZA THE ONE 8OZ 237ML',  '7463172804068', 12),
    ('WINIFER',             4, 'f8160c37-10c3-4b1b-a4dd-a0dfcd5f2875', null, null,  5),  -- zibas chile toreado
    ('WINIFER',             5, null, 'CIGARRO AMERICO BIG FATHER', null,             5),
    ('WINIFER',             6, null, 'CIGARRO SAGA FACTORY 100%',  null,             7),
    ('WINIFER',             7, null, 'OMEPRAZOL 20MG',             '7460347609626', 37);

  -- Guardas: los 19 existentes son de La Penda; los 5 nuevos no existen ya.
  select count(*) into v_n
    from _hojas h join public.inventory_items i on i.id = h.item_id and i.business_id = v_biz
   where h.item_id is not null;
  if v_n <> (select count(*) from _hojas where item_id is not null) then
    raise exception 'Algún insumo de las hojas no existe en La Penda (% de %). No se tocó nada.',
      v_n, (select count(*) from _hojas where item_id is not null);
  end if;

  select string_agg(h.nombre_nuevo || ' = ' || i.name, '; ') into v_txt
    from _hojas h
    join public.inventory_items i
      on i.business_id = v_biz
     and (   upper(trim(i.name)) = upper(trim(h.nombre_nuevo))
          or (h.barcode is not null
              and ltrim(coalesce(i.barcode, ''), '0') = ltrim(h.barcode, '0')))
   where h.item_id is null;
  if v_txt is not null then
    raise exception 'Insumos «nuevos» que YA existen: %. No se tocó nada.', v_txt;
  end if;

  insert into public._penda_c0211_plan (
    tipo, session_id, code, warehouse_id, almacen, item_id, insumo, unit, barcode_nuevo,
    fuente, contado, contado_en, ventas, compras, traslados, otros,
    stock_antes, delta, costo, valor, nota)
  with mv as materialized (
    select m.item_id,
           sum(m.quantity) filter (where m.movement_type::text = 'sale')         as ventas,
           sum(m.quantity) filter (where m.movement_type::text = 'purchase')     as compras,
           sum(m.quantity) filter (where m.movement_type::text like 'transfer%') as traslados,
           sum(m.quantity) filter (where m.movement_type::text not in ('sale', 'purchase')
                                     and m.movement_type::text not like 'transfer%') as otros,
           sum(m.quantity)                                                        as neto
      from public.inventory_movements m
     where m.business_id  = v_biz
       and m.warehouse_id = v_fs.warehouse_id
       and m.item_id in (select item_id from _hojas where item_id is not null)
       and m.created_at   > v_fs.contado_en
     group by m.item_id
  ),
  ya as (
    select l.item_id, l.counted_quantity
      from public.physical_count_lines l
     where l.session_id = v_fs.session_id and l.counted_quantity is not null
  )
  select case when ya.item_id is not null then 'hoja_omitida' else 'hoja' end,
         v_fs.session_id, v_fs.code, v_fs.warehouse_id, v_fs.almacen,
         h.item_id, coalesce(i.name, h.nombre_nuevo), coalesce(i.unit, 'unidad'), h.barcode,
         h.fuente || ' #' || h.renglon, h.contado, v_fs.contado_en,
         coalesce(mv.ventas, 0), coalesce(mv.compras, 0),
         coalesce(mv.traslados, 0), coalesce(mv.otros, 0),
         coalesce(st.quantity, 0),
         case when ya.item_id is null
              then h.contado + coalesce(mv.neto, 0) - coalesce(st.quantity, 0) end,
         coalesce(i.cost, 0),
         case when ya.item_id is null
              then round((h.contado + coalesce(mv.neto, 0) - coalesce(st.quantity, 0))
                         * coalesce(i.cost, 0), 2) end,
         case when ya.item_id is not null
              then 'YA contado en la app: ' || ya.counted_quantity::text || ' (no se pisa)'
              when h.item_id is null then 'NUEVO: se crea con costo 0 y sin producto de venta'
         end
    from _hojas h
    left join public.inventory_items i on i.id = h.item_id
    left join public.inventory_stock st
           on st.item_id = h.item_id and st.warehouse_id = v_fs.warehouse_id
    left join mv on mv.item_id = h.item_id
    left join ya on ya.item_id = h.item_id;
end $$;

select tipo,
       code                                       as sesion,
       almacen,
       count(*)                                   as renglones,
       count(*) filter (where item_id is null)    as insumos_nuevos,
       round(-sum(ventas), 2)                     as uds_vendidas_despues_de_contar,
       round(sum(compras), 2)                     as uds_compradas_despues_de_contar,
       round(sum(delta), 2)                       as delta_uds,
       round(sum(valor), 2)                       as delta_rd
  from public._penda_c0211_plan
 group by tipo, code, almacen
 order by tipo, code;

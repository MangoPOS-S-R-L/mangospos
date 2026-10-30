-- ============================================================================
-- RIQA FOOD — CARGA DEL CATÁLOGO, FASE 2 (comida, bebidas y botellas)
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- Fuentes: productos.csv (183) y riqa_alimentos_botellas.csv (77) del sistema
-- anterior, 22-oct-2026. La fase 1 (IMPORT_COMPLETO.sql) cargó 41 tragos.
-- Este archivo lo arma build_fase2_24babbc7.py. No lo edites a mano.
-- ============================================================================
--
-- QUÉ CARGA
--@@RESUMEN@@
--   El código del sistema viejo (ART00001...) queda como SKU. Los 9 costos
--   que vienen en el CSV se cargan; el resto viene en 0 y no se toca.
--
-- PRECIOS (ITBIS 18% + LEY 10% INCLUIDOS)
--   tax_mode = 'inclusive': lo que dice la lista es lo que paga el cliente
--   (SHAWARMA CLASICO POLLO 537.60 = base 420 + ITBIS 75.60 + Ley 42).
--   48 precios con centavos de redondeo del sistema viejo van al entero:
--   499.99 → 500, 2300.01 → 2300, 50.05 → 50, 75.14 → 75...
--
-- NO SE CARGAN / CAMBIAN
--   * ART00200 PLATO PABELLON (riqa_alimentos_botellas.csv): repetido de
--     ART00036, al mismo precio.
--   * KIDS BURGER 2 UND traía ART00168, el código de GYRO MIXTO: va con
--     ART00168B.
--   * CERVEZA HEINEKEN (ART00074) es la HEINEKEN que el dueño ya creó: se
--     actualiza, conserva su nombre y toma el SKU. No se duplica.
--   * 57 nombres corregidos (CASAMIGOS, AÑEJO, AÑOS, TEQUEÑOS, CRANBERRY,
--     BACON CHEESEBURGER, 16 ONZ...). Ver catalogo_fase2_revision.csv.
--
-- CÓMO CORRERLO
--   Pega este archivo entero en el SQL Editor de Supabase y dale Run. Da
--   igual si la fase 1 ya corrió o no. La tabla que sale al final es el
--   reporte: todas las filas deben decir ✓.
--
-- TODO O NADA
--   Va en UNA transacción. Primero comprueba todo (negocio, ITBIS, Ley, menú,
--   áreas, choques con el catálogo actual) y después, antes del commit,
--   verifica los productos uno por uno. Si algo no cuadra lanza excepción y
--   REVIERTE ENTERO.
--
-- SE PUEDE RE-CORRER
--   Empareja por SKU (el código) o por nombre (el corregido, el del CSV o el
--   alias), sin mayúsculas ni tildes. El que ya existe se ACTUALIZA (precio,
--   categoría, impuestos, área y costo si el CSV lo trae) y el que falta se
--   INSERTA.
--
-- IMPUESTOS
--   menu_item_taxes es la ÚNICA fuente del impuesto por producto. Cada
--   producto queda con ITBIS 18% + Ley 10% y nada más. Aborta si la Ley tiene
--   is_service_fee = true o si la Ley por orden (service_fee_enabled) está
--   encendida: se cobraría DOBLE.
--
-- ÁREAS DE COMANDA (cómo las escoge)
--   * cocina apagada en Ajustes (kitchen_enabled = false): ninguna;
--   * COCINA: un área activa con code cocina / kitchen / kitchen_hot / comida
--     (o que se llame así); si no, reactiva una apagada, o CREA "Cocina"
--     (code `cocina`) SIN impresora;
--   * BAR: un área activa con code bar / barra (o que se llame así); si no,
--     reactiva una apagada, o CREA "Bar" (code `bar`) SIN impresora;
--   * nunca usa las áreas de sistema (cashier, fiscal, cash_close).
--   Escribe LOS DOS mecanismos: menu_item_print_areas (N:M) y el legacy
--   menu_items.print_area_code, que fn_add_item_from_menu copia al
--   order_item.
--
-- MENÚ
--   Se reusa el menú activo que hay; si no hay ninguno se crea "Menú
--   Principal"; si hay más de uno, ABORTA.
-- ============================================================================

begin;

-- Nombre normalizado: sin mayúsculas, sin tildes, sin espacios repetidos.
create or replace function pg_temp.norm(t text) returns text
language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(t), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
$f$;

-- ---------------------------------------------------------------------------
-- 0) La lista. Tablas temporales de la sesión: el reporte de abajo las usa.
-- ---------------------------------------------------------------------------

drop table if exists _rf_categorias;
create temp table _rf_categorias (
  name     text not null,
  posicion int  not null,
  area     text not null check (area in ('cocina', 'bar'))
);

insert into _rf_categorias (name, posicion, area) values
--@@CATEGORIAS@@
;

drop table if exists _rf_productos;
create temp table _rf_productos (
  code        text not null,
  name        text not null,
  nombre_csv  text not null,
  alias       text not null,
  categoria   text not null,
  price       numeric(12,2) not null,
  cost        numeric,
  posicion    int not null
);

insert into _rf_productos (code, name, nombre_csv, alias, categoria, price, cost, posicion) values
--@@PRODUCTOS@@
;

do $$
declare
  v_business  uuid := '24babbc7-5d00-4c99-85d5-203825f8e33c';
  v_esperados int;
  v_itbis_id  uuid;
  v_ley_id    uuid;
  v_kitchen   boolean;
  v_cocina_id   uuid;
  v_cocina_code text;
  v_bar_id      uuid;
  v_bar_code    text;
  v_menu_id   uuid;
  v_menus     int;
  v_n         int;
  v_list      text;
begin
  select count(*) into v_esperados from _rf_productos;

  -- =========================================================================
  -- 1) GUARDAS: se comprueba todo ANTES de escribir una sola fila.
  -- =========================================================================

  -- 1a) El negocio existe.
  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;

  -- 1b) La lista no trae un código ni un nombre dos veces, ni una categoría
  --     que no exista.
  select string_agg(n, ', ') into v_list
  from (select pg_temp.norm(name) as n from _rf_productos
        group by 1 having count(*) > 1
        union all
        select code from _rf_productos group by 1 having count(*) > 1) d;
  if v_list is not null then
    raise exception 'La lista trae códigos o nombres repetidos: %', v_list;
  end if;

  if exists (select 1 from _rf_productos p
             where not exists (select 1 from _rf_categorias c where c.name = p.categoria)) then
    raise exception 'Hay productos con una categoría que no está en _rf_categorias.';
  end if;

  -- 1c) Un ITBIS 18% activo, y uno solo, sin is_service_fee.
  select count(*) into v_n
  from public.taxes t
  where t.business_id = v_business
    and t.name ilike '%itbis%'
    and t.rate = 18
    and coalesce(t.is_active, true);

  if v_n <> 1 then
    select string_agg(format('%s %s%% (%s)', t.name, t.rate,
             case when coalesce(t.is_active, true) then 'activo' else 'INACTIVO' end),
           ', ')
      into v_list
    from public.taxes t
    where t.business_id = v_business;

    raise exception
      'Debe haber UN ITBIS 18%% activo y hay % (impuestos del negocio: %). '
      'Créalo o deja uno solo en la app (Ajustes → Impuestos) y vuelve a correr.',
      v_n, coalesce(v_list, 'ninguno');
  end if;

  select t.id into v_itbis_id
  from public.taxes t
  where t.business_id = v_business
    and t.name ilike '%itbis%'
    and t.rate = 18
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes
             where id = v_itbis_id and coalesce(is_service_fee, false)) then
    raise exception
      'El ITBIS tiene is_service_fee = true: la factura lo cobraría DOS veces.';
  end if;

  -- 1d) Una Ley 10% activa (cualquier impuesto del 10% que no sea ITBIS).
  select count(*), string_agg(t.name, ', ')
    into v_n, v_list
  from public.taxes t
  where t.business_id = v_business
    and t.rate = 10
    and t.name not ilike '%itbis%'
    and coalesce(t.is_active, true);

  if v_n <> 1 then
    raise exception
      'Debe haber UNA Ley 10%% activa y hay % (%). '
      'Créala o deja una sola en la app (Ajustes → Impuestos) y vuelve a correr.',
      v_n, coalesce(v_list, 'ninguna');
  end if;

  select t.id into v_ley_id
  from public.taxes t
  where t.business_id = v_business
    and t.rate = 10
    and t.name not ilike '%itbis%'
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes
             where id = v_ley_id and coalesce(is_service_fee, false)) then
    raise exception
      'La Ley tiene is_service_fee = true: vinculada al producto se factura DOBLE.';
  end if;

  if exists (select 1 from public.business_settings
             where business_id = v_business
               and coalesce(service_fee_enabled, false)) then
    raise exception
      'service_fee_enabled está en true: la Ley saldría por producto Y por orden.';
  end if;

  -- 1e) Emparejamiento con el catálogo actual: por SKU (código) o por nombre
  --     (el corregido, el del CSV o el alias). Cada renglón de la lista puede
  --     caer en UN producto como mucho, y cada producto en UN renglón.
  drop table if exists _rf_cand;
  create temp table _rf_cand on commit drop as
  select p.code, mi.id as item_id, mi.name as item_name,
         (btrim(coalesce(mi.sku, '')) = p.code) as por_sku,
         (pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv))
          or (p.alias <> '' and pg_temp.norm(mi.name) = pg_temp.norm(p.alias))) as por_nombre
  from _rf_productos p
  join public.menu_items mi
    on mi.business_id = v_business
   and (btrim(coalesce(mi.sku, '')) = p.code
        or pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv))
        or (p.alias <> '' and pg_temp.norm(mi.name) = pg_temp.norm(p.alias)));

  select string_agg(format('%s → %s', code, nombres), '; ') into v_list
  from (select code, string_agg(item_name, ' / ' order by item_name) as nombres
        from _rf_cand group by code having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos renglones caen en VARIOS productos del catálogo, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s ← %s', item_name, codes), '; ') into v_list
  from (select item_name, string_agg(code, ', ' order by code) as codes
        from _rf_cand group by item_id, item_name having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos productos del catálogo caen en VARIOS renglones de la lista: %', v_list;
  end if;

  -- Mismo SKU pero otro nombre: el código del sistema viejo ya se usó para
  -- otra cosa. No se pisa.
  select string_agg(format('%s (sku %s) vs lista "%s"', c.item_name, c.code, p.name), '; ')
    into v_list
  from _rf_cand c
  join _rf_productos p on p.code = c.code
  where c.por_sku and not c.por_nombre;
  if v_list is not null then
    raise exception
      'Estos productos tienen el SKU de la lista pero OTRO nombre, no los piso: %', v_list;
  end if;

  -- 1f) Menú: 0 se crea, 1 se reusa, más de 1 aborta.
  select count(*) into v_menus
  from public.menus
  where business_id = v_business and coalesce(is_active, true);

  if v_menus > 1 then
    select string_agg(name, ', ' order by created_at) into v_list
    from public.menus
    where business_id = v_business and coalesce(is_active, true);

    raise exception
      'El negocio tiene % menús activos (%). Dime a cuál van los productos.',
      v_menus, v_list;
  end if;

  -- 1g) Áreas de comanda (ver encabezado).
  select coalesce(bs.kitchen_enabled, true) into v_kitchen
  from public.business_settings bs
  where bs.business_id = v_business;
  v_kitchen := coalesce(v_kitchen, true);

  if v_kitchen then
    -- COCINA
    select a.id, a.code into v_cocina_id, v_cocina_code
    from public.print_areas a
    where a.business_id = v_business
      and a.is_active
      and (a.code in ('cocina', 'kitchen', 'kitchen_hot', 'comida')
           or pg_temp.norm(a.name) in ('cocina', 'kitchen', 'comida'))
    order by (a.code = 'cocina') desc, (a.code = 'kitchen') desc, a.created_at
    limit 1;

    if v_cocina_id is null then
      select a.id, a.code into v_cocina_id, v_cocina_code
      from public.print_areas a
      where a.business_id = v_business
        and (a.code in ('cocina', 'kitchen', 'kitchen_hot', 'comida')
             or pg_temp.norm(a.name) in ('cocina', 'kitchen', 'comida'))
      order by (a.code = 'cocina') desc, a.created_at
      limit 1;

      if v_cocina_id is not null then
        update public.print_areas set is_active = true where id = v_cocina_id;
      elsif exists (select 1 from public.print_areas
                    where business_id = v_business and code = 'cocina') then
        raise exception 'Ya hay un área con code "cocina" que no se reconoce. Revísala.';
      else
        v_cocina_id   := gen_random_uuid();
        v_cocina_code := 'cocina';
        insert into public.print_areas (id, business_id, name, code, is_active)
        values (v_cocina_id, v_business, 'Cocina', v_cocina_code, true);
      end if;
    end if;

    -- BAR
    select a.id, a.code into v_bar_id, v_bar_code
    from public.print_areas a
    where a.business_id = v_business
      and a.is_active
      and (a.code in ('bar', 'barra') or pg_temp.norm(a.name) in ('bar', 'barra'))
    order by (a.code = 'bar') desc, a.created_at
    limit 1;

    if v_bar_id is null then
      select a.id, a.code into v_bar_id, v_bar_code
      from public.print_areas a
      where a.business_id = v_business
        and (a.code in ('bar', 'barra') or pg_temp.norm(a.name) in ('bar', 'barra'))
      order by (a.code = 'bar') desc, a.created_at
      limit 1;

      if v_bar_id is not null then
        update public.print_areas set is_active = true where id = v_bar_id;
      elsif exists (select 1 from public.print_areas
                    where business_id = v_business and code = 'bar') then
        raise exception 'Ya hay un área con code "bar" que no se reconoce. Revísala.';
      else
        v_bar_id   := gen_random_uuid();
        v_bar_code := 'bar';
        insert into public.print_areas (id, business_id, name, code, is_active)
        values (v_bar_id, v_business, 'Bar', v_bar_code, true);
      end if;
    end if;

    if v_cocina_id = v_bar_id then
      raise exception 'La cocina y el bar cayeron en la MISMA área (%). Revísalas.', v_bar_code;
    end if;
  end if;

  -- =========================================================================
  -- 2) MENÚ
  -- =========================================================================

  select id into v_menu_id
  from public.menus
  where business_id = v_business and coalesce(is_active, true)
  order by created_at
  limit 1;

  if v_menu_id is null then
    v_menu_id := gen_random_uuid();
    insert into public.menus (id, business_id, name, is_active)
    values (v_menu_id, v_business, 'Menú Principal', true);
  end if;

  -- =========================================================================
  -- 3) CATEGORÍAS: crea las que falten; las que ya existen se respetan
  --    (nombre y posición), solo se reactivan.
  -- =========================================================================

  insert into public.categories (id, business_id, name, position, is_active)
  select gen_random_uuid(), v_business, c.name, c.posicion, true
  from _rf_categorias c
  where not exists (
    select 1 from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(c.name)
  );

  update public.categories x
  set is_active = true
  from _rf_categorias c
  where x.business_id = v_business
    and pg_temp.norm(x.name) = pg_temp.norm(c.name)
    and not x.is_active;

  -- =========================================================================
  -- 4) PRODUCTOS: actualiza los que ya existen, inserta los que faltan.
  --    print_area_code se escribe aquí mismo. El nombre del que ya existe se
  --    respeta, salvo que sea el del CSV con el error de tipeo. El costo
  --    solo se escribe si el CSV lo trae.
  -- =========================================================================

  drop table if exists _rf_dest;
  create temp table _rf_dest on commit drop as
  select p.code, cat.id as category_id, c.area,
         case c.area when 'cocina' then v_cocina_code else v_bar_code end as area_code,
         case c.area when 'cocina' then v_cocina_id   else v_bar_id   end as area_id
  from _rf_productos p
  join _rf_categorias c on c.name = p.categoria
  cross join lateral (
    select x.id from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(p.categoria)
    order by x.is_active desc, x.created_at
    limit 1
  ) cat;

  update public.menu_items mi
  set name            = case when pg_temp.norm(mi.name) = pg_temp.norm(p.nombre_csv)
                              and pg_temp.norm(p.nombre_csv) <> pg_temp.norm(p.name)
                             then p.name else mi.name end,
      sku             = p.code,
      price           = p.price,
      cost            = coalesce(p.cost, mi.cost),
      category_id     = d.category_id,
      tax_mode        = 'inclusive',
      is_active       = true,
      is_beverage     = (d.area = 'bar'),
      position        = p.posicion,
      print_area_code = d.area_code,
      updated_at      = now()
  from _rf_cand c
  join _rf_productos p on p.code = c.code
  join _rf_dest d on d.code = c.code
  where mi.id = c.item_id;

  insert into public.menu_items (
    id, business_id, category_id, name, sku, price, cost,
    tax_mode, is_active, is_beverage, position, print_area_code
  )
  select gen_random_uuid(), v_business, d.category_id, p.name, p.code, p.price, p.cost,
         'inclusive', true, (d.area = 'bar'), p.posicion, d.area_code
  from _rf_productos p
  join _rf_dest d on d.code = p.code
  where not exists (select 1 from _rf_cand c where c.code = p.code);

  drop table if exists _rf_ids;
  create temp table _rf_ids on commit drop as
  select mi.id, p.code
  from public.menu_items mi
  join _rf_productos p on p.code = btrim(mi.sku)
  where mi.business_id = v_business;

  -- =========================================================================
  -- 5) IMPUESTOS: ITBIS 18% + Ley 10%, nada más.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _rf_ids i
  where mit.item_id = i.id
    and mit.tax_id not in (v_itbis_id, v_ley_id);

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, t.id
  from _rf_ids i
  cross join (values (v_itbis_id), (v_ley_id)) t(id)
  where not exists (
    select 1 from public.menu_item_taxes x
    where x.item_id = i.id and x.tax_id = t.id
  );

  -- =========================================================================
  -- 6) ÁREA DE COMANDA (N:M). El legacy ya quedó escrito en el paso 4.
  --    Se borran asignaciones a otras áreas: si no, el producto saldría por
  --    DOS impresoras. Con cocina apagada no queda ninguna.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _rf_ids i
  join _rf_dest d on d.code = i.code
  where x.menu_item_id = i.id
    and x.print_area_id is distinct from d.area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, d.area_id
  from _rf_ids i
  join _rf_dest d on d.code = i.code
  where d.area_id is not null
    and not exists (
      select 1 from public.menu_item_print_areas x
      where x.menu_item_id = i.id and x.print_area_id = d.area_id
    );

  -- =========================================================================
  -- 7) ENLACE AL MENÚ: sin esto el producto no aparece en la caja.
  -- =========================================================================

  insert into public.menu_item_links (menu_id, item_id, position)
  select v_menu_id, i.id, p.posicion
  from _rf_ids i
  join _rf_productos p on p.code = i.code
  where not exists (
    select 1 from public.menu_item_links l
    where l.menu_id = v_menu_id and l.item_id = i.id
  );

  -- =========================================================================
  -- 8) VERIFICACIÓN DENTRO DE LA TRANSACCIÓN: cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _rf_productos p
  where (select count(*) from _rf_ids i
         join public.menu_items mi on mi.id = i.id
         where i.code = p.code and mi.is_active) <> 1;
  if v_n > 0 or (select count(*) from _rf_ids) <> v_esperados then
    raise exception '% productos de la lista no quedaron (o quedaron repetidos). Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  join public.menu_items mi on mi.id = i.id
  join _rf_productos p on p.code = i.code
  join _rf_dest d on d.code = i.code
  where mi.price <> p.price
     or (p.cost is not null and mi.cost is distinct from p.cost)
     or mi.tax_mode <> 'inclusive'
     or mi.category_id is distinct from d.category_id
     or mi.is_beverage <> (d.area = 'bar');
  if v_n > 0 then
    raise exception '% productos con precio, costo, impuesto o categoría incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  where not exists (select 1 from public.menu_item_taxes x
                    where x.item_id = i.id and x.tax_id = v_itbis_id)
     or not exists (select 1 from public.menu_item_taxes x
                    where x.item_id = i.id and x.tax_id = v_ley_id)
     or exists (select 1 from public.menu_item_taxes x
                where x.item_id = i.id and x.tax_id not in (v_itbis_id, v_ley_id));
  if v_n > 0 then
    raise exception '% productos sin el juego ITBIS + Ley exacto. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  join public.menu_items mi on mi.id = i.id
  join _rf_dest d on d.code = i.code
  where mi.print_area_code is distinct from d.area_code
     or (select count(*) from public.menu_item_print_areas x
         where x.menu_item_id = i.id) <> case when d.area_id is null then 0 else 1 end
     or (d.area_id is not null
         and not exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = d.area_id));
  if v_n > 0 then
    raise exception '% productos sin área de comanda o con legacy y N:M en desacuerdo. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  where not exists (select 1 from public.menu_item_links l
                    where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  raise notice 'OK: % productos (% ya existían), cocina=%, bar=%. Commit.',
    v_esperados, (select count(*) from _rf_cand),
    coalesce(v_cocina_code, 'ninguna (cocina apagada)'),
    coalesce(v_bar_code, 'ninguna (cocina apagada)');
end $$;

commit;

-- ============================================================================
-- REPORTE: todas las filas deben decir ✓
-- ============================================================================

with
biz as (
  select '24babbc7-5d00-4c99-85d5-203825f8e33c'::uuid as id
),
esperados as (
  select count(*)::int as n,
         count(*) filter (where cost is not null)::int as con_costo
  from _rf_productos
),
items as (
  select mi.*, p.price as precio_lista, p.cost as costo_lista, c.area
  from public.menu_items mi
  join biz on mi.business_id = biz.id
  join _rf_productos p on p.code = btrim(mi.sku)
  join _rf_categorias c on c.name = p.categoria
  where mi.is_active
),
itbis as (
  select t.* from public.taxes t, biz
  where t.business_id = biz.id
    and t.name ilike '%itbis%' and t.rate = 18 and coalesce(t.is_active, true)
  limit 1
),
ley as (
  select t.* from public.taxes t, biz
  where t.business_id = biz.id
    and t.rate = 10 and t.name not ilike '%itbis%' and coalesce(t.is_active, true)
  limit 1
),
juegos as (
  select i.id,
         coalesce((select string_agg(format('%s %s%%', t.name, t.rate), ' + '
                                     order by t.rate desc, t.name)
                   from public.menu_item_taxes x
                   join public.taxes t on t.id = x.tax_id
                   where x.item_id = i.id), 'SIN IMPUESTO') as juego
  from items i
),
ajustes as (
  select coalesce((s.j->>'kitchen_enabled')::boolean, true) as cocina_encendida,
         coalesce((s.j->>'service_fee_enabled')::boolean, false) as ley_por_orden
  from (select to_jsonb(bs) as j from public.business_settings bs, biz
        where bs.business_id = biz.id
        union all
        select '{}'::jsonb
        where not exists (select 1 from public.business_settings bs, biz
                          where bs.business_id = biz.id)) s
),
ruta as (
  select i.area, a.id as area_id, a.name, a.code
  from items i
  join public.menu_item_print_areas x on x.menu_item_id = i.id
  join public.print_areas a on a.id = x.print_area_id
),
r(orden, concepto, encontrado, esperado, ok) as (
  select 1, 'Productos de la lista (activos)',
         (select count(*) from items)::text, (select n from esperados)::text,
         (select count(*) from items) = (select n from esperados)
  union all
  select 2, 'Con precio distinto a la lista',
         (select count(*) from items where price <> precio_lista)::text, '0',
         (select count(*) from items where price <> precio_lista) = 0
  union all
  select 3, 'Con el costo del CSV',
         (select count(*) from items
          where costo_lista is not null and cost = costo_lista)::text,
         (select con_costo from esperados)::text,
         (select count(*) from items where costo_lista is not null and cost = costo_lista)
         = (select con_costo from esperados)
  union all
  select 4, 'Con impuestos incluidos (inclusive)',
         (select count(*) from items where tax_mode = 'inclusive')::text,
         (select n from esperados)::text,
         (select count(*) from items where tax_mode = 'inclusive') = (select n from esperados)
  union all
  select 5, 'Juego de impuestos',
         (select string_agg(format('%s (%s)', juego, n), ' · ')
          from (select juego, count(*) as n from juegos group by juego) g),
         'ITBIS 18% + Ley 10% en todos',
         (select count(*) from juegos j
          where exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id
                        where x.item_id = j.id)
            and exists (select 1 from public.menu_item_taxes x join ley t on t.id = x.tax_id
                        where x.item_id = j.id)
            and (select count(*) from public.menu_item_taxes x where x.item_id = j.id) = 2)
         = (select n from esperados)
  union all
  select 6, 'Ley 10% por orden (service_fee_enabled)',
         case when (select ley_por_orden from ajustes) then 'ENCENDIDA' else 'apagada' end,
         'apagada',
         not (select ley_por_orden from ajustes)
  union all
  select 7, 'Ejemplo: SHAWARMA CLASICO POLLO $537.60',
         (select format('base %s + ITBIS %s + Ley %s = %s',
                        round(i.price / 1.28, 2), round(i.price / 1.28 * 0.18, 2),
                        round(i.price / 1.28 * 0.10, 2), i.price)
          from items i where i.sku = 'ART00007'),
         'base 420.00 + ITBIS 75.60 + Ley 42.00 = 537.60',
         (select i.price = 537.60 from items i where i.sku = 'ART00007')
  union all
  select 8, 'Comida → área: ' || case
            when not (select cocina_encendida from ajustes) then 'ninguna (cocina apagada)'
            else coalesce((select string_agg(distinct name || ' (' || code || ')', ', ')
                           from ruta where area = 'cocina'), '—') end,
         (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
          join items i on i.id = x.menu_item_id where i.area = 'cocina')::text,
         case when (select cocina_encendida from ajustes)
              then (select count(*) from items where area = 'cocina')::text else '0' end,
         case when (select cocina_encendida from ajustes)
              then (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
                    join items i on i.id = x.menu_item_id where i.area = 'cocina')
                   = (select count(*) from items where area = 'cocina')
                   and (select count(distinct area_id) from ruta where area = 'cocina') = 1
              else not exists (select 1 from ruta) end
  union all
  select 9, 'Bebidas → área: ' || case
            when not (select cocina_encendida from ajustes) then 'ninguna (cocina apagada)'
            else coalesce((select string_agg(distinct name || ' (' || code || ')', ', ')
                           from ruta where area = 'bar'), '—') end,
         (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
          join items i on i.id = x.menu_item_id where i.area = 'bar')::text,
         case when (select cocina_encendida from ajustes)
              then (select count(*) from items where area = 'bar')::text else '0' end,
         case when (select cocina_encendida from ajustes)
              then (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
                    join items i on i.id = x.menu_item_id where i.area = 'bar')
                   = (select count(*) from items where area = 'bar')
                   and (select count(distinct area_id) from ruta where area = 'bar') = 1
              else not exists (select 1 from ruta) end
  union all
  select 10, 'Legacy print_area_code igual a la N:M',
         (select count(*) from items i
          where i.print_area_code is not distinct from (
            select a.code from public.menu_item_print_areas x
            join public.print_areas a on a.id = x.print_area_id
            where x.menu_item_id = i.id limit 1))::text, (select n from esperados)::text,
         (select count(*) from items i
          where i.print_area_code is not distinct from (
            select a.code from public.menu_item_print_areas x
            join public.print_areas a on a.id = x.print_area_id
            where x.menu_item_id = i.id limit 1)) = (select n from esperados)
  union all
  select 11, 'Enlazados al menú de la caja',
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))::text,
         (select n from esperados)::text,
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))
         = (select n from esperados)
  union all
  select 12, 'Impresoras en el área de la cocina',
         case when not (select cocina_encendida from ajustes) then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta where area = 'cocina'))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or (select count(*) from public.print_area_printers p
             where p.area_id in (select area_id from ruta where area = 'cocina')) > 0
  union all
  select 13, 'Impresoras en el área del bar',
         case when not (select cocina_encendida from ajustes) then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta where area = 'bar'))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or (select count(*) from public.print_area_printers p
             where p.area_id in (select area_id from ruta where area = 'bar')) > 0
  union all
  select 14, 'ITBIS en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from itbis), '—'),
         'sí / sí / sí / sí',
         coalesce((select apply_on_zone and apply_on_quick
                          and apply_on_takeout and apply_on_delivery from itbis), false)
  union all
  select 15, 'Ley en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from ley), '—'),
         'sí en mesa (lo demás lo decide el dueño)',
         coalesce((select apply_on_zone from ley), false)
  union all
  select 16, 'Categorías con productos de la lista',
         (select count(distinct category_id) from items)::text,
         (select count(*) from _rf_categorias)::text,
         (select count(distinct category_id) from items) = (select count(*) from _rf_categorias)
  union all
  select 17, 'HEINEKEN en el catálogo (sin duplicar)',
         (select count(*) from public.menu_items mi, biz
          where mi.business_id = biz.id
            and pg_temp.norm(mi.name) in ('heineken', 'cerveza heineken'))::text,
         '1',
         (select count(*) from public.menu_items mi, biz
          where mi.business_id = biz.id
            and pg_temp.norm(mi.name) in ('heineken', 'cerveza heineken')) = 1
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;

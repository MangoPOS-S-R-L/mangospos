-- ============================================================================
-- RIQA — CARGA DE BEBIDAS
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- Fuente: riqa_bebidas.csv del sistema anterior (22-oct-2026), 42 renglones.
-- Este archivo lo arma build_import_24babbc7.py. No lo edites a mano.
-- ============================================================================
--
-- QUÉ CARGA
--   41 tragos en la categoría BEBIDAS, todos al BAR. El código del sistema
--   viejo (ART00141...) queda como SKU. Los costos del CSV vienen en 0: no se
--   cargan, y el costo de un producto que ya exista no se toca.
--
-- PRECIOS (ITBIS 18% + LEY 10% INCLUIDOS)
--   tax_mode = 'inclusive': lo que dice la lista es lo que paga el cliente.
--   34 de los 41 precios son base × 1.28 exacto (APEROL 350 × 1.28 = 448.00),
--   o sea, el precio final con los dos impuestos.
--   * EL INDIO RIQA y ORGASMO RIQA 500.01 → 500.00; TEQUI MULE y TEQUILA
--     SUNRISE 379.99 → 380.00 (el sistema viejo redondeaba base × 1.28).
--   * ART00338 TEQUILA SUNRISE MIMOSA NO se carga: es un renglón repetido con
--     el 448 en la columna del costo. Se carga ART00340.
--
-- NOMBRES
--   10 errores de tipeo se corrigen: CAIPIRINHA, LONG ISLAND, MANHATTAN,
--   MARGARITA FROZEN (×3), OLD FASHIONED, PIÑA COLADA (×2), SPICY WATERMELON.
--
-- CÓMO CORRERLO
--   Corre antes 00_diagnostico.sql. Después pega este entero en el SQL
--   Editor de Supabase y dale Run. La tabla que sale al final es el reporte:
--   todas las filas deben decir ✓.
--
-- TODO O NADA
--   Va en UNA transacción. Primero comprueba todo (negocio, ITBIS, Ley, menú,
--   área, choques con el catálogo actual) y después, antes del commit,
--   verifica los 41 uno por uno. Si algo no cuadra lanza excepción y
--   REVIERTE ENTERO.
--
-- SE PUEDE RE-CORRER
--   Empareja por SKU (el código del CSV) o por nombre (el corregido o el del
--   CSV), sin mayúsculas ni tildes. El que ya existe se ACTUALIZA (precio,
--   categoría, impuestos, área) y el que falta se INSERTA.
--
-- IMPUESTOS
--   menu_item_taxes es la ÚNICA fuente del impuesto por producto: sin fila ahí
--   la factura sale con ITBIS 0.00. Cada producto queda con ITBIS 18% + Ley
--   10% y nada más. Aborta si la Ley tiene is_service_fee = true o si la Ley
--   por orden (service_fee_enabled) está encendida: se cobraría DOBLE.
--
-- ÁREA DE COMANDA (cómo la escoge)
--   * cocina apagada en Ajustes (kitchen_enabled = false): ninguna;
--   * BAR: un área activa con code bar / barra (o que se llame así); si no,
--     reactiva una apagada, o CREA "Bar" (code `bar`) SIN impresora;
--   * nunca usa las áreas de sistema (cashier, fiscal, cash_close).
--   Un área creada aquí sale ✗ en el reporte hasta que le vincules la
--   impresora en la app.
--   Escribe LOS DOS mecanismos: menu_item_print_areas (N:M) y el legacy
--   menu_items.print_area_code, que fn_add_item_from_menu copia al
--   order_item. Sin el legacy, un bache de red manda la comanda a otro lado.
--
-- MENÚ
--   La caja filtra los productos por menú (menu_item_links). Se reusa el menú
--   activo que hay; si no hay ninguno se crea "Menú Principal"; si hay más de
--   uno, ABORTA.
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

drop table if exists _rq_categorias;
create temp table _rq_categorias (
  name     text not null,
  posicion int  not null,
  area     text not null check (area = 'bar')
);

insert into _rq_categorias (name, posicion, area) values
  ('BEBIDAS', 30, 'bar')
;

drop table if exists _rq_productos;
create temp table _rq_productos (
  code        text not null,
  name        text not null,
  nombre_csv  text not null,
  categoria   text not null,
  price       numeric(12,2) not null,
  posicion    int not null
);

insert into _rq_productos (code, name, nombre_csv, categoria, price, posicion) values
  ('ART00141', 'APEROL', 'APEROL', 'BEBIDAS', 448.00, 1),
  ('ART00213', 'CAIPIRINHA', 'CAIPIRINA', 'BEBIDAS', 416.00, 2),
  ('ART00219', 'CAIPIROSKA', 'CAIPIROSKA', 'BEBIDAS', 422.40, 3),
  ('ART00218', 'COSMOPOLITAN', 'COSMOPOLITAN', 'BEBIDAS', 416.00, 4),
  ('ART00043', 'CUBA LIBRE', 'CUBA LIBRE', 'BEBIDAS', 300.80, 5),
  ('ART00220', 'DAIQUIRI', 'DAIQUIRI', 'BEBIDAS', 416.00, 6),
  ('ART00143', 'EL INDIO RIQA', 'EL INDIO RIQA', 'BEBIDAS', 500.00, 7),
  ('ART00294', 'ESPRESSO MARTINI', 'ESPRESSO MARTINI', 'BEBIDAS', 640.00, 8),
  ('ART00295', 'JAMAICA FRESH', 'JAMAICA FRESH', 'BEBIDAS', 512.00, 9),
  ('ART00225', 'LONG ISLAND', 'LOND ISLANG', 'BEBIDAS', 480.00, 10),
  ('ART00173', 'LYCHEE MARTINI', 'LYCHEE MARTINI', 'BEBIDAS', 550.40, 11),
  ('ART00223', 'MANHATTAN', 'MANHATAN', 'BEBIDAS', 512.00, 12),
  ('ART00029', 'MARGARITA CHINOLA', 'MARGARITA CHINOLA', 'BEBIDAS', 448.00, 13),
  ('ART00054', 'MARGARITA FRESA', 'MARGARITA FRESA', 'BEBIDAS', 448.00, 14),
  ('ART00202', 'MARGARITA FROZEN CHINOLA', 'MARGARITA FROZZEN CHINOLA', 'BEBIDAS', 473.60, 15),
  ('ART00055', 'MARGARITA FROZEN FRESA', 'MARGARITA FROZZEN FRESA', 'BEBIDAS', 473.60, 16),
  ('ART00052', 'MARGARITA FROZEN LIMON', 'MARGARITA FROZZEN LIMON', 'BEBIDAS', 473.60, 17),
  ('ART00046', 'MARGARITA LIMON', 'MARGARITA LIMON', 'BEBIDAS', 448.00, 18),
  ('ART00120', 'MARGARITA PREMIUM FRESA', 'MARGARITA PREMIUM FRESA', 'BEBIDAS', 850.00, 19),
  ('ART00053', 'MARGARITA PREMIUM LIMON', 'MARGARITA PREMIUM LIMON', 'BEBIDAS', 850.00, 20),
  ('ART00121', 'MARTINI', 'MARTINI', 'BEBIDAS', 460.80, 21),
  ('ART00221', 'MIMOSA', 'MIMOSA', 'BEBIDAS', 385.00, 22),
  ('ART00217', 'MOSCOW MULE', 'MOSCOW MULE', 'BEBIDAS', 499.20, 23),
  ('ART00222', 'NEGRONI', 'NEGRONI', 'BEBIDAS', 448.00, 24),
  ('ART00224', 'OLD FASHIONED', 'OLD FASHION', 'BEBIDAS', 403.20, 25),
  ('ART00115', 'ORGASMO RIQA', 'ORGASMO RIQA', 'BEBIDAS', 500.00, 26),
  ('ART00261', 'PIÑA COLADA CON ALCOHOL', 'PINA COLADA CON ALCOHOL', 'BEBIDAS', 416.00, 27),
  ('ART00146', 'PIÑA COLADA SIN ALCOHOL', 'PINA COLADA SIN ALCOHOL', 'BEBIDAS', 360.96, 28),
  ('ART00208', 'RIQA', 'RIQA', 'BEBIDAS', 448.00, 29),
  ('ART00134', 'RIQA PALOMA', 'RIQA PALOMA', 'BEBIDAS', 512.00, 30),
  ('ART00114', 'RIQA SOUR', 'RIQA SOUR', 'BEBIDAS', 537.60, 31),
  ('ART00161', 'RIQA TROPICAL', 'RIQA TROPICAL', 'BEBIDAS', 450.00, 32),
  ('ART00136', 'SANGRIA TINTA', 'SANGRIA TINTA', 'BEBIDAS', 403.20, 33),
  ('ART00129', 'SANTO LIBRE', 'SANTO LIBRE', 'BEBIDAS', 300.80, 34),
  ('ART00226', 'SEX ON THE BEACH', 'SEX ON THE BEACH', 'BEBIDAS', 450.00, 35),
  ('ART00210', 'SPICY WATERMELON', 'SPICY WATERMELOM', 'BEBIDAS', 448.00, 36),
  ('ART00214', 'TEQUI MULE', 'TEQUI MULE', 'BEBIDAS', 380.00, 37),
  ('ART00212', 'TEQUILA SUNRISE', 'TEQUILA SUNRISE', 'BEBIDAS', 380.00, 38),
  ('ART00340', 'TEQUILA SUNRISE MIMOSA', 'TEQUILA SUNRISE MIMOSA', 'BEBIDAS', 448.00, 39),
  ('ART00303', 'VODKA MARTINI', 'VODKA MARTINI', 'BEBIDAS', 512.00, 40),
  ('ART00293', 'WHISKEY SOUR', 'WHISKEY SOUR', 'BEBIDAS', 512.00, 41)
;

do $$
declare
  v_business  uuid := '24babbc7-5d00-4c99-85d5-203825f8e33c';
  v_esperados int;
  v_itbis_id  uuid;
  v_ley_id    uuid;
  v_kitchen   boolean;
  v_bar_id    uuid;
  v_bar_code  text;
  v_menu_id   uuid;
  v_menus     int;
  v_n         int;
  v_list      text;
begin
  select count(*) into v_esperados from _rq_productos;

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
  from (select pg_temp.norm(name) as n from _rq_productos
        group by 1 having count(*) > 1
        union all
        select code from _rq_productos group by 1 having count(*) > 1) d;
  if v_list is not null then
    raise exception 'La lista trae códigos o nombres repetidos: %', v_list;
  end if;

  if exists (select 1 from _rq_productos p
             where not exists (select 1 from _rq_categorias c where c.name = p.categoria)) then
    raise exception 'Hay productos con una categoría que no está en _rq_categorias.';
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

  -- 1e) Emparejamiento con el catálogo actual: por SKU (código del CSV) o por
  --     nombre (el corregido o el del CSV). Cada renglón de la lista puede
  --     caer en UN producto como mucho, y cada producto en UN renglón.
  drop table if exists _rq_cand;
  create temp table _rq_cand on commit drop as
  select p.code, mi.id as item_id, mi.name as item_name,
         (btrim(coalesce(mi.sku, '')) = p.code) as por_sku,
         (pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv))) as por_nombre
  from _rq_productos p
  join public.menu_items mi
    on mi.business_id = v_business
   and (btrim(coalesce(mi.sku, '')) = p.code
        or pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv)));

  select string_agg(format('%s → %s', code, nombres), '; ') into v_list
  from (select code, string_agg(item_name, ' / ' order by item_name) as nombres
        from _rq_cand group by code having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos renglones caen en VARIOS productos del catálogo, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s ← %s', item_name, codes), '; ') into v_list
  from (select item_name, string_agg(code, ', ' order by code) as codes
        from _rq_cand group by item_id, item_name having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos productos del catálogo caen en VARIOS renglones de la lista: %', v_list;
  end if;

  -- Mismo SKU pero otro nombre: el código del sistema viejo ya se usó para
  -- otra cosa. No se pisa.
  select string_agg(format('%s (sku %s) vs lista "%s"', c.item_name, c.code, p.name), '; ')
    into v_list
  from _rq_cand c
  join _rq_productos p on p.code = c.code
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

  -- 1g) Área del bar (ver encabezado).
  select coalesce(bs.kitchen_enabled, true) into v_kitchen
  from public.business_settings bs
  where bs.business_id = v_business;
  v_kitchen := coalesce(v_kitchen, true);

  if v_kitchen then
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
  -- 3) CATEGORÍA: se crea si falta; si ya existe se respeta (nombre y
  --    posición), solo se reactiva.
  -- =========================================================================

  insert into public.categories (id, business_id, name, position, is_active)
  select gen_random_uuid(), v_business, c.name, c.posicion, true
  from _rq_categorias c
  where not exists (
    select 1 from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(c.name)
  );

  update public.categories x
  set is_active = true
  from _rq_categorias c
  where x.business_id = v_business
    and pg_temp.norm(x.name) = pg_temp.norm(c.name)
    and not x.is_active;

  -- =========================================================================
  -- 4) PRODUCTOS: actualiza los que ya existen, inserta los que faltan.
  --    print_area_code se escribe aquí mismo. El nombre del que ya existe se
  --    respeta, salvo que sea el del CSV con el error de tipeo. El costo no
  --    se toca.
  -- =========================================================================

  drop table if exists _rq_dest;
  create temp table _rq_dest on commit drop as
  select p.code, cat.id as category_id, c.area,
         v_bar_code as area_code,
         v_bar_id   as area_id
  from _rq_productos p
  join _rq_categorias c on c.name = p.categoria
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
      category_id     = d.category_id,
      tax_mode        = 'inclusive',
      is_active       = true,
      is_beverage     = true,
      position        = p.posicion,
      print_area_code = d.area_code,
      updated_at      = now()
  from _rq_cand c
  join _rq_productos p on p.code = c.code
  join _rq_dest d on d.code = c.code
  where mi.id = c.item_id;

  insert into public.menu_items (
    id, business_id, category_id, name, sku, price,
    tax_mode, is_active, is_beverage, position, print_area_code
  )
  select gen_random_uuid(), v_business, d.category_id, p.name, p.code, p.price,
         'inclusive', true, true, p.posicion, d.area_code
  from _rq_productos p
  join _rq_dest d on d.code = p.code
  where not exists (select 1 from _rq_cand c where c.code = p.code);

  drop table if exists _rq_ids;
  create temp table _rq_ids on commit drop as
  select mi.id, p.code
  from public.menu_items mi
  join _rq_productos p on p.code = btrim(mi.sku)
  where mi.business_id = v_business;

  -- =========================================================================
  -- 5) IMPUESTOS: ITBIS 18% + Ley 10%, nada más.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _rq_ids i
  where mit.item_id = i.id
    and mit.tax_id not in (v_itbis_id, v_ley_id);

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, t.id
  from _rq_ids i
  cross join (values (v_itbis_id), (v_ley_id)) t(id)
  where not exists (
    select 1 from public.menu_item_taxes x
    where x.item_id = i.id and x.tax_id = t.id
  );

  -- =========================================================================
  -- 6) ÁREA DE COMANDA (N:M). El legacy ya quedó escrito en el paso 4.
  --    Se borran asignaciones a otras áreas: si no, el trago saldría por
  --    DOS impresoras. Con cocina apagada no queda ninguna.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _rq_ids i
  join _rq_dest d on d.code = i.code
  where x.menu_item_id = i.id
    and x.print_area_id is distinct from d.area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, d.area_id
  from _rq_ids i
  join _rq_dest d on d.code = i.code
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
  from _rq_ids i
  join _rq_productos p on p.code = i.code
  where not exists (
    select 1 from public.menu_item_links l
    where l.menu_id = v_menu_id and l.item_id = i.id
  );

  -- =========================================================================
  -- 8) VERIFICACIÓN DENTRO DE LA TRANSACCIÓN: cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _rq_productos p
  where (select count(*) from _rq_ids i
         join public.menu_items mi on mi.id = i.id
         where i.code = p.code and mi.is_active) <> 1;
  if v_n > 0 or (select count(*) from _rq_ids) <> v_esperados then
    raise exception '% productos de la lista no quedaron (o quedaron repetidos). Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rq_ids i
  join public.menu_items mi on mi.id = i.id
  join _rq_productos p on p.code = i.code
  join _rq_dest d on d.code = i.code
  where mi.price <> p.price
     or mi.tax_mode <> 'inclusive'
     or mi.category_id is distinct from d.category_id
     or not mi.is_beverage;
  if v_n > 0 then
    raise exception '% productos con precio, impuesto o categoría incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rq_ids i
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
  from _rq_ids i
  join public.menu_items mi on mi.id = i.id
  join _rq_dest d on d.code = i.code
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
  from _rq_ids i
  where not exists (select 1 from public.menu_item_links l
                    where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  raise notice 'OK: % productos (% ya existían), bar=%. Commit.',
    v_esperados, (select count(*) from _rq_cand),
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
  select count(*)::int as n from _rq_productos
),
items as (
  select mi.*, p.price as precio_lista
  from public.menu_items mi
  join biz on mi.business_id = biz.id
  join _rq_productos p on p.code = btrim(mi.sku)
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
  select a.id as area_id, a.name, a.code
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
  select 3, 'Con impuestos incluidos (inclusive)',
         (select count(*) from items where tax_mode = 'inclusive')::text,
         (select n from esperados)::text,
         (select count(*) from items where tax_mode = 'inclusive') = (select n from esperados)
  union all
  select 4, 'Juego de impuestos',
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
  select 5, 'Ley 10% por orden (service_fee_enabled)',
         case when (select ley_por_orden from ajustes) then 'ENCENDIDA' else 'apagada' end,
         'apagada',
         not (select ley_por_orden from ajustes)
  union all
  select 6, 'Ejemplo: APEROL $448',
         (select format('base %s + ITBIS %s + Ley %s = %s',
                        round(i.price / 1.28, 2), round(i.price / 1.28 * 0.18, 2),
                        round(i.price / 1.28 * 0.10, 2), i.price)
          from items i where i.sku = 'ART00141'),
         'base 350.00 + ITBIS 63.00 + Ley 35.00 = 448.00',
         (select i.price = 448 from items i where i.sku = 'ART00141')
  union all
  select 7, 'Bebidas → área: ' || case
            when not (select cocina_encendida from ajustes) then 'ninguna (cocina apagada)'
            else coalesce((select string_agg(distinct name || ' (' || code || ')', ', ')
                           from ruta), '—') end,
         (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
          join items i on i.id = x.menu_item_id)::text,
         case when (select cocina_encendida from ajustes)
              then (select n from esperados)::text else '0' end,
         case when (select cocina_encendida from ajustes)
              then (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
                    join items i on i.id = x.menu_item_id) = (select n from esperados)
                   and (select count(distinct area_id) from ruta) = 1
              else not exists (select 1 from ruta) end
  union all
  select 8, 'Legacy print_area_code igual a la N:M',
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
  select 9, 'Enlazados al menú de la caja',
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))::text,
         (select n from esperados)::text,
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))
         = (select n from esperados)
  union all
  select 10, 'Impresoras en el área del bar',
         case when not (select cocina_encendida from ajustes) then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or (select count(*) from public.print_area_printers p
             where p.area_id in (select area_id from ruta)) > 0
  union all
  select 11, 'ITBIS en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from itbis), '—'),
         'sí / sí / sí / sí',
         coalesce((select apply_on_zone and apply_on_quick
                          and apply_on_takeout and apply_on_delivery from itbis), false)
  union all
  select 12, 'Ley en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from ley), '—'),
         'sí en mesa (lo demás lo decide el dueño)',
         coalesce((select apply_on_zone from ley), false)
  union all
  select 13, 'Todos en la categoría ' || (select string_agg(name, ', ') from _rq_categorias),
         (select count(*) from items i
          join public.categories c on c.id = i.category_id
          where pg_temp.norm(c.name) in (select pg_temp.norm(name) from _rq_categorias))::text,
         (select n from esperados)::text,
         (select count(*) from items i
          join public.categories c on c.id = i.category_id
          where pg_temp.norm(c.name) in (select pg_temp.norm(name) from _rq_categorias))
         = (select n from esperados)
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;

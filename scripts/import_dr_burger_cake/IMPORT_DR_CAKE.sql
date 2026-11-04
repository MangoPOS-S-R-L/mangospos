-- ============================================================================
-- Dr. Cake — CARGA DEL MENÚ
-- Business f74d2f75-ae8f-4f63-bdd0-d9b5e287b626
--
-- Fuente: menu_dr_cake.csv (2026-10-31). Sin códigos ni costos.
-- Este archivo lo arma build.py (scripts/import_dr_burger_cake). No lo edites
-- a mano: cambia el catálogo .py y vuelve a correr build.py.
-- Plantilla: la de EL RINCÓN DE ADDA (import_8cb85c65, corrida en prod el
-- 16-oct con 19/19 ✓), con la Ley y el bar opcionales.
-- ============================================================================
--
-- QUÉ CARGA
--   116 productos en 8 categorías: 42 van a la COCINA y 74 al BAR.
--   4 grupos de modificadores, enlazados 4 veces.
--     Postres                 24  → bar
--     Porciones de bizcocho   20  → bar
--     Bañitos                  7  → bar
--     Salados                 19  → cocina
--     Picadera                18  → cocina
--     Mexican                  5  → cocina
--     Cafés                   13  → bar
--     Bebidas                 10  → bar
--   NO se cargan (la carta no trae precio): Jugos naturales, Cervezas Variadas.
--
-- PRECIOS (ITBIS 18% INCLUIDOS)
--   tax_mode = 'inclusive': lo que dice la carta es lo que paga el cliente.
--   Cookie Monster $600.00 = base 508.47 + ITBIS 91.53.
--
-- CÓMO CORRERLO
--   Corre antes 00_diagnostico.sql. Después pega este entero en el SQL
--   Editor de Supabase y dale Run. La tabla que sale al final es el reporte:
--   todas las filas deben decir ✓.
--
-- TODO O NADA
--   Va en UNA transacción. Primero comprueba todo (negocio, ITBIS, Ley,
--   menú, áreas, choques con el catálogo actual) y después, antes del
--   commit, verifica producto por producto. Si algo no cuadra lanza
--   excepción y REVIERTE ENTERO.
--
-- SE PUEDE RE-CORRER
--   Empareja por nombre (o por el nombre de la carta, cuando se corrigió),
--   sin mayúsculas ni tildes. El que ya existe se ACTUALIZA (precio,
--   descripción, categoría, impuestos, área, modificadores) y el que falta
--   se INSERTA.
--
-- IMPUESTOS
--   menu_item_taxes es la ÚNICA fuente del impuesto por producto: sin fila ahí
--   la factura sale con ITBIS 0.00. Cada producto queda con ITBIS 18%
--   y nada más. Con Ley, aborta si la Ley tiene is_service_fee = true o si la
--   Ley por orden (service_fee_enabled) está encendida: se cobraría DOBLE.
--
-- ÁREAS DE COMANDA (cómo las escoge)
--   * cocina apagada en Ajustes (kitchen_enabled = false): ninguna;
--   * COCINA: un área activa con code cocina / kitchen / kitchen_hot / comida
--     (o que se llame así); si no, reactiva una apagada, o CREA "Cocina"
--     (code `cocina`) SIN impresora;
--   * BAR (solo si la carta tiene algo para el bar): un área activa con code
--     bar / barra (o que se llame así); si no, reactiva una apagada, o CREA
--     "Bar" (code `bar`) SIN impresora;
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
-- 0) La carta. Tablas temporales de la sesión: el reporte de abajo las usa.
-- ---------------------------------------------------------------------------

drop table if exists _ra_categorias;
create temp table _ra_categorias (
  name     text not null,
  posicion int  not null,
  area     text not null check (area in ('cocina', 'bar')),
  bebida   boolean not null   -- menu_items.is_beverage (aparte del área)
);

insert into _ra_categorias (name, posicion, area, bebida) values
  ('Postres', 10, 'bar', false),
  ('Porciones de bizcocho', 11, 'bar', false),
  ('Bañitos', 12, 'bar', false),
  ('Salados', 13, 'cocina', false),
  ('Picadera', 14, 'cocina', false),
  ('Mexican', 15, 'cocina', false),
  ('Cafés', 30, 'bar', true),
  ('Bebidas', 31, 'bar', true)
;

drop table if exists _ra_productos;
create temp table _ra_productos (
  name        text not null,
  alias       text not null,
  categoria   text not null,
  price       numeric(12,2) not null,
  descripcion text,
  posicion    int not null
);

insert into _ra_productos (name, alias, categoria, price, descripcion, posicion) values
  ('Cookie Monster', 'Cookie Monster', 'Postres', 600.00, null, 1),
  ('Brownie a la moda', 'Brownie a la moda', 'Postres', 550.00, null, 2),
  ('4 leche tradicional', '4 leche tradicional', 'Postres', 350.00, null, 3),
  ('Tres Leche pistacho', 'Tres Leche pistacho', 'Postres', 375.00, null, 4),
  ('Tres Leche brownie', 'Tres Leche brownie', 'Postres', 375.00, null, 5),
  ('Vasito de Majarete', 'Vasito de Majarete', 'Postres', 200.00, null, 6),
  ('Pecan Pie', 'Pecan Pie', 'Postres', 450.00, null, 7),
  ('Flan de coco', 'Flan de coco', 'Postres', 425.00, null, 8),
  ('Flan de dulce de leche', 'Flan de dulce de leche', 'Postres', 350.00, null, 9),
  ('Pudín de pan de ciruela', 'Pudín de pan de ciruela', 'Postres', 350.00, null, 10),
  ('Pudín de pan de guayaba', 'Pudín de pan de guayaba', 'Postres', 350.00, null, 11),
  ('Pie de limón', 'Pie de limón', 'Postres', 350.00, null, 12),
  ('Cheesecake dulce de leche', 'Cheesecake dulce de leche', 'Postres', 375.00, null, 13),
  ('Cheesecake Oreo', 'Cheesecake Oreo', 'Postres', 400.00, null, 14),
  ('Cheesecake Vasco', 'Cheesecake Vasco', 'Postres', 350.00, null, 15),
  ('Topping adicional', 'Toppings adicionales (Nutella, dulce de leche, guayaba, fresa)', 'Postres', 75.00, null, 16),
  ('Cheesecake Vasco Pistacho', 'Cheesecake Vasco Pistacho', 'Postres', 500.00, null, 17),
  ('Cheesecake Guava Crumbl Limón', 'Cheesecake Guava Crumbl Limón', 'Postres', 425.00, null, 18),
  ('Samoas Cookies (10 unds)', 'Samoas Cookies (10 unds)', 'Postres', 550.00, null, 19),
  ('Muffin de zanahoria', 'Muffin de zanahoria', 'Postres', 250.00, null, 20),
  ('Cortado de dulce de leche (vasito)', 'Cortado de dulce de leche (vasito)', 'Postres', 275.00, null, 21),
  ('Cheesecake Vasco Dulce de leche', 'Cheesecake Vasco Dulce de leche', 'Postres', 425.00, null, 22),
  ('Mousse de chinola', 'Mousse de chinola', 'Postres', 425.00, null, 23),
  ('Tiramisú', 'Tiramisú', 'Postres', 470.00, null, 24),
  ('Dubai chocolate cake', 'Dubai chocolate cake', 'Porciones de bizcocho', 550.00, null, 1),
  ('Fifty fifty', 'Fifty fifty', 'Porciones de bizcocho', 400.00, null, 2),
  ('Caramel Crunch', 'Caramel Crunch', 'Porciones de bizcocho', 400.00, null, 3),
  ('Orange Cake', 'Orange Cake', 'Porciones de bizcocho', 425.00, null, 4),
  ('Morir Soñando', 'Morir Soñando', 'Porciones de bizcocho', 550.00, null, 5),
  ('Ciruela y Caramelo', 'Ciruela y Caramelo', 'Porciones de bizcocho', 425.00, null, 6),
  ('Ciruela Cortado', 'Ciruela Cortado', 'Porciones de bizcocho', 600.00, null, 7),
  ('Zanahoria y Piña', 'Zanahoria y Piña', 'Porciones de bizcocho', 525.00, null, 8),
  ('Chocolate lovers', 'Chocolate lovers', 'Porciones de bizcocho', 550.00, null, 9),
  ('Red Velvet', 'Red Velvet', 'Porciones de bizcocho', 550.00, null, 10),
  ('Mármol Cake', 'Mármol Cake', 'Porciones de bizcocho', 500.00, null, 11),
  ('Guava cortada', 'Guava cortada', 'Porciones de bizcocho', 600.00, null, 12),
  ('Guayaba y caramelo', 'Guayaba y caramelo', 'Porciones de bizcocho', 400.00, null, 13),
  ('Caramel pistacho', 'Caramel pistacho', 'Porciones de bizcocho', 550.00, null, 14),
  ('Mármol cake bañado en crema de chocolate blanco y oreo', 'Mármol cake bañado en crema de chocolate blanco y oreo', 'Porciones de bizcocho', 600.00, null, 15),
  ('Chocolate lovers extra caramelo', 'Chocolate lovers extra caramelo', 'Porciones de bizcocho', 600.00, null, 16),
  ('Chocolate Lovers bañado en crema de chocolate blanco y oreo', 'Chocolate Lovers bañado en crema de chocolate blanco y oreo', 'Porciones de bizcocho', 600.00, null, 17),
  ('Beso de ángel vainilla', 'Beso de ángel vainilla', 'Porciones de bizcocho', 550.00, null, 18),
  ('Beso de ángel pistacho', 'Beso de ángel pistacho', 'Porciones de bizcocho', 550.00, null, 19),
  ('White caramel cortado', 'White caramel cortado', 'Porciones de bizcocho', 600.00, null, 20),
  ('Blondies de guayaba (unidad)', 'Blondies de guayaba (unidad)', 'Bañitos', 65.00, null, 1),
  ('Blondies de guayaba (8 unidades)', 'Blondies de guayaba (8 unidades)', 'Bañitos', 500.00, null, 2),
  ('Cuadritos de Brownies (unidad)', 'Cuadritos de Brownies (unidad)', 'Bañitos', 65.00, null, 3),
  ('Cuadritos de Brownies (8 unidades)', 'Cuadritos de Brownies (8 unidades)', 'Bañitos', 500.00, null, 4),
  ('Matagallegos (unidad)', 'Matagallegos (unidad)', 'Bañitos', 100.00, null, 5),
  ('Matagallegos (6 unidades)', 'Matagallegos (6 unidades)', 'Bañitos', 600.00, null, 6),
  ('Mármol Brownie', 'Mármol Brownie', 'Bañitos', 200.00, null, 7),
  ('Sándwich de pierna', 'Sándwich de pierna', 'Salados', 650.00, null, 1),
  ('Sándwich pesto', 'Sándwich pesto', 'Salados', 350.00, null, 2),
  ('Sándwich Americano', 'Sándwich Americano', 'Salados', 350.00, null, 3),
  ('Chimi', 'Chimi', 'Salados', 325.00, null, 4),
  ('Chimi full', 'Chimi full', 'Salados', 500.00, null, 5),
  ('Wrap caesar', 'Wrap caesar', 'Salados', 600.00, null, 6),
  ('Wrap chipotle', 'Wrap chipotle', 'Salados', 600.00, null, 7),
  ('Burrito pollo, queso y bacon', 'Burrito pollo, queso y bacon', 'Salados', 550.00, null, 8),
  ('Burrito pierna, queso y bacon', 'Burrito pierna, queso y bacon', 'Salados', 550.00, null, 9),
  ('Burrito mixto', 'Burrito mixto', 'Salados', 550.00, null, 10),
  ('Dr. Club', 'Dr. Club', 'Salados', 625.00, null, 11),
  ('Sándwich pastrami', 'Sándwich pastrami', 'Salados', 550.00, null, 12),
  ('Sándwich de Olga', 'Sándwich de Olga', 'Salados', 575.00, null, 13),
  ('Quesadilla de Olga', 'Quesadilla de Olga', 'Salados', 550.00, null, 14),
  ('Tres golpes', 'Tres golpes', 'Salados', 400.00, null, 15),
  ('Egg & Avocado toast', 'Egg & Avocado toast', 'Salados', 465.00, null, 16),
  ('Dr Cake toast', 'Dr Cake toast', 'Salados', 475.00, null, 17),
  ('Chicken pesto sándwich', 'Chicken pesto sándwich', 'Salados', 550.00, null, 18),
  ('Chicken pesto wrap', 'Chicken pesto wrap', 'Salados', 600.00, null, 19),
  ('Pastelitos de Queso', 'Pastelitos de Queso', 'Picadera', 70.00, null, 1),
  ('Pastelitos de Pollo', 'Pastelitos de Pollo', 'Picadera', 70.00, null, 2),
  ('Pastelitos de Ricotta y espinaca', 'Pastelitos de Ricotta y espinaca', 'Picadera', 70.00, null, 3),
  ('Quipes de Res', 'Quipes de Res', 'Picadera', 100.00, null, 4),
  ('Quipes de Pollo', 'Quipes de Pollo', 'Picadera', 100.00, null, 5),
  ('Quipes de Queso', 'Quipes de Queso', 'Picadera', 100.00, null, 6),
  ('Croquetas Pulled Pork', 'Croquetas Pulled Pork', 'Picadera', 360.00, null, 7),
  ('Croquetas de pollo', 'Croquetas de pollo', 'Picadera', 317.80, null, 8),
  ('Pizzitas', 'Pizzitas', 'Picadera', 70.00, null, 9),
  ('Pizza ball', 'Pizza ball', 'Picadera', 90.00, null, 10),
  ('Flauta de pollo', 'Flauta de pollo', 'Picadera', 250.00, null, 11),
  ('Muffins de pollo', 'Muffins de pollo', 'Picadera', 200.00, null, 12),
  ('Empanada Pollo y crema de queso', 'Empanada Pollo y crema de queso', 'Picadera', 165.00, null, 13),
  ('Empanada Pizza', 'Empanada Pizza', 'Picadera', 165.00, null, 14),
  ('Empanada Dr Burger', 'Empanada Dr Burger', 'Picadera', 250.00, null, 15),
  ('Empanada Pizza Pepperoni', 'Empanada Pizza Pepperoni', 'Picadera', 165.00, null, 16),
  ('Empanada Tres Quesos', 'Empanada Tres Quesos', 'Picadera', 155.00, null, 17),
  ('Empanada Ricotta y Espinaca', 'Empanada Ricotta y Espinaca', 'Picadera', 160.00, null, 18),
  ('Flauta mexicana', 'Flauta mexicana', 'Mexican', 450.00, null, 1),
  ('Quesadilla con pollo y queso', 'Quesadilla con pollo y queso', 'Mexican', 450.00, null, 2),
  ('Chimichanga', 'Chimichanga', 'Mexican', 500.00, null, 3),
  ('Nachos', 'Nachos (pollo o pierna)', 'Mexican', 600.00, null, 4),
  ('Nachos mixtos', 'Nachos mixtos', 'Mexican', 650.00, null, 5),
  ('Americano', 'Americano', 'Cafés', 100.00, null, 1),
  ('Cortado', 'Cortado', 'Cafés', 125.00, null, 2),
  ('Dominicano', 'Dominicano', 'Cafés', 100.00, null, 3),
  ('Espresso', 'Espresso', 'Cafés', 90.00, null, 4),
  ('Doble Espresso', 'Doble Espresso', 'Cafés', 180.00, null, 5),
  ('Café de greca', 'Café de greca', 'Cafés', 250.00, null, 6),
  ('Cappuccino en taza', 'Cappuccino en taza', 'Cafés', 225.00, null, 7),
  ('Cappuccino americano', 'Cappuccino americano', 'Cafés', 325.00, null, 8),
  ('Cappuccino italiano', 'Cappuccino italiano', 'Cafés', 300.00, null, 9),
  ('Frappe caramelo', 'Frappe caramelo', 'Cafés', 325.00, null, 10),
  ('Frappe chocolate', 'Frappe chocolate', 'Cafés', 350.00, null, 11),
  ('Iced Latte', 'Iced Latte', 'Cafés', 300.00, null, 12),
  ('Matcha Latte', 'Matcha Latte (Frío o Caliente)', 'Cafés', 325.00, null, 13),
  ('Agua Fontina', 'Agua Fontina', 'Bebidas', 60.00, null, 1),
  ('Agua Perrier', 'Agua Perrier', 'Bebidas', 150.00, null, 2),
  ('Coca Cola', 'Coca Cola', 'Bebidas', 100.00, null, 3),
  ('Coca Cola zero', 'Coca Cola zero', 'Bebidas', 100.00, null, 4),
  ('Morisoñando de chinola', 'Morisoñando de chinola', 'Bebidas', 250.00, null, 5),
  ('Malteada', 'Malteadas (Oreo, Dulce de leche y Pistacho)', 'Bebidas', 400.00, null, 6),
  ('Mojito de Limón', 'Mojitos de Limón', 'Bebidas', 300.00, null, 7),
  ('Mojito de Coco', 'Mojitos de Coco', 'Bebidas', 350.00, null, 8),
  ('Mojito de Chinola', 'Mojitos de Chinola', 'Bebidas', 325.00, null, 9),
  ('Mojito de Coco passion', 'Mojitos de Coco passion', 'Bebidas', 350.00, null, 10)
;

drop table if exists _ra_grupos;
create temp table _ra_grupos (
  name  text not null,
  tipo  text not null check (tipo in ('uno', 'extra')),
  orden int  not null
);

insert into _ra_grupos (name, tipo, orden) values
  ('Sabor del topping', 'uno', 1),
  ('Proteína de los nachos', 'uno', 2),
  ('Frío o caliente', 'uno', 3),
  ('Sabor de la malteada', 'uno', 4)
;

drop table if exists _ra_opciones;
create temp table _ra_opciones (
  grupo text not null,
  name  text not null,
  delta numeric(12,2) not null,
  orden int  not null
);

insert into _ra_opciones (grupo, name, delta, orden) values
  ('Sabor del topping', 'Nutella', 0.00, 1),
  ('Sabor del topping', 'Dulce de leche', 0.00, 2),
  ('Sabor del topping', 'Guayaba', 0.00, 3),
  ('Sabor del topping', 'Fresa', 0.00, 4),
  ('Proteína de los nachos', 'Pollo', 0.00, 1),
  ('Proteína de los nachos', 'Pierna', 0.00, 2),
  ('Frío o caliente', 'Frío', 0.00, 1),
  ('Frío o caliente', 'Caliente', 0.00, 2),
  ('Sabor de la malteada', 'Oreo', 0.00, 1),
  ('Sabor de la malteada', 'Dulce de leche', 0.00, 2),
  ('Sabor de la malteada', 'Pistacho', 0.00, 3)
;

drop table if exists _ra_asig;
create temp table _ra_asig (
  producto text not null,
  grupo    text not null,
  orden    int  not null
);

insert into _ra_asig (producto, grupo, orden) values
  ('Topping adicional', 'Sabor del topping', 1),
  ('Nachos', 'Proteína de los nachos', 1),
  ('Matcha Latte', 'Frío o caliente', 1),
  ('Malteada', 'Sabor de la malteada', 1)
;

do $$
declare
  v_business  uuid := 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626';
  v_con_ley   boolean := false;
  v_need_bar  boolean := exists (select 1 from _ra_categorias where area = 'bar');
  v_esperados int;
  v_itbis_id  uuid;
  v_ley_id    uuid;
  v_kitchen   boolean;
  v_cocina_id   uuid;
  v_cocina_code text;
  v_bar_id      uuid;
  v_bar_code    text;
  v_menu_id   uuid;
  v_n         int;
  v_apagadas  int;
  v_list      text;
begin
  select count(*) into v_esperados from _ra_productos;

  -- =========================================================================
  -- 1) GUARDAS: se comprueba todo ANTES de escribir una sola fila.
  -- =========================================================================

  -- 1a) El negocio existe.
  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;

  -- 1b) La carta es coherente: nombres sin repetir (ni entre nombre y nombre
  --     impreso), categorías, grupos y opciones que existen en la lista.
  select string_agg(k, ', ') into v_list
  from (select k from (select pg_temp.norm(name) as k, name as dueno from _ra_productos
                       union
                       select pg_temp.norm(alias), name from _ra_productos) x
        group by k having count(distinct dueno) > 1) d;
  if v_list is not null then
    raise exception 'La carta trae nombres repetidos: %', v_list;
  end if;

  if exists (select 1 from _ra_productos p
             where not exists (select 1 from _ra_categorias c where c.name = p.categoria))
  or exists (select 1 from _ra_asig a
             where not exists (select 1 from _ra_grupos g where g.name = a.grupo)
                or not exists (select 1 from _ra_productos p where p.name = a.producto))
  or exists (select 1 from _ra_opciones o
             where not exists (select 1 from _ra_grupos g where g.name = o.grupo))
  or exists (select 1 from _ra_grupos g
             where not exists (select 1 from _ra_opciones o where o.grupo = g.name)) then
    raise exception 'La lista está incompleta (categoría, grupo u opción sin definir).';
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

  -- 1d) Con Ley: una Ley 10% activa (cualquier impuesto del 10% que no sea
  --     ITBIS). Sin Ley: no se mira; la Ley que tenga el negocio no se toca,
  --     pero estos productos no la llevan.
  if v_con_ley then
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
  end if;

  -- 1e) Emparejamiento con el catálogo actual: por nombre o por nombre
  --     impreso. Cada renglón de la carta puede caer en UN producto como
  --     mucho, y cada producto en UN renglón.
  drop table if exists _ra_cand;
  create temp table _ra_cand on commit drop as
  select p.name, mi.id as item_id, mi.name as item_name
  from _ra_productos p
  join public.menu_items mi
    on mi.business_id = v_business
   and pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.alias));

  select string_agg(format('%s → %s', name, nombres), '; ') into v_list
  from (select name, string_agg(item_name, ' / ' order by item_name) as nombres
        from _ra_cand group by name having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos renglones caen en VARIOS productos del catálogo, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s ← %s', item_name, nombres), '; ') into v_list
  from (select item_name, string_agg(name, ', ' order by name) as nombres
        from _ra_cand group by item_id, item_name having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos productos del catálogo caen en VARIOS renglones de la carta: %', v_list;
  end if;

  -- 1f) Grupos de modificadores: a lo sumo uno por nombre.
  select string_agg(format('%s (%s)', g.name, x.n), ', ') into v_list
  from _ra_grupos g
  cross join lateral (
    select count(*) as n from public.modifier_groups m
    where m.business_id = v_business and pg_temp.norm(m.name) = pg_temp.norm(g.name)
  ) x
  where x.n > 1;
  if v_list is not null then
    raise exception 'Hay grupos de modificadores repetidos, no sé cuál usar: %', v_list;
  end if;

  -- 1g) Menú: 0 se crea, 1 se reusa, más de 1 aborta.
  select count(*), string_agg(name, ', ' order by created_at) into v_n, v_list
  from public.menus
  where business_id = v_business and coalesce(is_active, true);

  if v_n > 1 then
    raise exception
      'El negocio tiene % menús activos (%). Dime a cuál van los productos.', v_n, v_list;
  end if;

  -- 1h) Áreas de comanda (ver encabezado).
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

    -- BAR (solo si la carta tiene categorías para el bar)
    if v_need_bar then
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
  from _ra_categorias c
  where not exists (
    select 1 from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(c.name)
  );

  update public.categories x
  set is_active = true
  from _ra_categorias c
  where x.business_id = v_business
    and pg_temp.norm(x.name) = pg_temp.norm(c.name)
    and not x.is_active;

  -- =========================================================================
  -- 4) PRODUCTOS: actualiza los que ya existen, inserta los que faltan.
  --    print_area_code se escribe aquí mismo. El que se encontró por el
  --    nombre impreso se renombra; el costo del que ya existe no se toca.
  -- =========================================================================

  drop table if exists _ra_dest;
  create temp table _ra_dest on commit drop as
  select p.name, cat.id as category_id, c.area, c.bebida,
         case c.area when 'cocina' then v_cocina_code else v_bar_code end as area_code,
         case c.area when 'cocina' then v_cocina_id   else v_bar_id   end as area_id
  from _ra_productos p
  join _ra_categorias c on c.name = p.categoria
  cross join lateral (
    select x.id from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(p.categoria)
    order by x.is_active desc, x.created_at
    limit 1
  ) cat;

  update public.menu_items mi
  set name            = case when pg_temp.norm(mi.name) = pg_temp.norm(p.name)
                             then mi.name else p.name end,
      price           = p.price,
      description     = p.descripcion,
      category_id     = d.category_id,
      tax_mode        = 'inclusive',
      is_active       = true,
      is_beverage     = d.bebida,
      position        = p.posicion,
      print_area_code = d.area_code,
      updated_at      = now()
  from _ra_cand c
  join _ra_productos p on p.name = c.name
  join _ra_dest d on d.name = c.name
  where mi.id = c.item_id;

  insert into public.menu_items (
    id, business_id, category_id, name, price, description,
    tax_mode, is_active, is_beverage, position, print_area_code
  )
  select gen_random_uuid(), v_business, d.category_id, p.name, p.price, p.descripcion,
         'inclusive', true, d.bebida, p.posicion, d.area_code
  from _ra_productos p
  join _ra_dest d on d.name = p.name
  where not exists (select 1 from _ra_cand c where c.name = p.name);

  drop table if exists _ra_ids;
  create temp table _ra_ids on commit drop as
  select mi.id, p.name
  from public.menu_items mi
  join _ra_productos p on pg_temp.norm(p.name) = pg_temp.norm(mi.name)
  where mi.business_id = v_business;

  -- =========================================================================
  -- 5) IMPUESTOS: ITBIS 18% (+ Ley 10% si va con Ley), nada más.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _ra_ids i
  where mit.item_id = i.id
    and mit.tax_id is distinct from v_itbis_id
    and (not v_con_ley or mit.tax_id is distinct from v_ley_id);

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, t.id
  from _ra_ids i
  cross join (values (v_itbis_id), (v_ley_id)) t(id)
  where t.id is not null
    and not exists (
    select 1 from public.menu_item_taxes x
    where x.item_id = i.id and x.tax_id = t.id
  );

  -- =========================================================================
  -- 6) ÁREA DE COMANDA (N:M). El legacy ya quedó escrito en el paso 4.
  --    Se borran asignaciones a otras áreas: si no, el producto saldría por
  --    DOS impresoras. Con cocina apagada no queda ninguna.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _ra_ids i
  join _ra_dest d on d.name = i.name
  where x.menu_item_id = i.id
    and x.print_area_id is distinct from d.area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, d.area_id
  from _ra_ids i
  join _ra_dest d on d.name = i.name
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
  from _ra_ids i
  join _ra_productos p on p.name = i.name
  where not exists (
    select 1 from public.menu_item_links l
    where l.menu_id = v_menu_id and l.item_id = i.id
  );

  -- =========================================================================
  -- 8) MODIFICADORES
  --    'uno'   → single, min = max = 1, obligatorio: la caja no deja agregar
  --              el producto sin escoger ("Debes completar: ...").
  --    'extra' → multiple, min 0, sin máximo (max 0), opcional.
  -- =========================================================================

  insert into public.modifier_groups (
    id, business_id, name, min_select, max_select, is_active,
    display_type, selection_mode, is_required, free_qty, max_qty_per_option, sort_order
  )
  select gen_random_uuid(), v_business, g.name,
         case g.tipo when 'uno' then 1 else 0 end,
         case g.tipo when 'uno' then 1 else 0 end,
         true,
         case g.tipo when 'uno' then 'single' else 'multiple' end,
         case g.tipo when 'uno' then 'modifier' else 'extra' end,
         (g.tipo = 'uno'), 0, 1,
         case g.tipo when 'uno' then 10 else 20 end
  from _ra_grupos g
  where not exists (select 1 from public.modifier_groups m
                    where m.business_id = v_business
                      and pg_temp.norm(m.name) = pg_temp.norm(g.name));

  update public.modifier_groups m
  set min_select   = case g.tipo when 'uno' then 1 else 0 end,
      max_select   = case g.tipo when 'uno' then 1 else 0 end,
      is_active    = true,
      display_type = case g.tipo when 'uno' then 'single' else 'multiple' end,
      is_required  = (g.tipo = 'uno')
  from _ra_grupos g
  where m.business_id = v_business
    and pg_temp.norm(m.name) = pg_temp.norm(g.name)
    and (m.min_select, m.max_select, m.is_active, m.display_type, m.is_required)
        is distinct from (case g.tipo when 'uno' then 1 else 0 end,
                          case g.tipo when 'uno' then 1 else 0 end,
                          true,
                          case g.tipo when 'uno' then 'single' else 'multiple' end,
                          (g.tipo = 'uno'));

  drop table if exists _ra_gids;
  create temp table _ra_gids on commit drop as
  select g.name, g.tipo, m.id
  from _ra_grupos g
  join public.modifier_groups m
    on m.business_id = v_business and pg_temp.norm(m.name) = pg_temp.norm(g.name);

  drop table if exists _ra_ops;
  create temp table _ra_ops on commit drop as
  select gi.id as group_id, o.name, o.delta, o.orden
  from _ra_opciones o
  join _ra_gids gi on gi.name = o.grupo;

  insert into public.modifiers (id, business_id, group_id, name, price_delta, is_active, sort_order)
  select gen_random_uuid(), v_business, o.group_id, o.name, o.delta, true, o.orden
  from _ra_ops o
  where not exists (select 1 from public.modifiers m
                    where m.group_id = o.group_id
                      and pg_temp.norm(m.name) = pg_temp.norm(o.name));

  update public.modifiers m
  set price_delta = o.delta, is_active = true, sort_order = o.orden
  from _ra_ops o
  where m.group_id = o.group_id and pg_temp.norm(m.name) = pg_temp.norm(o.name)
    and (m.price_delta, m.is_active, m.sort_order) is distinct from (o.delta, true, o.orden);

  -- Opciones de estos grupos que no están en la lista: se apagan (la lista
  -- manda). No se borran: pueden estar en ventas.
  update public.modifiers m
  set is_active = false
  from _ra_gids gi
  where m.group_id = gi.id
    and m.is_active
    and not exists (select 1 from _ra_ops o
                    where o.group_id = m.group_id
                      and pg_temp.norm(o.name) = pg_temp.norm(m.name));
  get diagnostics v_apagadas = row_count;

  drop table if exists _ra_asig_ids;
  create temp table _ra_asig_ids on commit drop as
  select i.id as item_id, gi.id as group_id, a.orden
  from _ra_asig a
  join _ra_ids i on i.name = a.producto
  join _ra_gids gi on gi.name = a.grupo;

  -- Un producto de la carta enlazado a un grupo de esta lista que ya no le
  -- toca: se desenlaza. Los grupos que no son de esta lista no se tocan.
  delete from public.menu_item_groups y
  using _ra_ids i, _ra_gids gi
  where y.menu_item_id = i.id
    and y.group_id = gi.id
    and not exists (select 1 from _ra_asig_ids a
                    where a.item_id = y.menu_item_id and a.group_id = y.group_id);

  insert into public.menu_item_groups (menu_item_id, group_id)
  select a.item_id, a.group_id
  from _ra_asig_ids a
  where not exists (select 1 from public.menu_item_groups y
                    where y.menu_item_id = a.item_id and y.group_id = a.group_id);

  -- Orden de los grupos dentro del producto (tipo de pasta antes que la
  -- proteína). La columna está en prod pero no en las migraciones del repo.
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'menu_item_groups'
               and column_name = 'position') then
    execute $q$
      update public.menu_item_groups y
      set position = a.orden
      from _ra_asig_ids a
      where y.menu_item_id = a.item_id and y.group_id = a.group_id
        and y.position is distinct from a.orden
    $q$;
  end if;

  -- =========================================================================
  -- 9) VERIFICACIÓN DENTRO DE LA TRANSACCIÓN: cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _ra_productos p
  where (select count(*) from _ra_ids i
         join public.menu_items mi on mi.id = i.id
         where i.name = p.name and mi.is_active) <> 1;
  if v_n > 0 or (select count(*) from _ra_ids) <> v_esperados then
    raise exception '% productos de la carta no quedaron (o quedaron repetidos). Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _ra_ids i
  join public.menu_items mi on mi.id = i.id
  join _ra_productos p on p.name = i.name
  join _ra_dest d on d.name = i.name
  where mi.price <> p.price
     or mi.description is distinct from p.descripcion
     or mi.tax_mode <> 'inclusive'
     or mi.category_id is distinct from d.category_id
     or mi.is_beverage <> d.bebida;
  if v_n > 0 then
    raise exception '% productos con precio, descripción, impuesto o categoría incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _ra_ids i
  where (select count(*) from public.menu_item_taxes x where x.item_id = i.id)
        <> case when v_con_ley then 2 else 1 end
     or not exists (select 1 from public.menu_item_taxes x
                    where x.item_id = i.id and x.tax_id = v_itbis_id)
     or (v_con_ley and not exists (select 1 from public.menu_item_taxes x
                                   where x.item_id = i.id and x.tax_id = v_ley_id));
  if v_n > 0 then
    raise exception '% productos sin el juego de impuestos exacto. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _ra_ids i
  join public.menu_items mi on mi.id = i.id
  join _ra_dest d on d.name = i.name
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
  from _ra_ids i
  where not exists (select 1 from public.menu_item_links l
                    where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _ra_gids gi
  join public.modifier_groups m on m.id = gi.id
  where (m.min_select, m.max_select, m.display_type, m.is_required, m.is_active)
        is distinct from (case gi.tipo when 'uno' then 1 else 0 end,
                          case gi.tipo when 'uno' then 1 else 0 end,
                          case gi.tipo when 'uno' then 'single' else 'multiple' end,
                          (gi.tipo = 'uno'), true)
     or (select count(*) from public.modifiers x
         where x.group_id = gi.id and x.is_active)
        <> (select count(*) from _ra_ops o where o.group_id = gi.id)
     or exists (select 1 from _ra_ops o
                where o.group_id = gi.id
                  and not exists (select 1 from public.modifiers x
                                  where x.group_id = gi.id and x.is_active
                                    and pg_temp.norm(x.name) = pg_temp.norm(o.name)
                                    and x.price_delta = o.delta));
  if v_n > 0 or (select count(*) from _ra_gids) <> (select count(*) from _ra_grupos) then
    raise exception '% grupos de modificadores mal armados. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _ra_ids i
  where (select count(*) from public.menu_item_groups y
         join _ra_gids gi on gi.id = y.group_id
         where y.menu_item_id = i.id)
        <> (select count(*) from _ra_asig a where a.producto = i.name);
  if v_n > 0 or (select count(*) from _ra_asig_ids) <> (select count(*) from _ra_asig) then
    raise exception '% productos con los modificadores equivocados. Revertido.', v_n;
  end if;

  raise notice 'OK: % productos (% ya existían), % grupos, % opciones apagadas, cocina=%, bar=%. Commit.',
    v_esperados, (select count(*) from _ra_cand), (select count(*) from _ra_gids), v_apagadas,
    coalesce(v_cocina_code, 'ninguna (cocina apagada)'),
    coalesce(v_bar_code, case when v_need_bar then 'ninguna (cocina apagada)'
                              else 'no hace falta' end);
end $$;

commit;

-- ============================================================================
-- REPORTE: todas las filas deben decir ✓
-- ============================================================================

with
biz as (
  select 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626'::uuid as id, false as con_ley
),
esperados as (
  select count(*)::int as n from _ra_productos
),
items as (
  select mi.*, p.name as renglon, p.price as precio_lista, c.area
  from public.menu_items mi
  join biz on mi.business_id = biz.id
  join _ra_productos p on pg_temp.norm(p.name) = pg_temp.norm(mi.name)
  join _ra_categorias c on c.name = p.categoria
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
grupos as (
  select g.name, g.tipo, m.id, m.min_select, m.max_select, m.display_type, m.is_required,
         (select count(*) from public.modifiers x where x.group_id = m.id and x.is_active) as opciones,
         (select count(*) from _ra_opciones o where o.grupo = g.name) as opciones_lista
  from _ra_grupos g
  join public.modifier_groups m
    on m.business_id = (select id from biz) and pg_temp.norm(m.name) = pg_temp.norm(g.name)
),
enlaces as (
  select i.renglon, gr.name as grupo
  from items i
  join public.menu_item_groups y on y.menu_item_id = i.id
  join grupos gr on gr.id = y.group_id
),
r(orden, concepto, encontrado, esperado, ok) as (
  select 1, 'Negocio',
         coalesce((select business_name from public.businesses, biz
                   where businesses.id = biz.id), 'NO EXISTE'),
         'existe',
         exists (select 1 from public.businesses, biz where businesses.id = biz.id)
  union all
  select 2, 'Productos de la carta (activos)',
         (select count(*) from items)::text, (select n from esperados)::text,
         (select count(*) from items) = (select n from esperados)
  union all
  select 3, 'Con precio distinto a la carta',
         (select count(*) from items where price <> precio_lista)::text, '0',
         (select count(*) from items where price <> precio_lista) = 0
  union all
  select 4, 'Con impuestos incluidos (inclusive)',
         (select count(*) from items where tax_mode = 'inclusive')::text,
         (select n from esperados)::text,
         (select count(*) from items where tax_mode = 'inclusive') = (select n from esperados)
  union all
  select 5, 'Juego de impuestos',
         (select string_agg(format('%s (%s)', juego, n), ' · ')
          from (select juego, count(*) as n from juegos group by juego) g),
         'ITBIS 18% en todos',
         (select count(*) from juegos j
          where exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id
                        where x.item_id = j.id)
            and (not (select con_ley from biz)
                 or exists (select 1 from public.menu_item_taxes x join ley t on t.id = x.tax_id
                            where x.item_id = j.id))
            and (select count(*) from public.menu_item_taxes x where x.item_id = j.id)
                = case when (select con_ley from biz) then 2 else 1 end)
         = (select n from esperados)
  union all
  select 6, 'Ley 10% por orden (service_fee_enabled)',
         case when (select ley_por_orden from ajustes) then 'ENCENDIDA' else 'apagada' end,
         case when (select con_ley from biz) then 'apagada' else 'no aplica' end,
         not (select con_ley from biz) or not (select ley_por_orden from ajustes)
  union all
  select 7, 'Ejemplo: Cookie Monster',
         (select case when b.con_ley
                      then format('base %s + ITBIS %s + Ley %s = %s',
                                  round(i.price / 1.28, 2), round(i.price / 1.28 * 0.18, 2),
                                  round(i.price / 1.28 * 0.10, 2), i.price)
                      else format('base %s + ITBIS %s = %s',
                                  round(i.price / 1.18, 2), round(i.price / 1.18 * 0.18, 2),
                                  i.price) end
          from items i, biz b where i.renglon = 'Cookie Monster'),
         'base 508.47 + ITBIS 91.53 = 600.00',
         coalesce((select i.price = 600.00 from items i
                   where i.renglon = 'Cookie Monster'), false)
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
  select 9, 'Bar → área: ' || case
            when not exists (select 1 from _ra_categorias where area = 'bar') then 'no hace falta'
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
                   and (select count(distinct area_id) from ruta where area = 'bar')
                       = case when exists (select 1 from items where area = 'bar') then 1 else 0 end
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
         case when not (select cocina_encendida from ajustes)
                or not exists (select 1 from items where area = 'bar') then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta where area = 'bar'))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or not exists (select 1 from items where area = 'bar')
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
         case when (select con_ley from biz) then 'sí en mesa (lo demás lo decide el dueño)'
              else 'no aplica (carga sin Ley)' end,
         not (select con_ley from biz) or coalesce((select apply_on_zone from ley), false)
  union all
  select 16, 'Categorías con productos de la carta',
         (select count(distinct category_id) from items)::text,
         (select count(*) from _ra_categorias)::text,
         (select count(distinct category_id) from items) = (select count(*) from _ra_categorias)
  union all
  select 17, 'Grupos de modificadores bien armados',
         (select count(*) from grupos
          where (min_select, max_select, display_type, is_required)
                = (case tipo when 'uno' then 1 else 0 end, case tipo when 'uno' then 1 else 0 end,
                   case tipo when 'uno' then 'single' else 'multiple' end, (tipo = 'uno'))
            and opciones = opciones_lista)::text,
         (select count(*) from _ra_grupos)::text,
         (select count(*) from grupos
          where (min_select, max_select, display_type, is_required)
                = (case tipo when 'uno' then 1 else 0 end, case tipo when 'uno' then 1 else 0 end,
                   case tipo when 'uno' then 'single' else 'multiple' end, (tipo = 'uno'))
            and opciones = opciones_lista) = (select count(*) from _ra_grupos)
  union all
  select 18, 'Productos enlazados a sus modificadores',
         (select count(*) from enlaces e
          where exists (select 1 from _ra_asig a
                        where a.producto = e.renglon and a.grupo = e.grupo))::text
           || ' (de más: ' || (select count(*) from enlaces e
                               where not exists (select 1 from _ra_asig a
                                                 where a.producto = e.renglon
                                                   and a.grupo = e.grupo)) || ')',
         (select count(*) from _ra_asig)::text || ' (de más: 0)',
         (select count(*) from enlaces) = (select count(*) from _ra_asig)
         and not exists (select 1 from enlaces e
                         where not exists (select 1 from _ra_asig a
                                           where a.producto = e.renglon and a.grupo = e.grupo))
  union all
  select 19, 'Ejemplo: Malteada Oreo',
         (select format('%s + %s = %s', i.price, m.price_delta, i.price + m.price_delta)
          from items i
          join public.menu_item_groups y on y.menu_item_id = i.id
          join public.modifiers m on m.group_id = y.group_id and m.is_active
          where i.renglon = 'Malteada' and m.name = 'Oreo'),
         '400.00 + 0.00 = 400.00',
         coalesce((select i.price + m.price_delta = 400.00
                   from items i
                   join public.menu_item_groups y on y.menu_item_id = i.id
                   join public.modifiers m on m.group_id = y.group_id and m.is_active
                   where i.renglon = 'Malteada' and m.name = 'Oreo'), false)
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;

-- ============================================================================
-- Dr. Cake — ROLLBACK DE LA CARGA DEL MENÚ
-- Business f74d2f75-ae8f-4f63-bdd0-d9b5e287b626
--
-- Borra los productos de la carta (los identifica por nombre, sin mayúsculas
-- ni tildes), los grupos de modificadores de la carga que queden sin
-- productos y las categorías de la carga que queden vacías. Deja en pie el
-- menú, las áreas de comanda y los impuestos: la próxima carga los reusa.
--
-- ABORTA sin tocar nada si alguno ya se vendió (order_items.product_id es
-- ON DELETE RESTRICT): un producto vendido se DESACTIVA en la app, no se borra.
--
-- Los productos marcados existente=True en el catálogo (ya estaban antes de
-- la carga) no se borran, pero tampoco recuperan su nombre, categoría o
-- impuestos de antes.
-- OJO: si el catálogo ya tenía otro de estos productos o grupos antes de la
-- carga (sección 6 del diagnóstico) y no se marcó, este rollback lo borra.
-- Este archivo lo arma build.py. No lo edites a mano.
-- ============================================================================

begin;

create or replace function pg_temp.norm(t text) returns text
language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(t), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
$f$;

do $$
declare
  v_business uuid := 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626';
  v_nombres  text[] := array[
    'Cookie Monster',
    'Brownie a la moda',
    '4 leche tradicional',
    'Tres Leche pistacho',
    'Tres Leche brownie',
    'Vasito de Majarete',
    'Pecan Pie',
    'Flan de coco',
    'Flan de dulce de leche',
    'Pudín de pan de ciruela',
    'Pudín de pan de guayaba',
    'Pie de limón',
    'Cheesecake dulce de leche',
    'Cheesecake Oreo',
    'Cheesecake Vasco',
    'Topping adicional',
    'Cheesecake Vasco Pistacho',
    'Cheesecake Guava Crumbl Limón',
    'Samoas Cookies (10 unds)',
    'Muffin de zanahoria',
    'Cortado de dulce de leche (vasito)',
    'Cheesecake Vasco Dulce de leche',
    'Mousse de chinola',
    'Tiramisú',
    'Dubai chocolate cake',
    'Fifty fifty',
    'Caramel Crunch',
    'Orange Cake',
    'Morir Soñando',
    'Ciruela y Caramelo',
    'Ciruela Cortado',
    'Zanahoria y Piña',
    'Chocolate lovers',
    'Red Velvet',
    'Mármol Cake',
    'Guava cortada',
    'Guayaba y caramelo',
    'Caramel pistacho',
    'Mármol cake bañado en crema de chocolate blanco y oreo',
    'Chocolate lovers extra caramelo',
    'Chocolate Lovers bañado en crema de chocolate blanco y oreo',
    'Beso de ángel vainilla',
    'Beso de ángel pistacho',
    'White caramel cortado',
    'Blondies de guayaba (unidad)',
    'Blondies de guayaba (8 unidades)',
    'Cuadritos de Brownies (unidad)',
    'Cuadritos de Brownies (8 unidades)',
    'Matagallegos (unidad)',
    'Matagallegos (6 unidades)',
    'Mármol Brownie',
    'Sándwich de pierna',
    'Sándwich pesto',
    'Sándwich Americano',
    'Chimi',
    'Chimi full',
    'Wrap caesar',
    'Wrap chipotle',
    'Burrito pollo, queso y bacon',
    'Burrito pierna, queso y bacon',
    'Burrito mixto',
    'Dr. Club',
    'Sándwich pastrami',
    'Sándwich de Olga',
    'Quesadilla de Olga',
    'Tres golpes',
    'Egg & Avocado toast',
    'Dr Cake toast',
    'Chicken pesto sándwich',
    'Chicken pesto wrap',
    'Pastelitos de Queso',
    'Pastelitos de Pollo',
    'Pastelitos de Ricotta y espinaca',
    'Quipes de Res',
    'Quipes de Pollo',
    'Quipes de Queso',
    'Croquetas Pulled Pork',
    'Croquetas de pollo',
    'Pizzitas',
    'Pizza ball',
    'Flauta de pollo',
    'Muffins de pollo',
    'Empanada Pollo y crema de queso',
    'Empanada Pizza',
    'Empanada Dr Burger',
    'Empanada Pizza Pepperoni',
    'Empanada Tres Quesos',
    'Empanada Ricotta y Espinaca',
    'Flauta mexicana',
    'Quesadilla con pollo y queso',
    'Chimichanga',
    'Nachos',
    'Nachos mixtos',
    'Americano',
    'Cortado',
    'Dominicano',
    'Espresso',
    'Doble Espresso',
    'Café de greca',
    'Cappuccino en taza',
    'Cappuccino americano',
    'Cappuccino italiano',
    'Frappe caramelo',
    'Frappe chocolate',
    'Iced Latte',
    'Matcha Latte',
    'Agua Fontina',
    'Agua Perrier',
    'Coca Cola',
    'Coca Cola zero',
    'Morisoñando de chinola',
    'Malteada',
    'Mojito de Limón',
    'Mojito de Coco',
    'Mojito de Chinola',
    'Mojito de Coco passion'
  ];
  v_grupos   text[] := array[
    'Sabor del topping',
    'Proteína de los nachos',
    'Frío o caliente',
    'Sabor de la malteada'
  ];
  v_cats     text[] := array[
    'Postres',
    'Porciones de bizcocho',
    'Bañitos',
    'Salados',
    'Picadera',
    'Mexican',
    'Cafés',
    'Bebidas'
  ];
  v_n        int;
  v_g        int;
  v_list     text;
begin
  select count(*), string_agg(mi.name, ', ' order by mi.name)
    into v_n, v_list
  from public.menu_items mi
  where mi.business_id = v_business
    and pg_temp.norm(mi.name) in (select pg_temp.norm(x) from unnest(v_nombres) x)
    and exists (select 1 from public.order_items oi where oi.product_id = mi.id);

  if v_n > 0 then
    raise exception
      'No se borra nada: % productos de la carga ya tienen ventas (%). Desactívalos en la app.',
      v_n, v_list;
  end if;

  delete from public.menu_item_groups y
  using public.menu_items mi
  where y.menu_item_id = mi.id
    and mi.business_id = v_business
    and pg_temp.norm(mi.name) in (select pg_temp.norm(x) from unnest(v_nombres) x);

  delete from public.menu_items mi
  where mi.business_id = v_business
    and pg_temp.norm(mi.name) in (select pg_temp.norm(x) from unnest(v_nombres) x);
  get diagnostics v_n = row_count;

  delete from public.modifiers m
  using public.modifier_groups g
  where m.group_id = g.id
    and g.business_id = v_business
    and pg_temp.norm(g.name) in (select pg_temp.norm(x) from unnest(v_grupos) x)
    and not exists (select 1 from public.menu_item_groups y where y.group_id = g.id);

  delete from public.modifier_groups g
  where g.business_id = v_business
    and pg_temp.norm(g.name) in (select pg_temp.norm(x) from unnest(v_grupos) x)
    and not exists (select 1 from public.menu_item_groups y where y.group_id = g.id)
    and not exists (select 1 from public.modifiers m where m.group_id = g.id);
  get diagnostics v_g = row_count;

  delete from public.categories c
  where c.business_id = v_business
    and pg_temp.norm(c.name) in (select pg_temp.norm(x) from unnest(v_cats) x)
    and not exists (select 1 from public.menu_items mi where mi.category_id = c.id);

  raise notice 'Rollback: % productos y % grupos de modificadores borrados.', v_n, v_g;
end $$;

commit;

select
  (select count(*) from public.menu_items
   where business_id = 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626'::uuid) as productos_que_quedan,
  (select count(*) from public.modifier_groups
   where business_id = 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626'::uuid) as grupos_que_quedan,
  (select count(*) from public.categories
   where business_id = 'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626'::uuid) as categorias_que_quedan;

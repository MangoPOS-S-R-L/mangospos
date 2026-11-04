-- ============================================================================
-- Dr. Burger — ROLLBACK DE LA CARGA DEL MENÚ
-- Business f620f590-2f8d-455d-9365-618fab569bea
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
  v_business uuid := 'f620f590-2f8d-455d-9365-618fab569bea';
  v_nombres  text[] := array[
    'Madura',
    'Spicy Burger',
    'Cheese Burger',
    'Epic Burger',
    'Bacon Cheese Burger',
    'Dr. Burger',
    'Single Burger',
    'Etandal Burger',
    'Chicken Sandwich',
    'Empanada Dr. Burger',
    'Empanada Pulled Pork',
    'Clasic Dog',
    'Burritos',
    'Tacos Pulled',
    'Clasic Chimi',
    'Full Chimi',
    'Crispy Caesar Sandwich',
    'Caesar Wrap',
    'Chipotle Wrap',
    'Burger Nachos',
    'Dr. Fries',
    'Pulled Pork Fries',
    'Chicken Bites',
    'Burger Fries',
    'Dr. Club',
    'Papas Fritas',
    'Batatas Chips',
    'Onion Rings'
  ];
  v_grupos   text[] := array[
    'Pollo crispy o a la plancha',
    'Proteína del burrito'
  ];
  v_cats     text[] := array[
    'Hamburguesas',
    'Otro Way',
    'Para Compartir',
    'Extras'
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
   where business_id = 'f620f590-2f8d-455d-9365-618fab569bea'::uuid) as productos_que_quedan,
  (select count(*) from public.modifier_groups
   where business_id = 'f620f590-2f8d-455d-9365-618fab569bea'::uuid) as grupos_que_quedan,
  (select count(*) from public.categories
   where business_id = 'f620f590-2f8d-455d-9365-618fab569bea'::uuid) as categorias_que_quedan;

-- ============================================================================
-- Pizza Fornaretto — ROLLBACK DE LA CARGA DEL MENÚ
-- Business f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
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
  v_business uuid := 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971';
  v_nombres  text[] := array[
    'Personal Queso',
    'Personal Jamón',
    'Personal Pepperoni',
    'Personal Maíz',
    'Personal Salchicha Italiana',
    'Personal Vegetales',
    'Personal Pollo',
    'Personal Pierna',
    'Personal Fornaretto',
    'Grande Queso',
    'Grande Jamón',
    'Grande Pepperoni',
    'Grande Maíz',
    'Grande Salchicha Italiana',
    'Grande Vegetales',
    'Grande Pollo',
    'Grande Pierna',
    'Grande Fornaretto',
    'Familiar Queso',
    'Familiar Jamón',
    'Familiar Maíz',
    'Familiar Salchicha Italiana',
    'Familiar Vegetales',
    'Familiar Pollo',
    'Familiar Pierna',
    'Familiar Fornaretto',
    'Pedazo Queso',
    'Pedazo Jamón',
    'Pedazo Pepperoni',
    'Pedazo Maíz',
    'Pedazo Salchicha',
    'Pedazo Vegetales',
    'Coca-Cola 10 oz',
    'Coca-Cola 400',
    'Sprite 400',
    'Merengue 400',
    'Naranja 400',
    'Rojo 400',
    'Uva 400',
    'Sprite 1.25 L',
    'Coca-Cola 2 L',
    'Agua Dasani 20 oz',
    'Paleta Cherry',
    'Paleta Frambuesa',
    'Paleta Manzana',
    'Paleta Uva',
    'Bizcocho',
    'Chocolate',
    'Fruta Coco',
    'Choco Choco',
    'Choco Crema',
    'Choco Crema Maní',
    'Choco Dulce de Leche',
    'Sandwich Bon',
    'Magnum Almendra',
    'Delivery',
    'Delivery 1',
    'Delivery 2',
    'Delivery 3',
    'Delivery 4',
    'Delivery 5'
  ]::text[];
  v_grupos   text[] := array[

  ]::text[];
  v_cats     text[] := array[
    'Familiar',
    'Bebidas',
    'Personal',
    'Grande',
    'Pedazos',
    'Helados',
    'Delivery'
  ]::text[];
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
   where business_id = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971'::uuid) as productos_que_quedan,
  (select count(*) from public.modifier_groups
   where business_id = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971'::uuid) as grupos_que_quedan,
  (select count(*) from public.categories
   where business_id = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971'::uuid) as categorias_que_quedan;

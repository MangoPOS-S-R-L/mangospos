-- ============================================================================
-- RIQA FOOD — ROLLBACK DE LA CARGA, FASE 2
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- Borra los productos de la fase 2 (los identifica por SKU = código del CSV)
-- y las categorías de la fase 2 que queden vacías. No toca los 41 tragos de
-- la fase 1, el menú, las áreas ni los impuestos.
--
-- No borra los productos marcados en EXISTENTES de catalogo_fase2.py (los que
-- ya estaban antes de la carga): la HEINEKEN se queda, con su SKU ART00074.
--
-- ABORTA sin tocar nada si alguno ya se vendió (order_items.product_id es
-- ON DELETE RESTRICT): un producto vendido se DESACTIVA en la app, no se borra.
-- Este archivo lo arma build_fase2_24babbc7.py. No lo edites a mano.
-- ============================================================================

begin;

do $$
declare
  v_business uuid := '24babbc7-5d00-4c99-85d5-203825f8e33c';
  v_codes    text[] := array[
--@@CODIGOS@@
  ];
  v_cats     text[] := array[
--@@NOMBRES_CATEGORIAS@@
  ];
  v_n        int;
  v_list     text;
begin
  select count(*), string_agg(mi.name, ', ' order by mi.name)
    into v_n, v_list
  from public.menu_items mi
  where mi.business_id = v_business
    and btrim(mi.sku) = any (v_codes)
    and exists (select 1 from public.order_items oi where oi.product_id = mi.id);

  if v_n > 0 then
    raise exception
      'No se borra nada: % productos de la carga ya tienen ventas (%). Desactívalos en la app.',
      v_n, v_list;
  end if;

  delete from public.menu_items mi
  where mi.business_id = v_business
    and btrim(mi.sku) = any (v_codes);
  get diagnostics v_n = row_count;

  delete from public.categories c
  where c.business_id = v_business
    and c.name = any (v_cats)
    and not exists (select 1 from public.menu_items mi where mi.category_id = c.id);

  raise notice 'Rollback: % productos borrados.', v_n;
end $$;

commit;

select
  (select count(*) from public.menu_items
   where business_id = '24babbc7-5d00-4c99-85d5-203825f8e33c'::uuid) as productos_que_quedan,
  (select count(*) from public.categories
   where business_id = '24babbc7-5d00-4c99-85d5-203825f8e33c'::uuid) as categorias_que_quedan;

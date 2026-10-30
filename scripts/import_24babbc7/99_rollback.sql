-- ============================================================================
-- RIQA — ROLLBACK DE LA CARGA DE BEBIDAS
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- Borra los tragos de la carga (los identifica por SKU = código del CSV) y
-- la categoría de la carga si queda vacía. Deja en pie el menú, el área del
-- bar y los impuestos: la próxima carga los reusa.
--
-- No borra los productos marcados en EXISTENTES de catalogo.py (los que ya
-- estaban antes de la carga, según la sección 6 del diagnóstico).
--
-- ABORTA sin tocar nada si alguno ya se vendió (order_items.product_id es
-- ON DELETE RESTRICT): un producto vendido se DESACTIVA en la app, no se borra.
-- Este archivo lo arma build_import_24babbc7.py. No lo edites a mano.
-- ============================================================================

begin;

do $$
declare
  v_business uuid := '24babbc7-5d00-4c99-85d5-203825f8e33c';
  v_codes    text[] := array[
    'ART00141',
    'ART00213',
    'ART00219',
    'ART00218',
    'ART00043',
    'ART00220',
    'ART00143',
    'ART00294',
    'ART00295',
    'ART00225',
    'ART00173',
    'ART00223',
    'ART00029',
    'ART00054',
    'ART00202',
    'ART00055',
    'ART00052',
    'ART00046',
    'ART00120',
    'ART00053',
    'ART00121',
    'ART00221',
    'ART00217',
    'ART00222',
    'ART00224',
    'ART00115',
    'ART00261',
    'ART00146',
    'ART00208',
    'ART00134',
    'ART00114',
    'ART00161',
    'ART00136',
    'ART00129',
    'ART00226',
    'ART00210',
    'ART00214',
    'ART00212',
    'ART00340',
    'ART00303',
    'ART00293'
  ];
  v_cats     text[] := array[
    'BEBIDAS'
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

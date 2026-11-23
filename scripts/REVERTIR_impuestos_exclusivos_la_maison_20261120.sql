-- =============================================================================
-- LA MAISON FRANCAISE (d15b231d) — DESHACER ACTIVAR_impuestos_exclusivos_la_maison_20261120.sql
-- · 20-nov-2026
-- =============================================================================
-- Deja cada producto como estaba ANTES de la 1ª corrida, con el respaldo
-- respaldo.maison_impuestos_20261120:
--   · tax_mode de antes;
--   · quita los vínculos a impuestos que el producto no tenía antes.
-- No toca productos creados después (no están en el respaldo) ni ventas.
-- Pegar COMPLETO en el SQL Editor. La tabla del final es el reporte.
-- =============================================================================

begin;

do $$
declare
  v_business uuid := 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4';
  v_vinculos int;
  v_modo     int;
begin
  if to_regclass('respaldo.maison_impuestos_20261120') is null
     or not exists (select 1 from respaldo.maison_impuestos_20261120 where business_id = v_business) then
    raise exception 'No hay respaldo de %. No se hace nada.', v_business;
  end if;

  delete from public.menu_item_taxes x
  using respaldo.maison_impuestos_20261120 r
  where r.business_id = v_business
    and x.item_id = r.item_id
    and not (x.tax_id = any (r.tax_ids_antes));
  get diagnostics v_vinculos = row_count;

  update public.menu_items i
  set tax_mode = r.tax_mode_antes,
      updated_at = now()
  from respaldo.maison_impuestos_20261120 r
  where r.business_id = v_business
    and i.id = r.item_id
    and i.tax_mode is distinct from r.tax_mode_antes;
  get diagnostics v_modo = row_count;

  raise notice 'Revertido: % vínculos quitados, % productos con su modo de antes.', v_vinculos, v_modo;
end $$;

commit;

select i.tax_mode as modo, count(*) as productos,
       count(*) filter (where exists (select 1 from public.menu_item_taxes x where x.item_id = i.id)) as con_impuesto
from public.menu_items i
where i.business_id = 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4'::uuid
group by i.tax_mode
order by i.tax_mode;

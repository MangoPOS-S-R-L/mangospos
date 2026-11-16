-- ============================================================================
-- FOOD SHOP f054fbc2 — DESHACER 20_separar_insumos.sql (CAMBIA DATOS)
--
-- Usa public.zz_backup_insumos_sophisticated_20261108:
--   1. devuelve a cada producto el insumo que tenía (menu_items.inventory_item_id);
--   2. APAGA (no borra) los insumos que creó la separación: pueden tener ya
--      ventas o compras encima;
--   3. borra las filas de existencia que creó, solo si siguen en 0.
-- OJO: las ventas hechas DESPUÉS de separar quedaron descontadas en los
-- insumos nuevos; al deshacer no vuelven al insumo compartido.
-- Las filas usadas quedan marcadas «_deshecho»: correrlo dos veces no hace
-- nada la segunda vez.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

do $undo$
declare
  r record;
begin
  for r in
    select * from public.zz_backup_insumos_sophisticated_20261108
    where tipo = 'menu_item'
    order by corrida desc, id desc
  loop
    update public.menu_items
       set inventory_item_id = nullif(r.datos->>'inventory_item_id', '')::uuid
     where id = r.ref_id;
  end loop;

  update public.inventory_items i
     set is_active = false
  from public.zz_backup_insumos_sophisticated_20261108 b
  where b.tipo = 'insumo_creado' and i.id = b.ref_id;

  delete from public.inventory_stock s
  using public.zz_backup_insumos_sophisticated_20261108 b
  where b.tipo = 'stock_creado'
    and s.item_id = b.ref_id
    and s.warehouse_id = (b.datos->>'warehouse_id')::uuid
    and coalesce(s.quantity, 0) = 0;

  update public.zz_backup_insumos_sophisticated_20261108
     set tipo = tipo || '_deshecho'
   where tipo in ('menu_item', 'insumo_creado', 'stock_creado');
end
$undo$;

select tipo, count(*) as filas
from public.zz_backup_insumos_sophisticated_20261108
where tipo not in ('corrida', 'plan')
group by tipo
order by tipo;

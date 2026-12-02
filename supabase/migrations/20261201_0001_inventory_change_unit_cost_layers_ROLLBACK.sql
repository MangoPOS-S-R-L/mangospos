-- =============================================================================
-- ROLLBACK de 20261201_0001 — vuelve a bloquear el cambio de unidad en
-- negocios con costeo por capas.
--
-- PASOS (en este orden):
--   1. Correr ESTE archivo: el motor de capas vuelve a procesar todos los
--      movimientos, también los 'unit_change'.
--   2. Volver a correr 20261123_0001_inventory_item_change_unit.sql completo
--      (idempotente): restaura fn_inventory_item_unit_dependents con el
--      bloqueo por capas y fn_inventory_item_change_unit sin convertir capas.
--   3. Volver a correr 20261123_0003_inventory_items_merge.sql completo
--      (idempotente): restaura fn_inventory_items_merge_preview, que vuelve a
--      tomar el bloqueo por capas de fn_inventory_item_unit_dependents.
--
-- Hay que hacer el 2 sí o sí después del 1: entre el 1 y el 2, un cambio de
-- unidad convertiría las capas Y el motor procesaría el ajuste. La función de
-- 20261201_0001 lo detecta y se frena (INVENTORY_UNIT_CHANGE_BLOCKED), así que
-- no se corrompe nada, pero el botón queda dando error hasta el paso 2.
--
-- LO QUE NO SE DESHACE: los insumos que ya cambiaron de unidad se quedan con
-- sus capas y consumos en la unidad nueva, que es la del insumo: siguen
-- coherentes.
-- =============================================================================

begin;

set local lock_timeout = '5s';

do $$
begin
  if exists (
    select 1 from pg_trigger
     where tgname = 'trg_inventory_cost_layers'
       and tgrelid = 'public.inventory_movements'::regclass
       and not tgisinternal
  ) then
    execute $t$
      create or replace trigger trg_inventory_cost_layers
        after insert on public.inventory_movements
        for each row
        execute function public.fn_inventory_cost_layers_apply()
    $t$;
    execute $c$
      comment on trigger trg_inventory_cost_layers on public.inventory_movements is
        'Mantiene las capas de costo y escribe el costo de cada salida. Inerte '
        'mientras business_settings.inventory_costing_method sea last_price.'
    $c$;
  end if;
end $$;

commit;

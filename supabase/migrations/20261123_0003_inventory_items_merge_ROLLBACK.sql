-- Reversa de 20261123_0003_inventory_items_merge.sql. Quita las funciones;
-- las fusiones ya hechas NO se deshacen (sus ajustes quedan con
-- reference_type 'item_merge' y el insumo que salió, inactivo).
begin;

drop function if exists public.fn_inventory_items_merge(uuid, uuid, numeric, text);
drop function if exists public.fn_inventory_items_merge_preview(uuid, uuid);

notify pgrst, 'reload schema';

commit;

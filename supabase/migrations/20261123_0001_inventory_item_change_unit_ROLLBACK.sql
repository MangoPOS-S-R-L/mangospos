-- =============================================================================
-- ROLLBACK de 20261123_0001 — quita el candado y las funciones del cambio de
-- unidad. Los cambios de unidad YA hechos no se deshacen aquí (se deshacen
-- con otro cambio de unidad de factor 1/f antes de correr esto).
-- =============================================================================
begin;
drop trigger if exists trg_inventory_items_unit_guard on public.inventory_items;
drop function if exists public.fn_inventory_items_unit_guard();
drop function if exists public.fn_inventory_item_change_unit(uuid, text, numeric, text);
drop function if exists public.fn_inventory_item_unit_dependents(uuid);
drop function if exists public.fn_column_exists(text, text);
drop function if exists public.fn_inventory_unit_key(text);
notify pgrst, 'reload schema';
commit;

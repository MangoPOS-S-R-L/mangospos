-- =============================================================================
-- ROLLBACK de 20261128_0002 — saca de la publicación SOLO las tablas que
-- entraron para las pantallas en vivo. NO toca menu_items, inventory_stock,
-- payments ni table_sessions: las escuchaban Ventas y Mesas desde antes.
-- Las pantallas siguen recargando al volver a la sección y al frente.
-- =============================================================================

begin;

do $$
declare
  t text;
begin
  foreach t in array array[
    'categories', 'menus',
    'modifier_groups', 'modifiers',
    'customers', 'customer_credits', 'supplier_credits',
    'promotions', 'coupons', 'gift_cards',
    'purchase_orders', 'suppliers',
    'inventory_items', 'warehouses'
  ]
  loop
    if exists (
      select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = t
    ) then
      execute format('alter publication supabase_realtime drop table public.%I', t);
      raise notice 'Sacada: %', t;
    end if;
  end loop;
end $$;

commit;

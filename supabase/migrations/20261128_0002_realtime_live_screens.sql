-- =============================================================================
-- 20261128_0002 — Pantallas en vivo: tablas a la publicación de Realtime
-- =============================================================================
--
-- EL PROBLEMA:
--   El shell es un IndexedStack: cada sección se monta una vez y queda viva.
--   Productos, inventario, compras, clientes, créditos, promociones, menús,
--   categorías, modificadores y el dashboard cargaban al abrir y no volvían a
--   leer nada: lo que cambiaba otro equipo solo aparecía cerrando la app.
--
--   La app (LiveRefresh, lib/core/realtime/live_refresh.dart) ya escucha esas
--   tablas filtrando por business_id en el servidor, y además recarga al
--   volver a la sección, al volver la app al frente y tras una reconexión.
--   Pero Realtime solo transmite las tablas de la publicación
--   `supabase_realtime`; sin esto, el aviso al instante no llega (lo demás
--   sí funciona).
--
-- QUÉ HACE: agrega a la publicación las tablas que escuchan las pantallas.
--   Todas tienen business_id (filtro del lado del servidor). Son tablas de
--   pocas escrituras, salvo payments y table_sessions, que ya escucha la
--   pantalla de mesas (están publicadas en prod desde antes; aquí solo se
--   aseguran).
--
-- SIN REPLICA IDENTITY FULL a propósito: el filtro por business_id se
--   evalúa sobre el registro NUEVO (INSERT/UPDATE), que siempre llega
--   completo. Los borrados no llegan filtrados (límite de Supabase); la app
--   los recoge al volver a la sección o al frente.
--
-- IDEMPOTENTE: salta las que ya están y las que no existen (avisa).
-- ROLLBACK: 20261128_0002_realtime_live_screens_ROLLBACK.sql
-- =============================================================================

begin;

do $$
declare
  t text;
begin
  foreach t in array array[
    'categories', 'menus', 'menu_items',
    'modifier_groups', 'modifiers',
    'customers', 'customer_credits', 'supplier_credits',
    'promotions', 'coupons', 'gift_cards',
    'purchase_orders', 'suppliers',
    'inventory_items', 'warehouses', 'inventory_stock',
    'payments', 'table_sessions'
  ]
  loop
    if to_regclass('public.' || t) is null then
      raise notice 'No existe public.%: se salta', t;
    elsif exists (
      select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = t
    ) then
      raise notice 'Ya publicada: %', t;
    else
      execute format('alter publication supabase_realtime add table public.%I', t);
      raise notice 'Agregada: %', t;
    end if;
  end loop;
end $$;

commit;

-- =============================================================================
-- VERIFICACIÓN (consulta aparte): deben salir las 18.
-- =============================================================================
-- select tablename from pg_publication_tables
--  where pubname = 'supabase_realtime' and schemaname = 'public'
--    and tablename in ('categories','menus','menu_items','modifier_groups',
--      'modifiers','customers','customer_credits','supplier_credits',
--      'promotions','coupons','gift_cards','purchase_orders','suppliers',
--      'inventory_items','warehouses','inventory_stock','payments',
--      'table_sessions')
--  order by 1;

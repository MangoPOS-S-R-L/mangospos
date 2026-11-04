-- =============================================================================
-- 20261104_0004 — business_settings.cash_close_show_comparison
-- =============================================================================
--
-- Pedido del dueño (2026-11-04): poder quitar la comparación "ventas contra
-- cierre de caja". Ejemplo: si al cajero le sobran RD$ 200, que no se lo diga;
-- que solo salga el reporte de lo que él contó.
--
-- Toggle por negocio:
--   true  (default) = comportamiento actual: al confirmar el conteo, el que
--                     cierra ve e imprime esperado, reportado, diferencia y
--                     SOBRANTE/FALTANTE.
--   false           = el que cierre, cajero o dueño, solo ve e imprime lo que
--                     contó (efectivo, tarjeta, transferencia, total
--                     reportado, monto inicial, a depositar, movimientos y
--                     firmas). Tampoco ve "Total ventas", transacciones ni
--                     ventas por área en dinero, porque con eso se saca la
--                     diferencia. No sale el aviso de "diferencia alta"; la
--                     sesión igual queda marcada (variance_flagged) para el
--                     supervisor.
--
-- La diferencia se sigue guardando igual que siempre y se ve en Gestión de
-- Cierres (permiso caja.arqueo_ver); la reimpresión desde ahí sale completa.
--
-- Safe deploy: Flutter cae a `true` si la columna no existe o la lectura
-- falla, así que el cierre funciona igual antes y después de aplicarla.
--
-- Rollback: 20261104_0004_cash_close_show_comparison_ROLLBACK.sql
-- =============================================================================

begin;

alter table public.business_settings
  add column if not exists cash_close_show_comparison boolean
    not null default true;

comment on column public.business_settings.cash_close_show_comparison is
  'Si false, al cerrar caja no se muestra ni se imprime la comparación contra '
  'el sistema (esperado, diferencia, sobrante/faltante, total de ventas): solo '
  'lo que contó el cajero. Default true.';

commit;

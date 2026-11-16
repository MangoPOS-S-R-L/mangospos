-- =============================================================================
-- 20261106_0001 — Un comprobante (NCF) de un proveedor se registra UNA vez
-- =============================================================================
--
-- Pedido del dueño (2026-11-06): «lo que no puede coincidir es el comprobante
-- y el proveedor». Dos compras vivas (no canceladas) del mismo proveedor con
-- el mismo NCF / e-CF no pueden existir en un negocio. El número de factura NO
-- entra en la regla.
--   - El NCF se compara sin espacios a los lados y sin distinguir mayúsculas.
--   - Sin NCF no aplica: muchas compras informales llevan la fecha como número
--     de factura y varias por día al mismo proveedor son legítimas (007,
--     EcoDome).
--   - Una compra CANCELADA no cuenta: anularla libera el comprobante.
--   - El mismo NCF de proveedores distintos no choca (cada proveedor numera
--     sus comprobantes).
--
-- POR QUÉ UN ÍNDICE Y NO SOLO LA APP: dos equipos registrando el mismo
-- comprobante a la vez pasan los dos el chequeo de la app. El índice es la
-- única regla que no se puede saltar, también para fn_purchase_order_create,
-- fn_purchase_order_update y el insert directo del camino viejo. La app avisa
-- antes con la compra que ya existe; el índice cubre la carrera (23505).
-- No se toca ninguna función: la base viva puede diferir del repo.
--
-- DE AQUÍ EN ADELANTE: prod ya tiene compras repetidas (dobles registros por
-- los timeouts, filas con el mismo order_number). El dueño decidió dejarlas
-- como están (06-nov). Por eso el índice cubre SOLO las compras creadas desde
-- el momento en que corre esta migración (`created_at >=` ese instante,
-- fijado en la definición del índice):
--   - dos compras nuevas con el mismo comprobante: el índice las bloquea;
--   - una compra nueva que repite una VIEJA: la bloquea el aviso de la app,
--     que compara contra todas las compras vivas. No hay carrera posible, la
--     vieja ya está confirmada;
--   - las repetidas viejas quedan como están.
-- La migración avisa (NOTICE) cuántos grupos viejos hay.
--
-- Reemplaza al índice `uq_purchase_orders_supplier_invoice` (proveedor +
-- factura + NCF) de una versión anterior de esta migración, si se llegó a
-- aplicar.
--
-- La reutilización por llave de idempotencia (reintento del mismo registro) no
-- choca: fn_purchase_order_create devuelve la orden existente ANTES de
-- insertar.
--
-- Rollback: 20261106_0001_purchase_supplier_ncf_unique_ROLLBACK.sql
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

drop index if exists public.uq_purchase_orders_supplier_invoice;

do $migration$
declare
  v_groups integer;
  v_since  timestamptz := now();
begin
  if to_regclass('public.uq_purchase_orders_supplier_ncf') is not null then
    raise notice 'uq_purchase_orders_supplier_ncf ya existe: no se cambia nada.';
    return;
  end if;

  select count(*) into v_groups
  from (
    select 1
    from public.purchase_orders po
    where po.status <> 'cancelled'
      and po.supplier_id is not null
      and nullif(btrim(po.ncf), '') is not null
    group by po.business_id, po.supplier_id, upper(btrim(po.ncf))
    having count(*) > 1
  ) d;

  -- El instante va como literal en la definición: un predicado de índice no
  -- puede llamar a now().
  execute format(
    $sql$
    create unique index uq_purchase_orders_supplier_ncf
      on public.purchase_orders (business_id, supplier_id, upper(btrim(ncf)))
      where status <> 'cancelled'
        and supplier_id is not null
        and nullif(btrim(ncf), '') is not null
        and created_at >= %L::timestamptz
    $sql$,
    v_since
  );

  execute format(
    'comment on index public.uq_purchase_orders_supplier_ncf is %L',
    'Un comprobante (NCF / e-CF) de un proveedor se registra una sola vez por '
    || 'negocio; las canceladas no cuentan. Aplica a las compras creadas desde '
    || v_since::text || ' (20261106_0001); las repetidas de antes se dejaron '
    || 'como estaban.'
  );

  raise notice 'Índice creado. Cubre las compras desde %. Comprobantes '
    'repetidos de antes (sin tocar): %.', v_since, v_groups;
end
$migration$;

commit;

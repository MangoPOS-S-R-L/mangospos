-- =============================================================================
-- CERRAR las órdenes YA COBRADAS que quedaron abiertas con la mesa liberada
-- (lo atrasado de 20261110_0001). Negocio: GFC - Sucursal Principal.
--
-- REQUIERE 20261110_0001 aplicada (usa su misma regla:
-- private.fn_settle_order_if_covered). Cada orden queda pagada con
-- closed_at = la hora de su ÚLTIMO cobro: su venta aparece en el día en que se
-- cobró. Ojo: eso SUBE las ventas de esos días pasados en los reportes (era
-- dinero cobrado que no se contaba).
--
-- NO toca: órdenes con la mesa en uso, anuladas, en revisión ni cobradas a
-- medias; tampoco order_items (el KDS no cambia), mesas ni sesiones.
--
-- Para otro negocio: cambiar el filtro de `biz` (o quitarlo para todos).
--
-- >>> PASO 1 primero (no escribe). Leer. Después PASO 2. <<<
-- =============================================================================

-- ---------------------------------------------------------------------------
-- PASO 1 — VISTA PREVIA. No escribe nada.
-- ---------------------------------------------------------------------------
with biz as (
  select b.id, b.business_name || ' - ' || coalesce(b.branch_name, '') as negocio
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
),
cand as (
  select
    biz.negocio,
    o.id,
    o.created_at,
    (select coalesce(sum(p.amount - coalesce(p.change_amount, 0)), 0)
       from public.payments p
      where p.order_id = o.id and p.status = 'completed') as cobrado,
    (select coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)
       from public.order_items i
      where i.order_id = o.id and i.status::text <> 'void') as vendido,
    (select max(p.created_at)
       from public.payments p
      where p.order_id = o.id and p.status = 'completed') as ultimo_cobro
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  join biz on biz.id = ts.business_id
  where o.closed_at is null
    and o.status_ext::text not in ('paid', 'void')
    and ts.closed_at is not null
    and (to_jsonb(o) ->> 'review_reason') is null
)
select
  negocio,
  case
    when ultimo_cobro is not null and vendido > 0 and cobrado + 1 >= vendido
      then 'SE CIERRA'
    else 'NO SE TOCA (cobrada a medias, sin cobro o vacía)'
  end as decision,
  count(*) as ordenes,
  round(sum(cobrado)::numeric, 2) as cobrado,
  round(sum(vendido)::numeric, 2) as vendido,
  min(ultimo_cobro) as cobro_mas_viejo,
  max(ultimo_cobro) as cobro_mas_nuevo
from cand
group by 1, 2
order by 1, 2;


-- ---------------------------------------------------------------------------
-- PASO 2 — APLICAR. Descomentar y correr. Transaccional.
-- ---------------------------------------------------------------------------
/*
begin;

with biz as (
  select b.id
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
)
select count(*) filter (where private.fn_settle_order_if_covered(o.id)) as cerradas
from public.orders o
join public.table_sessions ts on ts.id = o.session_id
join biz on biz.id = ts.business_id
where o.closed_at is null
  and o.status_ext::text not in ('paid', 'void')
  and ts.closed_at is not null;

-- `cerradas` debe ser igual a `ordenes` de la fila «SE CIERRA» del PASO 1.
-- Si cuadra: commit;   Si no: rollback;
commit;
*/

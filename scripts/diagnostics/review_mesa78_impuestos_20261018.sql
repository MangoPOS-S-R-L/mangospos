-- MESA78: impuestos que cobró el servidor por línea vs. los configurados en cada producto (SOLO LECTURA)
with
o as (
  select o.id, o.created_at, o.status_ext::text as estado, to_jsonb(o) as j,
         coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.created_at >= now() - interval '36 hours'
     and upper(replace(trim(dt.code), ' ', '')) = 'MESA78'
     and exists (select 1 from public.order_items x
                  where x.order_id = o.id and x.product_name ilike '%chilaquiles%')
),
it as (
  select o.business_id, oi.id, oi.order_id, oi.product_name, oi.quantity,
         oi.status::text as estado, oi.created_at, to_jsonb(oi) as j
    from o join public.order_items oi on oi.order_id = o.id
),
prod as (
  select distinct on (mi.id) it.business_id, mi.id, mi.name, mi.price, mi.tax_mode
    from it
    join public.menu_items mi
      on mi.id::text = it.j ->> 'product_id'
      or (mi.business_id = it.business_id and lower(mi.name) = lower(it.product_name))
),
salida as (
  select 1 as orden, o.id::text as k,
         format('%s | cuenta %s | abierta %s | estado %s | subtotal %s | ITBIS/impuestos %s | total %s',
                coalesce((select to_jsonb(b) ->> 'business_name' from public.businesses b where b.id = o.business_id), '?'),
                left(o.id::text, 8),
                to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                o.estado, o.j ->> 'subtotal', o.j ->> 'tax', o.j ->> 'total') as detalle
    from o
  union all
  select 2, it.product_name || to_char(it.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s x%s | %s | agregado %s | precio %s %s (tasa línea %s%%) | cobrado: %s',
                it.product_name, it.quantity, it.estado,
                to_char(it.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                it.j ->> 'unit_price', coalesce(it.j ->> 'tax_mode', '?'), coalesce(it.j ->> 'tax_rate', '?'),
                coalesce((select string_agg(tl.tax_name || ' ' || tl.tax_rate || '% = ' || round(tl.amount, 2), ', '
                                            order by tl.tax_name)
                            from public.order_item_tax_lines tl where tl.order_item_id = it.id),
                         'SIN líneas de impuesto'))
    from it
  union all
  select 3, prod.name,
         format('%s | precio %s | %s | impuestos del producto: %s',
                prod.name, prod.price, prod.tax_mode,
                coalesce((select string_agg(t.name || ' ' || t.rate || '%' ||
                                            case when t.is_active then '' else ' (INACTIVO)' end, ', '
                                            order by t.name)
                            from public.menu_item_taxes mit
                            join public.taxes t on t.id = mit.tax_id
                           where mit.item_id = prod.id),
                         'NINGUNO'))
    from prod
  union all
  select 4, t.name,
         format('impuesto del negocio: %s %s%% | %s | %s',
                t.name, t.rate, case when t.is_active then 'activo' else 'inactivo' end,
                (to_jsonb(t) - 'id' - 'business_id' - 'name' - 'rate' - 'is_active' - 'created_at')::text)
    from public.taxes t
   where t.business_id in (select business_id from o)
)
select case orden when 1 then '1 CUENTA' when 2 then '2 LÍNEA' when 3 then '3 PRODUCTO' else '4 NEGOCIO' end as seccion,
       detalle
  from salida
 order by orden, k;

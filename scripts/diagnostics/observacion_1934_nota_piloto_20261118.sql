-- Observación DGII [1934] (MontoGravadoI1) en la nota correctiva piloto
-- E340000000002 (LA PENDA, corrige E310000000008). SOLO LEE. Una sola tabla.
--   1-2: la observación completa y los montos que guardó la nota.
--   3:   las líneas que declaró emit-document (las de la orden FUERA de la
--        subcuenta del original, no anuladas) con sus líneas de impuesto.
--   4:   ¿la 1934 sale también en los e-CF normales? (aceptados desde 01-oct)
--   5:   lo que sigue en la cola hace más de 5 minutos.
with nota as (
  select n.*
  from public.fiscal_documents n
  where n.ncf_number = 'E340000000002'
    and n.ecf_line_scope = 'excess_of_related'
),
orig as (
  select o.*
  from public.fiscal_documents o
  join nota n on n.related_document_id = o.id
)
select 1 as orden, 'nota · observación completa' as que,
       coalesce((select last_error from nota), 'no existe') as detalle
union all
select 2, 'nota · montos guardados',
       (select format('total %s · base %s · gravado %s · exento %s · itbis %s · ley %s',
                      total, subtotal, taxable_amount, tax_exempt, itbis_amount, service_fee)
        from nota)
union all
select 3, 'línea · ' || coalesce(oi.product_name, '?'),
       format('cant %s · subtotal %s · descuento %s · estado %s · subcuenta %s · impuestos: %s',
              oi.quantity, oi.subtotal, oi.discounts, oi.status,
              coalesce(left(oi.check_id::text, 8), 'sin'),
              coalesce((select string_agg(coalesce(t.name, '?') || ' ' || tl.tax_rate::text || ' = ' || tl.amount::text,
                                          ' + ' order by tl.amount desc)
                        from public.order_item_tax_lines tl
                        left join public.taxes t on t.id = tl.tax_id
                        where tl.order_item_id = oi.id), 'NINGUNO'))
from orig o
join public.order_items oi on oi.order_id = o.order_id
where (oi.check_id is null or oi.check_id <> o.check_id)
  and oi.status <> 'void'
union all
select 4, 'e-CF ' || fd.ncf_type::text || ' aceptados desde 01/10',
       format('%s en total · %s con observación · %s con la 1934 · negocios con 1934: %s',
              count(*),
              count(*) filter (where fd.last_error like '[Aceptado con observaciones]%'),
              count(*) filter (where fd.last_error like '%[1934]%'),
              coalesce(string_agg(distinct b.business_name, ', ') filter (where fd.last_error like '%[1934]%'), '—'))
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
where fd.ecf_status = 'accepted'
  and fd.issued_at >= '2026-10-01'
  and fd.ncf_type::text like 'E%'
group by fd.ncf_type
union all
select 5, 'en cola · ' || coalesce(b.business_name, '?') || ' · ' || coalesce(fd.ncf_number, 'sin número')
          || ' (' || coalesce(fd.ncf_type::text, '?') || ')',
       format('cola %s · intentos %s · creado %s · próximo intento %s · %s',
              ob.status, ob.attempts,
              to_char(ob.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
              coalesce(to_char(ob.next_attempt_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), '—'),
              left(coalesce(ob.error, fd.last_error, ''), 250))
from public.alanube_emit_outbox ob
left join public.fiscal_documents fd on fd.id = ob.fiscal_document_id
left join public.businesses b on b.id = ob.business_id
where ob.status in ('pending', 'processing')
  and ob.created_at < now() - interval '5 minutes'
order by 1, 2;

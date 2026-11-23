-- ¿Cada nota correctiva (20261118_0001) corrige un e-CF que de verdad declaró
-- la mesa entera? SOLO LEE. Una sola tabla.
--
-- fn_ecf_split_excess_credit_notes NO tiene fecha de corte: marca cualquier
-- e-CF de subcuenta cuya mesa tenga líneas en otras subcuentas. Eso solo es
-- verdad para los que salieron ANTES del arreglo de emit-document (18-nov);
-- después cada subcuenta declara solo lo suyo y la nota restaría ventas reales.
--
-- Se compara contra lo que tiene la DGII: el MontoTotal del timbre
-- (fiscal_documents.public_url, el link del QR).
--   subcuenta = base + ITBIS de las líneas de la propia subcuenta
--   mesa      = subcuenta + lo que restó la nota (base + ITBIS)
--   MontoTotal ≈ mesa      → la nota está bien
--   MontoTotal ≈ subcuenta → la nota está DE MÁS
with notas as (
  select n.id, n.ncf_number, n.business_id, n.related_document_id,
         n.subtotal as base_nota, n.itbis_amount as itbis_nota,
         n.ecf_status as dgii_nota, ob.status as cola_nota
  from public.fiscal_documents n
  left join public.alanube_emit_outbox ob on ob.fiscal_document_id = n.id
  where n.ecf_line_scope = 'excess_of_related'
    and n.status = 'active'
),
calc as (
  select b.business_name as negocio,
         d.ncf_number as original,
         to_char(coalesce(d.submitted_at, d.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as enviado,
         nt.ncf_number as nota,
         coalesce(nt.dgii_nota, '—') || ' / ' || coalesce(nt.cola_nota, '—') as nota_dgii_cola,
         nullif(substring(lower(d.public_url) from 'montototal=([0-9.]+)'), '')::numeric as monto_dgii,
         round(bp.base_propia + ip.itbis_propio, 2) as subcuenta,
         round(bp.base_propia + ip.itbis_propio + nt.base_nota + nt.itbis_nota, 2) as mesa
  from notas nt
  join public.fiscal_documents d on d.id = nt.related_document_id
  join public.businesses b on b.id = d.business_id
  cross join lateral (
    select coalesce(sum(greatest(coalesce(oi.subtotal, oi.quantity * oi.unit_price), 0)), 0) as base_propia
    from public.order_items oi
    where oi.order_id = d.order_id and oi.check_id = d.check_id and oi.status <> 'void'
  ) bp
  cross join lateral (
    select coalesce(sum(tl.amount), 0) as itbis_propio
    from public.order_items oi
    join public.order_item_tax_lines tl on tl.order_item_id = oi.id
    left join public.taxes t on t.id = tl.tax_id
    where oi.order_id = d.order_id and oi.check_id = d.check_id and oi.status <> 'void'
      and tl.amount > 0
      -- Espejo de isExcludedFromEcf: la Ley 10 % no entra al MontoTotal.
      and not (t.id is not null
               and (t.include_in_ecf is false
                    or (abs(coalesce(t.rate, 0) - 10) < 0.001
                        and (lower(coalesce(t.name, '')) like '%propina%'
                             or lower(coalesce(t.name, '')) like '%servicio%'
                             or lower(btrim(coalesce(t.name, ''))) = 'ley'
                             or lower(coalesce(t.name, '')) like '% ley%'
                             or lower(btrim(coalesce(t.name, ''))) like 'ley %'))))
  ) ip
)
select case
         when monto_dgii is null then '? sin link del QR: revisar en Alanube'
         when abs(monto_dgii - mesa) <= 1 then 'ok: el original declaró la mesa'
         when abs(monto_dgii - subcuenta) <= 1 then 'MAL: el original declaró solo su subcuenta'
         else '? no cuadra con ninguno'
       end as veredicto,
       negocio, original, enviado, nota, nota_dgii_cola, monto_dgii, mesa, subcuenta
from calc
order by case when monto_dgii is not null and abs(monto_dgii - mesa) <= 1 then 2
              when monto_dgii is not null and abs(monto_dgii - subcuenta) <= 1 then 0
              else 1 end,
         negocio, original;

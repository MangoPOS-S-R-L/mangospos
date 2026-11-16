-- DGII 1960 «El campo MontoExento del área Totales de la sección Encabezado no
-- es válido» — documento de Alanube 01M76PAFS68PQ0AYVPA2P8EPS7 (E31). Solo lee.
--
-- La DGII exige MontoExento = suma de MontoItem de las líneas con
-- IndicadorFacturacion 4. emit-document (_shared/ecf-payload.ts) NO lo saca de
-- las líneas: lo DERIVA como (suma de líneas) − (base gravada), y la base
-- gravada es la suma de subtotales de los ítems que tienen ITBIS en
-- order_item_tax_lines. El indicador de cada línea sale de la tasa de esas
-- líneas de impuesto o, si no tiene, de order_items.tax_rate.
--
-- Una fila por ítem de la orden, con lo que emit-document hace con él:
--   va_al_ecf    → no anulado y subtotal > 0
--   cuenta_base  → tiene ITBIS que entra al e-CF (su subtotal suma a la base)
--   indicador    → 1 gravado 18 / 2 gravado 16 / 4 exento
-- Si hay líneas con cuenta_base = false e indicador 1 (o al revés), ahí está
-- el descuadre.

with fd as (
  select d.*
  from public.fiscal_documents d
  where d.alanube_document_id = '01M76PAFS68PQ0AYVPA2P8EPS7'
),
tl as (
  select l.order_item_id,
         sum(l.amount) filter (where not x.excl and l.amount > 0) as itbis_ecf,
         sum(l.tax_rate * l.amount) filter (where not x.excl and l.amount > 0)
           / nullif(sum(l.amount) filter (where not x.excl and l.amount > 0), 0) as tasa_ecf,
         sum(l.amount) filter (where x.excl) as excluido,
         string_agg(
           coalesce(t.name, l.tax_name, '?') || ' ' || l.tax_rate || '% = ' || l.amount
             || case when x.excl then ' (fuera del e-CF)' else '' end
             || case when l.tax_id is null then ' (sin tax_id)' else '' end,
           ', ') as lineas_impuesto
  from public.order_item_tax_lines l
  left join public.taxes t on t.id = l.tax_id
  cross join lateral (
    select coalesce(
             t.include_in_ecf = false
             or (abs(coalesce(t.rate, 0) - 10) < 0.001
                 and (lower(btrim(t.name)) like '%propina%'
                      or lower(btrim(t.name)) like '%servicio%'
                      or lower(btrim(t.name)) = 'ley'
                      or lower(btrim(t.name)) like '% ley%'
                      or lower(btrim(t.name)) like 'ley %')),
             false) as excl
  ) x
  where l.order_item_id in (select oi.id from public.order_items oi join fd on oi.order_id = fd.order_id)
  group by l.order_item_id
)
select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fd.ncf_number,
       to_char(fd.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as emitida,
       fd.taxable_amount as doc_base,
       fd.itbis_amount   as doc_itbis,
       fd.tax_exempt     as doc_exento,
       fd.total          as doc_total,
       fd.check_id       as doc_subcuenta,
       oi.check_id       as item_subcuenta,
       oi.status::text   as item_estado,
       oi.product_name,
       oi.quantity,
       oi.unit_price,
       oi.subtotal,
       oi.discounts,
       oi.tax_rate       as item_tax_rate,
       tl.lineas_impuesto,
       (oi.status::text <> 'void' and coalesce(oi.subtotal, 0) > 0) as va_al_ecf,
       (coalesce(tl.itbis_ecf, 0) > 0) as cuenta_base,
       case
         when coalesce(tl.itbis_ecf, 0) > 0 then
           case when (case when tl.tasa_ecf > 1 then tl.tasa_ecf else tl.tasa_ecf * 100 end) between 17 and 19 then 1
                when (case when tl.tasa_ecf > 1 then tl.tasa_ecf else tl.tasa_ecf * 100 end) >= 15
                 and (case when tl.tasa_ecf > 1 then tl.tasa_ecf else tl.tasa_ecf * 100 end) < 17 then 2
                else 4 end
         when coalesce(oi.tax_rate, 0) = 0 then 4
         when (case when oi.tax_rate > 1 then oi.tax_rate else oi.tax_rate * 100 end) between 17 and 19 then 1
         when (case when oi.tax_rate > 1 then oi.tax_rate else oi.tax_rate * 100 end) >= 15
          and (case when oi.tax_rate > 1 then oi.tax_rate else oi.tax_rate * 100 end) < 17 then 2
         else 4
       end as indicador
from fd
join public.businesses b on b.id = fd.business_id
left join public.order_items oi on oi.order_id = fd.order_id
left join tl on tl.order_item_id = oi.id
order by oi.created_at;

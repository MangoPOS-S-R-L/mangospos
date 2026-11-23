-- e-CF de SUBCUENTA (cuenta dividida) que se declararon con las líneas de
-- TODA la mesa (emit-document cargaba order_items por orden, sin check_id).
-- Ej.: LA PENDA E310000000008 (15-nov) cobró 3,548.16 y la DGII tiene 6,630.08.
-- SOLO LEE. UNA tabla, por negocio y tipo. «de más» = líneas de las OTRAS
-- subcuentas de la misma orden (no anuladas), que entraron en este e-CF.
select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fd.ncf_type::text as tipo,
       count(*) as ecf_afectados,
       count(*) filter (where fd.ecf_status = 'accepted') as aceptados,
       round(sum(fd.total), 2) as cobrado_en_esas_subcuentas,
       round(sum(x.base_de_mas), 2) as base_declarada_de_mas,
       round(sum(x.itbis_de_mas), 2) as itbis_declarado_de_mas,
       to_char(min(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY') as primero,
       to_char(max(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY') as ultimo
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
cross join lateral (
  select count(*) as lineas,
         coalesce(sum(coalesce(oi.subtotal, 0) - coalesce(oi.discounts, 0)), 0) as base_de_mas,
         coalesce(sum(coalesce(oi.tax, 0)), 0) as itbis_de_mas
  from public.order_items oi
  where oi.order_id = fd.order_id
    and oi.status <> 'void'
    and oi.check_id is distinct from fd.check_id
) x
where fd.is_electronic
  and fd.check_id is not null
  and fd.alanube_document_id is not null
  and fd.ncf_type::text not in ('E33', 'E34')
  and x.lineas > 0
group by 1, 2
order by 1, 2;

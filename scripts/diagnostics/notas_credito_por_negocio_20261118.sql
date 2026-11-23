-- Notas de crédito emitidas (E34 electrónicas y B04 de papel), por negocio.
-- SOLO LEE. Una fila por nota, con el comprobante que modifica. La columna
-- original_de_subcuenta marca si ese original es de cuenta dividida y si
-- declaró la mesa completa (emit-document antes del arreglo del 18-nov).
-- Sin negocios de prueba (cristian, Vistamar, Prueba).
select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       n.ncf_number as nota,
       to_char(n.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as emitida,
       n.total as total_nota,
       n.status as estado_nota,
       n.ecf_status as estado_dgii,
       n.modification_code as codigo,
       left(coalesce(n.modification_reason, ''), 80) as motivo,
       o.ncf_number as original,
       o.total as total_original,
       o.status as estado_original,
       case
         when o.id is null then 'sin original'
         when o.check_id is null then 'no'
         when exists (select 1 from public.order_items oi
                      where oi.order_id = o.order_id
                        and oi.status <> 'void'
                        and oi.check_id is distinct from o.check_id) then 'sí: declaró la mesa'
         else 'sí'
       end as original_de_subcuenta,
       left(coalesce(n.last_error, ''), 120) as error
from public.fiscal_documents n
join public.businesses b on b.id = n.business_id
left join public.fiscal_documents o on o.id = n.related_document_id
where n.ncf_type::text in ('E34', 'B04')
  and n.business_id not in (
    '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
    '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
    '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
  )
order by negocio, n.issued_at;

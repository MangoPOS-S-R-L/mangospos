-- Estado de las notas correctivas (20261118_0001): una fila por nota. SOLO LEE.
select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       n.ncf_number as nota,
       o.ncf_number as original,
       n.total,
       n.ecf_status as estado_dgii,
       ob.status as cola,
       ob.attempts as intentos,
       left(coalesce(n.last_error, ob.error, ''), 200) as error,
       to_char(n.issued_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as emitida
from public.fiscal_documents n
join public.businesses b on b.id = n.business_id
left join public.fiscal_documents o on o.id = n.related_document_id
left join public.alanube_emit_outbox ob on ob.fiscal_document_id = n.id
where n.ecf_line_scope = 'excess_of_related'
order by negocio, n.ncf_number;

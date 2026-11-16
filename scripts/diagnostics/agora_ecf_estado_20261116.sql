-- LA COCINA MEXICANA AUTENTICA — AGORA SANTIAGO CENTER emitió hoy 3 e-CF
-- (E320000000001–003, 16-nov 12:54–12:59) que NO se encolaron:
-- «business_alanube_settings missing». Solo lee.
--
-- Una fila por sucursal de La Cocina Mexicana, para comparar Agora con las
-- otras: RNC de la POS y del alta, si la DGII ya autorizó, empresa en Alanube,
-- switch e-CF, predefinido y secuencias E.

select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as sucursal,
       b.id as business_id,
       fs.rnc as rnc_pos,
       o.rnc as rnc_alta,
       fs.ecf_enabled as switch_ecf,
       fs.default_ncf_type as predefinido,
       (select string_agg(s.environment || ' / ' || s.mode || ' / ' || s.alanube_company_id, ' | ')
          from public.business_alanube_settings s where s.business_id = b.id) as alanube_activa,
       o.alanube_company_id as empresa_alta,
       to_char(o.dgii_authorized_at, 'DD/MM/YY') as dgii_autorizo,
       to_char(o.postulation_signed_at, 'DD/MM/YY') as postulacion,
       to_char(o.simulation_set_generated_at, 'DD/MM/YY') as simulacion,
       (select string_agg(
                 q.ncf_type::text || ' ' || q.range_start || '-' || q.range_end || ' usado ' || q.current_number
                   || coalesce(' vence ' || q.expiration_date::text, '')
                   || case when q.is_active then '' else ' (inactiva)' end
                   || ' cargada ' || to_char(q.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                 ', ' order by q.ncf_type::text)
          from public.ncf_sequences q
         where q.business_id = b.id and q.ncf_type::text like 'E%') as secuencias_e,
       (select count(*) from public.fiscal_documents d
         where d.business_id = b.id and d.is_electronic and d.status = 'active') as e_emitidos
from public.businesses b
left join public.fiscal_settings fs on fs.business_id = b.id
left join public.ecf_onboarding o on o.business_id = b.id
where b.business_name ilike '%COCINA MEXICANA%'
order by (b.id = '6e18428f-fdd6-4c58-af0e-dae2403fbf1d') desc, sucursal;

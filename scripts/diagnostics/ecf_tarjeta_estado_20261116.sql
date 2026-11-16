-- Ajustes → Comprobantes fiscales → tarjeta "Facturación electrónica".
-- La tarjeta dice "Conviértete en emisor electrónico" (etapa none) solo si
-- ecf-onboarding/request_status NO encuentra para ese negocio:
--   * fila en ecf_onboarding con requested_at o alanube_company_id, NI
--   * fila en business_alanube_settings.
-- Dice "Facturación electrónica activa" si hay business_alanube_settings con
-- mode <> 'physical' Y fiscal_settings.ecf_enabled = true.
--
-- Lista todo negocio con alguna señal de e-CF y lo que la tarjeta debería ver.
-- Solo lectura.

SET max_parallel_workers_per_gather = 0;

with bas as (
  select business_id,
         count(*) as filas_alanube,
         bool_or(mode <> 'physical') as provisionado,
         string_agg(environment || ' / ' || mode || ' / ' || alanube_company_id, ' | ') as alanube
  from public.business_alanube_settings
  group by business_id
),
onb as (
  select business_id, requested_at, alanube_company_id, dgii_authorized_at
  from public.ecf_onboarding
  where business_id is not null
),
seq as (
  select business_id,
         string_agg(
           ncf_type::text || ' ' || current_number || '/' || range_end
             || coalesce(' vence ' || expiration_date::text, '')
             || case when is_active then '' else ' (inactiva)' end,
           ', ' order by ncf_type::text
         ) as secuencias_e
  from public.ncf_sequences
  where ncf_type::text like 'E%'
  group by business_id
),
docs as (
  select business_id,
         count(*) filter (where ecf_status = 'accepted') as e_aceptados,
         count(*) filter (where ecf_status = 'pending')  as e_pendientes,
         max(created_at)                                 as ultimo_e
  from public.fiscal_documents
  where is_electronic = true and status = 'active'
  group by business_id
)
select
  b.business_name || coalesce(' — ' || b.branch_name, '') as negocio,
  b.id                                     as business_id,
  case
    when coalesce(bas.provisionado, false) and fs.ecf_enabled is true then 'active'
    when onb.requested_at is null and onb.alanube_company_id is null and bas.business_id is null then 'none (Conviértete)'
    else 'en proceso'
  end                                      as tarjeta_deberia_decir,
  fs.ecf_enabled                           as switch_ecf,
  bas.filas_alanube,
  bas.alanube                              as alanube_env_modo_ulid,
  onb.requested_at                         as solicitud,
  onb.alanube_company_id                   as ulid_en_solicitud,
  onb.dgii_authorized_at                   as dgii_autorizo,
  seq.secuencias_e,
  docs.e_aceptados,
  docs.e_pendientes,
  docs.ultimo_e
from public.businesses b
left join public.fiscal_settings fs on fs.business_id = b.id
left join bas  on bas.business_id  = b.id
left join onb  on onb.business_id  = b.id
left join seq  on seq.business_id  = b.id
left join docs on docs.business_id = b.id
where fs.ecf_enabled is true
   or bas.business_id  is not null
   or onb.business_id  is not null
   or seq.business_id  is not null
   or docs.business_id is not null
order by tarjeta_deberia_decir, b.business_name, b.branch_name;

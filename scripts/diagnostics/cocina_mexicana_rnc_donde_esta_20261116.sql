-- LA COCINA MEXICANA (Los Jardines y REAL FOOD PARK): dónde está guardado el
-- RNC y los datos de la postulación e-CF (16-nov-2026). El dueño cambió el RNC
-- en Alanube y hay que cambiarlo en todas partes de MangoPOS.
--
-- SOLO LEE. Pegar en el SQL Editor: UNA tabla (negocio, orden, donde, detalle).
--   1 fiscal_settings        → lo que usa la POS y lo que viaja como emisor en cada e-CF
--   2 ecf_onboarding         → borrador de la postulación (panel de admin)
--   3 postulación firmada    → qué documentos ya se firmaron con el RNC de ese momento
--   4 business_alanube_settings → con qué empresa de Alanube emite
--   5 set de pruebas         → casos cargados y cuántos traen el RNC adentro
--   6 secuencias E / e-CF emitidos

with neg as (
  select b.id, btrim(coalesce(b.business_name, '') ||
         coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')) as nombre
  from public.businesses b
  where b.business_name ilike '%COCINA MEXICANA%'
),
fs as (
  select n.id, regexp_replace(coalesce(f.rnc, ''), '\D', '', 'g') as rnc
  from neg n left join public.fiscal_settings f on f.business_id = n.id
)
select n.nombre as negocio, 1 as orden, 'fiscal_settings' as donde,
       format('RNC %s · razón social %s · e-CF %s · predefinido %s',
              coalesce(f.rnc, '—'), coalesce(f.business_legal_name, '—'),
              case when f.ecf_enabled then 'ON' else 'off' end,
              coalesce(f.default_ncf_type::text, '—')) as detalle
from neg n left join public.fiscal_settings f on f.business_id = n.id
union all
select n.nombre, 2, 'ecf_onboarding (borrador)',
       coalesce(format('RNC %s · razón social %s · comercial %s · dirección %s · %s, %s · correo %s · tel %s · representante %s',
              coalesce(o.rnc, '—'), coalesce(o.legal_name, '—'), coalesce(o.trade_name, '—'),
              coalesce(o.fiscal_address, '—'), coalesce(o.province, '—'), coalesce(o.municipality, '—'),
              coalesce(o.email, '—'), coalesce(o.phone, '—'), coalesce(o.legal_rep_name, '—')), 'sin alta')
from neg n left join public.ecf_onboarding o on o.business_id = n.id
union all
select n.nombre, 3, 'postulación / certificación',
       coalesce(format('empresa Alanube %s (%s %s) · postulación firmada %s · declaración %s · roles %s · DGII autorizó %s · set datos %s · set aprobaciones %s · simulación %s',
              coalesce(o.alanube_company_id, '—'), coalesce(o.company_linked_via, '—'),
              coalesce(to_char(o.company_linked_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), ''),
              coalesce(to_char(o.postulation_signed_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.declaration_signed_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.roles_signed_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.dgii_authorized_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.test_set_loaded_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.approval_set_loaded_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no'),
              coalesce(to_char(o.simulation_set_generated_at at time zone 'America/Santo_Domingo', 'DD/MM/YY'), 'no')), 'sin alta')
from neg n left join public.ecf_onboarding o on o.business_id = n.id
union all
select n.nombre, 4, 'business_alanube_settings',
       coalesce((select format('empresa %s · modo %s · certificación %s', s.alanube_company_id, s.mode, s.certification_status)
                 from public.business_alanube_settings s where s.business_id = n.id), 'sin activar')
from neg n
union all
select n.nombre, 5, 'set de pruebas',
       coalesce((select format('%s casos (%s) · estados: %s · con el RNC de fiscal_settings adentro: %s · firmados: %s',
                        count(*),
                        string_agg(distinct c.kind, '/'),
                        (select string_agg(x.status || ' ' || x.n, ', ') from (
                           select c2.status, count(*) n from public.ecf_test_set_cases c2
                           where c2.business_id = n.id group by c2.status) x),
                        count(*) filter (where f.rnc <> '' and c.fields::text like '%' || f.rnc || '%'),
                        count(*) filter (where c.signed_xml is not null))
                 from public.ecf_test_set_cases c where c.business_id = n.id
                 having count(*) > 0), 'sin casos')
from neg n join fs f on f.id = n.id
union all
select n.nombre, 6, 'secuencias E / e-CF emitidos',
       coalesce((select string_agg(format('%s %s–%s (último %s)%s', q.ncf_type, q.range_start, q.range_end, q.current_number,
                                          case when coalesce(q.is_active, false) then '' else ' apagada' end), ', ' order by q.ncf_type::text)
                 from public.ncf_sequences q where q.business_id = n.id and q.ncf_type::text like 'E%'), 'sin series E')
       || ' · e-CF emitidos: ' ||
       (select count(*)::text from public.fiscal_documents d where d.business_id = n.id and d.ncf_number like 'E%')
from neg n
order by 1, 2;

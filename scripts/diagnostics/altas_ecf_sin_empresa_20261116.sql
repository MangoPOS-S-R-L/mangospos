-- ¿De qué negocio era el «Ya hay una empresa con ese RNC en Alanube»? (16-nov-2026)
--
-- SOLO LEE. Altas e-CF del panel que todavía NO tienen empresa de Alanube
-- vinculada (las 15 más recientes) y quién más usa ese RNC en MangoPOS.
-- Si «otros negocios» y «empresa en uso» salen vacíos, la empresa de Alanube
-- se creó fuera de MangoPOS (portal, otro proveedor): se vincula con
-- «Buscar por RNC» → «Vincular», y eso funcionaba también antes del cambio.

with altas as (
  select o.business_id, o.external_request_id,
         regexp_replace(coalesce(nullif(o.rnc, ''), fs.rnc, ''), '\D', '', 'g') as rnc,
         coalesce(nullif(btrim(coalesce(b.business_name, '') ||
                  coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')), ''),
                  er.legal_name, '(sin nombre)') as nombre,
         o.updated_at
  from public.ecf_onboarding o
  left join public.businesses b on b.id = o.business_id
  left join public.fiscal_settings fs on fs.business_id = o.business_id
  left join public.external_ecf_requests er on er.id = o.external_request_id
  where o.alanube_company_id is null
)
select a.nombre as alta,
       a.rnc,
       to_char(a.updated_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as ultimo_cambio,
       coalesce((select string_agg(coalesce(b2.business_name, '') ||
                                   coalesce(' — ' || nullif(btrim(b2.branch_name), ''), ''), ' | ')
                 from public.fiscal_settings fs2
                 join public.businesses b2 on b2.id = fs2.business_id
                 where regexp_replace(coalesce(fs2.rnc, ''), '\D', '', 'g') = a.rnc
                   and fs2.business_id is distinct from a.business_id), '—') as otros_negocios_con_ese_rnc,
       coalesce((select string_agg(left(bas.alanube_company_id, 10) || '… en ' || coalesce(b3.business_name, ''), ' | ')
                 from public.business_alanube_settings bas
                 join public.fiscal_settings fs3 on fs3.business_id = bas.business_id
                 join public.businesses b3 on b3.id = bas.business_id
                 where regexp_replace(coalesce(fs3.rnc, ''), '\D', '', 'g') = a.rnc), '—') as empresa_alanube_en_uso,
       coalesce((select string_agg(coalesce(er2.legal_name, er2.id::text), ' | ')
                 from public.external_ecf_requests er2
                 where regexp_replace(coalesce(er2.rnc, ''), '\D', '', 'g') = a.rnc
                   and er2.id is distinct from a.external_request_id), '—') as solicitudes_de_otra_app
from altas a
where a.rnc <> ''
order by a.updated_at desc
limit 15;

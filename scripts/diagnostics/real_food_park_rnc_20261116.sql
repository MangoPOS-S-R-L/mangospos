-- REAL FOOD PARK (negocio «LA COCINA MEXICANA AUTENTICA — REAL FOOD PARK»):
-- le pusieron por error el RNC de Adriana (132261682, el de Los Jardines) y su
-- serie E32 1–1000. Lleva OTRO RNC (dueño, 16-nov-2026).
--
-- Pegar completo en el SQL Editor. La tabla que sale es el estado de REAL FOOD
-- PARK.
--   · Con v_rnc_nuevo VACÍO: SOLO LEE (para ver qué tiene antes de cambiar).
--   · Con el RNC puesto: ESCRIBE
--       1) apaga sus series E (son la autorización de Adriana; no le sirven con
--          otro RNC). Solo si no emitió ningún e-CF. No se borran.
--       2) pone el RNC nuevo (solo dígitos) y, si se llena, la razón social.
--     Correrlo dos veces no cambia nada.
--
-- Las series B (papel) NO se tocan: si también vinieron copiadas de Adriana,
-- las filas «series» y «comprobantes» lo muestran y se decide aparte.

do $$
declare
  v_rnc_nuevo     text := '';   -- ← RNC correcto de REAL FOOD PARK (9 u 11 dígitos)
  v_razon_social  text := '';   -- ← razón social de ese RNC (vacío = no se cambia)
  v_rfp           uuid;
  v_rnc           text;
begin
  -- Exactamente un negocio (si no, STRICT aborta todo).
  select b.id into strict v_rfp
  from public.businesses b
  where b.branch_name ilike '%REAL FOOD PARK%'
    and b.business_name ilike '%COCINA MEXICANA%';

  v_rnc := regexp_replace(coalesce(v_rnc_nuevo, ''), '\D', '', 'g');
  if v_rnc = '' then
    raise notice 'Sin RNC nuevo: solo lectura.';
    return;
  end if;
  if v_rnc !~ '^([0-9]{9}|[0-9]{11})$' then
    raise exception 'El RNC nuevo (%) no tiene 9 u 11 dígitos.', v_rnc_nuevo;
  end if;
  if v_rnc = '132261682' then
    raise exception 'Ese es el RNC de Adriana (Los Jardines), justo el que está mal.';
  end if;

  if exists (select 1 from public.fiscal_documents
             where business_id = v_rfp and ncf_number like 'E%') then
    raise exception 'REAL FOOD PARK ya emitió e-CF con el RNC de Adriana: revisar a mano antes de cambiar.';
  end if;

  -- 1) Series E de Adriana: apagadas (quedan a la vista).
  update public.ncf_sequences
     set is_active = false
   where business_id = v_rfp
     and ncf_type::text like 'E%'
     and coalesce(is_active, false);

  -- 2) RNC y razón social.
  update public.fiscal_settings
     set rnc = v_rnc,
         business_legal_name = coalesce(nullif(btrim(v_razon_social), ''), business_legal_name)
   where business_id = v_rfp;
  if not found then
    raise exception 'REAL FOOD PARK no tiene fiscal_settings.';
  end if;
end $$;

with rfp as (
  select b.id, b.business_name, b.branch_name
  from public.businesses b
  where b.branch_name ilike '%REAL FOOD PARK%'
    and b.business_name ilike '%COCINA MEXICANA%'
),
lj as (
  select fs.business_id as id, fs.business_legal_name
  from public.fiscal_settings fs
  join public.businesses b on b.id = fs.business_id
  where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = '132261682'
    and b.branch_name ilike '%Los Jardines%'
)
select 1 as orden, 'REAL FOOD PARK' as que,
       format('id %s · RNC %s%s · razón social %s%s · e-CF %s · predefinido %s',
              r.id, coalesce(fs.rnc, '—'),
              case when regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = '132261682'
                   then ' (EL DE ADRIANA: falta cambiarlo)' else '' end,
              coalesce(fs.business_legal_name, '—'),
              case when fs.business_legal_name is not distinct from (select business_legal_name from lj)
                   then ' (la misma de Los Jardines)' else '' end,
              case when fs.ecf_enabled then 'ON' else 'off' end,
              coalesce(fs.default_ncf_type::text, '—')) as detalle
from rfp r
left join public.fiscal_settings fs on fs.business_id = r.id
union all
select 2, 'series',
       coalesce(string_agg(format('%s %s–%s (último %s)%s', s.ncf_type, s.range_start, s.range_end, s.current_number,
                                  case when coalesce(s.is_active, false) then '' else ' APAGADA' end),
                           ', ' order by s.ncf_type::text, s.serie), 'ninguna')
from public.ncf_sequences s
where s.business_id = (select id from rfp)
union all
select 3, 'comprobantes emitidos',
       coalesce(string_agg(format('%s: %s (%s → %s)', t.ncf_type, t.n, t.primero, t.ultimo), ' · ' order by t.ncf_type), 'ninguno')
from (
  select fd.ncf_type::text as ncf_type, count(*) as n,
         to_char(min(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YY') as primero,
         to_char(max(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YY') as ultimo
  from public.fiscal_documents fd
  where fd.business_id = (select id from rfp)
  group by fd.ncf_type
) t
union all
select 4, 'NCF repetidos con Los Jardines',
       count(*)::text || coalesce(' · ej.: ' || min(a.ncf_number), '')
from public.fiscal_documents a
join public.fiscal_documents b on b.ncf_number = a.ncf_number
where a.business_id = (select id from rfp)
  and b.business_id = (select id from lj)
union all
select 5, 'alta e-CF en el panel',
       coalesce((select format('RNC del borrador %s · empresa Alanube %s',
                               coalesce(o.rnc, '—'), coalesce(o.alanube_company_id, 'ninguna'))
                 from public.ecf_onboarding o where o.business_id = (select id from rfp)), 'sin alta')
order by 1;

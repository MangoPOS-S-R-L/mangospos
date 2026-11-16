-- Antes de aplicar 20261116_0001_ecf_shared_company_branches.sql
-- (sucursales con el mismo RNC comparten la empresa de Alanube).
--
-- SOLO LEE. Pegar en el SQL Editor: UNA tabla (orden, que, detalle).
--   1    UNIQUE que la migración va a quitar (deben salir los 2).
--   2    Familias de RNC: negocios que comparten RNC, con su estado e-CF.
--   3    Rangos E por emitir que YA se cruzan entre sucursales del mismo RNC
--        (el candado los bloquearía en la próxima edición: hay que partirlos).
--   4    e-NCF ya emitidos REPETIDOS entre sucursales del mismo RNC (la DGII
--        rechaza el segundo). Debe ser 0.

with fam as (
  select regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') as rnc, fs.business_id
  from public.fiscal_settings fs
  where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') <> ''
),
multi as (
  select rnc from fam group by rnc having count(*) > 1
),
etiqueta as (
  select b.id, btrim(coalesce(b.business_name, '') ||
         coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')) as nombre
  from public.businesses b
),
seq as (
  select f.rnc, s.business_id, s.ncf_type::text as tipo,
         greatest(s.range_start, s.current_number + 1) as lo, s.range_end as hi
  from public.ncf_sequences s
  join fam f on f.business_id = s.business_id
  join multi m on m.rnc = f.rnc
  where s.ncf_type::text like 'E%'
    and coalesce(s.is_active, false)
    and greatest(s.range_start, s.current_number + 1) <= s.range_end
)
select 1 as orden, 'UNIQUE a quitar' as que,
       coalesce(string_agg(c.conrelid::regclass::text || '.' || c.conname, ' · '), 'ninguno (¿ya aplicada?)') as detalle
from pg_constraint c
join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
where c.contype = 'u'
  and c.conrelid in ('public.business_alanube_settings'::regclass, 'public.ecf_onboarding'::regclass)
  and array_length(c.conkey, 1) = 1
  and a.attname = 'alanube_company_id'
union all
select 2, 'RNC ' || m.rnc,
       string_agg(format('%s [e-CF %s · Alanube %s · E activas: %s]',
                  coalesce(nullif(e.nombre, ''), f.business_id::text),
                  case when fs.ecf_enabled then 'ON' else 'off' end,
                  coalesce(bas.mode || ' ' || left(bas.alanube_company_id, 8) || '…', 'sin activar'),
                  coalesce((select string_agg(format('%s %s–%s', q.tipo, q.lo, q.hi), ', ' order by q.tipo)
                            from seq q where q.business_id = f.business_id), '—')),
                  ' | ' order by e.nombre)
from multi m
join fam f on f.rnc = m.rnc
join public.fiscal_settings fs on fs.business_id = f.business_id
left join etiqueta e on e.id = f.business_id
left join public.business_alanube_settings bas on bas.business_id = f.business_id
group by m.rnc
union all
select 3, 'CRUCE ' || a.tipo || ' RNC ' || a.rnc,
       format('%s (%s–%s) con %s (%s–%s)',
              coalesce(nullif(ea.nombre, ''), a.business_id::text), a.lo, a.hi,
              coalesce(nullif(eb.nombre, ''), b.business_id::text), b.lo, b.hi)
from seq a
join seq b on b.rnc = a.rnc and b.tipo = a.tipo and a.business_id < b.business_id
left join etiqueta ea on ea.id = a.business_id
left join etiqueta eb on eb.id = b.business_id
where a.lo <= b.hi and b.lo <= a.hi
union all
select 4, 'e-NCF repetidos entre sucursales',
       count(*)::text || coalesce(' · ej.: ' || min(x.ncf_number), '')
from (
  select fd.ncf_number
  from public.fiscal_documents fd
  join fam f on f.business_id = fd.business_id
  join multi m on m.rnc = f.rnc
  where fd.ncf_number like 'E%'
  group by f.rnc, fd.ncf_number
  having count(distinct fd.business_id) > 1
) x
order by 1, 2;

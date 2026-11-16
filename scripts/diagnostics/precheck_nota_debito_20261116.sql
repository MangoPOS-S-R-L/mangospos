-- Antes de publicar la nota de débito (E33/B03): 20261116_0003 + emit-document.
--
-- OJO: el emit-document del repo (el que sabe mandar E33) es el de
-- 20261010_0009 (envíos «inciertos»). El VIVO es anterior (e881a181). Si la 0009
-- NO está aplicada, publicar ese emit-document rompe TODA la emisión e-CF
-- (le faltan columnas en alanube_emit_outbox). Por eso esta consulta va
-- primero.
--
-- SOLO LEE. Pegar en el SQL Editor: UNA tabla (orden, que, detalle).
--   1  Columnas de 0009 en alanube_emit_outbox (deben estar las 9).
--   2  Estado 'uncertain' permitido en la cola (0009).
--   3  fn_alanube_adopt_uncertain con p_company_rnc (20261105_0001, la usa el webhook).
--   4  Tipos B03/E33 en el enum ncf_type (20261104_0001).
--   5  fiscal_document_items y su policy de lectura (ahí van los cargos).
--   6  fn_issue_debit_note (20261116_0003).
--   7  Negocios con secuencia E33/B03 cargada (con o sin vencimiento).

select 1 as orden, 'columnas 0009 en la cola' as que,
       format('%s de 9%s', count(*),
              coalesce(' · faltan: ' || nullif(array_to_string(array(
                select c from unnest(array['send_started_at','lease_expires_at','last_http_status',
                  'last_outcome','response','resolution','resolution_note','resolved_by','resolved_at']) c
                where not exists (select 1 from information_schema.columns
                                  where table_schema = 'public' and table_name = 'alanube_emit_outbox'
                                    and column_name = c)), ', '), ''), '')) as detalle
from information_schema.columns
where table_schema = 'public' and table_name = 'alanube_emit_outbox'
  and column_name in ('send_started_at','lease_expires_at','last_http_status','last_outcome',
                      'response','resolution','resolution_note','resolved_by','resolved_at')
union all
select 2, 'estado uncertain en la cola',
       coalesce((select string_agg(pg_get_constraintdef(c.oid), ' | ')
                 from pg_constraint c
                 where c.conrelid = 'public.alanube_emit_outbox'::regclass and c.contype = 'c'
                   and pg_get_constraintdef(c.oid) ilike '%status%'), 'sin CHECK de status')
union all
select 3, 'fn_alanube_adopt_uncertain',
       coalesce((select string_agg(p.oid::regprocedure::text, ' | ')
                 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'fn_alanube_adopt_uncertain'), 'NO EXISTE')
union all
select 4, 'enum ncf_type B03/E33',
       (select string_agg(e.enumlabel, ', ' order by e.enumsortorder)
        from pg_enum e join pg_type t on t.oid = e.enumtypid
        where t.typname = 'ncf_type' and e.enumlabel in ('B03', 'E33'))
union all
select 5, 'fiscal_document_items',
       case when to_regclass('public.fiscal_document_items') is null then 'NO EXISTE'
            else 'existe · policies: ' || coalesce((select string_agg(policyname, ', ') from pg_policies
                                                    where schemaname = 'public' and tablename = 'fiscal_document_items'), 'ninguna')
       end
union all
select 6, 'fn_issue_debit_note',
       coalesce((select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'fn_issue_debit_note' limit 1), 'sin aplicar (20261116_0003)')
union all
select 7, 'secuencias E33/B03 cargadas',
       coalesce((select string_agg(format('%s %s (%s)', coalesce(b.business_name, s.business_id::text), s.ncf_type,
                                          coalesce(to_char(s.expiration_date, 'DD/MM/YYYY'), 'SIN vencimiento')), ' | ')
                 from public.ncf_sequences s left join public.businesses b on b.id = s.business_id
                 where s.ncf_type::text in ('E33', 'B03') and coalesce(s.is_active, false)), 'ninguna')
order by 1;

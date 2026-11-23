-- Antes de publicar compras (E41/B11) y gastos menores (E43/B13): 20261116_0006
-- + emit-document. Cubre también lo de la nota de débito (20261116_0003), que
-- sale en el MISMO despliegue de emit-document.
--
-- OJO: el emit-document del repo es el de 20261010_0009 (envíos «inciertos»).
-- Si la 0009 NO está aplicada, publicarlo rompe TODA la emisión e-CF (le
-- faltan columnas en alanube_emit_outbox). Por eso esta consulta va primero.
--
-- SOLO LEE. Pegar en el SQL Editor: UNA tabla (orden, que, detalle).
--   1  Columnas de 0009 en alanube_emit_outbox (deben estar las 9).
--   2  fn_alanube_adopt_uncertain con p_company_rnc (20261105_0001).
--   3  Tipos B11/B13/E41/E43 en el enum ncf_type (20261104_0001).
--   4  purchase_orders.ncf y supplier_credits.ncf (20260814_0003): ahí queda el NCF.
--   5  Columnas nuevas en fiscal_documents / fiscal_document_items (20261116_0006).
--   6  fn_issue_debit_note (20261116_0003) y fn_issue_expense_document (20261116_0006).
--   7  Negocios con secuencia E41/E43/B11/B13 cargada (con o sin vencimiento).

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
select 2, 'fn_alanube_adopt_uncertain',
       coalesce((select string_agg(p.oid::regprocedure::text, ' | ')
                 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'fn_alanube_adopt_uncertain'), 'NO EXISTE')
union all
select 3, 'enum ncf_type B11/B13/E41/E43',
       coalesce((select string_agg(e.enumlabel, ', ' order by e.enumsortorder)
                 from pg_enum e join pg_type t on t.oid = e.enumtypid
                 where t.typname = 'ncf_type' and e.enumlabel in ('B11', 'B13', 'E41', 'E43')), 'NINGUNO')
union all
select 4, 'NCF en compras y CxP',
       format('purchase_orders.ncf: %s · supplier_credits.ncf: %s',
              case when exists (select 1 from information_schema.columns where table_schema = 'public'
                                  and table_name = 'purchase_orders' and column_name = 'ncf') then 'sí' else 'NO' end,
              case when exists (select 1 from information_schema.columns where table_schema = 'public'
                                  and table_name = 'supplier_credits' and column_name = 'ncf') then 'sí' else 'NO' end)
union all
select 5, 'columnas 20261116_0006',
       format('%s de 7%s', count(*), case when count(*) = 0 then ' (sin aplicar)' else '' end)
from information_schema.columns
where table_schema = 'public'
  and ((table_name = 'fiscal_documents'
        and column_name in ('payment_type', 'itbis_withheld', 'isr_withheld', 'purchase_order_id'))
    or (table_name = 'fiscal_document_items'
        and column_name in ('good_service', 'itbis_withheld', 'isr_withheld')))
union all
select 6, 'funciones de emisión',
       format('fn_issue_debit_note: %s · fn_issue_expense_document: %s',
              case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                where n.nspname = 'public' and p.proname = 'fn_issue_debit_note')
                   then 'sí' else 'sin aplicar (20261116_0003)' end,
              case when exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                where n.nspname = 'public' and p.proname = 'fn_issue_expense_document')
                   then 'sí' else 'sin aplicar (20261116_0006)' end)
union all
select 7, 'secuencias E41/E43/B11/B13 cargadas',
       coalesce((select string_agg(format('%s %s (%s)', coalesce(b.business_name, s.business_id::text), s.ncf_type,
                                          case when s.ncf_type::text like 'E%'
                                               then coalesce(to_char(s.expiration_date, 'DD/MM/YYYY'), 'SIN vencimiento')
                                               else 'papel' end), ' | ')
                 from public.ncf_sequences s left join public.businesses b on b.id = s.business_id
                 where s.ncf_type::text in ('E41', 'E43', 'B11', 'B13') and coalesce(s.is_active, false)), 'ninguna')
order by 1;

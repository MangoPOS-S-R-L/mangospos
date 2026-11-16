-- Antes de aplicar 20261116_0002_sales_note_manual_no_cycle.sql.
-- SOLO LEE. Pegar en el SQL Editor: UNA tabla (orden, que, detalle).
--   1  Triggers del contador. Deben salir trg_account_sales_note_cycle (en
--      sales_notes y fiscal_documents) y trg_guard_sales_note_counter.
--   2  La función que la migración desconecta, tal como está VIVA. Debe solo
--      sumar/reiniciar business_settings.sales_note_count; si hace otra cosa,
--      parar y avisar.
--   3  Negocios con la nota de venta encendida y su contador de hoy.

select 1 as orden, 'triggers del contador' as que,
       coalesce(string_agg(format('%s en %s → %s', t.tgname, t.tgrelid::regclass, p.proname), ' · '
                           order by t.tgname, t.tgrelid::regclass::text), 'ninguno (¿20261008_0002 sin aplicar?)') as detalle
from pg_trigger t
join pg_proc p on p.oid = t.tgfoid
where t.tgname in ('trg_account_sales_note_cycle', 'trg_guard_sales_note_counter')
  and not t.tgisinternal
union all
select 2, 'fn_account_sales_note_cycle (viva)',
       coalesce((select left(regexp_replace(pg_get_functiondef(p.oid), '\s+', ' ', 'g'), 900)
                 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = 'fn_account_sales_note_cycle'), 'no existe')
union all
select 3, 'nota de venta encendida',
       count(*)::text || coalesce(' · ' || string_agg(format('%s (contador %s de %s)',
                      coalesce(b.business_name, bs.business_id::text), bs.sales_note_count, bs.sales_note_limit),
                      ' | ' order by b.business_name), '')
from public.business_settings bs
left join public.businesses b on b.id = bs.business_id
where coalesce(bs.sales_note_enabled, false)
order by 1;

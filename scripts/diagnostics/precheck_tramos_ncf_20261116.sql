-- Antes de aplicar 20261116_0007 (tramos e-NCF en cola). SOLO LEE.
-- Pegar en el SQL Editor: UNA tabla (orden, que, detalle).
--   1  generate_ncf vivo = el del repo (huella del cuerpo).
--        «se puede aplicar» -> adelante · «YA APLICADA» -> listo
--        «DISTINTO»      -> NO aplicar: pegar la fila 9 para compararla.
--   2  Candado de rangos (trigger de 20261116_0001): igual, con su huella.
--   3  Negocios con 2+ filas ACTIVAS del mismo tipo con números (informativo:
--      0007 sigue usando la misma fila que hoy; no cambia nada para ellos).
--   4  Filas activas por dispositivo (el modo sin internet está apagado: 0).
--   5  RNC que comparten varias sucursales con series E (los que van a repartir).
--   6  Tabla de tramos.
--   9  Definición viva de generate_ncf (solo si la fila 1 dice DISTINTO).

select 1 as orden, 'generate_ncf vivo' as que,
       coalesce((select case md5(p.prosrc)
                          when '6d1ef410d72fa6fb2cf9d2a21a848430' then 'igual al repo (20260506_0003): se puede aplicar'
                          when 'f0ab85c7a0302fbe23e6abae509162ee' then 'la de prod revisada el 17-nov (misma lógica que el repo): se puede aplicar'
                          when '6b41fd915c574d70431aa6a1b49993d2' then 'YA APLICADA (20261116_0007)'
                          else 'DISTINTO al repo (' || md5(p.prosrc) || '): NO aplicar, ver fila 9'
                        end
                 from pg_proc p
                 where p.oid = to_regprocedure('public.generate_ncf(uuid, public.ncf_type)')), 'NO EXISTE') as detalle
union all
select 2, 'candado de rangos',
       coalesce((select case md5(p.prosrc)
                          when 'a2e5887b941ea36c6849d2d766acb78c' then '20261116_0001: se puede aplicar'
                          when '72d28655b2d7f6b1adbfa5f1af2a02ce' then '20261116_0007 (ya aplicada)'
                          else 'DISTINTO (' || md5(p.prosrc) || '): NO aplicar sin revisar'
                        end
                        || case when exists (select 1 from pg_trigger
                                             where tgname = 'tg_ncf_sequences_e_branch_overlap' and not tgisinternal)
                                then '' else ' · OJO: falta el trigger' end
                 from pg_proc p
                 where p.oid = to_regprocedure('public.fn_ncf_sequences_e_branch_overlap()')),
                'NO EXISTE: aplicar 20261116_0001 primero')
union all
select 3, 'negocios con 2+ filas activas del mismo tipo',
       coalesce((
         select string_agg(format('%s %s: %s', x.negocio, x.ncf_type, x.filas), ' | ' order by x.negocio, x.ncf_type)
         from (
           select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
                  s.ncf_type::text as ncf_type,
                  string_agg(format('[%s] %s–%s', s.serie,
                                    greatest(s.range_start, s.current_number + 1), s.range_end),
                             ', ' order by s.created_at) as filas
           from public.ncf_sequences s
           join public.businesses b on b.id = s.business_id
           where coalesce(s.is_active, false)
             and s.current_number < s.range_end
           group by 1, 2, s.business_id
           having count(*) > 1
         ) x), 'ninguno')
union all
select 4, 'filas activas por dispositivo',
       (select count(*)::text from public.ncf_sequences s
        where coalesce(s.is_active, false) and s.device_id is not null)
union all
select 5, 'RNC compartidos con series E',
       coalesce((
         select string_agg(format('%s: %s', f.rnc, f.negocios), ' | ' order by f.rnc)
         from (
           select regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') as rnc,
                  string_agg(b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), ''),
                             ', ' order by b.business_name, b.branch_name) as negocios
           from public.fiscal_settings fs
           join public.businesses b on b.id = fs.business_id
           where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') <> ''
             and exists (select 1 from public.ncf_sequences s
                         where s.business_id = fs.business_id and s.ncf_type::text like 'E%')
           group by 1
           having count(*) > 1
         ) f), 'ninguno')
union all
select 6, 'tabla de tramos',
       case when to_regclass('public.ncf_sequence_tranches') is null then 'no existe (se crea)'
            else 'existe' end
union all
select 9, 'definición viva de generate_ncf',
       case when (select md5(p.prosrc) from pg_proc p
                  where p.oid = to_regprocedure('public.generate_ncf(uuid, public.ncf_type)'))
                 in ('6d1ef410d72fa6fb2cf9d2a21a848430', 'f0ab85c7a0302fbe23e6abae509162ee',
                     '6b41fd915c574d70431aa6a1b49993d2')
            then '(no hace falta)'
            else coalesce(pg_get_functiondef(to_regprocedure('public.generate_ncf(uuid, public.ncf_type)')), 'NO EXISTE') end
order by 1;

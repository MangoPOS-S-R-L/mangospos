-- =============================================================================
-- Revisión de RLS y permisos en producción — 17-oct (SOLO LECTURA)
-- =============================================================================
-- Pedido del dueño tras los reportes del 17-oct (comandas dobles, nota copiada a
-- otro producto, comanda «con mi usuario»): confirmar que no falta RLS.
--
-- Una sola tabla:
--   1 SIN RLS    tablas sin RLS que anon o authenticated pueden tocar
--                (cualquiera con sesión ve/escribe las filas de TODOS los negocios)
--   2 ABIERTA    políticas que dejan pasar todo (USING true / sin condición)
--   3 CLAVE      estado de las tablas de ventas, cocina, impresión y caja
--   4 VISTA      vistas que leen con permisos del dueño (sin security_invoker):
--                saltan el RLS de las tablas que consultan
--   5 FUNCIÓN    funciones SECURITY DEFINER que anon (sin sesión) puede ejecutar
-- =============================================================================
with
rel as (
  select c.oid, c.relname, c.relkind, c.relrowsecurity as rls,
         c.relforcerowsecurity as forzado, c.reloptions,
         pg_get_userbyid(c.relowner) as dueno,
         has_table_privilege('anon', c.oid, 'SELECT') as anon_lee,
         has_table_privilege('anon', c.oid, 'INSERT,UPDATE,DELETE') as anon_escribe,
         has_table_privilege('authenticated', c.oid, 'SELECT') as auth_lee,
         has_table_privilege('authenticated', c.oid, 'INSERT,UPDATE,DELETE') as auth_escribe
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relkind in ('r', 'p', 'v', 'm')
),
pol as (
  select p.tablename, p.policyname, p.cmd, p.roles::text[] as roles,
         p.qual, p.with_check, p.permissive
    from pg_policies p
   where p.schemaname = 'public'
),
clave as (
  select t.nombre, t.orden
    from (values
      ('orders', 1), ('order_items', 2), ('order_item_modifiers', 3),
      ('order_item_tax_lines', 4), ('table_sessions', 5), ('dining_tables', 6),
      ('zones', 7), ('print_jobs', 8), ('payments', 9), ('checks', 10),
      ('cash_sessions', 11), ('fiscal_documents', 12), ('change_history', 13),
      ('device_sessions', 14), ('employees', 15), ('user_businesses', 16),
      ('businesses', 17), ('menu_items', 18), ('printers', 19), ('print_areas', 20)
    ) as t(nombre, orden)
),
salida as (
  select 1 as orden, r.relname as k,
         format('%s | RLS APAGADO | anon: %s | authenticated: %s',
                r.relname,
                case when r.anon_escribe then 'LEE Y ESCRIBE'
                     when r.anon_lee then 'lee' else 'nada' end,
                case when r.auth_escribe then 'LEE Y ESCRIBE'
                     when r.auth_lee then 'lee' else 'nada' end) as detalle
    from rel r
   where r.relkind in ('r', 'p')
     and not r.rls
     and (r.anon_lee or r.anon_escribe or r.auth_lee or r.auth_escribe)
  union all
  select 2, p.tablename || p.policyname,
         format('%s | política «%s» | %s | roles %s | %s',
                p.tablename, p.policyname, p.cmd, array_to_string(p.roles, ','),
                case when p.cmd = 'INSERT' then 'deja INSERTAR cualquier fila'
                     else 'deja ' || lower(p.cmd) || ' TODAS las filas' end)
    from pol p
   where p.permissive = 'PERMISSIVE'
     and p.roles && array['public', 'anon', 'authenticated']::text[]
     and (
       (p.cmd <> 'INSERT' and coalesce(btrim(p.qual), 'true') in ('true', '(true)'))
       or (p.cmd = 'INSERT' and coalesce(btrim(p.with_check), 'true') in ('true', '(true)'))
     )
  union all
  select 3, lpad(c.orden::text, 3, '0'),
         case when r.oid is null then format('%s | no existe en esta base', c.nombre)
              else format('%s | %s | RLS %s%s | %s política(s): %s',
                          c.nombre,
                          case r.relkind when 'v' then 'vista' when 'm' then 'vista materializada'
                                         else 'tabla' end,
                          case when r.rls then 'activo' else 'APAGADO' end,
                          case when r.forzado then ' (forzado)' else '' end,
                          (select count(*) from pol p where p.tablename = c.nombre),
                          coalesce((select string_agg(p.cmd || ':' || p.policyname
                                                        || '[' || array_to_string(p.roles, ',') || ']',
                                                      ' · ' order by p.cmd, p.policyname)
                                      from pol p where p.tablename = c.nombre), '-'))
         end
    from clave c
    left join rel r on r.relname = c.nombre
  union all
  select 4, r.relname,
         format('%s | vista de %s sin security_invoker | anon %s | authenticated %s',
                r.relname, r.dueno,
                case when r.anon_lee then 'LEE' else 'no' end,
                case when r.auth_lee then 'lee' else 'no' end)
    from rel r
   where r.relkind in ('v', 'm')
     and (r.anon_lee or r.auth_lee)
     and coalesce(array_to_string(r.reloptions, ','), '') !~* 'security_invoker=(true|on|1)'
  union all
  select 5, p.proname || p.oid::text,
         format('%s | SECURITY DEFINER | anon puede ejecutarla', p.oid::regprocedure::text)
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.prosecdef
     and has_function_privilege('anon', p.oid, 'EXECUTE')
)
select case orden
         when 1 then '1 SIN RLS' when 2 then '2 ABIERTA' when 3 then '3 CLAVE'
         when 4 then '4 VISTA' else '5 FUNCIÓN'
       end as seccion,
       detalle
  from salida
 order by orden, k;

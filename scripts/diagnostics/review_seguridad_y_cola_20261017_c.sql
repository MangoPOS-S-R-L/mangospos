-- =============================================================================
-- Seguridad (2ª vuelta) + nota de la D13 + cola de Medio Tiempo — 17-oct
-- SOLO LECTURA
-- =============================================================================
-- La revisión de RLS mostró ~200 funciones SECURITY DEFINER que anon (sin
-- iniciar sesión, solo con la llave pública que va dentro de la app) puede
-- ejecutar, y 28 vistas que anon puede leer saltándose el RLS. Esto separa las
-- que de verdad son un riesgo: las que NO revisan quién llama.
--
-- Una sola tabla:
--   1 FUNCIÓN    funciones que anon ejecuta y cuyo código no menciona al usuario
--                (auth.uid / auth.jwt / auth.role / negocios del usuario / admin)
--   2 CONTRASEÑA admin_update_user_password(text,text): no está en el repo;
--                definición completa y quién puede ejecutarla
--   3 VISTA      vistas que anon lee con permisos del dueño y si filtran por el
--                usuario (si NO filtran, cualquiera ve todos los negocios)
--   4 D13        Medio Tiempo #304B9405: qué edición escribió «CON FRESA»
--   5 COLA-MT    Medio Tiempo: comandas atascadas en la cola de impresión hoy
--                (35 pendientes que podrían salir solas, tarde)
-- =============================================================================
with
chk as (
  select '(auth\.uid\(\)|auth\.jwt\(\)|auth\.role\(\)|current_user_business_ids'
         '|is_platform_admin|is_super_admin|is_admin|fn_is_|request\.jwt'
         '|fn_current_employee_id|user_businesses)' as re
),
fx as (
  select p.oid, p.oid::regprocedure::text as firma, p.prosrc,
         has_function_privilege('anon', p.oid, 'EXECUTE') as anon_ejecuta,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') as auth_ejecuta
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.prosecdef
     and p.prorettype not in ('trigger'::regtype, 'event_trigger'::regtype)
),
vw as (
  select c.oid, c.relname, pg_get_viewdef(c.oid) as def
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relkind in ('v', 'm')
     and has_table_privilege('anon', c.oid, 'SELECT')
     and coalesce(array_to_string(c.reloptions, ','), '') !~* 'security_invoker=(true|on|1)'
),
mt as (
  select coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id between 'eba1c4b3-0000-0000-0000-000000000000'::uuid
                  and 'eba1c4b3-ffff-ffff-ffff-ffffffffffff'::uuid
   limit 1
),
d13 as (
  select o.id
    from public.orders o
   where o.id between '304b9405-0000-0000-0000-000000000000'::uuid
                  and '304b9405-ffff-ffff-ffff-ffffffffffff'::uuid
   limit 1
),
-- Las bitácoras de ediciones se leen solo si existen en esta base (si falta
-- la migración, la sección queda vacía en vez de romper la consulta).
ops_xml as (
  select
    case when to_regclass('public.order_edit_ops') is not null
         then query_to_xml(format(
           'select e.created_at, e.kind, coalesce(t.product_name, ''?'') as producto, '
           || 'left(e.result::text, 400) as datos '
           || 'from public.order_edit_ops e '
           || 'left join public.order_items t on t.id = e.target_id '
           || 'where e.order_id = %L', (select id from d13)), false, false, '')
    end as individual,
    case when to_regclass('public.order_group_edit_ops') is not null
         then query_to_xml(format(
           'select g.created_at, ''grupo'' as kind, ''-'' as producto, '
           || 'left(g.payload::text, 400) || '' => '' || left(g.result::text, 200) as datos '
           || 'from public.order_group_edit_ops g where g.order_id = %L',
           (select id from d13)), false, false, '')
    end as grupo
),
ops as (
  select x.*
    from ops_xml,
         lateral (select individual as doc union all select grupo) docs,
         lateral xmltable('/table/row' passing docs.doc
                          columns created_at timestamptz path 'created_at',
                                  kind text path 'kind',
                                  producto text path 'producto',
                                  datos text path 'datos') x
   where docs.doc is not null
),
cola as (
  select p.created_at, p.status, to_jsonb(p) - 'data_hex' as j, pr.name as impresora,
         to_jsonb(pr) as pj
    from public.print_jobs p
    left join public.printers pr on pr.id::text = to_jsonb(p) ->> 'printer_id'
   where p.business_id = (select business_id from mt)
     and p.created_at >= now() - interval '30 hours'
     and p.status not in ('printed', 'done', 'completed', 'cancelled')
),
salida as (
  select 1 as orden, fx.firma as k,
         format('%s | anon %s | authenticated %s | NO menciona al usuario que llama',
                fx.firma,
                case when fx.anon_ejecuta then 'EJECUTA' else 'no' end,
                case when fx.auth_ejecuta then 'ejecuta' else 'no' end) as detalle
    from fx, chk
   where fx.anon_ejecuta
     and fx.prosrc !~* chk.re
  union all
  select 2, 'a',
         case when to_regprocedure('public.admin_update_user_password(text,text)') is null
              then 'admin_update_user_password(text,text) no existe'
              else format('anon %s | authenticated %s | DEFINICIÓN: %s',
                          case when has_function_privilege('anon',
                                 to_regprocedure('public.admin_update_user_password(text,text)'),
                                 'EXECUTE') then 'EJECUTA' else 'no' end,
                          case when has_function_privilege('authenticated',
                                 to_regprocedure('public.admin_update_user_password(text,text)'),
                                 'EXECUTE') then 'ejecuta' else 'no' end,
                          pg_get_functiondef(to_regprocedure('public.admin_update_user_password(text,text)')))
         end
  union all
  select 3, vw.relname,
         format('%s | %s', vw.relname,
                case when vw.def ~* chk.re
                     then 'filtra por el usuario (anon no debería ver nada)'
                     else 'NO FILTRA: sin sesión se ven TODOS los negocios' end)
    from vw, chk
  union all
  select 4, to_char(ops.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s | %s | %s',
                to_char(ops.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS.MS'),
                ops.kind, ops.producto, ops.datos)
    from ops
  union all
  select 5, to_char(cola.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s | %s | área %s | impresora %s (%s, %s) | intentos %s | %s',
                to_char(cola.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
                coalesce(cola.j ->> 'kind', '?'), cola.status,
                coalesce(cola.j ->> 'area_code', '?'),
                coalesce(cola.impresora, '?'),
                coalesce(cola.pj ->> 'type', '?'),
                coalesce(cola.j ->> 'ip', '?'),
                coalesce(cola.j ->> 'retry_count', cola.j ->> 'attempts', '-'),
                left(coalesce(cola.j ->> 'last_error', cola.j ->> 'error', '-'), 120))
    from cola
)
select case orden
         when 1 then '1 FUNCIÓN' when 2 then '2 CONTRASEÑA' when 3 then '3 VISTA'
         when 4 then '4 D13' else '5 COLA-MT'
       end as seccion,
       detalle
  from salida
 order by orden, k;

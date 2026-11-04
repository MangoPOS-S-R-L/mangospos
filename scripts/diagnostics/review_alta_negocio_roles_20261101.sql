-- 23 negocios del registro de la app quedaron sin roles de sistema (el dueño
-- sin user_roles). Antes de escribir la migración que siembra los roles al
-- crear un negocio y rellena esos 23: cómo están EN VIVO las funciones y
-- triggers del alta (la BD viva puede diferir del repo). (SOLO LECTURA)
select 'función' as tipo, p.proname as nombre, pg_get_functiondef(p.oid) as definicion
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('fn_seed_business_rbac_defaults',
                     'trigger_create_business_defaults',
                     'create_business_defaults')
union all
select 'trigger', t.tgname || ' ON ' || c.relname, pg_get_triggerdef(t.oid)
  from pg_trigger t
  join pg_class c on c.oid = t.tgrelid
  join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public'
   and c.relname in ('businesses', 'user_businesses', 'memberships')
   and not t.tgisinternal
 order by 1, 2;

-- CAFETERIA MARICELA (1971ae49): Guadalupe Carbonell no puede eliminar según
-- el servidor (fn_user_effective_permissions), pero la app no le pidió PIN de
-- supervisor al quitar COSTILLA BBQ en TE0117 (31-oct). ¿Por qué la app cree
-- que sí puede?
--   membresia owner/admin  → la app le da TODO ('*') aunque el servidor no.
--   roles asignados = 0    → el servidor no le da nada y la app usa la
--                            plantilla de su rol (manager trae eliminar).
--   excepcion eliminar     → alguien le quitó (o dio) el permiso a mano.
-- (SOLO LECTURA)
with u as (
  select p.id as user_id from public.profiles p
   where lower(p.email) = 'carbonellguadalupe5@gmail.com'
)
select ub.role as membresia,
       (select count(*) from public.user_roles ur
         where ur.user_id = u.user_id
           and ur.business_id = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid) as roles_asignados,
       (select string_agg(r.name, ', ') from public.user_roles ur
          join public.roles r on r.id = ur.role_id
         where ur.user_id = u.user_id
           and ur.business_id = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid) as roles,
       (select count(*) from public.fn_user_effective_permissions(
                u.user_id, '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid) ep
         where ep.allowed) as permisos_servidor,
       (select case o.allow when true then 'dado a mano' else 'QUITADO a mano' end
          from public.user_permission_overrides o
          join public.permissions pm on pm.id = o.permission_id
         where o.user_id = u.user_id
           and o.business_id = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid
           and pm.code = 'ventas.orden.eliminar_item') as excepcion_eliminar
  from u
  left join public.user_businesses ub
    on ub.user_id = u.user_id
   and ub.business_id = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid;

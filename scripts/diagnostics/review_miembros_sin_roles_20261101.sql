-- Guadalupe Carbonell es DUEÑA de CAFETERIA MARICELA (user_businesses.role =
-- owner) pero no tiene ningún rol asignado (user_roles = 0). El servidor
-- (fn_user_effective_permissions) solo mira user_roles + excepciones, así que
-- para él la dueña no tiene NINGÚN permiso: fn_delete_item rechaza quitar lo
-- enviado (42501). La app le da todo por ser owner y no pide PIN.
-- ¿Cuántas cuentas están igual, en qué negocios? (SOLO LECTURA)
--   sin_roles          = miembros sin ninguna fila en user_roles.
--   duenos_admin       = de esos, cuántos son owner/admin (los más afectados:
--                        la app no les pide PIN y el servidor los rechaza).
--   roles_de_sistema   = roles owner/admin/manager/... creados en el negocio
--                        (0 = el negocio nunca se sembró).
select coalesce(nullif(b.branch_name, ''), b.business_name, ub.business_id::text) as negocio,
       left(ub.business_id::text, 8) as id,
       count(*) as sin_roles,
       count(*) filter (where ub.role in ('owner', 'admin')) as duenos_admin,
       string_agg(distinct ub.role, ', ') as membresias,
       (select count(*) from public.roles r
         where r.business_id = ub.business_id and r.is_system) as roles_de_sistema
  from public.user_businesses ub
  left join public.businesses b on b.id = ub.business_id
 where not exists (
         select 1 from public.user_roles ur
          where ur.user_id = ub.user_id and ur.business_id = ub.business_id)
 group by 1, 2, ub.business_id
 order by (ub.business_id = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid) desc,
          duenos_admin desc, sin_roles desc;

-- ¿Qué cuentas de MESERO pueden aplicar descuentos sin PIN, y por qué?
-- (SOLO LECTURA) por_rol = alguno de sus roles lo concede; ajuste_individual =
-- se le concedió (true) o quitó (false) a esa persona en Usuarios.
select coalesce(to_jsonb(b) ->> 'business_name', '?') as negocio,
       coalesce(nullif(pr.full_name, ''), pr.email, ub.user_id::text) as usuario,
       (select string_agg(r.name, ', ' order by r.name)
          from public.user_roles ur
          join public.roles r on r.id = ur.role_id
         where ur.user_id = ub.user_id and ur.business_id = ub.business_id) as roles,
       exists (
         select 1
           from public.user_roles ur
           join public.role_permissions rp on rp.role_id = ur.role_id
           join public.permissions p on p.id = rp.permission_id
          where ur.user_id = ub.user_id and ur.business_id = ub.business_id
            and p.code = 'ventas.orden.descuento_aplicar' and rp.allow) as por_rol,
       (select o.allow
          from public.user_permission_overrides o
          join public.permissions p on p.id = o.permission_id
         where o.user_id = ub.user_id and o.business_id = ub.business_id
           and p.code = 'ventas.orden.descuento_aplicar') as ajuste_individual
  from public.user_businesses ub
  join public.businesses b on b.id = ub.business_id
  left join public.profiles pr on pr.id = ub.user_id
 where ub.role = 'waiter'
 order by 4 desc, 5 desc nulls last, 1, 2;

-- sara@tiasara.com (2026-10-22): DUEÑA en las sucursales de PICA POLLO TIA SARA.
--   6edecb1d  la que ya tenía (se le sube el rol a owner)
--   58590f7e  nueva (fila directa como owner)
-- Fila DIRECTA en user_businesses en cada una: cajas/cierres la exigen
-- (fn_user_in_business), y la app con role='owner' le da todos los permisos.
-- Mismo valor que guarda fn_save_user_access_profile para owner:
-- permissions = {all}. No toca businesses.owner_id ni shared_across_branches.
-- Idempotente.
do $$
declare
  c_email    constant text := 'sara@tiasara.com';
  c_destinos constant uuid[] := array[
    '6edecb1d-e940-45ff-83b5-044ca08319fb',
    '58590f7e-a3ed-456a-8785-4e70e5d29f36'
  ]::uuid[];
  v_uid uuid;
begin
  select id into v_uid from auth.users where lower(email) = c_email;
  if v_uid is null then
    raise exception 'NO EXISTE la cuenta %: no se hizo nada', c_email;
  end if;

  if (select count(*) from public.businesses where id = any(c_destinos)) <> 2 then
    raise exception 'Falta alguna de las 2 sucursales en businesses: no se hizo nada';
  end if;

  insert into public.user_businesses (user_id, business_id, role, permissions)
  select v_uid, d, 'owner', array['all']::text[]
  from unnest(c_destinos) as d
  on conflict (user_id, business_id) do update
    set role = excluded.role,
        permissions = excluded.permissions;
end $$;

-- Reporte: TODAS las sucursales del grupo (mismo owner_id o nombre Tia Sara),
-- para ver si queda alguna sin acceso. Una sola tabla para el SQL Editor.
with u as (select id from auth.users where lower(email) = 'sara@tiasara.com'),
base as (
  select owner_id from public.businesses
  where id in ('6edecb1d-e940-45ff-83b5-044ca08319fb',
               '58590f7e-a3ed-456a-8785-4e70e5d29f36')
)
select
  b.id,
  b.business_name,
  b.branch_name,
  ow.email                                         as owner_id_es,
  coalesce(ub.role, 'SIN ACCESO')                  as rol_sara,
  ub.permissions,
  ub.shared_across_branches,
  (select count(*) from public.user_permission_overrides o
    where o.user_id = u.id and o.business_id = b.id
      and o.allow = false)                         as permisos_negados
from u
cross join public.businesses b
left join auth.users ow             on ow.id = b.owner_id
left join public.user_businesses ub on ub.user_id = u.id and ub.business_id = b.id
where b.owner_id in (select owner_id from base)
   or b.id in ('6edecb1d-e940-45ff-83b5-044ca08319fb',
               '58590f7e-a3ed-456a-8785-4e70e5d29f36')
   or translate(lower(b.business_name), 'í', 'i') like '%tia sara%'
order by b.business_name, b.branch_name;

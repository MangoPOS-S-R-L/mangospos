-- cristine@elencuentro,com (2026-11-28; el correo está registrado así, con
-- coma, y entra con él: último login 26-nov): acceso a TODOS los negocios de
-- El Encuentro. Hoy solo tiene EL ENCUENTRO GASTROBAR (af2ec2e7): admin
-- {all}, ficha 75bdd971 con rol admin, shared_across_branches = true.
-- Le da lo mismo en FOOD SHOP (f054fbc2) y DON REY CIGARS (9c1886d5): fila en
-- user_businesses (rol y permissions[]), su ficha de empleado (con PIN si no
-- choca), sus roles (por NOMBRE) y sus permisos personalizados. Idempotente.
--   * Cajas/cierres exigen fila DIRECTA en user_businesses (fn_user_in_business):
--     el compartido de GASTROBAR le mostraba FOOD SHOP en el selector, pero
--     sin cajas.
--   * DON REY tiene otro owner_id: shared_across_branches no llega ahí; las
--     filas nuevas van con la marca en false (allá abriría todas las
--     sucursales de ESE dueño).
-- La cuenta se busca por user_id (el correo con coma no se toca).
-- Base: scripts/ACCESO_ronancyf1_gastrobar_donrey.sql.
do $$
declare
  c_uid      constant uuid := 'c1761eea-7522-4fe9-ad4c-7ec8276de32e';
  c_origen   constant uuid := 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72';  -- EL ENCUENTRO GASTROBAR
  c_destinos constant uuid[] := array[
    'f054fbc2-3fb7-4e34-a020-11341ff11d84',  -- FOOD SHOP
    '9c1886d5-736c-49ae-b8ae-55ffae6017a8'   -- DON REY CIGARS
  ]::uuid[];
  v_email  text;
  v_ub     public.user_businesses%rowtype;
  v_src    public.employees%rowtype;
  v_dest   uuid;
  v_emp    uuid;
  v_pin    text;
  v_cols   text;
begin
  select lower(email) into v_email from auth.users where id = c_uid;
  if v_email is null then
    raise exception 'NO EXISTE la cuenta %: no se hizo nada', c_uid;
  end if;

  select * into v_ub
  from public.user_businesses
  where user_id = c_uid and business_id = c_origen;
  if not found then
    raise exception 'No tiene acceso en EL ENCUENTRO GASTROBAR para copiar: no se hizo nada';
  end if;

  select * into v_src
  from public.employees
  where business_id = c_origen and (user_id = c_uid or lower(email) = v_email)
  order by (status = 'active') desc, created_at desc
  limit 1;
  if not found then
    raise exception 'No tiene ficha de empleado en EL ENCUENTRO GASTROBAR: no se hizo nada';
  end if;

  if (select count(*) from public.businesses where id = any(c_destinos)) <> 2 then
    raise exception 'Falta FOOD SHOP o DON REY CIGARS en businesses: no se hizo nada';
  end if;

  -- Columnas de employees que existen en la BD viva (difiere del repo), salvo
  -- las que se fijan aquí. pin_hash lo recalcula el trigger desde pin.
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position)
  into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'employees'
    and column_name not in ('id', 'business_id', 'user_id', 'pin', 'pin_hash',
                            'created_at', 'updated_at')
    and is_generated = 'NEVER'
    and coalesce(is_identity, 'NO') = 'NO';

  foreach v_dest in array c_destinos loop
    -- 1. Acceso directo, mismo rol y permissions[] que en GASTROBAR
    insert into public.user_businesses (user_id, business_id, role, permissions)
    values (c_uid, v_dest, v_ub.role, v_ub.permissions)
    on conflict (user_id, business_id) do nothing;

    -- 2. Ficha de empleado (solo si no tiene una en ese negocio)
    v_emp := null;
    select id into v_emp
    from public.employees
    where business_id = v_dest and (user_id = c_uid or lower(email) = v_email)
    order by (user_id = c_uid) desc nulls last, (status = 'active') desc
    limit 1;

    if v_emp is not null then
      -- Ficha que ya estaba con su correo pero sin login: se le enlaza.
      update public.employees set user_id = c_uid
      where id = v_emp and user_id is null;
    else
      v_pin := nullif(trim(v_src.pin), '');
      if v_pin is not null and exists (
           select 1 from public.employees
           where business_id = v_dest and status = 'active' and trim(pin) = v_pin) then
        v_pin := null;  -- otro empleado activo de ese negocio ya usa ese PIN
      end if;

      execute format(
        'insert into public.employees (business_id, user_id, pin, %1$s)
         select $1, $2, $3, %1$s from public.employees where id = $4
         returning id', v_cols)
      into v_emp
      using v_dest, c_uid, v_pin, v_src.id;
    end if;

    -- 3. Roles de GASTROBAR, buscados por NOMBRE (los roles son por negocio)
    insert into public.employee_roles (employee_id, role_id)
    select v_emp, rd.id
    from public.employee_roles er
    join public.roles rs on rs.id = er.role_id
    join public.roles rd on rd.business_id = v_dest
                        and lower(trim(rd.name)) = lower(trim(rs.name))
    where er.employee_id = v_src.id
    on conflict do nothing;

    insert into public.user_roles (user_id, role_id, business_id)
    select c_uid, rd.id, v_dest
    from public.user_roles ur
    join public.roles rs on rs.id = ur.role_id
    join public.roles rd on rd.business_id = v_dest
                        and lower(trim(rd.name)) = lower(trim(rs.name))
    where ur.user_id = c_uid and ur.business_id = c_origen
    on conflict do nothing;

    -- Sin roles copiados: el rol de sistema con el nombre de su rol de acceso.
    if not exists (select 1 from public.employee_roles where employee_id = v_emp) then
      insert into public.employee_roles (employee_id, role_id)
      select v_emp, r.id
      from public.roles r
      where r.business_id = v_dest and lower(trim(r.name)) = lower(v_ub.role)
      on conflict do nothing;
    end if;
    if not exists (select 1 from public.user_roles
                   where user_id = c_uid and business_id = v_dest) then
      insert into public.user_roles (user_id, role_id, business_id)
      select c_uid, r.id, v_dest
      from public.roles r
      where r.business_id = v_dest and lower(trim(r.name)) = lower(v_ub.role)
      on conflict do nothing;
    end if;

    -- 4. Permisos personalizados: en la BD viva van POR FICHA (employee_id
    --    NOT NULL), igual que fn_save_user_access_profile.
    insert into public.user_permission_overrides (employee_id, user_id, permission_id, business_id, allow)
    select v_emp, c_uid, o.permission_id, v_dest, o.allow
    from public.user_permission_overrides o
    where o.employee_id = v_src.id
    on conflict do nothing;
  end loop;
end $$;

-- Reporte: cómo quedó en cada negocio (una sola tabla para el SQL Editor)
with neg(business_id) as (values ('af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid),
                                 ('f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
                                 ('9c1886d5-736c-49ae-b8ae-55ffae6017a8'::uuid))
select
  coalesce(b.branch_name, b.business_name)                         as negocio,
  coalesce(ub.role, 'SIN ACCESO')                                  as rol_acceso,
  ub.permissions,
  case when ub.id is not null then 'SI' else 'NO' end              as ve_cajas,
  e.first_name || ' ' || e.last_name || ' (' || e.status || ')'    as ficha_empleado,
  case when nullif(trim(e.pin), '') is not null then 'SI'
       when e.id is null then '-'
       else 'NO: choca con otro empleado o no tenia; asignalo en la app' end as pin,
  coalesce((select string_agg(r.name, ', ' order by r.name)
              from public.employee_roles er join public.roles r on r.id = er.role_id
             where er.employee_id = e.id), '(ninguno)')            as roles,
  (select count(*) from public.user_permission_overrides o
    where o.employee_id = e.id)                                    as personalizados
from neg n
join public.businesses b            on b.id = n.business_id
left join public.user_businesses ub on ub.user_id = 'c1761eea-7522-4fe9-ad4c-7ec8276de32e'
                                   and ub.business_id = n.business_id
left join public.employees e        on e.business_id = n.business_id
                                   and e.user_id = 'c1761eea-7522-4fe9-ad4c-7ec8276de32e'
order by negocio;

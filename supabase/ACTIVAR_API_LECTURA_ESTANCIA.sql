-- ACTIVAR_API_LECTURA_ESTANCIA.sql
-- Activa la API de lectura para Estancia Nueva: DOS credenciales, una por negocio.
--
--   Cafeteria  85924083-2e8e-4e64-8192-808ee24674ed   lectura.estancia.cafeteria@mangopos.do
--   Tienda     40b0fa9d-9ce6-4e17-902d-6f5f37cc58ab   lectura.estancia.tienda@mangopos.do
--
-- Por que dos: analytics.api_clients tiene PK por user_id (un usuario analitico = un negocio)
-- y el pin escalar analytics.allowed_business_id() es lo que deja usar el indice. Volver a un
-- conjunto de negocios es justo lo que hacia el Seq Scan de 1,5 s (ver 20260830_0001).
--
-- NO hace falta ninguna migracion: el esquema analytics, las vistas, los grants y la
-- exposicion en PostgREST ya estan en produccion desde la alta de Penda (2026-08-30).
-- Este archivo solo da de alta a los dos usuarios.
--
-- Los usuarios NO se crean en Studio: el BLOQUE 2 los crea con public.create_new_user (la
-- misma funcion con la que la app crea empleados: auth.users + auth.identities + profiles),
-- ya confirmados, con una contrasena aleatoria de 64 caracteres que no queda en ningun lado.
-- No se puede reusar el usuario de Penda: api_clients tiene PK por user_id, y repinarlo
-- haria que la key de Penda viera los datos de Estancia.
--
-- Por que el correo debe ser de MangoPOS: si el cliente controlara ese buzon podria hacer
-- "olvide mi contrasena", iniciar sesion y recibir un JWT con role=authenticated, que SI
-- tiene permisos de escritura. El cliente nunca debe poder iniciar sesion como este usuario.
--
-- ORDEN DE PASOS (el 3 NO es SQL):
--   1. Ejecutar el BLOQUE 1 (solo lee) y revisar.
--   2. Ejecutar el BLOQUE 2 (crea y da de alta a los dos; si algo falla no deja nada a medias).
--   3. Generar las dos keys DENTRO del VPS, una por user_id (el VERIFICAR los muestra):
--        ./scripts/mint_analytics_api_key_vps.sh <user_id_cafeteria> 365
--        ./scripts/mint_analytics_api_key_vps.sh <user_id_tienda>    365
--      NO usar el secreto del contenedor supabase-rest: no coincide con el del stack y da
--      JWSInvalidSignature. El script busca el secreto bueno contra la clave anon.
--   4. Correr supabase/VERIFICAR_API_LECTURA_ESTANCIA.sql: todo debe decir OK.


-- ===========================================================================
-- BLOQUE 1 - comprobaciones previas (no cambia nada, devuelve UNA tabla)
-- ===========================================================================
with clientes(email, business_id, etiqueta) as (
  values
    ('lectura.estancia.cafeteria@mangopos.do', '85924083-2e8e-4e64-8192-808ee24674ed'::uuid, 'Estancia Nueva - Cafeteria'),
    ('lectura.estancia.tienda@mangopos.do',    '40b0fa9d-9ce6-4e17-902d-6f5f37cc58ab'::uuid, 'Estancia Nueva - Tienda')
)
select
  c.etiqueta,
  c.business_id,
  b.business_name,
  b.branch_name,
  b.status,
  (select count(*) from public.fiscal_documents fd where fd.business_id = c.business_id) as documentos_fiscales,
  c.email,
  u.id                                                      as user_id,   -- copiar para la key
  case when u.id is null then 'se crea en el BLOQUE 2' else 'ya existe' end as usuario,
  (select count(*) from public.user_businesses ub
    where ub.user_id = u.id and ub.business_id <> c.business_id)            as enlaces_a_otros_negocios
from clientes c
left join public.businesses b on b.id = c.business_id
left join auth.users u        on u.email = c.email
order by c.etiqueta;
-- Debe devolver 2 filas, las dos con business_name de Estancia Nueva y
-- enlaces_a_otros_negocios = 0. Si no, DETENERSE aqui.


-- ===========================================================================
-- BLOQUE 2 - alta de los dos usuarios (atomico)
-- ===========================================================================
-- Por cada cliente:
--   0. si el usuario no existe, se crea con public.create_new_user y una contrasena
--      aleatoria que nadie ve (el login queda bloqueado en el paso c).
--   a. user_businesses: satisface la RLS de public.* (rol manager, SIN permisos de app).
--      Se usa SOLO user_businesses, a proposito: NO se crea fila en memberships para no
--      alterar la resolucion de plan del negocio.
--   b. analytics.api_clients: el pin duro, el candado que hace que vea UN solo negocio.
--   c. banned_until = infinity: GoTrue rechaza el login interactivo; la API key es un JWT
--      firmado y PostgREST solo valida firma y exp, asi que la key sigue funcionando.
--
-- Aborta todo si: falta un negocio, o el usuario ya esta enlazado a OTRO
-- negocio. Esto ultimo importa: las vistas sobre tablas sin business_id se acotan solo por
-- la RLS (user_businesses), asi que un segundo enlace abriria datos del otro negocio.
do $$
declare
  r       record;
  v_uid   uuid;
  v_otros int;
begin
  for r in
    select * from (values
      ('lectura.estancia.cafeteria@mangopos.do', '85924083-2e8e-4e64-8192-808ee24674ed'::uuid, 'Estancia Nueva - Cafeteria'),
      ('lectura.estancia.tienda@mangopos.do',    '40b0fa9d-9ce6-4e17-902d-6f5f37cc58ab'::uuid, 'Estancia Nueva - Tienda')
    ) as t(email, business_id, etiqueta)
  loop
    if not exists (select 1 from public.businesses b where b.id = r.business_id) then
      raise exception 'No existe el negocio % (%)', r.business_id, r.etiqueta;
    end if;

    select u.id into v_uid from auth.users u where u.email = r.email;
    if v_uid is null then
      -- 0. crear el usuario: contrasena de 64 hex aleatorios, no se guarda ni se muestra
      v_uid := public.create_new_user(
        r.email,
        replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
        jsonb_build_object('full_name', 'Lectura API - ' || r.etiqueta)
      );
      raise notice 'Creado el usuario % (user_id %)', r.email, v_uid;
    end if;

    select count(*) into v_otros
    from public.user_businesses ub
    where ub.user_id = v_uid and ub.business_id <> r.business_id;
    if v_otros > 0 then
      raise exception 'El usuario % ya esta enlazado a % negocio(s) distinto(s) de %. Revisar antes de seguir.',
        r.email, v_otros, r.etiqueta;
    end if;

    -- a. enlace usuario-negocio
    insert into public.user_businesses (user_id, business_id, role, permissions)
    values (v_uid, r.business_id, 'manager', array[]::text[])  -- nunca entra al POS
    on conflict (user_id, business_id) do nothing;

    -- Un enlace con shared_across_branches = true le abre a current_user_business_ids()
    -- TODAS las hermanas del mismo owner_id (la cafeteria veria la tienda y viceversa).
    -- to_jsonb para no depender de que la columna exista.
    if exists (select 1 from public.user_businesses ub
                where ub.user_id = v_uid
                  and coalesce((to_jsonb(ub) ->> 'shared_across_branches')::boolean, false)) then
      raise exception 'El enlace de % tiene shared_across_branches = true: veria los negocios hermanos.', r.email;
    end if;

    -- b. pin de alcance
    insert into analytics.api_clients (user_id, business_id, label, notes)
    values (v_uid, r.business_id, r.etiqueta,
            'Acceso de solo lectura para su herramienta de analisis. Alta 2026-11-05.')
    on conflict (user_id) do update
      set business_id = excluded.business_id,
          label       = excluded.label,
          is_active   = true;

    -- c. bloquear el login interactivo
    update auth.users set banned_until = 'infinity' where id = v_uid;

    raise notice 'OK % -> % (user_id %)', r.email, r.etiqueta, v_uid;
  end loop;
end
$$;

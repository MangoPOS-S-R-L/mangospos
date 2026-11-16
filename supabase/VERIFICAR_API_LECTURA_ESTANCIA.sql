-- VERIFICAR_API_LECTURA_ESTANCIA.sql
-- Comprobacion unica de las dos credenciales de Estancia Nueva. No cambia nada.
-- Cada fila dice OK, FALTA, REVISAR o FUGA, con que hacer.
--
-- OJO: el SQL Editor de Studio solo muestra el ULTIMO result set. Por eso los resultados se
-- juntan en una tabla temporal y se devuelven en UNA sola consulta al final.
-- Pega el archivo completo y ejecuta.
--
-- Las comprobaciones de la API corren con `set local role analytics_ro` y el sub del JWT
-- fijado al usuario analitico: es exactamente lo que hace PostgREST con la key. Correrlas
-- como postgres daria OK falsos (leccion del barrido de Penda).

drop table if exists pg_temp.verif_api_estancia;
create temp table verif_api_estancia (
  cliente text, n int, paso text, valor text, estado text
);

-- ---------------------------------------------------------------------------
-- Comprobaciones globales (la infraestructura que ya dejo la alta de Penda)
-- ---------------------------------------------------------------------------
insert into verif_api_estancia
select '(global)', n, paso, valor, estado from (
  select 1 as n, 'Funcion pin escalar' as paso,
         (select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'analytics' and p.proname = 'allowed_business_id')::text as valor,
         null::text as estado
  union all
  -- Invariante real: NINGUNA vista puede quedar sin pin Y sin RLS en su tabla base.
  -- `documentos` hereda el pin de `documentos_detalle`.
  select 2, 'Vistas SIN pin y SIN RLS',
         (select count(*)
            from pg_views v
            left join pg_class t on t.relname = v.viewname
                 and t.relnamespace = 'public'::regnamespace and t.relkind = 'r'
           where v.schemaname = 'analytics'
             and v.definition not like '%allowed_business_id%'
             and v.viewname <> 'documentos'
             and coalesce(t.relrowsecurity, false) = false)::text,
         null
  union all
  select 3, 'Esquema analytics expuesto en PostgREST',
         case when (select coalesce(array_to_string(rolconfig, ' '), '') from pg_roles
                     where rolname = 'authenticator') like '%analytics%' then 'si' else 'no' end,
         null
  union all
  select 4, 'Vistas publicadas',
         (select count(*) from pg_views where schemaname = 'analytics')::text, 'informativo'
) g;

update verif_api_estancia set estado = case
  when n = 1 then case when valor = '1'  then 'OK' else 'FALTA: aplicar 20260830_0001' end
  when n = 2 then case when valor = '0'  then 'OK' else 'FUGA: revisar esas vistas antes de entregar' end
  when n = 3 then case when valor = 'si' then 'OK' else 'FALTA: bloque 6 de ACTIVAR_API_LECTURA_PENDA.sql' end
  else estado end
where cliente = '(global)' and estado is null;


-- ---------------------------------------------------------------------------
-- Comprobaciones por credencial
-- ---------------------------------------------------------------------------
do $$
declare
  r          record;
  v_uid      uuid;
  v_ban      boolean;
  v_enlace   int;
  v_otros    int;
  v_pin      int;
  v_docs     bigint;
  -- vistas como la API key
  v_feed     bigint;
  v_ajenas   bigint;
  v_biz_otro bigint;
  v_biz_suyo bigint;
  v_descuad  bigint;
  v_sin_fd   bigint;
  v_tipos    text;
  v_err      text;
begin
  for r in
    select * from (values
      ('lectura.estancia.cafeteria@mangopos.do', '85924083-2e8e-4e64-8192-808ee24674ed'::uuid, 'Cafeteria'),
      ('lectura.estancia.tienda@mangopos.do',    '40b0fa9d-9ce6-4e17-902d-6f5f37cc58ab'::uuid, 'Tienda')
    ) as t(email, business_id, etiqueta)
  loop
    select u.id, (u.banned_until is not null and u.banned_until > now())
      into v_uid, v_ban
    from auth.users u where u.email = r.email;

    if v_uid is null then
      insert into verif_api_estancia values
        (r.etiqueta, 1, 'Usuario analitico ' || r.email, 'no existe',
         'FALTA: correr el BLOQUE 2 de ACTIVAR (lo crea)');
      continue;
    end if;

    select count(*) filter (where ub.business_id =  r.business_id),
           count(*) filter (where ub.business_id <> r.business_id)
      into v_enlace, v_otros
    from public.user_businesses ub where ub.user_id = v_uid;

    select count(*) into v_pin
    from analytics.api_clients a
    where a.user_id = v_uid and a.business_id = r.business_id and a.is_active;

    select count(*) into v_docs
    from public.fiscal_documents fd where fd.business_id = r.business_id;

    insert into verif_api_estancia values
      (r.etiqueta, 1, 'Usuario analitico (user_id para la key)', v_uid::text, 'OK'),
      (r.etiqueta, 2, 'Login interactivo bloqueado', case when v_ban then 'si' else 'no' end,
         case when v_ban then 'OK' else 'FALTA: bloque 2 de ACTIVAR' end),
      (r.etiqueta, 3, 'Enlace usuario-negocio', v_enlace::text,
         case when v_enlace = 1 then 'OK' else 'FALTA: bloque 2 de ACTIVAR' end),
      (r.etiqueta, 4, 'Enlaces a OTROS negocios', v_otros::text,
         case when v_otros = 0 then 'OK' else 'FUGA: borrar esos enlaces de user_businesses' end),
      (r.etiqueta, 5, 'Pin de negocio (api_clients)', v_pin::text,
         case when v_pin = 1 then 'OK' else 'FALTA: bloque 2 de ACTIVAR' end);

    -- Desde aqui, exactamente lo que vera la API key.
    v_err := null;
    begin
      perform set_config('request.jwt.claim.sub', v_uid::text, true);
      perform set_config('request.jwt.claims',
                         json_build_object('sub', v_uid, 'role', 'analytics_ro')::text, true);
      execute 'set local role analytics_ro';

      select count(*) into v_feed from analytics.documentos;

      select count(*) into v_ajenas
      from analytics.documentos_detalle where business_id <> r.business_id;

      select count(*) filter (where id <> r.business_id),
             count(*) filter (where id =  r.business_id)
        into v_biz_otro, v_biz_suyo
      from analytics.businesses;

      -- La validacion buena del feed (la identidad BRUTO + ITBIS + LEY = TOTAL se cumple
      -- aunque el reparto este mal; esta no).
      select count(*) into v_descuad
      from analytics.documentos_detalle
      where tipo_doc like 'Venta%'
        and abs(bruto - (subtotal - descuento)) > 1.00;

      select count(*) into v_sin_fd from analytics.ventas_sin_documento_fiscal;

      select coalesce(string_agg(t || ' ' || c, '  |  ' order by t), '(vacio)')
        into v_tipos
      from (select "TIPO_DOC" as t, count(*) as c from analytics.documentos group by 1) x;

      execute 'reset role';
    exception when others then
      -- el rollback del subbloque deshace el SET LOCAL ROLE
      v_err := sqlstate || ' ' || sqlerrm;
    end;

    if v_err is not null then
      insert into verif_api_estancia values
        (r.etiqueta, 6, 'Consulta como la API key', v_err, 'REVISAR: la key fallaria con este error');
      continue;
    end if;

    insert into verif_api_estancia values
      (r.etiqueta, 6, 'Filas que vera la API key en /documentos', v_feed::text,
         case when v_feed > 0 then 'OK'
              when v_docs = 0 then 'OK: el negocio aun no tiene facturas'
              else 'REVISAR: hay ' || v_docs || ' facturas y la key ve 0' end),
      (r.etiqueta, 7, 'Filas de OTROS negocios en el feed', v_ajenas::text,
         case when v_ajenas = 0 then 'OK' else 'FUGA: NO entregar la key' end),
      (r.etiqueta, 8, 'Negocios visibles (suyo / otros)', v_biz_suyo || ' / ' || v_biz_otro,
         case when v_biz_suyo = 1 and v_biz_otro = 0 then 'OK'
              when v_biz_otro > 0 then 'FUGA: ve otros negocios, NO entregar la key'
              else 'REVISAR: no ve su propio negocio' end),
      (r.etiqueta, 9, 'Ventas con BRUTO <> subtotal - descuento', v_descuad::text,
         case when v_descuad = 0 then 'OK' else 'REVISAR antes de entregar: base imponible descuadrada' end),
      (r.etiqueta, 10, 'Cobros sin documento fiscal', v_sin_fd::text, 'informativo'),
      (r.etiqueta, 11, 'Desglose por tipo de documento', v_tipos, 'informativo');
  end loop;
end
$$;

select cliente, n, paso, valor, estado
from verif_api_estancia
order by case cliente when '(global)' then 0 when 'Cafeteria' then 1 else 2 end, n;

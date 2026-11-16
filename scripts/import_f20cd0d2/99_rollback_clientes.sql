-- ============================================================================
-- CLIENTES del negocio f20cd0d2 — ROLLBACK
-- Business f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
--
-- Borra los clientes de la carga (las notas empiezan con «Sistema anterior: cód. »).
-- ABORTA sin borrar nada si alguno ya se usó (venta, comprobante, crédito,
-- puntos…): cualquier tabla con customer_id que lo apunte.
-- Este archivo lo arma clientes.py. No lo edites a mano.
-- ============================================================================

begin;
set local lock_timeout = '5s';
set local statement_timeout = '180s';

do $rb$
declare
  v_ids   uuid[];
  v_t     record;
  v_usado int;
  v_total int := 0;
  v_donde text := '';
begin
  select array_agg(id) into v_ids
  from public.customers
  where business_id = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971' and notes like 'Sistema anterior: cód. %';
  if v_ids is null then
    raise notice 'No hay clientes de la carga. Nada que borrar.';
    return;
  end if;

  for v_t in
    select c.table_schema, c.table_name
    from information_schema.columns c
    join information_schema.tables t
      on t.table_schema = c.table_schema and t.table_name = c.table_name
     and t.table_type = 'BASE TABLE'
    where c.table_schema = 'public' and c.column_name = 'customer_id'
  loop
    execute format('select count(*) from %I.%I where customer_id = any($1)',
                   v_t.table_schema, v_t.table_name)
      into v_usado using v_ids;
    if v_usado > 0 then
      v_total := v_total + v_usado;
      v_donde := v_donde || format(' %s=%s', v_t.table_name, v_usado);
    end if;
  end loop;

  if v_total > 0 then
    raise exception 'No se borra nada: hay clientes de la carga ya usados (%).', btrim(v_donde);
  end if;

  delete from public.customers where id = any(v_ids);
  raise notice 'Rollback: % clientes de la carga borrados.', cardinality(v_ids);
end
$rb$;

commit;

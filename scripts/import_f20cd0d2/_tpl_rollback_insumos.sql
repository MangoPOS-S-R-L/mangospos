-- ============================================================================
-- __NOMBRE__ — ROLLBACK DE LA CARGA DE INSUMOS
-- Business __BUSINESS__
--
-- Borra los insumos de la carga: mismo sku Y mismo nombre que la lista (uno
-- que ya estaba antes, hecho a mano, no tiene ese sku y no se toca).
-- ABORTA sin borrar nada si alguno ya se usó: cualquier fila de otra tabla
-- que lo apunte (compras, movimientos, recetas, producto enlazado…), salvo
-- su existencia en 0 que puso la carga.
-- Este archivo lo arma build.py. No lo edites a mano.
-- ============================================================================

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $rb$
declare
  v_ids   uuid[];
  v_fk    record;
  v_usado int;
  v_total int := 0;
  v_donde text := '';
begin
  select array_agg(x.id) into v_ids
  from public.inventory_items x
  join (values
--@@LISTA@@
  ) l(sku, name) on l.sku = x.sku and l.name = x.name
  where x.business_id = '__BUSINESS__';
  if v_ids is null then
    raise notice 'No hay insumos de la carga. Nada que borrar.';
    return;
  end if;

  for v_fk in
    select k.conrelid::regclass as tabla, a.attname as col
    from pg_constraint k
    join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
    where k.confrelid = 'public.inventory_items'::regclass
      and k.contype = 'f'
      and cardinality(k.conkey) = 1
  loop
    if v_fk.tabla = 'public.inventory_stock'::regclass then
      execute format('select count(*) from %s where %I = any($1) and coalesce(quantity, 0) <> 0',
                     v_fk.tabla, v_fk.col)
        into v_usado using v_ids;
    else
      execute format('select count(*) from %s where %I = any($1)', v_fk.tabla, v_fk.col)
        into v_usado using v_ids;
    end if;
    if v_usado > 0 then
      v_total := v_total + v_usado;
      v_donde := v_donde || format(' %s.%s=%s', v_fk.tabla, v_fk.col, v_usado);
    end if;
  end loop;

  if v_total > 0 then
    raise exception 'No se borra nada: hay insumos de la carga ya usados (%).', btrim(v_donde);
  end if;

  delete from public.inventory_stock where item_id = any(v_ids);
  delete from public.inventory_items where id = any(v_ids);
  raise notice 'Rollback: % insumos de la carga borrados.', cardinality(v_ids);
end
$rb$;

commit;

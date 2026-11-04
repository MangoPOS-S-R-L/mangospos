-- =============================================================================
-- ROLLBACK de 20261104_0003_receive_purchase_order_lock.sql
--
-- Quita SOLO el `for update` de la lectura de la orden en
-- fn_receive_purchase_order, sobre la definición viva. El resto de la función
-- queda como esté. Si el candado no está, avisa y sale.
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $rollback$
declare
  v_def  text := pg_get_functiondef(
    'public.fn_receive_purchase_order(uuid, text)'::regprocedure
  );
  v_locked text :=
    '(select\s+\*\s+into\s+v_order\s+from\s+public\.purchase_orders\s+'
    'where\s+id\s*=\s*p_order_id)\s+for\s+update\s*;';
  v_hits integer;
begin
  select count(*) into v_hits from regexp_matches(v_def, v_locked, 'gi');
  if v_hits = 0 then
    raise notice 'fn_receive_purchase_order no tiene el candado: no se cambia nada.';
    return;
  end if;
  if v_hits > 1 then
    raise exception 'Más de una lectura bloqueada (%): revisar a mano.', v_hits;
  end if;

  execute regexp_replace(v_def, v_locked, '\1;', 'i');
end
$rollback$;

commit;

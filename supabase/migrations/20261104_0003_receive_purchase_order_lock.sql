-- =============================================================================
-- fn_receive_purchase_order: bloquear la orden mientras se recibe.
--
-- PROBLEMA:
--   La función lee la orden SIN candado, cuenta las líneas pendientes y
--   postea un movimiento de inventario por línea. Si llegan DOS llamadas a la
--   vez para la misma orden, las dos ven las líneas pendientes y las dos
--   postean: el stock entra DOBLE. Pasa cuando la app pierde la respuesta
--   (timeout de red con la base ya trabajando) y reintenta con la misma
--   llave — la orden sale «reusada», sigue en 'sent' y se vuelve a recibir.
--   Verificado en prod el 04-nov-2026: `for update` NO está en la función viva.
--
-- ARREGLO:
--   `select * into v_order ... where id = p_order_id` pasa a
--   `... for update`. La segunda llamada espera a que la primera confirme; al
--   seguir, cada sentencia ve lo confirmado (READ COMMITTED), no hay líneas
--   pendientes y sale por el camino 'already_received' sin postear nada.
--
-- POR QUÉ SE PARCHA LA DEFINICIÓN VIVA Y NO SE REESCRIBE:
--   La base viva puede diferir del repo. Esto toma `pg_get_functiondef` de
--   prod, cambia SOLO esa lectura y la vuelve a crear: cualquier otra
--   diferencia que tenga prod se conserva. Si la lectura no aparece EXACTAMENTE
--   una vez, no toca nada y lo dice.
--
-- PERMISOS, DUEÑO Y GRANTS: `create or replace` los conserva.
-- IDEMPOTENTE: sí (si ya tiene el candado, avisa y sale).
-- REVERSIBLE: sí (_ROLLBACK).
-- PRUEBA: supabase/tests/receive_purchase_order_lock_local_test.sh
-- =============================================================================

begin;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $migration$
declare
  v_def  text := pg_get_functiondef(
    'public.fn_receive_purchase_order(uuid, text)'::regprocedure
  );
  -- La lectura de la orden, con cualquier espaciado.
  v_read text :=
    '(select\s+\*\s+into\s+v_order\s+from\s+public\.purchase_orders\s+'
    'where\s+id\s*=\s*p_order_id)\s*;';
  v_hits integer;
begin
  if v_def ~* 'where\s+id\s*=\s*p_order_id\s+for\s+update' then
    raise notice 'fn_receive_purchase_order ya bloquea la orden: no se cambia nada.';
    return;
  end if;

  select count(*) into v_hits from regexp_matches(v_def, v_read, 'gi');
  if v_hits <> 1 then
    raise exception
      'fn_receive_purchase_order en vivo no tiene la lectura esperada de la '
      'orden (% coincidencias). No se cambió nada: revisar con '
      'pg_get_functiondef antes de seguir.', v_hits;
  end if;

  execute regexp_replace(v_def, v_read, '\1 for update;', 'i');

  if pg_get_functiondef('public.fn_receive_purchase_order(uuid, text)'::regprocedure)
       !~* 'where\s+id\s*=\s*p_order_id\s+for\s+update' then
    raise exception 'El candado no quedó en fn_receive_purchase_order.';
  end if;
end
$migration$;

commit;

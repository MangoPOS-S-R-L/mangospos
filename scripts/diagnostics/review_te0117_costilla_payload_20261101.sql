-- CAFETERIA MARICELA, mesa TE0117, cuenta 7a2abcb0: «Quitar producto» sobre
-- COSTILLA BBQ (línea e4d50e08) llegó al servidor 7 veces como «details
-- cant 1» (dejar 1) y nunca como borrado. ¿Qué mandó la app en cada uno?
--   motivo con texto  = salió del botón Eliminar / bajar cantidad (retiro).
--   motivo vacío      = salió de «Guardar cambios» (nota, para llevar...).
--   acciones > 1      = el cambio tocaba más líneas del grupo.
-- Además: cómo está la línea hoy (qty y quantity) y si la cuenta sigue abierta.
-- (SOLO LECTURA)
select 'CAMBIO' as tipo,
       to_char(g.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as hora,
       a ->> 'kind' as que,
       'cant ' || coalesce(a -> 'args' ->> 'qty', '-') as cantidad,
       coalesce(a ->> 'removal_reason', '') as motivo,
       coalesce(a ->> 'reason_code', '') as codigo,
       coalesce(a ->> 'base_version', '') as version,
       coalesce(a -> 'args' ->> 'notes', '') as notas,
       jsonb_array_length(g.payload)::text as acciones
  from public.order_group_edit_ops g
 cross join lateral jsonb_array_elements(g.payload) a
 where g.order_id::text like '7a2abcb0%'
   and a ->> 'item_id' like 'e4d50e08%'
union all
select 'LÍNEA hoy',
       to_char(i.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
       i.status::text,
       format('qty %s / quantity %s', i.qty::float8, i.quantity),
       '', '',
       coalesce(to_jsonb(i) ->> 'version', ''),
       coalesce(i.notes, ''),
       ''
  from public.order_items i
 where i.id::text like 'e4d50e08%'
   and i.order_id::text like '7a2abcb0%'
union all
select 'CUENTA',
       to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
       o.status_ext::text || ' / ' || o.status,
       'total ' || o.total::text,
       '', '', '',
       coalesce('cerrada ' || to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), 'sin cerrar'),
       ''
  from public.orders o
 where o.id::text like '7a2abcb0%'
 order by 1, 2;

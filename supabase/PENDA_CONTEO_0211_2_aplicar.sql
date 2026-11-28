-- =============================================================================
-- LA PENDA EXPRESS · CONTEO DEL 02-NOV — PASO 2: APLICAR
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- ESCRIBE. Aplica EXACTAMENTE lo que el PASO 1 dejó en `_penda_c0211_plan`,
-- en una sola transacción: o entra todo, o nada.
--
--   1. Respalda los renglones de conteo que toca (para el DESHACER).
--   2. Crea los insumos NUEVOS de las hojas (unidad, costo 0, activos, sin
--      producto de venta: el producto se crea en la app con su precio).
--   3. Un ajuste por renglón del plan, como «Ajuste por conteo físico» de su
--      sesión (reference_type 'physical_count': corrección, no merma).
--   4. Cierre tardío: cada renglón queda con su diferencia REAL
--      (applied_variance += delta), así el reporte del conteo muestra la
--      merma verdadera y no la mezcla con lo vendido en esos 2 días.
--
-- Los movimientos se insertan directo (el SQL Editor no tiene auth.uid());
-- el disparador `trg_inventory_stock_sync` mueve el stock igual que siempre.
-- Se puede correr con la tienda abierta: cada delta es una DIFERENCIA sobre
-- la foto del PASO 1, así que una venta posterior se conserva.
-- =============================================================================

set statement_timeout = '10min';

do $$
declare
  v_biz uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_n   int;
  v_mov uuid;
  v_new uuid;
  r     record;
begin
  if to_regclass('public._penda_c0211_plan') is null then
    raise exception 'No hay plan. Correr PENDA_CONTEO_0211_1_preparar.sql primero.';
  end if;
  select count(*) into v_n from public._penda_c0211_plan where aplicado_en is not null;
  if v_n > 0 then
    raise exception 'El plan YA se aplicó (% renglones). No se repite nada.', v_n;
  end if;
  if to_regclass('public._penda_c0211_movs') is not null then
    raise exception 'Ya existe _penda_c0211_movs: hay una corrida anterior sin deshacer.';
  end if;
  -- Si alguien tocó esos renglones después de armar el plan, se arma de nuevo.
  select count(*) into v_n
    from public._penda_c0211_plan p
    join public.physical_count_lines l on l.id = p.line_id
   where l.counted_quantity is distinct from p.contado;
  if v_n > 0 then
    raise exception '% renglones de conteo cambiaron después de armar el plan. Borrar el plan y correr el PASO 1 de nuevo.', v_n;
  end if;
  -- El plan es una foto: si pasó mucho tiempo, que se arme de nuevo.
  if (select max(creado_en) from public._penda_c0211_plan) < now() - interval '1 day' then
    raise exception 'El plan tiene más de un día. Borrarlo y correr el PASO 1 de nuevo.';
  end if;

  create table public._penda_c0211_bk_lineas as
  select l.id, l.applied_variance, l.variance_value
    from public.physical_count_lines l
   where l.id in (select line_id from public._penda_c0211_plan where line_id is not null);

  create table public._penda_c0211_movs  (movement_id uuid primary key);
  create table public._penda_c0211_nuevos (item_id uuid primary key);

  -- 2. Insumos nuevos
  for r in select * from public._penda_c0211_plan where tipo = 'hoja' and item_id is null loop
    insert into public.inventory_items (business_id, name, unit, cost, barcode, is_active)
    values (v_biz, r.insumo, 'unidad', 0, r.barcode_nuevo, true)
    returning id into v_new;
    insert into public._penda_c0211_nuevos (item_id) values (v_new);
    update public._penda_c0211_plan
       set item_id = v_new
     where tipo = 'hoja' and item_id is null and insumo = r.insumo;
  end loop;

  -- 3 y 4. Ajustes
  for r in
    select * from public._penda_c0211_plan
     where tipo in ('cierre_tardio', 'hoja') and abs(coalesce(delta, 0)) >= 0.0001
     order by tipo, code, insumo
  loop
    insert into public.inventory_movements (
      business_id, warehouse_id, item_id, movement_type, quantity,
      cost_per_unit, reference_id, reference_type, notes
    ) values (
      v_biz, r.warehouse_id, r.item_id, 'adjustment', r.delta,
      nullif(r.costo, 0), r.session_id, 'physical_count',
      case r.tipo
        when 'cierre_tardio' then
          'Ajuste por conteo físico ' || r.code || ' (cierre tardío): lo movido entre el conteo ('
          || to_char(r.contado_en at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI')
          || ') y el cierre ('
          || to_char(r.completed_at at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI')
          || '): ventas ' || round(r.ventas, 2)::text
          || ', compras ' || round(r.compras, 2)::text
          || ', traslados ' || round(r.traslados, 2)::text
          || ', otros ' || round(r.otros, 2)::text
          || coalesce('. ' || nullif(r.nota, ''), '')
        else
          'Ajuste por conteo físico ' || r.code || ' (hoja en papel ' || r.fuente
          || ', 02-nov): contado ' || round(r.contado, 2)::text
          || ' + movido después del conteo '
          || round(r.ventas + r.compras + r.traslados + r.otros, 2)::text
          || '; había ' || round(r.stock_antes, 2)::text
      end
    ) returning id into v_mov;

    insert into public._penda_c0211_movs (movement_id) values (v_mov);

    if r.line_id is not null then
      update public.physical_count_lines
         set applied_variance = coalesce(applied_variance, 0) + r.delta,
             variance_value   = (coalesce(applied_variance, 0) + r.delta)
                                * coalesce(nullif(unit_cost, 0), r.costo)
       where id = r.line_id;
    end if;

    update public._penda_c0211_plan
       set mov_id = v_mov, aplicado_en = now()
     where tipo = r.tipo and item_id = r.item_id and warehouse_id = r.warehouse_id
       and line_id is not distinct from r.line_id;
  end loop;

  -- Renglones sin delta (0 u omitidos) también quedan marcados como vistos.
  update public._penda_c0211_plan set aplicado_en = now() where aplicado_en is null;
end $$;

select tipo, code as sesion, almacen,
       count(*) filter (where mov_id is not null)  as ajustes_asentados,
       count(*) filter (where tipo = 'hoja_omitida') as omitidos,
       round(sum(delta) filter (where mov_id is not null), 2) as delta_uds,
       round(sum(valor) filter (where mov_id is not null), 2) as delta_rd
  from public._penda_c0211_plan
 group by tipo, code, almacen
 order by tipo, code;


-- ═══ DESHACER ═══════════════════════════════════════════════════════════════
--   Reversa cada ajuste con su contrario (el historial se conserva), deja los
--   renglones de conteo como estaban y desactiva los insumos nuevos (quedan
--   con «[DESHECHO]» en el nombre: tienen movimientos, no se pueden borrar).
/*
set statement_timeout = '10min';
do $$
declare r record; v_n int := 0;
begin
  for r in
    select im.* from public.inventory_movements im
    join public._penda_c0211_movs m on m.movement_id = im.id
  loop
    insert into public.inventory_movements (
      business_id, warehouse_id, item_id, movement_type, quantity,
      cost_per_unit, reference_id, reference_type, notes
    ) values (
      r.business_id, r.warehouse_id, r.item_id, 'adjustment', -r.quantity,
      r.cost_per_unit, r.reference_id, 'physical_count',
      'Reversa del ajuste del conteo del 02-nov');
    v_n := v_n + 1;
  end loop;

  update public.physical_count_lines l
     set applied_variance = b.applied_variance, variance_value = b.variance_value
    from public._penda_c0211_bk_lineas b where b.id = l.id;

  update public.inventory_items i
     set is_active = false, name = i.name || ' [DESHECHO]'
    from public._penda_c0211_nuevos n where n.item_id = i.id;

  drop table public._penda_c0211_movs;
  drop table public._penda_c0211_bk_lineas;
  drop table public._penda_c0211_nuevos;
  drop table public._penda_c0211_plan;
  raise notice 'Deshecho: % ajustes reversados. Para volver a aplicar: PASO 1 y PASO 2.', v_n;
end $$;
*/

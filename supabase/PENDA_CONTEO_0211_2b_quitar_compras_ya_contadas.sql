-- =============================================================================
-- LA PENDA EXPRESS · CONTEO DEL 02-NOV — PASO 2b: QUITAR COMPRAS YA CONTADAS
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- ESCRIBE. Para cuando el PASO 2 YA se aplicó sin el 1b.
--
-- El PASO 2 volvió a sumar al Almacén Principal 51 compras (4,058 uds,
-- ~RD$186k) registradas entre el conteo y el cierre. El script H mostró que
-- son FACTURAS DE OCTUBRE (entrega puesta a mano del 20 al 30-oct) que se
-- registraron el 02 y 03-nov: la mercancía ya estaba contada, así que quedó
-- sumada dos veces.
--
-- Por cada uno de esos 51 renglones, en una sola transacción:
--   1. Un ajuste de −compra («Ajuste por conteo físico», reference_type
--      'physical_count': corrección, no merma). El stock baja por el
--      disparador de siempre.
--   2. El renglón del conteo vuelve a su diferencia real
--      (applied_variance −= compra), así el reporte muestra el faltante real.
--   3. El plan queda con la compra en 0 y una nota.
-- Cocina NO se toca: PO-00567 FJ Hortifrut (factura del 03-nov) sí llegó
-- después de contar.
--
-- Cada ajuste nuevo se anota también en `_penda_c0211_movs`, así el DESHACER
-- del PASO 2 sigue reversando TODO. Este paso tiene además su propio DESHACER
-- (al final).
-- =============================================================================

set statement_timeout = '10min';

do $$
declare
  v_biz uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_n   int;
  v_q   numeric;
  v_mov uuid;
  r     record;
begin
  if to_regclass('public._penda_c0211_plan') is null
     or to_regclass('public._penda_c0211_movs') is null then
    raise exception 'No hay PASO 2 aplicado (faltan _penda_c0211_plan / _penda_c0211_movs). No se tocó nada.';
  end if;
  if exists (select 1 from public._penda_c0211_plan where aplicado_en is null) then
    raise exception 'El plan NO está aplicado. En ese caso va el PASO 1b, no este.';
  end if;
  if to_regclass('public._penda_c0211_2b_movs') is not null
     or exists (select 1 from public._penda_c0211_plan where nota like 'Compras ya contadas%') then
    raise exception 'Este paso ya se corrió. No se repite.';
  end if;

  -- Lo mismo que se revisó en el script H; si cambió, no se toca nada.
  select count(*), coalesce(sum(compras), 0) into v_n, v_q
    from public._penda_c0211_plan
   where tipo = 'cierre_tardio' and code = 'PC-2026-000013' and compras <> 0;
  if v_n <> 51 or round(v_q, 2) <> 4058 then
    raise exception 'Se esperaban 51 renglones / 4,058 uds de compras en PC-13 (script H); hay % / %. No se tocó nada.',
      v_n, round(v_q, 2);
  end if;

  -- Respaldo para el DESHACER de este paso.
  create table public._penda_c0211_2b_bk as
  select p.line_id, p.item_id, p.warehouse_id, p.compras, p.delta, p.valor, p.nota,
         l.applied_variance, l.variance_value
    from public._penda_c0211_plan p
    join public.physical_count_lines l on l.id = p.line_id
   where p.tipo = 'cierre_tardio' and p.code = 'PC-2026-000013' and p.compras <> 0;
  create table public._penda_c0211_2b_movs (movement_id uuid primary key);

  for r in
    select * from public._penda_c0211_plan
     where tipo = 'cierre_tardio' and code = 'PC-2026-000013' and compras <> 0
     order by insumo
  loop
    insert into public.inventory_movements (
      business_id, warehouse_id, item_id, movement_type, quantity,
      cost_per_unit, reference_id, reference_type, notes
    ) values (
      v_biz, r.warehouse_id, r.item_id, 'adjustment', -r.compras,
      nullif(r.costo, 0), r.session_id, 'physical_count',
      'Ajuste por conteo físico ' || r.code || ' (corrección): se quitan '
      || round(r.compras, 2)::text
      || ' uds de compras que ya estaban contadas (facturas de oct registradas después del conteo)'
    ) returning id into v_mov;

    insert into public._penda_c0211_2b_movs (movement_id) values (v_mov);
    insert into public._penda_c0211_movs    (movement_id) values (v_mov);

    update public.physical_count_lines
       set applied_variance = coalesce(applied_variance, 0) - r.compras,
           variance_value   = (coalesce(applied_variance, 0) - r.compras)
                              * coalesce(nullif(unit_cost, 0), r.costo)
     where id = r.line_id;

    update public._penda_c0211_plan
       set delta   = delta - compras,
           valor   = round((delta - compras) * costo, 2),
           nota    = concat_ws('. ', nullif(nota, ''),
                       'Compras ya contadas, quitadas en 2b: ' || round(compras, 2)::text),
           compras = 0
     where tipo = r.tipo and line_id = r.line_id;
  end loop;
end $$;

select tipo, code as sesion, almacen,
       count(*)                                                as renglones,
       count(*) filter (where nota like 'Compras ya contadas%') as compras_quitadas,
       round(sum(compras), 2)                                  as uds_compradas_que_quedan_sumadas,
       round(sum(delta), 2)                                    as delta_neto_uds,
       round(sum(valor), 2)                                    as delta_neto_rd
  from public._penda_c0211_plan
 group by tipo, code, almacen
 order by tipo, code;


-- ═══ DESHACER SOLO ESTE PASO (vuelve a como quedó el PASO 2) ═════════════════
/*
set statement_timeout = '10min';
do $$
declare r record; v_n int := 0;
begin
  for r in
    select im.* from public.inventory_movements im
    join public._penda_c0211_2b_movs m on m.movement_id = im.id
  loop
    insert into public.inventory_movements (
      business_id, warehouse_id, item_id, movement_type, quantity,
      cost_per_unit, reference_id, reference_type, notes
    ) values (
      r.business_id, r.warehouse_id, r.item_id, 'adjustment', -r.quantity,
      r.cost_per_unit, r.reference_id, 'physical_count',
      'Reversa de la corrección 2b del conteo del 02-nov');
    v_n := v_n + 1;
  end loop;

  update public.physical_count_lines l
     set applied_variance = b.applied_variance, variance_value = b.variance_value
    from public._penda_c0211_2b_bk b where b.line_id = l.id;

  update public._penda_c0211_plan p
     set compras = b.compras, delta = b.delta, valor = b.valor, nota = b.nota
    from public._penda_c0211_2b_bk b
   where p.tipo = 'cierre_tardio' and p.line_id = b.line_id;

  delete from public._penda_c0211_movs where movement_id in (select movement_id from public._penda_c0211_2b_movs);
  drop table public._penda_c0211_2b_movs;
  drop table public._penda_c0211_2b_bk;
  raise notice 'Deshecho el 2b: % ajustes reversados.', v_n;
end $$;
*/

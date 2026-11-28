-- =============================================================================
-- LA PENDA EXPRESS · CONTEO DEL 02-NOV — PASO 1b: COMPRAS YA CONTADAS
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- Solo toca la tabla del plan (`_penda_c0211_plan`). Va DESPUÉS del PASO 1 y
-- ANTES del PASO 2.
--
-- El script H mostró que las 51 compras del Almacén Principal registradas
-- entre el conteo y el cierre (4,058 uds, ~RD$186k) son FACTURAS DE OCTUBRE
-- (la «fecha de entrega» se puso a mano entre el 20 y el 30-oct) que se
-- registraron el 02 y 03-nov, después de contar. La mercancía ya estaba en el
-- almacén: hay renglones con sistema 0 y contado = la compra exacta (Hanuta
-- 18, Bruschette 30 y 30, Nutella & Go 24, Country Club uva 36, Tostones
-- maduro 20 con sistema 1). Volver a sumarlas las contaría dos veces.
--
-- Del Principal solo se reponen las ventas/traslados posteriores al conteo.
-- Cocina NO se toca: PO-00567 FJ Hortifrut es factura del 03-nov (llegó
-- DESPUÉS de contar) y esa sí se suma.
-- =============================================================================

do $$
declare
  v_n int;
  v_q numeric;
begin
  if to_regclass('public._penda_c0211_plan') is null then
    raise exception 'No hay plan. Correr PENDA_CONTEO_0211_1_preparar.sql primero.';
  end if;
  if exists (select 1 from public._penda_c0211_plan where aplicado_en is not null) then
    raise exception 'El plan YA se aplicó. Este paso va antes del PASO 2.';
  end if;
  if exists (select 1 from public._penda_c0211_plan where nota like 'Compras ya contadas%') then
    raise exception 'Este paso ya se corrió sobre el plan. No se repite.';
  end if;

  -- Lo mismo que se revisó en el script H; si cambió, no se toca nada.
  select count(*), coalesce(sum(compras), 0) into v_n, v_q
    from public._penda_c0211_plan
   where tipo = 'cierre_tardio' and code = 'PC-2026-000013' and compras <> 0;
  if v_n <> 51 or round(v_q, 2) <> 4058 then
    raise exception 'Se esperaban 51 renglones / 4,058 uds de compras en PC-13 (script H); hay % / %. No se tocó nada.',
      v_n, round(v_q, 2);
  end if;

  -- En un UPDATE todas las expresiones leen el valor VIEJO de la fila, así
  -- que `delta - compras` usa la compra original aunque se ponga en 0.
  update public._penda_c0211_plan
     set delta   = delta - compras,
         valor   = round((delta - compras) * costo, 2),
         nota    = concat_ws('. ', nullif(nota, ''),
                     'Compras ya contadas, no se suman: ' || round(compras, 2)::text
                     || ' (facturas de oct registradas despues del conteo)'),
         compras = 0
   where tipo = 'cierre_tardio' and code = 'PC-2026-000013' and compras <> 0;
end $$;

select tipo,
       code                                                  as sesion,
       almacen,
       count(*)                                              as renglones,
       count(*) filter (where abs(coalesce(delta, 0)) >= 0.0001) as con_ajuste,
       count(*) filter (where nota like 'Compras ya contadas%')  as compras_quitadas,
       round(sum(compras), 2)                                as uds_compradas_que_se_suman,
       round(sum(delta), 2)                                  as delta_uds,
       round(sum(valor), 2)                                  as delta_rd
  from public._penda_c0211_plan
 group by tipo, code, almacen
 order by tipo, code;

-- DESHACER (antes del PASO 2): borrar el plan y correr el PASO 1 de nuevo.
--   drop table public._penda_c0211_plan;

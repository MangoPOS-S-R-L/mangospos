-- =============================================================================
-- LA PENDA EXPRESS — B01 NUEVO para la subcuenta C2 de la orden 2FFC0DDC
-- (mesa M9, 06/10/2026, RD$539.87, DOCTORES MALLEN GUERRA RNC 101003383)
-- · 30-nov-2026
-- =============================================================================
-- QUÉ PASÓ (diagnóstico penda_orden_2ffc0ddc_B0100016833_20261130.sql, corrido
-- 30-nov): mesa dividida.
--   · C3 (capuccino + agua, 284.64) se cobró por su subcuenta a las 09:13:54
--     → B0100016833 (pago f2178f31). Bien.
--   · C2 (café dominicano + omelette + agua, 539.87) se cobró a las 09:15:23
--     como «orden entera» (pago 7fc09379, check_id NULL) y la función de ese
--     día (antes del 08-oct) le devolvió el comprobante activo de la orden: el
--     papel salió con B0100016833 y los ítems de C2, y en la base ese cobro
--     quedó SIN comprobante (cobrado 824.51, cubierto 284.64).
-- Mismo caso que 60AE6F24 (resuelto el 20-nov con B0100017749).
--
-- QUÉ HACE, en UNA transacción (los dos scripts del 20-nov juntos):
--   1. El cobro de 539.87 pasa a la subcuenta C2 (lo que de verdad cobró), con
--      requested_ncf_type = B01 y el RNC 101003383.
--   2. public.create_fiscal_document(orden, C2): genera el siguiente B01 de La
--      Penda, arma el comprobante con los totales de C2 y liga el cobro.
--   3. Si el comprobante sale sin nombre, toma el de B0100016833 (mismo RNC).
--   4. Le pone la fecha y hora del COBRO (06/10/2026 09:15:23): no sale en las
--      ventas de hoy y entra al 607 de OCTUBRE.
--   5. Verifica ANTES del commit: B01 de papel (no e-CF, no offline), RNC,
--      base 421.77 · ITBIS 75.92 · ley 42.18 · total 539.87 (los del papel),
--      subcuenta C2, cobro ligado, fecha del cobro, fuera de la cola de la DGII
--      y B0100016833 intacto. Si algo no cuadra → excepción → NO se escribe
--      nada.
--
-- POR QUÉ DOS UPDATE AL COBRO: La Penda está en e-CF y
--   trg_010_payments_paper_to_electronic (20261118_0002) convierte B01→E31 al
--   escribir requested_ncf_type, salvo en un cobro con offline_ncf. Se escribe
--   B01 junto con un offline_ncf de paso y en el 2º UPDATE se borra (sin tocar
--   requested_ncf_type el trigger no corre). La emisión va por la rama NORMAL.
-- SECUENCIA B01: está APAGADA desde el paso a e-CF (16-nov). Si está vigente y
--   con números, se enciende SOLO dentro de esta transacción y se apaga antes
--   del commit: las cajas nunca la ven activa. Vencida o agotada: aborta.
--
-- ⚠ Consume un número B01 (el siguiente a B0100017749). Para deshacerlo después
--   se ANULA el comprobante (no se borra: el número ya se usó).
--   B0100016833 NO se toca: sigue siendo la factura de C3 (284.64).
--   El papel de C2 que dice B0100016833 queda sin valor: al cliente se le
--   entrega el B01 nuevo (reimpresión de la subcuenta C2 desde Historial).
--   Si el 607 de octubre ya se presentó, el contador decide si lo rectifica.
--
-- Se puede correr dos veces: la 2ª se niega («ya tiene comprobante»).
-- Pegar COMPLETO en el SQL Editor y correr. La tabla del final es el reporte.
-- =============================================================================

begin;

do $$
declare
  v_penda    uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_order    uuid := '2ffc0ddc-6bdd-42dd-a9d6-eb91edbf30ff';
  v_check    uuid;
  v_pay      uuid;
  v_biz      uuid;
  v_cobro    timestamptz;
  v_doc      public.fiscal_documents;
  v_nombre   text;
  v_n        int;
  v_lineas   numeric;
  v_activas  int;
  v_apagadas int;
  v_estado   text;
  v_seq      uuid;
  v_encendida boolean := false;
begin
  -- 1) GUARDAS — nada se escribe hasta pasar todas.
  select coalesce(ts.business_id, z.business_id) into v_biz
  from public.orders o
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  where o.id = v_order;
  if v_biz is distinct from v_penda then
    raise exception 'La orden 2FFC0DDC no existe o no es de La Penda (negocio %).', v_biz;
  end if;

  select count(*), min(c.id::text)::uuid into v_n, v_check
  from public.order_checks c
  where c.order_id = v_order and c.id::text like 'c63643a5%' and c.label = 'C2';
  if v_n <> 1 then
    raise exception 'No encuentro la subcuenta C2 (c63643a5) de la orden.';
  end if;

  select coalesce(sum(oi.total), 0) into v_lineas
  from public.order_items oi
  where oi.check_id = v_check and oi.status::text <> 'void';
  if abs(v_lineas - 539.87) > 1 then
    raise exception 'Las líneas de C2 suman % y no 539.87: revisar antes de emitir.', v_lineas;
  end if;

  select count(*), min(p.id::text)::uuid, min(p.created_at) into v_n, v_pay, v_cobro
  from public.payments p
  where p.order_id = v_order and p.id::text like '7fc09379%'
    and p.amount = 539.87 and p.status::text = 'completed';
  if v_n <> 1 then
    raise exception 'No encuentro el cobro 7fc09379 de 539.87 completado.';
  end if;

  if exists (select 1 from public.fiscal_documents f
             where f.order_id = v_order and f.status::text = 'active'
               and (f.payment_id = v_pay or (to_jsonb(f) ->> 'check_id') = v_check::text)) then
    raise exception 'C2 ya tiene comprobante: %. No se hace nada.',
      (select string_agg(f.ncf_number, ', ') from public.fiscal_documents f
        where f.order_id = v_order and f.status::text = 'active'
          and (f.payment_id = v_pay or (to_jsonb(f) ->> 'check_id') = v_check::text));
  end if;

  if (select p.check_id from public.payments p where p.id = v_pay) is not null
     or (select p.fiscal_document_id from public.payments p where p.id = v_pay) is not null then
    raise exception 'El cobro 7fc09379 ya no está como se diagnosticó (tiene subcuenta o comprobante). No se hace nada.';
  end if;

  select f.customer_name into v_nombre
  from public.fiscal_documents f
  where f.business_id = v_penda and f.ncf_number = 'B0100016833'
    and f.status::text = 'active' and f.total = 284.64
    and regexp_replace(coalesce(f.customer_rnc, ''), '\D', '', 'g') = '101003383';
  if not found then
    raise exception 'B0100016833 ya no es la factura activa de C3 por 284.64 con RNC 101003383. Revisar antes.';
  end if;

  -- Secuencia B01 vigente y con números (ver encabezado).
  select count(*) filter (where s.is_active and s.current_number < s.range_end
                            and (s.expiration_date is null or s.expiration_date > current_date)),
         count(*) filter (where not s.is_active and s.current_number < s.range_end
                            and (s.expiration_date is null or s.expiration_date > current_date)),
         string_agg(coalesce(s.prefix, 'B01') || ' activa=' || s.is_active || ' va por ' || s.current_number
                    || ' hasta ' || s.range_end || ' vence ' || coalesce(to_char(s.expiration_date, 'DD/MM/YYYY'), 'sin fecha')
                    || case when s.expiration_date is not null and s.expiration_date <= current_date then ' VENCIDA' else '' end
                    || case when s.current_number >= s.range_end then ' AGOTADA' else '' end, '; ')
    into v_activas, v_apagadas, v_estado
  from public.ncf_sequences s
  where s.business_id = v_penda and s.ncf_type::text = 'B01';

  if v_activas = 0 then
    if v_apagadas = 1 then
      select s.id into v_seq
      from public.ncf_sequences s
      where s.business_id = v_penda and s.ncf_type::text = 'B01' and not s.is_active
        and s.current_number < s.range_end
        and (s.expiration_date is null or s.expiration_date > current_date);
      update public.ncf_sequences set is_active = true where id = v_seq;
      v_encendida := true;
    else
      raise exception 'No hay una secuencia B01 vigente con números (%). Un B01 vencido o agotado no es válido: hace falta E31 o un rango nuevo de la DGII.',
        coalesce(v_estado, 'NINGUNA B01 registrada');
    end if;
  end if;

  -- 2) EL COBRO VA A C2, como B01 a nombre del cliente. offline_ncf de paso
  --    para que el trigger no lo convierta en E31; se borra en el 2º UPDATE.
  update public.payments
  set check_id = v_check,
      requested_ncf_type = 'B01',
      customer_rnc = '101003383',
      offline_ncf = 'PASO-B01-2FFC0DDC'
  where id = v_pay;

  update public.payments set offline_ncf = null where id = v_pay;

  if (select requested_ncf_type::text from public.payments where id = v_pay) <> 'B01' then
    raise exception 'El cobro no quedó pidiendo B01. Revertido.';
  end if;

  -- 3) EMISIÓN por el camino del sistema.
  v_doc := public.create_fiscal_document(v_order, v_check);

  -- 4) NOMBRE (si salió vacío) y FECHA del cobro.
  update public.fiscal_documents
  set customer_name = v_nombre
  where id = v_doc.id and nullif(btrim(coalesce(customer_name, '')), '') is null;

  update public.fiscal_documents
  set created_at = v_cobro,
      issued_at  = v_cobro
  where id = v_doc.id;

  -- 5) VERIFICACIÓN — cualquier diferencia revierte TODO.
  select * into v_doc from public.fiscal_documents where id = v_doc.id;
  if v_doc.ncf_type::text <> 'B01' or v_doc.ncf_number not like 'B01%' or coalesce(v_doc.is_electronic, false) then
    raise exception 'Salió % (%), no un B01 de papel. Revertido.', v_doc.ncf_number, v_doc.ncf_type;
  end if;
  if coalesce((to_jsonb(v_doc) ->> 'offline_issued')::boolean, false) then
    raise exception 'Salió por la rama offline. Revertido.';
  end if;
  if regexp_replace(coalesce(v_doc.customer_rnc, ''), '\D', '', 'g') <> '101003383' then
    raise exception 'El RNC salió «%», no 101003383. Revertido.', v_doc.customer_rnc;
  end if;
  if nullif(btrim(coalesce(v_doc.customer_name, '')), '') is null then
    raise exception 'El comprobante quedó sin nombre de cliente. Revertido.';
  end if;
  if (to_jsonb(v_doc) ->> 'check_id') is distinct from v_check::text then
    raise exception 'El comprobante no quedó en la subcuenta C2. Revertido.';
  end if;
  if abs(v_doc.total - 539.87) > 0.01
     or abs(coalesce(v_doc.itbis_amount, 0) - 75.92) > 0.05
     or abs(coalesce(v_doc.service_fee, 0) - 42.18) > 0.05
     or abs(coalesce(v_doc.subtotal, 0) - 421.77) > 0.05 then
    raise exception 'Montos distintos al papel: base % · ITBIS % · ley % · total % (esperado 421.77 · 75.92 · 42.18 · 539.87). Revertido.',
      v_doc.subtotal, v_doc.itbis_amount, v_doc.service_fee, v_doc.total;
  end if;
  if (select fiscal_document_id from public.payments where id = v_pay) is distinct from v_doc.id then
    raise exception 'El cobro no quedó ligado al comprobante nuevo. Revertido.';
  end if;
  if v_doc.created_at is distinct from v_cobro or v_doc.issued_at is distinct from v_cobro then
    raise exception 'La fecha no quedó en la del cobro. Revertido.';
  end if;
  if not exists (select 1 from public.fiscal_documents f
                 where f.business_id = v_penda and f.ncf_number = 'B0100016833'
                   and f.status::text = 'active' and f.total = 284.64) then
    raise exception 'B0100016833 cambió. Revertido.';
  end if;

  if to_regclass('public.alanube_emit_outbox') is not null then
    execute 'select count(*) from public.alanube_emit_outbox where fiscal_document_id = $1'
      into v_n using v_doc.id;
    if v_n > 0 then
      raise exception 'El B01 quedó en la cola de envío a la DGII. Revertido.';
    end if;
  end if;

  -- La secuencia B01 vuelve a quedar como estaba.
  if v_encendida then
    update public.ncf_sequences set is_active = false where id = v_seq;
  end if;

  raise notice 'OK — % por % a % (RNC 101003383), subcuenta C2 de 2FFC0DDC, fecha %.%  Commit.',
    v_doc.ncf_number, v_doc.total, v_doc.customer_name,
    to_char(v_cobro at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS'),
    case when v_encendida then ' (la secuencia B01 estaba apagada: se usó y quedó apagada otra vez)' else '' end;
end $$;

commit;

-- ============================================================================
-- REPORTE (la última consulta: es la que muestra el SQL Editor)
-- ============================================================================
select 'comprobante' as que,
       f.ncf_number || ' · ' || f.ncf_type::text || ' · ' || coalesce(f.status::text, '—')
       || ' · base ' || coalesce(f.subtotal::text, '—') || ' · ITBIS ' || coalesce(f.itbis_amount::text, '—')
       || ' · ley ' || coalesce(f.service_fee::text, '—')
       || ' · total ' || coalesce(f.total::text, '—') || ' · ' || coalesce(f.customer_name, '—') || ' RNC ' || coalesce(f.customer_rnc, '—')
       || ' · subcuenta ' || coalesce((select c.label from public.order_checks c where c.id::text = to_jsonb(f) ->> 'check_id'), '—')
       || ' · emitido ' || to_char(coalesce(f.issued_at, f.created_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS') as detalle
from public.fiscal_documents f
where f.order_id = '2ffc0ddc-6bdd-42dd-a9d6-eb91edbf30ff'::uuid
union all
select 'cobro',
       to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') || ' · ' || p.amount
       || ' · subcuenta ' || coalesce((select c.label from public.order_checks c where c.id = p.check_id), 'NINGUNA')
       || ' · NCF ' || coalesce((select f.ncf_number from public.fiscal_documents f where f.id = p.fiscal_document_id), 'NINGUNO')
from public.payments p
where p.order_id = '2ffc0ddc-6bdd-42dd-a9d6-eb91edbf30ff'::uuid
union all
select 'secuencia B01',
       'activa=' || s.is_active || ' · va por ' || s.current_number || ' de ' || s.range_end
from public.ncf_sequences s
where s.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid and s.ncf_type::text = 'B01'
order by 1, 2;

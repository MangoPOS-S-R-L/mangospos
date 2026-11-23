-- =============================================================================
-- LA PENDA EXPRESS — B01 NUEVO para la subcuenta C3 de la orden 60AE6F24
-- (mesa M32, 03/10/2026, RD$10,727.25, SEMILLAS LENOVO RNC 131246291) · 20-nov
-- =============================================================================
-- QUÉ PASÓ (diagnósticos penda_factura_perdida_* y penda_orden_60ae6f24_*):
--   C2 (2,519.30) se cobró por su subcuenta → B0100016808. C3 (10,727.25) se
--   cobró como «orden entera» (payments.check_id NULL) y la función de ese día le
--   devolvió el comprobante activo de la orden (el de C2): el papel salió con
--   B0100016808 y el total de C3, y en la base ese cobro quedó SIN comprobante.
--
-- DECISIÓN (20-nov): comprobante B (papel) NUEVO para C3: un B01 (crédito
--   fiscal) con fecha de HOY a nombre de SEMILLAS LENOVO RNC 131246291, con el
--   siguiente número de la secuencia B01 de La Penda. NO va a la DGII (es papel):
--   entra al 607 del mes en que se emite.
--
-- POR QUÉ DOS UPDATE: La Penda está en e-CF y trg_010_payments_paper_to_electronic
--   (20261118_0002) convierte B01→E31 al escribir requested_ncf_type. El trigger
--   no toca un cobro con offline_ncf, así que se escribe B01 junto con un
--   offline_ncf de paso y en el 2º UPDATE se borra (sin tocar requested_ncf_type,
--   el trigger no corre). La emisión va por la rama NORMAL (generate_ncf B01).
--   El trigger queda igual para todos los demás cobros.
--   Si la secuencia B01 está APAGADA (se apagó al pasar a e-CF) pero vigente y
--   con números, se enciende solo dentro de la transacción y se apaga antes del
--   commit. Vencida o agotada: aborta (un B01 vencido no es válido).
--
-- QUÉ HACE (por el MISMO camino del sistema, nada a mano):
--   1. El cobro de 10,727.25 pasa a la subcuenta C3 (lo que de verdad cobró),
--      con requested_ncf_type = B01 y el RNC del cliente.
--   2. public.create_fiscal_document(orden, C3): genera el NCF, arma el
--      comprobante con los totales de C3 y liga el cobro.
--   3. Verifica ANTES del commit: B01, RNC 131246291, total 10,727.25, ITBIS
--      1,515.55, ley 791.97, base 8,419.73, subcuenta C3, cobro ligado y
--      B0100016808 intacto. Si algo no cuadra → excepción → NO se escribe nada
--      y NO se envía nada.
--
-- ⚠ Consume un número B01. Si después hay que deshacerlo, se ANULA el comprobante
--   (no se borra: el número ya se usó).
--   B0100016808 NO se toca: sigue siendo la factura de C2 (2,519.30).
--   El papel de C3 con B0100016808 queda sin valor: al cliente se le entrega el
--   B01 nuevo (reimpresión de la subcuenta C3 desde Historial).
--
-- Se puede correr dos veces: la 2ª se niega («ya tiene comprobante»).
-- Pegar COMPLETO en el SQL Editor y correr. La tabla del final es el reporte.
-- =============================================================================

begin;

do $$
declare
  v_penda    uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_order    uuid;
  v_check    uuid;
  v_pay      uuid;
  v_biz      uuid;
  v_doc      public.fiscal_documents;
  v_n        int;
  v_lineas   numeric;
  v_activas  int;
  v_apagadas int;
  v_estado   text;
  v_seq      uuid;
  v_encendida boolean := false;
begin
  -- 1) GUARDAS — nada se escribe hasta pasar todas.
  select count(*), min(o.id::text)::uuid, min(coalesce(ts.business_id, z.business_id)::text)::uuid
    into v_n, v_order, v_biz
  from public.orders o
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  where o.id between '60ae6f24-0000-0000-0000-000000000000'::uuid
                 and '60ae6f24-ffff-ffff-ffff-ffffffffffff'::uuid;
  if v_n <> 1 or v_biz is distinct from v_penda then
    raise exception 'No encuentro una sola orden 60AE6F24 de La Penda (% filas, negocio %).', v_n, v_biz;
  end if;

  select count(*), min(c.id::text)::uuid into v_n, v_check
  from public.order_checks c
  where c.order_id = v_order and c.id::text like '6fd560e4%' and c.label = 'C3';
  if v_n <> 1 then
    raise exception 'No encuentro la subcuenta C3 (6fd560e4) de la orden.';
  end if;

  select coalesce(sum(oi.total), 0) into v_lineas
  from public.order_items oi
  where oi.check_id = v_check and oi.status::text <> 'void';
  if abs(v_lineas - 10727.25) > 1 then
    raise exception 'Las líneas de C3 suman % y no 10,727.25: revisar antes de emitir.', v_lineas;
  end if;

  select count(*), min(p.id::text)::uuid into v_n, v_pay
  from public.payments p
  where p.order_id = v_order and p.id::text like '2778af9e%'
    and p.amount = 10727.25 and p.status::text = 'completed';
  if v_n <> 1 then
    raise exception 'No encuentro el cobro 2778af9e de 10,727.25 completado.';
  end if;

  if exists (select 1 from public.fiscal_documents f
             where f.order_id = v_order and f.status::text = 'active'
               and (f.payment_id = v_pay or (to_jsonb(f) ->> 'check_id') = v_check::text)) then
    raise exception 'C3 ya tiene comprobante: %. No se hace nada.',
      (select string_agg(f.ncf_number, ', ') from public.fiscal_documents f
        where f.order_id = v_order and f.status::text = 'active'
          and (f.payment_id = v_pay or (to_jsonb(f) ->> 'check_id') = v_check::text));
  end if;

  if (select p.check_id from public.payments p where p.id = v_pay) is not null
     or (select p.fiscal_document_id from public.payments p where p.id = v_pay) is not null then
    raise exception 'El cobro 2778af9e ya no está como se diagnosticó (tiene subcuenta o comprobante). No se hace nada.';
  end if;

  if not exists (select 1 from public.fiscal_documents f
                 where f.business_id = v_penda and f.ncf_number = 'B0100016808'
                   and f.status::text = 'active' and f.total = 2519.30) then
    raise exception 'B0100016808 ya no es la factura activa de C2 por 2,519.30. Revisar antes.';
  end if;

  -- Secuencia B01 vigente y con números. Si está APAGADA (se apagó al pasar a
  -- e-CF), se enciende SOLO dentro de esta transacción y se apaga antes del
  -- commit: las cajas nunca la ven activa. Vencida o agotada → no se emite.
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

  -- 2) EL COBRO VA A C3, como B01 a nombre del cliente. offline_ncf de paso
  --    para que el trigger no lo convierta en E31; se borra en el 2º UPDATE.
  update public.payments
  set check_id = v_check,
      requested_ncf_type = 'B01',
      customer_rnc = '131246291',
      offline_ncf = 'PASO-B01-60AE6F24'
  where id = v_pay;

  update public.payments set offline_ncf = null where id = v_pay;

  if (select requested_ncf_type::text from public.payments where id = v_pay) <> 'B01' then
    raise exception 'El cobro no quedó pidiendo B01. Revertido.';
  end if;

  -- 3) EMISIÓN por el camino del sistema.
  v_doc := public.create_fiscal_document(v_order, v_check);

  -- 4) VERIFICACIÓN — cualquier diferencia revierte TODO (y no se envía nada).
  select * into v_doc from public.fiscal_documents where id = v_doc.id;
  if v_doc.ncf_type::text <> 'B01' or v_doc.ncf_number not like 'B01%' or coalesce(v_doc.is_electronic, false) then
    raise exception 'Salió % (%), no un B01 de papel. Revertido.', v_doc.ncf_number, v_doc.ncf_type;
  end if;
  if coalesce((to_jsonb(v_doc) ->> 'offline_issued')::boolean, false) then
    raise exception 'Salió por la rama offline (fecha del cobro). Revertido.';
  end if;
  if regexp_replace(coalesce(v_doc.customer_rnc, ''), '\D', '', 'g') <> '131246291' then
    raise exception 'El RNC salió «%», no 131246291. Revertido.', v_doc.customer_rnc;
  end if;
  if (to_jsonb(v_doc) ->> 'check_id') is distinct from v_check::text then
    raise exception 'El comprobante no quedó en la subcuenta C3. Revertido.';
  end if;
  if v_doc.total <> 10727.25
     or abs(coalesce(v_doc.itbis_amount, 0) - 1515.55) > 0.05
     or abs(coalesce(v_doc.service_fee, 0) - 791.97) > 0.05
     or abs(coalesce(v_doc.subtotal, 0) - 8419.73) > 0.05 then
    raise exception 'Montos distintos al papel: base % · ITBIS % · ley % · total % (esperado 8,419.73 · 1,515.55 · 791.97 · 10,727.25). Revertido.',
      v_doc.subtotal, v_doc.itbis_amount, v_doc.service_fee, v_doc.total;
  end if;
  if (select fiscal_document_id from public.payments where id = v_pay) is distinct from v_doc.id then
    raise exception 'El cobro no quedó ligado al comprobante nuevo. Revertido.';
  end if;
  if not exists (select 1 from public.fiscal_documents f
                 where f.business_id = v_penda and f.ncf_number = 'B0100016808'
                   and f.status::text = 'active' and f.total = 2519.30) then
    raise exception 'B0100016808 cambió. Revertido.';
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

  raise notice 'OK — % por % a SEMILLAS LENOVO (RNC 131246291), subcuenta C3 de 60AE6F24.%  Commit.',
    v_doc.ncf_number, v_doc.total,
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
       || ' · e-CF ' || coalesce(f.ecf_status::text, '—')
       || ' · emitido ' || to_char(coalesce(f.issued_at, f.created_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as detalle
from public.fiscal_documents f
where f.order_id between '60ae6f24-0000-0000-0000-000000000000'::uuid
                     and '60ae6f24-ffff-ffff-ffff-ffffffffffff'::uuid
union all
select 'cobro',
       to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') || ' · ' || p.amount
       || ' · subcuenta ' || coalesce((select c.label from public.order_checks c where c.id = p.check_id), 'NINGUNA')
       || ' · NCF ' || coalesce((select f.ncf_number from public.fiscal_documents f where f.id = p.fiscal_document_id), 'NINGUNO')
from public.payments p
where p.order_id between '60ae6f24-0000-0000-0000-000000000000'::uuid
                     and '60ae6f24-ffff-ffff-ffff-ffffffffffff'::uuid
order by 1, 2;

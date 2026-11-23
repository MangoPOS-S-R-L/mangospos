-- =============================================================================
-- LA PENDA EXPRESS — B0100017749 con la fecha de la VENTA (03/10), no de hoy
-- · 20-nov-2026
-- =============================================================================
-- B0100017749 se emitió hoy (CORREGIR_penda_B01_subcuenta_C3_60ae6f24.sql) para
-- la subcuenta C3 de la orden 60AE6F24, cobrada el 03/10/2026 18:44:43. Con la
-- fecha de hoy sale en las ventas de HOY. Pedido del dueño: que no salga ahí.
--
-- QUÉ HACE: pone created_at e issued_at del comprobante en la fecha y hora del
-- cobro (los reportes filtran por una u otra). El cobro, la caja y la orden ya
-- están en el 03/10 y NO se tocan.
--
-- ⚠ El 607 lo toma por fecha: B0100017749 pasa al de OCTUBRE. Si el de octubre
--   ya se presentó, el contador decide si lo rectifica.
--
-- Guardas: solo el B0100017749 de La Penda, activo, por 10,727.25, del cobro
-- 2778af9e. Se puede correr dos veces (la 2ª no cambia nada).
-- Pegar COMPLETO en el SQL Editor. La tabla del final es el reporte.
-- =============================================================================

begin;

do $$
declare
  v_penda uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_doc   uuid;
  v_pay   uuid;
  v_fecha timestamptz;
  v_n     int;
begin
  select count(*), min(f.id::text)::uuid, min(f.payment_id::text)::uuid
    into v_n, v_doc, v_pay
  from public.fiscal_documents f
  where f.business_id = v_penda and f.ncf_number = 'B0100017749'
    and f.status::text = 'active' and f.total = 10727.25;
  if v_n <> 1 then
    raise exception 'No encuentro un solo B0100017749 activo de 10,727.25 en La Penda (% filas).', v_n;
  end if;

  select p.created_at into v_fecha
  from public.payments p
  where p.id = v_pay and p.id::text like '2778af9e%'
    and p.amount = 10727.25 and p.fiscal_document_id = v_doc;
  if v_fecha is null then
    raise exception 'El comprobante no está ligado al cobro 2778af9e de 10,727.25. No se hace nada.';
  end if;

  update public.fiscal_documents
  set created_at = v_fecha,
      issued_at  = v_fecha
  where id = v_doc
    and (created_at is distinct from v_fecha or issued_at is distinct from v_fecha);
  get diagnostics v_n = row_count;

  if (select created_at from public.fiscal_documents where id = v_doc) is distinct from v_fecha
     or (select issued_at from public.fiscal_documents where id = v_doc) is distinct from v_fecha then
    raise exception 'La fecha no quedó en la del cobro. Revertido.';
  end if;

  raise notice 'OK — B0100017749 queda con fecha % (% fila cambiada).',
    to_char(v_fecha at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS'), v_n;
end $$;

commit;

select f.ncf_number as ncf,
       to_char(f.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS') as creado,
       to_char(f.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS') as emitido,
       f.total,
       (select to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI:SS')
          from public.payments p where p.id = f.payment_id) as cobro
from public.fiscal_documents f
where f.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid
  and f.ncf_number in ('B0100016808', 'B0100017749')
order by f.ncf_number;

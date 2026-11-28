-- =============================================================================
-- 20261123_0005 — Abono al total de lo que debe un cliente
-- =============================================================================
--
-- PROBLEMA. Cuentas por Cobrar mostraba una tarjeta por cada venta fiada; el
-- cliente que debe 6 facturas y trae RD$5,000 obligaba a decidir a mano a
-- cuál abonar, una por una, con un recibo por cada una.
--
-- QUÉ HACE.
--   · `fn_register_customer_abono(cliente, monto, método, referencia, caja)`:
--     reparte el monto entre sus créditos abiertos, del que vence primero al
--     último (a igual vencimiento, el más viejo), en UNA transacción, con UN
--     número de recibo (AB-00001) y, si es efectivo, UN depósito en la caja.
--     Devuelve el recibo con el detalle de qué facturas cubrió.
--   · El número del recibo deja de ser único por fila: un abono al total
--     escribe una fila por factura, todas con el mismo número. La numeración
--     sigue protegida por el mismo candado (pg_advisory_xact_lock) que usa
--     fn_register_credit_abono_v2, que sigue igual para el abono a una factura.
--
-- IDEMPOTENTE. Reversa: 20261123_0005_customer_credit_abono_total_ROLLBACK.sql.
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('public.fn_register_credit_abono_v2(uuid,numeric,text,text,uuid)') is null then
    raise exception 'Falta 20260902_0002 (recibos de abono): no se aplicó nada.';
  end if;
  -- El número del recibo deja de ser único (abajo). Si la v2 de ESTA base
  -- dependiera de ese índice (on conflict), quitarlo la rompería.
  if pg_get_functiondef(
       'public.fn_register_credit_abono_v2(uuid,numeric,text,text,uuid)'::regprocedure)
     ilike '%on conflict%' then
    raise exception 'fn_register_credit_abono_v2 usa ON CONFLICT en esta base: revisar antes de aplicar. No se aplicó nada.';
  end if;
end $$;

drop index if exists public.uq_credit_payments_business_code;
create index if not exists ix_credit_payments_business_code
  on public.credit_payments (business_id, code)
  where code is not null;

comment on column public.credit_payments.code is
  'Número del recibo (AB-00001) por negocio. Un abono al total del cliente '
  '(fn_register_customer_abono) escribe una fila por factura con el MISMO '
  'número. Ver 20260902_0002 y 20261123_0005.';

create or replace function public.fn_register_customer_abono(
  p_customer_id uuid,
  p_amount numeric,
  p_payment_method_code text default 'cash',
  p_reference text default null,
  p_session_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_business      uuid;
  v_customer_name text;
  v_method_id     uuid;
  v_method_code   text;
  v_method_name   text;
  v_total         numeric := 0;
  v_original      numeric := 0;
  v_left          numeric;
  v_apply         numeric;
  v_seq           bigint;
  v_code          text;
  v_reference     text := nullif(btrim(coalesce(p_reference, '')), '');
  v_now           timestamptz := now();
  v_lines         jsonb := '[]'::jsonb;
  v_ncf           text;
  r               record;
  v_credit        public.customer_credits;
  v_payment_id    uuid;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'ABONO_AMOUNT_INVALID';
  end if;

  select c.business_id, c.name into v_business, v_customer_name
    from public.customers c
   where c.id = p_customer_id;
  if v_business is null then
    raise exception 'CUSTOMER_NOT_FOUND';
  end if;
  if not public.user_has_business_access(auth.uid(), v_business) then
    raise exception 'ACCESS_DENIED';
  end if;

  -- Los créditos abiertos, bloqueados y en el orden en que se pagan.
  perform 1
    from public.customer_credits cc
   where cc.customer_id = p_customer_id
     and cc.business_id = v_business
     and coalesce(cc.status, 'pending') not in ('paid', 'cancelled')
     and coalesce(cc.balance, 0) > 0
   order by cc.id
     for update;

  select coalesce(sum(cc.balance), 0), coalesce(sum(cc.original_amount), 0)
    into v_total, v_original
    from public.customer_credits cc
   where cc.customer_id = p_customer_id
     and cc.business_id = v_business
     and coalesce(cc.status, 'pending') not in ('paid', 'cancelled')
     and coalesce(cc.balance, 0) > 0;

  if v_total <= 0 then
    raise exception 'CREDIT_ALREADY_CLOSED';
  end if;
  if p_amount > v_total + 0.01 then
    raise exception 'ABONO_EXCEEDS_BALANCE: abono % > saldo %',
      round(p_amount, 2), round(v_total, 2);
  end if;

  v_method_code := lower(coalesce(nullif(btrim(p_payment_method_code), ''), 'cash'));
  select pm.id, pm.name into v_method_id, v_method_name
    from public.payment_methods pm
   where pm.business_id = v_business
     and pm.code = v_method_code
   limit 1;

  -- Mismo candado y misma numeración que fn_register_credit_abono_v2.
  perform pg_advisory_xact_lock(
    hashtextextended(v_business::text || ':credit_abono_code', 0));
  select coalesce(
           max(nullif(regexp_replace(code, '\D', '', 'g'), '')::bigint), 0) + 1
    into v_seq
    from public.credit_payments
   where business_id = v_business
     and code is not null;
  v_code := 'AB-' || lpad(v_seq::text, 5, '0');

  v_left := round(least(p_amount, v_total), 2);

  if v_method_code = 'cash' then
    if p_session_id is null then
      raise exception 'CASH_SESSION_REQUIRED';
    end if;
    if not exists (
      select 1 from public.cash_register_sessions cs
       where cs.id = p_session_id
         and cs.status = 'open'
         and cs.closed_at is null
    ) then
      raise exception 'CASH_SESSION_NOT_OPEN';
    end if;

    insert into public.cash_transactions(
      session_id, amount, type, description, related_order_id)
    values (
      p_session_id, v_left, 'deposit',
      'Abono a crédito ' || v_code ||
        coalesce(' · ' || nullif(btrim(v_customer_name), ''), ''),
      null
    );
  end if;

  for r in
    select cc.id
      from public.customer_credits cc
     where cc.customer_id = p_customer_id
       and cc.business_id = v_business
       and coalesce(cc.status, 'pending') not in ('paid', 'cancelled')
       and coalesce(cc.balance, 0) > 0
     order by coalesce(cc.due_date, cc.created_at::date), cc.created_at, cc.id
  loop
    exit when v_left <= 0;
    select * into v_credit from public.customer_credits where id = r.id;
    v_apply := round(least(v_left, v_credit.balance), 2);
    continue when v_apply <= 0;

    insert into public.credit_payments(
      credit_id, business_id, code, amount, payment_method_id,
      reference, received_by, session_id)
    values (
      v_credit.id, v_business, v_code, v_apply, v_method_id,
      v_reference, auth.uid(), p_session_id)
    returning id into v_payment_id;

    update public.customer_credits
       set balance = greatest(round(balance - v_apply, 2), 0),
           status  = case when round(balance - v_apply, 2) <= 0
                          then 'paid' else 'partial' end
     where id = v_credit.id
     returning * into v_credit;

    -- El comprobante de la venta, para que el recibo diga qué factura cubrió.
    select fd.ncf_number into v_ncf
      from public.fiscal_documents fd
     where fd.status = 'active'
       and fd.ncf_type::text not in ('B03', 'B04', 'E33', 'E34')
       and (fd.id = v_credit.fiscal_document_id
            or (v_credit.fiscal_document_id is null and fd.order_id = v_credit.order_id))
     order by fd.issued_at desc nulls last
     limit 1;

    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'payment_id',      v_payment_id,
      'credit_id',       v_credit.id,
      'order_id',        v_credit.order_id,
      'ncf',             v_ncf,
      'sold_at',         v_credit.created_at,
      'amount',          v_apply,
      'balance_after',   v_credit.balance,
      'original_amount', v_credit.original_amount,
      'credit_status',   v_credit.status
    ));
    v_left := round(v_left - v_apply, 2);
  end loop;

  return jsonb_build_object(
    'code',            v_code,
    'customer_id',     p_customer_id,
    'customer_name',   v_customer_name,
    'amount',          round(least(p_amount, v_total), 2),
    'method_code',     v_method_code,
    'method_name',     coalesce(v_method_name, initcap(v_method_code)),
    'reference',       v_reference,
    'created_at',      v_now,
    'balance_before',  round(v_total, 2),
    'balance_after',   greatest(round(v_total - least(p_amount, v_total), 2), 0),
    'original_amount', round(v_original, 2),
    'lines',           v_lines
  );
end;
$$;

comment on function public.fn_register_customer_abono(uuid, numeric, text, text, uuid) is
  'Abono al total de lo que debe un cliente: se reparte del crédito que vence '
  'primero al último, con un solo recibo y un solo depósito en caja. '
  'Ver 20261123_0005.';

revoke all on function public.fn_register_customer_abono(uuid, numeric, text, text, uuid) from public, anon;
grant execute on function public.fn_register_customer_abono(uuid, numeric, text, text, uuid) to authenticated;

notify pgrst, 'reload schema';

commit;

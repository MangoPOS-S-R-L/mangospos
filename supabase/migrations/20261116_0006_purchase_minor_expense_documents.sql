-- =============================================================================
-- 20261116_0006 — Comprobante de Compras (E41 / B11) y Gastos Menores (E43 / B13)
-- =============================================================================
--
-- Pedido del dueño (16-nov-2026): activar todos los tipos de comprobante. Tras
-- la nota de débito (20261116_0003) siguen los dos que emite el negocio cuando
-- COMPRA o GASTA, no cuando vende:
--
--   · Compras (E41 / B11): se le compra a alguien que no da NCF (un informal,
--     una persona física). El negocio emite el comprobante a nombre del
--     proveedor. Se emite DESDE LA COMPRA (le pone el NCF emitido a la compra y
--     a su cuenta por pagar) o suelto desde Ajustes.
--     Retenciones por línea: cada línea es Bien o Servicio; a los SERVICIOS se
--     les retiene el % de ITBIS y el % de ISR que mande la app (la app propone
--     100 % y 10 %, que se pueden cambiar). Los bienes no llevan retención
--     (Alanube solo admite el ISR retenido en líneas de servicio).
--   · Gastos Menores (E43 / B13): parqueos, peajes, taxis, compras chiquitas
--     sin factura. Sin comprador y TODO exento (la DGII exige
--     IndicadorFacturacion 4 en este tipo). Se emite desde Ajustes.
--
-- Serie: electrónica (E41/E43) si el negocio tiene e-CF (fiscal_settings.
-- ecf_enabled), papel (B11/B13) si no. E41/E43 exigen la fecha de vencimiento
-- de la autorización (la DGII la valida): sin ella no se emite nada.
--
-- Esto NO es una venta: no tiene orden ni cobro (order_id y payment_id nulos),
-- y los reportes de ventas / 607 lo dejan fuera por tipo.
--
-- ENTREGA
--   1. fiscal_documents: payment_type (1 contado, 2 crédito), itbis_withheld,
--      isr_withheld, purchase_order_id (la compra que respalda el E41).
--      Índice único: una compra, un comprobante de compras activo.
--   2. fiscal_document_items: good_service (1 bien, 2 servicio),
--      itbis_withheld, isr_withheld.
--   3. fn_issue_expense_document(...): valida, numera, guarda documento y
--      líneas y, si viene de una compra, le pone el NCF a la compra y a su CxP.
--      Idempotente por p_request_id. La e-CF la manda a la DGII el trigger de
--      siempre (tg_alanube_enqueue_emission) + emit-document (/purchases,
--      /minor-expenses).
--
-- IDEMPOTENTE. Columnas nuevas nulas o con default: no cambia lo que ya existe.
-- Reversa: 20261116_0006_purchase_minor_expense_documents_ROLLBACK.sql
-- =============================================================================

begin;

-- ── 1. Documento ────────────────────────────────────────────────────────────

alter table public.fiscal_documents
  add column if not exists payment_type smallint,
  add column if not exists itbis_withheld numeric not null default 0,
  add column if not exists isr_withheld numeric not null default 0,
  add column if not exists purchase_order_id uuid
    references public.purchase_orders(id) on delete set null;

do $$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.fiscal_documents'::regclass
                   and conname = 'fiscal_documents_payment_type_check') then
    alter table public.fiscal_documents
      add constraint fiscal_documents_payment_type_check
      check (payment_type is null or payment_type in (1, 2, 3));
  end if;
end $$;

comment on column public.fiscal_documents.payment_type is
  'TipoPago del e-CF: 1 contado, 2 crédito, 3 gratuito. Solo lo llenan los '
  'comprobantes que lo eligen (compras E41/B11, gastos menores). Nulo = la regla '
  'de siempre del emisor.';
comment on column public.fiscal_documents.itbis_withheld is
  'ITBIS retenido al proveedor (E41/B11). Suma de fiscal_document_items.itbis_withheld.';
comment on column public.fiscal_documents.isr_withheld is
  'ISR retenido al proveedor (E41/B11). Suma de fiscal_document_items.isr_withheld.';
comment on column public.fiscal_documents.purchase_order_id is
  'Compra que respalda el comprobante de compras (E41/B11). Nulo si se emitió suelto.';

create unique index if not exists uq_fiscal_documents_purchase_order
  on public.fiscal_documents (purchase_order_id)
  where purchase_order_id is not null and status <> 'cancelled';

-- ── 2. Líneas ───────────────────────────────────────────────────────────────

alter table public.fiscal_document_items
  add column if not exists good_service smallint,
  add column if not exists itbis_withheld numeric not null default 0,
  add column if not exists isr_withheld numeric not null default 0;

do $$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.fiscal_document_items'::regclass
                   and conname = 'fiscal_document_items_good_service_check') then
    alter table public.fiscal_document_items
      add constraint fiscal_document_items_good_service_check
      check (good_service is null or good_service in (1, 2));
  end if;
end $$;

comment on column public.fiscal_document_items.good_service is
  'IndicadorBienoServicio del e-CF: 1 bien, 2 servicio. Nulo = bien.';

-- ── 3. Emisión ──────────────────────────────────────────────────────────────

create or replace function public.fn_issue_expense_document(
  p_business_id uuid,
  p_kind text,                    -- 'purchase' (E41/B11) | 'minor_expense' (E43/B13)
  p_lines jsonb,
  p_supplier_name text,
  p_supplier_rnc text,
  p_purchase_order_id uuid,
  p_payment_type smallint,        -- 1 contado | 2 crédito
  p_itbis_withheld_pct numeric,   -- % del ITBIS de cada línea de SERVICIO
  p_isr_withheld_pct numeric,     -- % de la base de cada línea de SERVICIO
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_purchase    boolean := p_kind = 'purchase';
  v_electronic  boolean;
  v_type        public.ncf_type;
  v_seq         record;
  v_po          record;
  v_existing    public.fiscal_documents%rowtype;
  v_key         text;
  v_ncf         text;
  v_doc_id      uuid;
  v_attempts    integer := 0;
  v_constraint  text;
  v_name        text := left(nullif(btrim(coalesce(p_supplier_name, '')), ''), 150);
  v_rnc         text := nullif(regexp_replace(coalesce(p_supplier_rnc, ''), '\D', '', 'g'), '');
  v_pay         smallint := coalesce(p_payment_type, 1);
  v_itbis_pct   numeric := coalesce(p_itbis_withheld_pct, 0);
  v_isr_pct     numeric := coalesce(p_isr_withheld_pct, 0);
  v_line        jsonb;
  v_concept     text;
  v_qty         numeric;
  v_price       numeric;
  v_rate        numeric;
  v_gs          smallint;
  v_amount      numeric;
  v_line_itbis  numeric;
  v_w_itbis     numeric;
  v_w_isr       numeric;
  v_taxable     numeric := 0;
  v_exempt      numeric := 0;
  v_itbis       numeric := 0;
  v_sum_w_itbis numeric := 0;
  v_sum_w_isr   numeric := 0;
  v_clean       jsonb := '[]'::jsonb;
  v_num_re      constant text := '^\s*[0-9]+(\.[0-9]+)?\s*$';
begin
  if p_request_id is null then
    raise exception 'fn_issue_expense_document: falta p_request_id' using errcode = '22023';
  end if;
  if p_kind is null or p_kind not in ('purchase', 'minor_expense') then
    raise exception 'fn_issue_expense_document: p_kind debe ser purchase o minor_expense'
      using errcode = '22023';
  end if;
  if auth.uid() is not null
     and not public.user_has_business_access(auth.uid(), p_business_id) then
    raise exception 'Sin acceso al negocio' using errcode = '42501';
  end if;

  -- Doble toque / reintento: la misma solicitud devuelve el mismo documento.
  v_key := 'expense-doc:' || p_request_id::text;
  select * into v_existing
  from public.fiscal_documents
  where business_id = p_business_id and idempotency_key = v_key;
  if found then
    return jsonb_build_object(
      'status', 'already_issued', 'document_id', v_existing.id,
      'ncf_number', v_existing.ncf_number, 'ncf_type', v_existing.ncf_type,
      'is_electronic', v_existing.is_electronic, 'total', v_existing.total,
      'itbis_withheld', v_existing.itbis_withheld, 'isr_withheld', v_existing.isr_withheld);
  end if;

  -- Proveedor y opciones ---------------------------------------------------
  if v_purchase then
    if v_name is null then
      return jsonb_build_object('status', 'invalid', 'reason', 'sin_proveedor');
    end if;
    -- RNC (9) o cédula (11): la DGII lo exige en el comprobante de compras.
    if v_rnc is null or length(v_rnc) not in (9, 11) then
      return jsonb_build_object('status', 'invalid', 'reason', 'rnc_invalido');
    end if;
    if v_itbis_pct < 0 or v_itbis_pct > 100 or v_isr_pct < 0 or v_isr_pct > 100 then
      return jsonb_build_object('status', 'invalid', 'reason', 'retencion_invalida');
    end if;
  else
    -- El gasto menor no lleva comprador ni retenciones.
    if p_purchase_order_id is not null then
      return jsonb_build_object('status', 'invalid', 'reason', 'gasto_con_compra');
    end if;
    v_rnc := null;
    v_itbis_pct := 0;
    v_isr_pct := 0;
  end if;
  if v_pay not in (1, 2) then
    return jsonb_build_object('status', 'invalid', 'reason', 'tipo_pago_invalido');
  end if;

  -- Compra de respaldo -----------------------------------------------------
  if p_purchase_order_id is not null then
    select id, business_id, status::text as status, nullif(btrim(coalesce(ncf, '')), '') as ncf
      into v_po
    from public.purchase_orders
    where id = p_purchase_order_id
    for update;
    if not found or v_po.business_id <> p_business_id then
      return jsonb_build_object('status', 'not_found', 'reason', 'compra');
    end if;
    if v_po.status not in ('received', 'partial') then
      return jsonb_build_object('status', 'not_applicable', 'reason', 'compra_no_recibida',
                                'purchase_status', v_po.status);
    end if;
    if v_po.ncf is not null then
      return jsonb_build_object('status', 'not_applicable', 'reason', 'compra_con_ncf',
                                'ncf', v_po.ncf);
    end if;
    if exists (select 1 from public.fiscal_documents
               where purchase_order_id = p_purchase_order_id and status <> 'cancelled') then
      return jsonb_build_object('status', 'not_applicable', 'reason', 'compra_con_comprobante');
    end if;
  end if;

  -- Líneas -----------------------------------------------------------------
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    return jsonb_build_object('status', 'invalid', 'reason', 'sin_lineas');
  end if;
  if jsonb_array_length(p_lines) > 200 then
    return jsonb_build_object('status', 'invalid', 'reason', 'demasiadas_lineas');
  end if;

  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_concept := left(nullif(btrim(coalesce(v_line ->> 'concept', '')), ''), 80);
    v_qty := case when coalesce(v_line ->> 'quantity', '1') ~ v_num_re
                  then (coalesce(v_line ->> 'quantity', '1'))::numeric end;
    v_price := case when coalesce(v_line ->> 'unit_price', '') ~ v_num_re
                    then (v_line ->> 'unit_price')::numeric end;
    v_rate := case when coalesce(v_line ->> 'itbis_rate', '0') ~ v_num_re
                   then (coalesce(v_line ->> 'itbis_rate', '0'))::numeric end;
    v_gs := case coalesce(v_line ->> 'good_service', '1') when '1' then 1 when '2' then 2 end;
    if v_concept is null or v_qty is null or v_qty <= 0 or v_price is null
       or v_rate is null or v_rate not in (0, 18) or v_gs is null then
      return jsonb_build_object('status', 'invalid', 'reason', 'linea_invalida', 'line', v_line);
    end if;
    -- Gasto menor: todo exento (IndicadorFacturacion 4 obligatorio en el E43).
    if not v_purchase and v_rate <> 0 then
      return jsonb_build_object('status', 'invalid', 'reason', 'gasto_con_itbis', 'line', v_line);
    end if;
    -- El e-CF admite la cantidad con 2 decimales: con más (0.125 kg) la línea
    -- se declara como 1 unidad por el monto, que es lo que se pagó.
    v_amount := round(v_qty * v_price, 2);
    if v_amount <= 0 then
      return jsonb_build_object('status', 'invalid', 'reason', 'linea_invalida', 'line', v_line);
    end if;
    if v_qty <> round(v_qty, 2) then
      v_qty := 1;
    end if;
    v_line_itbis := round(v_amount * v_rate / 100, 2);
    if v_gs = 2 then
      v_w_itbis := round(v_line_itbis * v_itbis_pct / 100, 2);
      v_w_isr := round(v_amount * v_isr_pct / 100, 2);
    else
      v_w_itbis := 0;
      v_w_isr := 0;
    end if;
    if v_rate > 0 then v_taxable := v_taxable + v_amount; else v_exempt := v_exempt + v_amount; end if;
    v_itbis := v_itbis + v_line_itbis;
    v_sum_w_itbis := v_sum_w_itbis + v_w_itbis;
    v_sum_w_isr := v_sum_w_isr + v_w_isr;
    v_clean := v_clean || jsonb_build_object(
      'concept', v_concept, 'quantity', v_qty, 'amount', v_amount, 'rate', v_rate,
      'itbis', v_line_itbis, 'gs', v_gs, 'w_itbis', v_w_itbis, 'w_isr', v_w_isr);
  end loop;

  -- Secuencia ----------------------------------------------------------------
  select coalesce(fs.ecf_enabled, false) into v_electronic
  from public.fiscal_settings fs
  where fs.business_id = p_business_id;
  v_electronic := coalesce(v_electronic, false);

  v_type := (case
               when v_purchase and v_electronic then 'E41'
               when v_purchase then 'B11'
               when v_electronic then 'E43'
               else 'B13'
             end)::text::public.ncf_type;

  -- Mismo predicado que generate_ncf para no prometer un número que no va a dar.
  select s.id, s.expiration_date into v_seq
  from public.ncf_sequences s
  where s.business_id = p_business_id
    and s.ncf_type = v_type
    and s.is_active = true
    and s.current_number < s.range_end
    and (s.expiration_date is null or s.expiration_date > current_date)
  order by s.created_at desc, s.id desc
  limit 1;

  if not found then
    return jsonb_build_object('status', 'no_sequence', 'ncf_type', v_type);
  end if;
  if v_electronic and v_seq.expiration_date is null then
    return jsonb_build_object('status', 'no_sequence_due_date', 'ncf_type', v_type);
  end if;

  -- Emisión ------------------------------------------------------------------
  loop
    begin
      v_ncf := public.generate_ncf(p_business_id, v_type);

      insert into public.fiscal_documents (
        business_id, order_id, payment_id,
        ncf_type, ncf_number, ncf_sequence_id,
        customer_rnc, customer_name,
        subtotal, discount, tax_exempt, taxable_amount, itbis_amount,
        service_fee, tip, total,
        is_electronic, payment_type, itbis_withheld, isr_withheld, purchase_order_id,
        issued_by, idempotency_key
      ) values (
        p_business_id, null, null,
        v_type, v_ncf, v_seq.id,
        -- En el comprobante de compras el «comprador» del e-CF es el proveedor.
        v_rnc, coalesce(v_name, 'Gastos menores'),
        v_taxable + v_exempt, 0, v_exempt, v_taxable, v_itbis,
        0, 0, v_taxable + v_exempt + v_itbis,
        v_electronic, v_pay, v_sum_w_itbis, v_sum_w_isr, p_purchase_order_id,
        auth.uid(), v_key
      )
      returning id into v_doc_id;

      exit;
    exception
      when unique_violation then
        get stacked diagnostics v_constraint = CONSTRAINT_NAME;
        -- Otra pestaña ganó con la misma solicitud: devolver ese.
        if v_constraint = 'idx_fiscal_docs_idempotency' then
          select * into v_existing from public.fiscal_documents
          where business_id = p_business_id and idempotency_key = v_key;
          return jsonb_build_object(
            'status', 'already_issued', 'document_id', v_existing.id,
            'ncf_number', v_existing.ncf_number, 'ncf_type', v_existing.ncf_type,
            'is_electronic', v_existing.is_electronic, 'total', v_existing.total,
            'itbis_withheld', v_existing.itbis_withheld, 'isr_withheld', v_existing.isr_withheld);
        end if;
        if v_constraint = 'uq_fiscal_documents_purchase_order' then
          return jsonb_build_object('status', 'not_applicable', 'reason', 'compra_con_comprobante');
        end if;
        if v_constraint not in ('fiscal_documents_business_id_ncf_number_key',
                                'fiscal_documents_ncf_number_key') then
          raise;
        end if;
        v_attempts := v_attempts + 1;
        if v_attempts >= 20 then
          raise exception 'Demasiadas colisiones de NCF al emitir el comprobante'
            using errcode = 'P0001';
        end if;
    end;
  end loop;

  insert into public.fiscal_document_items (
    document_id, product_name, quantity, unit_price, discount,
    is_tax_exempt, tax_rate, tax_amount, total,
    good_service, itbis_withheld, isr_withheld
  )
  select v_doc_id, l ->> 'concept', (l ->> 'quantity')::numeric,
         -- Precio coherente con el monto declarado (cantidad × precio = monto).
         round((l ->> 'amount')::numeric / (l ->> 'quantity')::numeric, 4), 0,
         (l ->> 'rate')::numeric = 0, (l ->> 'rate')::numeric, (l ->> 'itbis')::numeric,
         (l ->> 'amount')::numeric + (l ->> 'itbis')::numeric,
         (l ->> 'gs')::smallint, (l ->> 'w_itbis')::numeric, (l ->> 'w_isr')::numeric
  from jsonb_array_elements(v_clean) as l;

  -- La compra queda con su comprobante: el mismo NCF que se habría escrito a
  -- mano si el proveedor lo hubiera dado.
  if p_purchase_order_id is not null then
    update public.purchase_orders set ncf = v_ncf where id = p_purchase_order_id;
    update public.supplier_credits set ncf = v_ncf
     where purchase_order_id = p_purchase_order_id
       and nullif(btrim(coalesce(ncf, '')), '') is null;
  end if;

  return jsonb_build_object(
    'status', 'issued', 'document_id', v_doc_id,
    'ncf_number', v_ncf, 'ncf_type', v_type, 'is_electronic', v_electronic,
    'total', v_taxable + v_exempt + v_itbis,
    'itbis_withheld', v_sum_w_itbis, 'isr_withheld', v_sum_w_isr);
end;
$function$;

alter function public.fn_issue_expense_document(uuid, text, jsonb, text, text, uuid, smallint, numeric, numeric, uuid)
  owner to postgres;
revoke all on function public.fn_issue_expense_document(uuid, text, jsonb, text, text, uuid, smallint, numeric, numeric, uuid)
  from public, anon;
grant execute on function public.fn_issue_expense_document(uuid, text, jsonb, text, text, uuid, smallint, numeric, numeric, uuid)
  to authenticated, service_role;

comment on function public.fn_issue_expense_document(uuid, text, jsonb, text, text, uuid, smallint, numeric, numeric, uuid) is
  'Emite un comprobante de compras (E41/B11, con retenciones a servicios) o de gastos '
  'menores (E43/B13, todo exento). Si viene de una compra le pone el NCF a la compra y '
  'a su CxP. Líneas en fiscal_document_items. Idempotente por request_id. 20261116_0006.';

commit;

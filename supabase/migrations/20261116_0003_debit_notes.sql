-- =============================================================================
-- 20261116_0003 — Nota de débito (E33 electrónica / B03 papel)
-- =============================================================================
--
-- Pedido del dueño (16-nov-2026): activar los e-CF que faltaban, empezando por
-- la nota de débito. Decisiones:
--   · Se le puede hacer a CUALQUIER comprobante de venta: E31/E32/E44/E45
--     (aceptado por la DGII) o B01/B02/B14/B15/B16 en papel.
--   · Es SOLO el documento: el cargo queda a crédito y el cobro se registra
--     aparte (abono o ingreso de caja). No toca caja ni pagos.
--   · Se emite desde Ajustes → Notas de crédito y débito.
--
-- fn_issue_debit_note(original, líneas, motivo, request_id):
--   · Líneas: [{ "concept": text, "amount": base SIN ITBIS > 0,
--               "itbis_rate": 18 | 0 }] (0 = exento). Hasta 50.
--   · Calcula ITBIS por línea y los totales; guarda la nota en
--     fiscal_documents (related_document_id = original, modification_code 3
--     «corrige montos») y sus líneas en fiscal_document_items, que es de donde
--     emit-document las lee (la nota NO declara las líneas de la orden).
--   · El original NO se toca: sigue activo (la nota suma, no anula). Puede
--     tener varias notas de débito.
--   · Número: la secuencia E33 (electrónico) o B03 (papel) activa. La E33 exige
--     la fecha de vencimiento de la autorización (la DGII la valida); sin ella
--     no se emite nada, para no quemar un número en un rechazo seguro.
--   · Idempotente por p_request_id (fiscal_documents.idempotency_key): un
--     doble toque devuelve la misma nota.
--   · La E33 la manda a la DGII el trigger de siempre (tg_alanube_enqueue_emission)
--     + emit-document (/debit-notes).
--
-- Reversa: 20261116_0003_debit_notes_ROLLBACK.sql (las notas ya emitidas quedan).
-- =============================================================================

begin;

create or replace function public.fn_issue_debit_note(
  p_fiscal_document_id uuid,
  p_lines jsonb,
  p_reason text,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_doc        public.fiscal_documents%rowtype;
  v_existing   public.fiscal_documents%rowtype;
  v_note_type  public.ncf_type;
  v_seq        record;
  v_ncf        text;
  v_note_id    uuid;
  v_attempts   integer := 0;
  v_constraint text;
  v_reason     text := nullif(btrim(coalesce(p_reason, '')), '');
  v_key        text;
  v_line       jsonb;
  v_concept    text;
  v_amount     numeric;
  v_rate       numeric;
  v_line_itbis numeric;
  v_taxable    numeric := 0;
  v_exempt     numeric := 0;
  v_itbis      numeric := 0;
  v_clean      jsonb := '[]'::jsonb;
begin
  if p_request_id is null then
    raise exception 'fn_issue_debit_note: falta p_request_id' using errcode = '22023';
  end if;

  select * into v_doc
  from public.fiscal_documents
  where id = p_fiscal_document_id
  for update;

  if not found then
    return jsonb_build_object('status', 'not_found');
  end if;

  if auth.uid() is not null
     and not public.user_has_business_access(auth.uid(), v_doc.business_id) then
    raise exception 'Sin acceso al negocio del comprobante' using errcode = '42501';
  end if;

  -- Doble toque / reintento: la misma solicitud devuelve la misma nota.
  v_key := 'debit-note:' || p_request_id::text;
  select * into v_existing
  from public.fiscal_documents
  where business_id = v_doc.business_id and idempotency_key = v_key;
  if found then
    return jsonb_build_object(
      'status', 'already_issued',
      'debit_note_id', v_existing.id,
      'ncf_number', v_existing.ncf_number,
      'ncf_type', v_existing.ncf_type,
      'is_electronic', v_existing.is_electronic,
      'total', v_existing.total,
      'original_ncf', v_doc.ncf_number
    );
  end if;

  if v_reason is null then
    return jsonb_build_object('status', 'invalid', 'reason', 'sin_motivo');
  end if;

  if coalesce(btrim(v_doc.ncf_number), '') = '' then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'sin_ncf');
  end if;
  if v_doc.ncf_type::text in ('E33', 'E34', 'B03', 'B04') then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'es_nota');
  end if;
  if v_doc.ncf_type::text not in ('E31', 'E32', 'E44', 'E45', 'B01', 'B02', 'B14', 'B15', 'B16') then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'no_es_venta');
  end if;
  if coalesce(v_doc.status, 'active') <> 'active' then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'anulado');
  end if;
  -- La DGII valida el e-NCF referenciado: tiene que existir allá y estar
  -- aceptado (Alanube retiene la nota mientras el original no sea final).
  if v_doc.is_electronic
     and (v_doc.alanube_document_id is null or coalesce(v_doc.ecf_status, '') <> 'accepted') then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'no_aceptado',
                              'ecf_status', v_doc.ecf_status);
  end if;

  -- Líneas ---------------------------------------------------------------
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    return jsonb_build_object('status', 'invalid', 'reason', 'sin_lineas');
  end if;
  if jsonb_array_length(p_lines) > 50 then
    return jsonb_build_object('status', 'invalid', 'reason', 'demasiadas_lineas');
  end if;

  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_concept := left(nullif(btrim(coalesce(v_line ->> 'concept', '')), ''), 80);
    v_amount := case when coalesce(v_line ->> 'amount', '') ~ '^\s*[0-9]+(\.[0-9]+)?\s*$'
                     then round((v_line ->> 'amount')::numeric, 2) end;
    v_rate := case when coalesce(v_line ->> 'itbis_rate', '18') ~ '^\s*[0-9]+(\.[0-9]+)?\s*$'
                   then (coalesce(v_line ->> 'itbis_rate', '18'))::numeric end;
    if v_concept is null or v_amount is null or v_amount <= 0 or v_rate is null or v_rate not in (0, 18) then
      return jsonb_build_object('status', 'invalid', 'reason', 'linea_invalida', 'line', v_line);
    end if;
    v_line_itbis := round(v_amount * v_rate / 100, 2);
    if v_rate > 0 then v_taxable := v_taxable + v_amount; else v_exempt := v_exempt + v_amount; end if;
    v_itbis := v_itbis + v_line_itbis;
    v_clean := v_clean || jsonb_build_object('concept', v_concept, 'amount', v_amount,
                                             'rate', v_rate, 'itbis', v_line_itbis);
  end loop;

  -- Secuencia --------------------------------------------------------------
  v_note_type := (case when v_doc.is_electronic then 'E33' else 'B03' end)::text::public.ncf_type;

  -- Mismo predicado que generate_ncf para no prometer un número que no va a dar.
  select s.id, s.expiration_date into v_seq
  from public.ncf_sequences s
  where s.business_id = v_doc.business_id
    and s.ncf_type = v_note_type
    and s.is_active = true
    and s.current_number < s.range_end
    and (s.expiration_date is null or s.expiration_date > current_date)
  order by s.created_at desc, s.id desc
  limit 1;

  if not found then
    return jsonb_build_object('status', 'no_sequence', 'ncf_type', v_note_type);
  end if;
  if v_doc.is_electronic and v_seq.expiration_date is null then
    return jsonb_build_object('status', 'no_sequence_due_date', 'ncf_type', v_note_type);
  end if;

  -- Emisión ------------------------------------------------------------------
  loop
    begin
      v_ncf := public.generate_ncf(v_doc.business_id, v_note_type);

      insert into public.fiscal_documents (
        business_id, order_id, check_id, payment_id, customer_id,
        ncf_type, ncf_number, ncf_sequence_id,
        customer_rnc, customer_name, customer_address,
        subtotal, discount, tax_exempt, taxable_amount, itbis_amount,
        service_fee, tip, total,
        is_electronic, related_document_id, modification_code, modification_reason,
        issued_by, idempotency_key
      ) values (
        -- Sin order_id ni check_id: idx_fd_unique_active_per_scope (20260513_0002)
        -- admite un solo comprobante activo por orden/subcuenta, y el original
        -- sigue activo. La nota llega a él por related_document_id.
        v_doc.business_id, null, null,
        -- Sin payment_id: la nota no cobra (el cobro va aparte).
        null, v_doc.customer_id,
        v_note_type, v_ncf, v_seq.id,
        v_doc.customer_rnc, v_doc.customer_name, v_doc.customer_address,
        v_taxable + v_exempt, 0, v_exempt, v_taxable, v_itbis,
        0, 0, v_taxable + v_exempt + v_itbis,
        v_doc.is_electronic, v_doc.id,
        3,  -- corrige montos del comprobante modificado
        v_reason,
        auth.uid(), v_key
      )
      returning id into v_note_id;

      exit;
    exception
      when unique_violation then
        get stacked diagnostics v_constraint = CONSTRAINT_NAME;
        -- Otra pestaña ganó con la misma solicitud: devolver esa.
        if v_constraint = 'idx_fiscal_docs_idempotency' then
          select * into v_existing from public.fiscal_documents
          where business_id = v_doc.business_id and idempotency_key = v_key;
          return jsonb_build_object(
            'status', 'already_issued',
            'debit_note_id', v_existing.id,
            'ncf_number', v_existing.ncf_number,
            'ncf_type', v_existing.ncf_type,
            'is_electronic', v_existing.is_electronic,
            'total', v_existing.total,
            'original_ncf', v_doc.ncf_number
          );
        end if;
        if v_constraint not in ('fiscal_documents_business_id_ncf_number_key',
                                'fiscal_documents_ncf_number_key') then
          raise;
        end if;
        v_attempts := v_attempts + 1;
        if v_attempts >= 20 then
          raise exception 'Demasiadas colisiones de NCF al emitir la nota de débito'
            using errcode = 'P0001';
        end if;
    end;
  end loop;

  insert into public.fiscal_document_items (
    document_id, product_name, quantity, unit_price, discount,
    is_tax_exempt, tax_rate, tax_amount, total
  )
  select v_note_id, l ->> 'concept', 1, (l ->> 'amount')::numeric, 0,
         (l ->> 'rate')::numeric = 0, (l ->> 'rate')::numeric, (l ->> 'itbis')::numeric,
         (l ->> 'amount')::numeric + (l ->> 'itbis')::numeric
  from jsonb_array_elements(v_clean) as l;

  return jsonb_build_object(
    'status', 'issued',
    'debit_note_id', v_note_id,
    'ncf_number', v_ncf,
    'ncf_type', v_note_type,
    'is_electronic', v_doc.is_electronic,
    'total', v_taxable + v_exempt + v_itbis,
    'original_ncf', v_doc.ncf_number
  );
end;
$function$;

alter function public.fn_issue_debit_note(uuid, jsonb, text, uuid) owner to postgres;
revoke all on function public.fn_issue_debit_note(uuid, jsonb, text, uuid) from public, anon;
grant execute on function public.fn_issue_debit_note(uuid, jsonb, text, uuid) to authenticated, service_role;

comment on function public.fn_issue_debit_note(uuid, jsonb, text, uuid) is
  'Emite una nota de débito (E33/B03) sobre un comprobante de venta. Solo el documento: '
  'no cobra. Líneas en fiscal_document_items. Idempotente por request_id. 20261116_0003.';

commit;

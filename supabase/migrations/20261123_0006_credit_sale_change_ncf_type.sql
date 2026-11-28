-- =============================================================================
-- 20261123_0006 — Cambiar el comprobante de una venta a crédito
-- =============================================================================
--
-- PROBLEMA. Una venta fiada salió con B02/E32 (consumo) y el cliente vuelve
-- pidiendo crédito fiscal (B01/E31), o al revés. No había forma de hacerlo
-- desde la app: anular la venta borra el crédito.
--
-- QUÉ HACE. `fn_credit_change_ncf_type(crédito, tipo, rnc, nombre, motivo)`,
-- en UNA transacción:
--   1. Encuentra el comprobante activo de la venta (por el crédito, su pago o
--      su orden).
--   2. Si hace falta, emite la NOTA DE CRÉDITO que lo anula ante la DGII:
--        · e-CF aceptado (E31, E32…)  → E34. Decisión del dueño 23-nov: sin
--          la nota, la DGII vería la venta dos veces. Es la única excepción a
--          «nota solo para crédito fiscal» (20261104_0002).
--        · B01 en papel               → B04 (la regla de siempre).
--        · B02 y demás en papel       → sin nota: se anula (va al 608).
--        · e-CF nunca enviado o rechazado → sin nota: no existe para la DGII.
--      La nota no guarda order_id ni check_id (idx_fd_unique_active_per_scope
--      admite un solo comprobante activo por venta, y ese lugar es del nuevo);
--      `ecf_line_scope = 'all_of_related'` le dice a emit-document que declare
--      las líneas del comprobante que anula.
--   3. Anula el comprobante viejo y emite el nuevo con el mismo pedido, los
--      mismos montos y el comprador nuevo. El pago y el crédito apuntan al
--      nuevo. Los e-CF quedan encolados (tg_alanube_enqueue_emission).
--
-- NO SE PUEDE si el e-CF está esperando respuesta de la DGII o enviándose en
-- ese momento: se pide reintentar en unos minutos.
--
-- ORDEN: aplicar esta migración → desplegar emit-document → publicar la app.
-- IDEMPOTENTE. Reversa: 20261123_0006_credit_sale_change_ncf_type_ROLLBACK.sql.
-- =============================================================================

begin;

-- La columna existe desde 20261118_0001; se repite por si esa no se aplicó.
alter table public.fiscal_documents
  add column if not exists ecf_line_scope text;

alter table public.fiscal_documents
  drop constraint if exists fiscal_documents_ecf_line_scope_check;
alter table public.fiscal_documents
  add constraint fiscal_documents_ecf_line_scope_check
  check (ecf_line_scope is null or ecf_line_scope in ('excess_of_related', 'all_of_related'))
  not valid;

comment on column public.fiscal_documents.ecf_line_scope is
  'Solo notas sin order_id: excess_of_related = declara las líneas de la orden que no '
  'son de la subcuenta del comprobante que corrige (20261118_0001); all_of_related = '
  'declara todas las líneas del comprobante que anula (cambio de comprobante, 20261123_0006).';

create or replace function public.fn_credit_change_ncf_type(
  p_credit_id     uuid,
  p_new_type      text,
  p_customer_rnc  text default null,
  p_customer_name text default null,
  p_reason        text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user       uuid := auth.uid();
  v_credit     public.customer_credits;
  v_doc        public.fiscal_documents;
  v_doc_id     uuid;
  v_customer   jsonb;
  v_role       text;
  v_new        text := upper(btrim(coalesce(p_new_type, '')));
  v_new_type   public.ncf_type;
  v_new_elec   boolean;
  v_ecf        boolean := false;
  v_rnc        text;
  v_name       text;
  v_reason     text := nullif(btrim(coalesce(p_reason, '')), '');
  v_note_type  public.ncf_type;
  v_note_id    uuid;
  v_note_ncf   text;
  v_note_seq   uuid;
  v_new_id     uuid;
  v_new_ncf    text;
  v_new_seq    uuid;
  v_attempts   integer;
  v_constraint text;
  v_busy       boolean := false;
  v_has_cycle  boolean;
  v_has_lock   boolean;
  v_has_fee    boolean;
  v_label      text;
  v_twin       text;
begin
  select * into v_credit from public.customer_credits where id = p_credit_id for update;
  if not found
     or (v_user is not null
         and not public.user_has_business_access(v_user, v_credit.business_id)) then
    raise exception 'CREDIT_NOT_FOUND';
  end if;
  if coalesce(v_credit.status, '') = 'cancelled' then
    raise exception 'NCF_CHANGE_INVALID: el crédito está cancelado';
  end if;

  -- Mismo permiso que anular un pago.
  if v_user is not null then
    v_role := public.user_business_role(v_user, v_credit.business_id);
    if coalesce(v_role, '') not in ('owner', 'admin', 'manager')
       and not public.user_has_business_permission(v_credit.business_id, 'pagos.anular_pago') then
      raise exception 'NCF_CHANGE_DENIED';
    end if;
  elsif coalesce(auth.role(), '') in ('anon', 'authenticated') then
    raise exception 'AUTH_REQUIRED';
  end if;

  -- ── 1. El comprobante de la venta ──
  v_doc_id := v_credit.fiscal_document_id;
  if v_doc_id is null and exists (
       select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'customer_credits'
          and column_name = 'payment_id') then
    execute 'select p.fiscal_document_id from public.payments p
               join public.customer_credits cc on cc.payment_id = p.id
              where cc.id = $1'
      into v_doc_id using p_credit_id;
  end if;
  if v_doc_id is null then
    select fd.id into v_doc_id
      from public.fiscal_documents fd
     where fd.order_id = v_credit.order_id
       and fd.status = 'active'
       and fd.ncf_type::text not in ('B03', 'B04', 'E33', 'E34')
     order by fd.issued_at desc nulls last
     limit 1;
  end if;

  select * into v_doc from public.fiscal_documents where id = v_doc_id for update;
  if not found or v_doc.status <> 'active'
     or coalesce(btrim(v_doc.ncf_number), '') = '' then
    raise exception 'NCF_CHANGE_INVALID: esta venta no tiene un comprobante activo';
  end if;
  if v_doc.ncf_type::text in ('B03', 'B04', 'E33', 'E34') then
    raise exception 'NCF_CHANGE_INVALID: el comprobante de esta venta es una nota';
  end if;

  -- ── 2. El tipo nuevo ──
  if v_new not in ('B01', 'B02', 'B14', 'B15', 'B16', 'E31', 'E32', 'E44', 'E45') then
    raise exception 'NCF_CHANGE_INVALID: % no es un comprobante de venta', coalesce(nullif(v_new, ''), '(vacío)');
  end if;
  if v_new = v_doc.ncf_type::text then
    raise exception 'NCF_CHANGE_INVALID: la venta ya tiene %', v_new;
  end if;
  v_new_type := v_new::public.ncf_type;
  v_new_elec := v_new like 'E%';

  -- Mismo criterio que el cobro (offeredSaleNcfType en la app): el papel no
  -- va si el negocio es electrónico o si tiene el e-CF gemelo cargado.
  select coalesce(fs.ecf_enabled, false) into v_ecf
    from public.fiscal_settings fs
   where fs.business_id = v_credit.business_id;
  v_twin := case v_new when 'B01' then 'E31' when 'B02' then 'E32'
                       when 'B14' then 'E44' when 'B15' then 'E45' end;
  if not v_new_elec and (coalesce(v_ecf, false) or exists (
       select 1 from public.ncf_sequences s
        where s.business_id = v_credit.business_id
          and s.ncf_type::text = v_twin
          and s.is_active = true)) then
    raise exception 'NCF_CHANGE_INVALID: este negocio factura electrónico: elige % y no %',
      coalesce(v_twin, 'un e-CF'), v_new;
  end if;
  if v_doc.is_electronic and not v_new_elec then
    raise exception 'NCF_CHANGE_INVALID: un comprobante electrónico no se cambia a papel';
  end if;

  -- ── 3. El comprador ──
  select to_jsonb(c) into v_customer
    from public.customers c
   where c.id = coalesce(v_credit.customer_id, v_doc.customer_id);

  v_rnc := regexp_replace(coalesce(
             nullif(btrim(p_customer_rnc), ''),
             nullif(btrim(v_customer ->> 'tax_id'), ''),
             nullif(btrim(v_doc.customer_rnc), ''),
             ''), '\D', '', 'g');
  if v_rnc = '' then v_rnc := null; end if;
  if v_new in ('B01', 'B14', 'B15', 'E31', 'E44', 'E45')
     and (v_rnc is null or length(v_rnc) not in (9, 11)) then
    raise exception 'NCF_CHANGE_INVALID: % necesita el RNC (9 dígitos) o la cédula (11) del cliente', v_new;
  end if;
  if v_rnc is not null and length(v_rnc) not in (9, 11) then
    v_rnc := null;
  end if;

  v_name := coalesce(
              nullif(btrim(p_customer_name), ''),
              nullif(btrim(v_customer ->> 'legal_name'), ''),
              nullif(btrim(v_customer ->> 'name'), ''),
              nullif(btrim(v_doc.customer_name), ''),
              'Consumidor Final');

  -- ── 4. ¿Hace falta nota? ¿Se puede ahora? ──
  if v_doc.is_electronic then
    if v_doc.alanube_document_id is null then
      if to_regclass('public.alanube_emit_outbox') is not null then
        execute 'select exists (select 1 from public.alanube_emit_outbox
                                 where fiscal_document_id = $1 and status = ''processing'')'
          into v_busy using v_doc.id;
      end if;
      if v_busy then
        raise exception 'NCF_CHANGE_RETRY: % se está enviando a la DGII en este momento; intenta en un minuto',
          v_doc.ncf_number;
      end if;
      -- Nunca salió: para la DGII no existe. Se anula sin nota.
    elsif coalesce(v_doc.ecf_status, '') = 'accepted' then
      v_note_type := 'E34'::text::public.ncf_type;
    elsif coalesce(v_doc.ecf_status, '') <> 'rejected' then
      raise exception 'NCF_CHANGE_RETRY: % todavía no tiene respuesta de la DGII (%); intenta en unos minutos',
        v_doc.ncf_number, coalesce(nullif(v_doc.ecf_status, ''), 'sin estado');
    end if;
  elsif v_doc.ncf_type::text = 'B01' then
    v_note_type := 'B04'::text::public.ncf_type;
  end if;

  -- Que el negocio tenga las series. Si una está agotada, generate_ncf pasa
  -- al tramo en cola (20261116_0007) o falla, y entonces se deshace todo.
  if v_note_type is not null and not exists (
       select 1 from public.ncf_sequences s
        where s.business_id = v_credit.business_id
          and s.ncf_type = v_note_type
          and s.is_active = true) then
    raise exception 'NCF_CHANGE_NO_SEQUENCE: falta una secuencia % activa para la nota de crédito que anula %',
      v_note_type, v_doc.ncf_number;
  end if;
  if not exists (
       select 1 from public.ncf_sequences s
        where s.business_id = v_credit.business_id
          and s.ncf_type = v_new_type
          and s.is_active = true) then
    raise exception 'NCF_CHANGE_NO_SEQUENCE: falta una secuencia % activa', v_new;
  end if;

  v_label := format('Cambio de comprobante %s → %s', v_doc.ncf_number, v_new)
             || coalesce('. ' || v_reason, '');

  -- ── 5. Anular el viejo (libera el lugar de la venta) ──
  update public.fiscal_documents
     set status              = 'cancelled',
         cancelled_at        = now(),
         cancelled_by        = v_user,
         cancellation_reason = v_label
   where id = v_doc.id;

  -- ── 6. La nota que lo anula ante la DGII ──
  if v_note_type is not null then
    v_attempts := 0;
    loop
      begin
        v_note_ncf := public.generate_ncf(v_credit.business_id, v_note_type);
        -- La fila que acaba de numerar (generate_ncf usa la más reciente).
        select s.id into v_note_seq
          from public.ncf_sequences s
         where s.business_id = v_credit.business_id
           and s.ncf_type = v_note_type
           and s.is_active = true
         order by s.created_at desc, s.id desc
         limit 1;
        insert into public.fiscal_documents (
          business_id, order_id, check_id, payment_id, customer_id,
          ncf_type, ncf_number, ncf_sequence_id,
          customer_rnc, customer_name, customer_address,
          subtotal, discount, tax_exempt, taxable_amount, itbis_amount,
          service_fee, tip, total, is_electronic,
          related_document_id, modification_code, modification_reason,
          issued_by, ecf_line_scope
        ) values (
          v_doc.business_id, null, null, null, v_doc.customer_id,
          v_note_type, v_note_ncf, v_note_seq,
          v_doc.customer_rnc, v_doc.customer_name, v_doc.customer_address,
          -- Montos EXACTOS del original: con código 1 la DGII exige que la
          -- nota sume lo mismo que el comprobante que anula (AP3014).
          v_doc.subtotal, v_doc.discount, v_doc.tax_exempt, v_doc.taxable_amount,
          v_doc.itbis_amount, v_doc.service_fee, v_doc.tip, v_doc.total,
          v_doc.is_electronic,
          v_doc.id, 1, v_label,
          v_user, 'all_of_related'
        )
        returning id into v_note_id;
        exit;
      exception
        when unique_violation then
          get stacked diagnostics v_constraint = CONSTRAINT_NAME;
          if v_constraint not in ('fiscal_documents_business_id_ncf_number_key',
                                  'fiscal_documents_ncf_number_key') then
            raise;
          end if;
          v_attempts := v_attempts + 1;
          if v_attempts >= 20 then
            raise exception 'Demasiadas colisiones de NCF al emitir la nota de crédito';
          end if;
        when raise_exception then
          if sqlerrm ilike '%secuencia ncf%' then
            raise exception 'NCF_CHANGE_NO_SEQUENCE: % (nota de crédito que anula %)', sqlerrm, v_doc.ncf_number;
          end if;
          raise;
      end;
    end loop;

    update public.fiscal_documents
       set related_document_id = v_note_id
     where id = v_doc.id;
  end if;

  -- ── 7. El comprobante nuevo: misma venta, mismos montos, otro comprador ──
  select exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'fiscal_documents'
                    and column_name = 'sales_note_cycle_applied') into v_has_cycle;
  select exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'fiscal_documents'
                    and column_name = 'sale_totals_locked') into v_has_lock;
  select exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'fiscal_documents'
                    and column_name = 'delivery_fee') into v_has_fee;

  v_attempts := 0;
  loop
    begin
      v_new_ncf := public.generate_ncf(v_credit.business_id, v_new_type);
      select s.id into v_new_seq
        from public.ncf_sequences s
       where s.business_id = v_credit.business_id
         and s.ncf_type = v_new_type
         and s.is_active = true
       order by s.created_at desc, s.id desc
       limit 1;
      -- Columnas opcionales por SQL dinámico (la BD viva puede no tenerlas):
      --   sales_note_cycle_applied = true: la venta ya contó en el ciclo de
      --     notas de venta; sin esto, un B02/E32 nuevo lo reiniciaría.
      --   sale_totals_locked = true: los montos son los de la venta cerrada;
      --     mover el pago al nuevo no debe recalcularlos.
      execute format(
        'insert into public.fiscal_documents (
           business_id, order_id, check_id, payment_id, customer_id,
           ncf_type, ncf_number, ncf_sequence_id,
           customer_rnc, customer_name, customer_address,
           subtotal, discount, tax_exempt, taxable_amount, itbis_amount,
           service_fee, tip, total, is_electronic,
           related_document_id, issued_by%s%s%s
         ) values (
           $1, $2, $3, $4, $5,
           $6, $7, $8,
           $9, $10, $11,
           $12, $13, $14, $15, $16,
           $17, $18, $19, $20,
           $21, $22%s%s%s
         ) returning id',
        case when v_has_cycle then ', sales_note_cycle_applied' else '' end,
        case when v_has_lock then ', sale_totals_locked' else '' end,
        case when v_has_fee then ', delivery_fee' else '' end,
        case when v_has_cycle then ', true' else '' end,
        case when v_has_lock then ', true' else '' end,
        case when v_has_fee then ', $23' else '' end)
      into v_new_id
      using v_doc.business_id, v_doc.order_id, v_doc.check_id, v_doc.payment_id,
            coalesce(v_credit.customer_id, v_doc.customer_id),
            v_new_type, v_new_ncf, v_new_seq,
            v_rnc, v_name, v_doc.customer_address,
            v_doc.subtotal, v_doc.discount, v_doc.tax_exempt, v_doc.taxable_amount,
            v_doc.itbis_amount, v_doc.service_fee, v_doc.tip, v_doc.total, v_new_elec,
            v_doc.id, v_user,
            coalesce((to_jsonb(v_doc) ->> 'delivery_fee')::numeric, 0);
      exit;
    exception
      when unique_violation then
        get stacked diagnostics v_constraint = CONSTRAINT_NAME;
        if v_constraint not in ('fiscal_documents_business_id_ncf_number_key',
                                'fiscal_documents_ncf_number_key') then
          raise;
        end if;
        v_attempts := v_attempts + 1;
        if v_attempts >= 20 then
          raise exception 'Demasiadas colisiones de NCF al emitir el comprobante nuevo';
        end if;
      when raise_exception then
        if sqlerrm ilike '%secuencia ncf%' then
          raise exception 'NCF_CHANGE_NO_SEQUENCE: %', sqlerrm;
        end if;
        raise;
    end;
  end loop;

  -- emit-document no manda E31/E44/E45 sin la fecha de vencimiento del rango.
  if v_new_elec and v_new <> 'E32' and exists (
       select 1 from public.ncf_sequences s
        where s.id = v_new_seq and s.expiration_date is null) then
    raise exception 'NCF_CHANGE_NO_SEQUENCE: la secuencia % no tiene fecha de vencimiento; agrégala en Comprobantes', v_new;
  end if;

  -- ── 8. Pago, crédito y ficha del cliente apuntan al nuevo ──
  update public.payments
     set fiscal_document_id = v_new_id
   where fiscal_document_id = v_doc.id;

  update public.customer_credits
     set fiscal_document_id = v_new_id
   where id = p_credit_id
      or fiscal_document_id = v_doc.id;

  if v_rnc is not null and v_customer is not null
     and nullif(btrim(v_customer ->> 'tax_id'), '') is null then
    update public.customers
       set tax_id = v_rnc
     where id = (v_customer ->> 'id')::uuid;
  end if;

  return jsonb_build_object(
    'credit_id',     p_credit_id,
    'original_id',   v_doc.id,
    'original_ncf',  v_doc.ncf_number,
    'original_type', v_doc.ncf_type,
    'note_id',       v_note_id,
    'note_ncf',      v_note_ncf,
    'note_type',     v_note_type,
    'new_id',        v_new_id,
    'new_ncf',       v_new_ncf,
    'new_type',      v_new,
    'is_electronic', v_new_elec,
    'order_id',      v_doc.order_id
  );
end;
$$;

comment on function public.fn_credit_change_ncf_type(uuid, text, text, text, text) is
  'Cambia el comprobante de una venta a crédito: anula el actual (con nota de '
  'crédito si fue aceptado por la DGII o es B01) y emite uno nuevo del tipo '
  'pedido con el mismo pedido y montos. Ver 20261123_0006.';

revoke all on function public.fn_credit_change_ncf_type(uuid, text, text, text, text) from public, anon;
grant execute on function public.fn_credit_change_ncf_type(uuid, text, text, text, text) to authenticated;

notify pgrst, 'reload schema';

commit;

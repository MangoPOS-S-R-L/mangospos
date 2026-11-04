-- =============================================================================
-- 20261104_0002 — Nota de credito SOLO para credito fiscal (B01 / E31)
-- =============================================================================
--
-- PRECHECK (correr ANTES, en el SQL Editor de Supabase; es UNA consulta y el
-- editor solo muestra el ultimo resultado). Pegar el resultado para compararlo:
--
--   select pg_get_functiondef('public.fn_issue_credit_note(uuid,text,smallint)'::regprocedure) as fn,
--          pg_get_viewdef('public.v_fiscal_docs_pending_credit_note'::regclass, true) as view,
--          (select string_agg(p.oid::regprocedure::text, ' | ')
--             from pg_proc p where p.proname = 'fn_issue_credit_note') as overloads;
--
-- Esta migracion supone que la funcion viva es la de 20260917_0005 (trae el
-- chequeo 'papel_sin_credito_fiscal'). Si todavia es la de 20260903_0001 (sin
-- ese chequeo) tambien es seguro aplicarla, porque reemplaza la funcion y la
-- vista completas; pero avisar, porque entonces 0917_0005 nunca corrio.
-- Debe haber UN solo overload: fn_issue_credit_note(uuid,text,smallint).
--
-- DECISION DEL DUENO (2026-11-04): la nota de credito solo se emite cuando el
-- comprobante anulado es de CREDITO FISCAL: B01 (papel) o E31 (electronico).
-- Antes (20260917_0005) la regla solo miraba el papel: todo e-CF aceptado
-- anulado pedia su E34, incluido el E32 de consumo.
--
-- QUE CAMBIA (todo lo demas queda IGUAL a 20260917_0005):
--   - fn_issue_credit_note: el chequeo de papel (B04 solo para B01, motivo
--     'papel_sin_credito_fiscal') pasa a ser uno solo para las dos series:
--     ncf_type fuera de ('B01','E31') -> not_applicable, motivo
--     'sin_credito_fiscal'. Va despues de 'rechazado' y 'no_enviado', asi un
--     E31 rechazado o nunca enviado sigue diciendo por que no lleva nota.
--   - v_fiscal_docs_pending_credit_note: solo lista B01/E31 anulados sin nota.
--
-- La app (CreditNoteResult) muestra 'sin_credito_fiscal' como "no lleva nota".
-- Un E32 anulado queda anulado en la POS y sin nota: ante la DGII sigue como
-- venta emitida. Es la decision tomada; no se emite nada por el.
--
-- Rollback: 20261104_0002_credit_note_credito_fiscal_only_ROLLBACK.sql
-- (vuelve exactamente a 20260917_0005).
-- =============================================================================

begin;

create or replace function public.fn_issue_credit_note(
  p_fiscal_document_id uuid,
  p_reason text default null,
  p_modification_code smallint default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_doc public.fiscal_documents%rowtype;
  v_existing public.fiscal_documents%rowtype;
  v_note_type public.ncf_type;
  v_sequence_id uuid;
  v_ncf text;
  v_note_id uuid;
  v_attempts integer := 0;
  v_constraint_name text;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  select * into v_doc
  from public.fiscal_documents
  where id = p_fiscal_document_id
  for update;

  if not found then
    return jsonb_build_object('status', 'not_found');
  end if;

  -- auth.uid() es null cuando corre service_role (cron/edge): ahi no hay
  -- usuario contra quien validar acceso y el llamador ya es de confianza.
  if auth.uid() is not null
     and not public.user_has_business_access(auth.uid(), v_doc.business_id) then
    raise exception 'Sin acceso al negocio del comprobante'
      using errcode = '42501';
  end if;

  if coalesce(btrim(v_doc.ncf_number), '') = '' then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'sin_ncf');
  end if;

  -- Una nota no se anula con otra nota.
  if v_doc.ncf_type::text in ('E33', 'E34', 'B03', 'B04') then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'es_nota');
  end if;

  -- e-CF RECHAZADO: no existe ante la DGII, no hay nada que reversar. Alanube
  -- ademas devuelve AP3012 si la nota referencia un documento rechazado.
  if v_doc.is_electronic and coalesce(v_doc.ecf_status, '') = 'rejected' then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'rechazado');
  end if;

  -- e-CF que NUNCA llego a la DGII (se anulo con la emision pendiente): para la
  -- DGII no existe, no hay nada que reversar. Emitirle una E34 gasta un numero
  -- en una nota que Alanube retiene o rechaza, porque referencia un documento
  -- que la DGII no conoce. emit-document tampoco envia ya los anulados.
  -- Si la emision termina DESPUES de anular, el documento gana
  -- alanube_document_id y vuelve a salir en v_fiscal_docs_pending_credit_note.
  if v_doc.is_electronic and v_doc.alanube_document_id is null then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'no_enviado');
  end if;

  -- Solo credito fiscal lleva nota: B01 (papel) o E31 (electronico), donde el
  -- comprador pudo usar el ITBIS. Cualquier otro comprobante anulado (E32 y
  -- B02 consumo, gubernamental, regimenes especiales...) se declara como
  -- anulado, sin nota. Decision del dueno 2026-11-04 (antes solo aplicaba al
  -- papel: 2026-09-17).
  if v_doc.ncf_type::text not in ('B01', 'E31') then
    return jsonb_build_object('status', 'not_applicable', 'reason', 'sin_credito_fiscal');
  end if;

  -- Idempotencia: el mismo comprobante no se anula dos veces. Se reintenta
  -- desde la UI y desde el barrido de pendientes, y ambos caen aca.
  select * into v_existing
  from public.fiscal_documents
  where related_document_id = v_doc.id
    and ncf_type::text in ('E34', 'B04')
    and status = 'active'
  order by created_at desc
  limit 1;

  if found then
    return jsonb_build_object(
      'status', 'already_issued',
      'credit_note_id', v_existing.id,
      'ncf_number', v_existing.ncf_number,
      'ncf_type', v_existing.ncf_type,
      'is_electronic', v_existing.is_electronic
    );
  end if;

  -- El cast va explicito por texto: 'E34'/'B04' recien pueden existir en el
  -- enum y Postgres no deja usarlos como literal en la misma transaccion.
  v_note_type := (case when v_doc.is_electronic then 'E34' else 'B04' end)::text::public.ncf_type;

  -- Sin secuencia utilizable no se emite NADA: se avisa y la anulacion sigue.
  -- Mismo predicado que generate_ncf para no prometer un numero que la
  -- funcion no va a poder dar.
  select s.id into v_sequence_id
  from public.ncf_sequences s
  where s.business_id = v_doc.business_id
    and s.ncf_type = v_note_type
    and s.is_active = true
    and s.current_number < s.range_end
    and (s.expiration_date is null or s.expiration_date > current_date)
  order by s.created_at desc, s.id desc
  limit 1;

  if v_sequence_id is null then
    return jsonb_build_object(
      'status', 'no_sequence',
      'ncf_type', v_note_type,
      'business_id', v_doc.business_id
    );
  end if;

  loop
    begin
      v_ncf := public.generate_ncf(v_doc.business_id, v_note_type);

      insert into public.fiscal_documents (
        business_id,
        order_id,
        check_id,
        payment_id,
        customer_id,
        ncf_type,
        ncf_number,
        ncf_sequence_id,
        customer_rnc,
        customer_name,
        customer_address,
        subtotal,
        discount,
        tax_exempt,
        taxable_amount,
        itbis_amount,
        service_fee,
        tip,
        total,
        is_electronic,
        related_document_id,
        modification_code,
        modification_reason,
        issued_by
      ) values (
        v_doc.business_id,
        v_doc.order_id,
        v_doc.check_id,
        -- Sin payment_id a proposito: la nota no cobra nada, y colgarla de un
        -- pago la metaria en el recalculo de totales por pago.
        null,
        v_doc.customer_id,
        v_note_type,
        v_ncf,
        v_sequence_id,
        v_doc.customer_rnc,
        v_doc.customer_name,
        v_doc.customer_address,
        -- Montos EXACTOS del original: con CodigoModificacion = 1 la DGII
        -- exige que el total de la nota sea igual al del comprobante que
        -- anula (Alanube AP3014).
        v_doc.subtotal,
        v_doc.discount,
        v_doc.tax_exempt,
        v_doc.taxable_amount,
        v_doc.itbis_amount,
        v_doc.service_fee,
        v_doc.tip,
        v_doc.total,
        v_doc.is_electronic,
        v_doc.id,
        coalesce(p_modification_code, 1),
        v_reason,
        auth.uid()
      )
      returning id into v_note_id;

      exit;
    exception
      when unique_violation then
        get stacked diagnostics v_constraint_name = CONSTRAINT_NAME;
        if v_constraint_name not in (
          'fiscal_documents_business_id_ncf_number_key',
          'fiscal_documents_ncf_number_key'
        ) then
          raise;
        end if;

        v_attempts := v_attempts + 1;
        if v_attempts >= 20 then
          raise exception 'Demasiadas colisiones de NCF al emitir la nota de credito'
            using errcode = 'P0001';
        end if;
    end;
  end loop;

  -- El original queda marcado y enlazado. Se respeta lo que ya haya escrito
  -- la app (motivo/usuario) en su propio paso de anulacion.
  update public.fiscal_documents
  set status              = 'cancelled',
      cancelled_at        = coalesce(cancelled_at, now()),
      cancelled_by        = coalesce(cancelled_by, auth.uid()),
      cancellation_reason = coalesce(cancellation_reason, v_reason),
      related_document_id = v_note_id
  where id = v_doc.id;

  return jsonb_build_object(
    'status', 'issued',
    'credit_note_id', v_note_id,
    'ncf_number', v_ncf,
    'ncf_type', v_note_type,
    'is_electronic', v_doc.is_electronic,
    'original_ncf', v_doc.ncf_number
  );
end;
$function$;

revoke all on function public.fn_issue_credit_note(uuid, text, smallint) from public;
grant execute on function public.fn_issue_credit_note(uuid, text, smallint) to authenticated;
grant execute on function public.fn_issue_credit_note(uuid, text, smallint) to service_role;

create or replace view public.v_fiscal_docs_pending_credit_note as
select fd.id,
       fd.business_id,
       fd.order_id,
       fd.ncf_type,
       fd.ncf_number,
       fd.is_electronic,
       fd.ecf_status,
       fd.total,
       fd.cancelled_at,
       fd.cancellation_reason
from public.fiscal_documents fd
where fd.status = 'cancelled'
  and coalesce(btrim(fd.ncf_number), '') <> ''
  and fd.ncf_type::text not in ('E33', 'E34', 'B03', 'B04')
  and (fd.is_electronic is not true or coalesce(fd.ecf_status, '') <> 'rejected')
  -- e-CF que llego a la DGII; lo anulado antes de enviarse no lleva nota.
  and (fd.is_electronic is not true or fd.alanube_document_id is not null)
  -- Solo credito fiscal lleva nota: B01 (papel) o E31 (electronico).
  and fd.ncf_type::text in ('B01', 'E31')
  and not exists (
    select 1 from public.fiscal_documents n
    where n.related_document_id = fd.id
      and n.ncf_type::text in ('E34', 'B04')
      and n.status = 'active'
  );

comment on view public.v_fiscal_docs_pending_credit_note is
  'Comprobantes de credito fiscal (B01/E31) anulados que todavia NO tienen '
  'nota de credito. Casi siempre es que falta cargar la secuencia E34/B04 del '
  'negocio.';

alter view public.v_fiscal_docs_pending_credit_note set (security_invoker = true);

grant select on public.v_fiscal_docs_pending_credit_note to authenticated;

commit;

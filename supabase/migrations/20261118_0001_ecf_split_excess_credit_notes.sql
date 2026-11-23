-- =============================================================================
-- 20261118_0001 — Notas de crédito por lo que un e-CF de subcuenta declaró de más
-- =============================================================================
--
-- PROBLEMA (18-nov-2026):
--   emit-document armaba el e-CF de una SUBCUENTA (cuenta dividida) con las
--   líneas de TODA la mesa. Ej.: LA PENDA E310000000008 (15-nov) cobró
--   3,548.16 y la DGII tiene 6,630.08. Ya arreglado en emit-document (18-nov).
--   Los ya aceptados se corrigen con una nota de crédito E34, motivo 3
--   («corrige montos»), que resta SOLO lo que entró de más: las líneas de las
--   otras subcuentas, con sus impuestos. Decisión del dueño 18-nov: E31 y E32.
--
-- QUÉ HACE:
--   1) fiscal_documents.ecf_line_scope: 'excess_of_related' = la nota declara
--      las líneas de la orden que NO son de la subcuenta del comprobante que
--      corrige (lo que ese e-CF declaró de más). emit-document la lee aparte
--      y tolera que la columna no exista.
--      La nota NO guarda order_id ni check_id: idx_fd_unique_active_per_scope
--      (20260513_0002) admite un solo comprobante activo por subcuenta, y el
--      original sigue activo. Se llega a la orden por related_document_id.
--   2) fn_ecf_split_excess_credit_notes(p_apply): SIN p_apply (o false) solo
--      MUESTRA qué nota saldría por cada e-CF afectado y por qué no, si no
--      sale. Con true las crea (todo en una transacción). Idempotente: un
--      e-CF que ya tiene su nota correctiva no lleva otra. p_only = un solo
--      comprobante (fiscal_documents.id), para probar con una antes de todas.
--      Solo service_role / SQL Editor.
--
-- QUÉ e-CF ENTRAN: electrónicos, de subcuenta (check_id), aceptados por la
-- DGII, activos, que no son notas, de negocios reales, y cuya orden tiene
-- líneas de OTRAS subcuentas. Si la orden no tiene desglose de impuestos
-- (order_item_tax_lines), emit-document mandó el total del comprobante (bien)
-- y solo las líneas de más: esos salen como 'sin_desglose_revisar', sin nota.
--
-- Montos de la nota = los que va a declarar emit-document con esas líneas:
--   base     = Σ subtotal de las líneas con monto > 0 (las que se declaran)
--   gravado  = la parte de esa base con ITBIS; exento = el resto
--   itbis    = Σ líneas de impuesto incluidas en e-CF
--   ley      = Σ impuestos excluidos (Ley 10 %: include_in_ecf = false, o
--              tasa 10 con nombre propina/servicio/ley; espejo de
--              isExcludedFromEcf en _shared/ecf-tax-lines.ts)
--   total    = gravado + exento + itbis + ley
--
-- ORDEN: aplicar esta migración → desplegar emit-document → correr la
-- función sin true, revisar → correrla con true.
-- Reversa: 20261118_0001_ecf_split_excess_credit_notes_ROLLBACK.sql
-- =============================================================================

begin;

alter table public.fiscal_documents
  add column if not exists ecf_line_scope text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'fiscal_documents_ecf_line_scope_check') then
    alter table public.fiscal_documents
      add constraint fiscal_documents_ecf_line_scope_check
      check (ecf_line_scope is null or ecf_line_scope = 'excess_of_related') not valid;
  end if;
end $$;

comment on column public.fiscal_documents.ecf_line_scope is
  'Solo notas correctivas: excess_of_related = declara las líneas de la orden que no son de la '
  'subcuenta del comprobante que corrige (lo que declaró de más). 20261118_0001.';

-- La primera versión no tenía p_only: se quita para que no quede ambigua.
drop function if exists public.fn_ecf_split_excess_credit_notes(boolean);

create or replace function public.fn_ecf_split_excess_credit_notes(
  p_apply boolean default false,
  -- Solo ese comprobante (para probar una nota antes de emitir todas).
  p_only uuid default null
)
returns table (
  negocio text,
  original text,
  tipo text,
  emitido text,
  cobrado numeric,
  lineas_de_mas bigint,
  base_de_mas numeric,
  itbis_de_mas numeric,
  ley_de_mas numeric,
  total_nota numeric,
  accion text,
  nota text,
  fiscal_document_id uuid
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  r record;
  v_seq uuid;
  v_ncf text;
  v_note uuid;
  v_attempts int;
  v_constraint text;
  v_reason constant text := 'Corrige montos: el e-CF incluyó consumo de otras subcuentas de la mesa';
begin
  for r in
    with affected as (
      select d.*
      from public.fiscal_documents d
      where d.is_electronic
        and (p_only is null or d.id = p_only)
        and d.check_id is not null
        and d.order_id is not null
        and d.alanube_document_id is not null
        and d.ncf_type::text not in ('E33', 'E34')
        and d.business_id not in (
          '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
          '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
          '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
        )
        and exists (
          select 1 from public.order_items oi
          where oi.order_id = d.order_id
            and oi.status <> 'void'
            and oi.check_id is distinct from d.check_id
        )
    ),
    excess as (
      select a.id,
             count(oi.id) as lineas,
             -- Lo mismo que amountOf() en ecf-payload: subtotal, o cantidad × precio.
             coalesce(sum(greatest(coalesce(oi.subtotal, oi.quantity * oi.unit_price), 0)), 0) as base,
             coalesce(sum(case when coalesce(oi.subtotal, oi.quantity * oi.unit_price) > 0
                                and exists (select 1 from public.order_item_tax_lines tl
                                            left join public.taxes t on t.id = tl.tax_id
                                            where tl.order_item_id = oi.id
                                              and coalesce(tl.amount, 0) > 0
                                              and not (t.id is not null
                       and (t.include_in_ecf is false
                            or (abs(coalesce(t.rate, 0) - 10) < 0.001
                                and (lower(coalesce(t.name, '')) like '%propina%'
                                     or lower(coalesce(t.name, '')) like '%servicio%'
                                     or lower(btrim(coalesce(t.name, ''))) = 'ley'
                                     or lower(coalesce(t.name, '')) like '% ley%'
                                     or lower(btrim(coalesce(t.name, ''))) like 'ley %')))))
                               then coalesce(oi.subtotal, oi.quantity * oi.unit_price) else 0 end), 0) as gravado
      from affected a
      join public.order_items oi
        on oi.order_id = a.order_id
       and oi.status <> 'void'
       and oi.check_id is distinct from a.check_id
      group by a.id
    ),
    taxes_x as (
      select a.id,
             coalesce(sum(tl.amount) filter (where not excluded and tl.amount > 0), 0) as itbis,
             coalesce(sum(tl.amount) filter (where excluded and tl.amount > 0), 0) as ley
      from affected a
      join public.order_items oi
        on oi.order_id = a.order_id
       and oi.status <> 'void'
       and oi.check_id is distinct from a.check_id
      join public.order_item_tax_lines tl on tl.order_item_id = oi.id
      left join public.taxes t on t.id = tl.tax_id
      cross join lateral (
        -- Espejo de isExcludedFromEcf (_shared/ecf-tax-lines.ts): sin impuesto
        -- en taxes no se excluye (cuenta como ITBIS).
        select (t.id is not null
                       and (t.include_in_ecf is false
                            or (abs(coalesce(t.rate, 0) - 10) < 0.001
                                and (lower(coalesce(t.name, '')) like '%propina%'
                                     or lower(coalesce(t.name, '')) like '%servicio%'
                                     or lower(btrim(coalesce(t.name, ''))) = 'ley'
                                     or lower(coalesce(t.name, '')) like '% ley%'
                                     or lower(btrim(coalesce(t.name, ''))) like 'ley %')))) as excluded
      ) ex
      group by a.id
    )
    select a.*,
           b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio_nombre,
           x.lineas,
           round(x.base, 2) as base,
           round(x.gravado, 2) as gravado,
           round(x.base - x.gravado, 2) as exento,
           round(coalesce(tx.itbis, 0), 2) as itbis,
           round(coalesce(tx.ley, 0), 2) as ley,
           -- ¿La orden tenía desglose? Sin él, emit-document mandó el total bueno.
           exists (select 1 from public.order_items oi2
                   join public.order_item_tax_lines tl2 on tl2.order_item_id = oi2.id
                   where oi2.order_id = a.order_id and oi2.status <> 'void') as con_desglose,
           (select n.ncf_number from public.fiscal_documents n
             where n.related_document_id = a.id
               and n.ncf_type::text = 'E34'
               and n.ecf_line_scope = 'excess_of_related'
               and n.status = 'active'
             order by n.created_at desc limit 1) as nota_existente
    from affected a
    join public.businesses b on b.id = a.business_id
    join excess x on x.id = a.id
    left join taxes_x tx on tx.id = a.id
    order by negocio_nombre, a.issued_at
  loop
    negocio := r.negocio_nombre;
    original := r.ncf_number;
    tipo := r.ncf_type::text;
    emitido := to_char(r.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI');
    cobrado := r.total;
    lineas_de_mas := r.lineas;
    base_de_mas := r.base;
    itbis_de_mas := r.itbis;
    ley_de_mas := r.ley;
    total_nota := round(r.gravado + r.exento + r.itbis + r.ley, 2);
    nota := r.nota_existente;
    fiscal_document_id := r.id;

    -- Por qué NO sale nota (en este orden).
    if r.nota_existente is not null then
      accion := 'ya_tiene_nota';
    elsif r.status <> 'active' then
      accion := 'anulado_revisar';
    elsif coalesce(r.ecf_status, '') <> 'accepted' then
      accion := 'esperando_dgii (' || coalesce(r.ecf_status, 'sin estado') || ')';
    elsif not r.con_desglose then
      accion := 'sin_desglose_revisar';
    elsif r.base <= 0 then
      accion := 'nada_que_restar';
    else
      select s.id into v_seq
      from public.ncf_sequences s
      where s.business_id = r.business_id
        and s.ncf_type::text = 'E34'
        and s.is_active = true
        and s.current_number < s.range_end
        and (s.expiration_date is null or s.expiration_date > current_date)
      order by s.created_at desc, s.id desc
      limit 1;

      if v_seq is null then
        accion := 'sin_secuencia_E34';
      elsif not p_apply then
        accion := 'emitir';
      else
        v_attempts := 0;
        loop
          begin
            v_ncf := public.generate_ncf(r.business_id, 'E34'::text::public.ncf_type);
            insert into public.fiscal_documents (
              business_id, order_id, check_id, payment_id, customer_id,
              ncf_type, ncf_number, ncf_sequence_id,
              customer_rnc, customer_name, customer_address,
              subtotal, discount, tax_exempt, taxable_amount, itbis_amount, service_fee, tip, total,
              is_electronic, related_document_id, modification_code, modification_reason,
              ecf_line_scope, issued_by
            ) values (
              -- Sin order_id ni check_id: idx_fd_unique_active_per_scope admite un
              -- solo comprobante activo por subcuenta (el original sigue activo).
              -- emit-document los toma del original (related_document_id).
              r.business_id, null, null, null, r.customer_id,
              'E34'::text::public.ncf_type, v_ncf, v_seq,
              r.customer_rnc, r.customer_name, r.customer_address,
              r.base, 0, r.exento, r.gravado, r.itbis, r.ley, 0,
              round(r.gravado + r.exento + r.itbis + r.ley, 2),
              true, r.id, 3, v_reason,
              'excess_of_related', null
            )
            returning id into v_note;
            exit;
          exception when unique_violation then
            get stacked diagnostics v_constraint = CONSTRAINT_NAME;
            if v_constraint not in ('fiscal_documents_business_id_ncf_number_key', 'fiscal_documents_ncf_number_key') then
              raise;
            end if;
            v_attempts := v_attempts + 1;
            if v_attempts >= 20 then
              raise exception 'Demasiadas colisiones de NCF al emitir la nota de %', r.ncf_number;
            end if;
          end;
        end loop;
        accion := 'emitida';
        nota := v_ncf;
      end if;
    end if;

    return next;
  end loop;
end;
$$;

alter function public.fn_ecf_split_excess_credit_notes(boolean, uuid) owner to postgres;
revoke all on function public.fn_ecf_split_excess_credit_notes(boolean, uuid) from public, anon, authenticated;
grant execute on function public.fn_ecf_split_excess_credit_notes(boolean, uuid) to service_role;

comment on function public.fn_ecf_split_excess_credit_notes(boolean, uuid) is
  'e-CF de subcuenta que declararon la mesa completa: sin true muestra la nota E34 (motivo 3) '
  'que sale por cada uno; con true las crea. 20261118_0001.';

commit;

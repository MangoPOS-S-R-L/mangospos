-- =============================================================================
-- 20261118_0002 — Negocio en e-CF: un cobro que pide papel sale electrónico
-- =============================================================================
--
-- PROBLEMA (18-nov-2026):
--   Negocios ya en facturación electrónica emitieron comprobantes de PAPEL:
--   B01 en AGORA (4), ECOBAR (2), MEDIO TIEMPO (1); B02 en una subcuenta de
--   LA PENDA (B0200171149, la otra subcuenta de la mesa salió E31).
--   Causa: la POS guarda el tipo sin la serie («01», «02») y el selector de
--   la mesa ofrece TODAS las secuencias activas; esos negocios aún tienen
--   B01/B02 activas, así que «Crédito Fiscal (01)» está al lado de «Elect.
--   Crédito Fiscal (31)». normalize_ncf_type convierte «01» en B01 siempre.
--   Una subcuenta sin tipo propio hereda el de la orden (LA PENDA: «02»).
--
-- QUÉ HACE:
--   Trigger BEFORE INSERT / UPDATE OF requested_ncf_type en payments: si el
--   negocio tiene ecf_enabled y el pago pide un tipo de VENTA en papel, lo
--   cambia por su equivalente electrónico cuando esa secuencia E tiene
--   números (o un tramo en cola, 20261116_0007):
--       B01 → E31 · B02 → E32 · B14 → E44 · B15 → E45
--   issue_fiscal_document (trg_issue_fiscal, AFTER INSERT) lee el pago ya
--   corregido. Cubre las POS ya instaladas (la POS nueva además deja de
--   ofrecer el tipo B cuando hay el E equivalente).
--
-- NO TOCA:
--   - Un cobro offline que ya imprimió su NCF (offline_ncf): ese número manda.
--   - Notas, compras, gastos, exportaciones (B16) ni ningún tipo E.
--   - Negocios sin e-CF, ni un e-CF sin la secuencia equivalente (sigue en
--     papel como antes en vez de frenar el cobro).
--
-- Reversa: 20261118_0002_ecf_paper_sale_type_to_electronic_ROLLBACK.sql
-- =============================================================================

begin;

create or replace function public.fn_payments_paper_sale_type_to_electronic()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_twin text;
  v_ecf boolean;
  v_usable boolean;
begin
  -- to_jsonb: no rompe ningún cobro si la columna offline_ncf no existiera.
  if NEW.requested_ncf_type is null
     or nullif(btrim(coalesce(to_jsonb(NEW) ->> 'offline_ncf', '')), '') is not null then
    return NEW;
  end if;

  v_twin := case NEW.requested_ncf_type::text
              when 'B01' then 'E31'
              when 'B02' then 'E32'
              when 'B14' then 'E44'
              when 'B15' then 'E45'
            end;
  if v_twin is null then
    return NEW;
  end if;

  select coalesce(fs.ecf_enabled, false)
    into v_ecf
  from public.fiscal_settings fs
  where fs.business_id = NEW.business_id;
  if not coalesce(v_ecf, false) then
    return NEW;
  end if;

  -- El mismo predicado que generate_ncf: si no hay número E, no se cambia.
  select exists (
    select 1 from public.ncf_sequences s
    where s.business_id = NEW.business_id
      and s.ncf_type::text = v_twin
      and s.is_active = true
      and s.current_number < s.range_end
      and (s.expiration_date is null or s.expiration_date > current_date)
  ) into v_usable;

  if not v_usable and to_regclass('public.ncf_sequence_tranches') is not null then
    execute
      'select exists (select 1 from public.ncf_sequence_tranches t
                       where t.business_id = $1 and t.ncf_type::text = $2 and t.status = ''queued''
                         and (t.expiration_date is null or t.expiration_date > current_date))'
      into v_usable
      using NEW.business_id, v_twin;
  end if;

  if v_usable then
    NEW.requested_ncf_type := v_twin::public.ncf_type;
  end if;
  return NEW;
end;
$$;

alter function public.fn_payments_paper_sale_type_to_electronic() owner to postgres;
revoke all on function public.fn_payments_paper_sale_type_to_electronic() from public, anon, authenticated;

comment on function public.fn_payments_paper_sale_type_to_electronic() is
  'Negocio en e-CF: un pago que pide un tipo de venta en papel (B01/B02/B14/B15) sale con su '
  'equivalente electrónico si esa secuencia tiene números. 20261118_0002.';

-- Va después de trg_000_payments_attempt_guard (orden alfabético).
drop trigger if exists trg_010_payments_paper_to_electronic on public.payments;
create trigger trg_010_payments_paper_to_electronic
  before insert or update of requested_ncf_type on public.payments
  for each row
  execute function public.fn_payments_paper_sale_type_to_electronic();

commit;

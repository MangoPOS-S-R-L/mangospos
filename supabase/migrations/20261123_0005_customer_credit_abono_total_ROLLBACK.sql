-- Reversa de 20261123_0005_customer_credit_abono_total.sql. Quita la función.
-- El índice único del número de recibo NO se repone si ya hubo abonos al
-- total (varias filas con el mismo número); la consulta lo dice.
begin;

drop function if exists public.fn_register_customer_abono(uuid, numeric, text, text, uuid);

do $$
begin
  if exists (
    select 1 from public.credit_payments
     where code is not null
     group by business_id, code
    having count(*) > 1
  ) then
    raise notice 'Hay recibos que cubrieron varias facturas: el índice único no se repone.';
  else
    drop index if exists public.ix_credit_payments_business_code;
    create unique index if not exists uq_credit_payments_business_code
      on public.credit_payments (business_id, code)
      where code is not null;
  end if;
end $$;

notify pgrst, 'reload schema';

commit;

-- Reversa de 20261118_0002: los cobros vuelven a salir con el tipo que pida la POS.
begin;
drop trigger if exists trg_010_payments_paper_to_electronic on public.payments;
drop function if exists public.fn_payments_paper_sale_type_to_electronic();
commit;

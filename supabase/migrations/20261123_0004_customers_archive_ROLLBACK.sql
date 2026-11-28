-- Reversa de 20261123_0004_customers_archive.sql. Quita la función; las
-- columnas se QUEDAN para que los clientes ya eliminados sigan ocultos (la app
-- funciona sin la función: avisa que falta la actualización).
-- Para que vuelvan a aparecer todos, además:
--   drop index if exists public.idx_customers_business_active;
--   alter table public.customers drop column if exists deleted_at,
--                                drop column if exists deleted_by;
begin;

drop function if exists public.fn_customer_archive(uuid);

notify pgrst, 'reload schema';

commit;

-- ROLLBACK de 20261106_0001_purchase_supplier_ncf_unique.sql
-- Quita el índice: la base vuelve a aceptar el mismo comprobante dos veces. La
-- app sigue avisando antes de guardar (consulta previa), pero dos equipos a la
-- vez podrían volver a registrarlo doble.

begin;

drop index if exists public.uq_purchase_orders_supplier_ncf;

commit;

-- Reversa de 20261116_0006 (comprobante de compras E41/B11 y gastos menores E43/B13).
--
-- Quita la función y el índice de «una compra, un comprobante». Las columnas
-- QUEDAN a propósito: guardan las retenciones y el tipo de pago de los
-- comprobantes que ya se emitieron (están en la DGII), y borrarlas perdería esa
-- información. Son nulas o con default, así que no estorban a nadie.
-- Los comprobantes emitidos quedan como están.

begin;

drop function if exists public.fn_issue_expense_document(uuid, text, jsonb, text, text, uuid, smallint, numeric, numeric, uuid);
drop index if exists public.uq_fiscal_documents_purchase_order;

commit;

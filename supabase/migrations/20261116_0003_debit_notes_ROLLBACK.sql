-- Reversa de 20261116_0003_debit_notes.sql: quita la función que emite notas
-- de débito. Las notas ya emitidas (fiscal_documents E33/B03 y sus líneas en
-- fiscal_document_items) se quedan: son comprobantes reales.

begin;
drop function if exists public.fn_issue_debit_note(uuid, jsonb, text, uuid);
commit;

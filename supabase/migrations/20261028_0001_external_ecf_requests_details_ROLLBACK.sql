-- =============================================================================
-- ROLLBACK — 20261028_0001 — external_ecf_requests: requisitos completos
-- =============================================================================
-- OJO: se borran el teléfono, el representante legal, las sucursales, los
-- tipos de e-CF y el usuario OFV de las solicitudes que llegaron de otras apps
-- (allá siguen en su propia `ecf_onboarding`). Publicar antes la versión
-- anterior de `ecf-request-inbox` y del panel: las nuevas usan estas columnas.

begin;

alter table public.external_ecf_requests
  drop constraint if exists external_ecf_requests_branches_is_array;

alter table public.external_ecf_requests
  drop column if exists phone,
  drop column if exists legal_rep_name,
  drop column if exists branches,
  drop column if exists ecf_types,
  drop column if exists ofv_user;

commit;

notify pgrst, 'reload schema';

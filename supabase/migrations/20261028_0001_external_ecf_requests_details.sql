-- =============================================================================
-- 20261028_0001 — external_ecf_requests: requisitos completos de la solicitud
-- =============================================================================
--
-- Busi Pos Web (flutter_shop+, migración 102 allá) ahora pide lo mismo que la
-- POS de MangoPOS para hacer la certificación ante la DGII, y lo manda con el
-- aviso a `ecf-request-inbox`:
--   - teléfono de la empresa y nombre del representante legal,
--   - sucursales con su dirección,
--   - tipos de comprobante electrónico que va a usar,
--   - usuario de la Oficina Virtual (OFV) de la DGII.
--
-- La certificación de esas empresas es MANUAL (decisión del 28 oct 2026): NO
-- llega la clave de la OFV ni el certificado. Quien atiende la solicitud se
-- los pide al cliente por otra vía.
--
-- Va ANTES de publicar la versión nueva de `ecf-request-inbox` y del panel
-- (mangopos_administrador), que leen estas columnas. IDEMPOTENTE.
-- Reversa: ..._ROLLBACK.sql.
-- =============================================================================

begin;

alter table public.external_ecf_requests
  add column if not exists phone          text,
  add column if not exists legal_rep_name text,
  add column if not exists branches       jsonb,
  add column if not exists ecf_types      text[],
  add column if not exists ofv_user       text;

alter table public.external_ecf_requests
  drop constraint if exists external_ecf_requests_branches_is_array,
  add constraint external_ecf_requests_branches_is_array
    check (branches is null or jsonb_typeof(branches) = 'array');

comment on column public.external_ecf_requests.phone is
  'Teléfono de la empresa (el de quien coordina es contact_phone).';
comment on column public.external_ecf_requests.legal_rep_name is
  'Nombre completo del representante legal ante la DGII.';
comment on column public.external_ecf_requests.branches is
  'Sucursales que declaró el cliente: [{ "name": text|null, "address": text }].';
comment on column public.external_ecf_requests.ecf_types is
  'Tipos de e-CF que va a usar la empresa (E31, E32...).';
comment on column public.external_ecf_requests.ofv_user is
  'Usuario de la Oficina Virtual de la DGII. La clave NO llega aquí.';

commit;

notify pgrst, 'reload schema';

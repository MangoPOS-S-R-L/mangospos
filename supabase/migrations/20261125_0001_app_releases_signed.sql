-- =============================================================================
-- 20261125_0001 — Versiones firmadas: la app se actualiza sola
-- =============================================================================
--
-- POR QUÉ. Pedido del dueño (25-nov): que la caja se actualice sola, como en
-- mangpos-aws_version. Hasta la 2.0.31 la fila de app_releases solo avisaba
-- («hay versión nueva») y cada equipo instalaba a mano (Android, Mac) o con
-- WinSparkle (Windows).
--
-- QUÉ HACE. Tres columnas para que la app (Windows y Android) baje sola el
-- instalador y lo corra SOLO si es el que publicó MangoPOS:
--   sha256      hash del instalador (hex, minúsculas). La app lo revisa al
--               bajarlo y otra vez antes de correrlo.
--   size_bytes  tamaño exacto; la descarga se corta si llega más.
--   signature   firma Ed25519 (base64) de plataforma, versión, build, enlace,
--               sha256 y tamaño. La llave pública va dentro de la app
--               (lib/core/update/release_signature.dart); la privada solo en
--               la Mac que publica (release_keys/, fuera de git).
-- Quien pudiera escribir en esta tabla sin la llave privada no logra que una
-- caja instale nada: sin firma válida la app solo avisa, como antes.
--
-- La fila la imprime ya firmada `dart run scripts/sign_release.dart`.
-- Una fila sin estas columnas (como las de antes) sigue funcionando: la app
-- avisa y ofrece el enlace de descarga.
--
-- IDEMPOTENTE. ROLLBACK: 20261125_0001_app_releases_signed_ROLLBACK.sql
-- =============================================================================

begin;

alter table public.app_releases
  add column if not exists sha256 text,
  add column if not exists size_bytes bigint,
  add column if not exists signature text;

alter table public.app_releases
  drop constraint if exists app_releases_sha256_hex;
alter table public.app_releases
  add constraint app_releases_sha256_hex
  check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$');

alter table public.app_releases
  drop constraint if exists app_releases_size_positive;
alter table public.app_releases
  add constraint app_releases_size_positive
  check (size_bytes is null or size_bytes > 0);

comment on column public.app_releases.sha256 is
  'SHA-256 del instalador (hex). La app lo revisa antes de instalar (20261125_0001).';
comment on column public.app_releases.size_bytes is
  'Tamaño exacto del instalador en bytes (20261125_0001).';
comment on column public.app_releases.signature is
  'Firma Ed25519 (base64) de la versión; sin firma válida la app solo avisa (20261125_0001).';

notify pgrst, 'reload schema';

commit;

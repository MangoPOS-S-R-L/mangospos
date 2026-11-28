-- Reversa de 20261125_0001: quita la firma de las versiones publicadas. La app
-- deja de instalar sola y vuelve a solo avisar con el enlace de descarga.
begin;

alter table public.app_releases
  drop constraint if exists app_releases_sha256_hex,
  drop constraint if exists app_releases_size_positive,
  drop column if exists sha256,
  drop column if exists size_bytes,
  drop column if exists signature;

notify pgrst, 'reload schema';

commit;

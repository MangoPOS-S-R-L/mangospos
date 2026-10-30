-- Desplegar primero una versión de ecf-onboarding que no use estas columnas.
-- Este rollback elimina los certificados guardados; habrá que cargarlos otra vez.
begin;

alter table public.ecf_onboarding
  drop constraint if exists ecf_onboarding_certificate_sealed,
  drop column if exists certificate_enc,
  drop column if exists certificate_updated_at,
  drop column if exists certificate_filename;

comment on table public.ecf_onboarding is
  'Avance del alta e-CF. Solo la toca ecf-onboarding con service_role. '
  'La clave OFV se guarda cifrada; el certificado digital no se conserva.';

commit;

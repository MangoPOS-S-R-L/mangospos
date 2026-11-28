-- Reversa de 20261128_0004: sin canal de prueba, todas las filas de
-- app_releases las vuelven a ver todos los equipos.
--
-- Por eso NO corre si queda alguna fila 'test': esa versión le saldría de
-- golpe a la flota (y en Windows/Android se instalaría). Antes, bórrala o
-- pásala a 'stable' a propósito.
begin;

do $$
declare
  n integer;
begin
  if exists (
    select 1 from information_schema.columns
     where table_schema = 'public' and table_name = 'app_releases'
       and column_name = 'channel'
  ) then
    execute 'select count(*) from public.app_releases where channel = ''test'''
      into n;
    if n > 0 then
      raise exception
        'Hay % versión(es) de prueba en app_releases: bórralas o pásalas a '
        'stable antes de deshacer el canal (si no, le salen a todos).', n;
    end if;
  end if;
end $$;

drop policy if exists app_releases_read on public.app_releases;
create policy app_releases_read on public.app_releases
  for select to anon, authenticated
  using (true);

drop function if exists public.is_app_release_tester();
drop table if exists public.app_release_testers;

alter table public.app_releases
  drop constraint if exists app_releases_channel_valid;
alter table public.app_releases
  drop column if exists channel;

notify pgrst, 'reload schema';

commit;

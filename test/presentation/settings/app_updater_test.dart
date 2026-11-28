import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/update/app_update_installer.dart';
import 'package:mangopos/data/repositories/app_release_repository.dart';
import 'package:mangopos/presentation/settings/widgets/app_update_provider.dart';
import 'package:mangopos/presentation/settings/widgets/app_updater.dart';

const _signed = AppRelease(
  platform: 'windows',
  version: '2.0.32',
  build: 20320,
  downloadUrl: 'https://mangopos.com/MangoPOS-2.0.32-windows.exe',
  sha256: 'ab',
  sizeBytes: 10,
  signature: 'firma',
);

class _FakeInstaller extends AppUpdateInstaller {
  _FakeInstaller({this.signatureOk = true, this.outcome});

  final bool signatureOk;
  final UpdateInstallOutcome? outcome;
  int downloads = 0;
  int installs = 0;

  @override
  Future<bool> isSignedByMangoPos(AppRelease release) async => signatureOk;

  @override
  Future<String> download(
    AppRelease release, {
    void Function(double progress)? onProgress,
  }) async {
    downloads++;
    onProgress?.call(0.5);
    onProgress?.call(1);
    return '/tmp/MangoPOS-2.0.32-20320.exe';
  }

  @override
  Future<UpdateInstallOutcome> install(AppRelease release, String path) async {
    installs++;
    return outcome ?? UpdateInstallOutcome.closing;
  }
}

ProviderContainer _container(_FakeInstaller fake, {AppRelease? latest}) {
  final container = ProviderContainer(
    overrides: [
      appSelfUpdateSupportedProvider.overrideWithValue(true),
      appUpdateInstallerProvider.overrideWithValue(fake),
      appUpdateStatusProvider.overrideWith(
        (ref) async => AppUpdateStatus(
          platform: 'windows',
          installedVersion: '2.0.31',
          installedBuild: '20310',
          latest: latest ?? _signed,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(appUpdaterProvider, (_, _) {});
  return container;
}

void main() {
  test('versión firmada y más nueva: se baja sola y queda lista', () async {
    final fake = _FakeInstaller();
    final container = _container(fake);
    await pumpEventQueue();
    final state = container.read(appUpdaterProvider);
    expect(state.phase, AppUpdatePhase.ready);
    expect(state.release?.build, 20320);
    expect(state.progress, 1);
    expect(fake.downloads, 1);
  });

  test('«Instalar» en Windows corre el instalador y cierra la app', () async {
    final fake = _FakeInstaller();
    final container = _container(fake);
    await pumpEventQueue();
    var quit = 0;
    await container.read(appUpdaterProvider.notifier).install(
      quit: () => quit++,
    );
    expect(fake.installs, 1);
    expect(quit, 1);
  });

  test('Android sin permiso: queda lista y lo pide', () async {
    final fake = _FakeInstaller(
      outcome: UpdateInstallOutcome.needsPermission,
    );
    final container = _container(fake);
    await pumpEventQueue();
    await container.read(appUpdaterProvider.notifier).install(quit: () {});
    final state = container.read(appUpdaterProvider);
    expect(state.phase, AppUpdatePhase.ready);
    expect(state.needsPermission, isTrue);
  });

  test('firma inválida: no baja nada y lo dice', () async {
    final fake = _FakeInstaller(signatureOk: false);
    final container = _container(fake);
    await pumpEventQueue();
    final state = container.read(appUpdaterProvider);
    expect(state.phase, AppUpdatePhase.failed);
    expect(state.message, contains('firmada'));
    expect(fake.downloads, 0);
  });

  test('fila sin firma (como las de antes): solo avisa', () async {
    final fake = _FakeInstaller();
    final container = _container(
      fake,
      latest: const AppRelease(
        platform: 'windows',
        version: '2.0.32',
        build: 20320,
        downloadUrl: 'https://mangopos.com/x.exe',
      ),
    );
    await pumpEventQueue();
    expect(container.read(appUpdaterProvider).phase, AppUpdatePhase.idle);
    expect(fake.downloads, 0);
  });
}

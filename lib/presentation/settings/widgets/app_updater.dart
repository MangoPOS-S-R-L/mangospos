// La app se actualiza sola (Windows y Android), como en mangpos-aws_version.
//
// Cuando `appUpdateStatusProvider` (al abrir y cada 30 min) ve una versión
// más nueva FIRMADA por MangoPOS, la baja en segundo plano sin avisar. Ya
// bajada, la barra de arriba ofrece «Instalar» (update_available_banner.dart):
// se instala cuando la cajera lo toca, nunca sola en medio del servicio.
//
// Qué frena la instalación: una venta guardándose en ese momento
// (`syncInFlight`). Lo demás ya vive en disco y sobrevive al reinicio: mesas
// y ventas abiertas (server o cola offline en drift), carritos de retail y el
// diario del cobro dividido (el instalador en silencio ya no borra las
// preferencias, mangopos.iss).
//
// Sin firma válida, o en Mac/iOS/web, no hace nada: queda el aviso de
// siempre con el enlace de descarga (system_update_dialog.dart).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/update/app_update_installer.dart';
import '../../../core/utils/logger.dart';
import '../../../data/repositories/app_release_repository.dart';
import '../../sales/viewmodel/sales_viewmodel.dart';
import 'app_update_provider.dart';

enum AppUpdatePhase {
  /// Al día, sin firma o en un sistema que no se actualiza solo.
  idle,
  downloading,

  /// No se pudo bajar o no venía firmada; se reintenta en la próxima revisión.
  failed,
  ready,
  installing,
}

@immutable
class AppUpdaterState {
  final AppUpdatePhase phase;
  final AppRelease? release;

  /// Avance de la descarga, de 0 a 1.
  final double progress;

  /// Lo último que pasó, para la cajera (error o por qué no se instaló).
  final String? message;

  /// Android pidió permitir «Instalar apps desconocidas» para MangoPOS.
  final bool needsPermission;

  const AppUpdaterState({
    this.phase = AppUpdatePhase.idle,
    this.release,
    this.progress = 0,
    this.message,
    this.needsPermission = false,
  });

  bool get isReady => phase == AppUpdatePhase.ready;

  AppUpdaterState copyWith({
    AppUpdatePhase? phase,
    AppRelease? release,
    double? progress,
    String? message,
    bool clearMessage = false,
    bool? needsPermission,
  }) => AppUpdaterState(
    phase: phase ?? this.phase,
    release: release ?? this.release,
    progress: progress ?? this.progress,
    message: clearMessage ? null : (message ?? this.message),
    needsPermission: needsPermission ?? this.needsPermission,
  );
}

final appUpdateInstallerProvider = Provider<AppUpdateInstaller>(
  (ref) => AppUpdateInstaller(),
);

/// ¿Este sistema se actualiza solo?
bool get appSelfUpdateSupported =>
    !kIsWeb && (Platform.isWindows || Platform.isAndroid);

/// [appSelfUpdateSupported] como provider: las pruebas lo encienden en la Mac.
final appSelfUpdateSupportedProvider = Provider<bool>(
  (ref) => appSelfUpdateSupported,
);

final appUpdaterProvider = NotifierProvider<AppUpdater, AppUpdaterState>(
  AppUpdater.new,
);

class AppUpdater extends Notifier<AppUpdaterState> {
  String? _path;
  bool _installing = false;

  @override
  AppUpdaterState build() {
    if (ref.read(appSelfUpdateSupportedProvider)) {
      ref.listen<AsyncValue<AppUpdateStatus>>(appUpdateStatusProvider, (
        _,
        next,
      ) {
        final status = next.maybeWhen(data: (s) => s, orElse: () => null);
        // En un microtask: con fireImmediately esto corre dentro de build(),
        // cuando el estado todavía no existe.
        if (status != null) {
          unawaited(Future.microtask(() => _consider(status)));
        }
      }, fireImmediately: true);
    }
    return const AppUpdaterState();
  }

  AppUpdateInstaller get _installer => ref.read(appUpdateInstallerProvider);

  Future<void> _consider(AppUpdateStatus status) async {
    final release = status.latest;
    if (!status.updateAvailable || release == null || !release.isSigned) {
      return;
    }
    if (state.phase == AppUpdatePhase.downloading ||
        state.phase == AppUpdatePhase.installing) {
      return;
    }
    final same = state.release?.build == release.build;
    if (same && state.phase == AppUpdatePhase.ready) return;
    if (!await _installer.isSignedByMangoPos(release)) {
      AppLogger.w(
        'Actualización ${release.version} (${release.build}) sin firma '
        'válida de MangoPOS: no se baja.',
      );
      state = AppUpdaterState(
        phase: AppUpdatePhase.failed,
        release: release,
        message: 'La versión publicada no viene firmada por MangoPOS. '
            'Pídela a soporte.',
      );
      return;
    }
    await _download(release);
  }

  /// «Reintentar» del diálogo de actualizaciones.
  Future<void> retry() async {
    final release = state.release;
    if (release == null || state.phase != AppUpdatePhase.failed) return;
    ref.invalidate(appUpdateStatusProvider);
  }

  Future<void> _download(AppRelease release) async {
    state = AppUpdaterState(phase: AppUpdatePhase.downloading, release: release);
    var shown = 0;
    try {
      _path = await _installer.download(
        release,
        onProgress: (p) {
          // Un aviso por punto porcentual: la barra no reconstruye por chunk.
          final pct = (p * 100).floor();
          if (pct != shown) {
            shown = pct;
            state = state.copyWith(progress: p);
          }
        },
      );
      state = state.copyWith(
        phase: AppUpdatePhase.ready,
        progress: 1,
        clearMessage: true,
      );
      AppLogger.i(
        'Actualización ${release.version} (${release.build}) bajada y lista.',
      );
    } on UpdateError catch (e) {
      AppLogger.w('Actualización ${release.build}: ${e.message}');
      state = state.copyWith(phase: AppUpdatePhase.failed, message: e.message);
    }
  }

  /// ¿Algo impide cerrar la app ahora? null = se puede instalar.
  String? busyReason() {
    if (ref.exists(currentOrderProvider) &&
        ref.read(currentOrderProvider).syncInFlight) {
      return 'Se está guardando una venta. Toca Instalar en unos segundos.';
    }
    return null;
  }

  /// Cambios que todavía no subieron (quedan guardados y suben al volver a
  /// abrir); el diálogo de confirmar lo dice.
  int pendingOfflineActions() => ref.exists(currentOrderProvider)
      ? ref.read(currentOrderProvider).pendingOfflineActions
      : 0;

  /// «Instalar». Windows: corre el instalador y cierra la app (él la vuelve
  /// a abrir). Android: abre el instalador del sistema. Un doble toque
  /// instala una sola vez.
  Future<void> install({VoidCallback? quit}) async {
    final release = state.release;
    final path = _path;
    if (_installing || !state.isReady || release == null || path == null) {
      return;
    }
    _installing = true;
    try {
      final busy = busyReason();
      if (busy != null) {
        state = state.copyWith(message: busy);
        return;
      }
      state = state.copyWith(
        phase: AppUpdatePhase.installing,
        clearMessage: true,
      );
      final outcome = await _installer.install(release, path);
      switch (outcome) {
        case UpdateInstallOutcome.closing:
          AppLogger.i('Instalando ${release.build}: la app se cierra.');
          (quit ?? () => exit(0))();
        case UpdateInstallOutcome.opened:
          // Android cierra la app si la cajera confirma; si cancela, sigue
          // lista para instalar.
          state = state.copyWith(
            phase: AppUpdatePhase.ready,
            needsPermission: false,
          );
        case UpdateInstallOutcome.needsPermission:
          state = state.copyWith(
            phase: AppUpdatePhase.ready,
            needsPermission: true,
          );
      }
    } on UpdateError catch (e) {
      if (e.damaged) {
        // El archivo cambió en disco: se baja otra vez.
        state = state.copyWith(phase: AppUpdatePhase.failed, message: e.message);
        ref.invalidate(appUpdateStatusProvider);
      } else {
        state = state.copyWith(phase: AppUpdatePhase.ready, message: e.message);
      }
    } finally {
      _installing = false;
    }
  }
}

/// «Instalar» de la barra y del diálogo: dice qué va a pasar y, si la
/// cajera confirma, instala. Con una venta guardándose no pregunta: deja el
/// motivo en la barra.
Future<void> confirmAndInstallAppUpdate(
  BuildContext context,
  WidgetRef ref,
) async {
  final updater = ref.read(appUpdaterProvider.notifier);
  if (updater.busyReason() != null) {
    await updater.install();
    return;
  }
  final version = ref.read(appUpdaterProvider).release?.version ?? '';
  final pending = updater.pendingOfflineActions();
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Instalar la versión $version'),
      content: Text(
        [
          Platform.isAndroid
              ? 'Se abre el instalador de Android: toca «Instalar».'
              : 'MangoPOS se cierra y vuelve a abrir solo en un minuto. '
                    'Si Windows pide permiso, toca «Sí».',
          'Las mesas y ventas abiertas quedan guardadas.',
          if (pending > 0)
            'Hay $pending cambio${pending == 1 ? '' : 's'} sin subir: quedan '
                'en este equipo y suben al volver a abrir.',
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Ahora no'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Instalar'),
        ),
      ],
    ),
  );
  if (ok == true) await updater.install();
}

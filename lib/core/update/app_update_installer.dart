// Baja e instala la versión nueva de la app (Windows y Android).
//
// Solo corre lo que firmó MangoPOS: la fila de `app_releases` tiene que
// traer una firma válida (release_signature.dart) y el archivo bajado tiene
// que dar el sha256 y el tamaño firmados. La firma se revisa antes de bajar;
// el hash, al bajar y otra vez justo antes de instalar.
//
// Windows: corre el instalador de Inno Setup en silencio (installer/windows/
// mangopos.iss) con /relaunch=1 para que abra la app al terminar; la app se
// cierra enseguida para que él reemplace sus archivos. Windows pide permiso
// de administrador (UAC) porque el instalador también actualiza el agente.
// Android: abre el instalador del sistema (UpdateInstaller.kt); Android
// siempre pide confirmar y, la primera vez, permitir «Instalar apps
// desconocidas» para MangoPOS.

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/repositories/app_release_repository.dart';
import 'release_signature.dart';

enum UpdateInstallOutcome {
  /// Windows: el instalador ya corre; la app tiene que cerrarse.
  closing,

  /// Android: se abrió el instalador del sistema.
  opened,

  /// Android: falta permitir «Instalar apps desconocidas»; se abrió el ajuste.
  needsPermission,
}

/// Un problema con la versión nueva, dicho para la cajera.
class UpdateError implements Exception {
  final String message;

  /// El archivo no es el firmado (llegó mal o cambió en disco): hay que
  /// bajarlo otra vez.
  final bool damaged;
  const UpdateError(this.message, {this.damaged = false});

  @override
  String toString() => message;
}

class AppUpdateInstaller {
  AppUpdateInstaller({
    http.Client Function()? client,
    Future<Directory> Function()? baseDirectory,
    MethodChannel? androidChannel,
    List<int>? publicKey,
  }) : _client = client ?? http.Client.new,
       _baseDirectory = baseDirectory ?? getApplicationSupportDirectory,
       _android = androidChannel ?? const MethodChannel('mangopos/update'),
       _publicKey = publicKey;

  final http.Client Function() _client;
  final Future<Directory> Function() _baseDirectory;
  final MethodChannel _android;
  final List<int>? _publicKey;

  /// Si la descarga no recibe nada en este tiempo, se corta.
  static const stallTimeout = Duration(seconds: 60);

  static const _windowsArgs = [
    '/VERYSILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
    '/CLOSEAPPLICATIONS',
    '/relaunch=1',
  ];

  /// ¿La fila la firmó MangoPOS? Sin esto no se baja nada.
  Future<bool> isSignedByMangoPos(AppRelease release) async {
    if (!release.isSigned) return false;
    final String message;
    try {
      message = releaseSignedMessage(
        platform: release.platform,
        version: release.version,
        build: release.build,
        downloadUrl: release.downloadUrl!,
        sha256: release.sha256!,
        sizeBytes: release.sizeBytes!,
      );
    } on ArgumentError {
      return false;
    }
    return verifyReleaseSignature(
      message: message,
      signatureBase64: release.signature!,
      publicKey: _publicKey,
    );
  }

  /// Baja el instalador a `<soporte>/updates`, revisa tamaño y sha256 y
  /// devuelve dónde quedó. Si ya estaba bajado entero no lo baja otra vez.
  /// Los instaladores viejos de esa carpeta se borran.
  Future<String> download(
    AppRelease release, {
    void Function(double progress)? onProgress,
  }) async {
    final size = release.sizeBytes!;
    final expected = release.sha256!;
    final dir = Directory(
      '${(await _baseDirectory()).path}${Platform.pathSeparator}updates',
    );
    try {
      await dir.create(recursive: true);
    } on FileSystemException {
      throw _diskError();
    }
    final target = File(
      '${dir.path}${Platform.pathSeparator}${installerFileName(release)}',
    );
    if (await _sha256Of(target) == expected) {
      onProgress?.call(1);
      return target.path;
    }
    await for (final entry in dir.list()) {
      if (entry is File) {
        try {
          await entry.delete();
        } on FileSystemException {
          // Un archivo en uso (un log del instalador) no frena la descarga.
        }
      }
    }

    final part = File('${target.path}.part');
    final client = _client();
    IOSink? out;
    try {
      final response = await client
          .send(http.Request('GET', Uri.parse(release.downloadUrl!)))
          .timeout(stallTimeout);
      if (response.statusCode != 200) {
        throw const UpdateError(
          'No se pudo bajar la versión nueva. Se intenta otra vez más tarde.',
        );
      }
      out = part.openWrite();
      final digest = _DigestSink();
      final hasher = crypto.sha256.startChunkedConversion(digest);
      var done = 0;
      await for (final chunk in response.stream.timeout(stallTimeout)) {
        // Más grande que lo firmado: no es el instalador.
        if (done + chunk.length > size) throw _damaged();
        hasher.add(chunk);
        out.add(chunk);
        done += chunk.length;
        onProgress?.call(done / size);
      }
      hasher.close();
      await out.flush();
      await out.close();
      out = null;
      if (done != size || digest.value.toString() != expected) {
        throw _damaged();
      }
      await part.rename(target.path);
      return target.path;
    } on UpdateError {
      rethrow;
    } on FileSystemException {
      throw _diskError();
    } catch (_) {
      throw const UpdateError(
        'Se cortó la descarga de la versión nueva. Se intenta otra vez más '
        'tarde.',
      );
    } finally {
      client.close();
      try {
        await out?.close();
      } catch (_) {}
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
    }
  }

  /// Corre el instalador que bajó [download]. Revisa el sha256 otra vez:
  /// solo se corre lo que firmó MangoPOS.
  Future<UpdateInstallOutcome> install(AppRelease release, String path) async {
    if (await _sha256Of(File(path)) != release.sha256) throw _damaged();
    if (Platform.isWindows) {
      try {
        await Process.start(
          path,
          [..._windowsArgs, '/LOG=$path.log'],
          mode: ProcessStartMode.detached,
        );
      } on ProcessException {
        throw const UpdateError(
          'No se pudo abrir el instalador de la versión nueva.',
        );
      }
      return UpdateInstallOutcome.closing;
    }
    if (Platform.isAndroid) {
      try {
        final shown = await _android.invokeMethod<String>('install', {
          'path': path,
        });
        return shown == 'permission'
            ? UpdateInstallOutcome.needsPermission
            : UpdateInstallOutcome.opened;
      } on PlatformException {
        throw const UpdateError('No se pudo abrir el instalador de Android.');
      } on MissingPluginException {
        throw const UpdateError('No se pudo abrir el instalador de Android.');
      }
    }
    throw const UpdateError(
      'En este equipo la versión nueva se instala con su instalador.',
    );
  }

  /// «MangoPOS-2.0.32-20320.exe»: versión y build, con la extensión del
  /// sistema. Nada de lo que trae la fila llega crudo a la ruta.
  static String installerFileName(AppRelease release) {
    final ext = release.platform == 'android' ? 'apk' : 'exe';
    final raw = 'MangoPOS-${release.version}-${release.build}';
    final safe = raw.replaceAll(RegExp(r'[^A-Za-z0-9.-]'), '_');
    return '$safe.$ext';
  }

  static Future<String?> _sha256Of(File file) async {
    try {
      if (!await file.exists()) return null;
      return (await crypto.sha256.bind(file.openRead()).first).toString();
    } on FileSystemException {
      return null;
    }
  }

  static UpdateError _damaged() => const UpdateError(
    'La versión nueva llegó dañada. Se baja otra vez en la próxima revisión.',
    damaged: true,
  );

  static UpdateError _diskError() =>
      const UpdateError('No se pudo guardar la versión nueva en este equipo.');
}

class _DigestSink implements Sink<crypto.Digest> {
  late crypto.Digest value;

  @override
  void add(crypto.Digest data) => value = data;

  @override
  void close() {}
}

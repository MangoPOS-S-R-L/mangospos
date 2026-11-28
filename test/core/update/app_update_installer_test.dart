import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/update/app_update_installer.dart';
import 'package:mangopos/core/update/release_signature.dart';
import 'package:mangopos/data/repositories/app_release_repository.dart';

const _seed = [
  7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, //
  7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,
];

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

Future<AppRelease> _signed({
  required String url,
  required List<int> bytes,
  List<int> seed = _seed,
  int build = 20320,
}) async {
  final hash = _sha(bytes);
  final message = releaseSignedMessage(
    platform: 'windows',
    version: '2.0.32',
    build: build,
    downloadUrl: url,
    sha256: hash,
    sizeBytes: bytes.length,
  );
  return AppRelease(
    platform: 'windows',
    version: '2.0.32',
    build: build,
    downloadUrl: url,
    sha256: hash,
    sizeBytes: bytes.length,
    signature: await signRelease(message, seed),
  );
}

/// Un servidor que contesta [body] a cada pedido; devuelve su dirección.
Future<(HttpServer, String)> _serve(List<int> body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    req.response.contentLength = body.length;
    req.response.add(body);
    await req.response.close();
  });
  return (server, 'http://127.0.0.1:${server.port}/MangoPOS-2.0.32-windows.exe');
}

void main() {
  late List<int> publicKey;
  setUpAll(() async => publicKey = await releasePublicKeyFromSeed(_seed));

  group('firma de la versión', () {
    test('la llave de la app es de 32 bytes', () {
      expect(hexToBytes(releasePublicKeyHex), hasLength(32));
    });

    test('firmada con la llave de MangoPOS se acepta', () async {
      final r = await _signed(url: 'https://mangopos.com/a.exe', bytes: [1]);
      final installer = AppUpdateInstaller(publicKey: publicKey);
      expect(await installer.isSignedByMangoPos(r), isTrue);
    });

    test('otra llave, un campo cambiado o sin firma: se rechaza', () async {
      final installer = AppUpdateInstaller(publicKey: publicKey);
      final other = await _signed(
        url: 'https://mangopos.com/a.exe',
        bytes: [1],
        seed: List.filled(32, 9),
      );
      expect(await installer.isSignedByMangoPos(other), isFalse);

      final good = await _signed(url: 'https://mangopos.com/a.exe', bytes: [1]);
      final moved = AppRelease(
        platform: good.platform,
        version: good.version,
        build: good.build,
        downloadUrl: 'https://otro.com/a.exe',
        sha256: good.sha256,
        sizeBytes: good.sizeBytes,
        signature: good.signature,
      );
      expect(await installer.isSignedByMangoPos(moved), isFalse);

      final newer = AppRelease(
        platform: good.platform,
        version: good.version,
        build: good.build + 1,
        downloadUrl: good.downloadUrl,
        sha256: good.sha256,
        sizeBytes: good.sizeBytes,
        signature: good.signature,
      );
      expect(await installer.isSignedByMangoPos(newer), isFalse);

      const unsigned = AppRelease(
        platform: 'windows',
        version: '2.0.32',
        build: 20320,
        downloadUrl: 'https://mangopos.com/a.exe',
      );
      expect(unsigned.isSigned, isFalse);
      expect(await installer.isSignedByMangoPos(unsigned), isFalse);
    });

    test('una firma ilegible es inválida, no un error', () async {
      expect(
        await verifyReleaseSignature(
          message: 'x',
          signatureBase64: 'no-es-base64',
          publicKey: publicKey,
        ),
        isFalse,
      );
    });

    test('un campo con salto de línea no se firma', () {
      expect(
        () => releaseSignedMessage(
          platform: 'windows',
          version: '2.0.32\n20320',
          build: 1,
          downloadUrl: 'u',
          sha256: 'a',
          sizeBytes: 1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('descarga', () {
    late Directory base;
    setUp(() async => base = await Directory.systemTemp.createTemp('upd'));
    tearDown(() async => base.delete(recursive: true));

    AppUpdateInstaller installer() =>
        AppUpdateInstaller(baseDirectory: () async => base);

    test('baja, revisa el hash, borra lo viejo y no baja dos veces', () async {
      final bytes = List<int>.generate(300000, (i) => i % 251);
      final (server, url) = await _serve(bytes);
      addTearDown(server.close);
      final updates = Directory('${base.path}/updates')..createSync();
      File('${updates.path}/MangoPOS-2.0.31-20310.exe').writeAsStringSync('v');

      final release = await _signed(url: url, bytes: bytes);
      var last = 0.0;
      final path = await installer().download(
        release,
        onProgress: (p) => last = p,
      );
      expect(path, endsWith('MangoPOS-2.0.32-20320.exe'));
      expect(File(path).readAsBytesSync(), bytes);
      expect(last, 1.0);
      expect(updates.listSync(), hasLength(1), reason: 'lo viejo se borra');

      // Ya bajado entero: no lo pide otra vez (esta dirección no contesta).
      final again = await installer().download(
        await _signed(url: 'http://127.0.0.1:9/x.exe', bytes: bytes),
      );
      expect(again, path);
    });

    test('lo que no es el firmado no queda en disco', () async {
      final (server, url) = await _serve('otro instalador'.codeUnits);
      addTearDown(server.close);
      final release = await _signed(url: url, bytes: 'el firmado!!!!!'.codeUnits);
      await expectLater(
        installer().download(release),
        throwsA(isA<UpdateError>().having((e) => e.damaged, 'damaged', true)),
      );
      expect(Directory('${base.path}/updates').listSync(), isEmpty);
    });

    test('más grande que lo firmado se corta', () async {
      final (server, url) = await _serve(List.filled(5000, 1));
      addTearDown(server.close);
      final release = await _signed(url: url, bytes: List.filled(10, 1));
      await expectLater(
        installer().download(release),
        throwsA(isA<UpdateError>().having((e) => e.damaged, 'damaged', true)),
      );
      expect(Directory('${base.path}/updates').listSync(), isEmpty);
    });

    test('un archivo cambiado en disco no se instala', () async {
      final file = File('${base.path}/x.exe')..writeAsStringSync('cambiado');
      final release = await _signed(url: 'u', bytes: 'original'.codeUnits);
      await expectLater(
        installer().install(release, file.path),
        throwsA(isA<UpdateError>().having((e) => e.damaged, 'damaged', true)),
      );
    });
  });

  test('el nombre del archivo sale de la versión, nunca de la ruta', () {
    const r = AppRelease(
      platform: 'windows',
      version: '2.0.32/../../x',
      build: 20320,
    );
    expect(
      AppUpdateInstaller.installerFileName(r),
      'MangoPOS-2.0.32_.._.._x-20320.exe',
    );
    const a = AppRelease(platform: 'android', version: '2.0.32', build: 1);
    expect(AppUpdateInstaller.installerFileName(a), 'MangoPOS-2.0.32-1.apk');
  });
}

// Firma una versión para que las cajas la instalen solas (20261125_0001).
//
//   dart run scripts/sign_release.dart --new-key
//       Crea la llave (release_keys/ed25519_seed.hex) e imprime la pública
//       para `releasePublicKeyHex`. Una sola vez; RESPALDA esa carpeta.
//
//   dart run scripts/sign_release.dart <instalador> <windows|android|macos> [notas.txt] [enlace]
//       Imprime la fila de app_releases ya firmada. La versión y el build
//       salen de pubspec.yaml; el instalador tiene que llevar esa versión en
//       el nombre (MangoPOS-2.0.32-windows.exe). Sin enlace, se asume
//       https://mangopos.com/<nombre del archivo>. Sin notas.txt, se usa
//       notas-de-version.txt si existe (una línea por cambio).
//
// Corre la fila en el SQL Editor DESPUÉS de subir el instalador. Sale como
// PRUEBA (channel = 'test', 20261128_0004): solo la ven (y la bajan) los
// equipos donde entra un usuario de app_release_testers. Probada, el `update`
// que se imprime arriba de la fila la pasa a todos; en cuanto corre, las
// cajas empiezan a bajarla. Volver a correr la fila (instalador nuevo para el
// mismo build) la deja otra vez en prueba.
//
// La llave privada no sale de esta Mac. Se puede apuntar a otra con
// MANGOPOS_RELEASE_KEY=/ruta/al/seed.hex.

import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:mangopos/core/update/release_signature.dart';

Future<void> main(List<String> args) async {
  final root = File.fromUri(Platform.script).parent.parent.path;
  final keyPath = Platform.environment['MANGOPOS_RELEASE_KEY'] ??
      '$root/release_keys/ed25519_seed.hex';

  if (args.length == 1 && args.first == '--new-key') {
    await _newKey(keyPath);
    return;
  }
  if (args.length < 2 || args.length > 4) {
    _fail('Uso: dart run scripts/sign_release.dart <instalador> '
        '<windows|android|macos> [notas.txt] [enlace]');
  }

  final installer = File(args[0]);
  final platform = args[1];
  const extensions = {'windows': '.exe', 'android': '.apk', 'macos': '.dmg'};
  final ext = extensions[platform];
  if (ext == null) _fail('Plataforma desconocida: $platform');
  if (!installer.existsSync()) _fail('No existe ${installer.path}');
  final name = installer.uri.pathSegments.last;
  if (!name.toLowerCase().endsWith(ext)) {
    _fail('Un instalador de $platform termina en $ext: $name');
  }

  final pubspec = File('$root/pubspec.yaml').readAsStringSync();
  final match = RegExp(r'^version:\s*([0-9.]+)\+(\d+)\s*$', multiLine: true)
      .firstMatch(pubspec);
  if (match == null) _fail('pubspec.yaml no trae version: x.y.z+N');
  final version = match.group(1)!;
  final build = int.parse(match.group(2)!);
  if (!name.contains('-$version-')) {
    _fail('$name no es de la $version de pubspec.yaml: ¿instalador viejo?');
  }

  final notesFile = args.length >= 3
      ? File(args[2])
      : File('$root/notas-de-version.txt');
  String? notes;
  if (notesFile.existsSync()) {
    notes = notesFile.readAsStringSync().trim();
    if (notes.isEmpty) notes = null;
  } else if (args.length >= 3) {
    _fail('No existe ${notesFile.path}');
  }
  if (notes != null && notes.contains(r'$n$')) {
    _fail(r'Las notas no pueden traer $n$.');
  }
  final url = args.length == 4 ? args[3] : 'https://mangopos.com/$name';

  final seedFile = File(keyPath);
  if (!seedFile.existsSync()) {
    _fail('No está la llave ($keyPath). Créala una vez con --new-key.');
  }
  final seed = hexToBytes(seedFile.readAsStringSync());
  if (seed.length != 32) _fail('La llave de $keyPath no tiene 32 bytes.');
  final publicHex = bytesToHex(await releasePublicKeyFromSeed(seed));
  if (publicHex != releasePublicKeyHex) {
    _fail('Esta llave no es la que trae la app (releasePublicKeyHex en '
        'lib/core/update/release_signature.dart): las cajas rechazarían la '
        'versión.');
  }

  stderr.writeln('Calculando el sha256 de $name…');
  final hash =
      (await crypto.sha256.bind(installer.openRead()).first).toString();
  final size = installer.lengthSync();
  final message = releaseSignedMessage(
    platform: platform,
    version: version,
    build: build,
    downloadUrl: url,
    sha256: hash,
    sizeBytes: size,
  );
  final signature = await signRelease(message, seed);
  if (!await verifyReleaseSignature(
    message: message,
    signatureBase64: signature,
  )) {
    _fail('La firma recién hecha no verifica: no publiques.');
  }

  final notesSql = notes == null ? 'null' : '\$n\$$notes\$n\$';
  stdout.writeln('''
-- $platform $version ($build) · $size bytes · subir ANTES: $url
-- Sale como PRUEBA: solo los usuarios de app_release_testers. Probada, para
-- todos:
--   update public.app_releases set channel = 'stable', published_at = now()
--    where platform = '$platform' and build = $build;
insert into public.app_releases
  (platform, version, build, download_url, notes, sha256, size_bytes,
   signature, channel)
values ('$platform', '$version', $build, '$url', $notesSql,
  '$hash', $size, '$signature', 'test')
on conflict (platform, build) do update set
  version = excluded.version,
  download_url = excluded.download_url,
  notes = excluded.notes,
  sha256 = excluded.sha256,
  size_bytes = excluded.size_bytes,
  signature = excluded.signature,
  channel = excluded.channel,
  published_at = now();''');
}

Future<void> _newKey(String keyPath) async {
  final file = File(keyPath);
  if (file.existsSync()) {
    _fail('Ya hay una llave en $keyPath. Cambiarla obliga a instalar a mano '
        'en cada equipo: no se pisa.');
  }
  final random = Random.secure();
  final seed = List<int>.generate(32, (_) => random.nextInt(256));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(bytesToHex(seed));
  await Process.run('chmod', ['600', file.path]);
  final publicHex = bytesToHex(await releasePublicKeyFromSeed(seed));
  stdout.writeln('Llave creada en $keyPath (respáldala fuera de esta Mac).');
  stdout.writeln('Pública (releasePublicKeyHex): $publicHex');
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}

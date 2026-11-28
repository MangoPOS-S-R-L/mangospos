// Firma de las versiones publicadas (`app_releases`, 20261125_0001).
//
// La app instala sola una versión nueva SOLO si su fila viene firmada con la
// llave de MangoPOS: quien pudiera escribir en `app_releases` sin la llave
// privada no logra que ninguna caja corra un instalador ajeno. La firma cubre
// lo que decide qué se corre (plataforma, versión, build, enlace, sha256 y
// tamaño); las notas no, son solo texto para leer.
//
// Este archivo no importa Flutter: lo usa también
// `scripts/sign_release.dart`, que firma la fila en la Mac que publica.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Llave pública de las versiones de mangospos. La privada vive solo en la
/// Mac que publica (`release_keys/ed25519_seed.hex`, fuera de git); si se
/// pierde, hay que generar otra y cada equipo instala a mano la versión que
/// trae la llave nueva.
const releasePublicKeyHex =
    '95c52cdb21e4b562fd8bc927b90b3dc45c5a3dd93a5a8653aa22d23893b110b7';

/// Lo que se firma, una línea por campo y en este orden. Ningún campo puede
/// traer salto de línea: así dos filas distintas nunca dan el mismo texto.
String releaseSignedMessage({
  required String platform,
  required String version,
  required int build,
  required String downloadUrl,
  required String sha256,
  required int sizeBytes,
}) {
  final fields = [
    'mangopos-release-v1',
    platform,
    version,
    '$build',
    downloadUrl,
    sha256.toLowerCase(),
    '$sizeBytes',
  ];
  if (fields.any((f) => f.contains('\n') || f.contains('\r'))) {
    throw ArgumentError('Un campo de la versión trae salto de línea.');
  }
  return fields.join('\n');
}

/// ¿[signatureBase64] es la firma de MangoPOS sobre [message]? Nunca lanza:
/// una firma ilegible es una firma inválida.
Future<bool> verifyReleaseSignature({
  required String message,
  required String signatureBase64,
  List<int>? publicKey,
}) async {
  try {
    final key = publicKey ?? hexToBytes(releasePublicKeyHex);
    if (key.length != 32) return false;
    final bytes = base64.decode(signatureBase64.trim());
    if (bytes.length != 64) return false;
    return await Ed25519().verify(
      utf8.encode(message),
      signature: Signature(
        bytes,
        publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
      ),
    );
  } catch (_) {
    return false;
  }
}

/// Firma [message] con la semilla privada (32 bytes). Solo la usa
/// `scripts/sign_release.dart`.
Future<String> signRelease(String message, List<int> seed) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final signature = await Ed25519().sign(
    utf8.encode(message),
    keyPair: keyPair,
  );
  return base64.encode(signature.bytes);
}

/// La llave pública (32 bytes) de una semilla privada.
Future<List<int>> releasePublicKeyFromSeed(List<int> seed) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  return (await keyPair.extractPublicKey()).bytes;
}

List<int> hexToBytes(String hex) {
  final clean = hex.trim();
  if (clean.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(clean)) {
    throw const FormatException('Hex inválido.');
  }
  return [
    for (var i = 0; i < clean.length; i += 2)
      int.parse(clean.substring(i, i + 2), radix: 16),
  ];
}

String bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

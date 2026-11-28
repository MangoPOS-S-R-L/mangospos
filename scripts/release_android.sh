#!/bin/bash
# Publica la app de Android (APK directo, no Play) para que los equipos la
# instalen solos (app_releases firmada, 20261125_0001).
#
#   ./scripts/release_android.sh
#
# Compila el APK de release, lo deja en build/MangoPOS-<versión>-android.apk
# e imprime la fila firmada de app_releases. Sube el APK a
# https://mangopos.com/ ANTES de correr la fila. Sale como PRUEBA
# (20261128_0004): solo la bajan los equipos de los usuarios en
# app_release_testers; el `update` que se imprime la pasa a todos, y entonces
# los equipos con 2.0.32 o más lo bajan. Los de 2.0.31 o antes lo instalan a
# mano una vez (el aviso abre el enlace).
set -euo pipefail
cd "$(dirname "$0")/.."

# Sin key.properties, Gradle firma con la llave de debug y Android no deja
# instalar el APK encima del que ya está.
if [ ! -f android/key.properties ]; then
  echo "❌ Falta android/key.properties: el APK saldría con la firma de debug." >&2
  exit 1
fi

VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
OUT="build/MangoPOS-${VERSION}-android.apk"

flutter build apk --release
cp build/app/outputs/flutter-apk/app-release.apk "$OUT"
echo ""
echo "📦 $OUT"
echo "📣 Súbelo a https://mangopos.com/ y después corre en el SQL Editor:"
dart run scripts/sign_release.dart "$OUT" android

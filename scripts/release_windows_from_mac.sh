#!/bin/bash
set -e

# Asegurarse de que estamos en la raíz del proyecto
cd "$(dirname "$0")/.."

if [ -z "$1" ]; then
    echo "Uso: ./scripts/release_windows_from_mac.sh <ruta_al_archivo_exe>"
    echo "Ejemplo: ./scripts/release_windows_from_mac.sh ~/Downloads/mangospos.exe"
    exit 1
fi

EXE_PATH="$1"

if [ ! -f "$EXE_PATH" ]; then
    echo "❌ Error: El archivo '$EXE_PATH' no existe."
    exit 1
fi

echo "🚀 Iniciando proceso de firma para Windows (.exe) desde Mac..."

# 1. Extraer versión de pubspec.yaml
VERSION=$(grep "^version:" pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
echo "📦 Versión detectada: $VERSION"

FILE_SIZE=$(stat -f%z "$EXE_PATH")
echo "📏 Tamaño del archivo: $FILE_SIZE bytes"

# 2. Firmar el EXE
echo "🔑 Firmando el EXE con winsparkle_keys/dsa_priv.pem..."

if [ ! -f "winsparkle_keys/dsa_priv.pem" ]; then
    echo "❌ Error: Llave privada de Windows no encontrada en winsparkle_keys/dsa_priv.pem"
    exit 1
fi

SIGNATURE=$(openssl pkeyutl -sign -inkey winsparkle_keys/dsa_priv.pem -rawin -in "$EXE_PATH" | base64)

echo "=========================================="
echo "📝 Firma generada correctamente."
echo "=========================================="

# 3. Renombrar y copiar el archivo a una ubicación estándar si es necesario
FINAL_EXE_NAME="MangoPOS-${VERSION}-windows.exe"
FINAL_EXE_PATH="build/$FINAL_EXE_NAME"

mkdir -p build
cp "$EXE_PATH" "$FINAL_EXE_PATH"
echo "✅ Archivo ejecutado copiado a $FINAL_EXE_PATH"

# 4. Actualizar appcast.xml con Python
echo "📄 Actualizando appcast.xml..."
python3 scripts/update_appcast.py "$VERSION" "$SIGNATURE" "$FILE_SIZE" "windows"

echo "🎉 ¡Proceso finalizado con éxito!"
echo "Siguientes pasos:"
echo "1. El archivo '$FINAL_EXE_NAME' y el nuevo 'appcast.xml' están listos en la carpeta /build y en la raíz."
echo "2. Sube AMBOS archivos a tu servidor (https://mangopos.com/)."

# Aviso e instalación sola (app_releases, 20261010_0025 + 20261125_0001):
# la fila va FIRMADA (release_keys/, fuera de git) y sale como PRUEBA
# (20261128_0004): solo la ven los usuarios de app_release_testers hasta correr
# el `update` que se imprime. Desde la 2.0.32 los equipos Windows la bajan y la
# instalan solos; los de 2.0.31 o antes siguen usando appcast.xml (WinSparkle)
# para llegar a la 2.0.32, por eso se sube igual. OJO: appcast.xml NO tiene
# canal de prueba; subirlo le llega a esos equipos viejos enseguida.
echo ""
echo "📣 Después de subir el .exe Y el appcast.xml, corre en el SQL Editor:"
dart run scripts/sign_release.dart "$FINAL_EXE_PATH" windows

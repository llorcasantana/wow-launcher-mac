#!/bin/bash
# Construye "WoW Launcher.app" con el motor MoBetta integrado.
# Uso en la Mac (Apple Silicon):  bash build.sh
# Opcional: ENGINE_ARCHIVE=/ruta/WS12WineCX26.3_Mobetta.tar.7z bash build.sh
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"

APP_NAME="WoW Launcher"
APP="$ROOT/build/$APP_NAME.app"
ENGINE_NAME="WS12WineCX26.3_Mobetta"
ENGINE_VERSION="v1.0.7"
ENGINE_SHA256="c9d298230642a6b045526251e12a24e4eb8a8709e16db3d72a2ec3d165b0d409"
CACHE="$ROOT/build/cache"
ARCHIVE="${ENGINE_ARCHIVE:-$CACHE/$ENGINE_NAME.tar.7z}"

[ "$(uname -s)" = "Darwin" ] || { echo "Esto se construye en macOS."; exit 1; }
[ "$(uname -m)" = "arm64" ] || echo "Aviso: esta app es para Apple Silicon (arm64); tu Mac reporta $(uname -m)."
command -v swiftc >/dev/null || { echo "Falta swiftc. Instala Xcode Command Line Tools: xcode-select --install"; exit 1; }

mkdir -p "$CACHE"

# 1) Motor: descargar la release fijada y verificar SHA-256 antes de tocar nada.
if [ ! -f "$ARCHIVE" ]; then
  echo "Descargando motor MoBetta ${ENGINE_VERSION}..."
  URL="$(python3 - <<'PY'
import json, urllib.request
api = "https://api.github.com/repos/rawdata369/MoBetta/releases/tags/v1.0.7"
req = urllib.request.Request(api, headers={"Accept": "application/vnd.github+json", "User-Agent": "wow-launcher-build"})
with urllib.request.urlopen(req) as r:
    data = json.load(r)
for asset in data.get("assets", []):
    if asset["name"] == "WS12WineCX26.3_Mobetta.tar.7z":
        print(asset["browser_download_url"])
        break
else:
    raise SystemExit("No encontré WS12WineCX26.3_Mobetta.tar.7z en la release v1.0.7")
PY
)"
  # Reanuda si quedó un .part de un intento anterior: el motor pesa
  # varios cientos de MB y no hay que bajarlo de cero si se corta.
  curl -fL -C - --retry 5 --retry-delay 5 "$URL" -o "$ARCHIVE.part"
  mv "$ARCHIVE.part" "$ARCHIVE"
fi

ACTUAL_SHA="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
if [ "$ACTUAL_SHA" != "$ENGINE_SHA256" ]; then
  echo "SHA-256 del motor no coincide."
  echo "  esperado: $ENGINE_SHA256"
  echo "  actual:   $ACTUAL_SHA"
  echo "No sigo. Borra $ARCHIVE y reintenta, o revisa la release."
  exit 1
fi
echo "Motor verificado: $ENGINE_NAME $ENGINE_VERSION"

# 2) Esqueleto de la app.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/SharedSupport" "$APP/Contents/Resources"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>WoW Launcher</string>
  <key>CFBundleDisplayName</key><string>WoW Launcher</string>
  <key>CFBundleExecutable</key><string>WoWLauncher</string>
  <key>CFBundleIdentifier</key><string>com.jose.wowlauncher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# 3) Launcher SwiftUI nativo arm64 (el motor Wine es x86_64 y corre vía Rosetta 2).
echo "Compilando launcher…"
swiftc -O -parse-as-library -target arm64-apple-macos13.0 \
  "$ROOT/Sources/WoWLauncher/WoWLauncherApp.swift" \
  -o "$APP/Contents/MacOS/WoWLauncher"

# 4) Motor dentro de la app: el .tar.7z contiene un .tar con wswine.bundle/.
#    Lo dejamos como Contents/SharedSupport/wine, igual que un wrapper Wineskin.
echo "Integrando motor en la app…"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
if command -v 7zz >/dev/null; then
  7zz x -so "$ARCHIVE" | tar -xpf - -C "$STAGE"
elif command -v 7z >/dev/null; then
  7z x -so "$ARCHIVE" | tar -xpf - -C "$STAGE"
else
  # bsdtar de macOS lee 7z vía libarchive en versiones recientes.
  tar -xOf "$ARCHIVE" | tar -xpf - -C "$STAGE" || {
    echo "No pude extraer el motor. Instala 7-Zip: brew install sevenzip"
    exit 1
  }
fi
[ -d "$STAGE/wswine.bundle" ] || { echo "El archivo del motor no trae wswine.bundle/"; exit 1; }
mv "$STAGE/wswine.bundle" "$APP/Contents/SharedSupport/wine"

for bin in wine wineserver x87sidecar; do
  [ -x "$APP/Contents/SharedSupport/wine/bin/$bin" ] || {
    echo "Falta bin/$bin ejecutable en el motor integrado."; exit 1; }
done
echo "Motor: $(cat "$APP/Contents/SharedSupport/wine/version" 2>/dev/null || echo "$ENGINE_NAME")"

# 5) Firma ad-hoc de la app (sin --deep: no re-firmamos los binarios del motor).
#    Si codesign se queja del motor anidado, la app igual sirve en local:
#    el binario arm64 ya sale firmado ad-hoc del compilador. No abortamos
#    al final de todo el trabajo por esto.
if codesign --force --sign - "$APP" && codesign --verify --verbose=1 "$APP"; then
  echo "Firma ad-hoc OK."
else
  echo "Aviso: codesign no pudo firmar/verificar el bundle completo."
  echo "La app debería abrir igual en esta Mac; si macOS la bloquea, clic derecho > Abrir."
fi

echo
echo "Listo: $APP"
echo "Ábrela con: open \"$APP\""
echo "Si macOS la bloquea por no estar notarizada: clic derecho > Abrir."
du -sh "$APP"

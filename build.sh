#!/bin/bash
# Compile Touch Present en application Mac (outils en ligne de commande d'Apple, pas besoin de Xcode).
#   ./build.sh           → crée « build/Touch Present.app »
#   ./build.sh install   → crée l'app, la copie dans /Applications et la lance
#   ./build.sh release   → crée l'app et « build/TouchPresent-<version>.zip » à publier sur GitHub
#
# Signature : si un certificat de signature de code nommé « TouchPresent Dev » (ou celui donné
# dans SIGN_IDENTITY) est dans le trousseau, l'app garde la même identité à chaque recompilation
# et macOS garde les autorisations. Sinon, signature locale simple (« ad hoc »).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Touch Present"
EXECUTABLE="TouchPresent"
BUNDLE_ID="io.github.touchpresent.app"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
TRANSCRIBE="Vendor/transcribe.cpp"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)

echo "→ Compilation de ${APP_NAME} ${VERSION}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework Carbon -framework ServiceManagement -framework SwiftUI \
  -framework ScreenCaptureKit -framework Vision -framework Speech -framework AVFoundation -framework CoreAudio \
  -Xlinker -weak_framework -Xlinker FoundationModels \
  -import-objc-header "$TRANSCRIBE/include/transcribe.h" -L "$TRANSCRIBE/lib" -ltranscribe \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  Sources/*.swift -o "$APP/Contents/MacOS/$EXECUTABLE"

# Moteur transcribe.cpp (Parakeet, Cohere Transcribe…) et ses licences
mkdir -p "$APP/Contents/Frameworks" "$APP/Contents/Resources/Licences/transcribe.cpp"
cp "$TRANSCRIBE"/lib/*.dylib "$APP/Contents/Frameworks/"
cp -R "$TRANSCRIBE/licenses/" "$APP/Contents/Resources/Licences/transcribe.cpp/"

cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f "$BUILD_DIR/AppIcon.icns" ]; then
  echo "→ Création de l'icône…"
  swiftc -O Tools/MakeIcon.swift -o "$BUILD_DIR/makeicon"
  "$BUILD_DIR/makeicon" "$BUILD_DIR/AppIcon.iconset"
  iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$BUILD_DIR/AppIcon.icns"
fi
cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "→ Signature…"
xattr -cr "$APP"
IDENTITY=""
# Paquet public (release) ou SIGN_IDENTITY=- : signature « ad hoc », sans certificat personnel.
CANDIDATES=("${SIGN_IDENTITY:-}" "TouchPresent Dev" "PresenTouche Dev")
if [ "${1:-}" = "release" ] || [ "${SIGN_IDENTITY:-}" = "-" ]; then CANDIDATES=(); fi
for name in "${CANDIDATES[@]+"${CANDIDATES[@]}"}"; do
  [ -z "$name" ] && continue
  IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk -v n="\"$name\"" 'index($0, n) {print $2; exit}')
  [ -n "$IDENTITY" ] && break
done
SIGN="${IDENTITY:--}"
[ -z "$IDENTITY" ] && echo "   (signature « ad hoc », sans certificat)"
for lib in "$APP"/Contents/Frameworks/*.dylib; do codesign --force --sign "$SIGN" "$lib"; done
codesign --force --sign "$SIGN" --identifier "$BUNDLE_ID" "$APP"

echo "✅ $APP"

case "${1:-}" in
  install)
    pkill -x "$EXECUTABLE" 2>/dev/null || true
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" /Applications/
    open "/Applications/$APP_NAME.app"
    echo "✅ Installée dans /Applications et lancée"
    ;;
  release)
    ZIP="$BUILD_DIR/TouchPresent-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
    echo "✅ $ZIP (à joindre à une release GitHub)"
    ;;
esac

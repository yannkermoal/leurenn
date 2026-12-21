#!/bin/bash
# Compile Touch Present en application Mac (outils en ligne de commande d'Apple, pas besoin de Xcode).
#   ./build.sh           → crée « build/Touch Present.app »
#   ./build.sh install   → crée l'app, la copie dans /Applications et la lance
#   ./build.sh release   → crée l'app et « build/TouchPresent-<version>.zip » à publier sur GitHub
#
# Signature : si un certificat de signature de code nommé « TouchPresent Dev » (ou celui donné
# dans SIGN_IDENTITY) est dans le trousseau, l'app garde la même identité à chaque recompilation
# et macOS garde les autorisations. Sinon, signature locale simple (« ad hoc »).
#
# Release signée et notariée : si un certificat « Developer ID Application » est dans le trousseau
# et qu'un profil notarytool existe (par défaut « TouchPresent », ou celui de NOTARY_PROFILE),
# la release est signée avec ce certificat, envoyée à Apple pour notarisation, puis « agrafée » :
# macOS l'ouvre alors sans avertissement. Sinon, signature « ad hoc » comme avant.
# Profil à créer une fois : xcrun notarytool store-credentials "TouchPresent" (identifiants Apple demandés).
# Ou, sans trousseau, une clé API App Store Connect : NOTARY_KEY_ID et NOTARY_ISSUER (et NOTARY_KEY, le
# chemin du .p8, par défaut ~/.appstoreconnect/private_keys/AuthKey_<ID>.p8), dans l'environnement ou dans
# ~/.config/touchpresent/notary.env (hors du dépôt).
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
# Langues : français (textes du code) et anglais (Localizable.strings, clé = texte français).
for lproj in Resources/*.lproj; do cp -R "$lproj" "$APP/Contents/Resources/"; done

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
# Certificat Developer ID valide : utilisé en priorité, aussi pour « install », pour que l'app installée
# garde la même signature que les releases (et que macOS garde ses autorisations).
DEVELOPER_ID=""
if [ -z "${SIGN_IDENTITY:-}" ]; then
  DEVELOPER_ID=$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application: / {print $2; exit}')
fi
if [ -n "$DEVELOPER_ID" ]; then CANDIDATES=(); IDENTITY="$DEVELOPER_ID"; fi
for name in "${CANDIDATES[@]+"${CANDIDATES[@]}"}"; do
  [ -z "$name" ] && continue
  IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk -v n="\"$name\"" 'index($0, n) {print $2; exit}')
  [ -n "$IDENTITY" ] && break
done
# Release : notarisée si le certificat Developer ID et le profil notarytool sont là.
NOTARY_PROFILE="${NOTARY_PROFILE:-TouchPresent}"
NOTARY_ENV="$HOME/.config/touchpresent/notary.env"
[ -f "$NOTARY_ENV" ] && . "$NOTARY_ENV"
if [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER:-}" ]; then
  NOTARY_KEY="${NOTARY_KEY:-$HOME/.appstoreconnect/private_keys/AuthKey_$NOTARY_KEY_ID.p8}"
  NOTARY_AUTH=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
  NOTARY_LABEL="clé API $NOTARY_KEY_ID"
else
  NOTARY_AUTH=(--keychain-profile "$NOTARY_PROFILE")
  NOTARY_LABEL="profil notarytool « $NOTARY_PROFILE »"
fi
NOTARIZE=""
if [ "${1:-}" = "release" ] && [ "${SIGN_IDENTITY:-}" != "-" ]; then
  IDENTITY="$DEVELOPER_ID"
  if [ -n "$IDENTITY" ]; then
    if xcrun notarytool history "${NOTARY_AUTH[@]}" >/dev/null 2>&1; then
      NOTARIZE=1
    else
      echo "   ($NOTARY_LABEL introuvable ou refusé : release signée mais non notariée)"
    fi
  fi
fi
SIGN="${IDENTITY:--}"
[ -z "$IDENTITY" ] && echo "   (signature « ad hoc », sans certificat)"
if [ -n "$IDENTITY" ] && [ "$IDENTITY" = "$DEVELOPER_ID" ]; then
  # Exécution renforcée et horodatage : exigés par la notarisation.
  for lib in "$APP"/Contents/Frameworks/*.dylib; do
    codesign --force --timestamp --options runtime --sign "$SIGN" "$lib"
  done
  codesign --force --timestamp --options runtime --entitlements Resources/TouchPresent.entitlements \
    --sign "$SIGN" --identifier "$BUNDLE_ID" "$APP"
  echo "   (signée avec le certificat Developer ID)"
else
  for lib in "$APP"/Contents/Frameworks/*.dylib; do codesign --force --sign "$SIGN" "$lib"; done
  codesign --force --sign "$SIGN" --identifier "$BUNDLE_ID" "$APP"
fi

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
    if [ -n "$NOTARIZE" ]; then
      echo "→ Notarisation par Apple (quelques minutes)…"
      RESULT=$(xcrun notarytool submit "$ZIP" "${NOTARY_AUTH[@]}" --wait --output-format json)
      STATUS=$(printf '%s' "$RESULT" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')
      if [ "$STATUS" != "Accepted" ]; then
        SUBMISSION=$(printf '%s' "$RESULT" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')
        echo "❌ Notarisation refusée ($STATUS). Détail :"
        [ -n "$SUBMISSION" ] && xcrun notarytool log "$SUBMISSION" "${NOTARY_AUTH[@]}" || true
        exit 1
      fi
      # Le ticket est agrafé à l'app : elle s'ouvre sans avertissement, même hors ligne.
      xcrun stapler staple "$APP"
      rm -f "$ZIP"
      ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
      spctl --assess --type execute "$APP" && echo "✅ Notariée et acceptée par Gatekeeper"
    fi
    echo "✅ $ZIP (mises à jour automatiques)"

    # Image disque pour une première installation : l'app et un raccourci vers Applications.
    # Ouverte depuis l'image, l'app propose aussi de se ranger toute seule (AppMover.swift).
    DMG="$BUILD_DIR/TouchPresent-$VERSION.dmg"
    STAGE="$BUILD_DIR/dmg"
    rm -rf "$STAGE" "$DMG"
    mkdir -p "$STAGE"
    ditto "$APP" "$STAGE/$APP_NAME.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
    rm -rf "$STAGE"
    if [ -n "$IDENTITY" ]; then
      codesign --force --timestamp --sign "$SIGN" "$DMG"
    fi
    if [ -n "$NOTARIZE" ]; then
      echo "→ Notarisation de l'image disque…"
      RESULT=$(xcrun notarytool submit "$DMG" "${NOTARY_AUTH[@]}" --wait --output-format json)
      STATUS=$(printf '%s' "$RESULT" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",""))')
      if [ "$STATUS" != "Accepted" ]; then
        SUBMISSION=$(printf '%s' "$RESULT" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')
        echo "❌ Notarisation de l'image disque refusée ($STATUS). Détail :"
        [ -n "$SUBMISSION" ] && xcrun notarytool log "$SUBMISSION" "${NOTARY_AUTH[@]}" || true
        exit 1
      fi
      xcrun stapler staple "$DMG"
      spctl --assess --type open --context context:primary-signature "$DMG" && echo "✅ Image disque notariée"
    fi
    echo "✅ $DMG (première installation)"
    echo "   → joindre le .dmg et le .zip à la release GitHub"
    ;;
esac

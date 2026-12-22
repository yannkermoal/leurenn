#!/bin/bash
# Image disque d'installation : l'app, un raccourci vers Applications et une flèche entre les deux.
# Usage : Tools/make-dmg.sh "build/Touch Present.app" build/TouchPresent-x.y.dmg
set -euo pipefail
APP="$1"
DMG="$2"
NAME="$(basename "$APP" .app)"
TOOLS="$(cd "$(dirname "$0")" && pwd)"
VOLUME="/Volumes/$NAME"

# Un volume du même nom déjà ouvert ferait monter celui-ci sous un autre nom : le fond ne serait plus retrouvé.
if [ -e "$VOLUME" ]; then
  echo "❌ Éjectez d'abord l'image disque « $NAME » déjà ouverte"
  exit 1
fi

# Dossier temporaire du système : macOS le vide lui-même.
WORK="$(mktemp -d)"
trap 'hdiutil detach -quiet "$VOLUME" 2>/dev/null || true' EXIT

swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" "$TOOLS/DiskImageLayout.swift" -o "$WORK/layout"
SIZE=$(( $(du -sm "$APP" | cut -f1) + 30 ))
hdiutil create -quiet -volname "$NAME" -size "${SIZE}m" -fs HFS+ -type UDIF "$WORK/image.dmg"
hdiutil attach -quiet -nobrowse -noautoopen "$WORK/image.dmg"
ditto "$APP" "$VOLUME/$NAME.app"
ln -s /Applications "$VOLUME/Applications"
"$WORK/layout" "$VOLUME" "$NAME.app"
hdiutil detach -quiet "$VOLUME"
hdiutil convert -quiet -ov "$WORK/image.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"

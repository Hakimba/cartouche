#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Exports the Linux x86_64 build and packages it as an AppImage.
#
# Usage: scripts/export_appimage.sh [OUTPUT_APPIMAGE]
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
APPIMAGETOOL="${APPIMAGETOOL:-appimagetool}"
VERSION=$(sed -n 's/^version\/name="\([^"]*\)"/\1/p' app/export_presets.cfg | head -1)
VERSION="${VERSION:-0.6.0}"
OUT="${1:-build/Cartouche-${VERSION}-x86_64.AppImage}"

fail() { echo "error: $*" >&2; exit 1; }
command -v "$GODOT" > /dev/null || fail "Godot not found: put it on PATH or set GODOT"
command -v "$APPIMAGETOOL" > /dev/null || fail "appimagetool not found: install it or set APPIMAGETOOL"

appdir="build/appimage/Cartouche.AppDir"
rm -rf "$appdir"
mkdir -p \
  "$appdir/usr/bin" \
  "$appdir/usr/share/applications" \
  "$appdir/usr/share/icons/hicolor/scalable/apps" \
  "$appdir/usr/share/icons/hicolor/256x256/apps" \
  "$(dirname "$OUT")"

"$GODOT" --headless --path app --import > build/appimage-import.log 2>&1 \
  || { tail -30 build/appimage-import.log; fail "Godot import failed"; }

"$GODOT" --headless --path app --export-release Linux "../$appdir/usr/bin/cartouche" \
  > build/appimage-export.log 2>&1 \
  || { tail -40 build/appimage-export.log; fail "Linux export failed (see build/appimage-export.log)"; }
chmod +x "$appdir/usr/bin/cartouche"

cp app/icon.svg "$appdir/cartouche.svg"
cp app/icon.svg "$appdir/usr/share/icons/hicolor/scalable/apps/cartouche.svg"
if [ -f app/icons/main_192.png ]; then
  cp app/icons/main_192.png "$appdir/cartouche.png"
  cp app/icons/main_192.png "$appdir/usr/share/icons/hicolor/256x256/apps/cartouche.png"
fi

cat > "$appdir/cartouche.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Cartouche
Comment=3D physical-media retro game launcher
Exec=cartouche
Icon=cartouche
Categories=Game;Emulator;
Terminal=false
StartupWMClass=Cartouche
DESKTOP
cp "$appdir/cartouche.desktop" "$appdir/usr/share/applications/cartouche.desktop"

cat > "$appdir/AppRun" <<'APPRUN'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/cartouche" "$@"
APPRUN
chmod +x "$appdir/AppRun"

ARCH=x86_64 "$APPIMAGETOOL" --no-appstream "$appdir" "$OUT"
chmod +x "$OUT"
echo "AppImage: $OUT ($(du -h "$OUT" | cut -f1))"

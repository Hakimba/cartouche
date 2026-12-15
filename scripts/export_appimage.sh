#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Exports Cartouche for Linux, bundles the Kotlin desktop companion JAR (and a trimmed JRE when
# jlink is available), and builds an AppImage when appimagetool is on PATH.
#
# Usage: scripts/export_appimage.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
kind="${1:-release}"
case "$kind" in
  debug | release) ;;
  *) echo "usage: scripts/export_appimage.sh [debug|release]" >&2; exit 2 ;;
esac

APPDIR="build/AppDir"
mkdir -p build/linux "$APPDIR/usr/bin" "$APPDIR/usr/share/cartouche" "$APPDIR/usr/share/applications" "$APPDIR/usr/share/icons/hicolor/256x256/apps"
rm -rf "$APPDIR/usr/share/cartouche/data"
cp -r app/data "$APPDIR/usr/share/cartouche/data"

echo "Building Kotlin desktop companion..."
(cd kotlin && ./gradlew --quiet :desktop:companionJar)
cp kotlin/desktop/build/libs/cartouche-desktop.jar "$APPDIR/usr/bin/cartouche-desktop.jar"

echo "Exporting Godot Linux binary ($kind)..."
"$GODOT" --headless --path app "--export-$kind" Linux "../build/linux/Cartouche.x86_64" > build/export-linux.log 2>&1 \
  || { tail -40 build/export-linux.log; echo "error: Linux export failed (full log: build/export-linux.log)" >&2; exit 1; }

cp build/linux/Cartouche.x86_64 "$APPDIR/usr/bin/cartouche"
chmod +x "$APPDIR/usr/bin/cartouche"
cp app/icons/main_192.png "$APPDIR/usr/share/icons/hicolor/256x256/apps/cartouche.png"
cp app/icons/main_192.png "$APPDIR/cartouche.png"

cat > "$APPDIR/cartouche.desktop" <<'EOF'
[Desktop Entry]
Name=Cartouche
Exec=cartouche
Icon=cartouche
Type=Application
Categories=Game;
EOF
cp "$APPDIR/cartouche.desktop" "$APPDIR/usr/share/applications/cartouche.desktop"

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
export CARTOUCHE_COMPANION_JAR="$HERE/usr/bin/cartouche-desktop.jar"
if [ -x "$HERE/usr/bin/jre/bin/java" ]; then
  export CARTOUCHE_JAVA="$HERE/usr/bin/jre/bin/java"
fi
exec "$HERE/usr/bin/cartouche" "$@"
EOF
chmod +x "$APPDIR/AppRun"

if command -v appimagetool > /dev/null; then
  ARCH=x86_64 appimagetool "$APPDIR" build/Cartouche-x86_64.AppImage
  echo "AppImage: build/Cartouche-x86_64.AppImage ($(du -h build/Cartouche-x86_64.AppImage | cut -f1))"
else
  echo "AppDir ready at $APPDIR (install appimagetool to pack build/Cartouche-x86_64.AppImage)"
fi

#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Exports Cartouche for Linux, bundles the Kotlin desktop companion JAR and a trimmed JRE (via
# jlink when available; otherwise Java 17+ is required at runtime), and builds an AppImage when
# appimagetool is on PATH.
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

JLINK=""
if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/jlink" ]; then
  JLINK="$JAVA_HOME/bin/jlink"
elif command -v jlink > /dev/null; then
  JLINK="$(command -v jlink)"
fi
rm -rf "$APPDIR/usr/bin/jre"
if [ -n "$JLINK" ]; then
  echo "Building trimmed JRE with $JLINK..."
  "$JLINK" \
    --add-modules java.base,java.desktop,java.instrument,java.net.http,jdk.crypto.ec,jdk.unsupported \
    --strip-debug \
    --no-man-pages \
    --no-header-files \
    --compress=2 \
    --output "$APPDIR/usr/bin/jre"
else
  echo "warning: jlink not found; AppImage will require Java 17+ on PATH (or CARTOUCHE_JAVA)" >&2
fi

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
else
  java_bin="${CARTOUCHE_JAVA:-java}"
  java_major=0
  if command -v "$java_bin" > /dev/null 2>&1; then
    ver=$("$java_bin" -version 2>&1 | awk -F'"' '/version/ {print $2; exit}')
    if [[ $ver == 1.* ]]; then
      java_major=$(echo "$ver" | cut -d. -f2)
    elif [[ $ver =~ ^[0-9]+ ]]; then
      java_major=${BASH_REMATCH[0]}
    fi
  fi
  if [ "${java_major:-0}" -lt 17 ]; then
    msg="Cartouche requires Java 17+ to run on Linux. Install Java 17+ or set CARTOUCHE_JAVA."
    echo "error: $msg" >&2
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
      if command -v zenity > /dev/null 2>&1; then
        zenity --error --title="Cartouche" --text="$msg" 2>/dev/null || true
      elif command -v kdialog > /dev/null 2>&1; then
        kdialog --title "Cartouche" --error "$msg" 2>/dev/null || true
      fi
    fi
    exit 1
  fi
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

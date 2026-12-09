#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The Android export template Cartouche is exported with: Godot at a fixed tag, the patches of
# tools/godot/patches and the options of tools/godot/, built once and kept in
# ~/.cache/cartouche/godot/FINGERPRINT/android_source.zip. Nothing calls `build`: scripts/export_apk.sh
# only asks for `zip`, and exports with the official template when there is none.
#
# Usage: scripts/godot_template.sh fingerprint   prints the fingerprint of the sources and options
#        scripts/godot_template.sh zip           prints the cached zip's path; fails when it is not built
#        scripts/godot_template.sh build         builds it (about an hour), then prints its path
#        scripts/godot_template.sh source        checks the engine out, one commit per patch; prints its path
#        scripts/godot_template.sh export        writes that checkout's commits back as the patches
#
# Changing the engine: docs/changing-the-engine.md.
# `build` needs scons, python3, git, JAVA_HOME (JDK 17) and ANDROID_HOME holding the NDK named below.
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT_TAG=4.7.2-stable
GODOT_COMMIT=ed1daf0bf001b61586d9930840f2f1394092c079
# The NDK this tag builds with (platform/android/detect.py, get_ndk_version).
NDK_VERSION=29.0.14206865
cache="${XDG_CACHE_HOME:-$HOME/.cache}/cartouche/godot"
source="$cache/source"
patches=tools/godot/patches
# Where `source` or `export` left the checkout: anything past it is work the patches do not hold yet.
synced=refs/cartouche/synced

fail() { echo "error: $*" >&2; exit 1; }

in_source() { git -C "$source" "$@"; }

# Everything the binary depends on: a change of any of them is another template. Of a patch, only the
# changed lines count: a reworded message or another name builds the same engine.
fingerprint() {
  {
    echo "$GODOT_COMMIT $NDK_VERSION"
    sha256sum tools/godot/scons_options.txt tools/godot/cartouche.gdbuild
    awk 'FNR == 1 { changes = 0 } /^diff --git / { changes = 1 } changes && !/^index /' "$patches"/*.patch
  } | sha256sum | cut -c1-16
}

unchanged() {
  [ -z "$(in_source status --porcelain)" ] || fail "uncommitted changes in $source: commit them, or drop them"
}

# The engine at its tag with each patch as a commit, on the branch `cartouche`. Never drops work.
checkout() {
  local applied=true
  mkdir -p "$cache"
  [ -d "$source/.git" ] \
    || git clone --quiet --depth 1 --branch "$GODOT_TAG" https://github.com/godotengine/godot.git "$source"
  in_source cat-file -e "$GODOT_COMMIT^{commit}" 2> /dev/null \
    || fail "$source does not hold $GODOT_TAG: git -C $source fetch --depth 1 origin tag $GODOT_TAG"
  if in_source rev-parse --quiet --verify "$synced" > /dev/null; then
    unchanged
    [ "$(in_source rev-parse HEAD)" = "$(in_source rev-parse "$synced")" ] \
      || fail "$source holds commits $patches lacks: run export, or drop them (git reset --hard $synced)"
  fi
  # Back to the tag: the objects already compiled (ignored files) stay.
  in_source checkout --quiet --force -B cartouche "$GODOT_COMMIT"
  in_source clean --quiet -fd
  # --keep-non-patch: a subject may start with its own bracketed prefix.
  in_source -c user.name=Cartouche -c user.email=cartouche@localhost am --quiet --keep-non-patch "$PWD/$patches"/*.patch \
    || { in_source am --abort; applied=false; }
  in_source update-ref "$synced" HEAD
  $applied || fail "a patch of $patches no longer applies on $GODOT_TAG"
}

# One file per commit past the tag, the same bytes on every machine and git version.
export_patches() {
  in_source rev-parse --quiet --verify "$synced" > /dev/null 2>&1 || fail "no checkout yet: scripts/godot_template.sh source"
  unchanged
  in_source merge-base --is-ancestor "$GODOT_COMMIT" HEAD || fail "$source is not on $GODOT_TAG ($GODOT_COMMIT)"
  rm -f "$patches"/*.patch
  in_source format-patch --quiet --no-signature --zero-commit --full-index --no-numbered \
    -o "$PWD/$patches" "$GODOT_COMMIT..HEAD"
  in_source update-ref "$synced" HEAD
}

build() {
  local out="$cache/$1" bounded java_version options zip library
  command -v scons > /dev/null || fail "scons not found: python3 -m pip install --user scons"
  [ -d "${ANDROID_HOME:?ANDROID_HOME is not set}/ndk/$NDK_VERSION" ] \
    || fail "NDK $NDK_VERSION not found: sdkmanager \"ndk;$NDK_VERSION\""
  java_version=$("${JAVA_HOME:?JAVA_HOME is not set}/bin/java" -version 2>&1 | head -1)
  [[ $java_version =~ \"17[.\"] ]] || fail "JDK 17 required, JAVA_HOME points to: $java_version"
  bounded=$(command -v timeout || command -v gtimeout || true)

  checkout
  # Without Swappy the build stops (swappy=yes), and a template without it paces frames badly.
  [ -f "$source/thirdparty/swappy-frame-pacing/arm64-v8a/libswappy_static.a" ] \
    || (cd "$source" && python3 misc/scripts/install_swappy_android.py)

  mapfile -t options < <(grep -v '^#' tools/godot/scons_options.txt | grep .)
  options+=("build_profile=$PWD/tools/godot/cartouche.gdbuild" "-j$(nproc)")
  rm -f "$source/bin/android_source.zip"
  # Release first: the Gradle step of the second run packs both libraries into one zip.
  (cd "$source" && ${bounded:+"$bounded" -k 10 7200} scons "${options[@]}" target=template_release) \
    || fail "the release library did not build"
  (cd "$source" && ${bounded:+"$bounded" -k 10 7200} scons "${options[@]}" target=template_debug generate_android_binaries=yes) \
    || fail "the debug library did not build"
  zip="$source/bin/android_source.zip"
  [ -f "$zip" ] || fail "no $zip: the Gradle step failed; see ./gradlew generateGodotTemplates in $source/platform/android/java"
  for library in libs/release/godot-lib.template_release.aar libs/debug/godot-lib.template_debug.aar; do
    unzip -l "$zip" "$library" > /dev/null || fail "$zip holds no $library"
  done
  mkdir -p "$out"
  cp "$zip" "$out/android_source.zip.part"
  mv "$out/android_source.zip.part" "$out/android_source.zip"
}

case "${1:-}" in
  fingerprint) fingerprint ;;
  zip)
    zip="$cache/$(fingerprint)/android_source.zip"
    [ -f "$zip" ] || exit 1
    echo "$zip"
    ;;
  build)
    fingerprint=$(fingerprint)
    [ -f "$cache/$fingerprint/android_source.zip" ] || build "$fingerprint"
    echo "fingerprint: $fingerprint"
    echo "$cache/$fingerprint/android_source.zip"
    ;;
  source)
    checkout
    echo "$source"
    ;;
  export) export_patches ;;
  *) echo "usage: scripts/godot_template.sh fingerprint|zip|build|source|export" >&2; exit 2 ;;
esac

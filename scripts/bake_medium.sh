#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bakes a medium modelled outside the app (a .glb, see docs/preparing-a-model.md) into app/carousel/media/<id>/:
# its mesh files, its printed textures, its scene and its manifest (see scripts/bake_medium.gd). Godot runs
# headless. An <id> already there is written over.
#
# Usage: scripts/bake_medium.sh <model.glb> <id> <dvd|minidisc|cartridge> <shown scale> <triangle budget> [flush]
#   shown scale      how much larger than life the games row shows it (1.75 for a Game Boy cartridge)
#   triangle budget  the most triangles it may draw, at its count or a little over
#   flush            the label lies in the body's own surface, its edges the body's: it gets no thickness
# Needs Godot on PATH or in GODOT.
set -euo pipefail

[ $# -ge 5 ] || { sed -n '7,11p' "$0" | cut -c3- >&2; exit 2; }
model=$(realpath "$1")
shift
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
# A clean clone has no import cache yet; the import's errors show, its progress does not.
timeout 300 "$GODOT" --headless --path app --import > /dev/null
timeout 120 "$GODOT" --headless --path app -s "$PWD/scripts/godot_tool.gd" -- "$PWD/scripts/bake_medium.gd" "$model" "$@" 2>&1 \
  | grep -v '^Cartouche '
# The files written are imported, so that the app and the tests find them.
timeout 300 "$GODOT" --headless --path app --import > /dev/null

#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bakes the boxes of the server shelf (app/data/boxes.json) into app/carousel/boxes/ and their insides
# (app/data/box_insides.json) into app/carousel/boxes/insides/ (see scripts/bake_boxes.gd). Run it after a change to
# either table, then commit what it wrote.
#
# Usage: scripts/bake_boxes.sh   Needs Godot on PATH or in GODOT.
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
mkdir -p build
timeout 600 "$GODOT" --headless --path app --import > /dev/null 2>&1 || true
timeout 120 "$GODOT" --headless --path app -s "$PWD/scripts/godot_tool.gd" -- "$PWD/scripts/bake_boxes.gd" 2>&1 \
  | grep -E '^box |ERROR' | tee build/bake_boxes.log
! grep -q 'not written\|ERROR' build/bake_boxes.log
timeout 600 "$GODOT" --headless --path app --import > /dev/null 2>&1 || true

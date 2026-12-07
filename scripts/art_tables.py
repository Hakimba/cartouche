#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Whether every console that plays its games has what finding their art needs.

A console plays its games once its folder names launch steps (`launch` in its `console.tres`). The app looks for a
game's label and box only in the tables shipped under app/data, never asking a server which game a file is: a console
without them shows every game blank. Each such platform needs, in its profile (app/data/platforms/profiles.json), the
kind of scan its labels are cut from (`art`) and its ScreenScraper system; and, named after its id, its LaunchBox
extracts (`art/`, `box_art/`), its reference titles (`titles/`), its ScreenScraper texture table (`screenscraper/`),
and for a cartridge its ROM checksums (`prints/`). A platform no reference list (No-Intro, Redump) covers has no
titles, prints, texture table or box extract (a box is found by its game's reference name): it is named in
NO_REFERENCE_LIST, and its labels come from LaunchBox by title.

Usage: scripts/art_tables.py   fails, naming what is missing, when a playable console lacks any of these
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATA = ROOT / "app" / "data"
# No-Intro and Redump publish no Switch list.
NO_REFERENCE_LIST = {"switch"}


def playable():
    """The platforms of the console folders that have launch steps."""
    found = set()
    for manifest in (ROOT / "app" / "carousel" / "consoles").glob("*/console.tres"):
        text = manifest.read_text()
        platform = re.search(r'^platform = "(.*)"$', text, re.M)
        if platform and re.search(r"^launch = ", text, re.M):
            found.add(platform[1])
    return found


def missing(platform, profile):
    """What [platform] lacks among the art data it needs."""
    lacks = [f"`{field}` in its profile" for field in ("art", "screenScraperSystem") if field not in profile]
    tables = ["art"]
    if platform not in NO_REFERENCE_LIST:
        tables += ["box_art", "titles", "screenscraper"] + (["prints"] if profile.get("media") == "cartridge" else [])
    return lacks + [f"app/data/{table}/{platform}.tsv" for table in tables if not (DATA / table / f"{platform}.tsv").is_file()]


def main():
    profiles = json.loads((DATA / "platforms" / "profiles.json").read_text())
    gaps = {platform: missing(platform, profiles.get(platform, {})) for platform in sorted(playable())}
    for platform, lacks in gaps.items():
        if lacks:
            print(f"{platform}: no {', no '.join(lacks)}", file=sys.stderr)
    sys.exit(1 if any(gaps.values()) else 0)


main()

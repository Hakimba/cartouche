#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Derives app/data/art/<platform>.tsv and app/data/box_art/<platform>.tsv from the LaunchBox Games
Database dump (Metadata.zip).

One line per game: `name<TAB>alternate names<TAB>scans`, one scans field per type asked, in the order
asked. Alternate names are separated by `|`; scans, of their type (a disc's face by default, a
cartridge's front with `--type "Cart - Front"`, a box's faces with three `--type`), are `region=file`
pairs separated by `;`, the region empty when the database names none, the file relative to
https://images.launchbox-app.com/. Fan-made images are left out (their types start with `Fanart`).
The first line, `# <date>`, is the dump's date: games found in no source are looked up again once it
changes. The platform's profile says which type its art extract holds (`art`); a box extract holds
the cover, the back and the spine, in that order.

Usage: scripts/launchbox_art.py Metadata.zip "Sony Playstation 2" > app/data/art/ps2.tsv
       scripts/launchbox_art.py Metadata.zip "Nintendo Game Boy Advance" --type "Cart - Front" > app/data/art/gba.tsv
       scripts/launchbox_art.py Metadata.zip "Sony Playstation 2" --type "Box - Front" --type "Box - Back" \
           --type "Box - Spine" > app/data/box_art/ps2.tsv
The dump comes from https://gamesdb.launchbox-app.com/Metadata.zip (about 100 MB, updated daily).
"""
import argparse
import datetime
import xml.etree.ElementTree as ElementTree
import zipfile


def clean(text: str) -> str:
    return " ".join((text or "").split())


def extract(archive: str, platform: str, scan_types: list[str]) -> None:
    names: dict[str, str] = {}
    alternates: dict[str, list[str]] = {}
    scans: dict[tuple[str, str], list[str]] = {}
    with zipfile.ZipFile(archive) as dump:
        dated = datetime.date(*dump.getinfo("Metadata.xml").date_time[:3])
        with dump.open("Metadata.xml") as metadata:
            for _, element in ElementTree.iterparse(metadata):
                database_id = element.findtext("DatabaseID") or ""
                if database_id and element.tag == "Game" and element.findtext("Platform") == platform:
                    names[database_id] = clean(element.findtext("Name"))
                elif database_id and element.tag == "GameAlternateName":
                    alternates.setdefault(database_id, []).append(clean(element.findtext("AlternateName")))
                elif database_id and element.tag == "GameImage" and element.findtext("Type") in scan_types:
                    scans.setdefault((database_id, element.findtext("Type")), []).append(f"{clean(element.findtext('Region'))}={element.findtext('FileName')}")
                if element.tag in ("Game", "GameAlternateName", "GameImage"):
                    element.clear()

    print(f"# {dated.isoformat()}")
    lines = []
    for database_id, name in names.items():
        # A game without a scan stays: a title it shares with another makes that title name no game.
        if not name:
            continue
        others = sorted({a for a in alternates.get(database_id, []) if a and a != name and "|" not in a})
        typed = [";".join(sorted(scans.get((database_id, scan_type), []))) for scan_type in scan_types]
        lines.append("\t".join([name, "|".join(others), *typed]))
    print("\n".join(sorted(lines)))


if __name__ == "__main__":
    arguments = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    arguments.add_argument("archive")
    arguments.add_argument("platform", help="the platform as LaunchBox names it")
    arguments.add_argument("--type", action="append", help="a type of image, as LaunchBox names it (Disc when none); once per field")
    given = arguments.parse_args()
    extract(given.archive, given.platform, given.type or ["Disc"])

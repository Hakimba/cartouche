#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Copies the server shelf's box models into app/carousel/boxes/<family>/: each family a console of app/data/boxes.json
uses (`<family>.glb` and its note `<family>.json`) and the inside of each console's case built on it
(`inside_<console>.glb` and `.json`), from a folder of models made from real downloaded boxes; the folder's
LICENSE.txt credits the download (CREDITS below). The sleeve's sample picture is dropped from each model (the app
prints its own); each `.glb.import` is written so Godot imports it at the app's scale (10 units a metre).

Usage: scripts/import_boxes.py MODELS_DIR   then let Godot import (scripts/bake_boxes.sh does) and commit what it wrote.
"""
import json
import struct
import sys
from pathlib import Path

APP = Path(__file__).resolve().parent.parent / "app"
BOXES = APP / "carousel" / "boxes"
IMPORT = """[remap]

importer="scene"
importer_version=1
type="PackedScene"

[params]

nodes/root_scale=10.0
meshes/ensure_tangents=true
meshes/generate_lods=false
meshes/create_shadow_meshes=false
animation/import=false
gltf/naming_version=2
gltf/embedded_image_handling=1
"""


def read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    length = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + length])
    binary_at = 20 + length
    return doc, data[binary_at + 8:binary_at + 8 + struct.unpack_from("<I", data, binary_at)[0]]


def write_glb(path: Path, doc: dict, binary: bytes) -> None:
    text = json.dumps(doc, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    binary += b"\0" * (-len(binary) % 4)
    total = 12 + 8 + len(text) + 8 + len(binary)
    path.write_bytes(struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(text), 0x4E4F534A) + text
                     + struct.pack("<II", len(binary), 0x004E4942) + binary)


def without_print_picture(doc: dict, binary: bytes) -> tuple[dict, bytes]:
    """The model with its `print` material bare and every buffer view nothing uses any more gone."""
    for material in doc.get("materials", []):
        if material["name"] == "print":
            material.get("pbrMetallicRoughness", {}).pop("baseColorTexture", None)
    used_textures = sorted({info["index"] for material in doc.get("materials", []) for info in _textures(material)})
    textures = [doc["textures"][i] for i in used_textures]
    used_images = sorted({texture["source"] for texture in textures})
    for material in doc.get("materials", []):
        for info in _textures(material):
            info["index"] = used_textures.index(info["index"])
    for texture in textures:
        texture["source"] = used_images.index(texture["source"])
    images = [doc["images"][i] for i in used_images]
    for key, kept in (("textures", textures), ("images", images)):
        if kept:
            doc[key] = kept
        else:
            doc.pop(key, None)
    views = doc["bufferViews"]
    used_views = sorted({accessor["bufferView"] for accessor in doc["accessors"] if "bufferView" in accessor}
                        | {image["bufferView"] for image in images})
    packed = b""
    kept_views = []
    for i in used_views:
        view = dict(views[i])
        start = view.get("byteOffset", 0)
        packed += b"\0" * (-len(packed) % 4)
        view["byteOffset"] = len(packed)
        packed += binary[start:start + view["byteLength"]]
        kept_views.append(view)
    for accessor in doc["accessors"]:
        if "bufferView" in accessor:
            accessor["bufferView"] = used_views.index(accessor["bufferView"])
    for image in images:
        image["bufferView"] = used_views.index(image["bufferView"])
    doc["bufferViews"] = kept_views
    doc["buffers"] = [{"byteLength": len(packed)}]
    return doc, packed


def _textures(material: dict) -> list[dict]:
    pbr = material.get("pbrMetallicRoughness", {})
    found = [pbr[k] for k in ("baseColorTexture", "metallicRoughnessTexture") if k in pbr]
    return found + [material[k] for k in ("normalTexture", "occlusionTexture", "emissiveTexture") if k in material]


# The download each family is made from: its title, page and author.
CREDITS = {
    "dvd_case": ("DVD/PS2/Wii case", "https://sketchfab.com/3d-models/dvdps2wii-case-60c2e703f9764cd6885811452802b3aa",
                 "MacDrawz (https://sketchfab.com/MacDrawz)"),
    "xbox_case": ("Original Xbox Case Battlefront II",
                  "https://sketchfab.com/3d-models/original-xbox-case-battlefront-ii-d5f7df5462b44a6d8340bf27bbde3dfe",
                  "quentin.cdt (https://sketchfab.com/quentin.cdt)"),
    "gb_box": ("GAMEBOY TETRIS BOX", "https://sketchfab.com/3d-models/gameboy-tetris-box-067a53c4821047888aea55eadbafb3df",
               "Frank Rennau (https://sketchfab.com/rennau)"),
    "snes_box": ("SNES SUPER MARIO WORLD BOX",
                 "https://sketchfab.com/3d-models/snes-super-mario-world-box-18c44fb2ca494e95b62739da0c8d2a6d",
                 "Frank Rennau (https://sketchfab.com/rennau)"),
}
# A family made from another's download.
CREDITS |= {"gc_case": CREDITS["dvd_case"], "gba_box": CREDITS["gb_box"], "n64_box": CREDITS["snes_box"]}
LICENCE = """Model Information:
* title:	{title}
* source:	{source}
* author:	{author}

Model License:
* license type:	CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
* requirements:	Author must be credited. Commercial use is allowed.

Changed: cut into the parts that open as the real box does, its sleeve laid as one printed sheet, the inside of each
console's case built on its shell; the download's printed art is not kept.

This work is based on "{title}" ({source}) by {author} licensed under CC-BY-4.0 (http://creativecommons.org/licenses/by/4.0/)
"""


def note_text(value: object, depth: int = 0) -> str:
    """JSON as `json.dumps(indent=1)` writes it, but each list of numbers on one line."""
    inner = " " * (depth + 1)
    if isinstance(value, dict) and value:
        lines = (f"{inner}{json.dumps(key)}: {note_text(item, depth + 1)}" for key, item in value.items())
        return "{\n" + ",\n".join(lines) + "\n" + " " * depth + "}"
    if isinstance(value, list) and any(isinstance(item, (bool, str, list, dict)) or item is None for item in value):
        return "[\n" + ",\n".join(inner + note_text(item, depth + 1) for item in value) + "\n" + " " * depth + "]"
    return json.dumps(value)


def copy_model(source: Path, out: Path) -> None:
    doc, binary = without_print_picture(*read_glb(source.with_suffix(".glb")))
    out.parent.mkdir(parents=True, exist_ok=True)
    write_glb(out.with_suffix(".glb"), doc, binary)
    note = json.loads(source.with_suffix(".json").read_text())
    out.with_suffix(".json").write_text(note_text(note) + "\n")
    out.with_suffix(".glb.import").write_text(IMPORT)
    print(f"{out.relative_to(APP)}: {out.with_suffix('.glb').stat().st_size // 1024} KiB")


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    models = Path(sys.argv[1])
    consoles = json.loads((APP / "data" / "boxes.json").read_text())["consoles"]
    for family in sorted({console["box"] for console in consoles.values()}):
        if not (models / f"{family}.glb").exists():
            continue
        copy_model(models / family, BOXES / family / family)
        title, source, author = CREDITS[family]
        (BOXES / family / "LICENSE.txt").write_text(LICENCE.format(title=title, source=source, author=author))
        for console_id in sorted(c for c in consoles if consoles[c]["box"] == family):
            if (models / f"inside_{console_id}.glb").exists():
                copy_model(models / f"inside_{console_id}", BOXES / family / f"inside_{console_id}")


if __name__ == "__main__":
    main()

# Preparing a model

How a 3D model, downloaded or your own, becomes files the app accepts: a glb for a console, baked meshes for a
cartridge or a card. Any 3D tool does; the words below are Blender's. Registering the result is
[adding-a-console.md](adding-a-console.md) or [adding-a-medium.md](adding-a-medium.md).

## Before you start

- **Licence.** A console's glb must be CC-BY-4.0: `scripts/new_console.py` reads the credit line of the download's
  licence file (`This work is based on "…" (…) by … licensed under CC-BY-4.0 (…)`) and `scripts/check_docs.py`
  wants it in the README. For CC0, CC-BY-SA or your own work, open an issue first. Keep the download's licence
  file: its text goes beside the model.
- **Which one.** The console's base model in its base colour, never a special edition. Another colour or another
  body is a variant, a folder of its own.
- **Nothing of a game.** No game's disc, cartridge or art ships in a console's model.

## The frame

| | |
|---|---|
| Unit | metres, at the real object's size: measure it, or scale by its known width and check the other two sides |
| Axes | X to the right, Y up, Z out of the front (a medium: out of its label) |
| Origin | near the middle of the object |
| Export | glTF binary (a glb file), +Y up, transforms applied, no animation |

The app's unit is 10 cm: a glb is imported at ten units a metre, a baked mesh holds 0.01 unit a millimetre.

## A console

1. **Make it new.** The app shows consoles as out of their box:
   - one colour and one roughness per surface: scratches, dust and fingerprints out of the colour, roughness and
     normal maps, the moulded relief kept;
   - screens and lights off: dark, no emission. A light that comes on at launch is a moving part (step 4);
   - real markings kept as printed (logos, button names); placeholder text, barcodes and stickers out.
2. **Lighten it.** At most 12 000 triangles; the shipped consoles draw 2 000 to 12 000.
   - Decimate piece by piece, never the whole model at once: buttons, their lettering and glass keep their share,
     hidden insides get little or go.
   - Triangulate, then dissolve degenerate faces. `app/test/assets/console_assets_test.gd` fails on a face under a
     millionth of a square millimetre, and when fewer than 98 % of a mesh's faces turn the way its normals say:
     recalculate the normals outside.
   - One material, three PNG textures of 1024 px (colour; normal; occlusion, roughness and metal packed), as
     `app/carousel/consoles/psp/` has. Bake several materials into one atlas.
3. **Name its nodes.** Lower case, one node per piece that moves, the rest in one. The scene finds a part by its
   node's path under `Model/…` (each part's `node` in `app/carousel/consoles/gba_sp/gba_sp.tscn`).
4. **Cut the moving parts** (a lid, a tray, a flap, a button, a light), now or when its launch is made
   ([adding-a-launch-animation.md](adding-a-launch-animation.md)):
   - each a node of its own, its origin on its pivot (a hinge's axis, a button's middle), its rotation zero at
     rest;
   - a part that turns does so about one axis of its parent; one that slides, along one;
   - close what an opening shows: a tray's bay, a slot's floor. A hollow shell seen through an open lid reads as a
     hole in the picture;
   - a button stands out of the face around it by `ConsoleModel.PROUD_MM` at most.
5. **Run the scaffold and look**:

   ```sh
   scripts/new_console.py …                  # adding-a-console.md, step 2
   scripts/render_console.sh <folder>        # six views into build/renders/<folder>.png; needs a display
   scripts/export_console.sh <folder>        # build/models/<folder>.glb and .model.json, as the app reads it
   scripts/test_godot.sh res://test/carousel/consoles res://test/assets
   ```

   The last view of the render shows every part fully moved: a part that turns about the wrong point shows there.
   Read every view for torn edges, spikes and holes before sending it.

Any change to the glb, the seat or a moving part changes the console's fingerprint: its launch steps are then
checked again ([adding-a-launch-animation.md](adding-a-launch-animation.md)).

## A medium

A cartridge, a card or a disc in its shell is baked: `scripts/bake_medium.sh` turns its glb into the mesh files,
scene and manifest of `app/carousel/media/<id>/`. A plain disc needs no model
([adding-a-medium.md](adding-a-medium.md)).

What the glb must be:

| | |
|---|---|
| Frame | as above; the label faces +Z, Y to the top edge, the origin at the middle of the medium |
| Materials | one per part, each named in lower case (`shell`, `back`, `contacts`): the bake writes one mesh file and one scene node per material, in the material's colour, roughness and metal. A name used twice is refused |
| `label` | the material of the face the game's art is drawn on: one flat sheet 0.03 mm over the surface it lies on (the bake gives it 0.02 mm of thickness), or with `flush`, a face of the body itself. Its UVs are written by the bake: the art fills the sheet's bounds, its top left at the sheet's top left |
| Printed parts | a material with a colour texture (a back's printing, a logo) keeps it, at 512 px at most; such a part needs UVs of its own |
| Closed | every part but the label sheet a closed volume, its faces outwards; the parts may touch or overlap, never leave an open edge |
| Triangles | 1 000 to 5 000 for the shipped cartridges and cards |

Then:

```sh
scripts/bake_medium.sh <model>.glb <id> cartridge 1.75 5000      # adding-a-medium.md, "A baked medium"
scripts/render_console.sh <id>
scripts/test_godot.sh res://test/carousel/media res://test/assets
```

| The test says | Correct |
|---|---|
| `is open`, `turned inwards` | a part is not closed, or its faces turn inwards |
| `its label face …, its labels …` | the label sheet's width over its height is more than 2 % off the crop of the platform's `art.fronts`: the sheet, or the crop |
| `its crop …, its model's label …` | the label lies elsewhere on the front than the crop says |
| `over its budget` | the count the bake printed, in `medium.tres` |
| `no front` | a cartridge's platform has no `art.fronts` entry for it |
| `no folder`, `made, still awaited` | `AWAITING` in `app/test/assets/media_assets_test.gd` |

A scene written by the bake can be edited by hand afterwards (a shader parameter, a part's colour); a second
bake writes it again, so keep such changes few and note them in the pull request.

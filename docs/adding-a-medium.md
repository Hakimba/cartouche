# Adding a medium

A medium is the physical object a game comes on, a disc or a cartridge: one folder under `app/carousel/media/`,
named as a platform's `medium` names it in `app/data/platforms/profiles.json` (`ps2_dvd`, `snes_pal_cart`). The
games row, the labels, the properties, the insertion and every console's seat read it. Whether it is a disc or a
cartridge is its manifest's kind, never its name.

## Steps

1. **Measure the real one** with a ruler and a photo. All lengths are millimetres. A disc needs nothing more; a
   cartridge, a card or a disc in its shell is modelled in a 3D tool and baked
   ([a baked medium](#a-baked-medium)).
2. **Run the scaffold** for a disc, or for a rounded box standing in for a cartridge until its model is made
   (`scripts/new_medium.py --help` lists every option):

   ```sh
   # a disc: where its label and mirror start, its recorded area, and a band left unrecorded if it has one
   python3 scripts/new_medium.py saturn_cd disc --hub 19 --data 23,58

   # a rounded box standing in for a cartridge: width, height, depth; the label from the front's top left corner
   python3 scripts/new_medium.py <id> box --size 21,31,3.3 --label 1.5,5,18,24.5 --corner 1.5 --grip 1,2,1
   ```

   It writes the folder (manifest, dimensions, scene), the medium's pose in `app/data/media_poses.json` (copied
   from a medium of its kind, or `--pose-like`), for a cartridge its front in the `art` of each platform declaring
   it (the front's proportion and the label's crop, so a scan is cut to its label), and takes the medium off
   `AWAITING` in `app/test/assets/media_assets_test.gd`. A platform that already has `fronts` is not edited: the
   script stops and prints the front to add there by hand.
   A model made by someone else keeps its `LICENSE.txt` in the folder and gets its line in `app/data/credits.json`
   ([adding-a-console.md](adding-a-console.md#shared-files)).
3. **Look at it.** `scripts/render_console.sh <medium>` draws it from six points of view into
   `build/renders/<medium>.png` (it needs a display), to set beside photos. Adjust a value in
   `<medium>_shape.tres` or its pose ([lights-and-poses.md](lights-and-poses.md)), and look again.
4. **Check.**

   ```sh
   GODOT=$GODOT scripts/test_godot.sh res://test/carousel/media res://test/carousel/shipped_shapes_test.gd \
     res://test/carousel/consoles res://test/assets res://test/studio/games
   ```

## The files of a folder

| File | Holds |
|---|---|
| `medium.tres` | the manifest (`MediumManifest`): its kind in `media` (`dvd` for any full-size disc, a CD, a GD-ROM or a UMD; `minidisc`; or `cartridge`, as its platforms declare), its scene, its triangle budget, and for a baked medium where its title and platform are drawn (`title_area`, `platform_area`) |
| `<medium>_shape.tres` | the measured dimensions, for a disc or a box cartridge |
| `<medium>.tscn` | the scene, on the shared shaders. One part is the `Label`, drawn with `app/carousel/models/label.gdshader`, its face's UV square the label image |
| `<medium>_<part>.res` | a baked part's mesh, for a cartridge the shared shapes cannot express |

A shape's `title_area()`, `platform_area()` and `progress_ring_radius()` say where a game without a scan has its
title, its platform and its download ring drawn. A medium stands in its own frame, the one a console's seat takes.
Its root's scale is its size in the games row only: on its way into a console it takes its real size.

## Which shape

| The medium | Is made from |
|---|---|
| A disc | `DiscShape` and `DiscGeometry`: radius, hole, stacking ring, label and mirror from the hub to the rim, recorded area, and `data_gap`, a band left unrecorded (a GD-ROM's ring) |
| A cartridge, a card or a disc in its shell (every one shipped: `nes_cart`, `n64_cart`, `switch_card`, the PSP's `psp_umd`…) | baked meshes, one `<medium>_<part>.res` per part (an `ArrayMesh` with its label's UVs), made from a glb by `scripts/bake_medium.sh` ([below](#a-baked-medium)) |
| A quick stand-in for a cartridge (what `scripts/new_medium.py <id> box` starts) | `BoxCartShape` and `BoxCartGeometry`: a rounded box, the label in a recess of the front, and `grip`, ridges above it |
| A medium that looks exactly like another | the other's scene, named in its manifest, as `app/carousel/media/gbc_cart/medium.tres` does |

- There is no solid subtraction: a recess or a hole is faces laid around a hole and sunk into it (`holed` and
  `sunk` of `ShapeGeometry`). A slit too narrow to show its walls is a dark face just over the surface.
- A scene never instances a glb: the tests want every part a closed mesh file, a direct child of the scene's root.
  `scripts/bake_medium.sh` makes those from a glb.

## A baked medium

1. **Model it** as [preparing-a-model.md](preparing-a-model.md#a-medium) says: a glb at real size, one named
   material per part, the game's label in the material `label`.
2. **Bake it.** The shown scale is its size in the games row (`1.75` for a Game Boy cartridge, `2.4` for a DS
   card); the budget is its triangle count or a little over:

   ```sh
   scripts/bake_medium.sh <model>.glb <id> cartridge 1.75 5000
   ```

   It writes `app/carousel/media/<id>/`: a mesh file per material, the printed textures, the scene and the
   manifest. An `<id>` already there is written over: bake again after any change to the model.
3. **Add by hand** what the scaffold writes for a disc:

   | Where | What |
   |---|---|
   | `app/data/media_poses.json` | its pose under `media`: copy a medium of its kind, then adjust ([lights-and-poses.md](lights-and-poses.md)) |
   | `app/data/platforms/profiles.json` | for a cartridge, its front under `art.fronts` of each platform declaring it: `proportion`, the front's width over its height, and `label`, the label's `left`, `top`, `width` and `height` as fractions of the front, from its top left |
   | `AWAITING` in `app/test/assets/media_assets_test.gd` | take the medium off, if it is listed |
   | `LATER_MEDIA` in `app/test/carousel/fixtures.gd` | add it only while no platform declares it |
   | `<id>_<part>.png.import` | for a printed texture, set `mipmaps/generate=true` |
   | `LICENSE.txt`, `app/data/credits.json` | when the model is someone else's ([adding-a-console.md](adding-a-console.md#shared-files)) |

4. **Look at it and check**, as steps 3 and 4 above. `media_assets_test.gd` fails while the label face's shape is
   more than 2 % off the crop of `art.fronts`, or lies elsewhere on the front than the crop says: correct
   whichever is wrong, the model or the crop. A medium that is not a cartridge has a square label face.

## Shared files

| File | What a medium needs there | Without it |
|---|---|---|
| `app/data/media_poses.json` | its pose on the games screen (the scaffold writes one) | the PS2 disc's pose |
| `app/data/carousel/appearance.json` | by kind, only when the kind is new: its fallback medium (`kind_media`) and its insertion (`insertions`). By platform id, optional: the colour of a label without a scan (`colors`) and its band (`bands`) | `default_color`, no band |
| `app/data/studio_lights.json` | its lights on the games screen and in the properties ([lights-and-poses.md](lights-and-poses.md)) | the default lights |
| the platform's art tables, and `app/data/prints/` for a cartridge | [adding-a-platform.md](adding-a-platform.md) | no label |
| `app/data/credits.json` | its line on the Credits page, when its model is someone else's | `credits_test.gd` fails |

Without a folder, a medium shows as the one its kind falls back to (`kind_media` in
`app/data/carousel/appearance.json`). A folder with problems is traced and left out.

## What the tests hold

| Test | Holds |
|---|---|
| `app/test/carousel/media/media_folders_test.gd` | every folder: the manifest loads, its medium is declared by platforms of its kind (INV-14) or listed in `LATER_MEDIA`, it stays under its triangle budget; a folder with problems is left out |
| `app/test/assets/media_assets_test.gd` | every medium a console's platform declares has its folder or is in `AWAITING`, never both; each label face has the proportions of the labels cut for it; every model draws a label; every medium is accepted by its shape's rules and closed |
| `app/test/assets/console_assets_test.gd` | every medium comes down its console's way in at its real size, clear of the console's parts |
| `app/test/studio/games/games_layout_test.gd`, `app/test/carousel/model_geometry_test.gd` | a medium stands in the row as the others of its kind; the disc family's geometry |

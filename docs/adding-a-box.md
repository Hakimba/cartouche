# Adding a box

On the shelf of the user's RomM server, each game stands in its console's box: a keep case, a jewel case or a
card box at its real size, printed with the game's scans, opening as the real one does. A console's server games
show only once it has a box: without one its shelf never opens. Everything is in `app/data/boxes.json` (its `why`
key describes the file) and `app/carousel/boxes/`.

| The console's box | Do |
|---|---|
| is one the app has (a DVD keep case, a CD jewel case…) | [name it](#1-the-consoles-entry): one line |
| has its own size or shape | [bake one from its measurements](#2-a-box-from-measurements), then name it |
| must be the real case to the detail | [bring a model](#3-a-model-of-a-real-case), then name it |

## 1. The console's entry

One line under `consoles` of `app/data/boxes.json`, keyed by the platform's id:

```json
"ps2": {"box": "dvd_case", "shell": "#141518", "band": "#0d0e11", "ink": "#ffffff", "text": "PlayStation 2",
        "short": "PS2", "put": {"stage": [1.104, 0.0, 0.2]}}
```

| Key | Says |
|---|---|
| `box` | the box: a folder of `app/carousel/boxes/` (`dvd_case`, `gc_case`, `xbox_case`, `gb_box`, `gba_box`, `snes_box`, `n64_box`) or a key of `boxes` (`jewel_case`, `nes_box`) |
| `shell` | the plastic's colour. Leave it out for a card box: it then takes the board's colour, `card` |
| `band`, `ink`, `text` | on a game without a scan: the band across the cover, and the console's name written on it in that ink |
| `band_left` | optional: the band runs down the cover's left side, as on a PlayStation jewel case |
| `short` | the console's name on the spine |
| `put` | optional: `stage`, where the box stands while a game is put in, in world units (its largest side, then its middle's height and depth); `hand_x`, where across the medium goes down from. Start from a box of the same kind |

A case's inside (what holds the disc) is `inside_<console>.glb` in the box's folder when there is one, else the
box's own.

See it on the desktop, whose made-up server has games for every console:

```sh
$GODOT --path app -- --welcome=skip --shelf=psp
```

Enter the console (A), then hold R1 and press up (`E` and the up arrow on a keyboard): the shelf opens. A downloads
a game, then puts it in: the box comes forward and opens. Check `band`, `ink` and `short` on a box without a scan, then the
opening.

## 2. A box from measurements

For a box no folder stands for. Measure a real one, PAL, in millimetres.

1. **Its shape**, under `boxes` of `app/data/boxes.json`:

   ```json
   "jewel_case": {"kind": "jewel", "size": [142.6, 130.4, 17.4],
                  "scans": {"cover": [21.6, 5.2, 120.0, 120.0], "back": [2.8, 4.31, 137.0, 121.78]}}
   ```

   | Key | Says |
   |---|---|
   | `kind` | `case` (a keep case: a tray, its lid on the spine's side), `jewel` (a CD jewel case) or `card` (a card box, its flap at the top of the back) |
   | `size` | width, height, depth |
   | `spine` | optional, `"top"`: a landscape box, its spine along its top and bottom |
   | `scans` | optional: the part of the `cover` or the `back` its scan covers when not all of it, from the face's top left (x, y, width, height) |

2. **Its inside**, under `boxes` of `app/data/box_insides.json`, the same key: a list of parts. The file's `why` gives every shape and key; `jewel_case` (a tray, a hub, four tabs) and `nes_box` are
   the examples. A part with `"seat": true` stands round the medium the box holds.
3. **Bake**, headless, a few seconds once the project is imported:

   ```sh
   scripts/bake_boxes.sh
   ```

   It writes `app/carousel/boxes/<box>.tscn` and `app/carousel/boxes/insides/<box>.tscn`, and writes the other
   baked boxes again: `git checkout` those you did not change.
4. **Name it** in the console's entry (step 1), with `shell` for a `case` or a `jewel`, and look at it.

## 3. A model of a real case

The seven folders of `app/carousel/boxes/` are models of real cases, cut so that they open. No script of the
repository cuts one: the model comes ready, to this contract, and `scripts/import_boxes.py` copies it in.

| | |
|---|---|
| Frame | metres at real size, X right, Y up, Z out of the cover, the origin at the box's middle |
| A case's nodes | `Body` (the tray), `Lid` and `Spine`, each with its origin on its hinge |
| A card box's nodes | `Body`, `Lid` (the flap), `Tongue`, `DustA`, `DustB`, `Tray` (what slides out) and `Seat` (where the medium lies) |
| Materials | `shell` (the plastic), `print` (the sleeve: its UV square is the whole printed sheet), `inside` |
| The note, `<family>.json` | its size, its `kind` (`case` or `card`), where each face lies on the printed sheet (`print_mm`: `back`, `spine`, `cover`, `flap`, and the `sheet`'s size), its hinges and how far it opens; for a card box, how its tray slides and its tongue and dust flaps turn. Copy `app/carousel/boxes/dvd_case/dvd_case.json` or `app/carousel/boxes/gb_box/gb_box.json` and change each value |
| A case's inside, `inside_<console>.glb` | nodes `Tray`, `LidParts` and `Seat`, all three, in the material `shell`; its note as `app/carousel/boxes/dvd_case/inside_ps2.json` |

Then:

1. Add the download's title, page and author to `CREDITS` in `scripts/import_boxes.py`, and the console's entry
   (step 1) naming the family.
2. `scripts/import_boxes.py <folder holding the glb and its note>`, then `scripts/bake_boxes.sh` for Godot to
   import it. The script writes the folder's `LICENSE.txt`.
3. Add its line to `app/data/credits.json` (`credits_test.gd`) and its credit line, as the `LICENSE.txt` gives it,
   to the README's list of boxes (`scripts/check_docs.py`).

## The faces' scans

A box is printed from `app/data/box_art/<platform>.tsv`, then from ScreenScraper's table
([adding-a-platform.md](adding-a-platform.md#4-art)). Without them every box shows its band and the game's title.

## Check

```sh
scripts/test_godot.sh res://test/carousel/server res://test/screens/at_rest_test.gd
```

No test goes through every console's box: add a case for yours to `app/test/carousel/server/box_place_test.gd`,
beside the PS2's and the Nintendo 64's. Then take the README's sentence saying the console's shelf is not covered
out of its Consoles section.

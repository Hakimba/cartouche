# Lights, poses and design values

How a console or a medium is lit, how it stands on each screen, and the values the screens are drawn with. All of
it is data: JSON files under `app/data/`, and one generated script.

| I want to change… | File |
|---|---|
| a console's or a medium's lights | [`app/data/studio_lights.json`](#lights) |
| a console's pose on the consoles screen | `pose_degrees` of its scene ([adding-a-console.md](adding-a-console.md#the-seat-the-way-in-and-the-pose)) |
| a console's pose on the plinth of the forms | [`app/data/turntable.json`](#a-consoles-pose-on-the-plinth) |
| a medium's pose on the games screen | [`app/data/media_poses.json`](#a-mediums-pose-on-the-games-screen) |
| how a kind of medium goes into its console, a label's colour or band, the consoles' tilt and sway | [`app/data/carousel/appearance.json`](#insertions-label-colours-and-the-consoles-sway) |
| which screen shapes lay out alike | [`app/data/screen_formats.json`](#screen-shapes) |
| a colour, a size, a timing of the design | [`app/studio/studio_tokens.gd`](#design-values) |

## Seeing a change

Two ways, on a desktop:

- **Edit and start again.** Change the file, then start the app on the screen that shows it:

  ```sh
  $GODOT --path app -- --welcome=skip --shelf=ps2                       # the consoles screen, on that console
  $GODOT --path app -- --welcome=skip --demo-games=8 --demo-shelf=gba   # A opens its games
  ```

  `--coming-consoles` shows the consoles without launch steps too, `--art-refused` leaves every game without a
  picture, `--backdrop=dark` starts on another background, and Godot's `--resolution 1920x1080`, before the `--`,
  gives another screen shape. All arguments: [README.md](README.md#diagnostics-and-debug-arguments).
- **Live.** Start the app with `--bridge`, then send the file as it is on disk, or try one value before writing
  it ([debug-bridge.md](debug-bridge.md)):

  ```sh
  $GODOT --path app -- --welcome=skip --shelf=ps2 --bridge &
  scripts/bridge.py reload:app/data/studio_lights.json shot:lit
  scripts/bridge.py '{"cmd":"tune","target":"light","index":0,"values":{"energy":1.4}}' shot:brighter
  ```

  A tuned value stays in memory until the scene loads again: write the one you keep in the file.

`studio_lights.json`, `turntable.json` and `studio_tokens.gd` are written from the design's source, which is not in
this repository. A pull request changes them by hand; say which entries it changes, so the maintainers carry them
into that source: an entry they do not carry is lost the next time the files are written.

## Lights

`app/data/studio_lights.json`, read by `StudioLights` (`app/studio/views/studio_lights.gd`):

| Key | Holds |
|---|---|
| `today` | the default rig |
| `lights` | by model, then by screen, a rig. A model is the name of a console's folder under `app/carousel/consoles/` (the Game Boy is `gb`; screens `consoles`, `plinth`) or of a medium's under `app/carousel/media/` (`games`, `properties`) |
| `blank` | the same for a game without a picture: by medium, then `games` or `properties` |

A rig is `room`, the ambient light's energy, and `sources`. Every key of a source is required but `on`:

| Key of a source | Holds |
|---|---|
| `kind` | `sun`, `lamp` (shines all round from `position`) or `spot` (a cone from `position` to `target`) |
| `position`, `target` | world units from the centre of the model's box. A sun's rays go along `target`; its `position` is not used |
| `energy`, `colour` | its strength (0 switches it off), and red, green, blue from 0 to 1 |
| `range` | how far a lamp or a spot reaches, in world units |
| `angle`, `softness` | a spot's cone in degrees, and how softly it ends |
| `shadow` | whether it casts shadows |
| `on` | games screen only: `chosen` lights the game in the middle, `sides` its neighbours; left out, both |

```json
"ps2_slim": {"consoles": {"room": 0.55, "sources": [
	{"kind": "sun", "position": [0.643, 0.5, 0.5801], "target": [-0.643, -0.5, -0.5801], "energy": 1, "colour": [1, 1, 1], "range": 5, "angle": 45, "softness": 1, "shadow": false}]}}
```

Without a rig of its own:

| Screen | Is lit by |
|---|---|
| `consoles` | the Sun and the room of `app/carousel/carousel.tscn` |
| `plinth`, `games`, `properties` | `today` |
| a game without a picture (`blank`) | `today`, never the medium's rig in `lights` |

- The properties card mixes a medium's `properties` rig with its `games` one as it opens.
- The bridge's `state` names the rig shown (`rig`: its model, its screen, whether `blank`). `tune` with the target
  `light` takes a source by its `index` in `sources`, `room` the ambient energy.
- No test reads the file's shape: a source without a required key stops the screen that builds it, so look at
  each screen changed.
- A console's `plinth` rig, or `today`, changes its [plinth picture](#plinth-pictures).

## A console's pose on the plinth

The **Add a console** and Edit forms show each console on a plinth. `app/data/turntable.json` gives its start
there, under `consoles`, by folder. Every key is optional; a console left out stands as its model is drawn.

| Key | Holds | Left out |
|---|---|---|
| `pitch`, `yaw`, `roll` | degrees: leaned forward or back, turned about the vertical, rolled sideways | 0 |
| `position` | world units, after the model is fitted to the plinth | `[0, 0, 0]` |
| `size` | a factor on that fit | 1 |

```json
"ps2_slim": {"yaw": 43.6, "roll": 1.3}
```

The forms show a picture, not the model: an edit shows only once the [pictures are drawn again](#plinth-pictures).
To try a pose first, open a chooser of the form through the bridge and tune it there. The first `tune` puts the
live model in the picture's place; `rotation` is pitch, yaw and roll:

```sh
scripts/bridge.py '{"cmd":"go","route":[{"press":"open_properties"},{"wait":150},{"press":"ui_up"},{"wait":40},{"press":"ui_accept"},{"wait":150}]}'
scripts/bridge.py '{"cmd":"tune","target":"turntable","values":{"rotation":[0,120,0]}}' shot:turned
```

### Plinth pictures

`plinth.png` and `plinth_2x.png` of each console's folder are drawn by the app itself:

```sh
scripts/bake_plinths.sh          # needs a display; draws every console, then writes scripts/plinths.json
python3 scripts/plinths.py check # what scripts/build.sh runs
```

`scripts/plinths.json` records, per console, a hash of what its picture is drawn from: the files at the top of
its folder (`launch.json` and `LICENSE.txt` included), its entry in `turntable.json`, and its `plinth` rig or
`today`. `check` fails when one changed without the pictures. Commit the pictures of the consoles changed with
`scripts/plinths.json`, and leave the others' out. `app/test/studio/views/plinth_test.gd` checks each picture is
there at its size.

## A medium's pose on the games screen

`app/data/media_poses.json`, under `media`, by medium folder; read by `GamesLayout`
(`app/studio/games/games_layout.gd`). The three keys are required. A medium left out takes the pose of `ps2_dvd`.

| Key | Holds |
|---|---|
| `position` | where the chosen game stands, in world units of its place's own view |
| `rotation` | degrees about X, Y and Z |
| `scale` | its size; its neighbours are a fixed share of it |

```json
"gba_cart": {"position": [0.028, 0.163, -0.015], "rotation": [-12.1, 18.5, 0], "scale": 0.85}
```

`scripts/new_medium.py` writes a pose copied from a medium of the same kind. Live, the layouts are made again when
the scene loads, so send the file, then a route:

```sh
scripts/bridge.py reload:app/data/media_poses.json '{"cmd":"go","route":[{"press":"ui_accept"},{"wait":150}]}' shot:games
```

`app/test/studio/games/games_layout_test.gd` holds that a medium stands in the row as the others of its kind.

## Insertions, label colours and the consoles' sway

`app/data/carousel/appearance.json`, read by `Appearance` (`app/carousel/appearance.gd`) each time the carousel
loads:

| Key | Holds |
|---|---|
| `kind_media` | by kind of medium (`dvd`, `minidisc`, `cartridge`), the medium folder drawn for a medium without a folder of its own. Every kind needs one |
| `colors`, `default_color` | by platform id, the colour of a label without a picture; the default for the others |
| `bands` | by platform id, optional: the band along such a label, its `color` and its `text` |
| `pose` | the consoles' row: `tilt_degrees`, `turn_degrees`, and `sway_period_s` (0.5 at least) |
| `insertions` | by kind of medium, how a game is taken out of the row and seated where no console's launch animation plays (`ConsoleSequence.can_launch`) |

An insertion's keys are all optional (`Insertion`, `app/carousel/launch/insertion.gd`). Times are seconds,
distances world units along the drive's axis; a key it does not know is reported in the output.

| Key | Holds | Left out |
|---|---|---|
| `tilt_degrees` | how the medium leans as it comes | 18 |
| `face_s` | the time it takes to face the drive | 0.25 |
| `grab_s`, `grab_distance` | the time and the distance it is taken out of the row | 0.3, 0.45 |
| `seat_s`, `seat_depth` | the time and the distance it goes down to its seat | 0.28, 0.5 |
| `bounce`, `bounce_s` | its rebound on the seat | 0.03, 0.08 |
| `spindle`, `spin_up_s`, `turns_per_s` | whether it spins once seated, how long it takes to reach how many turns a second | `true`, 0.7, 15 |
| `black_after_s`, `black_s` | the wait before the black grows, and the time it takes to cover the screen | 0.35, 0.35 |
| `sounds` | a list of `name`, `delay_s`, `from_s`, `volume_db` | none |

```json
"cartridge": {"face_s": 0.25, "grab_s": 0.25, "grab_distance": 0.3, "seat_s": 0.25, "seat_depth": 0.6, "bounce": 0.02, "bounce_s": 0.06, "tilt_degrees": 0, "spindle": false, "black_after_s": 0.15, "black_s": 0.35, "sounds": []}
```

A console's own launch animation, or its placeholder, plays in its place wherever the console is shown
([adding-a-console.md](adding-a-console.md#launch-steps)). `--launch=rehearse` plays a launch and starts no
emulator. Tests: `app/test/carousel/media/media_folders_test.gd` (every medium's kind has its insertion),
`app/test/carousel/launch/insertion_test.gd` (a game ends on its seat, facing the drive; a wrong value is reported
and its default kept).

## Screen shapes

`app/data/screen_formats.json` lists the families of screen shapes under `formats`, read by `ScreenLayout`
(`app/studio/screen_layout.gd`). A screen belongs to the first family, narrowest first, whose `up_to` its width
for 1 of height does not pass; the last family has no `up_to`.

| Key | Holds | Left out |
|---|---|---|
| `name` | the family's name | required |
| `up_to` | the widest shape of the family, width for 1 of height | no limit |
| `shelf_level` | whether the games past the chosen one's neighbours stand level, so a wider screen shows more of them | `false` |

```json
{"name": "16:9", "up_to": 1.95, "shelf_level": true}
```

`app/test/studio/screen_layout_test.gd` names the family of each real screen: a family added or renamed changes
it. How a screen is laid out on every shape: [adding-a-screen.md](adding-a-screen.md).

## Design values

`app/studio/studio_tokens.gd` (`StudioTokens`) holds every colour, size, text style and timing of the design, in
pixels of a 1280×960 frame. It is generated from the design's source, which is not in this repository, and
`app/test/studio/tokens_test.gd` fails on a hand edit: the file carries the hash of its own text.

To try a value:

1. Edit it in the file.
2. Put the file's hash in its `const SHA256` line, so the test passes:

   ```sh
   grep -v '^const SHA256 := ' app/studio/studio_tokens.gd | sha256sum
   ```

3. In the pull request, name each token changed and its value: the maintainers carry it into the design's source
   and generate the file again. A value they do not carry is lost at the next generation.

A timing or a curve of a transition can be tried without editing anything. Those `StudioTokens.LIVE` lists
(`ARRIVE_S`, every `TR_…` value) change live, until the app starts again:

```sh
scripts/bridge.py '{"cmd":"tune","target":"motion","values":{"TR_FORM_OPEN_S":0.6,"TR_FORM_OPEN_S_CURVE":4}}'
```

A name ending in S is seconds, in PX pixels, in CURVE the index of an easing in `Motion.Easing`
(`app/studio/motion.gd`), from 0, `LINEAR`.

A console's gel, the colour of its screens, is `StudioTokens.GEL`: a console without one fails `tokens_test.gd`
([adding-a-console.md](adding-a-console.md#shared-files)). A background is a scheme of `StudioTokens.SCHEMES`
([adding-a-background.md](adding-a-background.md)).

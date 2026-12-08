# Adding a launch animation

A console's launch animation is the file `launch.json` of its folder: the console comes forward and opens, the
game leaves the row, goes into it, and the screen turns black as the emulator starts. A console without the file
plays a placeholder made from its parts' roles, and stays coming soon
([adding-a-console.md](adding-a-console.md#launch-steps)). Writing the file needs no tool but a text editor and the
app on a desktop.

The console's moving parts must be declared first ([adding-a-console.md](adding-a-console.md#moving-parts)): the
steps move them by their `property`.

## The file

```json
{"model_hash": "936285e6…", "choice": 2, "steps": [{"hold": 0.5, "console": {"py": -0.77, "scale": 0.67}}, …]}
```

| Key | Holds |
|---|---|
| `model_hash` | the fingerprint of the model the steps were written for ([below](#the-fingerprint)) |
| `choice` | the index of the step at which the game is chosen: the games screen at rest |
| `steps` | the states the scene goes through, in order |

The steps up to `choice` play as the user goes into the console, and backwards on the way out. The steps after it
play when a game is launched. The first step is the consoles screen at rest.

Each step is a whole state of the scene. It is reached from the previous one in `dur` seconds along its `ease`
(`linear`, `in`, `out`, `inOut`, the default, or `outBack`, which overshoots and comes back), then held `hold`
seconds. Its values are grouped by what they move; a value left out takes its default, so a step that only
closes a lid must still say where the console and the game are. Distances are centimetres, angles degrees.

| Group | Key | Moves | Default |
|---|---|---|---|
| `console` | `px`, `py`, `pz` | the console's place: X to the right, Y up, Z towards the camera, which stands at `(0, 1, 37)` and looks along −Z | 0 |
| | `rx`, `ry`, `rz` | its turn | 0 |
| | `scale` | its size | 1 |
| | `pose` | how much of its own pose it takes (`pose_degrees` of its scene), from 0 to 1 | 1 |
| | `sway`, `bob` | how far it sways (degrees) and floats (centimetres) | the consoles screen's |
| `parts` | a part's `property` | the part, in its own unit (`lid_degrees`, `power_mm`, `light_energy`) | its `rest` |
| `disc` | `visible` | the chosen game, from 0 (hidden) to 1 | 1 |
| | `inRow` | 1 in the games row, 0 over the console's seat | 1 |
| | `lift` | how far from the seat it is along the console's way in; 0 is seated | 0 |
| | `dx`, `dy` | moved across the way in | 0 |
| | `rx`, `ry` | tilted | 0 |
| | `spin` | turns a second | 0 |
| `row` | `show` | the other games of the row, from 0 to 1 | 1 |
| | `x`, `y`, `z`, `scale`, `pose` | the row's place, size, and how much of the games' pose it takes | 0, 0, 0, 1, 1 |
| `look` | `blur`, `opacity`, `sat` | the consoles behind the games: blurred over that many pixels of a 1280 wide screen, their opacity, their colours' saturation | 0, 1, 1 |
| `ui` | `bar`, `pill`, `tabs`, `art` | the top bar, the console's name, the bottom row and the art bar, from 0 to 1 | 1; `art` follows `pill` |
| `fx` | `black` | the black growing from the seat, from 0 to 1 | 0 |
| | `fade` | the whole screen darkened, from 0 to 1 | 0 |

`LaunchAnimation` (`app/carousel/consoles/launch_animation.gd`) reads the file; its `_value` holds this table.

## Writing the steps

1. **Copy the closest console's file** as a start: `app/carousel/consoles/gb/launch.json` for a handheld taking a
   cartridge in its back, `app/carousel/consoles/snes/launch.json` for a cartridge through flaps on top,
   `app/carousel/consoles/psx/launch.json` for a disc under a lid, `app/carousel/consoles/xbox/launch.json` for a
   tray. Replace its `parts` by your console's properties.
2. **Keep the shape every console has:**

   | Step | State |
   |---|---|
   | first | the consoles screen: the console standing still (`sway` and `bob` 0), `disc.visible` 0, `row.show` 0, `ui.pill` and `ui.tabs` 0 |
   | up to `choice` | the console comes forward, is pressed and opens; at `choice` the games show over it (`row.show` 1, `disc.visible` 1), the consoles blurred behind (`look`) |
   | after `choice` | the game leaves the row (`disc.inRow` 0, `row.show` 0, the `ui` at 0), comes over the seat with a `lift`, goes down to `lift` 0, the console closes and comes on |
   | last | `fx.black` or `fx.fade` at 1 |

3. **Play it.** A console still coming soon shows with `--coming-consoles`; `--launch=rehearse` plays a launch
   without starting an emulator. Go into the console and choose a game:

   ```sh
   $GODOT --path app -- --welcome=skip --shelf=<platform> --coming-consoles --launch=rehearse
   ```

4. **Look at one moment.** With the app started as above plus `--bridge`, `scripts/bridge.py`
   ([debug-bridge.md](debug-bridge.md)) holds the launch at a time and takes its picture. It reads the file each
   time: change a step, run it again.

   ```sh
   scripts/bridge.py launch:<folder>:1.2 shot:at-1.2     # the file's steps held at 1.2 s, then at-1.2.png
   scripts/bridge.py launch:stop
   ```

   Its answer gives the animation's `length` and its moments, in seconds: `games` (the chosen step reached),
   `launch` (its hold over), `seated` (the game first on the seat), `black` (the screen first all black).
5. **Check each frame of the way in:** the game never goes through a part (open the lid before it comes down,
   close it after), it ends seated (`inRow` 0, `lift` 0) before the black, and the console never leaves the
   screen.

## The fingerprint

`model_hash` ties the steps to the model they were written for: the seat, each moving part's property, role,
`rest` and `open`, and the bytes of the files drawn (`ConsoleModel.fingerprint()`). Any change to those makes
the steps stale: look at them again on the changed model, then write its hash.

```sh
scripts/export_console.sh <folder>        # writes build/models/<folder>.model.json: its "hash" is the fingerprint
```

The bridge's answer to `launch:` gives it too, as `model_hash`.

`scripts/launch_steps.py` writes a `launch.json` from steps kept in another JSON file (its header gives the format),
refusing a stale hash; steps written by hand in `launch.json` need none of it.

## Finish

1. Set `launch = "res://carousel/consoles/<folder>/launch.json"` in the folder's `console.tres`. The console is
   then playable, which asks for more than the animation
   ([adding-a-console.md](adding-a-console.md#launch-steps)).
2. Draw its plinth pictures again: `scripts/bake_plinths.sh` (any change in a console's folder makes them stale).
3. Check:

   ```sh
   scripts/test_godot.sh res://test/carousel/consoles res://test/carousel/launch res://test/assets
   ```

| Test | Holds |
|---|---|
| `app/test/carousel/consoles/console_folders_test.gd` | the steps move only parts the console has; `model_hash` is the model's fingerprint; the console stands still on the first step |
| `app/test/carousel/consoles/launch_animation_test.gd` | each step is reached exactly and held; the black comes after the launch and before the end |
| `app/test/assets/console_assets_test.gd` | every medium of the platform comes down the way in clear of the console's parts |
| `app/test/carousel/launch/game_launch_test.gd` | whatever a launch comes to, the carousel shows again as it was (INV-21) |

A model, a light or a material drawn for the first time during the launch adds pipelines to record
([the engine template](README.md#the-engine-template)).

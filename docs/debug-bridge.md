# The debug bridge

A remote control for debugging and automation. A tool drives a running debug build over a WebSocket: it takes
pictures, presses buttons, and changes lights, poses, launch steps and timings live. It lives in
`app/dev/bridge/`; nothing in the app depends on it, and a release build holds none of it and starts none (INV-24,
`app/test/dev/bridge/bridge_security_test.gd`).

## Driving the app

`scripts/bridge.py` is that tool: Python's standard library alone. Start a debug build with `--bridge`, then send
it commands, each a shorthand or a JSON message; every answer is printed as one JSON line:

```sh
$GODOT --path app -- --welcome=skip --shelf=ps2 --bridge &

scripts/bridge.py state                                              # the screen, the console, the rig shown
scripts/bridge.py press:ui_accept sleep:1500 shot:games              # into the games, then games.png
scripts/bridge.py reload:app/data/studio_lights.json shot:lit        # the lights file as it is on disk
scripts/bridge.py '{"cmd":"tune","target":"room","values":{"energy":0.3}}'
scripts/bridge.py launch:ps2_slim:1.2 shot:launch launch:stop        # its launch.json held at 1.2 s
```

| Shorthand | Sends |
|---|---|
| `state`, `snapshot`, `pause`, `resume` | that command |
| `shot` or `shot:NAME` | `shot`, and saves the picture under that name, as a PNG, in the `--out` folder (the current one by default) |
| `press:ACTION` | an InputMap action pressed and let go (`ui_accept`, `screen_back`, `carousel_right`, `open_properties`, `open_settings`…; all of them in `app/project.godot`) |
| `hold:ACTION`, `release:ACTION` | the action held, then let go |
| `sleep:MS` | nothing: waits, the app's animations playing meanwhile |
| `pick:X,Y` | `pick` at that point of the screen |
| `reload:FILE` | `reload` of one data file of `app/`, or several between commas, with `replay` off |
| `launch:FOLDER:T`, `launch:stop` | `tune` of the launch with that console's `launch.json`, held at T seconds; its end |

`--port P` reaches a build started with `--bridge-port=P`, `--timeout S` waits longer for an answer. It exits 0
when every answer is `ok`, 1 otherwise, 2 when no app connected.

## How it works

- **Connecting.** The app is the WebSocket client. Started with `--bridge` it dials `ws://127.0.0.1:5201`, and
  again every two seconds while nothing answers; the tool listens there. `--bridge-port=<n>` picks another port,
  so several builds run side by side, each with its own packs folder under `user://dev/`. On a device,
  `adb reverse tcp:5201 tcp:5201` forwards the address to your computer.
- **Protocol.** The first message, `hello`, carries the OS, the screen size and `protocol` (`PROTOCOL` in
  `app/dev/bridge/bridge.gd`), raised whenever a command or an answer changes shape.
- **Messages.** A request is a JSON object with `id`, `cmd` and the command's arguments; the answer keeps `id` and
  `cmd`, with `ok`, and an `error` when it is false. Commands run in order (`app/dev/bridge/commands.gd`).
- **Privates.** The bridge may read private members of the app's classes. It is the one exception to the rule, and
  holds only because the bridge is debug-only.
- **Nothing is written.** Every change stays in memory, and is gone when the scene loads again or the app
  restarts: write the value you keep in its file. The bridge never writes the user's library, settings or labels;
  it writes only its own packs, under `user://dev/`.
- **A picture needs a display.** A `--headless` run answers `shot` with "renderer has no picture".

## Commands

| Command | What it does |
|---|---|
| `state` | the route, screen, focus, selected console and game, frame timing, the video memory the engine holds (`video_mb`), pause state, the lights shown (`rig`: their model, their screen, whether for a game without a picture); on the carousel, what it shows (below) |
| `shot {format, quality, hide}` | a picture of the screen: `size`, `w` and `h`, followed by one binary message, a PNG, or a JPEG with `format: "jpg"` (`quality` 0 to 1). `hide: "model"` leaves the shown model out |
| `go {route}` | reloads the scene and plays the route's steps (below). Fails if the scene does not settle |
| `step {frames}` | while paused, advances processes, animation players and tweens one frame of 1/60 s at a time, 3600 at most |
| `pause`, `resume` | hold or release the tree, engine time and viewport input |
| `lifecycle {event, arrive}` | desktop only: `event` `pause` or `resume` sends the notification Android sends as the app is put aside or brought back. `arrive` (`gba:2`, as `--new-games`) has the next re-read of those consoles bring games. Answers `reading` |
| `scrub {t}` | samples the selected console's launch animation at a time, in seconds, and holds it |
| `reload {files, replay}` | shows changed data files without restarting (below) |
| `restart {files}` | prepares files read only at start for the next start; the tool restarts the process. An empty list goes back to the app's own files |
| `tune {target, …}` | changes a value live (below) |
| `pick {x, y}` | the visible controls under a point, topmost first, and the console or medium under it; `pick {all: true}` lists every control |
| `sound {data, format, gain_db}` | plays base64 `wav` or `ogg` bytes once |
| `sounds {map}` | plays sounds as the app's input actions and screens happen |
| `snapshot` | the plugin's library and settings answers, the consoles' chosen models, each shelf's letters and regions, and the language |
| `window {size}` | desktop: the window takes the shape of a `[width, height]` screen |

On the carousel, `state` also tells what shows of the parts each screen owns, by `app/dev/screen_agreement.gd`,
the rule the INV-20 walk asserts each time it settles:

| Field | Holds |
|---|---|
| `parts` | `still` (no screen in front, no move, launch or toss under way), `consoles` (`front` or `behind`), `consoles_behind_drawn`, whether `rail`, `console_title`, `games_logo`, `title_pill` and `games_hints` show, and `ribbon_open` |
| `disagreement` | what shows that the screen does not have, once still: empty when they agree |
| `badges` | the new games each console's rail tile announces, in the ring's order |
| `new_games` | `reading` (folders read again) and `waiting` (a library read again, not shown yet) |

### A route

`go` reloads the scene, then plays `route`, a list of steps. The route is kept: a `reload` plays it again, so the
app comes back to the screen being worked on.

```json
{"cmd": "go", "route": [{"press": "ui_accept"}, {"wait": 150}, {"press": "open_properties"}]}
```

| Key of a step | Does |
|---|---|
| `press` | presses and lets go of an InputMap action |
| `push`, `release` | holds an action, lets go of it. `keep: true` on a last `push` leaves it held |
| `wait` | waits that many times 0.02 s of the app's time before the next step, 80 when left out, 36000 at most |
| `hold` | `true` on the last step: pauses on the first frame of what it started; `step` then plays on |
| `library` | `"adding"` answers from `app/dev/bridge/route_fixture.gd` instead of the demo library: two consoles, then the form adding a PS2 and placing it. `"full"` is the demo library |
| `locale` | `"fr"` or `"en"`: the language the route plays in |

A route plays eight times faster than it was written, and at its own speed while an action is held.

### reload and restart

```json
{"cmd": "reload", "replay": false, "files": [{"path": "res://data/studio_lights.json", "data": "<the file, in base64>"}]}
```

- `path` is the file's `res://` path, each once; `data` its whole content in base64.
- The app reads the file in place of its own, forgets what it had cached of it (`CACHE_FILES` in `commands.gd`:
  the lights, the plinths' poses, the media's poses, the screen formats), then plays the route again.
- `replay: false` plays no route. Lights are then built again where they stand; a pose or a format shows after the
  next `go`.
- Refused: a script; and, by `reload`, a font and the files read once at start (`START_FILES` in `commands.gd`:
  the platforms, titles, prints and art tables, the scan's and the launch's data). `restart` takes those, never a
  script.
- Answers `ms`, the time it took.

### tune

`{"cmd": "tune", "target": …, "values": {…}}`. The model and the lights tuned are those shown: the console on a
visible plinth, else the game in the middle of the games row or on the properties card, else the selected console.

| `target` | `values` | Changes |
|---|---|---|
| `light`, with `index` beside `target` | `position`, `target`, `colour` (three numbers each), `energy`, `range`, `angle`, `softness`, `shadow` | one light of the rig shown, by its place in the rig's `sources`, in the units of `app/data/studio_lights.json`. Its `kind` and `on` are the file's |
| `room` | `energy` | the rig's ambient light |
| `pose` | `position`, `rotation`, `scale` (three numbers each); empty, it only reads | the shown model's node itself: `rotation` in radians, not the degrees of the pose files. Answers `pose`, the model's `rect` on screen and `space`, the camera's matrices |
| `turntable` | `rotation` (pitch, yaw, roll in degrees), `position`, `size` | a console on a visible plinth, as `app/data/turntable.json` spells it. The first one puts the live model in the picture's place; empty, it shows the file as last reloaded |
| `launch` | `console` (a folder), `steps`, `choice`, `t` (seconds); or `stop: true` | pauses the carousel in a launch of those steps, at that time, the steps in no file. Answers `length`, `moments`, the console's `model_hash` and `parts`; with `handles: true`, where each thing stands on screen. `resume` plays on from there |
| `motion` | names of `StudioTokens.LIVE` and their values | a transition's timing (seconds), distance (pixels) or curve (an index of `Motion.Easing`), until the app starts again |
| `control`, with `path` beside `target` | `position`, `size` (two numbers), `rotation`, `corner_radius`, `font_size`, `colour`, `text_colour`, `border_colour` (four numbers), `text`; or `reset: true` | one Control, by its node path as `pick` gives it |
| `controls` | by path, the values of `control` | several Controls, all checked first |
| `speed` | `value` beside `target`, above 0, 20 at most | the engine's speed. `go` replaces it; `resume` gives back the one from before `pause` |
| `input` | `action`, `pressed` | holds or lets go of an InputMap action |

```json
{"cmd": "tune", "target": "light", "index": 0, "values": {"energy": 1.4, "colour": [1, 0.95, 0.9]}}
{"cmd": "tune", "target": "turntable", "values": {"rotation": [0, 120, 0]}}
{"cmd": "tune", "target": "motion", "values": {"TR_FORM_OPEN_S": 0.6}}
{"cmd": "tune", "target": "speed", "value": 0.25}
```

What each data file holds, and how to finish a change of lights or poses: [lights-and-poses.md](lights-and-poses.md).

## A device's data on the desktop

`--snapshot=<directory>` makes `DesktopPlugin` read `snapshot.json` from that directory: a device's library,
settings and models as the `snapshot` command wrote them, with label images under the directory's files/art
folder. Changes stay in memory; the snapshot is never written. One not in that shape is refused with a `snapshot:`
trace.

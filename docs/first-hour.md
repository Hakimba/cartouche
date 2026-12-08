# Your first hour

From a clone to a first change seen in the app. Running the app and the GDScript tests needs Godot only; the
Android SDK and JDK 17 are for `scripts/build.sh`, the Kotlin tests and the APK
([CONTRIBUTING.md](../CONTRIBUTING.md#build-and-check)).

## Run the app

```sh
export GODOT=/path/to/godot                 # Godot 4.7.2
$GODOT --path app -- --welcome=skip         # the first run imports the project: a few minutes
```

On a desktop the app answers from a made-up library (`app/dev/demo/desktop.json`, written by a Kotlin test, never by
hand) and a made-up RomM server (`app/dev/demo/server.json`). Every screen and animation plays; a launch plays to
its end, then fails, as there is no emulator. Everything after `--` is a
[debug argument](README.md#diagnostics-and-debug-arguments). The ones to know first:

| Argument | Use |
|---|---|
| `--welcome=skip` | no title screen |
| `--shelf=gba` | starts on that console |
| `--demo-games=200 --demo-shelf=ps2` | a library of that size, all on one console |
| `--launch=rehearse` | A on a game plays the launch, then the carousel comes back |
| `--coming-consoles` | the consoles shown greyed count as ready |
| `--backdrop=dark` | another background |

Godot's own `--resolution 1920x1080`, before `--`, gives the window another shape.

What you change in the app (a console's model, your made-up settings) is kept in Godot's user folder for the project
named Cartouche (under `~/.local/share/godot` on Linux). To start as a fresh install, or to keep
two runs apart, give a run its own: `XDG_DATA_HOME=$PWD/build/run-data $GODOT --path app`.

## The pad on a keyboard

Every press is an InputMap action of `app/project.godot`, with a key beside its pad button. The mouse is a finger.

| Pad | Key | Does |
|---|---|---|
| D-pad, left stick | arrows | move |
| A | Enter, Space | confirm, go into a console, launch a game |
| B | Backspace | back |
| X | X | properties of the console or game; on the ring, edit |
| Y | Y | settings |
| L1, R1 | Q, E | the letter before and after in the games; zoom in a close-up; R1 held with up, the server's shelf |
| L2, R2 | Z, C | the games of the console before and after |
| right stick | I, J, K, L | turn the console or the game |
| R3 | O | bring the game or the box close |
| Start | S | validate a form |

## The Godot editor

`$GODOT -e --path app` opens the project. Nothing has to be enabled. The traps:

| Trap | Do |
|---|---|
| Run (F5) passes no debug argument: the title screen waits for a press | press A, or run from a terminal |
| Saving a scene can rewrite the scene's file and its uid file | `git diff` before you commit; keep only what you meant |
| Enabling an addon or setting run arguments edits `app/project.godot` | never commit that |
| Exporting from the editor edits `app/export_presets.cfg` | export with `scripts/export_apk.sh`; `git checkout app/export_presets.cfg` |
| The Gradle template and the GdUnit4 addon appear under `app/` (its android folder, and gdUnit4 in `app/addons/`) | the scripts make them, git ignores them: leave them |
| Shader errors show only where the shader is drawn | run the app and look for SHADER ERROR in its output |

Run tests with `scripts/test_godot.sh`, never from the editor: the script gives each suite its own process, its own
user folder and frames of a fixed length, which the tests count on ([testing.md](testing.md#gdscript)).

## What the repository enforces

| File | Enforces |
|---|---|
| `.editorconfig` | UTF-8, LF, a final newline, no trailing space; tabs in GDScript, scenes and Godot's files, four spaces and 140 columns in Kotlin, two spaces in Markdown and JSON |
| `.gitattributes` | LF in every text file, whatever the system |
| `gdlintrc` | GDScript's member order, names and line length, checked by `gdlint` in `scripts/build.sh` |
| `app/project.godot` | untyped GDScript is an error, not a warning |

## A first change, end to end

A long press on the console in the middle opens its properties. How long is `Finger.LONG_MS`.

1. In `app/carousel/finger.gd`, set `LONG_MS` to 800.
2. See it: `$GODOT --path app -- --welcome=skip`, hold the mouse button on the console.
3. Run its tests, half a minute. They pass: they read the constant, as a test guards a behaviour and never a value
   ([testing.md](testing.md#what-a-test-is)).

   ```sh
   scripts/test_godot.sh res://test/carousel/finger_test.gd
   ```

4. Undo it: `git checkout app/carousel/finger.gd`.

A real change then follows [CONTRIBUTING.md](../CONTRIBUTING.md#pull-requests): its test,
`scripts/test_godot.sh --changed`, and `scripts/build.sh` before the pull request. Where to look next:
[README.md](README.md) has one guide per kind of change, [architecture.md](architecture.md) the map of the code.

# Developer guide

Cartouche is a game launcher for Android: it shows each console as a 3D model and each game as the disc or
cartridge it came on, finds the games in the folders the user picks, identifies them from their files, downloads
their label scans, and starts them in the emulators installed. It emulates nothing.

Build and check commands, the rules of the code and what a pull request needs are in
[CONTRIBUTING.md](../CONTRIBUTING.md). This page maps the rest.

## Pages

| I want to… | Page |
|---|---|
| start: run the app, the keys, the editor, a first change | [first-hour.md](first-hour.md) |
| understand the code: the three layers, where state lives, each package | [architecture.md](architecture.md) |
| know a word of the domain | [GLOSSARY.md](GLOSSARY.md) |
| know what may never break | [INVARIANTS.md](INVARIANTS.md) |
| write or run a test | [testing.md](testing.md) |
| add a console or a model of one | [adding-a-console.md](adding-a-console.md) |
| write a console's launch animation | [adding-a-launch-animation.md](adding-a-launch-animation.md) |
| prepare a 3D model for the app, bake a cartridge's meshes | [preparing-a-model.md](preparing-a-model.md) |
| change lights, poses, plinth pictures, insertions or a design value | [lights-and-poses.md](lights-and-poses.md) |
| add a disc or cartridge | [adding-a-medium.md](adding-a-medium.md) |
| give a console its box on the RomM server's shelf | [adding-a-box.md](adding-a-box.md) |
| add a platform, or fix an emulator, its extensions or its art | [adding-a-platform.md](adding-a-platform.md) |
| add a plugin call, an art source, a file reader, a server call, a stored field | [extending-the-core.md](extending-the-core.md) |
| change the engine itself, or move to a new Godot version | [changing-the-engine.md](changing-the-engine.md) |
| add a setting | [adding-a-setting.md](adding-a-setting.md) |
| add a background | [adding-a-background.md](adding-a-background.md) |
| add or change a screen or a gesture, on screens of every shape | [adding-a-screen.md](adding-a-screen.md) |
| add or fix a text, or a language | [translating.md](translating.md) |
| add a sound to a gesture | [sounds.md](sounds.md) |
| try a build on a device, measure it | [device-testing.md](device-testing.md) |
| drive a running build from a script | [debug-bridge.md](debug-bridge.md) |
| publish a version (maintainers) | [releasing.md](releasing.md) |

## Repository layout

| Path | Holds |
|---|---|
| `app/` | the Godot project: scenes, scripts, shaders |
| `app/data/` | data read at start: platform definitions, title lists, art extracts, poses, lights |
| `app/test/` | GDScript tests (GdUnit4) |
| `kotlin/core/` | the pure domain, its tests and the shared test fixtures (`kotlin/core/src/testFixtures/`) |
| `kotlin/android/` | the Godot Android plugin and its Robolectric tests |
| `scripts/` | build, test, bench and data scripts |
| `tools/godot/` | the patches and options of [the engine template](#the-engine-template) |

## Diagnostics and debug arguments

In debug builds, `Diagnostics` (`app/dev/diagnostics.gd`) traces input events, focus changes, lifecycle
notifications, plugin calls and slow frames; the plugin traces intents, scans and timings (`trace` in `Wire.kt`).
Add trace points with every feature: `Diagnostics.trace("<area>", "<detail>")`.

Debug builds read arguments after `--` on a desktop (`$GODOT --path app -- --shelf=gba`), and on a device from the
`arguments` extra, comma-separated
(`adb shell am start -n app.cartouche/com.godot.game.GodotAppLauncher --esa arguments --welcome=skip,--shelf=gba`).

| Argument | Effect |
|---|---|
| `--welcome=skip` | starts without waiting on the title screen |
| `--shelf=gba` | opens with that platform's console selected |
| `--demo-games=N` | a made-up library of N games, kept apart from the user's (`DemoLibrary.kt`) |
| `--demo-shelf=ps2` | puts every demo game on one console |
| `--coming-consoles` | counts the consoles not fully supported yet as ready: on the demo ring, and addable |
| `--turntable=T` | turns the selected game at T turns a second |
| `--bench=scroll` | runs one measured scenario of `CarouselBench` (`scroll`, `enter`, `turn`, `launch`, `session`…) |
| `--msaa=N` | the 3D's antialiasing for a bench run |
| `--shots=DIR` | saves pictures at set frames (`FrameShots`; run with `--fixed-fps 60`) |
| `--launch=rehearse` | every launch check passes and no emulator starts: the insertion plays, then the carousel returns |
| `--bridge`, `--bridge-port=N` | connects the [debug bridge](debug-bridge.md) |
| `--art-refused` | every art server refuses (`DebugOptions.kt`, as the next three) |
| `--art-slow=MS` | waits MS milliseconds after each chunk of an image |
| `--launch-slow=MS` | waits MS milliseconds before a game's file is checked to start |
| `--screenscraper=quota` | ScreenScraper answers as `quota`, `wrong-key` or `wrong-account` says |
| `--snapshot=DIR` | desktop only: shows a device's library, settings and labels copied into DIR |
| `--backdrop=dark` | desktop only: starts on that background (`light`, `dark`, `light_grey`, `anthracite`, `device`) |
| `--pixel-veil=off` | desktop only: starts with the background's pixel veil still |
| `--new-games=gba:2` | desktop only: those consoles get a folder, and their first re-read brings that many made-up games (`0`: the folder alone) |
| `--new-server-games=ps2:2,wii` | desktop only: the made-up server's first two PS2 boxes are new (a dot on each, "+2" on the games' chip), and a console named alone is new on the server's consoles ("+1" on the consoles' chip) |
| `--library-unreadable` | desktop only: starts as after a damaged library file, with no console and the message saying so |
| `--bake-plinths` | draws every console's plinth pictures into its folder (`PlinthBake`); run by `scripts/bake_plinths.sh` |
| `--second-screen` | desktop only: the lower screen of a dual-screen device (`SecondScreen`), in a second window the mouse touches. A device that has one built in uses it by itself, unless Settings › Lower screen is off or a TV is plugged in: what is picked is on it (the games, the consoles' rail, the server's consoles), the server's boxes coming down the main one in place of the console, over the games, and its last frame stays on it while a game is played; for a DS or 3DS game, whose emulator draws there, it is black as long as the curtain over the main screen |
| `--second-screen-size=1240x1080` | desktop only: the size of the lower screen that window stands for (the AYN Thor's by default) |
| `--media=N` | with `--bench=soft_media`: how many softened discs the row holds (5) |

### Adding a debug argument

1. Read it where it acts: `Diagnostics.argument("name")` for `--name=value`, `Diagnostics.flag("name")` for a switch.
   Both answer nothing in a release build, so the code behind them never runs there.
2. One the plugin reads is a value of `DebugOptions.kt`, passed to what needs it; the plugin drops every argument
   unless the build is a debug one.
3. Add its row to the table above; say "desktop only" when only `DesktopPlugin` reads it.

### Debug-only files

A file that must never ship (INV-24) is named in three lists that go together: `_DEBUG_ONLY` in
`app/addons/cartouche_dev/export_filter.gd`, the same list in `scripts/check_release.sh`, and the paths of
`app/test/dev/bridge/bridge_security_test.gd`. Everything under `app/dev/bridge/` is left out already. Shipped code
loads such a file by its path, behind `Diagnostics.enabled` and `ResourceLoader.exists`, never by its class name:
`scripts/check_release.sh` starts the release pack and fails on a script that names a missing file.

## The engine template

`scripts/export_apk.sh debug|release APK` exports with Cartouche's own Android template when it is built, else
with Godot's official one, and prints which. The official engine ignores the settings below, so the same project
runs on either: without the template the app is the same, with more graphics memory, a larger APK and no R8.

| Command | Does |
|---|---|
| `scripts/godot_template.sh build` | builds the template: Godot 4.7.2, the patches, the options below. About an hour; needs `scons` and the NDK. Nothing else runs it |
| `scripts/godot_template.sh fingerprint` | the hash of the engine version, of the lines the patches change and of the options. The build is kept under that name in `~/.cache/cartouche/godot/`; when it changes, exports use the official template until the next build |
| `scripts/godot_template.sh zip` | the cached template's path; fails when there is none |
| `scripts/godot_template.sh source`, `export` | the engine checked out with one commit per patch, and its commits written back as the patches: [changing-the-engine.md](changing-the-engine.md) |

The patches of `tools/godot/patches/`, applied in order:

| Patch | What it does |
|---|---|
| 0001 | a project setting for smaller Vulkan memory blocks, so less graphics memory stays reserved (`app/project.godot` sets 32 MiB) |
| 0002 | a project setting turning ubershaders off: a pipeline is compiled when first drawn, and the driver keeps far less memory |
| 0003, 0004 | R8 shrinks the release build's Java and Kotlin code, without renaming |
| 0005 | two project settings: the list of pipelines compiled in the background as soon as a model is loaded, and a switch printing each pipeline drawn |
| 0006 | a directional light without a shadow gives its pipelines the same key in every run |

| File | What it does |
|---|---|
| `tools/godot/scons_options.txt` | link-time optimisation, and the engine parts the app never uses left out (physics, navigation, XR, networking, video, CSG…) |
| `tools/godot/cartouche.gdbuild` | the node and resource classes left out |

Two things to keep in step with the app:

1. **A new node or resource type.** Its class must not be in `tools/godot/cartouche.gdbuild`, nor come from a
   module `tools/godot/scons_options.txt` switches off. `scripts/build.sh` fails on a listed class the app names.
2. **The pipeline list.** With ubershaders off, a pipeline not listed is compiled when first drawn: one slow frame,
   no other effect. `app/project.godot` lists the pipelines a session draws. Record it again after adding or
   changing a model, a material, a light rig, a viewport or a screen that draws 3D:
   1. in `app/project.godot`, set print_specialized_pipelines=true under rendering/shader_compiler/ubershaders;
   2. export, install fresh, play every console and every screen, and save `adb logcat -d -s godot` to a file;
   3. `scripts/specialized_pipelines.py write LOG`, then set the switch back.

   `scripts/specialized_pipelines.py check LOG` fails when a log holds a pipeline the list lacks, `show LOG` decodes
   them, and `scripts/build.sh` fails when the list is empty or cut while ubershaders are off.

## When something fails

Read the log first: [CONTRIBUTING.md](../CONTRIBUTING.md#build-and-check) says which log each build step writes.

| Symptom | What to do |
|---|---|
| A test hangs | The last test a log starts without ending is the one ([testing.md](testing.md#a-run-that-hangs)): an `await` on a signal that never comes, or a loop with no end. Fix why; raising the time limit hides the bug |
| `android_wire.gd` is out of date | `Sent.kt` changed: `cd kotlin && ./gradlew :android:testDebugUnitTest --tests '*WireScriptTest' -Pwire.write=true` |
| A shader error | Headless runs never compile shaders: run the app and look for `"SHADER ERROR"` |
| The export, or the app, fails on Cartouche's template only | Move `~/.cache/cartouche/godot` aside and export again: if the official template works, the cause is in `tools/godot/` |
| The app misbehaves on a device | `scripts/logs.sh` ([device-testing.md](device-testing.md#traces)) |
| Was it already broken? | Check out `main` in a separate worktree (`git worktree add`), run the same command there, then remove it |

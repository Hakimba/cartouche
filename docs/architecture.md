# Architecture

Three layers, each depending only on the one below it.

| Layer | Folder | Holds | Never holds |
|---|---|---|---|
| Godot shell | `app/` | scenes, input, display, animation, sound | a domain rule (what a game is, which file to launch) |
| Android plugin | `kotlin/android/` | Android APIs, files, threads, network, everything stored | a rule the core can state as a pure function |
| Core | `kotlin/core/` | the domain as pure functions over immutable values | Android, IO, `null` |

Consoles and media are folders of data and models (`app/carousel/consoles/`, `app/carousel/media/`); platforms
and emulators are JSON files in `app/data/`. The words are in [GLOSSARY.md](GLOSSARY.md).

## How a press travels

GDScript reaches the plugin through one file, the `AndroidServices` autoload. Getters (`battery`, `browse`,
`title_marks`) answer at once. Every operation is a coroutine: the plugin works off Godot's thread and answers once
through its `answered` signal. The plugin's other signals (`art_changed`, `art_progress`,
`label_variant_downloaded`, `battery_changed`, and the server's `server_link_changed`, `server_shelf_changed`,
`server_arrivals_changed`, `server_downloads`, `server_progress`, `server_art`) become `AndroidServices` signals of
the same names, apart from three: `server_downloads_changed`, `server_progress_changed` and `server_art_found`.

```mermaid
sequenceDiagram
    participant S as GameLaunch, app/carousel/launch
    participant A as AndroidServices, app/adapters/android
    participant P as CartouchePlugin, kotlin/android
    participant C as Catalog and LaunchTemplate, kotlin/core
    S->>A: await check_launch(game, disc)
    A->>P: checkLaunch(request id, game id and disc)
    P->>C: Catalog.launch(player, file)
    C-->>P: a Launch, or a LaunchError
    P->>P: Launcher.checkGame, emulator installed and file still there
    P-->>A: answered signal, a LaunchCheck or an error code
    A-->>S: AndroidWire.LaunchCheck, with a folder to ask for so saves are kept
    opt a folder to ask for
        S->>A: await pick_save_folder(check)
    end
    S->>A: await launch_game(game, disc)
    A->>P: launchGame(request id, game id, disc and within_ms)
    P->>P: Launcher.prepareGame, SaveDesk.beforeLaunch readies the save
    P->>P: too late? refused, else Curtain over, Launcher.startGame
```

On a desktop or in the editor there is no plugin: `AndroidServices` calls `DesktopPlugin`, which has the plugin's
method names and answers in the same JSON from `app/dev/demo/desktop.json`. The screens cannot tell the difference.

## Where state lives

Each state is one value with one owner. Read it there; never keep a copy or a flag beside it.

| State | Owner | Notes |
|---|---|---|
| The library and its revision | `Held` in `LibraryService.kt`: `Unread`, `Read` or `Unreadable` | Read from its file on first use; every write adds one to `revision`, sent with each library answer |
| Which library is shown | `Shown` in `LibraryService.kt`: `Users` or `Demo` | `Demo` is the made-up library of `--demo-games`; its art is never looked for |
| A scraping run | `Scraping` (core), changed only by its operations | Each request taken is an `UnderWay`, with what it waits again as if it stops |
| Settings, selection, new games, what art remembers | one `StateFile` each | Read once, written only when changed |
| What may cross to Godot | `Wired`: the types of `Sent.kt`, and `Failed` | Only a `Wired` can be an answer's payload (INV-23) |
| The carousel's screen and who holds the presses | `Carousel.Screen` and `Carousel.Holder` in `carousel.gd` | `CarouselState`, pure, answers from them: `takes` (what the carousel takes now), `front`, `follows` (which screen may follow), `command` (what a press means, its rules tried in order) |
| What is under way on the carousel | the part that owns it (a launch, a toss, the ribbon, a glide) | Read once a frame into the flags of `CarouselState.busy` |
| The page in front | `ScreenFlow` | Opens a page only through `_present`, which awaits `Page.present(request)` |
| Whether a page takes presses | `Page.phase` (`AWAY`, `ENTERING`, `LIVE`, `BUSY`, `LEAVING`) | `Page.busy_while(work)` holds the presses for the time of `work`, or returns early once something lets the page go, the work going on; `holds_presses()` is what tests read |
| The ordering ring | `ConsoleOrder.Flow`: `CLOSED`, `OPENING`, `CHOOSING`, `SAVING`, `CLOSING`, `PLACING` | `ConsoleWheel` (pure) holds the order and the console held; `Placing` (pure) the placing of a console just added |
| Each console of the row | `ConsoleRow.Item`, with its place on the ring in `ConsoleRow.OnRing` | `ConsoleRow.Stand` is where a console's silhouette stands on the ring |
| The search ribbon | `SearchModel`, a class with no node | A press changes it and answers what `GameSearch` then plays |
| How the selected game stands | `SelectedStand`, told whole to `ShelfRow` | Posed, tossed, staged for its properties, or outside the row for a launch |
| The background shown | `Backdrop.palette` | See [Studio](#studio) |
| The paired server | `ServerLink` (plugin), sealed in `remote/server` | Its token never crosses the wire (INV-19) |
| The downloads from the user's server | `Transfers` (plugin), its book in `remote/transfers.json` (`TransferBook`, core) | The queue is a `Downloads` (core); every change is kept before a file is touched, so a download cut by the app's end goes on at its next start |
| What each synced save last agreed with the server | `SaveSync` (plugin), in `remote/saves.json` | A copy of a save is kept before it is replaced (INV-01) |

## The core

`kotlin/core/src/main/kotlin/app/cartouche/core/`, tests in the same package under `kotlin/core/src/test/`. Pure
Kotlin on Arrow, kotlinx.serialization and XZ for Java. The plugin is its only caller.

- Functions are total: a failure is a typed error (`Raise` or `Either`), absence an `Option`. Outside input (a
  definition file, a file name, a game file's bytes) becomes a value or a typed error, never an exception (INV-03).
- `Values.kt` holds the shared newtypes (`PackageName`, `ContentUri`, `FilePath`, `FileName`); its `intOrNone()`
  and `longOrNone()` are the one way to parse a number.
- IO goes through ports the plugin implements: `ByteSource` for a file's bytes, a `children` function for a
  folder's listing. Tests implement them in memory.

| Package | Files | What it decides |
|---|---|---|
| `platforms` | `Catalog.kt`, `MediaRule.kt`, `ArtKind.kt`, `SerialScans.kt`, `CurtainTimes.kt`, `PlatformTables.kt` | Parses the definition files and profiles; a platform's bundled tables; which players open a file and how one opens a game (`Catalog.launch`); a game's medium from its region; what a platform's scans show; the curtain's time per emulator |
| `launch` | `LaunchTemplate.kt`, `LaunchSpec.kt`, `GameFile.kt`, `StartDeadline.kt` | Parses a launch template (`am start` arguments; the file documents the grammar) and resolves it for a game file. A template can grant only read access to that one file (INV-01, INV-02). A start asked too long ago is refused (INV-21) |
| `library` | `FolderWalk.kt`, `Scan.kt`, `GameName.kt`, `TitleIndex.kt`, `Game.kt`, `Library.kt`, `ConsoleVariant.kt`, `Arrivals.kt`, `Arriving.kt`, `Folding.kt`, `LibraryFormat.kt`, `DemoLibrary.kt` | Walks a folder within limits (INV-09); sorts its files into games and ignored files, each once (INV-08); identifies a file from its facts first, then its name, or not at all (INV-10); merges a rescan without losing choices (INV-12); removes a platform whole (INV-13); the games a re-read brought (INV-25); a downloaded file's name until it is put in (`<name>.ready`, never a game for the scan); titles folded for filing and search; the stored format (INV-11) |
| `files` | `FileFacts.kt`, `ByteSource.kt`, `FileReading.kt`, `Iso9660.kt`, `ChdImage.kt`, `Cartridges.kt` | What a file's bytes say: a disc's serial (ISO or CHD, read on demand and bounded), a cartridge's CRC32 as No-Intro counts it, or nothing |
| `shelves`, `search` | `Shelves.kt`, `Finder.kt`, `Words.kt`, `Query.kt`, `TitleLetter.kt` | One shelf per platform in title order, the `Selection` restored on it; the ribbon's index (by letter or region) and search |
| `art`, `regions` | `ArtSources.kt`, `ArtIndex.kt`, `TextureTable.kt`, `Regions.kt`, `PreferredRegion.kt`, `Artwork.kt`, `LabelCut.kt`, `LabelFraming.kt`, `Scraping.kt`, `Absences.kt`, `ProvisionalArt.kt`, `ScreenScraper.kt` | Which images a game may get and in which order (`ArtSources.order`), closest region first; how a label is cut from a scan; a run's state; what no source has; ScreenScraper's availability and limits |
| `settings`, `storage` | `Settings.kt`, `Setting.kt`, `VersionedJson.kt`, `DocumentPaths.kt` | The app's choices and their declarations; the versioned JSON of a small stored state; a document id as a path |
| `server` | `ServerAddress.kt`, `Pairing.kt`, `Romm.kt`, `ServerCatalogue.kt`, `ServerShelf.kt`, `ServerSearch.kt`, `ServerArrivals.kt`, `Downloads.kt`, `Transfer.kt`, `TransferBook.kt`, `DemoTransfer.kt` | The user's RomM server: its address as typed, the pairing (device flow) and what it granted, its calls and answers as values; its consoles and games; what its reads found new (`ServerArrivals`: never at the first read after a pairing, only games of the device's consoles and consoles it can add); the download queue (three at a time, the others waiting in the order asked); how a file resumes (`Resume.take`: a `Range` answer added only when it is exactly the rest) and is checked (size, MD5); the demo's downloads going on by themselves (`DemoTransfer`) |
| `saves` | `SaveTable.kt`, `SaveAccess.kt`, `SyncDecision.kt` | Where each emulator keeps its saves (`app/data/platforms/saves.json`); which folder a launch asks the user for and who may write there (INV-01); whether a save is sent, taken or both kept, from what the device and the server last agreed |
| `input` | `PadMapping.kt` | A controller's mapping in the controller database's words: buttons as Android names them, sticks and triggers by the Android axes it has, numbered as Godot numbers them |

## The plugin

`kotlin/android/src/main/kotlin/app/cartouche/android/`. A Godot Android plugin (v2); its manifest lists each
permission with its reason. Beside the code, `kotlin/android/src/main/res/` holds the download notification's texts
(`strings.xml`, one `values` folder per language) and two rules: plain http for the user's own server alone, and
what backups leave out. `kotlin/android/src/main/cpp/` is the small native library behind `NativeHeap.kt`.
How to add to the plugin or the core: [extending-the-core.md](extending-the-core.md).

| File | Responsibility |
|---|---|
| `CartouchePlugin.kt` | The only class Godot sees (the `CartoucheAndroid` singleton); its `@UsedByGodot` methods are the whole API. `onLibrary(requestId) { }` runs a call on the library thread and answers it, and `timed` (`Wire.kt`) traces how long a step took: a new method uses them, never its own threading |
| `Threads.kt` | The coroutine scope and dispatchers: one library thread running library work in arrival order, a planning thread, pools of three for the label variants and the file reads, a low-priority thread for the search finders, the shared IO pool for the server's downloads |
| `Reference.kt` | What `loadCatalog` loads, as one immutable value. A platform's tables (titles, prints, art) are read from the APK's assets on first need, off Godot's thread; the art tables are let go once a label run is over. `Table` names each table's folder under `app/data/` |
| `Sent.kt`, `Wire.kt` | [The wire](#the-wire) |
| `LibraryService.kt` (package `library`) | Scans, counts, choices, removals, selections and launch lookups, one at a time. A scan reads the facts of new or changed files only (`FactsStore`). A re-read (`refreshPlatform`, as the app comes to the screen) writes the library only when it changed and marks the games it brought (`Arrivals`) |
| Package `server`: the link | `ServerBridge.kt`: what the plugin answers and tells of the server, one signal path for the states and one for the progress. `ServerSession.kt`: the pairing and the catalogue. `ServerLink.kt`: the paired server, its token sealed with an Android Keystore key (INV-19). `ServerHttp.kt`: one client; the token goes only to the paired origin, redirects never followed. `ServerNews.kt`: what the server's reads found new, in `remote/arrivals.json`, cleared as the user sees it |
| Package `server`: downloads | `DemoDownloads.kt`: the demo's made-up downloads. `Transfers.kt`: three games at once on `threads.transfer`; the folder's changes one at a time behind a lock, so a slow connection holds no put-in back. A download only creates files, renames and deletes only those it created, fails on a name already there, and takes the MD5 as it writes. `WriteAsk.kt`: one folder picker for the games waiting on a folder's write access. `GameFolder.kt`: a console's folder through its documents provider. `TransferService.kt`: the foreground service and its notification while a download runs |
| Package `server`: saves | `SaveSync.kt`: a game's save sent, taken or both kept, one game at a time, a copy kept before a save is replaced (INV-01). `SaveDesk.kt`: a save readied as its game is chosen, awaited at the launch, sent once the user is back; the folder a launch asks for first |
| Package `storage` | `AtomicText.kt`: every write is whole or not at all. `Folders.kt`: read access to picked folders, and write access to a console's folder once the user gives it. `LibraryStore.kt`, `StateFile.kt`, `FactsStore.kt`, `DocumentBytes.kt` |
| Package `launch` | `Launcher.kt`: `checkGame` starts nothing (INV-05), `start` starts the activity. `IntentMapper.kt`: the intent from a `LaunchSpec`. `LateStart.kt`: refuses a start past its deadline. `Curtain.kt`: the black window while the emulator starts (INV-07) |
| Package `art` | `ArtService.kt` coordinates; `Scraper.kt` runs a run on a few workers and tells Godot; `Fetch.kt`, `ArtFetching.kt` and `ScreenScraperFetch.kt` download within the sources' limits, credentials never stored or traced (INV-19); `ArtImages.kt` cuts (a box's face twice when its scan is larger than the shelf shows it: small for the shelf, large for the close-up); `ArtStore.kt` stores whole images only (INV-18); `BoxScans.kt` downloads the faces of server games' boxes; `VariantDownloads.kt`, `LabelChoices.kt`, `OwnPictures.kt` serve the label chooser; `LabelsAhead.kt` downloads the label of a server game while it arrives or waits to be put in, cuts it for the medium of its put-in, and keeps its image for the scraper to take with no download |
| `SecondScreen.kt` | A dual-screen device's lower display, built into it (none while a TV is plugged in): a presentation whose surface Godot's frames are copied onto, its size and touches told to Godot, the controller's presses handed back to the activity once it was touched; as a game starts, a window over every app covers it with Cartouche's last frame until Cartouche is back, or black for as long as the curtain when the game's emulator draws there (DS, 3DS) |
| `SecondHome.kt` | Cartouche's own home on a dual-screen device's second screen while it is the home screen (`SECONDARY_HOME`), shown there whenever Cartouche draws nothing over it: its icon on black, a touch bringing Cartouche back |
| `PendingPick.kt`, `Pads.kt`, `Battery.kt`, `NativeHeap.kt`, `DebugOptions.kt`, `InstalledApps.kt` (package `apps`) | A system picker answered exactly once (INV-06); a controller's mapping as Android sees it; the battery; freed memory handed back to the system (`releaseMemory`); the debug arguments; whether an emulator is installed and enabled |

### The wire

Every getter, answer and signal crosses the JNI bridge as one JSON text of a type of `Sent.kt` (INV-23). An
answer is `{"request_id", "ok", …its fields}`, a failure `{"request_id", "ok": false, "code", "detail"}`; a library
call adds the library's `"revision"`. Keys are the properties' names in snake case, an enum crosses as its
`@SerialName`, an `Option` is an absent key until it has a value.

`app/adapters/android/android_wire.gd` (`AndroidWire`) is generated from those types by `WireScriptTest`, failure
codes included; only what follows a class's `# By hand` line is edited. To change what is sent, change `Sent.kt`,
list a type no other holds in `WireScript.roots` (beside the test), then run
`cd kotlin && ./gradlew :android:testDebugUnitTest --tests '*WireScriptTest' -Pwire.write=true`.
`DesktopDemoTest` fails when `desktop.json` or `server.json` (the made-up RomM shelf) is out of date and writes the
new one.

## The Godot shell

The main scene is `app/carousel/carousel.tscn`. Four autoloads start before it: `Diagnostics`
(`app/dev/diagnostics.gd`), `Android` (`app/adapters/android/android_services.gd`), `Sounds`
(`app/audio/sound_effects.gd`) and `SecondScreen` (`app/second_screen/second_screen.gd`, a dual-screen device's
lower screen).

| Folder | What it holds |
|---|---|
| `app/adapters/` | `AndroidServices`, the only caller of the plugin; `AndroidWire` (generated); `DesktopPlugin`; `AndroidButtons` (each controller mapped as the plugin tells: buttons as Android names them, so A confirms and B goes back, sticks and triggers by the axes it has) |
| `app/screens/` | `ScreenFlow` and its pages: `Welcome`, the choice pages (`ChoiceScreen`, `CardChoiceScreen`), `CurtainPermission`, `NoConsole`, `AddConsole` (the one form adding and editing a console, with `form_choices.gd` and `form_motion.gd`), `SettingsMenu` and its choice pages (`BackdropScreen`, `ButtonStyleScreen`, `EdgeSmoothingScreen`), `ServerScreen` (the pairing with a RomM server, its code also shown as a `QrCode`), `CreditsScreen` (its list read from `app/data/credits.json`), `ConfirmRemoval`. `Controls` draws buttons in the chosen style (`ButtonGlyph`, `ButtonMark`, `GlyphButton`). The form's own controls: `StepField`, `ModelField`, `ModelSwatches`, `FormToggle`, `FormPill`, painted by `FormPaint`. A choice page's cards: `ChoiceCard` and its kinds (`BackdropCard`, `StyleCard`, `SmoothingCard`). `AddBall` (the "+" above the consoles), `RingView` (the console the form shows, standing as on the consoles screen), `FieldButton` (a settings line), `FocusScale`, `FingerPress` |
| `app/carousel/` | `Carousel`: the consoles screen, the games screen, the moves between them, input (`HeldDirection`, `Finger`, `StickTurn`, `carousel_touch.gd`). `ShelfRow`: the games row, a fixed pool of `ShelfPlace`s, so its cost does not grow with the library. `GameToss`, `GameCloseUp` (R3: the game in the middle brought close to read its label, lent to a `MediaView` of its own as the properties do, zoomed, moved and turned as a box's close-up), `ConsoleSwitches` (L2 and R2 under the top bar's corners, straight to the next console's games), `GameDrop` (on a dual-screen device, a game put in from the server's boxes falling into its games on the lower screen), `NoGames` (a console with no games yet says so), `GameArt` (labels read on a worker thread, textures sent to the GPU within a few milliseconds a frame), `Appearance` (models loaded only when a library needs them), `Resting`. `CarouselLayout` holds the rows' mechanics as pure functions (the frame, a held direction's repeat, the float and sway), `CarouselState` what a press means. `LabelledModel` draws a medium with its label, `ImageReader` reads pictures without stalling a frame, `ProgressRing` shows a label downloading. The top bar's `BatteryChip`, the hints' `ArtBar` |
| `app/carousel/consoles/` | One folder per console model, and the code they share: `ConsoleManifest`, `ConsoleModel` (the contract, as data), `ConsoleRow`, `LaunchAnimation`, `ConsoleSequence` (into and out of the games), `ConsoleLayer` (the consoles behind the games), the ring (`ConsoleOrder`, `ConsoleWheel`, `ConsolePlacing`, `RingMarks`) |
| `app/carousel/media/`, `app/carousel/models/` | One folder per medium; `ModelShape`, `ShapedMesh`, `MeshBuilder` and the shared shaders. Models share `solid.gdshader`, `label.gdshader` and a few others, never standard materials: every distinct material is a shader the driver keeps |
| `app/carousel/launch/` | `GameLaunch`: a launch from A to the carousel shown again (INV-21). `Insertion`: the motion of a medium into a console without its own animation |
| `app/carousel/search/` | `GameSearch` (the ribbon), `SearchModel`, `SearchedRow` (what a row gives the ribbon to search), `title_marks.gd` |
| `app/carousel/new_games/` | `NewGames` re-reads every console's folder as the app comes to the screen and shows a changed library once the carousel is free; `NewServerGames` holds what the server's reads found new; `RailBadge` (also in `ShelfChip`, as "+N") and `NewGameDots` (over the games row and over the shelf's boxes, any `NewMarks`) mark them |
| `app/carousel/server/` | The server shelf above a console's games: `BoxRow` (a fixed pool of `BoxPlace`s, each box drawn alone in a `MediaView`), `BoxPrint` (a box's printed faces), `BoxLook` (`app/data/boxes.json`), `ShelfClimb` (the way up and down, a `Climb` as `RingClimb` is), `BoxCloseUp` (R3: the middle box brought close to read, L1 / R1 or a pinch to zoom, B to send it back; its faces read whole and printed sharper for it alone), `ShelfChip` (R1 + up, by the clock, to the boxes or the server's consoles), `ServerConsolesView`, `RingClimb` and `ConsoleLoot` (the server's consoles above the ring, the way up to them, and a console added there dropping onto the ring), `ShelfStates` (each game's state, A on a box, the games chosen with X and acted on with Y), `ServerMarks` (the marks of the games' states, the middle one's before its title), `ServerStateLine` (under the middle box's title: its state and what A and X do), `BoxPutIn` (a downloaded game put in from its box), `ServerNotice` (one notice at the bottom centre for every download ended). `BoxOpening` (how a box opens, from its model's note). The boxes are models of real ones in `app/carousel/boxes/<family>/` (`scripts/import_boxes.py`), with the inside of each console's case; the others are baked there by `scripts/bake_boxes.sh` |
| `app/carousel/properties/` | `DiscProperties`: a game's label and name. The images on offer are `LabelCard`s on a `LabelStrip`, filled by `LabelChooser`; a picture of the user's own is framed with `LabelFraming` over a `LabelZone`; the name is typed in a `NameEditor` on a `GamepadKeyboard`. `FocusCallout` captions the focus, `OperatingLight` lights the staged game |
| `app/studio/` | The shared look: [Studio](#studio) |
| `app/second_screen/` | `SecondScreen`: a dual-screen device's lower screen, the view the carousel puts what is picked in while it shows (the games, the consoles' rail, the server's consoles, their titles and hints; the server's boxes stay on the main screen, where they come down in place of the console, a game put in falling into its games), drawn as large on the glass as the main screen would, nearer, its stage kept to its bottom (`ScreenLayout.STAGE_LOW`). `ScreenShare` moves those parts there and back; `FrameSender` sends its frames to the plugin as the app's rest allows; `DesktopWindow` stands in for it on a desktop; `TouchEvents` makes its touches Godot's events |
| `app/dev/` | `Diagnostics`, `DevSounds`, `CarouselBench`, `FrameShots`, `StartTrace` and the [debug bridge](debug-bridge.md); the last four are left out of release exports (`app/addons/cartouche_dev/export_filter.gd`) |
| `app/locale/` | `Locale` and one `.po` file per other language; English, written in the code, is the source ([translating.md](translating.md)) |
| `app/audio/` | `SoundEffects` (the `Sounds` autoload) and `cues.json`, each gesture's sound ([sounds.md](sounds.md)) |
| `app/addons/cartouche_android/` | Adds the plugin's AARs to Android exports; versions are declared once, in `kotlin/gradle/libs.versions.toml` |

An exported app finds every `ShapedMesh` already built: the export plugin
`app/addons/cartouche_dev/shaped_mesh_export.gd` stores the arrays the code builds. `ModelFade` fades a model with
the `*_fading.gdshader` copies of its shaders, as the mobile renderer ignores per-instance transparency.

### Shaders

Models are drawn with a few shared shaders of `app/carousel/models/`, never a standard material: each distinct
material is a set of pipelines the driver compiles and keeps.

| Shader | Draws |
|---|---|
| `solid.gdshader` | a plain surface: colour, roughness, metal, clearcoat, emission (a light) |
| `label.gdshader` | a label or any printed face: its picture, or the blank label with the game's title |
| `disc_mirror.gdshader` | a disc's recorded side |
| `clear_plastic.gdshader` | a see-through case |

- Each is two lines over its include file (`solid.gdshaderinc`). Its `_fading` copy is the same code with transparency, used while a
  model fades: `ModelFade.FADING` (`app/carousel/models/model_fade.gd`) pairs them. A shader for models that can
  fade needs both files and its pair there.
- The look's own shaders are beside what they draw: `satin_panel.gdshader`, `cyclorama.gdshader` and
  `pixel_veil.gdshader` in `app/studio/`, the rail's in `app/studio/rail/`. A parameter taken from the palette is set
  again in `_notification(NOTIFICATION_THEME_CHANGED)`.
- No test compiles a shader, and a headless run draws nothing: after changing one, run the app, show what it
  draws, and look for SHADER ERROR in the output.
- A shader or material drawn for the first time adds pipelines the engine template's list lacks: one slow frame
  on a device, traced as a slow frame with `pipelines compiled`, until the list is recorded again
  ([the engine template](README.md#the-engine-template)).

### Fonts and icons

| What | Where |
|---|---|
| The app's text | `app/fonts/plus-jakarta-sans/` and `app/fonts/ibm-plex-mono/`, loaded by `StudioText` for each `StudioTokens.Face` |
| The games' labels, and Godot's own controls | `app/fonts/Fredoka.ttf`, the font of the theme `app/carousel/carousel_theme.tres` |
| Japanese | the device's own font ([translating.md](translating.md)) |
| The launcher's icons | `app/icons/`, named in `app/export_presets.cfg` |
| The window's icon | `app/icon.svg` |
| The start | no picture: a plain colour, `boot_splash` in `app/project.godot` |

A font added ships with its licence text in its folder (an `OFL.txt`, which the export keeps) and gets its line in
`app/data/credits.json` and in the README's credits.

### Resting

`Resting` (`app/carousel/resting.gd`) lets the app rest. After a few seconds without a press, Godot's low
processor mode draws only what changes; later, whatever moves by itself (the nodes of the group `paced`) slows to
a stop. The first press wakes everything and acts as usual (INV-20). Once still, and as the app leaves the screen,
`Resting` has the plugin hand freed memory back to the system (`Android.release_memory`).

The engine's Android frame pacer stays on, as Godot has it by default. Off, the
games row gliding for 30 s missed five times more frames on the reference handheld. Its cost: as the app wakes from
a rest, the processor still at its resting clock, a late first frame can hold half the screen's rate for a few
seconds; a game's properties therefore keep the app awake, their way back being a motion.

- A frame is drawn when anything wrote to the renderer since the last one, even a value equal to the one it had.
  Code that runs at every frame writes only what changed. `at_rest_test.gd` names the nodes still writing.
- Anything new that moves on its own joins the `paced` group, or keeps the app awake while it plays
  (`Resting.moving`).
- The one exception is the background's pixel veil, on by default: while it moves, the shown `Cyclorama` is drawn
  again. With the veil off, rest draws nothing.
- A frame drawn again redraws only what changed below it: each `MediaView` keeps its medium in a picture of its
  own, and the carousel's 3D is not drawn while nothing in it shows (`Carousel.shows_3d`).

## Studio

`app/studio/` is the look every screen shares: a small lit photo studio, pieces in two materials (opaque satin,
translucent frost), text in Plus Jakarta Sans and IBM Plex Mono. Use the piece listed here, never a new one.

| Need | Use |
|---|---|
| A colour, size, font role or timing | `StudioTokens` (`studio_tokens.gd`): generated from the design's tokens, never edited by hand (`tokens_test.gd` fails on a hand edit). Ask in an issue for a value to change. Never type a colour of the look in a script |
| A console's colour (its gel) | `StudioTokens.GEL`, read by `ConsoleManifest.gel_of(folder)`; painted through `Palette.gel` |
| A material behind a container | `SatinPanel`, its `look` a `StudioMaterial.Look` (`SATIN`, `FROST`, `KEY`, `PLUS`, `FOCUS`) |
| A material behind pieces a control draws itself | `SatinPanel.Backing` |
| A material on Godot's own buttons, fields, cards | `SatinStyle.apply_to` |
| The backdrop | `Cyclorama`: the background's wall, and the pixel veil over it |
| Button hints | `ButtonHint` children of the one `HintRow` |
| Text at the design's exact width | `StudioText.of(role, text)`, then `fit(room)` and `draw(canvas, at, color)`; `StudioLabel` and `StudioPill` for a theme label and a line on a frost pill |
| A console's logo | `LogoView.show_logo(LogoView.Slot.RAIL_TILE, folder)` |
| A console's still picture | `Plinth.show_console(folder)` loads `plinth.png` of the console's folder (`plinth_2x.png` in a larger window), drawn ahead by `scripts/bake_plinths.sh`: the forms never draw a model |
| Lights for a model and screen | `StudioLights.rig_of(model, screen)`, from `app/data/studio_lights.json` |
| Motion | `Motion` (`motion.gd`): `Motion.Spring`, `Motion.curve(Motion.Easing.EASE)` as a tween's interpolator, `Motion.restart(node, old)` for a motion replacing the one before, `Motion.Timeline` for a reversible transition sampled with `Motion.phase` |
| A place on a screen of any shape | `ScreenLayout`, `StageLens`, `Rests` ([adding-a-screen.md](adding-a-screen.md#screens-of-every-shape)) |

**Backgrounds.** Each background is a scheme of the tokens (`StudioTokens.SCHEMES`), read into typed fields by
`Palette`. `Backdrop` holds the one palette shown; `Backdrop.show(choice, veil)` changes the project theme's items
and emits the theme's change once. That is how a drawing follows the background:

- a control that reads `Backdrop.palette` in `_draw` needs nothing more;
- a control that keeps something made from the palette (a `StudioMaterial`, a shader parameter, a texture) makes it
  again in `_notification(NOTIFICATION_THEME_CHANGED)`;
- a rectangle in a palette colour is a `PaletteRect`;
- a preview of another background draws with its own `Palette` (`Cyclorama.palette`, a `SatinPanel.Backing` made
  with it).

**Data tuned by eye.** `app/data/turntable.json` (each console's start pose on the plinth),
`app/data/studio_lights.json` (the lights per model and screen), `app/data/media_poses.json` (each medium's pose on
the games screen) and `app/data/screen_formats.json` (each family of screen shapes, read by `ScreenLayout`). A value
is tried live through the debug bridge (`tune`, or `reload` of the file), then written in the file. A missing entry
gives a default. A changed pose or light needs the plinth pictures drawn again with `scripts/bake_plinths.sh`:
`scripts/plinths.py check` fails otherwise.

**The games screen.** `GamesLayout` (`app/studio/games/games_layout.gd`) gives the row's poses, `TitlePlace`
where the title goes, `GameTitlePill` draws it; each place draws its game through one `MediaView`. The other
folders: `app/studio/rail/` (`ConsoleRail`, `RailTile`), `app/studio/ring/` (`RingFit`, `Placing`),
`app/studio/chooser/` (`StudioChooser`), `app/studio/transitions/` (`FormEntry`, `ConsoleArrival`),
`app/studio/views/` (`MediaView`, `Plinth`, `StudioLights`). `TrackedText` draws the theme's spaced text roles,
`ControlTokens` applies the look's overrides to a control by its path.

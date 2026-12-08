# Extending the core and the plugin

Short how-tos for the Kotlin side: where a change goes, the example to copy, the tests it needs and its traps.
The layers and packages are in [architecture.md](architecture.md), the test helpers in [testing.md](testing.md).
A file named alone is in the core (`kotlin/core/src/main/kotlin/app/cartouche/core/`) or the plugin
(`kotlin/android/src/main/kotlin/app/cartouche/android/`): find it by its name.

Three files are written by tests and copied by hand; each test fails while its file is out of date:

| File | Written by | Copy from |
|---|---|---|
| `app/adapters/android/android_wire.gd` | `WireScriptTest` with `-Pwire.write=true`, in place | |
| `app/dev/demo/desktop.json`, `app/dev/demo/server.json` | `DesktopDemoTest` | `kotlin/android/build/desktop.json`, `kotlin/android/build/server.json` |
| `app/test/carousel/search/recorded_searches.json` | `RecordedSearchesTest` | `kotlin/android/build/recorded_searches.json` |

Kotlin builds with warnings as errors and `explicitApi()`. A test named `INV-…` must sit in a class its row of
[INVARIANTS.md](INVARIANTS.md) lists, or `scripts/check_docs.py` fails.

## A call from Godot, and its answer

1. **The answer.** A `@Serializable` class in `Sent` (`Sent.kt`) implementing `Wired`, as `ServerIcon`. Keys are
   the properties' names in snake case (`@SerialName` for a name of two words). An `Option` is declared `= None`;
   any other default must be its type's zero (false, 0, empty).
2. **A failure of its own**, if it has one: an entry of `Code` (`Wire.kt`) with its `@SerialName`.
3. **The method.** In `CartouchePlugin.kt`, `@UsedByGodot public fun name(requestId: Int, …): Unit`, as
   `serverIcon`. Library work goes through `onLibrary(requestId) { }`, any other through `answering(requestId) { }`,
   work on the activity through `withActivity` ([threads](#threads-and-answers)). Anything that reads storage, a file or the
   network takes a `requestId` and answers later, through the `answered` signal: Godot never waits on it. Only a
   value already in memory is a getter: no `requestId`, it returns `jsonOf(…)`, a text (`WireTest` refuses another
   type), as `backdrop`; Godot reads it at once with `_query` (`android_services.gd`), which gives a fallback off
   a device. A GDScript `int` arrives as a `Long`.
4. **The generator's list.** `Root(Sent.Name.serializer(), answer = true)` in `WireScript.roots`
   (`kotlin/android/src/test/kotlin/app/cartouche/android/WireScript.kt`): a type left out is never generated.
5. **Generate** `android_wire.gd`. Hand-written members go after a class's `# By hand` line only.

   ```sh
   (cd kotlin && ./gradlew :android:testDebugUnitTest --tests '*WireScriptTest' -Pwire.write=true)
   ```

6. **Godot's side.** In `app/adapters/android/android_services.gd`, an alias (`const ServerIcon :=
   AndroidWire.ServerIcon`) and a coroutine, as `server_icon`. In `app/adapters/desktop/desktop_plugin.gd`, a method
   of the plugin's own name answering JSON text, as `serverIcon`: without it the desktop answers `UNAVAILABLE`.
7. **The fake plugin.** An entry of `Scripted.Request` (`app/test/carousel/fixtures.gd`) and a method answering
   `_answer(Request.NAME)`, as `rename_game` of `NewDevice` (`app/test/screens/fixtures.gd`).
8. **Tests.** A case in `CartouchePluginTest` and in `WireTest`; a method of `FakePlugin` in
   `app/test/adapters/android_services_test.gd`. If the desktop demo shows the value, `DesktopDemoTest` fails: copy
   `desktop.json`.

**A signal from the plugin.** A constant beside `ART_SIGNAL` in `Wire.kt`, listed in `getPluginSignals()`; sent with
`emitSignal(NAME, jsonOf(…))`, through `runOnRenderThread` when it can fire before Godot has registered the signals
(as the battery's). A `Root` without `answer` in `WireScript.roots`, then generate. In `android_services.gd`, the
`signal` and its connection: in `_ready` under `is_available()` when only a device sends it, in `_init` when
`DesktopPlugin` declares and sends it too. Add it to the list of [architecture.md](architecture.md#how-a-press-travels).

## A label or art source

A site naming its scans after a disc's serial needs no code: `scansBySerial` in the platform's profile
([adding-a-platform.md](adding-a-platform.md#2-the-profile)). Its scans are all told as `ArtSource.PSXDATACENTER`:
a second such site needs steps 1 and 3.

1. **Its name.** An entry of `ArtSource` (`Game.kt`) with a `@SerialName`. It is stored with each label
   chosen: never rename one.
2. **A bundled table**, if it has one: a field of `PlatformTables` (`PlatformTables.kt`), an entry of
   `Table` (`Reference.kt`, which loads it), read in `ArtSources.of` and `versionOf`; the data as
   `app/data/<folder>/<platform>.tsv`, with a line in that folder's `README.md`.
3. **Its place in the order.** `ArtSources.order` and `ranked` (`ArtSources.kt`) sort the candidates by region;
   `requestFor` builds a game's request.
4. **Another kind of candidate**, if neither `Candidate.Web` nor the others fit (`Artwork.kt`): every `when`
   over `Candidate` then takes it (which fetch in `ArtFetching.kt`, the host in `Scraper.kt`, the cut in
   `LabelCut.kt`).
5. **Limits.** A web scan is downloaded by `HttpFetch` on the scraper's workers. A site with terms on its request
   rate needs its own admission, as ScreenScraper has (`ScreenScraperFetch.kt`, INV-17).
6. **Credentials**, as ScreenScraper's: build fields read from `kotlin/local.properties` or the environment
   (`kotlin/android/build.gradle.kts`), never in a stored file, a trace or a message (INV-19).
7. **Tests.** `ArtSourcesTest` for the order; `ScraperTest` and `ArtServiceTest` with `FakeFetch`; `HttpFetchTest`.

Traps: plain `http://` is refused (`CleartextTest`); credit the site in the README; labels already found keep the
order they were found by (`ArtSources.ORDER_TEXTURES_FIRST` is the one earlier order looked at again).

## Reading another kind of file

What a game file says of itself (a disc's serial, a cartridge's checksum) identifies it
([adding-a-platform.md](adding-a-platform.md#3-titles-and-prints)).

1. **Register the reader** in `READERS` (`FileReading.kt`): platform, then extension. A cartridge takes
   `cartridge(Rom.NAME, …)`, which reads its `zip` too; a header code takes a reader as `dsGameCode`. Read only
   through `bytes(source, offset, length)`, which stays inside the file (INV-03), and answer `FileFacts.Serial`,
   `FileFacts.Print`, or `None` for what is not understood.
2. **A ROM with a header to skip or an order to undo:** an entry of `Rom` and its case (`Cartridges.kt`).
3. **A compressed disc:** a codec of `Codec` (`ChdImage.kt`), within the bounds the file sets; another
   container is a reader of its own. A library it needs goes in `kotlin/gradle/libs.versions.toml` and the README's
   credits.
4. **Have installed apps read their files again:** raise `FactsStore.VERSION` (`FactsStore.kt`). Without
   it, a file found silent before is never read again.
5. **Fixtures.** Disc images come from `scripts/file_fixtures.py` into `kotlin/core/src/test/resources/files` (its
   `README.md` lists them); a cartridge is built in memory (`Fixtures.kt` of the `files` tests).
6. **Tests.** `FileReadingTest`, and `CartridgesTest` or `ChdImageTest`; the platform and extension in
   `readPlatforms` and `readExtensions` (`Generators.kt` of the `files` fixtures), so the properties draw them;
   `ScanTest` for the identification (INV-10).

## Controllers and button hints

| To add | Change | Tests |
|---|---|---|
| Another pad layout | `PadMapping` (`PadMapping.kt`): `BUTTONS` in Godot's order, `AXES` by Android axis code, `TRIGGER_BUTTONS`. `Pads.kt` reads the device, `AndroidButtons` applies the mapping | `PadMappingTest`, then the pad itself |
| A style of button hints | an entry of `ButtonStyle` (`Settings.kt`) with a `@SerialName`; copy `desktop.json`; `Controls.NAMES` and `mark` (`app/screens/controls.gd`); `_FACES` of `app/screens/style_card.gd`; a card in `app/screens/button_style_screen.tscn` | `controls_test.gd` (`STYLES`), `settings_test.gd` |
| An input action | `[input]` of `app/project.godot`, with a pad button and a keyboard key | the screen's tests |

## A region, or the regions' order

1. `Regions.kt`: its `Group`, its other spellings in `SAME`, `GROUPS`, the zone its country belongs to in
   `ZONES`; `rank` orders a game's images.
2. The other tables naming regions: `REGIONS` of `GameName.kt` (file-name tags) and of
   `TextureTable.kt` (ScreenScraper's codes), `ORDER` of `MediaRule.kt`.
3. A region the user can prefer is also an entry of `PreferredRegion` (`PreferredRegion.kt`), stored:
   never rename one. Copy `desktop.json`, add its name to every `.po` file ([translating.md](translating.md)).
4. Tests: `RegionsTest`, `ArtSourcesTest`, `MediaRuleTest`, `GameNameTest`; `RecordedSearchesTest` and
   `DesktopDemoTest` then ask for their files copied.

## Names, identification and search

| Rule | Where | Tests |
|---|---|---|
| What a file's name says: title, regions, languages, version, disc | `GameName.parse` and its patterns (`GameName.kt`) | `GameNameTest` |
| Which known game a file is | `TitleIndex` (`TitleIndex.kt`): `identifyByContent` from the file's facts, `judge` from its name. Without a certain match a file gets nothing (INV-10) | `TitleIndexTest`, `ScanTest` |
| How letters fold for search (accents, ligatures) | `Folding` (`Folding.kt`) | `FinderTest` |
| The ribbon's index and search | `Words`, `Query`, `TitleLetter`, `Finder` (package `search`) | `FinderTest`, `TitleLetterTest` |

A game's id is its platform and its file, never its title: a title read otherwise keeps the user's choices. A
change of search results makes `RecordedSearchesTest` fail and write `recorded_searches.json`, which the GDScript
tests replay: copy it. A query a GDScript test types must be in that test's `NAMED`.

## A call to the RomM server

1. **The call as a value.** In `Romm` (`Romm.kt`): a function building a `ServerCall`, and its reader over
   the `ServerReply`, through `read`, as the two `icon` functions. Read leniently: an item lacking a field is left
   out, never a failure of the whole answer.
2. **Its scope**, if it needs one, in `Romm.SCOPES`. A device already paired keeps the scopes it was granted.
3. **Send it** from `ServerSession` (`ServerSession.kt`) through its `call`, as its `icon`; answer Godot from
   `ServerBridge` (`ServerBridge.kt`), then [the plugin's method](#a-call-from-godot-and-its-answer).
4. **Transport.** `JavaServerHttp` (`ServerHttp.kt`) sends a GET, a POST with a JSON `body`, or a file as
   a form. Another method is a field of `ServerCall` and a case there. The token goes only to the paired server
   and redirects are never followed (INV-19).
5. **Tests.** `RommTest` for the reader, from an answer copied from a real server; `ServerSessionTest` with
   `FakeRomm`, answering by path; `FakeTransferHttp` for files; `ServerHttpTest` for a change of transport. The
   tests against a real server are opt-in ([testing.md](testing.md#kotlin)).

A change of the made-up server changes `server.json`: copy it.

## A stored file, or a field of one

Nothing stored may stop a later version from starting (INV-11, INV-15).

| To add | How |
|---|---|
| A small state of its own | a `StateFile` (`StateFile.kt`), written whole and only when changed, over a `VersionedJson` (`VersionedJson.kt`), as `SelectionFormat` and `SettingsFormat`. An unreadable file reads as the empty state |
| A field of a stored type | a default, and `@EncodeDefault(EncodeDefault.Mode.NEVER)` so a file without it is written back byte for byte (`Game.kt`). Without it the golden tests fail |
| A value of a stored enum | a `@SerialName`, never renamed |
| A field renamed or removed in the library | a format of its own: raise `LibraryFormat.VERSION` (`LibraryFormat.kt`), keep the earlier one as `StoredV1` is kept, with its `upgraded()` |

- `VersionedJson` is strict: the keys are `version` and the state's field, the version must be its own. Another
  version reads as the default: raising one forgets what was stored.
- The library's current format is strict too: a file with a field this build lacks is set aside
  (`LibraryStore.setAside`), never overwritten.
- A file holding a secret goes under the app's `remote` folder, left out of backups
  (`kotlin/android/src/main/res/xml/cartouche_data_extraction.xml`).
- Tests: the field in the `libraries` generator (`Generators.kt` of the `library` fixtures), so the round trip
  draws it; `LibraryGoldenTest` reads the files of `kotlin/core/src/test/resources/library` as released builds
  wrote them, `SettingsFormatTest` and `VersionedJsonTest` theirs; `StateFileTest`.

## Threads and answers

`Threads.kt` holds every dispatcher. A method takes one of them, never a thread of its own.

| Dispatcher | Runs |
|---|---|
| `library` | every read or change of the library, one at a time, in the order asked (`onLibrary`, which adds the `revision` to the answer) |
| `planning` | the planning of a label run |
| `variants` | the label chooser's downloads, three at once |
| `fileReads` | a scan's reads of game files, three at once |
| `finders` | the search indexes, on one low-priority thread |
| `transfer` | the server's downloads, which may block |
| `scope` | everything else (`answering`) |

An answer reaches Godot once, as the `answered` signal carrying a `Wired`, from any thread. A failure is a typed
`Failed`; an exception nothing expected stops at `guarded` and crosses as `unexpected`, with its class name alone.
Work on the activity goes through `withActivity`. Time a step with `timed` (`Wire.kt`): it shows in the traces.

A dispatcher added to `Threads` changes its constructor: the tests that build one by hand follow.

## Permissions, plain http and the plugin's own texts

- **A permission** is a `<uses-permission>` of `kotlin/android/src/main/AndroidManifest.xml`, under a comment saying
  what needs it. Ask for one only when no narrower way exists; a launch never grants more than reading the game
  (INV-01, INV-02).
- **Plain `http://`** is allowed for the user's own game server alone
  (`kotlin/android/src/main/res/xml/cartouche_network_security.xml`): `CleartextTest` fails on the text `"http://`
  anywhere but `ServerAddress.kt`.
- **Texts Android shows itself** (the download notification) are in
  `kotlin/android/src/main/res/values/strings.xml` and one `values-<language>` folder per language
  ([translating.md](translating.md#add-a-language)). Every other text is Godot's.

An emulator's saves are data: [adding-a-platform.md](adding-a-platform.md#6-saves).

# Invariants

The guarantees every change must keep. An invariant exists only where breaking it would lose or corrupt the user's
data, launch the wrong game, leave the app stuck or crashed, or break a security promise. Weakening one is a
decision to discuss in an issue first, never a side effect of a change.

Every test enforcing an invariant starts its name with its id or ids (Kotlin `` `INV-20 …` `` or
`` `INV-03 INV-09 …` ``, GDScript `test_inv_20_…`), so a search finds them all, and a core property named so draws
ten times the cases. `scripts/check_docs.py` fails when a row's Tests column does not list exactly the files
holding a test named after its id.

```sh
grep -rn 'INV-07\|inv_07' kotlin app/test
```

## Launch safety

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-01 | A launch hands the emulator read access to the one game file chosen and, so it can write its own saves beside the game, write access to that game's console folder only (never another folder); a player definition, a file name or an extra can never grant anything else. A file Cartouche did not create in a console's folder is never modified, renamed, replaced or deleted, with one exception: a game's own save file (named after the game's file, with an extension its emulator's save table lists), in the game's folder or in the saves folder the player picked for its emulator, may be replaced by a version taken from the player's paired server, only before the game starts, only after a copy of it is kept in Cartouche's own storage and the version is written whole beside it, and only when the save read again just before is unchanged; a rewrite that fails is tried again or the save put back, and one cut short is finished from that version only before the game is next started, the save kept again first. Cartouche writes there only for a download the player asked for or a save taken from their server, after the player gave write access to that folder; for a download it only adds files, and renames or deletes only the files it created. A name already there is a failure, never an overwrite. | Player definitions are third-party data, and an emulator must not reach anything beyond the game and its console folder; games and the player's own files are theirs, a save replaced is never lost. | `LaunchTemplateTest`, `IntentMapperTest`, `LauncherTest`, `SaveAccessTest`, `FoldersTest`, `TransfersTest`, `DocumentsGameFolderTest`, `SaveSyncTest` |
| INV-02 | Whatever characters a file name holds (quotes, commas, `-n …`), the launch command is the same except for that name. | A file name must not change what is launched or how. | `LaunchTemplateTest`, `LinuxPlayersTest` |
| INV-03 | Reading anything external (a template, a definition file, a file name, a game file's bytes) never throws: it gives a value or a typed error, never a blank title, and never modifies the file. | Bad data is reported, not a crash, and game files are the user's. | `LaunchTemplateTest`, `CatalogTest`, `GameNameTest`, `ScanTest`, `ChdImageTest`, `FileReadingTest`, `LibraryServiceTest` |
| INV-04 | The game launched is the one shown in the middle; a game whose file is gone or whose storage is unreadable never launches (it reports `game_missing`), and a template needing a path is never launched without one. | The wrong game, or an emulator started on nothing, is the worst launch. | `LauncherTest`, `LaunchTemplateTest`, `DocumentPathsTest`; `game_search_test.gd` |
| INV-05 | Checking whether a launch can work starts and stops nothing; the launch then fails exactly as the check did. | The check runs while the user waits: it must have no effect of its own. | `LauncherTest`, `LinuxPlayersTest` |
| INV-06 | A folder pick is answered exactly once (by its result, by the failure to open the picker, or as cancelled by a newer pick). | A screen waiting for a pick never hangs or gets two answers. | `PendingPickTest` |
| INV-07 | There is never more than one black curtain over the emulator, and it always comes down: after its time (2.5 s at most, a longer time refused when the file is read) or when Cartouche is back. | A curtain left up hides the game for good. | `CurtainTest`, `CurtainTimesTest` |

## Library scan and storage

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-08 | Every file a scan lists ends up in exactly one place (a disc of one game, or the ignored files), whatever order the folder lists them in; every file of the folders scanned is listed once. | Nothing disappears or merges silently, and the same folder always gives the same library. | `ScanTest`, `FolderWalkTest` |
| INV-09 | A scan always ends, even with a hostile documents provider (a folder inside itself, a listing cut short, a removed SD card, more than 10 000 entries); when it fails it changes nothing. | A faulty provider cannot hang the app or empty the library. | `FolderWalkTest`, `FoldersTest`, `LibraryServiceTest`, `DesktopStorageTest` |
| INV-10 | A file is never given a wrong game, serial or art: without a certain match it gets none. | A wrong identification is worse than none. | `ScanTest`, `TitleIndexTest`, `LibraryServiceTest` |
| INV-11 | The stored library reads back identical, a library stored by an older version still loads, and an unreadable library file is set aside, never overwritten. A file a newer build wrote, with a later format number or, in the current format, with a field this build does not know, counts as unreadable: it is never read in part (a format-1 file is read leaving out the fields it does not know). The file is renamed beside itself, the app starts on an empty library, and nothing is saved if the rename fails. | Restarting or updating the app never loses the library, and going back to an older build never overwrites a newer one's. | `LibraryFormatTest`, `LibraryGoldenTest`, `LibraryStoreTest`, `LibraryServiceTest`, `DesktopStorageTest` |
| INV-12 | A rescan keeps what the user chose for games still there, drops games whose files are gone, and touches no other platform. | Rescanning is always safe. | `LibraryTest` |
| INV-13 | Removing a platform removes everything of it (games, choices, art, folder access, counts) and nothing else. | A removal is complete and contained. | `RemovalTest`, `LibraryServiceTest`, `ArtStoreTest`, `ScraperTest`, `AbsencesTest`, `FoldersTest`, `ScrapingTest`, `DesktopStorageTest`; `console_edit_test.gd` |
| INV-14 | Every definition and manifest shipped in `app/data` and in the console and medium folders loads without rejection. | Updating bundled data must not silently lose an emulator, a console or a medium. | `CatalogTest`, `LinuxPlayersTest`; `console_folders_test.gd`, `media_folders_test.gd`, `android_services_test.gd` |
| INV-25 | A re-read the user did not ask for (the app coming to the screen) keeps what the user chose for the games still there, as a rescan does, and marks as new only the games that were not in the library before it, none while a console's new setup awaits its scan; a mark survives a restart and goes with its game. | The app reads the folders on its own: it must be as safe as a rescan, and never call a game new that was there. | `ArrivalsTest`, `VersionedJsonTest`, `LibraryServiceTest` |
| INV-26 | A partial, unchecked or not-yet-put-in download is never a game of the library: it lands as `<name>.ready`, which a scan never takes, and gets its own name only once whole, checked (size, and MD5 when the server lists one) and put in. | A game half downloaded or damaged must never show, launch or be scraped as a game. | `ScanTest`, `TransfersTest` |

## What the user chose is kept

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-15 | The selection, a game's name and chosen picture, the consoles' order and chosen models, and every setting are written and read back identical, survive a rescan and a restart, and an unreadable file only means defaults. | The user's choices are data too. | `VersionedJsonTest`, `StateFileTest`, `LibraryServiceTest`, `LibraryTest`, `ShelvesTest`, `SettingsFormatTest`, `SettingTest`, `CartouchePluginTest`; `console_order_test.gd` |

## Art

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-16 | A game gets only scans of its own game and platform, and a cartridge's label only from a scan of its front's shape; a picture of the user's own is never replaced by a download. | A wrong label shows on every screen, and the user's own picture is theirs. | `ArtIndexTest`, `ArtSourcesTest`, `LabelCutTest`, `CatalogTest`, `ArtImagesTest`, `ArtStoreTest`, `ScraperTest`, `ArtServiceTest` |
| INV-17 | Scraping makes one request at a time within the sources' limits, never downloads an image twice, tries again after a failure (with a growing delay when the device has no validated network or nothing can be stored; online, a host that fails is passed over for the run and asked again at the next plan), resumes where it stopped, and never asks a source which game a file is. | The sources' terms are kept, and a flaky network costs nothing. | `ScrapingTest`, `ScraperTest`, `ArtSourcesTest`, `AbsencesTest`, `HttpFetchTest`, `ArtStoreTest`, `ScreenScraperTest`, `ScreenScraperFetchTest`, `VariantDownloadsTest`, `TextureTableTest`, `ArtServiceTest` |
| INV-18 | Only whole images are stored; a cut download leaves nothing; stored images (the user's own included) are found offline and never taken for orphans and deleted. | Art once there stays there. | `ArtStoreTest`, `ArtServiceTest` |
| INV-19 | Art sources' credentials appear in a URL at request time only: in no stored file and no trace. The game server's token is the one stored credential: in private storage only, sealed with an Android Keystore key that never leaves the device, left out of backups and device transfers; it is sent only as an `Authorization` header to the paired server's origin (no redirect followed), never in a URL, a trace or the wire to Godot. | A member's password never leaks. | `ScreenScraperFetchTest`, `HttpFetchTest`, `ScraperTest`, `TextureTableTest`, `VariantDownloadsTest`, `ServerSessionTest`, `ServerHttpTest`, `RommTest` |

## Screens and input

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-20 | No dead screen: from 0, 1, 2 or 3 consoles and after any seeded walk of pad presses (A and B at any moment) or of finger gestures, exactly one control has the focus, something visible takes the next press, the app wakes from rest on the first press, and every screen settles whole. | A screen that takes no press leaves the user stuck. | `live_screen_test.gd`, `touch_test.gd`, `screen_flow_test.gd`, `settings_test.gd`, `add_console_test.gd`, `waking_test.gd`, `resting_test.gd`, `consoles_screen_test.gd`, `console_edit_test.gd`, `disc_properties_test.gd`, `game_toss_test.gd`, `box_close_up_test.gd` |
| INV-21 | After any outcome of a launch (refused, started then back, never answered) the carousel shows again as it was; input pressed meanwhile acts on nothing and starts no second launch, and a launch it gave up on starts nothing afterwards. | Coming back from a game is never a surprise. | `game_launch_test.gd`, `linux_companion_test.gd`; `StartDeadlineTest`, `LateStartTest`, `CartouchePluginTest`; `android_services_test.gd`, `LauncherTest` |
| INV-22 | A finger never launches a game; only A does. | A stray tap must not start a game. | `touch_test.gd`, `finger_test.gd` |

## Wire and release

| Id | Invariant | Why | Tests |
|---|---|---|---|
| INV-23 | Everything the plugin sends to Godot, each getter's value, each answer and each signal, is one JSON text of a type declared in `Sent.kt`; the GDScript that reads it (`android_wire.gd`) is generated from those types, and a script that differs from them fails the build. | A value the JNI bridge does not convert reaches GDScript as an opaque object, and a reader written by hand drifts from what is sent. | `WireTest`, `WireScriptTest` |
| INV-24 | A release build contains no debug bridge and starts none, and the bridge never writes the user's library, settings or labels. | The remote control is a development tool, never a door into the user's data. | `bridge_security_test.gd` |


# Fork Release & Upstream Handoff

Notes for **Hakimba** (original creator of Cartouche) and **toenailClipperz789** (maintainer of the Linux fork)
covering everything shipped in `0.6.0` on branch **feat/v002-esde-scan** (built atop **feat/linux-desktop**).

## Overview of Additions (`0.5.1` to `0.6.0`)

1. **Native Linux desktop backend (`app/adapters/linux/`):**
   - `LinuxPlugin` (`app/adapters/linux/linux_plugin.gd`) implements the `AndroidServices` contract natively on Linux
     without requiring the Android plugin or demo fixture fallback.
   - `LinuxCatalog`, `LinuxScanner`, `LinuxPlayers`, `LinuxArt`, and `LinuxStore` handle platform loading, local ROM
     scanning, RetroArch and standalone emulator discovery, LaunchBox / libretro thumbnail caching, and `user://`
     persistence.
   - `LinuxDisc` parses PlayStation `SYSTEM.CNF` boot serials from `.iso` and stored-hunk `.chd` files; `LinuxCores`
     downloads recommended `x86_64` libretro cores and configures BIOS paths non-destructively via `--appendconfig`.
   - `LinuxScreenScraper` adds optional ScreenScraper `mediaJeu.php` lookup using `app/data/screenscraper/` tables
     when a user supplies a local key file.

2. **ES-DE scanning, onboarding & desktop UX (`app/screens/`, `app/carousel/`):**
   - `app/data/esde_folders.json` maps platforms to ES-DE folder aliases, loose-ROM extensions, preferred Linux
     cores/emulators, release eras, and RetroAchievements console IDs.
   - `OnboardingScreen` provides a 4-step setup wizard (ROM folder / ES-DE structure creation, BIOS folder, core
     downloads, RetroAchievements verification).
   - `ScanRootsScreen`, `EscapeMenuScreen`, `GameBrowserScreen`, `AppDrawerScreen`, `HiddenShelvesScreen`,
     `FileServerScreen` (using `LinuxFileServer`), and `LibraryCleanupScreen` (using `LinuxCleanup`) add desktop
     library management, `.desktop` / PC shortcut launching (`LinuxApps`, `LinuxPcGames`), LAN uploads, and cleanup.
   - `GameSidePanel` (`app/carousel/game_side_panel.tscn`) displays release metadata, playtime, and RetroAchievements
     progress (`LinuxRa`) on the games screen.
   - Desktop keyboard (WASD, Escape, PageUp/PageDown, F11 fullscreen), mouse-wheel scrolling, and the warm
     pink palette option (`Palette`) are wired across the UI, with full translations across all 7 `.po` files in
     `app/locale/`.

## Notes for Hakimba (Upstream Maintainer)

- **Clean upstream PR candidates:**
  - The base **feat/linux-desktop** commit (initial `LinuxPlugin`, `LinuxCatalog`, `LinuxScanner`, `LinuxPlayers`,
    `LinuxArt`, `LinuxStore`) can be reviewed independently of the newer `0.6.0` desktop shell additions.
  - Desktop swipe-vs-spin fix in `app/carousel/carousel_touch.gd`, `.po` translations in `app/locale/`, and
    `LinuxDisc` / `LinuxScanner` sheet deduplication are self-contained.
- **Engine template impact (`tools/godot/cartouche.gdbuild`):**
  - The desktop screens and HTTP helpers use `CheckButton`, `HSeparator`, `HTTPRequest`, and `Label3D`, which were
    previously listed in the disabled classes list of `tools/godot/cartouche.gdbuild`. They have been re-enabled there so
    `scripts/build.sh` passes cleanly and any rebuilt custom Android template includes them.
- **Fork-only items:**
  - `UpdateChecker` (`app/adapters/linux/update_checker.gd`) checks GitHub Releases on the fork repository; reset or
    disable that URL if cherry-picking into upstream.
  - `AppDrawerScreen`, `FileServerScreen`, `LinuxPcGames`, and `pink_mode` in `Backdrop` / `Palette` are fork-driven
    desktop additions rather than core Android handheld features.

## Notes for toenailClipperz789 (Fork Maintainer)

- **Automated releases (`.github/workflows/release.yml`):**
  - Pushing a `v*` tag (such as `v0.6.0`) or running the workflow manually verifies docs, `gdlint`, Kotlin checks, and
    the GDScript test suite, then builds and attaches both:
    - **Linux `x86_64` AppImage** via `scripts/export_appimage.sh` and the `Linux` preset in `app/export_presets.cfg`.
    - **Android `arm64` APK** via `scripts/export_apk.sh`.
- **Android signing secrets (repository settings):**
  - If the release keystore secrets (GODOT_ANDROID_KEYSTORE_RELEASE_BASE64, GODOT_ANDROID_KEYSTORE_RELEASE_USER, and
    GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD) are set in GitHub Actions secrets, CI exports a release-signed APK;
    otherwise it falls back to exporting a debug-signed APK so every tag still publishes both artifacts.
  - Optional ScreenScraper build credentials (`SCREENSCRAPER_DEVID`, `SCREENSCRAPER_DEVPASSWORD`,
    `SCREENSCRAPER_SOFTNAME`) can also be provided as repository secrets.
- **Local packaging commands:**
  - Linux AppImage (requires Godot 4.7.2 export templates and `appimagetool`): `scripts/export_appimage.sh`
  - Android APK (requires JDK 17, Android SDK 36, and Godot Android export templates): `scripts/build.sh`

# SPDX-License-Identifier: GPL-3.0-or-later
class_name AndroidServices
extends Node
## Typed access to Cartouche's Kotlin plugin (`kotlin/android`), registered as the `Android`
## autoload. This is the only file that talks to the plugin: it reads the JSON text the plugin sends
## into the typed values of [AndroidWire], which everything else gets.
##
## Getters answer at once, and [method prepare_tables] only starts its work. Operations are coroutines
## (`await Android.pick_folder()`), and [AndroidServices.Asked] asks one early. Without the
## plugin (editor, desktop), [DesktopPlugin] answers in its place, in the same JSON.

## Looking for the games' art went on: [param change] tells how, and the art just found or the
## game just found to have none, if any.
signal art_changed(change: ArtChange)
## One of the images [method label_variants] listed, not downloaded then, was downloaded or could
## not be.
signal label_variant_downloaded(variant: LabelVariant)
## The label of a game on screen downloads, or is done downloading: [param download] tells how far.
signal art_progress(download: LabelDownload)
## The battery's level, or whether the device is plugged in, changed.
signal battery_changed(battery: Battery)
## The second screen of a dual-screen device came or went: its size in pixels and its density, none once it is gone.
signal second_screen_changed(surface: SecondSurface)
## A finger was pressed, moved or released on the second screen.
signal second_screen_touched(touch: Touch)
## An answer told the games not seen yet, as the plugin now marks them.
signal arrivals_told(arrivals: Arrivals)
## Where the server's games stand changed: a download started, ended or was put in, or the player asked for a change.
signal server_downloads_changed(downloads: ServerDownloads)
## How far the download under way is, told ten times a second at most, apart from its changes of state.
signal server_progress_changed(progress: ServerProgress)
## Where the device stands with the player's game server changed: a pairing went on, or the server was read again.
signal server_link_changed(link: ServerLink)
## The game server's games were read again.
signal server_shelf_changed(shelf: ServerShelf)
## Pictures of a server game's box were found ([method server_art]): the game with those it has.
signal server_art_found(game: ServerGame)
## A read of the game server changed what it holds that the player has not seen yet.
signal server_arrivals_changed(arrivals: ServerArrivals)
## Every operation's answer, read from its JSON; callers await the one carrying their request id.
signal _answered(payload: Dictionary)

const _SINGLETON := &"CartoucheAndroid"
const _PLATFORM_DEFINITIONS := "res://data/platforms/daijishou"
## Cartouche's own definitions, for platforms Daijishō has none of or names otherwise.
const _OWN_PLATFORM_DEFINITIONS := "res://data/platforms/cartouche"
const _PLATFORM_PROFILES := "res://data/platforms/profiles.json"
## Where each emulator keeps its saves, which the save sync reads.
const _SAVES := "res://data/platforms/saves.json"
const _DATA_FOLDERS := "res://data/scan/data_folders.json"
const _CURTAINS := "res://data/launch/curtains.json"
## A start asked now that could only begin after this long is refused (`too_late`); the carousel
## stops waiting for it half a second later ([constant GameLaunch.WAIT_TIMEOUT_S]).
const START_WITHIN_S := 4.5
## Texts longer than this have their reading traced: a library's.
const _TRACED_CHARACTERS := 10000
const Result := AndroidWire.Result
const Folder := AndroidWire.Folder
const Battery := AndroidWire.Battery
const SecondSurface := AndroidWire.SecondSurface
const Touch := AndroidWire.Touch
const BackdropAnswer := AndroidWire.BackdropAnswer
const Platform := AndroidWire.Platform
const Player := AndroidWire.Player
const CatalogSummary := AndroidWire.CatalogSummary
const OfferedConsole := AndroidWire.OfferedConsole
const Placed := AndroidWire.Placed
const Pick := AndroidWire.Pick
const FolderList := AndroidWire.FolderList
const PlatformSetup := AndroidWire.PlatformSetup
const Game := AndroidWire.Game
const Shelf := AndroidWire.Shelf
const Browse := AndroidWire.Browse
const Group := AndroidWire.Group
const Library := AndroidWire.Library
const LibraryAnswer := AndroidWire.LibraryAnswer
const ScanReport := AndroidWire.ScanReport
const PreviewAnswer := AndroidWire.PreviewAnswer
const SettingsAnswer := AndroidWire.SettingsAnswer
const ScanAnswer := AndroidWire.ScanAnswer
const Arrivals := AndroidWire.Arrivals
const ArrivalsAnswer := AndroidWire.ArrivalsAnswer
const RefreshAnswer := AndroidWire.RefreshAnswer
const Art := AndroidWire.Art
const ArtProgress := AndroidWire.ArtProgress
const ArtChange := AndroidWire.ArtChange
const LabelDownload := AndroidWire.LabelDownload
const LabelVariant := AndroidWire.LabelVariant
const LabelVariants := AndroidWire.LabelVariants
const Renamed := AndroidWire.Renamed
const LabelPicture := AndroidWire.LabelPicture
const ArtAnswer := AndroidWire.ArtAnswer
const ServerShelf := AndroidWire.ServerShelf
const ServerGame := AndroidWire.ServerGame
const ServerDownloads := AndroidWire.ServerDownloads
const ServerFetch := AndroidWire.ServerFetch
const ServerProgress := AndroidWire.ServerProgress
const ServerLink := AndroidWire.ServerLink
const ServerTest := AndroidWire.ServerTest
const LaunchCheck := AndroidWire.LaunchCheck
const ServerConsoles := AndroidWire.ServerConsoles
const ServerConsole := AndroidWire.ServerConsole
const ServerIcon := AndroidWire.ServerIcon
const ServerArrivals := AndroidWire.ServerArrivals

## The catalog, loaded when the app starts.
var catalog := CatalogSummary.new({})
## The library's revision, as the latest answer told it: one more at each write of the plugin.
var library_revision := 0

var _plugin: Object = Engine.get_singleton(_SINGLETON) if Engine.has_singleton(_SINGLETON) else DesktopPlugin.new()
var _last_request_id := 0
## The system's font list, read on a worker while the main scene loads (nothing shapes text before the
## tree starts): read on first need instead, by the first text with a letter its font lacks, such as a
## Japanese title, it stalls that frame (about 200 ms on a handheld).
var _system_fonts_read := WorkerThreadPool.add_task(OS.get_system_fonts)


func _init() -> void:
	# Connected as the services are made, the desktop stand-in's as the plugin's: a test's services skip [method _ready].
	if _plugin.has_signal(&"server_downloads"):
		_plugin.connect(&"server_downloads", func(text: String) -> void:
			server_downloads_changed.emit(ServerDownloads.new(_object(text))))
	if _plugin.has_signal(&"server_progress"):
		_plugin.connect(&"server_progress", func(text: String) -> void:
			server_progress_changed.emit(ServerProgress.new(_object(text))))
	if _plugin.has_signal(&"server_link_changed"):
		_plugin.connect(&"server_link_changed", func(text: String) -> void: server_link_changed.emit(ServerLink.new(_object(text))))
	if _plugin.has_signal(&"server_shelf_changed"):
		_plugin.connect(&"server_shelf_changed", func(text: String) -> void: server_shelf_changed.emit(ServerShelf.new(_object(text))))
	if _plugin.has_signal(&"server_art"):
		_plugin.connect(&"server_art", func(text: String) -> void: server_art_found.emit(ServerGame.new(_object(text))))
	if _plugin.has_signal(&"server_arrivals_changed"):
		_plugin.connect(&"server_arrivals_changed", func(text: String) -> void:
			server_arrivals_changed.emit(ServerArrivals.new(_object(text))))


func _enter_tree() -> void:
	WorkerThreadPool.wait_for_task_completion(_system_fonts_read)


func _ready() -> void:
	if is_available():
		_plugin.connect(&"answered", func(text: String) -> void: _answered.emit(_object(text)))
		_plugin.connect(&"art_changed", func(text: String) -> void: art_changed.emit(ArtChange.new(_object(text))))
		_plugin.connect(&"art_progress", func(text: String) -> void: art_progress.emit(LabelDownload.new(_object(text))))
		_plugin.connect(&"label_variant_downloaded", func(text: String) -> void:
			label_variant_downloaded.emit(LabelVariant.new(_object(text))))
		_plugin.connect(&"battery_changed", func(text: String) -> void: battery_changed.emit(Battery.new(_object(text))))
		if _plugin.has_signal(&"second_screen_changed"):
			_plugin.connect(&"second_screen_changed", func(text: String) -> void:
				second_screen_changed.emit(SecondSurface.new(_object(text))))
			_plugin.connect(&"second_screen_touched", func(text: String) -> void:
				for touch in AndroidWire.Touches.new(_object(text)).touches:
					second_screen_touched.emit(touch))
	else:
		_plugin.connect(&"art_changed", func(text: String) -> void: art_changed.emit(ArtChange.new(_object(text))))
		(_plugin as DesktopPlugin).load_snapshot(Diagnostics.argument("snapshot"))
		(_plugin as DesktopPlugin).start_with_backdrop(Diagnostics.argument("backdrop"), Diagnostics.argument("pixel-veil"))
		(_plugin as DesktopPlugin).start_with_arrivals(Diagnostics.argument("new-games"))
		(_plugin as DesktopPlugin).start_with_server_arrivals(Diagnostics.argument("new-server-games"))
		(_plugin as DesktopPlugin).start_unreadable(Diagnostics.flag("library-unreadable"))
	if OS.has_feature("android"):
		AndroidButtons.follow_android(func(guid: String) -> String: return _query(&"padMapping", [guid], ""))
	_load_catalog()


func is_available() -> bool:
	return _plugin is not DesktopPlugin


## Whether the desktop shows a snapshot of a device's data (`--snapshot=DIR`).
func has_snapshot() -> bool:
	return _plugin is DesktopPlugin and (_plugin as DesktopPlugin).has_snapshot()


## Loads the bundled platform definitions, profiles, data folders and curtain times into the plugin, once. The
## plugin reads a platform's tables (`res://data/titles`, `art`, `prints`, `screenscraper`) itself, off this thread,
## as the platform first needs them.
func _load_catalog() -> void:
	var started := Time.get_ticks_usec()
	var profiles := FileAccess.get_file_as_string(_PLATFORM_PROFILES)
	var definitions := platform_definitions()
	var data_folders := FileAccess.get_file_as_string(_DATA_FOLDERS)
	var curtains := FileAccess.get_file_as_string(_CURTAINS)
	var saves := FileAccess.get_file_as_string(_SAVES)
	var read := Time.get_ticks_usec()
	# The platforms with a console model, the one source of what a person may add, and the models not ready yet.
	var supported := PackedStringArray(Appearance.defaults(ConsoleManifest.found()).keys())
	var coming := PackedStringArray(ConsoleManifest.found().filter(func(model: ConsoleManifest) -> bool:
		return model.is_coming()).map(ConsoleManifest.folder_of))
	catalog = CatalogSummary.new(_object(_query(&"loadCatalog",
		[definitions, profiles, data_folders, curtains, saves, supported, coming])))
	if Diagnostics.enabled:
		Diagnostics.trace("plugin", "catalog read in %.1f ms, loaded in %.1f ms" % [(read - started) / 1000.0,
			(Time.get_ticks_usec() - read) / 1000.0])


## Installed players of [param platform_id], in definition order.
func installed_players(platform_id: String) -> Array[Player]:
	return AndroidWire.Players.new(_object(_query(&"installedPlayers", [platform_id]))).players


## What the carousel shows of [param platform_id]'s shelf (see [Browse]): the games found for
## [param typed], or with nothing typed the index by `title` or `region` ([param order]).
func browse(platform_id: String, order: StringName, typed: String) -> Browse:
	return Browse.new(_object(browse_text(platform_id, order, typed)))


## [method browse]'s answer as the plugin gives it.
func browse_text(platform_id: String, order: StringName, typed: String) -> String:
	return _query(&"browse", [platform_id, String(order), typed])


## Where the words of [param typed] are in the title of the game at [param position] of
## [param platform_id]'s shelf, as (start, length) in characters; none when it is not found.
func title_marks(platform_id: String, position: int, typed: String) -> Array[Vector2i]:
	var marks: Array[Vector2i] = []
	for mark in AndroidWire.Marks.new(_object(_query(&"titleMarks", [platform_id, position, typed]))).marks:
		marks.append(Vector2i(mark.start, mark.length))
	return marks


## What the shelf of [param platform_id]'s boxes on the server shows, as [method browse] does for its games, its index
## also by state (`state`: what the device holds of each game).
func browse_server(platform_id: String, order: StringName, typed: String) -> Browse:
	return Browse.new(_object(_query(&"browseServer", [platform_id, String(order), typed])))


## Where the words of [param typed] are in the title of the box at [param position] of [param platform_id]'s shelf of
## boxes, as [method title_marks] tells them.
func server_title_marks(platform_id: String, position: int, typed: String) -> Array[Vector2i]:
	var marks: Array[Vector2i] = []
	for mark in AndroidWire.Marks.new(_object(_query(&"serverTitleMarks", [platform_id, position, typed]))).marks:
		marks.append(Vector2i(mark.start, mark.length))
	return marks


## Whether a curtain can hide an emulator until its game shows: Cartouche may display over other
## apps.
func curtain_allowed() -> bool:
	return JSON.parse_string(_query(&"curtainAllowed", [], "false")) == true


## The backdrop stored, at once: the first frame is drawn on it.
func backdrop() -> BackdropAnswer:
	return BackdropAnswer.new(_object(_query(&"backdrop", [])))


func battery() -> Battery:
	return Battery.new(_object(_query(&"battery", [])))


## Whether the device has a second screen of its own, used or not; a TV plugged in is none.
func has_second_screen() -> bool:
	return AndroidWire.SecondScreenHeld.new(_object(_query(&"hasSecondScreen", []))).held


## Shows the second screen of a dual-screen device, or hides it: [signal second_screen_changed]
## tells when it can be drawn on.
func use_second_screen(used: bool) -> void:
	_query(&"useSecondScreen", [used])


## Shows [param pixels], an RGBA image of [param size], on the second screen. Not traced: a frame
## is megabytes.
func draw_second_screen(pixels: PackedByteArray, size: Vector2i) -> void:
	if _answers(&"drawSecondScreen"):
		_plugin.call(&"drawSecondScreen", pixels, size.x, size.y)


## Debug builds: the arguments the app was started with (see `launchArguments` in the plugin).
func launch_arguments() -> PackedStringArray:
	var parsed: Variant = JSON.parse_string(_query(&"launchArguments", [], "[]"))
	var arguments: Array = parsed if parsed is Array else []
	return PackedStringArray(arguments)


## Opens the system screen letting Cartouche display over other apps, for the curtain.
func request_curtain_permission() -> Result:
	return Result.new(await _request(&"requestCurtainPermission"))


## Opens the system folder picker; answers once the user granted a folder or gave up.
func pick_folder() -> Pick:
	return Pick.new(await _request(&"pickFolder"))


## Folders whose access survived until now.
func persisted_folders() -> FolderList:
	return FolderList.new(await _request(&"persistedFolders"))


## The library, read from its file on first use, with the art stored for its games; looking for
## the others' art starts, as [signal art_changed] tells.
func library() -> LibraryAnswer:
	return _typed(await _request(&"library"))


## Stores the choices made for [param platform_id].
func set_up_platform(platform_id: String, setup: PlatformSetup) -> LibraryAnswer:
	return LibraryAnswer.new(await _request(&"setUpPlatform", [platform_id, setup.to_wire()]))


## Looks for the art of [param games] (the game on screen and its neighbours) before the others'.
func art_focus(games: Array[AndroidServices.Game]) -> void:
	var ids := PackedStringArray()
	for game in games:
		ids.append(game.id)
	_query(&"artFocus", [ids])


## Hands the memory the app freed back to the system: as the screen comes to rest, and as the app leaves the screen.
func release_memory() -> void:
	_query(&"releaseMemory", [])


## Prepares in the background what looking at a folder of [param platform_id] needs (its tables, read and
## indexed), as a console is about to be added or changed.
func prepare_tables(platform_id: String) -> void:
	_query(&"prepareTables", [platform_id])


## How many games a scan of [param platform_id] with [param setup] would find, without saving
## anything; its scan after [method set_up_platform] finds the same.
func preview_platform(platform_id: String, setup: PlatformSetup) -> PreviewAnswer:
	return PreviewAnswer.new(await _request(&"previewPlatform", [platform_id, setup.to_wire()]))


func settings() -> SettingsAnswer:
	return SettingsAnswer.new(await _request(&"settings"))


## Stores [param value] as the setting [param key] (as [SettingsAnswer] names both): a choice's name, a switch's
## bool or a level's int, sent as [method @GlobalScope.str] writes it. The plugin refuses a key or a value its
## settings do not declare; a preferred region changed looks again for the labels it changes, as
## [signal art_changed] tells.
func save_setting(key: StringName, value: Variant) -> Result:
	return Result.new(await _request(&"saveSetting", [String(key), str(value)]))


## Scans the folder of [param platform_id] and replaces its games.
func scan_platform(platform_id: String) -> ScanAnswer:
	return ScanAnswer.new(await _request(&"scanPlatform", [platform_id]))


## Reads the folder of [param platform_id] again, the user not asking: its games change as a scan's, and those it
## brings are marked as new.
func refresh_platform(platform_id: String) -> RefreshAnswer:
	return RefreshAnswer.new(await _request(&"refreshPlatform", [platform_id]))


## The user entered [param platform_id]'s console: it announces no new game any more ([signal arrivals_told]).
func enter_console(platform_id: String) -> ArrivalsAnswer:
	return ArrivalsAnswer.new(await _request(&"enterConsole", [platform_id]))


## The user left [param game] on its shelf: it is not new any more ([signal arrivals_told]).
func leave_game(game: Game) -> ArrivalsAnswer:
	return ArrivalsAnswer.new(await _request(&"leaveGame", [game.id]))


## The library as the plugin now stores it.
func current_library() -> LibraryAnswer:
	return LibraryAnswer.new(await _request(&"currentLibrary"))


## Removes [param platform_id] from the library: its choices, games and art, and the access to its
## folder unless another platform uses it. The game files stay.
func remove_platform(platform_id: String) -> LibraryAnswer:
	return LibraryAnswer.new(await _request(&"removePlatform", [platform_id]))


## Remembers [param game] as the selected game of its platform, and that platform as the one shown.
func select_game(game: Game) -> Result:
	return Result.new(await _request(&"selectGame", [game.id]))


## Debug builds only: replaces the library with a made-up one of [param games] games, spread over
## the platforms or all on [param platform_id], stored apart from the user's, for measuring at
## scale.
func use_demo_library(games: int, platform_id := "") -> LibraryAnswer:
	return _typed(await _request(&"useDemoLibrary", [games, platform_id]))


## The games of the player's game server, shown as boxes on the shelf above each console's games: a demo library's
## made-up one, none otherwise.
func server_shelf() -> ServerShelf:
	return ServerShelf.new(await _request(&"serverShelf"))


## Looks for the pictures of the boxes of [param games] (one console's, come near the middle of its shelf) in the art
## sources; [signal server_art_found] tells each game whose pictures were found.
func server_art(games: Array[ServerGame]) -> void:
	var ids := PackedStringArray()
	for game in games:
		ids.append(str(game.id))
	_query(&"serverArt", [games[0].platform_id, ids])


## The shelf of [param platform_id]'s boxes opened: it announces no new game any more, as the marks answered say. The
## folders the downloads wrote into are looked at again ([signal server_downloads_changed] tells a game whose file is
## gone as only on the server), and the labels of its games downloading or downloaded are told again
## ([signal server_art_found]).
func server_shelf_opened(platform_id: String) -> ServerArrivals:
	return ServerArrivals.new(_object(_query(&"serverShelfOpened", [platform_id])))


## What the game server holds that the player has not seen yet; [signal server_arrivals_changed] then tells each change
## a read of the server makes.
func server_arrivals() -> ServerArrivals:
	return ServerArrivals.new(_object(_query(&"serverArrivals", [])))


## The player moved past [param game]'s box: it is not new any more.
func leave_server_game(game: ServerGame) -> Result:
	return Result.new(await _request(&"leaveServerGame", [game.platform_id, str(game.id)]))


## The player went up to the server's consoles: none of them is new any more, as the marks answered say.
func server_consoles_opened() -> ServerArrivals:
	return ServerArrivals.new(_object(_query(&"serverConsolesOpened", [])))


## Where the device stands with the player's game server; [signal server_link_changed] then tells each change.
func server_link() -> ServerLink:
	return ServerLink.new(_object(_query(&"serverLink", [])))


## Starts pairing the RomM server at [param address]: the code to approve in its web page (`waiting`), or why it
## cannot (`bad_address`, `server_unreachable`, `not_a_server`); [signal server_link_changed] then tells how it ends.
func pair_server(address: String) -> ServerLink:
	return ServerLink.new(await _request(&"pairServer", [address]))


## Opens the system's picker for what [param check] asks: the console's games folder, where its emulator keeps its saves,
## or the emulator's own saves folder; answers once the folder is kept writable, or why not.
func pick_save_folder(check: LaunchCheck) -> Result:
	var console := check.platform if check.ask == &"console" else ""
	return Result.new(await _request(&"pickSaveFolder", [check.emulator, console]))


## The player's "Test" of the RomM server at [param address], before pairing it: its version, and whether the server
## paired, when it is that one, still accepts the device (`answered`, `accepted`, `refused`); or why it cannot be paired,
## as [method pair_server] fails.
func test_server(address: String) -> ServerTest:
	return ServerTest.new(await _request(&"testServer", [address]))


## The pairing page was left: its polls stop.
func stop_pairing() -> void:
	_query(&"stopPairing", [])


## Forgets the game server, its token and its games.
func forget_server() -> ServerLink:
	return ServerLink.new(_object(_query(&"forgetServer", [])))


## Where the server's games stand now; [signal server_downloads_changed] then tells each change.
func server_downloads() -> ServerDownloads:
	return ServerDownloads.new(_object(_query(&"serverDownloads", [])))


## The player asks for [param games] of one console, in their order, at once: downloaded after those asked before,
## those only on the server or failed.
func ask_downloads(games: Array[ServerGame]) -> void:
	_downloads_changed(&"askDownloads", games)


## The player takes [param games] back, waiting or downloading: only on the server again.
func cancel_downloads(games: Array[ServerGame]) -> void:
	_downloads_changed(&"cancelDownloads", games)


## The player puts [param games], downloaded, in their games; [signal server_downloads_changed] tells once each is in.
func put_in_games(games: Array[ServerGame]) -> void:
	_downloads_changed(&"putInGames", games)


## Every game of [param platform_id] the server holds that can come, asked for and put in by itself once whole, whatever
## the setting "After a download": a console just added from the server's consoles.
func ask_console(platform_id: String) -> void:
	server_downloads_changed.emit(ServerDownloads.new(_object(_query(&"askConsole", [platform_id]))))


## The server's consoles holding games, in its order, each where it stands for the player.
func server_consoles() -> ServerConsoles:
	return ServerConsoles.new(await _request(&"serverConsoles"))


## RomM's icon of the console [param slug], as a picture file; `no_icon` when the server has none.
func server_icon(slug: String) -> ServerIcon:
	return ServerIcon.new(await _request(&"serverIcon", [slug]))


## The images the art sources have for [param game]'s label, every one of both sources, each with
## its region and source, in the order they are tried; those not downloaded yet then arrive
## through [signal label_variant_downloaded].
func label_variants(game: Game) -> LabelVariants:
	return LabelVariants.new(await _request(&"labelVariants", [game.id]))


## Shows the image of [param region] at [param source] (downloaded, as [method label_variants]
## names them) on [param game]'s label from now on.
func choose_label(game: Game, region: String, source: String) -> ArtAnswer:
	return ArtAnswer.new(await _request(&"chooseLabel", [game.id, region, source]))


## Shows [param game] as [param shown] from now on (trimmed, cut at 80 characters), or as its own
## title again when [param shown] is blank.
func rename_game(game: Game, shown: String) -> Renamed:
	return Renamed.new(await _request(&"renameGame", [game.id, shown]))


## Shows the consoles of [param platform_ids] in that order from now on, after a restart too.
func order_consoles(platform_ids: PackedStringArray) -> Result:
	return Result.new(await _request(&"orderConsoles", [platform_ids]))


## Puts [param platform_id]'s console at [param gap] among the others as the consoles screen
## shows them, the others keeping their order: [param gap] counts from 0 to their number. The
## answer carries the order of all the consoles; a gap out of range or a console not in the library
## keeps the order (codes `gap_out_of_range`, `not_in_library`).
func place_console(platform_id: String, gap: int) -> Placed:
	return Placed.new(await _request(&"placeConsole", [platform_id, gap]))


## Opens the system's picker on images, for a picture of the user's own to put on a label; the app
## keeps a copy of the one picked, to be framed. Cancelled when the user leaves the picker.
func pick_label_picture() -> LabelPicture:
	return LabelPicture.new(await _request(&"pickLabelPicture"))


## Shows the picture picked last on [param game]'s label from now on, as [param framing] frames it.
func keep_own_label(game: Game, framing: LabelFraming) -> ArtAnswer:
	return ArtAnswer.new(await _request(&"keepOwnLabel", [game.id, framing.zoom, framing.centre.x, framing.centre.y,
		framing.proportion]))


## Whether disc [param disc] of [param game] can launch (its emulator is installed, its file still
## there), with the failure [method launch_game] would give, and the folder to ask the player for
## first ([method pick_save_folder]); starts and stops nothing. Rehearsing (see [method launch_game]),
## every game can: the insertion plays.
func check_launch(game: Game, disc: int) -> LaunchCheck:
	if _rehearsing():
		return LaunchCheck.new({"ok": true})
	return LaunchCheck.new(await _request(&"checkLaunch", [{"game_id": game.id, "disc": disc}]))


## Launches disc [param disc] (0 for the first, as [member Game.last_disc] counts) of [param game], hiding the
## emulator under a black curtain until its game shows when [method curtain_allowed]. Debug builds
## started with `--launch=rehearse` start nothing and fail with `rehearsed`: the insertion plays
## whether an emulator is installed or not, then the carousel shows again. Fails with `too_late`
## when the emulator could only start after [constant START_WITHIN_S]: it is not started.
func launch_game(game: Game, disc: int) -> Result:
	if _rehearsing():
		return Result.new({"ok": false, "code": Result.REHEARSED})
	return Result.new(await _request(&"launchGame", [{"game_id": game.id, "disc": disc, "within_ms": int(START_WITHIN_S * 1000)}]))


func _rehearsing() -> bool:
	return Diagnostics.argument("launch") == "rehearse"


## The definition files sent to the plugin, Daijishō's and Cartouche's own, by file name: one of Cartouche's
## replaces Daijishō's of the same name.
static func platform_definitions() -> Dictionary:
	return _files_in(_PLATFORM_DEFINITIONS, ".json").merged(_files_in(_OWN_PLATFORM_DEFINITIONS, ".json"), true)


## `{file name: text}` for the files of [param folder] ending with [param extension].
static func _files_in(folder: String, extension: String) -> Dictionary:
	var texts := {}
	for file_name: String in DirAccess.get_files_at(folder):
		if file_name.ends_with(extension):
			texts[file_name] = FileAccess.get_file_as_string(folder.path_join(file_name))
	return texts


## Asks the plugin for its JSON text; [param nothing] when it is the desktop stand-in and that has no answer.
func _query(method: StringName, args: Array, nothing := "{}") -> String:
	var answered: Variant = _plugin.callv(method, args) if _answers(method) else nothing
	var value := str(answered) if answered != null else nothing
	# The catalog's arguments are whole data files, a shelf's view thousands of positions: not
	# worth formatting (the plugin traces the view's size).
	if Diagnostics.enabled and method not in [&"loadCatalog", &"browse"]:
		Diagnostics.trace("plugin", "%s%s = %s" % [method, args, value])
	return value


func _downloads_changed(method: StringName, games: Array[ServerGame]) -> void:
	if games.is_empty():
		return
	var ids := PackedStringArray()
	for game in games:
		ids.append(str(game.id))
	server_downloads_changed.emit(ServerDownloads.new(_object(_query(method, [games[0].platform_id, ids]))))


## The library answer read into its typed objects, timed: the start's library and the demo's.
func _typed(payload: Dictionary) -> LibraryAnswer:
	var started := Time.get_ticks_usec()
	var answer := LibraryAnswer.new(payload)
	Diagnostics.trace("library", "%d games typed in %.1f ms" % [answer.library.games.size(),
		(Time.get_ticks_usec() - started) / 1000.0])
	return answer


## Calls an operation (its first argument is the request id) and waits for its answer: the plugin
## answers later through [signal _answered], the desktop stand-in at once, or fails as unavailable.
func _request(method: StringName, args: Array = []) -> Dictionary:
	if not _answers(method):
		return {"ok": false, "code": Result.UNAVAILABLE, "detail": "Android plugin not loaded"}
	_last_request_id += 1
	var id := _last_request_id
	var started := Time.get_ticks_msec()
	if Diagnostics.enabled:
		Diagnostics.trace("plugin", "#%d %s%s" % [id, method, args])
	var at_once: Variant = _plugin.callv(method, [id] + args)
	var payload: Dictionary = _object(str(at_once)) if at_once is String else await _answer_to(id)
	if Diagnostics.enabled:
		var elapsed := Time.get_ticks_msec() - started
		# The library and its labels would cost as much to trace as their games: their counts stand for them.
		var shown := payload.duplicate()
		for key: String in ["library", "art", "absent"]:
			shown.erase(key)
		var sent: Dictionary = payload.get("library", {})
		var games: Array = sent.get("games", [])
		# A list of labels, or the one label of an answer about a single game.
		var art: Array = [payload["art"]] if payload.get("art") is Dictionary else payload.get("art", [])
		Diagnostics.trace("plugin", "#%d answered in %d ms, %d games, %d labels: %s" % [id, elapsed, games.size(),
			art.size(), shown])
	_took(payload)
	return payload


## What any answer tells besides its own result, read as it comes, before the code awaiting it goes on: the library's
## revision, and the games not seen yet when the request changed them.
func _took(payload: Dictionary) -> void:
	library_revision = payload.get("revision", library_revision)
	if payload.has("arrivals"):
		var arrivals: Dictionary = payload["arrivals"]
		arrivals_told.emit(Arrivals.new(arrivals))


## The object [param text] holds, read once it has crossed; none when it holds no object.
static func _object(text: String) -> Dictionary:
	var started := Time.get_ticks_usec()
	var parsed: Variant = JSON.parse_string(text)
	var read: Dictionary = parsed if parsed is Dictionary else {}
	if Diagnostics.enabled and text.length() > _TRACED_CHARACTERS:
		# A library's parse is traced apart: `scripts/bench.sh` measures it.
		Diagnostics.trace("library" if read.has("library") else "plugin", "%d characters read in %.1f ms" % [text.length(),
			(Time.get_ticks_usec() - started) / 1000.0])
	return read


func _answer_to(id: int) -> Dictionary:
	var payload: Dictionary = await _answered
	while payload.get("request_id") != id:
		payload = await _answered
	return payload


## Whether [member _plugin] answers [param method]: the plugin answers every call, its desktop stand-in only
## those it has a method for.
func _answers(method: StringName) -> bool:
	return _plugin is not DesktopPlugin or _plugin.has_method(method)


## An answer asked for now, with one of these operations, and taken later, once other work is done:
## the plugin answers meanwhile.
class Asked:
	signal arrived
	var value: Variant
	var has_arrived := false

	func _init(asking: Callable) -> void:
		_settle(asking)

	## The answer, once it has arrived.
	func taken() -> Variant:
		if not has_arrived:
			await arrived
		return value

	func _settle(asking: Callable) -> void:
		value = await asking.call()
		has_arrived = true
		arrived.emit()

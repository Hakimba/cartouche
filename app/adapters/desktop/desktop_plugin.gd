# SPDX-License-Identifier: GPL-3.0-or-later
class_name DesktopPlugin
extends RefCounted
## Stands for the Kotlin plugin where there is none (editor, desktop): [AndroidServices] calls it as it calls the
## plugin, with the plugin's method names, and it answers in the plugin's JSON text. It answers from the desktop demo
## ([constant DEMO]), a snapshot of a device's data (`--snapshot=DIR`, debug builds) and the choices made since the
## app started; an operation answers at once. A call it has no method for gets nothing: an empty value, or an
## operation failing as `unavailable`.

## The made-up server's downloads changed state by themselves ([method serverDownloads]).
signal server_downloads(text: String)
## The made-up server's download under way went further.
signal server_progress(text: String)
## The made-up server's pairing went on ([method pairServer]).
signal server_link_changed(text: String)
## A game put in from the server has its label, as the plugin's look finds it kept ahead ([method refreshPlatform]).
signal art_changed(text: String)

## The catalog, a demo library and the add form's story as the plugin sends them: see `DesktopDemoTest.kt`, which
## keeps it up to date.
const DEMO := "res://dev/demo/desktop.json"
## The demo's made-up game server as the core records it (`ServerRecord.kt`), kept up to date by the same test.
const SERVER := "res://dev/demo/server.json"
const _VARIANTS := "user://console-variants.json"
const _APPROVED_S := 3.0
## The made-up server's icon of its console `neogeo` (the other consoles Cartouche does not take have none): a plain
## drawing of a console, as RomM's icons are, kept in the run's own data as the plugin keeps the server's.
const _ICONS := {"neogeo": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 140">'
	+ '<rect x="10" y="30" width="180" height="80" rx="18" fill="#2d2a33"/>'
	+ '<rect x="24" y="44" width="70" height="20" rx="4" fill="#d9c23a"/><circle cx="140" cy="72" r="14" fill="#c8402e"/>'
	+ '<circle cx="168" cy="72" r="10" fill="#3a7bc8"/><rect x="24" y="80" width="40" height="14" rx="3" fill="#8c8794"/>'
	+ '</svg>'}
## The made-up player of every console, while the demo holds no form story: a console of the server can be added.
const _DEMO_PLAYER := {"id": "demo", "name": "Demo emulator", "emulator_name": "Demo emulator", "extensions": []}

## The desktop demo as read once; empty until then, or without the file.
static var _demo := {}

var _snapshot := {}
## The settings as the plugin sends them, a fresh install's ([method settings_of] the demo's) until changed.
var _settings := {"ok": true}.merged(settings_of(demo("settings")))
## The library as the choices made since the app started left it; empty until one is made.
var _current := {}
var _story := {}
var _story_read := false
## Debug builds: how many games the next re-read of each console brings, by platform id (`--new-games=gba:2`).
var _arriving: Dictionary[String, int] = {}
## The games not seen yet, as the plugin sends them.
var _arrivals := {"unseen": PackedStringArray(), "announced": {}}
## The made-up server's games and consoles not seen yet, as the plugin sends them (`--new-server-games`).
var _server_arrivals := {"unseen": {}, "announced": {}, "consoles": PackedStringArray()}
## Debug builds: why the stored library could not be read, as the plugin tells it at start; none when it could.
var _load_problem := ""
## The server served, as the core recorded it (`ServerRecord.kt`): its shelf, its downloads at start, how they go on
## ([code]server_transfer[/code]: [code]tick_ms[/code], [code]step[/code], [code]fails_at[/code], how many at once
## ([code]at_once[/code]), the games [code]failing[/code] half-way the first time, as `DemoTransfer.kt` has them) and
## its search.
var _server := {}
## Its games not only on the server, as the plugin sends them, by [method _key]; the games asked for in turn (the first
## ones downloading, [method _under_way]); those failing half-way the first time; how a download goes on; those put in
## by themselves once downloaded, a whole console's ([method askConsole]).
var _fetches := {}
var _by_itself: Array[String] = []
var _asked: Array[String] = []
var _failing: Array[String] = []
var _transfer := {}
var _ticking := false
## The server's games put in each console's games since its last read, by platform id.
var _put_in: Dictionary[String, Array] = {}
## Where the device stands with the made-up server, as the plugin sends it ([method pairServer]).
var _link := {"state": "none"}
## The address paired or tried last.
var _last_address := ""


## A copy of part [param key] of the desktop demo, or none without the file. Exports ship it: on a device, the debug
## bridge's route preview reads it.
static func demo(key: String) -> Dictionary:
	if _demo.is_empty() and FileAccess.file_exists(DEMO):
		_demo = JSON.parse_string(FileAccess.get_file_as_string(DEMO))
	var part: Dictionary = _demo.get(key, {})
	return part.duplicate(true)


## The demo's library: on its ring the consoles ready, and with `--coming-consoles` those not fully supported yet too.
static func demo_library() -> Dictionary:
	return demo("library_with_coming" if Diagnostics.flag("coming-consoles") else "library")


## The settings [param parsed] holds, their numbers ints and their lists of names PackedStringArrays where JSON has
## floats and Arrays: [method saveSetting] reads a value back as the type it holds.
static func settings_of(parsed: Dictionary) -> Dictionary:
	var sent := {}
	for key: String in parsed:
		var value: Variant = parsed[key]
		if value is float:
			var number: float = value
			value = int(number)
		elif value is Array:
			var names: Array = value
			value = PackedStringArray(names)
		sent[key] = value
	return sent


## Whether a snapshot of a device's data is loaded.
func has_snapshot() -> bool:
	return not _snapshot.is_empty()


## Debug builds: the desktop data copied from a plugin snapshot in [param folder], if any, with pictures rooted
## in that copy, and the snapshot's locale.
func load_snapshot(folder: String) -> void:
	if not OS.is_debug_build() or folder.is_empty():
		return
	var path := folder.path_join("snapshot.json")
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var snapshot: Dictionary = parsed if parsed is Dictionary else {}
	var sent: Variant = snapshot.get("library")
	var answer: Dictionary = sent if sent is Dictionary else {}
	if answer.get("library") is not Dictionary or snapshot.get("settings") is not Dictionary \
			or snapshot.get("variants", {}) is not Dictionary:
		Diagnostics.trace("snapshot", "%s refused: not in the shape the bridge's `snapshot` writes, take it again" % path)
		return
	_snapshot = _map_snapshot(snapshot, folder)
	var mapped_answer: Dictionary = _snapshot["library"]
	_current = mapped_answer["library"]
	_current["console_variants"] = _snapshot.get("variants", {})
	var snapshot_settings: Dictionary = _snapshot["settings"]
	_settings.merge(settings_of(snapshot_settings), true)
	var locale: String = _snapshot.get("locale", "")
	if locale:
		TranslationServer.set_locale(locale)


## Debug builds: starts on the backdrop named [param chosen] (a `backdrop` wire name, `--backdrop=dark`), the veil
## still when [param veil] is `off` (`--pixel-veil=off`); the stored ones when empty. A name that is no backdrop's is
## traced and left aside.
func start_with_backdrop(chosen: String, veil: String) -> void:
	if StringName(chosen) in Backdrop.NAMES:
		_settings["backdrop"] = chosen
	elif chosen:
		Diagnostics.trace("backdrop", "--backdrop=%s refused, not one of %s" % [chosen,
			", ".join(PackedStringArray(Backdrop.NAMES.keys()))])
	if veil:
		_settings["pixel_veil"] = veil != "off"


## Debug builds: the stored library could not be read (`--library-unreadable`): the start finds no console, and is
## told why, as the plugin then answers.
func start_unreadable(unreadable: bool) -> void:
	if not OS.is_debug_build() or not unreadable:
		return
	_current = demo("library").merged({"setups": {}, "games": [], "shelves": [], "selected_shelf": 0}, true)
	_load_problem = "Not a library: unexpected end of input; set aside: true"


## Debug builds: the made-up server holds new to the player what [param asked] (`--new-server-games=ps2:2,wii`)
## says: the first boxes of a console followed by their count (`ps2:2`), and a console named alone (`nds`), new on the
## server's consoles. Nothing checks that the console is on the ring, or could be added.
func start_with_server_arrivals(asked: String) -> void:
	if not OS.is_debug_build() or asked.is_empty():
		return
	var shelf: Dictionary = _served().get("server_shelf", {})
	var games: Array = shelf.get("games", [])
	var unseen: Dictionary = _server_arrivals["unseen"]
	var consoles: PackedStringArray = _server_arrivals["consoles"]
	for part in asked.split(",", false):
		var pieces := part.split(":")
		if pieces.size() == 1:
			consoles.append(part)
			continue
		var ids := PackedStringArray()
		for game: Dictionary in games:
			var id: float = game["id"]
			if game["platform_id"] == pieces[0] and ids.size() < pieces[1].to_int():
				ids.append(str(int(id)))
		unseen[pieces[0]] = ids
	_server_arrivals["consoles"] = consoles
	_server_arrivals["announced"] = unseen.duplicate(true)


## The made-up server's games and consoles not seen yet ([method start_with_server_arrivals]).
func serverArrivals() -> String:
	return JSON.stringify(_server_arrivals)


func serverShelfOpened(platform_id: String) -> String:
	var announced: Dictionary = _server_arrivals["announced"]
	announced.erase(platform_id)
	return serverArrivals()


func leaveServerGame(_id: int, platform_id: String, id: String) -> String:
	var unseen: Dictionary = _server_arrivals["unseen"]
	var ids: PackedStringArray = unseen.get(platform_id, PackedStringArray())
	ids.erase(id)
	unseen[platform_id] = ids
	return JSON.stringify({"ok": true})


func serverConsolesOpened() -> String:
	_server_arrivals["consoles"] = PackedStringArray()
	return serverArrivals()


## Debug builds: the consoles of [param asked] (`gba:2,ps2:3`) are set up with a folder, and their next re-read
## brings that many made-up games, copies of their first one; asked at start (`--new-games`) or later.
func start_with_arrivals(asked: String) -> void:
	if not OS.is_debug_build() or asked.is_empty():
		return
	for part in asked.split(",", false):
		var pieces := part.split(":")
		if pieces.size() == 2 and pieces[1].is_valid_int():
			_arriving[pieces[0]] = pieces[1].to_int()
	if _current.is_empty():
		_current = demo("library")
	var setups: Dictionary = _current.get_or_add("setups", {})
	for platform_id in _arriving:
		var setup: Dictionary = setups.get(platform_id, {"disc_grouping": "grouped", "folder_depth": "top_level"})
		setup["folder_uri"] = "content://demo/tree/" + platform_id
		setups[platform_id] = setup


## The demo's catalog; every console ready with `--coming-consoles`, as the app then tells the plugin.
func loadCatalog(..._data: Array) -> String:
	var catalog := demo("catalog")
	if Diagnostics.flag("coming-consoles"):
		for console: Dictionary in catalog.get("offered", []):
			console["coming"] = false
	return JSON.stringify(catalog)


## Those of the form story, for its type; without a story, a made-up one for any console.
func installedPlayers(platform_id: String) -> String:
	var story := form()
	if story.is_empty():
		return JSON.stringify({"players": [_DEMO_PLAYER]})
	return JSON.stringify({"players": story.get("players", []) if story.get("type") == platform_id else []})


## A snapshot's shelf, unfiltered.
func browse(platform_id: String, order: String, typed: String) -> String:
	var shelves: Dictionary = _snapshot.get("browse", {})
	var recorded: Dictionary = shelves.get(platform_id, {}) if typed.is_empty() else {}
	return recorded.get(order, "{}")


## A full one, charging.
func battery() -> String:
	return JSON.stringify(demo("battery"))


## The form story's folder; without one, a made-up empty folder.
func pickFolder(_id: int) -> String:
	if form().is_empty():
		return JSON.stringify({"ok": true, "folder": {"uri": "content://demo/tree/Games", "name": "Games"}})
	return _form_answer({"folder": form().get("folder", {})})


## An unreadable library's answer (`--library-unreadable`); the snapshot's answer with the library as it now stands,
## or the library as it now stands, or the demo's.
func library(_id: int) -> String:
	if _load_problem:
		return JSON.stringify({"ok": true, "library": _current, "load_problem": _load_problem})
	if _snapshot.is_empty():
		return JSON.stringify({"ok": true, "library": _current if _current else demo_library()})
	var original: Dictionary = _snapshot["library"]
	var answer := original.duplicate(true)
	answer["library"] = _current
	return JSON.stringify(answer)


func setUpPlatform(id: int, platform_id: String, setup: Dictionary) -> String:
	var variant: String = setup.get("variant_id", "")
	# Without a form story, the console is set up on the library as it stands, on the ring with no game if it was not
	# there (one added from the server's consoles), its model kept beside it.
	if form().is_empty():
		_set_up(platform_id, setup)
		return _keep_variant(id, platform_id, variant) if variant else library(id)
	var story: Dictionary = form().get("library", {})
	_current = story.duplicate(true)
	return _keep_variant(id, platform_id, variant) if variant else _form_answer({"library": story})


func previewPlatform(_id: int, _platform_id: String, _setup: Dictionary) -> String:
	return JSON.stringify({"ok": true, "report": _report()}) if form().is_empty() else _form_answer({"report": _report()})


## The demo's made-up game server, or real games' boxes when the environment's `CARTOUCHE_BOX_SAMPLES` names a folder
## of them, to design the shelf with: its `index.json` lists each platform's games, their title and their faces'
## pictures (`front`, `back`, `spine`) and their medium's label's (`label`), each with its `file` in the folder. The
## core's record of that folder (its `views.json`, `ServerSamplesTest.kt`) gives them their states and their search;
## without it, they stand only on the server, unsearched.
func serverShelf(_id: int) -> String:
	_server = _served()
	_start_downloads()
	var shelf: Dictionary = _server.get("server_shelf", {})
	return JSON.stringify({"ok": true}.merged(shelf))


## What the shelf of [param platform_id]'s boxes shows, as the core recorded it: the index by title or by region, the
## games found for what is typed (up to the keys recorded), and the index by state made from each game's state now.
func browseServer(platform_id: String, order: String, typed: String) -> String:
	var search: Dictionary = _server.get("server_search", {})
	var platforms: Dictionary = search.get("platforms", {})
	var recorded: Dictionary = platforms.get(platform_id, {})
	if order == "state":
		var ids: Array = recorded.get("ids", [])
		return JSON.stringify(_state_view(platform_id, ids, search))
	var views: Dictionary = recorded.get("title", {})
	return JSON.stringify(recorded.get("region", {}) if order == "region" and typed.is_empty() else views.get(typed, {}))


## The server served, as [method serverShelf] tells it.
static func _served() -> Dictionary:
	var samples := OS.get_environment("CARTOUCHE_BOX_SAMPLES")
	var record := samples.path_join("views.json") if samples else SERVER
	if FileAccess.file_exists(record):
		var read: Variant = JSON.parse_string(FileAccess.get_file_as_string(record))
		return read if read is Dictionary else {}
	return {"server_shelf": _samples(samples)} if samples else {}


static func _samples(folder: String) -> Dictionary:
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("index.json")))
	var faces := {"front": "cover", "back": "back", "spine": "spine", "label": "label"}
	var games: Array[Dictionary] = []
	for platform: String in index:
		for listed: Dictionary in index[platform]:
			var game := {"id": games.size(), "title": listed["title"], "platform_id": platform, "regions": ["eu"]}
			for face: String in faces:
				if listed.has(face):
					var file: String = listed[face]["file"]
					game[faces[face]] = folder.path_join(file)
					# One file per face: the shelf's and the close-up's are the same, as a scan no larger than the shelf's.
					if face != "label":
						game[faces[face] + "_large"] = folder.path_join(file)
			games.append(game)
	return {"games": games}


## The made-up server's consoles, as the core recorded them with nothing added: those on the ring now are on the device.
func serverConsoles(_id: int) -> String:
	var library_now: Dictionary = _current if _current else demo_library()
	var shelves: Array = library_now.get("shelves", [])
	var ring := shelves.map(func(shelf: Dictionary) -> String: return shelf["platform_id"])
	var sent: Dictionary = _server.get("server_consoles", {})
	var listed: Array = sent.get("consoles", [])
	var consoles := listed.duplicate(true)
	for console: Dictionary in consoles:
		if console.get("platform_id", "") in ring:
			console["stands"] = "on_device"
	return JSON.stringify({"ok": true, "consoles": consoles})


## The made-up server's icon of [param slug], written where the plugin keeps the server's; none for the others.
func serverIcon(_id: int, slug: String) -> String:
	if not _ICONS.has(slug):
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.NO_ICON, "detail": slug})
	var path := "user://server-icons/%s.svg" % slug
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var icon: String = _ICONS[slug]
	FileAccess.open(path, FileAccess.WRITE).store_string(icon)
	return JSON.stringify({"ok": true, "path": path})


## Every game of [param platform_id] the server holds asked for, each put in by itself once downloaded.
func askConsole(platform_id: String) -> String:
	var shelf: Dictionary = _server.get("server_shelf", {})
	var ids := PackedStringArray()
	for game: Dictionary in shelf.get("games", []):
		if game["platform_id"] == platform_id:
			var id: float = game["id"]
			ids.append(str(int(id)))
			_by_itself.append(_key(platform_id, id))
	return askDownloads(platform_id, ids)


func serverLink() -> String:
	# The address tried last stays, to pair again without typing it.
	return JSON.stringify(_link if _link.get("state") != "none" else {"state": "none", "server": _last_address})


## Pairs with a made-up server at the address typed, whatever it is: its code shows, then [constant _APPROVED_S] later
## it is approved, its games the shelf's; nothing is checked, nothing reached.
func pairServer(_id: int, address: String) -> String:
	var typed := address.strip_edges().to_lower()
	if typed.is_empty():
		return JSON.stringify({"ok": false, "code": "bad_address", "detail": "blank"})
	var server := typed.trim_suffix("/") if "://" in typed else "http://" + typed.trim_suffix("/")
	_last_address = server
	# An address naming a "legacy" server plays a RomM older than 5.0.
	if "legacy" in server:
		return JSON.stringify({"ok": false, "code": "server_too_old", "detail": "RomM before 5.0"})
	_link = {"state": "waiting", "server": server, "plain": server.begins_with("http:"), "user_code": "DEMO1234",
		"page": server + "/pair/device", "approve": server + "/pair/device?user_code=DEMO1234"}
	_approve.call_deferred(server)
	return JSON.stringify({"ok": true}.merged(_link))


## The address typed answers as a RomM 5.4.1, the one paired accepting the device; nothing answers at an address naming
## an "offline" server, and one naming a "legacy" server is older than 5.0.
func testServer(_id: int, address: String) -> String:
	var typed := address.strip_edges().to_lower()
	if typed.is_empty():
		return JSON.stringify({"ok": false, "code": "bad_address", "detail": "blank"})
	var server := typed.trim_suffix("/") if "://" in typed else "http://" + typed.trim_suffix("/")
	if "offline" in server:
		return JSON.stringify({"ok": false, "code": "server_unreachable", "detail": "made up"})
	if "legacy" in server:
		return JSON.stringify({"ok": false, "code": "server_too_old", "detail": "RomM before 5.0"})
	var paired: bool = _link.get("server") == server and _link.get("state") in ["paired", "unreachable", "refused"]
	var state := ("refused" if _link["state"] == "refused" else "accepted") if paired else "answered"
	return JSON.stringify({"ok": true, "state": state, "server": server, "version": "5.4.1"})


func stopPairing() -> void:
	if _link["state"] != "paired":
		_link = {"state": "none"}


func forgetServer() -> String:
	_link = {"state": "none"}
	server_link_changed.emit(serverLink())
	return serverLink()


func _approve(server: String) -> void:
	await (Engine.get_main_loop() as SceneTree).create_timer(_APPROVED_S).timeout
	if _link.get("server") == server and _link["state"] == "waiting":
		var shelf: Dictionary = _server.get("server_shelf", {})
		var games: Array = shelf.get("games", [])
		_link = {"state": "paired", "server": server, "plain": _link["plain"], "games": games.size()}
		server_link_changed.emit(serverLink())


func serverDownloads() -> String:
	return JSON.stringify({"games": _fetches.values()})


## The games [param ids] asked for, in their order, those only on the server or failed.
func askDownloads(platform_id: String, ids: PackedStringArray) -> String:
	for id in ids:
		var key := _key(platform_id, id.to_int())
		var fetch: Dictionary = _fetches.get(key, {})
		if fetch.get("state", "failed") == "failed":
			_fetches[key] = {"id": id.to_int(), "title": _server_game(id.to_int()).get("title", ""), "platform_id": platform_id, "state": "waiting"}
			_asked.append(key)
	_next()
	_tick()
	return serverDownloads()


## The games [param ids] taken back while they wait or download.
func cancelDownloads(platform_id: String, ids: PackedStringArray) -> String:
	for id in ids:
		var key := _key(platform_id, id.to_int())
		if key in _asked:
			_fetches.erase(key)
			_asked.erase(key)
	_next()
	return serverDownloads()


## The games [param ids] come to their console's games: the console's next read finds them ([method refreshPlatform]).
func putInGames(platform_id: String, ids: PackedStringArray) -> String:
	for id in ids:
		var fetch: Dictionary = _fetches.get(_key(platform_id, id.to_int()), {})
		if fetch.get("state") == "ready":
			fetch["state"] = "put_in"
			fetch["puttable"] = false
			var games: Array = _put_in.get_or_add(platform_id, [])
			games.append(_server_game(id.to_int()))
	return serverDownloads()


## Kept in memory until the app quits.
func settings(_id: int) -> String:
	return JSON.stringify(_settings)


## Takes any key, its value read back from its text as the type it is sent as: the plugin checks both against the
## settings it declares.
func saveSetting(_id: int, key: String, value: String) -> String:
	match typeof(_settings.get(key)):
		TYPE_BOOL:
			_settings[key] = value == "true"
		TYPE_INT:
			_settings[key] = value.to_int()
		_:
			_settings[key] = value
	return JSON.stringify({"ok": true})


func backdrop() -> String:
	return JSON.stringify({"backdrop": _settings["backdrop"], "pixel_veil": _settings["pixel_veil"]})


func scanPlatform(_id: int, _platform_id: String) -> String:
	if form().is_empty():
		return JSON.stringify({"ok": true, "library": _current, "report": _report()})
	return _form_answer({"library": form().get("library", {}), "report": _report()})


## The games [method start_with_arrivals] asked for, the first time the console is read again, and those put in its
## games from the server since ([method putIn]), new.
func refreshPlatform(_id: int, platform_id: String) -> String:
	var count: int = _arriving.get(platform_id, 0)
	_arriving.erase(platform_id)
	var put: Array = _put_in.get(platform_id, [])
	_put_in.erase(platform_id)
	var answer := {"ok": true, "arrivals": _arrivals}
	var shelves: Array = _current.get("shelves", [])
	var at := shelves.find_custom(func(shelf: Dictionary) -> bool: return shelf["platform_id"] == platform_id)
	if count + put.size() == 0 or at < 0:
		return JSON.stringify(answer)
	var games: Array = _current["games"]
	var shelf: Dictionary = shelves[at]
	var indices: Array = shelf["game_indexes"]
	var first: Dictionary = games[indices[0]]
	var unseen: PackedStringArray = _arrivals["unseen"]
	var announced: Dictionary = _arrivals["announced"]
	var platform_new: PackedStringArray = announced.get(platform_id, PackedStringArray())
	for i in count + put.size():
		var game := first.duplicate(true)
		# Numbered across the library: games asked again later never take an id already given.
		game["id"] = "demo/new-%s-%d" % [platform_id, games.size()]
		var server: Dictionary = put[i - count] if i >= count else {}
		game["title"] = server.get("title", "%s %s" % [first["title"], ["II", "III", "IV", "V", "VI"][i % 5]])
		indices.append(games.size())
		games.append(game)
		var id: String = game["id"]
		if server.has("label"):
			var found := {"progress": {"done": 1, "total": 1}, "found": {"game_id": id, "path": server["label"]}}
			art_changed.emit.call_deferred(JSON.stringify(found))
		unseen.append(id)
		platform_new.append(id)
	_arrivals["unseen"] = unseen
	announced[platform_id] = platform_new
	answer["library"] = _current
	return JSON.stringify(answer)


func enterConsole(_id: int, platform_id: String) -> String:
	var announced: Dictionary = _arrivals["announced"]
	announced.erase(platform_id)
	return JSON.stringify({"ok": true, "arrivals": _arrivals})


func leaveGame(_id: int, game_id: String) -> String:
	var unseen: PackedStringArray = _arrivals["unseen"]
	_arrivals["unseen"] = PackedStringArray(Array(unseen).filter(func(id: String) -> bool: return id != game_id))
	return JSON.stringify({"ok": true, "arrivals": _arrivals})


## The library as it now stands; at first the demo's, grown to [param games] games when more are asked for, every game
## on [param platform_id] when one is given, as on the device.
func useDemoLibrary(id: int, games: int, platform_id: String) -> String:
	if not _snapshot.is_empty() or _load_problem:
		return library(id)
	var made := _current.duplicate(true) if not _current.is_empty() \
		else _on_one_shelf(_with_games(demo_library(), games), platform_id)
	_with_variants(made, _variants())
	_current = made
	return JSON.stringify({"ok": true, "library": made})


## [param made] grown to [param games] games, each new one a demo game under a new number, dealt in turn to its shelves
## as the device deals its demo's; as it is when it holds as many.
static func _with_games(made: Dictionary, games: int) -> Dictionary:
	var all: Array = made.get("games", [])
	var shelves: Array = made.get("shelves", [])
	var demo_count := all.size()
	for index in range(demo_count, games if not shelves.is_empty() else 0):
		var shelf: Dictionary = shelves[index % shelves.size()]
		var indexes: Array = shelf["game_indexes"]
		var first: float = indexes[0]
		var console: Dictionary = all[int(first)]
		var original: Dictionary = all[index % demo_count]
		var game := original.duplicate(true)
		var title := "%s %d" % [str(game["title"]).rsplit(" ", true, 1)[0], index]
		game.merge({"id": "demo/%d" % index, "title": title,
			"platform_id": console["platform_id"], "medium": console["medium"]}, true)
		indexes.append(all.size())
		all.append(game)
	return made


## [param made] with all its games on [param platform_id] and its medium; as it is without a game of that console.
static func _on_one_shelf(made: Dictionary, platform_id: String) -> Dictionary:
	var games: Array = made.get("games", [])
	var at := games.find_custom(func(game: Dictionary) -> bool: return game["platform_id"] == platform_id)
	if at < 0:
		return made
	var medium: String = games[at]["medium"]
	for game: Dictionary in games:
		game["platform_id"] = platform_id
		game["medium"] = medium
	made["shelves"] = [{"platform_id": platform_id, "game_indexes": range(games.size()), "selected": 0}]
	made["selected_shelf"] = 0
	return made


## The library as it now stands takes that order until the app quits.
func orderConsoles(_id: int, platform_ids: PackedStringArray) -> String:
	if not _current.is_empty():
		var shelves: Array = _current["shelves"]
		var selected: Variant = shelves[_current["selected_shelf"]] if not shelves.is_empty() else null
		shelves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return platform_ids.find(str(a["platform_id"])) < platform_ids.find(str(b["platform_id"])))
		_current["selected_shelf"] = maxi(shelves.find(selected), 0)
	return JSON.stringify({"ok": true})


## The order the form story holds for [param gap].
func placeConsole(_id: int, _platform_id: String, gap: int) -> String:
	var orders: Dictionary = form().get("placing", {})
	var order: Array = orders.get(str(gap), [])
	return _form_answer({"order": order} if orders.has(str(gap)) else {"ok": false, "code": AndroidServices.Result.GAP_OUT_OF_RANGE})


## Every game can: the insertion plays.
func checkLaunch(_id: int, _launch: Dictionary) -> String:
	return JSON.stringify({"ok": true})


## The desktop demo's form story, in the plugin's wire shape (see `DesktopDemoTest.kt`): the installed players of
## its type, the folder picked, how many games it holds, the library once its console is added, and the console
## order for each gap of [method placeConsole]. Empty where the demo has none, which is how the generated demo is.
func form() -> Dictionary:
	if not _story_read:
		_story = demo("form")
	_story_read = true
	return _story


## The games downloading go on while some do, by the time gone (an app at rest draws few frames), each failing or done
## once far enough, then the next ones start. Their progress is told apart from their changes of state, as the plugin
## tells them.
func _tick() -> void:
	if _ticking:
		return
	_ticking = true
	var tree := Engine.get_main_loop() as SceneTree
	var tick_ms: float = _transfer.get("tick_ms", 80.0)
	var step: float = _transfer.get("step", 2.0)
	var fails_at: float = _transfer.get("fails_at", 60.0)
	var last := Time.get_ticks_msec()
	while not _asked.is_empty():
		await tree.create_timer(tick_ms / 1000.0).timeout
		var now := Time.get_ticks_msec()
		var ended := false
		for key in _under_way():
			var running: Dictionary = _fetches[key]
			var done: float = running.get("done", 0.0) + step * maxf(1.0, (now - last) / tick_ms)
			var fails := key in _failing and done >= fails_at
			if fails or done >= 100:
				ended = true
				_failing.erase(key)
				_asked.erase(key)
				_fetches[key] = {"id": running["id"], "title": running["title"], "platform_id": running["platform_id"],
					"state": "failed" if fails else "ready", "askable": fails, "puttable": not fails}
				if fails:
					_fetches[key]["why"] = "network_lost"
				# Put in by itself when the setting says so, or asked with its whole console, as the plugin does: the
				# console's next read finds it.
				if not fails and (_settings.get("after_download") == "put_in" or key in _by_itself):
					var platform_id: String = running["platform_id"]
					var id: float = running["id"]
					putInGames(platform_id, PackedStringArray([str(int(id))]))
			else:
				running["done"] = mini(roundi(done), 99)
				server_progress.emit(JSON.stringify({"id": running["id"], "platform_id": running["platform_id"], "done": running["done"]}))
		last = now
		if ended:
			_next()
			server_downloads.emit(serverDownloads())
	_ticking = false


## The games downloading: the first ones asked, as many as download at once.
func _under_way() -> Array[String]:
	var at_once: float = _transfer.get("at_once", 3.0)
	return _asked.slice(0, int(at_once))


## The games under way that waited download from the start.
func _next() -> void:
	for key in _under_way():
		var fetch: Dictionary = _fetches[key]
		if fetch["state"] == "waiting":
			fetch["state"] = "running"


## The server's game [param id] as its shelf lists it; empty for none.
func _server_game(id: int) -> Dictionary:
	var shelf: Dictionary = _server.get("server_shelf", {})
	var games: Array = shelf.get("games", [])
	var at := games.find_custom(func(game: Dictionary) -> bool: return game["id"] == id)
	return games[at] if at >= 0 else {}


## JSON reads every number as a float.
static func _key(platform_id: String, id: float) -> String:
	return "%s/%d" % [platform_id, id]


## The record's downloads at start.
func _start_downloads() -> void:
	_fetches.clear()
	_asked.clear()
	_failing.clear()
	var sent: Dictionary = _server.get("server_downloads", {})
	for fetch: Dictionary in sent.get("games", []):
		var platform_id: String = fetch["platform_id"]
		var id: float = fetch["id"]
		_fetches[_key(platform_id, id)] = fetch
	_transfer = _server.get("server_transfer", {})
	for game: Dictionary in _transfer.get("failing", []):
		var platform_id: String = game["platform_id"]
		var id: float = game["id"]
		_failing.append(_key(platform_id, id))


## The index by state of the shelf of the games [param ids] (in its order): in the order of the [param search]'s states, the
## games each state goes to, as its [code]state_of[/code] says (the state [code]""[/code] for any other).
func _state_view(platform_id: String, ids: Array, search: Dictionary) -> Dictionary:
	var state_of: Dictionary = search.get("state_of", {})
	var games: Array[int] = []
	var groups: Array[Dictionary] = []
	for label: String in search.get("states", []):
		var start := games.size()
		for i in ids.size():
			var id: float = ids[i]
			var fetch: Dictionary = _fetches.get(_key(platform_id, id), {})
			if state_of.get(fetch.get("state", ""), state_of.get("")) == label:
				games.append(i)
		if games.size() > start:
			groups.append({"label": label, "start": start})
	return {"count": ids.size(), "games": games, "groups": groups, "keys": {}}


## [param platform_id] set up as [param setup] on the library as it stands, on the ring with no game yet.
func _set_up(platform_id: String, setup: Dictionary) -> void:
	if _current.is_empty():
		_current = demo_library()
	var setups: Dictionary = _current.get_or_add("setups", {})
	setups[platform_id] = setup
	var shelves: Array = _current.get_or_add("shelves", [])
	if not shelves.any(func(shelf: Dictionary) -> bool: return shelf["platform_id"] == platform_id):
		shelves.append({"platform_id": platform_id, "game_indexes": [], "selected": 0})


## Keeps the model beside the user's other files (in the snapshot when one is loaded).
func _keep_variant(id: int, platform_id: String, variant: String) -> String:
	var kept := _variants()
	kept[platform_id] = variant
	if not _snapshot.is_empty():
		_snapshot["variants"] = kept
		_with_variants(_current, kept)
		return library(id)
	var library_data := _current.duplicate(true) if not _current.is_empty() else demo_library()
	var file := FileAccess.open(_VARIANTS, FileAccess.WRITE)
	if file == null:
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.PERMISSION_DENIED})
	file.store_string(JSON.stringify(kept))
	_with_variants(library_data, kept)
	_current = library_data
	return JSON.stringify({"ok": true, "library": library_data})


## [param sent] showing the models of [param variants], on the ring and in its setups, as the plugin sends them.
static func _with_variants(sent: Dictionary, variants: Dictionary) -> void:
	sent["console_variants"] = variants
	var setups: Dictionary = sent.get("setups", {})
	for platform_id: String in variants:
		if setups.has(platform_id):
			var setup: Dictionary = setups[platform_id]
			setup["variant_id"] = variants[platform_id]


func _variants() -> Dictionary:
	if not _snapshot.is_empty():
		return _snapshot.get("variants", {})
	if not FileAccess.file_exists(_VARIANTS):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(_VARIANTS))
	return data if data is Dictionary else {}


## The games the form story's folder holds, as a scan or a preview reports them.
func _report() -> Dictionary:
	var games: int = form().get("games", 0)
	return {"games": games}


## [param story] as an operation's answer when the demo holds a form story; none, and the operation fails as
## unavailable, when it does not.
func _form_answer(story: Dictionary) -> String:
	if form().is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNAVAILABLE, "detail": "Android plugin not loaded"})
	var answer := {"ok": true}
	answer.merge(story, true)
	return JSON.stringify(answer)


static func _map_snapshot(value: Variant, folder: String, field := "") -> Variant:
	if value is Dictionary:
		var mapped := {}
		for key: String in value:
			mapped[key] = _map_snapshot(value[key], folder, key)
		return mapped
	if value is Array:
		var mapped: Array = []
		for entry: Variant in value:
			mapped.append(_map_snapshot(entry, folder))
		return mapped
	if value is String:
		var text: String = value
		var marker := text.find("/files/art/")
		if field in ["path", "label_path"] and marker >= 0:
			var relative := text.substr(marker + 1)
			if relative.simplify_path() == relative and "\\" not in relative:
				return folder.path_join(relative)
	return value

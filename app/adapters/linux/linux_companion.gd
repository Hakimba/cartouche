# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCompanion
extends RefCounted
## Connects to the Kotlin desktop companion process over JSON lines (`stdin`/`stdout`), answering
## the same methods and signals as the Android plugin.

signal answered(text: String)
signal art_changed(text: String)
signal art_progress(text: String)
signal label_variant_downloaded(text: String)
signal battery_changed(text: String)
signal server_downloads(text: String)
signal server_progress(text: String)
signal server_link_changed(text: String)
signal server_shelf_changed(text: String)
signal server_art(text: String)
signal server_arrivals_changed(text: String)
signal away_changed(away: bool)

const _SYNC_TIMEOUT_MS := 10000

var _pipe: Dictionary = {}
var _stdio: FileAccess = null
var _reader := Thread.new()
var _running := false
var _next_sync_id := 0
var _sync_mutex := Mutex.new()
var _write_mutex := Mutex.new()
var _sync_results: Dictionary = {}
var _data_dir := ""


func _init(data_dir := "") -> void:
	_data_dir = data_dir
	_start()


func shutdown() -> void:
	_running = false
	if _stdio != null:
		_stdio.close()
		_stdio = null
	if _reader.is_started():
		_reader.wait_to_finish()
	var pid: int = _pipe.get("pid", -1)
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	_pipe.clear()


func loadCatalog(
		_definitions: Dictionary,
		_profiles: String,
		_data_folders: String,
		_curtains: String,
		_saves: String,
		supported: PackedStringArray,
		coming: PackedStringArray) -> String:
	return _sync("loadCatalogFromDisk", [Array(supported), Array(coming)])


func artFocus(game_ids: Array) -> void:
	_sync("artFocus", [game_ids])


func releaseMemory() -> void:
	_sync("releaseMemory", [])


func prepareTables(platform_id: String) -> void:
	_sync("prepareTables", [platform_id])


func browse(platform_id: String, order: String, typed: String) -> String:
	return _sync("browse", [platform_id, order, typed])


func titleMarks(platform_id: String, position: int, typed: String) -> String:
	return _sync("titleMarks", [platform_id, position, typed])


func installedPlayers(platform_id: String) -> String:
	return _sync("installedPlayers", [platform_id])


func curtainAllowed() -> String:
	return _sync("curtainAllowed", [])


func battery() -> String:
	return _sync("battery", [])


func padMapping(guid: String) -> String:
	return _sync("padMapping", [guid])


func launchArguments() -> String:
	return _sync("launchArguments", [])


func backdrop() -> String:
	return _sync("backdrop", [])


func serverLink() -> String:
	return _sync("serverLink", [])


func stopPairing() -> void:
	_sync("stopPairing", [])


func forgetServer() -> String:
	return _sync("forgetServer", [])


func browseServer(platform_id: String, order: String, typed: String) -> String:
	return _sync("browseServer", [platform_id, order, typed])


func serverTitleMarks(platform_id: String, position: int, typed: String) -> String:
	return _sync("serverTitleMarks", [platform_id, position, typed])


func serverArt(platform_id: String, ids: Array) -> void:
	_sync("serverArt", [platform_id, ids])


func serverShelfOpened(platform_id: String) -> String:
	return _sync("serverShelfOpened", [platform_id])


func serverArrivals() -> String:
	return _sync("serverArrivals", [])


func serverConsolesOpened() -> String:
	return _sync("serverConsolesOpened", [])


func serverDownloads() -> String:
	return _sync("serverDownloads", [])


func askDownloads(platform_id: String, ids: Array) -> String:
	return _sync("askDownloads", [platform_id, ids])


func cancelDownloads(platform_id: String, ids: Array) -> String:
	return _sync("cancelDownloads", [platform_id, ids])


func putInGames(platform_id: String, ids: Array) -> String:
	return _sync("putInGames", [platform_id, ids])


func askConsole(platform_id: String) -> String:
	return _sync("askConsole", [platform_id])


func requestCurtainPermission(request_id: int) -> void:
	_async(request_id, "requestCurtainPermission", [])


func pickFolder(request_id: int) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG):
		_pick_native_dir(request_id, "Choose games folder")
	else:
		_async(request_id, "pickFolder", [])


func pickLabelPicture(request_id: int) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG):
		_pick_native_image(request_id)
	else:
		_async(request_id, "pickLabelPicture", [])


func keepOwnLabel(
		request_id: int,
		game_id: String,
		zoom: float,
		x: float,
		y: float,
		proportion: float) -> void:
	_async(request_id, "keepOwnLabel", [game_id, zoom, x, y, proportion])


func persistedFolders(request_id: int) -> void:
	_async(request_id, "persistedFolders", [])


func library(request_id: int) -> void:
	_async(request_id, "library", [])


func setUpPlatform(request_id: int, platform_id: String, setup: Dictionary) -> void:
	_async(request_id, "setUpPlatform", [platform_id, setup])


func previewPlatform(request_id: int, platform_id: String, setup: Dictionary) -> void:
	_async(request_id, "previewPlatform", [platform_id, setup])


func settings(request_id: int) -> void:
	_async(request_id, "settings", [])


func saveSetting(request_id: int, key: String, value: String) -> void:
	_async(request_id, "saveSetting", [key, value])


func scanPlatform(request_id: int, platform_id: String) -> void:
	_async(request_id, "scanPlatform", [platform_id])


func refreshPlatform(request_id: int, platform_id: String) -> void:
	_async(request_id, "refreshPlatform", [platform_id])


func enterConsole(request_id: int, platform_id: String) -> void:
	_async(request_id, "enterConsole", [platform_id])


func leaveGame(request_id: int, game_id: String) -> void:
	_async(request_id, "leaveGame", [game_id])


func removePlatform(request_id: int, platform_id: String) -> void:
	_async(request_id, "removePlatform", [platform_id])


func currentLibrary(request_id: int) -> void:
	_async(request_id, "currentLibrary", [])


func selectGame(request_id: int, game_id: String) -> void:
	_async(request_id, "selectGame", [game_id])


func useDemoLibrary(request_id: int, games: int, platform_id: String) -> void:
	_async(request_id, "useDemoLibrary", [games, platform_id])


func serverShelf(request_id: int) -> void:
	_async(request_id, "serverShelf", [])


func pairServer(request_id: int, address: String) -> void:
	_async(request_id, "pairServer", [address])


func testServer(request_id: int, address: String) -> void:
	_async(request_id, "testServer", [address])


func leaveServerGame(request_id: int, platform_id: String, id: String) -> void:
	_async(request_id, "leaveServerGame", [platform_id, id])


func serverConsoles(request_id: int) -> void:
	_async(request_id, "serverConsoles", [])


func serverIcon(request_id: int, slug: String) -> void:
	_async(request_id, "serverIcon", [slug])


func labelVariants(request_id: int, game_id: String) -> void:
	_async(request_id, "labelVariants", [game_id])


func chooseLabel(request_id: int, game_id: String, region: String, source: String) -> void:
	_async(request_id, "chooseLabel", [game_id, region, source])


func renameGame(request_id: int, game_id: String, new_name: String) -> void:
	_async(request_id, "renameGame", [game_id, new_name])


func orderConsoles(request_id: int, platform_ids: Array) -> void:
	_async(request_id, "orderConsoles", [platform_ids])


func placeConsole(request_id: int, platform_id: String, gap: int) -> void:
	_async(request_id, "placeConsole", [platform_id, gap])


func checkLaunch(request_id: int, request: Dictionary) -> void:
	_async(request_id, "checkLaunch", [request])


func launchGame(request_id: int, request: Dictionary) -> void:
	_async(request_id, "launchGame", [request])


func pickSaveFolder(request_id: int, _name: String, _platform_id: String) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG):
		_pick_native_dir(request_id, "Choose saves folder")
	else:
		_async(request_id, "pickSaveFolder", [_name, _platform_id])


func _pick_native_dir(request_id: int, title: String) -> void:
	var opened_at := Time.get_ticks_msec()
	var on_picked := func(status: bool, selected_paths: PackedStringArray, _filter_index: int) -> void:
		if not status and Time.get_ticks_msec() - opened_at < 200:
			_async(request_id, "pickFolder", [])
			return
		if not status or selected_paths.is_empty():
			answered.emit(JSON.stringify({
				"request_id": request_id,
				"ok": false,
				"code": "cancelled",
				"detail": "Picker cancelled",
			}))
			return
		var path := selected_paths[0]
		var folder_name := path.get_file()
		if folder_name.is_empty():
			folder_name = path
		answered.emit(JSON.stringify({
			"request_id": request_id,
			"ok": true,
			"folder": {
				"uri": path,
				"name": folder_name,
				"path": path,
			},
		}))
	var err := DisplayServer.file_dialog_show(
		title,
		"",
		"",
		false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_DIR,
		PackedStringArray(),
		on_picked
	)
	if err != OK:
		_async(request_id, "pickFolder", [])


func _pick_native_image(request_id: int) -> void:
	var opened_at := Time.get_ticks_msec()
	var on_picked := func(status: bool, selected_paths: PackedStringArray, _filter_index: int) -> void:
		if not status and Time.get_ticks_msec() - opened_at < 200:
			_async(request_id, "pickLabelPicture", [])
			return
		if not status or selected_paths.is_empty():
			answered.emit(JSON.stringify({
				"request_id": request_id,
				"ok": false,
				"code": "cancelled",
				"detail": "Picker cancelled",
			}))
			return
		var path := selected_paths[0]
		var img := Image.load_from_file(path)
		if img == null or img.is_empty():
			answered.emit(JSON.stringify({
				"request_id": request_id,
				"ok": false,
				"code": "unreadable_image",
				"detail": "Could not read image",
			}))
			return
		_sync("setPickedLabel", [path])
		answered.emit(JSON.stringify({
			"request_id": request_id,
			"ok": true,
			"path": path,
			"width": img.get_width(),
			"height": img.get_height(),
		}))
	var err := DisplayServer.file_dialog_show(
		"Choose label image",
		"",
		"",
		false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
		PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp;Images"]),
		on_picked
	)
	if err != OK:
		_async(request_id, "pickLabelPicture", [])


func _start() -> void:
	var jar := find_jar()
	if jar.is_empty():
		push_error("LinuxCompanion: cartouche-desktop.jar not found")
		return
	var java_bin := _find_java()
	var args := PackedStringArray(["-jar", jar])
	var app_data := _find_app_data()
	if not app_data.is_empty():
		args.append("--app-data-dir=" + app_data)
	if not _data_dir.is_empty():
		args.append("--data-dir=" + _data_dir)
	_pipe = OS.execute_with_pipe(java_bin, args, false)
	if _pipe.is_empty():
		push_error("LinuxCompanion: failed to start companion process")
		return
	_stdio = _pipe["stdio"]
	_running = true
	_reader.start(_read_loop)


func _read_loop() -> void:
	var pid: int = _pipe.get("pid", -1)
	while _running and _stdio != null:
		var line := _stdio.get_line()
		if line.is_empty():
			if pid <= 0 or not OS.is_process_running(pid):
				break
			OS.delay_msec(5)
			continue
		var parsed: Variant = JSON.parse_string(line)
		if not (parsed is Dictionary):
			continue
		var msg: Dictionary = parsed
		if msg.has("sync_id"):
			var sid: int = msg["sync_id"]
			_sync_mutex.lock()
			_sync_results[sid] = str(msg.get("result", "{}"))
			_sync_mutex.unlock()
		elif msg.has("signal"):
			var sig := str(msg["signal"])
			var payload := str(msg.get("payload", "{}"))
			if sig == "away_changed":
				var away_obj: Variant = JSON.parse_string(payload)
				var away_dict: Dictionary = away_obj if away_obj is Dictionary else {}
				var is_away: bool = away_dict.get("away", false) == true
				call_deferred("emit_signal", &"away_changed", is_away)
			else:
				call_deferred("emit_signal", StringName(sig), payload)


func _sync(method: String, args: Array) -> String:
	if _stdio == null or not _running:
		return "{}"
	_sync_mutex.lock()
	_next_sync_id += 1
	var sid := _next_sync_id
	_sync_mutex.unlock()
	_write_json({"sync_id": sid, "method": method, "args": args})
	var deadline := Time.get_ticks_msec() + _SYNC_TIMEOUT_MS
	while Time.get_ticks_msec() < deadline:
		_sync_mutex.lock()
		if _sync_results.has(sid):
			var result: String = _sync_results[sid]
			_sync_results.erase(sid)
			_sync_mutex.unlock()
			return result
		_sync_mutex.unlock()
		OS.delay_msec(1)
	return "{}"


func _async(request_id: int, method: String, args: Array) -> void:
	if _stdio == null or not _running:
		call_deferred("emit_signal", &"answered", JSON.stringify({
			"request_id": request_id,
			"ok": false,
			"code": "unavailable",
			"detail": "Linux companion not running",
		}))
		return
	_write_json({"request_id": request_id, "method": method, "args": args})


func _write_json(obj: Dictionary) -> void:
	_write_mutex.lock()
	if _stdio != null and _stdio.is_open():
		_stdio.store_line(JSON.stringify(obj))
		_stdio.flush()
	_write_mutex.unlock()


static func find_jar() -> String:
	var env_jar := OS.get_environment("CARTOUCHE_COMPANION_JAR").strip_edges()
	if not env_jar.is_empty() and FileAccess.file_exists(env_jar):
		return env_jar
	var exe_dir := OS.get_executable_path().get_base_dir()
	var candidates := [
		exe_dir.path_join("cartouche-desktop.jar"),
		exe_dir.path_join("../lib/cartouche-desktop.jar"),
		ProjectSettings.globalize_path("res://../build/cartouche-desktop.jar"),
		ProjectSettings.globalize_path("res://../kotlin/desktop/build/libs/cartouche-desktop.jar"),
	]
	for path: String in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


static func _find_java() -> String:
	var env_java := OS.get_environment("CARTOUCHE_JAVA").strip_edges()
	if not env_java.is_empty() and FileAccess.file_exists(env_java):
		return env_java
	var exe_dir := OS.get_executable_path().get_base_dir()
	var bundled := exe_dir.path_join("jre/bin/java")
	if FileAccess.file_exists(bundled):
		return bundled
	var j17 := "/usr/lib/jvm/java-17-openjdk/bin/java"
	if FileAccess.file_exists(j17):
		return j17
	return "java"


static func _find_app_data() -> String:
	var exe_dir := OS.get_executable_path().get_base_dir()
	var candidates := [
		exe_dir.path_join("../share/cartouche/data"),
		ProjectSettings.globalize_path("res://data"),
	]
	for path: String in candidates:
		if DirAccess.dir_exists_absolute(path):
			return path
	return ""

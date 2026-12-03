# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxPlugin
extends Node
## Native Linux backend implementing Cartouche's `CartoucheAndroid` plugin wire in GDScript.

signal answered(text: String)
signal art_changed(text: String)
signal label_variant_downloaded(text: String)
signal art_progress(text: String)
signal battery_changed(text: String)
signal emulator_exited
signal scan_progress(text: String)
signal library_reloaded(text: String)
signal core_download_progress(text: String)
signal game_details_loaded(text: String)

var _catalog := LinuxCatalog.new()
var _players := LinuxPlayers.new()
var _scanner := LinuxScanner.new()
var _art := LinuxArt.new()
var _cores := LinuxCores.new()
var _ra := LinuxRa.new()

var _settings: Dictionary = {}
var _library: Dictionary = {}
var _arrivals: Dictionary = {}
var _selection: Dictionary = {}
var _facts_cache: Dictionary = {}
var _play_stats: Dictionary = {}
var _last_picked_picture: String = ""
var _active_pid: int = -1
var _launch_game_id: String = ""
var _launch_started_ms: int = 0
var _bg_scan_running: bool = false
var _bg_scan_queued: bool = false
var _bg_pending_batches: Array[Dictionary] = []
var _bg_discovered_pids: Dictionary = {}
var _bg_total_games: int = 0
var _ra_fetching_id: String = ""
var _poll_timer: Timer = null


func _ready() -> void:
	_settings = LinuxStore.load_settings()
	_library = LinuxStore.load_library()
	_arrivals = LinuxStore.load_arrivals()
	_selection = LinuxStore.load_selection()
	_facts_cache = LinuxStore.load_facts_cache()
	_scanner.set_facts_cache(_facts_cache)
	_play_stats = LinuxStore.load_play_stats()

	_poll_timer = Timer.new()
	_poll_timer.wait_time = 0.25
	_poll_timer.one_shot = false
	_poll_timer.timeout.connect(_poll_emulator_process)
	add_child(_poll_timer)


func loadCatalog(
		definitions: Dictionary,
		profiles: String,
		data_folders: String,
		curtains: String,
		supported: PackedStringArray,
		coming: PackedStringArray
) -> String:
	var summary := _catalog.load_catalog(definitions, profiles, data_folders, curtains, supported, coming)
	return JSON.stringify(summary)


func installedPlayers(platform_id: String) -> String:
	var found := _players.installed_players(platform_id, _catalog)
	var wire_list: Array[Dictionary] = []
	for p in found:
		wire_list.append({
			"id": str(p["id"]),
			"name": str(p["name"]),
			"emulator_name": str(p["emulator_name"]),
			"extensions": p["extensions"],
		})
	return JSON.stringify({"players": wire_list})


func browse(platform_id: String, order: String, typed: String) -> String:
	return JSON.stringify(_scanner.browse(_library, platform_id, order, typed))


func titleMarks(platform_id: String, position: int, typed: String) -> String:
	return JSON.stringify({"marks": _scanner.title_marks(_library, platform_id, position, typed)})


func curtainAllowed() -> String:
	return "true"


func backdrop() -> String:
	return JSON.stringify({
		"backdrop": str(_settings.get("backdrop", "light")),
		"pixel_veil": LinuxStore.as_bool(_settings.get("pixel_veil", true), true),
	})


func battery() -> String:
	var bat := _read_linux_battery()
	return JSON.stringify(bat)


func launchArguments() -> String:
	return "[]"


func artFocus(game_ids: PackedStringArray) -> void:
	_art.prioritize_focus(game_ids)


func releaseMemory() -> void:
	pass


func prepareTables(_platform_id: String) -> void:
	pass


func settings(_id: int) -> String:
	return JSON.stringify(_settings)


func romRoots() -> String:
	return JSON.stringify({"roots": _configured_rom_roots()})


func onboardingState() -> String:
	return JSON.stringify({
		"onboarding_done": LinuxStore.as_bool(_settings.get("onboarding_done", false)),
		"bios_dir": str(_settings.get("bios_dir", "")),
		"ra_username": str(_settings.get("ra_username", "")),
		"has_ra_key": not str(_settings.get("ra_api_key", "")).strip_edges().is_empty(),
		"window_fullscreen": LinuxStore.as_bool(_settings.get("window_fullscreen", false)),
		"rom_roots": _configured_rom_roots(),
		"hidden_shelves": LinuxStore.as_array(_settings.get("hidden_shelves", [])),
	})


func saveRomRoots(_id: int, roots: PackedStringArray) -> String:
	var clean: Array[String] = []
	for r: String in roots:
		var trimmed := r.strip_edges()
		if not trimmed.is_empty() and not (trimmed in clean):
			clean.append(trimmed)
	_settings["rom_roots"] = clean
	LinuxStore.save_settings(_settings)
	return JSON.stringify({"ok": true, "roots": clean})


func createEsdeFolders(_id: int, root_path: String) -> String:
	return JSON.stringify(_scanner.create_esde_folder_structure(root_path))


func previewRomRoots(_id: int, roots: PackedStringArray) -> String:
	var list: Array[String] = []
	for r: String in roots:
		list.append(r)
	var res := _scanner.discover_roots(list, _catalog, _players, _library)
	return JSON.stringify({
		"ok": true,
		"summary": res["summary"],
		"total_games": res["total_games"],
	})


func applyRomRoots(_id: int, roots: PackedStringArray) -> String:
	var list: Array[String] = []
	for r: String in roots:
		var trimmed := r.strip_edges()
		if not trimmed.is_empty() and not (trimmed in list):
			list.append(trimmed)
	_settings["rom_roots"] = list
	_settings["first_launch"] = false
	LinuxStore.save_settings(_settings)

	scan_progress.emit(JSON.stringify({"running": true, "message": "Scanning game folders…"}))
	var res := _scanner.discover_roots(list, _catalog, _players, _library)
	_library = res["library"]
	_facts_cache = _scanner.get_facts_cache()
	LinuxStore.save_library(_library)
	LinuxStore.save_facts_cache(_facts_cache)
	_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
	var cached := _art.cached_art_for_library(_library)
	var total := LinuxStore.as_int(res.get("total_games", 0))
	scan_progress.emit(JSON.stringify({"running": false, "total_games": total, "message": "Scan complete · %d games" % total}))
	return JSON.stringify({
		"ok": true,
		"library": _wire_library(_library),
		"art": cached["art"],
		"absent": cached["absent"],
		"summary": res["summary"],
		"total_games": total,
	})


func startBackgroundRootScan() -> void:
	var roots := _configured_rom_roots()
	if roots.is_empty():
		return
	if _bg_scan_running:
		_bg_scan_queued = true
		return
	_bg_scan_running = true
	_bg_scan_queued = false
	_bg_pending_batches.clear()
	_bg_discovered_pids.clear()
	_bg_total_games = 0
	scan_progress.emit(JSON.stringify({"running": true, "message": "Scanning oldest consoles first…"}))
	var lib_copy := _library.duplicate(true)
	var cat := _catalog
	WorkerThreadPool.add_task(func() -> void:
		var collector := LinuxScanner.new()
		var batches := collector.collect_root_batches(roots, cat, lib_copy)
		call_deferred(&"_on_bg_batches_collected", batches)
	)


func _on_bg_batches_collected(batches: Array[Dictionary]) -> void:
	_bg_pending_batches = batches
	_bg_discovered_pids.clear()
	for b in batches:
		_bg_discovered_pids[str(b.get("platform_id", ""))] = true
	if _bg_pending_batches.is_empty():
		_finish_background_scan()
		return
	_dispatch_next_bg_batch()


func _dispatch_next_bg_batch() -> void:
	if _bg_pending_batches.is_empty():
		_finish_background_scan()
		return
	var batch: Dictionary = _bg_pending_batches.pop_front()
	var lib_copy := _library.duplicate(true)
	var facts_copy := _facts_cache.duplicate(true)
	var cat := _catalog
	var pl := _players
	WorkerThreadPool.add_task(func() -> void:
		var bg_scanner := LinuxScanner.new()
		bg_scanner.set_facts_cache(facts_copy)
		var res := bg_scanner.scan_root_batch(batch, cat, pl, lib_copy)
		res["facts_cache"] = bg_scanner.get_facts_cache()
		call_deferred(&"_on_bg_batch_done", res)
	)


func _on_bg_batch_done(res: Dictionary) -> void:
	var new_facts := LinuxStore.as_dict(res.get("facts_cache", {}))
	for k: Variant in new_facts.keys():
		_facts_cache[k] = new_facts[k]
	_scanner.set_facts_cache(_facts_cache)
	LinuxStore.save_facts_cache(_facts_cache)

	var entry := LinuxStore.as_dict(res.get("entry", {}))
	var pid := str(entry.get("platform_id", ""))
	var count := LinuxStore.as_int(entry.get("games", 0))
	_bg_total_games += count

	var batch_lib := LinuxStore.as_dict(res.get("library", {}))
	var changed := not batch_lib.is_empty() and _platform_game_ids(_library, pid) != _platform_game_ids(batch_lib, pid)
	if changed:
		_library = batch_lib
		LinuxStore.save_library(_library)
		_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
		var cached := _art.cached_art_for_library(_library)
		library_reloaded.emit(JSON.stringify({
			"ok": true,
			"library": _wire_library(_library),
			"art": cached["art"],
			"absent": cached["absent"],
			"total_games": _bg_total_games,
		}))
	if not _bg_pending_batches.is_empty():
		scan_progress.emit(JSON.stringify({
			"running": true,
			"message": "Found %s (%d games) · scanning newer consoles…" % [pid.to_upper(), count],
		}))
		_dispatch_next_bg_batch()
	else:
		_finish_background_scan()


func _finish_background_scan() -> void:
	var prev_ids := _all_game_ids(_library)
	var pruned := _scanner.prune_missing_root_platforms(_library, _bg_discovered_pids)
	if prev_ids != _all_game_ids(pruned):
		_library = pruned
		LinuxStore.save_library(_library)
		var cached := _art.cached_art_for_library(_library)
		library_reloaded.emit(JSON.stringify({
			"ok": true,
			"library": _wire_library(_library),
			"art": cached["art"],
			"absent": cached["absent"],
			"total_games": _bg_total_games,
		}))
	_bg_scan_running = false
	scan_progress.emit(JSON.stringify({
		"running": false,
		"total_games": _bg_total_games,
		"message": "Scan complete · %d games" % _bg_total_games,
	}))
	if _bg_scan_queued:
		_bg_scan_queued = false
		startBackgroundRootScan()


func suggestedPaths() -> String:
	var home := OS.get_environment("HOME")
	var rom_candidates: Array[String] = []
	for rel: String in ["ROMs", "Roms", "Emulation/roms", "Games/roms"]:
		var p := home.path_join(rel)
		if DirAccess.dir_exists_absolute(p):
			rom_candidates.append(p)
	var bios_guess := LinuxPlayers.configured_bios_dir()
	if bios_guess.is_empty():
		for rel: String in ["Emulation/bios", "ROMs/bios", "bios"]:
			var p := home.path_join(rel)
			if DirAccess.dir_exists_absolute(p):
				bios_guess = p
				break
	return JSON.stringify({
		"home": home,
		"rom_candidates": rom_candidates,
		"default_rom_root": home.path_join("ROMs"),
		"bios_guess": bios_guess,
		"default_bios_dir": home.path_join("ROMs/bios"),
	})


func createBiosFolder(_id: int, path: String) -> String:
	var clean := path.strip_edges()
	if clean.is_empty():
		return JSON.stringify({"ok": false, "detail": "Pick a valid BIOS folder path."})
	if DirAccess.make_dir_recursive_absolute(clean) != OK and not DirAccess.dir_exists_absolute(clean):
		return JSON.stringify({"ok": false, "detail": "Could not create %s" % clean})
	_settings["bios_dir"] = clean
	LinuxStore.save_settings(_settings)
	return JSON.stringify({"ok": true, "bios_dir": clean})


func recommendedCores() -> String:
	return JSON.stringify(LinuxCores.recommended_status(_players))


func downloadRecommendedCores(request_id: int) -> void:
	var res := await _cores.download_recommended(_players, self, func(done: int, total: int, core_id: String, st: String) -> void:
		core_download_progress.emit(JSON.stringify({"done": done, "total": total, "core": core_id, "state": st})))
	res["request_id"] = request_id
	res["status"] = LinuxCores.recommended_status(_players)
	answered.emit(JSON.stringify(res))


func verifyRetroAchievements(request_id: int, username: String, api_key: String) -> void:
	var res := await _ra.verify_credentials(username, api_key, self)
	if LinuxStore.as_bool(res.get("ok", false)):
		_settings["ra_username"] = str(res["user"])
		_settings["ra_api_key"] = api_key.strip_edges()
		LinuxStore.save_settings(_settings)
	res["request_id"] = request_id
	answered.emit(JSON.stringify(res))


func clearRetroAchievements() -> void:
	_settings["ra_username"] = ""
	_settings["ra_api_key"] = ""
	LinuxStore.save_settings(_settings)


func completeOnboarding(_id: int, payload: Dictionary) -> String:
	var roots: Array[String] = []
	for r_var: Variant in LinuxStore.as_array(payload.get("rom_roots", [])):
		var s := str(r_var).strip_edges()
		if not s.is_empty() and not (s in roots):
			roots.append(s)
	if not roots.is_empty():
		_settings["rom_roots"] = roots
	var bios := str(payload.get("bios_dir", "")).strip_edges()
	if not bios.is_empty():
		_settings["bios_dir"] = bios
	_settings["onboarding_done"] = true
	_settings["first_launch"] = false
	LinuxStore.save_settings(_settings)
	return JSON.stringify({"ok": true})


func playStats() -> String:
	return JSON.stringify(_play_stats)


func fileServerPaths() -> String:
	return JSON.stringify({
		"roms": _configured_rom_roots(),
		"bios": str(_settings.get("bios_dir", "")),
	})


func cleanupReport() -> String:
	return JSON.stringify({
		"name_candidates": LinuxCleanup.name_clean_candidates(_library),
		"duplicates": LinuxCleanup.find_duplicates(_library),
	})


func deleteGameFiles(_id: int, game_id: String) -> String:
	return _delete_games_by_ids(PackedStringArray([game_id]))


func deleteGamesBatch(_id: int, game_ids: PackedStringArray) -> String:
	return _delete_games_by_ids(game_ids)


func _delete_games_by_ids(game_ids: PackedStringArray) -> String:
	var target_set: Dictionary = {}
	for gid: String in game_ids:
		if not gid.is_empty():
			target_set[gid] = true
	if target_set.is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})
	var games: Array = _library.get("games", [])
	var kept: Array = []
	var deleted: Array[String] = []
	var found := 0
	for g_var: Variant in games:
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty():
			continue
		var gid := str(g.get("id", ""))
		if not target_set.has(gid):
			kept.append(g)
			continue
		found += 1
		for p_var: Variant in LinuxStore.as_array(g.get("file_paths", [])):
			var p := str(p_var)
			if not p.is_empty() and FileAccess.file_exists(p):
				if DirAccess.remove_absolute(p) == OK:
					deleted.append(p)
	if found == 0:
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})
	_library["games"] = kept
	_library = _scanner.rebuild_shelves(_library)
	LinuxStore.save_library(_library)
	var cached := _art.cached_art_for_library(_library)
	return JSON.stringify({
		"ok": true,
		"deleted": deleted,
		"library": _wire_library(_library),
		"art": cached["art"],
		"absent": cached["absent"],
	})


func gameDetailsSnapshot(game_id: String) -> String:
	var g := _find_game(game_id)
	if g.is_empty():
		return JSON.stringify({"ok": false})
	var ra_gid := LinuxStore.as_int(g.get("ra_game_id", 0))
	var cached_ra := _ra.cached_game_panel_info(ra_gid) if ra_gid > 0 else {}
	return JSON.stringify(_compose_game_details(g, cached_ra))


func fetchGameDetails(game_id: String, force_refresh: bool = false) -> void:
	var g := _find_game(game_id)
	if g.is_empty():
		return
	var pid := str(g.get("platform_id", ""))
	var meta := _scanner.platform_meta(pid)
	var ra_cid := LinuxStore.as_int(meta.get("ra_console_id", 0))
	var username := str(_settings.get("ra_username", "")).strip_edges()
	var api_key := str(_settings.get("ra_api_key", "")).strip_edges()
	if username.is_empty() or api_key.is_empty() or ra_cid <= 0:
		var offline_status := "no_ra_credentials" if username.is_empty() or api_key.is_empty() else "no_ra_platform"
		game_details_loaded.emit(JSON.stringify(_compose_game_details(g, {"ok": false, "status": offline_status})))
		return
	if _ra_fetching_id == game_id and not force_refresh:
		return
	_ra_fetching_id = game_id
	var g_copy := g.duplicate(true)
	var ra_info := await _ra.fetch_game_panel_info(g_copy, ra_cid, username, api_key, self, force_refresh)
	if _ra_fetching_id == game_id:
		_ra_fetching_id = ""
	var resolved_ra_gid := LinuxStore.as_int(ra_info.get("ra_game_id", 0))
	if resolved_ra_gid > 0 and LinuxStore.as_int(g.get("ra_game_id", 0)) != resolved_ra_gid:
		g["ra_game_id"] = resolved_ra_gid
		LinuxStore.save_library(_library)
	game_details_loaded.emit(JSON.stringify(_compose_game_details(g, ra_info)))


func _compose_game_details(game: Dictionary, ra_info: Dictionary) -> Dictionary:
	var gid := str(game.get("id", ""))
	var pid := str(game.get("platform_id", ""))
	var meta := _scanner.platform_meta(pid)
	var stats := LinuxStore.as_dict(_play_stats.get(gid, {}))
	var paths := LinuxStore.as_array(game.get("file_paths", []))
	var primary_name := str(paths[0]).get_file() if not paths.is_empty() else ""
	var era_year := LinuxStore.as_int(meta.get("era_year", 0))
	var released := str(ra_info.get("released", "")).strip_edges()
	if released.is_empty() and era_year > 0:
		released = str(era_year)
	return {
		"ok": true,
		"game_id": gid,
		"platform_id": pid,
		"title": str(game.get("title", "")),
		"regions": game.get("regions", []),
		"file_name": primary_name,
		"era_year": era_year,
		"released": released,
		"plays": LinuxStore.as_int(stats.get("plays", 0)),
		"playtime_s": LinuxStore.as_int(stats.get("playtime_s", 0)),
		"last_session_s": LinuxStore.as_int(stats.get("last_session_s", 0)),
		"last_played_at": LinuxStore.as_int(stats.get("last_played_at", 0)),
		"ra": ra_info,
	}


func _all_game_ids(lib: Dictionary) -> Array[String]:
	var ids: Array[String] = []
	for g_var: Variant in lib.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if not g.is_empty():
			ids.append(str(g.get("id", "")))
	ids.sort()
	return ids


func _configured_rom_roots() -> Array[String]:
	var out: Array[String] = []
	for r_var: Variant in LinuxStore.as_array(_settings.get("rom_roots", [])):
		var s := str(r_var).strip_edges()
		if not s.is_empty() and not (s in out):
			out.append(s)
	return out


func saveSetting(_id: int, key: String, value: String) -> String:
	if key == "hidden_shelves":
		var parsed: Variant = JSON.parse_string(value)
		_settings[key] = LinuxStore.as_array(parsed) if parsed is Array else []
	else:
		match typeof(_settings.get(key)):
			TYPE_BOOL:
				_settings[key] = (value == "true")
			TYPE_INT:
				_settings[key] = value.to_int()
			TYPE_ARRAY:
				var parsed_arr: Variant = JSON.parse_string(value)
				_settings[key] = LinuxStore.as_array(parsed_arr) if parsed_arr is Array else []
			_:
				_settings[key] = value
	if key == "first_launch":
		_settings["first_launch"] = (value == "true")
	LinuxStore.save_settings(_settings)
	return JSON.stringify({"ok": true})


func library(_id: int) -> String:
	var cached := _art.cached_art_for_library(_library)
	_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
	return JSON.stringify({
		"ok": true,
		"library": _wire_library(_library),
		"art": cached["art"],
		"absent": cached["absent"],
		"arrivals": _arrivals,
	})


func currentLibrary(_id: int) -> String:
	return JSON.stringify({
		"ok": true,
		"library": _wire_library(_library),
	})


func persistedFolders(_id: int) -> String:
	var folders: Array[Dictionary] = []
	var setups := LinuxStore.as_dict(_library.get("setups", {}))
	var seen: Dictionary = {}
	for setup_var: Variant in setups.values():
		var setup := LinuxStore.as_dict(setup_var)
		if setup.is_empty():
			continue
		var uri := str(setup.get("folder_uri", ""))
		if uri.is_empty() or seen.has(uri):
			continue
		seen[uri] = true
		folders.append({
			"uri": uri,
			"name": uri.get_file(),
			"path": uri,
		})
	return JSON.stringify({"ok": true, "folders": folders})


func pickFolder(request_id: int) -> void:
	var start_dir := OS.get_environment("HOME")
	_open_embedded_dialog(
		"Select Game Folder",
		start_dir,
		FileDialog.FILE_MODE_OPEN_DIR,
		PackedStringArray(),
		func(chosen: String) -> void:
			if chosen.is_empty():
				answered.emit(JSON.stringify({
					"request_id": request_id,
					"ok": false,
					"code": AndroidServices.Result.CANCELLED,
				}))
				return
			answered.emit(JSON.stringify({
				"request_id": request_id,
				"ok": true,
				"folder": {
					"uri": chosen,
					"name": chosen.get_file(),
					"path": chosen,
					"folders": Array(_list_subdirs(chosen)),
				},
			}))
	)


func pickLabelPicture(request_id: int) -> void:
	_open_embedded_dialog(
		"Select Label Image",
		OS.get_environment("HOME"),
		FileDialog.FILE_MODE_OPEN_FILE,
		PackedStringArray(["*.png,*.jpg,*.jpeg,*.webp ; Images"]),
		func(path: String) -> void:
			if path.is_empty():
				answered.emit(JSON.stringify({
					"request_id": request_id,
					"ok": false,
					"code": AndroidServices.Result.CANCELLED,
				}))
				return
			var img := Image.new()
			if img.load(path) != OK or img.is_empty():
				answered.emit(JSON.stringify({
					"request_id": request_id,
					"ok": false,
					"code": AndroidServices.Result.UNREADABLE_IMAGE,
				}))
				return
			_last_picked_picture = path
			answered.emit(JSON.stringify({
				"request_id": request_id,
				"ok": true,
				"path": path,
				"width": img.get_width(),
				"height": img.get_height(),
			}))
	)


func _open_embedded_dialog(
		title: String,
		start_dir: String,
		mode: FileDialog.FileMode,
		filters: PackedStringArray,
		on_done: Callable
) -> void:
	var root_win := get_tree().root
	root_win.gui_embed_subwindows = true
	var dialog := FileDialog.new()
	dialog.title = title
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = false
	dialog.exclusive = true
	dialog.file_mode = mode
	dialog.current_dir = start_dir
	if not filters.is_empty():
		dialog.filters = filters

	var state := {"done": false}
	var finish := func(value: String) -> void:
		if LinuxStore.as_bool(state["done"]):
			return
		state["done"] = true
		dialog.queue_free()
		on_done.call(value)

	dialog.dir_selected.connect(finish)
	dialog.file_selected.connect(finish)
	dialog.canceled.connect(func() -> void: finish.call(""))
	dialog.close_requested.connect(func() -> void: finish.call(""))
	root_win.add_child(dialog)
	dialog.popup_centered_ratio(0.75)


func keepOwnLabel(_id: int, game_id: String, zoom: float, x: float, y: float, proportion: float) -> String:
	if _last_picked_picture.is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.NO_IMAGE})
	var res := _art.keep_own_label(game_id, _last_picked_picture, zoom, x, y, proportion)
	if LinuxStore.as_bool(res.get("ok", false)):
		for g_var: Variant in _library.get("games", []):
			var g := LinuxStore.as_dict(g_var)
			if not g.is_empty() and str(g.get("id", "")) == game_id:
				g["label_own"] = true
				break
		LinuxStore.save_library(_library)
	return JSON.stringify(res)


func previewPlatform(_id: int, platform_id: String, setup: Dictionary) -> String:
	var count := _scanner.preview_count(platform_id, setup, _catalog)
	return JSON.stringify({"ok": true, "report": {"games": count, "milliseconds": 1}})


func setUpPlatform(_id: int, platform_id: String, setup: Dictionary) -> String:
	if not _catalog.has_platform(platform_id):
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_PLATFORM})
	_settings["first_launch"] = false
	LinuxStore.save_settings(_settings)

	var variant := str(setup.get("variant_id", ""))
	if not variant.is_empty():
		var variants := LinuxStore.as_dict(_library.get("console_variants", {}))
		variants[platform_id] = variant
		_library["console_variants"] = variants

	if setup.has("folder_uri") and not str(setup.get("folder_uri", "")).is_empty():
		_library = _scanner.scan_platform(platform_id, setup, _catalog, _library)
	else:
		_library["revision"] = LinuxStore.as_int(_library.get("revision", 0)) + 1

	LinuxStore.save_library(_library)
	_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
	var cached := _art.cached_art_for_library(_library)
	return JSON.stringify({
		"ok": true,
		"library": _wire_library(_library),
		"art": cached["art"],
		"absent": cached["absent"],
	})


func scanPlatform(_id: int, platform_id: String) -> String:
	var setups := LinuxStore.as_dict(_library.get("setups", {}))
	if not setups.has(platform_id):
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.NO_FOLDER})
	var started := Time.get_ticks_msec()
	var setup := LinuxStore.as_dict(setups[platform_id])
	_library = _scanner.scan_platform(platform_id, setup, _catalog, _library)
	LinuxStore.save_library(_library)
	_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
	var count := _platform_game_count(_library, platform_id)
	return JSON.stringify({
		"ok": true,
		"library": _wire_library(_library),
		"report": {"games": count, "milliseconds": Time.get_ticks_msec() - started},
		"arrivals": _arrivals,
	})


func refreshPlatform(_id: int, platform_id: String) -> String:
	var setups := LinuxStore.as_dict(_library.get("setups", {}))
	if not setups.has(platform_id):
		return JSON.stringify({"ok": true, "arrivals": _arrivals})
	var setup := LinuxStore.as_dict(setups[platform_id])
	var before_ids := _platform_game_ids(_library, platform_id)
	var updated := _scanner.scan_platform(platform_id, setup, _catalog, _library)
	var after_ids := _platform_game_ids(updated, platform_id)
	if before_ids == after_ids:
		return JSON.stringify({"ok": true, "arrivals": _arrivals})

	_library = updated
	var unseen: Array = _arrivals.get("unseen", [])
	var announced := LinuxStore.as_dict(_arrivals.get("announced", {}))
	var new_for_plat: Array = announced.get(platform_id, [])
	for gid: String in after_ids:
		if gid not in before_ids:
			if gid not in unseen:
				unseen.append(gid)
			if gid not in new_for_plat:
				new_for_plat.append(gid)
	_arrivals["unseen"] = unseen
	if not new_for_plat.is_empty():
		announced[platform_id] = new_for_plat
	_arrivals["announced"] = announced
	LinuxStore.save_library(_library)
	LinuxStore.save_arrivals(_arrivals)
	_art.enqueue_missing(_library, str(_settings.get("preferred_region", "North America")), _catalog, self, self)
	return JSON.stringify({"ok": true, "arrivals": _arrivals, "library": _wire_library(_library)})


func enterConsole(_id: int, platform_id: String) -> String:
	var announced := LinuxStore.as_dict(_arrivals.get("announced", {}))
	announced.erase(platform_id)
	_arrivals["announced"] = announced
	LinuxStore.save_arrivals(_arrivals)
	return JSON.stringify({"ok": true, "arrivals": _arrivals})


func leaveGame(_id: int, game_id: String) -> String:
	var unseen: Array = _arrivals.get("unseen", [])
	_arrivals["unseen"] = unseen.filter(func(x: Variant) -> bool: return str(x) != game_id)
	LinuxStore.save_arrivals(_arrivals)
	return JSON.stringify({"ok": true, "arrivals": _arrivals})


func removePlatform(_id: int, platform_id: String) -> String:
	_library = _scanner.remove_platform(_library, platform_id)
	LinuxStore.save_library(_library)
	return JSON.stringify({"ok": true, "library": _wire_library(_library)})


func selectGame(_id: int, game_id: String) -> String:
	var shelves: Array = _library.get("shelves", [])
	var all_games: Array = _library.get("games", [])
	for si in shelves.size():
		var sh := LinuxStore.as_dict(shelves[si])
		var idxs: Array = sh.get("game_indexes", [])
		for pos in idxs.size():
			var gi := LinuxStore.as_int(idxs[pos], -1)
			if gi >= 0 and gi < all_games.size():
				var g := LinuxStore.as_dict(all_games[gi])
				if str(g.get("id", "")) == game_id:
					sh["selected"] = pos
					_library["selected_shelf"] = si
					LinuxStore.save_library(_library)
					return JSON.stringify({"ok": true})
	return JSON.stringify({"ok": true})


func renameGame(_id: int, game_id: String, shown: String) -> String:
	var cleaned := shown.strip_edges().left(80)
	for g_var: Variant in _library.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty() or str(g.get("id", "")) != game_id:
			continue
		var orig := str(g.get("original_title", g.get("title", "")))
		if cleaned.is_empty() or cleaned == orig:
			g["title"] = orig
			g.erase("original_title")
			_library = _scanner.rebuild_shelves(_library)
			LinuxStore.save_library(_library)
			return JSON.stringify({"ok": true, "title": orig})
		g["original_title"] = orig
		g["title"] = cleaned
		_library = _scanner.rebuild_shelves(_library)
		LinuxStore.save_library(_library)
		return JSON.stringify({"ok": true, "title": cleaned, "original_title": orig})
	return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})


func orderConsoles(_id: int, platform_ids: PackedStringArray) -> String:
	var shelves: Array = _library.get("shelves", [])
	var selected: Variant = shelves[LinuxStore.as_int(_library.get("selected_shelf", 0))] if not shelves.is_empty() else null
	shelves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := platform_ids.find(str(a.get("platform_id", "")))
		var ib := platform_ids.find(str(b.get("platform_id", "")))
		return ia < ib
	)
	_library["shelves"] = shelves
	_library["selected_shelf"] = maxi(0, shelves.find(selected))
	_library["revision"] = LinuxStore.as_int(_library.get("revision", 0)) + 1
	LinuxStore.save_library(_library)
	return JSON.stringify({"ok": true})


func placeConsole(_id: int, platform_id: String, gap: int) -> String:
	var order: Array[String] = []
	for sh_var: Variant in _library.get("shelves", []):
		var sh := LinuxStore.as_dict(sh_var)
		var pid := str(sh.get("platform_id", ""))
		if pid != platform_id and not pid.is_empty():
			order.append(pid)
	if gap < 0 or gap > order.size():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.GAP_OUT_OF_RANGE})
	order.insert(gap, platform_id)
	return JSON.stringify({"ok": true, "order": order})


func labelVariants(_id: int, game_id: String) -> String:
	var g := _find_game(game_id)
	if g.is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})
	var variants := _art.label_variants(g, str(_settings.get("preferred_region", "North America")))
	return JSON.stringify({"ok": true, "variants": variants})


func chooseLabel(request_id: int, game_id: String, region: String, source: String) -> void:
	var g := _find_game(game_id)
	if g.is_empty():
		answered.emit(JSON.stringify({"request_id": request_id, "ok": false, "code": AndroidServices.Result.UNKNOWN_GAME}))
		return
	var res := await _art.choose_variant(g, region, source, _catalog, self)
	res["request_id"] = request_id
	if LinuxStore.as_bool(res.get("ok", false)):
		for gv: Variant in _library.get("games", []):
			var gd := LinuxStore.as_dict(gv)
			if not gd.is_empty() and str(gd.get("id", "")) == game_id:
				gd["label_region"] = region
				gd["label_source"] = source
				gd["label_own"] = false
				break
		LinuxStore.save_library(_library)
	answered.emit(JSON.stringify(res))


func checkLaunch(_id: int, request: Dictionary) -> String:
	var gid := str(request.get("game_id", ""))
	var disc := LinuxStore.as_int(request.get("disc", 0), 0)
	var g := _find_game(gid)
	if g.is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})
	var pid := str(g.get("platform_id", ""))
	var setups := LinuxStore.as_dict(_library.get("setups", {}))
	var setup := LinuxStore.as_dict(setups.get(pid, {}))
	var player_id := str(setup.get("player_id", ""))
	var paths: Array = g.get("file_paths", [])
	if disc < 0 or disc >= paths.size():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.GAME_MISSING})
	var res := _players.check_launch(pid, player_id, str(paths[disc]), _catalog)
	return JSON.stringify({
		"ok": LinuxStore.as_bool(res.get("ok", false)),
		"code": str(res.get("code", "")),
		"detail": str(res.get("detail", "")),
	})


func launchGame(_id: int, request: Dictionary) -> String:
	var gid := str(request.get("game_id", ""))
	var disc := LinuxStore.as_int(request.get("disc", 0), 0)
	var g := _find_game(gid)
	if g.is_empty():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.UNKNOWN_GAME})
	var pid := str(g.get("platform_id", ""))
	var setups := LinuxStore.as_dict(_library.get("setups", {}))
	var setup := LinuxStore.as_dict(setups.get(pid, {}))
	var player_id := str(setup.get("player_id", ""))
	var paths: Array = g.get("file_paths", [])
	if disc < 0 or disc >= paths.size():
		return JSON.stringify({"ok": false, "code": AndroidServices.Result.GAME_MISSING})
	var bios_dir := str(_settings.get("bios_dir", ""))
	var res := _players.start_game(pid, player_id, str(paths[disc]), _catalog, bios_dir)
	if LinuxStore.as_bool(res.get("ok", false)):
		_active_pid = LinuxStore.as_int(res.get("pid", -1), -1)
		_launch_game_id = gid
		_launch_started_ms = Time.get_ticks_msec()
		if _active_pid > 0:
			_poll_timer.start()
		return JSON.stringify({"ok": true})
	return JSON.stringify({"ok": false, "code": str(res.get("code", "")), "detail": str(res.get("detail", ""))})


func has_active_emulator() -> bool:
	return _active_pid > 0 and OS.is_process_running(_active_pid)


func _poll_emulator_process() -> void:
	if _active_pid <= 0:
		_poll_timer.stop()
		return
	if not OS.is_process_running(_active_pid):
		_active_pid = -1
		_poll_timer.stop()
		var finished_game_id := _launch_game_id
		if not _launch_game_id.is_empty():
			var elapsed_s := maxi(1, roundi(float(Time.get_ticks_msec() - _launch_started_ms) / 1000.0))
			_play_stats = LinuxPlayers.record_session_end(
				_play_stats, _launch_game_id, elapsed_s, int(Time.get_unix_time_from_system())
			)
			LinuxStore.save_play_stats(_play_stats)
			_launch_game_id = ""
			_launch_started_ms = 0
		if not OS.has_feature("headless"):
			DisplayServer.window_move_to_foreground()
		emulator_exited.emit()
		if not finished_game_id.is_empty():
			fetchGameDetails(finished_game_id, true)


func _find_game(game_id: String) -> Dictionary:
	for g_var: Variant in _library.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if not g.is_empty() and str(g.get("id", "")) == game_id:
			return g
	return {}


func _platform_game_count(lib: Dictionary, platform_id: String) -> int:
	var n := 0
	for g_var: Variant in lib.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if not g.is_empty() and str(g.get("platform_id", "")) == platform_id:
			n += 1
	return n


func _platform_game_ids(lib: Dictionary, platform_id: String) -> Array[String]:
	var ids: Array[String] = []
	for g_var: Variant in lib.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if not g.is_empty() and str(g.get("platform_id", "")) == platform_id:
			ids.append(str(g.get("id", "")))
	ids.sort()
	return ids


func _wire_library(lib: Dictionary) -> Dictionary:
	var clean := lib.duplicate(true)
	for g_var: Variant in clean.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if not g.is_empty():
			g.erase("file_paths")
			g.erase("ra_hash")
			g.erase("serial")
	return clean


static func _list_subdirs(path: String) -> PackedStringArray:
	var dirs: Array[String] = []
	var d := DirAccess.open(path)
	if d == null:
		return PackedStringArray()
	d.list_dir_begin()
	var entry_name := d.get_next()
	while not entry_name.is_empty():
		if not entry_name.begins_with(".") and d.current_is_dir():
			dirs.append(entry_name)
		entry_name = d.get_next()
	d.list_dir_end()
	dirs.sort()
	return PackedStringArray(dirs)


static func _read_linux_battery() -> Dictionary:
	var base := "/sys/class/power_supply"
	var d := DirAccess.open(base)
	if d == null:
		return {"level_percent": 100.0, "plugged": true}
	d.list_dir_begin()
	var entry_name := d.get_next()
	while not entry_name.is_empty():
		if entry_name.begins_with("BAT"):
			var cap_path := base.path_join(entry_name).path_join("capacity")
			var stat_path := base.path_join(entry_name).path_join("status")
			if FileAccess.file_exists(cap_path):
				var cap := FileAccess.get_file_as_string(cap_path).strip_edges().to_float()
				var st := FileAccess.get_file_as_string(stat_path).strip_edges().to_lower() if FileAccess.file_exists(stat_path) else ""
				d.list_dir_end()
				return {"level_percent": clampf(cap, 0.0, 100.0), "plugged": st != "discharging"}
		entry_name = d.get_next()
	d.list_dir_end()
	return {"level_percent": 100.0, "plugged": true}

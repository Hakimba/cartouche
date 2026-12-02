# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxStore
extends RefCounted
## Atomic JSON storage for Cartouche on Linux under `user://`.

const LIBRARY_FILE := "user://linux_library.json"
const SETTINGS_FILE := "user://linux_settings.json"
const SELECTION_FILE := "user://linux_selection.json"
const ARRIVALS_FILE := "user://linux_arrivals.json"
const FACTS_FILE := "user://linux_facts_cache.json"
const PLAY_STATS_FILE := "user://linux_play_stats.json"
const ART_ABSENT_FILE := "user://linux_art_absent.json"
const ART_DIR := "user://linux_art"
const CORES_DIR := "user://linux_cores"
const RA_CACHE_DIR := "user://linux_ra_cache"
const SCHEMA_VERSION := 1


static func as_int(v: Variant, fallback: int = 0) -> int:
	if v is int:
		var i: int = v
		return i
	if v is float:
		var f: float = v
		return int(f)
	return fallback


static func as_float(v: Variant, fallback: float = 0.0) -> float:
	if v is float:
		var f: float = v
		return f
	if v is int:
		var i: int = v
		return float(i)
	return fallback


static func as_bool(v: Variant, fallback: bool = false) -> bool:
	if v is bool:
		var b: bool = v
		return b
	return fallback


static func as_dict(v: Variant) -> Dictionary:
	if v is Dictionary:
		var d: Dictionary = v
		return d
	return {}


static func as_array(v: Variant) -> Array:
	if v is Array:
		var a: Array = v
		return a
	return []


static func ensure_art_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ART_DIR))


static func art_file_path(game_id: String, suffix: String = "png") -> String:
	ensure_art_dir()
	return ProjectSettings.globalize_path(ART_DIR).path_join("%s.%s" % [game_id.md5_text(), suffix])


static func read_json_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


static func write_json_atomic(path: String, data: Dictionary) -> bool:
	var global_path := ProjectSettings.globalize_path(path) if path.begins_with("user://") else path
	DirAccess.make_dir_recursive_absolute(global_path.get_base_dir())
	var tmp := global_path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.flush()
	file.close()
	var err := DirAccess.rename_absolute(tmp, global_path)
	if err != OK:
		var direct := FileAccess.open(global_path, FileAccess.WRITE)
		if direct == null:
			DirAccess.remove_absolute(tmp)
			return false
		direct.store_string(JSON.stringify(data, "\t"))
		direct.close()
		DirAccess.remove_absolute(tmp)
	return true


static func default_settings() -> Dictionary:
	return {
		"first_launch": true,
		"onboarding_done": false,
		"rom_roots": [],
		"bios_dir": "",
		"ra_username": "",
		"ra_api_key": "",
		"window_fullscreen": false,
		"edge_smoothing": "4x",
		"games_float": false,
		"sound_level": 10,
		"backdrop": "light",
		"pixel_veil": true,
		"pink_mode": false,
		"games_in_line": false,
		"preferred_region": "North America",
		"button_styles": ["xbox", "nintendo", "playstation"],
		"edge_smoothings": ["4x", "2x", "off"],
		"preferred_regions": [
			"Europe", "North America", "Japan", "France", "Germany", "United Kingdom",
			"Spain", "Italy", "Netherlands", "Australia", "Brazil", "Korea", "China", "Taiwan", "World",
		],
		"languages": ["en", "fr", "de", "es", "it", "pt", "pt_BR", "ja"],
		"backdrops": ["light", "dark", "light_grey", "anthracite", "device"],
		"hidden_shelves": [],
		"ok": true,
	}


static func load_settings() -> Dictionary:
	var defaults := default_settings()
	var stored := read_json_dict(SETTINGS_FILE)
	if stored.is_empty():
		return defaults
	for key: Variant in stored.keys():
		var k := str(key)
		defaults[k] = stored[key]
	defaults["ok"] = true
	return defaults


static func save_settings(settings_dict: Dictionary) -> bool:
	var to_save := settings_dict.duplicate(true)
	to_save.erase("ok")
	return write_json_atomic(SETTINGS_FILE, to_save)


static func load_library() -> Dictionary:
	var stored := read_json_dict(LIBRARY_FILE)
	if stored.is_empty():
		return {
			"version": SCHEMA_VERSION,
			"revision": 1,
			"setups": {},
			"games": [],
			"console_variants": {},
			"shelves": [],
			"selected_shelf": 0,
		}
	return stored


static func save_library(lib: Dictionary) -> bool:
	lib["version"] = SCHEMA_VERSION
	return write_json_atomic(LIBRARY_FILE, lib)


static func load_arrivals() -> Dictionary:
	var stored := read_json_dict(ARRIVALS_FILE)
	if stored.is_empty():
		return {"unseen": [], "announced": {}}
	return stored


static func save_arrivals(arrivals: Dictionary) -> bool:
	return write_json_atomic(ARRIVALS_FILE, arrivals)


static func load_selection() -> Dictionary:
	return read_json_dict(SELECTION_FILE)


static func save_selection(selection: Dictionary) -> bool:
	return write_json_atomic(SELECTION_FILE, selection)


static func load_facts_cache() -> Dictionary:
	return read_json_dict(FACTS_FILE)


static func save_facts_cache(facts: Dictionary) -> bool:
	return write_json_atomic(FACTS_FILE, facts)


static func load_play_stats() -> Dictionary:
	return read_json_dict(PLAY_STATS_FILE)


static func save_play_stats(stats: Dictionary) -> bool:
	return write_json_atomic(PLAY_STATS_FILE, stats)


static func load_art_absent() -> Dictionary:
	return read_json_dict(ART_ABSENT_FILE)


static func save_art_absent(absent: Dictionary) -> bool:
	return write_json_atomic(ART_ABSENT_FILE, absent)


static func ensure_cores_dir() -> String:
	var path := ProjectSettings.globalize_path(CORES_DIR)
	DirAccess.make_dir_recursive_absolute(path)
	return path


static func ra_console_cache_path(ra_console_id: int) -> String:
	var dir := ProjectSettings.globalize_path(RA_CACHE_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	return dir.path_join("console_%d.json" % ra_console_id)


static func ra_game_cache_path(ra_game_id: int) -> String:
	var dir := ProjectSettings.globalize_path(RA_CACHE_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	return dir.path_join("game_%d.json" % ra_game_id)

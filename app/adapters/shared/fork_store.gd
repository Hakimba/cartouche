# SPDX-License-Identifier: GPL-3.0-or-later
class_name ForkStore
extends RefCounted
## Shared cross-platform fork state (onboarding, RetroAchievements credentials,
## play stats, hidden shelves, and ES-DE metadata) stored under `user://`.

const STATE_FILE := "user://fork_state.json"
const PLAY_STATS_FILE := "user://fork_play_stats.json"
const RA_IDS_FILE := "user://fork_ra_ids.json"
const ESDE_FOLDERS_PATH := "res://data/esde_folders.json"

static var _esde_cache: Dictionary = {}


static func default_state() -> Dictionary:
	return {
		"onboarding_done": false,
		"rom_roots": [],
		"bios_dir": "",
		"ra_username": "",
		"ra_api_key": "",
		"hidden_shelves": [],
	}


static func load_state() -> Dictionary:
	var defaults := default_state()
	var stored := LinuxStore.read_json_dict(STATE_FILE)
	if stored.is_empty():
		return defaults
	for key: Variant in stored.keys():
		defaults[str(key)] = stored[key]
	return defaults


static func save_state(state: Dictionary) -> bool:
	return LinuxStore.write_json_atomic(STATE_FILE, state)


static func load_play_stats() -> Dictionary:
	return LinuxStore.read_json_dict(PLAY_STATS_FILE)


static func save_play_stats(stats: Dictionary) -> bool:
	return LinuxStore.write_json_atomic(PLAY_STATS_FILE, stats)


static func load_ra_ids() -> Dictionary:
	return LinuxStore.read_json_dict(RA_IDS_FILE)


static func save_ra_ids(ids: Dictionary) -> bool:
	return LinuxStore.write_json_atomic(RA_IDS_FILE, ids)


static func esde_platforms() -> Dictionary:
	if not _esde_cache.is_empty():
		return _esde_cache
	if not FileAccess.file_exists(ESDE_FOLDERS_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ESDE_FOLDERS_PATH))
	if parsed is Dictionary:
		_esde_cache = LinuxStore.as_dict(LinuxStore.as_dict(parsed).get("platforms", {}))
	return _esde_cache


static func platform_meta(platform_id: String) -> Dictionary:
	return LinuxStore.as_dict(esde_platforms().get(platform_id, {}))


static func game_to_dict(game: AndroidServices.Game, facts: Dictionary = {}, ra_ids: Dictionary = {}) -> Dictionary:
	if game == null:
		return {}
	var file_path := str(facts.get("file_path", ""))
	var file_paths: Array = []
	if not file_path.is_empty():
		file_paths.append(file_path)
	return {
		"id": game.id,
		"platform_id": game.platform_id,
		"title": game.title,
		"original_title": game.original_title,
		"regions": Array(game.regions),
		"ra_hash": str(facts.get("ra_hash", "")),
		"ra_game_id": LinuxStore.as_int(ra_ids.get(game.id, 0)),
		"file_name": str(facts.get("file_name", "")),
		"file_paths": file_paths,
	}


static func library_to_dict(lib: AndroidServices.Library, facts_map: Dictionary = {}) -> Dictionary:
	if lib == null:
		return {"games": []}
	var games_out: Array[Dictionary] = []
	for g in lib.games:
		var f := LinuxStore.as_dict(facts_map.get(g.id, {}))
		games_out.append({
			"id": g.id,
			"platform_id": g.platform_id,
			"title": g.title,
			"original_title": g.original_title,
			"file_paths": [str(f.get("file_path", ""))] if not str(f.get("file_path", "")).is_empty() else [],
			"size_bytes": LinuxStore.as_int(f.get("size_bytes", -1), -1),
		})
	return {"games": games_out}


static func compose_game_details(game: Dictionary, ra_info: Dictionary, stats: Dictionary, meta: Dictionary) -> Dictionary:
	var gid := str(game.get("id", ""))
	var pid := str(game.get("platform_id", ""))
	var primary_name := str(game.get("file_name", ""))
	if primary_name.is_empty():
		var paths := LinuxStore.as_array(game.get("file_paths", []))
		if not paths.is_empty():
			primary_name = str(paths[0]).get_file()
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

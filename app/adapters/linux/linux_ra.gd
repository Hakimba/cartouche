# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxRa
extends RefCounted
## RetroAchievements API verification, game matching (hash + normalized title),
## console/game progress caching, and structured achievement parsing for the Games side panel.

const API_BASE := "https://retroachievements.org/API"
const CONSOLE_CACHE_TTL_S := 7 * 86400
const GAME_CACHE_TTL_S := 300

static var _non_alnum := RegEx.create_from_string("[^a-z0-9]+")
static var _tag_regex := RegEx.create_from_string("\\s*[\\(\\[][^\\)\\]]+[\\)\\]]")

var _console_lookups: Dictionary = {}


static func _as_str(v: Variant, fallback: String = "") -> String:
	if v == null:
		return fallback
	var s := str(v).strip_edges()
	if s == "<null>":
		return fallback
	return s


static func normalize_title(text: String) -> String:
	var no_tags := _tag_regex.sub(text, "", true)
	return _non_alnum.sub(no_tags.to_lower(), " ", true).strip_edges()


static func parse_user_profile_response(res_code: int, http_code: int, body: PackedByteArray, requested_user: String) -> Dictionary:
	if res_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "error": "Could not reach RetroAchievements (network error %d)." % res_code}
	if http_code == 401 or http_code == 403 or http_code == 419:
		return {"ok": false, "error": "RetroAchievements rejected that username or Web API key."}
	if http_code == 404:
		return {"ok": false, "error": "RetroAchievements user '%s' was not found." % requested_user}
	if http_code < 200 or http_code >= 300:
		return {"ok": false, "error": "RetroAchievements returned HTTP %d." % http_code}
	var text := body.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {"ok": false, "error": "Unexpected response from RetroAchievements."}
	var profile: Dictionary = parsed
	var resolved_user := str(profile.get("User", "")).strip_edges()
	if resolved_user.is_empty():
		return {"ok": false, "error": "RetroAchievements profile was empty or invalid."}
	return {
		"ok": true,
		"user": resolved_user,
		"points": LinuxStore.as_int(profile.get("TotalPoints", 0)),
		"softcore_points": LinuxStore.as_int(profile.get("TotalSoftcorePoints", 0)),
		"rank": LinuxStore.as_int(profile.get("Rank", 0)),
	}


static func build_ra_lookup(ra_list: Array) -> Dictionary:
	var by_hash: Dictionary = {}
	var by_title: Dictionary = {}
	for item_var: Variant in ra_list:
		if not (item_var is Dictionary):
			continue
		var item: Dictionary = item_var
		var gid := LinuxStore.as_int(item.get("ID", 0))
		if gid <= 0:
			continue
		var entry := {
			"ra_game_id": gid,
			"ra_title": str(item.get("Title", "")),
			"num_achievements": LinuxStore.as_int(item.get("NumAchievements", 0)),
		}
		for h_var: Variant in LinuxStore.as_array(item.get("Hashes", [])):
			var h := str(h_var).to_lower().strip_edges()
			if not h.is_empty():
				by_hash[h] = entry
		var norm := normalize_title(str(item.get("Title", "")))
		if not norm.is_empty() and not by_title.has(norm):
			by_title[norm] = entry
	return {"by_hash": by_hash, "by_title": by_title}


static func match_game_to_lookup(game: Dictionary, lookup: Dictionary) -> Dictionary:
	var by_hash := LinuxStore.as_dict(lookup.get("by_hash", {}))
	var ra_hash := str(game.get("ra_hash", "")).to_lower().strip_edges()
	if not ra_hash.is_empty() and by_hash.has(ra_hash):
		return LinuxStore.as_dict(by_hash[ra_hash]).duplicate()
	var by_title := LinuxStore.as_dict(lookup.get("by_title", {}))
	for candidate_key: String in ["title", "original_title"]:
		var candidate := str(game.get(candidate_key, ""))
		var norm := normalize_title(candidate)
		if not norm.is_empty() and by_title.has(norm):
			return LinuxStore.as_dict(by_title[norm]).duplicate()
	return {}


static func parse_game_info_and_progress(payload: Dictionary) -> Dictionary:
	var achievements := LinuxStore.as_dict(payload.get("Achievements", {}))
	var locked: Array[Dictionary] = []
	var earned_count := 0
	var hardcore_count := 0
	var points_total := 0
	var points_earned := 0
	var latest_ach: Dictionary = {}
	var latest_date := ""

	for ach_key: Variant in achievements.keys():
		var raw_var: Variant = achievements[ach_key]
		if not (raw_var is Dictionary):
			continue
		var ach: Dictionary = raw_var
		var pts := LinuxStore.as_int(ach.get("Points", 0))
		points_total += pts
		var date_hard := _as_str(ach.get("DateEarnedHardcore", ""))
		var date_soft := _as_str(ach.get("DateEarned", ""))
		var earned_date := date_hard if not date_hard.is_empty() else date_soft
		if not earned_date.is_empty():
			earned_count += 1
			if not date_hard.is_empty():
				hardcore_count += 1
			points_earned += pts
			if latest_date.is_empty() or earned_date > latest_date:
				latest_date = earned_date
				latest_ach = {
					"id": _as_str(ach.get("ID", ach_key)),
					"title": _as_str(ach.get("Title", "")),
					"description": _as_str(ach.get("Description", "")),
					"points": pts,
					"date_earned": earned_date,
					"hardcore": not date_hard.is_empty(),
				}
		else:
			var raw_type: Variant = ach.get("type", null)
			if raw_type == null:
				raw_type = ach.get("Type", null)
			locked.append({
				"id": _as_str(ach.get("ID", ach_key)),
				"title": _as_str(ach.get("Title", "")),
				"description": _as_str(ach.get("Description", "")),
				"points": pts,
				"type": _as_str(raw_type),
				"display_order": LinuxStore.as_int(ach.get("DisplayOrder", 0)),
			})

	locked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var oa := LinuxStore.as_int(a.get("display_order", 0))
		var ob := LinuxStore.as_int(b.get("display_order", 0))
		if oa != ob:
			return oa < ob
		return LinuxStore.as_int(a.get("id", 0)) < LinuxStore.as_int(b.get("id", 0))
	)

	var num_ach := LinuxStore.as_int(payload.get("NumAchievements", achievements.size()))
	return {
		"ra_game_id": LinuxStore.as_int(payload.get("ID", 0)),
		"title": _as_str(payload.get("Title", "")),
		"released": _as_str(payload.get("Released", "")),
		"developer": _as_str(payload.get("Developer", "")),
		"publisher": _as_str(payload.get("Publisher", "")),
		"genre": _as_str(payload.get("Genre", "")),
		"num_achievements": num_ach,
		"num_awarded": earned_count,
		"num_awarded_hardcore": hardcore_count,
		"points_total": points_total,
		"points_earned": points_earned,
		"user_completion": _as_str(payload.get("UserCompletion", "")),
		"highest_award_kind": _as_str(payload.get("HighestAwardKind", "")),
		"recent_achievement": latest_ach,
		"locked_achievements": locked,
	}


func verify_credentials(username: String, api_key: String, host: Node) -> Dictionary:
	var user := username.strip_edges()
	var key := api_key.strip_edges()
	if user.is_empty() or key.is_empty():
		return {"ok": false, "error": "Both RetroAchievements username and Web API key are required."}
	var req := HTTPRequest.new()
	req.timeout = 12.0
	host.add_child(req)
	var url := "%s/API_GetUserProfile.php?u=%s&y=%s" % [API_BASE, user.uri_encode(), key.uri_encode()]
	var err := req.request(url, ["User-Agent: Cartouche-Linux/0.2"])
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Failed to start RetroAchievements verification request."}
	var res: Array = await req.request_completed
	req.queue_free()
	var body: PackedByteArray = res[3]
	return parse_user_profile_response(
		LinuxStore.as_int(res[0], -1),
		LinuxStore.as_int(res[1], 0),
		body,
		user
	)


func fetch_game_panel_info(
		game: Dictionary,
		ra_console_id: int,
		username: String,
		api_key: String,
		host: Node,
		force_refresh := false
) -> Dictionary:
	var user := username.strip_edges()
	var key := api_key.strip_edges()
	if user.is_empty() or key.is_empty() or ra_console_id <= 0:
		return {"ok": false, "status": "no_ra_credentials"}

	var ra_game_id := LinuxStore.as_int(game.get("ra_game_id", 0))
	if ra_game_id <= 0:
		var lookup := await _get_console_lookup(ra_console_id, user, key, host, false)
		var matched := match_game_to_lookup(game, lookup)
		if matched.is_empty():
			return {"ok": false, "status": "no_ra_match"}
		ra_game_id = LinuxStore.as_int(matched.get("ra_game_id", 0))
	if ra_game_id <= 0:
		return {"ok": false, "status": "no_ra_match"}

	var cache_file := LinuxStore.ra_game_cache_path(ra_game_id)
	if not force_refresh and _is_cache_fresh(cache_file, GAME_CACHE_TTL_S):
		var cached := LinuxStore.read_json_dict(cache_file)
		if not cached.is_empty():
			var parsed_cached := parse_game_info_and_progress(cached)
			parsed_cached["ok"] = true
			parsed_cached["status"] = "cached"
			return parsed_cached

	var url := "%s/API_GetGameInfoAndUserProgress.php?z=%s&y=%s&u=%s&g=%d" % [
		API_BASE,
		user.uri_encode(),
		key.uri_encode(),
		user.uri_encode(),
		ra_game_id,
	]
	var http := await _http_get_json(url, host)
	if not LinuxStore.as_bool(http.get("ok", false)) or not (http.get("data") is Dictionary):
		if FileAccess.file_exists(cache_file):
			var stale := LinuxStore.read_json_dict(cache_file)
			if not stale.is_empty():
				var parsed_stale := parse_game_info_and_progress(stale)
				parsed_stale["ok"] = true
				parsed_stale["status"] = "cached"
				return parsed_stale
		return {"ok": false, "status": "ra_error", "error": str(http.get("error", "RA unavailable"))}

	var payload: Dictionary = http["data"]
	LinuxStore.write_json_atomic(cache_file, payload)
	var parsed := parse_game_info_and_progress(payload)
	parsed["ok"] = true
	parsed["status"] = "synced"
	return parsed


func cached_game_panel_info(ra_game_id: int) -> Dictionary:
	if ra_game_id <= 0:
		return {}
	var cache_file := LinuxStore.ra_game_cache_path(ra_game_id)
	if not FileAccess.file_exists(cache_file):
		return {}
	var raw := LinuxStore.read_json_dict(cache_file)
	if raw.is_empty():
		return {}
	var parsed := parse_game_info_and_progress(raw)
	parsed["ok"] = true
	parsed["status"] = "cached"
	return parsed


func _get_console_lookup(ra_console_id: int, user: String, key: String, host: Node, force_refresh: bool) -> Dictionary:
	if not force_refresh and _console_lookups.has(ra_console_id):
		return _console_lookups[ra_console_id]
	var cache_file := LinuxStore.ra_console_cache_path(ra_console_id)
	if not force_refresh and _is_cache_fresh(cache_file, CONSOLE_CACHE_TTL_S):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(cache_file))
		if parsed is Array:
			var arr: Array = parsed
			var lookup := build_ra_lookup(arr)
			_console_lookups[ra_console_id] = lookup
			return lookup

	var url := "%s/API_GetGameList.php?z=%s&y=%s&i=%d&h=1&f=1" % [
		API_BASE,
		user.uri_encode(),
		key.uri_encode(),
		ra_console_id,
	]
	var res := await _http_get_json(url, host)
	if LinuxStore.as_bool(res.get("ok", false)) and res.get("data") is Array:
		var arr: Array = res["data"]
		var f := FileAccess.open(cache_file, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(arr))
			f.close()
		var lookup := build_ra_lookup(arr)
		_console_lookups[ra_console_id] = lookup
		return lookup
	return {"by_hash": {}, "by_title": {}}


func _http_get_json(url: String, host: Node) -> Dictionary:
	var req := HTTPRequest.new()
	req.timeout = 12.0
	host.add_child(req)
	var err := req.request(url, ["User-Agent: Cartouche-Linux/0.2"])
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Failed to start request (%d)" % err}
	var res: Array = await req.request_completed
	req.queue_free()
	var res_code := LinuxStore.as_int(res[0], -1)
	var http_code := LinuxStore.as_int(res[1], 0)
	var body: PackedByteArray = res[3]
	if res_code != HTTPRequest.RESULT_SUCCESS or http_code < 200 or http_code >= 300:
		return {"ok": false, "error": "HTTP %d" % http_code}
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed == null:
		return {"ok": false, "error": "Invalid JSON"}
	return {"ok": true, "data": parsed}


static func _is_cache_fresh(path: String, ttl_s: int) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var mtime := int(FileAccess.get_modified_time(path))
	var now := int(Time.get_unix_time_from_system())
	return now - mtime < ttl_s

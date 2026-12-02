# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxScanner
extends RefCounted
## Scans Linux ROM folders, identifies cartridges by CRC32 via `res://data/prints/*.tsv`,
## groups multi-disc games, builds Cartouche `Library` shelves, and serves `browse` / `titleMarks`.

const PRINTS_DIR := "res://data/prints/"
const TITLES_DIR := "res://data/titles/"
const ESDE_FOLDERS_PATH := "res://data/esde_folders.json"
const CHUNK_SIZE := 65536
const IGNORE_EXTS := ["txt", "nfo", "srm", "sav", "state", "png", "jpg", "jpeg", "xml", "dat", "bak"]
const DISC_PLATFORMS := ["psx", "ps2", "gc", "wii", "dreamcast", "saturn", "segacd", "psp", "xbox", "xbox360"]

const REGION_TAGS := {
	"usa": "North America",
	"u": "North America",
	"us": "North America",
	"north america": "North America",
	"europe": "Europe",
	"eur": "Europe",
	"e": "Europe",
	"pal": "Europe",
	"japan": "Japan",
	"jpn": "Japan",
	"jp": "Japan",
	"j": "Japan",
	"world": "World",
	"w": "World",
	"france": "France",
	"fr": "France",
	"germany": "Germany",
	"de": "Germany",
	"spain": "Spain",
	"es": "Spain",
	"italy": "Italy",
	"it": "Italy",
	"uk": "United Kingdom",
	"united kingdom": "United Kingdom",
	"australia": "Australia",
	"brazil": "Brazil",
	"korea": "Korea",
	"china": "China",
	"taiwan": "Taiwan",
	"netherlands": "Netherlands",
}

static var _crc_table: PackedInt64Array = PackedInt64Array()
static var _tag_regex := RegEx.create_from_string("\\s*[\\(\\[]([^\\)\\]]+)[\\)\\]]")
static var _disc_regex := RegEx.create_from_string("(?i)\\s*\\((?:disc|disk|cd)\\s*(\\d+)(?:\\s*of\\s*\\d+)?\\)")
static var _norm_sep_regex := RegEx.create_from_string("[^a-z0-9]+")

var _prints_cache: Dictionary = {}
var _titles_cache: Dictionary = {}
var _esde_cache: Dictionary = {}
var _facts_cache: Dictionary = {}


func set_facts_cache(cache: Dictionary) -> void:
	_facts_cache = cache


func get_facts_cache() -> Dictionary:
	return _facts_cache


func platform_meta(platform_id: String) -> Dictionary:
	var cfg := _load_esde_config()
	var plats := LinuxStore.as_dict(cfg.get("platforms", {}))
	return LinuxStore.as_dict(plats.get(platform_id, {}))


func preview_count(platform_id: String, setup: Dictionary, catalog: LinuxCatalog) -> int:
	var files := _collect_platform_files(platform_id, setup, catalog)
	var grouped := _group_entries(files, str(setup.get("disc_grouping", "grouped")))
	return grouped.size()


func scan_platform(
		platform_id: String,
		setup: Dictionary,
		catalog: LinuxCatalog,
		existing_lib: Dictionary
) -> Dictionary:
	var files := _collect_platform_files(platform_id, setup, catalog)
	var scanned := _build_scanned_entries(platform_id, files, setup, catalog, existing_lib)
	return _merge_platform_into_library(existing_lib, platform_id, setup, scanned)


func create_esde_folder_structure(root_path: String) -> Dictionary:
	var clean_root := _normalize_dir_path(root_path)
	if clean_root.is_empty():
		return {"ok": false, "code": AndroidServices.Result.NO_FOLDER, "detail": "Pick a valid root folder first."}
	if DirAccess.make_dir_recursive_absolute(clean_root) != OK and not DirAccess.dir_exists_absolute(clean_root):
		return {"ok": false, "code": AndroidServices.Result.NO_FOLDER, "detail": "Could not access %s" % clean_root}

	var cfg := _load_esde_config()
	var plats := LinuxStore.as_dict(cfg.get("platforms", {}))
	var created := 0
	var existing := 0
	var folders: Array[String] = []
	for pid_var: Variant in plats.keys():
		var pinfo := LinuxStore.as_dict(plats[pid_var])
		var folder_name := str(pinfo.get("esde_dir", str(pid_var))).strip_edges()
		if folder_name.is_empty() or folder_name in folders:
			continue
		folders.append(folder_name)
		var target := clean_root.path_join(folder_name)
		if DirAccess.dir_exists_absolute(target):
			existing += 1
		elif DirAccess.make_dir_recursive_absolute(target) == OK:
			created += 1
	folders.sort()
	return {
		"ok": true,
		"root": clean_root,
		"created": created,
		"existing": existing,
		"folders": folders,
	}


func collect_root_batches(roots: Array[String], catalog: LinuxCatalog, existing_lib: Dictionary) -> Array[Dictionary]:
	var cfg := _load_esde_config()
	var skip_dirs := _skip_dir_set(cfg)
	var folder_map := _folder_alias_map(cfg, catalog)
	var unique_ext_map := _unique_ext_map(cfg, catalog)
	var plat_cfg := LinuxStore.as_dict(cfg.get("platforms", {}))
	var existing_setups := LinuxStore.as_dict(existing_lib.get("setups", {}))

	var files_by_platform: Dictionary = {}
	var folder_by_platform: Dictionary = {}
	var referenced_by_platform: Dictionary = {}

	for raw_root: String in roots:
		var root := _normalize_dir_path(raw_root)
		if root.is_empty() or not DirAccess.dir_exists_absolute(root):
			continue
		var direct_pid := _match_folder_alias(root.get_file(), folder_map)
		if not direct_pid.is_empty():
			_collect_for_discovered_dir(
				direct_pid, root, catalog, existing_setups, files_by_platform, folder_by_platform, referenced_by_platform
			)
			continue
		_scan_esde_root(
			root, skip_dirs, folder_map, unique_ext_map, catalog, existing_setups,
			files_by_platform, folder_by_platform, referenced_by_platform
		)

	var batches: Array[Dictionary] = []
	for pid_var: Variant in files_by_platform.keys():
		var pid := str(pid_var)
		var raw_paths: Array = files_by_platform[pid]
		var referenced: Dictionary = referenced_by_platform.get(pid, {})
		var clean_files: Array[String] = []
		for p_var: Variant in raw_paths:
			var p := str(p_var)
			if not referenced.has(p):
				clean_files.append(p)
		clean_files.sort()
		if clean_files.is_empty():
			continue
		var pinfo := LinuxStore.as_dict(plat_cfg.get(pid, {}))
		batches.append({
			"platform_id": pid,
			"era_year": LinuxStore.as_int(pinfo.get("era_year", 9999), 9999),
			"folder": str(folder_by_platform.get(pid, "")),
			"files": clean_files,
			"preferred_linux_players": LinuxStore.as_array(pinfo.get("preferred_linux_players", [])),
		})
	batches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ea := LinuxStore.as_int(a.get("era_year", 9999), 9999)
		var eb := LinuxStore.as_int(b.get("era_year", 9999), 9999)
		if ea != eb:
			return ea < eb
		return str(a.get("platform_id", "")) < str(b.get("platform_id", ""))
	)
	return batches


func scan_root_batch(
		batch: Dictionary,
		catalog: LinuxCatalog,
		players: LinuxPlayers,
		working_lib: Dictionary
) -> Dictionary:
	var pid := str(batch.get("platform_id", ""))
	var raw_files := LinuxStore.as_array(batch.get("files", []))
	var clean_files: Array[String] = []
	for p_var: Variant in raw_files:
		clean_files.append(str(p_var))
	var existing_setup := LinuxStore.as_dict(LinuxStore.as_dict(working_lib.get("setups", {})).get(pid, {}))
	var player_id := str(existing_setup.get("player_id", ""))
	if player_id.is_empty():
		var prefs := LinuxStore.as_array(batch.get("preferred_linux_players", []))
		player_id = players.pick_default_player(pid, catalog, prefs)

	var setup := {
		"folder_uri": str(batch.get("folder", "")),
		"folder_depth": "subfolders",
		"disc_grouping": str(existing_setup.get("disc_grouping", "grouped")),
		"player_id": player_id,
		"root_managed": true,
	}
	if existing_setup.has("variant_id"):
		setup["variant_id"] = str(existing_setup["variant_id"])
	var scanned := _build_scanned_entries(pid, clean_files, setup, catalog, working_lib)
	var updated := _merge_platform_into_library(working_lib, pid, setup, scanned)
	return {
		"library": updated,
		"entry": {
			"platform_id": pid,
			"era_year": LinuxStore.as_int(batch.get("era_year", 9999), 9999),
			"folder": setup["folder_uri"],
			"games": scanned.size(),
			"player_id": player_id,
		},
	}


func prune_missing_root_platforms(existing_lib: Dictionary, discovered_pids: Dictionary) -> Dictionary:
	var working := existing_lib.duplicate(true)
	var setups := LinuxStore.as_dict(working.get("setups", {}))
	for pid_var: Variant in setups.keys():
		var old_pid := str(pid_var)
		var old_setup := LinuxStore.as_dict(setups[pid_var])
		if LinuxStore.as_bool(old_setup.get("root_managed", false)) and not discovered_pids.has(old_pid):
			working = remove_platform(working, old_pid)
	return working


func discover_roots(
		roots: Array[String],
		catalog: LinuxCatalog,
		players: LinuxPlayers,
		existing_lib: Dictionary
) -> Dictionary:
	var batches := collect_root_batches(roots, catalog, existing_lib)
	var discovered_pids: Dictionary = {}
	for b in batches:
		discovered_pids[str(b["platform_id"])] = true
	var working := prune_missing_root_platforms(existing_lib, discovered_pids)
	var summary: Array[Dictionary] = []
	var total_games := 0
	for b in batches:
		var res := scan_root_batch(b, catalog, players, working)
		working = LinuxStore.as_dict(res.get("library", working))
		var entry := LinuxStore.as_dict(res.get("entry", {}))
		summary.append(entry)
		total_games += LinuxStore.as_int(entry.get("games", 0))
	return {"library": working, "summary": summary, "total_games": total_games}


func _build_scanned_entries(
		platform_id: String,
		files: Array[String],
		setup: Dictionary,
		catalog: LinuxCatalog,
		existing_lib: Dictionary
) -> Array[Dictionary]:
	var existing_by_id: Dictionary = {}
	for g_var: Variant in existing_lib.get("games", []):
		if g_var is Dictionary:
			var g: Dictionary = g_var
			if str(g.get("platform_id", "")) == platform_id:
				existing_by_id[str(g.get("id", ""))] = g

	var groups := _group_entries(files, str(setup.get("disc_grouping", "grouped")))
	var scanned: Array[Dictionary] = []

	for grp in groups:
		var disc_paths: Array[String] = grp["paths"]
		var primary := disc_paths[0]
		var gid := "%s:%s" % [platform_id, primary.md5_text()]
		var identified := _identify_file(primary, platform_id)
		var original_title := str(identified["title"])
		var regions: PackedStringArray = identified["regions"]
		var medium := catalog.default_medium(platform_id, regions)

		var game_dict := {
			"id": gid,
			"platform_id": platform_id,
			"title": original_title,
			"regions": Array(regions),
			"medium": medium,
			"last_disc": disc_paths.size() - 1,
			"file_paths": disc_paths,
			"ra_hash": str(identified.get("ra_hash", "")),
			"serial": str(identified.get("serial", "")),
		}
		if existing_by_id.has(gid):
			var prev: Dictionary = existing_by_id[gid]
			if prev.has("original_title"):
				game_dict["title"] = str(prev["title"])
				game_dict["original_title"] = str(prev["original_title"])
			elif str(prev.get("title", "")) != original_title and not str(prev.get("title", "")).is_empty():
				game_dict["title"] = str(prev["title"])
				game_dict["original_title"] = original_title
			for kept_key: String in ["label_region", "label_source", "label_own"]:
				if prev.has(kept_key):
					game_dict[kept_key] = prev[kept_key]
		scanned.append(game_dict)
	return scanned


func remove_platform(existing_lib: Dictionary, platform_id: String) -> Dictionary:
	var next_lib := existing_lib.duplicate(true)
	var setups: Dictionary = next_lib.get("setups", {})
	setups.erase(platform_id)
	var kept_games: Array = []
	for g_var: Variant in next_lib.get("games", []):
		var gd := LinuxStore.as_dict(g_var)
		if not gd.is_empty() and str(gd.get("platform_id", "")) != platform_id:
			kept_games.append(gd)
	next_lib["games"] = kept_games
	return rebuild_shelves(next_lib)


func rebuild_shelves(lib: Dictionary) -> Dictionary:
	var out := lib.duplicate(true)
	var all_games: Array = out.get("games", [])
	var by_platform: Dictionary = {}
	var order: Array[String] = []
	for shelf_var: Variant in out.get("shelves", []):
		var sh_d := LinuxStore.as_dict(shelf_var)
		if not sh_d.is_empty():
			var pid := str(sh_d.get("platform_id", ""))
			if not pid.is_empty() and pid not in order:
				order.append(pid)

	for i in all_games.size():
		if not (all_games[i] is Dictionary):
			continue
		var g: Dictionary = all_games[i]
		var pid := str(g.get("platform_id", ""))
		if pid.is_empty():
			continue
		if pid not in order:
			order.append(pid)
		if not by_platform.has(pid):
			by_platform[pid] = []
		var bucket := LinuxStore.as_array(by_platform[pid])
		bucket.append({"idx": i, "title": str(g.get("title", "")), "id": str(g.get("id", ""))})

	var prev_selected: Dictionary = {}
	for shelf_var: Variant in out.get("shelves", []):
		var sh := LinuxStore.as_dict(shelf_var)
		if not sh.is_empty():
			prev_selected[str(sh.get("platform_id", ""))] = LinuxStore.as_int(sh.get("selected", 0))

	var shelves: Array = []
	for pid in order:
		if not by_platform.has(pid):
			continue
		var items: Array = by_platform[pid]
		items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var cmp := str(a["title"]).naturalnocasecmp_to(str(b["title"]))
			if cmp != 0:
				return cmp < 0
			return str(a["id"]) < str(b["id"])
		)
		var indexes: Array[int] = []
		for item: Dictionary in items:
			indexes.append(LinuxStore.as_int(item["idx"]))
		var sel := clampi(LinuxStore.as_int(prev_selected.get(pid, 0)), 0, maxi(0, indexes.size() - 1))
		shelves.append({
			"platform_id": pid,
			"game_indexes": indexes,
			"selected": sel,
		})

	out["shelves"] = shelves
	out["selected_shelf"] = clampi(LinuxStore.as_int(out.get("selected_shelf", 0)), 0, maxi(0, shelves.size() - 1))
	out["revision"] = LinuxStore.as_int(out.get("revision", 0)) + 1
	return out


func browse(lib: Dictionary, platform_id: String, order: String, typed: String) -> Dictionary:
	var shelf_games := _shelf_games(lib, platform_id)
	if shelf_games.is_empty():
		return {"count": 0, "games": [], "groups": [], "keys": {}}

	var q := typed.strip_edges().to_lower()
	if not q.is_empty():
		var query_words := q.split(" ", false)
		var matched: Array[int] = []
		var keys: Dictionary = {}
		for i in shelf_games.size():
			var title := str(shelf_games[i].get("title", "")).to_lower()
			var words := _split_words(title)
			if _matches_prefixes(words, query_words):
				matched.append(i)
				for w: Dictionary in words:
					var w_text := str(w["text"])
					var last_q := query_words[query_words.size() - 1]
					if w_text.begins_with(last_q) and w_text.length() > last_q.length():
						var ch := w_text.substr(last_q.length(), 1)
						if not keys.has(ch):
							keys[ch] = matched.size() - 1
		return {"count": matched.size(), "games": matched, "groups": [], "keys": keys}

	if order == "region":
		var ordered_positions: Array[int] = []
		var groups: Array[Dictionary] = []
		var buckets: Dictionary = {}
		for i in shelf_games.size():
			var regs: Array = shelf_games[i].get("regions", [])
			var reg := str(regs[0]) if not regs.is_empty() else "Other"
			if not buckets.has(reg):
				buckets[reg] = []
			LinuxStore.as_array(buckets[reg]).append(i)
		var reg_names := buckets.keys()
		reg_names.sort()
		for reg_name: Variant in reg_names:
			var r := str(reg_name)
			groups.append({"label": r, "start": ordered_positions.size()})
			for pos: int in buckets[r]:
				ordered_positions.append(pos)
		return {"count": ordered_positions.size(), "games": ordered_positions, "groups": groups, "keys": {}}

	var all_pos: Array[int] = []
	var letter_groups: Array[Dictionary] = []
	var letter_keys: Dictionary = {}
	var last_label := ""
	for i in shelf_games.size():
		all_pos.append(i)
		var title := str(shelf_games[i].get("title", ""))
		var grp_label := _title_group_label(title)
		if grp_label != last_label:
			letter_groups.append({"label": grp_label, "start": i})
			last_label = grp_label
		for w: Dictionary in _split_words(title.to_lower()):
			var ch := str(w["text"]).substr(0, 1)
			if not ch.is_empty() and not letter_keys.has(ch):
				letter_keys[ch] = i
	return {"count": all_pos.size(), "games": all_pos, "groups": letter_groups, "keys": letter_keys}


func title_marks(lib: Dictionary, platform_id: String, position: int, typed: String) -> Array[Dictionary]:
	var shelf_games := _shelf_games(lib, platform_id)
	if position < 0 or position >= shelf_games.size():
		return []
	var q := typed.strip_edges().to_lower()
	if q.is_empty():
		return []
	var title := str(shelf_games[position].get("title", "")).to_lower()
	var words := _split_words(title)
	var prefixes := q.split(" ", false)
	var marks: Array[Dictionary] = []
	var used: Dictionary = {}
	for pref: String in prefixes:
		for i in words.size():
			if used.has(i):
				continue
			var w: Dictionary = words[i]
			if str(w["text"]).begins_with(pref):
				used[i] = true
				marks.append({"start": LinuxStore.as_int(w["start"]), "length": pref.length()})
				break
	return marks


func _merge_platform_into_library(
		existing_lib: Dictionary,
		platform_id: String,
		setup: Dictionary,
		scanned: Array[Dictionary]
) -> Dictionary:
	var next_lib := existing_lib.duplicate(true)
	var setups: Dictionary = next_lib.get("setups", {})
	setups[platform_id] = setup.duplicate(true)
	next_lib["setups"] = setups

	var kept: Array = []
	for g_var: Variant in next_lib.get("games", []):
		var gd := LinuxStore.as_dict(g_var)
		if not gd.is_empty() and str(gd.get("platform_id", "")) != platform_id:
			kept.append(gd)
	for s in scanned:
		kept.append(s)
	next_lib["games"] = kept
	return rebuild_shelves(next_lib)


func _shelf_games(lib: Dictionary, platform_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var all_games: Array = lib.get("games", [])
	for shelf_var: Variant in lib.get("shelves", []):
		var shelf := LinuxStore.as_dict(shelf_var)
		if shelf.is_empty():
			continue
		if str(shelf.get("platform_id", "")) == platform_id:
			for idx: Variant in shelf.get("game_indexes", []):
				var i := LinuxStore.as_int(idx, -1)
				if i >= 0 and i < all_games.size() and all_games[i] is Dictionary:
					out.append(LinuxStore.as_dict(all_games[i]))
			break
	return out


func _collect_platform_files(platform_id: String, setup: Dictionary, catalog: LinuxCatalog) -> Array[String]:
	var folder := _normalize_dir_path(str(setup.get("folder_uri", "")))
	if folder.is_empty() or not DirAccess.dir_exists_absolute(folder):
		return []

	var recursive := str(setup.get("folder_depth", "top_level")) == "subfolders"
	var allowed_exts := _allowed_extensions(platform_id, str(setup.get("player_id", "")), catalog)
	var profile := catalog.profile_of(platform_id)
	var min_bytes := LinuxStore.as_int(profile.get("minimumGameBytes", 0))
	var min_by_ext: Dictionary = profile.get("minimumBytesByExtension", {})

	var found: Array[String] = []
	var referenced: Dictionary = {}
	_walk(folder, recursive, allowed_exts, min_bytes, min_by_ext, found, referenced)
	if not referenced.is_empty():
		var filtered: Array[String] = []
		for p in found:
			if not referenced.has(p):
				filtered.append(p)
		found = filtered
	found.sort()
	return found


func _walk(
		dir_path: String,
		recursive: bool,
		allowed_exts: PackedStringArray,
		min_bytes: int,
		min_by_ext: Dictionary,
		out_files: Array[String],
		referenced: Dictionary = {}
) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	var files: Array[String] = []
	var subdirs: Array[String] = []
	var has_cue_or_m3u := false

	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if not name.begins_with("."):
			if dir.current_is_dir():
				subdirs.append(name)
			else:
				files.append(name)
				var ext := name.get_extension().to_lower()
				if ext == "cue" or ext == "m3u" or ext == "gdi":
					has_cue_or_m3u = true
					for ref_path: String in _parse_sheet_references(dir_path.path_join(name), ext):
						referenced[ref_path] = true
		name = dir.get_next()
	dir.list_dir_end()

	for f_name in files:
		var ext := f_name.get_extension().to_lower()
		if ext in IGNORE_EXTS:
			continue
		if ext == "bin" and has_cue_or_m3u:
			continue
		if not allowed_exts.is_empty() and not (ext in allowed_exts):
			continue
		var full := dir_path.path_join(f_name)
		if referenced.has(full):
			continue
		var req_bytes := LinuxStore.as_int(min_by_ext.get(ext, min_bytes), min_bytes)
		if req_bytes > 0 and not _meets_min_size(full, req_bytes):
			continue
		out_files.append(full)

	if recursive:
		for sub in subdirs:
			_walk(dir_path.path_join(sub), true, allowed_exts, min_bytes, min_by_ext, out_files, referenced)


static func _meets_min_size(path: String, req_bytes: int) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var ok := f.get_length() >= req_bytes
	f.close()
	return ok


static func _normalize_dir_path(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.begins_with("file://"):
		clean = clean.trim_prefix("file://")
	while clean.length() > 1 and clean.ends_with("/"):
		clean = clean.left(clean.length() - 1)
	return clean


static func _normalize_folder_token(name: String) -> String:
	var lower := name.strip_edges().to_lower()
	var out := ""
	for i in lower.length():
		var c := lower[i]
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
	return out


func _load_esde_config() -> Dictionary:
	if not _esde_cache.is_empty():
		return _esde_cache
	if FileAccess.file_exists(ESDE_FOLDERS_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ESDE_FOLDERS_PATH))
		if parsed is Dictionary:
			_esde_cache = parsed
			return _esde_cache
	_esde_cache = {"skip_dirs": [], "platforms": {}}
	return _esde_cache


func _discoverable_platforms(catalog: LinuxCatalog) -> Dictionary:
	var out: Dictionary = {}
	for item in catalog.offered:
		var pid := str(item.get("id", ""))
		if not pid.is_empty() and catalog.has_platform(pid):
			out[pid] = true
	return out


func _skip_dir_set(cfg: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for d_var: Variant in LinuxStore.as_array(cfg.get("skip_dirs", [])):
		out[_normalize_folder_token(str(d_var))] = true
	return out


func _folder_alias_map(cfg: Dictionary, catalog: LinuxCatalog) -> Dictionary:
	var discoverable := _discoverable_platforms(catalog)
	var plats := LinuxStore.as_dict(cfg.get("platforms", {}))
	var out: Dictionary = {}
	for pid_var: Variant in plats.keys():
		var pid := str(pid_var)
		if not discoverable.has(pid):
			continue
		var pinfo := LinuxStore.as_dict(plats[pid_var])
		out[_normalize_folder_token(pid)] = pid
		for alias_var: Variant in LinuxStore.as_array(pinfo.get("folders", [])):
			var tok := _normalize_folder_token(str(alias_var))
			if not tok.is_empty() and not out.has(tok):
				out[tok] = pid
	return out


func _unique_ext_map(cfg: Dictionary, catalog: LinuxCatalog) -> Dictionary:
	var discoverable := _discoverable_platforms(catalog)
	var plats := LinuxStore.as_dict(cfg.get("platforms", {}))
	var out: Dictionary = {}
	for pid_var: Variant in plats.keys():
		var pid := str(pid_var)
		if not discoverable.has(pid):
			continue
		var pinfo := LinuxStore.as_dict(plats[pid_var])
		for ext_var: Variant in LinuxStore.as_array(pinfo.get("unique_extensions", [])):
			var ext := str(ext_var).strip_edges().to_lower()
			if not ext.is_empty() and not out.has(ext):
				out[ext] = pid
	return out


static func _match_folder_alias(dir_name: String, folder_map: Dictionary) -> String:
	var tok := _normalize_folder_token(dir_name)
	return str(folder_map.get(tok, ""))


func _scan_esde_root(
		root: String,
		skip_dirs: Dictionary,
		folder_map: Dictionary,
		unique_ext_map: Dictionary,
		catalog: LinuxCatalog,
		existing_setups: Dictionary,
		files_by_platform: Dictionary,
		folder_by_platform: Dictionary,
		referenced_by_platform: Dictionary
) -> void:
	var dir := DirAccess.open(root)
	if dir == null:
		return
	var subdirs: Array[String] = []
	var loose_files: Array[String] = []
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with("."):
			if dir.current_is_dir():
				subdirs.append(entry)
			else:
				loose_files.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	subdirs.sort()
	loose_files.sort()

	for sub in subdirs:
		if skip_dirs.has(_normalize_folder_token(sub)):
			continue
		var sub_path := root.path_join(sub)
		var pid := _match_folder_alias(sub, folder_map)
		if not pid.is_empty():
			_collect_for_discovered_dir(
				pid, sub_path, catalog, existing_setups, files_by_platform, folder_by_platform, referenced_by_platform
			)
			continue
		_scan_nested_group_dir(
			sub_path, skip_dirs, folder_map, catalog, existing_setups,
			files_by_platform, folder_by_platform, referenced_by_platform
		)

	for fname in loose_files:
		var ext := fname.get_extension().to_lower()
		var full := root.path_join(fname)
		if ext == "zip":
			ext = zip_member_ext(full)
		if ext in IGNORE_EXTS or not unique_ext_map.has(ext):
			continue
		var pid := str(unique_ext_map[ext])
		if not _passes_platform_size(pid, ext, full, catalog):
			continue
		_append_discovered_file(pid, root, full, files_by_platform, folder_by_platform)


func _scan_nested_group_dir(
		group_dir: String,
		skip_dirs: Dictionary,
		folder_map: Dictionary,
		catalog: LinuxCatalog,
		existing_setups: Dictionary,
		files_by_platform: Dictionary,
		folder_by_platform: Dictionary,
		referenced_by_platform: Dictionary
) -> void:
	var gd := DirAccess.open(group_dir)
	if gd == null:
		return
	var children: Array[String] = []
	gd.list_dir_begin()
	var name := gd.get_next()
	while not name.is_empty():
		if not name.begins_with(".") and gd.current_is_dir():
			children.append(name)
		name = gd.get_next()
	gd.list_dir_end()
	children.sort()
	for ch in children:
		if skip_dirs.has(_normalize_folder_token(ch)):
			continue
		var pid := _match_folder_alias(ch, folder_map)
		if not pid.is_empty():
			_collect_for_discovered_dir(
				pid, group_dir.path_join(ch), catalog, existing_setups,
				files_by_platform, folder_by_platform, referenced_by_platform
			)


func _collect_for_discovered_dir(
		pid: String,
		dir_path: String,
		catalog: LinuxCatalog,
		existing_setups: Dictionary,
		files_by_platform: Dictionary,
		folder_by_platform: Dictionary,
		referenced_by_platform: Dictionary
) -> void:
	var prev_setup := LinuxStore.as_dict(existing_setups.get(pid, {}))
	var player_id := str(prev_setup.get("player_id", ""))
	var allowed_exts := _allowed_extensions(pid, player_id, catalog)
	var profile := catalog.profile_of(pid)
	var min_bytes := LinuxStore.as_int(profile.get("minimumGameBytes", 0))
	var min_by_ext: Dictionary = profile.get("minimumBytesByExtension", {})
	var collected: Array[String] = []
	var referenced: Dictionary = referenced_by_platform.get(pid, {})
	_walk(dir_path, true, allowed_exts, min_bytes, min_by_ext, collected, referenced)
	referenced_by_platform[pid] = referenced
	if collected.is_empty():
		return
	if not folder_by_platform.has(pid):
		folder_by_platform[pid] = dir_path
	for full in collected:
		_append_discovered_file(pid, dir_path, full, files_by_platform, folder_by_platform)


func _append_discovered_file(
		pid: String,
		folder_path: String,
		file_path: String,
		files_by_platform: Dictionary,
		folder_by_platform: Dictionary
) -> void:
	if not folder_by_platform.has(pid):
		folder_by_platform[pid] = folder_path
	if not files_by_platform.has(pid):
		files_by_platform[pid] = []
	var bucket: Array = files_by_platform[pid]
	if not (file_path in bucket):
		bucket.append(file_path)


func _passes_platform_size(pid: String, ext: String, full_path: String, catalog: LinuxCatalog) -> bool:
	var profile := catalog.profile_of(pid)
	var min_bytes := LinuxStore.as_int(profile.get("minimumGameBytes", 0))
	var min_by_ext: Dictionary = profile.get("minimumBytesByExtension", {})
	var req := LinuxStore.as_int(min_by_ext.get(ext, min_bytes), min_bytes)
	return req <= 0 or _meets_min_size(full_path, req)


static func _parse_sheet_references(sheet_path: String, ext: String) -> Array[String]:
	var refs: Array[String] = []
	if not FileAccess.file_exists(sheet_path):
		return refs
	var text := FileAccess.get_file_as_string(sheet_path)
	if text.is_empty():
		return refs
	var base_dir := sheet_path.get_base_dir()
	if ext == "m3u":
		for line: String in text.split("\n", false):
			var trimmed := line.strip_edges()
			if trimmed.is_empty() or trimmed.begins_with("#"):
				continue
			var rel := trimmed.split("|", true, 1)[0].strip_edges()
			if not rel.is_empty():
				refs.append(_resolve_rel_path(base_dir, rel))
	elif ext == "cue":
		var re := RegEx.create_from_string("(?i)FILE\\s+\"?([^\"\\r\\n]+?)\"?\\s+(?:BINARY|MOTOROLA|WAVE|MP3|AIFF)")
		for m in re.search_all(text):
			var rel := m.get_string(1).strip_edges()
			if not rel.is_empty():
				refs.append(_resolve_rel_path(base_dir, rel))
	elif ext == "gdi":
		var gdi_lines := text.split("\n", false)
		for idx in range(1, gdi_lines.size()):
			var m := RegEx.create_from_string("^\\s*\\d+\\s+\\d+\\s+\\d+\\s+\\d+\\s+\"?([^\"]+?)\"?\\s+\\d+\\s*$").search(gdi_lines[idx])
			if m:
				var rel := m.get_string(1).strip_edges()
				if not rel.is_empty():
					refs.append(_resolve_rel_path(base_dir, rel))
	return refs


static func _resolve_rel_path(base_dir: String, raw_rel: String) -> String:
	var norm := raw_rel.replace("\\", "/")
	var joined := norm if norm.begins_with("/") else base_dir.path_join(norm)
	return joined.simplify_path()


func _allowed_extensions(platform_id: String, player_id: String, catalog: LinuxCatalog) -> PackedStringArray:
	if not player_id.is_empty():
		var lp := LinuxPlayers.new()
		var player := lp.resolve_player(platform_id, player_id, catalog)
		var exts := LinuxStore.as_array(player.get("extensions", []))
		if not exts.is_empty():
			return PackedStringArray(exts)
	return catalog.extensions_of(platform_id)


func _group_entries(files: Array[String], disc_grouping: String) -> Array[Dictionary]:
	if disc_grouping != "grouped":
		var flat: Array[Dictionary] = []
		for path in files:
			flat.append({"key": path, "paths": [path]})
		return flat

	var groups: Dictionary = {}
	var order: Array[String] = []
	for path in files:
		var base := path.get_file().get_basename()
		var key := path.get_base_dir().path_join(_disc_regex.sub(base, "", true).strip_edges())
		if not groups.has(key):
			groups[key] = []
			order.append(key)
		LinuxStore.as_array(groups[key]).append(path)

	var out: Array[Dictionary] = []
	for k in order:
		var paths: Array[String] = []
		for p: Variant in groups[k]:
			paths.append(str(p))
		paths.sort()
		out.append({"key": k, "paths": paths})
	return out


func _identify_file(path: String, platform_id: String) -> Dictionary:
	var prints_table := _load_prints(platform_id)
	var raw_name := path.get_file().get_basename()
	var ext := path.get_extension().to_lower()
	var matched_name := ""
	var ra_hash := ""
	var serial := ""
	if not (platform_id in DISC_PLATFORMS):
		var hashes := _cached_file_hashes(path, platform_id)
		ra_hash = str(hashes.get("ra_hash", ""))
		var crc := str(hashes.get("crc32", ""))
		if not prints_table.is_empty() and not crc.is_empty() and prints_table.has(crc):
			matched_name = str(prints_table[crc])
	else:
		if ext in ["iso", "chd"]:
			var boot_serial := LinuxDisc.read_boot_serial(path)
			if not boot_serial.is_empty():
				serial = LinuxDisc.format_serial_hyphen(boot_serial)
				var titles_table := _load_titles(platform_id)
				var norm_serial := LinuxDisc.normalize_serial(boot_serial)
				if titles_table.has(norm_serial):
					matched_name = str(titles_table[norm_serial])
		if matched_name.is_empty() and ext == "iso" and raw_name.length() <= 12:
			var iso_label := read_iso_volume_title(path)
			if not iso_label.is_empty():
				matched_name = iso_label
	var source_name := matched_name if not matched_name.is_empty() else raw_name
	var regions := _extract_regions(source_name)
	var clean_title := _tag_regex.sub(source_name, "", true).strip_edges()
	if clean_title.is_empty():
		clean_title = raw_name
	return {"title": clean_title, "regions": regions, "ra_hash": ra_hash, "serial": serial}


## Separator-insensitive title key: collapses ` - `, `:`, and punctuation into single spaces.
static func normalize_lookup_key(text: String) -> String:
	var no_tags := _tag_regex.sub(text, "", true)
	return _norm_sep_regex.sub(no_tags.to_lower(), " ", true).strip_edges()


func _cached_file_hashes(path: String, platform_id: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"crc32": "", "ra_hash": ""}
	var f_stat := FileAccess.open(path, FileAccess.READ)
	var file_size := f_stat.get_length() if f_stat != null else -1
	if f_stat != null:
		f_stat.close()
	var mtime := FileAccess.get_modified_time(path)
	var key := "%s|%s" % [platform_id, path]
	if _facts_cache.has(key):
		var cached := LinuxStore.as_dict(_facts_cache[key])
		if LinuxStore.as_int(cached.get("size", -1)) == file_size and LinuxStore.as_int(cached.get("mtime", -1)) == int(mtime):
			return cached
	var computed := _compute_hashes(path, platform_id)
	if not str(computed.get("crc32", "")).is_empty():
		_facts_cache[key] = {
			"size": file_size,
			"mtime": int(mtime),
			"crc32": computed["crc32"],
			"ra_hash": computed["ra_hash"],
		}
	return computed


static func read_iso_volume_title(iso_path: String) -> String:
	var f := FileAccess.open(iso_path, FileAccess.READ)
	if f == null:
		return ""
	if f.get_length() < 32840:
		f.close()
		return ""
	f.seek(32768)
	var pvd := f.get_buffer(72)
	f.close()
	if pvd.size() < 72 or pvd[0] != 1 or pvd.slice(1, 6).get_string_from_ascii() != "CD001":
		return ""
	var vol := pvd.slice(40, 72).get_string_from_ascii().strip_edges()
	return vol


func _load_prints(platform_id: String) -> Dictionary:
	if _prints_cache.has(platform_id):
		return _prints_cache[platform_id]
	var tsv_path := PRINTS_DIR.path_join(platform_id + ".tsv")
	var table: Dictionary = {}
	if FileAccess.file_exists(tsv_path):
		var file := FileAccess.open(tsv_path, FileAccess.READ)
		if file:
			while not file.eof_reached():
				var line := file.get_line()
				if line.is_empty() or line.begins_with("#"):
					continue
				var parts := line.split("\t")
				if parts.size() >= 2:
					table[parts[1].strip_edges().to_upper()] = parts[0].strip_edges()
			file.close()
	_prints_cache[platform_id] = table
	return table


func _load_titles(platform_id: String) -> Dictionary:
	if _titles_cache.has(platform_id):
		return _titles_cache[platform_id]
	var tsv_path := TITLES_DIR.path_join(platform_id + ".tsv")
	var table: Dictionary = {}
	if FileAccess.file_exists(tsv_path):
		var file := FileAccess.open(tsv_path, FileAccess.READ)
		if file:
			while not file.eof_reached():
				var line := file.get_line()
				if line.is_empty() or line.begins_with("#"):
					continue
				var parts := line.split("\t")
				if parts.size() < 2:
					continue
				var title := parts[0].strip_edges()
				for raw_serial: String in parts[1].split(",", false):
					var norm := LinuxDisc.normalize_serial(raw_serial)
					if not norm.is_empty() and not table.has(norm):
						table[norm] = title
			file.close()
	_titles_cache[platform_id] = table
	return table


func _compute_hashes(path: String, platform_id: String) -> Dictionary:
	var ext := path.get_extension().to_lower()
	if ext == "zip":
		var fast_crc := zip_central_crc32(path)
		var needs_ra := LinuxStore.as_int(platform_meta(platform_id).get("ra_console_id", 0)) > 0
		if not fast_crc.is_empty() and not needs_ra and platform_id not in ["nes", "snes"]:
			return {"crc32": fast_crc, "ra_hash": ""}
		var zr := ZIPReader.new()
		if zr.open(path) != OK:
			return {"crc32": "", "ra_hash": ""}
		var chosen := ""
		for entry in zr.get_files():
			if not entry.ends_with("/") and entry.get_extension().to_lower() not in IGNORE_EXTS:
				chosen = entry
				break
		if chosen.is_empty():
			zr.close()
			return {"crc32": "", "ra_hash": ""}
		var bytes := zr.read_file(chosen)
		zr.close()
		return compute_hashes_from_bytes(bytes, platform_id, chosen.get_extension().to_lower())

	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"crc32": "", "ra_hash": ""}
	var total := f.get_length()
	var hdr := f.get_buffer(mini(total, 16))
	var skip := _header_skip(platform_id, ext, total, hdr)
	var n64_mode := _detect_n64_swap(platform_id, hdr)
	f.seek(skip)
	var crc := 0xFFFFFFFF
	var md5 := HashingContext.new()
	md5.start(HashingContext.HASH_MD5)
	while f.get_position() < total:
		var chunk := f.get_buffer(CHUNK_SIZE)
		if chunk.is_empty():
			break
		if n64_mode != 0:
			chunk = _normalize_n64_chunk(chunk, n64_mode)
		crc = _crc32_update(crc, chunk)
		md5.update(chunk)
	f.close()
	return {
		"crc32": "%08X" % ((crc ^ 0xFFFFFFFF) & 0xFFFFFFFF),
		"ra_hash": md5.finish().hex_encode().to_lower(),
	}


## Reads the first member's extension from a ZIP local file header without decompressing.
static func zip_member_ext(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var hdr := f.get_buffer(30)
	if hdr.size() < 30 or hdr[0] != 0x50 or hdr[1] != 0x4B or hdr[2] != 0x03 or hdr[3] != 0x04:
		f.close()
		return ""
	var name_len := hdr[26] | (hdr[27] << 8)
	if name_len <= 0 or name_len > 1024:
		f.close()
		return ""
	var name_bytes := f.get_buffer(name_len)
	f.close()
	if name_bytes.size() < name_len:
		return ""
	return name_bytes.get_string_from_utf8().get_extension().to_lower()


## Reads a single-entry ZIP's CRC32 directly from its central directory without decompressing.
static func zip_central_crc32(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var total := f.get_length()
	if total < 22:
		f.close()
		return ""
	var tail_len := mini(total, 22 + 65535)
	f.seek(total - tail_len)
	var tail := f.get_buffer(tail_len)
	var eocd := -1
	for i in range(tail.size() - 22, -1, -1):
		if tail[i] == 0x50 and tail[i + 1] == 0x4B and tail[i + 2] == 0x05 and tail[i + 3] == 0x06:
			eocd = i
			break
	if eocd < 0:
		f.close()
		return ""
	var entry_count := tail[eocd + 10] | (tail[eocd + 11] << 8)
	if entry_count != 1:
		f.close()
		return ""
	var cd_offset := tail[eocd + 16] | (tail[eocd + 17] << 8) | (tail[eocd + 18] << 16) | (tail[eocd + 19] << 24)
	if cd_offset < 0 or cd_offset + 46 > total:
		f.close()
		return ""
	f.seek(cd_offset)
	var cd := f.get_buffer(46)
	f.close()
	if cd.size() < 46 or cd[0] != 0x50 or cd[1] != 0x4B or cd[2] != 0x01 or cd[3] != 0x02:
		return ""
	var crc := cd[16] | (cd[17] << 8) | (cd[18] << 16) | (cd[19] << 24)
	return "%08X" % (crc & 0xFFFFFFFF)


static func compute_hashes_from_bytes(bytes: PackedByteArray, platform_id: String, ext: String) -> Dictionary:
	var hdr := bytes.slice(0, mini(bytes.size(), 16))
	var skip := _header_skip(platform_id, ext, bytes.size(), hdr)
	var payload := bytes.slice(skip) if skip > 0 else bytes
	var n64_mode := _detect_n64_swap(platform_id, hdr)
	if n64_mode != 0:
		payload = _normalize_n64_chunk(payload, n64_mode)
	var crc := _crc32_update(0xFFFFFFFF, payload)
	var md5 := HashingContext.new()
	md5.start(HashingContext.HASH_MD5)
	md5.update(payload)
	return {
		"crc32": "%08X" % ((crc ^ 0xFFFFFFFF) & 0xFFFFFFFF),
		"ra_hash": md5.finish().hex_encode().to_lower(),
	}


static func _detect_n64_swap(platform_id: String, header: PackedByteArray) -> int:
	if platform_id != "n64" or header.size() < 4:
		return 0
	if header[0] == 0x37 and header[1] == 0x80 and header[2] == 0x40 and header[3] == 0x12:
		return 1
	if header[0] == 0x40 and header[1] == 0x12 and header[2] == 0x37 and header[3] == 0x80:
		return 2
	return 0


static func _normalize_n64_chunk(chunk: PackedByteArray, swap_mode: int) -> PackedByteArray:
	var out := chunk.duplicate()
	var n := out.size()
	if swap_mode == 1:
		for i in range(0, n - 1, 2):
			var tmp := out[i]
			out[i] = out[i + 1]
			out[i + 1] = tmp
	elif swap_mode == 2:
		for i in range(0, n - 3, 4):
			var b0 := out[i]
			var b1 := out[i + 1]
			out[i] = out[i + 3]
			out[i + 1] = out[i + 2]
			out[i + 2] = b1
			out[i + 3] = b0
	return out


static func _header_skip(platform_id: String, ext: String, total_len: int, header: PackedByteArray) -> int:
	if platform_id == "nes" and ext in ["nes", "unf", "unif", ""] and header.size() >= 4:
		if header[0] == 0x4E and header[1] == 0x45 and header[2] == 0x53 and header[3] == 0x1A:
			return 16
	if platform_id == "snes" and (total_len % 1024) == 512 and total_len > 512:
		return 512
	return 0


static func _extract_regions(name: String) -> PackedStringArray:
	var found: Array[String] = []
	for m in _tag_regex.search_all(name):
		var inner := m.get_string(1)
		for part: String in inner.split(",", false):
			var token := part.strip_edges().to_lower()
			if REGION_TAGS.has(token):
				var mapped: String = REGION_TAGS[token]
				if mapped not in found:
					found.append(mapped)
	return PackedStringArray(found)


static func _title_group_label(title: String) -> String:
	if title.is_empty():
		return "#"
	var c := title.substr(0, 1).to_upper()
	if c >= "A" and c <= "Z":
		return c
	return "#"


static func _split_words(text: String) -> Array[Dictionary]:
	var words: Array[Dictionary] = []
	var start := -1
	for i in text.length():
		var ch := text[i]
		var is_alnum := (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")
		if is_alnum:
			if start < 0:
				start = i
		elif start >= 0:
			words.append({"text": text.substr(start, i - start), "start": start})
			start = -1
	if start >= 0:
		words.append({"text": text.substr(start), "start": start})
	return words


static func _matches_prefixes(words: Array[Dictionary], prefixes: PackedStringArray) -> bool:
	var used: Dictionary = {}
	for pref in prefixes:
		var ok := false
		for i in words.size():
			if not used.has(i) and str(words[i]["text"]).begins_with(pref):
				used[i] = true
				ok = true
				break
		if not ok:
			return false
	return true


static func _ensure_crc_table() -> void:
	if not _crc_table.is_empty():
		return
	_crc_table.resize(256)
	for i in 256:
		var c: int = i
		for _b in 8:
			c = (0xEDB88320 ^ (c >> 1)) if (c & 1) != 0 else (c >> 1)
		_crc_table[i] = c


static func _crc32_update(crc: int, data: PackedByteArray) -> int:
	_ensure_crc_table()
	var c := crc
	for b in data:
		c = _crc_table[(c ^ int(b)) & 0xFF] ^ (c >> 8)
	return c

# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxScanner
extends RefCounted
## Scans Linux ROM folders, identifies cartridges by CRC32 via `res://data/prints/*.tsv`,
## groups multi-disc games, builds Cartouche `Library` shelves, and serves `browse` / `titleMarks`.

const PRINTS_DIR := "res://data/prints/"
const CHUNK_SIZE := 65536
const IGNORE_EXTS := ["txt", "nfo", "srm", "sav", "state", "png", "jpg", "jpeg", "xml", "dat", "bak"]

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

var _prints_cache: Dictionary = {}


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
	var existing_by_id: Dictionary = {}
	for g_var: Variant in existing_lib.get("games", []):
		if g_var is Dictionary:
			var g: Dictionary = g_var
			if str(g.get("platform_id", "")) == platform_id:
				existing_by_id[str(g.get("id", ""))] = g

	var files := _collect_platform_files(platform_id, setup, catalog)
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

	return _merge_platform_into_library(existing_lib, platform_id, setup, scanned)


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
	var folder := str(setup.get("folder_uri", "")).strip_edges()
	if folder.begins_with("file://"):
		folder = folder.trim_prefix("file://")
	if folder.is_empty() or not DirAccess.dir_exists_absolute(folder):
		return []

	var recursive := str(setup.get("folder_depth", "top_level")) == "subfolders"
	var allowed_exts := _allowed_extensions(platform_id, str(setup.get("player_id", "")), catalog)
	var profile := catalog.profile_of(platform_id)
	var min_bytes := LinuxStore.as_int(profile.get("minimumGameBytes", 0))
	var min_by_ext: Dictionary = profile.get("minimumBytesByExtension", {})

	var found: Array[String] = []
	_walk(folder, recursive, allowed_exts, min_bytes, min_by_ext, found)
	found.sort()
	return found


func _walk(
		dir_path: String,
		recursive: bool,
		allowed_exts: PackedStringArray,
		min_bytes: int,
		min_by_ext: Dictionary,
		out_files: Array[String]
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
				if ext == "cue" or ext == "m3u":
					has_cue_or_m3u = true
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
		var req_bytes := LinuxStore.as_int(min_by_ext.get(ext, min_bytes), min_bytes)
		if req_bytes > 0:
			var f := FileAccess.open(full, FileAccess.READ)
			if f == null or f.get_length() < req_bytes:
				if f:
					f.close()
				continue
			f.close()
		out_files.append(full)

	if recursive:
		for sub in subdirs:
			_walk(dir_path.path_join(sub), true, allowed_exts, min_bytes, min_by_ext, out_files)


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
	var matched_name := ""
	if not prints_table.is_empty():
		var crc := _file_crc32(path, platform_id)
		if not crc.is_empty() and prints_table.has(crc):
			matched_name = str(prints_table[crc])
	var source_name := matched_name if not matched_name.is_empty() else raw_name
	var regions := _extract_regions(source_name)
	var clean_title := _tag_regex.sub(source_name, "", true).strip_edges()
	if clean_title.is_empty():
		clean_title = raw_name
	return {"title": clean_title, "regions": regions}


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


func _file_crc32(path: String, platform_id: String) -> String:
	var ext := path.get_extension().to_lower()
	if ext == "zip":
		var zr := ZIPReader.new()
		if zr.open(path) != OK:
			return ""
		var chosen := ""
		for entry in zr.get_files():
			if not entry.ends_with("/") and entry.get_extension().to_lower() not in IGNORE_EXTS:
				chosen = entry
				break
		if chosen.is_empty():
			zr.close()
			return ""
		var bytes := zr.read_file(chosen)
		zr.close()
		return _crc32_bytes(bytes, platform_id, chosen.get_extension().to_lower())

	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var total := f.get_length()
	var hdr := f.get_buffer(mini(total, 16))
	var skip := _header_skip(platform_id, ext, total, hdr)
	f.seek(skip)
	var crc := 0xFFFFFFFF
	while f.get_position() < total:
		var chunk := f.get_buffer(CHUNK_SIZE)
		if chunk.is_empty():
			break
		crc = _crc32_update(crc, chunk)
	f.close()
	return "%08X" % ((crc ^ 0xFFFFFFFF) & 0xFFFFFFFF)


static func _crc32_bytes(bytes: PackedByteArray, platform_id: String, ext: String) -> String:
	var hdr := bytes.slice(0, mini(bytes.size(), 16))
	var skip := _header_skip(platform_id, ext, bytes.size(), hdr)
	var payload := bytes.slice(skip) if skip > 0 else bytes
	var crc := _crc32_update(0xFFFFFFFF, payload)
	return "%08X" % ((crc ^ 0xFFFFFFFF) & 0xFFFFFFFF)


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

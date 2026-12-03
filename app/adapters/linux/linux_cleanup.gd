# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCleanup
extends RefCounted
## Library cleanup helpers: non-destructive display-title cleaning and duplicate ROM detection.

const _ESDE_FOLDERS_PATH := "res://data/esde_folders.json"
const _EXT_QUALITY := {
	"rvz": 30, "chd": 25, "pbp": 20, "cso": 15, "gcz": 14,
	"ciso": 12, "iso": 10, "zip": 4, "7z": 2,
}

static var _tag_re := RegEx.create_from_string("\\s*[\\(\\[][^\\)\\]]+[\\)\\]]")
static var _article_re := RegEx.create_from_string("^(.+?),\\s*(The|A|An)$")
static var _spaces_re := RegEx.create_from_string("\\s{2,}")
static var _esde_cache: Dictionary = {}


static func clean_display_title(raw_title: String) -> String:
	var s := _tag_re.sub(raw_title, "", true)
	s = s.replace("_", " ").strip_edges()
	var m := _article_re.search(s)
	if m:
		s = "%s %s" % [m.get_string(2).strip_edges(), m.get_string(1).strip_edges()]
	s = _spaces_re.sub(s, " ", true).strip_edges()
	return s if not s.is_empty() else raw_title.strip_edges()


static func name_clean_candidates(library: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g_var: Variant in library.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty():
			continue
		var gid := str(g.get("id", ""))
		var title := str(g.get("title", ""))
		var cleaned := clean_display_title(title)
		if not gid.is_empty() and not cleaned.is_empty() and cleaned != title:
			out.append({
				"game_id": gid,
				"platform_id": str(g.get("platform_id", "")),
				"current_title": title,
				"cleaned_title": cleaned,
			})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["current_title"]).naturalnocasecmp_to(str(b["current_title"])) < 0
	)
	return out


static func find_duplicates(library: Dictionary) -> Array[Dictionary]:
	var buckets: Dictionary = {}
	for g_var: Variant in library.get("games", []):
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty():
			continue
		var pid := str(g.get("platform_id", ""))
		var title := str(g.get("title", ""))
		var norm := LinuxScanner.normalize_lookup_key(title)
		if pid.is_empty() or norm.is_empty():
			continue
		var key := "%s|%s" % [pid, norm]
		if not buckets.has(key):
			buckets[key] = []
		var paths := LinuxStore.as_array(g.get("file_paths", []))
		var primary := str(paths[0]) if not paths.is_empty() else ""
		var size_bytes := LinuxStore.as_int(g.get("size_bytes", -1), -1)
		if size_bytes < 0:
			size_bytes = _file_size(primary)
		LinuxStore.as_array(buckets[key]).append({
			"game_id": str(g.get("id", "")),
			"platform_id": pid,
			"title": title,
			"file_path": primary,
			"file_paths": paths,
			"size_bytes": size_bytes,
		})

	var esde_plats := _esde_platforms()
	var groups: Array[Dictionary] = []
	for key_var: Variant in buckets.keys():
		var entries := LinuxStore.as_array(buckets[key_var])
		if entries.size() < 2:
			continue
		var pid := str(LinuxStore.as_dict(entries[0]).get("platform_id", ""))
		var plat_meta := LinuxStore.as_dict(esde_plats.get(pid, {}))
		var typed_entries: Array[Dictionary] = []
		var size_counts: Dictionary = {}
		for e_var: Variant in entries:
			var e := LinuxStore.as_dict(e_var)
			var graded := _score_duplicate_entry(str(e.get("file_path", "")), pid, plat_meta)
			e["keep_score"] = graded["score"]
			e["folder_note"] = graded["reason"]
			typed_entries.append(e)
			var sz := LinuxStore.as_int(e.get("size_bytes", -1), -1)
			if sz >= 0:
				size_counts[sz] = LinuxStore.as_int(size_counts.get(sz, 0)) + 1
		typed_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var sa := LinuxStore.as_int(a.get("keep_score", 0))
			var sb := LinuxStore.as_int(b.get("keep_score", 0))
			if sa != sb:
				return sa > sb
			var pa := str(a.get("file_path", ""))
			var pb := str(b.get("file_path", ""))
			if pa.length() != pb.length():
				return pa.length() < pb.length()
			return pa.naturalnocasecmp_to(pb) < 0
		)
		for idx: int in range(typed_entries.size()):
			var entry: Dictionary = typed_entries[idx]
			var note := str(entry.get("folder_note", ""))
			if idx == 0:
				entry["recommended_keep"] = true
				entry["auto_delete"] = false
				entry["hint"] = "Keep · %s" % note if not note.is_empty() else "Keep"
			else:
				entry["recommended_keep"] = false
				entry["auto_delete"] = true
				var reason := note
				if idx > 0 and reason == str(typed_entries[0].get("folder_note", "")):
					reason = "Duplicate copy"
				entry["hint"] = "Delete · %s" % reason if not reason.is_empty() else "Delete · Duplicate copy"
		var exact_size_match := false
		for cnt_var: Variant in size_counts.values():
			if LinuxStore.as_int(cnt_var) >= 2:
				exact_size_match = true
				break
		groups.append({
			"platform_id": str(typed_entries[0]["platform_id"]),
			"title": str(typed_entries[0]["title"]),
			"exact_size_match": exact_size_match,
			"entries": typed_entries,
		})
	groups.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var cmp := str(a["platform_id"]).naturalnocasecmp_to(str(b["platform_id"]))
		if cmp != 0:
			return cmp < 0
		return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0
	)
	return groups


static func _esde_platforms() -> Dictionary:
	if not _esde_cache.is_empty():
		return _esde_cache
	if not FileAccess.file_exists(_ESDE_FOLDERS_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(_ESDE_FOLDERS_PATH))
	if parsed is Dictionary:
		_esde_cache = LinuxStore.as_dict(LinuxStore.as_dict(parsed).get("platforms", {}))
	return _esde_cache


static func _score_duplicate_entry(file_path: String, platform_id: String, plat_meta: Dictionary) -> Dictionary:
	var esde_dir := str(plat_meta.get("esde_dir", platform_id)).to_lower()
	var aliases: Array[String] = []
	for f_var: Variant in LinuxStore.as_array(plat_meta.get("folders", [])):
		var s := str(f_var).to_lower()
		if not s.is_empty():
			aliases.append(s)

	var score := 0
	var reason := "Other folder"
	var segs := file_path.replace("\\", "/").split("/", false)
	for idx: int in range(segs.size() - 2, -1, -1):
		var seg := segs[idx].to_lower()
		var depth := (segs.size() - 2) - idx
		if not esde_dir.is_empty() and seg == esde_dir:
			score = 1000 - depth * 50
			reason = "ES-DE folder" if depth == 0 else "Nested subfolder (%d deep)" % depth
			break
		if seg in aliases:
			score = 500 - depth * 50
			reason = "Alias folder (%s)" % segs[idx] if depth == 0 else "Alias subfolder (%s)" % segs[idx]
			break

	var ext := file_path.get_extension().to_lower()
	score += LinuxStore.as_int(_EXT_QUALITY.get(ext, 8), 8)
	return {"score": score, "reason": reason}


static func format_size(size_bytes: int) -> String:
	if size_bytes < 0:
		return "Unknown size"
	if size_bytes < 1024:
		return "%d B" % size_bytes
	if size_bytes < 1024 * 1024:
		return "%.1f KB" % (float(size_bytes) / 1024.0)
	if size_bytes < 1024 * 1024 * 1024:
		return "%.1f MB" % (float(size_bytes) / 1048576.0)
	return "%.2f GB" % (float(size_bytes) / 1073741824.0)


static func _file_size(path: String) -> int:
	if path.is_empty() or not FileAccess.file_exists(path):
		return -1
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var sz := f.get_length()
	f.close()
	return sz

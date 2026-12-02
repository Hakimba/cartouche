# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxArt
extends RefCounted
## Resolves and downloads Cartouche game label artwork on Linux using LaunchBox tables
## (`res://data/art/*.tsv`) and `profiles.json` cartridge-front crops, plus custom user images.

const ART_TABLES_DIR := "res://data/art/"
const LAUNCHBOX_BASE := "https://images.launchbox-app.com/"
const LIBRETRO_THUMBS_BASE := "https://thumbnails.libretro.com/"
const LIBRETRO_SYSTEMS := {
	"nes": "Nintendo - Nintendo Entertainment System",
	"snes": "Nintendo - Super Nintendo Entertainment System",
	"gb": "Nintendo - Game Boy",
	"gbc": "Nintendo - Game Boy Color",
	"gba": "Nintendo - Game Boy Advance",
	"n64": "Nintendo - Nintendo 64",
	"gc": "Nintendo - GameCube",
	"wii": "Nintendo - Wii",
	"nds": "Nintendo - Nintendo DS",
	"master": "Sega - Master System - Mark III",
	"genesis": "Sega - Mega Drive - Genesis",
	"dreamcast": "Sega - Dreamcast",
	"psx": "Sony - PlayStation",
	"ps2": "Sony - PlayStation 2",
	"psp": "Sony - PlayStation Portable",
}

var _art_tables: Dictionary = {}
var _screenscraper := LinuxScreenScraper.new()
var _queue: Array[Dictionary] = []
var _queued_ids: Dictionary = {}
var _absent_ids: Dictionary = {}
var _absent_loaded := false
var _absent_dirty := false
var _active: bool = false
var _total_planned: int = 0
var _done_count: int = 0


func _ensure_absent_loaded() -> void:
	if _absent_loaded:
		return
	_absent_loaded = true
	_absent_ids = LinuxStore.load_art_absent()


func _flush_absent() -> void:
	if _absent_dirty:
		_absent_dirty = false
		LinuxStore.save_art_absent(_absent_ids)


func _is_known_absent(gid: String, lookup_title: String) -> bool:
	if not _absent_ids.has(gid):
		return false
	var cached_val: Variant = _absent_ids[gid]
	if cached_val is bool:
		return LinuxStore.as_bool(cached_val, false)
	return str(cached_val) == lookup_title


func cached_art_for_library(lib: Dictionary) -> Dictionary:
	_ensure_absent_loaded()
	var found: Array[Dictionary] = []
	var absent: Array[String] = []
	for g_var: Variant in lib.get("games", []):
		if not (g_var is Dictionary):
			continue
		var g: Dictionary = g_var
		var gid := str(g.get("id", ""))
		var cached := _existing_art_for_game(g)
		if not cached.is_empty():
			found.append({"game_id": gid, "path": cached})
		elif _is_known_absent(gid, _game_lookup_title(g)):
			absent.append(gid)
	return {"art": found, "absent": absent}


func enqueue_missing(lib: Dictionary, preferred_region: String, catalog: LinuxCatalog, host: Node, plugin_obj: Object) -> void:
	_ensure_absent_loaded()
	for g_var: Variant in lib.get("games", []):
		if not (g_var is Dictionary):
			continue
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty():
			continue
		var gid := str(g.get("id", ""))
		if gid.is_empty() or _queued_ids.has(gid):
			continue
		if _is_known_absent(gid, _game_lookup_title(g)):
			continue
		if not _existing_art_for_game(g).is_empty():
			continue
		_queued_ids[gid] = true
		_queue.append({"game": g, "preferred_region": preferred_region, "catalog": catalog})
		_total_planned += 1
	if not _active and not _queue.is_empty():
		_run_queue(host, plugin_obj)


func prioritize_focus(game_ids: PackedStringArray) -> void:
	if game_ids.is_empty() or _queue.size() <= 1:
		return
	var front: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	for item in _queue:
		var gid := str(LinuxStore.as_dict(item["game"]).get("id", ""))
		if gid in game_ids:
			front.append(item)
		else:
			rest.append(item)
	_queue = front + rest


func label_variants(game: Dictionary, preferred_region: String) -> Array[Dictionary]:
	var pid := str(game.get("platform_id", ""))
	var candidates := _launchbox_candidates(pid, _game_lookup_title(game), preferred_region)
	var gid := str(game.get("id", ""))
	var out: Array[Dictionary] = []
	for c in candidates:
		var cached := _variant_cache_path(gid, str(c["region"]), "launchbox")
		var entry := {
			"game_id": gid,
			"region": str(c["region"]),
			"source": "launchbox",
			"source_name": "LaunchBox",
			"file": str(c["file"]),
		}
		if FileAccess.file_exists(cached):
			entry["path"] = cached
		out.append(entry)
	return out


func choose_variant(
		game: Dictionary,
		region: String,
		_source: String,
		catalog: LinuxCatalog,
		host: Node
) -> Dictionary:
	var gid := str(game.get("id", ""))
	var pid := str(game.get("platform_id", ""))
	var medium := str(game.get("medium", ""))
	for v in label_variants(game, region):
		if str(v["region"]) != region:
			continue
		var target := LinuxStore.art_file_path(gid)
		var variant_path := _variant_cache_path(gid, region, "launchbox")
		if not FileAccess.file_exists(variant_path):
			var ok := await _download_and_save(str(v["file"]), variant_path, pid, medium, catalog, host)
			if not ok:
				return {"ok": false, "code": AndroidServices.Result.NO_IMAGE}
		var bytes := FileAccess.get_file_as_bytes(variant_path)
		if bytes.is_empty():
			return {"ok": false, "code": AndroidServices.Result.UNREADABLE_IMAGE}
		var out_f := FileAccess.open(target, FileAccess.WRITE)
		if out_f == null:
			return {"ok": false, "code": AndroidServices.Result.PERMISSION_DENIED}
		out_f.store_buffer(bytes)
		out_f.close()
		if _absent_ids.erase(gid):
			_absent_dirty = true
			_flush_absent()
		return {"ok": true, "art": {"game_id": gid, "path": target}}
	return {"ok": false, "code": AndroidServices.Result.NO_IMAGE}


func keep_own_label(game_id: String, src_image_path: String, zoom: float, cx: float, cy: float, proportion: float) -> Dictionary:
	var img := Image.new()
	if img.load(src_image_path) != OK or img.is_empty():
		return {"ok": false, "code": AndroidServices.Result.UNREADABLE_IMAGE}
	var w := float(img.get_width())
	var h := float(img.get_height())
	var crop_w := clampf(w / maxf(zoom, 1.0), 8.0, w)
	var crop_h := clampf(crop_w / maxf(proportion, 0.1), 8.0, h)
	var x := clampf(cx * w - crop_w * 0.5, 0.0, w - crop_w)
	var y := clampf(cy * h - crop_h * 0.5, 0.0, h - crop_h)
	var cropped := img.get_region(Rect2i(roundi(x), roundi(y), roundi(crop_w), roundi(crop_h)))
	var target := LinuxStore.art_file_path(game_id)
	if cropped.save_png(target) != OK:
		return {"ok": false, "code": AndroidServices.Result.PERMISSION_DENIED}
	if _absent_ids.erase(game_id):
		_absent_dirty = true
		_flush_absent()
	return {"ok": true, "art": {"game_id": game_id, "path": target}}


func _run_queue(host: Node, plugin_obj: Object) -> void:
	_active = true
	var misses_since_save := 0
	while not _queue.is_empty():
		var job: Dictionary = _queue.pop_front()
		var game: Dictionary = job["game"]
		var gid := str(game.get("id", ""))
		var pid := str(game.get("platform_id", ""))
		var medium := str(game.get("medium", ""))
		var pref_reg := str(job["preferred_region"])
		var cat_var: Variant = job["catalog"]
		if not (cat_var is LinuxCatalog):
			continue
		var catalog: LinuxCatalog = cat_var

		var title := _game_lookup_title(game)
		var source_only := Diagnostics.argument("label-source").to_lower()
		var strict_region := Diagnostics.flag("label-region") or Diagnostics.argument("label-region") == "strict"
		var saved_path := ""
		var target := LinuxStore.art_file_path(gid)

		if source_only.is_empty() or source_only == "screenscraper":
			if await _try_screenscraper(game, pid, title, pref_reg, strict_region, target, medium, catalog, host):
				saved_path = target

		if saved_path.is_empty() and (source_only.is_empty() or source_only == "launchbox"):
			var candidates := _launchbox_candidates(pid, title, pref_reg)
			for cand in candidates:
				if strict_region and str(cand["region"]) != pref_reg:
					continue
				if await _download_and_save(str(cand["file"]), target, pid, medium, catalog, host):
					saved_path = target
					break

		if saved_path.is_empty() and (source_only.is_empty() or source_only == "psxdatacenter"):
			var serial_url := _serial_scan_url(game, pid, catalog)
			if not serial_url.is_empty():
				if await _download_url_and_save(serial_url, target, pid, medium, catalog, host, false):
					saved_path = target

		if saved_path.is_empty() and source_only.is_empty():
			var thumb_url := _libretro_thumb_url(pid, title)
			if not thumb_url.is_empty():
				if await _download_url_and_save(thumb_url, target, pid, medium, catalog, host, false):
					saved_path = target

		_done_count += 1
		var payload := {
			"progress": {"done": _done_count, "total": _total_planned},
		}
		if not saved_path.is_empty():
			payload["found"] = {"game_id": gid, "path": saved_path}
			if _absent_ids.erase(gid):
				_absent_dirty = true
		else:
			_absent_ids[gid] = title
			_absent_dirty = true
			misses_since_save += 1
			if misses_since_save >= 15:
				misses_since_save = 0
				_flush_absent()
			payload["absent"] = [gid]
		plugin_obj.emit_signal(&"art_changed", JSON.stringify(payload))
		await host.get_tree().create_timer(0.02).timeout
	_flush_absent()
	_active = false


func _download_and_save(
		file_name: String,
		dest_path: String,
		platform_id: String,
		medium: String,
		catalog: LinuxCatalog,
		host: Node
) -> bool:
	if file_name.is_empty():
		return false
	var url := LAUNCHBOX_BASE + file_name.uri_encode().replace("%2F", "/")
	return await _download_url_and_save(url, dest_path, platform_id, medium, catalog, host, true)


func _download_url_and_save(
		url: String,
		dest_path: String,
		platform_id: String,
		medium: String,
		catalog: LinuxCatalog,
		host: Node,
		should_crop: bool
) -> bool:
	if url.is_empty():
		return false
	var req := HTTPRequest.new()
	req.timeout = 12.0
	host.add_child(req)
	var err := req.request(url, ["User-Agent: Cartouche-Linux/0.1"])
	if err != OK:
		req.queue_free()
		return false
	var res: Array = await req.request_completed
	req.queue_free()
	var res_code := LinuxStore.as_int(res[0], -1)
	var http_code := LinuxStore.as_int(res[1], 0)
	var req_ok := res_code == HTTPRequest.RESULT_SUCCESS and http_code >= 200 and http_code < 300
	var body: PackedByteArray = res[3]
	if not req_ok or body.is_empty():
		return false
	return _save_image_bytes(body, dest_path, platform_id, medium, catalog, should_crop)


func _try_screenscraper(
		game: Dictionary,
		platform_id: String,
		title: String,
		pref_reg: String,
		strict_region: bool,
		dest_path: String,
		medium: String,
		catalog: LinuxCatalog,
		host: Node
) -> bool:
	if not _screenscraper.admit():
		return false
	var sys_id := LinuxStore.as_int(catalog.profile_of(platform_id).get("screenScraperSystem", 0))
	if sys_id <= 0:
		return false
	var candidates: Array[String] = [title]
	for reg_title: Variant in game.get("regions", []):
		if str(reg_title) == pref_reg:
			break
	var row := _screenscraper.lookup(platform_id, candidates)
	if row.is_empty():
		return false
	var game_region := str(game.get("regions", [pref_reg])[0]) if not LinuxStore.as_array(game.get("regions", [])).is_empty() else pref_reg
	var code := LinuxScreenScraper.texture_code(LinuxStore.as_array(row.get("codes", [])), game_region, strict_region)
	if code.is_empty():
		return false
	var ss_gid := LinuxStore.as_int(row.get("game", 0))
	var cache_key := "%d:%d:%s" % [sys_id, ss_gid, code]
	if _screenscraper.is_no_media(cache_key):
		return false
	var url := _screenscraper.request_url(sys_id, ss_gid, code)
	if url.is_empty():
		return false
	var wait_ms := _screenscraper.pace_wait_ms()
	if wait_ms > 0:
		await host.get_tree().create_timer(float(wait_ms) / 1000.0).timeout
	_screenscraper.note_request()
	var req := HTTPRequest.new()
	req.timeout = 12.0
	host.add_child(req)
	var err := req.request(url, ["User-Agent: Cartouche-Linux/0.2"])
	if err != OK:
		req.queue_free()
		return false
	var res: Array = await req.request_completed
	req.queue_free()
	var body: PackedByteArray = res[3]
	var kind := _screenscraper.classify_response(LinuxStore.as_int(res[0], -1), LinuxStore.as_int(res[1], 0), body)
	if kind == "nomedia":
		_screenscraper.note_no_media(cache_key)
		return false
	if kind != "image":
		return false
	return _save_image_bytes(body, dest_path, platform_id, medium, catalog, false)


func _save_image_bytes(
		body: PackedByteArray,
		dest_path: String,
		platform_id: String,
		medium: String,
		catalog: LinuxCatalog,
		should_crop: bool
) -> bool:
	var img := Image.new()
	var load_err := img.load_jpg_from_buffer(body)
	if load_err != OK:
		load_err = img.load_png_from_buffer(body)
	if load_err != OK:
		load_err = img.load_webp_from_buffer(body)
	if load_err != OK or img.is_empty():
		return false
	var cropped := _maybe_crop_front(img, platform_id, medium, catalog) if should_crop else img
	var tmp := dest_path + ".tmp"
	if cropped.save_png(tmp) != OK:
		return false
	DirAccess.rename_absolute(tmp, dest_path)
	return true


static func _serial_scan_url(game: Dictionary, platform_id: String, catalog: LinuxCatalog) -> String:
	var serial := str(game.get("serial", "")).strip_edges()
	if serial.is_empty():
		return ""
	var profile := catalog.profile_of(platform_id)
	var scans_var: Variant = profile.get("scansBySerial", null)
	if not (scans_var is Dictionary):
		return ""
	var scans: Dictionary = scans_var
	var tpl := str(scans.get("url", "")).strip_edges()
	if tpl.is_empty() or not tpl.contains("{serial}"):
		return ""
	return tpl.replace("{serial}", serial.uri_encode())


static func _libretro_thumb_url(platform_id: String, title: String) -> String:
	if not LIBRETRO_SYSTEMS.has(platform_id) or title.is_empty():
		return ""
	var sys_name := str(LIBRETRO_SYSTEMS[platform_id]).uri_encode()
	var sanitized := title
	for ch: String in ["&", "*", "/", ":", "`", "<", ">", "?", "\\", "|", "\""]:
		sanitized = sanitized.replace(ch, "_")
	return "%s%s/Named_Boxarts/%s.png" % [LIBRETRO_THUMBS_BASE, sys_name, sanitized.uri_encode()]


func _maybe_crop_front(img: Image, platform_id: String, medium: String, catalog: LinuxCatalog) -> Image:
	var profile := catalog.profile_of(platform_id)
	var art_var: Variant = profile.get("art", null)
	if not (art_var is Dictionary):
		return img
	var art_cfg: Dictionary = art_var
	if str(art_cfg.get("kind", "")) != "cartridge_front":
		return img
	var fronts_var: Variant = art_cfg.get("fronts", null)
	if not (fronts_var is Dictionary):
		return img
	var fronts: Dictionary = fronts_var
	if not fronts.has(medium):
		return img
	var med_cfg := LinuxStore.as_dict(fronts[medium])
	var lbl: Variant = med_cfg.get("label", null)
	if not (lbl is Dictionary):
		return img
	var r: Dictionary = lbl
	var w := float(img.get_width())
	var h := float(img.get_height())
	var rect := Rect2i(
		maxi(0, roundi(LinuxStore.as_float(r.get("left", 0.0)) * w)),
		maxi(0, roundi(LinuxStore.as_float(r.get("top", 0.0)) * h)),
		maxi(8, roundi(LinuxStore.as_float(r.get("width", 1.0)) * w)),
		maxi(8, roundi(LinuxStore.as_float(r.get("height", 1.0)) * h))
	)
	return img.get_region(rect)


func _launchbox_candidates(platform_id: String, title: String, preferred_region: String) -> Array[Dictionary]:
	var table := _load_art_table(platform_id)
	if table.is_empty():
		return []
	var exact_map := LinuxStore.as_dict(table.get("exact", {}))
	var norm_map := LinuxStore.as_dict(table.get("norm", {}))
	var key := title.to_lower().strip_edges()
	var row: String = str(exact_map.get(key, ""))
	if row.is_empty():
		var norm_key := LinuxScanner.normalize_lookup_key(title)
		if not norm_key.is_empty():
			row = str(norm_map.get(norm_key, ""))
	if row.is_empty():
		return []
	var candidates: Array[Dictionary] = []
	for item: String in row.split(";", false):
		var kv := item.split("=", true, 1)
		if kv.size() == 2:
			candidates.append({"region": kv[0].strip_edges(), "file": kv[1].strip_edges()})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra := str(a["region"])
		var rb := str(b["region"])
		if ra == preferred_region and rb != preferred_region:
			return true
		if rb == preferred_region and ra != preferred_region:
			return false
		return ra < rb
	)
	return candidates


func _load_art_table(platform_id: String) -> Dictionary:
	if _art_tables.has(platform_id):
		return _art_tables[platform_id]
	var path := ART_TABLES_DIR.path_join(platform_id + ".tsv")
	var exact: Dictionary = {}
	var norm: Dictionary = {}
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			while not f.eof_reached():
				var line := f.get_line()
				if line.is_empty() or line.begins_with("#"):
					continue
				var cols := line.split("\t")
				if cols.size() >= 3 and not cols[2].strip_edges().is_empty():
					var row_val := cols[2].strip_edges()
					var primary := cols[0].strip_edges().to_lower()
					exact[primary] = row_val
					var p_norm := LinuxScanner.normalize_lookup_key(cols[0])
					if not p_norm.is_empty() and not norm.has(p_norm):
						norm[p_norm] = row_val
					for alt: String in cols[1].split("|", false):
						var alt_k := alt.strip_edges().to_lower()
						if not alt_k.is_empty() and not exact.has(alt_k):
							exact[alt_k] = row_val
						var alt_norm := LinuxScanner.normalize_lookup_key(alt)
						if not alt_norm.is_empty() and not norm.has(alt_norm):
							norm[alt_norm] = row_val
			f.close()
	var table := {"exact": exact, "norm": norm}
	_art_tables[platform_id] = table
	return table


func _existing_art_path(game_id: String) -> String:
	var p := LinuxStore.art_file_path(game_id)
	return p if FileAccess.file_exists(p) else ""


func _existing_art_for_game(game: Dictionary) -> String:
	var cached := _existing_art_path(str(game.get("id", "")))
	if not cached.is_empty():
		return cached
	var paths: Array = game.get("file_paths", [])
	if paths.is_empty():
		return ""
	var primary := str(paths[0])
	var rom_dir := primary.get_base_dir()
	var rom_base := primary.get_file().get_basename()
	var pid := str(game.get("platform_id", ""))
	var candidate_dirs: Array[String] = [
		rom_dir,
		rom_dir.path_join("media/images"),
		rom_dir.get_base_dir().path_join("downloaded_media/%s/covers" % pid),
		rom_dir.get_base_dir().path_join("downloaded_media/%s/miximages" % pid),
	]
	for dir_path in candidate_dirs:
		var base := dir_path.path_join(rom_base)
		for ext: String in ["png", "jpg", "jpeg", "webp"]:
			var candidate := "%s.%s" % [base, ext]
			if FileAccess.file_exists(candidate):
				return candidate
	return ""


func _variant_cache_path(game_id: String, region: String, source: String) -> String:
	LinuxStore.ensure_art_dir()
	var key := ("%s:%s:%s" % [game_id, region, source]).md5_text()
	return ProjectSettings.globalize_path(LinuxStore.ART_DIR).path_join("var_%s.png" % key)


static func _game_lookup_title(game: Dictionary) -> String:
	return str(game.get("original_title", game.get("title", "")))

# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxArt
extends RefCounted
## Resolves and downloads Cartouche game label artwork on Linux using LaunchBox tables
## (`res://data/art/*.tsv`) and `profiles.json` cartridge-front crops, plus custom user images.

const ART_TABLES_DIR := "res://data/art/"
const LAUNCHBOX_BASE := "https://images.launchbox-app.com/"

var _art_tables: Dictionary = {}
var _queue: Array[Dictionary] = []
var _queued_ids: Dictionary = {}
var _absent_ids: Dictionary = {}
var _active: bool = false
var _total_planned: int = 0
var _done_count: int = 0


func cached_art_for_library(lib: Dictionary) -> Dictionary:
	var found: Array[Dictionary] = []
	var absent: Array[String] = []
	for g_var: Variant in lib.get("games", []):
		if not (g_var is Dictionary):
			continue
		var g: Dictionary = g_var
		var gid := str(g.get("id", ""))
		var cached := _existing_art_path(gid)
		if not cached.is_empty():
			found.append({"game_id": gid, "path": cached})
		elif _absent_ids.has(gid):
			absent.append(gid)
	return {"art": found, "absent": absent}


func enqueue_missing(lib: Dictionary, preferred_region: String, catalog: LinuxCatalog, host: Node, plugin_obj: Object) -> void:
	for g_var: Variant in lib.get("games", []):
		if not (g_var is Dictionary):
			continue
		var g := LinuxStore.as_dict(g_var)
		if g.is_empty():
			continue
		var gid := str(g.get("id", ""))
		if gid.is_empty() or _queued_ids.has(gid) or _absent_ids.has(gid):
			continue
		if not _existing_art_path(gid).is_empty():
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
	return {"ok": true, "art": {"game_id": game_id, "path": target}}


func _run_queue(host: Node, plugin_obj: Object) -> void:
	_active = true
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

		var candidates := _launchbox_candidates(pid, _game_lookup_title(game), pref_reg)
		var saved_path := ""
		for cand in candidates:
			var target := LinuxStore.art_file_path(gid)
			if await _download_and_save(str(cand["file"]), target, pid, medium, catalog, host):
				saved_path = target
				break

		_done_count += 1
		var payload := {
			"progress": {"done": _done_count, "total": _total_planned},
		}
		if not saved_path.is_empty():
			payload["found"] = {"game_id": gid, "path": saved_path}
		else:
			_absent_ids[gid] = true
			payload["absent"] = [gid]
		plugin_obj.emit_signal(&"art_changed", JSON.stringify(payload))
		await host.get_tree().create_timer(0.1).timeout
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
	var req := HTTPRequest.new()
	req.timeout = 12.0
	host.add_child(req)
	var url := LAUNCHBOX_BASE + file_name.uri_encode().replace("%2F", "/")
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

	var img := Image.new()
	var load_err := img.load_jpg_from_buffer(body)
	if load_err != OK:
		load_err = img.load_png_from_buffer(body)
	if load_err != OK:
		load_err = img.load_webp_from_buffer(body)
	if load_err != OK or img.is_empty():
		return false

	var cropped := _maybe_crop_front(img, platform_id, medium, catalog)
	var tmp := dest_path + ".tmp"
	if cropped.save_png(tmp) != OK:
		return false
	DirAccess.rename_absolute(tmp, dest_path)
	return true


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
	var key := title.to_lower().strip_edges()
	var row: String = table.get(key, "")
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
	var table: Dictionary = {}
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			while not f.eof_reached():
				var line := f.get_line()
				if line.is_empty() or line.begins_with("#"):
					continue
				var cols := line.split("\t")
				if cols.size() >= 3 and not cols[2].strip_edges().is_empty():
					var primary := cols[0].strip_edges().to_lower()
					table[primary] = cols[2].strip_edges()
					for alt: String in cols[1].split("|", false):
						var alt_k := alt.strip_edges().to_lower()
						if not alt_k.is_empty() and not table.has(alt_k):
							table[alt_k] = cols[2].strip_edges()
			f.close()
	_art_tables[platform_id] = table
	return table


func _existing_art_path(game_id: String) -> String:
	var p := LinuxStore.art_file_path(game_id)
	return p if FileAccess.file_exists(p) else ""


func _variant_cache_path(game_id: String, region: String, source: String) -> String:
	LinuxStore.ensure_art_dir()
	var key := ("%s:%s:%s" % [game_id, region, source]).md5_text()
	return ProjectSettings.globalize_path(LinuxStore.ART_DIR).path_join("var_%s.png" % key)


static func _game_lookup_title(game: Dictionary) -> String:
	return str(game.get("original_title", game.get("title", "")))

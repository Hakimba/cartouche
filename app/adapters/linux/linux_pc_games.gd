# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxPcGames
extends RefCounted
## Imports, exports, scans, and launches PC game shortcuts (e.g. GameNative frontend exports
## or `.desktop` / `.json` shortcut files) inside a dedicated PC Games directory.

const DEFAULT_SUBDIR := "pcgames"


static func default_pc_dir() -> String:
	return ProjectSettings.globalize_path("user://pc_games")


static func import_gamenative_shortcuts(source_dir: String, target_dir: String = "") -> Dictionary:
	var clean_src := source_dir.strip_edges()
	var dest := target_dir.strip_edges() if not target_dir.strip_edges().is_empty() else default_pc_dir()
	if clean_src.is_empty() or not DirAccess.dir_exists_absolute(clean_src):
		return {"ok": false, "imported": 0, "detail": "Source folder not found."}
	DirAccess.make_dir_recursive_absolute(dest)
	var d := DirAccess.open(clean_src)
	if d == null:
		return {"ok": false, "imported": 0, "detail": "Could not open source folder."}
	var imported := 0
	d.list_dir_begin()
	var name := d.get_next()
	while not name.is_empty():
		if not name.begins_with(".") and not d.current_is_dir():
			var ext := name.get_extension().to_lower()
			var src_file := clean_src.path_join(name)
			if ext in ["desktop", "json", "sh", "lnk"]:
				var parsed := parse_shortcut(src_file)
				if not parsed.is_empty():
					var out_path := dest.path_join("%s.json" % str(parsed["id"]))
					if LinuxStore.write_json_atomic(out_path, parsed):
						imported += 1
		name = d.get_next()
	d.list_dir_end()
	return {"ok": true, "imported": imported, "target_dir": dest}


static func export_shortcut(entry: Dictionary, target_dir: String = "") -> Dictionary:
	var dest := target_dir.strip_edges() if not target_dir.strip_edges().is_empty() else default_pc_dir()
	DirAccess.make_dir_recursive_absolute(dest)
	var title := str(entry.get("title", entry.get("name", ""))).strip_edges()
	var cmd := str(entry.get("exec", entry.get("command", ""))).strip_edges()
	if title.is_empty() or cmd.is_empty():
		return {"ok": false, "detail": "Title and command are required."}
	var slug := _slugify(title)
	var payload := {
		"id": slug,
		"title": title,
		"exec": cmd,
		"source": str(entry.get("source", "gamenative")),
		"app_id": str(entry.get("app_id", "")),
	}
	var out_file := dest.path_join("%s.json" % slug)
	if not LinuxStore.write_json_atomic(out_file, payload):
		return {"ok": false, "detail": "Failed to write PC shortcut."}
	return {"ok": true, "path": out_file, "entry": payload}


static func scan_shortcuts(pc_dir: String = "") -> Array[Dictionary]:
	var dir_path := pc_dir.strip_edges() if not pc_dir.strip_edges().is_empty() else default_pc_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		return []
	var d := DirAccess.open(dir_path)
	if d == null:
		return []
	var out: Array[Dictionary] = []
	d.list_dir_begin()
	var entry := d.get_next()
	while not entry.is_empty():
		if not entry.begins_with(".") and not d.current_is_dir():
			var parsed := parse_shortcut(dir_path.path_join(entry))
			if not parsed.is_empty():
				out.append(parsed)
		entry = d.get_next()
	d.list_dir_end()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("title", "")).naturalnocasecmp_to(str(b.get("title", ""))) < 0
	)
	return out


static func parse_shortcut(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var ext := path.get_extension().to_lower()
	if ext == "desktop":
		var desktop := LinuxApps.parse_desktop_file(path)
		if desktop.is_empty():
			return {}
		return {
			"id": _slugify(str(desktop["name"])),
			"title": str(desktop["name"]),
			"exec": str(desktop["exec"]),
			"source": "desktop",
			"path": path,
		}
	if ext == "json":
		var data := LinuxStore.read_json_dict(path)
		var title := str(data.get("title", data.get("name", data.get("GameName", "")))).strip_edges()
		var cmd := str(data.get("exec", data.get("command", data.get("launchCommand", "")))).strip_edges()
		if title.is_empty():
			title = path.get_file().get_basename()
		if cmd.is_empty():
			var app_id := str(data.get("app_id", data.get("appId", ""))).strip_edges()
			if not app_id.is_empty():
				cmd = "gamenative --launch %s" % app_id
		if title.is_empty() or cmd.is_empty():
			return {}
		return {
			"id": str(data.get("id", _slugify(title))),
			"title": title,
			"exec": cmd,
			"source": str(data.get("source", "gamenative")),
			"app_id": str(data.get("app_id", data.get("appId", ""))),
			"path": path,
		}
	if ext == "sh":
		return {
			"id": _slugify(path.get_file().get_basename()),
			"title": path.get_file().get_basename(),
			"exec": "sh \"%s\"" % path,
			"source": "script",
			"path": path,
		}
	return {}


static func _slugify(text: String) -> String:
	var out := ""
	for ch in text.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif not out.ends_with("_"):
			out += "_"
	return out.strip_edges().trim_prefix("_").trim_suffix("_")

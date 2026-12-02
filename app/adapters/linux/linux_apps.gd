# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxApps
extends RefCounted
## Discovers and launches Linux `.desktop` applications for the in-launcher App Drawer.

static var _field_code_re := RegEx.create_from_string("\\s+%[fFuUdDnNickvm]")
static var _icon_path_cache: Dictionary = {}
static var _icon_tex_cache: Dictionary = {}


static func icon_search_roots() -> Array[String]:
	var home := OS.get_environment("HOME")
	var roots: Array[String] = []
	if not home.is_empty():
		roots.append(home.path_join(".local/share/icons/hicolor"))
		roots.append(home.path_join(".icons"))
		roots.append(home.path_join(".local/share/flatpak/exports/share/icons/hicolor"))
		roots.append(home.path_join(".local/share/pixmaps"))
	roots.append("/usr/share/icons/hicolor")
	roots.append("/usr/local/share/icons/hicolor")
	roots.append("/var/lib/flatpak/exports/share/icons/hicolor")
	roots.append("/usr/share/pixmaps")
	return roots


static func resolve_icon_path(icon_name: String, extra_roots: Array[String] = []) -> String:
	var key := icon_name.strip_edges()
	if key.is_empty():
		return ""
	var cache_key := key if extra_roots.is_empty() else "%s|%s" % [key, ",".join(extra_roots)]
	if _icon_path_cache.has(cache_key):
		return str(_icon_path_cache[cache_key])
	if key.begins_with("/") and FileAccess.file_exists(key):
		_icon_path_cache[cache_key] = key
		return key

	var search_roots := extra_roots.duplicate() if not extra_roots.is_empty() else icon_search_roots()
	var subdirs := [
		"256x256/apps",
		"512x512/apps",
		"128x128/apps",
		"scalable/apps",
		"96x96/apps",
		"64x64/apps",
		"48x48/apps",
		"32x32/apps",
		"256x256/mimetypes",
		"scalable/mimetypes",
	]
	var exts := [".png", ".webp", ".jpg", ".jpeg", ".svg"]
	var lower := key.to_lower()
	var has_ext := lower.ends_with(".png") or lower.ends_with(".webp") \
		or lower.ends_with(".jpg") or lower.ends_with(".jpeg") or lower.ends_with(".svg")
	var stem := key.get_basename() if has_ext else key
	var candidates: Array[String] = []
	if has_ext:
		candidates.append(key)
	for ext: String in exts:
		var cand := stem + ext
		if not candidates.has(cand):
			candidates.append(cand)

	var found := ""
	for root: String in search_roots:
		if root.is_empty() or not DirAccess.dir_exists_absolute(root):
			continue
		for cand: String in candidates:
			var direct := root.path_join(cand)
			if FileAccess.file_exists(direct):
				found = direct
				break
		if not found.is_empty():
			break
		for sub: String in subdirs:
			var sub_path := root.path_join(sub)
			if not DirAccess.dir_exists_absolute(sub_path):
				continue
			for cand: String in candidates:
				var full := sub_path.path_join(cand)
				if FileAccess.file_exists(full):
					found = full
					break
			if not found.is_empty():
				break
		if not found.is_empty():
			break

	_icon_path_cache[cache_key] = found
	return found


static func load_icon_texture(icon_name: String, extra_roots: Array[String] = []) -> Texture2D:
	var key := icon_name.strip_edges()
	if key.is_empty():
		return null
	var cache_key := key if extra_roots.is_empty() else "%s|%s" % [key, ",".join(extra_roots)]
	if _icon_tex_cache.has(cache_key):
		var cached: Variant = _icon_tex_cache[cache_key]
		return cached if cached is Texture2D else null

	var path := resolve_icon_path(key, extra_roots)
	if path.is_empty():
		_icon_tex_cache[cache_key] = null
		return null

	var img := Image.new()
	var err := ERR_INVALID_DATA
	if path.to_lower().ends_with(".svg"):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			err = img.load_svg_from_buffer(bytes, 2.0)
	else:
		err = img.load(path)
	if err != OK or img.is_empty():
		_icon_tex_cache[cache_key] = null
		return null
	if img.get_width() > 256 or img.get_height() > 256:
		img.resize(256, 256, Image.INTERPOLATE_LANCZOS)
	var tex := ImageTexture.create_from_image(img)
	_icon_tex_cache[cache_key] = tex
	return tex


static func default_app_dirs() -> Array[String]:
	var home := OS.get_environment("HOME")
	var dirs: Array[String] = [
		"/usr/share/applications",
		"/usr/local/share/applications",
		"/var/lib/flatpak/exports/share/applications",
	]
	if not home.is_empty():
		dirs.append(home.path_join(".local/share/applications"))
		dirs.append(home.path_join(".local/share/flatpak/exports/share/applications"))
	return dirs


static func scan_desktop_apps(dirs: Array[String] = []) -> Array[Dictionary]:
	var search_dirs := dirs if not dirs.is_empty() else default_app_dirs()
	var by_id: Dictionary = {}
	for dir_path in search_dirs:
		if dir_path.is_empty() or not DirAccess.dir_exists_absolute(dir_path):
			continue
		var d := DirAccess.open(dir_path)
		if d == null:
			continue
		d.list_dir_begin()
		var entry := d.get_next()
		while not entry.is_empty():
			if not entry.begins_with(".") and not d.current_is_dir() and entry.ends_with(".desktop"):
				var parsed := parse_desktop_file(dir_path.path_join(entry))
				if not parsed.is_empty():
					by_id[entry] = parsed
			entry = d.get_next()
		d.list_dir_end()
	var out: Array[Dictionary] = []
	for item_var: Variant in by_id.values():
		out.append(LinuxStore.as_dict(item_var))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0
	)
	return out


static func parse_desktop_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	return parse_desktop_text(FileAccess.get_file_as_string(path), path)


static func parse_desktop_text(text: String, source_path: String = "") -> Dictionary:
	var in_entry := false
	var app_type := ""
	var name := ""
	var exec_line := ""
	var comment := ""
	var icon := ""
	var no_display := false
	var hidden := false
	var terminal := false
	for raw_line: String in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("["):
			in_entry = line == "[Desktop Entry]"
			continue
		if not in_entry:
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		var key := line.left(eq).strip_edges()
		var val := line.substr(eq + 1).strip_edges()
		match key:
			"Type":
				app_type = val
			"Name":
				if name.is_empty():
					name = val
			"Exec":
				exec_line = val
			"Comment":
				if comment.is_empty():
					comment = val
			"Icon":
				icon = val
			"NoDisplay":
				no_display = val.to_lower() == "true"
			"Hidden":
				hidden = val.to_lower() == "true"
			"Terminal":
				terminal = val.to_lower() == "true"
	if app_type != "Application" or no_display or hidden or name.is_empty() or exec_line.is_empty():
		return {}
	return {
		"name": name,
		"exec": clean_exec_command(exec_line),
		"comment": comment,
		"icon": icon,
		"terminal": terminal,
		"path": source_path,
	}


static func clean_exec_command(exec_line: String) -> String:
	return _field_code_re.sub(exec_line, "", true).strip_edges()


static func launch_app(app: Dictionary) -> int:
	var cmd := str(app.get("exec", "")).strip_edges()
	if cmd.is_empty():
		return -1
	var argv := _split_command_tokens(cmd)
	if argv.is_empty():
		return -1
	var exe := argv[0]
	var args := PackedStringArray(argv.slice(1))
	return OS.create_process(exe, args)


static func _split_command_tokens(cmd: String) -> Array[String]:
	var out: Array[String] = []
	var cur := ""
	var quote := ""
	var i := 0
	while i < cmd.length():
		var ch := cmd[i]
		if quote.is_empty():
			if ch == "\"" or ch == "'":
				quote = ch
			elif ch == " " or ch == "\t":
				if not cur.is_empty():
					out.append(cur)
					cur = ""
			elif ch == "\\" and i + 1 < cmd.length():
				i += 1
				cur += cmd[i]
			else:
				cur += ch
		else:
			if ch == quote:
				quote = ""
			elif ch == "\\" and quote == "\"" and i + 1 < cmd.length():
				i += 1
				cur += cmd[i]
			else:
				cur += ch
		i += 1
	if not cur.is_empty():
		out.append(cur)
	return out

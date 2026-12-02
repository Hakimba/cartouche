# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxPlayers
extends RefCounted
## Detects Linux RetroArch binaries, installed libretro `.so` cores, and standalone Linux emulators,
## and launches games safely while tracking child process exit.

const RETROARCH_BINARIES := [
	"/usr/bin/retroarch",
	"/usr/local/bin/retroarch",
	"/app/bin/retroarch",
]

const STANDALONE_LINUX := {
	"psx": [{
		"id": "linux.duckstation",
		"name": "DuckStation",
		"bins": ["duckstation-qt", "duckstation-nogui", "duckstation"],
		"exts": ["chd", "cue", "bin", "iso", "pbp", "m3u"],
	}],
	"ps2": [{
		"id": "linux.pcsx2",
		"name": "PCSX2",
		"bins": ["pcsx2-qt", "pcsx2"],
		"exts": ["iso", "chd", "cso", "bin", "m3u"],
	}],
	"gc": [{
		"id": "linux.dolphin",
		"name": "Dolphin",
		"bins": ["dolphin-emu", "dolphin-emu-nogui"],
		"exts": ["rvz", "iso", "gcm", "gcz", "ciso", "wia", "m3u"],
	}],
	"wii": [{
		"id": "linux.dolphin",
		"name": "Dolphin",
		"bins": ["dolphin-emu", "dolphin-emu-nogui"],
		"exts": ["rvz", "iso", "wbfs", "gcm", "gcz", "ciso", "wad", "wia", "m3u"],
	}],
	"dreamcast": [{
		"id": "linux.flycast",
		"name": "Flycast",
		"bins": ["flycast"],
		"exts": ["chd", "cdi", "gdi", "cue", "m3u"],
	}],
	"psp": [{
		"id": "linux.ppsspp",
		"name": "PPSSPP",
		"bins": ["PPSSPPSDL", "ppsspp", "PPSSPPQt"],
		"exts": ["iso", "cso", "pbp"],
	}],
	"gba": [{
		"id": "linux.mgba",
		"name": "mGBA",
		"bins": ["mgba-qt", "mgba"],
		"exts": ["gba", "gb", "gbc", "zip"],
	}],
	"nds": [{
		"id": "linux.melonds",
		"name": "melonDS",
		"bins": ["melonDS", "melonds"],
		"exts": ["nds", "zip"],
	}],
}

var _core_dirs_override: Array[String] = []


func set_extra_core_dirs(dirs: Array[String]) -> void:
	_core_dirs_override = dirs


func find_retroarch_binary() -> String:
	var env_bin := OS.get_environment("RETROARCH_BIN").strip_edges()
	if not env_bin.is_empty() and FileAccess.file_exists(env_bin):
		return env_bin
	for path: String in RETROARCH_BINARIES:
		if FileAccess.file_exists(path):
			return path
	var which_out: Array = []
	if OS.execute("which", ["retroarch"], which_out) == OK and not which_out.is_empty():
		var found := str(which_out[0]).strip_edges()
		if not found.is_empty() and FileAccess.file_exists(found):
			return found
	return ""


func find_executable(names: Array) -> String:
	for raw_name: Variant in names:
		var exe := str(raw_name)
		var out: Array = []
		if OS.execute("which", [exe], out) == OK and not out.is_empty():
			var resolved := str(out[0]).strip_edges()
			if not resolved.is_empty() and FileAccess.file_exists(resolved):
				return resolved
	return ""


func core_search_dirs() -> Array[String]:
	var dirs: Array[String] = []
	for d in _core_dirs_override:
		if not d.is_empty() and d not in dirs:
			dirs.append(d)
	var managed_cores := ProjectSettings.globalize_path(LinuxStore.CORES_DIR)
	if not managed_cores.is_empty() and managed_cores not in dirs:
		dirs.append(managed_cores)
	var env_cores := OS.get_environment("LIBRETRO_CORES_DIR").strip_edges()
	if not env_cores.is_empty() and env_cores not in dirs:
		dirs.append(env_cores)
	var cfg_cores := _read_retroarch_cfg_value("libretro_directory")
	if not cfg_cores.is_empty() and cfg_cores not in dirs:
		dirs.append(cfg_cores)
	var home := OS.get_environment("HOME")
	if not home.is_empty():
		for h_dir: String in [
			home.path_join(".config/retroarch/cores"),
			home.path_join(".var/app/org.libretro.RetroArch/config/retroarch/cores"),
		]:
			if h_dir not in dirs:
				dirs.append(h_dir)
	for sys_dir: String in ["/usr/lib/libretro", "/usr/local/lib/libretro", "/usr/lib64/libretro"]:
		if sys_dir not in dirs:
			dirs.append(sys_dir)
	return dirs


static func retroarch_cfg_path() -> String:
	var home := OS.get_environment("HOME")
	if home.is_empty():
		return ""
	for candidate: String in [
		home.path_join(".config/retroarch/retroarch.cfg"),
		home.path_join(".var/app/org.libretro.RetroArch/config/retroarch/retroarch.cfg"),
	]:
		if FileAccess.file_exists(candidate):
			return candidate
	return home.path_join(".config/retroarch/retroarch.cfg")


static func preferred_writable_cores_dir() -> String:
	var cfg_dir := _read_retroarch_cfg_value("libretro_directory")
	if not cfg_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(cfg_dir)
		if DirAccess.dir_exists_absolute(cfg_dir):
			return cfg_dir
	var home := OS.get_environment("HOME")
	if not home.is_empty():
		var default_dir := home.path_join(".config/retroarch/cores")
		DirAccess.make_dir_recursive_absolute(default_dir)
		if DirAccess.dir_exists_absolute(default_dir):
			return default_dir
	return LinuxStore.ensure_cores_dir()


static func configured_bios_dir() -> String:
	return _read_retroarch_cfg_value("system_directory")


static func _read_retroarch_cfg_value(key: String) -> String:
	var cfg_path := retroarch_cfg_path()
	if cfg_path.is_empty() or not FileAccess.file_exists(cfg_path):
		return ""
	var text := FileAccess.get_file_as_string(cfg_path)
	return parse_cfg_value(text, key)


static func parse_cfg_value(cfg_text: String, key: String) -> String:
	var home := OS.get_environment("HOME")
	for raw_line: String in cfg_text.split("\n", false):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#") or "=" not in line:
			continue
		var parts := line.split("=", true, 1)
		if parts[0].strip_edges() == key:
			var val := parts[1].strip_edges()
			if val.length() >= 2 and val.begins_with("\"") and val.ends_with("\""):
				val = val.substr(1, val.length() - 2)
			if val == "default" or val.is_empty():
				return ""
			if val.begins_with("~/") and not home.is_empty():
				val = home.path_join(val.trim_prefix("~/"))
			return val
	return ""


static func record_session_end(stats: Dictionary, game_id: String, elapsed_s: int, ended_unix: int) -> Dictionary:
	var next := stats.duplicate(true)
	if game_id.is_empty() or elapsed_s < 1:
		return next
	var prev := LinuxStore.as_dict(next.get(game_id, {}))
	var plays := LinuxStore.as_int(prev.get("plays", 0))
	if elapsed_s >= 5:
		plays += 1
	next[game_id] = {
		"plays": plays,
		"playtime_s": LinuxStore.as_int(prev.get("playtime_s", 0)) + elapsed_s,
		"last_session_s": elapsed_s,
		"last_played_at": ended_unix,
	}
	return next


func find_core_so(core_base: String) -> String:
	var filename := core_base if core_base.ends_with(".so") else (core_base + "_libretro.so")
	for dir_path in core_search_dirs():
		if not DirAccess.dir_exists_absolute(dir_path):
			continue
		var candidate := dir_path.path_join(filename)
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


func installed_players(platform_id: String, catalog: LinuxCatalog) -> Array[Dictionary]:
	var players: Array[Dictionary] = []
	var seen_ids: Dictionary = {}
	var ra_bin := find_retroarch_binary()
	var def := catalog.platform_def(platform_id)
	var def_players: Variant = def.get("playerList", [])
	var regex := RegEx.create_from_string("\\.\\(\\?:([A-Za-z0-9|]+)\\)\\$?$")

	if not ra_bin.is_empty() and def_players is Array:
		var seen_cores: Dictionary = {}
		for p_var: Variant in def_players:
			if not (p_var is Dictionary):
				continue
			var p: Dictionary = p_var
			var args_str := str(p.get("amStartArguments", ""))
			if "-e LIBRETRO " not in args_str:
				continue
			var core_name := _extract_libretro_core(args_str)
			if core_name.is_empty() or seen_cores.has(core_name):
				continue
			var core_so := find_core_so(core_name)
			if core_so.is_empty():
				continue
			seen_cores[core_name] = true
			var player_id := "linux.ra.%s.%s" % [platform_id, core_name]
			if seen_ids.has(player_id):
				continue
			seen_ids[player_id] = true
			var exts: Array[String] = []
			var m := regex.search(str(p.get("acceptedFilenameRegex", "")))
			if m:
				for e: String in m.get_string(1).split("|", false):
					exts.append(e.to_lower())
			players.append({
				"id": player_id,
				"name": "%s - RetroArch (%s)" % [platform_id, core_name],
				"emulator_name": "RetroArch (%s)" % core_name,
				"extensions": exts,
				"kind": "retroarch",
				"binary": ra_bin,
				"core_so": core_so,
			})

	var standalone_list: Variant = STANDALONE_LINUX.get(platform_id, [])
	if standalone_list is Array:
		for s_var: Variant in standalone_list:
			if not (s_var is Dictionary):
				continue
			var s: Dictionary = s_var
			var exe := find_executable(LinuxStore.as_array(s.get("bins", [])))
			if exe.is_empty():
				continue
			var pid := str(s["id"])
			if seen_ids.has(pid):
				continue
			seen_ids[pid] = true
			players.append({
				"id": pid,
				"name": "%s - %s" % [platform_id, str(s["name"])],
				"emulator_name": str(s["name"]),
				"extensions": s.get("exts", []),
				"kind": "standalone",
				"binary": exe,
				"core_so": "",
			})

	return players


func resolve_player(platform_id: String, player_id: String, catalog: LinuxCatalog) -> Dictionary:
	for p in installed_players(platform_id, catalog):
		if str(p.get("id", "")) == player_id:
			return p
	return {}


## Returns the highest-ranked installed player ID for [param platform_id], or empty when none exist.
func pick_default_player(platform_id: String, catalog: LinuxCatalog, preferred_names: Array = []) -> String:
	var available := installed_players(platform_id, catalog)
	if available.is_empty():
		return ""
	for pref_var: Variant in preferred_names:
		var pref := str(pref_var).strip_edges().to_lower()
		if pref.is_empty():
			continue
		for p in available:
			var pid := str(p.get("id", "")).to_lower()
			if pid == pref or pid.ends_with("." + pref):
				return str(p["id"])
	return str(available[0]["id"])


func check_launch(platform_id: String, player_id: String, file_path: String, catalog: LinuxCatalog) -> Dictionary:
	if file_path.is_empty() or not FileAccess.file_exists(file_path):
		return {"ok": false, "code": AndroidServices.Result.GAME_MISSING, "detail": "File not found: %s" % file_path}
	if player_id.is_empty():
		return {"ok": false, "code": AndroidServices.Result.NO_PLAYER, "detail": "No emulator chosen."}
	var player := resolve_player(platform_id, player_id, catalog)
	if player.is_empty():
		return {"ok": false, "code": AndroidServices.Result.NOT_INSTALLED, "detail": "Emulator or core not installed: %s" % player_id}
	var exts := LinuxStore.as_array(player.get("extensions", []))
	var ext := file_path.get_extension().to_lower()
	if not exts.is_empty() and not (ext in exts):
		return {"ok": false, "code": AndroidServices.Result.UNSUPPORTED_FILE, "detail": "Unsupported extension .%s" % ext}
	return {"ok": true, "player": player}


func build_launch_args(player: Dictionary, file_path: String, bios_dir := "") -> PackedStringArray:
	if str(player.get("kind", "")) == "retroarch":
		var args := PackedStringArray()
		var clean_bios := bios_dir.strip_edges()
		if not clean_bios.is_empty() and DirAccess.dir_exists_absolute(clean_bios):
			var cfg_path := write_bios_append_config(clean_bios)
			if not cfg_path.is_empty():
				args.append("--appendconfig")
				args.append(cfg_path)
		args.append("-L")
		args.append(str(player["core_so"]))
		args.append(file_path)
		return args
	return PackedStringArray([file_path])


static func write_bios_append_config(bios_dir: String) -> String:
	var cfg_global := ProjectSettings.globalize_path("user://linux_retroarch_bios.cfg")
	DirAccess.make_dir_recursive_absolute(cfg_global.get_base_dir())
	var f := FileAccess.open(cfg_global, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string("system_directory = \"%s\"\n" % bios_dir.replace("\"", ""))
	f.close()
	return cfg_global


func start_game(platform_id: String, player_id: String, file_path: String, catalog: LinuxCatalog, bios_dir := "") -> Dictionary:
	var checked := check_launch(platform_id, player_id, file_path, catalog)
	if not LinuxStore.as_bool(checked.get("ok", false)):
		return checked
	var player: Dictionary = checked["player"]
	var binary := str(player["binary"])
	var args := build_launch_args(player, file_path, bios_dir)
	var pid := OS.create_process(binary, args, false)
	if pid <= 0:
		return {"ok": false, "code": AndroidServices.Result.ACTIVITY_NOT_FOUND, "detail": "Could not start %s" % binary}
	return {"ok": true, "pid": pid}


static func _extract_libretro_core(am_args: String) -> String:
	for line: String in am_args.split("\n", false):
		var trimmed := line.strip_edges()
		if trimmed.begins_with("-e LIBRETRO "):
			return trimmed.trim_prefix("-e LIBRETRO ").strip_edges()
	return ""

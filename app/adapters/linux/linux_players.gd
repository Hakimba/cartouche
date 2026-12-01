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
	var env_cores := OS.get_environment("LIBRETRO_CORES_DIR").strip_edges()
	if not env_cores.is_empty() and env_cores not in dirs:
		dirs.append(env_cores)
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


func build_launch_args(player: Dictionary, file_path: String) -> PackedStringArray:
	if str(player.get("kind", "")) == "retroarch":
		return PackedStringArray(["-L", str(player["core_so"]), file_path])
	return PackedStringArray([file_path])


func start_game(platform_id: String, player_id: String, file_path: String, catalog: LinuxCatalog) -> Dictionary:
	var checked := check_launch(platform_id, player_id, file_path, catalog)
	if not LinuxStore.as_bool(checked.get("ok", false)):
		return checked
	var player: Dictionary = checked["player"]
	var binary := str(player["binary"])
	var args := build_launch_args(player, file_path)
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

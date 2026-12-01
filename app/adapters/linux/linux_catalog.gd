# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCatalog
extends RefCounted
## Parses Cartouche's bundled Daijishō/Cartouche platform definitions, profiles, and console
## manifests for the Linux backend.

var platforms: Array[Dictionary] = []
var offered: Array[Dictionary] = []
var rejected: Array[String] = []
var definitions_by_id: Dictionary = {}
var profiles_by_id: Dictionary = {}
var curtains: Dictionary = {}
var supported_ids: PackedStringArray = PackedStringArray()
var coming_ids: PackedStringArray = PackedStringArray()


func load_catalog(
		definitions: Dictionary,
		profiles_text: String,
		_data_folders_text: String,
		curtains_text: String,
		supported: PackedStringArray,
		coming: PackedStringArray
) -> Dictionary:
	platforms.clear()
	offered.clear()
	rejected.clear()
	definitions_by_id.clear()
	supported_ids = supported
	coming_ids = coming

	var parsed_profiles: Variant = JSON.parse_string(profiles_text)
	profiles_by_id = parsed_profiles if parsed_profiles is Dictionary else {}
	var parsed_curtains: Variant = JSON.parse_string(curtains_text)
	curtains = parsed_curtains if parsed_curtains is Dictionary else {}

	var manifests_by_platform := _manifest_info_by_platform()
	var seen: Dictionary = {}

	var def_names := definitions.keys()
	def_names.sort()
	for file_name: Variant in def_names:
		var text := str(definitions[file_name])
		var parsed: Variant = JSON.parse_string(text)
		if not (parsed is Dictionary):
			rejected.append("%s: invalid JSON" % str(file_name))
			continue
		var root: Dictionary = parsed
		var plat_var: Variant = root.get("platform", null)
		if not (plat_var is Dictionary):
			rejected.append("%s: missing platform" % str(file_name))
			continue
		var plat: Dictionary = plat_var
		var pid := str(plat.get("uniqueId", ""))
		if pid.is_empty() or seen.has(pid):
			continue
		if not profiles_by_id.has(pid):
			rejected.append("%s: missing profile for %s" % [str(file_name), pid])
			continue
		seen[pid] = true
		definitions_by_id[pid] = root
		var profile: Dictionary = profiles_by_id[pid]
		var media := str(profile.get("media", "cartridge"))
		var medium_obj := LinuxStore.as_dict(profile.get("medium", {}))
		var medium := str(medium_obj.get("default", ""))
		var plat_name := str(plat.get("name", pid.to_upper()))
		platforms.append({
			"id": pid,
			"name": plat_name,
			"media": media,
			"medium": medium,
		})
		if pid in supported:
			var meta: Dictionary = manifests_by_platform.get(pid, {})
			offered.append({
				"id": pid,
				"model": str(meta.get("model", plat_name)),
				"maker": str(meta.get("maker", _infer_maker(pid, plat_name))),
				"coming": pid in coming,
			})

	offered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ma := str(a.get("maker", ""))
		var mb := str(b.get("maker", ""))
		if ma != mb:
			return ma.naturalnocasecmp_to(mb) < 0
		return str(a.get("model", "")).naturalnocasecmp_to(str(b.get("model", ""))) < 0
	)
	return {"platforms": platforms, "offered": offered, "rejected": rejected}


func has_platform(platform_id: String) -> bool:
	return definitions_by_id.has(platform_id)


func profile_of(platform_id: String) -> Dictionary:
	var v: Variant = profiles_by_id.get(platform_id, null)
	return v if v is Dictionary else {}


func platform_def(platform_id: String) -> Dictionary:
	var v: Variant = definitions_by_id.get(platform_id, null)
	return v if v is Dictionary else {}


func default_medium(platform_id: String, regions: PackedStringArray = PackedStringArray()) -> String:
	var profile := profile_of(platform_id)
	var medium_val: Variant = profile.get("medium", null)
	if medium_val is Dictionary:
		var m_dict: Dictionary = medium_val
		for reg: String in regions:
			if m_dict.has(reg):
				return str(m_dict[reg])
		return str(m_dict.get("default", ""))
	return ""


func extensions_of(platform_id: String) -> PackedStringArray:
	var out: Dictionary = {}
	var def := platform_def(platform_id)
	var players_var: Variant = def.get("playerList", [])
	var regex := RegEx.create_from_string("\\.\\(\\?:([A-Za-z0-9|]+)\\)\\$?$")
	if players_var is Array:
		for p_var: Variant in players_var:
			if not (p_var is Dictionary):
				continue
			var p: Dictionary = p_var
			var pat := str(p.get("acceptedFilenameRegex", ""))
			var m := regex.search(pat)
			if m:
				for ext: String in m.get_string(1).split("|", false):
					out[ext.to_lower()] = true
	var prof := profile_of(platform_id)
	var p_fixes := LinuxStore.as_dict(prof.get("players", {}))
	for fix_var: Variant in p_fixes.values():
		var fix_d := LinuxStore.as_dict(fix_var)
		for ext: Variant in LinuxStore.as_array(fix_d.get("extensions", [])):
			out[str(ext).to_lower()] = true
	var min_by_ext := LinuxStore.as_dict(prof.get("minimumBytesByExtension", {}))
	for ext_k: Variant in min_by_ext.keys():
		out[str(ext_k).to_lower()] = true
	return PackedStringArray(out.keys())


func _manifest_info_by_platform() -> Dictionary:
	var info: Dictionary = {}
	for m in ConsoleManifest.found():
		if not m.is_default:
			continue
		info[m.platform] = {
			"model": m.name,
			"maker": _infer_maker(m.platform, m.name),
		}
	return info


static func _infer_maker(pid: String, display_name: String) -> String:
	if pid in ["nes", "snes", "n64", "gc", "wii", "switch", "gb", "gbc", "gba", "nds", "3ds"]:
		return "Nintendo"
	if pid in ["psx", "ps2", "psp", "psvita"]:
		return "Sony"
	if pid in ["master", "genesis", "segacd", "saturn", "dreamcast", "gamegear"]:
		return "Sega"
	if pid in ["xbox", "xbox360"]:
		return "Microsoft"
	if "Atari" in display_name:
		return "Atari"
	return "Other"

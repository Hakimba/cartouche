# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCores
extends RefCounted
## Inspects RetroArch availability and downloads recommended x86_64 libretro cores via HTTP + ZIPReader.

const BUILDBOT_BASE := "https://buildbot.libretro.com/nightly/linux/x86_64/latest/"
const RECOMMENDED_CORES := [
	{"id": "nestopia", "label": "NES (Nestopia)"},
	{"id": "snes9x", "label": "SNES (Snes9x)"},
	{"id": "gambatte", "label": "GB / GBC (Gambatte)"},
	{"id": "mgba", "label": "GBA (mGBA)"},
	{"id": "mupen64plus_next", "label": "N64 (Mupen64Plus-Next)"},
	{"id": "genesis_plus_gx", "label": "Genesis / SMS (Genesis Plus GX)"},
	{"id": "swanstation", "label": "PlayStation (SwanStation)"},
	{"id": "melondsds", "label": "Nintendo DS (melonDS DS)"},
	{"id": "flycast", "label": "Dreamcast (Flycast)"},
]


static func recommended_status(players: LinuxPlayers) -> Dictionary:
	var ra_bin := players.find_retroarch_binary()
	var target_dir := LinuxPlayers.preferred_writable_cores_dir()
	var cores: Array[Dictionary] = []
	var missing := 0
	for item_var: Variant in RECOMMENDED_CORES:
		var item := LinuxStore.as_dict(item_var)
		var cid := str(item.get("id", ""))
		var found_path := players.find_core_so(cid)
		if found_path.is_empty():
			missing += 1
		cores.append({
			"id": cid,
			"label": str(item.get("label", cid)),
			"installed": not found_path.is_empty(),
			"path": found_path,
		})
	return {
		"retroarch_installed": not ra_bin.is_empty(),
		"retroarch_bin": ra_bin,
		"cores_dir": target_dir,
		"cores": cores,
		"missing_count": missing,
	}


static func extract_core_from_zip(zip_bytes: PackedByteArray, dest_so_path: String) -> bool:
	if zip_bytes.is_empty():
		return false
	var tmp_zip := dest_so_path + ".zip.tmp"
	DirAccess.make_dir_recursive_absolute(dest_so_path.get_base_dir())
	var f := FileAccess.open(tmp_zip, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(zip_bytes)
	f.close()

	var zr := ZIPReader.new()
	if zr.open(tmp_zip) != OK:
		DirAccess.remove_absolute(tmp_zip)
		return false
	var extracted := false
	for entry in zr.get_files():
		if entry.ends_with(".so"):
			var so_bytes := zr.read_file(entry)
			var tmp_so := dest_so_path + ".tmp"
			var out_f := FileAccess.open(tmp_so, FileAccess.WRITE)
			if out_f != null:
				out_f.store_buffer(so_bytes)
				out_f.close()
				DirAccess.rename_absolute(tmp_so, dest_so_path)
				extracted = FileAccess.file_exists(dest_so_path)
			break
	zr.close()
	DirAccess.remove_absolute(tmp_zip)
	return extracted


func download_recommended(players: LinuxPlayers, host: Node, on_progress: Callable = Callable()) -> Dictionary:
	var status := recommended_status(players)
	var target_dir := str(status["cores_dir"])
	if target_dir.is_empty():
		target_dir = LinuxStore.ensure_cores_dir()
	var cores: Array = LinuxStore.as_array(status.get("cores", []))
	var total := cores.size()
	var downloaded := 0
	var skipped := 0
	var failed: Array[String] = []

	for i in total:
		var item := LinuxStore.as_dict(cores[i])
		var cid := str(item.get("id", ""))
		if LinuxStore.as_bool(item.get("installed", false)):
			skipped += 1
			if on_progress.is_valid():
				on_progress.call(i + 1, total, cid, "already installed")
			continue
		if on_progress.is_valid():
			on_progress.call(i, total, cid, "downloading")
		var zip_url := "%s%s_libretro.so.zip" % [BUILDBOT_BASE, cid]
		var dest := target_dir.path_join("%s_libretro.so" % cid)
		var ok := await _fetch_and_extract(zip_url, dest, host)
		if ok:
			downloaded += 1
		else:
			failed.append(cid)
		if on_progress.is_valid():
			on_progress.call(i + 1, total, cid, "ok" if ok else "failed")

	return {
		"ok": failed.is_empty(),
		"cores_dir": target_dir,
		"downloaded": downloaded,
		"skipped": skipped,
		"failed": failed,
	}


func _fetch_and_extract(url: String, dest_so_path: String, host: Node) -> bool:
	var req := HTTPRequest.new()
	req.timeout = 25.0
	host.add_child(req)
	var err := req.request(url, ["User-Agent: Cartouche-Linux/0.2"])
	if err != OK:
		req.queue_free()
		return false
	var res: Array = await req.request_completed
	req.queue_free()
	var res_code := LinuxStore.as_int(res[0], -1)
	var http_code := LinuxStore.as_int(res[1], 0)
	var body: PackedByteArray = res[3]
	if res_code != HTTPRequest.RESULT_SUCCESS or http_code < 200 or http_code >= 300:
		return false
	return extract_core_from_zip(body, dest_so_path)

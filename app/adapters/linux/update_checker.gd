# SPDX-License-Identifier: GPL-3.0-or-later
class_name UpdateChecker
extends RefCounted
## Non-blocking boot-time launcher update checker against GitHub Releases.

const REPO_API := "https://api.github.com/repos/toenailClipperz789/cartouche/releases/latest"
const CURRENT_VERSION := "0.6.0"


static func is_newer(latest_tag: String, current_version: String = CURRENT_VERSION) -> bool:
	var a := _parse_semver(latest_tag)
	var b := _parse_semver(current_version)
	if a.is_empty() or b.is_empty():
		return false
	for i in 3:
		if a[i] != b[i]:
			return a[i] > b[i]
	return false


static func parse_release_payload(body: PackedByteArray, current_version: String = CURRENT_VERSION) -> Dictionary:
	if body.is_empty():
		return {"ok": false}
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Dictionary):
		return {"ok": false}
	var d: Dictionary = parsed
	var tag := str(d.get("tag_name", "")).strip_edges()
	var url := str(d.get("html_url", "")).strip_edges()
	if tag.is_empty():
		return {"ok": false}
	return {
		"ok": true,
		"latest": tag,
		"url": url,
		"update_available": is_newer(tag, current_version),
	}


func check_async(host: Node, on_done: Callable, current_version: String = CURRENT_VERSION) -> void:
	if host == null or OS.has_feature("headless"):
		return
	var req := HTTPRequest.new()
	req.timeout = 6.0
	host.add_child(req)
	var err := req.request(REPO_API, ["User-Agent: Cartouche-Launcher/0.2", "Accept: application/vnd.github+json"])
	if err != OK:
		req.queue_free()
		return
	var res: Array = await req.request_completed
	req.queue_free()
	if LinuxStore.as_int(res[0], -1) != HTTPRequest.RESULT_SUCCESS:
		return
	var http_code := LinuxStore.as_int(res[1], 0)
	if http_code < 200 or http_code >= 300:
		return
	var body: PackedByteArray = res[3]
	var info := parse_release_payload(body, current_version)
	if LinuxStore.as_bool(info.get("ok", false)) and on_done.is_valid():
		on_done.call(info)


static func _parse_semver(raw: String) -> Array[int]:
	var clean := raw.strip_edges().trim_prefix("v").trim_prefix("V")
	var dash := clean.find("-")
	if dash >= 0:
		clean = clean.left(dash)
	var parts := clean.split(".", false)
	if parts.size() < 2:
		return []
	var out: Array[int] = [0, 0, 0]
	for i in mini(3, parts.size()):
		if not parts[i].is_valid_int():
			return []
		out[i] = parts[i].to_int()
	return out

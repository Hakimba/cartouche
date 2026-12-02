# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxScreenScraper
extends RefCounted
## Optional ScreenScraper (`api2/mediaJeu.php`) artwork source using `res://data/screenscraper/*.tsv`.
## Disabled unless a key file (`--ss-key=PATH`, `CARTOUCHE_SS_KEY`, or `user://sskey.json`) exists.

const _TABLES := "res://data/screenscraper"
const _API := "https://api.screenscraper.fr/api2/mediaJeu.php"
const _SIZE := 1024
const _BACK_OFF_MS := 10_000
const _PACE_MS := 1200
const _NO_MEDIA := "NOMEDIA"
const _BAD_KEY := "identifiants développeur"
const _MAX_TEXT_LEN := 1024

const _REGION_CODES: Dictionary = {
	"North America": ["us", "ame"],
	"Europe": ["eu"],
	"Japan": ["jp"],
	"World": ["wor"],
	"France": ["fr", "eu"],
	"Germany": ["de", "eu"],
	"Spain": ["es", "eu"],
	"Italy": ["it", "eu"],
	"United Kingdom": ["uk", "eu"],
	"Australia": ["au", "eu"],
	"Brazil": ["br", "ame"],
	"Korea": ["kr"],
}
const _FALLBACK_CODES: Array[String] = ["us", "eu", "jp", "wor"]

var _key_path_override := ""
var _creds: Dictionary = {}
var _creds_path := "\n"
var _tables: Dictionary = {}
var _backoff_until := 0
var _closed_day := ""
var _refused := false
var _last_request := 0
var _no_media: Dictionary = {}


func set_key_path(path: String) -> void:
	_key_path_override = path


func key_path() -> String:
	if not _key_path_override.is_empty():
		return _key_path_override
	var arg := Diagnostics.argument("ss-key")
	if not arg.is_empty():
		return arg
	var env := OS.get_environment("CARTOUCHE_SS_KEY")
	if not env.is_empty():
		return env
	return ProjectSettings.globalize_path("user://sskey.json")


func enabled() -> bool:
	return not _credentials().is_empty()


func open() -> bool:
	if _refused:
		return false
	if not _closed_day.is_empty() and _closed_day >= Time.get_date_string_from_system(true):
		return false
	return enabled()


func admit() -> bool:
	return open() and Time.get_ticks_msec() >= _backoff_until


func pace_wait_ms() -> int:
	var gap := Time.get_ticks_msec() - _last_request
	return _PACE_MS - gap if _last_request != 0 and gap < _PACE_MS else 0


func note_request() -> void:
	_last_request = Time.get_ticks_msec()


func note_no_media(key: String) -> void:
	_no_media[key] = true


func is_no_media(key: String) -> bool:
	return _no_media.has(key)


static func texture_code(codes: Array, region: String, strict: bool) -> String:
	var wanted: Array = _REGION_CODES.get(region, [])
	for code: String in wanted:
		if codes.has(code):
			return code
	if strict:
		return ""
	for code: String in _FALLBACK_CODES:
		if codes.has(code):
			return code
	return str(codes[0]) if not codes.is_empty() else ""


func lookup(platform_id: String, titles: Array[String]) -> Dictionary:
	var table := _table(platform_id)
	for raw in titles:
		var k := LinuxScanner.normalize_lookup_key(raw)
		if not k.is_empty() and table.has(k):
			return table[k]
	return {}


func request_url(system_id: int, game_id: int, code: String) -> String:
	var c := _credentials()
	if c.is_empty() or system_id <= 0 or game_id <= 0 or code.is_empty():
		return ""
	var params: Array[String] = [
		"devid=" + str(c["devid"]).uri_encode(),
		"devpassword=" + str(c["devpassword"]).uri_encode(),
		"softname=" + str(c["softname"]).uri_encode(),
	]
	var ssid := str(c.get("ssid", "")).strip_edges()
	var sspw := str(c.get("sspassword", "")).strip_edges()
	if not ssid.is_empty() and not sspw.is_empty():
		params.append("ssid=" + ssid.uri_encode())
		params.append("sspassword=" + sspw.uri_encode())
	params.append("systemeid=" + str(system_id))
	params.append("jeuid=" + str(game_id))
	params.append("media=support-texture(" + code + ")")
	params.append("maxwidth=" + str(_SIZE))
	params.append("maxheight=" + str(_SIZE))
	return _API + "?" + "&".join(params)


func classify_response(res_code: int, http_code: int, body: PackedByteArray) -> String:
	if res_code != HTTPRequest.RESULT_SUCCESS:
		return "error"
	if http_code == 429:
		_backoff_until = Time.get_ticks_msec() + _BACK_OFF_MS
		return "throttled"
	if http_code == 430 or http_code == 431:
		_closed_day = Time.get_date_string_from_system(true)
		return "closed"
	if http_code in [401, 403, 426]:
		_refused = true
		return "refused"
	if http_code < 200 or http_code >= 300 or body.is_empty():
		return "error"
	if body.size() <= _MAX_TEXT_LEN and not _looks_like_image(body):
		var text := body.get_string_from_utf8()
		if text.contains(_NO_MEDIA):
			return "nomedia"
		if text.contains(_BAD_KEY):
			_refused = true
			return "refused"
		return "error"
	return "image"


static func _looks_like_image(data: PackedByteArray) -> bool:
	if data.size() >= 4 and data[0] == 0x89 and data[1] == 0x50 and data[2] == 0x4E and data[3] == 0x47:
		return true
	if data.size() >= 3 and data[0] == 0xFF and data[1] == 0xD8 and data[2] == 0xFF:
		return true
	return data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF"


func _credentials() -> Dictionary:
	var path := key_path()
	if path != _creds_path:
		_creds_path = path
		_creds = _load_key(path)
	return _creds


func _load_key(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return {}
	var c: Dictionary = parsed
	for req_key: String in ["devid", "devpassword", "softname"]:
		if str(c.get(req_key, "")).strip_edges().is_empty():
			return {}
	return c


func _table(platform_id: String) -> Dictionary:
	if _tables.has(platform_id):
		return _tables[platform_id]
	var found: Dictionary = {}
	var path := _TABLES.path_join(platform_id + ".tsv")
	if FileAccess.file_exists(path):
		var text := FileAccess.get_file_as_bytes(path).get_string_from_utf8()
		for raw_line: String in text.split("\n", false):
			var clean := raw_line.rstrip("\r")
			if clean.is_empty() or clean.begins_with("#"):
				continue
			var parts := clean.split("\t")
			if parts.size() < 3:
				continue
			var gid := parts[1].to_int()
			var codes: Array[String] = []
			for c: String in parts[2].split(" ", false):
				var t := c.strip_edges()
				if not t.is_empty():
					codes.append(t)
			if gid <= 0 or codes.is_empty():
				continue
			var row := {"game": gid, "codes": codes}
			var key := LinuxScanner.normalize_lookup_key(parts[0])
			if not key.is_empty() and not found.has(key):
				found[key] = row
	_tables[platform_id] = found
	return found

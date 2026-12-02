# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxFileServer
extends RefCounted
## Manages a local LAN file transfer server for ROMs and BIOS folders using `copyparty` when
## installed, or a branded Python3 fallback (`Cartouche Game Loader` in Dark or Pink theme).

const DEFAULT_PORT := 3923
const DEFAULT_TTL_S := 3600

var _pid := -1
var _port := DEFAULT_PORT
var _backend := ""


func is_running() -> bool:
	return _pid > 0 and OS.is_process_running(_pid)


func backend_name() -> String:
	return _backend


func start(roms_dirs: Array[String], bios_dir: String, include_roms: bool, include_bios: bool,
		theme_mode: String = "light", port: int = DEFAULT_PORT) -> Dictionary:
	stop()
	var mounts: Dictionary = {}
	if include_roms and not roms_dirs.is_empty():
		var primary_roms := roms_dirs[0].strip_edges()
		if not primary_roms.is_empty() and DirAccess.dir_exists_absolute(primary_roms):
			mounts["roms"] = primary_roms
	if include_bios and not bios_dir.strip_edges().is_empty() and DirAccess.dir_exists_absolute(bios_dir.strip_edges()):
		mounts["bios"] = bios_dir.strip_edges()
	if mounts.is_empty():
		return {"ok": false, "detail": "No valid ROMs or BIOS folder selected."}

	_port = port
	var cp_bin := _find_copyparty()
	if not cp_bin.is_empty():
		var css_path := _write_brand_css(theme_mode)
		var args: PackedStringArray = ["-p", str(_port), "--doctitle", "Cartouche Game Loader", "--css-browser", css_path]
		for mount_name: String in mounts.keys():
			args.append("-v")
			args.append("%s:/%s:rw" % [str(mounts[mount_name]), mount_name])
		_pid = OS.create_process(cp_bin, args)
		if _pid > 0:
			_backend = "copyparty"
			return {"ok": true, "url": transfer_url(_port), "backend": _backend, "pid": _pid}

	var py_script := _write_fallback_server_script()
	var payload := JSON.stringify({
		"port": _port,
		"theme": theme_mode,
		"mounts": mounts,
	})
	var cfg_path := ProjectSettings.globalize_path("user://cartouche_fileserver.json")
	var f := FileAccess.open(cfg_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "detail": "Could not write file server config."}
	f.store_string(payload)
	f.close()
	_pid = OS.create_process("python3", PackedStringArray([py_script, cfg_path]))
	if _pid <= 0:
		return {"ok": false, "detail": "Could not start file server process."}
	_backend = "python3"
	return {"ok": true, "url": transfer_url(_port), "backend": _backend, "pid": _pid}


func stop() -> void:
	if _pid > 0:
		if OS.is_process_running(_pid):
			OS.kill(_pid)
		_pid = -1
	_backend = ""


static func local_lan_ip() -> String:
	for addr in IP.get_local_addresses():
		if addr.contains(".") and not addr.begins_with("127.") and not addr.begins_with("169.254."):
			return addr
	return "127.0.0.1"


static func transfer_url(port: int = DEFAULT_PORT) -> String:
	return "http://%s:%d" % [local_lan_ip(), port]


static func format_countdown(seconds_left: int) -> String:
	var s := maxi(0, seconds_left)
	var hrs := floori(float(s) / 3600.0)
	var mins := floori(float(s % 3600) / 60.0)
	var secs := s % 60
	return "%02d:%02d:%02d" % [hrs, mins, secs]


static func build_brand_css(theme_mode: String) -> String:
	var is_pink := theme_mode == "pink"
	var is_dark := theme_mode == "dark"
	var bg := "#221019" if is_pink else ("#151311" if is_dark else "#fcfaf6")
	var fg := "#ffe6f0" if is_pink else ("#ede7de" if is_dark else "#24201b")
	var accent := "#e06399" if is_pink else ("#2f6fc6" if is_dark else "#a07850")
	return "body{background:%s;color:%s;font-family:sans-serif;} a{color:%s;} #hdr,.hdr{background:%s;border-bottom:2px solid %s;}" % [
		bg, fg, accent, bg, accent
	]


static func generate_qr_texture(url: String) -> Texture2D:
	if url.is_empty() or OS.has_feature("android"):
		return null
	var out_png := ProjectSettings.globalize_path("user://fileserver_qr.png")
	var code := OS.execute("qrencode", PackedStringArray(["-t", "PNG", "-s", "8", "-m", "2", "-o", out_png, url]))
	if code != 0 or not FileAccess.file_exists(out_png):
		return null
	var img := ImageReader._load_image(out_png)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


static func _find_copyparty() -> String:
	var out := []
	if OS.execute("which", PackedStringArray(["copyparty"]), out) == 0 and not out.is_empty():
		var found := str(out[0]).strip_edges()
		if not found.is_empty():
			return found
	return ""


static func _write_brand_css(theme_mode: String) -> String:
	var path := ProjectSettings.globalize_path("user://copyparty_brand.css")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(build_brand_css(theme_mode))
		f.close()
	return path


static func _write_fallback_server_script() -> String:
	var path := ProjectSettings.globalize_path("user://cartouche_fileserver.py")
	var script := """import email.parser, html, http.server, json, os, sys, urllib.parse
cfg = json.load(open(sys.argv[1]))
mounts = cfg["mounts"]
theme = cfg.get("theme", "light")
bg = "#221019" if theme == "pink" else ("#151311" if theme == "dark" else "#fcfaf6")
fg = "#ffe6f0" if theme == "pink" else ("#ede7de" if theme == "dark" else "#24201b")
ac = "#e06399" if theme == "pink" else ("#2f6fc6" if theme == "dark" else "#a07850")
class Handler(http.server.BaseHTTPRequestHandler):
    def _resolve(self):
        req_path = urllib.parse.unquote(self.path.split("?", 1)[0]).strip("/")
        parts = [p for p in req_path.split("/") if p and p != ".."]
        if not parts:
            return parts, None
        if parts[0] not in mounts:
            return parts, False
        root = os.path.realpath(mounts[parts[0]])
        target = os.path.realpath(os.path.join(root, *parts[1:]))
        if not target.startswith(root):
            return parts, False
        return parts, target
    def do_POST(self):
        parts, target = self._resolve()
        if not target or not os.path.isdir(target):
            self.send_error(403); return
        clen = int(self.headers.get("Content-Length", "0"))
        ctype = self.headers.get("Content-Type", "")
        raw = b"Content-Type: " + ctype.encode() + b"\\r\\n\\r\\n" + self.rfile.read(clen)
        msg = email.parser.BytesParser().parsebytes(raw)
        for part in msg.get_payload() or []:
            fn = part.get_filename()
            if fn:
                safe = os.path.basename(fn)
                with open(os.path.join(target, safe), "wb") as out:
                    out.write(part.get_payload(decode=True) or b"")
        self.send_response(303); self.send_header("Location", self.path); self.end_headers()
    def do_GET(self):
        parts, target = self._resolve()
        if target is False:
            self.send_error(403); return
        style = f"body{{background:{bg};color:{fg};font-family:sans-serif;padding:24px;}}a{{color:{ac};}}"
        body = f"<html><head><title>Cartouche Game Loader</title><style>{style}</style></head>"
        body += "<body><h1>Cartouche Game Loader</h1>"
        if target is None:
            body += "<p>Shared folders:</p><ul>"
            for k in mounts:
                body += f'<li><a href="/{urllib.parse.quote(k)}/">/{html.escape(k)}</a></li>'
            body += "</ul>"
        elif os.path.isdir(target):
            body += f"<h2>/{html.escape('/'.join(parts))}</h2>"
            body += "<form method='POST' enctype='multipart/form-data'>"
            body += "<input type='file' name='file' multiple><button type='submit'>Upload</button></form><ul>"
            for name in sorted(os.listdir(target)):
                href = "/" + "/".join([urllib.parse.quote(x) for x in parts + [name]])
                body += f'<li><a href="{href}">{html.escape(name)}</a></li>'
            body += "</ul>"
        elif os.path.isfile(target):
            self.send_response(200); self.end_headers()
            with open(target, "rb") as fh: self.wfile.write(fh.read())
            return
        body += "</body></html>"
        data = body.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args): pass
http.server.ThreadingHTTPServer(("0.0.0.0", int(cfg["port"])), Handler).serve_forever()
"""
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(script)
		f.close()
	return path

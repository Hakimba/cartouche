# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCompanion
extends RefCounted
## Connects to the Kotlin desktop companion process over JSON lines (`stdin`/`stdout`), answering
## the same methods and signals as the Android plugin.

signal answered(text: String)
signal art_changed(text: String)
signal art_progress(text: String)
signal label_variant_downloaded(text: String)
signal battery_changed(text: String)
signal server_downloads(text: String)
signal server_progress(text: String)
signal server_link_changed(text: String)
signal server_shelf_changed(text: String)
signal server_art(text: String)
signal server_arrivals_changed(text: String)
signal away_changed(text: String)

var _pipe: Dictionary = {}
var _stdio: FileAccess = null
var _reader := Thread.new()
var _running := false
var _next_sync_id := 0
var _sync_mutex := Mutex.new()
var _write_mutex := Mutex.new()
var _sync_results: Dictionary = {}
var _sync_errors: Dictionary = {}
var _sync_waiters: Dictionary = {}
var _pending_async_ids: Dictionary = {}
var _data_dir := ""
var _app_data_dir := ""


func _init(data_dir := "") -> void:
	_data_dir = data_dir
	_start()


func shutdown() -> void:
	_sync_mutex.lock()
	_running = false
	_sync_mutex.unlock()
	var pid: int = _pipe.get("pid", -1)
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	if _reader.is_started():
		_reader.wait_to_finish()
	_write_mutex.lock()
	if _stdio != null:
		_stdio.close()
		_stdio = null
	_write_mutex.unlock()
	_fail_all_pending()
	_pipe.clear()


func query(method: String, args: Array, nothing := "{}") -> String:
	if method == "loadCatalog" and not _app_data_dir.is_empty() and args.size() >= 7:
		var supported: PackedStringArray = args[5]
		var coming: PackedStringArray = args[6]
		return _sync("loadCatalogFromDisk", [Array(supported), Array(coming)], nothing)
	return _sync(method, args, nothing)


func request(request_id: int, method: String, args: Array = []) -> void:
	_async(request_id, method, args)


func _start() -> void:
	var jar := find_jar()
	if jar.is_empty():
		push_error("LinuxCompanion: cartouche-desktop.jar not found")
		return
	var java_bin := _find_java()
	var args := PackedStringArray(["-jar", jar])
	_app_data_dir = _find_app_data()
	if not _app_data_dir.is_empty():
		args.append("--app-data-dir=" + _app_data_dir)
	if not _data_dir.is_empty():
		args.append("--data-dir=" + _data_dir)
	_pipe = OS.execute_with_pipe(java_bin, args, true)
	if _pipe.is_empty():
		push_error("LinuxCompanion: failed to start companion process")
		return
	_stdio = _pipe["stdio"]
	_sync_mutex.lock()
	_running = true
	_sync_mutex.unlock()
	_reader.start(_read_loop)


func _read_loop() -> void:
	var pid: int = _pipe.get("pid", -1)
	var stdio := _stdio
	while stdio != null:
		_sync_mutex.lock()
		var active := _running
		_sync_mutex.unlock()
		if not active:
			break
		var line := stdio.get_line()
		if line.is_empty():
			if pid <= 0 or not OS.is_process_running(pid) or stdio.eof_reached():
				break
			continue
		var parsed: Variant = JSON.parse_string(line)
		if not (parsed is Dictionary):
			continue
		var msg: Dictionary = parsed
		if msg.has("sync_id"):
			var sid: int = msg["sync_id"]
			_sync_mutex.lock()
			if msg.has("error"):
				_sync_errors[sid] = str(msg["error"])
			else:
				_sync_results[sid] = str(msg.get("result", ""))
			var sem: Semaphore = _sync_waiters.get(sid)
			_sync_waiters.erase(sid)
			_sync_mutex.unlock()
			if sem != null:
				sem.post()
		elif msg.has("signal"):
			var sig := str(msg["signal"])
			var payload := str(msg.get("payload", "{}"))
			if sig == "answered":
				var ans: Variant = JSON.parse_string(payload)
				if ans is Dictionary:
					var ans_dict: Dictionary = ans
					if ans_dict.has("request_id"):
						var rid: int = ans_dict["request_id"]
						_sync_mutex.lock()
						_pending_async_ids.erase(rid)
						_sync_mutex.unlock()
			call_deferred("emit_signal", StringName(sig), payload)
	_fail_all_pending()


func _fail_all_pending() -> void:
	_sync_mutex.lock()
	_running = false
	var pending_sems: Array = _sync_waiters.values()
	_sync_waiters.clear()
	var orphaned_ids: Array = _pending_async_ids.keys()
	_pending_async_ids.clear()
	_sync_mutex.unlock()
	for sem: Semaphore in pending_sems:
		sem.post()
	for rid: int in orphaned_ids:
		_emit_unavailable(rid, "Linux companion exited before answering")


func _sync(method: String, args: Array, nothing: String) -> String:
	var sem := Semaphore.new()
	_sync_mutex.lock()
	if not _running or _stdio == null:
		_sync_mutex.unlock()
		push_error("LinuxCompanion: companion not running for %s" % method)
		return nothing
	_next_sync_id += 1
	var sid := _next_sync_id
	_sync_waiters[sid] = sem
	_sync_mutex.unlock()
	if not _write_json({"sync_id": sid, "method": method, "args": args}):
		_sync_mutex.lock()
		_sync_waiters.erase(sid)
		_sync_mutex.unlock()
		push_error("LinuxCompanion: failed to send %s" % method)
		return nothing
	sem.wait()
	_sync_mutex.lock()
	var has_error := _sync_errors.has(sid)
	var err_msg: String = _sync_errors.get(sid, "")
	var has_result := _sync_results.has(sid)
	var result: String = _sync_results.get(sid, nothing)
	_sync_errors.erase(sid)
	_sync_results.erase(sid)
	_sync_waiters.erase(sid)
	_sync_mutex.unlock()
	if has_error:
		push_error("LinuxCompanion: %s failed: %s" % [method, err_msg])
		return nothing
	if not has_result:
		push_error("LinuxCompanion: companion exited before answering %s" % method)
		return nothing
	return result


func _async(request_id: int, method: String, args: Array) -> void:
	_sync_mutex.lock()
	if not _running or _stdio == null:
		_sync_mutex.unlock()
		_emit_unavailable(request_id, "Linux companion not running")
		return
	_pending_async_ids[request_id] = true
	_sync_mutex.unlock()
	if not _write_json({"request_id": request_id, "method": method, "args": args}):
		_sync_mutex.lock()
		_pending_async_ids.erase(request_id)
		_sync_mutex.unlock()
		_emit_unavailable(request_id, "Linux companion pipe closed")


func _emit_unavailable(request_id: int, detail: String) -> void:
	call_deferred("emit_signal", &"answered", JSON.stringify({
		"request_id": request_id,
		"ok": false,
		"code": "unavailable",
		"detail": detail,
	}))


func _write_json(obj: Dictionary) -> bool:
	_write_mutex.lock()
	var ok := false
	if _stdio != null and _stdio.is_open():
		ok = _stdio.store_line(JSON.stringify(obj))
		if ok:
			_stdio.flush()
	_write_mutex.unlock()
	return ok


static func find_jar() -> String:
	var env_jar := OS.get_environment("CARTOUCHE_COMPANION_JAR").strip_edges()
	if not env_jar.is_empty() and FileAccess.file_exists(env_jar):
		return env_jar
	var exe_dir := OS.get_executable_path().get_base_dir()
	var candidates := [
		exe_dir.path_join("cartouche-desktop.jar"),
		exe_dir.path_join("../lib/cartouche-desktop.jar"),
		ProjectSettings.globalize_path("res://../build/cartouche-desktop.jar"),
		ProjectSettings.globalize_path("res://../kotlin/desktop/build/libs/cartouche-desktop.jar"),
	]
	for path: String in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


static func _find_java() -> String:
	var env_java := OS.get_environment("CARTOUCHE_JAVA").strip_edges()
	if not env_java.is_empty() and FileAccess.file_exists(env_java):
		return env_java
	var exe_dir := OS.get_executable_path().get_base_dir()
	var bundled := exe_dir.path_join("jre/bin/java")
	if FileAccess.file_exists(bundled):
		return bundled
	var j17 := "/usr/lib/jvm/java-17-openjdk/bin/java"
	if FileAccess.file_exists(j17):
		return j17
	return "java"


static func _find_app_data() -> String:
	var exe_dir := OS.get_executable_path().get_base_dir()
	var candidates := [
		exe_dir.path_join("../share/cartouche/data"),
		ProjectSettings.globalize_path("res://data"),
	]
	for path: String in candidates:
		if DirAccess.dir_exists_absolute(path):
			return path
	return ""

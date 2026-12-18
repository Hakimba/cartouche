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

const _DEFAULT_SYNC_TIMEOUT_MS := 10000
const _STDERR_LOG_LIMIT_BYTES := 1048576

var _pipe: Dictionary = {}
var _stdio: FileAccess = null
var _stderr: FileAccess = null
var _reader := Thread.new()
var _stderr_reader := Thread.new()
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
var _sync_timeout_ms := _DEFAULT_SYNC_TIMEOUT_MS


func _init(data_dir := "", sync_timeout_ms := _DEFAULT_SYNC_TIMEOUT_MS, command := PackedStringArray()) -> void:
	_data_dir = data_dir
	_sync_timeout_ms = maxi(1, sync_timeout_ms)
	if command.is_empty():
		_start()
	else:
		_start_process(command[0], command.slice(1))


func shutdown() -> void:
	_sync_mutex.lock()
	_running = false
	var pid: int = _pipe.get("pid", -1)
	_sync_mutex.unlock()
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	if _reader.is_started():
		_reader.wait_to_finish()
	if _stderr_reader.is_started():
		_stderr_reader.wait_to_finish()
	_write_mutex.lock()
	if _stdio != null:
		_stdio.close()
		_stdio = null
	if _stderr != null:
		_stderr.close()
		_stderr = null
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
	_start_process(java_bin, args)


func _start_process(executable: String, args: PackedStringArray) -> void:
	_pipe = OS.execute_with_pipe(executable, args, true)
	if _pipe.is_empty():
		push_error("LinuxCompanion: failed to start companion process (%s)" % executable)
		return
	_stdio = _pipe["stdio"]
	_stderr = _pipe.get("stderr")
	_sync_mutex.lock()
	_running = true
	_sync_mutex.unlock()
	_reader.start(_read_loop)
	if _stderr != null:
		_stderr_reader.start(_stderr_loop)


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


func _stderr_loop() -> void:
	var pid: int = _pipe.get("pid", -1)
	var stderr := _stderr
	var log_attempted := false
	var log_file: FileAccess = null
	var written := 0
	while stderr != null:
		var line := stderr.get_line()
		if line.is_empty():
			if pid <= 0 or not OS.is_process_running(pid) or stderr.eof_reached():
				break
			continue
		if not log_attempted:
			log_attempted = true
			log_file = _open_stderr_log()
		if log_file != null and written < _STDERR_LOG_LIMIT_BYTES:
			log_file.store_line(line)
			log_file.flush()
			written += line.length() + 1
	if log_file != null:
		log_file.close()


func _open_stderr_log() -> FileAccess:
	var dir := _resolved_data_dir()
	if dir.is_empty():
		return null
	DirAccess.make_dir_recursive_absolute(dir)
	return FileAccess.open(dir.path_join("companion.log"), FileAccess.WRITE)


func _resolved_data_dir() -> String:
	if not _data_dir.is_empty():
		return _data_dir
	var xdg_data := OS.get_environment("XDG_DATA_HOME").strip_edges()
	if not xdg_data.is_empty():
		return xdg_data.path_join("cartouche")
	var home := OS.get_environment("HOME").strip_edges()
	if not home.is_empty():
		return home.path_join(".local/share/cartouche")
	return OS.get_user_data_dir()


func _kill_process() -> void:
	_sync_mutex.lock()
	var pid: int = _pipe.get("pid", -1)
	_sync_mutex.unlock()
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)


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
	var signaled := _wait_with_deadline(sem, _sync_timeout_ms)
	_sync_mutex.lock()
	var has_error := _sync_errors.has(sid)
	var err_msg: String = _sync_errors.get(sid, "")
	var has_result := _sync_results.has(sid)
	var result: String = _sync_results.get(sid, nothing)
	_sync_errors.erase(sid)
	_sync_results.erase(sid)
	_sync_waiters.erase(sid)
	_sync_mutex.unlock()
	if not signaled and not has_result and not has_error:
		push_error("LinuxCompanion: %s timed out after %d ms" % [method, _sync_timeout_ms])
		_kill_process()
		_fail_all_pending()
		return nothing
	if has_error:
		push_error("LinuxCompanion: %s failed: %s" % [method, err_msg])
		return nothing
	if not has_result:
		push_error("LinuxCompanion: companion exited before answering %s" % method)
		return nothing
	return result


static func _wait_with_deadline(sem: Semaphore, timeout_ms: int) -> bool:
	if sem.try_wait():
		return true
	var start_ms := Time.get_ticks_msec()
	var deadline := start_ms + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if Time.get_ticks_msec() - start_ms < 2:
			OS.delay_usec(200)
		else:
			OS.delay_msec(1)
		if sem.try_wait():
			return true
	return sem.try_wait()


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

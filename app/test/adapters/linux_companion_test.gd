# SPDX-License-Identifier: GPL-3.0-or-later
class_name LinuxCompanionTest
extends GdUnitTestSuite
## Checks the Linux companion adapter, opt-in backend selection, battery chip hiding, and
## emulator exit return (`away_changed`).


func test_default_desktop_backend_is_demo_plugin() -> void:
	assert_bool(Android.is_available()).is_false()


func test_battery_chip_hides_when_no_battery_exists() -> void:
	var chip := BatteryChip.new()
	auto_free(chip)
	add_child(chip)
	chip.show_battery(AndroidServices.Battery.new({"no_battery": true, "plugged": false}))
	assert_bool(chip.visible).is_false()
	chip.show_battery(AndroidServices.Battery.new({"plugged": false}))
	assert_bool(chip.visible).is_true()
	chip.show_battery(AndroidServices.Battery.new({"level_percent": 75, "plugged": true}))
	assert_bool(chip.visible).is_true()


func test_inv_21_game_launch_returns_to_carousel_on_away_changed() -> void:
	var launch := GameLaunch.new()
	var blackout := ColorRect.new()
	blackout.material = ShaderMaterial.new()
	launch.blackout = blackout
	var fake_services := AndroidServices.new()
	launch.android = fake_services
	auto_free(fake_services)
	auto_free(blackout)
	auto_free(launch)
	add_child(fake_services)
	add_child(blackout)
	add_child(launch)

	launch._stage = GameLaunch.Stage.STARTING
	fake_services.away_changed.emit(true)
	assert_int(launch._stage).is_equal(GameLaunch.Stage.STARTING_LEFT)
	fake_services.away_changed.emit(false)
	assert_int(launch._stage).is_equal(GameLaunch.Stage.STARTING_BACK)
	assert_bool(AndroidWire.AwayChanged.new({"away": true}).away).is_true()
	assert_bool(AndroidWire.AwayChanged.new({"away": false}).away).is_false()


func test_linux_companion_uses_isolated_data_dir_and_answers_queries() -> void:
	var jar := ProjectSettings.globalize_path("res://../kotlin/desktop/build/libs/cartouche-desktop.jar")
	if not FileAccess.file_exists(jar):
		return
	var temp_dir := OS.get_temp_dir().path_join("cartouche-gdunit-companion-%d" % Time.get_ticks_msec())
	DirAccess.make_dir_recursive_absolute(temp_dir)
	var companion := LinuxCompanion.new(temp_dir)
	var battery_json := companion.query("battery", [])
	var parsed: Variant = JSON.parse_string(battery_json)
	assert_bool(parsed is Dictionary).is_true()
	var server_link: Variant = JSON.parse_string(companion.query("serverLink", []))
	assert_bool(server_link is Dictionary).is_true()
	var link_dict: Dictionary = server_link if server_link is Dictionary else {}
	assert_str(str(link_dict.get("state", ""))).is_equal("none")
	assert_str(companion.query("padMapping", ["03000000"], "")).is_equal("")
	companion.shutdown()
	DirAccess.remove_absolute(temp_dir)


func test_linux_companion_drains_large_stderr_without_blocking() -> void:
	var temp_dir := OS.get_temp_dir().path_join("cartouche-gdunit-stderr-%d" % Time.get_ticks_msec())
	DirAccess.make_dir_recursive_absolute(temp_dir)
	var script := (
		"i=0; while [ $i -lt 2500 ]; do "
		+ "printf 'STDERR_LINE_%04d_PADDING_0123456789abcdef0123456789abcdef\\n' $i >&2; "
		+ "i=$((i + 1)); done; "
		+ "read -r _line; printf '{\"sync_id\":1,\"result\":\"{\\\\\"ok\\\\\":true}\"}\\n'"
	)
	var companion := LinuxCompanion.new(temp_dir, 5000, PackedStringArray(["/bin/sh", "-c", script]))
	var reply := companion.query("ping", [], "FAILED")
	companion.shutdown()
	assert_str(reply).is_equal("{\"ok\":true}")
	var log_path := temp_dir.path_join("companion.log")
	assert_bool(FileAccess.file_exists(log_path)).is_true()
	var log_text := FileAccess.get_file_as_string(log_path)
	assert_bool(log_text.contains("STDERR_LINE_0000")).is_true()
	assert_bool(log_text.contains("STDERR_LINE_2499")).is_true()
	DirAccess.remove_absolute(log_path)
	DirAccess.remove_absolute(temp_dir)


func test_linux_companion_sync_timeout_fails_all_pending() -> void:
	var temp_dir := OS.get_temp_dir().path_join("cartouche-gdunit-timeout-%d" % Time.get_ticks_msec())
	DirAccess.make_dir_recursive_absolute(temp_dir)
	var companion := LinuxCompanion.new(temp_dir, 250, PackedStringArray(["/bin/sh", "-c", "sleep 30"]))
	var answers: Array[Dictionary] = []
	companion.answered.connect(func(text: String) -> void:
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			answers.append(parsed)
	)
	companion.request(77, "library", [])
	var started := Time.get_ticks_msec()
	var reply := companion.query("battery", [], "TIMED_OUT")
	var elapsed := Time.get_ticks_msec() - started
	await get_tree().process_frame
	await get_tree().process_frame
	companion.shutdown()
	assert_str(reply).is_equal("TIMED_OUT")
	assert_int(elapsed).is_less(3000)
	assert_int(answers.size()).is_equal(1)
	var ans: Dictionary = answers[0]
	var rid: int = ans.get("request_id", -1)
	var ok: bool = ans.get("ok", true)
	assert_int(rid).is_equal(77)
	assert_bool(ok).is_false()
	assert_str(str(ans.get("code", ""))).is_equal("unavailable")
	DirAccess.remove_absolute(temp_dir)

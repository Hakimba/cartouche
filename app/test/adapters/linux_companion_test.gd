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

# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## Tests for cross-platform Android/Linux parity in `AndroidServices`, `ForkStore`, and UI gating.

var _tmp_dir := ""


class _FakeAndroidSingleton:
	extends Node

	signal answered(text: String)
	signal art_changed(text: String)
	signal art_progress(text: String)
	signal label_variant_downloaded(text: String)
	signal battery_changed(text: String)
	signal emulator_exited(text: String)

	var saved_calls: Array[Array] = []
	var facts_by_id: Dictionary = {}
	var apps_payload: Dictionary = {"apps": [{"id": "org.retroarch", "name": "RetroArch", "package": "org.retroarch", "icon_path": ""}]}
	var launched_packages: Array[String] = []

	func loadCatalog(_d: Dictionary, _p: String, _df: String, _c: String, _s: PackedStringArray, _co: PackedStringArray) -> String:
		return JSON.stringify({"platforms": [], "offered": [], "rejected": []})

	func gameFacts(game_id: String) -> String:
		return JSON.stringify(facts_by_id.get(game_id, {}))

	func libraryFacts() -> String:
		return JSON.stringify(facts_by_id)

	func installedApps() -> String:
		return JSON.stringify(apps_payload)

	func launchApp(_req_id: int, pkg: String) -> String:
		launched_packages.append(pkg)
		return JSON.stringify({"ok": true})

	func saveSetting(_req_id: int, key: String, value: String) -> String:
		saved_calls.append([key, value])
		return JSON.stringify({"ok": true})


class _ParityAndroidServices:
	extends AndroidServices

	func is_fork_enabled() -> bool:
		return true


func before_test() -> void:
	_tmp_dir = ProjectSettings.globalize_path("user://test_android_parity_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_tmp_dir)
	for path: String in [ForkStore.STATE_FILE, ForkStore.PLAY_STATS_FILE, ForkStore.RA_IDS_FILE]:
		var abs_path := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)


func after_test() -> void:
	for path: String in [ForkStore.STATE_FILE, ForkStore.PLAY_STATS_FILE, ForkStore.RA_IDS_FILE]:
		var abs_path := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(abs_path):
			DirAccess.remove_absolute(abs_path)


func test_capability_flags_follow_platform_and_keep_desktop_test_mock_isolated() -> void:
	var desktop_svc := AndroidServices.new()
	desktop_svc._plugin = DesktopPlugin.new()
	assert_bool(desktop_svc.is_fork_enabled()).is_false()
	assert_bool(desktop_svc.supports_game_browser()).is_false()
	assert_bool(desktop_svc.supports_side_panel()).is_false()
	desktop_svc.free()

	var android_svc := _ParityAndroidServices.new()
	var fake := _FakeAndroidSingleton.new()
	android_svc._plugin = fake
	assert_bool(android_svc.is_fork_enabled()).is_true()
	assert_bool(android_svc.supports_game_browser()).is_true()
	assert_bool(android_svc.supports_side_panel()).is_true()
	assert_bool(android_svc.supports_hidden_shelves()).is_true()
	assert_bool(android_svc.supports_escape_menu()).is_true()
	assert_bool(android_svc.supports_retro_achievements()).is_true()
	assert_bool(android_svc.supports_cleanup()).is_true()
	assert_bool(android_svc.supports_root_scan()).is_true()
	assert_bool(android_svc.supports_apps_hub()).is_true()
	assert_bool(android_svc.supports_core_downloads()).is_false()
	assert_bool(android_svc.supports_bios_step()).is_false()
	assert_bool(android_svc.supports_file_server()).is_false()
	assert_bool(android_svc.supports_fullscreen_toggle()).is_false()
	fake.free()
	android_svc.free()


func test_android_hidden_shelves_play_stats_cleanup_and_apps_share_fork_store() -> void:
	var svc := _ParityAndroidServices.new()
	var fake := _FakeAndroidSingleton.new()
	svc._plugin = fake
	add_child(svc)
	add_child(fake)

	svc._cached_library = AndroidServices.Library.new({
		"shelves": [{"platform_id": "gb", "selected": 0, "game_indexes": [0, 1]}],
		"games": [
			{"id": "gb_1", "platform_id": "gb", "title": "Legend of Zelda, The (USA)", "medium": "gb_cart", "regions": ["USA"], "discs": 1},
			{"id": "gb_2", "platform_id": "gb", "title": "Twin Quest (USA)", "medium": "gb_cart", "regions": ["USA"], "discs": 1},
			{"id": "gb_3", "platform_id": "gb", "title": "Twin Quest (Rev 1)", "medium": "gb_cart", "regions": ["USA"], "discs": 1},
		],
	})
	fake.facts_by_id = {
		"gb_1": {"file_name": "Legend of Zelda, The (USA).gb", "file_path": "/ROMs/gb/Legend of Zelda, The (USA).gb", "size_bytes": 131072},
		"gb_2": {"file_name": "Twin Quest (USA).gb", "file_path": "/ROMs/gb/Twin Quest (USA).gb", "size_bytes": 32768},
		"gb_3": {"file_name": "Twin Quest (Rev 1).gb", "file_path": "/ROMs/gb/nested/Twin Quest (Rev 1).gb", "size_bytes": 32768},
	}

	var save_res := await svc.save_setting(&"hidden_shelves", JSON.stringify(["__hub:apps", "gb"]))
	assert_bool(save_res.ok).is_true()
	assert_array(fake.saved_calls).is_empty()
	assert_array(LinuxStore.as_array(svc.onboarding_state().get("hidden_shelves", []))).is_equal(["__hub:apps", "gb"])

	var region_res := await svc.save_setting(&"preferred_region", "Japan")
	assert_bool(region_res.ok).is_true()
	assert_array(fake.saved_calls).is_equal([["preferred_region", "Japan"]])

	svc._on_android_emulator_exited(JSON.stringify({"game_id": "gb_1", "elapsed_s": 42}))
	var stats := svc.play_stats()
	assert_int(LinuxStore.as_int(LinuxStore.as_dict(stats.get("gb_1", {})).get("plays", 0))).is_equal(1)
	assert_int(LinuxStore.as_int(LinuxStore.as_dict(stats.get("gb_1", {})).get("playtime_s", 0))).is_equal(42)

	var snap := svc.game_details_snapshot("gb_1")
	assert_bool(LinuxStore.as_bool(snap.get("ok", false))).is_true()
	assert_int(LinuxStore.as_int(snap.get("plays", 0))).is_equal(1)
	assert_str(str(snap.get("released", ""))).is_equal("1989")

	var report := svc.cleanup_report()
	assert_int(LinuxStore.as_array(report.get("name_candidates", [])).size()).is_greater_equal(1)
	assert_int(LinuxStore.as_array(report.get("duplicates", [])).size()).is_equal(1)

	var apps := svc.installed_apps()
	assert_int(apps.size()).is_equal(1)
	assert_str(str(apps[0].get("name", ""))).is_equal("RetroArch")
	var launched := await svc.launch_installed_app(apps[0])
	assert_bool(launched).is_true()
	assert_array(fake.launched_packages).is_equal(["org.retroarch"])


func test_settings_grid_ra_screen_scan_popup_and_hub_models() -> void:
	var svc := _ParityAndroidServices.new()
	var fake := _FakeAndroidSingleton.new()
	svc._plugin = fake
	add_child(svc)
	add_child(fake)

	var menu := preload("res://screens/settings_menu.tscn").instantiate() as SettingsMenu
	menu.android = svc
	menu.held = ScreenFlow.HeldSave.new(func() -> int: return 0)
	add_child(menu)
	menu._open(SettingsMenu.Shown.new(&"button_style", "North America", ""))
	assert_bool(menu._is_grid()).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"rom_folders")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"retro_achievements")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"pink_mode")).is_false()
	assert_float(menu._panel.size.x).is_greater(1000.0)
	assert_float(menu._panel.size.y).is_less_equal(760.0)
	var first_row := menu.row_of(&"button_style")
	var second_row := menu.row_of(&"graphics")
	assert_bool(first_row.get_node_or_null(first_row.focus_neighbor_right) == second_row).is_true()
	menu.queue_free()

	var ra := preload("res://screens/retro_achievements_screen.tscn").instantiate() as RetroAchievementsScreen
	ra.android = svc
	add_child(ra)
	ra.phase = Page.Phase.LIVE
	var st := ForkStore.load_state()
	st["ra_username"] = "TestPlayer"
	st["ra_api_key"] = "secret-key"
	ForkStore.save_state(st)
	ra._open(null)
	assert_str(RetroAchievementsScreen.RA_CONTROL_PANEL_URL).contains("retroachievements.org/controlpanel.php")
	assert_str(ra._user_input.text).is_equal("TestPlayer")
	ra._on_sign_out_pressed()
	assert_str(str(svc.onboarding_state().get("ra_username", ""))).is_empty()
	ra.queue_free()

	var popup := ScanPopup.new()
	add_child(popup)
	popup.show_scanning("Scanning snes (1/2)…")
	assert_bool(popup.visible).is_true()
	assert_str(popup._title_lbl.text).contains("Scanning")
	popup.hide_popup()
	assert_bool(popup.visible).is_false()
	popup.queue_free()

	var apps_hub := Carousel._hub_console_item("__hub:apps", "App Drawer", "Apps", RailTile.hub_gel("__hub:apps"))
	assert_bool(apps_hub != null and apps_hub.model.get_child_count() > 0).is_true()
	apps_hub.model.free()
	var recent_hub := Carousel._hub_console_item("__hub:recent", "Last Played", "Recent", RailTile.hub_gel("__hub:recent"))
	assert_bool(recent_hub != null and recent_hub.model.get_child_count() > 0).is_true()
	recent_hub.model.free()

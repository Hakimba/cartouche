# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## Tests for Cartouche's native Linux desktop backend (`LinuxPlugin`, `LinuxScanner`, `LinuxPlayers`, `LinuxArt`).

const _SIDE_PANEL_SCENE := preload("res://carousel/game_side_panel.tscn")

var _tmp_dir := ""
var _plugin: LinuxPlugin


func before_test() -> void:
	_tmp_dir = ProjectSettings.globalize_path("user://linux_plugin_test_tmp")
	DirAccess.make_dir_recursive_absolute(_tmp_dir)
	_plugin = auto_free(LinuxPlugin.new())
	add_child(_plugin)


func after_test() -> void:
	for f: String in [LinuxStore.LIBRARY_FILE, LinuxStore.SETTINGS_FILE, LinuxStore.ARRIVALS_FILE, LinuxStore.SELECTION_FILE]:
		var gp := ProjectSettings.globalize_path(f)
		if FileAccess.file_exists(gp):
			DirAccess.remove_absolute(gp)
	_remove_tree(_tmp_dir)


func test_catalog_loads_platforms_and_offered_consoles() -> void:
	var summary := _load_catalog(_plugin)
	assert_int(summary.platforms.size()).is_greater_equal(12)
	assert_int(summary.offered.size()).is_greater_equal(12)


func test_scanner_counts_identifies_and_browses_synthetic_roms() -> void:
	_load_catalog(_plugin)
	var nes_dir := _tmp_dir.path_join("nes")
	DirAccess.make_dir_recursive_absolute(nes_dir)
	var rom_a := nes_dir.path_join("Alpha Quest (USA).nes")
	var rom_b := nes_dir.path_join("Beta Quest (Europe).nes")
	_write_dummy_rom(rom_a, 16384)
	_write_dummy_rom(rom_b, 16384)

	var setup := {
		"folder_uri": nes_dir,
		"folder_depth": "top_level",
		"disc_grouping": "grouped",
		"player_id": "",
	}
	var preview := AndroidServices.PreviewAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.previewPlatform(1, "nes", setup))))
	assert_bool(preview.ok).is_true()
	assert_int(preview.report.games).is_equal(2)

	var answer := AndroidServices.LibraryAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(2, "nes", setup))))
	assert_bool(answer.ok).is_true()
	assert_int(answer.library.shelves.size()).is_equal(1)
	assert_int(answer.library.games.size()).is_equal(2)
	assert_str(answer.library.shelves[0].games[0].title).is_equal("Alpha Quest")
	assert_array(answer.library.shelves[0].games[0].regions).is_equal(PackedStringArray(["North America"]))

	var browse_beta := AndroidServices.Browse.new(LinuxStore.as_dict(JSON.parse_string(_plugin.browse("nes", "title", "beta"))))
	assert_int(browse_beta.count).is_equal(1)
	var marks := AndroidWire.Marks.new(LinuxStore.as_dict(JSON.parse_string(_plugin.titleMarks("nes", browse_beta.games[0], "beta"))))
	assert_int(marks.marks.size()).is_equal(1)
	assert_int(marks.marks[0].length).is_equal(4)


func test_check_launch_starts_nothing_and_rejects_missing_or_unknown() -> void:
	_load_catalog(_plugin)
	var missing := AndroidServices.Result.new(LinuxStore.as_dict(JSON.parse_string(
		_plugin.checkLaunch(1, {"game_id": "nes:missing", "disc": 0}))))
	assert_bool(missing.ok).is_false()
	assert_str(String(missing.code)).is_equal(String(AndroidServices.Result.UNKNOWN_GAME))


func test_remove_platform_removes_all_games_and_shelf() -> void:
	_load_catalog(_plugin)
	var gb_dir := _tmp_dir.path_join("gb")
	DirAccess.make_dir_recursive_absolute(gb_dir)
	_write_dummy_rom(gb_dir.path_join("Sample (World).gb"), 32768)
	var setup := {"folder_uri": gb_dir, "folder_depth": "top_level", "disc_grouping": "grouped", "player_id": ""}
	var added := AndroidServices.LibraryAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(1, "gb", setup))))
	assert_int(added.library.games.size()).is_equal(1)

	var removed := AndroidServices.LibraryAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.removePlatform(2, "gb"))))
	assert_bool(removed.ok).is_true()
	assert_array(removed.library.games).is_empty()
	assert_array(removed.library.shelves).is_empty()


func test_create_esde_folder_structure_creates_standard_dirs_and_counts_existing() -> void:
	var roms_root := _tmp_dir.path_join("esde_roms")
	var first := LinuxStore.as_dict(JSON.parse_string(_plugin.createEsdeFolders(1, roms_root)))
	assert_bool(LinuxStore.as_bool(first.get("ok", false))).is_true()
	assert_int(LinuxStore.as_int(first.get("created", 0))).is_greater_equal(18)
	assert_bool(DirAccess.dir_exists_absolute(roms_root.path_join("nes"))).is_true()
	assert_bool(DirAccess.dir_exists_absolute(roms_root.path_join("gb"))).is_true()
	assert_bool(DirAccess.dir_exists_absolute(roms_root.path_join("psx"))).is_true()

	var second := LinuxStore.as_dict(JSON.parse_string(_plugin.createEsdeFolders(2, roms_root)))
	assert_int(LinuxStore.as_int(second.get("created", -1))).is_equal(0)
	assert_int(LinuxStore.as_int(second.get("existing", 0))).is_greater_equal(18)


func test_one_sweep_root_scan_discovers_esde_nested_and_loose_roms() -> void:
	_load_catalog(_plugin)
	var roms_root := _tmp_dir.path_join("mega_roms")
	var nes_dir := roms_root.path_join("nes")
	var nested_gb_dir := roms_root.path_join("Handhelds/gameboy")
	var skip_cores := roms_root.path_join("cores")
	DirAccess.make_dir_recursive_absolute(nes_dir)
	DirAccess.make_dir_recursive_absolute(nested_gb_dir)
	DirAccess.make_dir_recursive_absolute(skip_cores)

	_write_dummy_rom(nes_dir.path_join("NES Hero (USA).nes"), 16384)
	_write_dummy_rom(nested_gb_dir.path_join("Pocket World (Europe).gb"), 32768)
	_write_dummy_rom(roms_root.path_join("Loose Advance (USA).gba"), 16384)
	_write_dummy_rom(skip_cores.path_join("ignored_core.nes"), 16384)

	var applied := LinuxStore.as_dict(JSON.parse_string(_plugin.applyRomRoots(1, PackedStringArray([roms_root]))))
	assert_bool(LinuxStore.as_bool(applied.get("ok", false))).is_true()
	assert_int(LinuxStore.as_int(applied.get("total_games", 0))).is_equal(3)

	var answer := AndroidServices.LibraryAnswer.new(applied)
	assert_int(answer.library.shelves.size()).is_equal(3)
	assert_int(answer.library.games.size()).is_equal(3)

	var roots := LinuxStore.as_dict(JSON.parse_string(_plugin.romRoots()))
	assert_array(LinuxStore.as_array(roots.get("roots", []))).contains_exactly([roms_root])


func test_scanner_deduplicates_cue_and_m3u_referenced_tracks() -> void:
	_load_catalog(_plugin)
	var roms_root := _tmp_dir.path_join("cd_roms")
	var psx_dir := roms_root.path_join("psx")
	DirAccess.make_dir_recursive_absolute(psx_dir)

	var track_bin := psx_dir.path_join("Space Racer (USA) (Track 1).bin")
	_write_dummy_rom(track_bin, 65536)
	var cue_file := FileAccess.open(psx_dir.path_join("Space Racer (USA).cue"), FileAccess.WRITE)
	cue_file.store_string("FILE \"Space Racer (USA) (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n")
	cue_file.close()

	_write_dummy_rom(psx_dir.path_join("Epic Quest (Disc 1).chd"), 65536)
	_write_dummy_rom(psx_dir.path_join("Epic Quest (Disc 2).chd"), 65536)
	var m3u := FileAccess.open(psx_dir.path_join("Epic Quest (USA).m3u"), FileAccess.WRITE)
	m3u.store_string("Epic Quest (Disc 1).chd\nEpic Quest (Disc 2).chd\n")
	m3u.close()

	var preview := LinuxStore.as_dict(JSON.parse_string(_plugin.previewRomRoots(1, PackedStringArray([roms_root]))))
	assert_int(LinuxStore.as_int(preview.get("total_games", 0))).is_equal(2)


func test_sidecar_art_is_detected_for_scanned_game() -> void:
	_load_catalog(_plugin)
	var gb_dir := _tmp_dir.path_join("sidecar_gb")
	DirAccess.make_dir_recursive_absolute(gb_dir)
	var rom_path := gb_dir.path_join("Moon Jump (USA).gb")
	_write_dummy_rom(rom_path, 32768)
	var sidecar := gb_dir.path_join("Moon Jump (USA).png")
	_write_dummy_rom(sidecar, 128)

	var setup := {"folder_uri": gb_dir, "folder_depth": "top_level", "disc_grouping": "grouped", "player_id": ""}
	var raw := LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(1, "gb", setup)))
	var art_list := LinuxStore.as_array(raw.get("art", []))
	assert_int(art_list.size()).is_equal(1)
	assert_str(str(LinuxStore.as_dict(art_list[0]).get("path", ""))).is_equal(sidecar)


func test_retroarch_cfg_parsing_session_playtime_and_onboarding_state() -> void:
	var cfg := "libretro_directory = \"~/custom/cores\"\nsystem_directory = \"/opt/bios\"\n"
	assert_str(LinuxPlayers.parse_cfg_value(cfg, "system_directory")).is_equal("/opt/bios")
	assert_str(LinuxPlayers.parse_cfg_value(cfg, "libretro_directory")).ends_with("custom/cores")

	var stats := LinuxPlayers.record_session_end({}, "gb:abc", 60, 1700000000)
	stats = LinuxPlayers.record_session_end(stats, "gb:abc", 3, 1700000100)
	var rec := LinuxStore.as_dict(stats.get("gb:abc", {}))
	assert_int(LinuxStore.as_int(rec.get("plays", 0))).is_equal(1)
	assert_int(LinuxStore.as_int(rec.get("playtime_s", 0))).is_equal(63)

	var bios_dir := _tmp_dir.path_join("bios")
	var bios_res := LinuxStore.as_dict(JSON.parse_string(_plugin.createBiosFolder(1, bios_dir)))
	assert_bool(LinuxStore.as_bool(bios_res.get("ok", false))).is_true()
	assert_bool(DirAccess.dir_exists_absolute(bios_dir)).is_true()


func test_ra_profile_parser_and_core_zip_extractor() -> void:
	var ok_body := JSON.stringify({"User": "toenailClipperz789", "TotalPoints": 1200, "Rank": 42}).to_utf8_buffer()
	var parsed_ok := LinuxRa.parse_user_profile_response(HTTPRequest.RESULT_SUCCESS, 200, ok_body, "toenailClipperz789")
	assert_bool(LinuxStore.as_bool(parsed_ok.get("ok", false))).is_true()
	assert_str(str(parsed_ok.get("user", ""))).is_equal("toenailClipperz789")
	assert_int(LinuxStore.as_int(parsed_ok.get("points", 0))).is_equal(1200)

	var bad_key := LinuxRa.parse_user_profile_response(HTTPRequest.RESULT_SUCCESS, 401, PackedByteArray(), "toenailClipperz789")
	assert_bool(LinuxStore.as_bool(bad_key.get("ok", true))).is_false()

	var zp := _tmp_dir.path_join("core_test.zip")
	var packer := ZIPPacker.new()
	assert_int(packer.open(zp)).is_equal(OK)
	packer.start_file("dummy_libretro.so")
	packer.write_file("ELF_CORE_TEST".to_utf8_buffer())
	packer.close_file()
	packer.close()

	var dest_so := _tmp_dir.path_join("cores_out/dummy_libretro.so")
	assert_bool(LinuxCores.extract_core_from_zip(FileAccess.get_file_as_bytes(zp), dest_so)).is_true()
	assert_str(FileAccess.get_file_as_string(dest_so)).is_equal("ELF_CORE_TEST")


func test_scanner_ra_hash_nes_header_strip_and_downloaded_media_art() -> void:
	var raw_nes := PackedByteArray([1, 2, 3, 4])
	var expected := LinuxScanner.compute_hashes_from_bytes(raw_nes, "nes", "nes")
	var ines_hdr := PackedByteArray([0x4E, 0x45, 0x53, 0x1A, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	var with_hdr := LinuxScanner.compute_hashes_from_bytes(ines_hdr + raw_nes, "nes", "nes")
	assert_str(str(with_hdr["ra_hash"])).is_equal(str(expected["ra_hash"]))

	_load_catalog(_plugin)
	var roms_root := _tmp_dir.path_join("media_roms")
	var gb_dir := roms_root.path_join("gb")
	var esde_cov := roms_root.path_join("downloaded_media/gb/covers")
	DirAccess.make_dir_recursive_absolute(gb_dir)
	DirAccess.make_dir_recursive_absolute(esde_cov)
	_write_dummy_rom(gb_dir.path_join("Star Hop (USA).gb"), 32768)
	var cover := esde_cov.path_join("Star Hop (USA).png")
	_write_dummy_rom(cover, 128)

	var applied := LinuxStore.as_dict(JSON.parse_string(_plugin.applyRomRoots(1, PackedStringArray([roms_root]))))
	var art_list := LinuxStore.as_array(applied.get("art", []))
	assert_int(art_list.size()).is_equal(1)
	assert_str(str(LinuxStore.as_dict(art_list[0]).get("path", ""))).is_equal(cover)


func test_collect_root_batches_sorts_chronologically_oldest_console_first() -> void:
	var catalog := LinuxCatalog.new()
	catalog.load_catalog(
		AndroidServices.platform_definitions(),
		FileAccess.get_file_as_string("res://data/platforms/profiles.json"),
		FileAccess.get_file_as_string("res://data/scan/data_folders.json"),
		FileAccess.get_file_as_string("res://data/launch/curtains.json"),
		PackedStringArray(Appearance.defaults(ConsoleManifest.found()).keys()),
		PackedStringArray()
	)
	var players := LinuxPlayers.new()
	var scanner := LinuxScanner.new()
	var roms_root := _tmp_dir.path_join("chrono_roms")
	for pid: String in ["gba", "gb", "nes", "psx"]:
		DirAccess.make_dir_recursive_absolute(roms_root.path_join(pid))
	_write_dummy_rom(roms_root.path_join("gba/NewGame (USA).gba"), 16384)
	_write_dummy_rom(roms_root.path_join("gb/MidGame (USA).gb"), 32768)
	_write_dummy_rom(roms_root.path_join("nes/OldGame (USA).nes"), 16384)
	_write_dummy_rom(roms_root.path_join("psx/DiscGame (USA).chd"), 16384)

	var batches := scanner.collect_root_batches([roms_root], catalog, {})
	var order: Array[String] = []
	for b in batches:
		order.append(str(b["platform_id"]))
	assert_array(order).contains_exactly(["nes", "gb", "psx", "gba"])

	var first := scanner.scan_root_batch(batches[0], catalog, players, {})
	var lib := LinuxStore.as_dict(first["library"])
	assert_int(LinuxStore.as_array(lib.get("shelves", [])).size()).is_equal(1)
	assert_str(str(LinuxStore.as_dict(lib["shelves"][0]).get("platform_id", ""))).is_equal("nes")


func test_retroarch_launch_args_append_bios_config_and_fullscreen_state() -> void:
	var bios_dir := _tmp_dir.path_join("ra_bios")
	DirAccess.make_dir_recursive_absolute(bios_dir)
	var player := {"kind": "retroarch", "core_so": "/tmp/fake_libretro.so"}
	var args_plain := players_build_args_helper(player, "/tmp/game.gb", "")
	assert_array(Array(args_plain)).contains_exactly(["-L", "/tmp/fake_libretro.so", "/tmp/game.gb"])

	var args_bios := players_build_args_helper(player, "/tmp/game.gb", bios_dir)
	assert_int(args_bios.size()).is_equal(5)
	assert_str(args_bios[0]).is_equal("--appendconfig")
	assert_str(FileAccess.get_file_as_string(args_bios[1])).contains(bios_dir)

	_plugin.saveSetting(1, "window_fullscreen", "true")
	var st := LinuxStore.as_dict(JSON.parse_string(_plugin.onboardingState()))
	assert_bool(LinuxStore.as_bool(st.get("window_fullscreen", false))).is_true()


static func players_build_args_helper(player: Dictionary, rom: String, bios_dir: String) -> PackedStringArray:
	var p := LinuxPlayers.new()
	return p.build_launch_args(player, rom, bios_dir)


func test_ra_lookup_matches_hash_and_normalized_title() -> void:
	var lookup := LinuxRa.build_ra_lookup([
		{
			"ID": 1446,
			"Title": "Super Mario World",
			"Hashes": ["deadbeef1234"],
			"NumAchievements": 96,
		},
		{
			"ID": 2201,
			"Title": "Chrono Trigger (USA)",
			"Hashes": ["cafe5678"],
			"NumAchievements": 62,
		},
	])
	var by_hash := LinuxRa.match_game_to_lookup(
		{"ra_hash": "DEADBEEF1234", "title": "Other Title"}, lookup
	)
	assert_int(LinuxStore.as_int(by_hash.get("ra_game_id", 0))).is_equal(1446)

	var by_title := LinuxRa.match_game_to_lookup(
		{"ra_hash": "unknown", "title": "Chrono Trigger [Rev A]"}, lookup
	)
	assert_int(LinuxStore.as_int(by_title.get("ra_game_id", 0))).is_equal(2201)

	var missed := LinuxRa.match_game_to_lookup({"ra_hash": "0000", "title": "Nope"}, lookup)
	assert_dict(missed).is_empty()


func test_duplicate_grading_prefers_esde_folder_and_direct_file() -> void:
	var gen_good := _tmp_dir.path_join("genesis/Barney.md")
	var gen_alias := _tmp_dir.path_join("megadrive/Barney.md")
	var gc_good := _tmp_dir.path_join("gc/Tony Hawk.ciso")
	var gc_nested := _tmp_dir.path_join("gc/Tony Hawk/Tony Hawk.ciso")
	DirAccess.make_dir_recursive_absolute(gen_good.get_base_dir())
	DirAccess.make_dir_recursive_absolute(gen_alias.get_base_dir())
	DirAccess.make_dir_recursive_absolute(gc_good.get_base_dir())
	DirAccess.make_dir_recursive_absolute(gc_nested.get_base_dir())
	for path: String in [gen_good, gen_alias, gc_good, gc_nested]:
		_write_dummy_rom(path, 1024)

	var lib := {
		"games": [
			{"id": "g_alias", "platform_id": "genesis", "title": "Barney's Hide & Seek Game", "file_paths": [gen_alias]},
			{"id": "g_good", "platform_id": "genesis", "title": "Barney's Hide & Seek Game", "file_paths": [gen_good]},
			{"id": "gc_nested", "platform_id": "gc", "title": "Tony Hawk's Pro Skater 3", "file_paths": [gc_nested]},
			{"id": "gc_good", "platform_id": "gc", "title": "Tony Hawk's Pro Skater 3", "file_paths": [gc_good]},
		],
	}
	var groups := LinuxCleanup.find_duplicates(lib)
	assert_int(groups.size()).is_equal(2)

	var gc_entries := LinuxStore.as_array(groups[0]["entries"])
	assert_str(str(gc_entries[0]["game_id"])).is_equal("gc_good")
	assert_bool(LinuxStore.as_bool(gc_entries[0]["auto_delete"])).is_false()
	assert_str(str(gc_entries[1]["game_id"])).is_equal("gc_nested")
	assert_bool(LinuxStore.as_bool(gc_entries[1]["auto_delete"])).is_true()

	var gen_entries := LinuxStore.as_array(groups[1]["entries"])
	assert_str(str(gen_entries[0]["game_id"])).is_equal("g_good")
	assert_bool(LinuxStore.as_bool(gen_entries[0]["auto_delete"])).is_false()
	assert_str(str(gen_entries[1]["game_id"])).is_equal("g_alias")
	assert_bool(LinuxStore.as_bool(gen_entries[1]["auto_delete"])).is_true()


func test_delete_games_batch_removes_marked_roms() -> void:
	_load_catalog(_plugin)
	var roms_root := _tmp_dir.path_join("batch_roms")
	var gen_good := roms_root.path_join("genesis/Barney Hide (USA).md")
	var gen_sub := roms_root.path_join("genesis/Barney Hide/Barney Hide (USA).md")
	DirAccess.make_dir_recursive_absolute(gen_sub.get_base_dir())
	_write_dummy_rom(gen_good, 65536)
	_write_dummy_rom(gen_sub, 65536)

	_plugin.applyRomRoots(1, PackedStringArray([roms_root]))
	var report := LinuxStore.as_dict(JSON.parse_string(_plugin.cleanupReport()))
	var dups := LinuxStore.as_array(report.get("duplicates", []))
	assert_int(dups.size()).is_equal(1)

	var marked := PackedStringArray()
	var kept_path := ""
	var first_grp := LinuxStore.as_dict(dups[0])
	for e_var: Variant in LinuxStore.as_array(first_grp.get("entries", [])):
		var e := LinuxStore.as_dict(e_var)
		if LinuxStore.as_bool(e.get("auto_delete", false)):
			marked.append(str(e.get("game_id", "")))
		else:
			kept_path = str(e.get("file_path", ""))
	assert_int(marked.size()).is_equal(1)
	assert_str(kept_path).is_equal(gen_good)

	var batch_res := LinuxStore.as_dict(JSON.parse_string(_plugin.deleteGamesBatch(2, marked)))
	assert_bool(LinuxStore.as_bool(batch_res.get("ok", false))).is_true()
	assert_bool(FileAccess.file_exists(gen_good)).is_true()
	assert_bool(FileAccess.file_exists(gen_sub)).is_false()


func test_settings_rows_and_rail_hubs() -> void:
	assert_bool(SettingsMenu.ROWS.has(&"file_server")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"hidden_shelves")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"duplicate_finder")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"name_cleaner")).is_true()
	assert_bool(SettingsMenu.ROWS.has(&"pink_mode")).is_false()
	assert_bool(RailTile.is_hub("__hub:recent")).is_true()
	assert_bool(RailTile.is_hub("__hub:pc")).is_true()
	assert_bool(RailTile.is_hub("__hub:apps")).is_true()
	assert_bool(RailTile.is_hub("gc")).is_false()

	var panel := _SIDE_PANEL_SCENE.instantiate() as GameSidePanel
	add_child(panel)
	var container := panel.get_node("%Panel") as Control
	assert_float(container.anchor_left).is_equal_approx(0.52, 0.001)
	assert_float(container.anchor_right).is_equal_approx(1.0, 0.001)
	panel.show_animated()
	assert_bool(panel.visible).is_true()
	panel.hide_cleanly()
	assert_bool(panel.visible).is_false()
	panel.queue_free()


func test_game_browser_acquires_focus_and_art_absent_persists() -> void:
	var browser := preload("res://screens/game_browser_screen.tscn").instantiate() as GameBrowserScreen
	add_child(browser)
	var lib := AndroidServices.Library.new({
		"shelves": [{
			"platform_id": "gb",
			"selected": 0,
			"game_indexes": [0, 1],
		}],
		"games": [
			{"id": "gb_1", "platform_id": "gb", "title": "Alpha", "medium": "gb_cart", "regions": ["USA"], "discs": 1},
			{"id": "gb_2", "platform_id": "gb", "title": "Beta", "medium": "gb_cart", "regions": ["USA"], "discs": 1},
		],
	})
	browser.phase = Page.Phase.LIVE
	browser._open({"mode": "grid", "library": lib, "platform_id": "gb", "platforms": {}})
	var focused := browser.get_viewport().gui_get_focus_owner()
	assert_bool(focused != null and browser.is_ancestor_of(focused)).is_true()
	assert_int(browser._items.size()).is_equal(2)
	assert_int(browser._selected).is_equal(0)
	var right_ev := InputEventKey.new()
	right_ev.keycode = KEY_RIGHT
	right_ev.pressed = true
	browser._input(right_ev)
	assert_int(browser._selected).is_equal(1)
	var pred := browser.predict_slot_screen_pos({"mode": "grid", "library": lib, "platform_id": "gb"}, "gb_2")
	assert_bool(LinuxStore.as_bool(pred.get("ok", false))).is_true()
	assert_bool(pred.get("screen_pos") is Vector2).is_true()
	browser.queue_free()

	var absent_path := ProjectSettings.globalize_path(LinuxStore.ART_ABSENT_FILE)
	DirAccess.remove_absolute(absent_path)
	var art_a := LinuxArt.new()
	art_a._ensure_absent_loaded()
	art_a._absent_ids["gb_miss"] = "Missing Title"
	art_a._absent_dirty = true
	art_a._flush_absent()

	var art_b := LinuxArt.new()
	art_b._ensure_absent_loaded()
	assert_bool(art_b._is_known_absent("gb_miss", "Missing Title")).is_true()
	assert_bool(art_b._is_known_absent("gb_miss", "Renamed Title")).is_false()
	DirAccess.remove_absolute(absent_path)


func test_ra_parse_game_info_and_progress() -> void:
	var payload := {
		"ID": 1446,
		"Title": "Super Mario World",
		"Released": "1990-11-21",
		"Developer": "Nintendo EAD",
		"Publisher": "Nintendo",
		"Genre": "Platformer",
		"NumAchievements": 4,
		"HighestAwardKind": "beaten-softcore",
		"UserCompletion": "50.00%",
		"Achievements": {
			"10": {
				"ID": 10,
				"Title": "Yoshi's Island",
				"Description": "Clear world 1",
				"Points": 5,
				"DisplayOrder": 1,
				"DateEarned": "2026-10-01 12:00:00",
			},
			"11": {
				"ID": 11,
				"Title": "Top Secret",
				"Description": "Find secret area",
				"Points": 10,
				"DisplayOrder": 2,
				"DateEarnedHardcore": "2026-11-15 18:30:00",
			},
			"12": {
				"ID": 12,
				"Title": "Tubular",
				"Description": "Clear Tubular",
				"Points": 25,
				"DisplayOrder": 4,
				"type": "progression",
			},
			"13": {
				"ID": 13,
				"Title": "Castle Boss",
				"Description": "Defeat Iggy",
				"Points": 10,
				"DisplayOrder": 3,
				"type": null,
			},
		},
	}
	var parsed := LinuxRa.parse_game_info_and_progress(payload)
	assert_str(str(parsed.get("released", ""))).is_equal("1990-11-21")
	assert_str(str(parsed.get("developer", ""))).is_equal("Nintendo EAD")
	assert_str(str(parsed.get("genre", ""))).is_equal("Platformer")
	assert_int(LinuxStore.as_int(parsed.get("num_awarded", 0))).is_equal(2)
	assert_int(LinuxStore.as_int(parsed.get("num_awarded_hardcore", 0))).is_equal(1)
	assert_int(LinuxStore.as_int(parsed.get("points_earned", 0))).is_equal(15)
	assert_int(LinuxStore.as_int(parsed.get("points_total", 0))).is_equal(50)
	assert_str(str(parsed.get("highest_award_kind", ""))).is_equal("beaten-softcore")

	var recent := LinuxStore.as_dict(parsed.get("recent_achievement", {}))
	assert_str(str(recent.get("id", ""))).is_equal("11")
	assert_str(str(recent.get("title", ""))).is_equal("Top Secret")
	assert_bool(LinuxStore.as_bool(recent.get("hardcore", false))).is_true()

	var locked := LinuxStore.as_array(parsed.get("locked_achievements", []))
	assert_int(locked.size()).is_equal(2)
	assert_str(str(LinuxStore.as_dict(locked[0]).get("id", ""))).is_equal("13")
	assert_str(str(LinuxStore.as_dict(locked[0]).get("type", ""))).is_equal("")
	assert_str(str(LinuxStore.as_dict(locked[1]).get("id", ""))).is_equal("12")
	assert_str(str(LinuxStore.as_dict(locked[1]).get("type", ""))).is_equal("progression")


func test_side_panel_keeps_studio_title_transparent_and_omits_null_achievement_type() -> void:
	var panel: GameSidePanel = auto_free(_SIDE_PANEL_SCENE.instantiate())
	add_child(panel)
	var game := AndroidServices.Game.new({"id": "gb:test", "platform_id": "gb", "title": "Frogger"})
	panel.show_snapshot(game, {
		"game_id": "gb:test",
		"title": "Frogger",
		"released": "1998",
		"plays": 0,
		"playtime_s": 0,
		"ra": {
			"ok": true,
			"num_achievements": 1,
			"num_awarded": 0,
			"points_earned": 0,
			"points_total": 5,
			"highest_award_kind": null,
			"recent_achievement": {},
			"locked_achievements": [{
				"id": "1",
				"title": "Getting Your Feet Wet",
				"description": "Earn 1,000 points",
				"points": 1,
				"type": null,
			}],
		},
	})
	var title_lbl: Label = panel.get_node("%GameTitle")
	assert_bool(title_lbl.get_theme_color(&"font_color").a < 0.01).is_true()
	var locked_list: VBoxContainer = panel.get_node("%LockedList")
	var row_title: Label = locked_list.get_child(locked_list.get_child_count() - 1).get_child(0)
	assert_str(row_title.text).is_equal("• Getting Your Feet Wet (1 pts)")


func test_side_panel_formatters_and_game_details_snapshot() -> void:
	assert_str(GameSidePanel.format_duration(0)).is_equal("0m")
	assert_str(GameSidePanel.format_duration(45)).is_equal("45s")
	assert_str(GameSidePanel.format_duration(300)).is_equal("5m")
	assert_str(GameSidePanel.format_duration(3660)).is_equal("1h 1m")
	assert_str(GameSidePanel.format_duration(7200)).is_equal("2h")

	assert_str(GameSidePanel.format_last_played(0, 10000)).is_equal("Never")
	assert_str(GameSidePanel.format_last_played(9970, 10000)).is_equal("Just now")
	assert_str(GameSidePanel.format_last_played(9400, 10000)).is_equal("10m ago")
	assert_str(GameSidePanel.format_last_played(2800, 10000)).is_equal("2h ago")
	assert_str(GameSidePanel.format_ra_date("1991-06-23 00:00:00")).is_equal("1991-06-23")

	_load_catalog(_plugin)
	var nes_dir := _tmp_dir.path_join("nes_details")
	DirAccess.make_dir_recursive_absolute(nes_dir)
	_write_dummy_rom(nes_dir.path_join("Demo Quest (USA).nes"), 16384)
	var setup := {"folder_uri": nes_dir, "folder_depth": "top_level", "disc_grouping": "grouped", "player_id": ""}
	var answer := AndroidServices.LibraryAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(1, "nes", setup))))
	var gid := String(answer.library.shelves[0].games[0].id)

	var snap := LinuxStore.as_dict(JSON.parse_string(_plugin.gameDetailsSnapshot(gid)))
	assert_bool(LinuxStore.as_bool(snap.get("ok", false))).is_true()
	assert_str(str(snap.get("title", ""))).is_equal("Demo Quest")
	assert_str(str(snap.get("released", ""))).is_equal("1983")
	assert_int(LinuxStore.as_int(snap.get("plays", -1))).is_equal(0)
	assert_int(LinuxStore.as_int(snap.get("playtime_s", -1))).is_equal(0)


func test_iso9660_boot_serial_identifies_ps2_title_and_separator_normalization() -> void:
	assert_str(LinuxScanner.normalize_lookup_key("Star Wars - Rogue Squadron (USA)")).is_equal("star wars rogue squadron")
	assert_str(LinuxScanner.normalize_lookup_key("Star Wars: Rogue Squadron")).is_equal("star wars rogue squadron")

	var iso_path := _tmp_dir.path_join("cryptic.iso")
	_write_minimal_ps2_iso(iso_path, "SLPM_661.24")
	assert_str(LinuxDisc.read_boot_serial(iso_path)).is_equal("SLPM_661.24")
	assert_str(LinuxDisc.format_serial_hyphen("SLPM_661.24")).is_equal("SLPM-66124")

	_load_catalog(_plugin)
	var ps2_dir := _tmp_dir.path_join("ps2_serial")
	DirAccess.make_dir_recursive_absolute(ps2_dir)
	var rom_iso := ps2_dir.path_join("cryptic.iso")
	_write_minimal_ps2_iso(rom_iso, "SLPM_661.24")
	var setup := {"folder_uri": ps2_dir, "folder_depth": "top_level", "disc_grouping": "grouped", "player_id": ""}
	var answer := AndroidServices.LibraryAnswer.new(LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(1, "ps2", setup))))
	assert_int(answer.library.shelves.size()).is_equal(1)
	assert_str(answer.library.shelves[0].games[0].title).is_equal("Final Fantasy X")


func test_fast_zip_headers_and_screenscraper_lookup() -> void:
	var zp := _tmp_dir.path_join("fast_rom.zip")
	var packer := ZIPPacker.new()
	assert_int(packer.open(zp)).is_equal(OK)
	packer.start_file("DemoGame.gba")
	var payload := "HELLO_GBA_ROM".to_utf8_buffer()
	packer.write_file(payload)
	packer.close_file()
	packer.close()

	assert_str(LinuxScanner.zip_member_ext(zp)).is_equal("gba")
	var central_crc := LinuxScanner.zip_central_crc32(zp)
	var direct_crc := str(LinuxScanner.compute_hashes_from_bytes(payload, "gba", "gba")["crc32"])
	assert_str(central_crc).is_equal(direct_crc)

	var ss := LinuxScreenScraper.new()
	var key_file := _tmp_dir.path_join("sskey.json")
	var f := FileAccess.open(key_file, FileAccess.WRITE)
	f.store_string(JSON.stringify({"devid": "dev", "devpassword": "pw", "softname": "Cartouche"}))
	f.close()
	ss.set_key_path(key_file)
	assert_bool(ss.enabled()).is_true()
	assert_str(LinuxScreenScraper.texture_code(["eu", "jp"], "North America", true)).is_equal("")
	assert_str(LinuxScreenScraper.texture_code(["eu", "jp"], "North America", false)).is_equal("eu")
	var url := ss.request_url(12, 999, "us")
	assert_str(url).contains("systemeid=12").contains("jeuid=999").contains("support-texture(us)")
	assert_str(ss.classify_response(HTTPRequest.RESULT_SUCCESS, 200, "NOMEDIA".to_utf8_buffer())).is_equal("nomedia")
	assert_str(ss.classify_response(HTTPRequest.RESULT_SUCCESS, 429, PackedByteArray())).is_equal("throttled")
	assert_bool(ss.admit()).is_false()


func test_game_browser_recent_entries_sort_newest_first() -> void:
	var lib := AndroidServices.Library.new({
		"games": [
			{"id": "nes:1", "platform_id": "nes", "title": "Older Game"},
			{"id": "gb:2", "platform_id": "gb", "title": "Unplayed Game"},
			{"id": "ps2:3", "platform_id": "ps2", "title": "Latest Game"},
		],
		"shelves": [],
	})
	var stats := {
		"nes:1": {"plays": 2, "playtime_s": 300, "last_played_at": 1000},
		"ps2:3": {"plays": 1, "playtime_s": 120, "last_played_at": 2000},
	}
	var recent := GameBrowserScreen.recent_entries(lib, stats)
	assert_int(recent.size()).is_equal(2)
	var g0: AndroidServices.Game = recent[0]["game"]
	var g1: AndroidServices.Game = recent[1]["game"]
	assert_str(g0.id).is_equal("ps2:3")
	assert_str(g1.id).is_equal("nes:1")


func test_linux_apps_desktop_parser_and_pc_games_gamenative_import() -> void:
	var desktop_text := "[Desktop Entry]\nType=Application\nName=Retro Test\nExec=/usr/bin/retro %U\nComment=Fun\n"
	var parsed := LinuxApps.parse_desktop_text(desktop_text, "/tmp/retro.desktop")
	assert_str(str(parsed.get("name", ""))).is_equal("Retro Test")
	assert_str(str(parsed.get("exec", ""))).is_equal("/usr/bin/retro")

	var hidden := LinuxApps.parse_desktop_text("[Desktop Entry]\nType=Application\nName=Skip\nExec=x\nNoDisplay=true\n")
	assert_dict(hidden).is_empty()

	var gn_src := _tmp_dir.path_join("gamenative_src")
	var pc_dest := _tmp_dir.path_join("pc_dest")
	DirAccess.make_dir_recursive_absolute(gn_src)
	var jf := FileAccess.open(gn_src.path_join("halflife.json"), FileAccess.WRITE)
	jf.store_string(JSON.stringify({"GameName": "Half-Life", "appId": "70"}))
	jf.close()
	var imp := LinuxPcGames.import_gamenative_shortcuts(gn_src, pc_dest)
	assert_int(LinuxStore.as_int(imp.get("imported", 0))).is_equal(1)
	var scanned := LinuxPcGames.scan_shortcuts(pc_dest)
	assert_int(scanned.size()).is_equal(1)
	assert_str(str(scanned[0].get("title", ""))).is_equal("Half-Life")
	assert_str(str(scanned[0].get("exec", ""))).is_equal("gamenative --launch 70")


func test_pink_mode_palette_and_update_checker_semver() -> void:
	var light_pink := Palette.of(StudioTokens.Scheme.LIGHT, true)
	var dark_pink := Palette.of(StudioTokens.Scheme.DARK, true)
	assert_bool(light_pink.ink != Palette.of(StudioTokens.Scheme.LIGHT, false).ink).is_true()
	assert_bool(dark_pink.dark_logos).is_true()
	Backdrop.show(&"light", true, true)
	assert_bool(Backdrop.pink_mode).is_true()
	Backdrop.show(&"light", true, false)
	assert_bool(Backdrop.pink_mode).is_false()

	assert_bool(UpdateChecker.is_newer("v0.6.0", "0.5.1")).is_true()
	assert_bool(UpdateChecker.is_newer("v0.5.1", "0.5.1")).is_false()
	assert_bool(UpdateChecker.is_newer("0.5.0", "0.5.1")).is_false()
	var parsed := UpdateChecker.parse_release_payload(
		JSON.stringify({"tag_name": "v0.6.0", "html_url": "https://example.com/rel"}).to_utf8_buffer(),
		"0.5.1"
	)
	assert_bool(LinuxStore.as_bool(parsed.get("update_available", false))).is_true()
	assert_str(str(parsed.get("latest", ""))).is_equal("v0.6.0")


func test_fileserver_helpers_and_library_cleanup_duplicates_and_delete() -> void:
	assert_str(LinuxFileServer.format_countdown(3661)).is_equal("01:01:01")
	assert_str(LinuxFileServer.build_brand_css("pink")).contains("#221019")
	assert_str(LinuxFileServer.build_brand_css("dark")).contains("#151311")

	assert_str(LinuxCleanup.clean_display_title("Legend of Zelda, The (USA) [!]")).is_equal("The Legend of Zelda")
	assert_str(LinuxCleanup.clean_display_title("Super_Mario__Bros (Rev 1)")).is_equal("Super Mario Bros")

	_load_catalog(_plugin)
	var gb_dir := _tmp_dir.path_join("dup_gb")
	var sub_dir := gb_dir.path_join("Twin Quest (USA)")
	DirAccess.make_dir_recursive_absolute(sub_dir)
	var rom_a := gb_dir.path_join("Twin Quest (USA).gb")
	var rom_b := sub_dir.path_join("Twin Quest (USA).gb")
	_write_dummy_rom(rom_a, 32768)
	_write_dummy_rom(rom_b, 32768)

	var setup := {"folder_uri": gb_dir, "folder_depth": "subfolders", "disc_grouping": "grouped", "player_id": ""}
	var scan := LinuxStore.as_dict(JSON.parse_string(_plugin.setUpPlatform(1, "gb", setup)))
	var lib := LinuxStore.as_dict(scan.get("library", {}))
	assert_int(LinuxStore.as_array(lib.get("games", [])).size()).is_equal(2)

	var report := LinuxStore.as_dict(JSON.parse_string(_plugin.cleanupReport()))
	var dups := LinuxStore.as_array(report.get("duplicates", []))
	assert_int(dups.size()).is_equal(1)
	var dup_grp := LinuxStore.as_dict(dups[0])
	assert_bool(LinuxStore.as_bool(dup_grp.get("exact_size_match", false))).is_true()

	var entries := LinuxStore.as_array(dup_grp.get("entries", []))
	var drop_id := str(LinuxStore.as_dict(entries[1]).get("game_id", ""))
	var del_res := LinuxStore.as_dict(JSON.parse_string(_plugin.deleteGameFiles(1, drop_id)))
	assert_bool(LinuxStore.as_bool(del_res.get("ok", false))).is_true()
	assert_bool(FileAccess.file_exists(rom_b)).is_false()
	assert_bool(FileAccess.file_exists(rom_a)).is_true()
	var after_report := LinuxStore.as_dict(JSON.parse_string(_plugin.cleanupReport()))
	assert_int(LinuxStore.as_array(after_report.get("duplicates", [])).size()).is_equal(0)


func test_hidden_shelves_single_cleanup_and_app_shelf() -> void:
	_plugin.saveSetting(1, "hidden_shelves", JSON.stringify(["__hub:apps", "gb"]))
	var state := LinuxStore.as_dict(JSON.parse_string(_plugin.onboardingState()))
	assert_array(LinuxStore.as_array(state.get("hidden_shelves", []))).is_equal(["__hub:apps", "gb"])
	var bd := LinuxStore.as_dict(JSON.parse_string(_plugin.backdrop()))
	assert_bool(LinuxStore.as_bool(bd.get("pink_mode", true), true)).is_false()

	var icon_root := _tmp_dir.path_join("icons_hicolor")
	var icon_dir := icon_root.path_join("256x256/apps")
	DirAccess.make_dir_recursive_absolute(icon_dir)
	var icon_file := icon_dir.path_join("sample_app.png")
	var sample_img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	sample_img.fill(Color(0.2, 0.7, 0.9, 1.0))
	sample_img.save_png(icon_file)
	var found_icon := LinuxApps.resolve_icon_path("sample_app", [icon_root])
	assert_str(found_icon).is_equal(icon_file)
	var tex := LinuxApps.load_icon_texture("sample_app", [icon_root])
	assert_bool(tex != null).is_true()

	var hidden_ui := preload("res://screens/hidden_shelves_screen.tscn").instantiate() as HiddenShelvesScreen
	add_child(hidden_ui)
	var lib := AndroidServices.Library.new({
		"shelves": [{"platform_id": "gb", "selected": 0, "game_indexes": [0]}],
		"games": [{"id": "gb_1", "platform_id": "gb", "title": "Alpha", "medium": "gb_cart", "regions": ["USA"], "discs": 1}],
	})
	hidden_ui.phase = Page.Phase.LIVE
	hidden_ui._open({"library": lib, "platforms": {}, "hidden_shelves": ["gb"]})
	assert_bool(Array(hidden_ui.collect_hidden_ids()).has("gb")).is_true()
	hidden_ui._on_show_all_pressed()
	assert_int(hidden_ui.collect_hidden_ids().size()).is_equal(0)
	hidden_ui.queue_free()

	var cleanup := preload("res://screens/library_cleanup_screen.tscn").instantiate() as LibraryCleanupScreen
	add_child(cleanup)
	cleanup.phase = Page.Phase.LIVE
	cleanup._open({"mode": "names", "single_mode": true})
	assert_bool(cleanup._dups_tab.visible).is_false()
	assert_bool(cleanup._names_tab.visible).is_false()
	cleanup.queue_free()

	var drawer := preload("res://screens/app_drawer_screen.tscn").instantiate() as AppDrawerScreen
	add_child(drawer)
	drawer.phase = Page.Phase.LIVE
	drawer._open({"mode": "pc", "games_float": true})
	assert_bool(drawer._games_float).is_true()
	drawer._close_shelf()
	drawer.queue_free()


static func _write_minimal_ps2_iso(path: String, serial: String) -> void:
	var cnf := ("BOOT2 = cdrom0:\\%s;1\nVER = 1.00\n" % serial).to_ascii_buffer()
	var buf := PackedByteArray()
	buf.resize(19 * 2048)
	buf.fill(0)
	# PVD at sector 16: type=1, "CD001", root dir record at PVD+156 (extent=17, size=2048).
	var pvd := 16 * 2048
	buf[pvd] = 1
	var cd001 := "CD001".to_ascii_buffer()
	for i in cd001.size():
		buf[pvd + 1 + i] = cd001[i]
	_put_le32(buf, pvd + 156 + 2, 17)
	_put_le32(buf, pvd + 156 + 10, 2048)
	# Root dir at sector 17: entry for SYSTEM.CNF;1 (extent=18, size=cnf.size()).
	var root := 17 * 2048
	var fname := "SYSTEM.CNF;1".to_ascii_buffer()
	buf[root] = 34 + fname.size()
	_put_le32(buf, root + 2, 18)
	_put_le32(buf, root + 10, cnf.size())
	buf[root + 32] = fname.size()
	for i in fname.size():
		buf[root + 33 + i] = fname[i]
	# SYSTEM.CNF at sector 18.
	var data_off := 18 * 2048
	for i in cnf.size():
		buf[data_off + i] = cnf[i]
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(buf)
	f.seek(16000000 - 1)
	f.store_8(0)
	f.close()


static func _put_le32(buf: PackedByteArray, at: int, val: int) -> void:
	buf[at] = val & 0xFF
	buf[at + 1] = (val >> 8) & 0xFF
	buf[at + 2] = (val >> 16) & 0xFF
	buf[at + 3] = (val >> 24) & 0xFF


func _load_catalog(plugin: LinuxPlugin) -> AndroidServices.CatalogSummary:
	var profiles := FileAccess.get_file_as_string("res://data/platforms/profiles.json")
	var definitions := AndroidServices.platform_definitions()
	var data_folders := FileAccess.get_file_as_string("res://data/scan/data_folders.json")
	var curtains := FileAccess.get_file_as_string("res://data/launch/curtains.json")
	var supported := PackedStringArray(Appearance.defaults(ConsoleManifest.found()).keys())
	var coming := PackedStringArray(ConsoleManifest.found().filter(func(model: ConsoleManifest) -> bool:
		return model.is_coming()).map(ConsoleManifest.folder_of))
	var raw := plugin.loadCatalog(definitions, profiles, data_folders, curtains, supported, coming)
	return AndroidServices.CatalogSummary.new(LinuxStore.as_dict(JSON.parse_string(raw)))


static func _write_dummy_rom(path: String, size_bytes: int) -> void:
	var buf := PackedByteArray()
	buf.resize(size_bytes)
	buf.fill(0x1A)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(buf)
	f.close()


static func _remove_tree(path: String) -> void:
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	d.list_dir_begin()
	var entry := d.get_next()
	while not entry.is_empty():
		if not entry.begins_with("."):
			var full := path.path_join(entry)
			if d.current_is_dir():
				_remove_tree(full)
			else:
				DirAccess.remove_absolute(full)
		entry = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(path)

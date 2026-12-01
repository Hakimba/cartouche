# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## Tests for Cartouche's native Linux desktop backend (`LinuxPlugin`, `LinuxScanner`, `LinuxPlayers`, `LinuxArt`).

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

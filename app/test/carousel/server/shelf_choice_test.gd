# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The shelf of boxes' keys on the demo server's PS2 games (`server.json`): Crystal only on the server, Étoile
## downloaded, Last Racer only on the server, Ōkami put in, Shadow failed, Wild unavailable. A acts on the box in the
## middle, X chooses games of one kind (a failed download among those to download), Y acts on them all, B lets them go
## first; a download ending is told elsewhere than on its own console's shelf, and put in by itself when the setting
## says so.

const Fixtures := preload("res://test/screens/fixtures.gd")


func _on_shelf(after_download := &"wait") -> Carousel:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	device.players_everywhere = true
	device.after_download = after_download
	return await Fixtures.on_shelf(self, device)


## The box of [param title] brought to the middle.
func _to(carousel: Carousel, title: String) -> AndroidServices.ServerGame:
	var boxes := carousel._boxes
	while boxes.selected_game().title != title:
		boxes.step(1)
		await Fixtures.wait(self, func() -> bool: return not boxes.is_settling())
	return boxes.selected_game()


## What [param line] reads: its state, each key and what it does, then its note.
func _said(line: ServerStateLine) -> Array[String]:
	var said: Array[String] = [line._text.text]
	for at in line._keys.size():
		said.append_array([String(line._keys[at]), line._acts[at].text])
	if line._note.text:
		said.append(line._note.text)
	return said


func test_x_chooses_games_of_one_kind_and_y_asks_for_them_in_the_shelf_s_order() -> void:
	var carousel := await _on_shelf()
	var states := carousel._states
	var last := await _to(carousel, "Last Racer")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	# Downloaded: of the other kind, it is not chosen with them.
	await _to(carousel, "Étoile Racer 3")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	var crystal := await _to(carousel, "Crystal Tactics")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	assert_int(states.chosen_count()).is_equal(2)
	assert_bool(carousel._choice_hints.visible).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_Y)
	assert_int(states.chosen_count()).is_equal(0)
	# Both download at once; Crystal stands before Last Racer on the shelf, though chosen after it, and is asked first.
	assert_str(states.of(crystal).state).is_equal(&"running")
	assert_str(states.of(last).state).is_equal(&"running")
	var asked: Array[String] = (states.android._plugin as DesktopPlugin)._asked
	assert_array(asked).contains_exactly(["%s/%d" % [crystal.platform_id, crystal.id], "%s/%d" % [last.platform_id, last.id]])
	assert_bool(carousel._choice_hints.visible).is_false()


func test_x_on_a_failed_download_chooses_it_at_once_and_y_asks_it_again() -> void:
	var carousel := await _on_shelf()
	var states := carousel._states
	var shadow := await _to(carousel, "Shadow Tactics II")
	assert_str(states.of(shadow).state).is_equal(&"failed")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	assert_bool(states.is_chosen(shadow)).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_Y)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return states.of(shadow).state in [&"waiting", &"running"])).is_true()


func test_a_failed_game_s_line_offers_x_to_choose_it_or_says_why_not_while_games_to_put_in_are_chosen() -> void:
	var carousel := await _on_shelf()
	var line := carousel._states.line
	await _to(carousel, "Shadow Tactics II")
	assert_array(_said(line)).contains_exactly(["Failed", "a", "Retry", "x", "Choose"])
	# Under it, why the download failed, as the plugin tells it.
	assert_str(line._why.text).is_not_empty()
	await _to(carousel, "Étoile Racer 3")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await _to(carousel, "Shadow Tactics II")
	assert_array(_said(line)).contains_exactly(["Failed", "a", "Retry", "Chosen: games to put in"])


func test_b_lets_the_games_chosen_go_before_it_leaves_the_shelf() -> void:
	var carousel := await _on_shelf()
	await _to(carousel, "Crystal Tactics")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_int(carousel._states.chosen_count()).is_equal(0)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.SHELF)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)


func test_y_puts_the_downloaded_games_chosen_in_at_once_with_no_put_in_played() -> void:
	var carousel := await _on_shelf()
	var states := carousel._states
	var crystal := await _to(carousel, "Crystal Tactics")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return states.of(crystal).state == &"ready")).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_X)
	var etoile := await _to(carousel, "Étoile Racer 3")
	await Fixtures.joypad(self, JOY_BUTTON_X)
	await Fixtures.joypad(self, JOY_BUTTON_Y)
	assert_bool(carousel._put_in.is_busy()).is_false()
	assert_str(states.of(crystal).state).is_equal(&"put_in")
	assert_str(states.of(etoile).state).is_equal(&"put_in")
	# The console is read again once the plugin says they are in, the files renamed.
	var refreshed: Array = carousel.android.get(&"refreshed")
	assert_bool(await Fixtures.until_read(self, func() -> bool: return "ps2" in refreshed)).is_true()


func test_a_download_ending_on_its_own_console_s_shelf_is_not_told_there_but_elsewhere_it_is() -> void:
	var carousel := await _on_shelf()
	var crystal := await _to(carousel, "Crystal Tactics")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return carousel._states.of(crystal).state == &"ready")).is_true()
	assert_array(carousel._notice._told).is_empty()
	# Down on the games, a GameCube game ending is told.
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	var cube: AndroidServices.ServerGame = carousel._server.games.filter(func(game: AndroidServices.ServerGame) -> bool:
		return game.platform_id == "gc" and carousel._states.of(game).state == &"")[0]
	carousel.android.ask_downloads([cube])
	assert_bool(await Fixtures.until_read(self, func() -> bool: return not carousel._notice._told.is_empty())).is_true()
	assert_str(carousel._notice._told[0].title).is_equal(cube.title)


func test_set_to_put_in_by_itself_a_game_downloaded_goes_in_its_games_with_no_press() -> void:
	var carousel := await _on_shelf(&"put_in")
	var crystal := await _to(carousel, "Crystal Tactics")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(await Fixtures.until_read(self, func() -> bool: return carousel._states.of(crystal).state == &"put_in")).is_true()
	assert_bool(carousel._put_in.is_busy()).is_false()


func test_a_puts_a_downloaded_game_in_as_its_box_opens_and_the_games_come_down_with_it() -> void:
	var carousel := await _on_shelf()
	var etoile := await _to(carousel, "Étoile Racer 3")
	var games := carousel._row._games.size()
	# Its file renamed, the console's next read finds one more game.
	(carousel.android as Fixtures.NewDevice).consoles["ps2"] += 1
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(carousel._put_in.is_busy()).is_true()
	assert_str(carousel._states.of(etoile).state).is_equal(&"put_in")
	assert_bool(await Fixtures.until_read(self, func() -> bool:
		return not carousel._put_in.is_busy() and carousel._new_games.has_library())).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_bool(carousel._climb.is_moving()).is_true()
	assert_int(carousel._row._games.size()).is_equal(games + 1)


func test_a_label_told_for_a_downloaded_game_prints_its_medium_from_the_first_frame_of_its_put_in() -> void:
	var carousel := await _on_shelf()
	var etoile := await _to(carousel, "Étoile Racer 3")
	var label := create_temp_dir("put_in_label").path_join("label.png")
	Image.create_empty(48, 48, false, Image.FORMAT_RGB8).save_png(label)
	carousel.android.server_art_found.emit(AndroidServices.ServerGame.new({"id": etoile.id,
		"platform_id": etoile.platform_id, "label": label}))
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(carousel._put_in.is_busy()).is_true()
	var medium: LabelledModel = carousel._boxes._medium.get_child(0)
	assert_int(medium._kind).is_equal(LabelledModel.LabelKind.IMAGE)


func test_a_label_told_for_a_game_whose_box_is_not_on_the_shelf_shown_is_kept_with_it() -> void:
	var carousel := await _on_shelf()
	var cube: AndroidServices.ServerGame = carousel._server.games.filter(func(game: AndroidServices.ServerGame) -> bool:
		return game.platform_id == "gc")[0]
	var label := create_temp_dir("kept_label").path_join("label.png")
	Image.create_empty(48, 48, false, Image.FORMAT_RGB8).save_png(label)
	carousel.android.server_art_found.emit(AndroidServices.ServerGame.new({"id": cube.id,
		"platform_id": cube.platform_id, "label": label}))
	assert_bool(cube.has_label).is_true()
	assert_str(cube.label).is_equal(label)


func test_the_art_run_s_bar_shows_on_the_games_but_never_on_the_shelf_of_boxes_nor_during_a_put_in() -> void:
	var carousel := await _on_shelf()
	var bar: ArtBar = carousel.get_node("%ArtProgress")
	var run := func(done: int) -> void:
		carousel._on_art_changed(AndroidServices.ArtChange.new({"progress": {"done": done, "total": 2}}))
	run.call(0)
	assert_bool(bar.visible).is_false()
	await _to(carousel, "Étoile Racer 3")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(carousel._put_in.is_busy()).is_true()
	run.call(1)
	assert_bool(bar.visible).is_false()
	assert_bool(await Fixtures.until_read(self, func() -> bool: return not carousel._put_in.is_busy())).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	run.call(1)
	assert_bool(bar.visible).is_true()


func test_b_after_a_read_that_took_the_shelf_s_console_away_comes_down_and_the_library_shows_on_the_games() -> void:
	var carousel := await _on_shelf()
	var device := carousel.android as Fixtures.NewDevice
	device.consoles.erase("ps2")
	await carousel._new_games.read_again()
	assert_bool(carousel._new_games.has_library()).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_bool(await Fixtures.until_read(self, func() -> bool:
		return carousel.screen() == Carousel.Screen.CONSOLES and Fixtures.alive(carousel))).is_true()
	assert_bool(carousel._boxes.visible).is_false()
	assert_str(carousel._shelves[carousel._shelf].platform_id).is_equal("gc")

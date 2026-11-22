# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The server's games read again while a console's shelf shows: a game added to the server gets its box there, the
## box in the middle staying; games chosen keep the shelf as it is.

const Fixtures := preload("res://test/screens/fixtures.gd")


## The server's shelf as [param carousel] has it, one game more on the console shown.
func _with_one_more(carousel: Carousel) -> AndroidServices.ServerShelf:
	var shelf := AndroidServices.ServerShelf.new({"ok": true})
	shelf.games.assign(carousel._server.games)
	shelf.games.append(AndroidServices.ServerGame.new(
		{"id": 987654, "title": "Zzz Added", "platform_id": carousel._shelves[carousel._shelf].platform_id}))
	return shelf


func _titles(carousel: Carousel) -> Array:
	return carousel._boxes._games.map(func(game: AndroidServices.ServerGame) -> String: return game.title)


func test_a_game_added_to_the_server_gets_its_box_on_the_shelf_shown_the_middle_box_staying() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	boxes.step(1)
	await Fixtures.wait(self, func() -> bool: return not boxes.is_settling())
	var middle := boxes.selected_game().id
	carousel.android.server_shelf_changed.emit(_with_one_more(carousel))
	assert_array(_titles(carousel)).contains(["Zzz Added"])
	assert_int(boxes.selected_game().id).is_equal(middle)
	assert_str(carousel._box_pill._text).is_equal(boxes.selected_game().title)


func test_games_chosen_keep_the_shelf_as_it_is_when_the_server_is_read_again() -> void:
	var carousel := await Fixtures.on_shelf(self)
	await Fixtures.joypad(self, JOY_BUTTON_X)
	assert_int(carousel._states.chosen_count()).is_equal(1)
	carousel.android.server_shelf_changed.emit(_with_one_more(carousel))
	assert_array(_titles(carousel)).not_contains(["Zzz Added"])
	assert_int(carousel._states.chosen_count()).is_equal(1)

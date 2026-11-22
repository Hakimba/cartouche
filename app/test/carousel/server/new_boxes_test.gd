# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## What a read of the server found new (the desktop's made-up server, as `--new-server-games` says): a glowing dot over
## each new game's box until the player moves past it, a count in the chip by the clock on the games screen until the
## console's shelf opens, and one on the consoles screen until the server's consoles open.

const Fixtures := preload("res://test/screens/fixtures.gd")


## A PS2 and a GameCube library, the server holding [param asked] new.
func _device(asked: String) -> Fixtures.NewDevice:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	device.players_everywhere = true
	(device._plugin as DesktopPlugin).start_with_server_arrivals(asked)
	return device


func _key(game: AndroidServices.ServerGame) -> String:
	return ShelfStates.key_of(game.platform_id, game.id)


func _dotted(carousel: Carousel) -> Array:
	return carousel._box_dots._drawn.map(func(drawn: SearchedRow.Drawn) -> String: return drawn.key)


func _chip(carousel: Carousel) -> int:
	return (carousel.get_node("%ShelfChip") as ShelfChip)._badge.count()


func test_a_new_game_s_box_carries_the_dot_and_loses_it_once_the_player_moved_past_it() -> void:
	var carousel := await Fixtures.on_shelf(self, _device("ps2:2"))
	var boxes := carousel._boxes
	var first := _key(boxes.selected_game())
	await Fixtures.wait(self, func() -> bool: return first in _dotted(carousel))
	assert_bool(carousel._new_server.is_new(first)).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_DPAD_RIGHT)
	var second := _key(boxes.selected_game())
	await Fixtures.wait(self, func() -> bool: return not carousel._new_server.is_new(first))
	assert_bool(carousel._new_server.is_new(second)).is_true()
	# Its dot goes out, then is drawn no more.
	await Fixtures.wait(self, func() -> bool: return first not in _dotted(carousel))
	# Leaving the shelf leaves the box in its middle.
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.GAMES)
	await Fixtures.wait(self, func() -> bool: return not carousel._new_server.has_new())


func test_the_games_chip_counts_the_console_s_new_games_until_its_shelf_opens() -> void:
	var carousel := await Fixtures.shown(self, _device("ps2:2"))
	await Fixtures.settled_consoles(self, carousel)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	assert_str(carousel._row_platform).is_equal("ps2")
	assert_int(_chip(carousel)).is_equal(2)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF and not carousel._climb.is_moving())
	assert_int(carousel._new_server.count("ps2")).is_equal(0)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.GAMES)
	assert_int(_chip(carousel)).is_equal(0)


func test_the_consoles_chip_counts_the_server_s_new_consoles_until_the_player_goes_up_to_them() -> void:
	var carousel := await Fixtures.shown(self, _device("xbox,wii"))
	await Fixtures.settled_consoles(self, carousel)
	assert_int(_chip(carousel)).is_equal(2)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.on_screen(self, carousel, Carousel.Screen.SERVER)
	assert_int(carousel._new_server.consoles()).is_equal(0)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	# A console the read started by going up finds while they show is seen already.
	carousel.android.server_arrivals_changed.emit(AndroidServices.ServerArrivals.new({"consoles": ["wii"]}))
	assert_int(carousel._new_server.consoles()).is_equal(0)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.CONSOLES)
	assert_int(_chip(carousel)).is_equal(0)

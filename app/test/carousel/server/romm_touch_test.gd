# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite

const Fixtures := preload("res://test/screens/fixtures.gd")


## A device with PS2 and GameCube games, the shelf of the first one's boxes up, the climb over.
func _on_shelf() -> Carousel:
	var carousel := await Fixtures.on_shelf(self)
	await Fixtures.wait(self, func() -> bool: return carousel._touchable() and not carousel._boxes.is_settling())
	return carousel


func _box_centre(carousel: Carousel, places: int) -> Vector2:
	var view := carousel._boxes._placed[carousel._boxes.selected_index() + places].view()
	return view.get_global_rect().get_center()


func test_on_the_shelf_a_tap_on_a_box_beside_moves_to_it_and_one_on_the_middle_box_brings_it_close() -> void:
	var carousel := await _on_shelf()
	await Fixtures.touch(self, [_box_centre(carousel, 1)])
	assert_int(carousel._boxes.selected_index()).is_equal(1)
	await Fixtures.wait(self, func() -> bool: return carousel._touchable() and not carousel._boxes.is_settling())
	await Fixtures.touch(self, [_box_centre(carousel, 0)])
	await Fixtures.on_screen(self, carousel, Carousel.Screen.CLOSE_UP)


func test_among_the_server_s_consoles_a_tap_beside_and_a_swipe_move_one_and_off_any_tile_nothing() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	var carousel := await Fixtures.shown(self, device)
	await Fixtures.settled_consoles(self, carousel)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SERVER and carousel._touchable() \
		and not carousel._ring_climb.is_moving())
	var page := carousel._server_consoles
	var first := page.selected()
	var beside := page._tiles[page._at + 1].get_global_rect().get_center()
	await Fixtures.touch(self, [beside])
	assert_object(page.selected()).is_not_same(first)
	await Fixtures.touch(self, [Vector2(640.0, 900.0), Vector2(1100.0, 900.0)])
	assert_object(page.selected()).is_same(first)
	await Fixtures.touch(self, [Vector2(40.0, 40.0)])
	assert_object(page.selected()).is_same(first)

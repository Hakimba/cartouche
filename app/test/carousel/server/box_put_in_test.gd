# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## A game of the demo server's PS2 shelf put in its games: its box, still closed, comes in front of the player, in the
## middle of the screen and larger than at rest, before it opens.

const Fixtures := preload("res://test/screens/fixtures.gd")


func test_the_box_put_in_comes_closed_to_the_middle_larger_than_at_rest() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	var carousel := Fixtures.fresh_carousel(self, device)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.wait(self, func() -> bool:
		return carousel.screen() == Carousel.Screen.SHELF and not carousel._climb.is_moving())
	var boxes := carousel._boxes
	var view: MediaView = boxes._placed[boxes.selected_index()]._view
	var at_rest := view.on_screen()
	var platform: AndroidServices.Platform = carousel._platforms[boxes.selected_game().platform_id]
	boxes.start_put_in(LabelledModel.new(carousel._appearance.model_of(platform.medium, platform.media)), platform.medium)
	boxes.put_in(Vector4(1.0, 0.0, 0.0, 0.0))
	var in_front := _closed_on_screen(view, boxes._closed_bounds)
	var screen := carousel.get_viewport_rect().size
	assert_float(absf(in_front.get_center().x - screen.x / 2.0)).is_less(screen.x * 0.02)
	assert_float(in_front.size.y).is_greater(at_rest.size.y)
	boxes.end_put_in()
	await await_idle_frame()


## The part of the screen the box covers closed, though its view makes room for it open.
func _closed_on_screen(view: MediaView, closed: AABB) -> Rect2:
	var seen := Rect2(view.camera.unproject_position(view._at * closed.get_endpoint(0)), Vector2.ZERO)
	for i in range(1, 8):
		seen = seen.expand(view.camera.unproject_position(view._at * closed.get_endpoint(i)))
	return seen

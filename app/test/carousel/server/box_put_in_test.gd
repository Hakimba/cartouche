# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## A game of the demo server's PS2 shelf put in its games: its case, come in front of the player, stands in the middle
## of the screen and opens there; its disc goes down toward the games, out of the screen.

const Fixtures := preload("res://test/screens/fixtures.gd")


func test_the_case_put_in_comes_in_front_in_the_middle() -> void:
	var carousel := await _putting_in()
	var boxes := carousel._boxes
	var place: BoxPlace = boxes._placed[boxes.selected_index()]
	boxes.put_in(Vector3(1.0, 0.0, 0.0), Vector3.ZERO)
	var model := place.box()
	var closed := _on_screen(place.view(), Plinth.bounds(model, model.get_parent_node_3d()))
	var screen := carousel.get_viewport_rect().size
	assert_float(absf(closed.get_center().x - screen.x / 2.0)).is_less(screen.x * 0.03)
	boxes.end_put_in()
	await await_idle_frame()


func test_the_disc_put_in_goes_down_out_of_the_screen() -> void:
	var carousel := await _putting_in()
	var boxes := carousel._boxes
	boxes.put_in(Vector3(1.0, 1.0, 0.0), Vector3(1.0, 1.0, 0.98))
	var seen := boxes._medium_view.on_screen()
	assert_float(seen.position.y).is_greater(carousel.get_viewport_rect().size.y)
	boxes.end_put_in()
	await await_idle_frame()


func _putting_in() -> Carousel:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var platform: AndroidServices.Platform = carousel._platforms[boxes.selected_game().platform_id]
	boxes.start_put_in(LabelledModel.new(carousel._appearance.model_of(platform.medium, platform.media)), platform.medium)
	return carousel


## The part of the screen [param bounds] (in the view's model) covers.
func _on_screen(view: MediaView, bounds: AABB) -> Rect2:
	var seen := Rect2(view.camera.unproject_position(view._at * bounds.get_endpoint(0)), Vector2.ZERO)
	for i in range(1, 8):
		seen = seen.expand(view.camera.unproject_position(view._at * bounds.get_endpoint(i)))
	return seen

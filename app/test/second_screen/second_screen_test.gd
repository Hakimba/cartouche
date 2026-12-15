# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite

const Fixtures := preload("res://test/screens/fixtures.gd")
## Beside the game in the middle, by touch.
const BESIDE := Vector2(420.0, 0.0)


func after_test() -> void:
	SecondScreen.close()


## A device with PS2, GameCube and Game Boy Advance games, the lower screen open: its carousel on the consoles screen.
func _on_consoles() -> Carousel:
	Fixtures.open_lower()
	var device := Fixtures.past_first_launch(self, {"ps2": 6, "gc": 1, "gba": 1})
	return await Fixtures.shown(self, device)


func _on_games() -> Carousel:
	var carousel := await _on_consoles()
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	await Fixtures.settled(self, carousel)
	return carousel


## A finger put down or lifted at [param at], in px of the lower screen's stage, as the plugin tells it: in pixels of
## the screen's surface.
func _lower_finger(at: Vector2, down: bool, kind := &"") -> void:
	await Fixtures.lower_finger(self, at, kind if kind else (&"pressed" if down else &"released"))


func _lower_tap(at: Vector2) -> void:
	await _lower_finger(at, true)
	await _lower_finger(at, false)


func _tile_centre(rail: ConsoleRail, index: int) -> Vector2:
	return rail.tiles()[index].get_global_rect().get_center()


## Once the rail has risen and the carousel takes a touch.
func _touchable(carousel: Carousel) -> void:
	await Fixtures.settled_consoles(self, carousel)
	await Fixtures.wait(self, func() -> bool: return carousel._rail.sunk == 0.0 and carousel._touchable())


func test_the_games_their_title_their_hints_and_the_rail_are_on_the_lower_screen_the_consoles_and_boxes_on_the_main_one() -> void:
	var carousel := await _on_consoles()
	for part: Node in [carousel._row, carousel._pill, carousel._games_hints, carousel._search, carousel._rail,
		carousel._server_consoles, carousel._console_hints]:
		assert_object(part.get_viewport()).override_failure_message(str(part.name)).is_same(SecondScreen.viewport)
	for part: Node in [carousel._consoles, carousel._boxes, carousel._box_pill, carousel._shelf_hints, carousel._box_search]:
		assert_object(part.get_viewport()).override_failure_message(str(part.name)).is_same(carousel.get_viewport())
	assert_object(carousel._row.camera).is_same(SecondScreen.camera)


func test_the_lower_screen_draws_its_canvas_of_the_frame_s_px_nearer_than_the_main_screen() -> void:
	SecondScreen.open(false)
	var view := SecondScreen.viewport
	var main := ScreenLayout.pixel_scale(get_tree().root)
	# On a desktop the window stands on the main screen's display, as dense.
	assert_float(ScreenLayout.pixel_scale(view)).is_equal_approx(main * SecondScreen.NEARER, 0.01)
	assert_float(float(view.size_2d_override.x) / view.size_2d_override.y).is_equal_approx(float(view.size.x) / view.size.y, 0.01)


func test_on_the_consoles_screen_a_tile_is_tapped_on_the_lower_screen() -> void:
	var carousel := await _on_consoles()
	await _touchable(carousel)
	await _lower_tap(_tile_centre(carousel._rail, 2))
	assert_int(carousel._consoles.selected_index()).is_equal(2)


func test_on_the_main_screen_the_rail_s_place_holds_no_tile() -> void:
	var carousel := await _on_consoles()
	await _touchable(carousel)
	# A tap beside the console there, which moves one at most.
	await Fixtures.touch(self, [_tile_centre(carousel._rail, 2)])
	assert_int(carousel._consoles.selected_index()).is_less_equal(1)


func test_on_the_games_screen_the_games_are_touched_on_the_lower_screen_not_the_main_one() -> void:
	var carousel := await _on_games()
	await Fixtures.touch(self, [carousel._selected_point() + BESIDE])
	assert_int(carousel._row.selected_index()).is_equal(0)
	await _lower_tap(carousel._selected_point() + BESIDE)
	assert_int(carousel._row.selected_index()).is_equal(1)



func test_on_the_lower_screen_a_swipe_near_the_game_in_the_middle_moves_the_games_one_on_it_turns_it() -> void:
	var carousel := await _on_games()
	await Fixtures.wait(self, func() -> bool: return carousel._touchable() and not carousel._row.is_settling())
	var middle := carousel._selected_point()
	# As far from it as the main screen counts as on it, the lower screen's canvas being narrower than the frame.
	assert_int(SecondScreen.viewport.size_2d_override.x).is_less(int(CarouselLayout.FRAME.x))
	var near := middle + Vector2(0.95 * CarouselTouch.ON_SELECTED_PX, 0.0)
	await _lower_finger(near, true)
	await _lower_finger(near + Vector2(-200.0, 0.0), true, &"moved")
	await _lower_finger(near + Vector2(-200.0, 0.0), false)
	assert_int(carousel._row.selected_index()).is_equal(1)
	await Fixtures.wait(self, func() -> bool: return not carousel._row.is_settling())
	middle = carousel._selected_point()
	await _lower_finger(middle, true)
	await _lower_finger(middle + Vector2(-200.0, 0.0), true, &"moved")
	await _lower_finger(middle + Vector2(-200.0, 0.0), false)
	assert_int(carousel._row.selected_index()).is_equal(1)


func test_the_animations_still_reach_the_parts_moved_to_the_lower_screen() -> void:
	var carousel := await _on_games()
	var player: AnimationPlayer = carousel.get_node(^"Player")
	var root := player.get_node(player.root_node)
	var animation := player.get_animation(player.assigned_animation)
	for track in animation.get_track_count():
		var path := animation.track_get_path(track)
		assert_object(root.get_node_or_null(NodePath(path.get_concatenated_names()))).override_failure_message(str(path)) \
			.is_not_null()
	assert_bool(carousel._sequence.fades(carousel._pill)).is_true()
	# And once they are back.
	SecondScreen._show(false)
	animation = player.get_animation(player.assigned_animation)
	for track in animation.get_track_count():
		var path := animation.track_get_path(track)
		assert_object(root.get_node_or_null(NodePath(path.get_concatenated_names()))).override_failure_message(str(path)) \
			.is_not_null()


func test_the_lower_screen_rests_with_the_app_and_wakes_with_it() -> void:
	SecondScreen.open(false)
	var view := SecondScreen.viewport
	assert_int(view.render_target_update_mode).is_equal(SubViewport.UPDATE_ALWAYS)
	SecondScreen.pace = 0.0
	assert_int(view.render_target_update_mode).is_equal(SubViewport.UPDATE_ONCE)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	# Resting, it is drawn again now and then.
	SecondScreen._process(0.5)
	assert_int(view.render_target_update_mode).is_equal(SubViewport.UPDATE_DISABLED)
	SecondScreen._process(0.6)
	assert_int(view.render_target_update_mode).is_equal(SubViewport.UPDATE_ONCE)
	SecondScreen.pace = 1.0
	assert_int(view.render_target_update_mode).is_equal(SubViewport.UPDATE_ALWAYS)


func test_with_the_lower_screen_gone_its_parts_come_back_to_the_main_one_in_their_places() -> void:
	Fixtures.open_lower()
	var device := Fixtures.past_first_launch(self, {"ps2": 6, "gc": 1})
	var carousel := await Fixtures.shown(self, device)
	var single := await _single_order(device)
	SecondScreen._show(false)
	for part: Node in [carousel._row, carousel._pill, carousel._games_hints, carousel._rail]:
		assert_object(part.get_parent()).override_failure_message(str(part.name)).is_same(carousel)
	assert_object(carousel._row.camera).is_same(carousel._camera)
	assert_array(_order(carousel)).is_equal(single)
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	await Fixtures.settled(self, carousel)
	await Fixtures.touch(self, [carousel._selected_point() + BESIDE])
	assert_int(carousel._row.selected_index()).is_equal(1)


## The names of a carousel's children, in order.
func _order(carousel: Carousel) -> Array[String]:
	var names: Array[String] = []
	for child in carousel.get_children():
		# Nodes made by code have names of their own in each carousel.
		if not String(child.name).begins_with("@"):
			names.append(String(child.name))
	return names


## The order of a carousel on [param device] with no second screen, freed at once.
func _single_order(device: Fixtures.NewDevice) -> Array[String]:
	var opened := SecondScreen.is_shown()
	SecondScreen._show(false)
	var single: Carousel = auto_free(Fixtures.carousel_for(self, device))
	add_child(single)
	await await_idle_frame()
	var names := _order(single)
	remove_child(single)
	SecondScreen._show(opened)
	return names


func test_a_finger_on_one_screen_holds_the_other_s_back_until_it_lifts() -> void:
	var carousel := await _on_consoles()
	await _touchable(carousel)
	var next := _tile_centre(carousel._rail, carousel._consoles.selected_index() + 1)
	await Fixtures.finger(self, Vector2(100.0, 100.0), true)
	await _lower_tap(next)
	assert_int(carousel._consoles.selected_index()).is_equal(0)
	await Fixtures.finger(self, Vector2(100.0, 100.0), false)
	await _lower_tap(next)
	assert_int(carousel._consoles.selected_index()).is_equal(1)


func test_a_touch_the_system_takes_back_on_the_lower_screen_is_no_tap() -> void:
	var carousel := await _on_consoles()
	await _touchable(carousel)
	var next := _tile_centre(carousel._rail, carousel._consoles.selected_index() + 1)
	await _lower_finger(next, true)
	await _lower_finger(next, false, &"canceled")
	assert_int(carousel._consoles.selected_index()).is_equal(0)


## On the shelf of boxes, settled, its boxes and the games under them touchable.
func _on_shelf() -> Carousel:
	Fixtures.open_lower()
	var carousel := await Fixtures.on_shelf(self)
	await Fixtures.wait(self, func() -> bool:
		return carousel._touchable() and not carousel._boxes.is_settling() and not carousel._climb.is_moving())
	return carousel


func test_the_boxes_come_down_the_main_screen_as_its_console_goes_the_games_staying_on_the_lower_one() -> void:
	var carousel := await _on_shelf()
	assert_object(carousel._boxes.camera).is_same(carousel._camera)
	assert_float(carousel._row.position.y).is_equal_approx(carousel._row_y, 0.0001)
	assert_float(carousel._pill.modulate.a).is_equal(1.0)
	assert_float(carousel._consoles.position.y).is_less(carousel._consoles.home.origin.y)
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.on_screen(self, carousel, Carousel.Screen.GAMES)
	assert_float(carousel._consoles.position.y).is_equal_approx(carousel._consoles.home.origin.y, 0.0001)


func test_the_boxes_are_tapped_on_the_main_screen_where_they_are() -> void:
	var carousel := await _on_shelf()
	var next := carousel._boxes._placed[carousel._boxes.selected_index() + 1].view().get_global_rect().get_center()
	await _lower_tap(next)
	assert_int(carousel._boxes.selected_index()).is_equal(0)
	await Fixtures.touch(self, [next])
	assert_int(carousel._boxes.selected_index()).is_equal(1)


func test_under_the_boxes_the_games_are_touched_on_the_lower_screen_the_one_in_the_middle_going_back_to_them() -> void:
	var carousel := await _on_shelf()
	await _lower_tap(carousel._selected_point() + BESIDE)
	assert_int(carousel._row.selected_index()).is_equal(1)
	assert_int(carousel.screen()).is_equal(Carousel.Screen.SHELF)
	await Fixtures.wait(self, func() -> bool: return not carousel._row.is_settling())
	await _lower_tap(carousel._selected_point())
	await Fixtures.on_screen(self, carousel, Carousel.Screen.GAMES)


func test_a_game_put_in_from_the_boxes_falls_into_its_games_on_the_lower_screen() -> void:
	var carousel := await _on_shelf()
	var arrived := _put_in_first(carousel, carousel._shelves[carousel._shelf])
	await Fixtures.wait(self, func() -> bool: return carousel._drop.is_busy())
	assert_str(carousel._row.selected_game().id).is_equal(arrived)
	assert_float(carousel._row.standing().lift).is_greater(0.0)
	# The row stays as it is while it falls.
	await _lower_tap(carousel._selected_point() + BESIDE)
	assert_str(carousel._row.selected_game().id).is_equal(arrived)
	await Fixtures.wait(self, func() -> bool: return not carousel._drop.is_busy())
	assert_float(carousel._row.standing().lift).is_zero()
	assert_int(carousel.screen()).is_equal(Carousel.Screen.SHELF)


func test_a_game_put_in_for_another_console_than_the_one_shown_now_does_not_fall_among_these_games() -> void:
	var carousel := await _on_shelf()
	var shown := carousel._row.selected_game().id
	var other: AndroidServices.Shelf = carousel._screens.library.shelves.filter(
		func(shelf: AndroidServices.Shelf) -> bool: return shelf.platform_id != carousel._shelves[carousel._shelf].platform_id)[0]
	_put_in_first(carousel, other)
	await Fixtures.wait(self, func() -> bool: return not carousel._arriving)
	assert_bool(carousel._drop.is_busy()).is_false()
	assert_str(carousel._row.selected_game().id).is_equal(shown)


func test_with_the_lower_screen_gone_on_the_boxes_the_console_comes_back_in_its_place() -> void:
	var carousel := await _on_shelf()
	SecondScreen._show(false)
	assert_bool(carousel._climb.apart).is_false()
	assert_float(carousel._consoles.position.y).is_equal_approx(carousel._consoles.home.origin.y, 0.0001)


func test_on_one_screen_the_boxes_leave_the_console_where_it_stands() -> void:
	var carousel := await Fixtures.on_shelf(self)
	await Fixtures.wait(self, func() -> bool: return not carousel._climb.is_moving())
	assert_float(carousel._consoles.position.y).is_equal_approx(carousel._consoles.home.origin.y, 0.0001)


## As if [param shelf]'s first game had just been put in from the boxes, read in its console since: returns its id.
func _put_in_first(carousel: Carousel, shelf: AndroidServices.Shelf) -> String:
	carousel._arriving = true
	carousel._arriving_to = shelf.platform_id
	carousel._arriving_from = PackedStringArray(shelf.games.slice(1).map(
		func(had: AndroidServices.Game) -> String: return had.id))
	carousel._new_games._library = carousel._screens.library
	return shelf.games[0].id


func test_on_the_games_screen_the_console_stands_on_the_main_screen_as_chosen_and_behind_as_before_once_alone() -> void:
	var carousel := await _on_games()
	var sequence := carousel._sequence
	assert_bool(sequence.sharp).is_true()
	assert_bool(carousel._consoles.behind).is_false()
	# Turned as on the consoles screen, by default.
	var turned := sequence._animation.find_track(^"Consoles:console_rotation", Animation.TYPE_VALUE)
	var rest: Vector3 = sequence._animation.value_track_interpolate(turned, sequence._moment(&"consoles"))
	assert_vector(carousel._consoles.console_rotation).is_equal_approx(rest, Vector3.ONE * 0.001)
	sequence.pose = &"ready"
	var facing: Vector3 = sequence._animation.value_track_interpolate(turned, sequence._at_s)
	assert_vector(carousel._consoles.console_rotation).is_equal_approx(facing, Vector3.ONE * 0.001)
	assert_vector(facing).is_not_equal(rest)
	SecondScreen._show(false)
	assert_bool(sequence.sharp).is_false()
	assert_bool(carousel._consoles.behind).is_true()
	await Fixtures.wait(self, func() -> bool: return sequence.behind_amount == 0.0)


func test_a_game_launched_leaves_the_lower_screen_by_its_top_then_comes_up_the_main_one_into_its_console() -> void:
	var carousel := await _on_games()
	var sequence := carousel._sequence
	var row := carousel._row
	var main := carousel.get_viewport().get_camera_3d()
	var leave := ConsoleSequence._LEAVE_S
	var alone := sequence._moment(&"black", sequence._animation.length) - sequence._moment(&"launch")
	assert_float(sequence.launch_duration()).is_equal_approx(alone + leave, 0.0001)
	# Leaving, it is lifted in the row: drawn on the lower screen still.
	sequence.launch_at(leave * 0.5, 0.0)
	assert_int(row.standing().mode).is_equal(SelectedStand.Mode.ROW)
	assert_float(row.standing().lift).is_greater(0.0)
	assert_object(row.camera).is_same(SecondScreen.camera)
	# Left, it comes from under the main screen's bottom edge, then sits in its console.
	sequence.launch_at(leave, 0.0)
	assert_int(row.standing().mode).is_equal(SelectedStand.Mode.OUTSIDE)
	var under := StageLens.unproject(main, (row.global_transform * row.standing().at).origin)
	assert_float(under.y).is_greater(carousel.get_viewport().get_visible_rect().size.y)
	sequence.launch_at(sequence.seated_s(), 0.0)
	var seated := sequence._seated_in(carousel._consoles.selected().model as ConsoleModel)
	assert_vector(row.standing().at.origin).is_equal_approx(seated.origin, Vector3.ONE * 0.001)
	sequence.stand(&"games")
	assert_int(row.standing().mode).is_equal(SelectedStand.Mode.ROW)
	assert_float(row.standing().lift).is_zero()


func test_the_consoles_hints_on_the_lower_screen_come_and_go_with_the_title_on_the_main_one() -> void:
	var carousel := await _on_consoles()
	var hints := carousel._console_hints
	var title := carousel._console_title
	await Fixtures.wait(self, func() -> bool: return hints.modulate.a == title.modulate.a and title.modulate.a > 0.0)
	assert_bool(hints.visible).is_true()
	title.modulate.a = 0.25
	await await_idle_frame()
	assert_float(hints.modulate.a).is_equal(0.25)
	title.hide()
	await await_idle_frame()
	assert_bool(hints.visible).is_false()
	title.show()
	await await_idle_frame()
	assert_bool(hints.visible).is_true()
	# Back on one screen, they are the title's again, shown whole within it.
	title.modulate.a = 0.25
	await await_idle_frame()
	SecondScreen._show(false)
	assert_object(hints.get_parent()).is_same(title)
	assert_bool(hints.visible).is_true()
	assert_float(hints.modulate.a).is_equal(1.0)

# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## On the demo server's PS2 shelf the middle box's title shows its game's state, whichever box comes to the middle.

const Fixtures := preload("res://test/screens/fixtures.gd")


## The middle game's state as its title shows it.
static func _title_state(carousel: Carousel) -> StringName:
	return carousel._box_pill._mark.get_bound_arguments()[0]


func test_the_middle_box_s_title_shows_its_game_s_state_whichever_it_is() -> void:
	var carousel := await Fixtures.on_shelf(self)
	var boxes := carousel._boxes
	var states: Array[StringName] = []
	for step in boxes._games.size():
		await Fixtures.wait(self, func() -> bool: return not boxes.is_settling())
		var state := carousel._states.of(boxes.selected_game()).state
		assert_str(_title_state(carousel)).is_equal(state)
		if state not in states:
			states.append(state)
		boxes.step(1)
	assert_int(states.size()).is_greater(1)

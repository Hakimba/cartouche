# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The pictures of the boxes' faces on the demo server's PS2 shelf: the boxes coming into the row with none ask for
## them, and a game's pictures found are printed on its box, and kept with it.

const Fixtures := preload("res://test/screens/fixtures.gd")


func test_boxes_with_no_pictures_ask_for_them_and_those_found_are_printed() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3, "gc": 2})
	var carousel := Fixtures.fresh_carousel(self, device)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.GAMES)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await Fixtures.wait(self, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF)
	var boxes := carousel._boxes
	var middle := boxes.selected_game()
	assert_bool(device.server_art_calls.any(func(keys: PackedStringArray) -> bool:
		return "%s/%d" % [middle.platform_id, middle.id] in keys)).is_true()
	var cover := create_temp_dir("box_scans").path_join("cover.png")
	Image.create_empty(40, 56, false, Image.FORMAT_RGB8).save_png(cover)
	var found := AndroidServices.ServerGame.new({"id": middle.id, "platform_id": middle.platform_id, "cover": cover})
	device.server_art_found.emit(found)
	assert_str(middle.cover).is_equal(cover)
	var scan: TextureRect = boxes._placed[boxes.selected_index()]._print.get_node("Cover/Scan")
	await Fixtures.wait(self, func() -> bool: return scan.visible and scan.texture != null)
	# A label told alone, as each downloaded game's is again at each opening: kept, the faces not read again.
	var label := create_temp_dir("box_scans").path_join("label.png")
	device.server_art_found.emit(AndroidServices.ServerGame.new({"id": middle.id, "platform_id": middle.platform_id,
		"label": label}))
	assert_bool(boxes._reader.is_idle()).is_true()
	assert_str(boxes.selected_game().label).is_equal(label)
	assert_str(boxes.selected_game().cover).is_equal(cover)

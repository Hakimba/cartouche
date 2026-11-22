# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The RomM server's page: the address typed as it is, its code shown once sent beside the code to scan, its polls
## stopped when it is left, an expired code replaced by itself, and from a chip, the carousel going on once paired.

const Fixtures := preload("res://test/screens/fixtures.gd")
const _SCREEN := preload("res://screens/server_screen.tscn")


## A plugin pairing at once with any address, counting the pairings stopped.
class Pairing extends AndroidServices:
	var asked: Array[String] = []
	var stopped := 0

	func server_link() -> ServerLink:
		return ServerLink.new({"state": "none"})

	func pair_server(address: String) -> ServerLink:
		asked.append(address)
		var code := "CODE%04d" % asked.size()
		return ServerLink.new({"ok": true, "state": "waiting", "server": "http://" + address, "plain": true,
			"user_code": code, "page": "http://%s/pair/device" % address,
			"approve": "http://%s/pair/device?user_code=%s" % [address, code]})

	func stop_pairing() -> void:
		stopped += 1


var _android: Pairing
var _page: ServerScreen


func before_test() -> void:
	_android = auto_free(Pairing.new())
	_page = auto_free(_SCREEN.instantiate())
	_page.android = _android
	add_child(_page)
	_page.present()


func test_an_address_is_typed_as_it_is_no_capital_first() -> void:
	# The focus starts on the keyboard's first letter.
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.action(self, &"form_submit")
	assert_array(_android.asked).contains_exactly(["a"])


func test_leaving_while_the_code_waits_stops_the_pairing() -> void:
	var answered: Array = []
	_page.done.connect(func(result: Variant) -> void: answered.append(result))
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.action(self, &"form_submit")
	await Fixtures.wait(self, func() -> bool: return (_page.get_node("%Code") as Label).is_visible_in_tree())
	assert_str((_page.get_node("%Code") as Label).text).is_equal("CODE0001")
	assert_int(_android.stopped).is_equal(0)
	await Fixtures.action(self, &"screen_back")
	assert_int(_android.stopped).is_equal(1)
	assert_int(answered.size()).is_equal(1)


func test_the_code_waits_with_no_button_beside_a_code_to_scan_that_opens_the_page_with_it() -> void:
	await _waiting()
	assert_bool((_page.get_node("%Action") as Control).visible).is_false()
	assert_str((_page.get_node("%Qr") as QrCode).text).is_equal("http://a/pair/device?user_code=CODE0001")
	assert_bool((_page.get_node("%Code") as Control).has_focus()).is_true()


func test_a_code_that_expires_is_replaced_by_a_new_one_for_the_same_address() -> void:
	await _waiting()
	_android.server_link_changed.emit(AndroidServices.ServerLink.new({"state": "expired", "server": "http://a"}))
	await Fixtures.wait(self, func() -> bool: return (_page.get_node("%Code") as Label).text == "CODE0002")
	assert_array(_android.asked).contains_exactly(["a", "a"])
	assert_bool((_page.get_node("%Code") as Label).is_visible_in_tree()).is_true()


func test_opened_from_a_chip_it_answers_true_once_paired_and_from_the_settings_nothing() -> void:
	var answered: Array = []
	_page.done.connect(func(result: Variant) -> void: answered.append(result))
	await _waiting()
	_android.server_link_changed.emit(AndroidServices.ServerLink.new({"state": "paired", "server": "http://a", "games": 3}))
	for frame in 120:
		await await_idle_frame()
	assert_array(answered).is_empty()
	_page.present(ServerScreen.ON_THE_WAY)
	await _waiting()
	_android.server_link_changed.emit(AndroidServices.ServerLink.new({"state": "paired", "server": "http://a", "games": 3}))
	await Fixtures.wait(self, func() -> bool: return not answered.is_empty())
	assert_array(answered).contains_exactly([true])


## The address "a" sent: its code shown.
func _waiting() -> void:
	(_page.get_node("%Naming") as NameEditor).open("", "")
	_page._type_address("")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.action(self, &"form_submit")
	await Fixtures.wait(self, func() -> bool: return (_page.get_node("%Code") as Label).is_visible_in_tree())


func test_a_shortcut_types_its_whole_text_at_the_caret_and_the_next_key_after_it() -> void:
	await _press([JOY_BUTTON_A, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_UP, JOY_BUTTON_A,
		JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A])
	assert_str(_naming().typed()).is_equal("https://za")


func test_the_focus_goes_round_from_the_ends_of_a_row_and_from_the_top_and_bottom_rows() -> void:
	await _press([JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_A, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A])
	assert_str(_naming().typed()).is_equal("pa")
	# Down from the bottom row to the shortcuts, up from them to the bottom row's Space.
	await _press([JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN,
		JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_A, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A])
	assert_str(_naming().typed()).is_equal("pahttps:// ")


func test_a_held_direction_repeats_up_to_the_row_s_end() -> void:
	await Fixtures.hold(self, &"ui_right")
	await Fixtures.wait(self, func() -> bool: return (Fixtures.focus(self) as Button).text == "p")
	for frame in 30:
		await await_idle_frame()
	await Fixtures.hold(self, &"ui_right", false)
	assert_str((Fixtures.focus(self) as Button).text).is_equal("p")


func test_y_erases_l1_and_r1_move_the_caret_where_the_next_key_types_and_start_sends_it() -> void:
	await _press([JOY_BUTTON_A, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A,
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_Y, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_LEFT_SHOULDER,
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_A, JOY_BUTTON_START])
	assert_array(_android.asked).contains_exactly(["eae"])


func _naming() -> NameEditor:
	return _page.get_node("%Naming")


func _press(buttons: Array[JoyButton]) -> void:
	for button in buttons:
		await Fixtures.joypad(self, button)

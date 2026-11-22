# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## One notice for every game of the server whose download ended: games ending while it shows join it, its wait
## starting again; one ending as it leaves waits for the next; what ends while a game is played shows once back.


func _notice() -> ServerNotice:
	var notice: ServerNotice = auto_free(ServerNotice.new())
	add_child(notice)
	return notice


static func _ended(title: String, state := &"ready", platform_id := "ps2") -> AndroidServices.ServerFetch:
	return AndroidServices.ServerFetch.new({"title": title, "platform_id": platform_id, "state": state})


static func _titles(notice: ServerNotice) -> Array[String]:
	var titles: Array[String] = []
	for fetch in notice._told:
		titles.append(fetch.title)
	return titles


## [param notice]'s clock moved on by [param seconds], a tenth at a time.
static func _pass(notice: ServerNotice, seconds: float) -> void:
	for step in roundi(seconds * 10.0):
		notice._process(0.1)


func test_a_game_ending_while_it_shows_joins_it_and_its_wait_starts_again() -> void:
	var notice := _notice()
	notice.tell(_ended("Okami"))
	_pass(notice, 3.0)
	notice.tell(_ended("Metal Gear Solid 3"))
	assert_array(_titles(notice)).is_equal(["Okami", "Metal Gear Solid 3"])
	_pass(notice, ServerNotice.HOLD_S - 0.2)
	assert_bool(notice.visible).is_true()
	_pass(notice, ServerNotice.LEAVE_S + ServerNotice.GAP_S + 0.3)
	assert_array(notice._told).is_empty()


func test_a_game_ending_as_it_leaves_waits_for_the_next() -> void:
	var notice := _notice()
	notice.tell(_ended("Okami"))
	_pass(notice, ServerNotice.ENTER_S + ServerNotice.HOLD_S + 0.1)
	notice.tell(_ended("Ratchet & Clank"))
	assert_array(_titles(notice)).is_equal(["Okami"])
	_pass(notice, ServerNotice.LEAVE_S + ServerNotice.GAP_S + 0.1)
	assert_array(_titles(notice)).is_equal(["Ratchet & Clank"])


func test_what_ends_while_a_game_is_played_shows_as_one_once_back() -> void:
	var notice := _notice()
	var playing: Array[bool] = [true]
	notice.away = func() -> bool: return playing[0]
	notice.tell(_ended("Okami"))
	notice.tell(_ended("Silent Hill 2", &"failed"))
	_pass(notice, 2.0)
	assert_array(notice._told).is_empty()
	playing[0] = false
	_pass(notice, ServerNotice.BACK_S - 0.2)
	assert_array(notice._told).is_empty()
	_pass(notice, 0.3)
	assert_array(_titles(notice)).is_equal(["Okami", "Silent Hill 2"])


func test_off_it_tells_nothing() -> void:
	var notice := _notice()
	notice.on = false
	notice.tell(_ended("Okami"))
	_pass(notice, 1.0)
	assert_array(notice._told).is_empty()
	assert_bool(notice.visible).is_false()


func test_one_game_is_named_several_counted_by_console_beyond_three_and_failures_keep_a_red_line() -> void:
	var notice := _notice()
	var one := notice._content([_ended("Okami"), _ended("Silent Hill 2", &"failed")])
	assert_str(one.head.text).is_equal("Okami")
	assert_str(one.sub.text).is_equal("is downloaded · PS2")
	assert_int(one.failed_line).is_equal(0)
	assert_str(one.lines[0].text).is_equal("Failed: Silent Hill 2")
	var many := notice._content([_ended("Okami"), _ended("Jak"), _ended("Ico"), _ended("Halo", &"ready", "xbox")])
	assert_str(many.head.text).is_equal("4 games downloaded")
	assert_str(many.lines[0].text).is_equal("PS2 3 · Xbox 1")
	assert_int(many.failed_line).is_equal(-1)
	var failed := notice._content([_ended("Okami", &"failed"), _ended("Jak", &"failed")])
	assert_bool(failed.failed).is_true()
	assert_str(failed.head.text).is_equal("2 failures")

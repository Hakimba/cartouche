# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite
## The server's consoles above the ring (the desktop's made-up server): R1 + up climbs to them and B comes back; A adds
## one Cartouche has but the ring does not, with the "+" form without its type line, the console dropping onto the ring,
## then its server games come as the form said; a console on the device, coming or not taken by Cartouche adds nothing.
## While no server is paired, the chip opens the server's page first. With no console at all, "No console"'s second
## button climbs there the same way, B comes back to it, and a console added from there stands on the ring.

const Fixtures := preload("res://test/screens/fixtures.gd")


## A device whose server is none: nothing paired, no games made up.
class Unpaired extends Fixtures.NewDevice:
	func server_shelf() -> ServerShelf:
		return ServerShelf.new({"ok": true, "games": []})


## A device whose pairing is under way: the server's page opens on its code, waiting for the web page.
class CodeWaiting extends Unpaired:
	func server_link() -> AndroidServices.ServerLink:
		return AndroidServices.ServerLink.new({"state": "waiting", "server": "http://a", "user_code": "CODE",
			"page": "http://a/pair/device", "approve": "http://a/pair/device?user_code=CODE"})


func _carousel(device: Fixtures.NewDevice = null) -> Carousel:
	var made := device if device else Fixtures.past_first_launch(self, {"ps2": 3})
	made.players_everywhere = true
	var carousel := await Fixtures.shown(self, made)
	await Fixtures.settled_consoles(self, carousel)
	return carousel


func _up(carousel: Carousel) -> void:
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	await _at_server(carousel)


func _view(carousel: Carousel) -> ServerConsolesView:
	return carousel.get_node("%ServerConsoles")


## Steps to the server's console of [param platform_id].
func _step_to(carousel: Carousel, platform_id: String) -> void:
	for step in 40:
		if _view(carousel).selected().platform_id == platform_id:
			return
		await Fixtures.joypad(self, JOY_BUTTON_DPAD_RIGHT)
	fail("no console %s on the server" % platform_id)


## "No console" shown, down to its second button and A.
func _from_no_console(carousel: Carousel) -> void:
	assert_bool(await Fixtures.on(self, carousel, "NoConsole")).is_true()
	assert_str(Fixtures.focus(self).name).is_equal("Add")
	await Fixtures.action(self, &"ui_down")
	assert_str(Fixtures.focus(self).name).is_equal("Server")
	await Fixtures.joypad(self, JOY_BUTTON_A)


## The server's consoles reached, one selected, taking presses.
func _at_server(carousel: Carousel) -> void:
	await Fixtures.on_screen(self, carousel, Carousel.Screen.SERVER)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel) and _view(carousel).selected() != null)


## Adds GBA from the server, its server games as [param games] says: the folder picked, "Add" pressed.
func _add_gba(carousel: Carousel, device: Fixtures.NewDevice, games: StringName, climbed := false) -> void:
	if not climbed:
		await _up(carousel)
	await _step_to(carousel, "gba")
	assert_bool(_view(carousel).addable()).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(await Fixtures.on(self, carousel, "AddConsole")).is_true()
	var form: AddConsole = carousel.get_node("%Screens/AddConsole")
	assert_bool((form.get_node("%Type") as Control).visible).is_false()
	assert_str(form.platform_id).is_equal("gba")
	assert_str(Fixtures.focus(self).name).is_equal("Folder")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	await Fixtures.wait(self, func() -> bool: return form.setup().has_folder_uri and not (form.get_node("%Add") as Button).disabled)
	while form.server_games != games:
		form._on_server_games_pressed()
	(form.get_node("%Add") as Control).grab_focus()
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_int(device.consoles.get("gba", -1)).is_equal(0)


func test_l1_and_up_climb_from_the_ring_to_the_server_s_consoles_and_b_comes_back() -> void:
	var carousel := await _carousel()
	assert_bool((carousel.get_node("%ShelfChip") as ShelfChip).consoles).is_true()
	await _up(carousel)
	assert_bool(carousel._consoles.visible).is_false()
	await _step_to(carousel, "ps2")
	assert_bool(_view(carousel).addable()).is_false()
	# A on a console already on the device adds nothing.
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_object(Fixtures.shown_screen(carousel)).is_null()
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.CONSOLES)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_bool(carousel._consoles.visible).is_true()


func test_a_console_added_with_none_of_its_games_stays_on_the_ring_and_its_games_screen_shows_the_way_up_to_them() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3})
	device.scanned_games = 0
	device.games = 0
	var carousel := await _carousel(device)
	await _add_gba(carousel, device, &"none")
	await Fixtures.on_screen(self, carousel, Carousel.Screen.CONSOLES)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_str(carousel._shelves[carousel._shelf].platform_id).is_equal("gba")
	assert_bool(carousel._no_games.visible).is_false()
	await Fixtures.press_to(self, carousel, JOY_BUTTON_A, Carousel.Screen.GAMES)
	assert_bool(carousel._row.has_games()).is_false()
	assert_bool(carousel._no_games.visible).is_true()
	assert_bool(carousel._no_games.served()).is_true()
	await Fixtures.press_to(self, carousel, JOY_BUTTON_B, Carousel.Screen.CONSOLES)
	assert_bool(carousel._no_games.visible).is_false()


func test_a_console_added_with_all_its_games_asks_them_all_and_stays_on_the_ring() -> void:
	var device := Fixtures.past_first_launch(self, {"ps2": 3})
	device.scanned_games = 0
	device.games = 0
	var carousel := await _carousel(device)
	await _add_gba(carousel, device, &"all")
	await Fixtures.on_screen(self, carousel, Carousel.Screen.CONSOLES)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_str(carousel._shelves[carousel._shelf].platform_id).is_equal("gba")
	var asked := carousel.android.server_downloads().games.filter(func(fetch: AndroidServices.ServerFetch) -> bool:
		return fetch.platform_id == "gba" and fetch.state in [&"running", &"waiting"])
	assert_int(asked.size()).is_greater(0)


func test_while_no_server_is_paired_the_ring_s_chip_opens_the_server_s_page_and_back_stays_on_the_ring() -> void:
	var device: Unpaired = auto_free(Unpaired.new())
	device.first_launch = false
	device.curtain = true
	device.consoles = {"ps2": 3}
	var carousel := await _carousel(device)
	await Fixtures.with_r1(self, JOY_BUTTON_DPAD_UP)
	assert_bool(await Fixtures.on(self, carousel, "Server")).is_true()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_int(carousel.screen()).is_equal(Carousel.Screen.CONSOLES)


func test_with_no_console_the_second_button_climbs_to_the_server_s_consoles_and_b_comes_back_to_no_console() -> void:
	var carousel := Fixtures.fresh_carousel(self, Fixtures.past_first_launch(self, {}))
	await _from_no_console(carousel)
	await _at_server(carousel)
	assert_object(Fixtures.shown_screen(carousel)).is_null()
	await Fixtures.joypad(self, JOY_BUTTON_B)
	assert_bool(await Fixtures.on(self, carousel, "NoConsole")).is_true()
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))
	assert_str(Fixtures.focus(self).name).is_equal("Add")


func test_with_no_console_and_no_server_paired_the_second_button_pairs_first_then_climbs() -> void:
	var device: CodeWaiting = auto_free(CodeWaiting.new())
	device.first_launch = false
	device.curtain = true
	var carousel := Fixtures.fresh_carousel(self, device)
	await _from_no_console(carousel)
	assert_bool(await Fixtures.on(self, carousel, "Server")).is_true()
	# Given up: "No console" again.
	await Fixtures.joypad(self, JOY_BUTTON_B)
	await _from_no_console(carousel)
	assert_bool(await Fixtures.on(self, carousel, "Server")).is_true()
	# The page follows the app's own plugin: it connected to it before the carousel handed it the device.
	Android.server_link_changed.emit(AndroidServices.ServerLink.new({"state": "paired", "server": "http://a", "games": 3}))
	await Fixtures.on_screen(self, carousel, Carousel.Screen.SERVER)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel))


func test_a_console_added_from_no_console_s_climb_stands_on_the_ring() -> void:
	var device := Fixtures.past_first_launch(self, {})
	device.players_everywhere = true
	device.scanned_games = 0
	device.games = 0
	var carousel := Fixtures.fresh_carousel(self, device)
	await _from_no_console(carousel)
	await _at_server(carousel)
	await _add_gba(carousel, device, &"all", true)
	await Fixtures.on_screen(self, carousel, Carousel.Screen.CONSOLES)
	await Fixtures.wait(self, func() -> bool: return Fixtures.alive(carousel) and Fixtures.shown_screen(carousel) == null)
	assert_str(carousel._shelves[carousel._shelf].platform_id).is_equal("gba")
	assert_bool(carousel._consoles.visible).is_true()


## The form stands its console where the ring stands it, not where the ring went down to while up at the server's.
func test_the_form_opened_from_no_console_s_climb_shows_its_console_as_the_ring_stands_it() -> void:
	var device := Fixtures.past_first_launch(self, {})
	device.players_everywhere = true
	var carousel := Fixtures.fresh_carousel(self, device)
	assert_bool(await Fixtures.on(self, carousel, "NoConsole")).is_true()
	var resting := carousel._consoles.global_transform
	await _from_no_console(carousel)
	await _at_server(carousel)
	await _step_to(carousel, "gba")
	await Fixtures.joypad(self, JOY_BUTTON_A)
	assert_bool(await Fixtures.on(self, carousel, "AddConsole")).is_true()
	var view: RingView = carousel.get_node("%Screens/AddConsole/%Console")
	assert_bool(view._row.global_transform.is_equal_approx(resting)).is_true()

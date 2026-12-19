# SPDX-License-Identifier: GPL-3.0-or-later
extends RefCounted
## What the tests of the screens in front of the carousel share: a device as a first launch finds
## it, the presses the screens take, and where the flow stands.

const CarouselFixtures := preload("res://test/carousel/fixtures.gd")
const Request := CarouselFixtures.Request
const Answer := CarouselFixtures.Answer
## The rule every screen settles whole by (INV-20), shared with the bridge.
const ScreenAgreement := preload("res://dev/screen_agreement.gd")
const NAVIGATION: Array[StringName] = [&"ui_up", &"ui_down", &"ui_left", &"ui_right"]
const _FRAME_MS := 16
## A Thor's screens: as dense, the main one drawing its frame this many pixels a px.
const _THOR_DPI := 369.0
const _THOR_SCALE := 1.125

static var clock := Clock.new()


## The carousel on [param device], the welcome as short as can be, not added yet.
static func carousel_for(suite: GdUnitTestSuite, device: NewDevice) -> Carousel:
	var carousel := CarouselFixtures.new_carousel(suite, device)
	carousel.clock = clock.now
	# Left alone between two presses, the app would rest: these tests keep it awake. Not ready yet,
	# the carousel is reached by its scene.
	(carousel.get_node(^"%Resting") as Resting).stays_awake = true
	return carousel


## A device past its first launch whose library holds [param consoles] (games by platform id, in
## their order; the catalog lists gba before ps2), freed with [param suite]'s test.
static func past_first_launch(suite: GdUnitTestSuite, consoles: Dictionary[String, int]) -> NewDevice:
	var made: NewDevice = suite.auto_free(NewDevice.new())
	made.first_launch = false
	made.curtain = true
	made.consoles = consoles
	return made


## A carousel on [param device] (a PS2 and a GameCube library by default, whose games the demo server holds too),
## gone up from the first console's games to the shelf of their boxes, the climb over.
static func on_shelf(suite: GdUnitTestSuite, device: NewDevice = null) -> Carousel:
	if device == null:
		device = past_first_launch(suite, {"ps2": 3, "gc": 2})
	var carousel := fresh_carousel(suite, device)
	await wait(suite, func() -> bool: return alive(carousel))
	await joypad(suite, JOY_BUTTON_A)
	await on_screen(suite, carousel, Carousel.Screen.GAMES)
	await with_r1(suite, JOY_BUTTON_DPAD_UP)
	await wait(suite, func() -> bool: return carousel.screen() == Carousel.Screen.SHELF and not carousel._climb.is_moving())
	return carousel


## Once the consoles and the ring putting the consoles in order have stopped moving: the
## selected console's shelf is shown behind.
static func settled_consoles(suite: GdUnitTestSuite, carousel: Carousel) -> void:
	suite.assert_bool(await until(suite, func() -> bool:
		return not carousel._consoles.is_settling() and not carousel._order.is_busy() \
			and not (carousel.get_node("%Screens/Settings") as SettingsMenu).is_processing())).is_true()
	await suite.await_idle_frame()


## [method carousel_for], added to [param suite]; not waited for.
static func fresh_carousel(suite: GdUnitTestSuite, device: NewDevice) -> Carousel:
	var carousel := carousel_for(suite, device)
	suite.add_child(carousel)
	return carousel


## [method fresh_carousel], once it shows its consoles.
static func shown(suite: GdUnitTestSuite, device: NewDevice) -> Carousel:
	var carousel := fresh_carousel(suite, device)
	await wait(suite, func() -> bool: return carousel.is_shown())
	return carousel


## Frames until [param carousel] is on [param screen]; the test fails when it never is.
static func on_screen(suite: GdUnitTestSuite, carousel: Carousel, screen: Carousel.Screen) -> void:
	await wait(suite, func() -> bool: return carousel.screen() == screen)


## Joypad [param button] pressed, then frames until [param carousel] is on [param screen].
static func press_to(suite: GdUnitTestSuite, carousel: Carousel, button: JoyButton, screen: Carousel.Screen) -> void:
	await joypad(suite, button)
	await on_screen(suite, carousel, screen)


## Frames until [param carousel] stops moving: no screen coming or going, no properties or launch under way.
static func settled(suite: GdUnitTestSuite, carousel: Carousel) -> void:
	await wait(suite, func() -> bool:
		return not carousel._properties._holding() and not carousel._game_launch.is_busy() \
			and carousel.screen() not in [Carousel.Screen.ENTERING, Carousel.Screen.LEAVING])
	await suite.await_idle_frame()


## On the form, the focus on the type, chooses [param platform_id].
static func choose_type(suite: GdUnitTestSuite, carousel: Carousel, platform_id := "ps2") -> void:
	suite.assert_str(focus(suite).name).is_equal("Type")
	await joypad(suite, JOY_BUTTON_A)
	await choose_in_list(suite, carousel, platform_id)


## The catalog's name of [param platform_id]; fails the test when there is none.
static func platform_name(device: NewDevice, platform_id: String) -> String:
	for platform in device.catalog.platforms:
		if platform.id == platform_id:
			return platform.name
	assert(false, "no platform " + platform_id)
	return ""


## [param device]'s carousel on the form adding a console, the curtain allowed; with
## [param chosen], the PS2 and its first emulator chosen, the focus on the folder.
static func on_form(suite: GdUnitTestSuite, device: NewDevice, chosen := true) -> Carousel:
	device.curtain = true
	var carousel := fresh_carousel(suite, device)
	suite.assert_bool(await on(suite, carousel, "ButtonStyle")).is_true()
	await joypad(suite, JOY_BUTTON_A)
	await choose_initial_region(suite, carousel)
	suite.assert_bool(await on(suite, carousel, "NoConsole")).is_true()
	await joypad(suite, JOY_BUTTON_A)
	suite.assert_bool(await on(suite, carousel, "AddConsole")).is_true()
	if chosen:
		await choose_console(suite, carousel, device)
	return carousel


static func choose_initial_region(suite: GdUnitTestSuite, carousel: Carousel, region := "") -> void:
	suite.assert_bool(await on(suite, carousel, "PreferredRegion")).is_true()
	var screen := carousel.get_node("%Screens/PreferredRegion") as CardChoiceScreen
	var index := screen._choices.find(region)
	(screen._cards.get_child(index) as Control).grab_focus()
	await joypad(suite, JOY_BUTTON_A)


## On the form just opened (the focus on the type), chooses [param platform_id] and its first
## emulator; the focus ends on the folder.
static func choose_console(suite: GdUnitTestSuite, carousel: Carousel, device: NewDevice, platform_id := "ps2") -> void:
	await choose_type(suite, carousel, platform_id)
	await action(suite, &"ui_down")
	await joypad(suite, JOY_BUTTON_A)
	await choose_in_list(suite, carousel, device.installed_players(platform_id)[0].id)
	await action(suite, &"ui_down")
	suite.assert_str(focus(suite).name).is_equal("Folder")


## The screen in front of [param carousel] now; none once the carousel took over.
static func shown_screen(carousel: Carousel) -> Control:
	for screen: Control in carousel.get_node("%Screens").get_children():
		if screen.is_visible_in_tree() and not screen.is_queued_for_deletion():
			return screen
	return null


## Whether [param carousel] comes to show the screen [param screen_name], laid out (its containers
## sort the frame after it shows, as a person would see it).
static func on(suite: GdUnitTestSuite, carousel: Carousel, screen_name: String) -> bool:
	var came := await until(suite, func() -> bool:
		var screen := shown_screen(carousel)
		return screen != null and screen.name == screen_name)
	await suite.await_idle_frame()
	return came


## [method until] [param condition] holds; the test fails when it never does.
static func wait(suite: GdUnitTestSuite, condition: Callable) -> void:
	suite.assert_bool(await until(suite, condition)).is_true()


## Frames until [param condition] holds, four seconds of the game's time at most (not the machine's, which load
## stretches); whether it did.
static func until(suite: GdUnitTestSuite, condition: Callable) -> bool:
	var waited := 0.0
	while waited < 4.0:
		if condition.call():
			return true
		await suite.await_idle_frame()
		waited += suite.get_process_delta_time()
	return condition.call()


## [method until] for what a worker thread reads, in the machine's time while a headless run's frames go faster:
## twelve seconds at most of both the game's time and the machine's.
static func until_read(suite: GdUnitTestSuite, condition: Callable) -> bool:
	var waited := 0.0
	var end := Time.get_ticks_msec() + 12000
	while waited < 12.0 or Time.get_ticks_msec() < end:
		if condition.call():
			return true
		await suite.await_idle_frame()
		waited += suite.get_process_delta_time()
	return condition.call()


## Forty moves drawn by [param random] on [param carousel]'s screen [param screen_name], once it
## shows and nothing of the carousel shows over it (the page is one the under-page oracle evaluates): after each,
## exactly one control of that screen has the focus, visible and whole in view (INV-20).
static func wander(suite: GdUnitTestSuite, carousel: Carousel, screen_name: String, random: RandomNumberGenerator) -> void:
	suite.assert_bool(await on(suite, carousel, screen_name)).is_true()
	await until(suite, func() -> bool: return focus(suite) != null and in_view(focus(suite)))
	# Nothing of the carousel shows over the page, and the check really looked at this page.
	await until(suite, func() -> bool: return shown_under_page(carousel).is_empty())
	suite.assert_str(shown_under_page(carousel)).is_empty()
	suite.assert_str(checked_page(carousel)).is_equal(screen_name)
	for move in 40:
		await action(suite, NAVIGATION[random.randi() % NAVIGATION.size()])
		var focused := focus(suite)
		suite.assert_object(focused).is_not_null()
		if focused == null:
			return
		suite.assert_bool(focused.is_visible_in_tree()).is_true()
		suite.assert_bool(in_view(focused)).is_true()
		suite.assert_bool(shown_screen(carousel).is_ancestor_of(focused)).is_true()


## Whether a person can act on [param carousel] now (INV-20): the focus is on a control seen (no ancestor fully
## faded) that takes presses, inside the screen in front when one shows, and the screen holding no press;
## or no screen is in front and the carousel, shown, no game in the air nor being put in and processing, or its ring
## takes the presses.
static func alive(carousel: Carousel) -> bool:
	if not (carousel.get_node("Backdrop") as CanvasLayer).visible:
		return false
	var screen := shown_screen(carousel)
	var focused := carousel.get_viewport().gui_get_focus_owner()
	if focused != null and focused.is_visible_in_tree() and focused.can_process() and ScreenAgreement.seen(focused):
		return screen == null or (screen.is_ancestor_of(focused) and not screen.call(&"holds_presses"))
	return screen == null and ((carousel.is_shown() and not carousel._toss.is_busy() and not carousel._put_in.is_busy()
		and not carousel._close_up.is_moving() and not carousel._game_close_up.is_moving()
		and not carousel._ring_climb.is_moving() and not carousel._loot.is_playing()
		and carousel.is_visible_in_tree() and carousel.can_process()) or carousel._order.is_open())


## What [param carousel] still draws of its own screens while a page is in front of it and settled (INV-20): the rail (any
## of it), the console's name, the games' logo, title pill and hints are under the page, not drawn beside it; empty when
## none, or when no page is in front, or it still moves.
static func shown_under_page(carousel: Carousel) -> String:
	var page := checked_page(carousel)
	if page.is_empty():
		return ""
	var parts := ScreenAgreement.shown(carousel)
	var stray: Array[String] = []
	# The rail is in the way as soon as any of it is drawn: a rail half sunk by an interrupted transition is stray too.
	var rail := carousel._rail
	if rail.is_visible_in_tree() and (rail.sunk < 1.0 or rail.ground_alpha > 0.0):
		stray.append("rail")
	for part: String in ["console_title", "games_logo", "title_pill", "games_hints"]:
		if parts[part]:
			stray.append(part)
	return "" if stray.is_empty() else "%s over %s" % [", ".join(stray), page]


## The name of the page [method shown_under_page] checks now: one in front of [param carousel], settled; empty when none is, it
## takes no press yet, or the carousel still moves, and nothing is checked.
static func checked_page(carousel: Carousel) -> String:
	var page := shown_screen(carousel)
	if page == null or page.call(&"holds_presses") or carousel._sequence.is_processing():
		return ""
	return page.name


## Whether [param control] shows whole: inside the screen and inside every scrolling container holding it.
static func in_view(control: Control) -> bool:
	var rect := control.get_global_rect()
	var node: Node = control
	while node is Control:
		if node is ScrollContainer and not (node as Control).get_global_rect().encloses(rect):
			return false
		node = node.get_parent()
	return control.get_viewport_rect().encloses(rect)


## Chooses the platform or player [param id] in the chooser the form of [param carousel] shows now.
static func choose_in_list(suite: GdUnitTestSuite, carousel: Carousel, id: String) -> void:
	var list: StudioChooser = carousel.get_node("%Screens/AddConsole/%Choice")
	suite.assert_bool(await until(suite, func() -> bool: return list.visible)).is_true()
	await suite.await_idle_frame()
	var at := list.ids().find(id)
	suite.assert_int(at).is_greater_equal(0)
	list.rows()[at].grab_focus()
	suite.assert_int(list.focused()).is_equal(at)
	await joypad(suite, JOY_BUTTON_A)


static func focus(suite: GdUnitTestSuite) -> Control:
	return suite.get_viewport().gui_get_focus_owner()


## Whether a press of joypad button [param button] is the action [param name] for the input map now.
static func presses(button: JoyButton, name: StringName) -> bool:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event.is_action_pressed(name)


## A press of joypad button [param button], as the device sends it, to whatever has the focus;
## returns once [param suite] is a frame on.
static func joypad(suite: GdUnitTestSuite, button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	await _press(suite, event)


## A trigger (L2 or R2) on [param axis] pushed all the way, then let go a frame later, as a button presses: the press
## lands where the walk looked. (A trigger held on through a transition that took its push presses once it ends, as a
## stick held does: not a button's press, which the walk's model is about.)
static func trigger(suite: GdUnitTestSuite, axis: JoyAxis) -> void:
	for value: float in [1.0, 0.0]:
		var motion := InputEventJoypadMotion.new()
		motion.axis = axis
		motion.axis_value = value
		Input.parse_input_event(motion)
		Input.flush_buffered_events()
		await suite.await_idle_frame()


## Joypad [param button] pressed while R1 is held, as the shelf of boxes is gone up to (up) and left (down).
static func with_r1(suite: GdUnitTestSuite, button: JoyButton) -> void:
	await hold_r1(suite)
	await joypad(suite, button)
	await hold_r1(suite, false)


## R1 held down, or let go when not [param pressed]; returns a frame on.
static func hold_r1(suite: GdUnitTestSuite, pressed := true) -> void:
	var held := InputEventJoypadButton.new()
	held.button_index = JOY_BUTTON_RIGHT_SHOULDER
	await _send(suite, held, pressed)


## A press of [param name], through the whole input path (focus navigation included).
static func action(suite: GdUnitTestSuite, name: StringName) -> void:
	var event := InputEventAction.new()
	event.action = name
	await _press(suite, event)


## From the consoles screen, the form adding one more console: up held turns the "+" ball into its
## button, A opens the form.
static func open_add_console(suite: GdUnitTestSuite, carousel: Carousel) -> void:
	await hold(suite, &"ui_up")
	await joypad(suite, JOY_BUTTON_A)
	await hold(suite, &"ui_up", false)
	suite.assert_bool(await on(suite, carousel, "AddConsole")).is_true()


## [param name] held down, or let go when not [param pressed]; returns a frame on.
static func hold(suite: GdUnitTestSuite, name: StringName, pressed := true) -> void:
	var event := InputEventAction.new()
	event.action = name
	await _send(suite, event, pressed)


## The time fingers are read at in tests ([member Carousel.clock]): it moves a frame's worth with
## each touch event the helpers below send, and as long as a finger is held, so that a tap, a long
## press or a swipe reads the same on any machine.
class Clock:
	var ms := 0

	func now() -> int:
		return ms


## A finger on the screen at [param points]' first (in the screen's own pixels, the window being
## another size), moved through the others a frame apart, then lifted after [param held_s] seconds
## more.
static func touch(suite: GdUnitTestSuite, points: Array[Vector2], held_s := 0.0) -> void:
	await finger(suite, points[0], true)
	for point: Vector2 in points.slice(1):
		await finger_to(suite, point)
	if held_s > 0.0:
		clock.ms += int(held_s * 1000.0)
		# A frame for the long press to be seen.
		await suite.await_idle_frame()
	await finger(suite, points[-1], false)


## The lower screen of a dual-screen device opened as a Thor's has it: its canvas the one its density gives there, not
## the one of the tests' window, a few pixels wide.
static func open_lower() -> void:
	SecondScreen.open(false)
	var view := SecondScreen.viewport
	view.size_2d_override = SecondScreen.canvas_of(view.size, SecondScreen.pixels_per_px(_THOR_DPI, _THOR_SCALE, _THOR_DPI))


## [method touch], on the lower screen of a dual-screen device: [param points] in px of its stage, told as the plugin
## tells them, in pixels of the screen's surface.
static func lower_touch(suite: GdUnitTestSuite, points: Array[Vector2], held_s := 0.0) -> void:
	await lower_finger(suite, points[0], &"pressed")
	for point: Vector2 in points.slice(1):
		await lower_finger(suite, point, &"moved")
	if held_s > 0.0:
		clock.ms += int(held_s * 1000.0)
		await suite.await_idle_frame()
	await lower_finger(suite, points[-1], &"released")


## A finger [param kind] (`pressed`, `moved`, `released` or `canceled`) at [param at] on the lower screen.
static func lower_finger(suite: GdUnitTestSuite, at: Vector2, kind: StringName) -> void:
	var view := SecondScreen.viewport
	var pixels := Vector2i((at * Vector2(view.size) / Vector2(view.size_2d_override)).round())
	clock.ms += _FRAME_MS
	SecondScreen._touched(AndroidWire.Touch.new({"kind": kind, "finger": 0, "x": pixels.x, "y": pixels.y}))
	await suite.await_idle_frame()


## The finger [param index] put down ([param down]) or lifted at [param at], in the screen's own
## pixels; lifted [param canceled], the system took the touch back.
static func finger(suite: GdUnitTestSuite, at: Vector2, down: bool, index := 0, canceled := false) -> void:
	var event := InputEventScreenTouch.new()
	event.position = suite.get_tree().root.get_final_transform() * at
	event.pressed = down
	event.index = index
	event.canceled = canceled
	clock.ms += _FRAME_MS
	Input.parse_input_event(event)
	await suite.await_idle_frame()


## The finger, down, moved to [param to], in the screen's own pixels.
static func finger_to(suite: GdUnitTestSuite, to: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.position = suite.get_tree().root.get_final_transform() * to
	clock.ms += _FRAME_MS
	Input.parse_input_event(event)
	await suite.await_idle_frame()


## A press of the Enter key.
static func enter(suite: GdUnitTestSuite) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ENTER
	await _press(suite, event)


## The app put aside, as Android does for another app.
static func pause(suite: GdUnitTestSuite) -> void:
	suite.get_tree().root.propagate_notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await suite.await_idle_frame()


## The app back to the front, as after an Android screen.
static func resume(suite: GdUnitTestSuite) -> void:
	suite.get_tree().root.propagate_notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await suite.await_idle_frame()


static func _press(suite: GdUnitTestSuite, event: InputEvent) -> void:
	for pressed: bool in [true, false]:
		await _send(suite, event, pressed)


static func _send(suite: GdUnitTestSuite, event: InputEvent, pressed: bool) -> void:
	var sent: InputEvent = event.duplicate()
	sent.set(&"pressed", pressed)
	Input.parse_input_event(sent)
	Input.flush_buffered_events()
	await suite.await_idle_frame()


## A device just installed on: no settings, no library, the curtain not allowed, one PS2
## emulator installed (none for any other platform, unless [member players_everywhere]), and a
## folder of [member games] games to pick ([member scanned_games] once added). Its library holds
## the [member consoles] set up. Counts what it is asked; answers as [member answers] and [member failures] script.
class NewDevice extends CarouselFixtures.Scripted:
	var first_launch := true
	## The button style and the preferred region stored, as the settings send them; none when empty.
	var button_style := ""
	var preferred_region := ""
	## Whether the selected game floats, as the settings send it.
	var games_float := false
	## Whether the games stand in a straight line on a screen whose shelf is an arc, as the settings send it.
	var games_in_line := false
	## The backdrop and whether its pixel veil moves, as the plugin reads them at start: a fresh install's by default.
	var chosen_backdrop := &"light"
	var pixel_veil := true
	## The two settings of the server's games, as stored.
	var notifications := true
	var after_download := &"wait"
	## How a dual-screen device shows the console over its games, as stored.
	var console_pose := &"angled_open"
	## Whether the lower screen is used, as stored.
	var lower_screen := true
	## The regions the plugin takes, as the settings send them.
	var preferred_regions := PackedStringArray(["Europe", "North America", "Japan"])
	## The language stored (empty: the device's) and those the plugin takes, as the settings send them.
	var language := ""
	var languages := PackedStringArray(Locale.NAMES.keys())
	## Whether the library already has games (the desktop demo's, set up nowhere).
	var has_games := false
	## Why the stored library could not be read, as the plugin tells it at start; none when it could.
	var load_problem := ""
	## The platforms set up, by id, with how many games each has.
	var consoles: Dictionary[String, int] = {}
	## Choices of [member consoles] other than the usual ones (sub-folders, discs grouped, ARMSX2), by id.
	var setups: Dictionary[String, Dictionary] = {}
	var console_variants: Dictionary[String, String] = {}
	## The platforms whose folder access is gone.
	var lost_folders: Array[String] = []
	var players_everywhere := false
	var curtain := false
	var games := 55
	var scanned_games := 55
	var players: Array[Dictionary] = [{"id": "ps2.armsx2", "name": "ps2 - ARMSX2 (Refresh/GitHub)",
		"emulator_name": "ARMSX2 (Refresh/GitHub)", "extensions": PackedStringArray(["iso", "chd", "bin"])}]
	## The values saved for each setting, by its key, in order ([method saves]).
	var saved: Dictionary[StringName, Array] = {}
	## The consoles placed, each as `[platform id, gap]`.
	var placed: Array[Array] = []
	## The order the consoles are in, as placing answers it.
	var order := PackedStringArray()
	var previews: Array[AndroidServices.PlatformSetup] = []
	var previewed_platforms: Array[String] = []
	var set_up: Array[AndroidServices.PlatformSetup] = []
	var scans := 0
	var removed: Array[String] = []
	var setting_opened := false
	var tables_prepared: Array[String] = []
	## The images every game's label can show, as the plugin lists them:
	## `{"region", "source", "source_name", "path"?}`.
	var variants: Array[Dictionary] = []
	var art_focus_calls: Array[PackedStringArray] = []
	## The boxes whose pictures were asked for, each ask's games as `platform/id`.
	var server_art_calls: Array[PackedStringArray] = []
	## The images chosen for a label, in order, each as `source/region`.
	var chosen_labels: Array[String] = []
	## The picture of the user's own [method pick_label_picture] answers with: this size, drawn in
	## two halves (red, then blue) at [member picture_path]; when its request is scripted to fail, none, for
	## [member picture_failure].
	var picture_size := Vector2i(64, 48)
	var picture_failure := &"cancelled"
	## Whether the picture answered is one the app then cannot read.
	var picture_unreadable := false
	var picture_path := "user://picked.png"
	## The framings kept with [method keep_own_label], as `{"zoom", "centre", "proportion"}`, in order.
	var kept_framings: Array[Dictionary] = []
	## How many launches were asked for ([method check_launch] is a launch's first call).
	var launches := 0
	## The names given with [method rename_game], in order.
	var names_given: Array[String] = []
	## The orders the consoles were put in ([method order_consoles]), in turn.
	var orders: Array[PackedStringArray] = []
	## The consoles read again, entered and the games left, in turn, and the games not seen yet as the plugin sends them.
	var refreshed: Array[String] = []
	var entered: Array[String] = []
	var left: Array[String] = []
	var arrivals := {"unseen": PackedStringArray(), "announced": {}}
	## The names kept by [method rename_game], by game id, as the library sends them.
	var names: Dictionary[String, String] = {}
	## The library as last sent.
	var _sent := ""
	## One more at each write, as the plugin counts them.
	var _revision := 0

	func _init() -> void:
		super()
		catalog = AndroidServices.CatalogSummary.new(DesktopPlugin.demo("catalog"))

	func _ready() -> void:
		pass

	func is_available() -> bool:
		return true

	## A frame after it is asked for, as the plugin answers: after the scene's first frame.
	func settings() -> AndroidServices.SettingsAnswer:
		await _frames(1)
		# The desktop stand-in puts a download in by itself as the plugin does, by the stored setting.
		_plugin.call(&"saveSetting", 0, "after_download", String(after_download))
		var answer := {"ok": true, "first_launch": first_launch, "games_float": games_float, "pixel_veil": pixel_veil,
			"games_in_line": games_in_line, "preferred_regions": preferred_regions, "languages": languages,
			"notifications": notifications, "after_download": after_download,
			"console_pose": console_pose, "lower_screen": lower_screen}
		if button_style:
			answer["button_style"] = button_style
		if preferred_region:
			answer["preferred_region"] = preferred_region
		if language:
			answer["language"] = language
		return AndroidServices.SettingsAnswer.new(answer)

	func backdrop() -> AndroidServices.BackdropAnswer:
		return AndroidServices.BackdropAnswer.new({"backdrop": chosen_backdrop, "pixel_veil": pixel_veil})

	func library() -> AndroidServices.LibraryAnswer:
		await _frames(1)
		if has_games:
			return AndroidServices.LibraryAnswer.new({"ok": true, "library": DesktopPlugin.demo("library")})
		var answer := {"ok": true, "library": _library(), "arrivals": arrivals.duplicate(true)}
		if load_problem:
			answer["load_problem"] = load_problem
		return AndroidServices.LibraryAnswer.new(_told(answer))

	func current_library() -> AndroidServices.LibraryAnswer:
		var answer := await _answer(Request.CURRENT_LIBRARY, 3)
		if answer["ok"]:
			answer["library"] = _library()
		return AndroidServices.LibraryAnswer.new(_told(answer))

	func curtain_allowed() -> bool:
		return curtain

	## The made-up server's consoles, those of [member consoles] on the device.
	func server_consoles() -> AndroidServices.ServerConsoles:
		var answer := await super()
		for console in answer.consoles:
			if console.has_platform_id and console.platform_id in consoles:
				console.stands = &"on_device"
			elif console.stands == &"on_device":
				console.stands = &"addable"
		return answer

	func request_curtain_permission() -> AndroidServices.Result:
		setting_opened = true
		return AndroidServices.Result.new(await _answer(Request.CURTAIN))

	## Kept as the plugin keeps it, in the field of its key, unless the save of that key is scripted to fail.
	func save_setting(key: StringName, value: Variant) -> AndroidServices.Result:
		saved.get_or_add(key, [])
		saved[key].append(value)
		var answer := await _answer(save_of(key))
		if answer["ok"]:
			set(&"chosen_backdrop" if key == &"backdrop" else key, value)
		return AndroidServices.Result.new(answer)

	## The values saved for the setting [param key], in order.
	func saves(key: StringName) -> Array:
		return saved.get(key, [])

	## Places as the plugin does, answering as it sends it: `not_in_library` for a console not set up or without games,
	## `gap_out_of_range`, else the whole order and the library's revision one more, as the placing writes it.
	func place_console(platform_id: String, gap: int) -> AndroidServices.Placed:
		placed.append([platform_id, gap])
		var others := Array(order).filter(func(id: String) -> bool: return id != platform_id)
		var answer := {"ok": true}
		if platform_id not in consoles:
			answer = {"ok": false, "code": "not_in_library", "detail": "No console %s in the library to place" % platform_id}
		elif gap < 0 or gap > others.size():
			answer = {"ok": false, "code": "gap_out_of_range", "detail": "No gap %d among %d other consoles" % [gap, others.size()]}
		else:
			others.insert(gap, platform_id)
			order = PackedStringArray(others)
			answer["order"] = order
		return AndroidServices.Placed.new(_told(answer, true))

	func installed_players(platform_id: String) -> Array[AndroidServices.Player]:
		var found: Array[AndroidServices.Player] = []
		if platform_id != "ps2" and not players_everywhere:
			return found
		for player in players:
			found.append(AndroidServices.Player.new(player))
		return found

	func pick_folder() -> AndroidServices.Pick:
		var answer := await _answer(Request.PICK_FOLDER)
		if answer["ok"]:
			answer["folder"] = {"uri": "content://tree/card%3AROMs%2Fps2", "name": "ps2", "volume": "card",
				"folders": PackedStringArray(["ROMs", "ps2"])}
		return AndroidServices.Pick.new(answer)

	func prepare_tables(platform_id: String) -> void:
		tables_prepared.append(platform_id)

	func preview_platform(platform_id: String, setup: AndroidServices.PlatformSetup) -> AndroidServices.PreviewAnswer:
		previewed_platforms.append(platform_id)
		previews.append(setup)
		var answer := await _answer(Request.PREVIEW)
		if answer["ok"]:
			answer["report"] = {"games": games}
		return AndroidServices.PreviewAnswer.new(answer)

	func set_up_platform(platform_id: String, setup: AndroidServices.PlatformSetup) -> AndroidServices.LibraryAnswer:
		set_up.append(setup)
		var answer := await _answer(Request.SET_UP)
		if answer["ok"]:
			consoles[platform_id] = consoles.get(platform_id, 0)
			setups[platform_id] = setup.to_wire()
			if not setup.variant_id.is_empty():
				console_variants[platform_id] = setup.variant_id
			answer["library"] = _library()
		return AndroidServices.LibraryAnswer.new(_told(answer, true))

	func scan_platform(platform_id: String) -> AndroidServices.ScanAnswer:
		scans += 1
		var answer := await _answer(Request.SCAN)
		if not answer["ok"]:
			return AndroidServices.ScanAnswer.new(answer)
		consoles[platform_id] = scanned_games
		return AndroidServices.ScanAnswer.new(_told({"ok": true, "library": _library(), "report": {"games": scanned_games},
			"arrivals": arrivals.duplicate(true)}, true))

	func remove_platform(platform_id: String) -> AndroidServices.LibraryAnswer:
		var answer := await _answer(Request.REMOVE)
		if answer["ok"]:
			removed.append(platform_id)
			consoles.erase(platform_id)
			console_variants.erase(platform_id)
			answer["library"] = _library()
			answer["arrivals"] = arrivals.duplicate(true)
		return AndroidServices.LibraryAnswer.new(_told(answer, true))

	func persisted_folders() -> AndroidServices.FolderList:
		var folders: Array[Dictionary] = []
		for platform_id in consoles:
			if platform_id in lost_folders:
				continue
			folders.append({"uri": _folder_uri(platform_id), "name": platform_id, "volume": "card",
				"folders": PackedStringArray(["ROMs", platform_id])})
		return AndroidServices.FolderList.new({"ok": true, "folders": folders})

	func battery() -> AndroidServices.Battery:
		return AndroidServices.Battery.new({"level_percent": 99, "plugged": false})

	func art_focus(games_on_screen: Array[AndroidServices.Game]) -> void:
		var ids := PackedStringArray()
		for selected in games_on_screen:
			ids.append(selected.id)
		art_focus_calls.append(ids)

	func server_art(boxes: Array[AndroidServices.ServerGame]) -> void:
		var keys := PackedStringArray()
		for game in boxes:
			keys.append("%s/%d" % [game.platform_id, game.id])
		server_art_calls.append(keys)

	func select_game(_game: AndroidServices.Game) -> AndroidServices.Result:
		return AndroidServices.Result.new({"ok": true})

	# Both answer a few frames later, as the plugin does.
	func label_variants(_game: AndroidServices.Game) -> AndroidServices.LabelVariants:
		var answer := await _answer(Request.LABEL_VARIANTS, 3)
		if answer["ok"]:
			answer["variants"] = variants
		return AndroidServices.LabelVariants.new(answer)

	func choose_label(game: AndroidServices.Game, region: String, source: String) -> AndroidServices.ArtAnswer:
		chosen_labels.append(source + "/" + region)
		var answer := await _answer(Request.CHOOSE_LABEL, 3)
		if answer["ok"]:
			answer["art"] = {"game_id": game.id, "path": "chosen.jpg"}
		return AndroidServices.ArtAnswer.new(answer)

	func pick_label_picture() -> AndroidServices.LabelPicture:
		var answer := await _answer(Request.PICK_LABEL_PICTURE, 3)
		if not answer["ok"]:
			return AndroidServices.LabelPicture.new({"ok": false, "code": picture_failure, "detail": "no picture"})
		var image := Image.create_empty(picture_size.x, picture_size.y, false, Image.FORMAT_RGB8)
		image.fill(Color.RED)
		var half := picture_size.x >> 1
		image.fill_rect(Rect2i(half, 0, picture_size.x - half, picture_size.y), Color.BLUE)
		image.save_png(picture_path)
		var path := "user://no-such-picture.png" if picture_unreadable else picture_path
		return AndroidServices.LabelPicture.new({"ok": true, "path": ProjectSettings.globalize_path(path),
			"width": picture_size.x, "height": picture_size.y})

	func keep_own_label(game: AndroidServices.Game, framing: LabelFraming) -> AndroidServices.ArtAnswer:
		kept_framings.append({"zoom": framing.zoom, "centre": framing.centre, "proportion": framing.proportion})
		var answer := await _answer(Request.KEEP_OWN_LABEL, 3)
		if answer["ok"]:
			# The kept image: the picture itself will do.
			answer["art"] = {"game_id": game.id, "path": ProjectSettings.globalize_path(picture_path)}
		return AndroidServices.ArtAnswer.new(_told(answer, true))

	func check_launch(_game: AndroidServices.Game, _disc: int) -> AndroidServices.LaunchCheck:
		launches += 1
		return AndroidServices.LaunchCheck.new({"ok": false, "code": AndroidServices.Result.UNAVAILABLE})

	## Puts [member consoles] in [param platform_ids]' order, as the library sends them from then on.
	func order_consoles(platform_ids: PackedStringArray) -> AndroidServices.Result:
		orders.append(platform_ids)
		var answer := await _answer(Request.ORDER_CONSOLES, 3)
		if answer["ok"]:
			var ordered: Dictionary[String, int] = {}
			for platform_id in platform_ids:
				ordered[platform_id] = consoles[platform_id]
			ordered.merge(consoles)
			consoles = ordered
		return AndroidServices.Result.new(_told(answer, true))

	## Keeps a name as `DisplayName.of` and `Library.withDisplayName` do: one line, single spaces,
	## trimmed, 80 characters at most; blank or the game's own title, no name.
	func rename_game(game: AndroidServices.Game, shown: String) -> AndroidServices.Renamed:
		names_given.append(shown)
		var answer := await _answer(Request.RENAME_GAME, 3)
		if answer["ok"]:
			var kept := _display_name(shown)
			var original := game.own_title()
			answer["title"] = kept if kept else original
			if kept and kept != original:
				answer["original_title"] = original
				names[game.id] = kept
			else:
				names.erase(game.id)
		return AndroidServices.Renamed.new(_told(answer, true))

	## [member consoles] as they now stand, with the library only when it changed since last sent, and [member arrivals].
	func refresh_platform(platform_id: String) -> AndroidServices.RefreshAnswer:
		refreshed.append(platform_id)
		var answer := await _answer(Request.REFRESH_PLATFORM, 3)
		var changed := false
		if answer["ok"]:
			var before := _sent
			var now := _library()
			changed = _sent != before
			if changed:
				answer["library"] = now
			answer["arrivals"] = arrivals.duplicate(true)
		return AndroidServices.RefreshAnswer.new(_told(answer, changed))

	func enter_console(platform_id: String) -> AndroidServices.ArrivalsAnswer:
		entered.append(platform_id)
		var answer := await _answer(Request.ENTER_CONSOLE, 3)
		if answer["ok"]:
			var announced: Dictionary = arrivals["announced"]
			announced.erase(platform_id)
			answer["arrivals"] = arrivals.duplicate(true)
		return AndroidServices.ArrivalsAnswer.new(_told(answer))

	func leave_game(game: AndroidServices.Game) -> AndroidServices.ArrivalsAnswer:
		left.append(game.id)
		var answer := await _answer(Request.LEAVE_GAME, 3)
		if answer["ok"]:
			var unseen: PackedStringArray = arrivals["unseen"]
			unseen.erase(game.id)
			arrivals["unseen"] = unseen
			answer["arrivals"] = arrivals.duplicate(true)
		return AndroidServices.ArrivalsAnswer.new(_told(answer))

	## [param answer] with the library's revision, one more when the request [param writes] it and succeeded, its
	## library's too, read as the app reads any answer.
	func _told(answer: Dictionary, writes := false) -> Dictionary:
		if writes and answer["ok"]:
			_revision += 1
		answer["revision"] = _revision
		if answer.has("library"):
			var sent: Dictionary = answer["library"]
			sent["revision"] = _revision
		_took(answer)
		return answer

	## [param shown] as `DisplayName.of` keeps it.
	static func _display_name(shown: String) -> String:
		return RegEx.create_from_string("[\\s\\p{Z}\\p{Cc}]+").sub(shown, " ", true).strip_edges().left(80).strip_edges()

	## An image [method label_variants] listed arrives for [param game_id]: at [param path], or
	## not, for [param failure].
	func arrive(game_id: String, region: String, path := "", failure := &"", source := "launchbox") -> void:
		var told := {"game_id": game_id, "region": region, "source": source,
			"source_name": "ScreenScraper" if source == "screenscraper" else "LaunchBox"}
		if path:
			told["path"] = path
		else:
			told["failure"] = failure
		label_variant_downloaded.emit(AndroidServices.LabelVariant.new(told))

	## [member consoles] as the plugin sends a library: each set up with its folder, then its games; kept as the one sent.
	func _library() -> Dictionary:
		var sent := {}
		var listed: Array[Dictionary] = []
		var shelves: Array[Dictionary] = []
		for platform_id in consoles:
			var stored: Dictionary = setups.get(platform_id, {"folder_uri": _folder_uri(platform_id), "player_id": "ps2.armsx2",
				"disc_grouping": "grouped", "folder_depth": "subfolders"})
			var setup := stored.duplicate()
			if console_variants.has(platform_id):
				setup["variant_id"] = console_variants[platform_id]
			sent[platform_id] = setup
			var indices: Array[int] = []
			for i in consoles[platform_id]:
				indices.append(listed.size())
				var id := "%s/%d" % [platform_id, i]
				var game := {"id": id, "platform_id": platform_id, "title": "%s %d" % [platform_id, i],
					"regions": [], "medium": CarouselFixtures.media(platform_id)[0], "last_disc": 0}
				if names.has(id):
					game["original_title"] = game["title"]
					game["title"] = names[id]
				listed.append(game)
			# A console set up stands on the ring with no game too, as the core has it.
			shelves.append({"platform_id": platform_id, "game_indexes": indices, "selected": 0})
		var made := {"setups": sent, "games": listed, "shelves": shelves, "selected_shelf": 0, "console_variants": console_variants}
		_sent = JSON.stringify(made)
		return made

	static func _folder_uri(platform_id: String) -> String:
		return "content://tree/card%3AROMs%2F" + platform_id

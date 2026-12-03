# SPDX-License-Identifier: GPL-3.0-or-later
class_name Carousel
extends Control
## The main screens. The consoles screen shows one console per platform with games ([ConsoleRow]);
## A goes into the selected one, as its launch animation has it ([ConsoleSequence]), to the games
## screen: the platform's shelf of games, the selected game in the middle. There, left and right
## move along the shelf (held, faster and faster), A launches the selected game into its console
## ([GameLaunch]), B goes back out to the consoles, X opens the selected game's properties
## ([DiscProperties]); down opens the ribbon that searches the shelf ([GameSearch]), up tosses the
## selected game to land as another one of the shelf drawn at random ([GameToss]). The right stick
## turns the selected console on the consoles screen, the selected game on the games screen and in
## its properties, nothing in between. Where the user was is remembered across restarts. The games'
## disc scans arrive as the plugin finds them ([GameArt]), a bar at the bottom right, beside the
## hints, telling how it goes.
##
## By touch, as [CarouselTouch] reads it; what was turned comes back to the front once let go. The system's back
## gesture is B.
##
## Left alone, the app rests ([Resting]): drawn 30 times a second, then still until something
## changes; not while labels download. On the games screen the consoles behind are not drawn: they
## fade out once there, back in for a launch or to go out.
##
## As the app starts and each time it comes back to the screen, every console's folder is read again ([NewGames]): the
## library a re-read changed shows once nothing is under way (a launch, a move, a screen in front, the ring, a toss,
## the search ribbon), each shelf keeping the game in its middle; a badge over a console's rail tile tells how many
## games it received until it is entered, and a glowing dot over each of them until it is left ([NewGameDots]).
##
## In front of it, [ScreenFlow] shows the first launch's welcome and screens, and the screens adding a
## console while none has games; Y on the consoles screen or the games screen opens the settings over
## it. On the consoles screen, holding up turns the "+" ball above the console into a button
## ([AddBall]), until up is let go: A then adds one more console, the consoles coming in again on it;
## down opens the ring putting the consoles in order ([ConsoleOrder]); X edits the selected console in the form
## adding one ([method ScreenFlow.edit_console]). The carousel waits for the screens in front to close.
##
## See the diagnostics section of docs/README.md for the debug arguments. Without the Android plugin
## (the editor, a desktop run), the demo library is shown.

## The screen changed; in between, the animation into or out of the console plays.
signal screen_changed(screen: Screen)

enum Screen { CONSOLES, ENTERING, GAMES, LEAVING, PROPERTIES, CONSOLE_EDIT, ORDER }
## Who holds the presses, whatever the screen: the screens in front (and the start), the carousel, or the form adding
## a console, asked by the "+" (the screens not shown yet), coming in over the rail and the frame still in view,
## covering them, or given up (leaving, the consoles back once it is gone). Changed only by [method _cover],
## [method _uncover] and the form's steps.
enum Holder { FLOW, CAROUSEL, FORM_ASKED, FORM_COMING, FORM_COVERING, FORM_GIVEN_UP }

const _APPEARANCE := "res://data/carousel/appearance.json"
const _MESSAGE_S := 4.0
const _FORM: Array[Holder] = [Holder.FORM_ASKED, Holder.FORM_COMING, Holder.FORM_COVERING, Holder.FORM_GIVEN_UP]
const _ARRIVAL_S := 0.45
## The ring coming back once a form is gone, as after the settings: this long, from this size of the console's.
const _RETURN_S := 0.2
const _TITLE_ARRIVES_S := 0.3
const _PILL_ARRIVES_S := 0.4
## The size the consoles come out of, as a part of theirs.
const _ARRIVAL_POINT := 0.01
## How much lower the consoles stand than the camera centres them, in pixels of the screen: room
## for the "+" ball above their name.
const _CONSOLES_LOWER_PX := 58.0
## How far down the screen the camera centres the selected console, in pixels.
const _CONSOLE_Y := 420.0
const _RING_LEAVE_S := 0.15
## The ring's closing time the next three timings are set for; a close of another length plays them in proportion.
const _RING_CLOSE_S := 0.62
const _RING_RISE_AFTER_S := 0.31
const _RING_BACK_AFTER_S := 0.341
const _RING_BACK_S := 0.279
const _SEARCH_LIFT_PX := 54.0
const _BEHIND_FADE_S := 0.3
const _HUB_MODEL_SCENES := {
	"__hub:apps": "res://carousel/hubs/android/scene.gltf",
	"__hub:recent": "res://carousel/hubs/clock/clock.fbx",
}

static var _hub_idle_anim: Animation

var android: AndroidServices = Android
## Milliseconds since the start, as fingers are read: the engine's clock, a fake one in tests.
var clock := Callable(Time, &"get_ticks_msec"):
	set(read):
		clock = read
		if is_node_ready():
			_share_clock()

var _focus: SatinStyle = preload("res://studio/focus.tres")
## The shelves of the library shown, in the ring's order: the screens flow's, the one copy.
var _shelves: Array[AndroidServices.Shelf]:
	get:
		return _screens.library.shelves if _screens.library else [] as Array[AndroidServices.Shelf]
var _shelf := 0
var _console_pos := 0
var _rail_entries: Array[Dictionary] = []
var _hidden_shelves: Array[String] = []
var _screen := Screen.CONSOLES
var _row_suppressed := false
var _shelf_zoom_out := false
var _was_launching := false
var _returning_to_grid := false
var _last_browser_mode := "grid"
var _split_tween: Tween
var _fly_tween: Tween
var _console_arrival: ConsoleArrival
var _positions: Dictionary[String, int] = {}
var _platforms: Dictionary[String, AndroidServices.Platform] = {}
var _shelf_models: Dictionary[String, Dictionary] = {}
var _appearance: Appearance
var _console_variants: Dictionary[String, String] = {}
var _demo := false
var _holder := Holder.FLOW
## Whether the carousel shows, nothing of the screens flow in front of it.
var _shown: bool:
	get:
		return CarouselState.shows(_holder)
var _direction := HeldDirection.new()
## The directions the screens' focus and the carousel follow: a stick held sends a stream of presses, and one wavering
## about its dead zone presses again; only its push is a press.
var _ways := HeldDirection.new({&"ui_left": -1, &"ui_right": 1, &"ui_up": -1, &"ui_down": 1})
## Whether the games row rested on the games screen last frame (see [method ShelfRow.read_pick]).
var _row_resting := false
var _downloading := false
var _arrival: Tween
var _title_fade: Tween
var _form_entry: FormEntry
## The form's opening waits on this, its parts in turn: a newer opening kills an older wait, which never resumes then.
var _form_wait: Tween
## The platform edited until its form closes; none otherwise.
var _edited_platform := ""
## The row's height, the ribbon closed, and how much it rises while it is open, in world units.
var _row_y := 0.0
var _search_lift := 0.0
var _lift: Tween
var _title_position := 0
var _games_hint_fade: Tween
var _games_logo_fade: Tween
## The room's light last given: the environment keeps it in single precision, never equal to the double it was given.
var _room_energy := NAN
## The platform whose shelf the games row shows; none before a library shows, nor once the consoles stepped: the row
## is made again for the console stepped to, even the one it left.
var _row_platform := ""
## The game in the middle of the games screen as last seen there; none elsewhere.
var _middle: AndroidServices.Game
var _left_focus := false
var _ra_timer := Timer.new()
var _scan_popup: ScanPopup

@onready var _room: WorldEnvironment = $Environment
@onready var _row: ShelfRow = %Row
@onready var _consoles: ConsoleRow = %Consoles
@onready var _sequence: ConsoleSequence = %Sequence
@onready var _clock: StudioPill = %Clock
@onready var _console_title: Control = %ConsoleTitle
@onready var _rail: ConsoleRail = %ConsoleRail
@onready var _add_ball: AddBall = %AddBall
@onready var _camera: Camera3D = $Camera
@onready var _battery: BatteryChip = %Battery
@onready var _resting: Resting = %Resting
@onready var _art_progress: ArtBar = %ArtProgress
@onready var _art: GameArt = %Art
@onready var _pill: GameTitlePill = %Pill
@onready var _games_logo: LogoView = %GamesLogo
@onready var _title: Label = %Title
@onready var _message: Label = %Message
@onready var _message_timer: Timer = %MessageTimer
@onready var _screens: ScreenFlow = %Screens
@onready var _top_bar: Control = %TopBar
@onready var _art_focus: Timer = %ArtFocus
@onready var _game_launch: GameLaunch = %GameLaunch
@onready var _games_hints: Control = %GamesHints
@onready var _properties: DiscProperties = %Properties
@onready var _order: ConsoleOrder = %ConsoleOrder
@onready var _edit_hint: Control = $ConsoleTitle/ConsoleHints/Edit
@onready var _arrange_hint: Control = %Arrange
@onready var _search: GameSearch = %Search
@onready var _title_marks: TitleMarks = %TitleMarks
@onready var _clear_hint: Control = %ClearFilter
@onready var _random_hint: Control = %RandomHint
@onready var _side_panel: GameSidePanel = %GameSidePanel
@onready var _touch := CarouselTouch.new(_consoles, _row, _rail, _add_ball)
@onready var _toss := GameToss.new()
@onready var _new_games := NewGames.new()
@onready var _dots := NewGameDots.new()


func _enter_tree() -> void:
	DisplayServer.set_system_theme_change_callback(_follow_system_theme)
	# Once everything moved this frame, before it is drawn.
	RenderingServer.frame_pre_draw.connect(_follow_3d)


func _exit_tree() -> void:
	# The system holds the callback past this carousel: one gone must not be called.
	DisplayServer.set_system_theme_change_callback(Callable())
	RenderingServer.frame_pre_draw.disconnect(_follow_3d)
	# The scene's room is shared with the next carousel (a reload).
	get_viewport().disable_3d = false
	_room.environment.background_mode = Environment.BG_CANVAS


func _ready() -> void:
	add_child(ControlTokens.new())
	var started := Time.get_ticks_msec()
	_screens.android = android
	_screens.covering.connect(_on_screens_covering)
	_screens.form_leaving.connect(_on_screens_form_leaving)
	_screens.model_shown.connect(_show_variant)
	_screens.row_switch_kept.connect(func(switch: StringName, on: bool) -> void:
		assert(switch in _row, "%s is no switch of the games row" % switch)
		_row.set(switch, on)
		Diagnostics.trace("settings", "games row %s=%s" % [switch, str(on)]))
	_screens.platform_chosen.connect(func(platform_id: String) -> void:
		var platform := _platforms[platform_id]
		_appearance.load_ahead(platform.medium, platform.media))
	var form: AddConsole = _screens.get_node("%AddConsole")
	form.ring = _consoles
	form.sun = $Sun
	_game_launch.android = android
	_toss.row = _row
	_toss.pill = _pill
	_toss.logo = _games_logo
	add_child(_toss)
	_new_games.android = android
	_new_games.platforms = func() -> PackedStringArray:
		return _screens.library.with_folders() if _screens.library else PackedStringArray()
	_new_games.changed.connect(_show_badges)
	add_child(_new_games)
	_dots.row = _row
	_dots.new_games = _new_games
	# Over the games, under their title.
	add_child(_dots)
	move_child(_dots, _pill.get_index())
	_share_clock()
	_clock.position = StudioTokens.CLOCK.position
	_clock.size = StudioTokens.CLOCK.size
	_resting.smooth_motion = func() -> bool:
		return _screen == Screen.GAMES and _row.is_visible_in_tree() and _row.games_float and _row.pace > 0.0
	_resting.moving = func() -> bool:
		return _downloading or not _can(CarouselState.Take.REST) or _screens.is_playing() or _order.is_open() \
			or _properties.is_open() \
			or (_console_arrival and _console_arrival.is_playing())
	if Diagnostics.argument("welcome") == "skip":
		_screens.welcome_waits = false
	# The bar waits for the first launch's welcome to be passed.
	_top_bar.hide()
	_show_front(true)
	# Read at once, before the first frame: it is drawn on the backdrop chosen, whatever the library's size.
	var stored := android.backdrop()
	Diagnostics.trace("backdrop", "%s; the system's theme dark=%s, followed=%s" % [Backdrop.show(stored.backdrop,
		stored.pixel_veil), Backdrop.system_dark.call(), DisplayServer.is_dark_mode_supported()])
	# Asked first, its art looked for as soon as it is sent: the plugin reads the library while the
	# scene sets itself up.
	android.art_changed.connect(_on_art_changed)
	android.art_progress.connect(_on_art_progress)
	var demo_games := Diagnostics.argument("demo-games").to_int()
	_demo = demo_games > 0 or (not android.is_available() and not android.has_snapshot())
	var asked_library := AndroidServices.Asked.new(
		android.use_demo_library.bind(demo_games, Diagnostics.argument("demo-shelf")) if _demo else android.library)
	var asked_settings := AndroidServices.Asked.new(android.settings)
	for platform in android.catalog.platforms:
		_platforms[platform.id] = platform
	_appearance = Appearance.read(_APPEARANCE)
	var read_ms := Time.get_ticks_msec()
	_consoles.position.y -= _world_height(_CONSOLES_LOWER_PX, _consoles)
	_lay_out()
	get_viewport().size_changed.connect(_lay_out)
	_console_title.visibility_changed.connect(_show_rail)
	_row_y = _row.position.y
	_search_lift = _world_height(_SEARCH_LIFT_PX, _row)
	_search.android = android
	_search.row = _row
	_search.changed.connect(_on_search_changed)
	_search.opened.connect(_on_search_opened)
	_screens.place = _place_console
	_touch.entered.connect(_open_selected_tile)
	_sequence.games_arrived.connect(_show_games_logo)
	_touch.long_pressed.connect(_long_press)
	_touch.lifted.connect(_let_go)
	_touch.tossed.connect(_toss_selected)
	_row.camera = _camera
	resized.connect(func() -> void:
		if _shown and _row.has_games():
			_show_title())
	# The same pose, but for its sway, which each console's launch animation has.
	_consoles.pose.tilt = _appearance.pose.tilt
	_consoles.pose.turn = _appearance.pose.turn
	_consoles.pose.sway_period_s = _appearance.pose.sway_period_s
	_row.label_images = _art
	_properties.android = android
	_properties.light = %Light
	_properties.rename_failed.connect(func() -> void:
		_show_message(tr("This name could not be kept.")))
	_properties.row = _row
	_properties.art = _art
	_properties.behind.assign([_pill, _games_hints, _search, _games_logo])
	_properties.closed.connect(_go.bind(Screen.GAMES))
	_properties.choice_failed.connect(func() -> void:
		_show_message(tr("This image could not be kept.")))
	_properties.name_kept.connect(func() -> void:
		if _row.has_games():
			_show_title())
	_order.android = android
	_order.consoles = _consoles
	_order.ordered.connect(_on_consoles_ordered)
	_order.order_failed.connect(func() -> void:
		_show_message(tr("This order could not be kept.")))
	_order.closing.connect(_on_order_closing)
	_order.closed.connect(_on_order_closed)
	_order.form_wanted.connect(_screens.bring_back_form)
	_row.turntable = Diagnostics.argument("turntable").to_float()
	_on_clock_timeout()
	_battery.show_battery(android.battery())
	android.battery_changed.connect(_battery.show_battery)
	if android.has_signal(&"scan_progress"):
		android.scan_progress.connect(_on_background_scan_progress)
	if android.has_signal(&"library_reloaded"):
		android.library_reloaded.connect(_on_background_library_reloaded)
	if android.has_signal(&"game_details_loaded"):
		android.game_details_loaded.connect(_on_game_details_loaded)
	_ra_timer.one_shot = true
	_ra_timer.wait_time = 0.25
	_ra_timer.timeout.connect(_on_ra_fetch_timeout)
	add_child(_ra_timer)
	_scan_popup = ScanPopup.new()
	add_child(_scan_popup)
	var awaited_ms := Time.get_ticks_msec()
	var answer: AndroidServices.LibraryAnswer = await asked_library.taken()
	if not answer.ok:
		Diagnostics.trace("carousel", "library not read (%s): %s" % [answer.code, answer.detail])
	var settings: AndroidServices.SettingsAnswer = await asked_settings.taken()
	var answered_ms := Time.get_ticks_msec()
	_row.games_float = settings.games_float
	_row.games_in_line = settings.games_in_line
	if settings.has_button_style:
		Controls.style = settings.button_style
	if android.supports_fullscreen_toggle() and not OS.has_feature("headless"):
		if LinuxStore.as_bool(android.onboarding_state().get("window_fullscreen", false)):
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	EdgeSmoothingScreen.smooth(get_viewport(), EdgeSmoothingScreen.MSAA[settings.edge_smoothing])
	get_tree().call_group(&"edge_smoothing", &"smoothing_changed")
	for art in answer.art:
		_art.add(art)
	for game_id in answer.absent:
		_art.mark_absent(game_id)
	_refresh_hidden_shelves()
	_show_library(answer.library)
	# The damaged file is kept aside, but the consoles it held are gone: they must be added again.
	if answer.has_load_problem:
		Diagnostics.trace("carousel", "library unreadable, started empty: %s" % answer.load_problem)
		_show_message(tr("Your library could not be read. Add your consoles again."))
	var library_shown_ms := Time.get_ticks_msec()
	await _screens.run(settings)
	var screens_ms := Time.get_ticks_msec()
	_uncover(not _screens.arrived)
	_new_games.read_again()
	android.start_background_root_scan()
	# Once the carousel is on screen: reading sounds and the other shelves' media must not delay it.
	get_tree().process_frame.connect(_game_launch.prepare.bind(_appearance.insertions.values()),
		CONNECT_ONE_SHOT)
	get_tree().process_frame.connect(func() -> void:
		for shelf in _shelves:
			_appearance.load_models_of(_platforms[shelf.platform_id], shelf.games), CONNECT_ONE_SHOT)
	# By path: a release build leaves the dev scripts out, and a class name would make this script need them.
	if Diagnostics.enabled and ResourceLoader.exists("res://dev/start_trace.gd"):
		var trace: Node = (load("res://dev/start_trace.gd") as GDScript).new(self, _row, _art, answer.library.games.size(),
			_shelves.size(), [started, read_ms, awaited_ms, answered_ms, library_shown_ms, screens_ms])
		add_child(trace)
	if not _demo and not OS.has_feature("headless"):
		UpdateChecker.new().check_async(self, func(info: Dictionary) -> void:
			if LinuxStore.as_bool(info.get("update_available", false)):
				_show_message("Update available: %s" % str(info.get("latest", ""))))


func _notification(what: int) -> void:
	var desktop_out := not OS.has_feature("android") and what == NOTIFICATION_APPLICATION_FOCUS_OUT
	var desktop_in := not OS.has_feature("android") and what == NOTIFICATION_APPLICATION_FOCUS_IN and _left_focus
	if what == NOTIFICATION_APPLICATION_PAUSED or desktop_out:
		if desktop_out:
			_left_focus = true
		_toss.finish()
		_let_go()
		_remember()
		# A button let go meanwhile never reaches the app: the row stops, the ball closes, the first press back is one.
		_row.release(_direction.direction)
		_direction.let_go()
		_ways.let_go()
		_add_ball.close(false)
	elif what == NOTIFICATION_APPLICATION_RESUMED or desktop_in:
		_left_focus = false
		# Where the system tells no change of its theme, it is read again on the way back.
		_follow_system_theme()
		# Games may have been copied into the folders meanwhile, or deleted. The first comes before the carousel is set up,
		# which reads them once shown.
		if is_node_ready():
			_new_games.read_again()
			if not android.has_active_emulator():
				android.start_background_root_scan()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		Diagnostics.trace("touch", "back requested")
		_press_back.call_deferred()


## Whether the carousel's own world shows anything through its camera: the consoles in front, a game out of the row's
## views or the spindle a game goes onto.
func shows_3d() -> bool:
	return (_consoles.is_visible_in_tree() and not _consoles.behind) or _row.stands_outside() \
		or _game_launch.spindle.is_visible_in_tree()


## The carousel's own 3D is drawn only while it shows something: the consoles in front, a game out of the row's
## views (launched, its properties, inserted) or the spindle it goes onto. Otherwise (the games screen, the consoles
## behind it drawn apart) the screen is its backdrop and controls alone: no 3D pass copies the backdrop into an
## empty scene. The room's background is the backdrop only when drawn with the 3D: it is never seen otherwise.
func _follow_3d() -> void:
	if not is_node_ready():
		return
	var seen := shows_3d()
	if seen != get_viewport().disable_3d:
		return
	get_viewport().disable_3d = not seen
	_room.environment.background_mode = Environment.BG_CANVAS if seen else Environment.BG_CLEAR_COLOR
	Diagnostics.trace("carousel", "own 3D %s" % ("drawn" if seen else "not drawn: nothing in it shows"))


func _follow_system_theme() -> void:
	Diagnostics.trace("backdrop", "system dark=%s: %s" % [Backdrop.system_dark.call(), Backdrop.follow_system()])


func _process(delta: float) -> void:
	# Wherever a medium is drawn in this world (the games, their properties, an insertion), it is lit
	# by its own room; the consoles by the backdrop's (the scene's resource is shared, and the games change it).
	var room := _row.room_energy if _front() == CarouselState.Front.GAMES and _row.visible else Backdrop.palette.room_light
	if room != _room_energy:
		_room_energy = room
		_room.environment.ambient_light_energy = room
	var gone := _front() == CarouselState.Front.GAMES and not _game_launch.is_inserting() and not _row_suppressed
	# While a launch is checked, and as the black fades after the game, they stay away.
	var behind := 0.0 if gone and _game_launch.is_busy() \
		else move_toward(_sequence.behind_amount, 0.0 if gone else 1.0, delta / _BEHIND_FADE_S)
	# Outside a launch, they leave as the games come, and come back as the games leave.
	if not _game_launch.is_inserting():
		behind = minf(behind, 1.0 - _row.neighbours)
	if behind != _sequence.behind_amount:
		_sequence.behind_amount = behind
	var now: int = clock.call()
	_touch.hold(now, _touchable)
	# Read once, after a long press may have opened a screen; nothing below changes it but the shelf made again, which
	# stops the row's glide: a library read again asks anew.
	var under_way := _busy()
	var taken := CarouselState.takes(_screen, _holder, under_way)
	var stick := Input.get_vector(&"inspect_left", &"inspect_right", &"inspect_up", &"inspect_down")
	_consoles.inspect(stick if (taken & CarouselState.Take.CONSOLE_STICK) != 0 else Vector2.ZERO)
	if (under_way & CarouselState.FLYING) == 0:
		_row.inspect(stick if _front() == CarouselState.Front.GAMES else Vector2.ZERO)
	# Read as the row rests, not as it passes games nor at each letter of a search.
	var resting := (taken & CarouselState.Take.PICK) != 0
	if resting and not _row_resting:
		_row.read_pick()
	_row_resting = resting
	if _row_is_behind() and (taken & CarouselState.Take.SHELF) != 0:
		_show_waiting_shelf()
	var launching := _game_launch.is_busy()
	if _was_launching and not launching:
		_was_launching = false
		_sync_split_layout(true)
		_sync_side_panel()
	elif launching:
		_was_launching = true
	# A library read before a name or a label the properties still wait for would show without it.
	if _new_games.has_library() and _can(CarouselState.Take.LIBRARY) and not _properties.awaits_answer():
		var library := _new_games.take_library()
		if library:
			_refresh_library(library)
	_follow_middle()


# Before the screens' focus moves. Only a stick is held back: a button or a key pressed is always a new press, even when
# a page took its release.
func _input(event: InputEvent) -> void:
	if not _ways.update(event) and event is InputEventJoypadMotion and _ways.presses(event):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo:
		if key.keycode == KEY_F11:
			get_viewport().set_input_as_handled()
			var is_full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if is_full else DisplayServer.WINDOW_MODE_FULLSCREEN)
			if android.supports_fullscreen_toggle():
				android.save_setting(&"window_fullscreen", not is_full)
			return
		if key.keycode == KEY_ESCAPE:
			if _screen == Screen.GAMES and android.supports_game_browser() and _can(CarouselState.Take.PRESS) and _shown:
				if _returning_to_grid:
					return
				get_viewport().set_input_as_handled()
				_back_to_shelf_grid()
				return
			if _can_open_escape_menu():
				get_viewport().set_input_as_handled()
				_open_escape_menu()
				return
		if _handle_desktop_key(key):
			return
	var pad := event as InputEventJoypadButton
	if pad and pad.pressed and pad.button_index == JOY_BUTTON_START and _can_open_escape_menu():
		get_viewport().set_input_as_handled()
		_open_escape_menu()
		return
	var wheel := event as InputEventMouseButton
	if wheel and wheel.pressed and _handle_mouse_wheel(wheel):
		return
	var moved := _direction.update(event)
	if _toss.is_busy():
		if event.is_pressed() and not event.is_echo() and Diagnostics.enabled:
			Diagnostics.trace("carousel", "press during the toss ignored: %s" % event.as_text())
		return
	_handle_input(event, moved)


func _handle_desktop_key(key: InputEventKey) -> bool:
	if not _shown or _search.is_open() or _toss.is_busy() or _game_launch.is_busy() or _properties.is_open() or _order.is_open():
		return false
	if _screen not in [Screen.CONSOLES, Screen.GAMES]:
		return false
	match key.keycode:
		KEY_A:
			_step_direction(-1)
		KEY_D:
			_step_direction(1)
		KEY_W:
			if _screen == Screen.GAMES:
				_toss_selected()
			elif _screen == Screen.CONSOLES and _can(CarouselState.Take.PRESS):
				_add_ball.open()
		KEY_S:
			if _screen == Screen.CONSOLES and _shelves.size() > 1 and _can(CarouselState.Take.PRESS):
				_open_order()
		KEY_G:
			if not _shelves.is_empty():
				if _screen == Screen.CONSOLES and android.supports_game_browser():
					_enter_shelf_grid()
				elif android.supports_game_browser():
					_open_game_browser("grid", _row.selected_game().id if _row.has_games() else "")
		KEY_R:
			if not _shelves.is_empty() and android.supports_game_browser():
				_open_game_browser("recent", _row.selected_game().id if _row.has_games() else "")
		_:
			return false
	get_viewport().set_input_as_handled()
	return true


func _handle_mouse_wheel(wheel: InputEventMouseButton) -> bool:
	if not _shown or _search.is_open() or _toss.is_busy() or _game_launch.is_busy() or _properties.is_open() or _order.is_open():
		return false
	if _side_panel.is_pointer_inside():
		return false
	if _screen not in [Screen.CONSOLES, Screen.GAMES]:
		return false
	var dir := 0
	if wheel.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT]:
		dir = -1
	elif wheel.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT]:
		dir = 1
	if dir == 0:
		return false
	_step_direction(dir)
	get_viewport().set_input_as_handled()
	return true


func _step_direction(dir: int) -> void:
	if not _can(CarouselState.Take.PRESS):
		return
	_resting.wake()
	if _screen == Screen.CONSOLES:
		_add_ball.close()
		_consoles.step(dir)
	elif _screen == Screen.GAMES:
		_row.step(dir)


func _handle_input(event: InputEvent, moved: bool) -> void:
	match CarouselState.command(_screen, _taken(), _facts(moved), event):
		CarouselState.Command.NONE:
			return
		CarouselState.Command.TO_SEARCH:
			_search.take(event, _direction, moved)
		CarouselState.Command.SETTINGS:
			_open_settings()
		CarouselState.Command.STEP_CONSOLE:
			_add_ball.close()
			_consoles.step(_direction.direction)
		CarouselState.Command.OPEN_BALL:
			_add_ball.open()
		CarouselState.Command.CLOSE_BALL:
			_add_ball.close()
		CarouselState.Command.EDIT_CONSOLE:
			_edit_console()
		CarouselState.Command.ORDER:
			_open_order()
		CarouselState.Command.ADD_CONSOLE:
			_add_console()
		CarouselState.Command.ENTER:
			_open_selected_tile()
		CarouselState.Command.HOLD_ROW:
			_row.hold(_direction.direction)
		CarouselState.Command.RELEASE_ROW:
			_row.release(_direction.direction)
		CarouselState.Command.LAUNCH:
			_launch()
		CarouselState.Command.TOSS:
			_toss_selected()
		CarouselState.Command.OPEN_SEARCH:
			_row.freeze()
			Sounds.play(SoundEffects.Cue.OPEN)
			_search.open()
		CarouselState.Command.CLEAR_FILTER:
			Sounds.play(SoundEffects.Cue.BACK)
			_search.clear()
		CarouselState.Command.LEAVE:
			if android.supports_game_browser():
				if not _returning_to_grid:
					_back_to_shelf_grid()
			else:
				_leave()
		CarouselState.Command.PROPERTIES:
			_open_properties()
	get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return
	accept_event()
	var now: int = clock.call()
	_touch.read(event, now, _screen, _touchable(), _selected_point())


## The screen shown, or the one the animation goes to.
func screen() -> Screen:
	return _screen


## Whether the carousel shows, nothing of the screens flow in front of it.
func is_shown() -> bool:
	return _shown


## The system's back, a gesture or a button, is B on every screen: pressed, then let go a frame
## later, as a real press is.
func _press_back() -> void:
	for pressed: bool in [true, false]:
		var back := InputEventAction.new()
		back.action = &"screen_back"
		back.pressed = pressed
		Input.parse_input_event(back)
		if pressed:
			await get_tree().process_frame


func _share_clock() -> void:
	_order.clock = clock
	_properties.clock = clock
	_screens.clock = clock


## What is under way that stops the carousel taking something, read from the parts that own it: never kept here.
func _busy() -> int:
	return CarouselState.busy(_game_launch.is_busy(), _toss.is_busy(), _search.is_open(), _row.is_settling(),
		_consoles.is_settling())


## What the carousel takes now ([method CarouselState.takes]).
func _taken() -> int:
	return CarouselState.takes(_screen, _holder, _busy())


## Whether the carousel takes [param take] now.
func _can(take: CarouselState.Take) -> bool:
	return (_taken() & take) != 0


## What stands in front on the screen shown.
func _front() -> CarouselState.Front:
	return CarouselState.front(_screen)


## What [method CarouselState.command] needs to know of a press, [param moved] when it pressed or released a
## direction.
func _facts(moved: bool) -> int:
	return CarouselState.facts(_row.has_games(), _search.is_open(), _search.is_filtered(), moved, _direction.held,
		_ways.holds(&"ui_up"), _add_ball.is_open, _shelves.size() > 1)


## Whether a finger acts on the carousel now: not on the search ribbon, nor with no game.
func _touchable() -> bool:
	return _can(CarouselState.Take.FINGER) and _row.has_games()


## Whether the games row does not show the selected console's shelf yet.
func _row_is_behind() -> bool:
	return not _shelves.is_empty() and _row_platform != _shelves[_shelf].platform_id


## The game left in the middle of the games screen is not new any more.
func _follow_middle() -> void:
	var middle: AndroidServices.Game = _row.selected_game() if _front() == CarouselState.Front.GAMES and _row.has_games() else null
	if _middle and (not middle or middle.id != _middle.id):
		_new_games.leave(_middle)
	_middle = middle


## Shows [param library] a re-read left: each shelf keeps the game in its middle when it is still there, else the game
## now at its place, and the shelf on screen announces nothing, its new games being in view.
func _refresh_library(library: AndroidServices.Library) -> void:
	if library.shelves.is_empty():
		Diagnostics.trace("refresh", "no game left in any console")
		_show_emptied(library)
		return
	var shown := _shelves[_shelf].platform_id if not _shelves.is_empty() else ""
	if _screen == Screen.GAMES:
		_positions[shown] = _search.shown_position()
	var middles: Dictionary[String, String] = {}
	for shelf in _shelves:
		middles[shelf.platform_id] = shelf.games[clampi(_positions[shelf.platform_id], 0, shelf.games.size() - 1)].id
	_art.keep_only(library.games)
	_show_library(library, shown, middles)
	Diagnostics.trace("refresh", "library shown on %s, %s" % [Screen.keys()[_screen], _shelves[_shelf].platform_id])
	if _screen != Screen.GAMES:
		return
	if _shelves[_shelf].platform_id == shown:
		_show_title()
		_new_games.enter(shown)
	else:
		_go(Screen.CONSOLES)


## A re-read left no game in any console: "No console" until one is added, as once the last one is removed.
func _show_emptied(library: AndroidServices.Library) -> void:
	_cover()
	_show_front(true)
	await _screens.show_emptied(library)
	_uncover(not _screens.arrived)


## Each console's rail tile tells how many new games it has.
func _show_badges() -> void:
	var counts: Array[int] = []
	for entry in _rail_entries:
		if str(entry.get("kind", "")) == "shelf":
			var idx := LinuxStore.as_int(entry.get("shelf_idx", -1), -1)
			counts.append(_new_games.count(_shelves[idx]) if idx >= 0 and idx < _shelves.size() else 0)
		else:
			counts.append(0)
	_rail.announce(counts)


## The toss takes the title's pill: its fade in, under way as the carousel comes in, ends at once.
func _toss_selected() -> void:
	_toss.toss()
	if _toss.is_busy() and _arrival and _arrival.is_running():
		_arrival.custom_step(INF)


## Where the console or the game in the middle rests on the screen (not where it is passing
## through as it slides there).
func _selected_point() -> Vector2:
	if _front() == CarouselState.Front.CONSOLES:
		return _screens.console_point
	return _camera.unproject_position(_row.to_global(Vector3.ZERO))


## [param pixels] of the frame's height, in world units at [param part]'s depth: there, the frame's
## height spans 2·d·tan(fov / 2), on a screen of any shape ([StageLens]).
func _world_height(pixels: float, part: Node3D) -> float:
	var depth := _camera.global_position.z - part.global_position.z
	return pixels / CarouselLayout.FRAME.y * 2.0 * depth * tan(deg_to_rad(_camera.fov / 2.0))


## The camera and the console's resting point follow the screen's shape.
func _lay_out() -> void:
	var layout := ScreenLayout.at(get_viewport())
	StageLens.aim(_camera, _camera.fov, layout)
	_screens.console_point = layout.on_stage(
		Vector2(CarouselLayout.FRAME.x / 2.0, _CONSOLE_Y + _CONSOLES_LOWER_PX - ConsoleRow.RAISE_PX))
	_sync_split_layout(false)


## Forgets the finger, as if lifted: a screen changing under it leaves nothing pending.
func _let_go() -> void:
	_touch.forget()
	_consoles.let_go()
	_row.let_go()
	_search.let_go()


func _long_press() -> void:
	if _screen == Screen.CONSOLES:
		Diagnostics.trace("touch", "long press on the console")
		_edit_console()
	elif _screen == Screen.GAMES:
		Diagnostics.trace("touch", "long press on the game")
		_open_properties()


## Shows [param library], kept as the screens flow's, on the console of [param shown] (a platform id) if it has one, else
## where the selection left the user; each shelf of [param middles] (platform id: game id) on that game, or on the one
## now at its place when it is gone.
func _show_library(library: AndroidServices.Library, shown := "", middles: Dictionary[String, String] = {}) -> void:
	var started := Time.get_ticks_usec()
	_screens.library = library
	_console_variants = library.console_variants
	_appearance.use_variants(_console_variants)
	_shelf = library.selected_shelf
	var asked := shown if shown else Diagnostics.argument("shelf")
	for i in _shelves.size():
		if _shelves[i].platform_id == asked:
			_shelf = i
	if _shelves.is_empty():
		_rail_entries.clear()
		_console_pos = 0
		_rail.show_consoles([] as Array[String], 0)
		_show_rail()
		return
	# Only the media of the library's games: the others are never loaded. At start, only the shown shelf's: the
	# others' load once the carousel shows.
	_shelf_models.clear()
	var models: Array[PackedScene] = []
	for shelf in _shelves:
		if _shown or shelf == _shelves[_shelf]:
			models.append_array(_models_of(shelf).values())
		_positions[shelf.platform_id] = _kept_position(shelf, middles[shelf.platform_id]) \
			if middles.has(shelf.platform_id) else shelf.selected
	_row.keep_models(models)
	_sync_rail_items(true)
	# A console alone has no order to be put in.
	_arrange_hint.visible = _shelves.size() > 1
	_show_platform()
	if Diagnostics.enabled:
		var game := _row.selected_game()
		Diagnostics.trace("carousel", "restored %s on %s in %.1f ms" % [
			game.title, game.platform_id, (Time.get_ticks_usec() - started) / 1000.0])


func _is_hub_selected() -> bool:
	return _console_pos >= 0 and _console_pos < _rail_entries.size() \
		and str(_rail_entries[_console_pos].get("kind", "")) == "hub"


func _refresh_hidden_shelves() -> void:
	_hidden_shelves.clear()
	if android == null:
		return
	for h_var: Variant in LinuxStore.as_array(android.onboarding_state().get("hidden_shelves", [])):
		var hid := str(h_var).strip_edges()
		if not hid.is_empty():
			_hidden_shelves.append(hid)


func _sync_rail_items(include_hubs: bool) -> void:
	var items: Array[ConsoleRow.Item] = []
	var folders: Array[String] = []
	_rail_entries.clear()
	for i in _shelves.size():
		if include_hubs and _hidden_shelves.has(_shelves[i].platform_id):
			continue
		var item := _console_item(_shelves[i])
		items.append(item)
		folders.append(item.folder)
		_rail_entries.append({"kind": "shelf", "shelf_idx": i, "folder": item.folder})
	if include_hubs and android != null and android.is_fork_enabled():
		var hubs: Array[Dictionary] = []
		if android.supports_game_browser():
			hubs.append({"id": "__hub:recent", "label": "Last Played", "sub": "Resume recent games"})
		if android.supports_pc_hub():
			hubs.append({"id": "__hub:pc", "label": "PC Games", "sub": "PC & GameNative titles"})
		if android.supports_apps_hub():
			var app_sub := "Installed applications" if OS.has_feature("android") else "Desktop applications"
			hubs.append({"id": "__hub:apps", "label": "App Drawer", "sub": app_sub})
		for h_dict: Dictionary in hubs:
			var hid := str(h_dict["id"])
			if _hidden_shelves.has(hid):
				continue
			var h_item := _hub_console_item(hid, str(h_dict["label"]), str(h_dict["sub"]), RailTile.hub_gel(hid))
			items.append(h_item)
			folders.append(hid)
			_rail_entries.append({"kind": "hub", "id": hid, "folder": hid})
	var target_pos := -1
	for r_i in _rail_entries.size():
		var entry := _rail_entries[r_i]
		if str(entry.get("kind", "")) == "shelf" and LinuxStore.as_int(entry.get("shelf_idx", -1), -1) == _shelf:
			target_pos = r_i
			break
	if target_pos < 0 and not _rail_entries.is_empty():
		target_pos = 0
		if str(_rail_entries[0].get("kind", "")) == "shelf":
			_shelf = LinuxStore.as_int(_rail_entries[0].get("shelf_idx", 0), 0)
	_console_pos = clampi(target_pos, 0, maxi(_rail_entries.size() - 1, 0))
	_edit_hint.visible = not _rail_entries.is_empty() and not _is_hub_selected()
	_consoles.show_consoles(items, _console_pos)
	_rail.show_consoles(folders, _console_pos)
	_show_badges()
	_show_rail()


static func _hub_console_item(hub_id: String, label: String, sub: String, gel: Color) -> ConsoleRow.Item:
	var root := Node3D.new()
	root.name = hub_id.replace(":", "_")
	var model_path := str(_HUB_MODEL_SCENES.get(hub_id, ""))
	if not model_path.is_empty() and ResourceLoader.exists(model_path):
		var packed := load(model_path) as PackedScene
		if packed != null:
			var model_inst := packed.instantiate() as Node3D
			if model_inst != null:
				var orient := Node3D.new()
				orient.name = &"Orient"
				if hub_id == "__hub:apps":
					model_inst.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
				orient.add_child(model_inst)
				var bounds := _local_visual_bounds(orient)
				if bounds.size.length_squared() > 0.00001:
					var max_dim := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
					var scale_f := 0.24 / maxf(max_dim, 0.0001)
					var center := bounds.get_center()
					orient.scale = Vector3.ONE * scale_f
					orient.position = -center * scale_f
				root.rotation_degrees = Vector3(14.0, -18.0, 0.0) if hub_id == "__hub:apps" else Vector3(8.0, -16.0, 0.0)
				root.add_child(orient)
				return ConsoleRow.Item.new(root, ConsoleRow.Rest.of(_hub_idle_animation()), hub_id)

	var plinth := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.24, 0.145, 0.026)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.14, 0.15, 0.19)
	mat.roughness = 0.35
	mat.metallic = 0.25
	box.material = mat
	plinth.mesh = box
	root.add_child(plinth)

	var accent := MeshInstance3D.new()
	var bar := BoxMesh.new()
	bar.size = Vector3(0.242, 0.014, 0.028)
	var bar_mat := StandardMaterial3D.new()
	bar_mat.albedo_color = gel
	bar_mat.emission_enabled = true
	bar_mat.emission = gel
	bar_mat.emission_energy_multiplier = 0.55
	bar.material = bar_mat
	accent.mesh = bar
	accent.position = Vector3(0.0, 0.068, 0.0)
	root.add_child(accent)

	var title_lbl := Label3D.new()
	title_lbl.text = label
	title_lbl.font_size = 38
	title_lbl.pixel_size = 0.001
	title_lbl.outline_size = 6
	title_lbl.modulate = Color.WHITE
	title_lbl.outline_modulate = Color(0.08, 0.08, 0.12)
	title_lbl.position = Vector3(0.0, 0.014, 0.015)
	root.add_child(title_lbl)

	var sub_lbl := Label3D.new()
	sub_lbl.text = sub
	sub_lbl.font_size = 18
	sub_lbl.pixel_size = 0.001
	sub_lbl.outline_size = 4
	sub_lbl.modulate = Color(0.84, 0.86, 0.92)
	sub_lbl.outline_modulate = Color(0.08, 0.08, 0.12)
	sub_lbl.position = Vector3(0.0, -0.028, 0.015)
	root.add_child(sub_lbl)

	return ConsoleRow.Item.new(root, ConsoleRow.Rest.of(_hub_idle_animation()), hub_id)


static func _local_visual_bounds(root: Node3D) -> AABB:
	var low := Vector3.INF
	var high := -Vector3.INF
	var found := false
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node = item[0]
		var xf: Transform3D = item[1]
		if node is VisualInstance3D:
			var aabb := (node as VisualInstance3D).get_aabb()
			for c in 8:
				var pt := xf * aabb.get_endpoint(c)
				low = low.min(pt)
				high = high.max(pt)
			found = true
		for child in node.get_children():
			var next_xf := xf * (child as Node3D).transform if child is Node3D else xf
			stack.append([child, next_xf])
	return AABB(low, high - low) if found else AABB()


static func _hub_idle_animation() -> Animation:
	if _hub_idle_anim != null:
		return _hub_idle_anim
	var anim := Animation.new()
	anim.length = 0.1
	var defaults := {
		"Consoles:console_position": Vector3.ZERO,
		"Consoles:console_rotation": Vector3.ZERO,
		"Consoles:console_scale": 1.0,
		"Consoles:pose_amount": 1.0,
		"Consoles:sway_degrees": CarouselLayout.SWAY_DEGREES,
		"Consoles:bob_height": CarouselLayout.BOB_HEIGHT,
	}
	for path: String in defaults:
		var track := anim.add_track(Animation.TYPE_VALUE)
		anim.track_set_path(track, NodePath(path))
		anim.track_insert_key(track, 0.0, defaults[path])
	_hub_idle_anim = anim
	return anim


## The index of [param middle] (a game id) in [param shelf], or the place it stood at when it is gone.
func _kept_position(shelf: AndroidServices.Shelf, middle: String) -> int:
	var index := shelf.games.find_custom(func(game: AndroidServices.Game) -> bool: return game.id == middle)
	return index if index >= 0 else clampi(_positions[shelf.platform_id], 0, shelf.games.size() - 1)


## The models of [param shelf]'s media, by medium (see [method Appearance.models_of]), loaded the first time.
func _models_of(shelf: AndroidServices.Shelf) -> Dictionary[String, PackedScene]:
	if shelf.platform_id not in _shelf_models:
		_shelf_models[shelf.platform_id] = _appearance.models_of(_platforms[shelf.platform_id], shelf.games)
	return _shelf_models[shelf.platform_id]


## The console of [param shelf]'s platform, resting as the launch animation of its selected game starts.
func _console_item(shelf: AndroidServices.Shelf) -> ConsoleRow.Item:
	return _appearance.console_item(_platforms[shelf.platform_id], shelf.games[shelf.selected].medium)


## The platform selected on the consoles screen: its console standing as the launch animation of its
## selected game starts, and its shelf behind.
func _show_platform() -> void:
	_use_platform()
	_show_shelf()


## The selected console stands as the launch animation of its shelf's selected game has it, and that
## game's art is looked for first once the row stops.
func _use_platform() -> void:
	var shelf := _shelves[_shelf]
	var selected := shelf.games[posmod(_positions[shelf.platform_id], shelf.games.size())]
	_art_focus.start()
	_stand(_appearance.animation_of(_platforms[shelf.platform_id], selected.medium))


## The launch animation from now on, still where the screen shown has it ([method _pose]).
func _stand(animation: Animation) -> void:
	_sequence.use(animation, _pose())


## The moment of the launch animation the screen shown stands at: the consoles in front at its start, behind the games
## once there. Every still pose is read from the screen, so that no library, model or screen shown again can leave the
## consoles of one screen under the controls of the other.
func _pose() -> StringName:
	return &"games" if _front() == CarouselState.Front.GAMES else &""


## The selected platform's shelf behind the consoles screen, ready for the games screen, and the launch
## animation of each of its media made now rather than on A.
func _show_shelf() -> void:
	var started := Time.get_ticks_usec()
	var shelf := _shelves[_shelf]
	_row_platform = shelf.platform_id
	var platform := _platforms[shelf.platform_id]
	var models := _models_of(shelf)
	for medium in models:
		_appearance.animation_of(platform, medium)
	var console := _appearance.console_of(shelf.platform_id)
	_games_logo.show_logo(LogoView.Slot.GAMES_TOP, ConsoleManifest.folder_of(console))
	_title_position = _positions[shelf.platform_id]
	_row.show_shelf(shelf.games, _positions[shelf.platform_id], models, _appearance.look(platform, _demo))
	_search.use_shelf(shelf.platform_id, shelf.games)
	if Diagnostics.enabled:
		Diagnostics.trace("carousel", "shelf %s prepared in %.1f ms, %d label viewports alive, %d holding a blank" % [shelf.platform_id,
			(Time.get_ticks_usec() - started) / 1000.0, LabelledModel.alive, LabelledModel.held_views])


## The shelf of the console stepped to, once the row stands still on it or as soon as something needs it,
## rather than at every step: the consoles passed on the way never make theirs.
func _show_waiting_shelf() -> void:
	if _row_is_behind():
		_remember()


func _enter() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	_new_games.enter(_shelves[_shelf].platform_id)
	_go(Screen.ENTERING)
	# Before its pill fades in: it would name the game of the console left.
	_show_title()
	_consoles.face_front()
	_sequence.enter()
	await _sequence.finished
	_go(Screen.GAMES)


func _leave() -> void:
	_stop_fly_tween()
	Sounds.play(SoundEffects.Cue.BACK)
	_go(Screen.LEAVING)
	_row.freeze()
	_remember()
	# The rail comes back as the launch ends, the frame and the rest as it does.
	_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S, maxf(0.0, _sequence.trip_s() - StudioTokens.TR_GAMES_RAIL_BACK_S))
	_sequence.leave()
	await _sequence.finished
	_row_suppressed = false
	_show_title()
	_go(Screen.CONSOLES)


## Going in, the games' logo comes with the games, fading in over them.
func _show_games_logo() -> void:
	if _row_suppressed:
		return
	_games_logo.visible = true
	_games_logo.modulate.a = 0.0
	_games_logo_fade = Motion.restart(self, _games_logo_fade)
	_games_logo_fade.tween_property(_games_logo, ^"modulate:a", 1.0, StudioTokens.TR_GAMES_HINTS_S)


func _show_title() -> void:
	_title.text = _row.selected_game().title
	_title_marks.marks = _search.marks()
	_pill.show_title(_title.text, _title_marks.marks, signi(_row.selected_position() - _title_position))
	_title_position = _row.selected_position()
	var top := _row.title_top()
	_pill.move_top(top)
	Diagnostics.trace("carousel", "pill top=%.2f medium=%s" % [top, _row.selected_game().medium])
	_clear_hint.visible = _search.is_filtered()
	_random_hint.visible = _row.has_pick()


func _go(screen_to: Screen) -> void:
	assert(CarouselState.follows(_screen, screen_to),
		"%s cannot follow %s" % [Screen.keys()[screen_to], Screen.keys()[_screen]])
	_toss.finish()
	_show_waiting_shelf()
	_games_logo.visible = CarouselState.front(screen_to) == CarouselState.Front.GAMES and not _row_suppressed
	var games := screen_to == Screen.GAMES and _screen != Screen.PROPERTIES and not _row_suppressed
	var from := _screen
	_screen = screen_to
	_sync_split_layout(false)
	# Arrived, by the animation into or out of the console or straight from another screen; with no console, nothing
	# stands.
	if screen_to in [Screen.CONSOLES, Screen.GAMES] and not _shelves.is_empty():
		_sequence.stand(_pose())
	_show_rail()
	if screen_to in [Screen.ENTERING, Screen.CONSOLE_EDIT, Screen.ORDER]:
		_rail.sink(StudioTokens.TR_RING_SINK_S if screen_to == Screen.ORDER else StudioTokens.TR_GAMES_RAIL_S)
	elif screen_to == Screen.CONSOLES and from != Screen.LEAVING:
		_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S)
	_let_go()
	if screen_to in [Screen.ENTERING, Screen.CONSOLES, Screen.CONSOLE_EDIT, Screen.ORDER]:
		_fade_title(1.0 if screen_to == Screen.CONSOLES else 0.0, 0.0,
			_RING_LEAVE_S if screen_to == Screen.ORDER else StudioTokens.TR_GAMES_FADE_S)
	# The games screen's hints come and go with it; its properties hide and show them themselves.
	if games or screen_to in [Screen.LEAVING, Screen.CONSOLES]:
		_games_hint_fade = Motion.restart(self, _games_hint_fade)
		# Going out, they leave at once with the games, never over the console.
		if screen_to == Screen.LEAVING:
			_games_hints.modulate.a = 0.0
		_games_hint_fade.tween_property(_games_hints, ^"modulate:a",
			1.0 if screen_to == Screen.GAMES and not _row_suppressed else 0.0, StudioTokens.TR_GAMES_HINTS_S)
	Diagnostics.trace("carousel", "screen %s" % Screen.keys()[screen_to])
	_sync_side_panel()
	screen_changed.emit(screen_to)


func _launch() -> void:
	_stop_fly_tween()
	Sounds.play(SoundEffects.Cue.LAUNCH)
	var game := _row.selected_game()
	# The launch fades the hints from there and gives them back whole.
	_hints_arrived()
	_remember()
	var platform := _platforms[game.platform_id]
	# The placeholder brings the game's own medium from its own length away.
	_stand(_appearance.animation_of(platform, game.medium))
	_game_launch.launch(game, game.last_disc, _appearance.insertions[platform.media])
	_was_launching = _game_launch.is_busy()
	_sync_split_layout(true)
	_sync_side_panel()


## Stores the selected game and its platform, for the next start.
func _remember() -> void:
	# The selection saved is the game of the shelf stepped to.
	if _row_is_behind():
		_show_shelf()
	if _shelves.is_empty() or not _row.has_games():
		return
	_positions[_shelves[_shelf].platform_id] = _search.shown_position()
	var result := await android.select_game(_row.selected_game())
	if not result.ok:
		Diagnostics.trace("carousel", "selection not saved (%s): %s" % [result.code, result.detail])


func _show_message(text: String) -> void:
	Sounds.play(SoundEffects.Cue.ERROR)
	_message.text = text
	_message.show()
	_art_progress.give_way(true)
	_message_timer.start(_MESSAGE_S)


func _on_art_changed(change: AndroidServices.ArtChange) -> void:
	var progress := change.progress
	_downloading = progress.done < progress.total and progress.stall.is_empty()
	if change.has_found:
		_art.add(change.found)
		_row.refresh_label(change.found.game_id)
	for game_id in change.absent:
		_art.mark_absent(game_id)
		_row.refresh_label(game_id)
	if not (_screens.visible or _properties.is_open() or _order.is_open()):
		_art_progress.follow(progress)


func _on_art_progress(download: AndroidServices.LabelDownload) -> void:
	if download.running:
		_row.downloading(download.game_id, download.fraction)
	else:
		_row.downloaded(download.game_id)


func _on_row_selection_changed(_game: AndroidServices.Game) -> void:
	_art_focus.start()
	if _screen == Screen.GAMES:
		_show_title()
		_sync_side_panel()


func _on_search_changed() -> void:
	# The row's positions are those of another list now: the pill does not slide by their difference.
	_title_position = _row.selected_position()
	if _front() == CarouselState.Front.GAMES:
		_show_title()
		_sync_side_panel()


func _on_search_opened(open: bool) -> void:
	_games_hints.visible = not open
	_lift = Motion.restart(self, _lift).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_lift.tween_property(_row, ^"position:y", _row_y + (_search_lift if open else 0.0), GameSearch.RISE_S)


func _on_consoles_selection_changed(index: int) -> void:
	_rail.go_to(_consoles.target())
	_console_pos = index
	if _console_pos < 0 or _console_pos >= _rail_entries.size():
		return
	var entry := _rail_entries[_console_pos]
	if str(entry.get("kind", "")) == "shelf":
		_shelf = LinuxStore.as_int(entry.get("shelf_idx", 0), 0)
		_use_platform()
		_row_platform = ""
		_edit_hint.visible = true
		Diagnostics.trace("carousel", "platform %s" % _shelves[_shelf].platform_id)
	elif str(entry.get("kind", "")) == "hub":
		_stand(_hub_idle_animation())
		_focus.gel = _selected_gel()
		_edit_hint.visible = false
		Diagnostics.trace("carousel", "hub %s" % str(entry.get("id", "")))


func _on_clock_timeout() -> void:
	_clock.text = Time.get_time_string_from_system().left(5)


func _on_game_launch_failed(code: StringName) -> void:
	Diagnostics.trace("carousel", "launch failed: %s" % code)
	var platform := _platforms[_shelves[_shelf].platform_id].name
	match code:
		AndroidServices.Result.NOT_INSTALLED, AndroidServices.Result.NO_PLAYER:
			_show_message(tr("No {platform} emulator is installed.").format({"platform": platform}))
		AndroidServices.Result.GAME_MISSING:
			_show_message(tr("This game's file cannot be found: is its SD card or folder still there?"))
		AndroidServices.Result.REHEARSED, AndroidServices.Result.TOO_LATE:
			pass
		_:
			_show_message(tr("The game could not be launched."))


func _selected_gel() -> Color:
	if _is_hub_selected():
		return RailTile.hub_gel(str(_rail_entries[_console_pos].get("id", "")))
	return StudioTokens.NEUTRAL if _shelves.is_empty() else _appearance.gel(_shelves[_shelf].platform_id)


func _open_selected_tile() -> void:
	if _rail_entries.is_empty():
		return
	if _is_hub_selected():
		match str(_rail_entries[_console_pos].get("id", "")):
			"__hub:recent":
				_shelf_zoom_out = false
				_open_game_browser("recent")
			"__hub:pc":
				_open_app_drawer("pc")
			"__hub:apps":
				_open_app_drawer("apps")
		return
	if android != null and android.supports_game_browser():
		_enter_shelf_grid()
		return
	_enter()


func _enter_shelf_grid() -> void:
	if _shelves.is_empty():
		return
	_shelf_zoom_out = true
	_row_suppressed = true
	_row.visible = false
	Sounds.play(SoundEffects.Cue.SELECT)
	_new_games.enter(_shelves[_shelf].platform_id)
	_go(Screen.ENTERING)
	_consoles.face_front()
	_sequence.enter()
	await _sequence.finished
	_go(Screen.GAMES)
	_open_game_browser("grid")


func _back_to_shelf_grid() -> void:
	if _returning_to_grid:
		return
	if _shelves.is_empty():
		_leave()
		return
	_returning_to_grid = true
	_stop_fly_tween()
	_remember()
	var game := _row.selected_game() if _row.has_games() else null
	var cur_id := game.id if game != null else ""
	var pid := _shelves[_shelf].platform_id
	Sounds.play(SoundEffects.Cue.BACK)
	_side_panel.hide_cleanly()

	if game != null and _camera != null and _screens.library != null:
		var pred := _screens.predict_game_slot({
			"mode": _last_browser_mode,
			"library": _screens.library,
			"platform_id": pid,
			"play_stats": android.play_stats(),
		}, cur_id)
		if LinuxStore.as_bool(pred.get("ok", false)) and pred.get("screen_pos") is Vector2:
			var dest_screen: Vector2 = pred["screen_pos"]
			var dest_tx := _grid_to_stage_tx(dest_screen, game.medium)
			_fly_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
			_fly_tween.tween_method(func(t: float) -> void:
				if _row != null and _row.has_games():
					_row.stand(SelectedStand.staged(dest_tx, t))
			, 0.0, 1.0, 0.3)
			_fly_tween.tween_property(_row, ^"neighbours", 0.0, 0.2)
			_fly_tween.tween_property(_pill, ^"modulate:a", 0.0, 0.16)
			_fly_tween.tween_property(_games_logo, ^"modulate:a", 0.0, 0.16)
			_fly_tween.tween_property(_games_hints, ^"modulate:a", 0.0, 0.16)
			await _fly_tween.finished
			_fly_tween = null

	_row_suppressed = true
	_row.visible = false
	_row.stand(SelectedStand.new())
	_row.neighbours = 1.0
	_pill.visible = false
	_pill.modulate.a = 1.0
	_games_logo.visible = false
	_games_logo.modulate.a = 1.0
	_games_hints.visible = false
	_games_hints.modulate.a = 1.0
	_sequence.behind_amount = 1.0
	_returning_to_grid = false
	_open_game_browser(_last_browser_mode, cur_id)


func _show_front(front: bool) -> void:
	_row.visible = not front and not _row_suppressed
	_consoles.visible = not front
	_console_title.visible = not front
	_search.visible = not front
	_games_logo.visible = not front and not _row_suppressed and _front() == CarouselState.Front.GAMES
	_pill.visible = not front and not _row_suppressed and not _shelves.is_empty()
	_games_hints.visible = not front and not _row_suppressed
	_show_rail()
	if front:
		if not _row_suppressed:
			_sequence.behind_amount = 0.0
		_art_progress.hide()
		_side_panel.hide_cleanly()
		_focus.gel = _selected_gel()
	else:
		_sync_split_layout(false)
		_sync_side_panel()


func _left_split_world_dx() -> float:
	var vp := get_viewport().get_visible_rect().size
	if vp.x <= 1.0 or _camera == null or _row == null:
		return 0.0
	var depth := _camera.global_position.z - _row.global_position.z
	var center_y := _camera.unproject_position(_row.to_global(Vector3.ZERO)).y
	var stage_mid := ScreenLayout.at(get_viewport()).on_stage(CarouselLayout.FRAME / 2.0).x
	var origin_world := _camera.project_position(Vector2(stage_mid, center_y), depth)
	var target_world := _camera.project_position(Vector2(vp.x * 0.27, center_y), depth)
	return target_world.x - origin_world.x


func _sync_split_layout(animated := false) -> void:
	if not is_node_ready() or _camera == null or _row == null:
		return
	var split := android != null and android.supports_side_panel() and _screen == Screen.GAMES \
		and not _row_suppressed and not _game_launch.is_busy()
	var target_x := _left_split_world_dx() if split else 0.0
	if _split_tween:
		_split_tween.kill()
	if animated:
		_split_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_split_tween.tween_property(_row, ^"position:x", target_x, 0.24)
	else:
		_row.position.x = target_x
	var vp_w := get_viewport().get_visible_rect().size.x
	_pill.max_width_override = maxf(320.0, vp_w * 0.46) if split and vp_w > 0.0 else -1.0
	_pill.center_ratio = 0.27 if split else 0.5
	var anchor_x := 0.27 if split else 0.5
	var logo_w := _games_logo.size.x if _games_logo.size.x > 0.0 else 416.0
	_games_logo.anchor_left = anchor_x
	_games_logo.anchor_right = anchor_x
	_games_logo.offset_left = -logo_w / 2.0
	_games_logo.offset_right = logo_w / 2.0


func _come_in() -> void:
	_resting.wake()
	_show_front(false)
	_arrive()


## The ring back once a form is gone, as after the settings: the console whole, just under its size, easing to it
## with no overshoot, the rail, the title and the hints coming with it.
func _come_back(from := StudioTokens.TR_SETTINGS_RECEDE) -> void:
	_resting.wake()
	_show_front(false)
	_consoles.arrival = from
	_arrival = Motion.restart(self, _arrival)
	_arrival.tween_property(_consoles, ^"arrival", 1.0, _RETURN_S).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_console_title.modulate.a = 0.0
	_rail.ground_alpha = 0.0
	_fade_title(1.0, 0.0, _RETURN_S)
	_rail.sunk = 1.0
	_rail.rise(_RETURN_S)


func _arrive() -> void:
	_consoles.arrival = _ARRIVAL_POINT
	_console_title.modulate.a = 0.0
	_rail.ground_alpha = 0.0
	_pill.modulate.a = 0.0
	_arrival = Motion.restart(self, _arrival).set_parallel()
	_arrival.tween_property(_consoles, ^"arrival", 1.0, _ARRIVAL_S).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
	# The pill names a game: it shows only over the games; the console's name only over the consoles.
	if _screen == Screen.GAMES:
		_arrival.tween_property(_pill, ^"modulate:a", 1.0, StudioTokens.TR_GAMES_FADE_S).set_delay(_PILL_ARRIVES_S)
	elif _screen == Screen.CONSOLES:
		_fade_title(1.0, _TITLE_ARRIVES_S)
		_rail.sunk = 1.0
		_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S, _TITLE_ARRIVES_S)


## Pressed as the games screen's hints come or go, they arrive at once: what fades them next is their only writer.
func _hints_arrived() -> void:
	if _games_hint_fade and _games_hint_fade.is_running():
		_games_hint_fade.custom_step(StudioTokens.TR_GAMES_HINTS_S)


func _show_rail() -> void:
	var shown := _console_title.visible and not _shelves.is_empty() and _front() != CarouselState.Front.GAMES
	_rail.visible = shown


## The console's name fades to [param alpha] after [param delay_s], instead of any fade under way:
## going into a console while it still comes in must not show it there.
func _fade_title(alpha: float, delay_s := 0.0, fade_s := StudioTokens.TR_GAMES_FADE_S) -> void:
	_title_fade = Motion.restart(self, _title_fade).set_parallel()
	_title_fade.tween_property(_console_title, ^"modulate:a", alpha, fade_s).set_delay(delay_s)
	# The frame and the pool leave with it; the tiles sink.
	_title_fade.tween_property(_rail, ^"ground_alpha", alpha, fade_s).set_delay(delay_s)


## The settings over the consoles screen or the games screen, until closed; the consoles come in
## again if a console had to be added meanwhile, the last one removed.
func _open_settings() -> void:
	Sounds.play(SoundEffects.Cue.SETTINGS)
	_cover()
	_hints_arrived()
	var settings: SettingsMenu = _screens.get_node("%Settings")
	settings.gel = _selected_gel()
	var transition := SettingsTransition.new(settings, _screen == Screen.GAMES, _row, _consoles,
		_console_title, _pill, _games_hints, _search, _sequence, _rail, _games_logo, [_arrival, _title_fade])
	var emptied := await _screens.open_settings()
	var prev_hidden := _hidden_shelves.duplicate()
	_refresh_hidden_shelves()
	transition.restore(_screens.arrived)
	_uncover(emptied and not _screens.arrived)
	if not emptied and _screens.library != null and not _shelves.is_empty() and _hidden_shelves != prev_hidden:
		_sync_rail_items(_screen != Screen.ORDER)
		_show_platform()
	transition.resume([_arrival, _title_fade])


func _can_open_escape_menu() -> bool:
	return android != null and android.supports_escape_menu() and _shown and _screen == Screen.CONSOLES \
		and _can(CarouselState.Take.PRESS) \
		and not (_search.is_open() or _toss.is_busy() or _game_launch.is_busy() or _properties.is_open() or _order.is_open())


func _open_escape_menu() -> void:
	Sounds.play(SoundEffects.Cue.SETTINGS)
	_add_ball.close(false)
	_cover()
	var choice := await _screens.open_escape_menu()
	if choice == &"quit":
		_remember()
		get_tree().quit()
		return
	_uncover(choice == &"settings_emptied" and not _screens.arrived)


func _open_app_drawer(mode: String = "apps") -> void:
	Sounds.play(SoundEffects.Cue.OPEN)
	_cover()
	await _screens.open_app_drawer(mode, _row.games_float)
	_uncover(false)


func _open_game_browser(mode: String, selected_game_id := "") -> void:
	if _shelves.is_empty() or _screens.library == null:
		return
	_last_browser_mode = mode
	Sounds.play(SoundEffects.Cue.OPEN)
	_cover()
	var current_pid := _shelves[_shelf].platform_id
	var pick := await _screens.open_game_browser({
		"mode": mode,
		"library": _screens.library,
		"platform_id": current_pid,
		"selected_game_id": selected_game_id,
		"platforms": _platforms,
		"appearance": _appearance,
		"demo": _demo,
		"art": _art,
		"games_float": _row.games_float,
		"play_stats": android.play_stats(),
	})
	if str(pick.get("action", "")) == "jump":
		_row_suppressed = false
		_uncover(false)
		_jump_to_library_game(str(pick.get("platform_id", "")), str(pick.get("game_id", "")), pick)
		return
	_uncover(false)
	if _shelf_zoom_out and _screen == Screen.GAMES:
		_shelf_zoom_out = false
		_row_suppressed = true
		await _leave()
		_row_suppressed = false
	else:
		_row_suppressed = false


func _jump_to_library_game(platform_id: String, game_id: String, pick: Dictionary = {}) -> void:
	if platform_id.is_empty() or game_id.is_empty():
		return
	var target_idx := -1
	for shelf in _shelves:
		if shelf.platform_id == platform_id:
			for gi in shelf.games.size():
				if shelf.games[gi].id == game_id:
					target_idx = gi
					break
			break
	if target_idx < 0:
		return
	if _screen == Screen.GAMES and _shelves[_shelf].platform_id == platform_id:
		if _search.is_filtered():
			_search.clear()
		_positions[platform_id] = target_idx
		_row.jump(target_idx, 1, 0.0)
		_reveal_jumped_game(pick)
		return
	_show_library(_screens.library, platform_id, {platform_id: game_id})
	if _screen == Screen.CONSOLES:
		_shelf_zoom_out = true
		await _enter()
		_play_pick_zoom(pick)
	elif _screen == Screen.GAMES:
		_reveal_jumped_game(pick)


func _reveal_jumped_game(pick: Dictionary) -> void:
	_row.visible = true
	_sync_split_layout(false)
	_play_pick_zoom(pick)
	_row.arrange()
	_show_title()
	_games_hints.visible = true
	_games_hints.modulate.a = 1.0
	_show_games_logo()
	_sync_side_panel()


func _stop_fly_tween() -> void:
	if _fly_tween:
		_fly_tween.kill()
		_fly_tween = null
	if _row != null:
		_row.stand(SelectedStand.new())
		_row.neighbours = 1.0
	if _pill != null:
		_pill.modulate.a = 1.0


func _grid_to_stage_tx(screen_pos: Vector2, medium: String) -> Transform3D:
	var depth := _camera.global_position.z - _row.global_position.z
	var world_pt := _camera.project_position(screen_pos, depth)
	var grid_rot := GamesLayout.new(medium).chosen.basis.orthonormalized()
	return Transform3D(grid_rot.scaled(Vector3.ONE * 0.58), _row.to_local(world_pt))


func _play_pick_zoom(pick: Dictionary) -> void:
	_stop_fly_tween()
	if not LinuxStore.as_bool(pick.get("has_origin", false)):
		return
	var pos_var: Variant = pick.get("from_screen_pos")
	if not (pos_var is Vector2) or _camera == null or _row == null or not _row.has_games():
		return
	var from_screen: Vector2 = pos_var
	var start_tx := _grid_to_stage_tx(from_screen, _row.selected_game().medium)

	_row.neighbours = 0.0
	_row.stand(SelectedStand.staged(start_tx, 1.0))
	_pill.modulate.a = 0.0
	_fly_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_fly_tween.tween_method(func(t: float) -> void:
		if _row != null and _row.has_games():
			_row.stand(SelectedStand.staged(start_tx, t))
	, 1.0, 0.0, 0.38)
	_fly_tween.tween_property(_row, ^"neighbours", 1.0, 0.34)
	_fly_tween.tween_property(_pill, ^"modulate:a", 1.0, 0.24).set_delay(0.14)
	_fly_tween.chain().tween_callback(func() -> void:
		_fly_tween = null
		if _row != null:
			_row.stand(SelectedStand.new())
			_row.neighbours = 1.0
	)


## The selected console shown as the model in [param folder], the library's choice unchanged.
func _show_variant(folder: String) -> void:
	if _is_hub_selected():
		return
	if folder == _consoles.selected().folder:
		return
	var shown := _console_variants.duplicate()
	shown[_shelves[_shelf].platform_id] = folder
	_show_variants(shown)


func _show_variants(variants: Dictionary[String, String]) -> void:
	_appearance.use_variants(variants)
	_consoles.replace_selected(_console_item(_shelves[_shelf]))
	# The selected console stands as its own model's launch animation has it.
	_stand(_appearance.animation_of(_platforms[_shelves[_shelf].platform_id], _row.selected_game().medium))


## The selected console's edit, over the ring until it is saved, given up or removed; the consoles come in again if
## the last one was removed and another added meanwhile.
func _edit_console() -> void:
	if _is_hub_selected():
		return
	Sounds.play(SoundEffects.Cue.PROPERTIES)
	_cover()
	_leave_consoles(Screen.CONSOLE_EDIT)
	_edited_platform = _shelves[_shelf].platform_id
	var emptied := await _screens.edit_console(_edited_platform)
	_edited_platform = ""
	# The form is gone: only now does the ring come in, never moving under it, unless a console added meanwhile
	# already arrived on it.
	if _screen == Screen.CONSOLE_EDIT:
		_go(Screen.CONSOLES)
	if not (emptied and _screens.arrived):
		_come_back()
	_uncover()
	_reopen_add_ball()


func _reopen_add_ball() -> void:
	if _ways.holds(&"ui_up"):
		_add_ball.open()


func _open_order() -> void:
	Sounds.play(SoundEffects.Cue.RING_OPEN)
	_leave_consoles(Screen.ORDER)
	if _rail_entries.size() > _shelves.size():
		_sync_rail_items(false)
	_order.open(_platform_ids(), _shelf)


func _leave_consoles(screen_to: Screen) -> void:
	_add_ball.close(false)
	_art_progress.hide()
	_go(screen_to)


func _platform_ids() -> Array[String]:
	var platform_ids: Array[String] = []
	for shelf in _shelves:
		platform_ids.append(shelf.platform_id)
	return platform_ids


func _on_consoles_ordered(order: Array[String]) -> void:
	var row := _platform_ids()
	var indices: Array[int] = []
	var shelves: Array[AndroidServices.Shelf] = []
	for platform_id in order:
		indices.append(row.find(platform_id))
		shelves.append(_shelves[indices.back()])
	_screens.library.shelves = shelves
	_shelf = indices.find(_shelf)
	_consoles.reorder(indices)
	var folders: Array[String] = []
	for index in _shelves.size():
		folders.append(_consoles.console_at(index).folder)
	_rail.show_consoles(folders, _consoles.target())
	_show_rail()


## The ring starts closing: the rail rises and the consoles screen's frame, pool and title come back as the console
## pointed at glides to the middle.
func _on_order_closing(duration: float) -> void:
	var time_ratio := duration / _RING_CLOSE_S
	# A console just added lands with the rail and its name, not after them.
	var after := time_ratio if _holder == Holder.CAROUSEL else 0.0
	_console_title.show()
	_show_rail()
	_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S * time_ratio, _RING_RISE_AFTER_S * after)
	_fade_title(1.0, _RING_BACK_AFTER_S * after, _RING_BACK_S * time_ratio)


func _on_order_closed() -> void:
	_shelf = _consoles.selected_index()
	if android != null and android.is_fork_enabled():
		_sync_rail_items(true)
	else:
		_console_pos = _shelf
	_go(Screen.CONSOLES)
	_reopen_add_ball()


func _open_properties() -> void:
	# They would take no press but B until the answer B let go comes.
	if _properties.awaits_answer():
		Diagnostics.trace("carousel", "properties refused: an answer let go is still awaited")
		return
	Sounds.play(SoundEffects.Cue.PROPERTIES)
	_row.freeze()
	_art_progress.hide()
	_go(Screen.PROPERTIES)
	_focus.gel = _selected_gel()
	_properties.open()


func _add_console() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	_cover(true)
	_holder = Holder.FORM_ASKED
	if _form_entry == null:
		_form_entry = FormEntry.new()
		add_child(_form_entry)
	_rail.sink(StudioTokens.TR_RING_SINK_S)
	_fade_title(0.0, 0.0, _RING_LEAVE_S)
	_form_entry.open(_add_ball)
	_form_wait = Motion.restart(self, _form_wait)
	_form_wait.tween_interval(StudioTokens.TR_FORM_AT_S)
	await _form_wait.finished
	var added := await _screens.add_console()
	_add_ball.close(false)
	# Given up, the ring comes in once the form is gone, never under it; a console added arrived on it already.
	if not added:
		_come_back()
	_uncover()
	_reopen_add_ball()


func _on_screens_form_leaving() -> void:
	_appearance.let_go_ahead()
	if _holder not in _FORM:
		return
	_holder = Holder.FORM_GIVEN_UP
	_form_entry.close(_add_ball, _screens.get_node(^"%AddConsole/%Type") as StepField)


## The console goes as soon as a form shows over it: seen through the form, a 3D model reads as half transparent, its
## insides showing. The ring comes in again once the form is gone ([method _uncover]).
func _keep_console_away() -> void:
	_consoles.hide()


## The screens cover the carousel: at once, but for the form, which comes in over the rail and the frame and hides them
## once it is there; the console goes as soon as the form shows.
func _on_screens_covering() -> void:
	if _holder == Holder.FORM_ASKED:
		_holder = Holder.FORM_COMING
		_form_wait = Motion.restart(self, _form_wait)
		# The console goes at once as the form starts to show over it, never seen through it.
		_form_wait.tween_interval(StudioTokens.TR_FORM_AT_S)
		_form_wait.tween_callback(_keep_console_away)
		_form_wait.tween_interval(StudioTokens.TR_FORM_OPEN_S - 2.0 * StudioTokens.TR_FORM_AT_S)
		await _form_wait.finished
		# Given up, or gone, meanwhile: they are not covered any more.
		if _holder != Holder.FORM_COMING:
			return
		_holder = Holder.FORM_COVERING
		_add_ball.close(false)
	if _screens.visible:
		_show_front(true)


## The screens flow comes in front: it holds the presses until [method _uncover].
func _cover(keeping_ball := false) -> void:
	_toss.finish()
	_show_waiting_shelf()
	_holder = Holder.FLOW
	_message_timer.stop()
	_on_message_timer_timeout()
	# A direction let go under the screens never reaches the row, nor the ribbon.
	_row.freeze()
	_search.let_go()
	_art_progress.hide()
	if not keeping_ball:
		_add_ball.close(false)


## The last console of the row placed on the ring of the others as the form's Add does, for the benchmarks: true once it
## is, and the consoles screen shows again.
func place_last_console() -> bool:
	_cover()
	_show_front(true)
	var last: String = _platform_ids().back()
	var placed := await _place_console(_screens.library, last)
	_uncover()
	return placed


## The screens flow closed: the carousel shows again and holds the presses, coming in when [param coming_in] (it was
## left with no console meanwhile and the one added did not arrive on it).
func _uncover(coming_in := false) -> void:
	if coming_in:
		_come_in()
	else:
		_show_front(false)
	_holder = Holder.CAROUSEL
	# The screens took the releases meanwhile.
	_direction.read_again()
	_ways.read_again()


## The added console glides to the middle with up to two shelves; otherwise the ring places it.
## True once landed; false on cancellation, including a row removed during the flight.
func _place_console(library: AndroidServices.Library, platform_id: String) -> bool:
	_appearance.keep_ahead()
	_demo = false
	_show_library(library, platform_id)
	_remember()
	if _shelves.size() <= 2:
		_screens.hide()
		_show_front(false)
		_console_title.modulate.a = 0.0
		_console_arrival = ConsoleArrival.new()
		add_child(_console_arrival)
		var arrived := await _console_arrival.play(_consoles)
		_console_arrival.queue_free()
		_console_arrival = null
		if not arrived:
			return false
		# Landed whole: what stands around it comes with it.
		_come_back(1.0)
		return true
	if _rail_entries.size() > _shelves.size():
		_sync_rail_items(false)
	_consoles.show()
	_console_title.modulate.a = 0.0
	_rail.ground_alpha = 0.0
	_rail.sunk = 1.0
	var placed := await _order.place(_platform_ids(), platform_id)
	if placed and android != null and android.is_fork_enabled():
		_shelf = _consoles.selected_index()
		_sync_rail_items(true)
	if not placed:
		_show_front(true)
	return placed


func _on_screens_library_edited(library: AndroidServices.Library) -> void:
	_art.keep_only(library.games)
	# Edited from the ring, the ring stays on the console edited, unless it was removed.
	_show_library(library, _edited_platform)
	# Shown again from the start, the carousel is back on the consoles screen.
	if _screen == Screen.GAMES:
		_go(Screen.CONSOLES)


func _on_game_details_loaded(details: Dictionary) -> void:
	_side_panel.apply_loaded_details(details)


func _on_ra_fetch_timeout() -> void:
	if not android.supports_side_panel() or _screen != Screen.GAMES or not _shown or not _row.has_games():
		return
	var g := _row.selected_game()
	if g != null:
		android.request_game_details(g.id, false)


func _sync_side_panel() -> void:
	var show_panel := android.supports_side_panel() and _shown and _screen == Screen.GAMES \
		and not _row_suppressed and not _shelves.is_empty() and _row.has_games() \
		and not _properties.is_open() and not _game_launch.is_busy()
	if not show_panel:
		_ra_timer.stop()
		_side_panel.hide_cleanly()
		return
	var game := _row.selected_game()
	if game == null:
		_side_panel.hide_cleanly()
		return
	_side_panel.set_gel(_selected_gel())
	_side_panel.show_animated()
	_side_panel.show_snapshot(game, android.game_details_snapshot(game.id))
	_ra_timer.start()


func _on_screens_welcome_closed() -> void:
	_top_bar.show()


func _on_background_scan_progress(info: Dictionary) -> void:
	if not _shown:
		return
	var running := LinuxStore.as_bool(info.get("running", false))
	var msg := str(info.get("message", ""))
	if running:
		_scan_popup.show_scanning(msg)
	elif not msg.is_empty():
		_scan_popup.finish_scanning(msg)
	else:
		_scan_popup.hide_popup()


func _on_background_library_reloaded(answer: AndroidServices.LibraryAnswer) -> void:
	if not answer.ok:
		return
	for art in answer.art:
		_art.add(art)
	for game_id in answer.absent:
		_art.mark_absent(game_id)
	_art.keep_only(answer.library.games)
	if not _game_launch.is_busy():
		var shown_id := _shelves[_shelf].platform_id if _shelf >= 0 and _shelf < _shelves.size() else ""
		_show_library(answer.library, shown_id)


func _on_message_timer_timeout() -> void:
	_message.hide()
	_art_progress.give_way(false)


func _on_art_focus_timeout() -> void:
	_show_waiting_shelf()
	if _row.has_games():
		android.art_focus(_row.games_around(CarouselLayout.REACH))

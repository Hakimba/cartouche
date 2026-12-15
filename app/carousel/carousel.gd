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
## On the games screen, holding R1 then pressing up (or the chip beside the clock) goes up to the shelf of the console's
## games on the player's server, in their boxes ([BoxRow], [ShelfClimb]); left and right move along it, B or R1 + down
## comes back down to the games. On the consoles screen, the same goes up to the server's consoles ([ServerConsolesView],
## [RingClimb]), only to add them: A on one Cartouche has but the ring does not opens the form adding it, without its
## type line; once added it drops onto the ring like loot ([ConsoleLoot]), then its server games come as the form said.
## What a read of the server found new ([NewServerGames]) is marked as the new games are: a glowing dot over each new
## game's box until the player moves past it, and a count in the chip by the clock until that shelf, or the server's
## consoles, open.
## While no server is paired (and none is made up), either chip opens the server's page first, then goes on. With no
## console yet, "No console" climbs to the server's consoles the same way ([member ScreenFlow.climb]), B coming back to it.
## A console set up stands on the ring with no game yet: its games screen is empty, B and R1 + up still lead out.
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
## The server's consoles, or the server's page before them, were left for the ring: [param added] when one of them was
## added onto it.
signal server_consoles_left(added: bool)

enum Screen { CONSOLES, ENTERING, GAMES, LEAVING, PROPERTIES, CONSOLE_EDIT, ORDER, SHELF, SERVER, CLOSE_UP, GAME_CLOSE_UP }
## Who holds the presses, whatever the screen: the screens in front (and the start), the carousel, or the form adding
## a console, asked by the "+" (the screens not shown yet), coming in over the rail and the frame still in view,
## covering them, or given up (leaving, the consoles back once it is gone). Changed only by [method _cover],
## [method _uncover] and the form's steps.
enum Holder { FLOW, CAROUSEL, FORM_ASKED, FORM_COMING, FORM_COVERING, FORM_GIVEN_UP }

const _APPEARANCE := "res://data/carousel/appearance.json"
const _MESSAGE_S := 4.0
## How many places from the side the games of a console switched to (L2, R2) glide in from.
const _SWITCH_SLIDE := 1.5
## How many boxes on each side of the first the shelf asks ahead for the consoles a switch goes to.
const _ASKED_AROUND := 2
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
## Between the hint of the games chosen and the shelf's hints after it.
const _CHOICE_GAP := 16.0
const _BEHIND_FADE_S := 0.3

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
var _screen := Screen.CONSOLES
var _console_arrival: ConsoleArrival
var _positions: Dictionary[String, int] = {}
## On a dual-screen device, a game put in to come down into its games under the boxes: its console, and the games that
## console had before, the one it has after being it.
var _arriving := false
var _arriving_to := ""
var _arriving_from := PackedStringArray()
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
## L2 and R2, the console before and after: an analog trigger sends a stream of moves, only its push is a press.
var _triggers := HeldDirection.new({&"console_previous": -1, &"console_next": 1})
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
## The box in the middle of the shelf as last seen there; none elsewhere.
var _middle_box: AndroidServices.ServerGame
## The server's games of each console holding some, in their shelf's order: grouped once, read on every press.
var _served_games: Dictionary[String, Array] = {}
## The games of the player's server, each console's together in its shelf's order.
var _server := AndroidServices.ServerShelf.new():
	set(shelf):
		_server = shelf
		_served_games.clear()
		for game in shelf.games:
			var games: Array = _served_games.get_or_add(game.platform_id, [])
			games.append(game)
## The position of the box the shelf's title names, for the way its text slides.
var _box_position := 0
## Whether a server is paired: from either chip, its page comes first otherwise.
var _paired := false
## Paired from the games' chip: the shelf of boxes opens once the server's games of the console are read.
var _heading_up := false

@onready var _room: WorldEnvironment = $Environment
@onready var _row: ShelfRow = %Row
@onready var _consoles: ConsoleRow = %Consoles
@onready var _sequence: ConsoleSequence = %Sequence
@onready var _clock: StudioPill = %Clock
@onready var _console_title: Control = %ConsoleTitle
## The consoles screen's hints, the title's: on a dual-screen device's lower screen, they still come and go with it.
@onready var _console_hints: HintRow = %ConsoleHints
@onready var _rail: ConsoleRail = %ConsoleRail
@onready var _add_ball: AddBall = %AddBall
@onready var _camera: Camera3D = $Camera
@onready var _battery: BatteryChip = %Battery
@onready var _resting: Resting = %Resting
@onready var _art_progress: ArtBar = %ArtProgress
@onready var _art: GameArt = %Art
@onready var _pill: GameTitlePill = %Pill
@onready var _no_games: NoGames = %NoGames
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
@onready var _arrange_hint: Control = %Arrange
@onready var _search: GameSearch = %Search
@onready var _title_marks: TitleMarks = %TitleMarks
@onready var _clear_hint: Control = %ClearFilter
@onready var _random_hint: Control = %RandomHint
@onready var _switches: ConsoleSwitches = %Switches
@onready var _boxes: BoxRow = %Boxes
@onready var _box_pill: GameTitlePill = %BoxPill
@onready var _shelf_hints: HintRow = %ShelfHints
@onready var _shelf_chip: ShelfChip = %ShelfChip
@onready var _states: ShelfStates = %ShelfStates
@onready var _notice: ServerNotice = %Notice
@onready var _choice_hints: HintRow = %ChoiceHints
@onready var _use_choice: ButtonHint = %UseChoice
@onready var _box_search: GameSearch = %BoxSearch
@onready var _box_clear_hint: Control = %BoxClearFilter
@onready var _box_back_hint: Control = %BoxBack
@onready var _box_deselect_hint: Control = %BoxDeselect
@onready var _close_up_hints: HintRow = %CloseUpHints
@onready var _server_consoles: ServerConsolesView = %ServerConsoles
@onready var _touch := CarouselTouch.new(_consoles, _row, _boxes, _rail, _add_ball)
@onready var _toss := GameToss.new()
@onready var _new_games := NewGames.new()
@onready var _dots := NewGameDots.new()
@onready var _new_server := NewServerGames.new()
@onready var _box_dots := NewGameDots.new()
@onready var _climb := ShelfClimb.new()
@onready var _put_in := BoxPutIn.new()
@onready var _close_up := BoxCloseUp.new()
@onready var _game_close_up := GameCloseUp.new()
@onready var _ring_climb := RingClimb.new()
## A game put in falling into its games, on a dual-screen device's lower screen under the boxes.
@onready var _drop := GameDrop.new()
@onready var _loot := ConsoleLoot.new()
## What a dual-screen device's lower screen shows while it does: the games and the consoles are picked there, the
## server's boxes on the main screen.
@onready var _lower := ScreenShare.new([_row, _pill, _games_hints, _search, _dots, _rail, _console_hints,
	_server_consoles] as Array[Node])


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
	# Its parts on the lower screen are its own, though out of its tree: gone with it, at once.
	_lower.free_shared()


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
	_screens.console_pose_kept.connect(func(pose: StringName) -> void: _sequence.pose = pose)
	_screens.server_setting_kept.connect(func(key: StringName, value: Variant) -> void:
		if key == &"notifications":
			_notice.on = value)
	_screens.platform_chosen.connect(func(platform_id: String) -> void:
		var platform := _platforms[platform_id]
		_appearance.load_ahead(platform.medium, platform.media))
	var form: AddConsole = _screens.get_node("%AddConsole")
	form.ring = _consoles
	form.sun = $Sun
	_game_launch.android = android
	_toss.row = _row
	_toss.pill = _pill
	_toss.top.assign([_games_logo, _switches])
	_switches.corners.assign([_clock, _battery])
	_switches.logo = _games_logo
	# Up pressed just before R1: read again with R1 held, the way up to the shelf of boxes.
	_toss.gave_way.connect(func() -> void:
		var up := InputEventAction.new()
		up.action = &"ui_up"
		up.pressed = true
		_handle_input(up, false))
	add_child(_toss)
	_new_games.android = android
	_new_games.platforms = func() -> PackedStringArray:
		return _screens.library.with_folders() if _screens.library else PackedStringArray()
	_new_games.changed.connect(_show_badges)
	add_child(_new_games)
	_climb.games = _row
	_climb.boxes = _boxes
	_climb.games_title = _pill
	_climb.boxes_title = _box_pill
	_climb.boxes_hints = _shelf_hints
	_climb.consoles = _consoles
	_drop.row = _row
	add_child(_drop)
	add_child(_climb)
	_states.android = android
	_states.boxes = _boxes
	_states.line = %StateLine
	_states.pill = _box_pill
	_states.chip = _shelf_chip
	_states.put_in_asked.connect(_put_in_game)
	_states.put_in_done.connect(func(platform_id: String) -> void: _new_games.read_console(platform_id))
	_states.finished.connect(_tell)
	_states.choice_changed.connect(_show_shelf_keys)
	_notice.allowed = func() -> bool:
		return (_shown and _screen in [Screen.CONSOLES, Screen.GAMES, Screen.SHELF, Screen.CLOSE_UP, Screen.GAME_CLOSE_UP]) \
			or _screens.shows_settings()
	_notice.away = _game_launch.is_inserting
	_put_in.boxes = _boxes
	_put_in.texts_faded.connect(_fade_shelf_texts)
	add_child(_put_in)
	_close_up.boxes = _boxes
	_close_up.hints = _close_up_hints
	_close_up.texts_faded.connect(_fade_shelf_texts)
	add_child(_close_up)
	_game_close_up.row = _row
	_game_close_up.hints = _close_up_hints
	_game_close_up.texts_faded.connect(_fade_games_texts)
	add_child(_game_close_up)
	_dots.row = _row
	_dots.new_games = _new_games
	# Over the games, under their title.
	add_child(_dots)
	move_child(_dots, _pill.get_index())
	_new_server.android = android
	add_child(_new_server)
	_new_server.changed.connect(_on_new_server_changed)
	_box_dots.row = _boxes
	_box_dots.new_games = _new_server
	add_child(_box_dots)
	move_child(_box_dots, _box_pill.get_index())
	_share_clock()
	_clock.position = StudioTokens.CLOCK.position
	_clock.size = StudioTokens.CLOCK.size
	_resting.smooth_motion = func() -> bool:
		return _screen == Screen.GAMES and _row.is_visible_in_tree() and _row.games_float and _row.pace > 0.0
	_resting.moving = func() -> bool:
		return _downloading or not _can(CarouselState.Take.REST) or _screens.is_playing() or _order.is_open() \
			or _properties.is_open() \
			or (_console_arrival and _console_arrival.is_playing()) or _loot.is_playing()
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
	var asked_server := AndroidServices.Asked.new(android.server_shelf)
	for platform in android.catalog.platforms:
		_platforms[platform.id] = platform
	_appearance = Appearance.read(_APPEARANCE)
	var read_ms := Time.get_ticks_msec()
	_consoles.position.y -= _world_height(_CONSOLES_LOWER_PX, _consoles)
	_consoles.home = _consoles.transform
	_lay_out()
	get_viewport().size_changed.connect(_lay_out)
	_console_title.visibility_changed.connect(_show_rail)
	_row_y = _row.position.y
	_search_lift = _world_height(_SEARCH_LIFT_PX, _row)
	_search.android = android
	_search.row = _row
	_search.changed.connect(_on_search_changed)
	_search.opened.connect(_on_search_opened)
	_box_search.android = android
	_box_search.row = _boxes
	_box_search.server = true
	_box_search.changed.connect(_on_box_search_changed)
	_box_search.opened.connect(_on_box_search_opened)
	_screens.place = _place_console
	_screens.drop = _drop_console
	_screens.climb = _climb_from_nothing
	_ring_climb.consoles = _consoles
	_ring_climb.page = _server_consoles
	add_child(_ring_climb)
	_loot.consoles = _consoles
	_loot.page = _server_consoles
	add_child(_loot)
	$Backdrop.add_child(_loot.glow)
	_server_consoles.android = android
	_server_consoles.folder_of = func(platform_id: String) -> String:
		return ConsoleManifest.folder_of(_appearance.console_of(platform_id)) if _platforms.has(platform_id) else ""
	_touch.entered.connect(_enter)
	_sequence.games_arrived.connect(_show_games_logo)
	_touch.long_pressed.connect(_long_press)
	_touch.lifted.connect(_let_go)
	_touch.tossed.connect(_toss_selected)
	_touch.server = _server_consoles
	_touch.brought_close.connect(_bring_close)
	_touch.shelf_left.connect(_leave_shelf)
	_touch.added.connect(_add_from_server)
	_row.camera = _camera
	_boxes.camera = _camera
	_sequence.follow(_lower.parts)
	SecondScreen.shown_changed.connect(_share_screens)
	SecondScreen.touched.connect(_touch_lower)
	if SecondScreen.is_shown():
		_share_screens(true)
	_boxes.selection_changed.connect(_show_box_title)
	_boxes.scans_wanted.connect(android.server_art)
	android.server_art_found.connect(_keep_server_art)
	resized.connect(func() -> void:
		if _shown and _row.has_games():
			_show_title()
		if _on_boxes():
			_show_box_title())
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
	var awaited_ms := Time.get_ticks_msec()
	var answer: AndroidServices.LibraryAnswer = await asked_library.taken()
	if not answer.ok:
		Diagnostics.trace("carousel", "library not read (%s): %s" % [answer.code, answer.detail])
	# A demo library's made-up server holds nothing new, whatever the player's own did when the scene came.
	_new_server.read()
	var settings: AndroidServices.SettingsAnswer = await asked_settings.taken()
	_server = await asked_server.taken()
	# The paired server read again: its boxes are the new ones from the next time a shelf of boxes is shown.
	android.server_shelf_changed.connect(_on_server_read)
	_paired = ServerScreen.paired(android.server_link())
	android.server_link_changed.connect(func(link: AndroidServices.ServerLink) -> void:
		_paired = ServerScreen.paired(link)
		_show_chip())
	# The plugin knows where the server's games stand once it has sent them.
	_states.follow()
	var answered_ms := Time.get_ticks_msec()
	_row.games_float = settings.games_float
	_row.games_in_line = settings.games_in_line
	_sequence.pose = settings.console_pose
	_notice.on = settings.notifications
	if settings.has_button_style:
		Controls.style = settings.button_style
	EdgeSmoothingScreen.smooth(get_viewport(), EdgeSmoothingScreen.MSAA[settings.edge_smoothing])
	get_tree().call_group(&"edge_smoothing", &"smoothing_changed")
	for art in answer.art:
		_art.add(art)
	for game_id in answer.absent:
		_art.mark_absent(game_id)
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_toss.finish()
		_let_go()
		_remember()
		# A button let go meanwhile never reaches the app: the row stops, the ball closes, the first press back is one.
		_row.release(_direction.direction)
		_boxes.release(_direction.direction)
		_direction.let_go()
		_ways.let_go()
		_triggers.let_go()
		_add_ball.close(false)
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		# Where the system tells no change of its theme, it is read again on the way back.
		_follow_system_theme()
		# Games may have been copied into the folders meanwhile, or deleted. The first comes before the carousel is set up,
		# which reads them once shown.
		if is_node_ready():
			_new_games.read_again()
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
	var gone := _front() == CarouselState.Front.GAMES and not _game_launch.is_inserting()
	# While a launch is checked, and as the black fades after the game, they stay away.
	var behind := 0.0 if gone and _game_launch.is_busy() \
		else move_toward(_sequence.behind_amount, 0.0 if gone else 1.0, delta / _BEHIND_FADE_S)
	# Outside a launch, they leave as the games come, and come back as the games leave.
	if not _game_launch.is_inserting():
		behind = minf(behind, 1.0 - _row.neighbours)
	if behind != _sequence.behind_amount:
		_sequence.behind_amount = behind
	_follow_title()
	var now: int = clock.call()
	_touch.hold(now, _touchable)
	# Read once, after a long press may have opened a screen; nothing below changes it but the shelf made again, which
	# stops the row's glide: a library read again asks anew.
	var under_way := _busy()
	var taken := CarouselState.takes(_screen, _holder, under_way)
	var stick := Input.get_vector(&"inspect_left", &"inspect_right", &"inspect_up", &"inspect_down")
	_consoles.inspect(stick if (taken & CarouselState.Take.CONSOLE_STICK) != 0 else Vector2.ZERO)
	if (under_way & CarouselState.FLYING) == 0:
		_row.inspect(stick if _front() == CarouselState.Front.GAMES and not _on_boxes() and _screen != Screen.GAME_CLOSE_UP \
			else Vector2.ZERO)
		_boxes.inspect(stick if _screen == Screen.SHELF else Vector2.ZERO)
	if (taken & CarouselState.Take.PRESS) != 0:
		var looking := Input.get_vector(&"ui_left", &"ui_right", &"ui_up", &"ui_down")
		if _screen == Screen.CLOSE_UP:
			_close_up.zoom(delta)
			_close_up.look(looking, stick.x, delta)
		elif _screen == Screen.GAME_CLOSE_UP:
			_game_close_up.zoom(delta)
			_game_close_up.look(looking, stick.x, delta)
	# Read as the row rests, not as it passes games nor at each letter of a search.
	# Under the boxes on a dual-screen device's lower screen, the games are moved through as on their own screen.
	var apart_under := _screen == Screen.SHELF and _lower.is_shared() and not _row.is_settling()
	var resting := (taken & CarouselState.Take.PICK) != 0 or apart_under
	if resting and not _row_resting:
		_row.read_pick()
		_read_next_labels()
	_row_resting = resting
	if _row_is_behind() and (taken & CarouselState.Take.SHELF) != 0:
		_show_waiting_shelf()
	# A library read before a name or a label the properties still wait for would show without it.
	if _can(CarouselState.Take.LIBRARY) and not _properties.awaits_answer():
		_take_library()
	# On a dual-screen device the games show under the boxes: a game put in comes down into them once read.
	if _arriving and _screen == Screen.SHELF and _lower.is_shared() and not _put_in.is_busy() \
			and _new_games.has_library() and not _properties.awaits_answer():
		_take_arrival()
	_follow_middle()
	_follow_box()


# Before the screens' focus moves. Only a stick is held back: a button or a key pressed is always a new press, even when
# a page took its release.
func _input(event: InputEvent) -> void:
	if not _ways.update(event) and event is InputEventJoypadMotion and _ways.presses(event):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	var pinch := event as InputEventMagnifyGesture
	if pinch:
		if _screen == Screen.CLOSE_UP and _can(CarouselState.Take.FINGER):
			_close_up.pinch(pinch)
		elif _screen == Screen.GAME_CLOSE_UP and _can(CarouselState.Take.FINGER):
			_game_close_up.pinch(pinch)
		return
	var moved := _direction.update(event)
	var switched := _triggers.update(event) and _triggers.held
	if _toss.is_busy():
		if event.is_pressed() and not event.is_echo() and Diagnostics.enabled:
			Diagnostics.trace("carousel", "press during the toss ignored: %s" % event.as_text())
		return
	_handle_input(event, moved, switched)


func _handle_input(event: InputEvent, moved: bool, switched := false) -> void:
	match CarouselState.command(_screen, _taken(), _facts(moved, switched), event):
		CarouselState.Command.NONE:
			return
		CarouselState.Command.TO_SEARCH:
			_searched().take(event, _direction, moved)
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
			_enter()
		CarouselState.Command.HOLD_ROW:
			_row.hold(_direction.direction)
		CarouselState.Command.RELEASE_ROW:
			_row.release(_direction.direction)
		CarouselState.Command.LAUNCH:
			_launch()
		CarouselState.Command.TOSS:
			_toss_selected(true)
		CarouselState.Command.OPEN_SEARCH:
			_row.freeze()
			_boxes.freeze()
			Sounds.play(SoundEffects.Cue.OPEN)
			_searched().open()
		CarouselState.Command.CLEAR_FILTER:
			Sounds.play(SoundEffects.Cue.BACK)
			_searched().clear()
		CarouselState.Command.LEAVE:
			_leave()
		CarouselState.Command.PROPERTIES:
			_open_properties()
		CarouselState.Command.OPEN_SHELF:
			if _served():
				_open_shelf()
			else:
				_pair_first(_head_up)
		CarouselState.Command.OPEN_SERVER:
			_open_server()
		CarouselState.Command.STEP_SERVER:
			_server_consoles.step(_direction.direction)
		CarouselState.Command.LEAVE_SERVER:
			_leave_server()
		CarouselState.Command.ADD_FROM_SERVER:
			_add_from_server()
		CarouselState.Command.HOLD_BOXES:
			_boxes.hold(_direction.direction)
		CarouselState.Command.RELEASE_BOXES:
			_boxes.release(_direction.direction)
		CarouselState.Command.LEAVE_SHELF:
			_leave_shelf()
		CarouselState.Command.FETCH:
			_states.accept(_boxes.selected_game())
		CarouselState.Command.CHOOSE:
			_states.choose(_boxes.selected_game())
		CarouselState.Command.USE_CHOICE:
			_states.use_choice()
		CarouselState.Command.CLEAR_CHOICE:
			_states.clear_choice()
		CarouselState.Command.CLOSE_UP:
			if _screen == Screen.GAMES:
				_bring_game_close()
			else:
				_bring_close()
		CarouselState.Command.LEAVE_CLOSE_UP:
			if _screen == Screen.GAME_CLOSE_UP:
				_send_game_back()
			else:
				_send_back()
		CarouselState.Command.SWITCH_CONSOLE:
			_switch_console(_triggers.direction)
		CarouselState.Command.SWITCH_SHELF:
			_switch_shelf(_triggers.direction)
	get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return
	accept_event()
	if _lower.is_shared() and _screen in [Screen.GAMES, Screen.SERVER]:
		return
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
	var back := InputEventAction.new()
	back.action = &"screen_back"
	back.pressed = true
	FingerPress.press(self, [back])


func _share_clock() -> void:
	_order.clock = clock
	_properties.clock = clock
	_screens.clock = clock


## What is under way that stops the carousel taking something, read from the parts that own it: never kept here.
func _busy() -> int:
	return CarouselState.busy(_game_launch.is_busy(), _toss.is_busy(), _searched().is_open(), _row.is_settling(),
		_consoles.is_settling(), _climb.is_moving() or _ring_climb.is_moving(), _put_in.is_busy() or _drop.is_busy(),
		_close_up.is_moving() or _game_close_up.is_moving())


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
func _facts(moved: bool, switched := false) -> int:
	return CarouselState.facts(_row.has_games(), _searched().is_open(), _searched().is_filtered(), moved, _direction.held,
		_ways.holds(&"ui_up"), _add_ball.is_open, _shelves.size() > 1, Input.is_action_pressed(&"shelf_hold"),
		not _served() or not _boxed_games().is_empty(), _states.chosen_count() > 0, not _shelves.is_empty(), switched)


## Whether a finger acts on the carousel now: not on the search ribbon, nor on games where there are none.
func _touchable() -> bool:
	return _can(CarouselState.Take.FINGER) and (_row.has_games() or _screen in [Screen.CONSOLES, Screen.SERVER]) \
		and not _shelves.is_empty()


## Whether the games row does not show the selected console's shelf yet.
func _row_is_behind() -> bool:
	return not _shelves.is_empty() and _row_platform != _shelves[_shelf].platform_id


## The game left in the middle of the games screen is not new any more.
func _follow_middle() -> void:
	var middle: AndroidServices.Game = _row.selected_game() if _front() == CarouselState.Front.GAMES and _row.has_games() else null
	if _middle and (not middle or middle.id != _middle.id):
		_new_games.leave(_middle)
	_middle = middle


## The box left in the middle of the shelf is not new any more.
func _follow_box() -> void:
	var middle: AndroidServices.ServerGame = _boxes.selected_game() if _on_boxes() and _boxes.selected_index() >= 0 else null
	# By what names it: the shelf shown again after a read holds new copies of its games.
	if _middle_box and (not middle or middle.id != _middle_box.id or middle.platform_id != _middle_box.platform_id):
		_new_server.leave(_middle_box)
	_middle_box = middle


## Shows [param library] a re-read left: each shelf keeps the game in its middle when it is still there, else the game
## now at its place, and the shelf on screen announces nothing, its new games being in view.
func _refresh_library(library: AndroidServices.Library, arrived := "") -> void:
	if library.shelves.is_empty():
		Diagnostics.trace("refresh", "no game left in any console")
		_show_emptied(library)
		return
	var shown := _shelves[_shelf].platform_id if not _shelves.is_empty() else ""
	if _screen in [Screen.GAMES, Screen.SHELF]:
		_positions[shown] = _search.shown_position()
	var middles: Dictionary[String, String] = {}
	for shelf in _shelves:
		if not shelf.games.is_empty():
			middles[shelf.platform_id] = shelf.games[clampi(_positions[shelf.platform_id], 0, shelf.games.size() - 1)].id
	if arrived:
		middles[shown] = arrived
	_art.keep_only(library.games)
	_show_library(library, shown, middles)
	Diagnostics.trace("refresh", "library shown on %s, %s" % [Screen.keys()[_screen], _shelves[_shelf].platform_id])
	if _screen not in [Screen.GAMES, Screen.SHELF]:
		return
	if _shelves[_shelf].platform_id == shown:
		_show_title()
		_new_games.enter(shown)
	elif _screen == Screen.GAMES:
		_go(Screen.CONSOLES)


## The library a game put in was read into, shown under the boxes on a dual-screen device's lower screen: the game, the
## one its console had not before, falls into its place in the middle.
func _take_arrival() -> void:
	var library := _new_games.take_library()
	# Written again since: the library as it now stands is asked for, and comes back here.
	if not library:
		return
	var arrived := ""
	for shelf in library.shelves:
		if shelf.platform_id == _arriving_to:
			for game in shelf.games:
				if game.id not in _arriving_from:
					arrived = game.id
	# A library read for something else may come first: the game is waited for until one holds it.
	_arriving = arrived.is_empty()
	# Another console's games may show by now, switched to meanwhile: the game falls only among its own.
	var here := _shelves[_shelf].platform_id == _arriving_to
	_refresh_library(library, arrived if here else "")
	_climb.keep()
	if arrived and here:
		_drop.play()


## The library a re-read left waiting, shown.
func _take_library() -> void:
	var library := _new_games.take_library() if _new_games.has_library() else null
	if library:
		_refresh_library(library)


## A re-read left no console on the ring: "No console" until one is added, as once the last one is removed.
func _show_emptied(library: AndroidServices.Library) -> void:
	_cover()
	_show_front(true)
	await _screens.show_emptied(library)
	_uncover(not _screens.arrived)


## Each console's rail tile tells how many new games it has.
func _show_badges() -> void:
	var counts: Array[int] = []
	for shelf in _shelves:
		counts.append(_new_games.count(shelf))
	_rail.announce(counts)


## The toss takes the title's pill: its fade in, under way as the carousel comes in, ends at once. The pad's up
## ([param chord]) waits for R1 a moment first, a finger's flick does not.
func _toss_selected(chord := false) -> void:
	_toss.toss(chord)
	if _toss.is_busy() and _arrival and _arrival.is_running():
		_arrival.custom_step(INF)


## Where the console or the game in the middle rests on the screen (not where it is passing
## through as it slides there).
func _selected_point() -> Vector2:
	if _front() == CarouselState.Front.CONSOLES:
		return _screens.console_point
	return _row.camera.unproject_position(_row.to_global(Vector3.ZERO))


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


## While a dual-screen device's lower screen shows, the games, their title and their hints, and the consoles' rail are
## there, its camera standing where the carousel's does; the consoles stay on the main one. Otherwise they are here.
func _share_screens(shared: bool) -> void:
	if shared == _lower.is_shared():
		return
	_touch.rail_apart = shared
	if shared:
		_lower.share(SecondScreen.stage)
		SecondScreen.viewport.size_changed.connect(_lay_out_lower)
		_lay_out_lower()
	else:
		SecondScreen.viewport.size_changed.disconnect(_lay_out_lower)
		_lower.take_back()
		# The title's again: they come and go with it.
		_console_hints.visible = true
		_console_hints.modulate.a = 1.0
		_arriving = false
	_row.camera = SecondScreen.camera if shared else _camera
	_sequence.sharp = shared
	_sequence.follow_parts()
	# The boxes stay on the main screen, over the games on the lower one.
	_climb.apart = shared
	if _on_boxes():
		_climb.keep()
	Diagnostics.trace("carousel", "the games %s" % ("on the lower screen" if shared else "here"))


## The games, the consoles' rail and the server's consoles are touched on the lower screen, where they are.
func _touch_lower(event: InputEvent) -> void:
	# Out of the main window, which is all [Resting] watches.
	_resting.wake()
	if _screen in [Screen.GAMES, Screen.CONSOLES, Screen.SHELF, Screen.SERVER]:
		var now: int = clock.call()
		var selected := _selected_point() if _screen in [Screen.GAMES, Screen.SHELF] else CarouselTouch.NOWHERE
		# The game in the middle holds as much of the lower screen's width as of the frame's, not as many px: drawn
		# nearer on a narrower canvas, it would hold most swipes there.
		var reach := CarouselTouch.ON_SELECTED_PX * SecondScreen.viewport.size_2d_override.x / CarouselLayout.FRAME.x
		_touch.read(event, now, _screen, _touchable(), selected, true, reach)


func _lay_out_lower() -> void:
	SecondScreen.camera.global_transform = _camera.global_transform
	# What the games' places read their size from: aimed, a camera keeps its field of view but draws a frustum.
	SecondScreen.camera.fov = _camera.fov
	StageLens.aim(SecondScreen.camera, _camera.fov, ScreenLayout.at(SecondScreen.viewport))


## Forgets the finger, as if lifted: a screen changing under it leaves nothing pending.
func _let_go() -> void:
	_touch.forget()
	_consoles.let_go()
	_row.let_go()
	_boxes.let_go()
	_search.let_go()
	_box_search.let_go()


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
		# The ring holds no console: the climb to the server's consoles shows it, and would show the one removed.
		_consoles.show_consoles([] as Array[ConsoleRow.Item], 0)
		_rail.show_consoles([] as Array[String], 0)
		_show_rail()
		return
	# Only the media of the library's games: the others are never loaded. At start, only the shown shelf's: the
	# others' load once the carousel shows.
	_shelf_models.clear()
	var models: Array[PackedScene] = []
	var items: Array[ConsoleRow.Item] = []
	var folders: Array[String] = []
	for shelf in _shelves:
		if _shown or shelf == _shelves[_shelf]:
			models.append_array(_models_of(shelf).values())
		_positions[shelf.platform_id] = _kept_position(shelf, middles[shelf.platform_id]) \
			if middles.has(shelf.platform_id) else shelf.selected
		items.append(_console_item(shelf))
		folders.append(items.back().folder)
	_row.keep_models(models)
	_consoles.show_consoles(items, _shelf)
	_rail.show_consoles(folders, _shelf)
	_show_badges()
	_show_rail()
	# A console alone has no order to be put in.
	_arrange_hint.visible = _shelves.size() > 1
	_show_platform()
	_show_chip()
	if Diagnostics.enabled:
		Diagnostics.trace("carousel", "restored %s on %s in %.1f ms" % [_row.selected_game().title if _row.has_games()
			else "no game", _shelves[_shelf].platform_id, (Time.get_ticks_usec() - started) / 1000.0])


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
	return _appearance.console_item(_platforms[shelf.platform_id], _medium_at(shelf, shelf.selected))


## The medium of [param shelf]'s game at [param at]; its platform's own for a console with no game yet.
func _medium_at(shelf: AndroidServices.Shelf, at: int) -> String:
	if shelf.games.is_empty():
		return _platforms[shelf.platform_id].medium
	return shelf.games[posmod(at, shelf.games.size())].medium


## The platform selected on the consoles screen: its console standing as the launch animation of its
## selected game starts, and its shelf behind.
func _show_platform() -> void:
	_use_platform()
	_show_shelf()


## The selected console stands as the launch animation of its shelf's selected game has it, and that
## game's art is looked for first once the row stops.
func _use_platform() -> void:
	var shelf := _shelves[_shelf]
	_art_focus.start()
	_stand(_appearance.animation_of(_platforms[shelf.platform_id], _medium_at(shelf, _positions[shelf.platform_id])))


## The launch animation from now on, still where the screen shown has it ([method _pose]).
func _stand(animation: Animation) -> void:
	_sequence.use(animation, _pose())


## The moment of the launch animation the screen shown stands at: the consoles in front at its start, behind the games
## once there. Every still pose is read from the screen, so that no library, model or screen shown again can leave the
## consoles of one screen under the controls of the other.
func _pose() -> StringName:
	return &"games" if _front() == CarouselState.Front.GAMES else &""


## The selected platform's shelf behind the consoles screen, ready for the games screen, and the launch
## animation of each of its media made now rather than on A; its games sliding in from [param slide] places before
## the selected one when given.
func _show_shelf(slide := 0.0) -> void:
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
	_row.show_shelf(shelf.games, _positions[shelf.platform_id], models, _appearance.look(platform, _demo), slide)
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
	Sounds.play(SoundEffects.Cue.BACK)
	_go(Screen.LEAVING)
	_row.freeze()
	_remember()
	# The rail comes back as the launch ends, the frame and the rest as it does.
	_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S, maxf(0.0, _sequence.trip_s() - StudioTokens.TR_GAMES_RAIL_BACK_S))
	_sequence.leave()
	await _sequence.finished
	_show_title()
	_go(Screen.CONSOLES)


## Straight to the games of the console [param places] before (negative) or after on the ring: it swaps behind the
## games, whose row shows its shelf at once, its selected game in the middle.
func _switch_console(places: int) -> void:
	_let_go()
	_row.freeze()
	_remember()
	_switches.nudge(signi(places))
	_consoles.step(signi(places), absi(places))
	_new_games.enter(_shelves[_shelf].platform_id)
	# Its games glide in from the side pressed, the way the ring went: their labels are read meanwhile.
	_show_shelf(signi(places) * _SWITCH_SLIDE)
	# Up at the boxes, the console's launch animation stood its games row at the games: it goes back down under them.
	if _on_boxes():
		_climb.keep()
	_show_title()
	_show_chip()
	Diagnostics.trace("carousel", "switched to the games of %s" % _shelves[_shelf].platform_id)


## Straight to the boxes of the next console before ([param way] -1) or after (1) on the ring whose games the server
## holds; nothing when no other console has any.
func _switch_shelf(way: int) -> void:
	var places := _shelf_places(way)
	if places == 0:
		return
	_boxes.freeze()
	_switch_console(places)
	_fill_shelf()
	_boxes.jump(_boxes.selected_index(), way, _SWITCH_SLIDE)
	_boxes.arrange()
	Diagnostics.trace("shelf", "switched to the %d boxes of %s" % [_boxed_games().size(), _shelves[_shelf].platform_id])


## The labels L2 and R2 would show first, around the game each console next to this one stands on, read now: a switch
## finds them in memory rather than reads them as its games glide in.
func _read_next_labels() -> void:
	if _shelves.size() < 2:
		return
	for way: int in [-1, 1]:
		var shelf := _shelves[posmod(_shelf + way, _shelves.size())]
		if shelf.games.is_empty():
			continue
		for at in range(-GameArt.READ_AHEAD, GameArt.READ_AHEAD + 1):
			_art.request(shelf.games[posmod(_positions[shelf.platform_id] + at, shelf.games.size())])


## The boxes the shelf would show first of the consoles before and after this one with boxes on the server, whose
## faces are not found yet, are asked for now: a switch to them finds them printed rather than waits for them.
func _ask_next_boxes() -> void:
	for way: int in [-1, 1]:
		var places := _shelf_places(way)
		if places == 0:
			continue
		var platform_id := _shelves[posmod(_shelf + places, _shelves.size())].platform_id
		var games: Array[AndroidServices.ServerGame] = []
		games.assign(_served_games[platform_id])
		var first: Array[AndroidServices.ServerGame] = []
		for at in range(-_ASKED_AROUND, _ASKED_AROUND + 1):
			var game := games[posmod(at, games.size())]
			if game not in first and not (game.has_cover or game.has_back or game.has_spine):
				first.append(game)
		if not first.is_empty():
			android.server_art(first)


## How many places [param way] the next console with boxes on the server stands on the ring, 0 for none.
func _shelf_places(way: int) -> int:
	for places in range(1, _shelves.size()):
		var platform_id := _shelves[posmod(_shelf + way * places, _shelves.size())].platform_id
		if BoxLook.has(platform_id) and platform_id in _served_games:
			return way * places
	return 0


## L2 and R2 beside the console's logo while they lead to another console: on the games screen, any; on the shelf, one with boxes.
func _show_switches() -> void:
	var shown := _shown and _screen in [Screen.GAMES, Screen.SHELF] and not _searched().is_open() and (
		_shelf_places(1) != 0 if _screen == Screen.SHELF else _shelves.size() > 1)
	_switches.show_them(shown)
	if not shown:
		return
	var around: Array[String] = []
	for way: int in [-1, 1]:
		var places := _shelf_places(way) if _screen == Screen.SHELF else way
		around.append(ConsoleManifest.folder_of(_appearance.console_of(_shelves[posmod(_shelf + places, _shelves.size())]
			.platform_id)))
	_switches.show_consoles(around[0], around[1])


## Going in, the games' logo comes with the games, fading in over them.
func _show_games_logo() -> void:
	_games_logo.visible = true
	_games_logo.modulate.a = 0.0
	_games_logo_fade = Motion.restart(self, _games_logo_fade)
	_games_logo_fade.tween_property(_games_logo, ^"modulate:a", 1.0, StudioTokens.TR_GAMES_HINTS_S)


func _show_title() -> void:
	# A console with no game yet: no title, and none of the hints that act on a game.
	var empty := not _row.has_games()
	_pill.visible = not empty
	for hint: StringName in [&"Edit", &"SearchHint", &"GameCloseUpHint"]:
		(_games_hints.get_node(NodePath(hint)) as CanvasItem).visible = not empty
	if empty:
		_clear_hint.visible = false
		_random_hint.visible = false
		return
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
	_games_logo.visible = CarouselState.front(screen_to) == CarouselState.Front.GAMES
	var games := screen_to == Screen.GAMES and _screen != Screen.PROPERTIES
	var from := _screen
	_screen = screen_to
	if screen_to != Screen.GAMES:
		_heading_up = false
	# Arrived, by the animation into or out of the console or straight from another screen; with no console, nothing
	# stands.
	if screen_to in [Screen.CONSOLES, Screen.GAMES] and not _shelves.is_empty():
		_sequence.stand(_pose())
	_show_rail()
	if screen_to in [Screen.ENTERING, Screen.CONSOLE_EDIT, Screen.ORDER, Screen.SERVER]:
		_rail.sink(StudioTokens.TR_RING_SINK_S if screen_to == Screen.ORDER else StudioTokens.TR_GAMES_RAIL_S)
	elif screen_to == Screen.CONSOLES and from != Screen.LEAVING:
		_rail.rise(StudioTokens.TR_GAMES_RAIL_BACK_S)
	_let_go()
	if screen_to in [Screen.ENTERING, Screen.CONSOLES, Screen.CONSOLE_EDIT, Screen.ORDER, Screen.SERVER]:
		_fade_title(1.0 if screen_to == Screen.CONSOLES else 0.0, 0.0,
			_RING_LEAVE_S if screen_to == Screen.ORDER else StudioTokens.TR_GAMES_FADE_S)
	# The games screen's hints come and go with it; its properties hide and show them themselves.
	if games or screen_to in [Screen.LEAVING, Screen.CONSOLES, Screen.SHELF]:
		_games_hint_fade = Motion.restart(self, _games_hint_fade)
		# Going out, they leave at once with the games, never over the console.
		if screen_to == Screen.LEAVING:
			_games_hints.modulate.a = 0.0
		_games_hint_fade.tween_property(_games_hints, ^"modulate:a",
			1.0 if screen_to == Screen.GAMES else 0.0, StudioTokens.TR_GAMES_HINTS_S)
	_show_chip()
	Diagnostics.trace("carousel", "screen %s" % Screen.keys()[screen_to])
	screen_changed.emit(screen_to)


func _launch() -> void:
	Sounds.play(SoundEffects.Cue.LAUNCH)
	var game := _row.selected_game()
	# The launch fades the hints from there and gives them back whole.
	_hints_arrived()
	_switches.arrive()
	_remember()
	var platform := _platforms[game.platform_id]
	# The placeholder brings the game's own medium from its own length away.
	_stand(_appearance.animation_of(platform, game.medium))
	_game_launch.launch(game, game.last_disc, _appearance.insertions[platform.media])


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


func _show_message(text: String, failure := true) -> void:
	if failure:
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
	# The shelf of boxes shows none: a game put in fetches its label there, kept ahead with its download.
	if not (_screens.visible or _properties.is_open() or _order.is_open() or _on_boxes()):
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


func _on_search_changed() -> void:
	# The row's positions are those of another list now: the pill does not slide by their difference.
	_title_position = _row.selected_position()
	if _front() == CarouselState.Front.GAMES:
		_show_title()


func _on_search_opened(open: bool) -> void:
	_games_hints.visible = not open
	_show_chip()
	_lift = Motion.restart(self, _lift).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_lift.tween_property(_row, ^"position:y", _row_y + (_search_lift if open else 0.0), GameSearch.RISE_S)


func _on_consoles_selection_changed(index: int) -> void:
	_rail.go_to(_consoles.target())
	_shelf = index
	_use_platform()
	_row_platform = ""
	Diagnostics.trace("carousel", "platform %s" % _shelves[_shelf].platform_id)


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


## Why the launch asks for a folder, just before the system's picker opens on it.
func _on_game_launch_asking(check: AndroidServices.LaunchCheck) -> void:
	if check.ask == &"console":
		_show_message(tr("Your saves go beside your games: allow this folder."), false)
	else:
		_show_message(tr("For your saves to follow you, choose {emulator}'s saves folder ({folder}).").format(
			{"emulator": check.emulator, "folder": check.folder}), false)


func _selected_gel() -> Color:
	return StudioTokens.NEUTRAL if _shelves.is_empty() else _appearance.gel(_shelves[_shelf].platform_id)


func _show_front(front: bool) -> void:
	_row.visible = not front
	# Up at the server's consoles, the ring is out of sight: not drawn.
	_consoles.visible = not front and _screen != Screen.SERVER
	_server_consoles.visible = not front and _screen == Screen.SERVER
	# With no console, no name nor hints acting on one.
	_console_title.visible = not front and not _shelves.is_empty()
	_search.visible = not front
	_games_logo.visible = not front and _front() == CarouselState.Front.GAMES
	_pill.visible = not front and _row.has_games()
	_games_hints.visible = not front
	_show_rail()
	_show_chip()
	if front:
		_sequence.behind_amount = 0.0
		_art_progress.hide()
		_focus.gel = _selected_gel()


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


## The consoles screen's hints shown and faded as the title is, away from it on a dual-screen device's lower screen.
func _follow_title() -> void:
	if _console_hints.get_parent() == _console_title:
		return
	var shown := _console_title.is_visible_in_tree()
	if _console_hints.visible != shown:
		_console_hints.visible = shown
	if _console_hints.modulate.a != _console_title.modulate.a:
		_console_hints.modulate.a = _console_title.modulate.a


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
	transition.restore(_screens.arrived)
	_uncover(emptied and not _screens.arrived)
	transition.resume([_arrival, _title_fade])


## The selected console shown as the model in [param folder], the library's choice unchanged.
func _show_variant(folder: String) -> void:
	if folder == _consoles.selected().folder:
		return
	var shown := _console_variants.duplicate()
	shown[_shelves[_shelf].platform_id] = folder
	_show_variants(shown)


func _show_variants(variants: Dictionary[String, String]) -> void:
	_appearance.use_variants(variants)
	_consoles.replace_selected(_console_item(_shelves[_shelf]))
	# The selected console stands as its own model's launch animation has it.
	_stand(_appearance.animation_of(_platforms[_shelves[_shelf].platform_id],
		_row.selected_game().medium if _row.has_games() else _platforms[_shelves[_shelf].platform_id].medium))


## The selected console's edit, over the ring until it is saved, given up or removed; the consoles come in again if
## the last one was removed and another added meanwhile.
func _edit_console() -> void:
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
	_go(Screen.CONSOLES)
	_reopen_add_ball()


## The games of the selected console on the player's server, in their shelf's order; none for a console without boxes.
func _boxed_games() -> Array[AndroidServices.ServerGame]:
	var games: Array[AndroidServices.ServerGame] = []
	if not _shelves.is_empty() and BoxLook.has(_shelves[_shelf].platform_id) and _shelves[_shelf].platform_id in _served_games:
		games.assign(_served_games[_shelves[_shelf].platform_id])
	return games


## What the server holds new changed: a console found while the player looks at the server's consoles is seen already.
func _on_new_server_changed() -> void:
	if _screen == Screen.SERVER:
		_new_server.open_consoles()
	_show_chip()


## The chip by the clock shows on the consoles screen, the way up to the server's consoles, and while the shelf of
## boxes can open on the games screen, the search closed: the server holding games of the console, or none paired yet;
## never with the screens flow in front.
func _show_chip() -> void:
	var to_boxes := _screen == Screen.GAMES and not _search.is_open() and (not _served() or not _boxed_games().is_empty())
	_shelf_chip.visible = _shown and (_screen == Screen.CONSOLES or to_boxes)
	_shelf_chip.consoles = _screen == Screen.CONSOLES
	if _shelf_chip.consoles:
		_shelf_chip.announce(_new_server.consoles(), StudioTokens.NEUTRAL)
	else:
		_shelf_chip.announce(_new_server.count(_row_platform), _selected_gel())
	_show_no_games()
	# Each search shows its ribbon and what it keeps on its own screen.
	_search.visible = _shown and not _on_boxes()
	_box_search.visible = _shown and _on_boxes()
	_show_switches()


## A console with no game yet says so on its games screen, with the way up to its games on the server when it holds
## some; the chip by the clock, which leads there, bobs as the line comes.
func _show_no_games() -> void:
	var empty := _shown and _screen == Screen.GAMES and not _search.is_open() and not _row.has_games()
	var served := empty and _served() and not _boxed_games().is_empty()
	if not empty:
		_no_games.hide()
		return
	if served and not (_no_games.visible and _no_games.served()):
		_shelf_chip.bob()
	_no_games.show_for(served)


## Up to the shelf of the selected console's games on the server.
func _open_shelf() -> void:
	Sounds.play(SoundEffects.Cue.OPEN)
	_row.freeze()
	_art_progress.hide()
	_boxes.show()
	_shelf_hints.show()
	_fill_shelf()
	_go(Screen.SHELF)
	# The search's lift back under way would move the games against the climb.
	if _lift:
		_lift.kill()
	_climb.rise(_row_y)
	Diagnostics.trace("shelf", "up to the %d boxes of %s" % [_boxed_games().size(), _shelves[_shelf].platform_id])


## The shelf of boxes shows the selected console's games on the server.
func _fill_shelf() -> void:
	var platform_id := _shelves[_shelf].platform_id
	_boxes.show_boxes(_boxed_games(), BoxLook.of(platform_id), _selected_gel())
	_box_search.use_shelf(platform_id, _boxed_games())
	_states.use_shelf(_boxed_games())
	_new_server.open_shelf(platform_id)
	_show_shelf_keys()
	_box_position = _boxes.selected_position()
	_show_box_title()
	_show_switches()
	_ask_next_boxes()


## Whether the server's games are there to show: a server paired, or a demo's made up.
func _served() -> bool:
	return _paired or not _server.games.is_empty()


## [param found]'s pictures kept with its game of the server, whether its box shows or not (a search leaving it out,
## another console's shelf, none open), then printed on its box.
func _keep_server_art(found: AndroidServices.ServerGame) -> void:
	for game in _server.games:
		if game.id != found.id or game.platform_id != found.platform_id:
			continue
		if found.has_label:
			game.has_label = true
			game.label = found.label
		var faces := found.has_cover or found.has_back or found.has_spine
		if faces:
			game.has_cover = found.has_cover
			game.cover = found.cover
			game.has_back = found.has_back
			game.back = found.back
			game.has_spine = found.has_spine
			game.spine = found.spine
			game.has_cover_large = found.has_cover_large
			game.cover_large = found.cover_large
			game.has_back_large = found.has_back_large
			game.back_large = found.back_large
			game.has_spine_large = found.has_spine_large
			game.spine_large = found.spine_large
		_boxes.show_scans(game, faces)


## The server's games read again: the shelf of boxes heading up after a pairing opens once the console's are there, the
## server's consoles shown are read again, and the shelf shown takes the console's games as they are now.
func _on_server_read(shelf: AndroidServices.ServerShelf) -> void:
	_server = shelf
	if _heading_up and _screen == Screen.GAMES and _can(CarouselState.Take.PRESS) and not _boxed_games().is_empty():
		_heading_up = false
		_open_shelf()
	elif _screen == Screen.SERVER:
		_read_server_consoles()
	elif _screen == Screen.SHELF:
		_show_shelf_again()
	_show_chip()


## The server's games of the console changed while its shelf shows, at rest: its boxes are shown again, the one in the
## middle staying there when the server still has it. A filter, games chosen or anything under way keeps the shelf as
## it is: its next opening shows them.
func _show_shelf_again() -> void:
	var games := _boxed_games()
	if games.is_empty() or _states.holds(games) or not _can(CarouselState.Take.PRESS) or _box_search.is_open() \
			or _box_search.is_filtered() or _states.chosen_count() > 0:
		return
	var middle := _boxes.selected_game().id
	_fill_shelf()
	for at in games.size():
		if games[at].id == middle:
			_boxes.jump(at, 1, 0.0)
			_boxes.arrange()
			_box_position = _boxes.selected_position()
			_show_box_title()


## Paired from the games' chip: up to the shelf of boxes, at once when the server's games of the console are read
## already, else once they are ([method _on_server_read]).
func _head_up() -> void:
	if _boxed_games().is_empty():
		_heading_up = true
	else:
		_open_shelf()


## No server paired yet: its page first, then [param heading] once one is, else [param given_up].
func _pair_first(heading: Callable, given_up := func() -> void: pass) -> void:
	Sounds.play(SoundEffects.Cue.OPEN)
	_cover()
	_hints_arrived()
	var paired := await _screens.pair_server()
	_paired = _paired or paired
	_uncover()
	Diagnostics.trace("server", "paired from a chip: %s" % paired)
	if paired:
		heading.call()
	else:
		given_up.call()


## Up from the ring to the server's consoles; to the server's page first when none is paired.
func _open_server() -> void:
	if not _served():
		_pair_first(_open_server, func() -> void: server_consoles_left.emit(false))
		return
	Sounds.play(SoundEffects.Cue.OPEN)
	_new_server.open_consoles()
	_add_ball.close(false)
	_server_consoles.come(0.0, _ring_climb.above_px())
	_server_consoles.show()
	_go(Screen.SERVER)
	_ring_climb.rise()
	_read_server_consoles()


func _read_server_consoles() -> void:
	var answer := await android.server_consoles()
	if not answer.ok:
		Diagnostics.trace("server", "the server's consoles not read (%s): %s" % [answer.code, answer.detail])
	elif _screen == Screen.SERVER:
		_server_consoles.show_consoles(answer.consoles)


## "No console", the ring empty, up to the server's consoles as from the ring ([method _open_server]): true once one
## of them was added onto it, false once back down, "No console" to show again.
func _climb_from_nothing() -> bool:
	if _screen != Screen.CONSOLES:
		_go(Screen.CONSOLES)
	_uncover()
	_open_server()
	var added: bool = await server_consoles_left
	if not added:
		_cover()
		_show_front(true)
	return added


## Down to the ring once the server's consoles have gone up out of sight.
func _leave_server() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	if not await _ring_climb.fall():
		return
	_server_consoles.hide()
	_go(Screen.CONSOLES)
	server_consoles_left.emit(false)


## A on the server's console in the middle: the form adding it, when Cartouche has it and the ring does not; then its
## server games come as the form says: all asked for (put in by themselves), or none yet.
func _add_from_server() -> void:
	if not _server_consoles.addable():
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	var platform_id := _server_consoles.selected().platform_id
	_cover()
	var games := await _screens.add_from_server(platform_id)
	_uncover()
	Diagnostics.trace("server", "%s added from the server: %s" % [platform_id, games if games else "given up"])
	if games:
		server_consoles_left.emit(true)
	if games == &"all":
		android.ask_console(platform_id)


## The console added from the server's consoles drops onto the ring like loot, the page's tiles fading as it pops.
func _drop_console(library: AndroidServices.Library, platform_id: String) -> void:
	_appearance.keep_ahead()
	_demo = false
	_show_library(library, platform_id)
	_remember()
	_screens.hide()
	_show_front(false)
	_ring_climb.land()
	_consoles.show()
	_server_consoles.show()
	_console_title.modulate.a = 0.0
	_rail.ground_alpha = 0.0
	_rail.sunk = 1.0
	_consoles.arrival = 0.0
	_loot.going_down.connect(func() -> void:
		_go(Screen.CONSOLES)
		_rail.rise(ConsoleLoot.DOWN_S)
		_fade_title(1.0, 0.0, ConsoleLoot.DOWN_S), CONNECT_ONE_SHOT)
	await _loot.play(_appearance.gel(platform_id), _screens.console_point)
	_server_consoles.hide()


## [param game], downloaded, put in its console's games: its box opens in front and its medium, its real label on it
## when the server has one, drops to the games, where it is then. The plugin is told as it starts, so that the file is
## renamed and the console read again while it plays; a failure shows with the texts coming back.
func _put_in_game(game: AndroidServices.ServerGame) -> void:
	Sounds.play(SoundEffects.Cue.PLACE)
	var platform := _platforms[game.platform_id]
	var model := LabelledModel.new(_appearance.model_of(platform.medium, platform.media))
	var label := Image.new()
	if game.has_label and label.load(game.label) == OK:
		model.show_label(ImageTexture.create_from_image(label))
	else:
		var look := ShelfRow.LabelLook.new()
		look.demo_art = true
		look.platform_name = platform.name
		model.draw_label(game.title, look)
	android.put_in_games([game])
	if _lower.is_shared():
		_arriving = true
		_arriving_to = game.platform_id
		_arriving_from = PackedStringArray(_shelves[_shelf].games.map(func(had: AndroidServices.Game) -> String: return had.id))
	await _put_in.play(model, platform.medium)


## The shelf's keys: B lets go of the games chosen, else of the filter, else goes back; while games are chosen, Y
## acts on them all, its hint at the bottom left, the shelf's beside it.
func _show_shelf_keys() -> void:
	var chosen := _states.chosen_count()
	_box_deselect_hint.visible = chosen > 0
	_box_clear_hint.visible = chosen == 0 and _box_search.is_filtered()
	_box_back_hint.visible = chosen == 0 and not _box_search.is_filtered()
	_choice_hints.visible = chosen > 0 and _screen == Screen.SHELF and not _box_search.is_open()
	if chosen:
		var words := tr("Download the selection ({count})") if _states.choice() == ShelfStates.Kind.GET \
			else tr("Put the selection in ({count})")
		_use_choice.text = words.format({"count": chosen})
	_shelf_hints.shift = _choice_hints.get_combined_minimum_size().x + _CHOICE_GAP if _choice_hints.visible else 0.0


## [param fetch]'s download ended: told, but on its own console's shelf, where its box says it.
func _tell(fetch: AndroidServices.ServerFetch) -> void:
	if _on_boxes() and not _climb.is_moving() and fetch.platform_id == _shelves[_shelf].platform_id:
		return
	_notice.tell(fetch)


## Down to the games once the boxes have gone up out of sight; the shelf lets go of its pictures.
func _leave_shelf() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	_arriving = false
	# Moved through under the boxes, the games keep the one left in the middle.
	if _lower.is_shared():
		_remember()
	_boxes.freeze()
	# A game put in comes down with its row, not after it; a library without the shelf's console waits for the games.
	if _new_games.waits_with(_shelves[_shelf].platform_id) and not _properties.awaits_answer():
		_take_library()
	if not await _climb.fall():
		return
	_boxes.hide()
	_shelf_hints.hide()
	_choice_hints.hide()
	_go(Screen.GAMES)


## The box in the middle brought close, to read its faces.
func _bring_close() -> void:
	Sounds.play(SoundEffects.Cue.PROPERTIES)
	_boxes.freeze()
	_go(Screen.CLOSE_UP)
	_close_up.come()
	Diagnostics.trace("shelf", "%s brought close" % _boxes.selected_game().title)


## The box brought close back in its place on the shelf.
func _send_back() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	if await _close_up.leave():
		_go(Screen.SHELF)
		_show_shelf_keys()


## The selected game brought close, to read its label.
func _bring_game_close() -> void:
	_row.freeze()
	if not _game_close_up.come():
		return
	Sounds.play(SoundEffects.Cue.PROPERTIES)
	_go(Screen.GAME_CLOSE_UP)
	Diagnostics.trace("carousel", "%s brought close" % _row.selected_game().title)


## The game brought close back in its place in the row.
func _send_game_back() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	if await _game_close_up.leave():
		_go(Screen.GAMES)


## The games screen's texts fade as the selected game is brought close.
func _fade_games_texts(alpha: float) -> void:
	for text: CanvasItem in [_pill, _games_hints, _games_logo, _switches, _dots]:
		text.modulate.a = alpha


## The shelf's texts fade as a box is put in or brought close.
func _fade_shelf_texts(alpha: float) -> void:
	for text: CanvasItem in [_box_pill, _shelf_hints, _choice_hints, _games_logo, _switches, _box_dots]:
		text.modulate.a = alpha


func _show_box_title() -> void:
	_box_pill.show_title(_boxes.selected_game().title, _box_search.marks(), signi(_boxes.selected_position() - _box_position))
	_box_position = _boxes.selected_position()
	_box_pill.move_top(_boxes.title_top())


## Whether the shelf of boxes shows, its middle box brought close or not.
func _on_boxes() -> bool:
	return _screen in [Screen.SHELF, Screen.CLOSE_UP]


## The search of the screen shown: the boxes' on their shelf, the games' elsewhere.
func _searched() -> GameSearch:
	return _box_search if _on_boxes() else _search


func _on_box_search_changed() -> void:
	# The row's positions are those of another list now: the pill does not slide by their difference.
	_box_position = _boxes.selected_position()
	_show_box_title()
	_show_shelf_keys()


func _on_box_search_opened(open: bool) -> void:
	_shelf_hints.visible = not open
	_show_shelf_keys()
	_show_switches()
	_lift = Motion.restart(self, _lift).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_lift.tween_property(_boxes, ^"position:y", _search_lift if open else 0.0, GameSearch.RISE_S)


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
	_show_switches()
	_message_timer.stop()
	_on_message_timer_timeout()
	# A direction let go under the screens never reaches the row, nor the ribbon.
	_row.freeze()
	_search.let_go()
	_box_search.let_go()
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
	_show_chip()
	# The screens took the releases meanwhile.
	_direction.read_again()
	_ways.read_again()
	_triggers.read_again()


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
	_consoles.show()
	_console_title.modulate.a = 0.0
	_rail.ground_alpha = 0.0
	_rail.sunk = 1.0
	var placed := await _order.place(_platform_ids(), platform_id)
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


func _on_screens_welcome_closed() -> void:
	_top_bar.show()


func _on_message_timer_timeout() -> void:
	_message.hide()
	_art_progress.give_way(false)


func _on_art_focus_timeout() -> void:
	_show_waiting_shelf()
	if _row.has_games():
		android.art_focus(_row.games_around(CarouselLayout.REACH))

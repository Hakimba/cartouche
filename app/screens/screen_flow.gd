# SPDX-License-Identifier: GPL-3.0-or-later
class_name ScreenFlow
extends Control
## The screens in front of the carousel, over its background: on a first launch, the welcome until a
## button is pressed, the button style and image region, then the curtain
## permission when Android does not allow it yet; while no console has games, "No console" and the
## form adding one and its arrival on the carousel. Later, the settings (Y): the button style, the edges' smoothing,
## the backdrop and its veil, and the region labels' images prefer; the form adding one more console (the "+" above
## the consoles); and the same form editing the console the ring shows (X), which it saves or removes. One screen
## shows at a time, with the focus on it. Closes once the carousel can be used.

## A console was saved or removed: [param library] is the library now.
signal library_edited(library: AndroidServices.Library)
## The welcome, which has no top bar, is over.
signal welcome_closed
## A screen shows, over the carousel's background: the carousel shows nothing else meanwhile.
signal covering
## The form adding a console, given up, starts to go.
signal form_leaving
## The console edited is shown as the model in [param folder] on the ring, for a look or back.
signal model_shown(folder: String)
## The form adding a console has its type chosen.
signal platform_chosen(platform_id: String)
## A switch of the games row ([member ShelfRow.games_float], [member ShelfRow.games_in_line]) is kept [param on]: the row
## shows so from now on.
signal row_switch_kept(switch: StringName, on: bool)

## Whether the first launch's welcome waits for a button; off to measure starts.
@export var welcome_waits := true

var android: AndroidServices = Android:
	set(services):
		android = services
		if is_node_ready():
			_permission.android = services
			_add_console.android = services
			_no_console.android = services
			_scan_roots.android = services
			_settings.android = services
			_onboarding.android = services
			_escape_menu.android = services
			_file_server.android = services
			_library_cleanup.android = services
			_hidden_shelves.android = services
			_retro_achievements.android = services
## Milliseconds since the start, as a held save's two seconds are counted: the engine's clock, a fake one in tests.
var clock := Callable(Time, &"get_ticks_msec")
## Brings the added console to the hero, through the placing ring from the third console
## ([code](library, platform_id) -> bool[/code]): true once placed, false when the user goes back to the form, which
## comes back ([method bring_back_form]) as the console flies to it. Required before [method run].
var place: Callable
## Where the consoles screen shows the selected console, on the screen.
var console_point := Vector2(640, 478)
## The library as the carousel shows it, kept up to date by the screens that change it.
var library: AndroidServices.Library

## The current flow has already brought its added console to the hero position.
var arrived := false

## Whether the settings open now left no console with games at some point.
var _emptied := false
## The settings as stored: the start's answer, each value saved since kept in it.
var _stored: AndroidServices.SettingsAnswer
## The save of the settings under way: its one owner, the card reading it.
var _held := HeldSave.new(func() -> int: return clock.call())
## Counts the sounds' level saves: only the last one's refusal puts the level back, the others' are past.
var _level_saves := 0
## The page in front, the last one opened.
var _page: Page

@onready var _welcome: Welcome = %Welcome
@onready var _button_style: ButtonStyleScreen = %ButtonStyle
@onready var _edge_smoothing: EdgeSmoothingScreen = %EdgeSmoothing
@onready var _backdrop: BackdropScreen = %Backdrop
@onready var _permission: CurtainPermission = %Permission
@onready var _no_console: NoConsole = %NoConsole
@onready var _add_console: AddConsole = %AddConsole
@onready var _region_screen: CardChoiceScreen = %PreferredRegion
@onready var _language_screen: CardChoiceScreen = %Language
@onready var _pending: Label = %Saving
@onready var _settings: SettingsMenu = %Settings
@onready var _confirm: ConfirmRemoval = %Confirm
@onready var _scan_roots: ScanRootsScreen = %ScanRoots
@onready var _onboarding: OnboardingScreen = %Onboarding
@onready var _escape_menu: EscapeMenuScreen = %EscapeMenu
@onready var _game_browser: GameBrowserScreen = %GameBrowser
@onready var _app_drawer: AppDrawerScreen = %AppDrawer
@onready var _file_server: FileServerScreen = %FileServer
@onready var _library_cleanup: LibraryCleanupScreen = %LibraryCleanup
@onready var _hidden_shelves: HiddenShelvesScreen = %HiddenShelves
@onready var _retro_achievements: RetroAchievementsScreen = %RetroAchievements


func _ready() -> void:
	_settings.held = _held
	_settings.android = android
	_no_console.android = android
	_scan_roots.android = android
	_onboarding.android = android
	_escape_menu.android = android
	_game_browser.android = android
	_app_drawer.android = android
	_file_server.android = android
	_library_cleanup.android = android
	_hidden_shelves.android = android
	_retro_achievements.android = android
	_settings.sound_level_changed.connect(_change_sound_level)
	_add_console.leaving.connect(func() -> void:
		if not _add_console.is_editing():
			form_leaving.emit())
	_add_console.model_shown.connect(model_shown.emit)
	_add_console.platform_chosen.connect(platform_chosen.emit)
	_add_console.phase_changed.connect(func() -> void: _pending.visible = _add_console.phase == Page.Phase.BUSY)


## Goes on until the library can be used, completing setup on first launch, the welcome first.
func run(settings: AndroidServices.SettingsAnswer) -> void:
	arrived = false
	_stored = settings
	Sounds.level = settings.sound_level
	# Before the welcome: every text drawn from here on is in the language the user chose.
	Locale.apply(settings.language)
	if settings.first_launch and welcome_waits:
		_welcome.show()
		await _welcome.passed()
	# Shown once: what it holds (its worm, its large glyphs) is let go.
	_welcome.queue_free()
	welcome_closed.emit()
	if settings.first_launch:
		await _choose_button_style(false, false)
		await _choose_preferred_region(true)
		await _save(&"button_style", Controls.style)
		if not android.curtain_allowed():
			await _present(_permission)
	if android.supports_retro_achievements() and android.needs_onboarding():
		await _open_onboarding()
	if not _has_games():
		await _add_first_console()
	_close()


func _open_onboarding(request: Variant = null) -> void:
	await _present(_onboarding, request)
	var current := await android.current_library()
	if current.ok:
		_edited(current.library)
	if not _has_games() and not android.rom_roots().is_empty():
		var applied := await android.apply_rom_roots(android.rom_roots())
		if applied.ok:
			_edited(applied.library)


## The settings over the carousel, until B closes them; then, when no console has games any more,
## "No console" until one is added. Returns whether the carousel must come in again: it was left
## with no console meanwhile.
func open_settings() -> bool:
	arrived = false
	_emptied = false
	await _settings_menu()
	if not _has_games():
		await _add_first_console()
	_close()
	return _emptied


## Opens the desktop Escape/Start pause menu (Resume, Settings, Quit). Returns `"quit"` when exiting,
## `"settings_emptied"` if Settings emptied and re-populated the library, or `"resume"`.
func open_escape_menu() -> StringName:
	arrived = false
	_emptied = false
	var choice: StringName = await _present(_escape_menu)
	if choice == &"app_drawer":
		await _present(_app_drawer, {"mode": "apps", "games_float": _stored.games_float if _stored != null else false})
		_close()
		return &"resume"
	if choice == &"settings":
		await _settings_menu()
		if not _has_games():
			await _add_first_console()
		_close()
		return &"settings_emptied" if _emptied else &"resume"
	_close()
	return choice


func open_game_browser(request: Dictionary) -> Dictionary:
	arrived = false
	var res: Variant = await _present(_game_browser, request)
	_close()
	return res if res is Dictionary else {}


func predict_game_slot(request: Dictionary, game_id: String) -> Dictionary:
	return _game_browser.predict_slot_screen_pos(request, game_id)


func open_app_drawer(mode: String = "apps", floating: Variant = null) -> void:
	arrived = false
	var use_float: bool = LinuxStore.as_bool(floating, _stored.games_float if _stored != null else false) \
		if floating != null else (_stored.games_float if _stored != null else false)
	await _present(_app_drawer, {"mode": mode, "games_float": use_float})
	_close()


func open_file_server() -> void:
	arrived = false
	await _present(_file_server)
	_close()


func open_library_cleanup(mode: String = "duplicates") -> bool:
	arrived = false
	var res: Variant = await _present(_library_cleanup, {"mode": mode})
	var changed: bool = res == &"applied" and _library_cleanup.library != null
	if changed:
		_edited(_library_cleanup.library)
	_close()
	return changed


## The form adding one more console, over the carousel, until it is added and placed, or given up; whether one was.
func add_console() -> bool:
	var added := false
	var outcome := await _form_closed(library.on_ring())
	while outcome == AddConsole.Outcome.DONE:
		library = _add_console.library
		var platform_id := _add_console.platform_id
		added = await place.call(library, platform_id)
		_add_console.came_back()
		if added:
			break
		outcome = await _form_closed_again()
	_close()
	return added


## [param emptied], a library a re-read left without games, shown; then "No console" until one is added.
func show_emptied(emptied: AndroidServices.Library) -> void:
	arrived = false
	_edited(emptied)
	await _add_first_console()
	_close()


## The form editing the console of [param platform_id], the one the ring shows, until it is saved, given up or
## removed; then, when no console has games any more, "No console" until one is added. Returns whether the carousel
## must come in again (see [method open_settings]).
func edit_console(platform_id: String) -> bool:
	arrived = false
	_emptied = false
	for platform in android.catalog.platforms:
		if platform.id == platform_id:
			await _edit_platform(platform)
	if not _has_games():
		await _add_first_console()
	_close()
	return _emptied


## The form shows again, filled as it was, as the console flies back to it; it takes no press until the console is back.
func bring_back_form() -> void:
	show()
	_add_console.come_back()


## The presses of a page coming back in, or with something it started under way, are held; the settings' page held by
## its save, and no other, is let go by B two seconds on, the save going on.
func _input(event: InputEvent) -> void:
	if _page != null and (_page.phase == Page.Phase.ENTERING or _page.phase == Page.Phase.BUSY) \
			and (event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion
			or event is InputEventAction or event is InputEventScreenTouch or event is InputEventMouseButton):
		get_viewport().set_input_as_handled()
		if _page.phase == Page.Phase.BUSY and _page == _held.page and event.is_action_pressed(&"screen_back") \
				and _held.lasted():
			_page.phase = Page.Phase.LIVE


## Whether the form is leaving while its save or scan is pending.
func is_playing() -> bool:
	return _pending.visible


func _close() -> void:
	Diagnostics.trace("screens", "closed")
	hide()
	_pending.hide()


func _has_games() -> bool:
	return not library.shelves.is_empty()


## The button style, saved once chosen; with [param can_go_back], B leaves it as it was.
func _choose_button_style(can_go_back := false, keep := true) -> void:
	_button_style.can_go_back = can_go_back
	var style: StringName = await _present(_button_style)
	if style.is_empty():
		return
	var kept := Controls.style
	_draw_buttons(style)
	# The button style marks the setup complete: the first launch saves it after the region's choice.
	if keep:
		await _save_held(&"button_style", style, func(saved: bool) -> void:
			if not saved:
				_draw_buttons(kept))


func _draw_buttons(style: StringName) -> void:
	Controls.style = style
	get_tree().call_group(ButtonGlyph.GROUP, &"queue_redraw")


## Saves [param value] as the setting [param key]; whether it was kept (a refusal is traced).
func _save(key: StringName, value: Variant) -> bool:
	var saved := await android.save_setting(key, value)
	if not saved.ok:
		Diagnostics.trace("screens", "%s not saved (%s): %s" % [key, saved.code, saved.detail])
	return saved.ok


## Saves [param value] as the setting [param key] from the settings, which hold their presses until the plugin
## answers: [param kept] then takes whether it was kept, whenever that is. Returns once it answered, or, from a page,
## once B let the page go two seconds on ([method _input]); at once from the card, which holds its own.
func _save_held(key: StringName, value: Variant, kept: Callable) -> void:
	_held.start(key, null if _page == _settings else _page)
	var answered := func() -> void:
		var saved := await _save(key, value)
		_held.end()
		kept.call(saved)
		_settings.show_choices(_stored.preferred_region, _stored.language)
	if _page == _settings:
		answered.call()
	else:
		await _page.busy_while(answered)


## The edges' smoothing, drawn and saved once chosen; B leaves it as it was.
func _choose_edge_smoothing() -> void:
	var smoothing: StringName = await _present(_edge_smoothing)
	if smoothing.is_empty():
		return
	var kept := EdgeSmoothingScreen.of(get_viewport())
	_smooth(smoothing)
	await _save_held(&"edge_smoothing", smoothing, func(saved: bool) -> void:
		if not saved:
			_smooth(kept))


func _smooth(smoothing: StringName) -> void:
	EdgeSmoothingScreen.smooth(get_viewport(), EdgeSmoothingScreen.MSAA[smoothing])
	get_tree().call_group(&"edge_smoothing", &"smoothing_changed")


## The backdrops' cards: each one chosen shows at once on every screen and is kept, the cards staying on screen, the
## focus on it, to compare; one the plugin does not keep shows no more. B goes back.
func _choose_backdrop() -> void:
	var choice: StringName = await _present(_backdrop)
	while not choice.is_empty():
		var shown := Backdrop.choice
		Diagnostics.trace("backdrop", Backdrop.show(choice, Backdrop.veil))
		await _save_held(&"backdrop", choice, func(saved: bool) -> void:
			if not saved:
				Diagnostics.trace("backdrop", Backdrop.show(shown, Backdrop.veil))
				if _page == _backdrop:
					_backdrop.focus())
		# Let go by B while its save goes on: back to the card.
		if _held.pending():
			return
		choice = await _backdrop.done


## The region labels' images prefer, saved once another is chosen, and shown once saved: the plugin
## looks again for the labels it changes.
func _choose_preferred_region(first_launch := false) -> void:
	_region_screen.can_go_back = not first_launch
	var region: String = await _present(_region_screen,
		CardChoiceScreen.Offer.new(_stored.preferred_region, _stored.preferred_regions, SettingsMenu.region_name))
	if region == _stored.preferred_region and not first_launch:
		return
	await _save_held(&"preferred_region", region, func(saved: bool) -> void:
		if saved or first_launch:
			_stored.preferred_region = region)


## "No console" until the form adds one and it glides to the carousel. Returns at once when a console of
## the settings finds games.
func _add_first_console() -> void:
	while true:
		var choice: StringName = await _present(_no_console)
		if choice == &"settings":
			await _settings_menu()
			if _has_games():
				return
			continue
		if choice == &"scan_roots":
			if await _open_scan_roots():
				arrived = false
				return
			continue
		if choice == &"app_drawer":
			await _present(_app_drawer, {"mode": "apps", "games_float": _stored.games_float if _stored != null else false})
			continue
		if await _form_closed(library.on_ring()) == AddConsole.Outcome.DONE:
			break
	library = _add_console.library
	var platform_id := _add_console.platform_id
	arrived = await place.call(library, platform_id)


func _open_scan_roots() -> bool:
	var outcome: Variant = await _present(_scan_roots)
	if outcome == &"applied" and _scan_roots.library != null:
		_edited(_scan_roots.library)
		return _has_games()
	return false


## "Settings" until B; a switch whose save is still under way shows as asked, and holds the card until answered.
func _settings_menu() -> void:
	var switches := SettingsMenu.switches()
	for key in switches:
		_settings.snap_switch(key, _switched(key) != (key == _held.key))
	_settings.sound_level = Sounds.level
	var focus := &"button_style"
	while true:
		if focus in switches:
			focus = await _settings.done
		else:
			focus = await _present(_settings, SettingsMenu.Shown.new(focus, _stored.preferred_region, _stored.language))
		if focus in switches:
			_turn_switch(focus)
			continue
		match focus:
			&"close":
				for key in switches:
					_settings.slide_switch(key, _switched(key))
				return
			&"button_style":
				await _choose_button_style(true)
			&"graphics":
				await _choose_edge_smoothing()
			&"backdrop":
				await _choose_backdrop()
			&"region":
				await _choose_preferred_region()
			&"language":
				await _choose_language()
			&"rom_folders":
				await _open_scan_roots()
			&"retro_achievements":
				await _present(_retro_achievements)
			&"setup_wizard":
				await _open_onboarding({"mode": "cores_bios"})
			&"file_server":
				await _present(_file_server)
			&"hidden_shelves":
				var plat_map: Dictionary = {}
				if android != null and android.catalog != null:
					for p: AndroidServices.Platform in android.catalog.platforms:
						plat_map[p.id] = p
				await _present(_hidden_shelves, {"library": library, "platforms": plat_map})
			&"duplicate_finder":
				var dup_res: Variant = await _present(
					_library_cleanup,
					{"mode": "duplicates", "single_mode": true}
				)
				if dup_res == &"applied" and _library_cleanup.library != null:
					_edited(_library_cleanup.library)
			&"name_cleaner":
				var name_res: Variant = await _present(
					_library_cleanup,
					{"mode": "names", "single_mode": true}
				)
				if name_res == &"applied" and _library_cleanup.library != null:
					_edited(_library_cleanup.library)


## Whether the switch [param key] (a setting's key) is on as stored.
func _switched(key: StringName) -> bool:
	if key == &"fullscreen":
		return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	return _stored.get(key)


## The language the app's text is written in, chosen from its own page: applied once saved.
func _choose_language() -> void:
	_language_screen.can_go_back = true
	var language: String = await _present(_language_screen,
		CardChoiceScreen.Offer.new(_stored.language, _stored.languages, Locale.name_of))
	if language != _stored.language:
		await _save_held(&"language", language, func(saved: bool) -> void:
			if saved:
				_stored.language = language
				Locale.apply(language))


## The sounds at [param steps] at once, heard so, and kept; refused, back to the level kept, unless changed since.
func _change_sound_level(steps: int) -> void:
	Sounds.level = steps
	Sounds.play(SoundEffects.Cue.VOLUME)
	_level_saves += 1
	var asked := _level_saves
	if await _save(&"sound_level", steps):
		_stored.sound_level = steps
	elif asked == _level_saves:
		Sounds.level = _stored.sound_level
		_settings.sound_level = Sounds.level


## Turns the settings' switch [param switch] (a setting's key) over from what is stored: slid there at once, saved,
## then kept once saved, the pixel veil shown and the games row showing so; slid back to what is stored when not.
## The answer is applied whenever it comes, the settings closed meanwhile or not.
func _turn_switch(switch: StringName) -> void:
	var target := not _switched(switch)
	Sounds.play(SoundEffects.Cue.TOGGLE if target else SoundEffects.Cue.UNTOGGLE)
	_settings.slide_switch(switch, target)
	if switch == &"fullscreen":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if target else DisplayServer.WINDOW_MODE_WINDOWED)
		_save_held(&"window_fullscreen", target, func(_saved: bool) -> void:
			_settings.slide_switch(switch, _switched(switch)))
		return
	_save_held(switch, target, func(saved: bool) -> void:
		if saved:
			_stored.set(switch, target)
			if switch == &"pixel_veil":
				Diagnostics.trace("backdrop", Backdrop.show(Backdrop.choice, target))
			else:
				row_switch_kept.emit(switch, target)
			Diagnostics.trace("settings", "%s=%s" % [switch, str(target)])
		_settings.slide_switch(switch, _switched(switch)))


## The form editing [param platform], until it is saved, given up, or the console removed.
func _edit_platform(platform: AndroidServices.Platform) -> void:
	var setup := library.setup_of(platform.id)
	var folder := await _folder_of(setup)
	var outcome := await _form_closed(AddConsole.Edit.new(platform.id, setup, folder))
	while outcome == AddConsole.Outcome.REMOVE:
		var remove: bool = await _present(_confirm, ConfirmRemoval.Asked.new(platform.name,
			library.games_of(platform.id).size(), folder.volume if folder.has_volume else &""))
		var failed := false
		if remove:
			var removed := await android.remove_platform(platform.id)
			if removed.ok:
				_edited(removed.library)
				return
			Diagnostics.trace("screens", "%s not removed (%s): %s" % [platform.id, removed.code, removed.detail])
			failed = true
		# Back from the confirmation: the form as it was left.
		outcome = await _form_closed(AddConsole.Kept.new(failed))


## How the form, opened for [param request] ([method AddConsole._open]), closed, once what it saved is taken: a
## console added is shown by the caller (its arrival on the carousel, or the consoles coming back on it).
func _form_closed(request: Variant) -> AddConsole.Outcome:
	var outcome: AddConsole.Outcome = await _present(_add_console, request)
	return _closed_with(outcome)


## The same of the form the ring sent back, which shows as it was left.
func _form_closed_again() -> AddConsole.Outcome:
	var outcome: AddConsole.Outcome = await _add_console.done
	return _closed_with(outcome)


func _closed_with(outcome: AddConsole.Outcome) -> AddConsole.Outcome:
	if _add_console.library != null and (outcome != AddConsole.Outcome.DONE or _add_console.is_editing()):
		_edited(_add_console.library)
	return outcome


## The folder of [param setup] as Android describes it, or as its address names it when its
## access is gone or cannot be listed now.
func _folder_of(setup: AndroidServices.PlatformSetup) -> AndroidServices.Folder:
	var kept := await android.persisted_folders()
	for folder in kept.folders:
		if folder.uri == setup.folder_uri:
			return folder
	return AndroidServices.Folder.new({"uri": setup.folder_uri, "name": setup.folder_uri.uri_decode().get_file()})


func _edited(changed: AndroidServices.Library) -> void:
	library = changed
	_emptied = _emptied or not _has_games()
	library_edited.emit(changed)


## Shows [param page] alone, opened for [param request], and returns its answer: the only way a page opens.
func _present(page: Page, request: Variant = null) -> Variant:
	for child: Control in get_children():
		child.visible = child == page
	_page = page
	show()
	covering.emit()
	Diagnostics.trace("screens", "showing %s" % page.name)
	return await page.present(request)


## A save of the settings under way, one at a time: the settings hold their presses until it is answered or, once it
## has lasted [constant ESCAPE_MS], B; its answer is applied whenever it comes.
class HeldSave:
	const ESCAPE_MS := 2000

	## The setting saved, empty when none; the page it holds, null for the card, which holds its own.
	var key := &""
	var page: Page
	var _started_ms := 0
	var _clock: Callable

	func _init(clock: Callable) -> void:
		_clock = clock

	func start(saved: StringName, holding: Page) -> void:
		key = saved
		page = holding
		_started_ms = _clock.call()

	func end() -> void:
		key = &""
		page = null

	func pending() -> bool:
		return not key.is_empty()

	## Whether the save under way has lasted [constant ESCAPE_MS]: B lets its presses go then.
	func lasted() -> bool:
		return pending() and _clock.call() - _started_ms >= ESCAPE_MS

# SPDX-License-Identifier: GPL-3.0-or-later
class_name SettingsMenu
extends Page
## The settings on the plain backdrop: choices, switches, and the sounds' level.
## Standard builds use a single-column card showing [constant _SHOWN] lines; fork builds lay out the
## wider set of controls in a 2-column grid so nothing is cut off at the bottom on handheld displays.

## Each move of the card's clock: how present the screen under it, its rail and its chrome are, from 1 (whole) to 0,
## and whether its 3D is cut.
signal transition_frame(subject: float, rail: float, chrome: float, cut: bool)
## Left or right on the sounds' line, or a finger on its level, set them to [param steps].
signal sound_level_changed(steps: int)

enum State { OPENING, OPEN, CLOSING, CLOSED }
## How a row changes: [code]CHOICE[/code] opens its own page, its value right of its name ([code]CHOICE_BELOW[/code]:
## under it, for long values); [code]SWITCH[/code] slides on its row; [code]LEVEL[/code], the sounds' bar, is turned
## with left and right, or a tap on it.
enum Kind { CHOICE, CHOICE_BELOW, SWITCH, LEVEL }

const _PITCH := 89.6 # Row height plus the 7.68 px gap.
const _SHOWN := 6
const _MORE_UP_Y := 127.64
const _MORE_DOWN_Y := 689.24
const _ROW_SIZE := Vector2(624.64, 81.92)
const _HEADING_INSET := Vector2(43.52, 37.4)
## The first row's top in the card, in px: a pixel above where centring puts its text and frame.
const _ITEMS_TOP := 143.64
## 2-column grid constants for fork builds (Linux + Android handhelds).
const _GRID_COLS := 2
const _GRID_CARD_W := 1140.0
const _GRID_COL_GAP := 24.0
const _GRID_ROW_SIZE := Vector2(520.0, 66.0)
const _GRID_PITCH := 72.0
const _GRID_ITEMS_TOP := 114.0
const _GRID_MORE_UP_Y := 94.0
## The sounds' level drawn as this many steps, right on the line, each this size and this far from the next.
const _STEP_SIZE := Vector2(10.24, 23.04)
const _STEP_GAP := 6.4
## How far beside the level's first and last steps a finger still falls on it, in px.
const _LEVEL_REACH := 24.0
## The card's rows, top to bottom, by the choice a press on one emits (a switch's is its setting's key; its node is
## named after it in PascalCase): its name and how it changes ([enum Kind]), with a switch's note under its name.
const ROWS: Dictionary[StringName, Dictionary] = {
	&"button_style": {&"label": "Button style", &"kind": Kind.CHOICE},
	&"graphics": {&"label": "Graphics", &"kind": Kind.CHOICE},
	&"backdrop": {&"label": "Background", &"kind": Kind.CHOICE},
	&"pixel_veil": {&"label": "Animated background", &"kind": Kind.SWITCH, &"note": "A veil of pixels drifts behind the screens"},
	&"games_float": {&"label": "Games float", &"kind": Kind.SWITCH, &"note": "The selected game gently rises and falls"},
	&"games_in_line": {&"label": "Games in a line", &"kind": Kind.SWITCH,
		&"note": "The games stand in a straight line instead of an arc", &"arc": true},
	&"region": {&"label": "Preferred region of images", &"kind": Kind.CHOICE_BELOW},
	&"sounds": {&"label": "Sounds", &"kind": Kind.LEVEL},
	&"language": {&"label": "Language", &"kind": Kind.CHOICE_BELOW},
	&"rom_folders": {&"label": "ROM folders", &"kind": Kind.CHOICE, &"cap": &"root_scan"},
	&"retro_achievements": {&"label": "RetroAchievements", &"kind": Kind.CHOICE, &"cap": &"retro_achievements"},
	&"setup_wizard": {&"label": "Cores & BIOS setup", &"kind": Kind.CHOICE, &"cap": &"core_downloads"},
	&"hidden_shelves": {&"label": "Visible shelves", &"kind": Kind.CHOICE, &"cap": &"hidden_shelves"},
	&"file_server": {&"label": "File transfer server", &"kind": Kind.CHOICE, &"cap": &"file_server"},
	&"duplicate_finder": {&"label": "Duplicate finder", &"kind": Kind.CHOICE, &"cap": &"cleanup"},
	&"name_cleaner": {&"label": "Name cleaner", &"kind": Kind.CHOICE, &"cap": &"cleanup"},
	&"fullscreen": {&"label": "Fullscreen", &"kind": Kind.SWITCH,
		&"note": "Display edge-to-edge on desktop", &"cap": &"fullscreen"},
}
const _ROW := preload("res://screens/settings_row.tscn")

static var DURATION_S: float:
	get: return maxf(StudioTokens.TR_SETTINGS_OPEN_S, StudioTokens.TR_SETTINGS_CARD_AT_S + StudioTokens.TR_SETTINGS_CARD_S)

var sound_level := SoundEffects.LEVELS:
	set(value):
		sound_level = value
		if is_node_ready():
			_ink.queue_redraw()
var gel := StudioTokens.GEL[&"ps2_slim"]:
	set(value):
		gel = value
		if is_node_ready():
			_cursor.tint = value
			for switch: Switch in _switches.values():
				switch.snap(switch.on, value)
## The save of the settings under way, owned by the screens' flow.
var held: ScreenFlow.HeldSave
var android: AndroidServices = Android
var state := State.OPEN
## The card's clock: the opening's, or the closing's while [member _closing].
var _clock := Motion.Timeline.new(_sample)
var _closing := false
var _cursor_pos := Vector2.ZERO
var _cursor_tween: Tween
## The rows the card shows, left-to-right then top-to-bottom, and their keys.
var _rows: Array[FieldButton] = []
var _keys: Array[StringName] = []
## The rows by their key in [constant ROWS].
var _rows_of: Dictionary[StringName, FieldButton] = {}
## First grid row shown (row index, 0-based).
var _first := 0
var _card: SatinPanel.Backing
var _cursor: SatinPanel.Backing
var _switches: Dictionary[StringName, Switch] = {}
var _ink: Control
## Left or right on the sounds' level: a stick held sends a stream of events, only its push is a step.
var _level_way := HeldDirection.new({&"ui_left": -1, &"ui_right": 1})

@onready var _panel: Control = $Panel
@onready var _rests := Rests.new([_panel])
@onready var _items: Control = $Panel/Items


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_panel.pivot_offset = _panel.size / 2.0
	for key: StringName in ROWS:
		var row: FieldButton = _ROW.instantiate()
		row.name = key.to_pascal_case()
		row.label = ROWS[key][&"label"]
		_items.add_child(row)
		_rows_of[key] = row
		row.size = _cell_size()
		row.focus_entered.connect(_focus_row.bind(row))
		FormPaint.plain(row)
		if kind_of(key) == Kind.LEVEL:
			row.focus_neighbor_left = row.get_path_to(row)
			row.focus_neighbor_right = row.get_path_to(row)
			continue
		row.pressed.connect(_on_row_pressed.bind(key))
		if kind_of(key) == Kind.SWITCH:
			_switches[key] = Switch.new(row)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_cursor = SatinPanel.Backing.new(_items, StudioTokens.Look.FOCUS)
	_cursor.tint = gel
	_ink = Control.new()
	_ink.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_ink)
	_ink.draw.connect(_draw_card)
	_show_rows()
	_fit_panel_size()
	get_viewport().size_changed.connect(_follow_screen)
	_clock.seconds = DURATION_S
	_clock.arrived.connect(_settled)
	visibility_changed.connect(func() -> void:
		if not visible:
			set_process(false))
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		for switch: Switch in _switches.values():
			switch.repaint(gel)


func _input(event: InputEvent) -> void:
	# Read hidden too, so that a release is never missed.
	var pushed := _level_way.update(event) and _level_way.held
	if not is_visible_in_tree():
		return
	if held.pending():
		if event.is_action_pressed(&"screen_back") and held.lasted():
			_reverse(false)
		get_viewport().set_input_as_handled()
		return
	if state == State.OPEN:
		var tap := event as InputEventMouseButton
		if tap and tap.pressed:
			if tap.button_index == MOUSE_BUTTON_WHEEL_UP:
				get_viewport().set_input_as_handled()
				if _more(-1):
					Sounds.play(SoundEffects.Cue.MOVE)
					_scroll(-1)
				return
			if tap.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				get_viewport().set_input_as_handled()
				if _more(1):
					Sounds.play(SoundEffects.Cue.MOVE)
					_scroll(1)
				return
			if _tapped_arrow(tap) or _tapped_level(tap):
				return
		if _rows_of[&"sounds"].has_focus() and (event.is_action_pressed(&"ui_left", true) or event.is_action_pressed(&"ui_right", true)):
			get_viewport().set_input_as_handled()
			# A key held repeats its step.
			if pushed or event.is_echo():
				_step_level(_level_way.direction)
		return
	if event.is_action_pressed(&"screen_back"):
		_reverse(false)
	elif event.is_action_pressed(&"open_settings"):
		_reverse(true)
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		_reverse(false)


## Whether the card takes no press now (INV-20): a save under way, or the card not open.
func holds_presses() -> bool:
	return held.pending() or state != State.OPEN


func enter() -> void:
	state = State.OPENING
	_clock.stop()
	_clock.seconds = 0.0
	_closing = false


func _reverse(opening: bool) -> void:
	Sounds.play(SoundEffects.Cue.SETTINGS if opening else SoundEffects.Cue.BACK)
	if state == State.OPEN:
		_closing = true
		_clock.seconds = 0.0
	state = State.OPENING if opening else State.CLOSING
	_clock.play(_duration() if opening != _closing else 0.0)
	set_process(true)


func _process(delta: float) -> void:
	_clock.tick(minf(delta, 0.1))


func _settled() -> void:
	var opened := (_clock.seconds == _duration()) != _closing
	state = State.OPEN if opened else State.CLOSED
	set_process(false)
	if not opened:
		done.emit(&"close")


func _duration() -> float:
	return StudioTokens.TR_SETTINGS_CLOSE_S if _closing else DURATION_S


func _sample() -> void:
	var t := _clock.seconds
	var card := Motion.phase(t, 0.0, StudioTokens.TR_SETTINGS_CARD_OUT_S, StudioTokens.TR_SETTINGS_CARD_OUT_S_CURVE) if _closing \
		else 1.0 - Motion.phase(t, StudioTokens.TR_SETTINGS_CARD_AT_S, StudioTokens.TR_SETTINGS_CARD_S,
			StudioTokens.TR_SETTINGS_CARD_S_CURVE)
	_panel.modulate.a = 1.0 - card
	_panel.position.y = _rests.of(_panel).y + card * (25.6 if _closing else StudioTokens.TR_SETTINGS_RISE_PX)
	_panel.scale = Vector2.ONE * lerpf(1.0, 0.98 if _closing else 0.97, card)
	($Dim as ColorRect).modulate.a = 1.0 - Motion.phase(t, 0.06, 0.2, Motion.Easing.EASE_IN) if _closing \
		else Motion.phase(t, StudioTokens.TR_SETTINGS_VEIL_AT_S, StudioTokens.TR_SETTINGS_VEIL_S, Motion.Easing.EASE_OUT)
	($Hints as Control).modulate.a = 1.0 - Motion.phase(t, 0.0, 0.12) if _closing \
		else Motion.phase(t, 0.21, StudioTokens.TR_SETTINGS_HINTS_S)
	var back := Motion.phase(t, StudioTokens.TR_SETTINGS_BACK_AT_S, StudioTokens.TR_SETTINGS_CLOSE_S - StudioTokens.TR_SETTINGS_BACK_AT_S,
		Motion.Easing.ARRIVE)
	var grow := Motion.phase(t, StudioTokens.TR_SETTINGS_CARD_OUT_S, StudioTokens.TR_SETTINGS_CLOSE_S - StudioTokens.TR_SETTINGS_CARD_OUT_S,
		Motion.Easing.ARRIVE)
	var subject := grow if _closing else 1.0 - Motion.phase(t, 0, StudioTokens.TR_SETTINGS_LEAVE_S, StudioTokens.TR_SETTINGS_LEAVE_S_CURVE)
	var rail := back if _closing else 1.0 - Motion.phase(t, 0, StudioTokens.TR_SETTINGS_SINK_S, StudioTokens.TR_SETTINGS_SINK_S_CURVE)
	var chrome := Motion.phase(t, 0.21, StudioTokens.TR_SETTINGS_HINTS_S) if _closing \
		else 1.0 - Motion.phase(t, 0, StudioTokens.TR_SETTINGS_HINTS_S)
	transition_frame.emit(subject, rail, chrome, state == State.OPENING or _panel.modulate.a > 0.0)


func _is_grid() -> bool:
	return android != null and android.is_fork_enabled()


func _cols() -> int:
	return _GRID_COLS if _is_grid() else 1


func _cell_size() -> Vector2:
	return _GRID_ROW_SIZE if _is_grid() else _ROW_SIZE


func _pitch() -> float:
	return _GRID_PITCH if _is_grid() else _PITCH


func _items_top() -> float:
	return _GRID_ITEMS_TOP if _is_grid() else _ITEMS_TOP


func _more_up_y() -> float:
	return _GRID_MORE_UP_Y if _is_grid() else _MORE_UP_Y


func _total_grid_rows() -> int:
	if _rows.is_empty():
		return _SHOWN
	return ceili(float(_rows.size()) / float(_cols()))


func _shown_rows() -> int:
	if _is_grid():
		var total := _total_grid_rows()
		var vp_h := get_viewport().get_visible_rect().size.y if get_viewport() != null else 960.0
		if vp_h > 100.0:
			var max_fit := maxi(4, floori((vp_h - 190.0) / _GRID_PITCH))
			return mini(total, max_fit)
		return mini(total, 8)
	return _SHOWN


func _more_down_y() -> float:
	return _items_top() + float(_shown_rows()) * _pitch() + 6.0


func _col_step_x() -> float:
	return _GRID_ROW_SIZE.x + _GRID_COL_GAP


func _grid_pos(index: int) -> Vector2i:
	var cols := _cols()
	@warning_ignore("integer_division")
	var r := index / cols
	var c := index % cols
	return Vector2i(c, r)


func _cell_origin(col: int, line: int) -> Vector2:
	return Vector2(float(col) * _col_step_x() if _is_grid() else 0.0, float(line) * _pitch())


func _fit_panel_size() -> void:
	if _panel == null or _card == null:
		return
	var shown := _shown_rows()
	var is_grid := _is_grid()
	var cell := _cell_size()
	var items_w := (float(_GRID_COLS) * _GRID_ROW_SIZE.x + _GRID_COL_GAP) if is_grid else cell.x
	var card_w := _GRID_CARD_W if is_grid else 691.2
	var card_h := (_items_top() + float(shown) * _pitch() + 28.0) if is_grid else 705.28
	_panel.anchor_left = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -card_w * 0.5
	_panel.offset_right = card_w * 0.5
	_panel.offset_top = -card_h * 0.5
	_panel.offset_bottom = card_h * 0.5
	_panel.size = Vector2(card_w, card_h)
	_items.position = Vector2((card_w - items_w) * 0.5, _items_top())
	_items.size = Vector2(items_w, float(shown) * _pitch())
	_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)
	for key: StringName in _rows_of:
		_rows_of[key].size = cell
		if _switches.has(key):
			_switches[key].place_in_row(cell)


func _focus_row(row: FieldButton) -> void:
	var index := _rows.find(row)
	if index < 0:
		return
	var gp := _grid_pos(index)
	_first = clampi(_first, gp.y - _shown_rows() + 1, gp.y)
	_place_rows()
	_cursor_tween = Motion.restart(self, _cursor_tween)
	var start := _cursor_pos
	var target := _cell_origin(gp.x, gp.y - _first)
	_cursor_tween.tween_method(func(t: float) -> void:
		_place_cursor(start.lerp(target, Motion.eased(Motion.Easing.SNAP, t))), 0.0, 1.0, 0.24)
	_ink.queue_redraw()


func _has_cap(cap: StringName) -> bool:
	if android == null:
		return false
	match cap:
		&"root_scan":
			return android.supports_root_scan()
		&"retro_achievements":
			return android.supports_retro_achievements()
		&"core_downloads":
			return android.supports_core_downloads()
		&"hidden_shelves":
			return android.supports_hidden_shelves()
		&"file_server":
			return android.supports_file_server()
		&"cleanup":
			return android.supports_cleanup()
		&"fullscreen":
			return android.supports_fullscreen_toggle()
	return false


## The rows this screen's shape shows, each linked to neighbors cleanly in 1-col or 2-col grid mode.
func _show_rows() -> void:
	var on_arc := not ScreenLayout.at(get_viewport()).format.shelf_level
	_keys.assign(ROWS.keys().filter(func(key: StringName) -> bool:
		var cap: StringName = ROWS[key].get(&"cap", &"")
		return (on_arc or not ROWS[key].get(&"arc", false)) and (cap.is_empty() or _has_cap(cap))))
	_rows.clear()
	for key: StringName in _rows_of:
		_rows_of[key].visible = key in _keys
		if key in _keys:
			_rows.append(_rows_of[key])
	var is_grid := _is_grid()
	var n := _rows.size()
	for i in n:
		var row := _rows[i]
		var key := _keys[i]
		if not is_grid:
			row.focus_neighbor_top = row.get_path_to(_rows[maxi(0, i - 1)])
			row.focus_neighbor_bottom = row.get_path_to(_rows[mini(n - 1, i + 1)])
			if kind_of(key) != Kind.LEVEL:
				row.focus_neighbor_left = row.get_path_to(row)
				row.focus_neighbor_right = row.get_path_to(row)
		else:
			var top_i := i - 2 if i >= 2 else i
			var bot_i := i + 2 if i + 2 < n else (i if i % 2 == 0 else n - 1)
			row.focus_neighbor_top = row.get_path_to(_rows[top_i])
			row.focus_neighbor_bottom = row.get_path_to(_rows[bot_i])
			if kind_of(key) == Kind.LEVEL:
				row.focus_neighbor_left = row.get_path_to(row)
				row.focus_neighbor_right = row.get_path_to(row)
			else:
				var left_i := i - 1 if i % 2 == 1 else i
				var right_i := i + 1 if (i % 2 == 0 and i + 1 < n) else i
				row.focus_neighbor_left = row.get_path_to(_rows[left_i])
				row.focus_neighbor_right = row.get_path_to(_rows[right_i])
		row.focus_next = row.get_path_to(_rows[mini(n - 1, i + 1)])
		row.focus_previous = row.get_path_to(_rows[maxi(0, i - 1)])
	_first = clampi(_first, 0, maxi(0, _total_grid_rows() - _shown_rows()))
	_place_rows()


func _follow_screen() -> void:
	var focused := get_viewport().gui_get_focus_owner() as FieldButton
	var key: StringName = _rows_of.find_key(focused) if focused in _rows else &""
	_show_rows()
	_fit_panel_size()
	_ink.queue_redraw()
	if key.is_empty():
		return
	var row := _rows_of[nearest_shown(key, _keys)]
	row.grab_focus()
	_focus_row(row)


static func nearest_shown(key: StringName, shown: Array[StringName]) -> StringName:
	var order: Array[StringName] = []
	order.assign(ROWS.keys())
	for at in range(order.find(key), -1, -1):
		if order[at] in shown:
			return order[at]
	return shown[0]


func _place_rows() -> void:
	var count := _shown_rows()
	for i in _rows.size():
		var row := _rows[i]
		var gp := _grid_pos(i)
		var line := gp.y - _first
		var shown := line >= 0 and line < count
		row.position = _cell_origin(gp.x, line)
		row.modulate.a = 1.0 if shown else 0.0
		row.mouse_filter = MOUSE_FILTER_STOP if shown else MOUSE_FILTER_IGNORE


func _tapped_arrow(tap: InputEventMouseButton) -> bool:
	var at := _panel.get_global_transform().affine_inverse() * tap.position
	for way: int in [-1, 1]:
		var y := _more_up_y() if way < 0 else _more_down_y()
		if _more(way) and absf(at.y - y) < 24.0 and absf(at.x - _panel.size.x / 2.0) < 64.0:
			get_viewport().set_input_as_handled()
			_scroll(way)
			return true
	return false


func _tapped_level(tap: InputEventMouseButton) -> bool:
	var row := _rows_of[&"sounds"]
	var idx := _rows.find(row)
	if idx < 0 or row.mouse_filter == MOUSE_FILTER_IGNORE:
		return false
	var gp := _grid_pos(idx)
	var line := gp.y - _first
	var at := _panel.get_global_transform().affine_inverse() * tap.position
	var origin := _items.position + _cell_origin(gp.x, line)
	var cell := _cell_size()
	if at.y < origin.y or at.y > origin.y + cell.y \
			or at.x < _step_x_in(origin.x, cell.x, 0) - _LEVEL_REACH \
			or at.x > _step_x_in(origin.x, cell.x, SoundEffects.LEVELS) + _LEVEL_REACH:
		return false
	get_viewport().set_input_as_handled()
	row.grab_focus()
	_step_level(-1 if at.x < _step_x_in(origin.x, cell.x, sound_level) - _STEP_GAP / 2.0 else 1)
	return true


func level_point(way: int) -> Vector2:
	var idx := _rows.find(_rows_of[&"sounds"])
	var gp := _grid_pos(maxi(idx, 0))
	var line := gp.y - _first
	var origin := _items.position + _cell_origin(gp.x, line)
	var cell := _cell_size()
	var step := sound_level - 1 if way < 0 else sound_level
	return _panel.get_global_transform() * Vector2(
		_step_x_in(origin.x, cell.x, step) + _STEP_SIZE.x / 2.0,
		origin.y + cell.y / 2.0)


func _step_level(way: int) -> void:
	var steps := clampi(sound_level + way, 0, SoundEffects.LEVELS)
	if steps != sound_level:
		sound_level = steps
		sound_level_changed.emit(steps)


func arrow_point(way: int) -> Vector2:
	if not _more(way):
		return Vector2.INF
	return _panel.get_global_transform() * Vector2(_panel.size.x / 2.0, _more_up_y() if way < 0 else _more_down_y())


func _more(way: int) -> bool:
	return _first > 0 if way < 0 else _first + _shown_rows() < _total_grid_rows()


func _scroll(way: int) -> void:
	_first += way
	_place_rows()
	var cols := _cols()
	var focused_idx := _rows.find(get_viewport().gui_get_focus_owner() as FieldButton)
	var focused_gp := _grid_pos(maxi(focused_idx, 0))
	var shown_row := clampi(focused_gp.y, _first, _first + _shown_rows() - 1)
	if shown_row != focused_gp.y:
		var target_idx := mini(_rows.size() - 1, shown_row * cols + focused_gp.x)
		_rows[target_idx].grab_focus()
	else:
		if _cursor_tween:
			_cursor_tween.kill()
		_place_cursor(_cell_origin(focused_gp.x, focused_gp.y - _first))
		_ink.queue_redraw()


func _place_cursor(pos: Vector2) -> void:
	_cursor_pos = pos
	_cursor.place(Rect2(pos, _cell_size()), 16.0 if _is_grid() else 17.92)


func _draw_card() -> void:
	var is_grid := _is_grid()
	var title_px := 44.0 if is_grid else 53.76
	var title_at := Vector2(_items.position.x, 28.0) if is_grid else _HEADING_INSET
	StudioText.new(tr("Settings"), StudioTokens.Face.JAKARTA_800, title_px, -0.04).draw(_ink, title_at, Backdrop.palette.ink)
	var cols := _cols()
	var cell := _cell_size()
	var pitch := _pitch()
	var first_idx := _first * cols
	var last_idx := mini((_first + _shown_rows()) * cols, _rows.size()) - 1
	var visible_rows_end := _first + _shown_rows() - 1
	for i in range(first_idx, last_idx + 1):
		var row := _rows[i]
		var key := _keys[i]
		var kind := kind_of(key)
		var gp := _grid_pos(i)
		var origin := _items.position + _cell_origin(gp.x, gp.y - _first)
		var x_inset := origin.x + (20.0 if is_grid else 28.16)
		var val_right := origin.x + cell.x - (42.0 if is_grid else 49.92)
		var chev_x := origin.x + cell.x - (24.0 if is_grid else 28.3)
		var name_line := _row_name(row, kind, is_grid)
		var switched := kind == Kind.SWITCH
		var has_note := switched or kind == Kind.CHOICE_BELOW
		var name_y := origin.y + ((4.0 if has_note else 15.0) if is_grid else (2.08 if has_note else 18.4))
		name_line.draw(_ink, Vector2(x_inset, name_y), Backdrop.palette.ink)
		if has_note:
			var note: String = ROWS[key].get(&"note", "")
			note = tr(note) if switched else row.shown_value()
			var note_px := 17.5 if is_grid else 21.76
			var note_room := (360.0 if switched else 470.0) if is_grid else (460.0 if switched else 512.0)
			var note_y := origin.y + (36.5 if is_grid else 47.2)
			_fitted(note, StudioTokens.Face.JAKARTA_500, note_px, note_room).draw(_ink, Vector2(x_inset, note_y), Backdrop.palette.mute)
		elif kind == Kind.LEVEL:
			_draw_sound_level_at(origin, cell)
		else:
			var val_px := 21.5 if is_grid else 26.88
			var val_room := 175.0 if is_grid else 240.0
			var value := _fitted(row.shown_value(), StudioTokens.Face.JAKARTA_700, val_px, val_room)
			value.draw(_ink, Vector2(val_right - value.width, origin.y + (16.5 if is_grid else 20.8)), Backdrop.palette.mute)
			FormPaint.chevron(_ink, Vector2(chev_x, origin.y + cell.y * 0.5), Vector2(-6.0, 0.0), Vector2(0.0, 6.0),
				Backdrop.palette.mute, 3.2 if is_grid else 3.584, false)
		var has_below_in_col := (i + cols) <= last_idx and gp.y < visible_rows_end
		if has_below_in_col:
			var div_y := origin.y + (cell.y + pitch) / 2.0
			_ink.draw_line(Vector2(x_inset, div_y), Vector2(origin.x + cell.x - 16.0, div_y), Backdrop.palette.line, 1.0)
	for way: int in [-1, 1]:
		if _more(way):
			var arrow_y := _more_up_y() if way < 0 else _more_down_y()
			FormPaint.chevron(_ink, Vector2(_panel.size.x / 2.0, arrow_y + way * 4.0),
				Vector2(0.0, -way * 7.68), Vector2(11.52, 0.0), Backdrop.palette.mute, 3.584, false)


func _draw_sound_level_at(origin: Vector2, cell: Vector2) -> void:
	for i in SoundEffects.LEVELS:
		var at := Vector2(_step_x_in(origin.x, cell.x, i), origin.y + (cell.y - _STEP_SIZE.y) / 2.0)
		_ink.draw_rect(Rect2(at, _STEP_SIZE), gel if i < sound_level else Backdrop.palette.line)


func _step_x_in(origin_x: float, cell_w: float, i: int) -> float:
	return origin_x + cell_w - 28.3 - (SoundEffects.LEVELS - i) * (_STEP_SIZE.x + _STEP_GAP)


func _row_name(row: FieldButton, kind: Kind, is_grid := false) -> StudioText:
	var face := StudioTokens.Face.JAKARTA_800 if row.has_focus() else StudioTokens.Face.JAKARTA_700
	var px := 23.5 if is_grid else 30.08
	if kind == Kind.CHOICE_BELOW:
		return _fitted(tr(row.label), face, px, 476.0 if is_grid else 560.0)
	var line := StudioText.new(tr(row.label), face, px)
	var room := (360.0 if kind == Kind.SWITCH else 285.0) if is_grid else (450.0 if kind == Kind.SWITCH else 380.0)
	line.fit(room)
	return line


static func _fitted(text: String, face: StudioTokens.Face, px: float, room: float) -> StudioText:
	var line := StudioText.new(text, face, px)
	return line if line.width <= room else StudioText.new(text, face, px * room / line.width)


static func kind_of(key: StringName) -> Kind:
	return ROWS[key][&"kind"]


static func switches() -> Array[StringName]:
	return ROWS.keys().filter(func(key: StringName) -> bool: return kind_of(key) == Kind.SWITCH)


func row_of(key: StringName) -> FieldButton:
	return _rows_of[key]


func snap_switch(choice: StringName, on: bool) -> void:
	_switches[choice].snap(on, gel)


func slide_switch(choice: StringName, on: bool) -> void:
	_switches[choice].animate(on, gel)


func _open(request: Variant) -> void:
	var shown: Shown = request
	for switch: Switch in _switches.values():
		switch.snap(switch.on, gel)
	if state == State.CLOSED:
		state = State.OPEN
		_closing = false
		_clock.stand(DURATION_S)
	show_choices(shown.region, shown.language)
	_first = 0
	_show_rows()
	_fit_panel_size()
	_rows_of[nearest_shown(shown.row, _keys)].grab_focus()
	var holder := get_viewport().gui_get_focus_owner() as FieldButton
	_focus_row(holder if holder in _rows else _rows[0])
	if state == State.OPENING:
		_sample()
		_clock.play(DURATION_S)
		set_process(true)


func show_choices(region: String, language: String) -> void:
	_rows_of[&"button_style"].show_value(Controls.style_name())
	_rows_of[&"graphics"].show_value(tr(EdgeSmoothingScreen.NAMES[EdgeSmoothingScreen.of(get_viewport())]))
	_rows_of[&"backdrop"].show_value(tr(Backdrop.NAMES[Backdrop.choice]))
	_rows_of[&"region"].show_value(region_name(region))
	_rows_of[&"language"].show_value(Locale.name_of(language))
	if android != null and android.is_fork_enabled():
		var count := android.rom_roots().size()
		_rows_of[&"rom_folders"].show_value("None" if count == 0 else ("%d folder" % count if count == 1 else "%d folders" % count))
		var st := android.onboarding_state()
		var ra_user := str(st.get("ra_username", ""))
		_rows_of[&"retro_achievements"].show_value(ra_user if not ra_user.is_empty() else "Sign in")
		_rows_of[&"setup_wizard"].show_value("Configure")
		var hidden_cnt := LinuxStore.as_array(st.get("hidden_shelves", [])).size()
		_rows_of[&"hidden_shelves"].show_value("All shown" if hidden_cnt == 0 else "%d hidden" % hidden_cnt)
		_rows_of[&"file_server"].show_value("LAN Upload")
		_rows_of[&"duplicate_finder"].show_value("Scan & Delete")
		_rows_of[&"name_cleaner"].show_value("Tidy Titles")


static func region_name(region: String) -> String:
	return TranslationServer.translate(region if region else "None")


func _on_row_pressed(choice: StringName) -> void:
	if kind_of(choice) != Kind.SWITCH:
		Sounds.play(SoundEffects.Cue.SELECT)
	elif holds_presses():
		return
	done.emit(choice)


class Shown:
	extends RefCounted

	var row: StringName
	var region: String
	var language: String

	func _init(focused: StringName, preferred: String, spoken: String) -> void:
		row = focused
		region = preferred
		language = spoken


class Switch:
	extends RefCounted

	const _TRAVEL := 38.4
	const _TRACK := Vector2(81.92, 43.52)
	const _KNOB := Vector2(34.56, 34.56)

	var on := false
	var _track := _piece()
	var _knob := _piece()
	var _knob_x := 0.0
	var _color := Color.TRANSPARENT
	var _tween: Tween

	func _init(row: Control) -> void:
		place_in_row(row.size)
		row.add_child(_track)
		_track.add_child(_knob)
		_knob.position = Vector2.ONE * 4.48

	func place_in_row(row_size: Vector2) -> void:
		_track.position = Vector2(row_size.x - 116.96, (row_size.y - _TRACK.y) * 0.5 - 12.0)

	func snap(value: bool, gel: Color) -> void:
		on = value
		if _tween:
			_tween.kill()
		_place(_TRAVEL if on else 0.0)
		repaint(gel)

	func repaint(gel: Color) -> void:
		_paint(_track, _TRACK, 21.76, false)
		_paint(_knob, _KNOB, 17.28, true)
		if not (_tween and _tween.is_running()):
			_color_track(gel if on else Backdrop.palette.switch_track_off)

	func animate(value: bool, gel: Color) -> void:
		if on == value:
			return
		on = value
		_tween = Motion.restart(_track, _tween).set_parallel()
		var start := _knob_x
		var end := _TRAVEL if on else 0.0
		var color_start := _color
		_tween.tween_method(func(t: float) -> void:
			_place(lerpf(start, end, Motion.eased(Motion.Easing.SNAP, t)))
			_color_track(color_start.lerp(gel if on else Backdrop.palette.switch_track_off,
				Motion.eased(Motion.Easing.EASE, t))), 0.0, 1.0, 0.2)

	func _place(x: float) -> void:
		_knob_x = x
		_knob.position.x = 4.48 + x

	func _color_track(color: Color) -> void:
		_color = color
		(_track.material as ShaderMaterial).set_shader_parameter(&"colors", [StudioMaterial.rgba(color), StudioMaterial.rgba(color)])

	static func _piece() -> ColorRect:
		var piece := ColorRect.new()
		piece.mouse_filter = Control.MOUSE_FILTER_IGNORE
		piece.material = ShaderMaterial.new()
		(piece.material as ShaderMaterial).shader = preload("res://studio/satin_panel.gdshader")
		return piece

	static func _paint(piece: ColorRect, box: Vector2, radius: float, knob: bool) -> void:
		var palette := Backdrop.palette
		piece.size = box + Vector2.ONE * 24.0
		var parameters: Dictionary[StringName, Variant] = {
			&"box_position": Vector2.ONE * 12.0, &"box_size": box, &"radius": radius,
			&"stop_count": 3 if knob else 2, &"stops": [0.0, 0.6, 1.0] if knob else [0.0, 1.0],
			&"colors": ([palette.knob_top, palette.switch_knob_middle, palette.switch_knob_edge] if knob
				else [palette.switch_track_off, palette.switch_track_off]).map(StudioMaterial.rgba),
			&"centre": Vector2(0.36, 0.3) if knob else Vector2(-1, -1),
			&"shadow_count": 1, &"inset_count": 0 if knob else 1,
			&"shadow_shapes": [Vector4(0, 1.92, 3.84, 0)] if knob else [Vector4(0, 2.56, 5.12, 0)],
			&"shadow_colors": [StudioMaterial.rgba(palette.switch_shadow_knob if knob else palette.switch_shadow_track)],
		}
		for key in parameters:
			(piece.material as ShaderMaterial).set_shader_parameter(key, parameters[key])

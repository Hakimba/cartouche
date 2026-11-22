# SPDX-License-Identifier: GPL-3.0-or-later
class_name ConsoleSwitches
extends Control
## L2 and R2 on each side of the console's logo at the top: each a clear glass pill holding its key, a chevron pointing
## out and the small logo of the console it goes to (L2 ‹ PS2  [N64]  GC › R2), apart from the hint row. They stand
## still whatever the logos' widths: level with the logo's slot, each lined up under the top bar's corner on its side
## (the clock, the battery), each as wide as the widest small logo makes it. They fade in and out with the screen's
## hints; a switch nudges its pill outwards; a finger lifted on one presses it, as the pad would.

## How far a pill goes out and back when its button switches, and in how long.
const _NUDGE_PX := 10.0
const _NUDGE_S := 0.28

## The logo they stand level with.
var logo: LogoView:
	set(view):
		logo = view
		_place.call_deferred()
## The top bar's left and right corners, which they line up under.
var corners: Array[Control] = []

var _shown := false
var _fade: Tween
var _previous := Pill.new(&"l2", &"console_previous", -1)
var _next := Pill.new(&"r2", &"console_next", 1)


## One edge's pill: its key, a chevron pointing out and the logo of the console it goes to, the key outermost.
class Pill:
	extends SatinPanel

	const _CHEVRON := Vector2(6.0, 12.0)
	const _CHEVRON_WIDTH := 2.4
	## The widest small logo's width: each stands in the middle of that room.
	const _LOGO_ROOM := 154.0
	## Clear glass, so the top stays light: a faint fill, a bright rim and its top lit, no shadow under it.
	const _GLASS_FILL: Array[Color] = [Color(1, 1, 1, 0.16), Color(1, 1, 1, 0.06)]
	const _GLASS_RIM := [[Vector4(0.0, 1.28, 0.0, 0.0), Color(1, 1, 1, 0.5), true, false],
		[Vector4(0.0, 0.0, 0.0, 1.0), Color(1, 1, 1, 0.28), true, false]]

	## -1 for the left edge, 1 for the right.
	var way: int
	## Where its place puts it, and how far out a nudge has it.
	var placed_x := 0.0
	var nudged := 0.0:
		set(px):
			nudged = px
			position.x = placed_x + px * way
	var nudge: Tween
	## The finger put down on it, -1 for none.
	var _finger := -1
	var _action: StringName
	var _key := ButtonGlyph.new()
	var _logo := LogoView.new()

	func _init(button: StringName, action: StringName, side: int) -> void:
		_backing.shown = FormPaint.material(_GLASS_FILL, StudioTokens.FROST_RADIUS, _GLASS_RIM)
		way = side
		_action = action
		_key.button = button
		_key.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(_key)
		add_child(_logo)

	## Shows the logo of the console [param folder] it goes to.
	func show_console(folder: String) -> void:
		_logo.show_logo(LogoView.Slot.BETWEEN_MINI, folder)
		queue_sort()

	func _get_minimum_size() -> Vector2:
		var key := ButtonGlyph.key_size(_key.button)
		return Vector2(StudioTokens.HINTS_PADDING_LEFT + key.x + 2.0 * StudioTokens.HINT_GAP + _CHEVRON.x
			+ _LOGO_ROOM + StudioTokens.HINTS_PADDING_RIGHT, StudioTokens.HINTS.size.y)

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN:
			return
		var key := ButtonGlyph.key_size(_key.button)
		var logo := _logo.get_combined_minimum_size()
		var inner := StudioTokens.HINTS_PADDING_LEFT
		fit_child_in_rect(_key, Rect2(inner if way < 0 else size.x - inner - key.x, (size.y - key.y) / 2.0, key.x, key.y))
		var room := StudioTokens.HINTS_PADDING_RIGHT + (_LOGO_ROOM - logo.x) / 2.0
		fit_child_in_rect(_logo, Rect2(size.x - room - logo.x if way < 0 else room, (size.y - logo.y) / 2.0, logo.x,
			logo.y))
		queue_redraw()

	## The chevron between the key and the logo, pointing out of the screen.
	func _draw() -> void:
		var from_key := StudioTokens.HINTS_PADDING_LEFT + ButtonGlyph.key_size(_key.button).x + StudioTokens.HINT_GAP \
			+ _CHEVRON.x / 2.0
		var middle_x := from_key if way < 0 else size.x - from_key
		var tip := Vector2(middle_x + way * _CHEVRON.x / 2.0, size.y / 2.0)
		var back := middle_x - way * _CHEVRON.x / 2.0
		draw_polyline([Vector2(back, tip.y - _CHEVRON.y / 2.0), tip, Vector2(back, tip.y + _CHEVRON.y / 2.0)],
			Backdrop.palette.ink, _CHEVRON_WIDTH, true)

	func _gui_input(event: InputEvent) -> void:
		var touch := event as InputEventScreenTouch
		if touch == null:
			return
		accept_event()
		if touch.pressed:
			_finger = touch.index
			return
		var lifted := touch.index == _finger and not touch.canceled and Rect2(Vector2.ZERO, size).has_point(touch.position)
		_finger = -1
		if not lifted:
			return
		for down: bool in [true, false]:
			var press := InputEventAction.new()
			press.action = _action
			press.pressed = down
			Input.parse_input_event(press)
			if down:
				await get_tree().process_frame


func _ready() -> void:
	for side: Pill in [_previous, _next]:
		add_child(side)
		side.mouse_filter = MOUSE_FILTER_STOP
		side.minimum_size_changed.connect(_place)
	get_viewport().size_changed.connect(_place, CONNECT_DEFERRED)
	_place()


## Fades them in when [param on], out otherwise.
func show_them(on: bool) -> void:
	if on == _shown:
		return
	_shown = on
	# Hidden, they may have been left opaque by a toss: they fade in from nothing.
	if on and not visible:
		modulate.a = 0.0
	show()
	_fade = Motion.restart(self, _fade)
	_fade.tween_property(self, ^"modulate:a", 1.0 if on else 0.0, StudioTokens.TR_GAMES_HINTS_S)
	if not on:
		_fade.tween_callback(hide)


## Whole at once, when they are fading in: what reads their opacity next gives it back as it found it.
func arrive() -> void:
	if _shown and _fade and _fade.is_running():
		_fade.custom_step(StudioTokens.TR_GAMES_HINTS_S)


## Each pill names the console it goes to: [param before]'s and [param after]'s folders.
func show_consoles(before: String, after: String) -> void:
	_previous.show_console(before)
	_next.show_console(after)


## The pill of [param way] (-1 or 1) goes out and back: its button switched.
func nudge(way: int) -> void:
	var side := _next if way > 0 else _previous
	side.nudge = Motion.restart(side, side.nudge).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	side.nudge.tween_property(side, ^"nudged", _NUDGE_PX, _NUDGE_S / 3.0)
	side.nudge.tween_property(side, ^"nudged", 0.0, _NUDGE_S * 2.0 / 3.0).set_ease(Tween.EASE_IN_OUT)


func _place() -> void:
	if not is_node_ready() or not logo or corners.size() < 2:
		return
	var slot := logo.get_global_rect()
	for side: Pill in [_previous, _next]:
		side.size = side.get_combined_minimum_size()
		var x := corners[0].global_position.x if side.way < 0 else corners[1].get_global_rect().end.x - side.size.x
		side.global_position = Vector2(x, slot.get_center().y - side.size.y / 2.0)
		side.placed_x = side.position.x
		side.nudged = side.nudged

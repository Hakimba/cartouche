# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShellSwatches
extends Control
## The colours a cartridge's shell can be painted, one row of swatches under the staged cartridge, the colour in focus
## named below it and the one the cartridge has marked. ← → go through them (held, on the D-pad, a key or the stick, they
## repeat faster and faster, as on the shelves), and each colour in
## focus shows at once on the cartridge ([signal looked]); X paints it with metallic flake or plain again
## ([method toggle_flake]); A keeps it ([signal kept]). B, which the properties take, puts back the one it had. By
## touch, a swatch tapped takes the focus, and tapped again is kept.
##
## The last swatch is a colour of the user's own: A on it mixes it instead ([member picking]), on three bars, red,
## green and blue. ↑ ↓ go from bar to bar, ← → move its value (held, faster and faster, in larger steps), each step
## shown on the cartridge; A keeps
## the colour, and B ([method stop_picking]) goes back to the swatches with it on the last one. By touch, a bar is
## tapped or dragged along, and the colour tapped keeps it.

## The cartridge is shown as [param finish], for a look.
signal looked(finish: ShellFinish)
## [param finish] is kept.
signal kept(finish: ShellFinish)

const _STEP := 84.0
const _DOT := 28.0
const _NAME_Y := 62.0
const _NAME_PX := 26.88
const _CARD := Vector2(76.0, 76.0)
const _BADGE := 9.0
## The mixer: each bar's length and thickness, the rows' spacing and first centre, the room left of the bars for the
## colour's swatch and right of them for the value, and the size of the type.
const _BAR := Vector2(520.0, 18.0)
const _ROW := 40.0
const _FIRST_ROW := 18.0
const _MIX_DOT := 34.0
const _LEFT := 130.0
const _RIGHT := 110.0
const _MIX_PX := 24.0
## The directions read, for a press and for a hold.
const _MOVES: Array[StringName] = [&"ui_left", &"ui_right", &"ui_up", &"ui_down"]
## How far a value moves at each step of ← → held: one at a time at first, then, after this many steps, two, then
## five, so a bar is crossed in a few seconds.
const _NUDGE_TWO_AFTER := 12
const _NUDGE_FIVE_AFTER := 30
const _LETTERS: PackedStringArray = ["R", "G", "B"]
## Where the sparkles of a swatch with flake stand, as fractions of its radius, and how bright each is.
const _SPARKLES: Array[Vector3] = [Vector3(-0.42, -0.30, 1.0), Vector3(0.28, -0.48, 0.7), Vector3(0.50, 0.10, 0.9),
	Vector3(-0.10, 0.42, 0.6), Vector3(0.12, -0.05, 0.8), Vector3(-0.55, 0.18, 0.5), Vector3(0.30, 0.52, 0.7),
	Vector3(-0.25, -0.62, 0.5)]

## The colour in focus, as an index of [method ShellFinish.ids], and whether the colours are shown with flake.
var focused := 0
var flake := false
## The finish the cartridge had as the colours opened.
var had := ShellFinish.new()
## Whether the custom colour is being mixed, and on which bar: 0 red, 1 green, 2 blue.
var picking := false
var channel := 0
## The custom colour, as the last swatch shows it and the mixer has it.
var mixed := ShellFinish.MIXED
var _ids: Array[StringName] = ShellFinish.ids()
## The directions held, along the row or a bar and across the bars, the one repeating, and its repeat.
var _along := HeldDirection.new({&"ui_left": -1, &"ui_right": 1})
var _across := HeldDirection.new({&"ui_up": -1, &"ui_down": 1})
var _held := Vector2i.ZERO
var _repeat := CarouselLayout.Repeat.new()
var _gel := StudioTokens.NEUTRAL
var _card: SatinPanel.Backing


func _init() -> void:
	focus_mode = FOCUS_ALL
	mouse_filter = MOUSE_FILTER_STOP
	for side: StringName in [&"focus_neighbor_left", &"focus_neighbor_right", &"focus_neighbor_top",
			&"focus_neighbor_bottom"]:
		set(side, ^".")


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_FOCUS_ENTER, NOTIFICATION_RESIZED, NOTIFICATION_TRANSLATION_CHANGED:
			queue_redraw()
		NOTIFICATION_FOCUS_EXIT:
			_let_go()
			queue_redraw()


## Opens on the finish the cartridge has, [param current]; the focus card tinted [param gel].
func open(current: ShellFinish, gel: Color) -> void:
	had = current
	focused = maxi(_ids.find(current.colour), 0)
	mixed = current.rgb
	picking = false
	channel = 0
	_let_go()
	# The original takes no flake: a cartridge in it opens on plain colours.
	flake = current.flake
	_gel = gel
	if _card:
		_card.tint = gel
	queue_redraw()


## The finish in focus.
func chosen() -> ShellFinish:
	return ShellFinish.new(_ids[focused], flake, mixed)


## Back from the mixer to the swatches, the colour mixed on the last.
func stop_picking() -> void:
	if not picking:
		return
	picking = false
	_let_go()
	Diagnostics.trace("properties", "custom colour mixed: #%s" % mixed.to_html(false))
	queue_redraw()


## Paints the colours with metallic flake, or plain again; the cartridge shows it at once.
func toggle_flake() -> void:
	flake = not flake
	Sounds.play(SoundEffects.Cue.SELECT)
	Diagnostics.trace("properties", "metallic flake %s" % ("on" if flake else "off"))
	looked.emit(chosen())
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	# Every move is read, held or let go, so that no release is missed; a key's own repeats are not needed.
	for action in _MOVES:
		if event.is_action(action):
			accept_event()
			if not event.is_echo():
				_follow(event)
			return
	if picking:
		_mixer_input(event)
		return
	if event.is_action_pressed(&"ui_accept") and not event.is_echo():
		accept_event()
		_keep()
		return
	var tap := event as InputEventMouseButton
	if tap and tap.pressed and tap.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		var at := _index_at(tap.position)
		if at == focused:
			_keep()
		elif at >= 0:
			_go(at, false)


func _process(delta: float) -> void:
	if _held != Vector2i.ZERO and _repeat.due(delta):
		_step(_held, true)


## A direction pressed or let go by [param event]: a press steps at once, then again and again while it is held.
func _follow(event: InputEvent) -> void:
	for held: HeldDirection in [_along, _across]:
		if held.update(event):
			var way := (Vector2i.RIGHT if held == _along else Vector2i.DOWN) * held.direction
			if held.held:
				_held = way
				_repeat.start()
				_step(way, false)
			elif _held == way:
				_held = Vector2i.ZERO


func _let_go() -> void:
	_along.let_go()
	_across.let_go()
	_held = Vector2i.ZERO


## One step [param way], [param held] when it repeats: along the row, or in the mixer along a bar or across the bars.
func _step(way: Vector2i, held: bool) -> void:
	if not picking:
		if way.x != 0:
			_go(focused + way.x, held)
		return
	if way.x != 0:
		var by := 1
		if held and _repeat.steps > _NUDGE_FIVE_AFTER:
			by = 5
		elif held and _repeat.steps > _NUDGE_TWO_AFTER:
			by = 2
		_nudge(way.x * by)
		return
	var to := clampi(channel + way.y, 0, 2)
	if to != channel:
		channel = to
		Sounds.play(SoundEffects.Cue.MODEL)
		queue_redraw()


## The focus to colour [param index]: round from either end on a press, stopping there while held.
func _go(index: int, held: bool) -> void:
	var to := clampi(index, 0, _ids.size() - 1) if held else posmod(index, _ids.size())
	if to == focused:
		return
	focused = to
	Sounds.play(SoundEffects.Cue.MODEL)
	looked.emit(chosen())
	queue_redraw()


func _keep() -> void:
	if _ids[focused] == ShellFinish.CUSTOM and not picking:
		Sounds.play(SoundEffects.Cue.OPEN)
		picking = true
		_let_go()
		Diagnostics.trace("properties", "mixing a custom colour")
		queue_redraw()
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	kept.emit(chosen())


func _mixer_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_accept") and not event.is_echo():
		accept_event()
		_keep()
		return
	var tap := event as InputEventMouseButton
	if tap and tap.pressed and tap.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if _mix_centre().distance_to(tap.position) <= _MIX_DOT + 8.0:
			_keep()
			return
		for row in 3:
			if absf(tap.position.y - _bar_y(row)) <= _ROW / 2.0:
				channel = row
				_set_at(tap.position.x)
				return
	var drag := event as InputEventMouseMotion
	if drag and drag.button_mask & MOUSE_BUTTON_MASK_LEFT:
		accept_event()
		_set_at(drag.position.x)


## The value of the bar in focus moved by [param by] 255ths, held at either end.
func _nudge(by: int) -> void:
	var values := _values()
	var to := clampi(values[channel] + by, 0, 255)
	if to == values[channel]:
		return
	values[channel] = to
	_mix(values)


## The value of the bar in focus set where [param x] falls along it.
func _set_at(x: float) -> void:
	var values := _values()
	values[channel] = roundi(clampf((x - _bar_left()) / _BAR.x, 0.0, 1.0) * 255.0)
	_mix(values)


func _values() -> Array[int]:
	return [mixed.r8, mixed.g8, mixed.b8]


func _mix(values: Array[int]) -> void:
	var to := Color8(values[0], values[1], values[2])
	if to == mixed:
		return
	mixed = to
	Sounds.play(SoundEffects.Cue.MODEL)
	looked.emit(chosen())
	queue_redraw()


func _draw() -> void:
	if picking:
		_draw_mixer()
		return
	var shown := chosen()
	if has_focus():
		if not _card:
			_card = SatinPanel.Backing.new(self, StudioTokens.Look.FOCUS)
			_card.tint = _gel
		_card.place(Rect2(_centre(focused) - _CARD / 2.0, _CARD), StudioTokens.FOCUS_RADIUS)
	elif _card:
		_card.clear()
	for i in _ids.size():
		var finish := ShellFinish.new(_ids[i], flake, mixed)
		var radius := _DOT * (1.0 if i == focused else 0.82)
		if _ids[i] == ShellFinish.CUSTOM:
			_draw_wheel(_centre(i), radius + 5.0)
		draw_swatch(self, _centre(i), radius, finish)
		if _ids[i] == had.colour:
			var badge := _centre(i) + Vector2(_DOT * 0.78, -_DOT * 0.78)
			draw_circle(badge, _BADGE, Backdrop.palette.gel(_gel))
			var k := _BADGE / 14.0
			var tick := badge - Vector2(_BADGE * 0.5, 0.0)
			draw_polyline(PackedVector2Array([tick, tick + Vector2(5.0, 5.0) * k, tick + Vector2(14.0, -6.0) * k]),
				Color.WHITE, 2.0, true)
	var named := StudioText.new(shown.described(), StudioTokens.Face.JAKARTA_800, _NAME_PX)
	named.fit(size.x)
	named.draw(self, Vector2(clampf(_centre(focused).x - named.width / 2.0, 0.0, size.x - named.width),
		_centre(focused).y + _NAME_Y - named.height / 2.0), Backdrop.palette.ink)


## The mixer: the colour's swatch, then the red, green and blue bars, the one in focus on its card, each with its
## letter, its range from none to full, a knob at its value and the value as a number.
func _draw_mixer() -> void:
	var shown := chosen()
	var left := _bar_left()
	if has_focus():
		if not _card:
			_card = SatinPanel.Backing.new(self, StudioTokens.Look.FOCUS)
			_card.tint = _gel
		var row := Rect2(left - 54.0, _bar_y(channel) - _ROW / 2.0 + 2.0, _BAR.x + 54.0 + _RIGHT, _ROW - 4.0)
		_card.place(row, StudioTokens.FOCUS_RADIUS)
	elif _card:
		_card.clear()
	draw_swatch(self, _mix_centre(), _MIX_DOT, shown)
	var values := _values()
	for row in 3:
		var y := _bar_y(row)
		var ink := Backdrop.palette.ink if row == channel else Backdrop.palette.mute
		var letter := StudioText.new(_LETTERS[row], StudioTokens.Face.JAKARTA_800, _MIX_PX)
		letter.draw(self, Vector2(left - 30.0 - letter.width / 2.0, y - letter.height / 2.0), ink)
		var none := mixed
		var full := mixed
		match row:
			0:
				none.r = 0.0
				full.r = 1.0
			1:
				none.g = 0.0
				full.g = 1.0
			_:
				none.b = 0.0
				full.b = 1.0
		var half := _BAR.y / 2.0
		draw_polygon(PackedVector2Array([Vector2(left, y - half), Vector2(left + _BAR.x, y - half),
			Vector2(left + _BAR.x, y + half), Vector2(left, y + half)]),
			PackedColorArray([none, full, full, none]))
		draw_circle(Vector2(left, y), half, none)
		draw_circle(Vector2(left + _BAR.x, y), half, full)
		var knob := Vector2(left + _BAR.x * values[row] / 255.0, y)
		draw_circle(knob, half + 5.0, Color(0.0, 0.0, 0.0, 0.35))
		draw_circle(knob, half + 3.5, Color.WHITE)
		draw_circle(knob, half - 0.5, mixed)
		var number := StudioText.new(str(values[row]), StudioTokens.Face.JAKARTA_800, _MIX_PX, 0.0, true)
		number.draw(self, Vector2(left + _BAR.x + 24.0, y - number.height / 2.0), ink)


## Where the mixer's bars start: the swatch, bars and values centred in the control.
func _bar_left() -> float:
	return (size.x - (_LEFT + _BAR.x + _RIGHT)) / 2.0 + _LEFT


func _bar_y(row: int) -> float:
	return _FIRST_ROW + row * _ROW


func _mix_centre() -> Vector2:
	return Vector2(_bar_left() - _LEFT + _MIX_DOT, _bar_y(1))


## Where swatch [param index] stands: the row centred in the control, its dots on one line near the top.
func _centre(index: int) -> Vector2:
	var row := _STEP * (_ids.size() - 1)
	return Vector2((size.x - row) / 2.0 + index * _STEP, _CARD.y / 2.0 + 6.0)


## The swatch under [param at], -1 for none.
func _index_at(at: Vector2) -> int:
	for i in _ids.size():
		if absf(at.x - _centre(i).x) <= _STEP / 2.0 and absf(at.y - _centre(i).y) <= _CARD.y / 2.0:
			return i
	return -1


## A ring of every hue round the custom colour's swatch, of outer [param radius] round [param centre]: the colour that
## can be any.
func _draw_wheel(centre: Vector2, radius: float) -> void:
	const PARTS := 36
	for part in PARTS:
		var from := TAU * part / PARTS
		var to := TAU * (part + 1) / PARTS
		draw_arc(centre, radius - 2.5, from, to + 0.02, 3, Color.from_hsv(float(part) / PARTS, 0.85, 0.95), 5.0, true)


## Draws [param finish]'s swatch on [param canvas], a disc of [param radius] round [param centre]: the paint, lit from
## above, and sparkles when it has flake.
static func draw_swatch(canvas: CanvasItem, centre: Vector2, radius: float, finish: ShellFinish) -> void:
	var paint := finish.paint()
	canvas.draw_circle(centre, radius + 1.5, Color(0.0, 0.0, 0.0, 0.35))
	canvas.draw_circle(centre, radius, paint.darkened(0.18))
	canvas.draw_circle(centre - Vector2(0.0, radius * 0.12), radius * 0.86, paint)
	canvas.draw_circle(centre - Vector2(radius * 0.28, radius * 0.36), radius * 0.3, paint.lightened(0.28))
	if finish.flake:
		for sparkle in _SPARKLES:
			var at := centre + Vector2(sparkle.x, sparkle.y) * radius
			var glint := Color(1.0, 1.0, 1.0, 0.85 * sparkle.z)
			canvas.draw_circle(at, maxf(1.2, radius * 0.07), glint)
			canvas.draw_line(at - Vector2(radius * 0.13, 0.0), at + Vector2(radius * 0.13, 0.0), Color(glint, glint.a * 0.6),
				1.0, true)
			canvas.draw_line(at - Vector2(0.0, radius * 0.13), at + Vector2(0.0, radius * 0.13), Color(glint, glint.a * 0.6),
				1.0, true)

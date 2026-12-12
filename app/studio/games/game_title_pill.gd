# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameTitlePill
extends Control
## The games title keeps fractional tracking, one-line ellipsis and the ribbon's highlighted matches.

const MAX_WIDTH := 1152.0
const RADIUS := 38.4
const KEY := 38.4
const GAP := 11.52
const LEFT := 8.96
const RIGHT := 25.6
const VERTICAL := 7.68
## A mark before the title ([method show_mark]): its square, how far in, and the faint bar between it and the title.
const MARK := 28.0
const MARK_LEFT := 17.92
const BAR_WIDTH := 2.0
const BAR_ALPHA := 0.25
const BAR_INSET := 6.0

## Whether it shows A before the title, A launching the game; a box's title has none, its line saying what A does.
@export var keyed := true
## How far below its top it stands, in pixels: the shelf of boxes and the games move it as they climb ([ShelfClimb]).
var drop := 0.0:
	set(value):
		drop = value
		position.y = _top + drop
var _panel := SatinPanel.Backing.new(self, StudioTokens.Look.SATIN)
var _key := SatinPanel.Backing.new(self, StudioTokens.Look.KEY)
var _line := StudioText.new("", StudioTokens.Face.JAKARTA_800, 29.44, -0.01)
var _text := ""
var _found: Array[Vector2i] = []
## Draws the mark before the title, as (canvas, square); none when not valid.
var _mark := Callable()
var _marks: Array[Vector2] = []
var _bold: Array[StudioText] = []
var _text_x := 0.0:
	set(value):
		_text_x = value
		queue_redraw()
var _text_alpha := 1.0:
	set(value):
		_text_alpha = value
		queue_redraw()
var _text_move: Tween
var _move: Tween
var _wanted_top := -1.0
## Its top as [method move_top] glides it there, before [member drop].
var _top := 0.0:
	set(value):
		_top = value
		position.y = _top + drop


# Centred in its parent, which can change: on a dual-screen device the games' title goes to the lower screen.
func _enter_tree() -> void:
	get_parent_control().resized.connect(_centre)
	# Once its children are in the tree too.
	if is_node_ready():
		_centre.call_deferred()


func _exit_tree() -> void:
	get_parent_control().resized.disconnect(_centre)


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	add_to_group(ButtonGlyph.GROUP)


func _draw() -> void:
	_panel.place(Rect2(Vector2.ZERO, size), RADIUS)
	if keyed:
		ButtonGlyph.draw_key(self, _key, Rect2(Vector2(LEFT, (size.y - KEY) / 2.0), Vector2.ONE * KEY), &"a")
	elif _mark.is_valid():
		_mark.call(self, Rect2(Vector2(MARK_LEFT, (size.y - MARK) / 2.0), Vector2.ONE * MARK))
		var bar := MARK_LEFT + MARK + GAP + BAR_WIDTH / 2.0
		draw_line(Vector2(bar, VERTICAL + BAR_INSET), Vector2(bar, size.y - VERTICAL - BAR_INSET),
			Color(Backdrop.palette.ink, BAR_ALPHA), BAR_WIDTH, true)
	var at := Vector2(_text_left() + _text_x, VERTICAL)
	var ink := Color(Backdrop.palette.ink, _text_alpha)
	_line.draw(self, at, ink)
	for i in _marks.size():
		var mark := _marks[i]
		var end := minf(mark.y, _line.width)
		if end > mark.x:
			var y := roundf(at.y + _line.baseline) + 5.0
			draw_line(Vector2(at.x + mark.x, y), Vector2(at.x + end, y), ink, 3.0, true)
			if mark.y <= _line.width:
				_bold[i].draw(self, at + Vector2(mark.x + 0.8, 0.0), ink)


func show_title(text: String, marks: Array[Vector2i], direction := 0) -> void:
	_text = text
	_found = marks
	_line = StudioText.new(text, StudioTokens.Face.JAKARTA_800, 29.44, -0.01)
	_line.fit(MAX_WIDTH - _text_left() - RIGHT)
	size = Vector2(_text_left() + _line.width + RIGHT, maxf(KEY, _line.height) + 2.0 * VERTICAL)
	_marks.clear()
	_bold.clear()
	for mark in marks:
		var prefix := StudioText.new(text.left(mark.x), StudioTokens.Face.JAKARTA_800, 29.44, -0.01)
		var end := StudioText.new(text.left(mark.x + mark.y), StudioTokens.Face.JAKARTA_800, 29.44, -0.01)
		_marks.append(Vector2(prefix.width, end.width))
		_bold.append(StudioText.new(text.substr(mark.x, mark.y), StudioTokens.Face.JAKARTA_800, 29.44, -0.01))
	_centre()
	if _text_move:
		_text_move.kill()
	_text_x = direction * 10.24
	_text_alpha = 0.0 if direction != 0 else 1.0
	_text_move = create_tween().set_parallel()
	_text_move.tween_property(self, ^"_text_x", 0.0, 0.2).set_custom_interpolator(Motion.curve(Motion.Easing.EASE_OUT))
	_text_move.tween_property(self, ^"_text_alpha", 1.0, 0.2).set_custom_interpolator(Motion.curve(Motion.Easing.EASE_OUT))
	queue_redraw()


## Shows what [param drawer] draws, called with (canvas, square), before the title of a pill without its key, split
## from it by a faint bar; nothing there when [param drawer] is not valid.
func show_mark(drawer: Callable) -> void:
	var room := drawer.is_valid() != _mark.is_valid()
	_mark = drawer
	if room:
		show_title(_text, _found)
	queue_redraw()


func move_top(top: float) -> void:
	if top == _wanted_top:
		return
	if _move:
		_move.kill()
	if _wanted_top < 0.0:
		_top = top
	else:
		_move = create_tween()
		_move.tween_property(self, ^"_top", top, 0.3).set_custom_interpolator(Motion.curve(Motion.Easing.GLIDE))
	_wanted_top = top


## Where the title starts: after A, after the mark and its bar, or as far in as it ends.
func _text_left() -> float:
	if keyed:
		return LEFT + KEY + GAP
	return MARK_LEFT + MARK + 2.0 * GAP + BAR_WIDTH if _mark.is_valid() else RIGHT


func _centre() -> void:
	# Called late after a move, it may have left the tree again.
	if not is_inside_tree():
		return
	position.x = (get_parent_control().size.x - size.x) / 2.0

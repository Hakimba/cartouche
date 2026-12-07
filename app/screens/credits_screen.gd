# SPDX-License-Identifier: GPL-3.0-or-later
class_name CreditsScreen
extends Page
## Who made what Cartouche uses ([constant FILE]): each group's heading, then one line per item, "item — author —
## licence", on a card that shows whole lines only. Up and down, or a finger dragged, scroll it a line; an arrow above
## or below says lines are hidden that way. B goes back; it answers nothing.

## The credits, by group: a title and its lines, each a [code]what[/code], [code]by[/code] and [code]license[/code],
## and for a 3D model the [code]file[/code] of its licence beside it.
const FILE := "res://data/credits.json"
const _PAD := 28.0
const _TEXT_X := 48.0
const _HEADING_PX := 30.08
const _HEADING_HEIGHT := 52.0
const _ITEM_PX := 23.04
const _ITEM_HEIGHT := 44.0
const _GROUP_GAP := 24.0

## The lines top to bottom, each a [Line].
var _lines: Array[Line] = []
## The line on the card's first row.
var _first := 0
## How far a finger dragged since the list last scrolled, in px.
var _dragged := 0.0
var _way := HeldDirection.new({&"ui_up": -1, &"ui_down": 1})
var _card: SatinPanel.Backing

@onready var _list: Control = %List


func _ready() -> void:
	_card = SatinPanel.Backing.new(_list, StudioTokens.Look.SATIN)
	_card.place(Rect2(Vector2.ZERO, _list.size), 28.16)
	_list.draw.connect(_draw_list)
	var y := 0.0
	var groups: Array = JSON.parse_string(FileAccess.get_file_as_string(FILE))["groups"]
	for group: Dictionary in groups:
		if not _lines.is_empty():
			y += _GROUP_GAP
		_lines.append(Line.new(PackedStringArray([group["title"]]), y))
		y = _lines[-1].bottom()
		for item: Dictionary in group["lines"]:
			_lines.append(Line.new(PackedStringArray([item["what"], item["by"], item["license"]]), y))
			y = _lines[-1].bottom()


func _input(event: InputEvent) -> void:
	# Read hidden too, so that a release is never missed.
	var pushed := _way.update(event) and _way.held
	if not is_visible_in_tree() or holds_presses():
		return
	var touch := event as InputEventScreenTouch
	if touch and touch.pressed:
		_dragged = 0.0
	var drag := event as InputEventScreenDrag
	if drag:
		_dragged += drag.relative.y
		# A finger going up brings the lines below.
		while absf(_dragged) >= _ITEM_HEIGHT:
			var way := 1 if _dragged < 0.0 else -1
			_dragged += way * _ITEM_HEIGHT
			_scroll(way)
	elif event.is_action_pressed(&"ui_up", true) or event.is_action_pressed(&"ui_down", true):
		get_viewport().set_input_as_handled()
		# A key held repeats its line.
		if pushed or event.is_echo():
			_scroll(_way.direction)


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		done.emit(null)


func _open(_request: Variant) -> void:
	_first = 0
	_dragged = 0.0
	_way.read_again()
	_list.grab_focus()
	_list.queue_redraw()


## The list a line [param way] (-1 up, 1 down), unless it is at that end.
func _scroll(way: int) -> void:
	var first := clampi(_first + way, 0, _last_first())
	if first == _first:
		return
	_first = first
	Sounds.play(SoundEffects.Cue.MOVE)
	Diagnostics.trace("credits", "line %d on top" % _first)
	_list.queue_redraw()


## The room the lines have on the card.
func _view() -> float:
	return _list.size.y - 2.0 * _PAD


## How many lines, from [member _first] down, fit whole on the card.
func _shown() -> int:
	var top := _lines[_first].y
	var count := 0
	while _first + count < _lines.size() and _lines[_first + count].bottom() - top <= _view():
		count += 1
	return count


## The last line that can be on the first row: from it on, every line left fits.
func _last_first() -> int:
	var end := _lines[-1].bottom()
	for i in _lines.size():
		if end - _lines[i].y <= _view():
			return i
	return 0


func _draw_list() -> void:
	var top := _lines[_first].y
	var shown := _shown()
	for line: Line in _lines.slice(_first, _first + shown):
		var y := _PAD + line.y - top
		if line.parts.size() == 1:
			var heading := StudioText.new(tr(line.parts[0]), StudioTokens.Face.JAKARTA_800, _HEADING_PX)
			heading.draw(_list, Vector2(_TEXT_X, y + (line.height - heading.height) / 2.0), Backdrop.palette.ink)
			continue
		var what := tr(line.parts[0])
		var rest := ""
		for part in line.parts.slice(1):
			rest += " — " + tr(part)
		# A line wider than the card is set smaller, never cut.
		var px := _ITEM_PX
		var width := StudioText.new(what, StudioTokens.Face.JAKARTA_700, px).width \
			+ StudioText.new(rest, StudioTokens.Face.JAKARTA_500, px).width
		var room := _list.size.x - 2.0 * _TEXT_X
		if width > room:
			px *= room / width
		var name_line := StudioText.new(what, StudioTokens.Face.JAKARTA_700, px)
		var at := Vector2(_TEXT_X, y + (line.height - name_line.height) / 2.0)
		name_line.draw(_list, at, Backdrop.palette.ink)
		StudioText.new(rest, StudioTokens.Face.JAKARTA_500, px).draw(_list, at + Vector2(name_line.width, 0.0),
			Backdrop.palette.mute)
	var middle := _list.size.x / 2.0
	if _first > 0:
		FormPaint.chevron(_list, Vector2(middle, _PAD / 2.0 - 4.0), Vector2(0.0, 7.68), Vector2(11.52, 0.0),
			Backdrop.palette.mute, 3.584, false)
	if _first + shown < _lines.size():
		FormPaint.chevron(_list, Vector2(middle, _list.size.y - _PAD / 2.0 + 4.0), Vector2(0.0, -7.68),
			Vector2(11.52, 0.0), Backdrop.palette.mute, 3.584, false)


## One line of the list, from [param top]: a heading's title alone, or an item's name, author and licence.
class Line:
	extends RefCounted

	var parts: PackedStringArray
	var y: float
	var height: float

	func _init(texts: PackedStringArray, top: float) -> void:
		parts = texts
		y = top
		height = _HEADING_HEIGHT if texts.size() == 1 else _ITEM_HEIGHT

	func bottom() -> float:
		return y + height

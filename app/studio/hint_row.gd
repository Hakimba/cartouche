# SPDX-License-Identifier: GPL-3.0-or-later
class_name HintRow
extends SatinPanel
## The one hint row of every screen: its [ButtonHint] children on a frost pill at a fixed place,
## bottom left, a thin line between each two, growing to the right only (the bottom right stays free).
## Hints are laid at their exact x (a BoxContainer would round each to a whole pixel). Every row is the bottom band,
## which gives way to a notice passing over it ([ServerNotice]).

## Every hint row.
const GROUP := &"hint_rows"

## How far right of its place it stands: room for another row before it.
var shift := 0.0:
	set(value):
		shift = value
		if is_inside_tree():
			_pin()
## How opaque it is under what its owners make it, from 1 (whole) to 0 (a notice in its place); faded, its hints take
## no finger.
var room := 1.0:
	set(value):
		if value == room:
			return
		room = value
		self_modulate.a = value
		_backing.fade(value)
		for hint in get_children():
			if hint is ButtonHint:
				(hint as ButtonHint).give_way(value)


func _init() -> void:
	look = StudioTokens.Look.FROST
	mouse_filter = MOUSE_FILTER_IGNORE


# The screen it is on, which can change: on a dual-screen device some rows go to the lower one.
func _enter_tree() -> void:
	get_viewport().size_changed.connect(_pin)
	# Once its children are in the tree too.
	if is_node_ready():
		_pin.call_deferred()


func _exit_tree() -> void:
	get_viewport().size_changed.disconnect(_pin)


func _ready() -> void:
	add_to_group(GROUP)
	set_notify_transform(true)
	_pin()
	_fit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_pin()


## Its fixed place on the screen, at its bottom left, wherever the screen's own parts start and wherever they move.
func _pin() -> void:
	# Called late after a move, it may have left the tree again.
	if not is_inside_tree():
		return
	var place := ScreenLayout.at(get_viewport()).bottom(StudioTokens.HINTS.position + Vector2(shift, 0.0), ScreenLayout.Side.LEFT)
	if global_position != place:
		global_position = place


func _lay_out() -> void:
	_fit()
	var x := StudioTokens.HINTS_PADDING_LEFT
	for hint in _shown():
		var width := hint.get_combined_minimum_size().x
		fit_child_in_rect(hint, Rect2(x, 0.0, width, size.y))
		x += width + 2.0 * StudioTokens.HINTS_GAP + StudioTokens.HINT_SEPARATOR.x
	queue_redraw()


func _get_minimum_size() -> Vector2:
	var hints := _shown()
	var width := StudioTokens.HINTS_PADDING_LEFT + StudioTokens.HINTS_PADDING_RIGHT \
		+ maxf(0.0, hints.size() - 1.0) * (2.0 * StudioTokens.HINTS_GAP + StudioTokens.HINT_SEPARATOR.x)
	for hint in hints:
		width += hint.get_combined_minimum_size().x
	return Vector2(width, StudioTokens.HINTS.size.y)


func _draw() -> void:
	for line in separators():
		draw_rect(line, Backdrop.palette.line)


## The thin lines between each two hints shown, in the row.
func separators() -> Array[Rect2]:
	var hints := _shown()
	var lines: Array[Rect2] = []
	var line := StudioTokens.HINT_SEPARATOR
	for i in hints.size() - 1:
		var x := hints[i].position.x + hints[i].size.x + StudioTokens.HINTS_GAP
		lines.append(Rect2(x, (size.y - line.y) / 2.0, line.x, line.y))
	return lines


## The row as wide as its hints, never wider: hiding one shrinks it.
func _fit() -> void:
	var fitted := _get_minimum_size()
	if size != fitted:
		size = fitted

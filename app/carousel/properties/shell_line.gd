# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShellLine
extends Button
## A cartridge's colour on its properties, under its name: a swatch of the paint, sparkling when it has metallic flake,
## then the colour's name. A opens the colours ([ShellSwatches]). The line draws its own text; the button's
## [member text] holds it, for the tests and the screen readers.

const _PX := 30.72
const _PAD := Vector2(26.0, 9.0)
const _DOT := 15.0
const _GAP := 14.0

var finish := ShellFinish.new()
var _line: StudioText
var _gel := StudioTokens.NEUTRAL
var _backing: SatinPanel.Backing


func _init() -> void:
	auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	focus_neighbor_left = ^"."
	focus_neighbor_right = ^"."
	focus_neighbor_bottom = ^"."
	for state: StringName in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		add_theme_stylebox_override(state, StyleBoxEmpty.new())
	for state: StringName in [&"font_color", &"font_focus_color", &"font_hover_color", &"font_pressed_color"]:
		add_theme_color_override(state, Color.TRANSPARENT)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
			queue_redraw()
		NOTIFICATION_TRANSLATION_CHANGED:
			show_finish(finish, _gel)


## Shows [param shown], its focus tinted [param gel].
func show_finish(shown: ShellFinish, gel: Color) -> void:
	finish = shown
	_gel = gel
	text = shown.described()
	_line = StudioText.new(text, StudioTokens.Face.JAKARTA_700, _PX)
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	size = Vector2(2.0 * _PAD.x + 2.0 * _DOT + _GAP + _line.width, maxf(_line.height, 2.0 * _DOT) + 2.0 * _PAD.y)
	if _backing:
		_backing.tint = gel
	queue_redraw()


func _draw() -> void:
	if has_focus():
		if not _backing:
			_backing = SatinPanel.Backing.new(self, StudioTokens.Look.FOCUS)
			_backing.tint = _gel
		_backing.place(Rect2(Vector2.ZERO, size), StudioTokens.FOCUS_RADIUS)
	elif _backing:
		_backing.clear()
	if not _line:
		return
	var centre := Vector2(_PAD.x + _DOT, size.y / 2.0)
	ShellSwatches.draw_swatch(self, centre, _DOT, finish)
	_line.draw(self, Vector2(centre.x + _DOT + _GAP, (size.y - _line.height) / 2.0),
		Backdrop.palette.ink if has_focus() else Backdrop.palette.mute)

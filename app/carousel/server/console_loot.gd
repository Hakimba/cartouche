# SPDX-License-Identifier: GPL-3.0-or-later
class_name ConsoleLoot
extends Node
## A console added from the server's consoles drops onto the ring like loot: its model pops out where the ring will
## show it (it grows past its size, then settles), glowing in its colour behind it, the server's tiles fading away;
## then the camera goes down with it, the ring's name and rail coming up round it ([signal going_down]).
## At its end nothing of it is drawn.

## The ring comes up round the console now, over [constant DOWN_S].
signal going_down

const POP_S := 0.42
const PEAK := 1.3
const GLOW_S := 0.6
const DOWN_S := 0.8
const _SETTLE_S := 0.25
const _GLOW_ALPHA := 0.85
## The glow's side, in px; it fades from the gel at its middle to nothing at its edge.
const _GLOW_PX := 520.0

var consoles: ConsoleRow
## What fades as the console pops: the server's page.
var page: CanvasItem
## The glow behind the console, drawn under the 3D.
var glow := TextureRect.new()

var _motion: Tween
var _down := false


func _init() -> void:
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.size = Vector2.ONE * _GLOW_PX
	glow.hide()


## Pops the selected console at [param at] (px of the screen) glowing in [param gel], then the camera goes down with it.
func play(gel: Color, at: Vector2) -> void:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color(gel, 0.8), Color(gel, 0.0)])
	var picture := GradientTexture2D.new()
	picture.gradient = gradient
	picture.fill = GradientTexture2D.FILL_RADIAL
	picture.fill_from = Vector2(0.5, 0.5)
	picture.fill_to = Vector2(0.5, 0.0)
	glow.texture = picture
	glow.position = at - glow.size / 2.0
	glow.show()
	_down = false
	_motion = Motion.restart(self, _motion)
	_motion.tween_method(_frame, 0.0, POP_S + GLOW_S + DOWN_S, POP_S + GLOW_S + DOWN_S)
	await _motion.finished
	glow.hide()
	glow.texture = null


func is_playing() -> bool:
	return _motion != null and _motion.is_running()


func _frame(at: float) -> void:
	var popped := clampf(at / POP_S, 0.0, 1.0)
	consoles.arrival = sin(PI / 2.0 * popped) * PEAK if at < POP_S \
		else lerpf(PEAK, 1.0, smoothstep(0.0, _SETTLE_S, at - POP_S))
	var down := ease(clampf((at - POP_S - GLOW_S) / DOWN_S, 0.0, 1.0), -2.0)
	var shining := popped if at < POP_S else 1.0 - 0.6 * clampf((at - POP_S) / GLOW_S, 0.0, 1.0) - 0.4 * down
	glow.modulate.a = _GLOW_ALPHA * shining
	page.modulate.a = 1.0 - popped
	if at >= POP_S + GLOW_S and not _down:
		_down = true
		going_down.emit()

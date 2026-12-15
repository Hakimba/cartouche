# SPDX-License-Identifier: GPL-3.0-or-later
class_name ConsoleTitle
extends Control
## What stands over the ring on the consoles screen: the "+" and the hints. On a dual-screen device the hints are drawn
## on the lower screen, away from it: they still show and fade with it, faded through [member alpha].

## The consoles screen's hints, its own child but on a dual-screen device's lower screen.
@export var hints: Control

## How much it shows, from 0 to 1: its hints with it, wherever they are drawn.
var alpha: float:
	get:
		return modulate.a
	set(value):
		modulate.a = value
		if _hints_away():
			hints.modulate.a = value


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _hints_away():
		hints.visible = is_visible_in_tree()


## The hints shown and faded as it is, once they moved: away, as it is now; back, as its children.
func keep_hints() -> void:
	hints.visible = is_visible_in_tree() if _hints_away() else true
	hints.modulate.a = alpha if _hints_away() else 1.0


func _hints_away() -> bool:
	return hints.get_parent() != self

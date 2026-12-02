# SPDX-License-Identifier: GPL-3.0-or-later
class_name NoConsole
extends Page
## Nothing set up yet: one thing to do, add a console. Y opens the settings, as on the consoles
## screen. It answers `add` or `settings`.

var android: AndroidServices = Android

@onready var _scan: Button = %Scan
@onready var _add: Button = %Add


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_scan.focus_neighbor_bottom = _scan.get_path_to(_add)
	_scan.focus_neighbor_top = _scan.get_path_to(_scan)
	_add.focus_neighbor_top = _add.get_path_to(_scan)
	_add.focus_neighbor_bottom = _add.get_path_to(_add)


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed(&"open_settings"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.SETTINGS)
		done.emit(&"settings")


func _open(_request: Variant) -> void:
	var can_scan := android.supports_root_scan()
	_scan.visible = can_scan
	if can_scan:
		_scan.grab_focus()
	else:
		_add.grab_focus()


func _on_scan_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	done.emit(&"scan_roots")


func _on_add_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	done.emit(&"add")

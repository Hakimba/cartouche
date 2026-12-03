# SPDX-License-Identifier: GPL-3.0-or-later
class_name EscapeMenuScreen
extends Page
## Quick pause/system overlay on desktop (`Esc` or Start from the consoles screen):
## lets the user Resume, open Settings, or Quit cleanly.

const _ACTION_HEIGHT := 54.0

var android: AndroidServices = Android
var _card: SatinPanel.Backing

@onready var _panel: Control = %Panel
@onready var _note: Label = %Note
@onready var _resume_btn: GlyphButton = %ResumeBtn
@onready var _app_drawer_btn: GlyphButton = %AppDrawerBtn
@onready var _settings_btn: GlyphButton = %SettingsBtn
@onready var _quit_btn: GlyphButton = %QuitBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()
	for btn: Button in [_resume_btn, _app_drawer_btn, _settings_btn, _quit_btn]:
		btn.custom_minimum_size.y = _ACTION_HEIGHT
	_wire_focus()


func _wire_focus() -> void:
	var btns: Array[Button] = [_resume_btn]
	if _app_drawer_btn.visible:
		btns.append(_app_drawer_btn)
	btns.append(_settings_btn)
	btns.append(_quit_btn)
	for i in btns.size():
		var btn := btns[i]
		var prev_btn: Button = btns[i - 1] if i > 0 else btns[btns.size() - 1]
		var next_btn: Button = btns[i + 1] if i + 1 < btns.size() else btns[0]
		btn.focus_neighbor_top = btn.get_path_to(prev_btn)
		btn.focus_neighbor_bottom = btn.get_path_to(next_btn)
		btn.focus_neighbor_left = btn.get_path_to(btn)
		btn.focus_neighbor_right = btn.get_path_to(btn)


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE:
		return
	var key := event as InputEventKey
	var is_esc := key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE
	if is_esc or event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		done.emit(&"resume")


func _open(_request: Variant) -> void:
	_app_drawer_btn.visible = android != null and android.supports_apps_hub()
	_wire_focus()
	var ra_user := ""
	if android != null and android.supports_retro_achievements():
		ra_user = str(android.onboarding_state().get("ra_username", ""))
	_note.text = "Signed in: %s" % ra_user if not ra_user.is_empty() else "Choose an option below."
	_resume_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _on_resume_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"resume")


func _on_app_drawer_pressed() -> void:
	Sounds.play(SoundEffects.Cue.OPEN)
	done.emit(&"app_drawer")


func _on_settings_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SETTINGS)
	done.emit(&"settings")


func _on_quit_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"quit")

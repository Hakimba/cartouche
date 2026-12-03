# SPDX-License-Identifier: GPL-3.0-or-later
class_name RetroAchievementsScreen
extends Page
## Dedicated RetroAchievements sign-in, Web API key link, and account status screen.

const RA_CONTROL_PANEL_URL := "https://retroachievements.org/controlpanel.php"
const _ACTION_HEIGHT := 52.0

var android: AndroidServices = Android

var _card: SatinPanel.Backing
var _has_saved := false

@onready var _panel: Control = %Panel
@onready var _user_input: LineEdit = %RaUserInput
@onready var _key_input: LineEdit = %RaKeyInput
@onready var _status: Label = %StatusLabel
@onready var _api_link_btn: GlyphButton = %ApiLinkBtn
@onready var _verify_btn: GlyphButton = %VerifyBtn
@onready var _sign_out_btn: GlyphButton = %SignOutBtn
@onready var _back_btn: GlyphButton = %BackBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()
	for btn: Button in [_api_link_btn, _verify_btn, _sign_out_btn, _back_btn]:
		btn.custom_minimum_size.y = _ACTION_HEIGHT
	_user_input.text_submitted.connect(func(_t: String) -> void: _key_input.grab_focus())
	_key_input.text_submitted.connect(func(_t: String) -> void: _on_verify_pressed())
	_wire_focus()


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and phase == Phase.LIVE and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		done.emit(&"close")


func _open(_request: Variant) -> void:
	var st := android.onboarding_state() if android != null else {}
	var saved_user := str(st.get("ra_username", "")).strip_edges()
	var has_key := LinuxStore.as_bool(st.get("has_ra_key", false))
	_has_saved = not saved_user.is_empty() and has_key
	_user_input.text = saved_user
	_key_input.text = ""
	if _has_saved:
		_status.text = "Signed in as %s. Enter a new key to update, or Sign Out." % saved_user
	else:
		_status.text = "Enter your username and Web API key from retroachievements.org/controlpanel.php."
	_sign_out_btn.disabled = not _has_saved
	_wire_focus()
	if _user_input.text.is_empty():
		_user_input.grab_focus()
	else:
		_verify_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _wire_focus() -> void:
	var stack: Array[Control] = [_user_input, _key_input, _api_link_btn, _verify_btn]
	for i in stack.size():
		var c := stack[i]
		c.focus_neighbor_top = c.get_path_to(stack[i - 1] if i > 0 else stack[0])
		c.focus_neighbor_bottom = c.get_path_to(stack[i + 1] if i + 1 < stack.size() else _back_btn)
		c.focus_neighbor_left = c.get_path_to(c)
		c.focus_neighbor_right = c.get_path_to(c)

	var left_bottom: Control = _sign_out_btn if not _sign_out_btn.disabled else _back_btn
	_sign_out_btn.focus_neighbor_top = _sign_out_btn.get_path_to(_verify_btn)
	_sign_out_btn.focus_neighbor_bottom = _sign_out_btn.get_path_to(_sign_out_btn)
	_sign_out_btn.focus_neighbor_left = _sign_out_btn.get_path_to(_sign_out_btn)
	_sign_out_btn.focus_neighbor_right = _sign_out_btn.get_path_to(_back_btn)

	_back_btn.focus_neighbor_top = _back_btn.get_path_to(_verify_btn)
	_back_btn.focus_neighbor_bottom = _back_btn.get_path_to(_back_btn)
	_back_btn.focus_neighbor_left = _back_btn.get_path_to(left_bottom)
	_back_btn.focus_neighbor_right = _back_btn.get_path_to(_back_btn)


func _on_api_link_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	OS.shell_open(RA_CONTROL_PANEL_URL)
	_status.text = "Opened retroachievements.org/controlpanel.php in your browser."


func _on_verify_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	await busy_while(func() -> void:
		_status.text = "Verifying with RetroAchievements…"
		var res := await android.verify_retro_achievements(_user_input.text, _key_input.text)
		if LinuxStore.as_bool(res.get("ok", false)):
			_has_saved = true
			_sign_out_btn.disabled = false
			_wire_focus()
			_status.text = "Verified %s (Rank #%d, %d points)!" % [
				str(res.get("user", "")),
				LinuxStore.as_int(res.get("rank", 0)),
				LinuxStore.as_int(res.get("points", 0)),
			]
			_back_btn.grab_focus()
		else:
			_status.text = str(res.get("error", "Verification failed."))
			_verify_btn.grab_focus())


func _on_sign_out_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	if android != null:
		android.clear_retro_achievements()
	_user_input.text = ""
	_key_input.text = ""
	_has_saved = false
	_sign_out_btn.disabled = true
	_wire_focus()
	_status.text = "RetroAchievements credentials cleared."
	_user_input.grab_focus()


func _on_back_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"close")

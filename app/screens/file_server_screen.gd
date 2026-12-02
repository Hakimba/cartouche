# SPDX-License-Identifier: GPL-3.0-or-later
class_name FileServerScreen
extends Page
## Launcher splash screen and controller for the ROMs & BIOS LAN file transfer server.

var android: AndroidServices = Android
var _card: SatinPanel.Backing
var _server := LinuxFileServer.new()
var _seconds_left := 0
var _tick_timer: Timer

@onready var _panel: MarginContainer = %Panel
@onready var _roms_check: CheckBox = %RomsCheck
@onready var _bios_check: CheckBox = %BiosCheck
@onready var _start_btn: GlyphButton = %StartBtn
@onready var _splash_box: VBoxContainer = %SplashBox
@onready var _url_lbl: Label = %UrlLabel
@onready var _timer_lbl: Label = %TimerLabel
@onready var _backend_lbl: Label = %BackendLabel
@onready var _qr_rect: TextureRect = %QrRect
@onready var _power_btn: GlyphButton = %PowerDownBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()
	_tick_timer = Timer.new()
	_tick_timer.wait_time = 1.0
	_tick_timer.one_shot = false
	_tick_timer.timeout.connect(_on_tick)
	add_child(_tick_timer)


func _exit_tree() -> void:
	_server.stop()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_colors()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE:
		return
	if event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		_on_close_pressed()


func _open(_request: Variant) -> void:
	var paths := android.file_server_paths() if android else {"roms": [], "bios": ""}
	var roms := LinuxStore.as_array(paths.get("roms", []))
	var bios := str(paths.get("bios", ""))
	_roms_check.disabled = roms.is_empty()
	_roms_check.button_pressed = not roms.is_empty()
	_bios_check.disabled = bios.is_empty()
	_bios_check.button_pressed = not bios.is_empty()
	_sync_ui()
	_apply_colors()
	if _server.is_running():
		_power_btn.grab_focus()
	else:
		_start_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _apply_colors() -> void:
	var p := Backdrop.palette
	if p == null:
		return
	_url_lbl.add_theme_color_override(&"font_color", p.ink)
	_timer_lbl.add_theme_color_override(&"font_color", p.ink)
	_backend_lbl.add_theme_color_override(&"font_color", p.mute)


func _sync_ui() -> void:
	var running := _server.is_running()
	_start_btn.visible = not running
	_splash_box.visible = running
	_roms_check.disabled = running or _roms_check.disabled
	_bios_check.disabled = running or _bios_check.disabled
	if running:
		_timer_lbl.text = "Auto-off in %s" % LinuxFileServer.format_countdown(_seconds_left)


func _active_theme_mode() -> String:
	if Backdrop.pink_mode:
		return "pink"
	if Backdrop.palette != null and Backdrop.palette.dark_logos:
		return "dark"
	return "light"


func _on_start_pressed() -> void:
	if OS.has_feature("android"):
		_backend_lbl.text = "Copyparty server requires Linux/Termux binary or Android service."
		return
	var paths := android.file_server_paths() if android else {"roms": [], "bios": ""}
	var roms_arr: Array[String] = []
	for r_var: Variant in LinuxStore.as_array(paths.get("roms", [])):
		roms_arr.append(str(r_var))
	var bios := str(paths.get("bios", ""))
	var res := _server.start(
		roms_arr,
		bios,
		_roms_check.button_pressed,
		_bios_check.button_pressed,
		_active_theme_mode()
	)
	if not LinuxStore.as_bool(res.get("ok", false)):
		Sounds.play(SoundEffects.Cue.ERROR)
		_backend_lbl.text = str(res.get("detail", "Could not start file server."))
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	_seconds_left = LinuxFileServer.DEFAULT_TTL_S
	var url := str(res.get("url", ""))
	_url_lbl.text = url
	var backend := str(res.get("backend", ""))
	_backend_lbl.text = "Cartouche Game Loader (%s)" % ("copyparty" if backend == "copyparty" else "built-in server · copyparty not installed")
	var qr := LinuxFileServer.generate_qr_texture(url)
	_qr_rect.texture = qr
	_qr_rect.visible = qr != null
	_tick_timer.start()
	_sync_ui()
	_power_btn.grab_focus()


func _on_add_30_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	_seconds_left += 1800
	_sync_ui()


func _on_add_60_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	_seconds_left += 3600
	_sync_ui()


func _on_power_down_pressed() -> void:
	_power_down(true)


func _on_tick() -> void:
	if not _server.is_running():
		_tick_timer.stop()
		_sync_ui()
		return
	_seconds_left = maxi(0, _seconds_left - 1)
	_sync_ui()
	if _seconds_left <= 0:
		_power_down(true)


func _power_down(rescan: bool) -> void:
	_tick_timer.stop()
	var was_running := _server.is_running()
	_server.stop()
	_sync_ui()
	if was_running:
		Sounds.play(SoundEffects.Cue.BACK)
		if rescan and android != null and android.supports_root_scan():
			android.start_background_root_scan()
	_start_btn.grab_focus()


func _on_close_pressed() -> void:
	if _server.is_running():
		_power_down(true)
	else:
		Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"close")

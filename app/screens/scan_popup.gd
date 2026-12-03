# SPDX-License-Identifier: GPL-3.0-or-later
class_name ScanPopup
extends Control
## Centered SatinPanel overlay popup shown while Cartouche scans ROM folders for games.

const _CARD_SIZE := Vector2(540.0, 156.0)

var _panel: PanelContainer
var _backing: SatinPanel.Backing
var _title_lbl: Label
var _detail_lbl: Label
var _hide_timer: Timer


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	z_index = 40
	visible = false


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.mouse_filter = MOUSE_FILTER_IGNORE
	_panel.anchor_left = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -_CARD_SIZE.x * 0.5
	_panel.offset_top = -_CARD_SIZE.y * 0.5
	_panel.offset_right = _CARD_SIZE.x * 0.5
	_panel.offset_bottom = _CARD_SIZE.y * 0.5
	_panel.custom_minimum_size = _CARD_SIZE
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 28.0
	empty.content_margin_right = 28.0
	empty.content_margin_top = 22.0
	empty.content_margin_bottom = 22.0
	_panel.add_theme_stylebox_override(&"panel", empty)
	add_child(_panel)

	_backing = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_backing)

	var box := VBoxContainer.new()
	box.mouse_filter = MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override(&"separation", 8)
	_panel.add_child(box)

	_title_lbl = Label.new()
	_title_lbl.mouse_filter = MOUSE_FILTER_IGNORE
	_title_lbl.text = tr("Scanning Games")
	_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_lbl.theme_type_variation = &"PanelTitle"
	_title_lbl.add_theme_font_size_override(&"font_size", 32)
	box.add_child(_title_lbl)

	_detail_lbl = Label.new()
	_detail_lbl.mouse_filter = MOUSE_FILTER_IGNORE
	_detail_lbl.text = ""
	_detail_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_lbl.theme_type_variation = &"ScreenText"
	_detail_lbl.add_theme_font_size_override(&"font_size", 20)
	box.add_child(_detail_lbl)

	_hide_timer = Timer.new()
	_hide_timer.one_shot = true
	_hide_timer.timeout.connect(_on_hide_timeout)
	add_child(_hide_timer)
	_apply_palette()
	_place_backing()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_palette()
		_place_backing()


func show_scanning(detail: String = "") -> void:
	if not is_node_ready():
		return
	_hide_timer.stop()
	_title_lbl.text = tr("Scanning Games")
	_detail_lbl.text = detail if not detail.is_empty() else tr("Looking for game folders and ROMs…")
	visible = true
	_place_backing()


func finish_scanning(detail: String = "", hide_after_s := 1.4) -> void:
	if not is_node_ready():
		return
	if detail.is_empty():
		visible = false
		return
	_title_lbl.text = tr("Scanning Games")
	_detail_lbl.text = detail
	visible = true
	_place_backing()
	_hide_timer.start(hide_after_s)


func hide_popup() -> void:
	if is_node_ready():
		_hide_timer.stop()
	visible = false


func _on_hide_timeout() -> void:
	visible = false


func _apply_palette() -> void:
	if Backdrop.palette == null:
		return
	if _title_lbl:
		_title_lbl.add_theme_color_override(&"font_color", Backdrop.palette.ink)
	if _detail_lbl:
		_detail_lbl.add_theme_color_override(&"font_color", Backdrop.palette.mute)


func _place_backing() -> void:
	if _backing and _panel:
		_backing.place(Rect2(Vector2.ZERO, _panel.size), 24.0)

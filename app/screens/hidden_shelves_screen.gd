# SPDX-License-Identifier: GPL-3.0-or-later
class_name HiddenShelvesScreen
extends Page
## Choose which consoles and hubs appear on the main console ring.

const _HUBS: Array[Dictionary] = [
	{"id": "__hub:recent", "label": "Last Played"},
	{"id": "__hub:pc", "label": "PC Games"},
	{"id": "__hub:apps", "label": "App Drawer"},
]

var android: AndroidServices = Android
var changed := false
var _card: SatinPanel.Backing
var _toggles: Array[Dictionary] = []

@onready var _panel: MarginContainer = %Panel
@onready var _status: Label = %StatusLabel
@onready var _list: VBoxContainer = %ToggleList
@onready var _show_all_btn: GlyphButton = %ShowAllBtn
@onready var _back_btn: GlyphButton = %BackBtn
@onready var _save_btn: GlyphButton = %SaveBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_colors()


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and phase == Phase.LIVE and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		_on_back_pressed()


func _open(request: Variant) -> void:
	changed = false
	var req := LinuxStore.as_dict(request)
	var raw_hidden: Variant = req.get("hidden_shelves", null)
	if not (raw_hidden is Array):
		raw_hidden = android.onboarding_state().get("hidden_shelves", []) if android != null else []
	var hidden_set: Dictionary = {}
	for h_var: Variant in LinuxStore.as_array(raw_hidden):
		var hid := str(h_var).strip_edges()
		if not hid.is_empty():
			hidden_set[hid] = true

	var platforms := LinuxStore.as_dict(req.get("platforms", {}))
	var entries: Array[Dictionary] = []
	for hub: Dictionary in _HUBS:
		var hid := str(hub.get("id", ""))
		if android != null:
			if hid == "__hub:recent" and not android.supports_game_browser():
				continue
			if hid == "__hub:pc" and not android.supports_pc_hub():
				continue
			if hid == "__hub:apps" and not android.supports_apps_hub():
				continue
		entries.append(hub)

	var lib_var: Variant = req.get("library")
	if lib_var is AndroidServices.Library:
		var lib: AndroidServices.Library = lib_var
		for shelf: AndroidServices.Shelf in lib.shelves:
			var pid := shelf.platform_id
			var pname := pid.to_upper()
			var plat_var: Variant = platforms.get(pid)
			if plat_var is AndroidServices.Platform:
				var plat: AndroidServices.Platform = plat_var
				if not plat.name.is_empty():
					pname = plat.name
			var cnt := shelf.games.size()
			var unit := "game" if cnt == 1 else "games"
			entries.append({"id": pid, "label": "%s (%d %s)" % [pname, cnt, unit]})

	_rebuild_toggles(entries, hidden_set)
	_apply_colors()
	_sync_status()
	if not _toggles.is_empty():
		var first_btn: CheckButton = _toggles[0]["button"]
		first_btn.grab_focus()
	else:
		_save_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _rebuild_toggles(entries: Array[Dictionary], hidden_set: Dictionary) -> void:
	for ch: Node in _list.get_children():
		ch.queue_free()
	_toggles.clear()

	for entry: Dictionary in entries:
		var eid := str(entry.get("id", ""))
		var lbl := str(entry.get("label", eid))
		var shown := not hidden_set.has(eid)
		var btn := CheckButton.new()
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size.y = 44.0
		btn.button_pressed = shown
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override(&"font_size", 18)
		btn.toggled.connect(func(_on: bool) -> void:
			Sounds.play(SoundEffects.Cue.MOVE)
			_refresh_toggle_labels()
			_sync_status()
		)
		_list.add_child(btn)
		_toggles.append({"id": eid, "label": lbl, "button": btn})

	_refresh_toggle_labels()
	_wire_focus()


func _wire_focus() -> void:
	for i in _toggles.size():
		var btn: CheckButton = _toggles[i]["button"]
		var top_node: Control = _toggles[i - 1]["button"] if i > 0 else btn
		var bot_node: Control = _toggles[i + 1]["button"] if i + 1 < _toggles.size() else _save_btn
		btn.focus_neighbor_left = btn.get_path_to(btn)
		btn.focus_neighbor_right = btn.get_path_to(btn)
		btn.focus_neighbor_top = btn.get_path_to(top_node)
		btn.focus_neighbor_bottom = btn.get_path_to(bot_node)
	var bottom_anchor: Control = _save_btn
	if not _toggles.is_empty():
		var last_dict := LinuxStore.as_dict(_toggles.back())
		var last_btn: Variant = last_dict.get("button")
		if last_btn is Control:
			bottom_anchor = last_btn
	_show_all_btn.focus_neighbor_top = _show_all_btn.get_path_to(bottom_anchor)
	_back_btn.focus_neighbor_top = _back_btn.get_path_to(bottom_anchor)
	_save_btn.focus_neighbor_top = _save_btn.get_path_to(bottom_anchor)


func _refresh_toggle_labels() -> void:
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	var mute := Backdrop.palette.mute if Backdrop.palette else Color(0.7, 0.72, 0.76)
	for item: Dictionary in _toggles:
		var btn: CheckButton = item["button"]
		var lbl := str(item["label"])
		var shown := btn.button_pressed
		btn.text = "%s   —   %s" % [lbl, "Shown" if shown else "Hidden"]
		var col := ink if shown else mute
		btn.add_theme_color_override(&"font_color", col)
		btn.add_theme_color_override(&"font_focus_color", col)
		btn.add_theme_color_override(&"font_hover_color", col)
		btn.add_theme_color_override(&"font_pressed_color", col)


func _sync_status() -> void:
	var hidden_count := collect_hidden_ids().size()
	var total := _toggles.size()
	var shown_count := total - hidden_count
	_status.text = "%d shown · %d hidden — turn switches off to hide shelves from the ring." % [
		shown_count,
		hidden_count,
	]


func _apply_colors() -> void:
	if Backdrop.palette != null:
		_status.add_theme_color_override(&"font_color", Backdrop.palette.mute)
	_refresh_toggle_labels()


## Returns the list of shelf and hub IDs currently toggled off (hidden).
func collect_hidden_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for item: Dictionary in _toggles:
		var btn: CheckButton = item["button"]
		if not btn.button_pressed:
			out.append(str(item["id"]))
	return out


func _on_show_all_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	for item: Dictionary in _toggles:
		var btn: CheckButton = item["button"]
		btn.button_pressed = true
	_refresh_toggle_labels()
	_sync_status()


func _on_back_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"close")


func _on_save_pressed() -> void:
	var hidden_ids: Array[String] = []
	for hid: String in collect_hidden_ids():
		hidden_ids.append(hid)
	if android != null:
		await android.save_setting(&"hidden_shelves", JSON.stringify(hidden_ids))
	changed = true
	Sounds.play(SoundEffects.Cue.SELECT)
	done.emit(&"applied")

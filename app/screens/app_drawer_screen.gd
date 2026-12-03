# SPDX-License-Identifier: GPL-3.0-or-later
class_name AppDrawerScreen
extends Page
## Frameless open-shelf grid for Linux `.desktop` apps and PC / GameNative shortcuts.

const _MAX_COLS := 5
const _CELL_W := 212.0
const _CELL_H := 196.0
const _ICON_SIZE := 96.0
const _BASE_SCALE := 1.0
const _FOCUS_SCALE := 1.15
const _BOB_PX := 6.0

var android: AndroidServices = Android

var _mode := "apps"
var _games_float := false
var _items: Array[Dictionary] = []
var _tiles: Array[ShelfTile] = []
var _selected := 0
var _cols := _MAX_COLS
var _grid_origin_x := 0.0
var _scroll_y := 0.0
var _target_scroll_y := 0.0
var _clock_s := 0.0
var _touch_active := false
var _touch_dragged := false
var _touch_last_y := 0.0

@onready var _title: Label = %Title
@onready var _status_lbl: Label = %StatusLabel
@onready var _import_btn: GlyphButton = %ImportBtn
@onready var _stage: Control = %Stage
@onready var _canvas: Control = %ShelfCanvas
@onready var _empty_lbl: Label = %EmptyLabel
@onready var _import_hint: ButtonHint = %ImportHint


class ShelfTile extends RefCounted:
	var root := Control.new()
	var card := PanelContainer.new()
	var icon_rect := TextureRect.new()
	var badge_lbl := Label.new()
	var title_box := PanelContainer.new()
	var title_lbl := Label.new()
	var item: Dictionary = {}
	var focus_weight := 0.0
	var card_style := StyleBoxFlat.new()
	var pill_style := StyleBoxFlat.new()

	func _init(parent: Control, data: Dictionary, tex: Texture2D, accent: Color, is_pc: bool) -> void:
		item = data
		root.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.size = Vector2(_ICON_SIZE + 28.0, _ICON_SIZE + 58.0)
		root.pivot_offset = root.size * 0.5
		parent.add_child(root)

		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.position = Vector2(14.0, 6.0)
		card.size = Vector2(_ICON_SIZE, _ICON_SIZE)
		card_style.corner_radius_top_left = 20
		card_style.corner_radius_top_right = 20
		card_style.corner_radius_bottom_left = 20
		card_style.corner_radius_bottom_right = 20
		if tex != null:
			card_style.bg_color = Color(0.12, 0.14, 0.19, 0.24)
			card_style.set_border_width_all(1)
			card_style.border_color = Color(1.0, 1.0, 1.0, 0.12)
		else:
			card_style.bg_color = Color(accent.r * 0.35 + 0.08, accent.g * 0.35 + 0.08, accent.b * 0.35 + 0.12, 0.88)
			card_style.set_border_width_all(2)
			card_style.border_color = Color(accent, 0.72)
		card_style.content_margin_left = 10
		card_style.content_margin_right = 10
		card_style.content_margin_top = 10
		card_style.content_margin_bottom = 10
		card.add_theme_stylebox_override(&"panel", card_style)
		root.add_child(card)

		if tex != null:
			icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icon_rect.texture = tex
			icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			icon_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
			card.add_child(icon_rect)
		else:
			badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var raw_title := str(data.get("name", data.get("title", "App"))).strip_edges()
			var mono := "PC" if is_pc and raw_title.is_empty() else raw_title.left(2).to_upper()
			badge_lbl.text = mono
			badge_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			badge_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
			badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			badge_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			badge_lbl.add_theme_font_size_override(&"font_size", 28)
			badge_lbl.add_theme_color_override(&"font_color", Color.WHITE)
			card.add_child(badge_lbl)

		title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_box.position = Vector2(-34.0, _ICON_SIZE + 14.0)
		title_box.custom_minimum_size = Vector2(_ICON_SIZE + 96.0, 28.0)
		title_box.size = Vector2(_ICON_SIZE + 96.0, 28.0)
		pill_style.corner_radius_top_left = 10
		pill_style.corner_radius_top_right = 10
		pill_style.corner_radius_bottom_left = 10
		pill_style.corner_radius_bottom_right = 10
		pill_style.content_margin_left = 10
		pill_style.content_margin_right = 10
		pill_style.content_margin_top = 3
		pill_style.content_margin_bottom = 3
		title_box.add_theme_stylebox_override(&"panel", pill_style)
		root.add_child(title_box)

		title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_lbl.text = str(data.get("name", data.get("title", "")))
		title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title_lbl.custom_minimum_size = Vector2(_ICON_SIZE + 76.0, 0.0)
		title_lbl.add_theme_font_size_override(&"font_size", 14)
		title_box.add_child(title_lbl)

	func apply_style(focused: bool, gel: Color, ink: Color, mute: Color, has_tex: bool) -> void:
		if has_tex:
			if focused:
				card_style.bg_color = Color(gel.r * 0.25 + 0.1, gel.g * 0.25 + 0.1, gel.b * 0.25 + 0.14, 0.55)
				card_style.border_color = Color(gel, 0.9)
				card_style.set_border_width_all(2)
			else:
				card_style.bg_color = Color(0.12, 0.14, 0.19, 0.2)
				card_style.border_color = Color(1.0, 1.0, 1.0, 0.12)
				card_style.set_border_width_all(1)
		if focused:
			pill_style.bg_color = Color(gel.r * 0.25 + 0.08, gel.g * 0.25 + 0.08, gel.b * 0.25 + 0.1, 0.88)
			pill_style.border_color = Color(gel, 0.85)
			pill_style.set_border_width_all(2)
		else:
			pill_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
			pill_style.set_border_width_all(0)
		title_lbl.add_theme_color_override(&"font_color", ink if focused else mute)


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_stage.focus_mode = Control.FOCUS_ALL
	_stage.resized.connect(_recompute_metrics)
	_stage.gui_input.connect(_on_stage_gui_input)
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_colors()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_clock_s += delta
	_scroll_y = lerpf(_scroll_y, _target_scroll_y, minf(1.0, delta * 14.0))
	if absf(_scroll_y - _target_scroll_y) < 0.25:
		_scroll_y = _target_scroll_y
	_animate_tiles(delta)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE:
		return
	if event.is_echo():
		return
	if event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		_close_shelf()
		return
	if _mode == "pc" and not OS.has_feature("android") and event.is_action_pressed(&"menu_settings"):
		get_viewport().set_input_as_handled()
		_on_import_pressed()
		return
	if _items.is_empty():
		return
	if event.is_action_pressed(&"ui_left") or _is_key_pressed(event, KEY_A) or _is_key_pressed(event, KEY_LEFT):
		get_viewport().set_input_as_handled()
		_move_selection(-1)
	elif event.is_action_pressed(&"ui_right") or _is_key_pressed(event, KEY_D) or _is_key_pressed(event, KEY_RIGHT):
		get_viewport().set_input_as_handled()
		_move_selection(1)
	elif event.is_action_pressed(&"ui_up") or _is_key_pressed(event, KEY_W) or _is_key_pressed(event, KEY_UP):
		get_viewport().set_input_as_handled()
		_move_selection(-_cols)
	elif event.is_action_pressed(&"ui_down") or _is_key_pressed(event, KEY_S) or _is_key_pressed(event, KEY_DOWN):
		get_viewport().set_input_as_handled()
		_move_selection(_cols)
	elif event.is_action_pressed(&"ui_accept") or _is_key_pressed(event, KEY_ENTER) or _is_key_pressed(event, KEY_SPACE):
		get_viewport().set_input_as_handled()
		_launch_index(_selected)


func _on_stage_gui_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE or _items.is_empty():
		return
	var st := event as InputEventScreenTouch
	if st:
		if st.pressed:
			_touch_active = true
			_touch_dragged = false
			_touch_last_y = st.position.y
			var hover := _hit_test_index(st.position)
			if hover >= 0:
				_selected = hover
		else:
			if _touch_active and not _touch_dragged:
				var hit := _hit_test_index(st.position)
				if hit >= 0:
					_selected = hit
					get_viewport().set_input_as_handled()
					_launch_index(hit)
					_touch_active = false
					return
			_touch_active = false
		return
	var sd := event as InputEventScreenDrag
	if sd and _touch_active:
		if absf(sd.relative.y) > 2.0 or absf(sd.position.y - _touch_last_y) > 8.0:
			_touch_dragged = true
		_target_scroll_y = clampf(_target_scroll_y - (sd.position.y - _touch_last_y), 0.0, _max_scroll_y())
		_touch_last_y = sd.position.y
		get_viewport().set_input_as_handled()
		return
	var mb := event as InputEventMouseButton
	if mb and mb.pressed and mb.device != InputEvent.DEVICE_ID_EMULATION:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_scroll_y = maxf(0.0, _target_scroll_y - _CELL_H * 0.6)
			get_viewport().set_input_as_handled()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_scroll_y = minf(_max_scroll_y(), _target_scroll_y + _CELL_H * 0.6)
			get_viewport().set_input_as_handled()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var hit := _hit_test_index(mb.position)
			if hit >= 0:
				_selected = hit
				get_viewport().set_input_as_handled()
				_launch_index(hit)
				return
	var mm := event as InputEventMouseMotion
	if mm:
		var hover := _hit_test_index(mm.position)
		if hover >= 0 and hover != _selected:
			_selected = hover


func _open(request: Variant) -> void:
	var req := LinuxStore.as_dict(request)
	_mode = str(req.get("mode", "apps"))
	_games_float = LinuxStore.as_bool(req.get("games_float", false))
	_selected = 0
	_scroll_y = 0.0
	_target_scroll_y = 0.0
	_clock_s = 0.0
	_clear_tiles()
	_items.clear()
	_sync_header()
	_apply_colors()
	_recompute_metrics()
	set_process(true)
	_stage.grab_focus()
	await _reload_items_async()
	_recompute_metrics()
	_sync_header()
	_animate_tiles(0.0)


func _close_shelf() -> void:
	set_process(false)
	_clear_tiles()
	done.emit(&"close")


func _reload_items_async() -> void:
	_clear_tiles()
	if _mode == "apps":
		if android != null:
			_empty_lbl.text = "Loading applications…"
			_empty_lbl.visible = true
			_items = await android.installed_apps_async()
			if not is_visible_in_tree():
				return
		else:
			_items = LinuxApps.scan_desktop_apps()
	else:
		_items = LinuxPcGames.scan_shortcuts()
	_populate_tiles()


func _reload_items() -> void:
	_clear_tiles()
	if _mode == "apps":
		_items = android.installed_apps() if android != null else LinuxApps.scan_desktop_apps()
	else:
		_items = LinuxPcGames.scan_shortcuts()
	_populate_tiles()


func _populate_tiles() -> void:
	var accent := _mode_gel()
	for data: Dictionary in _items:
		var tex := _resolve_item_icon(data)
		var tile := ShelfTile.new(_canvas, data, tex, accent, _mode == "pc")
		_tiles.append(tile)
	_empty_lbl.visible = _items.is_empty()
	if _empty_lbl.visible:
		if _mode == "apps":
			_empty_lbl.text = "No applications found."
		else:
			_empty_lbl.text = "No PC games imported yet. Press Import Shortcuts to add a folder."


func _resolve_item_icon(data: Dictionary) -> Texture2D:
	var icon_path := str(data.get("icon_path", "")).strip_edges()
	if not icon_path.is_empty() and FileAccess.file_exists(icon_path):
		var img := ImageReader._load_image(icon_path)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	if OS.has_feature("android"):
		return null
	var icon_name := str(data.get("icon", "")).strip_edges()
	if icon_name.is_empty():
		var dpath := str(data.get("path", ""))
		if dpath.ends_with(".desktop") and FileAccess.file_exists(dpath):
			var parsed := LinuxApps.parse_desktop_file(dpath)
			icon_name = str(parsed.get("icon", "")).strip_edges()
	if not icon_name.is_empty():
		var tex := LinuxApps.load_icon_texture(icon_name)
		if tex != null:
			return tex
	var app_id := str(data.get("app_id", "")).strip_edges()
	if not app_id.is_empty():
		return LinuxApps.load_icon_texture("steam_icon_%s" % app_id)
	return null


func _clear_tiles() -> void:
	for tile: ShelfTile in _tiles:
		if is_instance_valid(tile.root):
			tile.root.queue_free()
	_tiles.clear()


func _sync_header() -> void:
	_title.text = "App Drawer" if _mode == "apps" else "PC Games"
	var show_import := _mode == "pc" and not OS.has_feature("android")
	_import_btn.visible = show_import
	_import_hint.visible = show_import
	if _mode == "apps":
		_status_lbl.text = "%d apps" % _items.size()
	else:
		_status_lbl.text = "%d PC games" % _items.size()


func _apply_colors() -> void:
	if Backdrop.palette == null:
		return
	_status_lbl.add_theme_color_override(&"font_color", Backdrop.palette.mute)
	_empty_lbl.add_theme_color_override(&"font_color", Backdrop.palette.mute)


func _mode_gel() -> Color:
	var hub_id := "__hub:apps" if _mode == "apps" else "__hub:pc"
	var base := RailTile.hub_gel(hub_id)
	return Backdrop.palette.gel(base) if Backdrop.palette != null else base


func _recompute_metrics() -> void:
	var w := _stage.size.x
	if w <= 0.0:
		w = 1280.0
	_cols = clampi(floori((w - 80.0) / _CELL_W), 2, _MAX_COLS)
	var grid_w := float(_cols) * _CELL_W
	_grid_origin_x = (w - grid_w) * 0.5


func _max_scroll_y() -> float:
	if _items.is_empty():
		return 0.0
	var rows := ceili(float(_items.size()) / float(_cols))
	var total_h := 28.0 + float(rows) * _CELL_H
	var view_h := _stage.size.y if _stage.size.y > 0.0 else 520.0
	return maxf(0.0, total_h - view_h)


func _scroll_to_selected(immediate: bool) -> void:
	if _selected < 0 or _selected >= _items.size():
		return
	@warning_ignore("integer_division")
	var row := _selected / _cols
	var view_h := _stage.size.y if _stage.size.y > 0.0 else 520.0
	var row_top := 20.0 + float(row) * _CELL_H
	var row_bot := row_top + _CELL_H
	if row_top < _target_scroll_y:
		_target_scroll_y = maxf(0.0, row_top - 16.0)
	elif row_bot > _target_scroll_y + view_h:
		_target_scroll_y = minf(_max_scroll_y(), row_bot - view_h + 16.0)
	if immediate:
		_scroll_y = _target_scroll_y


func _move_selection(delta_idx: int) -> void:
	if _items.is_empty():
		return
	var next := clampi(_selected + delta_idx, 0, _items.size() - 1)
	if next != _selected:
		_selected = next
		Sounds.play(SoundEffects.Cue.MOVE)
		_scroll_to_selected(false)


func _hit_test_index(mouse_pos: Vector2) -> int:
	if _items.is_empty():
		return -1
	var local_x := mouse_pos.x - _grid_origin_x
	var local_y := mouse_pos.y + _scroll_y - 20.0
	if local_x < 0.0 or local_y < 0.0:
		return -1
	var col := floori(local_x / _CELL_W)
	var row := floori(local_y / _CELL_H)
	if col < 0 or col >= _cols or row < 0:
		return -1
	var idx := row * _cols + col
	return idx if idx >= 0 and idx < _items.size() else -1


func _animate_tiles(delta: float) -> void:
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	var mute := Backdrop.palette.mute if Backdrop.palette else Color(0.76, 0.78, 0.82)
	var gel := _mode_gel()
	var float_mult := 1.0 if _games_float else 0.0

	for idx: int in _tiles.size():
		var tile := _tiles[idx]
		var is_sel := idx == _selected
		var target_w := 1.0 if is_sel else 0.0
		tile.focus_weight = move_toward(tile.focus_weight, target_w, delta * 7.5) if delta > 0.0 else target_w
		var w := tile.focus_weight
		@warning_ignore("integer_division")
		var row := idx / _cols
		var col := idx % _cols
		var cx := _grid_origin_x + (float(col) + 0.5) * _CELL_W
		var cy := 20.0 + (float(row) + 0.5) * _CELL_H - _scroll_y
		var bob := sin(_clock_s * 1.15 + float(idx) * 0.55) * lerpf(_BOB_PX, _BOB_PX * 1.2, w) * float_mult
		tile.root.position = Vector2(cx - tile.root.size.x * 0.5, cy - tile.root.size.y * 0.5 + bob)
		tile.root.scale = Vector2.ONE * lerpf(_BASE_SCALE, _FOCUS_SCALE, w)
		tile.root.z_index = 2 if is_sel else 0
		tile.apply_style(is_sel, gel, ink, mute, tile.icon_rect.texture != null)


func _launch_index(idx: int) -> void:
	if idx < 0 or idx >= _items.size():
		return
	var item := _items[idx]
	var label_name := str(item.get("name", item.get("title", "")))
	var ok := false
	if _mode == "apps" and android != null:
		ok = await android.launch_installed_app(item)
	else:
		ok = LinuxApps.launch_app(item) > 0
	if ok:
		Sounds.play(SoundEffects.Cue.SELECT)
		_status_lbl.text = "Launched %s" % label_name
	else:
		Sounds.play(SoundEffects.Cue.ERROR)
		_status_lbl.text = "Could not launch %s" % label_name


func _on_import_pressed() -> void:
	var home := OS.get_environment("HOME")
	var dialog := FileDialog.new()
	dialog.title = "Import GameNative / PC Shortcuts Folder"
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	dialog.current_dir = home
	dialog.dir_selected.connect(func(dir_path: String) -> void:
		var res := LinuxPcGames.import_gamenative_shortcuts(dir_path)
		_reload_items()
		_recompute_metrics()
		_sync_header()
		_status_lbl.text = "Imported %d shortcuts" % LinuxStore.as_int(res.get("imported", 0))
		dialog.queue_free()
	)
	dialog.canceled.connect(func() -> void: dialog.queue_free())
	get_tree().root.add_child(dialog)
	dialog.popup_centered_ratio(0.65)


static func _is_key_pressed(event: InputEvent, keycode: Key) -> bool:
	var ke := event as InputEventKey
	return ke != null and ke.pressed and not ke.echo and ke.keycode == keycode

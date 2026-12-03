# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameBrowserScreen
extends Page
## Frameless floating 3D medium shelf grid and Recently Played browser.

const _CELL_W := 1.48
const _CELL_H := 1.62
const _BASE_SCALE := 0.78
const _FOCUS_SCALE := 0.94
const _FOCUS_Z := 0.38
const _TITLE_Y_OFFSET := -0.62
const _CAMERA_Z := 7.4
const _CAMERA_FOV := 32.0
const _BOB_HEIGHT := 0.017
const _MAX_POOL_SLOTS := 32

var android: AndroidServices = Android
var _library: AndroidServices.Library
var _platform_id := ""
var _selected_game_id := ""
var _platforms: Dictionary = {}
var _appearance: Appearance
var _demo := false
var _art: GameArt
var _play_stats: Dictionary = {}
var _mode := "grid"
var _games_float := false
var _items: Array[Dictionary] = []
var _cols := 4
var _selected := 0
var _scroll_y := 0.0
var _target_scroll_y := 0.0
var _clock_s := 0.0
var _open_tween: Tween
var _slots: Array[GridSlot] = []
var _assigned: Dictionary[int, GridSlot] = {}
var _looks: Dictionary[String, ShelfRow.LabelLook] = {}
var _thumb_cache: Dictionary[String, Texture2D] = {}
var _touch_active := false
var _touch_dragged := false
var _touch_last_y := 0.0

@onready var _logo: LogoView = %ConsoleLogo
@onready var _title: Label = %Title
@onready var _status_lbl: Label = %StatusLabel
@onready var _stage: Control = %GridStage
@onready var _viewport: SubViewport = %GridViewport
@onready var _env: WorldEnvironment = %Environment
@onready var _camera: Camera3D = %Camera
@onready var _grid_root: Node3D = %GridRoot
@onready var _overlay: Control = %TitleOverlay
@onready var _empty_lbl: Label = %EmptyLabel


class GridSlot:
	extends RefCounted

	var root := Node3D.new()
	var holder := Node3D.new()
	var models: Dictionary[PackedScene, LabelledModel] = {}
	var active: LabelledModel
	var pose_basis := Basis.IDENTITY
	var title_box := PanelContainer.new()
	var title_lbl := Label.new()
	var assigned_idx := -1
	var game_id := ""
	var focus_weight := 0.0
	var local_pos := Vector3.ZERO

	func _init(parent_3d: Node3D, overlay: Control) -> void:
		root.add_child(holder)
		root.visible = false
		parent_3d.add_child(root)

		title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_box.visible = false
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.08, 0.09, 0.12, 0.0)
		style.corner_radius_top_left = 10
		style.corner_radius_top_right = 10
		style.corner_radius_bottom_left = 10
		style.corner_radius_bottom_right = 10
		style.content_margin_left = 10
		style.content_margin_right = 10
		style.content_margin_top = 3
		style.content_margin_bottom = 3
		title_box.add_theme_stylebox_override(&"panel", style)

		title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title_lbl.custom_minimum_size = Vector2(180, 0)
		title_lbl.add_theme_font_size_override(&"font_size", 14)
		title_box.add_child(title_lbl)
		overlay.add_child(title_box)

	func use_model(scene: PackedScene, medium: String) -> void:
		pose_basis = GamesLayout.new(medium).chosen.basis.orthonormalized()
		if scene == null:
			if active != null:
				active.visible = false
			active = null
			return
		if active != null and models.get(scene) == active:
			active.visible = true
			return
		if not models.has(scene):
			var lm := LabelledModel.new(scene)
			holder.add_child(lm)
			lm.instance.transform = TitlePlace.fitting(lm.instance) * lm.instance.transform
			models[scene] = lm
		active = models[scene]
		for lm: LabelledModel in models.values():
			lm.visible = lm == active

	func hide_slot() -> void:
		assigned_idx = -1
		game_id = ""
		focus_weight = 0.0
		root.visible = false
		title_box.visible = false

	func set_focus_style(focused: bool, gel: Color, ink: Color, mute: Color) -> void:
		var sb_var: Variant = title_box.get_theme_stylebox(&"panel")
		if sb_var is StyleBoxFlat:
			var sb: StyleBoxFlat = sb_var
			if focused:
				sb.bg_color = Color(gel.r * 0.25 + 0.08, gel.g * 0.25 + 0.08, gel.b * 0.25 + 0.1, 0.86)
				sb.border_color = Color(gel, 0.85)
				sb.set_border_width_all(2)
			else:
				sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
				sb.set_border_width_all(0)
		title_lbl.add_theme_color_override(&"font_color", ink if focused else mute)


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_stage.focus_mode = Control.FOCUS_ALL
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_stage.resized.connect(_on_stage_resized)
	_stage.gui_input.connect(_on_stage_gui_input)
	if android != null and android.has_signal(&"art_changed"):
		android.art_changed.connect(_on_art_changed)
	set_process(false)
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_colors()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_clock_s += delta
	_scroll_y = lerpf(_scroll_y, _target_scroll_y, minf(1.0, delta * 14.0))
	if absf(_scroll_y - _target_scroll_y) < 0.002:
		_scroll_y = _target_scroll_y
	_grid_root.position.y = _scroll_y
	_sync_visible_slots(delta)
	_animate_slots(delta)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE:
		return
	if event.is_echo():
		return
	if event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		_close_grid({})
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
		_pick_index(_selected)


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
					_pick_index(hit)
					_touch_active = false
					return
			_touch_active = false
		return
	var sd := event as InputEventScreenDrag
	if sd and _touch_active:
		if absf(sd.relative.y) > 2.0 or absf(sd.position.y - _touch_last_y) > 8.0:
			_touch_dragged = true
		var px_to_world := _visible_world_height() / maxf(_stage.size.y, 1.0)
		_target_scroll_y = clampf(_target_scroll_y + (sd.position.y - _touch_last_y) * px_to_world, 0.0, _max_scroll_y())
		_touch_last_y = sd.position.y
		get_viewport().set_input_as_handled()
		return
	var mb := event as InputEventMouseButton
	if mb and mb.pressed:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_scroll_y = maxf(0.0, _target_scroll_y - _CELL_H * 0.65)
			get_viewport().set_input_as_handled()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_scroll_y = minf(_max_scroll_y(), _target_scroll_y + _CELL_H * 0.65)
			get_viewport().set_input_as_handled()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var hit := _hit_test_index(mb.position)
			if hit >= 0:
				_selected = hit
				get_viewport().set_input_as_handled()
				_pick_index(hit)
				return
	var mm := event as InputEventMouseMotion
	if mm:
		var hover := _hit_test_index(mm.position)
		if hover >= 0 and hover != _selected:
			_selected = hover


func _open(request: Variant) -> void:
	var req := LinuxStore.as_dict(request)
	_mode = str(req.get("mode", "grid"))
	_games_float = LinuxStore.as_bool(req.get("games_float", false))
	var lib_var: Variant = req.get("library")
	_library = lib_var if lib_var is AndroidServices.Library else null
	_platform_id = str(req.get("platform_id", ""))
	_selected_game_id = str(req.get("selected_game_id", ""))
	_platforms = LinuxStore.as_dict(req.get("platforms", {}))
	var app_var: Variant = req.get("appearance")
	_appearance = app_var if app_var is Appearance else null
	_demo = LinuxStore.as_bool(req.get("demo", false))
	var art_var: Variant = req.get("art")
	_art = art_var if art_var is GameArt else null
	_play_stats = LinuxStore.as_dict(req.get("play_stats", {}))
	_looks.clear()
	_release_all_slots()
	_items = _collect_items()
	_recompute_grid_metrics()

	_selected = 0
	if not _selected_game_id.is_empty():
		for i in _items.size():
			var g: AndroidServices.Game = _items[i]["game"]
			if g.id == _selected_game_id:
				_selected = i
				break

	_scroll_to_selected(true)
	_grid_root.position.y = _scroll_y
	_sync_header()
	_apply_colors()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	set_process(true)
	_stage.grab_focus()
	_sync_visible_slots(0.0)
	_animate_slots(0.0)
	_play_open_anim()


func _close_grid(result: Dictionary) -> void:
	set_process(false)
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_release_all_slots()
	done.emit(result)


func _play_open_anim() -> void:
	if _open_tween:
		_open_tween.kill()
	modulate.a = 0.0
	_open_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_open_tween.tween_property(self, ^"modulate:a", 1.0, 0.22)


func _on_stage_resized() -> void:
	_recompute_grid_metrics()
	_scroll_to_selected(true)
	if is_visible_in_tree():
		_sync_visible_slots(0.0)
		_animate_slots(0.0)


func _recompute_grid_metrics() -> void:
	var vis_w := _visible_world_width()
	_cols = clampi(floori((vis_w - 0.35) / _CELL_W), 3, 5)
	_empty_lbl.visible = _items.is_empty()


func _visible_world_height() -> float:
	return 2.0 * _CAMERA_Z * tan(deg_to_rad(_CAMERA_FOV / 2.0))


func _visible_world_width() -> float:
	var sz := _stage.size
	if sz.x <= 1.0 and get_viewport() != null:
		sz = get_viewport().get_visible_rect().size
	var aspect := sz.x / maxf(sz.y, 1.0) if sz.x > 1.0 else 1.778
	return _visible_world_height() * aspect


func _row_world_y(row: int) -> float:
	var top_y := _visible_world_height() * 0.5 - _CELL_H * 0.60
	return top_y - float(row) * _CELL_H


func _cell_local_pos(idx: int) -> Vector3:
	var row := floori(float(idx) / float(_cols))
	var col := idx % _cols
	var x := (float(col) - float(_cols - 1) * 0.5) * _CELL_W
	var y := _row_world_y(row)
	return Vector3(x, y, 0.0)


func _max_scroll_y() -> float:
	if _items.is_empty():
		return 0.0
	var rows := ceili(float(_items.size()) / float(_cols))
	var vis_rows := _visible_world_height() / _CELL_H
	return maxf(0.0, (float(rows) - vis_rows + 0.35) * _CELL_H)


func _scroll_to_selected(snap := false) -> void:
	if _items.is_empty():
		_target_scroll_y = 0.0
		if snap:
			_scroll_y = 0.0
		return
	var row := floori(float(_selected) / float(_cols))
	var cell_y := _row_world_y(row)
	var half_h := _visible_world_height() * 0.5
	var top_margin := half_h - _CELL_H * 0.60
	var bot_margin := -half_h + _CELL_H * 0.60
	var cur_screen_y := cell_y + _target_scroll_y
	if cur_screen_y > top_margin:
		_target_scroll_y -= cur_screen_y - top_margin
	elif cur_screen_y < bot_margin:
		_target_scroll_y += bot_margin - cur_screen_y
	_target_scroll_y = clampf(_target_scroll_y, 0.0, _max_scroll_y())
	if snap:
		_scroll_y = _target_scroll_y


func _move_selection(delta_idx: int) -> void:
	if _items.is_empty():
		return
	var next := clampi(_selected + delta_idx, 0, _items.size() - 1)
	if next != _selected:
		_selected = next
		Sounds.play(SoundEffects.Cue.GAME)
		_scroll_to_selected(false)


func _hit_test_index(stage_pos: Vector2) -> int:
	var best := -1
	var best_dist := 115.0
	for idx: int in _assigned:
		var slot := _assigned[idx]
		if not slot.root.visible:
			continue
		var proj := _camera.unproject_position(slot.root.global_position)
		var d := proj.distance_to(stage_pos)
		if d < best_dist:
			best_dist = d
			best = idx
	return best


func _release_all_slots() -> void:
	_assigned.clear()
	for slot in _slots:
		slot.hide_slot()


func _sync_visible_slots(_delta: float) -> void:
	if _items.is_empty():
		_release_all_slots()
		return
	var half_h := _visible_world_height() * 0.5 + _CELL_H * 0.8
	var wanted: Array[int] = []
	for i in _items.size():
		var wy := _row_world_y(floori(float(i) / float(_cols))) + _scroll_y
		if wy <= half_h and wy >= -half_h:
			wanted.append(i)

	var keep: Dictionary[int, GridSlot] = {}
	var free_slots: Array[GridSlot] = []
	for idx: int in _assigned:
		var slot := _assigned[idx]
		if idx in wanted:
			keep[idx] = slot
		else:
			slot.hide_slot()
			free_slots.append(slot)
	for s in _slots:
		if s.assigned_idx < 0 and s not in free_slots:
			free_slots.append(s)

	_assigned = keep
	for idx in wanted:
		if _assigned.has(idx):
			continue
		var slot: GridSlot
		if not free_slots.is_empty():
			slot = free_slots.pop_back()
		elif _slots.size() < _MAX_POOL_SLOTS:
			slot = GridSlot.new(_grid_root, _overlay)
			_slots.append(slot)
		else:
			continue
		_assign_slot(slot, idx)
		_assigned[idx] = slot


func _assign_slot(slot: GridSlot, idx: int) -> void:
	var item := _items[idx]
	var g: AndroidServices.Game = item["game"]
	slot.assigned_idx = idx
	slot.game_id = g.id
	slot.focus_weight = 1.0 if idx == _selected else 0.0
	slot.local_pos = _cell_local_pos(idx)
	slot.root.position = slot.local_pos
	slot.root.visible = true
	slot.title_lbl.text = g.title
	slot.title_box.visible = true

	var scene := _model_for_game(g)
	slot.use_model(scene, g.medium)
	_apply_game_label(slot, g)


func _apply_game_label(slot: GridSlot, game: AndroidServices.Game) -> void:
	if slot.active == null:
		return
	var tex := _thumb_for_game(game)
	if tex != null:
		slot.active.show_label(tex)
		return
	var look := _look_for_platform(game.platform_id)
	slot.active.draw_label(game.title, look)
	if _art != null:
		_art.request(game)


func _on_art_changed(change: AndroidServices.ArtChange) -> void:
	if not is_visible_in_tree():
		return
	if change.has_found and _art != null:
		_art.add(change.found)
		for idx: int in _assigned:
			var slot := _assigned[idx]
			if slot.game_id == change.found.game_id:
				var g: AndroidServices.Game = _items[idx]["game"]
				_apply_game_label(slot, g)
				break


func _animate_slots(delta: float) -> void:
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	var mute := Backdrop.palette.mute if Backdrop.palette else Color(0.76, 0.78, 0.82)
	var gel := ConsoleManifest.gel_of(_platform_folder(_platform_id)) if not _platform_id.is_empty() else StudioTokens.NEUTRAL
	if Backdrop.palette != null:
		gel = Backdrop.palette.gel(gel)

	for idx: int in _assigned:
		var slot := _assigned[idx]
		var is_sel := idx == _selected
		var target_w := 1.0 if is_sel else 0.0
		slot.focus_weight = move_toward(slot.focus_weight, target_w, delta * 7.5) if delta > 0.0 else target_w
		var w := slot.focus_weight
		var phase_off := float(idx) * 0.55
		var float_mult := 1.0 if _games_float else 0.0

		var bob := sin(_clock_s * 1.1 + phase_off) * lerpf(_BOB_HEIGHT, _BOB_HEIGHT * 1.2, w) * float_mult
		var base := _cell_local_pos(idx)
		slot.root.position = Vector3(base.x, base.y + bob, _FOCUS_Z * w)
		var sc := lerpf(_BASE_SCALE, _FOCUS_SCALE, w)
		slot.root.scale = Vector3.ONE * sc

		var yaw := sin(_clock_s * (0.95 if is_sel else 0.65) + phase_off) * deg_to_rad(lerpf(2.6, 5.6, w) * float_mult)
		var pitch := cos(_clock_s * 0.6 + phase_off) * deg_to_rad(lerpf(0.9, 1.6, w) * float_mult)
		var anim_basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		slot.holder.transform = Transform3D(anim_basis * slot.pose_basis, Vector3.ZERO)

		var lbl_world := slot.root.global_position + Vector3(0.0, _TITLE_Y_OFFSET * (1.0 + 0.12 * w), 0.0)
		var proj := _camera.unproject_position(lbl_world)
		slot.title_box.reset_size()
		var bsz := slot.title_box.size
		slot.title_box.position = Vector2(proj.x - bsz.x * 0.5, proj.y)
		slot.set_focus_style(is_sel, gel, ink, mute)


func _model_for_game(game: AndroidServices.Game) -> PackedScene:
	if _appearance == null:
		return null
	var plat_var: Variant = _platforms.get(game.platform_id)
	if plat_var is AndroidServices.Platform:
		var plat: AndroidServices.Platform = plat_var
		return _appearance.model_of(game.medium, plat.media)
	return null


func _look_for_platform(platform_id: String) -> ShelfRow.LabelLook:
	if _looks.has(platform_id):
		return _looks[platform_id]
	var out := ShelfRow.LabelLook.new()
	if _appearance != null and _platforms.has(platform_id):
		var plat_var: Variant = _platforms[platform_id]
		if plat_var is AndroidServices.Platform:
			var plat: AndroidServices.Platform = plat_var
			out = _appearance.look(plat, _demo)
	_looks[platform_id] = out
	return out


func _platform_folder(pid: String) -> String:
	if _appearance != null and not pid.is_empty():
		var con := _appearance.console_of(pid)
		if con != null:
			return ConsoleManifest.folder_of(con)
	return pid


func _sync_header() -> void:
	if _mode == "recent":
		_logo.hide()
		_title.show()
		_title.text = "Recently Played"
		_status_lbl.text = "%d recently played" % _items.size()
	else:
		var folder := _platform_folder(_platform_id)
		_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_logo.show_logo(LogoView.Slot.GAMES_TOP, folder)
		var has_logo := _logo.texture != null and _logo.texture.get_width() > 2
		_logo.visible = has_logo
		_title.visible = not has_logo
		if not has_logo:
			_title.text = _platform_name(_platform_id)
		_status_lbl.text = "%d games" % _items.size()


func _apply_colors() -> void:
	var p := Backdrop.palette
	if p == null:
		return
	_status_lbl.add_theme_color_override(&"font_color", p.mute)
	if _env != null and _env.environment != null:
		_env.environment.ambient_light_energy = p.room_light


func _platform_name(pid: String) -> String:
	var p_var: Variant = _platforms.get(pid)
	if p_var is AndroidServices.Platform:
		var plat: AndroidServices.Platform = p_var
		return plat.name
	return pid.to_upper()


func _collect_items() -> Array[Dictionary]:
	return _collect_items_for(_mode, _library, _platform_id, _play_stats)


static func _collect_items_for(
		mode_val: String,
		lib: AndroidServices.Library,
		pid: String,
		stats: Dictionary
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if lib == null:
		return out
	if mode_val == "recent":
		var recent := recent_entries(lib, stats)
		for rec in recent:
			out.append({"game": rec["game"]})
		return out
	for shelf in lib.shelves:
		if shelf.platform_id != pid:
			continue
		for g in shelf.games:
			out.append({"game": g})
		break
	return out


func predict_slot_screen_pos(request: Dictionary, target_game_id: String) -> Dictionary:
	var mode_val := str(request.get("mode", "grid"))
	var lib_var: Variant = request.get("library")
	var lib: AndroidServices.Library = lib_var if lib_var is AndroidServices.Library else null
	var pid := str(request.get("platform_id", ""))
	var stats := LinuxStore.as_dict(request.get("play_stats", {}))
	var items := _collect_items_for(mode_val, lib, pid, stats)
	if items.is_empty():
		return {"ok": false}
	var idx := 0
	for i in items.size():
		var g: AndroidServices.Game = items[i]["game"]
		if g.id == target_game_id:
			idx = i
			break
	var stage_sz := _stage.size
	if stage_sz.x <= 1.0 or stage_sz.y <= 1.0:
		var vp_sz := get_viewport().get_visible_rect().size if get_viewport() != null else Vector2(1280.0, 720.0)
		stage_sz = Vector2(maxf(vp_sz.x, 320.0), maxf(vp_sz.y - 148.0, 200.0))
	var vis_h := _visible_world_height()
	var vis_w := vis_h * (stage_sz.x / maxf(stage_sz.y, 1.0))
	var cols := clampi(floori((vis_w - 0.35) / _CELL_W), 3, 5)
	var row := floori(float(idx) / float(cols))
	var col := idx % cols
	var cell_x := (float(col) - float(cols - 1) * 0.5) * _CELL_W
	var cell_y := vis_h * 0.5 - _CELL_H * 0.60 - float(row) * _CELL_H

	var total_rows := ceili(float(items.size()) / float(cols))
	var vis_rows := vis_h / _CELL_H
	var max_scroll := maxf(0.0, (float(total_rows) - vis_rows + 0.35) * _CELL_H)
	var half_h := vis_h * 0.5
	var top_margin := half_h - _CELL_H * 0.60
	var bot_margin := -half_h + _CELL_H * 0.60
	var scroll := 0.0
	if cell_y < bot_margin:
		scroll = clampf(bot_margin - cell_y, 0.0, max_scroll)
	elif cell_y > top_margin:
		scroll = clampf(scroll - (cell_y - top_margin), 0.0, max_scroll)

	var cam_space := Vector3(cell_x, cell_y + scroll, _FOCUS_Z)
	var depth := _CAMERA_Z - cam_space.z
	var px_per_m := stage_sz.y / (2.0 * depth * tan(deg_to_rad(_CAMERA_FOV * 0.5)))
	var px := Vector2(stage_sz.x * 0.5 + cam_space.x * px_per_m, stage_sz.y * 0.5 - cam_space.y * px_per_m)
	var stage_top := _stage.global_position.y if _stage.size.y > 1.0 else _stage.offset_top
	var stage_left := _stage.global_position.x if _stage.size.x > 1.0 else _stage.offset_left
	return {"ok": true, "screen_pos": Vector2(stage_left, stage_top) + px}


func _thumb_for_game(game: AndroidServices.Game) -> Texture2D:
	if _thumb_cache.has(game.id):
		return _thumb_cache[game.id]
	if _art == null:
		return null
	if _art.has_texture(game):
		var t := _art.texture(game)
		_thumb_cache[game.id] = t
		return t
	var path := _art.art_path(game.id)
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var img := ImageReader._load_image(path)
	if img == null or img.is_empty():
		return null
	var tex := ImageTexture.create_from_image(img)
	_thumb_cache[game.id] = tex
	return tex


static func recent_entries(library: AndroidServices.Library, stats_map: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if library == null:
		return out
	for g in library.games:
		var rec := LinuxStore.as_dict(stats_map.get(g.id, {}))
		var ts := LinuxStore.as_int(rec.get("last_played_at", 0))
		if ts > 0:
			out.append({
				"game": g,
				"last_played_at": ts,
				"playtime_s": LinuxStore.as_int(rec.get("playtime_s", 0)),
				"plays": LinuxStore.as_int(rec.get("plays", 0)),
			})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return LinuxStore.as_int(a["last_played_at"]) > LinuxStore.as_int(b["last_played_at"])
	)
	return out


static func _is_key_pressed(event: InputEvent, keycode: Key) -> bool:
	var key := event as InputEventKey
	return key != null and key.pressed and not key.echo and key.keycode == keycode


func _pick_index(idx: int) -> void:
	if idx < 0 or idx >= _items.size():
		return
	var g: AndroidServices.Game = _items[idx]["game"]
	Sounds.play(SoundEffects.Cue.SELECT)
	var from_screen_pos := Vector2.ZERO
	var has_origin := false
	if _assigned.has(idx):
		var slot := _assigned[idx]
		from_screen_pos = _stage.global_position + _camera.unproject_position(slot.root.global_position)
		has_origin = true
	_close_grid({
		"action": "jump",
		"platform_id": g.platform_id,
		"game_id": g.id,
		"from_screen_pos": from_screen_pos,
		"has_origin": has_origin,
	})

# SPDX-License-Identifier: GPL-3.0-or-later
class_name LibraryCleanupScreen
extends Page
## Library cleanup & organization: Name Cleaner, Duplicate Finder, and In-Launcher ROM Deletion.

var android: AndroidServices = Android
var library: AndroidServices.Library
var _card: SatinPanel.Backing
var _mode := "duplicates"
var _single_mode := false
var _report: Dictionary = {}
var _checked_deletes: Dictionary = {}
var _dup_entries: Dictionary = {}
var _confirm_bulk := false

@onready var _panel: MarginContainer = %Panel
@onready var _title: Label = %Title
@onready var _dups_tab: Button = %DupsTab
@onready var _names_tab: Button = %NamesTab
@onready var _auto_select_btn: GlyphButton = %AutoSelectBtn
@onready var _clean_all_btn: GlyphButton = %CleanAllBtn
@onready var _status_lbl: Label = %StatusLabel
@onready var _confirm_row: HBoxContainer = %ConfirmRow
@onready var _confirm_lbl: Label = %ConfirmLabel
@onready var _confirm_delete_btn: GlyphButton = %ConfirmDeleteBtn
@onready var _cancel_confirm_btn: GlyphButton = %CancelConfirmBtn
@onready var _list_box: VBoxContainer = %CleanupList
@onready var _close_btn: GlyphButton = %CloseBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_colors()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or phase != Phase.LIVE:
		return
	if event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		if _confirm_bulk:
			_on_cancel_bulk_delete_pressed()
			return
		Sounds.play(SoundEffects.Cue.BACK)
		done.emit(&"applied" if library != null else &"close")


func _open(request: Variant) -> void:
	var req := LinuxStore.as_dict(request)
	_mode = str(req.get("mode", "duplicates"))
	_single_mode = LinuxStore.as_bool(req.get("single_mode", false))
	_confirm_bulk = false
	library = null
	_refresh_report()
	_apply_colors()
	_close_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _apply_colors() -> void:
	var p := Backdrop.palette
	if p == null:
		return
	_status_lbl.add_theme_color_override(&"font_color", p.mute)
	_confirm_lbl.add_theme_color_override(&"font_color", p.ink)


func _refresh_report() -> void:
	_report = android.cleanup_report() if android != null else {"name_candidates": [], "duplicates": []}
	_reset_auto_selection()
	_sync_header()
	_rebuild_list()


func _reset_auto_selection() -> void:
	_checked_deletes.clear()
	_dup_entries.clear()
	for grp_var: Variant in LinuxStore.as_array(_report.get("duplicates", [])):
		var grp := LinuxStore.as_dict(grp_var)
		for e_var: Variant in LinuxStore.as_array(grp.get("entries", [])):
			var e := LinuxStore.as_dict(e_var)
			var gid := str(e.get("game_id", ""))
			if not gid.is_empty():
				_dup_entries[gid] = e
				_checked_deletes[gid] = LinuxStore.as_bool(e.get("auto_delete", false))


func _selected_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for gid_var: Variant in _checked_deletes.keys():
		if LinuxStore.as_bool(_checked_deletes[gid_var]):
			out.append(str(gid_var))
	return out


func _selected_total_bytes(ids: PackedStringArray) -> int:
	var total := 0
	var known := false
	for gid: String in ids:
		var e := LinuxStore.as_dict(_dup_entries.get(gid, {}))
		var sz := LinuxStore.as_int(e.get("size_bytes", -1), -1)
		if sz >= 0:
			total += sz
			known = true
	return total if known else -1


func _sync_header() -> void:
	_title.text = "Duplicate Finder" if _mode == "duplicates" else "Name Cleaner"
	_dups_tab.visible = not _single_mode
	_names_tab.visible = not _single_mode
	_dups_tab.disabled = _mode == "duplicates"
	_names_tab.disabled = _mode == "names"
	if _mode == "duplicates":
		var dups := LinuxStore.as_array(_report.get("duplicates", []))
		var picked := _selected_ids()
		_auto_select_btn.visible = not dups.is_empty()
		_clean_all_btn.visible = not dups.is_empty()
		_clean_all_btn.text = "Clean All (%d)" % picked.size()
		_clean_all_btn.disabled = picked.is_empty()
		_confirm_row.visible = _confirm_bulk and not picked.is_empty()
		if _confirm_row.visible:
			var sz := _selected_total_bytes(picked)
			var sz_txt := " (%s)" % LinuxCleanup.format_size(sz) if sz >= 0 else ""
			_confirm_lbl.text = "Permanently delete %d marked ROM(s)%s from disk?" % [picked.size(), sz_txt]
		_status_lbl.text = "%d duplicate group(s) · %d file(s) marked for cleanup" % [dups.size(), picked.size()]
	else:
		var cands := LinuxStore.as_array(_report.get("name_candidates", []))
		_auto_select_btn.visible = false
		_confirm_row.visible = false
		_clean_all_btn.visible = not cands.is_empty()
		_clean_all_btn.text = "Clean All"
		_clean_all_btn.disabled = cands.is_empty()
		_status_lbl.text = "%d titles can be tidied" % cands.size()


func _rebuild_list() -> void:
	for ch: Node in _list_box.get_children():
		ch.queue_free()
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	var mute := Backdrop.palette.mute if Backdrop.palette else Color(0.75, 0.75, 0.75)

	if _mode == "duplicates":
		var dups := LinuxStore.as_array(_report.get("duplicates", []))
		if dups.is_empty():
			_add_empty_note("No duplicate games detected.", mute)
			return
		for grp_var: Variant in dups:
			var grp := LinuxStore.as_dict(grp_var)
			var hdr := Label.new()
			var match_tag := " · Exact size match" if LinuxStore.as_bool(grp.get("exact_size_match", false)) else ""
			hdr.text = "[%s] %s%s" % [str(grp.get("platform_id", "")).to_upper(), str(grp.get("title", "")), match_tag]
			hdr.add_theme_font_size_override(&"font_size", 16)
			hdr.add_theme_color_override(&"font_color", ink)
			_list_box.add_child(hdr)

			for e_var: Variant in LinuxStore.as_array(grp.get("entries", [])):
				var e := LinuxStore.as_dict(e_var)
				var gid := str(e.get("game_id", ""))
				var row := HBoxContainer.new()
				row.add_theme_constant_override(&"separation", 10)

				var check := CheckBox.new()
				check.button_pressed = LinuxStore.as_bool(_checked_deletes.get(gid, false))
				check.tooltip_text = "Mark to delete: %s" % str(e.get("file_path", ""))
				check.toggled.connect(_on_dup_toggled.bind(gid))
				row.add_child(check)

				var path_lbl := Label.new()
				path_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				path_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				path_lbl.text = "%s (%s)" % [
					str(e.get("file_path", "")),
					LinuxCleanup.format_size(LinuxStore.as_int(e.get("size_bytes", -1), -1)),
				]
				path_lbl.tooltip_text = str(e.get("file_path", ""))
				path_lbl.add_theme_font_size_override(&"font_size", 13)
				path_lbl.add_theme_color_override(&"font_color", mute)
				row.add_child(path_lbl)

				var hint_lbl := Label.new()
				var recommended_keep := LinuxStore.as_bool(e.get("recommended_keep", false))
				hint_lbl.text = str(e.get("hint", "Keep" if recommended_keep else "Delete"))
				hint_lbl.add_theme_font_size_override(&"font_size", 13)
				hint_lbl.add_theme_color_override(&"font_color", ink if recommended_keep else mute)
				row.add_child(hint_lbl)
				_list_box.add_child(row)
	else:
		var cands := LinuxStore.as_array(_report.get("name_candidates", []))
		if cands.is_empty():
			_add_empty_note("All display titles are already clean.", mute)
			return
		for cand_var: Variant in cands:
			var cand := LinuxStore.as_dict(cand_var)
			var gid := str(cand.get("game_id", ""))
			var cleaned := str(cand.get("cleaned_title", ""))
			var row := HBoxContainer.new()
			row.add_theme_constant_override(&"separation", 10)
			var lbl := Label.new()
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			lbl.text = "[%s] %s  →  %s" % [
				str(cand.get("platform_id", "")).to_upper(),
				str(cand.get("current_title", "")),
				cleaned,
			]
			lbl.add_theme_font_size_override(&"font_size", 14)
			lbl.add_theme_color_override(&"font_color", ink)
			row.add_child(lbl)

			var apply_btn := Button.new()
			apply_btn.text = "Clean"
			apply_btn.pressed.connect(_on_clean_one.bind(gid, cleaned))
			row.add_child(apply_btn)
			_list_box.add_child(row)


func _add_empty_note(msg: String, color: Color) -> void:
	var lbl := Label.new()
	lbl.text = msg
	lbl.add_theme_font_size_override(&"font_size", 16)
	lbl.add_theme_color_override(&"font_color", color)
	_list_box.add_child(lbl)


func _on_dup_toggled(pressed: bool, game_id: String) -> void:
	_checked_deletes[game_id] = pressed
	_confirm_bulk = false
	_sync_header()


func _on_auto_select_pressed() -> void:
	_confirm_bulk = false
	_reset_auto_selection()
	_sync_header()
	_rebuild_list()


func _on_clean_one(game_id: String, cleaned: String) -> void:
	var res := await android.rename_game(AndroidServices.Game.new({"id": game_id}), cleaned)
	if res.ok:
		Sounds.play(SoundEffects.Cue.SELECT)
		var cur := await android.current_library()
		if cur.ok:
			library = cur.library
		_refresh_report()


func _on_clean_all_pressed() -> void:
	if _mode == "duplicates":
		var picked := _selected_ids()
		if picked.is_empty():
			return
		_confirm_bulk = true
		_sync_header()
		_confirm_delete_btn.grab_focus()
		return
	var cands := LinuxStore.as_array(_report.get("name_candidates", []))
	for cand_var: Variant in cands:
		var cand := LinuxStore.as_dict(cand_var)
		var gid := str(cand.get("game_id", ""))
		await android.rename_game(AndroidServices.Game.new({"id": gid}), str(cand.get("cleaned_title", "")))
	Sounds.play(SoundEffects.Cue.SELECT)
	var cur := await android.current_library()
	if cur.ok:
		library = cur.library
	_refresh_report()


func _on_confirm_bulk_delete_pressed() -> void:
	var picked := _selected_ids()
	_confirm_bulk = false
	if picked.is_empty():
		_sync_header()
		return
	var res := await android.delete_games_batch(picked)
	if res.ok:
		Sounds.play(SoundEffects.Cue.BACK)
		library = res.library
		_refresh_report()
	else:
		Sounds.play(SoundEffects.Cue.ERROR)
		_sync_header()
		_status_lbl.text = "Failed to delete marked files."


func _on_cancel_bulk_delete_pressed() -> void:
	_confirm_bulk = false
	_sync_header()
	_cancel_confirm_btn.release_focus()
	_clean_all_btn.grab_focus()


func _on_dups_tab_pressed() -> void:
	_mode = "duplicates"
	_confirm_bulk = false
	_sync_header()
	_rebuild_list()


func _on_names_tab_pressed() -> void:
	_mode = "names"
	_confirm_bulk = false
	_sync_header()
	_rebuild_list()


func _on_close_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"applied" if library != null else &"close")

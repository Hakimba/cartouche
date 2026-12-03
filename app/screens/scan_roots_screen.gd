# SPDX-License-Identifier: GPL-3.0-or-later
class_name ScanRootsScreen
extends Page
## One-sweep ES-DE ROM folder setup & folder-structure creator backed by Cartouche's Studio card.

const _ACTION_HEIGHT := 54.0

var android: AndroidServices = Android
var library: AndroidServices.Library

var _roots := PackedStringArray()
var _has_preview := false
var _card: SatinPanel.Backing
var _scan_popup: ScanPopup

@onready var _panel: Control = %Panel
@onready var _roots_label: Label = %RootsLabel
@onready var _status_label: Label = %StatusLabel
@onready var _add_scan_btn: GlyphButton = %AddScanBtn
@onready var _create_folders_btn: GlyphButton = %CreateFoldersBtn
@onready var _rescan_btn: GlyphButton = %RescanBtn
@onready var _clear_btn: GlyphButton = %ClearBtn
@onready var _back_btn: GlyphButton = %BackBtn
@onready var _apply_btn: GlyphButton = %ApplyBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()
	for btn: Button in [_add_scan_btn, _create_folders_btn, _rescan_btn, _clear_btn, _back_btn, _apply_btn]:
		btn.custom_minimum_size.y = _ACTION_HEIGHT
	_scan_popup = ScanPopup.new()
	add_child(_scan_popup)
	if android != null and android.has_signal(&"scan_progress"):
		android.scan_progress.connect(_on_scan_progress)
	_wire_focus()


func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and phase == Phase.LIVE and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		_cancel()


func _open(_request: Variant) -> void:
	library = null
	_has_preview = false
	_scan_popup.hide_popup()
	_roots = android.rom_roots()
	_refresh_labels("Pick a ROMs root folder to auto-detect consoles & cores, or create standard ES-DE folders.")
	_add_scan_btn.grab_focus()
	if not _roots.is_empty():
		_refresh_preview(false)


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _wire_focus() -> void:
	var vertical: Array[Control] = [_add_scan_btn, _create_folders_btn, _rescan_btn]
	for i in vertical.size():
		var btn: Control = vertical[i]
		if i > 0:
			btn.focus_neighbor_top = btn.get_path_to(vertical[i - 1])
		else:
			btn.focus_neighbor_top = btn.get_path_to(btn)
		btn.focus_neighbor_bottom = btn.get_path_to(vertical[i + 1] if i + 1 < vertical.size() else _apply_btn)
		btn.focus_neighbor_left = btn.get_path_to(btn)
		btn.focus_neighbor_right = btn.get_path_to(btn)

	_clear_btn.focus_neighbor_top = _clear_btn.get_path_to(_rescan_btn)
	_clear_btn.focus_neighbor_bottom = _clear_btn.get_path_to(_clear_btn)
	_clear_btn.focus_neighbor_left = _clear_btn.get_path_to(_clear_btn)
	_clear_btn.focus_neighbor_right = _clear_btn.get_path_to(_back_btn)

	_back_btn.focus_neighbor_top = _back_btn.get_path_to(_rescan_btn)
	_back_btn.focus_neighbor_bottom = _back_btn.get_path_to(_back_btn)
	_back_btn.focus_neighbor_left = _back_btn.get_path_to(_clear_btn)
	_back_btn.focus_neighbor_right = _back_btn.get_path_to(_apply_btn)

	_apply_btn.focus_neighbor_top = _apply_btn.get_path_to(_rescan_btn)
	_apply_btn.focus_neighbor_bottom = _apply_btn.get_path_to(_apply_btn)
	_apply_btn.focus_neighbor_left = _apply_btn.get_path_to(_back_btn)
	_apply_btn.focus_neighbor_right = _apply_btn.get_path_to(_apply_btn)


func _refresh_labels(status_msg: String) -> void:
	if _roots.is_empty():
		_roots_label.text = "Saved root folders: none yet"
	else:
		var shown_lines: Array[String] = []
		for r: String in _roots:
			shown_lines.append(r.uri_decode().get_file() if r.begins_with("content://") else r)
		_roots_label.text = "Saved root folders:\n" + "\n".join(shown_lines)
	_status_label.text = status_msg
	_rescan_btn.disabled = _roots.is_empty()
	_clear_btn.disabled = _roots.is_empty()
	_apply_btn.disabled = _roots.is_empty() and not _has_preview


func _refresh_preview(focus_apply: bool) -> void:
	await busy_while(func() -> void:
		_scan_popup.show_scanning("Checking folders for ROMs…")
		var preview := await android.preview_rom_roots(_roots)
		_scan_popup.hide_popup()
		_has_preview = true
		var msg := _format_summary(preview)
		_refresh_labels(msg)
		if focus_apply and not _apply_btn.disabled:
			_apply_btn.grab_focus())


func _format_summary(preview: Dictionary) -> String:
	var summary := LinuxStore.as_array(preview.get("summary", []))
	var total := LinuxStore.as_int(preview.get("total_games", 0))
	if summary.is_empty():
		return "No games found in the selected root folders yet."
	var lines: Array[String] = []
	lines.append("Found %d console(s), %d game(s):" % [summary.size(), total])
	var shown := mini(summary.size(), 6)
	for i in shown:
		var item := LinuxStore.as_dict(summary[i])
		var pid := str(item.get("platform_id", ""))
		var games := LinuxStore.as_int(item.get("games", 0))
		var player_id := str(item.get("player_id", ""))
		var emu_tag := player_id.get_slice(".", player_id.get_slice_count(".") - 1) if not player_id.is_empty() else "no core found"
		lines.append("• %s: %d game(s) [%s]" % [pid.to_upper(), games, emu_tag])
	if summary.size() > shown:
		lines.append("• ...and %d more console(s)" % [summary.size() - shown])
	return "\n".join(lines)


func _on_add_scan_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	await busy_while(func() -> void:
		var picked := await android.pick_folder()
		var chosen := picked.folder.uri if not picked.folder.uri.is_empty() else picked.folder.path
		if not picked.ok or chosen.is_empty():
			return
		if not (chosen in _roots):
			_roots.append(chosen)
		_scan_popup.show_scanning("Checking selected folder for ROMs…")
		var preview := await android.preview_rom_roots(_roots)
		_scan_popup.hide_popup()
		_has_preview = true
		_refresh_labels(_format_summary(preview))
		if LinuxStore.as_int(preview.get("total_games", 0)) > 0:
			_apply_btn.grab_focus())


func _on_create_folders_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	await busy_while(func() -> void:
		var picked := await android.pick_writable_folder()
		var chosen := picked.folder.uri if not picked.folder.uri.is_empty() else picked.folder.path
		if not picked.ok or chosen.is_empty():
			return
		var res := await android.create_esde_folders(chosen)
		if not LinuxStore.as_bool(res.get("ok", false)):
			_refresh_labels(str(res.get("detail", "Could not create ES-DE folders.")))
			return
		var target := str(res.get("root", chosen))
		if not (target in _roots):
			_roots.append(target)
		var created := LinuxStore.as_int(res.get("created", 0))
		var existing := LinuxStore.as_int(res.get("existing", 0))
		_has_preview = true
		var shown := target.uri_decode().get_file() if target.begins_with("content://") else target
		_refresh_labels("ES-DE folder structure ready in %s\n(%d created, %d already existed)." % [
			shown, created, existing])
		_rescan_btn.grab_focus())


func _on_rescan_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	await _refresh_preview(true)


func _on_clear_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	_roots = PackedStringArray()
	_has_preview = true
	_refresh_labels("Cleared saved root folders. Press Apply to remove root-scanned shelves, or Add to pick a folder.")
	_add_scan_btn.grab_focus()


func _on_back_pressed() -> void:
	_cancel()


func _on_apply_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	await busy_while(func() -> void:
		_scan_popup.show_scanning("Scanning ROMs into your library…")
		var answer := await android.apply_rom_roots(_roots)
		_scan_popup.hide_popup()
		if answer.ok:
			library = answer.library
			done.emit(&"applied")
		else:
			_refresh_labels("Could not apply scanned library: %s" % answer.detail))


func _on_scan_progress(info: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	var msg := str(info.get("message", ""))
	if LinuxStore.as_bool(info.get("running", false)):
		_scan_popup.show_scanning(msg)
	else:
		_scan_popup.hide_popup()


func _cancel() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	done.emit(&"")

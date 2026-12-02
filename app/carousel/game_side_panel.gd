# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameSidePanel
extends Control
## Side panel shown on the Games screen displaying Game Name, Release Date,
## Developer/Publisher/Genre, Last Played, Total Playtime, Completion Progress,
## Recent Earned Achievement, and Locked Achievements list.

const _CARD_RADIUS := 22.0
const _MAX_LOCKED_ROWS := 40

var _backing: SatinPanel.Backing
var _current_game_id := ""
var _slide_tween: Tween

@onready var _panel: MarginContainer = %Panel
@onready var _title: Label = %GameTitle
@onready var _meta: Label = %MetaLine
@onready var _stats: Label = %StatsLine
@onready var _ra_summary: Label = %RaSummary
@onready var _ra_progress: ProgressBar = %RaProgress
@onready var _recent_heading: Label = %RecentHeading
@onready var _recent_label: Label = %RecentLabel
@onready var _locked_header: Label = %LockedHeader
@onready var _locked_scroll: ScrollContainer = %LockedScroll
@onready var _locked_list: VBoxContainer = %LockedList


func _ready() -> void:
	_backing = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_backing)
	_place_backing()
	hide()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_apply_palette_colors()


func set_gel(color: Color) -> void:
	if _backing:
		_backing.tint = color


func is_pointer_inside() -> bool:
	return visible and _panel.get_global_rect().has_point(get_viewport().get_mouse_position())


func current_game_id() -> String:
	return _current_game_id


func show_animated() -> void:
	if visible and modulate.a >= 0.99:
		return
	if _slide_tween:
		_slide_tween.kill()
	show()
	modulate.a = 0.0
	position.x = 34.0
	_slide_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_slide_tween.tween_property(self, ^"modulate:a", 1.0, 0.24)
	_slide_tween.tween_property(self, ^"position:x", 0.0, 0.26)


func hide_cleanly() -> void:
	if _slide_tween:
		_slide_tween.kill()
	position.x = 0.0
	modulate.a = 1.0
	hide()


func show_snapshot(game: AndroidServices.Game, snapshot: Dictionary) -> void:
	_current_game_id = game.id
	_render(game, snapshot, true)


func apply_loaded_details(details: Dictionary) -> void:
	var gid := str(details.get("game_id", ""))
	if gid.is_empty() or gid != _current_game_id:
		return
	_render(null, details, false)


func _place_backing() -> void:
	if _backing:
		_backing.place(Rect2(Vector2.ZERO, _panel.size), _CARD_RADIUS)


func _apply_palette_colors() -> void:
	var p := Backdrop.palette
	if p == null:
		return
	# _title is a StudioLabel (keeps Godot's built-in glyphs transparent and reads theme color itself).
	_recent_heading.add_theme_color_override(&"font_color", p.ink)
	_locked_header.add_theme_color_override(&"font_color", p.ink)
	for lbl: Label in [_meta, _stats, _ra_summary, _recent_label]:
		lbl.add_theme_color_override(&"font_color", p.mute)


func _render(game: AndroidServices.Game, data: Dictionary, is_snapshot: bool) -> void:
	var title_text := str(data.get("title", game.title if game else ""))
	_title.text = title_text

	var ra := LinuxStore.as_dict(data.get("ra", {}))
	var released := str(data.get("released", "")).strip_edges()
	var dev := str(ra.get("developer", "")).strip_edges()
	var genre := str(ra.get("genre", "")).strip_edges()
	var meta_parts: Array[String] = []
	meta_parts.append("Date Made: %s" % (released if not released.is_empty() else "Unknown"))
	if not dev.is_empty():
		meta_parts.append(dev)
	if not genre.is_empty():
		meta_parts.append(genre)
	if dev.is_empty() and game != null and not game.regions.is_empty():
		meta_parts.append(", ".join(game.regions))
	_meta.text = " · ".join(meta_parts)

	var last_played := format_last_played(LinuxStore.as_int(data.get("last_played_at", 0)))
	var total_time := format_duration(LinuxStore.as_int(data.get("playtime_s", 0)))
	var plays := LinuxStore.as_int(data.get("plays", 0))
	var play_word := "play" if plays == 1 else "plays"
	_stats.text = "Last Play: %s  ·  Total Time: %s (%d %s)" % [last_played, total_time, plays, play_word]

	_render_retro_achievements(ra, is_snapshot)
	_apply_palette_colors()


func _render_retro_achievements(ra: Dictionary, is_snapshot: bool) -> void:
	_clear_locked_rows()
	var ra_ok := LinuxStore.as_bool(ra.get("ok", false))
	var status := str(ra.get("status", ""))
	if not ra_ok:
		_ra_progress.visible = false
		if is_snapshot or status.is_empty():
			_ra_summary.text = "RetroAchievements: checking…"
			_recent_label.text = "Loading recent achievement…"
			_locked_header.text = "Locked Achievements"
		elif status == "no_ra_credentials":
			_ra_summary.text = "RetroAchievements: sign in via Settings"
			_recent_label.text = "None (not signed in)"
			_locked_header.text = "Locked Achievements"
		elif status == "no_ra_match" or status == "no_ra_platform":
			_ra_summary.text = "RetroAchievements: no set matched"
			_recent_label.text = "None"
			_locked_header.text = "Locked Achievements (0)"
		else:
			_ra_summary.text = "RetroAchievements: %s" % str(ra.get("error", "offline"))
			_recent_label.text = "Unavailable offline"
			_locked_header.text = "Locked Achievements"
		return

	var total := LinuxStore.as_int(ra.get("num_achievements", 0))
	var earned := LinuxStore.as_int(ra.get("num_awarded", 0))
	var pts_earned := LinuxStore.as_int(ra.get("points_earned", 0))
	var pts_total := LinuxStore.as_int(ra.get("points_total", 0))
	var pct := roundi(100.0 * float(earned) / float(maxi(1, total))) if total > 0 else 0
	var award_raw := _clean_text(ra.get("highest_award_kind", ""))
	var award := award_raw.capitalize() if not award_raw.is_empty() else ""
	var badge := " · ★ %s" % award if not award.is_empty() else ""
	_ra_summary.text = "RA: %d/%d (%d%%) · %d/%d pts%s" % [earned, total, pct, pts_earned, pts_total, badge]
	_ra_progress.visible = total > 0
	_ra_progress.max_value = float(maxi(1, total))
	_ra_progress.value = float(earned)

	var recent := LinuxStore.as_dict(ra.get("recent_achievement", {}))
	if recent.is_empty():
		_recent_label.text = "None unlocked yet"
	else:
		var mode := "Hardcore" if LinuxStore.as_bool(recent.get("hardcore", false)) else "Softcore"
		var r_date := format_ra_date(str(recent.get("date_earned", "")))
		_recent_label.text = "★ %s (%d pts · %s · %s)\n%s" % [
			str(recent.get("title", "")),
			LinuxStore.as_int(recent.get("points", 0)),
			mode,
			r_date,
			str(recent.get("description", "")),
		]

	var locked := LinuxStore.as_array(ra.get("locked_achievements", []))
	_locked_header.text = "Locked Achievements (%d)" % locked.size()
	if locked.is_empty():
		var all_done := Label.new()
		all_done.text = "All achievements unlocked!" if total > 0 else "No achievements in set."
		all_done.theme_type_variation = &"ScreenText"
		all_done.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		all_done.add_theme_font_size_override(&"font_size", 13)
		_locked_list.add_child(all_done)
		return

	var shown := mini(locked.size(), _MAX_LOCKED_ROWS)
	var ink := Backdrop.palette.ink if Backdrop.palette else Color.WHITE
	var mute := Backdrop.palette.mute if Backdrop.palette else Color(0.8, 0.8, 0.8)
	for i in shown:
		var ach := LinuxStore.as_dict(locked[i])
		var row_box := VBoxContainer.new()
		row_box.add_theme_constant_override(&"separation", 2)
		var ach_type := _clean_text(ach.get("type", ""))
		var type_tag := " [%s]" % ach_type.capitalize() if not ach_type.is_empty() else ""
		var title_lbl := Label.new()
		title_lbl.text = "• %s (%d pts)%s" % [str(ach.get("title", "")), LinuxStore.as_int(ach.get("points", 0)), type_tag]
		title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title_lbl.add_theme_font_size_override(&"font_size", 14)
		title_lbl.add_theme_color_override(&"font_color", ink)
		row_box.add_child(title_lbl)

		var desc_lbl := Label.new()
		desc_lbl.text = "  %s" % str(ach.get("description", ""))
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.add_theme_font_size_override(&"font_size", 12)
		desc_lbl.add_theme_color_override(&"font_color", mute)
		row_box.add_child(desc_lbl)
		_locked_list.add_child(row_box)

	if locked.size() > shown:
		var more_lbl := Label.new()
		more_lbl.text = "...and %d more locked" % [locked.size() - shown]
		more_lbl.add_theme_font_size_override(&"font_size", 12)
		more_lbl.add_theme_color_override(&"font_color", mute)
		_locked_list.add_child(more_lbl)
	_locked_scroll.scroll_vertical = 0


func _clear_locked_rows() -> void:
	for ch: Node in _locked_list.get_children():
		ch.queue_free()


static func format_duration(total_s: int) -> String:
	if total_s <= 0:
		return "0m"
	if total_s < 60:
		return "%ds" % total_s
	var mins := floori(float(total_s) / 60.0)
	var hrs := floori(float(mins) / 60.0)
	var rem_mins := mins % 60
	if hrs > 0:
		return "%dh %dm" % [hrs, rem_mins] if rem_mins > 0 else "%dh" % hrs
	return "%dm" % mins


static func format_last_played(unix_ts: int, now_unix: int = -1) -> String:
	if unix_ts <= 0:
		return "Never"
	var now := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	var diff := maxi(0, now - unix_ts)
	if diff < 60:
		return "Just now"
	if diff < 3600:
		return "%dm ago" % floori(float(diff) / 60.0)
	if diff < 86400:
		return "%dh ago" % floori(float(diff) / 3600.0)
	var days := floori(float(diff) / 86400.0)
	if days < 7:
		return "%dd ago" % days
	var dt := Time.get_datetime_dict_from_unix_time(unix_ts)
	return "%04d-%02d-%02d" % [
		LinuxStore.as_int(dt.get("year", 0)),
		LinuxStore.as_int(dt.get("month", 0)),
		LinuxStore.as_int(dt.get("day", 0)),
	]


static func format_ra_date(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.length() >= 10:
		return clean.left(10)
	return clean


static func _clean_text(v: Variant) -> String:
	if v == null:
		return ""
	var s := str(v).strip_edges()
	if s == "<null>" or s.to_lower() == "null":
		return ""
	return s

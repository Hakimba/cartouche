# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerMarks
extends RefCounted
## The small marks of the shelf of boxes, drawn on a 24-unit square: the arrow of a game only on the server, the clock
## of one waiting, the ring of one downloading, the tick of one downloaded, the bang of a failure, the lock of a game
## that cannot come; a game's state as its title shows it ([method draw_state]).

enum Mark { NONE, ARROW, CLOCK, RING, CHECK, BANG, LOCK }

const RED := Color("#c62828")
const GREEN := Color("#1f9a52")
const GREY := Color("#8f877c")
## The ring round a chosen game's mark, and its width.
const CHOSEN := Color("#f2a51a")
const _CHOSEN_WIDTH := 2.0
const _POINTS := 32


## How a game in a state shows on the shelf: the mark before its title, in its colour; the line under the title, its
## words, the same mark when [member on_line], and what A and X do there; what A says when it does nothing.
class Look:
	var mark: Mark
	var ink: Color
	var on_line: bool
	var text: String
	var act: String
	var cancel: String
	var said: String

	func _init(shown: Mark, color: Color, lined: bool, words: String, a: String, x: String, a_says: String) -> void:
		mark = shown
		ink = color
		on_line = lined
		text = words
		act = a
		cancel = x
		said = a_says


## How a game in [param state] shows, in the language shown.
static func look(state: StringName) -> Look:
	var ink := Backdrop.palette.ink
	match state:
		&"":
			return Look.new(Mark.ARROW, ink, false, "", TranslationServer.translate("Download"), "", "")
		&"waiting":
			return Look.new(Mark.CLOCK, ink, true, TranslationServer.translate("Waiting"), "",
				TranslationServer.translate("Cancel"), TranslationServer.translate("Waiting. X to remove it."))
		&"running":
			return Look.new(Mark.RING, ink, false, TranslationServer.translate("Downloading"), "",
				TranslationServer.translate("Cancel"), TranslationServer.translate("Downloading. X to stop it."))
		&"ready":
			return Look.new(Mark.CHECK, GREEN, false, "", TranslationServer.translate("Put in my games"), "", "")
		&"put_in":
			return Look.new(Mark.CHECK, GREEN, true, TranslationServer.translate("In your games"), "", "",
				TranslationServer.translate("Already in your {console} games"))
		&"failed":
			return Look.new(Mark.BANG, RED, true, TranslationServer.translate("Failed"), TranslationServer.translate("Retry"),
				"", "")
		_:
			return Look.new(Mark.LOCK, GREY, true, TranslationServer.translate("Unavailable"), "", "", "")


## Draws [param mark] in [param color] on the square [param box] of [param canvas]; a ring [param done] percent full.
static func draw(canvas: CanvasItem, mark: Mark, box: Rect2, color: Color, done := 0) -> void:
	var k := box.size.x / 24.0
	match mark:
		Mark.ARROW:
			canvas.draw_line(_at(box, 12.0, 4.5), _at(box, 12.0, 15.5), color, 2.6 * k, true)
			var head := PackedVector2Array([_at(box, 7.4, 10.9), _at(box, 12.0, 15.5), _at(box, 16.6, 10.9)])
			canvas.draw_polyline(head, color, 2.6 * k, true)
			canvas.draw_line(_at(box, 5.5, 19.5), _at(box, 18.5, 19.5), color, 2.6 * k, true)
		Mark.CLOCK:
			canvas.draw_arc(_at(box, 12.0, 12.0), 9.0 * k, 0.0, TAU, _POINTS, color, 2.4 * k, true)
			var hand := PackedVector2Array([_at(box, 12.0, 7.0), _at(box, 12.0, 12.4), _at(box, 15.4, 14.4)])
			canvas.draw_polyline(hand, color, 2.4 * k, true)
		Mark.RING:
			# Its track, then how far the download is, from the top, round-ended.
			var centre := box.get_center()
			var radius := 13.0 / 32.0 * box.size.x
			var width := 4.0 / 32.0 * box.size.x
			canvas.draw_arc(centre, radius, 0.0, TAU, _POINTS, Color(color, color.a * 0.15), width, true)
			var to := -PI / 2.0 + TAU * done / 100.0
			if done > 0:
				canvas.draw_arc(centre, radius, -PI / 2.0, to, _POINTS, color, width, true)
				for end: float in [-PI / 2.0, to]:
					canvas.draw_circle(centre + Vector2.from_angle(end) * radius, width / 2.0, color, true, -1.0, true)
		Mark.CHECK:
			var tick := PackedVector2Array([_at(box, 5.0, 12.5), _at(box, 9.4, 16.9), _at(box, 19.0, 7.6)])
			canvas.draw_polyline(tick, color, 3.0 * k, true)
		Mark.BANG:
			canvas.draw_line(_at(box, 12.0, 5.0), _at(box, 12.0, 14.0), color, 3.2 * k, true)
			canvas.draw_circle(_at(box, 12.0, 19.0), 1.9 * k, color, true, -1.0, true)
		Mark.LOCK:
			var body := StyleBoxFlat.new()
			body.bg_color = color
			body.set_corner_radius_all(roundi(2.5 * k))
			body.anti_aliasing = true
			canvas.draw_style_box(body, Rect2(_at(box, 4.5, 10.5), Vector2(15.0, 11.0) * k))
			canvas.draw_arc(_at(box, 12.0, 8.0), 4.0 * k, PI, TAU, _POINTS, color, 2.4 * k, true)
			for x: float in [8.0, 16.0]:
				canvas.draw_line(_at(box, x, 8.0), _at(box, x, 10.5), color, 2.4 * k, true)


## Draws in the square [param room] of [param canvas] the mark of a game in [param state], [param done] percent
## downloaded, in its own colour, before the middle game's title; orange-ringed when
## [param ringed].
static func draw_state(canvas: CanvasItem, room: Rect2, state: StringName, done: int, ringed: bool) -> void:
	var look := _look(state)
	var mark: Mark = look[0]
	var ink: Color = look[1]
	draw(canvas, mark, room, ink, done)
	if ringed:
		canvas.draw_arc(room.get_center(), room.size.x * 0.75, 0.0, TAU, _POINTS, CHOSEN, _CHOSEN_WIDTH, true)


## A state's mark and its colour.
static func _look(state: StringName) -> Array:
	match state:
		&"":
			return [Mark.ARROW, Backdrop.palette.ink]
		&"waiting":
			return [Mark.CLOCK, Backdrop.palette.ink]
		&"running":
			return [Mark.RING, Backdrop.palette.ink]
		&"ready", &"put_in":
			return [Mark.CHECK, GREEN]
		&"failed":
			return [Mark.BANG, RED]
		_:
			return [Mark.LOCK, GREY]


static func _at(box: Rect2, x: float, y: float) -> Vector2:
	return box.position + Vector2(x, y) * box.size.x / 24.0

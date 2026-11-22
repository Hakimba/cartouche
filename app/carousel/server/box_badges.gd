# SPDX-License-Identifier: GPL-3.0-or-later
class_name BoxBadges
extends Control
## The marks above the boxes of the shelf: a down arrow on a game only on the server, a clock on one waiting, the ring
## and the percentage on the one downloading, a green tick on one downloaded, a smaller tick on one in the player's
## games, a red bang on a failure, a lock on a game that cannot come; a chosen game's mark ringed. Each stands above
## where its box stands at rest, on the canvas, following it along the row. The middle box's mark is larger, its
## neighbours' smaller and a little paler; it is gone while its box moves out of its rest (climbed to, turned, put in
## or brought close), and fades back once it rests. Drawn again only when the boxes move or a game's state changes.

const _HEIGHT := 40.0
const _PAD := 9.0
const _PAD_RING := 4.0
const _GAP := 5.0
const _ICON := 22.0
const _RING := 32.0
## How far above its box a mark stands, and how much larger the middle box's is.
const _ABOVE := 12.0
const _MIDDLE := 1.4
const _NEIGHBOURS := 0.85
const _PUT_IN := 0.75
const _SHADOW := Color(0.275, 0.204, 0.133, 0.3)
## The ring round a chosen game's mark: its colour, width and how far out of the mark.
const _CHOSEN := Color("#f2a51a")
const _CHOSEN_WIDTH := 4.0
const _CHOSEN_OUT := 4.0

var _drawn: Array[BoxRow.Drawn] = []
## How opaque the middle box's mark is, and its fade back once its box rests.
var _middle := 1.0
var _coming: Tween
var _of := Callable()
var _chosen := Callable()
var _back := StyleBoxFlat.new()
var _ring := StyleBoxFlat.new()
var _side := BoxLook.shelf()


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	_back.set_corner_radius_all(roundi(_HEIGHT / 2.0))
	_back.shadow_color = _SHADOW
	_back.shadow_size = 4
	_back.shadow_offset = Vector2(0.0, 2.0)
	_back.anti_aliasing = true
	_ring.draw_center = false
	_ring.border_color = _CHOSEN
	_ring.set_border_width_all(roundi(_CHOSEN_WIDTH))
	_ring.set_corner_radius_all(roundi(_HEIGHT / 2.0 + _CHOSEN_OUT + _CHOSEN_WIDTH))
	_ring.anti_aliasing = true


func _draw() -> void:
	for box in _drawn:
		var alpha := opacity(box)
		if alpha == 0.0:
			continue
		var fetch: AndroidServices.ServerFetch = _of.call(box.game)
		var away := minf(absf(box.offset), 1.0)
		var k := lerpf(_MIDDLE, _side.side_size / _side.scale, away) * (_PUT_IN if fetch.state == &"put_in" else 1.0)
		var running := fetch.state == &"running"
		var percent := StudioText.new(tr("{percent} %").format({"percent": fetch.done}) if running else "",
			StudioTokens.Face.JAKARTA_800, 19.0)
		var icon := _RING if running else _ICON
		var width := maxf(_HEIGHT, (_PAD_RING if running else _PAD) + icon + (_GAP + percent.width if running else 0.0) + _PAD)
		var at := Vector2((box.outline.position.x + box.outline.end.x) / 2.0 - width * k / 2.0,
			box.outline.position.y - (_ABOVE + _HEIGHT) * k)
		draw_set_transform(at, 0.0, Vector2.ONE * k)
		var look := _look(fetch.state)
		var back: Color = look[0]
		var mark: ServerMarks.Mark = look[1]
		var ink: Color = look[2]
		ink.a = alpha
		_back.bg_color = Color(back, alpha)
		_back.shadow_color.a = _SHADOW.a * alpha
		draw_style_box(_back, Rect2(0.0, 0.0, width, _HEIGHT))
		if _chosen.call(box.game):
			_ring.border_color.a = alpha
			draw_style_box(_ring, Rect2(0.0, 0.0, width, _HEIGHT).grow(_CHOSEN_OUT + _CHOSEN_WIDTH))
		var x := _PAD_RING if running else (width - icon) / 2.0
		ServerMarks.draw(self, mark, Rect2(x, (_HEIGHT - icon) / 2.0, icon, icon), ink, fetch.done)
		if running:
			percent.draw(self, Vector2(x + icon + _GAP, (_HEIGHT - percent.height) / 2.0), ink)
	draw_set_transform(Vector2.ZERO)


## Shows the marks of [param drawn], each game's state as [param of] tells it, ringed when [param chosen] says so; the
## middle box's only once it [param rests].
func show_marks(drawn: Array[BoxRow.Drawn], rests: bool, of: Callable, chosen: Callable) -> void:
	_drawn = drawn
	_of = of
	_chosen = chosen
	if not rests:
		if _coming:
			_coming.kill()
		_middle = 0.0
	elif _middle < 1.0 and not (_coming and _coming.is_running()):
		_coming = create_tween()
		_coming.tween_method(func(alpha: float) -> void:
			_middle = alpha
			queue_redraw(), _middle, 1.0, StudioTokens.TR_PROPERTIES_FADE_S)
	queue_redraw()


## How opaque the mark of [param box] is drawn; 0 when it is not drawn.
func opacity(box: BoxRow.Drawn) -> float:
	return lerpf(1.0, _NEIGHBOURS, minf(absf(box.offset), 1.0)) * (_middle if box.selected else 1.0)


## A state's background, mark and ink.
static func _look(state: StringName) -> Array:
	match state:
		&"":
			return [ServerMarks.CREAM, ServerMarks.Mark.ARROW, ServerMarks.INK]
		&"waiting":
			return [ServerMarks.CREAM, ServerMarks.Mark.CLOCK, ServerMarks.INK]
		&"running":
			return [ServerMarks.CREAM, ServerMarks.Mark.RING, ServerMarks.INK]
		&"ready":
			return [ServerMarks.GREEN, ServerMarks.Mark.CHECK, Color.WHITE]
		&"put_in":
			return [ServerMarks.CREAM, ServerMarks.Mark.CHECK, ServerMarks.GREEN]
		&"failed":
			return [ServerMarks.RED, ServerMarks.Mark.BANG, Color.WHITE]
		_:
			return [ServerMarks.GREY, ServerMarks.Mark.LOCK, Color.WHITE]

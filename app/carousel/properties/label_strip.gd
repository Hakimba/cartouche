# SPDX-License-Identifier: GPL-3.0-or-later
class_name LabelStrip
extends Control
## The cards of a game's label on one band: the card of the user's own picture standing still on the left, apart from
## the sources' images, which scroll beside it behind a faint bar; the whole in the middle of the band when it fits.
## Where images are hidden past an edge, the card cut there pales and an arrow stands on it, which a finger presses to
## bring them in.

## The band's margin, with room for the cards' shadows; the room round the bar; the bar's width, how much shorter than
## a card it is at each end, and how opaque.
const _PAD := 32.0
const _GAP := 22.0
const _BAR := 2.0
const _BAR_INSET := 24.0
const _BAR_ALPHA := 0.25
## The room the scrolling images keep on each side for the focus ring and the shadows.
const _ROOM := 16.0
## How opaque a card wholly past an edge would be: one cut by it is between that and whole.
const _CUT := 0.3
## How many cards a finger on an arrow brings in, and in how long the images glide.
const _PAGE := 2.0
const _GLIDE_S := 0.22
## How much of the card after the one with the focus stays in sight, to say the row goes on.
const _PEEK := 56.0

var _arrows: Array[Arrow] = [Arrow.new(-1), Arrow.new(1)]
var _glide: Tween

## The room of the user's own card, and the row of the sources' cards.
@onready var own: Control = $Own
@onready var cards: HBoxContainer = %Cards
@onready var _bar: ColorRect = $Bar
@onready var _scroll: ScrollContainer = $Scroll


## An arrow on an edge of the images: more of them are past it. A finger lifted on it brings them in.
class Arrow:
	extends SatinPanel

	signal pressed(way: int)

	const SIZE := 44.0
	const _CHEVRON := Vector2(7.0, 14.0)
	const _CHEVRON_WIDTH := 2.6

	## -1 on the left edge, 1 on the right.
	var way: int
	## The finger put down on it, -1 for none.
	var _finger := -1

	func _init(side: int) -> void:
		way = side
		size = Vector2.ONE * SIZE
		mouse_filter = MOUSE_FILTER_STOP
		focus_mode = FOCUS_NONE

	func _notification(what: int) -> void:
		if what == NOTIFICATION_READY or what == NOTIFICATION_RESIZED:
			_backing.place(Rect2(Vector2.ZERO, size), size.y / 2.0)

	func _draw() -> void:
		var tip := size / 2.0 + Vector2(way * _CHEVRON.x / 2.0, 0.0)
		var back := tip.x - way * _CHEVRON.x
		draw_polyline([Vector2(back, tip.y - _CHEVRON.y / 2.0), tip, Vector2(back, tip.y + _CHEVRON.y / 2.0)],
			Backdrop.palette.ink, _CHEVRON_WIDTH, true)

	func _gui_input(event: InputEvent) -> void:
		var touch := event as InputEventScreenTouch
		if touch == null:
			return
		accept_event()
		if touch.pressed:
			_finger = touch.index
			return
		var lifted := touch.index == _finger and not touch.canceled and Rect2(Vector2.ZERO, size).has_point(touch.position)
		_finger = -1
		if lifted:
			pressed.emit(way)


func _ready() -> void:
	_bar.color = Color(Backdrop.palette.ink, _BAR_ALPHA)
	for arrow in _arrows:
		add_child(arrow)
		arrow.pressed.connect(_page)
	resized.connect(_lay_out)
	cards.minimum_size_changed.connect(_lay_out)
	cards.child_order_changed.connect(_lay_out.call_deferred)
	own.child_order_changed.connect(_lay_out.call_deferred)
	# The cards stand where the scroll has them only once their row moved.
	cards.get_parent_control().item_rect_changed.connect(_show_edges)
	_scroll.get_h_scroll_bar().changed.connect(_show_edges)
	get_viewport().gui_focus_changed.connect(_bring)
	_lay_out()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_bar.color = Color(Backdrop.palette.ink, _BAR_ALPHA)


## The own card on the left, the bar, then the images, the whole in the middle when the band holds it; the own card
## alone in the middle when no image is listed.
func _lay_out() -> void:
	if not is_inside_tree():
		return
	var card := Vector2.ZERO
	for child: Control in own.get_children():
		card = child.get_combined_minimum_size()
		child.position = Vector2.ZERO
		child.size = card
	own.size = card
	var listed := cards.get_child_count() > 0
	_bar.visible = listed
	_scroll.visible = listed
	if not listed:
		own.position = Vector2((size.x - card.x) / 2.0, _PAD)
		_show_edges()
		return
	var images := cards.get_combined_minimum_size().x
	var lead := card.x + 2.0 * _GAP + _BAR
	var left := maxf(_PAD, (size.x - lead - images) / 2.0)
	own.position = Vector2(left, _PAD)
	_bar.position = Vector2(left + card.x + _GAP, _PAD + _BAR_INSET)
	_bar.size = Vector2(_BAR, card.y - 2.0 * _BAR_INSET)
	_scroll.position = Vector2(left + lead - _ROOM, 0.0)
	_scroll.size = Vector2(minf(images + 2.0 * _ROOM, size.x - _scroll.position.x), size.y)
	_show_edges()


## Each card as much paler as an edge cuts it, and an arrow on each edge images are hidden past.
func _show_edges() -> void:
	var seen := _scroll.get_global_rect().grow_individual(-_ROOM, 0.0, -_ROOM if _past(1) == 0.0 else 0.0, 0.0)
	for card: LabelCard in cards.get_children():
		var box := card.get_global_rect()
		var share := clampf((minf(box.end.x, seen.end.x) - maxf(box.position.x, seen.position.x)) / box.size.x, 0.0, 1.0)
		card.edge = lerpf(_CUT, 1.0, share)
	for arrow in _arrows:
		arrow.visible = _scroll.visible and _past(arrow.way) > 0.0
		var x := _scroll.position.x + (_ROOM / 2.0 if arrow.way < 0 else _scroll.size.x - Arrow.SIZE - _ROOM / 2.0)
		arrow.position = Vector2(x, _PAD + (own.size.y - Arrow.SIZE) / 2.0)


## The card with the focus glides whole into sight, a part of its neighbour past it showing on each side.
func _bring(focused: Control) -> void:
	if focused.get_parent() != cards:
		return
	var room := _ROOM + _PEEK
	var left := focused.position.x - room
	var right := focused.position.x + focused.size.x + 2.0 * _ROOM + room - _scroll.size.x
	_glide_to(clampf(_scroll.scroll_horizontal, right, left))


func _glide_to(at: float) -> void:
	_glide = Motion.restart(self, _glide).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_glide.tween_property(_scroll, ^"scroll_horizontal", roundi(at), _GLIDE_S)


## How far the images go on past the edge [param way], in px.
func _past(way: int) -> float:
	var bar := _scroll.get_h_scroll_bar()
	return maxf(bar.value - bar.min_value, 0.0) if way < 0 else maxf(bar.max_value - bar.page - bar.value, 0.0)


## A finger on an arrow: the images past its edge glide in.
func _page(way: int) -> void:
	var pitch := cards.get_combined_minimum_size().x / maxf(cards.get_child_count(), 1.0)
	_glide_to(_scroll.scroll_horizontal + way * _PAGE * pitch)

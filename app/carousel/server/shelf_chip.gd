# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShelfChip
extends SatinPanel
## Beside the clock, on the games screen: "R1 + up RomM games", the way up to the shelf of the console's games on the
## server; on the consoles screen: "R1 + up RomM consoles", the way up to the server's consoles. A finger lifted on it
## presses both, as the pad would: every guard of the pad holds for it. After its words, a badge tells what is new up
## there ([method announce]), then, while games download, a small ring tells how far they are together.

## How far right of the clock it stands, and the room round its keys.
const _GAP := 16.0
const _PADDING := 5.0
const _RIGHT := 12.0
const _KEYS: Array[StringName] = [&"r1", &"↑"]
const _RING := 24.0
## How high it hops when it bobs, and how long each way.
const _BOB_PX := 10.0
const _BOB_S := 0.22

## Whether it leads to the server's consoles rather than to the console's games.
var consoles := false:
	set(value):
		if value != consoles:
			consoles = value
			if is_node_ready():
				_name()

## How far the downloads under way are together, in percent; -1 while none is.
var percent := -1:
	set(value):
		var grows := (value < 0) != (percent < 0)
		percent = value
		if grows and is_node_ready():
			_name()
		queue_redraw()

var _keys: Array[SatinPanel.Backing] = [SatinPanel.Backing.new(self, StudioTokens.Look.KEY),
	SatinPanel.Backing.new(self, StudioTokens.Look.KEY)]
var _plus := StudioText.of(StudioTokens.Role.PILL, "+")
var _label := StudioText.of(StudioTokens.Role.HINT, "")
var _badge := RailBadge.new()
var _finger := FingerPress.new()
var _hop: Tween


func _init() -> void:
	look = StudioTokens.Look.FROST


func _ready() -> void:
	add_to_group(ButtonGlyph.GROUP)
	position = Vector2(StudioTokens.CLOCK.end.x + _GAP, StudioTokens.CLOCK.position.y)
	_badge.height = _RING
	# Internal: the panel lays its children over the whole of it, the badge stands where its words end.
	add_child(_badge, false, INTERNAL_MODE_FRONT)
	_name()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_name()


func _draw() -> void:
	var x := _PADDING
	for i in _KEYS.size():
		var key := ButtonGlyph.key_size(_KEYS[i])
		ButtonGlyph.draw_key(self, _keys[i], Rect2(Vector2(x, (size.y - key.y) / 2.0), key), _KEYS[i])
		x += key.x + StudioTokens.PILL_GAP
		if i == 0:
			_plus.draw(self, Vector2(x, (size.y - _plus.height) / 2.0), Backdrop.palette.ink)
			x += _plus.width + StudioTokens.PILL_GAP
	_label.draw(self, Vector2(_words_x(), (size.y - _label.height) / 2.0), Backdrop.palette.ink)
	if percent >= 0:
		_draw_ring(_badge_end())


## R1 held and up pressed, as the pad would.
func _gui_input(event: InputEvent) -> void:
	if not _finger.lifted(self, event):
		return
	var presses: Array[InputEvent] = []
	for action: StringName in [&"shelf_hold", &"ui_up"]:
		var press := InputEventAction.new()
		press.action = action
		press.pressed = true
		presses.append(press)
	FingerPress.press(self, presses)


## Tells [param count] new things up there after its words, in a badge of [param colour]: the console's games new on
## the server, or the server's new consoles. It pops in on screen; none for 0.
func announce(count: int, colour: Color) -> void:
	var had := _badge.count()
	_badge.show_count(count, colour, Vector2.ZERO, count > 0 and is_visible_in_tree())
	if count != had:
		_name()


## Hops up twice and settles back, to be seen: a line elsewhere points to it.
func bob() -> void:
	var rest := StudioTokens.CLOCK.position.y
	_hop = Motion.restart(self, _hop).set_trans(Tween.TRANS_SINE)
	for i in 2:
		_hop.tween_property(self, ^"position:y", rest - _BOB_PX, _BOB_S).set_ease(Tween.EASE_OUT)
		_hop.tween_property(self, ^"position:y", rest, _BOB_S).set_ease(Tween.EASE_IN)


## Its words in the language shown, and its width with them and its badge.
func _name() -> void:
	_label = StudioText.of(StudioTokens.Role.HINT, tr("RomM consoles") if consoles else tr("RomM games"))
	var ring := StudioTokens.PILL_GAP + _RING if percent >= 0 else 0.0
	# Its least size too: a container holding it gives it that room, and a shorter name narrows it.
	custom_minimum_size = Vector2(_badge_end() - StudioTokens.PILL_GAP + ring + _RIGHT, StudioTokens.CLOCK.size.y)
	size = custom_minimum_size
	_badge.position = Vector2(_words_x() + _label.width + StudioTokens.PILL_GAP, (size.y - _badge.size.y) / 2.0)
	queue_redraw()


## Where its words start: after its keys and the "+" between them.
func _words_x() -> float:
	return _PADDING + ButtonGlyph.key_size(_KEYS[0]).x + ButtonGlyph.key_size(_KEYS[1]).x + _plus.width \
		+ 2.0 * StudioTokens.PILL_GAP + StudioTokens.HINT_GAP


## Where what follows its words and badge starts, a gap after them.
func _badge_end() -> float:
	var badge := _badge.size.x + StudioTokens.PILL_GAP if _badge.count() > 0 else 0.0
	return _words_x() + _label.width + StudioTokens.PILL_GAP + badge


## The downloads' ring, its left edge at [param x], drawn as a box's mark draws its own.
func _draw_ring(x: float) -> void:
	ServerMarks.draw(self, ServerMarks.Mark.RING, Rect2(x, (size.y - _RING) / 2.0, _RING, _RING), Backdrop.palette.ink,
		percent)

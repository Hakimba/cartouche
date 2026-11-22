# SPDX-License-Identifier: GPL-3.0-or-later
class_name GamepadKeyboard
extends VBoxContainer
## A keyboard played with the stick or the d-pad, A typing the key with the focus: digits, letters
## in the French order, accents and a few signs, then Shift, Space, Erase and OK. A capital comes
## first and after each space, as names are written; Shift turns the next letter the other way. Its
## keys are made when it is first needed ([method build]): some 15 ms on a handheld, not to be paid
## at every start. Built for an address, it has a row of the shortcuts an address is made of above its keys, and the
## focus goes round from a row's ends and from the top and bottom rows, a held direction repeating as on the shelves.

## [param text] typed: a letter, a digit, a sign, a space or a shortcut.
signal typed(text: String)
signal erased
signal submitted

const _ROWS: Array[String] = ["1234567890", "azertyuiop", "qsdfghjklm", "wxcvbn'-.:", "éèàçù&!?/,"]
const _SHORTCUTS: Array[String] = ["https://", "http://", ".com", ".fr", ".net", ".lan", ":8080"]
const _MOVES: Array[StringName] = [&"ui_left", &"ui_right", &"ui_up", &"ui_down"]

## Whether the next letter is a capital.
var capital := true:
	set(value):
		capital = value
		_show_case()

var _letters: Array[Button] = []
var _address := false
## The directions held, along a row and across them, and the one repeating.
var _along := HeldDirection.new({&"ui_left": -1, &"ui_right": 1})
var _across := HeldDirection.new({&"ui_up": -1, &"ui_down": 1})
var _held := Vector2i.ZERO
var _repeat := CarouselLayout.Repeat.new()


func _init() -> void:
	set_process(false)


func _notification(what: int) -> void:
	# A direction let go while away or hidden never reaches the keyboard.
	if what == NOTIFICATION_APPLICATION_PAUSED or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree()):
		_let_go()


## Makes the keys, once, with the shortcuts' row for an [param address].
func build(address := false) -> void:
	if not _letters.is_empty():
		return
	_address = address
	add_theme_constant_override(&"separation", 10)
	if address:
		var shortcuts := _row()
		for shortcut in _SHORTCUTS:
			shortcuts.add_child(_key(shortcut, typed.emit.bind(shortcut)))
	for row in _ROWS:
		var keys := _row()
		for character in row:
			var key := _key(character, _type.bind(character))
			if character.to_upper() != character:
				_letters.append(key)
			keys.add_child(key)
	var last := _row()
	for key: Button in [_key("Shift", func() -> void: capital = not capital, 1.5), _key("Space", _type.bind(" "), 3.0),
			_key("Erase", erased.emit, 1.5), _key("OK", submitted.emit, 1.5)]:
		# The words follow the language, also one chosen once the keys are made.
		key.auto_translate_mode = AUTO_TRANSLATE_MODE_ALWAYS
		last.add_child(key)
	_show_case()


## Types a space, as the Space key does.
func space() -> void:
	_type(" ")


## The key the focus starts on: the first letter.
func first_letter() -> Button:
	return _letters[0]


## The focus moved by [param event], an input of the key with the focus: Godot hands a key's input to it alone.
func _steer(event: InputEvent) -> void:
	for action in _MOVES:
		if event.is_action(action):
			accept_event()
			if not event.is_echo():
				_follow(event)
			return


func _process(delta: float) -> void:
	if _repeat.due(delta):
		_move(_held, true)


## A direction pressed or let go by [param event]: a press moves at once, then again while it is held.
func _follow(event: InputEvent) -> void:
	for held: HeldDirection in [_along, _across]:
		if held.update(event):
			var way := (Vector2i.RIGHT if held == _along else Vector2i.DOWN) * held.direction
			if held.held:
				_held = way
				_repeat.start()
				set_process(true)
				_move(way, false)
			elif _held == way:
				_held = Vector2i.ZERO
				set_process(false)


func _let_go() -> void:
	_along.let_go()
	_across.let_go()
	_held = Vector2i.ZERO
	set_process(false)


## The focus one key [param way], [param repeated] when held: round from a row's ends and from the top and bottom rows
## on a new press only; up and down to the key of the row there nearest under or over it.
func _move(way: Vector2i, repeated: bool) -> void:
	var key := get_viewport().gui_get_focus_owner()
	if not key or key.get_parent().get_parent() != self:
		return
	var row := key.get_parent()
	var count := row.get_child_count() if way.x != 0 else get_child_count()
	var at := (key.get_index() if way.x != 0 else row.get_index()) + way.x + way.y
	if repeated and (at < 0 or at >= count):
		return
	at = posmod(at, count)
	var to: Control
	if way.x != 0:
		to = row.get_child(at)
	else:
		var middle := key.position.x + key.size.x / 2.0
		var closest := INF
		for other: Control in get_child(at).get_children():
			var off := absf(other.position.x + other.size.x / 2.0 - middle)
			if off < closest:
				closest = off
				to = other
	to.grab_focus()
	# A press's own frame sounds its focus move ([SoundEffects]); a repeat comes in no direction's frame.
	if repeated:
		Sounds.play(SoundEffects.Cue.MOVE)


## Types [param character] as the keyboard's case has it.
func _type(character: String) -> void:
	typed.emit(character.to_upper() if capital else character)
	capital = character == " "


func _show_case() -> void:
	for key in _letters:
		key.text = key.text.to_upper() if capital else key.text.to_lower()


func _row() -> HBoxContainer:
	var keys := HBoxContainer.new()
	keys.size_flags_vertical = SIZE_EXPAND_FILL
	keys.add_theme_constant_override(&"separation", 10)
	add_child(keys)
	return keys


func _key(caption: String, press: Callable, stretch := 1.0) -> Button:
	var key := Button.new()
	key.theme_type_variation = &"Key"
	key.text = caption
	key.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	key.size_flags_horizontal = SIZE_EXPAND_FILL
	key.size_flags_stretch_ratio = stretch
	key.size_flags_vertical = SIZE_EXPAND_FILL
	key.pressed.connect(press)
	if _address:
		key.gui_input.connect(_steer)
	return key

# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerStateLine
extends Control
## Under the title of the box in the middle of the shelf, centred on it: where its game stands and what A and X do for
## it ("Failed | A Retry | X Choose"), with why under "Unavailable", or why X chooses nothing while games of the other
## kind are chosen; for a while a dark message instead, after a press that changes nothing. It moves and fades with the
## title it hangs from.

## How long a message stays.
const MESSAGE_S := 3.2
const _BELOW := 12.0
const _HEIGHT := 42.0
const _ROW := 30.0
const _PAD := Vector4(12.0, 18.0, 5.0, 7.0)
const _GAP := 9.0
const _ICON := 24.0
const _KEY := 30.0
const _KEY_GAP := 7.0
const _SEPARATOR := Vector2(1.0, 20.0)
const _PX := 21.0
const _MESSAGE := Color(0.141, 0.125, 0.106, 0.9)
const _MESSAGE_INK := Color("#fff8ee")

var _mark := ServerMarks.Mark.NONE
var _mark_color := Color.BLACK
var _text := _line("")
## The keys that act on the box, each with what it does.
var _keys: Array[StringName] = []
var _acts: Array[StudioText] = []
var _note := _line("")
## How strong the note's ink is: softer beside a box's state, whole as a console's of the server.
var _note_ink := 0.72
var _why := StudioText.new("", StudioTokens.Face.JAKARTA_500, _PX * 0.78)
var _message := _line("")
var _frost := SatinPanel.Backing.new(self, StudioTokens.Look.FROST)
var _key_backs: Array[SatinPanel.Backing] = [SatinPanel.Backing.new(self, StudioTokens.Look.KEY),
	SatinPanel.Backing.new(self, StudioTokens.Look.KEY)]
var _dark := StyleBoxFlat.new()
var _timer := Timer.new()


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	add_to_group(ButtonGlyph.GROUP)
	_dark.bg_color = _MESSAGE
	_dark.set_corner_radius_all(roundi(_HEIGHT / 2.0))
	_timer.one_shot = true
	_timer.timeout.connect(hush)
	add_child(_timer)
	get_parent_control().resized.connect(_lay_out)


func _draw() -> void:
	if _message.text:
		_frost.clear()
		for back in _key_backs:
			back.clear()
		draw_style_box(_dark, Rect2(Vector2.ZERO, size))
		_message.draw(self, Vector2(_PAD.y, (size.y - _message.height) / 2.0), _MESSAGE_INK)
		return
	_frost.place(Rect2(Vector2.ZERO, size), _HEIGHT / 2.0)
	_walk((_PAD.z + _ROW / 2.0) if _why.text else size.y / 2.0)
	if _why.text:
		_why.draw(self, Vector2((size.x - _why.width) / 2.0, _PAD.z + _ROW), Color(Backdrop.palette.ink, 0.72))


## Shows where [param fetch] stands, [param chosen] or not, while games are chosen for [param choice].
func show_fetch(fetch: AndroidServices.ServerFetch, chosen: bool, choice: ShelfStates.Kind) -> void:
	var look := ServerMarks.look(fetch.state)
	_mark = look.mark if look.on_line else ServerMarks.Mark.NONE
	_mark_color = look.ink
	var keys: Dictionary[StringName, String] = {}
	if look.act:
		keys[&"a"] = look.act
	if look.cancel:
		keys[&"x"] = look.cancel
	var kind := ShelfStates.kind_of(fetch)
	var note := ""
	if kind != ShelfStates.Kind.NONE and choice in [ShelfStates.Kind.NONE, kind]:
		keys[&"x"] = tr("Remove", &"choice") if chosen else tr("Choose")
	elif kind != ShelfStates.Kind.NONE:
		note = tr("Chosen: games to download") if choice == ShelfStates.Kind.GET else tr("Chosen: games to put in")
	_text = _line(look.text)
	_keys = keys.keys()
	_acts.assign(keys.values().map(_line))
	_note = _line(note)
	_note_ink = 0.72
	var told := look.mark in [ServerMarks.Mark.LOCK, ServerMarks.Mark.BANG]
	_why = StudioText.new(_reason(fetch) if told else "", StudioTokens.Face.JAKARTA_500, _PX * 0.78)
	_lay_out()


## Shows [param text], then what A does ([param act]) or, when A does nothing, what is [param said] instead: a console
## of the server ([ServerConsolesView]).
func show_parts(text: String, act: String, said: String) -> void:
	_mark = ServerMarks.Mark.NONE
	_text = _line(text)
	_keys.assign([&"a"] if act else [])
	_acts.assign([_line(act)] if act else [])
	_note = _line(said)
	_note_ink = 1.0
	_why = StudioText.new("", StudioTokens.Face.JAKARTA_500, _PX * 0.78)
	_lay_out()


## Shows [param message] instead for [constant MESSAGE_S] seconds.
func say(message: String) -> void:
	_message = _line(message)
	_timer.start(MESSAGE_S)
	_lay_out()


## Back to the state, the message gone.
func hush() -> void:
	_timer.stop()
	if _message.text:
		_message = _line("")
		_lay_out()


## Lays the line's parts out from the left, a thin line between each two, on a row whose middle is at [param middle];
## draws them when on the canvas. Returns where the last ends.
func _walk(middle: float, drawn := true) -> float:
	var ink := Backdrop.palette.ink
	var x := _PAD.x
	var parts := 0
	if _mark != ServerMarks.Mark.NONE:
		if drawn:
			ServerMarks.draw(self, _mark, Rect2(x, middle - _ICON / 2.0, _ICON, _ICON), _mark_color)
		x += _ICON + _GAP
	if _text.text:
		if drawn:
			_text.draw(self, Vector2(x, middle - _text.height / 2.0), ink)
		x += _text.width + _GAP
		parts += 1
	for i in _key_backs.size():
		if i >= _keys.size():
			if drawn:
				_key_backs[i].clear()
			continue
		x = _separate(x, middle, parts, drawn)
		if drawn:
			ButtonGlyph.draw_key(self, _key_backs[i], Rect2(x, middle - _KEY / 2.0, _KEY, _KEY), _keys[i])
			_acts[i].draw(self, Vector2(x + _KEY + _KEY_GAP, middle - _acts[i].height / 2.0), ink)
		x += _KEY + _KEY_GAP + _acts[i].width + _GAP
		parts += 1
	if _note.text:
		x = _separate(x, middle, parts, drawn)
		if drawn:
			_note.draw(self, Vector2(x, middle - _note.height / 2.0), Color(ink, _note_ink))
		x += _note.width + _GAP
	return x - _GAP


## Where the part after [param parts] others starts from [param x]: past a thin line when there is one before.
func _separate(x: float, middle: float, parts: int, drawn: bool) -> float:
	if parts == 0:
		return x
	if drawn:
		draw_rect(Rect2(x + 4.0, middle - _SEPARATOR.y / 2.0, _SEPARATOR.x, _SEPARATOR.y), Backdrop.palette.line)
	return x + _SEPARATOR.x + 8.0 + _GAP


## Why [param fetch] cannot come to the device, in a few words.
func _reason(fetch: AndroidServices.ServerFetch) -> String:
	match fetch.state:
		&"failed":
			return _failure(fetch)
		&"unreadable_file":
			return tr("{extension} file unreadable").format({"extension": fetch.extension})
		&"console_not_added":
			return tr("Console not added yet")
		_:
			return tr("Console coming soon to Cartouche")


## Why [param fetch]'s download failed, as the plugin tells it; nothing for a reason it does not name.
func _failure(fetch: AndroidServices.ServerFetch) -> String:
	match fetch.why:
		&"network_lost":
			return tr("The connection was lost")
		&"server_refused":
			return tr("The server refused")
		&"game_gone":
			return tr("The server no longer has this game")
		&"unusable_listing":
			return tr("The server's answer could not be read")
		&"disk_full":
			return tr("Not enough room on the device")
		&"no_write_access":
			return tr("Cartouche can no longer write in the games folder")
		&"name_taken":
			return tr("A file named {name} is already there").format({"name": fetch.file})
		&"damaged":
			return tr("{name} arrived damaged").format({"name": fetch.file})
		_:
			return ""


func _lay_out() -> void:
	var width := 0.0
	if _message.text:
		width = _PAD.y + _message.width + _PAD.y
	else:
		width = maxf(_walk(0.0, false) + _PAD.y, _why.width + _PAD.x + _PAD.y)
	size = Vector2(width, _PAD.z + _ROW + _why.height + _PAD.w if _why.text and not _message.text else _HEIGHT)
	var title := get_parent_control()
	position = Vector2((title.size.x - size.x) / 2.0, title.size.y + _BELOW)
	queue_redraw()


static func _line(text: String) -> StudioText:
	return StudioText.new(text, StudioTokens.Face.JAKARTA_700, _PX)

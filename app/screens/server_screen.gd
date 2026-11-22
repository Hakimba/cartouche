# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerScreen
extends Page
## The player's RomM server, from the settings or from a chip while none is paired: its address typed once on the pad
## keyboard, then the code to approve in the server's web page while the plugin polls, beside a code to scan that opens
## that page with the code filled in; a code that expires is replaced by itself. Then the server paired and how many
## games it holds, with a button to disconnect it; from a chip ([constant ON_THE_WAY]), it says so a moment and answers
## true, the carousel going on where it was heading. B goes back; leaving while the code waits stops its polls. Opened
## from the settings, it answers nothing.

enum Step { TYPING, WAITING, PAIRED, ENDED }

## Opened from a chip: once paired, the page answers true and the carousel goes on.
const ON_THE_WAY := &"on_the_way"
## Why a pairing could not start, by the plugin's code, and what to do then.
const _REFUSALS: Dictionary[StringName, Array] = {
	AndroidServices.Result.BAD_ADDRESS: ["This address is not written right.", ""],
	AndroidServices.Result.SERVER_UNREACHABLE: ["No server answers at this address.",
		"Check the address and your connection, and Tailscale if you use it."],
	AndroidServices.Result.NOT_A_SERVER: ["This address is not a RomM server's.", "Check the address."],
	AndroidServices.Result.SERVER_HTTPS: ["This server answers in https: type its address without http://.", ""],
}
const _ADDRESS := "The address of your RomM server, such as 192.168.1.20:8080"
## How long "Connected" shows before the carousel goes on, opened from a chip.
const _CONNECTED_S := 1.4

var android: AndroidServices = Android
var _step := Step.TYPING
var _link := AndroidServices.ServerLink.new()
## The plugin's answer to the address typed last.
var _answer := AndroidServices.ServerLink.new()
## Whether the pairing of the address typed is starting: B still goes back, its polls never starting.
var _starting := false
## Whether it was opened from a chip ([constant ON_THE_WAY]), and how many times it was opened: a wait of an earlier
## opening answers nothing.
var _on_the_way := false
var _openings := 0
## Whether the code shown replaces one that expired.
var _renewed := false

@onready var _note: Label = %Note
@onready var _code_row: Control = %CodeRow
@onready var _code: Label = %Code
@onready var _qr: QrCode = %Qr
@onready var _naming: NameEditor = %Naming
@onready var _action: Button = %Action
@onready var _hints: Control = %Hints
## What Y, Start, L1 and R1 do on the keyboard.
@onready var _naming_presses: Dictionary[StringName, Callable] = {
	&"open_settings": _naming.erase, &"form_submit": _submit,
	&"previous_letter": _naming.move_caret.bind(-1), &"next_letter": _naming.move_caret.bind(1)}


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_naming.names = false
	_naming.submitted.connect(_submit)
	android.server_link_changed.connect(func(link: AndroidServices.ServerLink) -> void:
		if is_visible_in_tree() and _step != Step.TYPING:
			_show(link))


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if _starting and event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		android.stop_pairing()
		done.emit(null)
		return
	if holds_presses():
		return
	if _step == Step.TYPING:
		for action in _naming_presses:
			if event.is_action_pressed(action):
				get_viewport().set_input_as_handled()
				_naming_presses[action].call()
				return
	if event.is_action_pressed(&"screen_back"):
		get_viewport().set_input_as_handled()
		Sounds.play(SoundEffects.Cue.BACK)
		if _step == Step.WAITING:
			android.stop_pairing()
		done.emit(null)


## The value the settings' row shows for [param link]: the server's address once paired.
static func summary(link: AndroidServices.ServerLink) -> String:
	return link.server if paired(link) else TranslationServer.translate("Not connected")


## Whether [param link] tells a server paired, reached or not.
static func paired(link: AndroidServices.ServerLink) -> bool:
	return link.state in [&"paired", &"unreachable", &"refused"]


func _open(request: Variant) -> void:
	_on_the_way = request == ON_THE_WAY
	_openings += 1
	_renewed = false
	_show(android.server_link())


## Shows [param link]: the address to type when no server is paired or a pairing is not under way, the code while it
## waits, the server once paired, or how the pairing ended.
func _show(link: AndroidServices.ServerLink) -> void:
	_link = link
	match link.state:
		&"waiting":
			_step = Step.WAITING
		&"paired", &"unreachable", &"refused":
			_step = Step.PAIRED
		&"expired":
			if _step == Step.WAITING:
				_renew()
				return
			_step = Step.ENDED
		&"denied":
			_step = Step.ENDED
		_:
			_type_address(_ADDRESS)
			return
	_naming.hide()
	_hints.show()
	var waiting := _step == Step.WAITING
	_code_row.visible = waiting
	_code.text = link.user_code
	_qr.text = link.approve if waiting else ""
	_note.text = _told(link)
	_action.text = "Retry" if _step == Step.ENDED else "Pair again" if link.state == &"refused" else "Disconnect"
	# The code waits for the web page alone: only B, to go back.
	_action.visible = not waiting
	if waiting:
		_code.grab_focus()
	else:
		_action.grab_focus()
	if _on_the_way and link.state == &"paired":
		_go_on(_openings)


## A code expired: a new one for the same address, by itself.
func _renew() -> void:
	_renewed = true
	await busy_while(func() -> void: _answer = await android.pair_server(_naming.typed()))
	if is_visible_in_tree():
		_show(_answer if _answer.ok else android.server_link())


## Paired from a chip: "Connected" a moment, then on.
func _go_on(opening: int) -> void:
	await get_tree().create_timer(_CONNECTED_S).timeout
	if opening == _openings and is_visible_in_tree() and phase == Phase.LIVE:
		done.emit(true)


## What the page says of [param link].
func _told(link: AndroidServices.ServerLink) -> String:
	var games := tr_n("{count} game", "{count} games", link.games).format({"count": link.games})
	var told: String = {
		&"waiting": (tr("The code expired: here is a new one.") + " " if _renewed else "")
			+ tr("Scan this QR code with your phone, or open {page} and enter this code:").format({"page": link.page}),
		&"paired": tr("Connected to {server}").format({"server": link.server}) + " · " + games,
		&"unreachable": tr("{server} cannot be reached: its games stay as last read.").format({"server": link.server}),
		&"refused": tr("{server} no longer accepts Cartouche: pair it again.").format({"server": link.server}),
		&"expired": tr("The code expired."),
		&"denied": tr("The connection was refused in the web page."),
	}[link.state]
	return told + ("\n" + tr("Unencrypted connection") if link.plain and link.state == &"waiting" else "")


## The keyboard, under [param note] and what to do then ([param advice]), the address typed last kept.
func _type_address(note: String, advice := "") -> void:
	_step = Step.TYPING
	_renewed = false
	_note.text = tr(note) + ("\n" + tr(advice) if advice else "")
	_code_row.hide()
	_action.hide()
	_hints.hide()
	_naming.show()
	_naming.open(_naming.typed(), "")
	_naming.focus_keys()


## The address typed is tried: its code shows, or why it could not be paired, the keyboard staying.
func _submit() -> void:
	if holds_presses() or _step != Step.TYPING:
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	_starting = true
	await busy_while(func() -> void: _answer = await android.pair_server(_naming.typed()))
	_starting = false
	if not is_visible_in_tree():
		return
	if _answer.ok:
		_show(_answer)
	else:
		Diagnostics.trace("server", "not paired (%s): %s" % [_answer.code, _answer.detail])
		var why: Array = _REFUSALS.get(_answer.code, _REFUSALS[AndroidServices.Result.SERVER_UNREACHABLE])
		var note: String = why[0]
		var advice: String = why[1]
		_type_address(note, advice)


func _on_action_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	match _step:
		Step.ENDED:
			android.stop_pairing()
			_type_address(_ADDRESS)
		Step.PAIRED:
			if _link.state == &"refused":
				_type_address(_ADDRESS)
			else:
				_show(android.forget_server())

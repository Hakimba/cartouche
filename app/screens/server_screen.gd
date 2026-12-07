# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerScreen
extends Page
## The player's RomM server, from the settings or from a chip while none is paired: its address typed on the pad
## keyboard, the server paired written already with where it stands, R3 disconnecting it, and X testing the address
## typed before it is sent; then the code to approve in the server's web page while the plugin polls, beside a code to
## scan that opens that page with the code filled in; a code that expires is replaced by itself. Once paired, it answers at once: true
## from a chip ([constant ON_THE_WAY]), the carousel going on where it was heading, nothing from the settings. B goes
## back; leaving while the code waits stops its polls.

enum Step { TYPING, WAITING, ENDED }

## Opened from a chip: once paired, the page answers true and the carousel goes on.
const ON_THE_WAY := &"on_the_way"
## Why a pairing could not start, by the plugin's code, and what to do then.
const _REFUSALS: Dictionary[StringName, Array] = {
	AndroidServices.Result.BAD_ADDRESS: ["This address is not written right.", ""],
	AndroidServices.Result.SERVER_UNREACHABLE: ["No server answers at this address.",
		"Check the address and your connection, and Tailscale if you use it."],
	AndroidServices.Result.NOT_A_SERVER: ["This address is not a RomM server's.", "Check the address."],
	AndroidServices.Result.SERVER_HTTPS: ["This server answers in https: type its address without http://.", ""],
	AndroidServices.Result.SERVER_TOO_OLD: ["This RomM server is too old for Cartouche.",
		"Update it to version 5.0 or later."],
}
const _ADDRESS := "The address of your RomM server, such as 192.168.1.20:8080"

var android: AndroidServices = Android
var _step := Step.TYPING
## The plugin's answer to the address typed last.
var _answer := AndroidServices.ServerLink.new()
## Whether the pairing of the address typed is starting: B still goes back, its polls never starting.
var _starting := false
## Whether it was opened from a chip ([constant ON_THE_WAY]).
var _on_the_way := false
## What the player's test of the address typed found last.
var _tested := AndroidServices.ServerTest.new()
## Whether the code shown replaces one that expired.
var _renewed := false

@onready var _note: Label = %Note
@onready var _code_row: Control = %CodeRow
@onready var _code: Label = %Code
@onready var _qr: QrCode = %Qr
@onready var _naming: NameEditor = %Naming
@onready var _action: Button = %Action
@onready var _hints: Control = %Hints
@onready var _disconnect_hint: Control = %Disconnect
## What X, Y, R3, Start, L1 and R1 do on the keyboard.
@onready var _naming_presses: Dictionary[StringName, Callable] = {
	&"open_properties": _test, &"open_settings": _naming.erase, &"box_close_up": _disconnect, &"form_submit": _submit,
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
	_step = Step.TYPING
	_renewed = false
	_show(android.server_link())


## Shows [param link]: the code while it waits, how the pairing ended, or else the address to type, under where the
## server paired stands. A pairing approved answers at once.
func _show(link: AndroidServices.ServerLink) -> void:
	match link.state:
		&"waiting":
			_step = Step.WAITING
		&"expired":
			if _step == Step.WAITING:
				_renew()
				return
			_step = Step.ENDED
		&"denied":
			_step = Step.ENDED
		&"paired", &"unreachable", &"refused":
			if _step == Step.WAITING:
				done.emit(true if _on_the_way else null)
				return
			_type_address(_told(link))
			return
		_:
			_type_address(tr(_ADDRESS))
			return
	_naming.hide()
	_hints.show()
	var waiting := _step == Step.WAITING
	_code_row.visible = waiting
	_code.text = link.user_code
	_qr.text = link.approve if waiting else ""
	_note.text = _told(link)
	# The code waits for the web page alone: only B, to go back.
	_action.visible = not waiting
	if waiting:
		_code.grab_focus()
	else:
		_action.grab_focus()


## A code expired: a new one for the same address, by itself.
func _renew() -> void:
	_renewed = true
	await busy_while(func() -> void: _answer = await android.pair_server(_naming.typed()))
	if is_visible_in_tree():
		_show(_answer if _answer.ok else android.server_link())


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


## The keyboard, under [param note], the address typed last kept.
func _type_address(note: String) -> void:
	_step = Step.TYPING
	_renewed = false
	_note.text = note
	_code_row.hide()
	_action.hide()
	_hints.hide()
	_disconnect_hint.visible = paired(android.server_link())
	_naming.show()
	# The address tried last, kept by the plugin across starts: pairing again types nothing.
	_naming.open(_naming.typed() if _naming.typed() else android.server_link().server, "")
	_naming.focus_keys()


## Why the plugin's [param refused] address could not be paired, and what to do then.
func _refused(refused: AndroidServices.Result) -> String:
	Diagnostics.trace("server", "not paired (%s): %s" % [refused.code, refused.detail])
	var why: Array = _REFUSALS.get(refused.code, _REFUSALS[AndroidServices.Result.SERVER_UNREACHABLE])
	var note: String = why[0]
	var advice: String = why[1]
	return tr(note) + ("\n" + tr(advice) if advice else "")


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
		_type_address(_refused(_answer))


## The address typed asked before it is sent, as the player checks it: whether a RomM answers there and its version,
## whether the server paired, when it is that one, still accepts the device, or why it could not be paired.
func _test() -> void:
	if holds_presses() or _step != Step.TYPING:
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	var typed := _naming.typed()
	await busy_while(func() -> void: _tested = await android.test_server(typed))
	if not is_visible_in_tree() or _step != Step.TYPING:
		return
	if not _tested.ok:
		_note.text = _refused(_tested)
		return
	var found := {"server": _tested.server, "version": _tested.version}
	Diagnostics.trace("server", "tested %s: %s %s" % [_tested.server, _tested.state, _tested.version])
	_note.text = {
		&"answered": tr("{server} answers: RomM {version}.").format(found),
		&"accepted": tr("{server} answers: RomM {version}, and it accepts this device.").format(found),
	}.get(_tested.state, tr("{server} no longer accepts Cartouche: pair it again.").format(found))


## R3, while a server is paired: it is forgotten at once, the address left blank.
func _disconnect() -> void:
	if holds_presses() or not _disconnect_hint.visible:
		return
	Sounds.play(SoundEffects.Cue.SELECT)
	Diagnostics.trace("server", "disconnected: %s" % android.forget_server().state)
	_type_address(tr("Not connected"))
	_naming.open("", "")


func _on_action_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	android.stop_pairing()
	_type_address(tr(_ADDRESS))

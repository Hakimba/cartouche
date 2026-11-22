# SPDX-License-Identifier: GPL-3.0-or-later
class_name NewServerGames
extends NewMarks
## The server's games and consoles its reads found that the player has not seen yet ([AndroidServices.ServerArrivals]),
## as the plugin last told them: a dot on each new game's box until the player moves past it ([NewGameDots]), a count
## on the way up to a console's shelf until it opens, and one on the way up to the server's consoles until they open.
## The plugin answers a shelf or the consoles opened at once; a box left is kept behind the frame, and stays left here
## whatever the plugin tells before it answers.

var android: AndroidServices = Android
var _arrivals := AndroidServices.ServerArrivals.new({})
## The games not seen yet, by [method ShelfStates.key_of].
var _unseen: Dictionary[String, bool] = {}
## The games left whose answer has not come yet.
var _leaving: Dictionary[String, bool] = {}


func _ready() -> void:
	android.server_arrivals_changed.connect(_take)
	read()


## Takes the marks as the plugin has them now: those of the library it shows.
func read() -> void:
	_take(android.server_arrivals())


func has_new() -> bool:
	return not _unseen.is_empty()


## Whether [param key] ([method ShelfStates.key_of]) is a game of the server not seen yet.
func is_new(key: String) -> bool:
	return _unseen.has(key) and not _leaving.has(key)


## How many new games the shelf of [param platform_id]'s boxes announces.
func count(platform_id: String) -> int:
	var announced: PackedStringArray = _arrivals.announced.get(platform_id, PackedStringArray())
	return announced.size()


## How many new consoles the server's consoles announce.
func consoles() -> int:
	return _arrivals.consoles.size()


## The shelf of [param platform_id]'s boxes opened: it announces nothing any more.
func open_shelf(platform_id: String) -> void:
	_take(android.server_shelf_opened(platform_id))


## The player moved past [param game]'s box: it is not new any more.
func leave(game: AndroidServices.ServerGame) -> void:
	var key := ShelfStates.key_of(game.platform_id, game.id)
	if not is_new(key):
		return
	_leaving[key] = true
	changed.emit()
	var answer := await android.leave_server_game(game)
	_leaving.erase(key)
	if answer.ok:
		_unseen.erase(key)
	else:
		Diagnostics.trace("server", "%s not marked as seen (%s): %s" % [key, answer.code, answer.detail])
		changed.emit()


## The player went up to the server's consoles: none is new any more.
func open_consoles() -> void:
	if consoles() > 0:
		_take(android.server_consoles_opened())


func _take(arrivals: AndroidServices.ServerArrivals) -> void:
	_arrivals = arrivals
	_unseen.clear()
	for platform_id in arrivals.unseen:
		for id in arrivals.unseen[platform_id]:
			_unseen[ShelfStates.key_of(platform_id, id.to_int())] = true
	changed.emit()

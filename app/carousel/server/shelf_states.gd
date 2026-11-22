# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShelfStates
extends Node
## Where each game of the server stands on the device, shown on the shelf of boxes ([BoxRow]): the line under the title
## of the box in the middle ([ServerStateLine]) and the mark before its title ([method ServerMarks.draw_state]). A and X on a box act on it;
## nothing downloads but what the player asks for, one game at a time, as the plugin keeps them. X chooses games of one
## kind, to download or downloaded to put in, never both; Y then acts on them all at once ([method use_choice]).

## A downloaded game is to be put in its games (A on its box): the put-in plays, then tells the plugin.
signal put_in_asked(game: AndroidServices.ServerGame)
## Games of [param platform_id] went in its games, their files renamed: its console is to read again.
signal put_in_done(platform_id: String)
## A download ended: [param fetch] downloaded, put in by itself, or failed.
signal finished(fetch: AndroidServices.ServerFetch)
## Games were chosen or let go.
signal choice_changed

## What X chooses a game for: to download it (only on the server, or failed), or, downloaded, to put it in.
enum Kind { NONE, GET, PUT }

const _UNAVAILABLE: Array[StringName] = [&"unreadable_file", &"console_not_added", &"console_coming"]

var android: AndroidServices
var boxes: BoxRow
var line: ServerStateLine
## The middle box's title, its game's mark before it.
var pill: GameTitlePill
## The way up by the clock, whose ring tells how far the downloads under way are off the shelf.
var chip: ShelfChip

## Each game not only on the server, by [method key_of].
var _fetches: Dictionary[String, AndroidServices.ServerFetch] = {}
## The shelf shown, in its order, and the games chosen on it, by [method key_of].
var _shelf: Array[AndroidServices.ServerGame] = []
var _chosen: Dictionary[String, AndroidServices.ServerGame] = {}
var _kind := Kind.NONE
## The middle game's mark as its title last showed it: its state, how far it is downloaded, whether it is chosen.
var _title_mark := []


## Follows where the server's games stand, from now on.
func follow() -> void:
	android.server_downloads_changed.connect(_took)
	android.server_progress_changed.connect(_progressed)
	boxes.faded = func(game: AndroidServices.ServerGame) -> bool: return of(game).state in _UNAVAILABLE
	boxes.selection_changed.connect(func() -> void:
		line.hush()
		show_selected())
	_took(android.server_downloads())


## The shelf of [param games] shown, nothing chosen.
func use_shelf(games: Array[AndroidServices.ServerGame]) -> void:
	_shelf = games
	_chosen.clear()
	show_selected()


## Whether [param games] are the shelf's, in its order.
func holds(games: Array[AndroidServices.ServerGame]) -> bool:
	var id := func(game: AndroidServices.ServerGame) -> int: return game.id
	return games.map(id) == _shelf.map(id)


## Where [param game] stands; its state is empty when it is only on the server.
func of(game: AndroidServices.ServerGame) -> AndroidServices.ServerFetch:
	var fetch: AndroidServices.ServerFetch = _fetches.get(key_of(game.platform_id, game.id), AndroidServices.ServerFetch.new())
	return fetch


## What X would choose a game standing as [param fetch] for: a game the plugin says can be asked for (only on the server,
## sent no state, or failed) to download, one it says can be put in to put in.
static func kind_of(fetch: AndroidServices.ServerFetch) -> Kind:
	if fetch.state == &"" or fetch.askable:
		return Kind.GET
	return Kind.PUT if fetch.puttable else Kind.NONE


## What the games chosen are for; none while nothing is.
func choice() -> Kind:
	return _kind if _chosen else Kind.NONE


func chosen_count() -> int:
	return _chosen.size()


func is_chosen(game: AndroidServices.ServerGame) -> bool:
	return key_of(game.platform_id, game.id) in _chosen


## A on [param game]: asks for it, again after a failure; puts it in the games once downloaded; or says why not.
func accept(game: AndroidServices.ServerGame) -> void:
	var fetch := of(game)
	if fetch.state == &"" or fetch.askable:
		Sounds.play(SoundEffects.Cue.SELECT)
		_let_go(game)
		android.ask_downloads([game])
		Diagnostics.trace("shelf", "A on %s, asked" % game.title)
		return
	var said := ServerMarks.look(fetch.state).said
	if fetch.state == &"ready":
		_let_go(game)
		put_in_asked.emit(game)
	elif said:
		_say(said.format({"console": BoxLook.short_name_of(game.platform_id)}))
	Diagnostics.trace("shelf", "A on %s, %s" % [game.title, of(game).state])


## X on [param game]: taken back while it waits or downloads; else chosen, or let go, when of the kind chosen (a failed
## download chosen at once, to be asked again with the others).
func choose(game: AndroidServices.ServerGame) -> void:
	var fetch := of(game)
	if fetch.state in [&"waiting", &"running"]:
		Sounds.play(SoundEffects.Cue.ERASE)
		android.cancel_downloads([game])
		Diagnostics.trace("shelf", "X on %s, taken back" % game.title)
		return
	var kind := kind_of(fetch)
	if kind == Kind.NONE or (_chosen and kind != choice()):
		Sounds.play(SoundEffects.Cue.ERROR)
		return
	var chosen := key_of(game.platform_id, game.id)
	Sounds.play(SoundEffects.Cue.UNTOGGLE if chosen in _chosen else SoundEffects.Cue.TOGGLE)
	if not _chosen.erase(chosen):
		_chosen[chosen] = game
		_kind = kind
	Diagnostics.trace("shelf", "X on %s, %d chosen" % [game.title, _chosen.size()])
	_changed()


## Y: the games chosen asked for in the shelf's order, or put in their games at once, no put-in played.
func use_choice() -> void:
	var games := _shelf.filter(is_chosen)
	var kind := choice()
	_chosen.clear()
	var chosen: Array[AndroidServices.ServerGame] = []
	chosen.assign(games)
	if kind == Kind.GET:
		Sounds.play(SoundEffects.Cue.SELECT)
		android.ask_downloads(chosen)
	elif kind == Kind.PUT:
		Sounds.play(SoundEffects.Cue.PLACE)
		android.put_in_games(chosen)
	Diagnostics.trace("shelf", "Y on %d chosen, %s" % [games.size(), Kind.keys()[kind]])
	_changed()


## B: the games chosen let go.
func clear_choice() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	_chosen.clear()
	_changed()


## The line of the box in the middle: what A and X do for it is said there only.
func show_selected() -> void:
	if boxes.visible:
		var game := boxes.selected_game()
		line.show_fetch(of(game), is_chosen(game), choice())
		_show_title_mark()


func _took(downloads: AndroidServices.ServerDownloads) -> void:
	var before := _fetches.duplicate()
	var shown := of(boxes.selected_game()).state if boxes.visible else &""
	_fetches.clear()
	for fetch in downloads.games:
		_fetches[key_of(fetch.platform_id, fetch.id)] = fetch
	var ended: Array[AndroidServices.ServerFetch] = []
	var put_in: Array[String] = []
	for key in _fetches:
		var was: AndroidServices.ServerFetch = before.get(key, AndroidServices.ServerFetch.new())
		var now := _fetches[key]
		if was.state in [&"waiting", &"running"] and now.state in [&"ready", &"failed", &"put_in"]:
			ended.append(now)
		# A game seen before that is now in its games: those already in at the start were read with their console.
		if key in before and was.state != &"put_in" and now.state == &"put_in" and now.platform_id not in put_in:
			put_in.append(now.platform_id)
	# A game chosen that is of another kind now (asked for elsewhere, downloaded meanwhile) is let go.
	for key: String in _chosen.keys():
		if kind_of(of(_chosen[key])) != _kind:
			_chosen.erase(key)
	# Told once the plugin renamed the files, so that the console's read finds them.
	for platform_id in put_in:
		put_in_done.emit(platform_id)
	for fetch in ended:
		finished.emit(fetch)
	# A download going on redraws the line only once the selected game's state changes: its mark tells how far.
	if boxes.visible and of(boxes.selected_game()).state != shown:
		show_selected()
	_show_title_mark()
	_show_under_way()


## The download under way went further: its mark, and its line when it is the box in the middle, follow.
func _progressed(progress: AndroidServices.ServerProgress) -> void:
	var fetch: AndroidServices.ServerFetch = _fetches.get(key_of(progress.platform_id, progress.id))
	if fetch == null or fetch.state != &"running":
		return
	fetch.done = progress.done
	_show_title_mark()
	_show_under_way()


func _let_go(game: AndroidServices.ServerGame) -> void:
	if _chosen.erase(key_of(game.platform_id, game.id)):
		_changed()


func _changed() -> void:
	show_selected()
	choice_changed.emit()


## The middle game's mark before its title, drawn again only when it changed.
func _show_title_mark() -> void:
	if not boxes.visible:
		return
	var game := boxes.selected_game()
	var fetch := of(game)
	var shown := [fetch.state, fetch.done, is_chosen(game)]
	if shown == _title_mark:
		return
	_title_mark = shown
	pill.show_mark(ServerMarks.draw_state.bind(fetch.state, fetch.done, shown[2]))


## The chip's ring: the mean of how far each download under way is, as their sizes are not known here.
func _show_under_way() -> void:
	var done := 0
	var running := 0
	for fetch: AndroidServices.ServerFetch in _fetches.values():
		if fetch.state == &"running":
			done += fetch.done
			running += 1
	chip.percent = roundi(done / float(running)) if running else -1


func _say(message: String) -> void:
	Sounds.play(SoundEffects.Cue.ERROR)
	line.say(message)


## A server game's key, by its console and its id on the server: the server's games are told apart by it.
static func key_of(platform_id: String, id: int) -> String:
	return "%s/%d" % [platform_id, id]

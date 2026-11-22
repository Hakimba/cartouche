# SPDX-License-Identifier: GPL-3.0-or-later
class_name GameArt
extends Node
## The games' disc scans the plugin stored (see `Scraper.kt`), as textures, read by an
## [ImageReader] so that labels arriving never stall the carousel. The latest textures are kept,
## the oldest dropped; an image that cannot be read is not read again.

## [method request]ed art of [param game_id] is ready: [method has_texture] is now true.
## Games no source had an image of when last looked for are [method is_absent].
signal loaded(game_id: String)

## How many games on each side of the one a switch lands on, on each console next to this one, are read ahead.
const READ_AHEAD := 2

## How many textures are kept, the oldest dropped first: at least what the row shows, the pick and its two neighbours,
## and the labels read ahead for both switches ([method fit]).
var room := 24

var _art: Dictionary[String, AndroidServices.Art] = {}
## Textures made, by game id, the latest last.
var _textures: Dictionary[String, Texture2D] = {}
var _unreadable: Dictionary[String, bool] = {}
var _absent: Dictionary[String, bool] = {}
var _reader := ImageReader.new()


# The reader is its child from the start: art not in the tree yet is freed with it.
func _init() -> void:
	add_child(_reader)
	_reader.read.connect(_on_read)


## Keeps room for a row of [param places] places, its pick's three and the labels read ahead for both switches: what
## is read ahead never pushes out what the row shows.
func fit(places: int) -> void:
	room = maxi(room, places + 3 + 2 * (2 * READ_AHEAD + 1))


## Adds [param art], stored for a game, replacing what it had: an image of what it had, read or
## being read, is dropped. With [param image], the image already read: [signal loaded] tells it is
## ready at once.
func add(art: AndroidServices.Art, image: Texture2D = null) -> void:
	_forget(art.game_id)
	_art[art.game_id] = art
	if image:
		_keep(art.game_id, image)


## Forgets the art of the games not in [param games] (a platform removed or rescanned).
func keep_only(games: Array[AndroidServices.Game]) -> void:
	var kept: Dictionary[String, bool] = {}
	for game in games:
		kept[game.id] = true
	for known: Dictionary in [_art, _textures, _unreadable, _absent]:
		for game_id: String in known.keys():
			if game_id not in kept:
				known.erase(game_id)
				_reader.cancel(game_id)


## Drops the textures of the games not in [param games], read again when asked: while a game runs, only the labels
## the row needs keep their picture on the graphics card.
func keep_textures(games: Array[AndroidServices.Game]) -> void:
	var kept: Dictionary[String, bool] = {}
	for game in games:
		kept[game.id] = true
	var pixels := 0
	var dropped := 0
	for game_id: String in _textures.keys():
		if game_id not in kept:
			pixels += _textures[game_id].get_width() * _textures[game_id].get_height()
			_textures.erase(game_id)
			dropped += 1
	# Four bytes a pixel, a third more for the mipmaps (see ImageReader).
	Diagnostics.trace("memory", "label pictures: %d released (%.1f MB), %d kept" % [dropped, pixels * 16.0 / 3.0 / 1e6,
		_textures.size()])


## No source has an image of [param game_id], looked for: what it had is dropped.
func mark_absent(game_id: String) -> void:
	_forget(game_id)
	_absent[game_id] = true


## Whether no source had an image of [param game] when it was last looked for.
func is_absent(game: AndroidServices.Game) -> bool:
	return game.id in _absent


## Whether [param game] has a stored image.
func has_art(game: AndroidServices.Game) -> bool:
	return game.id in _art


func has_texture(game: AndroidServices.Game) -> bool:
	return game.id in _textures


## The texture of a game that [method has_texture].
func texture(game: AndroidServices.Game) -> Texture2D:
	# Shown last: the oldest shown goes first when room is needed.
	var shown: Texture2D = _textures[game.id]
	_textures.erase(game.id)
	_textures[game.id] = shown
	return shown


## Starts reading [param game]'s image, unless it has no art, has its texture, is being read or
## could not be read; [signal loaded] tells when it is ready.
func request(game: AndroidServices.Game) -> void:
	var id := game.id
	if not has_art(game) or id in _textures or _reader.is_reading(id) or id in _unreadable:
		return
	_reader.request(id, _art[id].path, game.title)


## Whether [param game]'s image is being read.
func is_reading(game: AndroidServices.Game) -> bool:
	return _reader.is_reading(game.id)


## Stops reading [param game]'s image when it is [param away] games from the one selected: further than half the
## textures kept, it would be dropped before the row came back to it. Whether it was stopped.
func cancel_far(game: AndroidServices.Game, away: int) -> bool:
	if away * 2 <= room:
		return false
	_reader.cancel(game.id)
	return true


func _on_read(game_id: String, read: Texture2D) -> void:
	if not read:
		_unreadable[game_id] = true
		return
	_keep(game_id, read)


func _forget(game_id: String) -> void:
	for known: Dictionary in [_art, _textures, _unreadable, _absent]:
		known.erase(game_id)
	_reader.cancel(game_id)


func _keep(game_id: String, kept: Texture2D) -> void:
	if _textures.size() >= room:
		_textures.erase(_textures.keys()[0])
	_textures[game_id] = kept
	loaded.emit(game_id)

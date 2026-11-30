# SPDX-License-Identifier: GPL-3.0-or-later
class_name ShellColours
extends RefCounted
## The shell finish the user gave each game's cartridge, by game id; a game not in it keeps the original. Kept in one
## small JSON file, written whole or not at all and read once; with no [member path], in memory only (tests). A file
## that cannot be read only means every cartridge is original: it is set aside, never overwritten.

const FILE := "user://cartridge-colours.json"
const VERSION := 1

var path := ""
var _finishes: Dictionary[String, ShellFinish] = {}
var _read := false


func _init(file := "") -> void:
	path = file


## The finish of [param game_id]'s cartridge.
func of(game_id: String) -> ShellFinish:
	_load()
	return _finishes.get(game_id, ShellFinish.new())


## Gives [param game_id]'s cartridge [param finish]; the original takes its entry out. False when it could not be
## written: the choice stands for this run only.
func keep(game_id: String, finish: ShellFinish) -> bool:
	_load()
	if finish.is_original():
		_finishes.erase(game_id)
	else:
		_finishes[game_id] = finish
	return _save()


func _load() -> void:
	if _read:
		return
	_read = true
	if path.is_empty() or not FileAccess.file_exists(path):
		return
	var json := JSON.new()
	var parsed: Variant = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
	var stored: Dictionary = parsed if parsed is Dictionary else {}
	var listed: Variant = stored.get("games") if stored.get("version", 0) == VERSION else null
	if not listed is Dictionary:
		var aside := "%s.unreadable-%d" % [path, Time.get_unix_time_from_system()]
		DirAccess.rename_absolute(path, aside)
		Diagnostics.trace("properties", "cartridge colours unreadable, set aside: all original")
		return
	var games: Dictionary = listed
	for id: Variant in games:
		var finish := ShellFinish.from_dict(games[id])
		if not finish.is_original():
			_finishes[str(id)] = finish


func _save() -> bool:
	if path.is_empty():
		return true
	var games := {}
	for id in _finishes:
		games[id] = _finishes[id].to_dict()
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"version": VERSION, "games": games}))
	file.close()
	return DirAccess.rename_absolute(temporary, path) == OK

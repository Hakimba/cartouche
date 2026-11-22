# SPDX-License-Identifier: GPL-3.0-or-later
class_name ServerNotice
extends Control
## At the bottom centre, over the shelf, the games, the consoles or the settings: one notice for every game of the
## server whose download ended, however many. One game says its title ("Okami is downloaded · PS2"); several say how
## many, then their names while few, or how many per console; failures keep a red line of their own. A game ending
## while it shows joins it, and its wait starts again; one ending as it leaves waits for the next. It only informs: it
## takes no press and no finger. While it passes, the bottom band ([HintRow]) gives way to it. What ends while a game
## is played waits for the return, then shows as one.

## How it comes, stays (again from a game joining it), goes, grows to take a game in, waits before the next, and
## waits after the return from a game, in seconds.
const ENTER_S := 0.32
const HOLD_S := 4.0
const LEAVE_S := 0.28
const MORPH_S := 0.36
const GAP_S := 0.3
const BACK_S := 0.5
## Its bottom edge on the frame, its widest, and how many games it names before counting them by console.
const BOTTOM := 936.0
const MAX_WIDTH := 900.0
const NAMES := 3
const _HEAD := 50.0
const _LINE := 30.0
const _TOP := 13.0
const _PAD := Vector2(16.0, 26.0)
const _MARK := 30.0
const _ICON := 19.0
const _GAP := 12.0
const _LINES_X := 58.0
const _RADIUS := 30.0
const _FAILED := Color("#a82020")

## Whether games ending are told (the `notifications` setting).
var on := true
## Whether a screen it may pass over is in front.
var allowed := func() -> bool: return true
## Whether a game is played: what ends meanwhile waits for the return.
var away := func() -> bool: return false

## The games told, those before the last joined, and those waiting for the next.
var _told: Array[AndroidServices.ServerFetch] = []
var _before: Array[AndroidServices.ServerFetch] = []
var _waiting: Array[AndroidServices.ServerFetch] = []
## How long it has shown, when the last game joined it (negative: none did), and when it starts to go.
var _age := 0.0
var _joined := -1.0
var _leaves := 0.0
## Whether it was heard: its sound plays as it first shows, not as it is told.
var _heard := false
## Seconds before what waits may show, after the return from a game.
var _back := 0.0
var _was_away := false
var _shown := Content.new()
var _shown_before := Content.new()
var _card := SatinPanel.Backing.new(self, StudioTokens.Look.SATIN)


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	add_to_group(ButtonGlyph.GROUP)
	set_process(false)
	hide()


func _process(delta: float) -> void:
	var gone: bool = away.call()
	if _was_away and not gone:
		_back = BACK_S
	_was_away = gone
	_back = maxf(_back - delta, 0.0)
	if not allowed.call():
		_present(0.0)
		return
	if not _told.is_empty():
		_age += delta
		if _age >= _leaves + LEAVE_S + GAP_S:
			_told.clear()
	if _told.is_empty() and not _waiting.is_empty() and not gone and _back <= 0.0:
		_start(_waiting.duplicate())
		_waiting.clear()
	if _told.is_empty():
		_present(0.0)
		set_process(not _waiting.is_empty())
		return
	if not _heard:
		_heard = true
		Sounds.play(SoundEffects.Cue.NOTICE)
	_present(_presence())


## [param fetch], downloaded, put in by itself or failed, is told: in the notice showing, or the next.
func tell(fetch: AndroidServices.ServerFetch) -> void:
	if not on:
		return
	Diagnostics.trace("notice", "%s %s" % [fetch.title, fetch.state])
	set_process(true)
	var gone: bool = away.call()
	if gone or (not _told.is_empty() and _age >= _leaves):
		_waiting.append(fetch)
	elif not _told.is_empty():
		_before = _told.duplicate()
		_told.append(fetch)
		_joined = _age
		_leaves = maxf(ENTER_S, _age) + HOLD_S
		_compose()
	else:
		_start([fetch])


func _start(fetches: Array[AndroidServices.ServerFetch]) -> void:
	_told = fetches
	_before = []
	_age = 0.0
	_joined = -1.0
	_leaves = ENTER_S + HOLD_S
	_heard = false
	_compose()


## How present it is: coming, staying, going.
func _presence() -> float:
	if _age < ENTER_S:
		return Motion.phase(_age, 0.0, ENTER_S, Motion.Easing.EASE_OUT)
	return 1.0 - Motion.phase(_age, _leaves, LEAVE_S, Motion.Easing.EASE_IN)


func _present(presence: float) -> void:
	visible = presence > 0.001
	modulate.a = minf(1.0, presence * 1.5)
	get_tree().set_group(HintRow.GROUP, &"room", 1.0 - presence)
	if not visible:
		return
	var grown := Motion.phase(_age - _joined, 0.0, MORPH_S, Motion.Easing.EASE_OUT) if _joined >= 0.0 else 1.0
	var height := lerpf(_height(_shown_before), _height(_shown), grown)
	var layout := ScreenLayout.at(get_viewport())
	var low := layout.bottom(Vector2(0.0, CarouselLayout.FRAME.y + 16.0)).y
	var high := layout.bottom(Vector2(0.0, BOTTOM - height)).y
	size = Vector2(_shown.width, height)
	position = Vector2((layout.size.x - size.x) / 2.0, lerpf(low, high, presence))
	queue_redraw()


func _draw() -> void:
	_card.place(Rect2(Vector2.ZERO, size), _RADIUS)
	var head_y := _TOP + _HEAD / 2.0
	var mark := Rect2(_PAD.x, head_y - _MARK / 2.0, _MARK, _MARK)
	var grown := Motion.phase(_age - _joined, 0.0, MORPH_S) if _joined >= 0.0 else 1.0
	draw_set_transform(mark.get_center(), 0.0, Vector2.ONE * (1.0 + 0.3 * sin(PI * grown)))
	draw_circle(Vector2.ZERO, _MARK / 2.0, ServerMarks.RED if _shown.failed else ServerMarks.GREEN, true, -1.0, true)
	ServerMarks.draw(self, ServerMarks.Mark.BANG if _shown.failed else ServerMarks.Mark.CHECK,
		Rect2(-Vector2.ONE * _ICON / 2.0, Vector2.ONE * _ICON), Color.WHITE)
	draw_set_transform(Vector2.ZERO)
	var x := mark.end.x + _GAP
	var ink := Backdrop.palette.ink
	_shown.head.draw(self, Vector2(x, head_y - _shown.head.height / 2.0), ink)
	if _shown.sub.text:
		_shown.sub.draw(self, Vector2(x + _shown.head.width + _GAP, head_y - _shown.sub.height / 2.0), Backdrop.palette.mute)
	for i in _shown.lines.size():
		var line := _shown.lines[i]
		line.draw(self, Vector2(_LINES_X, _TOP + _HEAD + i * _LINE + (_LINE - line.height) / 2.0),
			_FAILED if i == _shown.failed_line else ink)


func _compose() -> void:
	_shown_before = _content(_before) if _before else _content(_told)
	_shown = _content(_told)


static func _height(content: Content) -> float:
	return _TOP + _HEAD + _LINE * content.lines.size() + (8.0 if content.lines else 13.0)


## What tells [param fetches]: its head, the words after it, and its lines.
func _content(fetches: Array[AndroidServices.ServerFetch]) -> Content:
	var done: Array[AndroidServices.ServerFetch] = []
	var failed: Array[AndroidServices.ServerFetch] = []
	for fetch in fetches:
		(failed if fetch.state == &"failed" else done).append(fetch)
	var content := Content.new()
	content.failed = done.is_empty()
	# Games put in by themselves (the setting "After a download") are told as in the games.
	var auto := done.any(func(fetch: AndroidServices.ServerFetch) -> bool: return fetch.state == &"put_in")
	var head := ""
	var sub := ""
	var lines: Array[String] = []
	# One game downloaded, or failed alone, is named; the failures beside it keep their line.
	if done.size() == 1 or fetches.size() == 1:
		var only: AndroidServices.ServerFetch = done[0] if done else failed[0]
		head = only.title
		var console := {"console": BoxLook.short_name_of(only.platform_id)}
		sub = (tr("could not be downloaded · {console}") if content.failed
			else tr("is in your games · {console}") if auto else tr("is downloaded · {console}")).format(console)
	elif done:
		head = (tr("{count} games put in your games") if auto else tr("{count} games downloaded")).format({"count": done.size()})
	else:
		head = tr("{count} failures").format({"count": failed.size()})
	if done.size() >= 2:
		lines.append(_named(done) if done.size() <= NAMES else _counted(done))
	if failed and fetches.size() > 1:
		var names := _titles(failed.slice(0, NAMES))
		if failed.size() > NAMES:
			names += ", +%d" % (failed.size() - NAMES)
		content.failed_line = lines.size()
		lines.append(tr("Failed: {games}").format({"games": names}))
	content.head = StudioText.new(head, StudioTokens.Face.JAKARTA_800, 26.0)
	content.sub = StudioText.new(sub, StudioTokens.Face.JAKARTA_700, 19.0)
	var room := MAX_WIDTH - _PAD.x - _MARK - _GAP - _PAD.y
	content.head.fit(room)
	content.sub.fit(room - content.head.width - _GAP)
	var width := _PAD.x + _MARK + _GAP + content.head.width + (_GAP + content.sub.width if sub else 0.0) + _PAD.y
	for text in lines:
		var line := StudioText.new(text, StudioTokens.Face.JAKARTA_700, 19.0)
		line.fit(MAX_WIDTH - _LINES_X - _PAD.y)
		content.lines.append(line)
		width = maxf(width, _LINES_X + line.width + _PAD.y)
	content.width = width
	return content


## The games of [param fetches] by name, and their console when they share one.
static func _named(fetches: Array[AndroidServices.ServerFetch]) -> String:
	var consoles := {}
	for fetch in fetches:
		consoles[fetch.platform_id] = true
	return _titles(fetches) + (" · " + BoxLook.short_name_of(fetches[0].platform_id) if consoles.size() == 1 else "")


static func _titles(fetches: Array[AndroidServices.ServerFetch]) -> String:
	var titles := PackedStringArray()
	for fetch in fetches:
		titles.append(fetch.title)
	return ", ".join(titles)


## How many of [param fetches] each console has: "PS2 3 · GameCube 2".
static func _counted(fetches: Array[AndroidServices.ServerFetch]) -> String:
	var counts: Dictionary[String, int] = {}
	for fetch in fetches:
		counts[BoxLook.short_name_of(fetch.platform_id)] = counts.get(BoxLook.short_name_of(fetch.platform_id), 0) + 1
	var parts := PackedStringArray()
	for console in counts:
		parts.append("%s %d" % [console, counts[console]])
	return " · ".join(parts)


## What the notice shows: its head and the words after it, its lines (one of them red, of the failures), its width,
## and whether nothing of it downloaded.
class Content:
	var head := StudioText.new("", StudioTokens.Face.JAKARTA_800, 26.0)
	var sub := StudioText.new("", StudioTokens.Face.JAKARTA_700, 19.0)
	var lines: Array[StudioText] = []
	var failed_line := -1
	var width := 0.0
	var failed := false

# SPDX-License-Identifier: GPL-3.0-or-later
extends GdUnitTestSuite

enum Outcome {
	CHECK_REFUSED,
	START_REFUSED,
	AWAY_AND_BACK,
	BACK_BEFORE_THE_ANSWER,
	BACK_BEFORE_NO_ANSWER,
	LEFT_BEFORE_THE_ANSWER,
	NEVER_LEFT,
	CHECK_NEVER_ANSWERED,
	START_NEVER_ANSWERED,
	## Answered only once the launch gave up waiting: the answer must change nothing.
	CHECK_ANSWERED_TOO_LATE,
	START_REFUSED_TOO_LATE,
}
## What is under way as A is pressed.
enum Press { NOTHING, DIRECTION, STICK }

const Fixtures := preload("res://test/carousel/fixtures.gd")
const FAILURES: Array[StringName] = [&"not_installed", &"no_player", &"game_missing", &"activity_not_found", &"unexpected"]
const BUTTONS: Array[StringName] = [&"carousel_left", &"carousel_right", &"screen_back", &"ui_accept"]
## INV-21's bound on waiting, in seconds, and the longest frame the test draws.
const WAIT_S := 5.0
const LONGEST_FRAME_S := 1.0 / 20.0
const WAITING: Array[GameLaunch.Stage] = [GameLaunch.Stage.STARTING, GameLaunch.Stage.STARTING_LEFT,
	GameLaunch.Stage.STARTING_BACK, GameLaunch.Stage.AWAY, GameLaunch.Stage.AWAY_LEFT]
## Where leaving for another app and coming back must change nothing.
const UNAFFECTED: Array[GameLaunch.Stage] = [GameLaunch.Stage.CHECKING, GameLaunch.Stage.INSERTING, GameLaunch.Stage.SHOWING]

## Counts the failures of the launch under test, beside the carousel's own receiver.
var _counting := func(_code: StringName) -> void: pass
## Frames of launches into the console, and the most the disc turned on its spindle there.
var _console_frames := 0
var _spun := 0.0


func test_inv_21_whatever_the_launch_comes_to_the_carousel_shows_again_as_it_was_and_nothing_acted_meanwhile() -> void:
	# Games put into their console by its own steps (the black grown from the seat, the screen faded),
	# and by the placeholder (the NES as if it had no steps of its own).
	for platform: String in ["ps2", "gba", "nes"]:
		var carousel := await _carousel(platform)
		if platform == "nes":
			var manifest: ConsoleManifest = carousel._appearance.console_of("nes").duplicate()
			manifest.launch = ""
			carousel._appearance._consoles["nes"] = manifest
		var random := Fixtures.cases(80)
		var outcomes: Dictionary[Outcome, int] = {}
		for i in 80:
			if is_failure():
				return
			var outcome: Outcome = random.randi_range(0, Outcome.size() - 1) as Outcome
			outcomes[outcome] = outcomes.get(outcome, 0) + 1
			_check_launch(carousel, outcome, random)
		assert_int(outcomes.size()).is_equal(Outcome.size())
	assert_int(_console_frames).is_greater(500)
	assert_float(_spun).is_greater(TAU)


func test_a_game_that_cannot_start_plays_nothing_while_it_is_checked_nor_after() -> void:
	var carousel := await _carousel()
	var launch := carousel._game_launch
	var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
	android.failures[Fixtures.Request.CHECK_LAUNCH] = &"game_missing"
	android.answers[Fixtures.Request.CHECK_LAUNCH] = Fixtures.Answer.HELD
	launch.android = android
	var codes := _codes(launch)
	var as_it_was := _presence(launch)
	carousel._unhandled_input(Fixtures.button(&"ui_accept", true))
	for frame in 20:
		if frame == 10:
			android.release()
		Fixtures.step_frame(carousel)
		_assert_nothing_shown(carousel, as_it_was)
	assert_bool(launch.is_busy()).is_false()
	assert_int(android.starts).is_equal(0)
	assert_array(codes).is_equal([&"game_missing"])


func test_a_game_launched_as_the_hints_come_gives_them_back_whole() -> void:
	var carousel: Carousel = await Fixtures.shown_carousel(self)
	Fixtures.press(carousel, &"ui_accept")
	Fixtures.step_until(carousel, Carousel.Screen.GAMES)
	var launch := carousel._game_launch
	var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
	android.failures[Fixtures.Request.START_LAUNCH] = &"not_installed"
	launch.android = android
	carousel._unhandled_input(Fixtures.button(&"ui_accept", true))
	for frame in 1000:
		if not launch.is_busy():
			break
		Fixtures.step_frame(carousel)
	assert_int(android.starts).is_equal(1)
	assert_float(carousel._games_hints.modulate.a).is_equal(1.0)


func test_a_game_whose_saves_need_a_folder_says_why_opens_the_picker_once_then_launches_given_or_not() -> void:
	var carousel := await _carousel("gba")
	var launch := carousel._game_launch
	for given: bool in [true, false]:
		var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
		android.ask = {"ask": "console", "emulator": "EX+", "platform": "gba"}
		android.answers[Fixtures.Request.PICK_SAVE_FOLDER] = Fixtures.Answer.HELD
		if not given:
			android.failures[Fixtures.Request.PICK_SAVE_FOLDER] = &"cancelled"
		android.failures[Fixtures.Request.START_LAUNCH] = &"not_installed"
		launch.android = android
		carousel._message.hide()
		carousel._unhandled_input(Fixtures.button(&"ui_accept", true))
		Fixtures.step_frame(carousel)
		assert_int(launch._stage).is_equal(GameLaunch.Stage.ASKING)
		assert_str(carousel._message.text).is_equal(tr("Your saves go beside your games: allow this folder."))
		assert_bool(carousel._message.visible).is_true()
		# The reason is read before the picker covers it.
		Fixtures.step_frame(carousel, GameLaunch.ASK_READ_S / 2.0)
		assert_int(android.picks).is_equal(0)
		Fixtures.step_frame(carousel, GameLaunch.ASK_READ_S)
		assert_int(android.picks).is_equal(1)
		# The picker is another app: Android pauses Cartouche, the player takes their time, nothing gives up.
		launch.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		for frame in 10:
			Fixtures.step_frame(carousel, GameLaunch.WAIT_TIMEOUT_S)
		launch.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		assert_int(launch._stage).is_equal(GameLaunch.Stage.PICKING)
		assert_int(android.starts).is_equal(0)
		android.release()
		for frame in 1000:
			if not launch.is_busy():
				break
			Fixtures.step_frame(carousel)
		assert_int(android.picks).is_equal(1)
		assert_int(android.starts).is_equal(1)


## One launch that comes to [param outcome], with presses under way and random inputs meanwhile.
func _check_launch(carousel: Carousel, outcome: Outcome, random: RandomNumberGenerator) -> void:
	var launch := carousel._game_launch
	var row := carousel._row
	var android := _android(outcome, launch, random)
	var codes := _codes(launch)
	carousel._message.hide()
	var press: Press = random.randi_range(0, Press.size() - 1) as Press
	_press(carousel, press, random)
	var as_it_was := _presence(launch)
	carousel._unhandled_input(Fixtures.button(&"ui_accept", true))
	var game := row.selected_game().id
	var shelf: int = carousel._shelf
	var turned := row._turn.turned
	var stood := row._placed[row.selected_index()].transform
	var frames := 0
	# The longest a waiting stage has lasted.
	var waited_s := 0.0
	var stages: Array[GameLaunch.Stage] = []
	while launch.is_busy() and frames < 5000:
		if launch._stage not in stages:
			stages.append(launch._stage)
			if launch._stage == GameLaunch.Stage.INSERTING:
				# From where the game stood as the insertion started, before its first frame.
				assert_bool(launch._start.is_equal_approx(stood)).is_true()
				# Into the console for every platform that has one.
				assert_bool(launch._into_console).is_equal(carousel._shelves[shelf].platform_id != "atari2600")
		_leave_or_come_back(launch, outcome, random)
		if random.randf() < 0.3:
			carousel._unhandled_input(Fixtures.button(BUTTONS[random.randi_range(0, BUTTONS.size() - 1)], random.randf() < 0.5))
		assert_str(row.selected_game().id).is_equal(game)
		assert_int(carousel._shelf).is_equal(shelf)
		assert_bool(row._turn.turned.is_equal_approx(turned)).is_true()
		if launch._stage == GameLaunch.Stage.CHECKING:
			_assert_nothing_shown(carousel, as_it_was)
		if launch._stage == GameLaunch.Stage.INSERTING and launch._into_console:
			if launch._clock_s >= launch.sequence.seated_s():
				_assert_on_the_console_spindle(carousel)
			_assert_into_the_console(carousel)
			_console_frames += 1
		elif launch._stage == GameLaunch.Stage.INSERTING and launch._clock_s >= launch._insertion.seated_s() + launch._insertion.bounce_s:
			_assert_on_the_spindle(launch, row)
		var delta := random.randf_range(1.0 / 120.0, LONGEST_FRAME_S)
		if launch._stage in WAITING:
			_assert_black(launch)
			waited_s = maxf(waited_s, launch._stage_s)
		# Answers come between frames, the launch may end with them: nothing is pressed after.
		if random.randf() < 0.3:
			android.released.emit()
		stood = row._placed[row.selected_index()].transform
		Fixtures.step_frame(carousel, delta)
		frames += 1
	if outcome in [Outcome.CHECK_ANSWERED_TOO_LATE, Outcome.START_REFUSED_TOO_LATE]:
		for request: Fixtures.Request in android.answers:
			if android.answers[request] == Fixtures.Answer.NEVER:
				android.answers[request] = Fixtures.Answer.AT_ONCE
		android.released.emit()
	Fixtures.step_frame(carousel)
	var case: String = Outcome.keys()[outcome]
	assert_bool(launch.is_busy()).override_failure_message("%s: still busy" % case).is_false()
	assert_int(android.checks).is_equal(1)
	assert_int(android.picks).is_equal(0)
	var checked := outcome not in [Outcome.CHECK_REFUSED, Outcome.CHECK_NEVER_ANSWERED, Outcome.CHECK_ANSWERED_TOO_LATE]
	assert_int(android.starts).is_equal(1 if checked else 0)
	assert_str(row.selected_game().id).is_equal(game)
	assert_array(codes).override_failure_message("%s: %s" % [case, codes]).is_equal(_failures(outcome, android))
	assert_bool(carousel._message.visible).is_equal(not codes.is_empty())
	_assert_waited(outcome, stages, waited_s)
	_assert_as_before_the_launch(carousel, as_it_was)
	_let_go(carousel)


## A direction held, the stick pushed or Select held as A is pressed, some frames already under way.
func _press(carousel: Carousel, press: Press, random: RandomNumberGenerator) -> void:
	match press:
		Press.DIRECTION:
			carousel._unhandled_input(Fixtures.button(BUTTONS[random.randi_range(0, 1)], true))
		Press.STICK:
			Input.action_press(&"inspect_right", random.randf_range(0.3, 1.0))
	for frame in random.randi_range(0, 30):
		Fixtures.step_frame(carousel)


## Everything pressed is let go for the next case, where it would act.
func _let_go(carousel: Carousel) -> void:
	Input.action_release(&"inspect_right")
	carousel._direction = HeldDirection.new()


## Android leaving for the emulator and coming back, as [param outcome] has it, and at any time where
## it must change nothing.
func _leave_or_come_back(launch: GameLaunch, outcome: Outcome, random: RandomNumberGenerator) -> void:
	if launch._stage in UNAFFECTED and random.randf() < 0.02:
		_leave_and_come_back(launch)
	if outcome == Outcome.AWAY_AND_BACK and launch._stage == GameLaunch.Stage.AWAY and random.randf() < 0.05:
		_leave_and_come_back(launch)
	# Some time away, the screen still black, before coming back.
	if outcome == Outcome.LEFT_BEFORE_THE_ANSWER and launch._stage == GameLaunch.Stage.AWAY_LEFT and random.randf() < 0.1:
		launch.notification(Node.NOTIFICATION_APPLICATION_RESUMED)


## The failures the launch reports when it comes to [param outcome].
func _failures(outcome: Outcome, android: Fixtures.FakeAndroid) -> Array[StringName]:
	match outcome:
		Outcome.CHECK_REFUSED:
			return [android.failures[Fixtures.Request.CHECK_LAUNCH]]
		Outcome.START_REFUSED:
			return [android.failures[Fixtures.Request.START_LAUNCH]]
		Outcome.CHECK_NEVER_ANSWERED, Outcome.CHECK_ANSWERED_TOO_LATE:
			return [&"timeout"]
	return []


## A started game keeps the screen black until the user comes back, or for 5 s while the launch
## waits for an answer or for Android, and no longer.
func _assert_waited(outcome: Outcome, stages: Array[GameLaunch.Stage], waited_s: float) -> void:
	assert_float(waited_s).is_less_equal(WAIT_S + LONGEST_FRAME_S)
	match outcome:
		Outcome.AWAY_AND_BACK:
			assert_array(stages).contains([GameLaunch.Stage.AWAY])
		Outcome.LEFT_BEFORE_THE_ANSWER:
			assert_array(stages).contains([GameLaunch.Stage.AWAY_LEFT])
		Outcome.BACK_BEFORE_THE_ANSWER:
			# Back already: the carousel shows as soon as the start is answered, never waiting for
			# the user to come back.
			assert_array(stages).not_contains([GameLaunch.Stage.AWAY, GameLaunch.Stage.AWAY_LEFT])
		Outcome.NEVER_LEFT, Outcome.START_NEVER_ANSWERED, Outcome.START_REFUSED_TOO_LATE, Outcome.BACK_BEFORE_NO_ANSWER:
			assert_float(waited_s).is_greater_equal(WAIT_S - LONGEST_FRAME_S)


func test_a_game_goes_into_its_console_from_as_far_as_its_own_medium_is_long() -> void:
	# Cartridges slid in, the NES as if it had no steps of its own: a Famicom cartridge, shorter, comes
	# from nearer than an NES one.
	var carousel := await _carousel("nes")
	var manifest: ConsoleManifest = carousel._appearance.console_of("nes").duplicate()
	manifest.launch = ""
	carousel._appearance._consoles["nes"] = manifest
	var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
	android.failures[Fixtures.Request.CHECK_LAUNCH] = &"not_installed"
	carousel._game_launch.android = android
	var platform := Fixtures.platform("nes")
	var lifts: Dictionary[String, float] = {}
	for medium: String in ["famicom_cart", "nes_cart"]:
		carousel._row.selected_game().medium = medium
		Fixtures.press(carousel, &"ui_accept")
		await await_idle_frame()
		var animation := carousel._sequence._animation
		assert_object(animation).is_same(carousel._appearance.animation_of(platform, medium))
		# Still on the games screen, as before the launch.
		assert_float(carousel._sequence._at_s).is_equal(LaunchAnimation.moment(animation, &"games"))
		var lift := animation.find_track(^"Sequence:disc_lift", Animation.TYPE_VALUE)
		lifts[medium] = animation.value_track_interpolate(lift, LaunchAnimation.moment(animation, &"launch"))
	assert_float(lifts["famicom_cart"]).is_less(lifts["nes_cart"])
	assert_int(android.checks).is_equal(2)


func test_a_preview_of_the_launch_starts_no_game_and_gives_the_carousel_back_at_its_end_or_once_ended() -> void:
	var carousel := await _carousel("ps2")
	var launch := carousel._game_launch
	var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
	launch.android = android
	for ended_early: bool in [false, true]:
		launch.preview(0.0)
		assert_bool(launch.is_previewing() and launch.is_inserting()).is_true()
		Fixtures.step_frame(carousel)
		if ended_early:
			launch.end_preview()
			assert_bool(launch.is_previewing()).is_false()
		for frame in 1200:
			if not launch.is_busy():
				break
			Fixtures.step_frame(carousel)
		assert_bool(launch.is_busy() or launch.is_previewing()).is_false()
	assert_int(android.checks + android.starts).is_equal(0)


## The carousel on the games screen of [param platform].
func _carousel(platform := "gba") -> Carousel:
	var carousel: Carousel = await Fixtures.shown_carousel(self)
	for i in carousel._shelves.size():
		if carousel._shelves[carousel._shelf].platform_id == platform:
			break
		Fixtures.press(carousel, &"carousel_right")
	assert_str(carousel._shelves[carousel._shelf].platform_id).is_equal(platform)
	Fixtures.press(carousel, &"ui_accept")
	Fixtures.step_until(carousel, Carousel.Screen.GAMES)
	# The hints' arrival at its end.
	carousel._games_hint_fade.custom_step(10.0)
	return carousel


## A fake answering as [param outcome] needs, late now and then.
func _android(outcome: Outcome, launch: GameLaunch, random: RandomNumberGenerator) -> Fixtures.FakeAndroid:
	var android: Fixtures.FakeAndroid = auto_free(Fixtures.FakeAndroid.new())
	launch.android = android
	if random.randf() < 0.5:
		android.answers[Fixtures.Request.CHECK_LAUNCH] = Fixtures.Answer.HELD
		android.answers[Fixtures.Request.START_LAUNCH] = Fixtures.Answer.HELD
	var failure := FAILURES[random.randi_range(0, FAILURES.size() - 1)]
	match outcome:
		Outcome.CHECK_REFUSED:
			android.failures[Fixtures.Request.CHECK_LAUNCH] = failure
		Outcome.START_REFUSED:
			android.failures[Fixtures.Request.START_LAUNCH] = failure
		Outcome.BACK_BEFORE_THE_ANSWER:
			android.on_start = func() -> void: _leave_and_come_back(launch)
		Outcome.BACK_BEFORE_NO_ANSWER:
			android.on_start = func() -> void: _leave_and_come_back(launch)
			android.answers[Fixtures.Request.START_LAUNCH] = Fixtures.Answer.NEVER
		Outcome.LEFT_BEFORE_THE_ANSWER:
			android.on_start = func() -> void: launch.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		Outcome.CHECK_NEVER_ANSWERED, Outcome.CHECK_ANSWERED_TOO_LATE:
			android.answers[Fixtures.Request.CHECK_LAUNCH] = Fixtures.Answer.NEVER
		Outcome.START_NEVER_ANSWERED:
			android.answers[Fixtures.Request.START_LAUNCH] = Fixtures.Answer.NEVER
		Outcome.START_REFUSED_TOO_LATE:
			android.answers[Fixtures.Request.START_LAUNCH] = Fixtures.Answer.NEVER
			android.failures[Fixtures.Request.START_LAUNCH] = failure
	return android


## The codes of the failures [param launch] reports from now on.
func _codes(launch: GameLaunch) -> Array[StringName]:
	var codes: Array[StringName] = []
	if launch.failed.is_connected(_counting):
		launch.failed.disconnect(_counting)
	_counting = func(code: StringName) -> void: codes.append(code)
	launch.failed.connect(_counting)
	return codes


func _leave_and_come_back(launch: GameLaunch) -> void:
	launch.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	launch.notification(Node.NOTIFICATION_APPLICATION_RESUMED)


## How present each control of [param launch] is once the press that launches ends what was still fading in (the
## hints, L2 and R2).
func _presence(launch: GameLaunch) -> Dictionary[CanvasItem, float]:
	var carousel: Carousel = launch.get_parent()
	carousel._hints_arrived()
	carousel._switches.arrive()
	var presence: Dictionary[CanvasItem, float] = {}
	for control in launch.controls:
		presence[control] = control.modulate.a
	return presence


## While a game is checked, nothing of a launch shows: the controls are as [param as_it_was].
func _assert_nothing_shown(carousel: Carousel, as_it_was: Dictionary[CanvasItem, float]) -> void:
	var launch := carousel._game_launch
	assert_bool(launch.blackout.visible).is_false()
	assert_bool(launch.spindle.visible).is_false()
	assert_int(carousel._row.standing().mode).is_not_equal(SelectedStand.Mode.OUTSIDE)
	for control: CanvasItem in launch.controls:
		assert_float(control.modulate.a).is_equal(as_it_was[control])


## Once seated, the game is on its console's spindle.
func _assert_on_the_console_spindle(carousel: Carousel) -> void:
	var row := carousel._row
	var console: ConsoleModel = carousel._consoles.selected().model
	var place: ShelfPlace = row._placed[row.selected_index()]
	var seat := row.global_transform.affine_inverse() * console.global_transform * console.seat()
	var model: Node3D = place.shown._label_mesh.get_parent()
	var on_console := console.global_transform * console.seat()
	assert_bool(model.global_position.is_equal_approx(on_console.origin)).is_true()
	assert_float(place.transform.basis.z.normalized().dot(seat.basis.z.normalized())).is_equal_approx(1.0, 0.0001)
	# At its real size, whatever its size in the row: as large as its console has it.
	assert_vector(model.global_basis.get_scale()).is_equal_approx(console.global_basis.get_scale(), Vector3.ONE * 0.0001)


## Put into the console: no spindle of its medium, the black growing from the console's spindle,
## the disc turning with it once seated where the console has a spindle, the sounds after it.
func _assert_into_the_console(carousel: Carousel) -> void:
	var launch := carousel._game_launch
	var sequence := launch.sequence
	var console: ConsoleModel = carousel._consoles.selected().model
	assert_bool(launch.spindle.visible).is_false()
	if launch._clock_s > 0.0:
		var centre: Vector2 = launch._black.get_shader_parameter(&"centre") * launch.blackout.size
		var seat := carousel.get_viewport().get_camera_3d().unproject_position(console.global_transform * console.seat().origin)
		assert_vector(centre).is_equal_approx(seat, Vector2.ONE * 0.01)
	var spindle: Spindle = console.get_node_or_null("%Spindle")
	if spindle:
		var rotor := spindle._rotor.basis
		var spin := carousel._row.standing().spin
		if sequence.disc_away >= 1.0:
			assert_bool(rotor.is_equal_approx(Basis(Vector3.BACK, spin))).is_true()
			_spun = maxf(_spun, spin)
		else:
			assert_bool(rotor.is_equal_approx(Basis.IDENTITY)).is_true()
	var cues := launch._insertion.sounds
	if launch._clock_s < sequence.seated_s():
		assert_int(launch._cues_played).is_equal(0)
	elif not cues.is_empty() and launch._clock_s >= sequence.seated_s() + cues[0].delay_s:
		assert_int(launch._cues_played).is_greater(0)


## Once seated and still, the game is on the spindle.
func _assert_on_the_spindle(launch: GameLaunch, row: ShelfRow) -> void:
	var place: ShelfPlace = row._placed[row.selected_index()]
	assert_bool(place.transform.is_equal_approx(launch.spindle.transform)).is_true()


## The screen all black, as while the game starts: faded whole, or the disc reaching every corner.
func _assert_black(launch: GameLaunch) -> void:
	assert_bool(launch.blackout.visible).is_true()
	assert_float(launch._black.get_shader_parameter(&"opacity")).is_equal(1.0)
	if launch._black.get_shader_parameter(&"fade") >= 1.0:
		return
	var size := launch.blackout.size
	var centre: Vector2 = launch._black.get_shader_parameter(&"centre") * size
	var radius: float = launch._black.get_shader_parameter(&"radius")
	for corner: Vector2 in [Vector2.ZERO, Vector2(size.x, 0.0), Vector2(0.0, size.y), size]:
		assert_float(radius).is_greater_equal(corner.distance_to(centre) - 0.001)


## The selected game where the row places it again (it may still be finishing a move begun before
## A), unturned and faded as laid out; the controls as [param as_it_was]; no spindle, no black.
func _assert_as_before_the_launch(carousel: Carousel, as_it_was: Dictionary[CanvasItem, float]) -> void:
	var row := carousel._row
	assert_int(row.standing().mode).is_not_equal(SelectedStand.Mode.OUTSIDE)
	var place: ShelfPlace = row._placed[row.selected_index()]
	var offset: float = GamesLayout.offsets(row._games.size(), row._scroll)[row.selected_index()]
	var model := row._models[row.selected_game().medium]
	var layout := GamesLayout.new(ConsoleManifest.folder_of(model))
	var laid_out := layout.standing(offset)
	assert_bool(place.shown.transform.is_equal_approx(Transform3D.IDENTITY)).is_true()
	assert_float(place.transform.origin.x).is_equal_approx(laid_out.origin.x, 0.0001)
	assert_float(place.transform.origin.z).is_equal_approx(laid_out.origin.z, 0.0001)
	assert_float(place.media_view.modulate.a).is_equal(1.0)
	for control: CanvasItem in carousel._game_launch.controls:
		assert_float(control.modulate.a).is_equal(as_it_was[control])
	assert_bool(carousel._game_launch.blackout.visible).is_false()
	assert_bool(carousel._game_launch.spindle.visible).is_false()
	assert_int(carousel._screen).is_equal(Carousel.Screen.GAMES)
	var sequence := carousel._sequence
	assert_float(sequence._at_s).is_equal_approx(sequence._moment(&"games"), 0.0001)

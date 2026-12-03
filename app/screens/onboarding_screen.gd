# SPDX-License-Identifier: GPL-3.0-or-later
class_name OnboardingScreen
extends Page
## Guided first-launch onboarding for Linux:
## 1) ROMs folder (pick or create ES-DE tree)
## 2) BIOS folder (pick or create)
## 3) RetroArch + recommended libretro cores downloader
## 4) Required RetroAchievements sign-in & verification -> triggers subtle background scan.

enum Step { ROMS, BIOS, CORES, RETRO_ACHIEVEMENTS }

const _ACTION_HEIGHT := 52.0
const _RA_URL := "https://retroachievements.org/controlpanel.php"

var android: AndroidServices = Android

var _steps: Array[Step] = [Step.ROMS, Step.BIOS, Step.CORES, Step.RETRO_ACHIEVEMENTS]
var _step := Step.ROMS
var _cores_bios_only := false
var _rom_root := ""
var _rom_label := ""
var _bios_dir := ""
var _ra_verified := false
var _ra_status := ""
var _card: SatinPanel.Backing
var _scan_popup: ScanPopup

@onready var _panel: Control = %Panel
@onready var _step_label: Label = %StepLabel
@onready var _title: Label = %Title
@onready var _note: Label = %Note
@onready var _status: Label = %Status
@onready var _progress: ProgressBar = %CoreProgress
@onready var _ra_form: VBoxContainer = %RaForm
@onready var _user_input: LineEdit = %RaUserInput
@onready var _key_input: LineEdit = %RaKeyInput
@onready var _ra_link_btn: GlyphButton = %RaLinkBtn
@onready var _primary_btn: GlyphButton = %PrimaryBtn
@onready var _secondary_btn: GlyphButton = %SecondaryBtn
@onready var _back_btn: GlyphButton = %BackBtn
@onready var _next_btn: GlyphButton = %NextBtn


func _ready() -> void:
	add_to_group(SoundEffects.MOVES)
	_card = SatinPanel.Backing.new(_panel, StudioTokens.Look.SATIN)
	_panel.resized.connect(_place_card)
	_place_card()
	for btn: Button in [_ra_link_btn, _primary_btn, _secondary_btn, _back_btn, _next_btn]:
		btn.custom_minimum_size.y = _ACTION_HEIGHT
	_user_input.text_submitted.connect(func(_text: String) -> void: _key_input.grab_focus())
	_key_input.text_submitted.connect(func(_text: String) -> void: _on_primary_pressed())
	_scan_popup = ScanPopup.new()
	add_child(_scan_popup)
	if android != null and android.has_signal(&"core_download_progress"):
		android.core_download_progress.connect(_on_core_progress)
	if android != null and android.has_signal(&"scan_progress"):
		android.scan_progress.connect(_on_scan_progress)


func _open(request: Variant) -> void:
	var req := LinuxStore.as_dict(request)
	_cores_bios_only = str(req.get("mode", "")) == "cores_bios"
	_scan_popup.hide_popup()
	var suggested := android.suggested_paths()
	var candidates := LinuxStore.as_array(suggested.get("rom_candidates", []))
	var st := android.onboarding_state()
	var saved_roots := LinuxStore.as_array(st.get("rom_roots", []))
	if not saved_roots.is_empty():
		_rom_root = str(saved_roots[0])
		_rom_label = _display_root(_rom_root)
	elif not candidates.is_empty():
		_rom_root = str(candidates[0])
		_rom_label = _rom_root
	else:
		_rom_root = ""
		_rom_label = ""
	var saved_bios := str(st.get("bios_dir", ""))
	if not saved_bios.is_empty():
		_bios_dir = saved_bios
	else:
		_bios_dir = str(suggested.get("bios_guess", ""))
	var saved_user := str(st.get("ra_username", ""))
	if not saved_user.is_empty():
		_user_input.text = saved_user
	_ra_verified = LinuxStore.as_bool(st.get("has_ra_key", false)) and not saved_user.is_empty()
	_ra_status = "Saved credentials found for %s." % saved_user if _ra_verified else ""
	_steps = []
	if not _cores_bios_only:
		_steps.append(Step.ROMS)
	if android != null and android.supports_bios_step():
		_steps.append(Step.BIOS)
	if android != null and android.supports_core_downloads():
		_steps.append(Step.CORES)
	if not _cores_bios_only:
		_steps.append(Step.RETRO_ACHIEVEMENTS)
	if _steps.is_empty():
		_steps.append(Step.ROMS)
	_step = _steps[0]
	_render_step()
	_primary_btn.grab_focus()


func _place_card() -> void:
	if _card:
		_card.place(Rect2(Vector2.ZERO, _panel.size), 28.16)


func _render_step() -> void:
	_progress.visible = false
	_ra_form.visible = _step == Step.RETRO_ACHIEVEMENTS
	var step_idx := maxi(0, _steps.find(_step))
	var step_num := step_idx + 1
	var step_total := _steps.size()
	_back_btn.visible = step_idx > 0
	_secondary_btn.visible = _step != Step.RETRO_ACHIEVEMENTS or not _ra_verified

	match _step:
		Step.ROMS:
			_step_label.text = "Step %d of %d · Library" % [step_num, step_total]
			_title.text = "Where is your ROM folder?"
			_note.text = "Pick your existing ES-DE/ROMs folder, or create a fresh one with standard console subfolders."
			_primary_btn.text = "Pick existing ROMs folder"
			_secondary_btn.text = "Create ROMs folder (choose location)"
			_next_btn.text = "Continue"
			_next_btn.disabled = false
			var shown_rom := _rom_label if not _rom_label.is_empty() else _display_root(_rom_root)
			_status.text = ("Selected: %s" % shown_rom) if not _rom_root.is_empty() \
				else "Optional: pick a folder or continue to add consoles."
		Step.BIOS:
			_step_label.text = "Step %d of %d · Firmware" % [step_num, step_total]
			_title.text = "Where is your BIOS folder?"
			_note.text = "Console BIOS files (PS1, PS2, Sega CD, Dreamcast) go here."
			_primary_btn.text = "Pick existing BIOS folder"
			_secondary_btn.text = "Create BIOS folder (choose location)"
			_next_btn.text = "Continue"
			_next_btn.disabled = _bios_dir.is_empty()
			_status.text = "Selected: %s" % _bios_dir if not _bios_dir.is_empty() else "No BIOS folder selected yet."
		Step.CORES:
			_step_label.text = "Step %d of %d · RetroArch" % [step_num, step_total]
			_title.text = "RetroArch & Recommended Cores"
			_primary_btn.text = "Download recommended cores"
			_secondary_btn.text = "Recheck RetroArch & cores"
			_next_btn.text = "Finish" if _cores_bios_only else "Continue"
			_next_btn.disabled = false
			_refresh_core_status()
		Step.RETRO_ACHIEVEMENTS:
			_step_label.text = "Step %d of %d · RetroAchievements" % [step_num, step_total]
			_title.text = "Sign in to RetroAchievements"
			_note.text = "RetroAchievements powers coins and unlock progress.\n" \
				+ "Get your Web API key at retroachievements.org/controlpanel.php"
			_primary_btn.text = "Verify account"
			_secondary_btn.text = "Skip for now"
			_next_btn.text = "Finish & scan games"
			var allow_skip := Diagnostics.flag("skip-ra-onboarding") or Diagnostics.flag("demo")
			_next_btn.disabled = not _ra_verified and not allow_skip
			_status.text = _ra_status if not _ra_status.is_empty() else "Enter your username and Web API key, then press Verify."

	_wire_step_focus()


func _refresh_core_status() -> void:
	var info := android.recommended_cores()
	var ra_ok := LinuxStore.as_bool(info.get("retroarch_installed", false))
	var missing := LinuxStore.as_int(info.get("missing_count", 0))
	var cores_dir := str(info.get("cores_dir", ""))
	if not ra_ok:
		_note.text = "RetroArch was not found on your system.\nInstall it (e.g. 'sudo pacman -S retroarch' or Flatpak), then click Recheck."
		_status.text = "Recommended cores can still be downloaded into %s." % cores_dir
	elif missing > 0:
		_note.text = "RetroArch found at %s.\nWould you like to download the recommended cores?" % str(info.get("retroarch_bin", ""))
		_status.text = "%d recommended core(s) missing in %s." % [missing, cores_dir]
	else:
		_note.text = "RetroArch found and all recommended cores are installed."
		_status.text = "Cores folder: %s" % cores_dir
	_primary_btn.disabled = missing == 0


func _wire_step_focus() -> void:
	var stack: Array[Control] = []
	if _ra_form.visible:
		stack.append(_user_input)
		stack.append(_key_input)
		stack.append(_ra_link_btn)
	stack.append(_primary_btn)
	if _secondary_btn.visible:
		stack.append(_secondary_btn)
	for i in stack.size():
		var c := stack[i]
		c.focus_neighbor_top = c.get_path_to(stack[i - 1] if i > 0 else stack[0])
		c.focus_neighbor_bottom = c.get_path_to(stack[i + 1] if i + 1 < stack.size() else _next_btn)
		c.focus_neighbor_left = c.get_path_to(c)
		c.focus_neighbor_right = c.get_path_to(c)

	var last_top: Control = stack.back()
	_back_btn.focus_neighbor_top = _back_btn.get_path_to(last_top)
	_back_btn.focus_neighbor_bottom = _back_btn.get_path_to(_back_btn)
	_back_btn.focus_neighbor_left = _back_btn.get_path_to(_back_btn)
	_back_btn.focus_neighbor_right = _back_btn.get_path_to(_next_btn)

	_next_btn.focus_neighbor_top = _next_btn.get_path_to(last_top)
	_next_btn.focus_neighbor_bottom = _next_btn.get_path_to(_next_btn)
	_next_btn.focus_neighbor_left = _next_btn.get_path_to(_back_btn if _back_btn.visible else _next_btn)
	_next_btn.focus_neighbor_right = _next_btn.get_path_to(_next_btn)


func _on_primary_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	match _step:
		Step.ROMS:
			await _pick_rom_folder()
		Step.BIOS:
			await _pick_bios_folder()
		Step.CORES:
			await _download_cores()
		Step.RETRO_ACHIEVEMENTS:
			await _verify_ra()


func _on_secondary_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	match _step:
		Step.ROMS:
			await _create_rom_folder()
		Step.BIOS:
			await _create_bios_folder()
		Step.CORES:
			_primary_btn.disabled = false
			_refresh_core_status()
		Step.RETRO_ACHIEVEMENTS:
			await _finish_onboarding()


func _on_back_step_pressed() -> void:
	Sounds.play(SoundEffects.Cue.BACK)
	var idx := _steps.find(_step)
	if idx > 0:
		_step = _steps[idx - 1]
		_primary_btn.disabled = false
		_render_step()
		_primary_btn.grab_focus()


func _on_next_step_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	if _step == Step.ROMS and not _rom_root.is_empty():
		await android.save_rom_roots(PackedStringArray([_rom_root]))
		android.start_background_root_scan()
	var idx := _steps.find(_step)
	if idx >= 0 and idx + 1 < _steps.size():
		_step = _steps[idx + 1]
		_primary_btn.disabled = false
		_render_step()
		if _step == Step.RETRO_ACHIEVEMENTS and _user_input.text.is_empty():
			_user_input.grab_focus()
		else:
			_primary_btn.grab_focus()
		return
	await _finish_onboarding()


func _finish_onboarding() -> void:
	await busy_while(func() -> void:
		if not _rom_root.is_empty() and not _cores_bios_only:
			_scan_popup.show_scanning("Preparing game folders…")
		var payload := {
			"rom_roots": [_rom_root] if not _rom_root.is_empty() else [],
			"bios_dir": _bios_dir,
		}
		await android.complete_onboarding(payload)
		if not _cores_bios_only:
			android.start_background_root_scan()
		_scan_popup.hide_popup()
		done.emit(&"completed"))


func _on_ra_link_pressed() -> void:
	Sounds.play(SoundEffects.Cue.SELECT)
	OS.shell_open(_RA_URL)
	_status.text = "Opened retroachievements.org/controlpanel.php in your browser."


func _on_scan_progress(info: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	var msg := str(info.get("message", ""))
	if LinuxStore.as_bool(info.get("running", false)):
		_scan_popup.show_scanning(msg)
	else:
		_scan_popup.hide_popup()


func _pick_rom_folder() -> void:
	await busy_while(func() -> void:
		var picked := await android.pick_folder()
		var chosen := picked.folder.uri if not picked.folder.uri.is_empty() else picked.folder.path
		if picked.ok and not chosen.is_empty():
			_rom_root = chosen
			_rom_label = picked.folder.path if not picked.folder.path.is_empty() else picked.folder.name
			_render_step()
			_next_btn.grab_focus())


func _create_rom_folder() -> void:
	await busy_while(func() -> void:
		var picked := await android.pick_writable_folder()
		var chosen := picked.folder.uri if not picked.folder.uri.is_empty() else picked.folder.path
		if not picked.ok or chosen.is_empty():
			return
		var target := chosen
		if not chosen.begins_with("content://"):
			target = chosen if chosen.get_file().to_lower() in ["roms", "rom"] else chosen.path_join("ROMs")
		var res := await android.create_esde_folders(target)
		if LinuxStore.as_bool(res.get("ok", false)):
			_rom_root = str(res.get("root", target))
			_rom_label = str(res.get("display_name", _display_root(_rom_root)))
			_render_step()
			var created := LinuxStore.as_int(res.get("created", 0))
			_status.text = "Created %s (%d ES-DE console folders ready)." % [_rom_label, created]
			_next_btn.grab_focus()
		else:
			_status.text = str(res.get("detail", "Could not create ROM folder.")))


static func _display_root(root_uri: String) -> String:
	if root_uri.is_empty():
		return ""
	if root_uri.begins_with("content://"):
		var decoded := root_uri.uri_decode()
		return decoded.get_file() if not decoded.get_file().is_empty() else decoded
	return root_uri


func _pick_bios_folder() -> void:
	await busy_while(func() -> void:
		var picked := await android.pick_folder()
		if picked.ok and not picked.folder.path.is_empty():
			var res := await android.create_bios_folder(picked.folder.path)
			if LinuxStore.as_bool(res.get("ok", false)):
				_bios_dir = str(res.get("bios_dir", picked.folder.path))
				_render_step()
				_next_btn.grab_focus())


func _create_bios_folder() -> void:
	await busy_while(func() -> void:
		var picked := await android.pick_folder()
		if not picked.ok or picked.folder.path.is_empty():
			return
		var chosen := picked.folder.path
		var target := chosen if chosen.get_file().to_lower() == "bios" else chosen.path_join("bios")
		var res := await android.create_bios_folder(target)
		if LinuxStore.as_bool(res.get("ok", false)):
			_bios_dir = str(res.get("bios_dir", target))
			_render_step()
			_status.text = "Created BIOS folder: %s" % _bios_dir
			_next_btn.grab_focus()
		else:
			_status.text = str(res.get("detail", "Could not create BIOS folder.")))


func _download_cores() -> void:
	await busy_while(func() -> void:
		_progress.visible = true
		_progress.value = 0.0
		_status.text = "Downloading recommended libretro cores…"
		var res := await android.download_recommended_cores()
		var downloaded := LinuxStore.as_int(res.get("downloaded", 0))
		var failed := LinuxStore.as_array(res.get("failed", []))
		_refresh_core_status()
		if failed.is_empty():
			_status.text = "Downloaded %d core(s). Ready!" % downloaded
			_next_btn.grab_focus()
		else:
			_status.text = "Downloaded %d core(s); %d failed (%s)." % [downloaded, failed.size(), ", ".join(failed)])


func _on_core_progress(info: Dictionary) -> void:
	if not is_visible_in_tree() or _step != Step.CORES:
		return
	var done_n := LinuxStore.as_int(info.get("done", 0))
	var total_n := maxi(1, LinuxStore.as_int(info.get("total", 1)))
	_progress.visible = true
	_progress.max_value = float(total_n)
	_progress.value = float(done_n)
	_status.text = "Core %s: %s (%d/%d)" % [str(info.get("core", "")), str(info.get("state", "")), done_n, total_n]


func _verify_ra() -> void:
	await busy_while(func() -> void:
		_status.text = "Verifying with RetroAchievements…"
		var res := await android.verify_retro_achievements(_user_input.text, _key_input.text)
		if LinuxStore.as_bool(res.get("ok", false)):
			_ra_verified = true
			_ra_status = "Verified %s (Rank #%d, %d points)!" % [
				str(res.get("user", "")),
				LinuxStore.as_int(res.get("rank", 0)),
				LinuxStore.as_int(res.get("points", 0)),
			]
			_render_step()
			_next_btn.grab_focus()
		else:
			_ra_verified = false
			_ra_status = str(res.get("error", "Verification failed."))
			_render_step()
			_primary_btn.grab_focus())

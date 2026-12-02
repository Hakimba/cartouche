# SPDX-License-Identifier: GPL-3.0-or-later
class_name Palette
extends RefCounted
## One backdrop's values, as [constant StudioTokens.SCHEMES] gives them, typed: every drawing that depends on the
## backdrop reads them here, from [member Backdrop.palette] for the backdrop shown or from its own palette for a
## preview of another. Each field is a key of the scheme.

static var _made: Array[Palette] = []
static var _pink_made: Array[Palette] = []

var scheme: StudioTokens.Scheme
var ink: Color
var mute: Color
var line: Color
## The gel of a screen with no console's colour, as this backdrop draws [constant StudioTokens.NEUTRAL].
var neutral: Color
var plinth_top_shade: Color
## The order ring's arrow: its rim, its highlight and its drop shadow.
var arrow_stroke: Color
var arrow_shine: Color
var arrow_drop: Color
var sticker_shadow: Color
## The ring round a callout's dot.
var callout_ring: Color
## The search ribbon's current key: its mark, drawn over a key filled in [member ink].
var ribbon_key_ink: Color
## A button's round mark.
var key_mark: Color
## A form's pill that does not act yet.
var form_off: Color
var toggle_off_track: Color
## The warm colour of the media's shadows, and of the form's switches'.
var warm_shadow: Color
var toggle_warm: Color
var knob_top: Color
var toggle_knob_edge: Color
var switch_knob_middle: Color
var switch_knob_edge: Color
var switch_track_off: Color
var switch_shadow_knob: Color
var switch_shadow_track: Color
## The smoothing cards' close-up: its ground and the edge drawn on it.
var smoothing_ground: Color
var smoothing_disc: Color
## The veil under a card over the screens.
var scrim: Color
var caret: Color
## [constant StudioTokens.LOOKS] in this backdrop's colours.
var looks: Array[Array]
## The project theme's items this backdrop changes: `Type/colors/item`, or `Type/styles/name/property` of a flat box.
var theme: Dictionary[String, Color]
## The viewport's clear colour, seen where nothing is drawn.
var clear: Color
## The consoles' room light.
var room_light: float
## Whether the logos show their pictures made for a dark ground.
var dark_logos: bool
## How the wall is drawn: `studio` (the baked studio, its glows and the rail's pool of light in the gel), `mapped`
## (the studio's lightness mapped from [member wall_low] to [member wall_high]) or `black`.
var wall: StringName
var wall_low: Color
var wall_high: Color
## The wall's mean colour, which the pixel veil is matched to.
var veil_base: Color
## The pixel veil's colours, one to three, painted over the wall by [method Cyclorama.veil_paint], and how they
## spread: `pixels` (each pixel one of them, at random) or `waves` (mixed in big slow waves).
var veil_colours: Array[Color]
var veil_spread: StringName
## The properties' operating light: the dark it falls off to, the warm alpha at its centre, and the pool it shapes
## round a game, [member operating_pool] mixed in OKLab with the gel by [member operating_pool_gel_share].
var operating_dark: Color
var operating_warm_alpha: float
var operating_pool: Color
var operating_pool_gel_share: float


func _init(shown: StudioTokens.Scheme) -> void:
	scheme = shown
	var values := StudioTokens.SCHEMES[shown]
	for key: StringName in values:
		var value: Variant = values[key]
		# A typed collection takes the untyped one by its elements; set() would leave it empty.
		if value is Array:
			var field: Array = get(key)
			var items: Array = value
			field.assign(items)
		elif value is Dictionary:
			var field: Dictionary = get(key)
			var entries: Dictionary = value
			field.assign(entries)
		else:
			set(key, value)


## [param chosen], a console's gel or [constant StudioTokens.NEUTRAL], in this backdrop: a gel held from before another
## backdrop showed, the neutral of any, is this one's neutral; the gel of a console stays itself.
func gel(chosen: Color) -> Color:
	for each: Palette in _made:
		if chosen == each.neutral:
			return neutral
	return chosen


## The palette of [param shown], made once; with [param pink], tinted into a warm pink theme.
static func of(shown: StudioTokens.Scheme, pink: bool = false) -> Palette:
	if _made.is_empty():
		for each: int in StudioTokens.Scheme.values():
			_made.append(Palette.new(each as StudioTokens.Scheme))
	if not pink:
		return _made[shown]
	if _pink_made.is_empty():
		for each: int in StudioTokens.Scheme.values():
			_pink_made.append(_make_pink(_made[each]))
	return _pink_made[shown]


static func _make_pink(base: Palette) -> Palette:
	var p := Palette.new(base.scheme)
	var dark := base.dark_logos
	p.ink = Color("#ffe6f0") if dark else Color("#3b1628")
	p.mute = Color("#b37a94") if dark else Color("#8c4a68")
	p.neutral = Color("#e06399") if dark else Color("#d96b98")
	p.caret = p.ink
	p.clear = Color("#12080d") if dark else Color("#4d2c3b")
	p.wall = &"mapped"
	p.wall_low = Color("#12080d") if dark else Color("#ffd9e8")
	p.wall_high = Color("#24101a") if dark else Color("#fff2f7")
	p.veil_base = Color("#1a0c13") if dark else Color("#f7d5e4")
	p.veil_colours.assign([Color("#ff9ec7")] if dark else [Color("#8c4a68")])
	var satin_top := Color("#2e1823") if dark else Color("#fff7fa")
	var satin_bot := Color("#221019") if dark else Color("#fce3ee")
	var frost_col := Color("#2b1620c7") if dark else Color("#fff5f99e")
	var pill_bg := Color("#2e1823eb") if dark else Color("#fff5f9eb")
	var btn_pressed := Color("#3a1f2d") if dark else Color("#f7d6e4")
	p.looks.assign(base.looks.duplicate(true))
	if p.looks.size() >= 6:
		p.looks[StudioTokens.Look.SATIN][1] = [satin_top, satin_bot]
		p.looks[StudioTokens.Look.FROST][1] = [frost_col, frost_col]
		p.looks[StudioTokens.Look.FOCUS][1] = [satin_top, satin_bot]
		p.looks[StudioTokens.Look.PLUS][1] = [satin_top, satin_bot, btn_pressed]
		p.looks[StudioTokens.Look.PLINTH][1] = [satin_top, satin_bot, btn_pressed, btn_pressed]
	var t := base.theme.duplicate()
	t["Label/colors/font_color"] = p.ink
	t["ScreenText/colors/font_color"] = p.ink
	t["Status/colors/font_color"] = p.ink
	t["SearchCount/colors/font_color"] = p.mute
	t["ConsoleModel/colors/font_color"] = p.mute
	t["RowValue/colors/font_color"] = p.mute
	t["Button/colors/font_color"] = p.ink
	t["Button/colors/font_focus_color"] = p.ink
	t["Button/colors/font_hover_color"] = p.ink
	t["Button/colors/font_pressed_color"] = p.ink
	t["Button/colors/font_hover_pressed_color"] = p.ink
	t["Button/colors/font_disabled_color"] = Color(p.ink, 0.45)
	t["Button/styles/pressed/bg_color"] = btn_pressed
	t["Field/styles/pressed/bg_color"] = btn_pressed
	t["Pill/styles/panel/bg_color"] = pill_bg
	t["ArtBar/styles/fill/bg_color"] = p.ink
	t["RibbonKeyOn/styles/panel/bg_color"] = p.ink
	p.theme.assign(t)
	return p


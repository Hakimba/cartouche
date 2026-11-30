// SPDX-License-Identifier: GPL-3.0-or-later
// A cartridge's shell in the colour the user chose (see ShellFinish): a lacquered plastic, or a metallic plastic like
// the gold and silver Game Paks', moulded with metal flakes all through it.
//
// The metallic plastic is a satin metal: a broad highlight of its own colour round each light's reflection, whatever
// the light's own highlights (the app's lights draw none), its colour deepening towards the edges as seen from aside
// (its "flop"), and the room's reflection tinted by it. Through it lie fine flakes, cells of the model's own space
// turned so they never line up with its edges. Each gives the plastic round it a grain, a little brighter or darker
// than its neighbours, and is a tiny mirror leaning its own way, lit in light() by each light: the flakes leaning
// towards where a light reflects glint in the plastic's colour, a few far brighter, so the sparkle gathers round the
// highlights and moves across the shell as it turns. Flakes finer than a pixel would only shimmer: they melt into a
// soft sheen instead. A thin, soft coat gives the moulded surface its faint gloss.
// Kept apart from solid.gdshaderinc: a shader changed there is a new pipeline for every console to compile.
// Included by flake.gdshader, and by flake_fading.gdshader with FADING defined.

uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
// How much the paint is metal: a lacquered plastic at 0, a metallic paint towards 1.
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float clearcoat : hint_range(0.0, 1.0) = 0.0;
uniform float clearcoat_roughness : hint_range(0.0, 1.0) = 0.5;
// How much flake the paint holds: none at 0.
uniform float flake : hint_range(0.0, 1.0) = 0.0;
// How many flakes lie along one unit of the model's space.
uniform float flake_cells = 200.0;
// How far the flakes lean from the surface, and how sharply each reflects.
uniform float flake_spread : hint_range(0.0, 1.0) = 0.22;
uniform float flake_sharpness = 180.0;
// How bright a glint is, and what share of the cells hold a flake that glints.
uniform float flake_glint = 4.0;
uniform float flake_density : hint_range(0.0, 1.0) = 0.9;
// How much the flakes grain the plastic: each cell up to this much brighter or darker.
uniform float flake_grain : hint_range(0.0, 0.5) = 0.22;
// How much the plastic's colour deepens seen from aside.
uniform float flop : hint_range(0.0, 1.0) = 0.6;
// How bright the metal's own highlight is, round each light's reflection.
uniform float sheen_strength = 1.6;
#ifdef FADING
// How faded the model is, from 0 (opaque) to 1 (gone), set per model (see ModelFade).
instance uniform float fade = 0.0;
#endif

// Where the fragment is in the model's own space.
varying vec3 at;
// The flake under the fragment, in view space: which way it leans, and how bright it glints (0 for none).
varying vec3 flake_normal;
varying float flake_shine;
// The sheen flakes finer than a pixel melt into, from 0 to 1.
varying float flake_sheen;

void vertex() {
	at = VERTEX;
}

vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// The flakes' grid, turned so that its cells never line up with the model's edges.
const mat3 TURN = mat3(vec3(0.8387, 0.5085, 0.1952), vec3(-0.5446, 0.7830, 0.3006), vec3(0.0000, -0.3584, 0.9336));

void fragment() {
	vec3 colour = albedo.rgb;
	flake_normal = NORMAL;
	flake_shine = 0.0;
	flake_sheen = 0.0;
	if (flake > 0.0) {
		// The flop: full colour face on, deeper and darker towards the edges.
		float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
		colour *= mix(1.0 - 0.55 * flop * flake, 1.0, pow(facing, 0.7));
		vec3 cell = TURN * at * flake_cells;
		// A flake smaller than a pixel would only shimmer: it gives way to the sheen as it gets finer.
		float coarse = max(fwidth(cell.x), max(fwidth(cell.y), fwidth(cell.z)));
		float seen = 1.0 - smoothstep(0.6, 1.6, coarse);
		vec3 id = floor(cell);
		vec3 own = hash33(id);
		vec3 more = hash33(id + 19.7);
		// The grain: each flake's cell a little brighter or darker, fading as the flakes get finer than a pixel.
		colour *= 1.0 + flake_grain * flake * seen * (own.z + more.z - 1.0);
		vec3 lean = mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * (own * 2.0 - 1.0));
		flake_normal = normalize(NORMAL + lean * flake_spread);
		// Most cells hold a flake that glints; a few glint far brighter.
		float holds = step(1.0 - flake_density, more.x);
		flake_shine = holds * flake * seen * mix(0.5, 1.0, more.y) * (more.z > 0.93 ? 3.0 : 1.0);
		flake_sheen = flake * (1.0 - seen);
	}
	ALBEDO = colour;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	CLEARCOAT = clearcoat;
	CLEARCOAT_ROUGHNESS = clearcoat_roughness;
#ifdef FADING
	ALPHA = 1.0 - fade;
#endif
}

// GGX's distribution and Smith's visibility, as the engine's own light has them.
float ggx(float n_dot_h, float rough) {
	float a = rough * rough;
	float a2 = a * a;
	float d = n_dot_h * n_dot_h * (a2 - 1.0) + 1.0;
	return a2 / (PI * d * d);
}

float visibility(float n_dot_l, float n_dot_v, float rough) {
	float a = rough * rough;
	return 0.5 / max(n_dot_l * (n_dot_v * (1.0 - a) + a) + n_dot_v * (n_dot_l * (1.0 - a) + a), 1e-4);
}

vec3 schlick(vec3 f0, float cos_theta) {
	return f0 + (1.0 - f0) * pow(1.0 - cos_theta, 5.0);
}

void light() {
	float n_dot_l = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float n_dot_v = clamp(dot(NORMAL, VIEW), 1e-4, 1.0);
	vec3 half_way = normalize(VIEW + LIGHT);
	float n_dot_h = clamp(dot(NORMAL, half_way), 0.0, 1.0);
	float v_dot_h = clamp(dot(VIEW, half_way), 0.0, 1.0);
	vec3 lit = LIGHT_COLOR * ATTENUATION;
	DIFFUSE_LIGHT += lit * n_dot_l / PI;
	// The coat's highlight, and a plain plastic's, follow each light's own choice (the app's draw none, see
	// StudioLights); the metal's sheen and the flakes' glints show whatever it is, being what the finish is chosen for.
	vec3 lit_highlight = lit * mix(SPECULAR_AMOUNT, sheen_strength, flake);
	// The paint's own reflection, its metal tinting it.
	vec3 f0 = mix(vec3(0.04), ALBEDO, METALLIC);
	float rough = max(ROUGHNESS, 0.04);
	// The flakes too fine to see widen it into a sheen of the paint's colour.
	float sheen_rough = mix(rough, min(rough + 0.25, 1.0), flake_sheen);
	SPECULAR_LIGHT += lit_highlight * n_dot_l * ggx(n_dot_h, sheen_rough) * visibility(n_dot_l, n_dot_v, sheen_rough)
		* schlick(f0, v_dot_h) * (1.0 + flake_sheen * 0.6);
	// The clear coat's sharp reflection.
	float coat_rough = max(clearcoat_roughness, 0.04);
	SPECULAR_LIGHT += lit * SPECULAR_AMOUNT * n_dot_l * clearcoat * ggx(n_dot_h, coat_rough) * visibility(n_dot_l, n_dot_v, coat_rough)
		* schlick(vec3(0.04), v_dot_h).x;
	// Each flake a tiny mirror: it glints only where it leans towards the light's reflection.
	if (flake_shine > 0.0) {
		float lean_to = clamp(dot(flake_normal, half_way), 0.0, 1.0);
		vec3 tint = mix(ALBEDO, vec3(1.0), 0.35);
		SPECULAR_LIGHT += lit * n_dot_l * flake_shine * flake_glint * pow(lean_to, flake_sharpness) * tint;
	}
}

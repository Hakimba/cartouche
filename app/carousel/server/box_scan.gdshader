// SPDX-License-Identifier: GPL-3.0-or-later
// A box's scan drawn larger than it is: enlarged by a bicubic filter rather than the plain one, which smears letters,
// then sharpened as much as it is enlarged, so that a small scan's print keeps its edges when the box is brought close.
shader_type canvas_item;

// How much the scan's edges are raised, 0 for none.
uniform float sharp = 0.0;

// Catmull-Rom over 4 x 4 texels, taken in 9 filtered reads.
vec4 enlarged(sampler2D scan, vec2 uv, vec2 texel) {
	vec2 at = uv / texel;
	vec2 middle = floor(at - 0.5) + 0.5;
	vec2 f = at - middle;
	vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
	vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
	vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
	vec2 w3 = f * f * (-0.5 + 0.5 * f);
	vec2 w12 = w1 + w2;
	vec2 t0 = (middle - 1.0) * texel;
	vec2 t3 = (middle + 2.0) * texel;
	vec2 t12 = (middle + w2 / w12) * texel;
	return texture(scan, vec2(t0.x, t0.y)) * w0.x * w0.y + texture(scan, vec2(t12.x, t0.y)) * w12.x * w0.y
		+ texture(scan, vec2(t3.x, t0.y)) * w3.x * w0.y + texture(scan, vec2(t0.x, t12.y)) * w0.x * w12.y
		+ texture(scan, vec2(t12.x, t12.y)) * w12.x * w12.y + texture(scan, vec2(t3.x, t12.y)) * w3.x * w12.y
		+ texture(scan, vec2(t0.x, t3.y)) * w0.x * w3.y + texture(scan, vec2(t12.x, t3.y)) * w12.x * w3.y
		+ texture(scan, vec2(t3.x, t3.y)) * w3.x * w3.y;
}

void fragment() {
	vec2 texel = TEXTURE_PIXEL_SIZE;
	vec4 drawn = enlarged(TEXTURE, UV, texel);
	vec3 around = (texture(TEXTURE, UV + vec2(texel.x, 0.0)).rgb + texture(TEXTURE, UV - vec2(texel.x, 0.0)).rgb
		+ texture(TEXTURE, UV + vec2(0.0, texel.y)).rgb + texture(TEXTURE, UV - vec2(0.0, texel.y)).rgb) / 4.0;
	COLOR = vec4(clamp(drawn.rgb + sharp * (drawn.rgb - around), 0.0, 1.0), drawn.a);
}

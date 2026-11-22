// SPDX-License-Identifier: GPL-3.0-or-later
// The flat colour of a card box's tuck flaps (BoxPrint): the colour most of its cover scan's outer border has, or the
// rect's own colour without a scan. Read on the GPU, so that the scan never comes back from it.
shader_type canvas_item;

uniform sampler2D scan : source_color, filter_linear;
uniform bool scanned = false;

// How many border points are read on each edge, and how far in from it: a scan's outermost pixels are often its cut.
const int PER_EDGE = 8;
const float INSET = 0.02;
// How near two colours are to count as one.
const float ALIKE = 0.16;

void fragment() {
	if (scanned) {
		vec3 border[4 * PER_EDGE];
		for (int i = 0; i < PER_EDGE; i++) {
			float along = (float(i) + 0.5) / float(PER_EDGE);
			border[i] = textureLod(scan, vec2(along, INSET), 0.0).rgb;
			border[PER_EDGE + i] = textureLod(scan, vec2(along, 1.0 - INSET), 0.0).rgb;
			border[2 * PER_EDGE + i] = textureLod(scan, vec2(INSET, along), 0.0).rgb;
			border[3 * PER_EDGE + i] = textureLod(scan, vec2(1.0 - INSET, along), 0.0).rgb;
		}
		// The border colour most points share, within a tolerance: the frame of the cover rather than a logo or a
		// picture running off its edge, nor a blend of them.
		int most = 0;
		for (int i = 0; i < 4 * PER_EDGE; i++) {
			int near = 0;
			for (int j = 0; j < 4 * PER_EDGE; j++) {
				near += int(distance(border[i], border[j]) < ALIKE);
			}
			if (near > most) {
				most = near;
				COLOR.rgb = border[i];
			}
		}
	}
}

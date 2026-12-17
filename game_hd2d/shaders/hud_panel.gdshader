shader_type canvas_item;
// Race-day TV panel (owner, 8 Dec 2026: "C but more transparent"): a slanted see-through glass
// card. The scene behind is softly blurred (the screen's pre-blurred mip levels), then tinted with
// the fill colour; a coloured edge bar down one side, a faint hairline round it, a soft drop shadow.
// `skew` slants the card like a parallelogram (x moves by skew x height above the middle), about
// its own middle, so the top leans right and the bottom left.

uniform vec2 box_pos = vec2(10.0);      // top-left of the (unslanted) box inside this item's rect (px)
uniform vec2 box_size = vec2(100.0);    // box size (px)
uniform float radius = 0.0;
uniform float border = 1.0;
uniform float skew = 0.0;               // horizontal px per px of height (tan of the slant)
uniform vec4 fill_color : source_color = vec4(0.035, 0.048, 0.062, 0.50);
uniform vec4 border_color : source_color = vec4(1.0, 1.0, 1.0, 0.10);
uniform vec4 shadow_color : source_color = vec4(0.0, 0.0, 0.0, 0.42);
uniform vec2 shadow_offset = vec2(0.0, 3.0);
uniform vec4 edge_color : source_color = vec4(1.0, 0.43, 0.10, 1.0);
uniform float edge_w = 0.0;             // edge bar width (px), 0 = none
uniform float edge_side = -1.0;         // -1 left, +1 right
uniform float blur = 2.6;               // screen mip level behind the glass, 0 = clear
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

varying vec2 lp;

float sd_box(vec2 p, vec2 h, float r) {
	vec2 q = abs(p) - h + vec2(r);
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void vertex() {
	lp = VERTEX;
}

void fragment() {
	vec2 h = box_size * 0.5;
	vec2 c = box_pos + h;
	// Unslant: a point at height y belongs to the box shifted right by skew x (c.y - y).
	vec2 q = lp - c;
	q.x += skew * q.y;
	float r = min(radius, min(h.x, h.y));
	float kd = inversesqrt(1.0 + skew * skew);      // slanted sides: distance across, not along x
	float d = sd_box(q, h, r) * kd;
	// The shadow is the same slanted shape moved by the offset on screen.
	vec2 qs = q - vec2(shadow_offset.x + skew * shadow_offset.y, shadow_offset.y);
	float ds = sd_box(qs, h, r) * kd;
	float aa = max(fwidth(d), 1e-4);

	float a_box = clamp(0.5 - d / aa, 0.0, 1.0);
	float a_in = clamp(0.5 - (d + border) / aa, 0.0, 1.0);

	// Soft drop shadow outside the card.
	float sh_spread = max(length(shadow_offset) * 2.2, 8.0);
	float a_sh = exp(-max(ds, 0.0) * 2.0 / sh_spread) * step(-0.5, ds) * (1.0 - a_box) * shadow_color.a;

	// Glass: the blurred scene, darkened by the fill (a touch lighter at the top).
	float v = clamp((q.y + h.y) / max(box_size.y, 1.0), 0.0, 1.0);
	vec3 glass;
	float glass_a;
	if (blur > 0.0) {
		vec3 behind = textureLod(screen_tex, SCREEN_UV, blur).rgb;
		glass = mix(behind, fill_color.rgb, clamp(fill_color.a * mix(0.88, 1.06, v), 0.0, 1.0));
		glass_a = 1.0;
	} else {
		glass = fill_color.rgb;
		glass_a = fill_color.a;
	}
	// Hairline round the card, then the edge bar down one side (inside the slanted outline).
	vec3 rgb_box = mix(mix(glass, border_color.rgb, border_color.a), glass, a_in);
	float xin = (edge_side < 0.0 ? (q.x + h.x) : (h.x - q.x)) * kd;
	float a_edge = edge_w > 0.0 ? clamp((edge_w * kd - xin) / aa + 0.5, 0.0, 1.0) * edge_color.a : 0.0;
	rgb_box = mix(rgb_box, edge_color.rgb, a_edge);
	float box_a = max(glass_a, a_edge);

	float a = box_a * a_box + a_sh;
	vec3 rgb = (rgb_box * box_a * a_box + shadow_color.rgb * a_sh) / max(a, 1e-4);
	COLOR = vec4(rgb, a);
}

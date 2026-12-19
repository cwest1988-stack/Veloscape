shader_type spatial;
// Lambert, not Burley (HD-2D build spec A.6 / D7): Burley's view-dependent term laid a smooth gradient over
// the painted ramps of the pixel-art tiles. (Fork-only file; the photo fallback shares it.)
render_mode cull_disabled, diffuse_lambert;
#include "res://shaders/reveal.gdshaderinc"
#include "res://shaders/pixel.gdshaderinc"
#include "res://shaders/winter_snow.gdshaderinc"
// The house kit (tools/blender/house_kit.py, 15 Nov 2026): every model is one mesh whose texture
// coordinates say what each face is (u = metres along the face + 100 x part, v = metres up) and
// the finish is chosen per house from the instance colour the world builder writes:
//   r = brightness (weathering), g = (wall finish + 0.5) / 16, b = (roof finish + 0.5) / 16,
//   a = (door colour x 16 + secondary finish + 0.5) / 256
// Wall and roof finishes are texture layers (assets/textures/house_kit/wall_N.png, roof_N.png,
// 1.8 m tiles); the secondary finish (upper-floor render, tile hanging) is wall layer 0-7 or roof
// layer 8-11. Window frames, glass, doors and gutters are flat colours.

uniform sampler2DArray walls : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray roofs : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wall_layers = 8.0;
uniform float roof_layers = 4.0;
uniform float tile_m = 1.8;
// HD-2D photo finishes (assets/textures/house_kit_photo, tools/make_house_photo_textures.py): real
// photographs with their normal maps; each layer has its own size in metres (a course = whole texels).
uniform bool photo = false;
uniform sampler2DArray walls_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray roofs_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 wall_tile[16];
uniform vec2 roof_tile[8];
// A finish for a model drawn on its own (the model studio), encoded as the instance colour; x < 0 =
// use the instance colour (the game).
uniform vec4 fixed_finish = vec4(-1.0);
// HD-2D pixel-art tiles (owner, 28 Nov 2026: "OCTOPATH TRAVELLER STYLE 2.5d PIXEL ART"; build spec A.3-A.6):
// authored tiles at house_ppm texels per metre from assets/textures/house_kit_px (tools/make_house_pixel_art.py,
// loaded by models.gd _kit_px). Each array holds every tile's five palette-shift layers:
//     layer = (tile x variants + variant) x 5 + (shift + 3), shift -3 .. +1 (-1 = one step down its ramp)
// and each layer is in sampling order (texel row 0 = the wall foot / the eaves course).
uniform bool px_art = false;
uniform float house_ppm = 32.0;
uniform sampler2DArray walls_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;   // wall_0..9 x 3
uniform sampler2DArray roofs_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;   // roof_0..4, 4b, 4c x 3
uniform sampler2DArray hang_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;    // tile hanging 0..3 x 3
uniform sampler2DArray plinth_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;  // engineering brick, render band
uniform sampler2DArray soldier_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable; // soldier courses 0..2
uniform sampler2DArray ridge_px : source_color, filter_linear_mipmap_anisotropic, repeat_enable;   // ridge capping 0..4
uniform vec2 walls_px_size = vec2(192.0, 96.0);       // a tile's size in texels
uniform vec2 roofs_px_size = vec2(180.0, 80.0);
uniform vec2 hang_px_size = vec2(180.0, 80.0);
uniform vec2 plinth_px_size = vec2(192.0, 96.0);
uniform vec2 soldier_px_size = vec2(24.0, 7.0);
uniform vec2 ridge_px_size = vec2(192.0, 6.0);
// palettes.png (16 slots x 40 rows; row = material, slots 0-6 its ramp t0..t6) and parts.png (R = slot x 16 + 8):
// read with texelFetch by the procedural parts (glass, frames, doors, boards).
uniform sampler2D palettes : source_color, filter_nearest;
uniform sampler2D parts_px : filter_nearest;

const float STRIDE = 100.0;
// HD-2D kit (tools/blender/house_kit.py --hd2d, assets/models_hd2d; listed in each model's hd2d.json): part IDs
// 13-49 are finer pieces of the old 13 - barge / fascia / soffit boards, gutter, downpipe, ridge, chimney cap,
// quoin, soldier course, letter plate, fanlight, door glass / panel / ledged leaf, the eaves and sill bands of
// WALL (30-33) and SECOND (34-37), glass by pane layout (38-49), bay facets' glass (50-55: 50 + 2 x facet (0 left,
// 1 centre, 2 right) + panes - 2; its UV0 u counts from the bay's own key, so all three facets of a bay storey
// share one lower-left corner). Outside the pixel-art branch each one is drawn as the old part it stands in for:
// BASE_OF[id].
const int BASE_OF[56] = int[56](0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
	2, 5, 2, 5, 2, 5, 5, 5, 1, 6, 12, 6, 5, 3, 3, 4, 4,    // 13-29
	0, 0, 0, 0, 9, 9, 9, 9,                                // 30-37
	3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,                    // 38-49
	3, 3, 3, 3, 3, 3);                                     // 50-55
const vec3 DOOR_COLOURS[8] = vec3[8](vec3(0.05, 0.05, 0.06), vec3(0.06, 0.10, 0.24), vec3(0.06, 0.20, 0.12),
	vec3(0.36, 0.06, 0.08), vec3(0.86, 0.86, 0.84), vec3(0.32, 0.34, 0.36), vec3(0.34, 0.22, 0.12),
	vec3(0.62, 0.10, 0.08));

varying vec3 v_world;
varying vec4 v_inst;
varying vec3 v_local;
varying flat vec3 v_origin;      // (flat: hashed per house, and an interpolated constant can differ by an ulp)
varying flat vec2 v_size;        // HD-2D kit: the polygon's size in its own frame, metres (from UV2's whole part)
varying vec3 v_mn;               // the model-space normal (which way a face points on the house itself)
varying float v_spec;            // the material's SPECULAR, for light() (fragment -> light)
global uniform float night;      // 0 day .. 1 night (sky_env.gd set_time)
global uniform float season;     // 0 spring .. 3 winter

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Value noise of a world pattern (world_origin: journeys): p = the point in cells with the origin's share of a cell
// (wo_f), k = its whole cells (wo_kf); the lattice is hashed at its true cell, wrapped to 4096 (the hash's precision).
float vnoise_k(vec2 p, vec2 k) {
	vec2 i = floor(p) + k;
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(mod(i, 4096.0)), hash12(mod(i + vec2(1.0, 0.0), 4096.0)), f.x),
		mix(hash12(mod(i + vec2(0.0, 1.0), 4096.0)), hash12(mod(i + vec2(1.0, 1.0), 4096.0)), f.x), f.y);
}

// world_origin: journeys. A house's 25 cm cell (rounded as before) in the journey's frame: the origin's whole quarter
// metres added to x / z, wrapped to 4096 as wo_cell does, so every per-house hash stays put when the scene shifts.
vec3 house_cell(vec3 o) {
	vec3 c = floor(o * 4.0 + 0.5);
	return vec3(mod(c.x + world_origin.x * 4.0, 4096.0), c.y, mod(c.z + world_origin.y * 4.0, 4096.0));
}

// Weathering for masonry and render: a dirty foot, broad damp / sun-faded patches, faint streaks
// running down from above (world space, so neighbouring houses differ).
vec3 weather(vec3 c, vec3 wp, float ly) {
	if (pixel_ppm > 0.0) {
		return c * mix(1.0, 0.8, 1.0 - smoothstep(0.0, 0.6, ly));     // painted: only a dirty foot
	}
	float foot = 1.0 - smoothstep(0.0, 0.7, ly);
	c *= mix(vec3(1.0), vec3(0.70, 0.68, 0.62), foot * 0.75);
	// (world_origin: journeys - vnoise_k with the origin's share; the streaks' share along their slant split the same way)
	float blot = vnoise_k(wo_f(wp.xz, 0.35) + wp.y * 0.25, wo_kf(0.35)) * 0.6 + vnoise_k(wo_f(wp.xz, 1.3) - wp.y * 0.9, wo_kf(1.3)) * 0.4;
	c *= 0.88 + 0.22 * blot;
	float so = dot(world_origin, vec2(0.7071, 0.7071)) * 4.0;
	float st = vnoise_k(vec2(dot(wp.xz, vec2(0.7071, 0.7071)) * 4.0 + fract(so), wp.y * 0.15), vec2(floor(so), 0.0));
	c *= mix(1.0, 0.86, smoothstep(0.6, 0.85, st) * smoothstep(1.0, 3.0, ly));
	return c;
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local = VERTEX;
	v_origin = MODEL_MATRIX[3].xyz;
	v_inst = fixed_finish.x >= 0.0 ? fixed_finish : COLOR;   // the kit GLBs carry no vertex colours: COLOR = the instance colour
	// HD-2D kit UV2 ("Local", tools/blender/house_kit.py --hd2d): x = W + 0.002 + 0.996 fu, y = H + 0.002 +
	// 0.996 fv, W / H = the polygon's extent in centimetres, fu / fv = 0..1 across it (fu left to right seen
	// from outside, fv up the face / up the slope / across a board). 0 on meshes without UV2.
	v_size = vec2(floor(UV2.x), floor(UV2.y)) / 100.0;
	v_mn = NORMAL;
	if (reveal_cull_vertex(v_world)) {
		VERTEX = vec3(0.0);
	}
}

vec3 wall_tex(float pk, float layer, vec2 m) {
	if (pixel_ppm > 0.0) {
		// the finish's own texture on the texel grid, each texel the average of what it covers; drawn
		// 1.25x life size, so at 32 texels / m a brick course is exactly 3 texels and a brick 9 long
		float lay = clamp(layer, 0.0, wall_layers - 1.0);
		vec2 tm = photo ? wall_tile[int(lay)] : vec2(tile_m * 1.25);
		vec2 e = 1.0 / (pixel_ppm * tm);
		vec3 uvl = vec3(m / tm, lay);
		return mix(texture(walls, uvl).rgb, textureLod(walls, uvl, 0.0).rgb, pk);
	}
	return texture(walls, vec3(m / tile_m, clamp(layer, 0.0, wall_layers - 1.0))).rgb;
}

vec3 roof_tex(float pk, float layer, vec2 m) {
	if (pixel_ppm > 0.0) {
		float lay = clamp(layer, 0.0, roof_layers - 1.0);
		vec2 tm = photo ? roof_tile[int(lay)] : vec2(tile_m * 1.25);
		vec2 e = 1.0 / (pixel_ppm * tm);
		vec3 uvl = vec3(m / tm, lay);
		return mix(texture(roofs, uvl).rgb, textureLod(roofs, uvl, 0.0).rgb, pk);
	}
	return texture(roofs, vec3(m / tile_m, clamp(layer, 0.0, roof_layers - 1.0))).rgb;
}

// The photo finish's normal (tangent space: x along the face, y up it) at the texel.
vec3 wall_nrm(float pk, float layer, vec2 m) {
	float lay = clamp(layer, 0.0, wall_layers - 1.0);
	vec2 tm = wall_tile[int(lay)];
	vec2 e = 1.0 / (pixel_ppm * tm);
	vec3 uvl = vec3(m / tm, lay);
	return mix(texture(walls_n, uvl), textureLod(walls_n, uvl, 0.0), pk).xyz * 2.0 - 1.0;
}

vec3 roof_nrm(float pk, float layer, vec2 m) {
	float lay = clamp(layer, 0.0, roof_layers - 1.0);
	vec2 tm = roof_tile[int(lay)];
	vec2 e = 1.0 / (pixel_ppm * tm);
	vec3 uvl = vec3(m / tm, lay);
	return mix(texture(roofs_n, uvl), textureLod(roofs_n, uvl, 0.0), pk).xyz * 2.0 - 1.0;
}

// ---- HD-2D pixel-art buildings (build spec A.5) ----
// 1 = the row-direction test (spec C5 first step): every pixel-art wall / roof face shows up-pointing arrows
// on its texel grid, red in the bottom metre (walls) / first metre from the eaves (roofs), blue at the left
// end of each polygon and green at its top. Checked 28 Nov 2026: arrows up, red at the foot (zt = 1 - UV.y).
// 2 = the band parts in flat colours (eaves red, behind the gutter orange, sill green, behind the sill cyan).
// 3 = the procedural parts from one tap per pixel (no anti-aliasing, no distance fade).
const int PX_DEBUG = 0;

// The palette shift of texel row `row` of a wall-like part: the eaves band hanging from the gutter's
// underside (_EAVES: its polygon top is there), the shadow behind the gutter, the drip shadow under a sill
// (_SILL: its top is the sill's bottom; it spans the sill's full width), the shadow behind the sill, and the
// foot (vertical faces only). r_top = the texel row holding the polygon's top edge. Rows are counted on the
// TILE grid (from z = 0), so a band edge is always a texel edge.
float px_band(int pid, float row, float r_top, bool vert) {
	float sh = 0.0;
	if (pid == 30 || pid == 34) {
		// _EAVES: the row holding the gutter's underside and the two below it at -2, two more at -1
		sh = row >= r_top - 2.0 ? -2.0 : (row >= r_top - 4.0 ? -1.0 : 0.0);
	} else if (pid == 31 || pid == 35) {          // _BEHIND_GUTTER (the row holding zg is -2 on both sides)
		sh = -2.0;
	} else if (pid == 32 || pid == 36) {
		// _SILL: the row holding the sill's bottom and the one below at -2, the next at -1. (The spec's single
		// -1 step was lost on brick, whose units already differ by a step or two: measured 28 Nov 2026.)
		sh = row >= r_top - 1.0 ? -2.0 : (row >= r_top - 2.0 ? -1.0 : 0.0);
	} else if (pid == 33 || pid == 37) {          // _BEHIND_SILL (-2 too: the row holding zb gets no sliver)
		sh = -2.0;
	}
	if (vert && row < round(0.09 * house_ppm)) {  // the foot: splash-back and damp, a step darker
		sh = min(sh, -1.0);
	}
	return sh;
}

// A wall-like tile read at texel p, with the palette shift of the row each side of the nearest row edge
// (sh_lo below it, sh_hi above): where the two differ they blend over one screen pixel (wy = weight of the
// upper row), like any other texel edge; elsewhere it is a single read. base = the tile's shift-0 layer - 3.
vec3 px_rows(sampler2DArray t, vec2 p, vec2 dpx, vec2 dpy, vec2 size, float base, float sh_lo, float sh_hi, float wy) {
	vec3 hi = px_aa(t, p, dpx, dpy, size, base + sh_hi + 3.0).rgb;
	if (sh_lo == sh_hi || wy >= 1.0) {
		return hi;
	}
	return mix(px_aa(t, p, dpx, dpy, size, base + sh_lo + 3.0).rgb, hi, wy);
}

// Roof tiles (kit_px.json "courses"): the course height in rows of roof_0..4, 4b, 4c.
float px_course(float tile) {
	return tile < 0.5 ? 5.0 : tile < 1.5 ? 10.0 : tile < 2.5 ? 8.0 : tile < 3.5 ? 10.0 : tile < 4.5 ? 8.0 : tile < 5.5 ? 5.0 : 4.0;
}

// The roof tile texel row `row` (counted up the slope from the eaves) is drawn from, and the row its zone
// starts at: one tile for most roofs; stone slates diminish towards the ridge - the bottom 40% of the slope in
// 8-row courses (roof_4), the next 35% in 5-row (roof_4b), the rest in 4-row (roof_4c), each zone a whole
// number of courses starting with its course 0. rows = the slope's length in rows.
vec2 px_roof_zone(float roof_t, float row, float rows) {
	if (roof_t < 3.5) {
		return vec2(roof_t, 0.0);
	}
	float b1 = max(round(rows * 0.40 / 8.0), 1.0) * 8.0;
	float b2 = b1 + round(rows * 0.35 / 5.0) * 5.0;
	return row < b1 ? vec2(4.0, 0.0) : (row < b2 ? vec2(5.0, b1) : vec2(6.0, b2));
}

// The row-direction test pattern (PX_DEBUG 1): up-pointing arrows in 32-texel cells.
vec3 px_debug_arrows(vec2 p, vec2 l01, bool low) {
	vec2 q = mod(floor(p), 32.0);
	bool shaft = q.x >= 14.0 && q.x <= 17.0 && q.y >= 4.0 && q.y <= 20.0;
	bool head = q.y >= 18.0 && q.y <= 28.0 && abs(q.x - 15.5) <= (28.0 - q.y) * 0.9;
	vec3 c = low ? vec3(0.7, 0.1, 0.1) : vec3(0.35);
	if (l01.x < 0.1) {
		c = vec3(0.1, 0.2, 0.8);
	}
	if (l01.y > 0.9) {
		c = vec3(0.1, 0.7, 0.2);
	}
	return (shaft || head) ? vec3(0.95) : c;
}

// For the procedural parts: one number per opening, the same for every fragment of a polygon - its lower-left
// corner in its own plane (corner = (m.x - fu W, zt - fv H)), which way it faces on the house, and the house
// itself. The corner is only good to about half a millimetre per fragment (u = metres + 100 x part, so u is
// near 4000 on glass), so it is taken in 25 cm cells whose edges sit 13.7 cm off the kit's centimetre grid:
// a corner exactly on a cell edge (1.15 m x 50 = 57.5 in the first try) flipped from pixel to pixel and one
// window drew a blind in two columns of every three and its sky band in the third.
float px_open_hash(vec3 origin, vec3 mn, vec2 corner) {
	vec3 o = house_cell(origin);          // (world_origin: journeys)
	vec2 k = floor((corner + 0.113) * 4.0) + floor(mn.xz * 3.0 + 0.5) * 7.3;
	return hash12(k + o.xz * 0.37 + o.y * 1.7);
}

// ---- HD-2D procedural parts (build spec A.5): glass, doors, boards, gutters and downpipes, trim, letter plates,
// pots, stone dressings, quoins, steps, garage doors. Each is worked out texel by texel on the polygon's own grid
// (UV2: l01 across it, v_size its size), stretched to a whole number of texels each way (n = round(size x
// house_ppm): a face 2.24 texels tall gets exactly 2 rows, so a "top row" is always a whole row), and coloured
// from palettes.png: a texel is a palette row (the material) and a slot (t0 .. t6 of its ramp), read with
// texelFetch. Nothing is a smooth gradient: the light (Lambert) is the only thing that varies within a texel.
const int R_TRIM = 15;       // palettes.png rows (kit_px.json "palettes")
const int R_DARK = 16;
const int R_GLASS = 17;
const int R_NETS = 22;
const int R_DOOR = 23;       // + the house's door colour 0-7
const int R_BRASS = 31;
const int R_POT = 32;        // terracotta (33 buff)
const int R_STONE = 34;
const int R_STEPS = 35;
const int R_NIGHT = 37;      // a lit room
const int GL_IN = 1;         // flags: glass seen through (the room behind: lit or dark at night)
const int GL_SKY = 2;        //   a reflection on the glass (sky band, streaks): dim at night
const int GL_CUR = 4;        //   a curtain behind the glass

// What a procedural part needs to know about its polygon, its opening and its house (worked out once per
// fragment; px_tone is then called for up to four texels).
struct PxCtx {
	int pid;
	ivec2 n;           // texels across / up the polygon
	vec2 size;         // its size, metres
	float up;          // model-space normal y: 1 faces up, -1 down, 0 a vertical face
	int door_row;      // palette row of the house's door colour
	int goods_row;     // gutters and downpipes: 15 white, 16 black
	int sh;            // the house's palette shift on stone, pots and steps
	int pot_row;       // 32 terracotta, 33 buff
	int panes;         // glass: panes across (1-4)
	int top;           // glass: 0 no top light, 1 transom at 0.72 h (0.74 h on a bay), 2 sash meeting rail at 0.5 h
	int role;          // bay glass: 0 the left facet, 1 the centre, 2 the right (seen from outside); -1 a window
	bool plain;        // glass: the plain version (no streaks, folds, net pattern, stepped band edges)
	bool knob_l;       // door leaf: the knob on the left (lock side, varied per door)
	int cur_row;       // glass: curtain palette row (18-21), -1 none
	int cur_strip;     // glass: which of parts.png's four fold strips
	int net_rows;      // glass: rows of nets up from the bottom (0 none)
	int blind_rows;    // glass: rows of blind down from the head (0 none)
	int streak;        // glass: the first streak's diagonal (ix - iy); a huge number = none
	int number;        // fanlight: the house number
	int digit_row;     // fanlight: brass (31) or white (15) numerals
};

// parts.png (kit_px.json "parts"): R = slot x 16 + 8, A = drawn; cells upright (texel row 0 = the cell's top).
int px_part_slot(int x, int y) {
	return int(texelFetch(parts_px, ivec2(x, y), 0).r * 255.0 + 0.5) >> 4;
}

bool px_part_on(int x, int y) {
	return texelFetch(parts_px, ivec2(x, y), 0).a > 0.5;
}

// On a grid of n texels over L metres: the first texel whose centre lies above a, the last whose centre lies below b.
int px_first_after(float a, int n, float l) {
	return int(floor(a * float(n) / l - 0.5)) + 1;
}

int px_last_before(float b, int n, float l) {
	return int(ceil(b * float(n) / l - 0.5)) - 1;
}

// Window glass (GLASS_n_t): the panes come from the builder's own formulas (house_kit.py Face.window: frame 0.065,
// mullions 0.03 either side of u0 + f + (w - 2f) i / n, transom 0.72 h +-0.03, sash meeting rail 0.5 h +-0.035),
// so the painted panes sit behind the real frame blocks. Within a pane: the row under every bar dark (head
// shadow), the columns at the frame a step lighter than that. Across the whole opening, only inside panes: a sky
// band in the top 28% (three bands, their edges stepping one row every three columns, deeper on the left: light
// from the upper left), plain dark glass below with a faint lighter row every 7th row, two 45 degree streaks on
// most openings; curtains at the outer sides, nets low down, now and then a blind. Bars (hidden behind the frame
// on a real window; seen on the laid-on back windows and the far version) are the reveal's shadow.
// A bay facet (k.role >= 0) is built differently (house_kit.py Face.bay): no frame round its glass - the head and
// sill reveals stand in front of its top and bottom - corner posts 0.05 m either side of each end, mullions 0.035
// either side of w i / n and a transom 0.03 either side of 0.74 h, so its head shadow is the glass's top row and
// its panes sit between those bars; and the whole bay is one window, so curtains hang only at its two outer ends
// (owner's HD-2D review, 29 Nov 2026: bays showed 4-6 curtain strips and head shadows up to 2 texels low).
// k.plain: the same window with nothing finer than its panes' rows - no streaks, no curtain folds or net pattern,
// level sky-band edges, no lighter columns at the frame - for glass whose texels are only 1-2 screen pixels wide
// (a bay's side facets seen along the street). There those one-texel diagonals and columns stepped from pixel to
// pixel as the view moved: 12.5% of a bay crop flickered in the drift movie (review, 29 Nov 2026). Rows stay: a
// level edge doesn't crawl when the view slides along the street.
ivec3 px_glass(PxCtx k, ivec2 t) {
	int nx = k.n.x;
	int ny = k.n.y;
	float w = k.size.x;
	float h = k.size.y;
	float u = (float(t.x) + 0.5) * w / float(nx);
	float z = (float(t.y) + 0.5) * h / float(ny);
	bool bay = k.role >= 0;
	float fs = bay ? 0.05 : 0.065;                // the frame (bay: corner post) at the sides ...
	float fv = bay ? 0.0 : 0.065;                 // ... and at the head and foot (a bay's glass has none)
	float mh = bay ? 0.035 : 0.03;                // half a mullion
	bool bar = u < fs || u > w - fs || z < fv || z > h - fv;
	int col = 0;                                  // which pane across
	for (int i = 1; i < k.panes; i++) {
		float mu = bay ? w * float(i) / float(k.panes) : fs + (w - 2.0 * fs) * float(i) / float(k.panes);
		bar = bar || abs(u - mu) < mh;
		col += u > mu ? 1 : 0;
	}
	float zb = k.top == 1 ? (bay ? 0.74 : 0.72) * h : 0.5 * h;
	float hb = k.top == 1 ? 0.03 : 0.035;
	bar = bar || (k.top > 0 && abs(z - zb) < hb);
	if (bar) {
		return ivec3(R_GLASS, 0, 0);
	}
	float ptop = (k.top > 0 && z < zb) ? zb - hb : h - fv;
	if (t.y >= px_last_before(ptop, ny, h)) {
		return ivec3(R_GLASS, 0, 0);              // the row under the bar above: its shadow
	}
	int dt = px_last_before(h - fv, ny, h) - t.y; // rows down from the head shadow of the top pane (>= 1 here)
	int ixl = px_first_after(fs, nx, w);
	int ixr = px_last_before(w - fs, nx, w);
	// the sky band: rows down from the head, its edges stepping one row in three columns
	int bh = max(3, int(round(0.28 * float(ny))));
	int off = k.plain ? 0 : clamp(int(floor(float(nx / 2 - t.x) / 3.0)), -(bh / 2), bh / 2);
	int dts = dt - off;
	int band = dts < bh / 3 ? 6 : (dts < (2 * bh) / 3 ? 5 : (dts < bh ? 4 : -1));
	if (k.cur_row >= 0) {
		// curtains drawn to the outer sides of the outer panes: the sky band crosses their top two rows, then
		// a pelmet, then the folds (one of parts.png's 6 x 16 strips, its column 0 at the window's side)
		int cw = clamp(int(round(0.18 * float(nx))), 3, 6);
		int cx = -1;
		if (col == 0 && t.x - ixl < cw && k.role <= 0) {              // (a bay: its left facet's left end only)
			cx = t.x - ixl;
		}
		if (col == k.panes - 1 && ixr - t.x < cw && (k.role < 0 || k.role == 2)) {
			cx = ixr - t.x;
		}
		if (cx >= 0) {
			if (dt <= 2 && band >= 0) {
				return ivec3(R_GLASS, band, GL_SKY);
			}
			if (dt <= 3) {
				return ivec3(k.cur_row, 1, GL_CUR);
			}
			if (k.plain) {
				return ivec3(k.cur_row, 3, GL_CUR);   // (the folds' middle tone)
			}
			int sx = min(cx * 6 / cw, 5);
			return ivec3(k.cur_row, px_part_slot(k.cur_strip * 8 + sx, (dt - 4) % 16), GL_CUR);
		}
	}
	if (dt <= k.blind_rows) {                     // a blind pulled part way down (slats, 4 rows each)
		return ivec3(R_NETS, px_part_slot(48 + t.x % 8, (dt - 1) % 4), GL_IN);
	}
	if ((t.x <= ixl || t.x >= ixr) && !k.plain) {
		return ivec3(R_GLASS, 1, GL_IN);          // the columns at the frame
	}
	int d = t.x - t.y;
	bool sw = !k.plain && (d == k.streak || d == k.streak + 1);     // the wide streak (2 texels) ...
	bool sn = !k.plain && d == k.streak + 4;                        // ... and the thin one
	if (band >= 0) {
		return ivec3(R_GLASS, (sw || sn) ? 6 : band, GL_SKY);
	}
	if (t.y < k.net_rows) {                       // nets: parts.png's 12 x 8 net, its top row at the net's top
		int s = k.plain ? 2 : px_part_slot(32 + t.x % 12, (k.net_rows - 1 - t.y) % 8);
		return (sw || sn) ? ivec3(R_NETS, min(s + 2, 6), GL_SKY) : ivec3(R_NETS, s, GL_IN);
	}
	if (sw || sn) {
		return ivec3(R_GLASS, sw ? 4 : 3, GL_SKY);
	}
	return ivec3(R_GLASS, dt % 7 == 6 ? 3 : 2, GL_IN);
}

// One texel of a procedural part: x = palette row, y = slot (t0 .. t6), z = GL_ flags (glass only).
ivec3 px_tone(PxCtx k, ivec2 t) {
	t = clamp(t, ivec2(0), k.n - ivec2(1));
	int pid = k.pid;
	int nx = k.n.x;
	int ny = k.n.y;
	int tt = ny - 1 - t.y;                        // rows down from the top edge
	bool up = k.up > 0.7;
	bool down = k.up < -0.7;
	bool vert = !up && !down;
	if (pid == 3 || pid >= 38) {
		return px_glass(k, t);
	}
	if (pid == 26) {
		// FANLIGHT: dark glass, its top row catching the sky, the house number (parts.png's 3 x 5 numerals)
		if (tt == 0) {
			return ivec3(R_GLASS, 5, GL_SKY);
		}
		int nd = k.number >= 100 ? 3 : 2;
		int x = t.x - (nx - (4 * nd - 1)) / 2;
		int y = t.y - (ny - 5) / 2;
		if (ny >= 6 && nx >= 4 * nd + 1 && x >= 0 && x < 4 * nd - 1 && x % 4 < 3 && y >= 0 && y < 5) {
			int di = x / 4 + 3 - nd;                  // 0 hundreds, 1 tens, 2 units
			int dv = di == 0 ? k.number / 100 : (di == 1 ? (k.number / 10) % 10 : k.number % 10);
			if (px_part_on(4 * dv + x % 4, 20 + 4 - y)) {
				return ivec3(k.digit_row, k.digit_row == R_BRASS ? 4 : 5, 0);
			}
		}
		return ivec3(R_GLASS, 2, GL_IN);
	}
	if (pid == 27) {
		// DOOR_GLASS: reeded glass (parts.png's 4-column reed, a step up: obscured glass reads milky, not as a
		// grille), the row under the head dark
		return tt == 0 ? ivec3(R_GLASS, 0, 0) : ivec3(R_GLASS, k.plain ? 3 : px_part_slot(60 + t.x % 4, 0) + 1, GL_IN);
	}
	if (pid == 4 || pid == 29) {
		// DOOR leaf / LEDGED leaf: the door colour, a darker border, a 2 x 2 brass knob on the lock side at 0.48 of
		// the height (the letter plate is its own part), planks 4 texels wide on a ledged door. The lock side is
		// per door (k.knob_l), so a street's doors aren't all hung the same way.
		if (k.size.y <= 1.5) {
			return ivec3(k.door_row, 3, 0);
		}
		int ky = int(round(0.48 * float(ny)));
		int kx = k.knob_l ? 2 : nx - 4;
		if (t.x >= kx && t.x <= kx + 1 && t.y >= ky - 1 && t.y <= ky) {
			int q = (t.x - kx) + 2 * (ky - t.y);      // 0 top left .. 3 bottom right
			return ivec3(R_BRASS, q == 0 ? 5 : (q == 3 ? 1 : 3), 0);
		}
		if (t.x == 0 || t.x == nx - 1 || t.y == 0 || tt == 0) {
			return ivec3(k.door_row, 1, 0);
		}
		return ivec3(k.door_row, (pid == 29 && t.x % 4 == 3) ? 1 : 3, 0);
	}
	if (pid == 28) {
		// DOOR_PANEL (raised panels, ledges): lit top and left edge, dark bottom and right edge; its thin sides
		// dark, the top side lit
		if (min(k.size.x, k.size.y) < 0.03) {
			return ivec3(k.door_row, up ? 4 : 1, 0);
		}
		if (tt == 0 || t.x == 0) {
			return ivec3(k.door_row, 4, 0);
		}
		return ivec3(k.door_row, (t.y == 0 || t.x == nx - 1) ? 1 : 3, 0);
	}
	if (pid == 25) {
		// LETTER plate: brass, its top row lit, its bottom row dark
		if (!vert) {
			return ivec3(R_BRASS, up ? 4 : 1, 0);
		}
		return ivec3(R_BRASS, tt == 0 ? 4 : (t.y == 0 ? 1 : 3), 0);
	}
	if (pid >= 13 && pid <= 16) {
		// BARGE / FASCIA boards, rows across the board: white = lit top t6, body t4, bottom t2; black = t4 / t2 / t0
		bool white = pid == 13 || pid == 15;
		int s = tt == 0 ? (white ? 6 : 4) : (t.y == 0 ? (white ? 2 : 0) : (white ? 4 : 2));
		return ivec3(white ? R_TRIM : R_DARK, s, 0);
	}
	if (pid == 17 || pid == 18) {
		// SOFFIT: t2, its row at the wall (fv = 1) t0
		return ivec3(pid == 17 ? R_TRIM : R_DARK, tt == 0 ? 0 : 2, 0);
	}
	if (pid == 19) {
		// GUTTER: front (and back) lit top row t6, body t2, bottom row t0; ends t2; inside dark
		if (!vert) {
			return ivec3(k.goods_row, up ? 1 : 0, 0);
		}
		if (k.size.x <= 0.15) {
			return ivec3(k.goods_row, 2, 0);
		}
		return ivec3(k.goods_row, tt == 0 ? 6 : (t.y == 0 ? 0 : 2), 0);
	}
	if (pid == 20) {
		// DOWNPIPE: left column t5, middle t2, right column t0 (a round pipe in three tones)
		if (!vert) {
			return ivec3(k.goods_row, 2, 0);
		}
		return ivec3(k.goods_row, t.x == 0 ? 5 : (t.x == nx - 1 ? 0 : 2), 0);
	}
	if (pid == 12 || pid == 23) {
		// STONE dressings (heads, sills, string courses, caps) and QUOINs: lit top row t5, dark bottom row t1, a
		// joint every 30 texels on bands over a metre, a quoin's ends t0; the house's weathering shift
		int s;
		if (up) {
			s = 5;
		} else if (down) {
			s = 1;
		} else {
			s = tt == 0 ? 5 : (t.y == 0 ? 1 : 3);
			if (k.size.x > 1.0 && t.x % 30 == 29) {
				s = 1;
			}
			if (pid == 23 && k.size.x > 0.1 && (t.x == 0 || t.x == nx - 1)) {
				return ivec3(R_STONE, 0, 0);
			}
		}
		return ivec3(R_STONE, clamp(s + k.sh, 0, 6), 0);
	}
	if (pid == 7) {
		// chimney POT: the top a lit rim (t5) round the black flue (t0); the sides a lit rim, a collar line, a darker
		// foot, and drawn round although the pot is a square box: a highlight column one texel in from the left edge
		// (light from the upper left, as the glass) and the right-hand column a step down (HD-2D review, 29 Nov 2026:
		// "two-tone square blocks, no opening")
		int s;
		if (up) {
			if (t.x == 0 || t.y == 0 || t.x == nx - 1 || tt == 0) {
				s = 5;
			} else {
				return ivec3(k.pot_row, 0, 0);
			}
		} else if (down) {
			s = 1;
		} else {
			s = tt == 0 ? 5 : (tt == 2 ? 2 : (t.y == 0 ? 1 : 3));
			if (s == 3 && nx >= 3) {
				s = t.x == 1 ? 5 : (t.x == nx - 1 ? 2 : 3);
			}
		}
		return ivec3(k.pot_row, clamp(s + k.sh, 1, 6), 0);
	}
	if (pid == 10) {
		// PAVE: steps and porch floors, a lit nosing row on the risers
		int s = up ? 4 : (down ? 1 : (tt == 0 ? 5 : (t.y == 0 ? 1 : 3)));
		return ivec3(R_STEPS, clamp(s + k.sh, 0, 6), 0);
	}
	if (pid == 8) {
		// GDOOR: up-and-over door, white or the door colour, parts.png's 4-row rib down its face, a shadow row
		// under the head; the separate rib blocks lit on top
		int row = (k.door_row - R_DOOR) % 2 == 0 ? R_TRIM : k.door_row;     // (as the old path: even = white)
		if (!vert || k.size.y < 0.1) {
			return ivec3(row, up ? 5 : (down ? 1 : 4), 0);
		}
		return ivec3(row, tt == 0 ? 1 : px_part_slot(68 + t.x % 8, tt % 4), 0);
	}
	if (pid == 5) {
		// DARK (felt roofs): top row t4, body t2, bottom row t0; the flat top t3
		return ivec3(R_DARK, up ? 3 : (down ? 0 : (tt == 0 ? 4 : (t.y == 0 ? 0 : 2))), 0);
	}
	// TRIM (frames, uPVC sills, canopies, posts, friezes): tops t6, undersides t2, faces t4 with a lit top row and a
	// dark bottom row once they are 3 texels tall (a convex edge is always lighter than its face)
	int s = up ? 6 : (down ? 2 : (ny >= 3 ? (tt == 0 ? 6 : (t.y == 0 ? 2 : 4)) : 4));
	return ivec3(R_TRIM, s, 0);
}

// A procedural texel's colour: its palette entry by day; at night the glass shows a lit room (night interior row: the
// glass a step up its ramp, nets and blinds four steps up, so they stay at least two steps apart and readable, as do the
// backlit curtains; reflections drowned) or, unlit, a step darker. glow = what the lit room gives off (emission).
// NIGHT_GLOW: the lit room's emission, its palette colour x this. At 1.2 (the first pass) a lit bay went past the night
// glow threshold (0.9 at the night's exposure 1.9) and washed out into flat peach with nets and curtains lost in the
// bloom (HD-2D review, 29 Nov 2026); at 0.45 even the brightest tone (t6, red 1.0) stays under it: 0.45 x 1.9 = 0.86.
const float NIGHT_GLOW = 0.45;
vec3 px_colour(ivec3 code, bool lit, float nt, out vec3 glow) {
	vec3 day = texelFetch(palettes, ivec2(code.y, code.x), 0).rgb;
	glow = vec3(0.0);
	if (code.z == 0 || nt <= 0.0) {
		return day;
	}
	vec3 nc;
	if ((code.z & GL_CUR) != 0) {
		vec3 cur = texelFetch(palettes, ivec2(clamp(code.y + (lit ? 1 : -1), 0, 6), code.x), 0).rgb;
		nc = lit ? mix(cur, texelFetch(palettes, ivec2(clamp(code.y + 1, 0, 6), R_NIGHT), 0).rgb, 0.35) : cur;
	} else if (lit) {
		int s = code.x == R_NETS ? code.y + 4 : ((code.z & GL_SKY) != 0 ? 3 : code.y + 1);
		nc = texelFetch(palettes, ivec2(clamp(s, 0, 6), R_NIGHT), 0).rgb;
	} else if ((code.z & GL_SKY) != 0) {
		nc = texelFetch(palettes, ivec2(code.y >= 5 ? 2 : 1, R_GLASS), 0).rgb;
	} else {
		nc = texelFetch(palettes, ivec2(max(code.y - 1, 0), code.x), 0).rgb;
	}
	if (lit) {
		glow = nc * NIGHT_GLOW * nt;
	}
	return mix(day, nc, nt);
}

// Glass by day is a reflection of the sky, not a painted surface the sun falls on: lit by the low warm sun its cool
// palette (glass t2 #22292e, sky band t4-t6 #4b5860 / #74838c / #a9b8c0, hue ~200) read milky khaki on screen
// (#7c7566 / #9f9380, hue 37-41; HD-2D review, 29 Nov 2026). So that share of a glass texel is drawn unlit, as
// emission in its own palette colour x GLASS_SKY_GAIN x GLASS_COOL (the gain puts it at about the palette's own brightness
// on screen, the cool shift makes up for the warm screen grade: unshifted it still came out a neutral grey, #b7b6a9):
// all of the sky band and the streaks, three quarters of the plain dark glass (it keeps a little shading); curtains,
// nets and blinds behind the glass are lit as before. Faded out towards night, when px_colour draws the rooms.
const float GLASS_SKY_UNLIT = 1.0;
const float GLASS_BASE_UNLIT = 0.75;
const float GLASS_SKY_GAIN = 0.8;
const vec3 GLASS_COOL = vec3(0.85, 0.97, 1.15);
float px_unlit(ivec3 code) {
	if ((code.z & GL_SKY) != 0) {
		return GLASS_SKY_UNLIT;
	}
	return (code.x == R_GLASS && code.z != 0) ? GLASS_BASE_UNLIT : 0.0;
}

// One texel's share (wt) of a procedural part's colour: the lit part (pc, ALBEDO), the unlit part (pe, EMISSION before
// GLASS_SKY_GAIN) and a lit room's glow (pg, EMISSION).
void px_tap(PxCtx k, ivec2 t, bool lit, float wt, inout vec3 pc, inout vec3 pe, inout vec3 pg) {
	vec3 g;
	ivec3 code = px_tone(k, t);
	vec3 col = px_colour(code, lit, night, g);
	float u = px_unlit(code) * (1.0 - night);
	pc += wt * col * (1.0 - u);
	pe += wt * col * u;
	pg += wt * g;
}

void fragment() {
	float rsdf = reveal_sdf(v_world);
	vec2 rv_m = reveal_materialise(v_world, rsdf, length(fwidth(v_world)));
	if (rsdf > 0.0 || rv_m.x < 0.5) {
		discard;
	}
	float part = floor(UV.x / STRIDE + 0.5);
	vec2 m = vec2(UV.x - part * STRIDE, UV.y);
	// HD-2D kit coordinates (build spec A.5), and every derivative the pixel-art parts need, taken here
	// before any branch (inside a branch that differs between neighbouring pixels they are undefined):
	//   zt  = metres up the face (glTF flips v on export: Blender's v = metres up, Godot reads 1 - v;
	//         checked with the PX_DEBUG arrows); on a roof slope it is metres up the slope from the origin
	//   l01 = 0..1 across the polygon in its own frame (UV2's fraction), v_size = its size in metres
	float zt = 1.0 - UV.y;
	vec2 l01 = (UV2 - v_size * 100.0 - vec2(0.002)) / 0.996;
	vec2 dmx = dFdx(m);
	vec2 dmy = dFdy(m);
	vec2 dlx = dFdx(l01);
	vec2 dly = dFdy(l01);
	vec3 dvx = dFdx(VERTEX);                    // (for the light per texel: px_light_offset)
	vec3 dvy = dFdy(VERTEX);
	vec2 px_corner = vec2(m.x - l01.x * v_size.x, zt - l01.y * v_size.y);   // the polygon's lower-left corner
	// HD-2D: every face is painted on a texel grid along (m.x) and up (m.y) the face
	vec2 m0 = m;                       // (unsnapped: the face's own axes, for the normal map's frame)
	float pk = px_k(m);
	vec2 pcell = px_cell(m);
	m = px_snap(m, pk);
	float bright = clamp(v_inst.r, 0.6, 1.2);
	float wall_i = floor(v_inst.g * 16.0);
	float roof_i = floor(v_inst.b * 16.0);
	float packed = floor(v_inst.a * 256.0);
	float door_i = floor(packed / 16.0);
	float sec_i = packed - door_i * 16.0;
	vec3 c = vec3(0.8);
	vec3 glass_glow = vec3(0.0);   // a little of the glass's reflection shown even in shade
	float rough = 0.9;
	float spec = 0.35;
	int pid = int(part);                        // the model's own part ID (0-55 on the HD-2D kit)
	// (all 56 entries: with 49 here the bay glass, 50-55, matched no part outside the pixel-art branch and
	// --no-house-px drew every bay window white - integration review, 29 Nov 2026)
	int p = (pid >= 0 && pid <= 55) ? BASE_OF[pid] : pid;
	vec3 lit_room = vec3(0.0);     // a lit room seen through the glass at night
	// ---- HD-2D pixel-art tiles: walls, roofs, ridge, chimney stack and cap, soldier courses, plinth, the
	// secondary finish and the eaves / sill bands (build spec A.5). Lambert light, almost no specular and no
	// normal maps, weathering or re-quantising: the authored palettes are what shows. Every other part (glass,
	// frames, doors, boards, gutters, stone, pots ...) is drawn texel by texel from its rule (px_tone), on the
	// polygon's own grid, so it needs the HD kit's UV2 (meshes without it keep the older path below).
	bool px_done = false;
	bool px_tiled = pid == 0 || pid == 1 || pid == 6 || pid == 9 || pid == 11 || pid == 21 || pid == 22 || pid == 24
			|| (pid >= 30 && pid <= 37);
	bool px_proc = !px_tiled && pid >= 2 && pid <= 55 && v_size.x > 0.0 && v_size.y > 0.0;
	// the texel grid this fragment's colour was drawn on (texel coordinates and their screen derivatives), for the
	// light per texel below
	vec2 lp = vec2(0.0);
	vec2 ldx = vec2(0.0);
	vec2 ldy = vec2(0.0);
	if (px_art && (px_tiled || px_proc)) {
		px_done = true;
		float ppm = house_ppm;
		// Per house (hashed from where it stands): a variant of each tile (different unit tones, specials,
		// cracks), the tiles slid along by whole texels - whole bricks on brick - never up (courses start at
		// z = 0), and the builder's brightness as a palette shift (spec A.5 "house variation").
		vec3 hq = house_cell(v_origin);         // (world_origin: journeys - the cell in the journey's frame)
		float hv = hash12(hq.xz + hq.y * 0.37 + 17.0);
		float hx = hash12(hq.zx * 1.37 + hq.y + 5.1);
		float variant = min(floor(hv * 3.0), 2.0);
		float bsh = v_inst.r < 0.93 ? -1.0 : (v_inst.r > 1.01 ? 1.0 : 0.0);
		bool render = wall_i == 3.0 || wall_i == 4.0 || wall_i == 5.0 || wall_i == 7.0;
		// Cotswold rule: stone walls (6 Cotswold, 9 gritstone) under slate always get stone slates.
		float roof_t = ((wall_i == 6.0 || wall_i == 9.0) && roof_i == 2.0) ? 4.0 : clamp(roof_i, 0.0, 4.0);
		bool vert = abs(v_mn.y) < 0.7;
		if (pid == 1) {
			// ROOF: courses counted up the slope from the polygon's bottom edge (the eaves), columns along the
			// face in metres; the first course a step darker (the double eaves course). Meshes without UV2
			// fall back to the slope's metres from the model origin.
			bool uv2 = v_size.y > 0.0;
			float rows = v_size.y * ppm;
			vec2 pr = vec2(m0.x * ppm + floor(hx * 180.0), (uv2 ? l01.y * v_size.y : zt) * ppm);
			vec2 drx = vec2(dmx.x, uv2 ? dlx.y * v_size.y : -dmx.y) * ppm;
			vec2 dry = vec2(dmy.x, uv2 ? dly.y * v_size.y : -dmy.y) * ppm;
			float rs = floor(pr.y + 0.5);                      // the nearest course-row edge
			float rw = px_aa_w(pr.y - rs, abs(drx.y) + abs(dry.y));
			float c0 = px_course(px_roof_zone(roof_t, 0.0, rows).x);
			vec2 zh = px_roof_zone(roof_t, rs, rows);
			vec2 zl = px_roof_zone(roof_t, rs - 1.0, rows);
			// (no per-house brightness shift on roofs: a terrace's roofs, one finish per row, stepped a palette shade
			// apart house by house and looked patchy - owner's HD-2D review, 29 Nov 2026; the walls still vary)
			float shh = rs < c0 ? -1.0 : 0.0;
			float shl = rs - 1.0 < c0 ? -1.0 : 0.0;
			lp = pr;
			ldx = drx;
			ldy = dry;
			c = px_aa(roofs_px, pr - vec2(0.0, zh.y), drx, dry, roofs_px_size, (zh.x * 3.0 + variant) * 5.0 + shh + 3.0).rgb;
			if ((zl.x != zh.x || shl != shh) && rw < 1.0) {
				vec3 lo = px_aa(roofs_px, pr - vec2(0.0, zl.y), drx, dry, roofs_px_size, (zl.x * 3.0 + variant) * 5.0 + shl + 3.0).rgb;
				c = mix(lo, c, rw);
			}
			if (PX_DEBUG == 1) {
				c = px_debug_arrows(pr, l01, pr.y < ppm);
			}
		} else if (pid == 21) {
			// RIDGE (and hip) capping: ridge_r along the capping, its six rows stretched across it (v = 0 at the
			// lower edge, the lit row at the apex).
			vec2 pg = vec2(l01.x * v_size.x * ppm + floor(hx * 192.0), l01.y * ridge_px_size.y);
			vec2 dgx = vec2(dlx.x * v_size.x * ppm, dlx.y * ridge_px_size.y);
			vec2 dgy = vec2(dly.x * v_size.x * ppm, dly.y * ridge_px_size.y);
			c = px_aa(ridge_px, pg, dgx, dgy, ridge_px_size, roof_t * 5.0 + 3.0).rgb;     // (no house shift, as the roof)
			lp = pg;
			ldx = dgx;
			ldy = dgy;
		} else if (pid == 24) {
			// SOLDIER course over an opening (brick heads): its seven rows stretched up the block's face.
			float st = wall_i <= 2.0 ? wall_i : 0.0;
			vec2 ps = vec2(l01.x * v_size.x * ppm, l01.y * soldier_px_size.y);
			vec2 dsx = vec2(dlx.x * v_size.x * ppm, dlx.y * soldier_px_size.y);
			vec2 dsy = vec2(dly.x * v_size.x * ppm, dly.y * soldier_px_size.y);
			float sh = bsh + (vert ? 0.0 : (v_mn.y > 0.0 ? 1.0 : -1.0));
			c = px_aa(soldier_px, ps, dsx, dsy, soldier_px_size, st * 5.0 + clamp(sh, -3.0, 1.0) + 3.0).rgb;
			lp = ps;
			ldx = dsx;
			ldy = dsy;
		} else if (px_tiled) {
			// Walls, the secondary finish (render or tile hanging), plinth, chimney stack and cap: the tile at the
			// face's metres (texel row 0 = z 0), with the bands of their rows.
			vec2 pw = vec2(m0.x * ppm, zt * ppm);     // (m0: the old path snaps m to pixel_ppm)
			vec2 dwx = vec2(dmx.x, -dmx.y) * ppm;
			vec2 dwy = vec2(dmy.x, -dmy.y) * ppm;
			float r_top = floor((zt + (1.0 - l01.y) * v_size.y) * ppm + 1e-3);
			float s = floor(pw.y + 0.5);                       // the nearest row edge: rows s - 1 and s meet there
			float wy = px_aa_w(pw.y - s, abs(dwx.y) + abs(dwy.y));
			lp = pw;                                           // (the x offsets added below are whole texels)
			ldx = dwx;
			ldy = dwy;
			float shl;
			float shh;
			if (pid == 22) {
				// CHIM_CAP (brick caps): its top row a step lighter, its bottom row a step darker; the top face lit.
				// The rows are the tile's (z = 0 up), so the cap's top edge cuts a row anywhere: the lit row is the last
				// one at least half showing, plus any sliver above it (so a whole lit row always shows; with the row
				// holding the top edge alone it was often a sliver and brick stacks had no lit cap from the drone -
				// HD-2D review, 29 Nov 2026), and the dark row likewise the first one at least half showing.
				float r_lit = floor((zt + (1.0 - l01.y) * v_size.y) * ppm - 0.5);
				float r_drk = ceil(px_corner.y * ppm + 0.5) - 1.0;
				shh = vert ? (s >= r_lit ? 1.0 : (s <= r_drk ? -1.0 : 0.0)) : (v_mn.y > 0.0 ? 1.0 : -1.0);
				shl = vert ? (s - 1.0 >= r_lit ? 1.0 : (s - 1.0 <= r_drk ? -1.0 : 0.0)) : shh;
			} else {
				shh = px_band(pid, s, r_top, vert);
				shl = px_band(pid, s - 1.0, r_top, vert);
			}
			shh = clamp(shh + bsh, -3.0, 1.0);
			shl = clamp(shl + bsh, -3.0, 1.0);
			bool sec = pid == 9 || pid >= 34;
			if (pid == 11) {
				// PLINTH: engineering brick under brick and stone, a dark render band under render
				pw.x += floor(hx * 192.0);
				c = px_rows(plinth_px, pw, dwx, dwy, plinth_px_size, (render ? 1.0 : 0.0) * 5.0, shl, shh, wy);
			} else if (sec && sec_i >= 8.0) {
				// tile hanging (secondary finish 8-11 = roof material 0-3)
				pw.x += floor(hx * 180.0);
				c = px_rows(hang_px, pw, dwx, dwy, hang_px_size, ((sec_i - 8.0) * 3.0 + variant) * 5.0, shl, shh, wy);
			} else {
				// the wall's finish; the secondary render; chimney stacks and caps in the house's own masonry, red
				// brick on rendered houses
				float f = (pid == 6 || pid == 22) ? (render ? 0.0 : wall_i) : (sec ? sec_i : wall_i);
				bool brick = f <= 2.0 || f == 8.0;
				pw.x += brick ? 8.0 * floor(hx * 24.0) : floor(hx * 192.0);
				c = px_rows(walls_px, pw, dwx, dwy, walls_px_size, (clamp(f, 0.0, 9.0) * 3.0 + variant) * 5.0, shl, shh, wy);
			}
			if (PX_DEBUG == 1) {
				c = px_debug_arrows(pw, l01, zt < 1.0);
			} else if (PX_DEBUG == 2) {
				// the band parts: eaves red, behind the gutter orange, sill green, behind the sill cyan
				c = (pid == 30 || pid == 34) ? vec3(0.9, 0.1, 0.1) : (pid == 31 || pid == 35) ? vec3(0.9, 0.5, 0.1)
					: (pid == 32 || pid == 36) ? vec3(0.1, 0.8, 0.2) : (pid == 33 || pid == 37) ? vec3(0.1, 0.8, 0.9) : c * 0.5;
			}
		}
		rough = 0.9;
		spec = 0.03;
		if (px_proc) {
			// The procedural parts (px_tone), on the polygon's own grid stretched to whole texels. Its texels are
			// anti-aliased like the tiles' (four taps, an edge blends over one screen pixel), and where a texel
			// falls under a screen pixel the rule fades into the face's mean (four texels spread over it), so it
			// never aliases into moire (spec A.5 "distance fade").
			PxCtx k;
			k.pid = pid;
			k.n = max(ivec2(round(v_size * ppm)), ivec2(1));
			k.size = v_size;
			k.up = normalize(v_mn).y;
			k.door_row = R_DOOR + int(clamp(door_i, 0.0, 7.0));
			// white gutters and downpipes on half the houses with concrete tiles (roof 1 / 3), black elsewhere
			bool concrete = roof_i == 1.0 || roof_i == 3.0;
			k.goods_row = (concrete && hash12(hq.xz * 0.71 + hq.y + 9.3) < 0.5) ? R_TRIM : R_DARK;
			k.sh = int(bsh);
			k.pot_row = hash12(hq.zx * 0.53 + 2.9) < 0.3 ? R_POT + 1 : R_POT;
			// glass: its pane layout from the part (GLASS_n_t = 38 + 3 (n - 1) + t; a bay facet BAY_GLASS = 50 + 2 x
			// facet + panes - 2, its transom at 0.74), the rest from the opening
			bool bayg = pid >= 50;
			int gi = pid >= 38 ? pid - 38 : 0;
			k.panes = bayg ? (pid - 50) % 2 + 2 : gi / 3 + 1;
			k.top = bayg ? 1 : gi % 3;
			k.role = bayg ? (pid - 50) / 2 : -1;
			k.plain = false;
			// One decision per window: an opening's hash. A bay storey is ONE window over three facets: they share
			// its lower-left corner (UV0 u counts from the bay's key, the middle of a 10 cm cell; the sill height in
			// 25 cm cells off the kit's centimetre grid) and its hash leaves out the facet's facing, so curtains,
			// nets and a lit room at night are decided once per bay (owner's HD-2D review, 29 Nov 2026: half-lit bays).
			vec3 ho = house_cell(v_origin);     // (world_origin: journeys)
			float oh = bayg ? hash12(vec2(floor(px_corner.x * 10.0), floor((px_corner.y + 0.113) * 4.0)) * vec2(1.31, 2.17)
					+ ho.xz * 0.37 + ho.y * 1.7 + 41.3)
				: px_open_hash(v_origin, v_mn, px_corner);
			float g1 = hash12(vec2(oh * 113.7, 1.3));
			float g3 = hash12(vec2(oh * 53.9, 4.1));
			float g4 = hash12(vec2(oh * 97.1, 5.7));
			// (streaks are per facet: each pane reflects the sky at its own angle)
			float g5 = hash12(vec2(oh * 31.7 + float(max(k.role, 0)) * 3.3, 6.2));
			// curtains on 70% of openings, one colour (and fold) per storey of each face of the house (the storey and
			// the facing quantised clear of any edge the kit uses, so every fragment agrees); a bay's own
			vec2 fq = floor(v_mn.xz * 3.0 + 0.5);
			float hc = bayg ? fract(oh * 23.17 + 0.29)
				: hash12(hq.xz * 0.37 + vec2(floor((px_corner.y + 0.3) / 2.6) * 3.1 + fq.x * 5.3, fq.y * 7.7 + 0.9));
			k.cur_row = g1 < 0.7 ? 18 + int(min(floor(hc * 4.0), 3.0)) : -1;
			k.cur_strip = int(min(floor(fract(hc * 17.3) * 4.0), 3.0));
			// A blind (no curtains then), a quarter to half way down, in at most ONE window on each face of a house
			// (owner's review: blinds were loud, a few houses showed 2 in 3-5 windows; about 5% of windows now): a
			// point is picked on 90% of faces - across the face on a 25 cm grid off the kit's centimetres, at a
			// ground- or first-floor window's height - and only the window holding it gets the blind. Bays: none.
			k.blind_rows = 0;
			float hbl = hash12(hq.xz * 0.61 + fq * 3.7 + 11.9);
			vec2 bpt = vec2(floor(fract(hbl * 37.1) * 32.0) * 0.25 - 3.887, fract(hbl * 91.3) < 0.5 ? 1.613 : 3.613);
			if (!bayg && pid != 26 && pid != 27 && hbl < 0.9 && bpt.x >= px_corner.x && bpt.x <= px_corner.x + v_size.x
					&& bpt.y >= px_corner.y && bpt.y <= px_corner.y + v_size.y) {
				k.blind_rows = int(round(float(k.n.y) * (0.25 + 0.3 * g3)));
				k.cur_row = -1;
			}
			// nets on half the ground-floor openings (sills below 1.8 m: the kit's are 0.75-0.95 downstairs, 2.65 and
			// up above) and a fifth of the upper ones, over the lower 45-55%
			k.net_rows = g4 < (px_corner.y < 1.8 ? 0.5 : 0.2) ? int(round(float(k.n.y) * (0.45 + 0.1 * g3))) : 0;
			// two streaks on 60% of openings, crossing the opening somewhere different on each
			k.streak = g5 < 0.6 ? int(floor(mix(-0.7 * float(k.n.y), float(k.n.x) - 0.3 * float(k.n.y), fract(g5 * 13.7)))) : 100000;
			k.number = 10 + int(floor(oh * 190.0));
			k.digit_row = hash12(hq.xz * 1.9 + 4.4) < 0.6 ? R_BRASS : R_TRIM;
			k.knob_l = fract(oh * 7.77 + 0.13) < 0.5;
			bool lit = hash12(vec2(oh * 59.3, 7.7)) < 0.6;      // 60% of rooms lit at night
			vec2 pp = l01 * vec2(k.n);
			vec2 dpx = dlx * vec2(k.n);
			vec2 dpy = dly * vec2(k.n);
			lp = pp;
			ldx = dpx;
			ldy = dpy;
			ivec2 t00;
			vec2 aw = px_aa_taps(pp, dpx, dpy, t00);
			// (by the texel's AREA on screen, as px_k does, until one side is well under half a pixel: a window
			// seen at a slant along the street keeps its panes, curtains and sky band instead of turning into a
			// pale average; spec A.5 asks smoothstep(0.6, 1.0, fwidth), which faded every oblique window)
			vec2 fw = abs(dpx) + abs(dpy);
			float fade = max(smoothstep(0.6, 1.0, sqrt(fw.x * fw.y)), smoothstep(1.6, 2.4, max(fw.x, fw.y)));
			// Glass, the most contrasty of the painted parts, goes by the texel's NARROW side instead: from 2.4 to 1.6
			// screen pixels wide it turns into its plain version (k.plain: rows only), and below ~1.2 px into its mean.
			// Its hard one-texel diagonals and columns stepped from pixel to pixel on a bay's side facets as the view
			// moved (drift movie, review 29 Nov 2026: 12.5% of the left-bays crop flickered).
			bool glass = pid == 3 || pid == 26 || pid == 27 || pid >= 38;
			float simp = 0.0;
			if (glass) {
				float wn = max(fw.x, fw.y);
				simp = smoothstep(0.42, 0.62, wn);
				fade = max(fade, smoothstep(0.8, 1.1, wn));
			}
			vec3 pc = vec3(0.0);           // lit like any surface (ALBEDO)
			vec3 pe = vec3(0.0);           // by day the glass's sky reflection, drawn unlit (EMISSION; px_tap)
			vec3 pg = vec3(0.0);           // a lit room at night (EMISSION)
			if (PX_DEBUG == 3) {
				px_tap(k, ivec2(floor(pp)), lit, 1.0, pc, pe, pg);
				fade = 0.0;
			} else if (fade < 1.0) {
				for (int pl = 0; pl < 2; pl++) {
					float wp = pl == 0 ? 1.0 - simp : simp;
					if (wp > 0.0) {
						k.plain = pl == 1;
						for (int j = 0; j < 2; j++) {
							for (int i = 0; i < 2; i++) {
								float wt = (i == 0 ? 1.0 - aw.x : aw.x) * (j == 0 ? 1.0 - aw.y : aw.y) * wp;
								if (wt > 0.0) {
									px_tap(k, t00 + ivec2(i, j), lit, wt, pc, pe, pg);
								}
							}
						}
					}
				}
			}
			if (fade > 0.0) {
				vec3 mc = vec3(0.0);
				vec3 me = vec3(0.0);
				vec3 mg = vec3(0.0);
				k.plain = true;
				for (int j = 0; j < 2; j++) {
					for (int i = 0; i < 2; i++) {
						// (between the nets, at most 55% up, and the sky band, from 72%, clear of the curtains: from
						// afar a window reads as its dark glass, as in the references)
						ivec2 tm = ivec2(vec2(k.n) * vec2(0.35 + 0.3 * float(i), 0.5 + 0.12 * float(j)));
						px_tap(k, tm, lit, 0.25, mc, me, mg);
					}
				}
				pc = mix(pc, mc, fade);
				pe = mix(pe, me, fade);
				pg = mix(pg, mg, fade);
			}
			c = pc;
			glass_glow = pg + pe * GLASS_SKY_GAIN * GLASS_COOL;
			if (glass) {
				rough = 0.6;           // glass: a soft sheen over the painted reflections (spec A.6)
				spec = 0.15;
			}
		}
		// The light per texel: shadows, lamps and fog worked out at the middle of the texel this fragment was drawn
		// from, so every near texel is one flat colour, a shadow's soft edge included (criterion 3); the shadow looked up
		// a little off the face (px_shadow_lift), so a wall the sun grazes doesn't shadow itself in stripes.
		LIGHT_VERTEX = VERTEX + px_light_offset(lp, ldx, ldy, dvx, dvy) + px_shadow_lift(NORMAL, VERTEX);
	}
	if (px_done) {
		// (drawn above)
	} else if (p == 0) {                            // wall
		c = weather(wall_tex(pk, wall_i, m) * bright, v_world, v_local.y);
	} else if (p == 1) {                            // roof
		c = roof_tex(pk, roof_i, m) * mix(1.0, bright, 0.6);
		// Weathered tiles: some darker / paler, moss and lichen low on the slope and on north faces.
		vec2 tl = floor(vec2(m.x / 0.27, m.y / 0.19));
		c *= 0.9 + 0.2 * hash12(tl + v_inst.gb * 50.0);
		// (world_origin: journeys - the moss and lichen noise with the origin's share)
		float mz = vnoise_k(wo_f(v_world.xz, 0.6), wo_kf(0.6)) * 0.65 + vnoise_k(wo_f(v_world.xz, 2.7), wo_kf(2.7)) * 0.35;
		vec3 rn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		float north = clamp(-rn.z * 1.5 + 0.2, 0.0, 1.0);
		float moss = smoothstep(0.55, 0.8, mz) * mix(0.35, 0.9, north) * (1.0 - smoothstep(0.0, 4.0, m.y) * 0.5);
		c = mix(c, vec3(0.20, 0.22, 0.10) * (0.8 + 0.4 * vnoise_k(wo_f(v_world.xz, 9.0), wo_kf(9.0))), moss * 0.6);
		float lich = smoothstep(0.86, 0.95, vnoise_k(wo_f(v_world.xz, 6.0) + 3.1, wo_kf(6.0)));
		c = mix(c, c * vec3(1.25, 1.22, 1.05), lich * 0.5);   // faint pale lichen crusts
		rough = 0.8;
	} else if (p == 2) {                            // window frames, sills, fascias: white uPVC / paint
		c = vec3(0.86, 0.86, 0.83);
		rough = 0.55;
	} else if (p == 3) {                            // glass (owner, 15 Nov 2026: "look more like glass")
		// A real room behind the pane (interior mapping; owner, 17 Nov 2026: "houses more realistic"):
		// the view ray is followed into a box room behind the wall (3.2 m wide, a storey high, 3.6 m
		// deep) and coloured by what it meets: painted back and side walls, carpet or boards, a white
		// ceiling, a sofa / sideboard and a picture on the back wall; curtains drawn to the sides and
		// nets in some windows in front. The frame along the face comes from screen derivatives (the
		// meshes carry no tangents).
		vec3 vdir = normalize(v_world - CAMERA_POSITION_WORLD);
		vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		if (dot(wn, vdir) > 0.0) {
			wn = -wn;
		}
		vec3 dpx = dFdx(v_world);
		vec3 dpy = dFdy(v_world);
		vec2 dmx = dFdx(m);
		vec2 dmy = dFdy(m);
		float det = dmx.x * dmy.y - dmx.y * dmy.x;
		vec3 T = (dpx * dmy.y - dpy * dmx.y) * sign(det);
		T = normalize(T - wn * dot(T, wn) + vec3(1e-6));
		vec3 B = normalize(cross(wn, T));
		if (B.y < 0.0) {
			B = -B;
		}
		vec3 rl = vec3(dot(vdir, T), dot(vdir, B), max(dot(vdir, -wn), 0.05));
		const float RW = 3.2;
		const float RH = 2.7;
		const float RD = 3.6;
		vec2 cell0 = vec2(floor(m.x / RW) * RW, floor(m.y / RH) * RH);
		vec2 rid = cell0 + house_cell(v_origin).xz * 0.37;       // (world_origin: journeys - per house)
		float h1 = hash12(rid + 3.7);
		float h2 = hash12(rid + 11.3);
		float h3 = hash12(rid + 27.1);
		float tx = abs(((rl.x > 0.0 ? cell0.x + RW : cell0.x) - m.x) / (abs(rl.x) < 1e-4 ? 1e-4 : rl.x));
		float ty = abs(((rl.y > 0.0 ? cell0.y + RH : cell0.y) - m.y) / (abs(rl.y) < 1e-4 ? 1e-4 : rl.y));
		float tz = RD / rl.z;
		float t = min(tx, min(ty, tz));
		vec3 hp = vec3(m, 0.0) + rl * t;          // u, v, depth
		vec3 paint = h1 < 0.3 ? vec3(0.78, 0.72, 0.60) : h1 < 0.5 ? vec3(0.80, 0.80, 0.78)
			: h1 < 0.65 ? vec3(0.58, 0.64, 0.55) : h1 < 0.8 ? vec3(0.62, 0.66, 0.72) : vec3(0.74, 0.58, 0.52);
		vec3 floorc = h2 < 0.5 ? vec3(0.38, 0.26, 0.16) : h2 < 0.75 ? vec3(0.42, 0.40, 0.38) : vec3(0.30, 0.20, 0.22);
		vec3 roomc;
		float fyr = hp.y - cell0.y;
		if (t == tz) {
			roomc = paint * 0.85;
			float fu = fract((hp.x - cell0.x) / RW);
			if (fyr < 0.85 && abs(fu - (0.3 + 0.4 * h3)) < 0.28) {
				roomc = mix(vec3(0.20, 0.17, 0.15), vec3(0.25, 0.22, 0.30), h3);
			}
			if (fyr > 1.4 && fyr < 1.9 && abs(fu - 0.5) < 0.1) {
				roomc = vec3(0.30, 0.34, 0.36);
			}
		} else if (t == tx) {
			roomc = paint * 0.7;
		} else if (rl.y < 0.0) {
			roomc = floorc;
		} else {
			roomc = vec3(0.86, 0.86, 0.84);
		}
		// Daylight falls off into the room; a lit room at night is warm, brightest near its lamp.
		float depthk = clamp(hp.z / RD, 0.0, 1.0);
		vec3 inside = roomc * 0.16 * (1.0 - 0.55 * depthk);
		float lit = step(h3, 0.6) * night;
		// one lamp in the middle of the ceiling: bright under it, falling off to the walls; side walls
		// and the floor take less of it; a few rooms only have the telly on (dim, blue).
		float ld = length(vec3(hp.x - cell0.x - RW * 0.5, (hp.y - cell0.y - RH) * 1.3, hp.z - RD * 0.5));
		float fall = 0.18 + 0.82 / (1.0 + ld * ld * 0.55);
		float face = t == tz ? 1.0 : t == tx ? 0.6 : rl.y < 0.0 ? 0.5 : 0.85;
		vec3 lampc = h2 > 0.85 ? vec3(0.35, 0.45, 0.8) * 0.4 : vec3(1.0, 0.70, 0.40);
		lit_room = roomc * lampc * fall * face * 0.55 * lit;
		// curtains and nets, in front of the room
		float fx = fract(m.x / 1.1);
		float fy = fract(m.y / 1.5);
		vec2 wc = floor(vec2(m.x / 1.1, m.y / 1.5));
		float c1 = hash12(wc + v_inst.gb * 37.0);
		float c2 = fract(c1 * 91.7 + 0.31);
		vec3 cur = c1 < 0.25 ? vec3(0.42, 0.34, 0.24) : c1 < 0.5 ? vec3(0.36, 0.10, 0.09)
			: c1 < 0.75 ? vec3(0.16, 0.20, 0.32) : vec3(0.55, 0.52, 0.45);
		float drape = clamp(smoothstep(0.22, 0.10, fx) + smoothstep(0.78, 0.90, fx), 0.0, 1.0) * step(0.18, c2);
		float folds = 0.75 + 0.25 * sin(m.x * 38.0);
		inside = mix(inside, cur * 0.3 * folds, drape);
		lit_room = mix(lit_room, cur * folds * vec3(1.0, 0.75, 0.5) * 0.28 * lit, drape);
		float nets = c2 > 0.55 ? smoothstep(0.58, 0.55, fy) * 0.75 : 0.0;
		inside = mix(inside, vec3(0.28, 0.28, 0.27), nets);
		lit_room = mix(lit_room, vec3(0.9, 0.75, 0.55) * 0.22 * lit, nets);
		// ... and in front, the pane's reflection by the viewing angle (Fresnel), dark at night.
		vec3 r = reflect(vdir, wn);
		vec3 skyc = mix(vec3(0.60, 0.66, 0.70), vec3(0.28, 0.42, 0.62), clamp(r.y * 1.6, 0.0, 1.0));
		vec3 env = r.y >= 0.0 ? skyc : mix(vec3(0.16, 0.16, 0.14), skyc * 0.7, smoothstep(-0.18, 0.0, r.y));
		env *= mix(1.0, 0.04, night);
		float fres = 0.04 + 0.96 * pow(1.0 - abs(dot(vdir, wn)), 5.0);
		float sw = fract(dot(world_origin, vec2(0.21, 0.13)));      // (world_origin: journeys - its share, whole repeats dropped)
		float streak = smoothstep(0.42, 0.5, fract(dot(v_world.xz, vec2(0.21, 0.13)) + sw + r.x * 0.6))
			* (1.0 - smoothstep(0.5, 0.62, fract(dot(v_world.xz, vec2(0.21, 0.13)) + sw + r.x * 0.6)));
		c = mix(inside, env, clamp(fres + 0.06, 0.0, 1.0)) + vec3(0.04) * streak * (1.0 - night);
		glass_glow = env * fres * 0.2 + lit_room * (1.0 - fres);
		rough = 0.04;
		spec = 0.6;
	} else if (p == 4) {                            // front door
		c = DOOR_COLOURS[int(clamp(door_i, 0.0, 7.0))];
		rough = 0.45;
	} else if (p == 5) {                            // gutters, downpipes, felt
		c = vec3(0.09, 0.09, 0.10);
		rough = 0.6;
	} else if (p == 6) {                            // chimney stacks: the house's brick, or red brick on render
		float acc = (wall_i <= 2.0 || wall_i == 6.0) ? wall_i : 0.0;
		c = wall_tex(pk, acc, m) * bright;
	} else if (p == 7) {                            // chimney pots
		c = vec3(0.58, 0.30, 0.19);
		rough = 0.8;
	} else if (p == 8) {                            // garage door: white, or the door colour
		c = mod(door_i, 2.0) < 0.5 ? vec3(0.82, 0.82, 0.80) : DOOR_COLOURS[int(clamp(door_i, 0.0, 7.0))];
		rough = 0.5;
	} else if (p == 9) {                            // secondary finish: render or tile hanging
		c = weather((sec_i >= 8.0 ? roof_tex(pk, sec_i - 8.0, m) : wall_tex(pk, sec_i, m)) * bright, v_world, v_local.y);
	} else if (p == 10) {                           // steps, porch floors
		c = vec3(0.56, 0.55, 0.52);
		rough = 0.95;
	} else if (p == 11) {                           // plinth: engineering brick, or a dark render band
		bool render = wall_i == 3.0 || wall_i == 4.0 || wall_i == 5.0 || wall_i == 7.0;
		c = weather(render ? wall_tex(pk, 7.0, m) * 0.62 : wall_tex(pk, wall_i, m) * vec3(0.58, 0.55, 0.56), v_world, v_local.y);
	} else if (p == 12) {                           // stone dressings: heads, sills, quoins, string courses
		vec3 st = wall_tex(pk, 6.0, m * 0.7);
		float lum = dot(st, vec3(0.3, 0.55, 0.15));
		c = clamp(mix(vec3(lum), st, 0.35) * vec3(1.42, 1.38, 1.3), 0.0, 1.0) * mix(1.0, bright, 0.5);
		rough = 0.85;
	}
	if (pixel_ppm > 0.0 && !px_done) {
		if (p == 1) {
			c = roof_tex(pk, roof_i, m) * mix(1.0, bright, 0.6);
		}
		if (p == 3) {
			// a painted window: dark glass with two diagonal streaks of sky; at night most are lamp-lit
			float d = mod(pcell.x + pcell.y, 26.0);
			float streak = (d < 2.0 || (d > 4.5 && d < 5.5)) ? 1.0 : 0.0;
			float on = step(px_hash(floor(m / vec2(1.1, 1.5)) + v_inst.gb * 50.0), 0.6) * night;
			c = mix(vec3(0.035, 0.055, 0.10), vec3(0.30, 0.42, 0.55), streak * 0.55 * pk * (1.0 - night));
			c = mix(c, vec3(0.9, 0.62, 0.3), on);
			glass_glow = vec3(1.0, 0.72, 0.36) * on * 1.6;
			rough = 0.2;
			spec = 0.5;
		}
		if (p == 0 || p == 6 || p == 9 || p == 11) {
			c *= mix(0.84, 1.07, smoothstep(0.0, 6.0, v_local.y));    // painted shading: darker to the foot
		}
		// masonry and roofs: fewer steps with a clear dither between them; doors, frames, glass stay clean
		bool masonry = p == 0 || p == 1 || p == 6 || p == 9 || p == 11;
		if (photo && (p == 0 || p == 1 || p == 6 || p == 9)) {
			// the photo's own bumps, per texel: brick faces, mortar joints, tile laps catch the light
			vec3 nm;
			if (p == 1) {
				nm = roof_nrm(pk, roof_i, m);
			} else if (p == 9) {
				nm = sec_i >= 8.0 ? roof_nrm(pk, sec_i - 8.0, m) : wall_nrm(pk, sec_i, m);
			} else if (p == 6) {
				nm = wall_nrm(pk, (wall_i <= 2.0 || wall_i == 6.0) ? wall_i : 0.0, m);
			} else {
				nm = wall_nrm(pk, wall_i, m);
			}
			vec3 dp1 = dFdx(VERTEX);
			vec3 dp2 = dFdy(VERTEX);
			vec2 du1 = dFdx(m0);
			vec2 du2 = dFdy(m0);
			vec3 nn = normalize(NORMAL);
			vec3 dp2p = cross(dp2, nn);
			vec3 dp1p = cross(nn, dp1);
			vec3 tt = dp2p * du1.x + dp1p * du2.x;
			vec3 bb = dp2p * du1.y + dp1p * du2.y;
			float inv = inversesqrt(max(max(dot(tt, tt), dot(bb, bb)), 1e-12));
			NORMAL = normalize(tt * inv * nm.x + bb * inv * nm.y + nn * max(nm.z, 0.2));
		}
		c = px_quant_d(c, pcell, pk, masonry ? 18.0 : 12.0, 0.08);
	}
	// Winter snow on kit house roofs, porches, sills, chimney caps (never on glass)
	float h_wk = winter_snow_factor(season);
	if (h_wk > 0.001 && p != 3) {
		vec3 h_wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		float min_up = (p == 1) ? 0.30 : 0.55;
		float h_sn = ws_top_mask(v_world, h_wn.y, min_up, min_up + 0.28, season) * (p == 1 ? 0.94 : 0.88);
		if (h_sn > 0.001) {
			c = mix(c, ws_snow_color(v_world, max(h_wn.y, 0.5)), h_sn);
			rough = mix(rough, 0.72, h_sn);
			spec = mix(spec, 0.32, h_sn);
		}
	}
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = spec;
	v_spec = spec;
	EMISSION = reveal_color.rgb * rv_m.y * 1.3 + glass_glow;
}

// The light, written out (with a light() function Godot's own diffuse / specular are replaced, so render_mode's
// diffuse_lambert above only documents it): Lambert diffuse (spec D7: the painted ramps do the shading) and Godot's
// Schlick-GGX specular from the material's SPECULAR / ROUGHNESS, as before - plus two things Godot can't do:
// - the sun's shadow in three flat steps (px_shadow_step, pixel.gdshaderinc): Godot's soft shadow jitters from screen
//   pixel to screen pixel, which made a wall in a soft shadow a per-pixel checker (house shader track, 29 Nov 2026);
// - steer the colour of the SHADE. On the side away from the sun the only light is the sky's and the bounce off the
//   ground, and white trim, canopy sides and white render read a green / teal grey there (measured 72, 78, 71 on a
//   canopy bracket beside warm white 221, 195, 162 in the sun; owner's HD-2D review, 29 Nov 2026). Octopath's shadows
//   are cool, like the palettes' own shadow tones (hue turned towards 265 deg): where a colour gets no sun, a little
//   red and blue are added and a little green taken away, in proportion to the sun's strength (so dusk, overcast and
//   the moon at night scale it with them). The first tint was twice this and shaded whites went periwinkle (saturation
//   0.22 on a porch canopy, review 29 Nov 2026: aim 0.10-0.12); saturated finishes (brick, tiles, honey stone) now get
//   SHADE_TINT_SAT of it, a small cool shift against the olive the grass-green bounce gives their shade.
// Keep both constants equal to props.gdshader's.
const vec3 SHADE_TINT = vec3(0.004, -0.008, 0.024);    // per unit of sunlight: + red, - green, + blue
const float SHADE_TINT_SAT = 0.4;

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float att = (LIGHT_IS_DIRECTIONAL && px_art) ? px_shadow_step(ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += ndl * att * LIGHT_COLOR / PI;
	if (v_spec > 0.0 && ndl > 0.0) {
		vec3 hv = normalize(VIEW + LIGHT);
		float ndh = clamp(dot(NORMAL, hv), 0.0, 1.0);
		float ndv = clamp(dot(NORMAL, VIEW), 1e-3, 1.0);
		float a = max(ROUGHNESS * ROUGHNESS, 1e-3);
		float a2 = a * a;
		float dd = ndh * ndh * (a2 - 1.0) + 1.0;
		float dist = a2 / (PI * dd * dd);
		float vis = 0.5 / mix(2.0 * ndl * ndv, ndl + ndv, a);
		float f0 = 0.16 * v_spec * v_spec;                 // (as Godot: dielectric f0, f90 from it)
		float fr = f0 + (clamp(f0 * 16.5, 0.0, 1.0) - f0) * pow(1.0 - clamp(dot(LIGHT, hv), 0.0, 1.0), 5.0);
		SPECULAR_LIGHT += ndl * dist * vis * fr * att * LIGHT_COLOR * SPECULAR_AMOUNT;
	}
	if (LIGHT_IS_DIRECTIONAL && px_art) {
		float sun = dot(LIGHT_COLOR, vec3(0.2126, 0.7152, 0.0722)) / PI;
		float shade = 1.0 - clamp(ndl * att * 3.0, 0.0, 1.0);
		float mx = max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b));
		float sat = (mx - min(ALBEDO.r, min(ALBEDO.g, ALBEDO.b))) / max(mx, 1e-3);
		// (whites, greys, cream stone and render: colours under ~0.3 saturation; brick and tiles are 0.6-0.75)
		float neutral = 1.0 - smoothstep(0.25, 0.45, sat);
		DIFFUSE_LIGHT += SHADE_TINT * sun * shade * mix(SHADE_TINT_SAT, 1.0, neutral) * smoothstep(0.06, 0.25, mx);
	}
}

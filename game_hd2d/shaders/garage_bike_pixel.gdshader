shader_type canvas_item;

// HD-2D pixel-art silhouette ink outline + subtle cel quantization for the live 3D modeled bike
// rendered inside GaragePixelArt so it blends seamlessly with the Pose 1 pixel-art cyclist.
uniform vec4 outline_color : source_color = vec4(0.08, 0.10, 0.17, 1.0);
uniform float cel_steps = 9.0;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 px = TEXTURE_PIXEL_SIZE;

	if (c.a > 0.35) {
		// Crisp cel-shaded luminance quantization keeping deep charcoal tyres rich and paints vibrant
		float lum = max(dot(c.rgb, vec3(0.299, 0.587, 0.114)), 0.001);
		float boosted = clamp(pow(lum, 0.96) * 1.04, 0.03, 1.0);
		float q = floor(boosted * cel_steps + 0.5) / cel_steps;
		vec3 rgb = c.rgb * (q / lum);
		COLOR = vec4(clamp(rgb, 0.0, 1.0), 1.0);
	} else {
		// 4-neighbor crisp 1-pixel ink outline around the modeled bike
		float a_max = max(
			max(texture(TEXTURE, UV + vec2(px.x, 0.0)).a, texture(TEXTURE, UV - vec2(px.x, 0.0)).a),
			max(texture(TEXTURE, UV + vec2(0.0, px.y)).a, texture(TEXTURE, UV - vec2(0.0, px.y)).a)
		);
		if (a_max > 0.35) {
			COLOR = outline_color;
		} else {
			discard;
		}
	}
}

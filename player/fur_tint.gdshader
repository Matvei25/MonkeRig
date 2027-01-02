shader_type spatial;
// Fur tint: multiplies the baked albedo by `tint` on fur texels only.
// skin_mask (monke_skin_mask.png, same UV layout as the atlas): white = face and belly, keep natural colours.
// infected = 1: the whole monke is repainted with `lava_tex` (infection game mode).
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap;
uniform sampler2D skin_mask : filter_nearest_mipmap;
uniform sampler2D lava_tex : source_color, filter_nearest_mipmap;
uniform vec4 tint : source_color = vec4(1.0);
uniform float infected = 0.0;

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	float m = texture(skin_mask, UV).r;
	vec3 base = c * mix(tint.rgb, vec3(1.0), m);
	vec3 lav = texture(lava_tex, UV * 2.0).rgb;
	ALBEDO = mix(base, lav, clamp(infected, 0.0, 1.0));
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}

shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_enable;
uniform float texture_scale = 0.0390625;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.95;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Shared world coordinates keep the 20 texels/m grid fixed as tiles recycle.
	ALBEDO = texture(albedo_tex, world_pos.xz * texture_scale).rgb;
	ROUGHNESS = roughness_val;
}

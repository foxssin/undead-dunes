shader_type canvas_item;

uniform float cutoff : hint_range(0.0, 1.0) = 0.35;
void fragment() {
	if (COLOR.a < cutoff) {
		discard;
	}
}

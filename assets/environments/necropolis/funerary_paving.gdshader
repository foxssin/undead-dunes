shader_type spatial;
render_mode diffuse_lambert;
varying vec2 world_xz;
uniform vec3 grout : source_color = vec3(0.134, 0.133, 0.194);
uniform vec3 stone : source_color = vec3(0.303, 0.298, 0.370);
uniform vec3 tarnish : source_color = vec3(0.227, 0.340, 0.350);
uniform vec3 brass : source_color = vec3(0.661, 0.484, 0.297);

float fleck(vec2 cell) {
    vec3 p = fract(vec3(cell.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

void vertex() {
    world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

// Each row encodes the right half of the winged scarab in the southern court.
const int court_stamp[15] = int[15](3, 4, 7864324, 2588675, 1603600, 493351, 817352, 247631, 211025, 59281, 40521, 28997, 3635, 264, 516);

void fragment() {
    vec2 p = (floor(world_xz * 20.0) + 0.5) / 20.0;
    vec2 q = p / vec2(2.0, 1.25);
    q.x += 0.5 * mod(floor(q.y), 2.0);
    float tile = fleck(floor(q));
    float pixel = fleck(p * 20.0);
    float dust = fleck(floor(p * 2.0)) * 0.45 + fleck(floor(p * 0.6)) * 0.55;
    vec2 edge = min(fract(q), 1.0-fract(q)) * vec2(2.0,1.25);
    float bevel = min(edge.x,edge.y);
    vec3 base = mix(stone, tarnish, smoothstep(0.54,0.96,dust)*0.63);
    base *= 0.77 + tile*0.32 + floor(pixel*4.0)*0.027;
    if (bevel < 0.06 + step(0.92,pixel)*0.11) {
        base = mix(grout,base,0.24);
    } else if (bevel < 0.13 && fract(q.y)<0.5) {
        base *= 1.16;
    }
    // Processional roads frame the two burial islands.
    float road = min(abs(p.x), min(abs(abs(p.x)-29.0),abs(abs(p.y)-20.0)));
    if (road < 4.0) { base *= 1.13; }
    float inlay = min(abs(road-4.1),abs(road-4.42));
    vec2 center = p - vec2(0.0,-20.0);
    float radius = length(center);
    float angle = atan(center.y,center.x);
    float star = max(max(abs(center.x),abs(center.y)),(abs(center.x)+abs(center.y))*0.707107);
    float ring = min(abs(radius-9.75),abs(radius-10.3));
    float rays = abs(star - (4.4+1.6*cos(8.0*angle)));
    bool pattern = radius < 10.65 ? (ring < 0.09 || rays < 0.10 || abs(radius-2.7)<0.09 ||
        (radius>8.85 && radius<9.5 && abs(sin(16.0*angle))<0.14)) : inlay<0.075;
    if (pattern && pixel > 0.08 && bevel > 0.045) {
        base = mix(base, brass,0.72);
    }
    // A six-metre inlay, snapped to pairs of paving pixels.
    ivec2 stamp = ivec2(floor(vec2(abs(p.x), p.y - 16.7) * 6.0));
    if (stamp.x < 23 && stamp.y >= 0 && stamp.y < 15) {
        if ((court_stamp[stamp.y] & (1 << stamp.x)) != 0 && pixel > 0.045) {
            base = mix(base, brass, bevel < 0.05 ? 0.25 : 0.60);
        }
    }
    ALBEDO = base;
    ROUGHNESS = 0.92;
}

#include <metal_stdlib>
using namespace metal;

constant bool mosaicGlint [[function_constant(0)]];
constant bool mosaicBevel [[function_constant(1)]];

struct MosaicUniforms {
    float2 resolution;
    float time;
    float blend;
    float dim;
    float headroom;
    float pulse;
    float bass;
    float treble;
    float age;
    float tile;
    float still;
};

struct MosaicVertex {
    float4 position [[position]];
    float2 uv;
};

vertex MosaicVertex mosaicVertex(uint vertexID [[vertex_id]]) {
    float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
    MosaicVertex out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(corner.x, 1.0 - corner.y);
    return out;
}

static float2 hash2(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.xx + q.yz) * q.zy);
}

static float grain(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

struct Tile {
    float2 seed;
    float2 id;
    float inner;
    float edge;
};

static Tile nearestTile(float2 cell) {
    float2 base = floor(cell);
    Tile tile;
    float first = 1e9;
    float second = 1e9;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 id = base + float2(x, y);
            float2 seed = id + 0.5 + (hash2(id) - 0.5) * 0.72;
            float2 offset = cell - seed;
            float distance = dot(offset, offset);
            if (distance < first) {
                second = first;
                first = distance;
                tile.seed = seed;
                tile.id = id;
            } else if (distance < second) {
                second = distance;
            }
        }
    }
    float2 toSeed = cell - tile.seed;
    tile.inner = length(toSeed);
    tile.edge = 0.5 * (sqrt(second) - sqrt(first));
    return tile;
}

static float3 coverColor(texture2d<float> art, sampler s, float2 uv, float footprint) {
    float r = footprint * 0.3;
    float3 sum = art.sample(s, uv).rgb * 0.4;
    sum += art.sample(s, uv + float2(r, 0)).rgb * 0.15;
    sum += art.sample(s, uv - float2(r, 0)).rgb * 0.15;
    sum += art.sample(s, uv + float2(0, r)).rgb * 0.15;
    sum += art.sample(s, uv - float2(0, r)).rgb * 0.15;
    return sum;
}

fragment float4 mosaicFragment(MosaicVertex in [[stage_in]],
                               constant MosaicUniforms &uniforms [[buffer(0)]],
                               texture2d<float> current [[texture(0)]],
                               texture2d<float> previous [[texture(1)]],
                               sampler artSampler [[sampler(0)]]) {
    float2 size = uniforms.resolution;
    float2 pixel = in.uv * size;
    float2 center = size * 0.5;
    float tile = max(uniforms.tile, 4.0);
    float2 cell = (pixel - center) / tile;

    Tile found = nearestTile(cell);
    float2 seedPixel = center + found.seed * tile;
    float2 seedUV = seedPixel / size;
    float aspect = size.x / max(size.y, 1.0);
    float2 coverScale = float2(1.0, 1.0 / aspect);
    if (aspect < 1.0) coverScale = float2(aspect, 1.0);
    float2 coverUV = 0.5 + (seedUV - 0.5) * coverScale;
    float footprint = tile / max(size.x, size.y);

    float2 fromCenter = (seedPixel - center) / max(size.x, size.y);
    float reach = length(fromCenter);
    float2 random = hash2(found.id + 17.0);
    float delay = saturate(reach * 0.9) * 0.45 + random.x * 0.15;
    float flip = uniforms.still > 0.5 ? 0.0 : saturate((uniforms.blend - delay) / 0.4);
    float turn = abs(cos(flip * M_PI_F));
    float3 before = coverColor(previous, artSampler, coverUV, footprint);
    float3 after = coverColor(current, artSampler, coverUV, footprint);
    float3 color = uniforms.still > 0.5 ? mix(before, after, smoothstep(0.0, 1.0, uniforms.blend)) : (flip < 0.5 ? before : after);

    float luminance = dot(color, float3(0.2126, 0.7152, 0.0722));
    color = max(mix(float3(luminance), color, 1.3), 0.0);
    float toned = 0.022 + 0.17 * pow(luminance, 0.85);
    color *= toned / max(luminance, 0.004);

    float ring = 0.0;
    if (uniforms.age < 3.0) {
        float radius = uniforms.age * 0.95;
        float band = (reach - radius) / 0.12;
        ring = exp(-band * band) * uniforms.pulse * exp(-uniforms.age * 1.2);
    }
    float lift = saturate(ring * 1.6 + uniforms.pulse * 0.12);
    color *= 1.0 + 0.9 * lift;
    color += lift * 0.025;

    float2 local = cell - found.seed;
    float width = mix(0.085, 0.045, saturate(uniforms.bass));
    float squeeze = mix(1.0, turn, step(0.001, flip) * step(flip, 0.999));
    float visible = abs(local.x) < 0.75 * squeeze ? 1.0 : 0.0;
    float soft = max(fwidth(found.edge), 0.5 / tile);
    float body = smoothstep(width - soft, width + soft, found.edge) * mix(visible, 1.0, step(0.999, squeeze));
    color *= mix(0.55, 1.0, turn);

    if (mosaicBevel) {
        float rim = smoothstep(width, width + 0.16, found.edge);
        color *= mix(0.74, 1.0, rim);
    }

    if (mosaicGlint) {
        float2 tilt = (hash2(found.id + 3.1) - 0.5) * 0.9;
        float3 normal = normalize(float3(tilt, 1.0));
        float t = uniforms.time;
        float3 light = normalize(float3(cos(t * 0.13) * 0.8 + fromCenter.x * -0.6, sin(t * 0.09) * 0.7 + fromCenter.y * -0.6, 1.2));
        float3 reflected = reflect(-light, normal);
        float shine = pow(saturate(reflected.z), mix(70.0, 30.0, saturate(uniforms.treble)));
        float gold = smoothstep(0.35, 0.8, luminance);
        float strength = (0.07 + 0.22 * gold + 0.5 * lift) * mix(1.0, 3.0, saturate(uniforms.headroom - 1.0));
        color += shine * strength * mix(float3(1.0, 0.92, 0.78), color * 4.0, 0.35);
    }

    float3 grout = color * 0.2 + float3(0.008, 0.007, 0.006);
    color = mix(grout, color, body);

    float vignette = smoothstep(1.15, 0.3, length((in.uv - 0.5) * float2(aspect, 1.0)));
    color *= mix(0.62, 1.0, vignette) * uniforms.dim;

    color += (grain(in.position.xy) - 0.5) * (1.5 / 255.0);
    return float4(clamp(color, 0.0, uniforms.headroom), 1.0);
}

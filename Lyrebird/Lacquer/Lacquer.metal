#include <metal_stdlib>
using namespace metal;

struct LacquerUniforms {
    float2 resolution;
    float time;
    float blend;
    float dim;
    float pad0;
    float pad1;
    float pad2;
};

struct LacquerVertex {
    float4 position [[position]];
    float2 uv;
};

vertex LacquerVertex lacquerVertex(uint vertexID [[vertex_id]]) {
    float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
    LacquerVertex out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(corner.x, 1.0 - corner.y);
    return out;
}

static float2 drift(float2 p, float t) {
    for (int i = 0; i < 4; i++) {
        float f = float(i);
        float2 swirl = sin(p.yx * (1.35 + 0.55 * f) + t * (0.13 + 0.05 * f) + float2(1.7 * f, 2.9 * f + 0.6));
        p += swirl * (0.42 / (1.0 + f));
    }
    return p;
}

static float grain(float2 p) {
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

static float3 pool(texture2d<float> art, sampler s, float2 uv) {
    const float r = 0.045;
    float3 sum = art.sample(s, uv).rgb * 0.28;
    sum += art.sample(s, uv + float2(r, 0.0)).rgb * 0.12;
    sum += art.sample(s, uv - float2(r, 0.0)).rgb * 0.12;
    sum += art.sample(s, uv + float2(0.0, r)).rgb * 0.12;
    sum += art.sample(s, uv - float2(0.0, r)).rgb * 0.12;
    sum += art.sample(s, uv + float2(r, r) * 0.7).rgb * 0.06;
    sum += art.sample(s, uv - float2(r, r) * 0.7).rgb * 0.06;
    sum += art.sample(s, uv + float2(r, -r) * 0.7).rgb * 0.06;
    sum += art.sample(s, uv - float2(r, -r) * 0.7).rgb * 0.06;
    return sum;
}

fragment float4 lacquerFragment(LacquerVertex in [[stage_in]],
                                constant LacquerUniforms &uniforms [[buffer(0)]],
                                texture2d<float> current [[texture(0)]],
                                texture2d<float> previous [[texture(1)]],
                                sampler artSampler [[sampler(0)]]) {
    float aspect = uniforms.resolution.x / max(uniforms.resolution.y, 1.0);
    float2 centered = (in.uv - 0.5) * float2(aspect, 1.0);

    float2 flowed = drift(centered * 1.15, uniforms.time);
    float2 lookup = 0.5 + flowed * 0.33;

    float3 now = pool(current, artSampler, lookup);
    float3 before = pool(previous, artSampler, lookup);
    float3 color = mix(before, now, smoothstep(0.0, 1.0, uniforms.blend));

    float luminance = dot(color, float3(0.2126, 0.7152, 0.0722));
    color = mix(float3(luminance), color, 1.18);

    float2 ridge = drift(centered * 2.3 + 4.0, uniforms.time * 1.4);
    float sheen = pow(saturate(0.5 + 0.5 * sin(ridge.x * 2.2 + ridge.y * 1.4)), 9.0);
    color += sheen * 0.05 * (0.4 + luminance);

    float vignette = smoothstep(1.05, 0.25, length(centered));
    color *= mix(0.55, 1.0, vignette) * uniforms.dim;

    color += (grain(in.position.xy) - 0.5) * (1.5 / 255.0);
    return float4(saturate(color), 1.0);
}

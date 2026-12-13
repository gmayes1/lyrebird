import AppKit
import CoreImage

let source = """
#include <CoreImage/CoreImage.h>
using namespace metal;

float2 hash2(float2 p) {
    p = float2(dot(p, float2(127.1, 311.7)), dot(p, float2(269.5, 183.3)));
    return fract(sin(p) * 43758.5453);
}

float ellipse(float2 p, float2 c, float2 r) {
    return length((p - c) / r) - 1.0;
}

float segment(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    return length(pa - ba * h);
}

float2 cubic(float2 a, float2 b, float2 c, float2 d, float t) {
    float u = 1.0 - t;
    return u * u * u * a + 3.0 * u * u * t * b + 3.0 * u * t * t * c + t * t * t * d;
}

struct Voronoi { float2 seed; float edge; };

Voronoi voronoi(float2 p, float tile) {
    float2 cell = floor(p / tile);
    float2 s1 = float2(0), s2 = float2(0);
    float d1 = 1e9, d2 = 1e9;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 n = cell + float2(i, j);
            float2 s = (n + 0.15 + 0.7 * hash2(n)) * tile;
            float d = length(p - s);
            if (d < d1) { d2 = d1; s2 = s1; d1 = d; s1 = s; }
            else if (d < d2) { d2 = d; s2 = s; }
        }
    }
    Voronoi v;
    v.seed = s1;
    v.edge = dot(p - (s1 + s2) * 0.5, normalize(s1 - s2));
    return v;
}

float4 bird(float2 p) {
    float2 q = float2(512.0 - abs(p.x - 512.0), p.y);
    float4 c = float4(0);
    float2 hip = float2(479, 770), knee = float2(466, 882);
    float leg = min(segment(q, hip, knee), min(segment(q, knee, float2(432, 897)), min(segment(q, knee, float2(468, 906)), segment(q, knee, float2(496, 895)))));
    if (leg < 6.5) { c = float4(0.27, 0.27, 0.29, 1); }
    if (ellipse(p, float2(512, 645), float2(84, 140)) < 0.0) { c = float4(0.40, 0.36, 0.31, 1); }
    if (ellipse(p, float2(512, 668), float2(52, 106)) < 0.0) { c = float4(0.54, 0.50, 0.44, 1); }
    if (ellipse(q, float2(438, 648), float2(30, 106)) < 0.0) {
        c = (q.y > 712.0 && q.x < 434.0) ? float4(0.50, 0.26, 0.16, 1) : float4(0.30, 0.24, 0.19, 1);
    }
    if (ellipse(p, float2(512, 495), float2(30, 78)) < 0.0) { c = float4(0.34, 0.28, 0.23, 1); }
    if (ellipse(p, float2(512, 480), float2(20, 40)) < 0.0) { c = float4(0.62, 0.28, 0.15, 1); }
    if (length(p - float2(512, 412)) < 38.0) { c = float4(0.30, 0.25, 0.21, 1); }
    float eye = length(q - float2(495, 405));
    if (eye < 8.0) { c = float4(0.56, 0.61, 0.67, 1); }
    if (eye < 5.0) { c = float4(0.04, 0.04, 0.04, 1); }
    float bill = (q.y - 424.0) / 32.0;
    if (bill > 0.0 && bill < 1.0 && 512.0 - q.x < 6.5 * (1.0 - bill)) { c = float4(0.07, 0.07, 0.07, 1); }
    return c;
}

float4 lyrate(float2 q) {
    float2 p0 = float2(500, 690), p1 = float2(165, 720), p2 = float2(290, 380), p3 = float2(226, 165);
    float2 tangent = normalize(p3 - p2);
    float2 outward = float2(tangent.y, -tangent.x);
    float radius = 30.0;
    float2 centre = p3 + outward * radius;
    float start = atan2(p3.y - centre.y, p3.x - centre.x);
    float best = 1e9, bestS = 0.0, bestSide = 0.0, bestT = 0.0;
    float travelled = 0.0;
    float2 previous = p0;
    const int body = 96, curl = 40;
    for (int i = 0; i <= body + curl; i++) {
        float2 point;
        float t;
        if (i <= body) {
            t = float(i) / float(body);
            point = cubic(p0, p1, p2, p3, t);
        } else {
            float u = float(i - body) / float(curl);
            t = 1.0 + u;
            float a = start - u * 1.6 * M_PI_F;
            point = centre + radius * (1.0 - 0.5 * u) * float2(cos(a), sin(a));
        }
        float2 along = point - previous;
        travelled += length(along);
        previous = point;
        float d = length(q - point);
        if (d < best) {
            best = d;
            bestS = travelled;
            bestT = t;
            float2 v = q - point;
            bestSide = along.x * v.y - along.y * v.x;
        }
    }
    float width = bestT < 1.0 ? mix(62.0, 46.0, bestT) : mix(46.0, 14.0, bestT - 1.0);
    if (best > width * 0.5) { return float4(0); }
    float u = (bestSide < 0.0 ? 1.0 : -1.0) * best / (width * 0.5);
    float rows = bestT < 1.0 ? 4.0 : 2.0;
    float across = (u + 1.0) * 0.5 * rows;
    float row = min(floor(across), rows - 1.0);
    float length = 13.0;
    float along = bestS / length;
    float k = floor(along);
    float edge = min(min(fract(along), 1.0 - fract(along)) * length, min(fract(across), 1.0 - fract(across)) * width / rows);
    float3 buff = float3(0.87, 0.79, 0.62);
    float3 brown = float3(0.42, 0.28, 0.17);
    float3 c;
    if (bestT > 0.985) { c = float3(0.14, 0.11, 0.09); }
    else {
        if (row >= 2.0) { c = fmod(k, 2.0) < 1.0 ? brown : buff; }
        else { c = fmod(k, 3.0) == 1.0 ? float3(0.96, 0.95, 0.90) : buff; }
    }
    if (row < 0.5 || row > rows - 1.5) { c *= 0.86; }
    float2 jitter = hash2(float2(k, row) + bestT * 3.0);
    c *= 0.94 + 0.1 * jitter.x;
    return float4(c, edge);
}

float4 filament(float2 q) {
    float2 base = float2(512, 560);
    for (int i = 0; i < 7; i++) {
        bool median = i == 6;
        float a = median ? 1.8 * M_PI_F / 180.0 : (6.0 + float(i) * 5.4) * M_PI_F / 180.0;
        float len = median ? 410.0 : 384.0 - float(i) * 12.0;
        float2 dir = float2(-sin(a), -cos(a));
        float2 outward = float2(-cos(a), sin(a));
        float bend = median ? 0.0 : 20.0 + 9.0 * float(i);
        float d = 1e9, alongPx = 0.0;
        for (int n = 0; n <= 48; n++) {
            float t = float(n) / 48.0;
            float2 point = base + dir * len * t + outward * bend * t * t * t;
            float e = length(q - point);
            if (e < d) { d = e; alongPx = len * t; }
        }
        float halfWidth = median ? 4.0 : 5.0;
        if (d < halfWidth) {
            float tileLength = 11.0;
            float along = alongPx / tileLength;
            float edge = min(min(fract(along), 1.0 - fract(along)) * tileLength, halfWidth - d);
            edge = min(edge, len - alongPx);
            float2 jitter = hash2(float2(floor(along), float(i)));
            float3 c = median ? float3(0.66, 0.68, 0.69) : float3(0.93, 0.95, 0.96);
            return float4(c * (0.94 + 0.08 * jitter.x), edge);
        }
    }
    return float4(0, 0, 0, -1);
}

[[stitchable]] float4 lyrebird(float size, coreimage::destination dest) {
    float2 coord = dest.coord();
    float scale = size / 1024.0;
    float2 p = float2(coord.x, size - coord.y) / scale;
    float2 q = float2(512.0 - abs(p.x - 512.0), p.y);
    float3 color;
    float edge;

    float4 b = bird(p);
    if (b.a > 0.0) {
        Voronoi v = voronoi(p, 8.0);
        float4 at = bird(v.seed);
        color = at.a > 0.0 ? at.rgb : b.rgb;
        color *= 0.93 + 0.12 * hash2(v.seed + 7.0).x;
        edge = v.edge;
    } else {
        float4 l = lyrate(q);
        if (l.r > 0.0) {
            color = l.rgb;
            edge = l.a;
        } else {
            float4 f = filament(q);
            if (f.a >= 0.0) {
                color = f.rgb;
                edge = f.a;
            } else {
                bool earth = ellipse(p, float2(512, 1020), float2(430, 140)) < 0.0;
                Voronoi v = voronoi(p, earth ? 12.0 : 13.0);
                float2 jitter = hash2(v.seed + 7.0);
                if (earth) {
                    color = mix(float3(0.50, 0.36, 0.23), float3(0.40, 0.28, 0.18), jitter.y);
                } else {
                    color = mix(float3(0.64, 0.81, 0.69), float3(0.53, 0.72, 0.60), v.seed.y / 1024.0);
                    color *= 0.95 + 0.09 * jitter.y;
                }
                edge = v.edge;
            }
        }
    }
    float3 grout = float3(0.74, 0.72, 0.66);
    float body = smoothstep(0.5, 1.3, edge);
    float3 rgb = mix(grout, color, body);
    return float4(coreimage::srgb_to_linear(clamp(rgb, 0.0, 1.0)), 1.0);
}
"""

@main
struct Icon {
    static func main() throws {
        let bundle = URL(filePath: CommandLine.arguments[1])
        let assets = bundle.appending(path: "Assets")
        try? FileManager.default.removeItem(at: assets)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        let kernel = try CIKernel.kernels(withMetalString: source).first { $0.name == "lyrebird" }!
        let size: CGFloat = 2048
        let extent = CGRect(x: 0, y: 0, width: size, height: size)
        let art = kernel.apply(extent: extent, roiCallback: { _, rect in rect }, arguments: [Float(size)])!
        let icon = art.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 0.5, kCIInputAspectRatioKey: 1.0])
            .cropped(to: CGRect(x: 0, y: 0, width: 1024, height: 1024))

        let context = CIContext()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        try context.writePNGRepresentation(of: icon, to: assets.appending(path: "Mosaic.png"), format: .RGBA8, colorSpace: space)

        let json = """
        {
          "fill" : { "automatic-gradient" : "srgb:0.63000,0.78000,0.67000,1.00000" },
          "groups" : [
            { "layers" : [ { "glass" : false, "image-name" : "Mosaic.png", "name" : "Mosaic" } ], "shadow" : { "kind" : "none", "opacity" : 0 }, "translucency" : { "enabled" : false, "value" : 0 } }
          ],
          "supported-platforms" : { "squares" : "shared" }
        }

        """
        try json.write(to: bundle.appending(path: "icon.json"), atomically: true, encoding: .utf8)
    }
}

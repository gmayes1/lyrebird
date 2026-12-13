import CoreImage

let kernels = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    float2 hash2(float2 p) {
        p = float2(dot(p, float2(127.1, 311.7)), dot(p, float2(269.5, 183.3)));
        return fract(sin(p) * 43758.5453);
    }

    float smin(float a, float b, float k) {
        float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
        return mix(b, a, h) - k * h * (1.0 - h);
    }

    float ellipse(float2 p, float2 c, float2 r) {
        return (length((p - c) / r) - 1.0) * min(r.x, r.y);
    }

    float rotatedEllipse(float2 p, float2 c, float2 r, float angle) {
        float2 d = p - c;
        float s = sin(angle), co = cos(angle);
        return ellipse(float2(co * d.x + s * d.y, -s * d.x + co * d.y), float2(0), r);
    }

    float capsule(float2 p, float2 a, float2 b, float r) {
        float2 pa = p - a, ba = b - a;
        float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
        return length(pa - ba * h) - r;
    }

    float2 cubic(float2 a, float2 b, float2 c, float2 d, float t) {
        float u = 1.0 - t;
        return u * u * u * a + 3.0 * u * u * t * b + 3.0 * u * t * t * c + t * t * t * d;
    }

    float bodyShape(float2 p) {
        float d = ellipse(p, float2(512, 600), float2(104, 162));
        d = smin(d, ellipse(p, float2(512, 470), float2(78, 70)), 40.0);
        d = smin(d, capsule(p, float2(512, 430), float2(512, 312), 30.0), 30.0);
        d = smin(d, ellipse(p, float2(512, 280), float2(42, 38)), 16.0);
        return d;
    }

    float wingShape(float2 q) {
        return rotatedEllipse(q, float2(432, 612), float2(34, 148), -0.06);
    }

    struct Lyrate { float distance; float along; float across; float t; };

    Lyrate lyrate(float2 q) {
        float2 p0 = float2(474, 640), p1 = float2(176, 720), p2 = float2(150, 330), p3 = float2(214, 148);
        float2 tangent = normalize(p3 - p2);
        float2 outward = float2(tangent.y, -tangent.x);
        float radius = 34.0;
        float2 centre = p3 + outward * radius;
        float start = atan2(p3.y - centre.y, p3.x - centre.x);
        Lyrate best;
        best.distance = 1e9;
        best.along = 0.0;
        best.across = 0.0;
        best.t = 0.0;
        float travelled = 0.0;
        float2 previous = p0;
        const int body = 120, curl = 48;
        for (int i = 0; i <= body + curl; i++) {
            float2 point;
            float t;
            if (i <= body) {
                t = float(i) / float(body);
                point = cubic(p0, p1, p2, p3, t);
            } else {
                float u = float(i - body) / float(curl);
                t = 1.0 + u;
                float a = start - u * 1.7 * M_PI_F;
                point = centre + radius * (1.0 - 0.55 * u) * float2(cos(a), sin(a));
            }
            float2 along = point - previous;
            travelled += length(along);
            previous = point;
            float2 v = q - point;
            float d = length(v);
            if (d < best.distance) {
                best.distance = d;
                best.along = travelled;
                best.t = t;
                best.across = (along.x * v.y - along.y * v.x) < 0.0 ? d : -d;
            }
        }
        float width = best.t < 1.0 ? mix(74.0, 50.0, best.t) : mix(50.0, 14.0, best.t - 1.0);
        best.across /= width * 0.5;
        best.distance -= width * 0.5;
        return best;
    }

    float2 filament(float2 q, int i) {
        float2 base = float2(512, 470);
        bool median = i == 5;
        float a = median ? 2.2 * M_PI_F / 180.0 : (8.0 + float(i) * 7.0) * M_PI_F / 180.0;
        float len = median ? 430.0 : 400.0 - float(i) * 14.0;
        float2 dir = float2(-sin(a), -cos(a));
        float2 outward = float2(-cos(a), sin(a));
        float bend = median ? -4.0 : 16.0 + 10.0 * float(i);
        float d = 1e9, at = 0.0;
        for (int n = 0; n <= 60; n++) {
            float t = float(n) / 60.0;
            float2 point = base + dir * len * t + outward * bend * t * t * t;
            float e = length(q - point);
            if (e < d) { d = e; at = t; }
        }
        float halfWidth = median ? 6.0 : 8.0 * (1.0 - 0.3 * at);
        return float2(d - halfWidth, at);
    }

    float3 shade(float3 c, float d, float2 n) {
        float rim = smoothstep(0.0, 30.0, -d);
        float light = dot(n, normalize(float2(-0.55, -0.83)));
        return c * (0.82 + 0.26 * rim + 0.16 * light * (1.0 - rim * 0.6));
    }

    float4 paintAt(float2 p, int mode) {
        float2 q = float2(512.0 - abs(p.x - 512.0), p.y);
        float3 c = mix(float3(0.66, 0.83, 0.71), float3(0.53, 0.73, 0.60), p.y / 1024.0);
        float label = 1.0;

        float mound = ellipse(p, float2(512, 1070), float2(470, 160));
        if (mound < 0.0) {
            c = mix(float3(0.60, 0.45, 0.31), float3(0.44, 0.32, 0.21), smoothstep(930.0, 1010.0, p.y));
            label = 2.0;
        }

        Lyrate l = lyrate(q);
        if (l.distance < 0.0) {
            float3 buff = float3(0.90, 0.83, 0.67);
            float3 chestnut = float3(0.50, 0.29, 0.17);
            float3 dark = float3(0.22, 0.16, 0.12);
            if (l.t > 0.985) {
                c = float3(0.13, 0.10, 0.09);
                label = 5.0;
            } else if (l.across > 0.55) {
                c = dark;
                label = 18.0;
            } else if (l.across > -0.05) {
                c = fract(l.along / 44.0) < 0.5 ? chestnut : buff;
                label = 3.0;
            } else {
                float phase = fract(l.along / 44.0 + 0.25);
                float2 lun = float2((phase - 0.5) * 44.0 / 15.0, (l.across + 0.5) / 0.3);
                c = length(lun) < 1.0 ? float3(0.98, 0.97, 0.93) : buff;
                label = 4.0;
            }
        }

        for (int i = 0; i < 6; i++) {
            float2 f = filament(q, i);
            if (f.x < 0.0) {
                c = i == 5 ? float3(0.38, 0.36, 0.35) : mix(float3(0.96, 0.97, 0.97), float3(0.80, 0.84, 0.86), f.y);
                label = i == 5 ? 19.0 : 6.0;
            }
        }

        float2 hip = float2(476, 740), ankle = float2(466, 890), foot = float2(462, 930);
        float leg = capsule(q, hip, ankle, 10.0);
        leg = min(leg, capsule(q, ankle, foot, 8.0));
        leg = min(leg, capsule(q, foot, float2(404, 948), 6.0));
        leg = min(leg, capsule(q, foot, float2(450, 966), 6.0));
        leg = min(leg, capsule(q, foot, float2(500, 952), 6.0));
        leg = min(leg, capsule(q, foot, float2(486, 918), 5.0));
        if (leg < 0.0) { c = float3(0.22, 0.21, 0.22); label = 7.0; }

        float w = wingShape(q);
        float b = bodyShape(p);
        if (b < 0.0) {
            float e = 1.0;
            float2 n = normalize(float2(bodyShape(p + float2(e, 0)) - bodyShape(p - float2(e, 0)), bodyShape(p + float2(0, e)) - bodyShape(p - float2(0, e))));
            float side = smoothstep(30.0, 100.0, abs(p.x - 512.0));
            float3 under = float3(0.50, 0.46, 0.42);
            float3 upper = float3(0.31, 0.27, 0.23);
            float3 tone = p.y < 320.0 ? float3(0.24, 0.21, 0.19) : mix(under, upper, side * 0.8 + 0.25 * smoothstep(520.0, 380.0, p.y));
            c = shade(tone, b, n);
            label = p.y < 320.0 ? 10.0 : 8.0;
            float throat = ellipse(p, float2(512, 384), float2(17, 50));
            if (throat < 0.0) { c = float3(0.53, 0.24, 0.14) * (0.9 + 0.14 * smoothstep(0.0, 16.0, -throat)); label = 11.0; }
        }
        if (w < 0.0) {
            float lower = smoothstep(640.0, 700.0, q.y);
            float3 wing = mix(float3(0.28, 0.22, 0.18), float3(0.48, 0.26, 0.15), lower);
            c = shade(wing, w, normalize(q - float2(432, 612)));
            label = lower > 0.5 ? 13.0 : 12.0;
        }

        float eye = length(q - float2(489, 272));
        if (eye < 9.0) { c = float3(0.78, 0.80, 0.80); label = 14.0; }
        if (eye < 5.5) { c = float3(0.03, 0.03, 0.03); label = 15.0; }
        float bill = (q.y - 300.0) / 30.0;
        if (bill > 0.0 && bill < 1.0 && 512.0 - q.x < 8.0 * (1.0 - bill)) { c = float3(0.07, 0.07, 0.07); label = 16.0; }

        if (mode == 1) { return float4(float3(label / 32.0), 1.0); }
        return float4(c, 1.0);
    }

    [[stitchable]] float4 paint(float size, float mode, coreimage::destination dest) {
        float scale = size / 1024.0;
        float2 coord = dest.coord();
        float2 p = float2(coord.x, size - coord.y) / scale;
        float4 c = paintAt(p, int(mode));
        return mode > 0.5 ? c : float4(coreimage::srgb_to_linear(c.rgb), 1.0);
    }

    [[stitchable]] float4 boundary(coreimage::sampler labels, coreimage::destination dest) {
        float2 p = dest.coord();
        float centre = labels.sample(labels.transform(p)).r;
        float edge = 0.0;
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                float other = labels.sample(labels.transform(p + float2(i, j))).r;
                if (abs(other - centre) > 0.01) { edge = 1.0; }
            }
        }
        return float4(edge, edge, edge, 1.0);
    }

    float distanceAt(coreimage::sampler field, float2 p, float reach) {
        return field.sample(field.transform(p)).r * reach;
    }

    float labelAt(coreimage::sampler labels, float2 p) {
        return labels.sample(labels.transform(p)).r;
    }

    [[stitchable]] float4 mosaic(coreimage::sampler painting, coreimage::sampler field, coreimage::sampler labels, float reach, float course, float grout, float courses, float mode, coreimage::destination dest) {
        float2 p = dest.coord();
        float dp = distanceAt(field, p, reach);
        float region = labelAt(labels, p);
        float2 s1 = p;
        float edge;

        float limit = region < 1.5 / 32.0 || abs(region - 2.0 / 32.0) < 0.01 ? courses : 1000.0;
        if (dp < limit * course) {
            float row = floor(dp / course);
            float grid = course * 0.95;
            float2 cell = floor(p / grid);
            float2 s2 = p;
            float d1 = 1e9, d2 = 1e9;
            for (int j = -2; j <= 2; j++) {
                for (int i = -2; i <= 2; i++) {
                    float2 n = cell + float2(i, j);
                    float2 s = (n + 0.5 + 0.7 * (hash2(n) - 0.5)) * grid;
                    float ds = distanceAt(field, s, reach);
                    float2 g = float2(distanceAt(field, s + float2(1.5, 0), reach) - distanceAt(field, s - float2(1.5, 0), reach),
                                      distanceAt(field, s + float2(0, 1.5), reach) - distanceAt(field, s - float2(0, 1.5), reach));
                    if (floor(ds / course) != row || dot(g, g) < 1e-4) { continue; }
                    if (abs(labelAt(labels, s) - region) > 0.01) { continue; }
                    float2 snapped = s - normalize(g) * (ds - (row + 0.5) * course);
                    if (abs(labelAt(labels, snapped) - region) < 0.01) { s = snapped; }
                    float d = length(p - s);
                    if (d < d1) { d2 = d1; s2 = s1; d1 = d; s1 = s; }
                    else if (d < d2) { d2 = d; s2 = s; }
                }
            }
            float acrossEdge = min(fract(dp / course), 1.0 - fract(dp / course)) * course;
            float alongEdge = d2 < 1e8 ? dot(p - (s1 + s2) * 0.5, normalize(s1 - s2)) : course;
            edge = min(acrossEdge, alongEdge);
        } else {
            float height = course;
            float row = floor(p.y / height);
            float width = course * (1.55 + 0.3 * hash2(float2(row, 7.0)).x);
            float shift = hash2(float2(row, 3.0)).x * width;
            float column = floor((p.x - shift) / width);
            float left = column * width + shift;
            float cut = 0.25 * (hash2(float2(column, row)).x - 0.5) * width;
            float right = left + width;
            float split = left + width * 0.5 + cut;
            bool second = p.x > split;
            float lo = second ? split : left;
            float hi = second ? right : split;
            if (hash2(float2(column, row) + 5.0).y < 0.6) { lo = left; hi = right; }
            s1 = float2((lo + hi) * 0.5, (row + 0.5) * height);
            if (abs(labelAt(labels, s1) - region) > 0.01) { s1 = p; }
            edge = min(min(p.x - lo, hi - p.x), min(p.y - row * height, (row + 1.0) * height - p.y));
            edge = min(edge, dp - limit * course + grout * 0.5);
        }

        float3 color = coreimage::linear_to_srgb(painting.sample(painting.transform(s1)).rgb);
        float2 jitter = hash2(floor(s1 * 0.37) + 11.0);
        color *= 0.92 + 0.14 * jitter.x;
        color = mix(color, color.ggg, 0.08 * (jitter.y - 0.5));
        float body = smoothstep(grout * 0.5, grout, edge);

        if (mode > 1.5) { return float4(body, body, body, 1.0); }
        if (mode < 0.5) {
            float2 tilt = (hash2(floor(s1 * 0.53) + 3.0) - 0.5) * 0.5;
            float2 slope = normalize(p - s1 + 0.0001) * (1.0 - smoothstep(0.0, grout * 2.5, edge));
            float light = dot(slope * 0.9 + tilt, normalize(float2(-0.55, 0.83)));
            color *= 1.0 + 0.16 * light;
            color += pow(saturate(light), 6.0) * 0.18;
        } else {
            float2 tilt = hash2(floor(s1 * 0.53) + 3.0) - 0.5;
            color *= 1.0 + 0.08 * dot(tilt, normalize(float2(-0.55, 0.83)));
        }
        float3 groutColor = color * 0.5 + float3(0.16, 0.155, 0.14);
        float3 rgb = mix(groutColor * (0.85 + 0.15 * smoothstep(0.0, grout * 0.5, edge)), color, body);
        return float4(coreimage::srgb_to_linear(clamp(rgb, 0.0, 1.0)), 1.0);
    }

    [[stitchable]] float4 sphere(float size, coreimage::destination dest) {
        float2 n = (dest.coord() - size * 0.5) / (size * 0.5);
        float r2 = dot(n, n);
        if (r2 >= 1.0) { return float4(0.75, 0.75, 0.75, 1.0); }
        float3 normal = float3(n, sqrt(1.0 - r2));
        float3 light = normalize(float3(-0.45, 0.65, 0.62));
        float diffuse = dot(normal, light) / light.z;
        float3 h = normalize(light + float3(0, 0, 1));
        float specular = pow(saturate(dot(normal, h)), 40.0) - pow(h.z, 40.0);
        float v = 0.86 + 0.14 * diffuse + 0.35 * max(specular, 0.0);
        return float4(v, v, v, 1.0);
    }
    """

@main
struct Icon {
    static func main() throws {
        let bundle = URL(filePath: CommandLine.arguments[1])
        let preview = CommandLine.arguments.count > 2 ? URL(filePath: CommandLine.arguments[2]) : nil
        let assets = bundle.appending(path: "Assets")
        try? FileManager.default.removeItem(at: assets)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        let library = try CIKernel.kernels(withMetalString: kernels)
        func kernel(_ name: String) -> CIKernel { library.first { $0.name == name }! }

        let size: CGFloat = 2048
        let extent = CGRect(x: 0, y: 0, width: size, height: size)
        let painting = kernel("paint").apply(
            extent: extent, roiCallback: { _, r in r }, arguments: [Float(size), Float(0)])!
        let labels = kernel("paint").apply(
            extent: extent, roiCallback: { _, r in r }, arguments: [Float(size), Float(1)])!
        let lines = kernel("boundary").apply(
            extent: extent, roiCallback: { _, r in r.insetBy(dx: -2, dy: -2) }, arguments: [labels.clampedToExtent()])!
        let reach: Float = 900
        let field = lines.applyingFilter("CIDistanceGradientFromRedMask", parameters: ["inputMaximumDistance": reach])
            .cropped(to: extent)

        let course: Float = 19
        let grout: Float = 3.2
        let courses: Float = 3
        func tiles(_ mode: Float) -> CIImage {
            kernel("mosaic").apply(
                extent: extent, roiCallback: { _, r in r.insetBy(dx: -80, dy: -80) },
                arguments: [
                    painting.clampedToExtent(), field.clampedToExtent(), labels.clampedToExtent(), reach, course, grout,
                    courses, mode,
                ])!
        }
        let handBevel = tiles(0)
        let mask = tiles(2)
        let shading = kernel("sphere").apply(
            extent: CGRect(x: 0, y: 0, width: 256, height: 256), roiCallback: { _, r in r }, arguments: [Float(256)])!
        let relief = mask.applyingFilter("CIHeightFieldFromMask", parameters: [kCIInputRadiusKey: 5])
            .applyingFilter("CIShadedMaterial", parameters: ["inputShadingImage": shading, kCIInputScaleKey: 6])
            .cropped(to: extent)
        let shadedBevel = tiles(1).applyingFilter(
            "CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: relief])

        let useShadedMaterial = ProcessInfo.processInfo.environment["BEVEL"] != "hand"
        let art = useShadedMaterial ? shadedBevel : handBevel
        func downsample(_ image: CIImage) -> CIImage {
            image.applyingFilter(
                "CILanczosScaleTransform", parameters: [kCIInputScaleKey: 0.5, kCIInputAspectRatioKey: 1.0]
            )
            .cropped(to: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        }

        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf])
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        try context.writePNGRepresentation(
            of: downsample(art), to: assets.appending(path: "Mosaic.png"), format: .RGBA8, colorSpace: space)
        if let preview {
            try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: true)
            let images = [
                ("painting", painting), ("lines", lines), ("field", field), ("relief", relief), ("hand", handBevel),
                ("shaded", shadedBevel),
            ]
            for (name, image) in images {
                try context.writePNGRepresentation(
                    of: downsample(image), to: preview.appending(path: "\(name).png"), format: .RGBA8, colorSpace: space
                )
            }
        }

        let json = """
            {
              "fill" : { "automatic-gradient" : "srgb:0.60000,0.78000,0.66000,1.00000" },
              "groups" : [
                { "layers" : [ { "glass" : false, "image-name" : "Mosaic.png", "name" : "Mosaic" } ], "shadow" : { "kind" : "none", "opacity" : 0 }, "translucency" : { "enabled" : false, "value" : 0 } }
              ],
              "supported-platforms" : { "squares" : "shared" }
            }

            """
        try json.write(to: bundle.appending(path: "icon.json"), atomically: true, encoding: .utf8)
    }
}

import Accelerate
import AppKit
import SwiftUI

nonisolated struct Accent: Sendable, Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue)
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(_ swatch: Swatch) {
        let r = vDSP.multiply(1 / 255, Self.channel(swatch.pixels, offset: 0))
        let g = vDSP.multiply(1 / 255, Self.channel(swatch.pixels, offset: 1))
        let b = vDSP.multiply(1 / 255, Self.channel(swatch.pixels, offset: 2))
        let high = vDSP.maximum(vDSP.maximum(r, g), b)
        let low = vDSP.minimum(vDSP.minimum(r, g), b)
        let chroma = vDSP.subtract(high, low)
        let score = vDSP.multiply(chroma, high)
        let weight = vDSP.square(vDSP.square(score))
        let total = vDSP.sum(weight)
        guard vDSP.maximum(chroma) > 0.12, total > 0 else { return nil }

        let mixed = NSColor(
            srgbRed: CGFloat(vDSP.dot(r, weight) / total),
            green: CGFloat(vDSP.dot(g, weight) / total),
            blue: CGFloat(vDSP.dot(b, weight) / total),
            alpha: 1
        )
        let saturation = min(0.85, max(0.5, mixed.saturationComponent))
        let brightness = max(0.82, mixed.brightnessComponent)
        guard
            let tuned = NSColor(hue: mixed.hueComponent, saturation: saturation, brightness: brightness, alpha: 1)
                .usingColorSpace(.sRGB)
        else { return nil }
        self.init(red: tuned.redComponent, green: tuned.greenComponent, blue: tuned.blueComponent)
    }

    private static func channel(_ pixels: [UInt8], offset: Int) -> [Float] {
        let count = pixels.count / 4
        return [Float](unsafeUninitializedCapacity: count) { target, initialized in
            pixels.withUnsafeBufferPointer { source in
                vDSP_vfltu8(source.baseAddress! + offset, 4, target.baseAddress!, 1, vDSP_Length(count))
            }
            initialized = count
        }
    }
}

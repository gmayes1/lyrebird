import AppKit
import CoreImage
import Vision

@main
struct Icon {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let source = URL(filePath: arguments[1])
        let bundle = URL(filePath: arguments[2])
        let assets = bundle.appending(path: "Assets")
        try? FileManager.default.removeItem(at: assets)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

        let context = CIContext()
        let art = CIImage(contentsOf: source)!
        let side = min(art.extent.width, art.extent.height)
        let square = art.cropped(to: CGRect(x: (art.extent.width - side) / 2, y: (art.extent.height - side) / 2, width: side, height: side))
        let scaled = square.transformed(by: CGAffineTransform(scaleX: 1024 / side, y: 1024 / side))
        let ground = scaled.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.05, kCIInputContrastKey: 1.04])

        let cgGround = context.createCGImage(ground, from: CGRect(x: 0, y: 0, width: 1024, height: 1024))!
        let observation = try await GenerateForegroundInstanceMaskRequest().perform(on: cgGround)!
        let mask = try observation.generateScaledMask(for: observation.allInstances, scaledToImageFrom: ImageRequestHandler(cgGround))
        let alpha = CIImage(cvPixelBuffer: mask)
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 1.5])
            .applyingGaussianBlur(sigma: 0.8)
            .cropped(to: ground.extent)
        let figure = ground.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: alpha])

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        try context.writePNGRepresentation(of: ground, to: assets.appending(path: "Ground.png"), format: .RGBA8, colorSpace: space)
        try context.writePNGRepresentation(of: figure, to: assets.appending(path: "Figure.png"), format: .RGBA8, colorSpace: space)

        let average = ground.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: ground.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: space)
        let fill = pixel.prefix(3).map { String(format: "%.5f", Double($0) / 255) }.joined(separator: ",")

        let json = """
        {
          "fill" : { "automatic-gradient" : "srgb:\(fill),1.00000" },
          "groups" : [
            { "layers" : [ { "glass" : false, "image-name" : "Figure.png", "name" : "Figure" } ], "shadow" : { "kind" : "neutral", "opacity" : 0.35 }, "translucency" : { "enabled" : false, "value" : 0 } },
            { "layers" : [ { "glass" : false, "image-name" : "Ground.png", "name" : "Ground" } ], "shadow" : { "kind" : "none", "opacity" : 0 }, "translucency" : { "enabled" : false, "value" : 0 } }
          ],
          "supported-platforms" : { "squares" : "shared" }
        }

        """
        try json.write(to: bundle.appending(path: "icon.json"), atomically: true, encoding: .utf8)
    }
}

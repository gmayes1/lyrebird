import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore

nonisolated struct LacquerUniforms {
    var resolution: SIMD2<Float> = .zero
    var time: Float = 0
    var blend: Float = 1
    var dim: Float = 0.8
    var pad0: Float = 0
    var pad1: Float = 0
    var pad2: Float = 0
}

nonisolated struct Swatch: Sendable {
    static let side = 64

    var pixels: [UInt8]

    static let blank = Swatch(pixels: [UInt8](repeating: 28, count: side * side * 4))

    @concurrent
    static func load(_ url: URL) async -> Swatch? {
        guard let (data, _) = try? await ArtworkCache.session.data(for: ArtworkCache.request(url)) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> Swatch? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side * 2,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? Swatch(pixels: pixels) : nil
    }
}

final class LacquerRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let slots = 3

    let device: any MTLDevice
    private let queue: any MTL4CommandQueue
    private let commandBuffer: any MTL4CommandBuffer
    private let allocators: [any MTL4CommandAllocator]
    private let pipeline: any MTLRenderPipelineState
    private let table: any MTL4ArgumentTable
    private let uniforms: any MTLBuffer
    private let sampler: any MTLSamplerState
    private let residency: any MTLResidencySet
    private var current: any MTLTexture
    private var previous: any MTLTexture
    private var frame = 0
    private var attachedLayers = false

    private(set) var flowTime: Double = 0
    private(set) var blend: Float = 1
    var dim: Float = 0.8

    var isTransitioning: Bool { blend < 1 }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeMTL4CommandQueue(),
              let commandBuffer = device.makeCommandBuffer(),
              let library = device.makeDefaultLibrary()
        else { return nil }
        self.device = device
        self.queue = queue
        self.commandBuffer = commandBuffer

        var made: [any MTL4CommandAllocator] = []
        for _ in 0 ..< Self.slots {
            guard let allocator = device.makeCommandAllocator() else { return nil }
            made.append(allocator)
        }
        allocators = made

        do {
            let compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
            let vertex = MTL4LibraryFunctionDescriptor()
            vertex.library = library
            vertex.name = "lacquerVertex"
            let fragment = MTL4LibraryFunctionDescriptor()
            fragment.library = library
            fragment.name = "lacquerFragment"
            let descriptor = MTL4RenderPipelineDescriptor()
            descriptor.vertexFunctionDescriptor = vertex
            descriptor.fragmentFunctionDescriptor = fragment
            descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
            pipeline = try compiler.makeRenderPipelineState(descriptor: descriptor, compilerTaskOptions: nil)

            let tableDescriptor = MTL4ArgumentTableDescriptor()
            tableDescriptor.maxBufferBindCount = 1
            tableDescriptor.maxTextureBindCount = 2
            tableDescriptor.maxSamplerStateBindCount = 1
            table = try device.makeArgumentTable(descriptor: tableDescriptor)

            residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        } catch {
            return nil
        }

        let stride = MemoryLayout<LacquerUniforms>.stride
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .mirrorRepeat
        samplerDescriptor.tAddressMode = .mirrorRepeat
        samplerDescriptor.supportArgumentBuffers = true
        guard let uniforms = device.makeBuffer(length: stride * Self.slots, options: .storageModeShared),
              let sampler = device.makeSamplerState(descriptor: samplerDescriptor),
              let first = Self.makeTexture(device, from: .blank),
              let second = Self.makeTexture(device, from: .blank)
        else { return nil }
        self.uniforms = uniforms
        self.sampler = sampler
        current = first
        previous = second

        residency.addAllocation(uniforms)
        residency.addAllocation(first)
        residency.addAllocation(second)
        residency.commit()
        queue.addResidencySet(residency)
    }

    private static func makeTexture(_ device: any MTLDevice, from swatch: Swatch) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: Swatch.side, height: Swatch.side, mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        swatch.pixels.withUnsafeBytes { bytes in
            texture.replace(
                region: MTLRegionMake2D(0, 0, Swatch.side, Swatch.side),
                mipmapLevel: 0,
                withBytes: bytes.baseAddress!,
                bytesPerRow: Swatch.side * 4
            )
        }
        return texture
    }

    func show(_ swatch: Swatch) {
        guard let texture = Self.makeTexture(device, from: swatch) else { return }
        residency.removeAllocation(previous)
        previous = current
        current = texture
        residency.addAllocation(texture)
        residency.commit()
        blend = 0
    }

    func advance(by seconds: Double, flowing: Bool) {
        if flowing { flowTime += seconds }
        if blend < 1 { blend = min(1, blend + Float(seconds / 1.4)) }
    }

    func draw(to drawable: any CAMetalDrawable, layer: CAMetalLayer) {
        if !attachedLayers {
            queue.addResidencySet(layer.residencySet)
            attachedLayers = true
        }
        let slot = frame % Self.slots
        frame += 1
        let texture = drawable.texture
        let stride = MemoryLayout<LacquerUniforms>.stride
        var values = LacquerUniforms(
            resolution: SIMD2(Float(texture.width), Float(texture.height)),
            time: Float(flowTime),
            blend: blend,
            dim: dim
        )
        uniforms.contents().advanced(by: slot * stride).copyMemory(from: &values, byteCount: stride)

        table.setAddress(uniforms.gpuAddress + UInt64(slot * stride), index: 0)
        table.setTexture(current.gpuResourceID, index: 0)
        table.setTexture(previous.gpuResourceID, index: 1)
        table.setSamplerState(sampler.gpuResourceID, index: 0)

        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        let allocator = allocators[slot]
        allocator.reset()
        commandBuffer.beginCommandBuffer(allocator: allocator)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            commandBuffer.endCommandBuffer()
            return
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setViewport(MTLViewport(
            originX: 0, originY: 0, width: Double(texture.width), height: Double(texture.height), znear: 0, zfar: 1
        ))
        encoder.setArgumentTable(table, stages: .fragment)
        encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commandBuffer.endCommandBuffer()

        queue.waitForDrawable(drawable)
        queue.commit([commandBuffer])
        queue.signalDrawable(drawable)
        drawable.present()
    }
}

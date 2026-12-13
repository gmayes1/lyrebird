import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore
import Synchronization
import os

nonisolated struct MosaicUniforms {
    var resolution: SIMD2<Float> = .zero
    var time: Float = 0
    var blend: Float = 1
    var dim: Float = 0.8
    var headroom: Float = 1
    var pulse: Float = 0
    var bass: Float = 0
    var treble: Float = 0
    var age: Float = 10
    var tile: Float = 16
    var still: Float = 0
}

nonisolated struct Swatch: Sendable {
    static let side = 128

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
            guard
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: side,
                    height: side,
                    bitsPerComponent: 8,
                    bytesPerRow: side * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? Swatch(pixels: pixels) : nil
    }
}

final class MosaicRenderer {
    static let slots = 3

    let device: any MTLDevice
    let pipelines: MosaicPipelines
    private let queue: any MTL4CommandQueue
    private let commandBuffer: any MTL4CommandBuffer
    private let allocators: [any MTL4CommandAllocator]
    private let table: any MTL4ArgumentTable
    private let uniforms: any MTLBuffer
    private let sampler: any MTLSamplerState
    private let residency: any MTLResidencySet
    private let frames: any MTLSharedEvent
    private var current: any MTLTexture
    private var previous: any MTLTexture
    private var pendingUploads: [(staging: any MTLBuffer, texture: any MTLTexture)] = []
    private var retired: [(frame: UInt64, allocation: any MTLAllocation)] = []
    private var residencyDirty = false
    private var frame: UInt64 = 0
    private var attachedLayers = false

    private(set) var flowTime: Double = 0
    private(set) var blend: Float = 1
    var still = false
    var dim: Float = 0.8
    var quality = MosaicQuality.full
    var levels = PulseLevels.rest
    var tile: Float = 16

    var isTransitioning: Bool { blend < 1 }

    init?(archiveDirectory: URL? = MosaicPipelines.archiveDirectory) {
        guard let device = MTLCreateSystemDefaultDevice(),
            let queue = device.makeMTL4CommandQueue(),
            let commandBuffer = device.makeCommandBuffer(),
            let library = device.makeDefaultLibrary(),
            let pipelines = MosaicPipelines(device: device, library: library, archiveDirectory: archiveDirectory),
            let frames = device.makeSharedEvent()
        else { return nil }
        self.device = device
        self.queue = queue
        self.commandBuffer = commandBuffer
        self.pipelines = pipelines
        self.frames = frames

        var made: [any MTL4CommandAllocator] = []
        for _ in 0..<Self.slots {
            guard let allocator = device.makeCommandAllocator() else { return nil }
            made.append(allocator)
        }
        allocators = made

        do {
            let tableDescriptor = MTL4ArgumentTableDescriptor()
            tableDescriptor.maxBufferBindCount = 1
            tableDescriptor.maxTextureBindCount = 2
            tableDescriptor.maxSamplerStateBindCount = 1
            table = try device.makeArgumentTable(descriptor: tableDescriptor)
            residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        } catch {
            return nil
        }

        let stride = MemoryLayout<MosaicUniforms>.stride
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .mirrorRepeat
        samplerDescriptor.tAddressMode = .mirrorRepeat
        samplerDescriptor.supportArgumentBuffers = true
        guard let uniforms = device.makeBuffer(length: stride * Self.slots, options: .storageModeShared),
            let sampler = device.makeSamplerState(descriptor: samplerDescriptor),
            let blank = Self.makeTexture(device)
        else { return nil }
        self.uniforms = uniforms
        self.sampler = sampler
        current = blank
        previous = blank

        residency.addAllocation(uniforms)
        residency.addAllocation(blank)
        residency.commit()
        queue.addResidencySet(residency)
        stage(.blank, into: blank)
    }

    private static func makeTexture(_ device: any MTLDevice) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: Swatch.side, height: Swatch.side, mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func stage(_ swatch: Swatch, into texture: any MTLTexture) {
        let length = swatch.pixels.count
        guard
            let staging = swatch.pixels.withUnsafeBytes({ bytes in
                device.makeBuffer(
                    bytes: bytes.baseAddress!, length: length,
                    options: [.storageModeShared, .cpuCacheModeWriteCombined])
            })
        else { return }
        residency.addAllocation(staging)
        residencyDirty = true
        pendingUploads.append((staging, texture))
    }

    func show(_ swatch: Swatch) {
        guard let texture = Self.makeTexture(device) else { return }
        residency.addAllocation(texture)
        residencyDirty = true
        stage(swatch, into: texture)
        if previous !== current {
            retired.append((frame, previous))
        }
        previous = current
        current = texture
        blend = 0
    }

    func advance(by seconds: Double, flowing: Bool) {
        if flowing { flowTime += seconds * Double(levels.flow) }
        if blend < 1 { blend = min(1, blend + Float(seconds / 1.4)) }
    }

    func draw(to drawable: any CAMetalDrawable, layer: CAMetalLayer, headroom: Float) {
        if !attachedLayers {
            queue.addResidencySet(layer.residencySet)
            attachedLayers = true
        }
        guard encode(into: drawable.texture, headroom: headroom) else { return }
        queue.waitForDrawable(drawable)
        #if DEBUG
            if let timing = GPUTiming.shared {
                let options = MTL4CommitOptions()
                options.addFeedbackHandler { feedback in timing.record(feedback.gpuEndTime - feedback.gpuStartTime) }
                queue.commit([commandBuffer], options: options)
            } else {
                queue.commit([commandBuffer])
            }
        #else
            queue.commit([commandBuffer])
        #endif
        queue.signalDrawable(drawable)
        drawable.present()
        queue.signalEvent(frames, value: frame)
    }

    func render(into texture: any MTLTexture, headroom: Float = 1) -> Bool {
        residency.addAllocation(texture)
        residency.commit()
        defer {
            residency.removeAllocation(texture)
            residencyDirty = true
        }
        guard encode(into: texture, headroom: headroom) else { return false }
        queue.commit([commandBuffer])
        queue.signalEvent(frames, value: frame)
        return frames.wait(untilSignaledValue: frame, timeoutMS: 2000)
    }

    private func encode(into target: any MTLTexture, headroom: Float) -> Bool {
        guard let output = MosaicOutput(pixelFormat: target.pixelFormat),
            let pipeline = pipelines.pipeline(quality: quality, output: output)
        else { return false }

        frame += 1
        if frame > UInt64(Self.slots) {
            _ = frames.wait(untilSignaledValue: frame - UInt64(Self.slots), timeoutMS: 100)
        }
        releaseFinished()

        let slot = Int(frame % UInt64(Self.slots))
        let stride = MemoryLayout<MosaicUniforms>.stride
        var values = MosaicUniforms(
            resolution: SIMD2(Float(target.width), Float(target.height)),
            time: Float(flowTime),
            blend: blend,
            dim: dim,
            headroom: output == .extended ? max(1, headroom) : 1,
            pulse: levels.pulse,
            bass: levels.bass,
            treble: levels.treble,
            age: levels.age,
            tile: tile,
            still: still ? 1 : 0
        )
        uniforms.contents().advanced(by: slot * stride).copyMemory(from: &values, byteCount: stride)

        table.setAddress(uniforms.gpuAddress + UInt64(slot * stride), index: 0)
        table.setTexture(current.gpuResourceID, index: 0)
        table.setTexture(previous.gpuResourceID, index: 1)
        table.setSamplerState(sampler.gpuResourceID, index: 0)

        if residencyDirty {
            residency.commit()
            residencyDirty = false
        }

        let allocator = allocators[slot]
        allocator.reset()
        commandBuffer.beginCommandBuffer(allocator: allocator)

        if !pendingUploads.isEmpty, let copies = commandBuffer.makeComputeCommandEncoder() {
            for upload in pendingUploads {
                copies.copy(
                    sourceBuffer: upload.staging,
                    sourceOffset: 0,
                    sourceBytesPerRow: Swatch.side * 4,
                    sourceBytesPerImage: Swatch.side * Swatch.side * 4,
                    sourceSize: MTLSize(width: Swatch.side, height: Swatch.side, depth: 1),
                    destinationTexture: upload.texture,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin()
                )
                retired.append((frame, upload.staging))
            }
            copies.barrier(afterStages: .blit, beforeQueueStages: .fragment, visibilityOptions: .device)
            copies.endEncoding()
            pendingUploads.removeAll()
        }

        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            commandBuffer.endCommandBuffer()
            return false
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setViewport(
            MTLViewport(
                originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1
            ))
        encoder.setArgumentTable(table, stages: .fragment)
        encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commandBuffer.endCommandBuffer()
        return true
    }

    private func releaseFinished() {
        let completed = frames.signaledValue
        let finished = retired.filter { $0.frame <= completed }
        guard !finished.isEmpty else { return }
        for item in finished {
            residency.removeAllocation(item.allocation)
        }
        retired.removeAll { $0.frame <= completed }
        residencyDirty = true
    }
}

#if DEBUG
    nonisolated final class GPUTiming: Sendable {
        static let shared: GPUTiming? =
            ProcessInfo.processInfo.environment["LYREBIRD_MOSAIC_GPU_TIMING"] != nil ? GPUTiming() : nil

        private let samples = Mutex<[Double]>([])
        private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "mosaic")

        func record(_ seconds: CFTimeInterval) {
            let report = samples.withLock { values -> [Double]? in
                values.append(seconds)
                guard values.count >= 90 else { return nil }
                defer { values.removeAll(keepingCapacity: true) }
                return values
            }
            guard let report else { return }
            let sorted = report.sorted()
            let mean = report.reduce(0, +) / Double(report.count) * 1000
            let p95 = sorted[Int(Double(sorted.count) * 0.95)] * 1000
            log.notice(
                "GPU frame mean \(String(format: "%.3f", mean), privacy: .public) ms, p95 \(String(format: "%.3f", p95), privacy: .public) ms over \(report.count) frames"
            )
        }
    }
#endif

import CryptoKit
import Foundation
import Metal
import os

enum LacquerQuality: CaseIterable {
    case full
    case light

    var octaves: Int32 {
        switch self {
        case .full: 4
        case .light: 2
        }
    }

    var sheen: Bool { self == .full }

    var constants: MTLFunctionConstantValues {
        let values = MTLFunctionConstantValues()
        var octaves = octaves
        var sheen = sheen
        values.setConstantValue(&octaves, type: .int, index: 0)
        values.setConstantValue(&sheen, type: .bool, index: 1)
        return values
    }
}

enum LacquerOutput: CaseIterable {
    case standard
    case extended

    var pixelFormat: MTLPixelFormat {
        switch self {
        case .standard: .bgra8Unorm_srgb
        case .extended: .rgba16Float
        }
    }

    init?(pixelFormat: MTLPixelFormat) {
        guard let match = Self.allCases.first(where: { $0.pixelFormat == pixelFormat }) else { return nil }
        self = match
    }
}

final class LacquerPipelines {
    enum ArchiveStatus: Equatable {
        case loaded
        case written
        case unavailable
    }

    private struct Key: Hashable {
        var quality: LacquerQuality
        var output: LacquerOutput
    }

    private(set) var archiveStatus = ArchiveStatus.unavailable
    private(set) var buildDuration: Duration = .zero
    private var pipelines: [Key: any MTLRenderPipelineState] = [:]
    private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "lacquer")

    static var archiveDirectory: URL {
        URL.cachesDirectory.appending(path: "Lyrebird/Metal")
    }

    init?(device: any MTLDevice, library: any MTLLibrary, archiveDirectory: URL? = LacquerPipelines.archiveDirectory) {
        let started = ContinuousClock.now
        let archiveURL = archiveDirectory.flatMap { Self.archiveURL(in: $0, device: device) }
        let options = MTL4CompilerTaskOptions()
        let compilerDescriptor = MTL4CompilerDescriptor()
        var serializer: (any MTL4PipelineDataSetSerializer)?

        var archive: (any MTL4Archive)?
        if let archiveURL, FileManager.default.fileExists(atPath: archiveURL.path) {
            do {
                archive = try device.makeArchive(url: archiveURL)
            } catch {
                log.error("Lacquer archive unreadable, rebuilding: \(error.localizedDescription, privacy: .public)")
                try? FileManager.default.removeItem(at: archiveURL)
            }
        }
        if let archive {
            options.lookupArchives = [archive]
            archiveStatus = .loaded
        } else if archiveURL != nil {
            let serializerDescriptor = MTL4PipelineDataSetSerializerDescriptor()
            serializerDescriptor.configuration = .captureBinaries
            serializer = device.makePipelineDataSetSerializer(descriptor: serializerDescriptor)
            compilerDescriptor.pipelineDataSetSerializer = serializer
        }

        do {
            let compiler = try device.makeCompiler(descriptor: compilerDescriptor)
            for quality in LacquerQuality.allCases {
                let flexible = try compiler.makeRenderPipelineState(
                    descriptor: Self.flexibleDescriptor(library: library, quality: quality),
                    compilerTaskOptions: options
                )
                for output in LacquerOutput.allCases {
                    pipelines[Key(quality: quality, output: output)] = try compiler.makeRenderPipelineStateBySpecialization(
                        descriptor: Self.specialization(for: output),
                        pipeline: flexible
                    )
                }
            }
        } catch {
            log.error("Lacquer pipelines failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        if let serializer, let archiveURL {
            do {
                try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try serializer.serializeAsArchiveAndFlush(url: archiveURL)
                archiveStatus = .written
                Self.removeStaleArchives(keeping: archiveURL)
            } catch {
                log.error("Lacquer archive not written: \(error.localizedDescription, privacy: .public)")
            }
        }
        buildDuration = ContinuousClock.now - started
        log.notice("Lacquer pipelines ready in \(self.buildDuration.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))), privacy: .public), archive \(String(describing: self.archiveStatus), privacy: .public)")
    }

    func pipeline(quality: LacquerQuality, output: LacquerOutput) -> (any MTLRenderPipelineState)? {
        pipelines[Key(quality: quality, output: output)]
    }

    private static func flexibleDescriptor(library: any MTLLibrary, quality: LacquerQuality) -> MTL4RenderPipelineDescriptor {
        let vertex = MTL4LibraryFunctionDescriptor()
        vertex.library = library
        vertex.name = "lacquerVertex"

        let fragment = MTL4LibraryFunctionDescriptor()
        fragment.library = library
        fragment.name = "lacquerFragment"
        let specialized = MTL4SpecializedFunctionDescriptor()
        specialized.functionDescriptor = fragment
        specialized.constantValues = quality.constants
        specialized.specializedName = "lacquerFragment_\(quality)"

        let descriptor = MTL4RenderPipelineDescriptor()
        descriptor.label = "Lacquer \(quality)"
        descriptor.vertexFunctionDescriptor = vertex
        descriptor.fragmentFunctionDescriptor = specialized
        descriptor.colorAttachments[0].pixelFormat = .unspecialized
        descriptor.colorAttachments[0].blendingState = .unspecialized
        return descriptor
    }

    private static func specialization(for output: LacquerOutput) -> MTL4RenderPipelineDescriptor {
        let descriptor = MTL4RenderPipelineDescriptor()
        descriptor.colorAttachments[0].pixelFormat = output.pixelFormat
        descriptor.colorAttachments[0].blendingState = .disabled
        return descriptor
    }

    private static func archiveURL(in directory: URL, device: any MTLDevice) -> URL? {
        guard let metallib = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: metallib)
        else { return nil }
        var hasher = SHA256()
        hasher.update(data: data)
        hasher.update(data: Data(device.name.utf8))
        let fingerprint = hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "lacquer-\(fingerprint).mtl4archive")
    }

    private static func removeStaleArchives(keeping current: URL) {
        let directory = current.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix("lacquer-") && name != current.lastPathComponent {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }
}

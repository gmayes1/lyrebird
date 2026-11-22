import AppKit
import QuartzCore
import SwiftUI

struct LacquerView: NSViewRepresentable {
    var artwork: URL?
    var isPlaying: Bool

    func makeNSView(context: Context) -> LacquerSurface {
        LacquerSurface()
    }

    func updateNSView(_ surface: LacquerSurface, context: Context) {
        surface.isPlaying = isPlaying
        surface.artwork = artwork
    }

    static func dismantleNSView(_ surface: LacquerSurface, coordinator: ()) {
        surface.shutDown()
    }
}

final class LacquerSurface: NSView, @MainActor CAMetalDisplayLinkDelegate {
    private let renderer = LacquerRenderer()
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var pendingFrames = 2
    private var loading: Task<Void, Never>?
    private var occlusion: (any NSObjectProtocol)?

    var isPlaying = false {
        didSet { if isPlaying != oldValue { refreshPacing() } }
    }

    var artwork: URL? {
        didSet { if artwork != oldValue { loadArtwork() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        if let renderer {
            metalLayer.device = renderer.device
            metalLayer.pixelFormat = LacquerRenderer.pixelFormat
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            metalLayer.framebufferOnly = true
            metalLayer.isOpaque = true
            metalLayer.maximumDrawableCount = 3
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LacquerSurface is created in code")
    }

    override func makeBackingLayer() -> CALayer {
        metalLayer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion {
            NotificationCenter.default.removeObserver(occlusion)
            self.occlusion = nil
        }
        guard let window, renderer != nil else {
            link?.isPaused = true
            return
        }
        occlusion = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPacing() }
        }
        if link == nil {
            let link = CAMetalDisplayLink(metalLayer: metalLayer)
            link.delegate = self
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            link.preferredFrameLatency = 2
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        resizeDrawable()
        refreshPacing()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resizeDrawable()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resizeDrawable()
    }

    private func resizeDrawable() {
        let scale = min(window?.backingScaleFactor ?? 2, 2) * 0.5
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        guard size != metalLayer.drawableSize else { return }
        metalLayer.drawableSize = size
        metalLayer.contentsScale = scale
        pendingFrames = max(pendingFrames, 2)
        refreshPacing()
    }

    private var isVisible: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor
    }

    private func refreshPacing() {
        guard let link, let renderer else { return }
        let wanted = isVisible && (isPlaying || renderer.isTransitioning || pendingFrames > 0)
        if link.isPaused == wanted {
            link.isPaused = !wanted
            if wanted { lastTimestamp = nil }
        }
    }

    private func loadArtwork() {
        loading?.cancel()
        guard let renderer else { return }
        guard let artwork else {
            renderer.show(.blank)
            pendingFrames = 2
            refreshPacing()
            return
        }
        loading = Task { [weak self] in
            guard let swatch = await Swatch.load(artwork), !Task.isCancelled, let self else { return }
            renderer.show(swatch)
            self.pendingFrames = 2
            self.refreshPacing()
        }
    }

    func shutDown() {
        loading?.cancel()
        link?.invalidate()
        link = nil
        if let occlusion {
            NotificationCenter.default.removeObserver(occlusion)
            self.occlusion = nil
        }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard let renderer else { return }
        let now = update.targetPresentationTimestamp
        let elapsed = lastTimestamp.map { min(0.1, max(0, now - $0)) } ?? 0
        lastTimestamp = now
        renderer.advance(by: elapsed, flowing: isPlaying)
        renderer.draw(to: update.drawable, layer: metalLayer)
        if pendingFrames > 0 { pendingFrames -= 1 }
        refreshPacing()
    }
}

import AppKit
import QuartzCore
import SwiftUI

struct MosaicView: NSViewRepresentable {
    var artwork: URL?
    var isPlaying: Bool
    var pulse: PulseFeed?

    func makeNSView(context: Context) -> MosaicSurface {
        MosaicSurface()
    }

    func updateNSView(_ surface: MosaicSurface, context: Context) {
        surface.isPlaying = isPlaying
        surface.pulse = pulse
        surface.artwork = artwork
    }

    static func dismantleNSView(_ surface: MosaicSurface, coordinator: ()) {
        surface.shutDown()
    }
}

final class MosaicSurface: NSView, @MainActor CAMetalDisplayLinkDelegate {
    static let tilePoints: CGFloat = 26
    private let renderer = MosaicRenderer()
    private let metalLayer = CAMetalLayer()
    private var link: CAMetalDisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var pendingFrames = 2
    private var loading: Task<Void, Never>?
    private var occlusion: (any NSObjectProtocol)?
    private var screenChange: (any NSObjectProtocol)?
    private var observers: [any NSObjectProtocol] = []
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    var isPlaying = false {
        didSet { if isPlaying != oldValue { refreshPacing() } }
    }

    var artwork: URL? {
        didSet { if artwork != oldValue { loadArtwork() } }
    }

    var pulse: PulseFeed?
    private var pulsing = false {
        didSet {
            guard pulsing != oldValue else { return }
            link?.preferredFrameRateRange =
                pulsing
                ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                : CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        if let renderer {
            metalLayer.device = renderer.device
            metalLayer.framebufferOnly = true
            metalLayer.isOpaque = true
            metalLayer.maximumDrawableCount = 3
            apply(.standard)
            watchConditions()
        }
    }

    private var output = MosaicOutput.standard

    private func apply(_ next: MosaicOutput) {
        output = next
        metalLayer.pixelFormat = next.pixelFormat
        switch next {
        case .standard:
            metalLayer.wantsExtendedDynamicRangeContent = false
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        case .extended:
            metalLayer.wantsExtendedDynamicRangeContent = true
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        }
        pendingFrames = max(pendingFrames, 2)
    }

    private func matchDisplay() {
        let potential = window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1
        let wanted: MosaicOutput = potential > 1 ? .extended : .standard
        if wanted != output { apply(wanted) }
        refreshPacing()
    }

    private func watchConditions() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.chooseQuality() }
            })
        observers.append(
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.chooseQuality() }
            })
        observers.append(
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main)
            { [weak self] _ in
                MainActor.assumeIsolated { self?.matchDisplay() }
            })
        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    self?.refreshPacing()
                }
            })
        chooseQuality()
    }

    private func chooseQuality() {
        guard let renderer else { return }
        let info = ProcessInfo.processInfo
        var light = info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
        #if DEBUG
            if info.environment["LYREBIRD_MOSAIC_QUALITY"] == "light" { light = true }
        #endif
        let quality: MosaicQuality = light ? .light : .full
        if quality != renderer.quality {
            renderer.quality = quality
            pendingFrames = max(pendingFrames, 1)
            refreshPacing()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MosaicSurface is created in code")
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
        if let screenChange {
            NotificationCenter.default.removeObserver(screenChange)
            self.screenChange = nil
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
        screenChange = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.matchDisplay() }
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
        matchDisplay()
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
        let scale = min(window?.backingScaleFactor ?? 2, 2)
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        guard size != metalLayer.drawableSize else { return }
        metalLayer.drawableSize = size
        metalLayer.contentsScale = scale
        renderer?.tile = Float(Self.tilePoints * scale)
        pendingFrames = max(pendingFrames, 2)
        refreshPacing()
    }

    private var isVisible: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor
    }

    private var isFlowing: Bool { isPlaying && !reduceMotion }

    private func refreshPacing() {
        guard let link, let renderer else { return }
        let wanted = isVisible && (isFlowing || renderer.isTransitioning || pendingFrames > 0)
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
        for token in [occlusion, screenChange].compactMap(\.self) {
            NotificationCenter.default.removeObserver(token)
        }
        occlusion = nil
        screenChange = nil
        for token in observers {
            NotificationCenter.default.removeObserver(token)
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        observers.removeAll()
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard let renderer else { return }
        let now = update.targetPresentationTimestamp
        let elapsed = lastTimestamp.map { min(0.1, max(0, now - $0)) } ?? 0
        lastTimestamp = now
        let levels = isFlowing ? pulse?.levels(heardAt: now) ?? .rest : .rest
        renderer.levels = levels
        pulsing = levels != .rest
        renderer.still = reduceMotion
        renderer.advance(by: elapsed, flowing: isFlowing)
        let headroom = Float(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1)
        renderer.draw(to: update.drawable, layer: metalLayer, headroom: headroom)
        if pendingFrames > 0 { pendingFrames -= 1 }
        refreshPacing()
    }
}

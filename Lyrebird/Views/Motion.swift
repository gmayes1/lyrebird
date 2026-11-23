import AppKit
import SwiftUI

enum Motion {
    static let swap = Animation.spring(duration: 0.5, bounce: 0.15)
    static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
    static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
    static let move = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.36)
    static let hover = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.15)
    static let stagger = 0.018
    static let staggeredRows = 14

    static func swapTransition(reduce: Bool) -> AnyTransition {
        reduce ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96)),
            removal: .opacity.combined(with: .scale(scale: 1.02))
        )
    }

    static func riseTransition(reduce: Bool) -> AnyTransition {
        reduce ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 8)),
            removal: .opacity.combined(with: .offset(y: -8))
        )
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct Reveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var index: Int
    var shown: Bool

    func body(content: Content) -> some View {
        if index < Motion.staggeredRows {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown || reduce ? 0 : 6)
                .animation(Motion.enter.delay(reduce ? 0 : Double(index) * Motion.stagger), value: shown)
        } else {
            content
        }
    }
}

extension View {
    func reveal(_ index: Int, shown: Bool) -> some View {
        modifier(Reveal(index: index, shown: shown))
    }
}

struct SwapArtwork: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var url: URL?
    var side: CGFloat
    @State private var image: NSImage?
    @State private var shown: URL?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(shown)
                    .transition(Motion.swapTransition(reduce: reduce))
            } else {
                ArtworkView(url: nil, side: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: max(3, side * 0.05)))
        .task(id: url) {
            guard let url else {
                withAnimation(Motion.swap) { image = nil; shown = nil }
                return
            }
            guard let (data, _) = try? await ArtworkCache.session.data(for: ArtworkCache.request(url)),
                  !Task.isCancelled,
                  let loaded = NSImage(data: data)
            else { return }
            withAnimation(Motion.swap) {
                image = loaded
                shown = url
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var accent: Color?
}

struct PlayingRowGlass: View {
    @Environment(\.accent) private var accent

    var body: some View {
        Color.clear
            .glassEffect(.regular.tint(accent?.opacity(0.3)), in: .rect(cornerRadius: 9))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
    }
}

import AppKit
import SwiftUI

enum Motion {
    static let swap = Animation.spring(duration: 0.45, bounce: 0.1)
    static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
    static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
    static let move = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.28)
    static let drawer = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.32)
    static let hover = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.15)
    static let settle = Animation.spring(duration: 0.4, bounce: 0)
    static let staggeredRows = 8

    static func staggerDelay(_ index: Int) -> Double {
        index == 0 ? 0 : 0.03 + 0.022 * Double(index - 1).squareRoot() * 2
    }

    static func swapTransition(reduce: Bool) -> AnyTransition {
        reduce
            ? .opacity
            : .asymmetric(
                insertion: AnyTransition(Swap(scale: 0.96)).animation(swap),
                removal: AnyTransition(Swap(scale: 1.02)).animation(exit)
            )
    }

    static func riseTransition(reduce: Bool) -> AnyTransition {
        reduce
            ? .opacity
            : .asymmetric(
                insertion: AnyTransition(Rise()).animation(enter),
                removal: AnyTransition(Rise()).animation(exit)
            )
    }

    static func panelTransition(edge: Edge, reduce: Bool) -> AnyTransition {
        reduce ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}

struct Rise: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(y: -phase.value * 6)
            .blur(radius: phase.isIdentity ? 0 : 3)
    }
}

struct Swap: Transition {
    var scale: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .scaleEffect(phase.isIdentity ? 1 : scale)
            .blur(radius: phase.isIdentity ? 0 : 6)
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var scale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
    static var pressCard: PressStyle { PressStyle(scale: 0.97) }
}

struct Reveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var index: Int
    var shown: Bool

    func body(content: Content) -> some View {
        let staggered = index < Motion.staggeredRows
        content
            .opacity(shown || !staggered ? 1 : 0)
            .offset(y: shown || reduce || !staggered ? 0 : 6)
            .animation(staggered ? Motion.enter.delay(reduce ? 0 : Motion.staggerDelay(index)) : nil, value: shown)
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
                withAnimation(Motion.swap) {
                    image = nil
                    shown = nil
                }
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

import AppKit
import SwiftUI

// Building blocks of the first-launch intro. Arc-style mechanics (dim desktop → the
// window is revealed out of a small shape → chrome appears), with the app's own
// motif: the three tools unfold like a pocket knife, snap into one block, and that
// block opens up into the onboarding window while the tiles fly to their cards.
// Everything is drawn live and only while the window is open.

/// Steps of the intro, driven by OnboardingController.
enum IntroPhase: Int, Comparable {
    case hidden, folded, fanned, row, snapped, wordmark, revealed

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Fixed positions, so the tiles, the glass block and the reveal share one geometry.
enum IntroLayout {
    static let tile: CGFloat = 96
    static let radius: CGFloat = Theme.radiusOuter
    static let blockWidth: CGFloat = tile * 3 + Theme.gap * 2

    static func blockCenter(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height / 2 - 46)
    }

    static func wordmarkCenter(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height / 2 + 70)
    }

    /// Area of the window that's open: nothing, then the snapped block, then all of it.
    /// Fully revealed it overshoots the window, so the window's own corners clip it.
    static func revealRect(_ phase: IntroPhase, in size: CGSize) -> CGRect {
        let c = blockCenter(in: size)
        switch phase {
        case .hidden, .folded, .fanned, .row:
            return CGRect(x: c.x, y: c.y, width: 0, height: 0)
        case .snapped, .wordmark:
            return CGRect(x: c.x - blockWidth / 2, y: c.y - tile / 2, width: blockWidth, height: tile)
        case .revealed:
            return CGRect(origin: .zero, size: size).insetBy(dx: -12, dy: -12)
        }
    }
}

// MARK: - Shared namespace

private struct IntroNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Lets the welcome page's icons pick up where the intro tiles end.
    var introNamespace: Namespace.ID? {
        get { self[IntroNamespaceKey.self] }
        set { self[IntroNamespaceKey.self] = newValue }
    }
}

extension View {
    @ViewBuilder func introMatch(_ tool: ToolIcon.Tool, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: tool, in: namespace)
        } else {
            self
        }
    }
}

// MARK: - Stage

/// Tiles and wordmark, drawn above the (still hidden) window content.
struct IntroStage: View {
    let phase: IntroPhase
    let size: CGSize
    @Environment(\.introNamespace) private var namespace

    private let tools: [ToolIcon.Tool] = [.notch, .clipboard, .field]

    var body: some View {
        ZStack {
            tiles.position(IntroLayout.blockCenter(in: size))
            Wordmark(shown: phase >= .wordmark).position(IntroLayout.wordmarkCenter(in: size))
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// Positions come from the HStack's spacing (layout, not offsets), so the matched
    /// geometry knows where each tile really is when the hand-off to the cards starts.
    private var tiles: some View {
        HStack(spacing: spacing) {
            ForEach(tools, id: \.self) { tool in
                ToolGlyph(tool: tool, radii: radii(tool))
                    .introMatch(tool, in: namespace)
                    .frame(width: IntroLayout.tile, height: IntroLayout.tile)
                    // Pivot below the stack, like the rivet of a pocket knife.
                    .rotationEffect(.degrees(rotation(tool)), anchor: UnitPoint(x: 0.5, y: 2.1))
                    .zIndex(tool == .field ? 2 : tool == .clipboard ? 1 : 0)
            }
        }
        .scaleEffect(phase >= .row ? 1 : 0.86)
        .opacity(phase >= .folded ? 1 : 0)
        .blur(radius: phase >= .folded ? 0 : 12)
    }

    private var spacing: CGFloat {
        switch phase {
        case .hidden, .folded, .fanned: -IntroLayout.tile // stacked on top of each other
        case .row: 30
        case .snapped, .wordmark, .revealed: Theme.gap
        }
    }

    private func rotation(_ tool: ToolIcon.Tool) -> Double {
        switch phase {
        case .hidden, .folded:
            switch tool {
            case .notch: -5
            case .clipboard: -1.5
            case .field: 3
            }
        case .fanned:
            switch tool {
            case .notch: -26
            case .clipboard: 0
            case .field: 26
            }
        default: 0
        }
    }

    /// Separate, softly rounded tiles first, one block with shared inner corners after the snap.
    private func radii(_ tool: ToolIcon.Tool) -> RectangleCornerRadii {
        let outer = IntroLayout.radius
        let inner = Theme.radiusBlock
        guard phase >= .snapped else {
            let r = outer
            return RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r)
        }
        let left = tool == .notch ? outer : inner
        let right = tool == .field ? outer : inner
        return RectangleCornerRadii(topLeading: left, bottomLeading: left, bottomTrailing: right, topTrailing: right)
    }
}

/// "OpenSwissknife" + tagline. White, because it sits on the dimmed desktop.
private struct Wordmark: View {
    let shown: Bool

    var body: some View {
        VStack(spacing: 10) {
            StaggerText(text: "OpenSwissknife", size: 44, active: shown)
            Text("Your Mac, a little sharper.")
                .font(.system(size: 16))
                .opacity(shown ? 0.65 : 0)
                .offset(y: shown ? 0 : 6)
                .animation(.easeOut(duration: 0.6).delay(shown ? 0.45 : 0), value: shown)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Live gradient

/// Slowly drifting colour fields in the app's palette, behind the glass.
/// Replaces Arc's looping gradient video: 20 fps (the drift is slow), paused when the
/// window is in the background or "Reduce motion" is on.
struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme
    /// Inactive = window not in front: freeze the gradient, it costs nothing then.
    @Environment(\.controlActiveState) private var activeState
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private struct Blob {
        let color: NSColor
        let radius: CGFloat
        let speed: Double
        let phase: Double
    }

    private let blobs = [
        Blob(color: Theme.accent, radius: 0.55, speed: 0.11, phase: 0),
        Blob(color: NSColor(hex: 0x5DCAA5), radius: 0.5, speed: 0.09, phase: 2.1),
        Blob(color: NSColor(hex: 0xEF9F27), radius: 0.42, speed: 0.13, phase: 4.2),
        Blob(color: NSColor(hex: 0x7F77DD), radius: 0.48, speed: 0.07, phase: 5.5),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion || activeState == .inactive)) { timeline in
            let t: Double = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in draw(in: &context, size: size, time: t) }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let strength: Double = scheme == .dark ? 0.26 : 0.34
        let longest: CGFloat = max(size.width, size.height)
        for blob in blobs {
            let dx: Double = 0.5 + 0.38 * sin(t * blob.speed + blob.phase)
            let dy: Double = 0.5 + 0.38 * cos(t * blob.speed * 0.83 + blob.phase * 1.3)
            let center = CGPoint(x: size.width * dx, y: size.height * dy)
            let r: CGFloat = longest * blob.radius
            let color = Color(nsColor: blob.color)
            let gradient = Gradient(colors: [color.opacity(strength), color.opacity(0)])
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            context.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: r)
            )
        }
    }
}

// MARK: - Text

/// Headline that builds itself letter by letter: each character rises a little,
/// sharpens and fades in. Kept gentle on purpose; only the wordmark and the very
/// first headline use it.
struct StaggerText: View {
    let text: String
    var size: CGFloat = 34
    var active = true

    @State private var shown = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, character in
                Text(String(character))
                    .opacity(shown ? 1 : 0)
                    .blur(radius: shown ? 0 : 5)
                    .offset(y: shown ? 0 : size * 0.3)
                    .animation(shown ? .spring(duration: 0.7, bounce: 0.1).delay(Double(index) * 0.026) : nil, value: shown)
            }
        }
        .font(.system(size: size, weight: .medium))
        .tracking(-1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .onAppear { if active { shown = true } }
        .onChange(of: active) { _, isActive in shown = isActive }
    }
}

/// Fades content in once `active` turns true (and on every appear after that) – a plain,
/// smooth fade, no movement. Resets without animation when `active` turns false, e.g. for a replay.
struct Rise: ViewModifier {
    let active: Bool
    var delay: Double = 0
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear { if active { show() } }
            .onChange(of: active) { _, isActive in
                if isActive {
                    show()
                } else {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { shown = false }
                }
            }
    }

    private func show() {
        withAnimation(.easeOut(duration: 0.45).delay(delay)) { shown = true }
    }
}

extension View {
    func rise(_ active: Bool, delay: Double = 0) -> some View {
        modifier(Rise(active: active, delay: delay))
    }
}

// MARK: - Dim layer

/// Darkens the desktop behind the onboarding while the intro plays.
/// Click-through, and leaves the menu bar visible.
final class DimWindow: NSWindow {
    init(screen: NSScreen) {
        var frame = screen.frame
        frame.size.height -= screen.frame.maxY - screen.visibleFrame.maxY // keep the menu bar
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .black
        alphaValue = 0
        ignoresMouseEvents = true
        hasShadow = false
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    func fade(to alpha: CGFloat, duration: TimeInterval, completion: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }
}

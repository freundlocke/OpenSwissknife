import AppKit
import EventKit
import SwiftUI

// MARK: - Haptics

/// Force Touch trackpad feedback. macOS only plays it while a finger rests on the
/// trackpad, so it's a bonus, never the only signal.
enum Haptics {
    static func tap() { perform(.alignment) }
    static func thud() { perform(.levelChange) }
    static func soft() { perform(.generic) }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

// MARK: - Window

/// Titled window whose glass fills everything, title bar included, used for
/// onboarding and settings. An empty unified toolbar gives the title bar its taller
/// height, so the window buttons sit inside the glass with an even inset instead of
/// floating above the content.
final class GlassWindow: NSWindow {
    /// Height of the title bar area the content has to leave free for the window buttons.
    static let chromeHeight: CGFloat = 52

    /// `glass: false` when the content draws its own background (the onboarding reveal).
    init<Content: View>(size: NSSize, title: String, glass: Bool = true, @ViewBuilder content: () -> Content) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        toolbar = NSToolbar(identifier: "glass")
        toolbarStyle = .unified
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        let host = NSHostingView(rootView: content()
            .frame(width: size.width, height: size.height)
            .background { if glass { GlassBackground() } }
            .foregroundStyle(Theme.text)
            .modifier(AccentTint())
            .ignoresSafeArea())
        host.sizingOptions = []
        contentView = host
        setContentSize(size)
        center()
    }

    /// During the intro the window is just content: no shadow, no window buttons.
    func setIntroChrome(_ intro: Bool) {
        hasShadow = !intro
        standardWindowButton(.closeButton)?.isHidden = intro
        invalidateShadow()
    }

    func center(on screen: NSScreen) {
        let visible = screen.visibleFrame
        setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    }

    /// Accessory apps have to activate themselves before a window can take focus.
    /// macOS may refuse the activation (cooperative activation since macOS 14, e.g. when
    /// launched in the background); the window still comes to the front visibly.
    func present() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }
}

/// Tints switches, pickers and text cursors with the accent colour – and follows a change
/// live, because the modifier's body reads the observable accent.
struct AccentTint: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(Theme.accentColor)
    }
}

// MARK: - Tiles and buttons

struct Tile<Content: View>: View {
    var padding: CGFloat = Theme.tilePadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusTile, style: .continuous))
    }
}

/// Segmented choice in the app's own style. The system segmented picker sized itself wrong
/// under Liquid Glass and stuck out of its tile; this one is exactly as wide as its options.
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Text(label(option))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .foregroundStyle(selected ? Theme.onSelection : Theme.text)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: Theme.radiusBlock - 3, style: .continuous)
                                .fill(Theme.selection)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy(duration: 0.22)) { selection = option } }
            }
        }
        // 3 pt inside the control, so the corners stay concentric.
        .padding(3)
        .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous))
        .fixedSize()
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .foregroundStyle(prominent ? Theme.textInverse : Theme.text)
            .background(prominent ? Theme.text : Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusBlock))
    }
}

/// Title (and an optional line of detail) on the left, a switch flush right.
struct SwitchRow: View {
    let title: String
    var detail: String?
    var titleSize: CGFloat = 14
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: titleSize, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: titleSize - 2))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillProminent: PillButtonStyle { PillButtonStyle(prominent: true) }
}

/// Small green "done" label.
struct DonePill: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark")
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .foregroundStyle(Theme.onSolid(Theme.accent))
            .background(Color(nsColor: Theme.accent), in: RoundedRectangle(cornerRadius: Theme.radiusBlock))
            .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

/// Square icon tile in the app's three tool colours.
struct ToolIcon: View {
    enum Tool: Hashable { case notch, clipboard, field }
    let tool: Tool
    var size: CGFloat = 44

    var body: some View {
        ToolGlyph(tool: tool).frame(width: size, height: size)
    }
}

/// The tool tile without a fixed size: it fills whatever it's given and scales its
/// symbol and corners along. That lets the intro tiles morph into the onboarding icons.
struct ToolGlyph: View {
    let tool: ToolIcon.Tool
    /// nil = corners proportional to the size (app-icon look).
    var radii: RectangleCornerRadii?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let r = side * 0.28
            UnevenRoundedRectangle(
                cornerRadii: radii ?? RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r),
                style: .continuous
            )
            .fill(background)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.42, weight: .medium))
                    .foregroundStyle(foreground)
            }
        }
    }

    private var symbol: String {
        switch tool {
        case .notch: "rectangle.topthird.inset.filled"
        case .clipboard: "doc.on.clipboard"
        case .field: "square.grid.2x2.fill"
        }
    }

    private var background: Color {
        switch tool {
        case .notch: .black
        case .clipboard: Theme.text
        case .field: Color(nsColor: Theme.accent)
        }
    }

    private var foreground: Color {
        switch tool {
        case .notch: .white
        case .clipboard: Theme.textInverse
        case .field: Theme.onSolid(Theme.accent)
        }
    }
}

// MARK: - Hover lift

extension View {
    /// The tile rises a little with a soft shadow while the pointer is over it.
    func hoverLift(cornerRadius: CGFloat = Theme.radiusTile, enabled: Bool = true, subtle: Bool = false) -> some View {
        modifier(HoverLift(cornerRadius: cornerRadius, enabled: enabled, subtle: subtle))
    }
}

struct HoverLift: ViewModifier {
    let cornerRadius: CGFloat
    let enabled: Bool
    /// Notch tiles: a hint of lift instead of the full effect.
    var subtle = false
    @State private var hovering = false

    func body(content: Content) -> some View {
        let lifted = hovering && enabled
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay { shape.fill(Theme.hoverSheen).opacity(lifted ? (subtle ? 0.5 : 1) : 0).allowsHitTesting(false) }
            .background { LiftShadow(cornerRadius: cornerRadius, lifted: lifted, subtle: subtle) }
            .scaleEffect(lifted ? (subtle ? 1.006 : 1.015) : 1)
            .offset(y: lifted ? (subtle ? -1 : -2) : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.78), value: lifted)
            // After the offset, so the hover zone itself doesn't move with the tile.
            .background(HoverTracker { hovering = $0 })
            .zIndex(lifted ? 1 : 0)
    }
}

/// Shadow drawn only outside the tile: the tiles are translucent, a plain shadow would
/// shine through them and darken the tile itself.
private struct LiftShadow: View {
    let cornerRadius: CGFloat
    let lifted: Bool
    var subtle = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.black)
            .shadow(color: Theme.liftShadow, radius: lifted ? (subtle ? 7 : 12) : 2, y: lifted ? (subtle ? 3 : 6) : 0)
            .opacity(lifted ? (subtle ? 0.6 : 1) : 0)
            .mask { OutsideOf(cornerRadius: cornerRadius).fill(style: FillStyle(eoFill: true)) }
            .allowsHitTesting(false)
    }
}

/// A generous frame around a rounded rect with the rect itself cut out (even-odd fill).
private struct OutsideOf: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -48, dy: -48))
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: .continuous)
        return path
    }
}

/// Hover via its own tracking area. SwiftUI's onHover stays silent in panels of an app
/// that isn't active – and this menu-bar app almost never is.
struct HoverTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onChange = onChange
    }

    final class TrackingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var area: NSTrackingArea?
        private var inside = false

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            self.area = area
        }

        override func mouseEntered(with event: NSEvent) { set(true) }
        override func mouseExited(with event: NSEvent) { set(false) }

        /// A panel that closes under the pointer sends no exit, so re-check whenever the
        /// window is shown or hidden.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return set(false) }
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window
            )
        }

        @objc private func visibilityChanged() {
            guard let window, window.occlusionState.contains(.visible) else { return set(false) }
            let mouse = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            set(bounds.contains(mouse))
        }

        private func set(_ value: Bool) {
            guard value != inside else { return }
            inside = value
            onChange?(value)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil } // never steals clicks
    }
}

// MARK: - Permissions

/// One row per EventKit permission, shared by onboarding and settings.
struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let status: EKAuthorizationStatus
    let settingsAnchor: String
    let request: () -> Void

    var body: some View {
        Tile {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .frame(width: 36, height: 36)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.radiusBlock))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                switch status {
                case .fullAccess:
                    DonePill(text: "Connected")
                case .notDetermined:
                    Button("Allow", action: request).buttonStyle(.pillProminent)
                default:
                    Button("Enable in System Settings") { openPrivacySettings(settingsAnchor) }
                        .buttonStyle(.pill)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: status)
    }
}

func openPrivacySettings(_ anchor: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Pomodoro settings

struct PomodoroSettingsView: View {
    @Bindable var pomodoro: PomodoroTimer

    var body: some View {
        VStack(spacing: Theme.gap) {
            row("Focus", value: $pomodoro.focusMinutes, range: 5...120, step: 5, unit: "min")
            row("Break", value: $pomodoro.shortBreakMinutes, range: 1...30, step: 1, unit: "min")
            row("Long break", value: $pomodoro.longBreakMinutes, range: 5...60, step: 5, unit: "min")
            row("Long break after", value: $pomodoro.roundsUntilLongBreak, range: 1...8, step: 1, unit: roundsUnit(pomodoro.roundsUntilLongBreak))
        }
    }

    private func roundsUnit(_ rounds: Int) -> String { rounds == 1 ? "round" : "rounds" }

    private func row(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, unit: String) -> some View {
        Tile {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text("\(value.wrappedValue) \(unit)")
                    .font(.system(size: 14, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Stepper("", value: value, in: range, step: step).labelsHidden()
            }
        }
    }
}

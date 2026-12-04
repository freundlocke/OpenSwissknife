import AppKit
import Observation
import SwiftUI

/// Design tokens from the Figma file (Color collection, Light/Dark).
enum Theme {
    static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: dynamicNS(light, dark))
    }

    static func dynamicNS(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    // Colours
    static let tile = dynamic(NSColor(hex: 0x1B2414, alpha: 0.06), NSColor(white: 1, alpha: 0.07))
    static let text = dynamic(NSColor(hex: 0x1B2414), NSColor(hex: 0xEDEDE6))
    static let textSecondary = dynamic(NSColor(hex: 0x1B2414, alpha: 0.5), NSColor(hex: 0xEDEDE6, alpha: 0.5))
    static let textInverse = dynamic(NSColor(hex: 0xF0EFEA), NSColor(hex: 0x0E0F0C))
    /// Selected card / tab. Inverted in light mode; in dark mode a brighter tint
    /// instead of a white slab, so it doesn't glare.
    static let selection = dynamic(NSColor(hex: 0x1B2414), NSColor(white: 1, alpha: 0.2))
    static let onSelection = dynamic(NSColor(hex: 0xF0EFEA), NSColor(hex: 0xEDEDE6))
    /// Hover lift: a touch of light on the tile, a soft shadow below it.
    static let hoverSheen = dynamic(NSColor(white: 1, alpha: 0.3), NSColor(white: 1, alpha: 0.05))
    static let liftShadow = dynamic(NSColor(white: 0, alpha: 0.16), NSColor(white: 0, alpha: 0.4))
    static let notchShadow = dynamic(NSColor(white: 0, alpha: 0.2), NSColor(white: 0, alpha: 0.5))
    static let alert = Color(nsColor: NSColor(hex: 0xE24B4A))
    /// The user's accent colour (Settings → Look): highlighted tiles, done states, switches,
    /// and timeboxes until the "Timebox" calendar exists. Views that read it redraw when it changes.
    @MainActor static var accent: NSColor { Accent.shared.color }
    @MainActor static var accentColor: Color { Color(nsColor: Accent.shared.color) }

    // Glass: the tint keeps text readable on any wallpaper, light enough that the
    // desktop still shines through.
    static let glassTint = dynamicNS(NSColor(hex: 0xF0EFEA, alpha: 0.5), NSColor(hex: 0x0E0F0C, alpha: 0.46))
    static let liquidGlassTint = dynamicNS(NSColor(hex: 0xF0EFEA, alpha: 0.38), NSColor(hex: 0x0E0F0C, alpha: 0.38))

    // Spacing. Corners are concentric: outer radius = inner radius + the inset between them.
    static let gap: CGFloat = 6
    static let inset: CGFloat = 10
    static let tilePadding: CGFloat = 14
    static let radiusTile: CGFloat = 16
    static let radiusOuter: CGFloat = radiusTile + inset // 26
    static let radiusBlock: CGFloat = 10
    /// Segments inside a tile with `gap`-ish padding (tabs).
    static let radiusSegment: CGFloat = radiusTile - 4

    // Calendar colours come live from EventKit; these derive fill and text from them.
    static func calendarFill(_ base: NSColor) -> Color {
        dynamic(base.withAlphaComponent(0.28), base.withAlphaComponent(0.38))
    }

    static func calendarText(_ base: NSColor) -> Color {
        dynamic(base.blended(withFraction: 0.6, of: .black) ?? base, base.blended(withFraction: 0.75, of: .white) ?? base)
    }

    static func onSolid(_ base: NSColor) -> Color {
        base.luminance > 0.55 ? Color(nsColor: base.blended(withFraction: 0.8, of: .black) ?? .black) : .white
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    var luminance: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}

/// Accent colour, saved as hex. Observable, so everything tinted with it follows a change live.
@MainActor
@Observable
final class Accent {
    static let shared = Accent()
    static let defaultHex: UInt32 = 0x007CE2
    static let presets: [(name: String, hex: UInt32)] = [
        ("Blue", 0x007CE2), ("Mint", 0x3FBF94), ("Violet", 0x7B61FF),
        ("Pink", 0xE5509A), ("Orange", 0xF0802A), ("Graphite", 0x5F6670),
    ]

    var hex: UInt32 {
        didSet { UserDefaults.standard.set(Int(hex), forKey: "accentColor") }
    }

    var color: NSColor { NSColor(hex: hex) }

    private init() {
        hex = (UserDefaults.standard.object(forKey: "accentColor") as? Int).map { UInt32($0) } ?? Self.defaultHex
    }
}

extension NSColor {
    /// sRGB hex value, for storing picked colours.
    var hexValue: UInt32 {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        let r = UInt32((c.redComponent * 255).rounded()) & 0xFF
        let g = UInt32((c.greenComponent * 255).rounded()) & 0xFF
        let b = UInt32((c.blueComponent * 255).rounded()) & 0xFF
        return r << 16 | g << 8 | b
    }
}

// MARK: - Glass

/// Behind-window blur for macOS 14/15. The system compositor does the work.
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Liquid Glass (macOS 26+). Rendered by the compositor like the blur, so it costs
/// nothing while the surface stands still.
@available(macOS 26.0, *)
private struct LiquidGlassView: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.tintColor = Theme.liquidGlassTint
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.cornerRadius = cornerRadius
    }
}

/// Glass surface used by every panel and window. Liquid Glass where available,
/// otherwise blur + tint + a faint rim of light.
/// `cornerRadius` 0 = the window's own corners clip it.
struct GlassBackground: View {
    var cornerRadius: CGFloat = 0

    var body: some View {
        if #available(macOS 26.0, *) {
            LiquidGlassView(cornerRadius: cornerRadius)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                VisualEffectView()
                Color(nsColor: Theme.glassTint)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
        }
    }
}

// MARK: - Formatting

enum Format {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return f
    }()

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        return "\(s / 86400)d"
    }
}

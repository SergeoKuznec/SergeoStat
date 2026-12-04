import SwiftUI
import AppKit

// Background of the bar and the panel. All dark, so the muted labels and charts stay readable on each.
enum BarColor: String, CaseIterable {
    case black, graphite, navy, blue, green, burgundy, purple
    private static let key = "barColor"
    static var current: BarColor {
        get { UserDefaults.standard.string(forKey: key).flatMap(BarColor.init) ?? .black }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { rawValue.capitalized }
    private var rgb: (Double, Double, Double) {
        switch self {
        case .black: (0, 0, 0)
        case .graphite: (0.17, 0.17, 0.18)
        case .navy: (0.05, 0.09, 0.20)
        case .blue: (0.04, 0.19, 0.37)
        case .green: (0.04, 0.21, 0.14)
        case .burgundy: (0.27, 0.05, 0.10)
        case .purple: (0.18, 0.09, 0.33)
        }
    }
    var color: Color { Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2) }
    var nsColor: NSColor { NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1) }
}

// Colour of the readings. Yellow, orange, red and pink are left out: warnings use that range.
enum TextColor: String, CaseIterable {
    case white, gray, green, mint, cyan, blue, lavender
    private static let key = "textColor"
    static var current: TextColor {
        get { UserDefaults.standard.string(forKey: key).flatMap(TextColor.init) ?? .white }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { self == .gray ? "Light gray" : rawValue.capitalized }
    private var rgb: (Double, Double, Double) {
        switch self {
        case .white: (1, 1, 1)
        case .gray: (0.85, 0.85, 0.85)
        case .green: (0.40, 0.93, 0.47)
        case .mint: (0.60, 0.96, 0.84)
        case .cyan: (0.42, 0.87, 1)
        case .blue: (0.58, 0.74, 1)
        case .lavender: (0.80, 0.72, 1)
        }
    }
    var color: Color { Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2) }
    var nsColor: NSColor { NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1) }
}

// The process name next to RAM during a warning widens the bar over the menu bar icons, so it is opt-in.
enum OffenderName {
    private static let key = "showOffender"
    static var isShown: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// "No alerts", on by default: the bar stays a plain bar. Off, it changes colour, wobbles and may name a process.
// A Mac with little memory can sit in a warning for hours, so the effects are opt-in.
enum Alerts {
    private static let key = "noAlerts"
    static var muted: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// Round colour sample for a menu item; the outline keeps black and white visible on any menu.
func swatch(_ color: NSColor) -> NSImage {
    NSImage(size: NSSize(width: 13, height: 13), flipped: false) { rect in
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        color.setFill()
        circle.fill()
        NSColor.secondaryLabelColor.setStroke()
        circle.stroke()
        return true
    }
}

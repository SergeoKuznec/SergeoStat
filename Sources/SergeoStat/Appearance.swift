import SwiftUI
import AppKit

// Background of the bar and the panel. All dark except white glass, which turns the readings dark.
// The glasses are a tint over a blur of whatever is behind the window; "edge" and "white" add GlassFinish.
enum BarColor: String, CaseIterable {
    case black, graphite, navy, blue, green, burgundy, purple, glass, glassEdge, glassWhite
    private static let key = "barColor"
    static var current: BarColor {
        get { UserDefaults.standard.string(forKey: key).flatMap(BarColor.init) ?? .black }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String {
        switch self {
        case .glassEdge: "Glass edge"
        case .glassWhite: "Glass white"
        default: rawValue.capitalized
        }
    }
    var isGlass: Bool { self == .glass || self == .glassEdge || self == .glassWhite }
    var hasRim: Bool { self == .glassEdge || self == .glassWhite }
    var isLight: Bool { self == .glassWhite }
    private var rgb: (Double, Double, Double) {
        switch self {
        case .black, .glass, .glassEdge: (0, 0, 0)
        case .graphite: (0.17, 0.17, 0.18)
        case .navy: (0.05, 0.09, 0.20)
        case .blue: (0.04, 0.19, 0.37)
        case .green: (0.04, 0.21, 0.14)
        case .burgundy: (0.27, 0.05, 0.10)
        case .purple: (0.18, 0.09, 0.33)
        case .glassWhite: (1, 1, 1)
        }
    }
    static let opacityRange = 0.1...1.0
    var defaultOpacity: Double {
        switch self {
        case .glass: 0.6
        case .glassEdge: 0.32
        case .glassWhite: 0.42
        default: 1
        }
    }
    // Each colour remembers its own setting of the slider.
    private var opacityKey: String { "opacity.\(rawValue)" }
    var opacity: Double {
        let stored = UserDefaults.standard.object(forKey: opacityKey) as? Double ?? defaultOpacity
        return min(Self.opacityRange.upperBound, max(Self.opacityRange.lowerBound, stored))
    }
    func setOpacity(_ value: Double) { UserDefaults.standard.set(value, forKey: opacityKey) }
    func resetOpacity() { UserDefaults.standard.removeObject(forKey: opacityKey) }
    func color(opacity: Double) -> Color { Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2, opacity: opacity) }
    // A see-through background of any colour gets frosted glass behind it.
    func blurs(opacity: Double) -> Bool { isGlass || opacity < 1 }
    // How much of the system material stays: all of it for Glass as shipped, less as the slider goes down.
    func density(opacity: Double) -> Double { self == .glass ? min(1, opacity / defaultOpacity) : 0 }
    // Menu sample; the glasses show see-through.
    var nsColor: NSColor {
        switch self {
        case .glass: NSColor(white: 0.25, alpha: 0.65)
        case .glassEdge: NSColor(white: 0.1, alpha: 0.75)
        case .glassWhite: NSColor(white: 0.95, alpha: 0.75)
        default: NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        }
    }
    // White glass needs dark readings, whatever text colour is chosen.
    func ink(_ text: TextColor) -> Color { isLight ? Color(white: 0.08) : text.color }
    // The see-through glasses let a busy background show: a halo keeps the readings legible on it.
    func hasHalo(opacity: Double) -> Bool { hasRim || opacity < 0.6 }
    var halo: Color { isLight ? .white.opacity(0.9) : .black.opacity(0.75) }
}

// A colour with a darker twin for white glass; the views set the colour scheme to match their background.
func adaptive(_ dark: (Double, Double, Double), _ light: (Double, Double, Double)) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? light : dark
        return NSColor(srgbRed: value.0, green: value.1, blue: value.2, alpha: 1)
    })
}

// Keeps the Mac's own screen black, to match its notch, while other monitors take the chosen bar colour.
// Each side of the notch only as wide as what it holds, instead of two equal sides.
enum FittedBar {
    private static let key = "fittedBar"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// The bar on the main screen alone. Without a built-in screen (lid closed, desktop Mac) it is the main display of
// macOS, which NSScreen lists first, so the bar never vanishes.
enum MainScreenOnly {
    private static let key = "mainScreenOnly"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static func pick<Screen>(_ screens: [Screen], isBuiltIn: (Screen) -> Bool) -> [Screen] {
        guard isOn else { return screens }
        return screens.first(where: isBuiltIn).map { [$0] } ?? Array(screens.prefix(1))
    }
}

// Readings closer together on the main screen, with pale lines between them and narrower wings.
enum CompactBar {
    private static let key = "compactBar"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

enum MainScreenBlack {
    private static let key = "mainScreenBlack"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// How large the bar's readings are written; the bar keeps its height, and grows only in width.
enum BarTextSize: String, CaseIterable {
    case small, normal, large
    private static let key = "barTextSize"
    static var current: BarTextSize {
        get { UserDefaults.standard.string(forKey: key).flatMap(BarTextSize.init) ?? .normal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { rawValue.capitalized }
    var points: CGFloat { self == .small ? 10 : self == .large ? 13 : 11 }
}

// A sign at the end of the bar on a notched screen: a click takes all readings left of the notch for a few
// seconds, to reach the menu bar icons under the right side. On unless turned off.
enum ClearArrow {
    private static let key = "clearArrow"
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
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

// Watts the Mac is using, next to RAM in the bar. Off by default: the panel already shows it.
enum PowerReading {
    private static let key = "showPower"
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

// The slider under Bar color → Opacity, with its percentage.
final class OpacitySlider: NSView {
    private let slider: NSSlider
    private let percentLabel = NSTextField(labelWithString: "")
    private let changed: (Double) -> Void

    init(value: Double, changed: @escaping (Double) -> Void) {
        let range = BarColor.opacityRange
        slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        self.changed = changed
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
        slider.frame = NSRect(x: 14, y: 4, width: 150, height: 20)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(moved)
        slider.setAccessibilityLabel("Bar opacity")
        percentLabel.frame = NSRect(x: 168, y: 6, width: 42, height: 16)
        percentLabel.alignment = .right
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        addSubview(slider)
        addSubview(percentLabel)
        show(value)
    }
    required init?(coder: NSCoder) { nil }

    private func show(_ value: Double) { percentLabel.stringValue = "\(Int((value * 100).rounded()))%" }

    @objc private func moved() {
        show(slider.doubleValue)
        changed(slider.doubleValue)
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

// Blur behind the window, cut to the outline of the view drawn over it. SwiftUI clipping does not reach this blur.
final class GlassView: NSVisualEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        // The panels never become key; without this the blur would stay in its flat inactive look.
        state = .active
        appearance = NSAppearance(named: .vibrantDark)
    }
    required init?(coder: NSCoder) { nil }
    var isLight = false {
        didSet { if isLight != oldValue { appearance = NSAppearance(named: isLight ? .vibrantLight : .vibrantDark) } }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var outline: CGPath?

    // See-through frost: less blur and none of the material's own paint, so only our tint dims the background.
    // The layers are AppKit internals; if their names change, the glass just stays as dense as the system draws it.
    // 1 is the material as AppKit draws it, 0 the clearest frost.
    var density = 1.0 { didSet { frost() } }
    private var frosted = false
    private var systemBlur: Double?
    // White glass is a touch more matte than the dark ones.
    private var clearBlur: Double { isLight ? 22 : 12 }

    override func updateLayer() {
        super.updateLayer()
        frost()
    }

    private func frost() {
        // A glass that was never thinned is left exactly as AppKit built it.
        guard density < 1 || frosted else { return }
        var layers = layer?.sublayers ?? []
        while let next = layers.popLast() {
            layers += next.sublayers ?? []
            switch next.name {
            case "fill", "tone":
                next.isHidden = density == 0
                next.opacity = Float(density)
                frosted = true
            case "backdrop":
                // Writing a key path through a missing filter raises an exception: look for the filter first.
                let blur = next.filters?.compactMap { $0 as? NSObject }.first { $0.value(forKey: "name") as? String == "gaussianBlur" }
                guard let blur, let radius = blur.value(forKey: "inputRadius") as? Double else { break }
                let system = systemBlur ?? radius
                systemBlur = system
                next.setValue(clearBlur + (system - clearBlur) * density, forKeyPath: "filters.gaussianBlur.inputRadius")
                frosted = true
            default: break
            }
        }
        // Back at full density everything is restored.
        if density >= 1 { frosted = false }
    }

    func cut<S: Shape>(to shape: S, size: NSSize) {
        frame = NSRect(origin: .zero, size: size)
        // AppKit may rebuild its layers at any time; this runs on every sample.
        frost()
        // Called on every sample and wobble frame: draw a new mask only when the outline changes.
        let path = shape.path(in: CGRect(origin: .zero, size: size)).cgPath
        guard path != outline else { return }
        outline = path
        maskImage = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
    }
}

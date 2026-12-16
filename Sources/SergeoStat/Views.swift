import SwiftUI
import AppKit

let muted=adaptive((0.66,0.66,0.66),(0.28,0.28,0.30))
let chartBlue=adaptive((0.45,0.78,1),(0,0.38,0.75))
let chartViolet=adaptive((0.7,0.61,1),(0.38,0.24,0.78))
let chartGreen=adaptive((0.4,0.85,0.68),(0,0.46,0.32))
// Grid lines, separators and tracks: light on dark backgrounds, dark on white glass.
let hairline=Color.primary.opacity(0.09)
// Warning tint for single values in the panel.
func statusColor(_ level:Int, normal:Color) -> Color { level==2 ? adaptive((1,0.45,0.40),(0.72,0.04,0.04)) : level==1 ? adaptive((1,0.72,0.28),(0.62,0.33,0)) : normal }
struct NotchShape: Shape {
    var radius:CGFloat=12
    // Open outline for the glass rim: no line along the screen edge, nor along the bottom when the panel hangs there.
    var rim=false
    func path(in r:CGRect) -> Path { var p=Path();p.move(to:CGPoint(x:0,y:0));if rim { p.move(to:CGPoint(x:r.maxX,y:0)) } else { p.addLine(to:CGPoint(x:r.maxX,y:0)) };p.addLine(to:CGPoint(x:r.maxX,y:r.maxY-radius));p.addQuadCurve(to:CGPoint(x:r.maxX-radius,y:r.maxY),control:CGPoint(x:r.maxX,y:r.maxY));if rim && radius == 0 { p.move(to:CGPoint(x:radius,y:r.maxY)) } else { p.addLine(to:CGPoint(x:radius,y:r.maxY)) };p.addQuadCurve(to:CGPoint(x:0,y:r.maxY-radius),control:CGPoint(x:0,y:r.maxY));if rim { p.addLine(to:CGPoint(x:0,y:0)) } else { p.closeSubpath() };return p }
}
// Top corners flow outwards into the screen edge; the bottom corners stay rounded.
struct FlaredShape: Shape {
    let flare: CGFloat
    var radius: CGFloat = 14
    // With the panel open the wings run straight down into its sides.
    var attached = false
    var rim = false
    // Attached wings reach the body this far above the bottom, where the panel's shoulders take the edge over.
    var drop: CGFloat = 0
    func path(in r: CGRect) -> Path {
        let w = r.maxX, h = r.maxY, corner = min(radius, h / 2)
        if attached {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: 0))
            if rim { p.move(to: CGPoint(x: w, y: 0)) } else { p.addLine(to: CGPoint(x: w, y: 0)) }
            let join = h - drop
            p.addCurve(to: CGPoint(x: w - flare, y: join), control1: CGPoint(x: w - flare * 0.6, y: 0), control2: CGPoint(x: w - flare, y: join * 0.4))
            p.addLine(to: CGPoint(x: w - flare, y: h))
            if rim { p.move(to: CGPoint(x: flare, y: h)) } else { p.addLine(to: CGPoint(x: flare, y: h)) }
            p.addLine(to: CGPoint(x: flare, y: join))
            p.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: flare, y: join * 0.4), control2: CGPoint(x: flare * 0.6, y: 0))
            if !rim { p.closeSubpath() }
            return p
        }
        // The wing meets the bottom corner at a slant; matching tangents keep the outline smooth.
        let end = h - corner, lean = (h * 0.7 - corner) / 2
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        if rim { p.move(to: CGPoint(x: w, y: 0)) } else { p.addLine(to: CGPoint(x: w, y: 0)) }
        p.addCurve(to: CGPoint(x: w - flare, y: end), control1: CGPoint(x: w - flare * 0.5, y: 0), control2: CGPoint(x: w - flare + lean, y: h * 0.3))
        p.addQuadCurve(to: CGPoint(x: w - flare - corner * 1.5, y: h), control: CGPoint(x: w - flare - corner * 0.5, y: h))
        p.addLine(to: CGPoint(x: flare + corner * 1.5, y: h))
        p.addQuadCurve(to: CGPoint(x: flare, y: end), control: CGPoint(x: flare + corner * 0.5, y: h))
        p.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: flare - lean, y: h * 0.3), control2: CGPoint(x: flare * 0.5, y: 0))
        if !rim { p.closeSubpath() }
        return p
    }
}
// The panel as a continuation of the bar: square where they meet. A wider panel starts level with the bar's lower edge;
// two concave shoulders reach up beside the bar, and the strip between them is left to the bar itself.
struct PanelShape: Shape {
    // Width of the bar's body above; nil or as wide as the panel means straight sides.
    var neck: CGFloat?
    var radius: CGFloat = 20
    static let fillet: CGFloat = 16
    // The wide panel keeps the step out of the bar short.
    static let wideFillet: CGFloat = 8
    var fillet = PanelShape.fillet
    // Open outline for the glass rim: nothing where the panel meets the bar.
    var rim = false
    static func shoulder(width: CGFloat, neck: CGFloat?) -> CGFloat { neck.map { max(0, (width - $0) / 2) } ?? 0 }
    // Height of the shoulders: how far the panel's window reaches up alongside the bar. Whole points, so no seam shows.
    static func lift(width: CGFloat, neck: CGFloat?, fillet: CGFloat) -> CGFloat {
        let side = shoulder(width: width, neck: neck)
        return side > 0.5 ? min(fillet, side).rounded(.down) : 0
    }
    func path(in r: CGRect) -> Path {
        let w = r.maxX, h = r.maxY, side = Self.shoulder(width: w, neck: neck)
        let f = Self.lift(width: w, neck: neck, fillet: fillet), top = min(Self.fillet, side - f)
        var p = Path()
        if side > 0.5 {
            if rim {
                p.move(to: CGPoint(x: w - side, y: 0))
            } else {
                p.move(to: CGPoint(x: side, y: f))
                p.addLine(to: CGPoint(x: w - side, y: f))
                p.addLine(to: CGPoint(x: w - side, y: 0))
            }
            p.addQuadCurve(to: CGPoint(x: w - side + f, y: f), control: CGPoint(x: w - side, y: f))
            p.addLine(to: CGPoint(x: w - top, y: f))
            p.addQuadCurve(to: CGPoint(x: w, y: f + top), control: CGPoint(x: w, y: f))
        } else {
            p.move(to: CGPoint(x: 0, y: 0))
            if rim { p.move(to: CGPoint(x: w, y: 0)) } else { p.addLine(to: CGPoint(x: w, y: 0)) }
        }
        p.addLine(to: CGPoint(x: w, y: h - radius))
        p.addQuadCurve(to: CGPoint(x: w - radius, y: h), control: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: radius, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - radius), control: CGPoint(x: 0, y: h))
        if side > 0.5 {
            p.addLine(to: CGPoint(x: 0, y: f + top))
            p.addQuadCurve(to: CGPoint(x: top, y: f), control: CGPoint(x: 0, y: f))
            p.addLine(to: CGPoint(x: side - f, y: f))
            p.addQuadCurve(to: CGPoint(x: side, y: 0), control: CGPoint(x: side, y: f))
            if !rim { p.addLine(to: CGPoint(x: side, y: f)) }
        } else if rim {
            p.addLine(to: CGPoint(x: 0, y: 0))
        }
        if !rim { p.closeSubpath() }
        return p
    }
}
// The answer of a speed check or an AI limit, as a thought bubble: two small circles roll out from the end of the
// bar, to the right and down, then the bubble with the figures and the seconds left before it goes back.
struct DropView: View {
    static let bubbleHeight: CGFloat = 40
    static let bubbleLeft: CGFloat = 34
    static let bubbleTop: CGFloat = 26
    // The window reaches up over the end of the bar, so that the circles come out from behind its edge.
    static let lift: CGFloat = 14
    static let height: CGFloat = lift + bubbleTop + bubbleHeight + 4
    let text: String
    // For an AI limit: whose it is and how much is used, shown as its ring.
    var service: AIService?
    var used: Double?
    var secondsLeft: Double
    var total: Double
    // How far each piece is out, 0...1: the small circle, the bigger one, the bubble.
    var grown: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    var barColor = BarColor.black
    var textColor = TextColor.white
    var opacity: Double = 1
    private var fill: Color { barColor.color(opacity: max(opacity, 0.9)) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            dot(7, from: CGPoint(x: 4, y: -4), via: CGPoint(x: 16, y: -5), to: CGPoint(x: 14, y: 8), grown.0)
            dot(13, from: CGPoint(x: 8, y: -2), via: CGPoint(x: 30, y: -4), to: CGPoint(x: 27, y: 16), grown.1)
            let at = Self.arc(CGPoint(x: 24, y: 8), CGPoint(x: 38, y: 8), CGPoint(x: Self.bubbleLeft, y: Self.bubbleTop), min(1, grown.2))
            bubble.scaleEffect(max(0.001, grown.2), anchor: .topLeading).opacity(min(1, Double(grown.2) * 3))
                .offset(x: at.x, y: at.y + Self.lift)
        }
        .frame(width: Self.bubbleLeft + bubbleWidth, height: Self.height, alignment: .topLeading)
        .environment(\.colorScheme, barColor.isLight ? .light : .dark)
    }
    // A circle that rolls along a small arc from behind the bar to its place, growing as it goes.
    private func dot(_ size: CGFloat, from: CGPoint, via: CGPoint, to: CGPoint, _ t: CGFloat) -> some View {
        let at = Self.arc(from, via, to, t)
        return Circle().fill(fill).frame(width: size, height: size).scaleEffect(max(0.01, t))
            .offset(x: at.x - size / 2, y: at.y - size / 2 + Self.lift)
    }
    // Quadratic curve from `a` to `b`, drawn towards `c`.
    static func arc(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
    }
    var bubbleWidth: CGFloat { content.fittingWidth + 36 }
    private var content: DropContent { DropContent(text: text, service: service, used: used, secondsLeft: secondsLeft, total: total, ink: barColor.ink(textColor)) }
    private var bubble: some View {
        content.frame(height: Self.bubbleHeight).padding(.horizontal, 18).background(Capsule().fill(fill))
    }
}

struct DropContent: View {
    let text: String
    var service: AIService?
    var used: Double?
    var secondsLeft: Double
    var total: Double
    var ink: Color
    // The width the content wants, measured rather than guessed.
    var fittingWidth: CGFloat {
        let host = NSHostingView(rootView: DropContent(text: text, service: service, used: used, secondsLeft: total, total: total, ink: ink))
        return ceil(host.fittingSize.width)
    }
    var body: some View {
        HStack(spacing: 9) {
            if let service { UsageRing(service: service, used: used, size: 20) }
            Text(text)
            ZStack {
                Circle().stroke(ink.opacity(0.25), lineWidth: 1.5)
                Circle().trim(from: 0, to: max(0, min(1, secondsLeft / total)))
                    .stroke(ink.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int(max(0, secondsLeft).rounded(.up)))").font(.system(size: 8, weight: .semibold, design: .rounded))
            }
            .frame(width: 14, height: 14)
            // A click on the bubble folds it back.
            Image(systemName: "chevron.up.2").font(.system(size: 9, weight: .semibold)).opacity(0.6)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(ink)
    }
}
// What makes the glass look like a pane rather than a tint: a thin lit edge and glare in the corners the light catches.
struct GlassFinish: View {
    let outline: AnyShape
    let rim: AnyShape
    var topGlare = true
    var bottomGlare = true
    // The rim stops this far above the bottom, where the panel's shoulders take it over.
    var rimInset: CGFloat = 0
    var body: some View {
        ZStack {
            if topGlare { glare(.topLeading) }
            if bottomGlare { glare(.bottomTrailing) }
            // Twice the width, clipped to the outline: a 1 pt line just inside the edge.
            rim.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.22), .white.opacity(0.4)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                .clipShape(outline)
                .mask { Rectangle().padding(.bottom, rimInset) }
        }
        .allowsHitTesting(false)
    }
    private func glare(_ corner: UnitPoint) -> some View {
        outline.fill(RadialGradient(colors: [.white.opacity(0.22), .white.opacity(0)], center: corner, startRadius: 0, endRadius: 120))
    }
}
enum BarStyle: String, CaseIterable {
    case standard, flared
    private static let key = "barStyle"
    static var current: BarStyle {
        get { UserDefaults.standard.string(forKey: key).flatMap(BarStyle.init) ?? .standard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { self == .flared ? "Flared" : "Standard" }
}
struct CompactView: View {
    let sample: Sample
    var notchWidth: CGFloat = 0
    var height: CGFloat = 28
    // Extra room while the bar puffs up in a critical state: width per side, height at the bottom.
    var swell: CGSize = .zero
    var style: BarStyle = .standard
    var attached = false
    var barColor = BarColor.black
    // Nil: the colour's own default. A view property, so that moving the slider redraws.
    var barOpacity: Double? = nil
    private var opacity: Double { barOpacity ?? barColor.defaultOpacity }
    var textColor = TextColor.white
    var textSize = BarTextSize.normal
    private var points: CGFloat { textSize.points }
    var showOffender = false
    var alerts = true
    var showPower = false
    var showTemperature = false
    var showNetwork = false
    var showDisk = false
    var timerText: String? = nil
    var awake = false
    var showDevices = false
    // A sign left of CPU that opens one chosen folder; on a fitted bar it may sit at the right end instead.
    var hasFolder = false
    // Around a notch, each side only as wide as what it holds.
    var fitted = false
    // Readings closer together, parted by pale lines.
    var tight = false
    // Around a notch, how many of the readings, in their order, stand left of it; nil: the fixed arrangement.
    var split: Int?
    // With a split: the right ear, sign and all, is at least this wide.
    var rightReach: CGFloat?
    // 5 hour limits as rings between the folder sign and CPU; nil in a ring means no figure.
    var rings: [(service: AIService, used: Double?, back: Comeback?)] = []
    // A bar that has stepped aside ends in a sign: a click brings it back for a moment, to reach the icons under it.
    var uncoverSign = false
    var uncover: () -> Void = {}
    // While it is back, the sign's place counts down to its stepping aside again.
    var secondsBack: Double? = nil
    static let secondsAway: Double = 5
    private var hasSign: Bool { uncoverSign || secondsBack != nil }
    // For VoiceOver, which cannot click a spot on the bar.
    var openFolder: () -> Void = {}
    // For VoiceOver, which cannot hover: opens the panel pinned, so that it stays, or closes it.
    var togglePanel: () -> Void = {}
    // Height of the panel's shoulders beside the bar while it is attached.
    var joinLift: CGFloat = 0

    var rim: AnyShape { style == .flared ? AnyShape(FlaredShape(flare: flare, attached: attached, rim: true, drop: drop)) : AnyShape(NotchShape(radius: attached ? 0 : 12, rim: true)) }
    // Only the lit edges need the wings and the shoulders to meet exactly; the other colours keep their shape.
    private var drop: CGFloat { barColor.hasRim ? joinLift : 0 }
    private var glows: Bool { !barColor.isLight && barColor.hasHalo(opacity: opacity) }
    var outline: AnyShape { style == .flared ? AnyShape(FlaredShape(flare: flare, attached: attached, drop: drop)) : AnyShape(NotchShape(radius: attached ? 0 : 12)) }

    // Width of each curved wing outside the body that holds the readings.
    var flare: CGFloat { style == .flared ? (height * (tight ? 1.1 : 1.6)).rounded() : 0 }

    private var font: NSFont { .monospacedSystemFont(ofSize: points, weight: .medium) }
    // The room between two readings, half of it, and the margins at the ends.
    private var gap: CGFloat { notchWidth > 0 && !tight ? 12 : 8 }
    private var half: CGFloat { gap / 2 }
    private var earPadding: CGFloat { tight ? 5 : 9 }
    private var pillPadding: CGFloat { tight ? 8 : 12 }
    private var ringGap: CGFloat { tight ? 2 : 4 }
    private static let offenderLimit: CGFloat = 90
    // Parts of macOS that cannot be quit: naming them in the bar gives nothing to act on.
    private static let unquittable: Set<String> = ["WindowServer", "kernel_task"]

    private func textWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
    }

    private var offender: ProcessSample? {
        // Not while the panel hangs from the bar: a changing name would resize both, and the lists name it anyway.
        guard alerts, showOffender, sample.alert > 0, !attached else { return nil }
        return sample.processes.filter { !Self.unquittable.contains($0.name) }.max {
            sample.pressure >= 2 ? $0.memory < $1.memory : $0.cpu < $1.cpu
        }
    }
    private var cpuText: String { "CPU \(percent(sample.cpu))" }
    private var gpuText: String { "GPU \(percent(sample.gpu))" }
    private var ramUsage: String { usedOfTotal(sample.used, sample.total) }
    private var ramText: String { "RAM \(ramUsage)" }
    // Minimum widths keep the widget from jittering as the digits change. Figures are set by two digits: a third
    // widens the bar while it is there. A compact bar beside a notch keeps room for it next to the notch
    // (`leftSpare`, `rightSpare`) and so keeps one width whatever the figures are; without one it has room for three.
    private var full: String { notchWidth == 0 && tight ? "100" : "99" }
    private func spare(_ width: CGFloat, _ widest: String) -> CGFloat { max(0, textWidth(widest) - width) }
    private var leftSpare: CGFloat { tight && notchWidth > 0 ? spare(cpuWidth, "CPU 100%") + spare(gpuWidth, "GPU 100%") : 0 }
    private var rightSpare: CGFloat { tight && notchWidth > 0 && powerText != nil ? spare(powerWidth, "100 W") : 0 }
    private var cpuWidth: CGFloat { max(textWidth(cpuText), textWidth("CPU \(full)%")) }
    private var gpuWidth: CGFloat { max(textWidth(gpuText), textWidth("GPU \(full)%")) }
    private var ramWidth: CGFloat { max(textWidth(ramText), textWidth("RAM \(usedOfTotal(sample.total, sample.total))")) - unitTuck }
    // The space before the unit is a full character in this font: drawn in, so the unit stays with its figures.
    private var unitTuck: CGFloat { (points / 3).rounded(.down) }
    private var ramLabel: Text {
        guard let space = ramText.lastIndex(of: " ") else { return Text(ramText) }
        return Text(ramText[..<space]) + Text(" ").kerning(-unitTuck) + Text(ramText[ramText.index(after: space)...])
    }
    // The temperature stands close after GPU: the room kept for GPU's digits goes behind it.
    private var temperaturePull: CGFloat { tight ? 0 : 4 - gap - (gpuWidth - textWidth(gpuText)) }
    // Absent when the option is off or the Mac reports no power figure.
    private var powerText: String? { showPower ? sample.powerUse.map { watts($0) } : nil }
    private var powerWidth: CGFloat { max(textWidth(powerText ?? ""), textWidth("\(full) W")) }
    private func offenderWidth(_ process: ProcessSample) -> CGFloat { min(Self.offenderLimit, textWidth(process.name)) }

    // Extras stay behind the main readings: after them, smaller and fainter. Widths are fixed against jitter.
    private var temperatureText: String? { showTemperature ? sample.temperature.map { "\(Int($0.rounded()))°" } : nil }
    private var networkText: String? { showNetwork ? "↓\(shortRate(sample.received)) ↑\(shortRate(sample.sent))" : nil }
    private var lowDevice: Bool { showDevices && sample.devices.contains { $0.isLow } }
    private var temperatureTextWidth: CGFloat { max(textWidth(temperatureText ?? ""), textWidth("\(full)°")) }
    // A turning fan beside the temperature while the cooling runs; the room is taken only then.
    private var fanOn: Bool { (sample.fan ?? 0) > 0.12 }
    private static let fanWidth: CGFloat = 12
    private var temperatureWidth: CGFloat { temperatureTextWidth + (fanOn ? Self.fanWidth : 0) }
    private func temperatureView(_ text: String) -> some View {
        HStack(spacing: 0) { faint(text, temperatureTextWidth);if fanOn { FanIcon(size: points - 2) } }.frame(width: temperatureWidth)
    }
    private var networkWidth: CGFloat { textWidth("↓999K ↑999K") }
    // Free of all, as the RAM reading is used of all.
    private var diskText: String? { showDisk && sample.diskTotal > 0 ? usedOfTotal(sample.diskFree, sample.diskTotal) : nil }
    private var diskWidth: CGFloat { textWidth("999.9/9999 GB") }
    private var timerWidth: CGFloat { max(textWidth(timerText ?? ""), textWidth("00:00")) }
    private var iconWidth: CGFloat { points + 2 }
    private var folderWidth: CGFloat { hasFolder ? iconWidth + gap : 0 }
    private var ringSize: CGFloat { min(21, height - 4) }
    private var ringsWidth: CGFloat { rings.isEmpty ? 0 : CGFloat(rings.count) * (ringSize + ringGap) - ringGap + gap }
    private var ringRow: some View {
        HStack(spacing: ringGap) { ForEach(rings, id: \.service) { UsageRing(service: $0.service, used: $0.used, size: ringSize, back: $0.back) } }
    }
    private var leftReadings: CGFloat { ringsWidth + cpuWidth + gap + gpuWidth + (temperatureText == nil ? 0 : gap + temperatureWidth) }
    private var rightReadings: CGFloat { ramWidth + (powerText == nil ? 0 : gap + powerWidth) + tailWidth }
    // The folder sign goes to the shorter side. A passing process name is not counted, so the sign does not jump with it.
    private var folderOnRight: Bool { notchWidth > 0 && hasFolder && (split != nil || fitted && rightReadings < leftReadings) }
    private var leftWidth: CGFloat { (folderOnRight ? 0 : folderWidth) + leftReadings }
    private var rightWidth: CGFloat { rightReadings + (folderOnRight ? folderWidth : 0) + (offender.map { half + offenderWidth($0) } ?? 0) }
    private var folderSign: some View { Image(systemName: "folder.fill").font(.system(size: points)).frame(width: iconWidth).opacity(0.75) }
    // The folder sign ends the bar on its side: a little more room there, or it looks squeezed into the corner.
    private var folderMargin: CGFloat { tight ? 8 : 5 }
    private var leftMargin: CGFloat { hasFolder && !folderOnRight ? folderMargin : 0 }
    private var rightMargin: CGFloat { folderOnRight ? folderMargin : 0 }
    // Where along a bar `width` wide a click means the folder; nil without one.
    func folderZone(width: CGFloat) -> ClosedRange<CGFloat>? {
        guard hasFolder else { return nil }
        // On a notched screen the readings sit centred in their ear. A puffed up bar pushes them inwards.
        // A compact bar holds its readings against the outer end instead.
        let ear = tight || split != nil ? earPadding : folderOnRight ? (readingsEar - rightWidth - rightMargin) / 2 : (leftEar - leftWidth - leftMargin) / 2
        let reach = swell.width + flare + (notchWidth > 0 ? ear : pillPadding) + folderMargin + iconWidth + half + (folderOnRight ? signRoom : 0)
        return folderOnRight ? (width - reach)...width : 0...reach
    }
    // Width of the right-hand extras with the gaps before them.
    private var tailWidth: CGFloat {
        var widths: [CGFloat] = []
        if networkText != nil { widths.append(networkWidth) }
        if diskText != nil { widths.append(diskWidth) }
        if timerText != nil { widths.append(timerWidth) }
        if awake { widths.append(iconWidth) }
        if lowDevice { widths.append(iconWidth) }
        return widths.reduce(0) { $0 + gap + $1 }
    }
    private func faint(_ text: String, _ width: CGFloat) -> some View {
        Text(text).font(.system(size: points - 1, design: .monospaced)).frame(width: width).opacity(0.65)
    }
    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: points - 2)).frame(width: iconWidth).opacity(0.65)
    }
    @ViewBuilder private var tail: some View {
        if let networkText { faint(networkText, networkWidth) }
        if let diskText { faint(diskText, diskWidth) }
        // The countdown is being watched: full strength.
        if let timerText { Text(timerText).frame(width: timerWidth) }
        if awake { icon("cup.and.saucer.fill") }
        if lowDevice { icon("battery.25percent") }
    }
    private var spoken: String {
        var parts = hasFolder ? ", folder shortcut" : ""
        for ring in rings { if let used = ring.used { parts += ", \(ring.service.title) \(Int(used.rounded()))% used" } }
        if let temperatureText { parts += ", chip \(temperatureText)" }
        if let timerText { parts += ", timer \(timerText)" }
        if awake { parts += ", kept awake" }
        if lowDevice { parts += ", a device battery is low" }
        return parts
    }

    // Unless fitted, both ears share one width so the bar stays centred on the notch, in line with the panel below.
    // The offender sits in the right ear, next to the shorter text, to keep that shared width small.
    private var leftNeed: CGFloat { leftWidth + leftMargin + leftSpare }
    private var rightNeed: CGFloat { rightWidth + rightMargin + rightSpare }
    var leftEar: CGFloat { split != nil ? placement.leftEar : 2 * earPadding + (fitted ? leftNeed : max(leftNeed, rightNeed)) }
    private var readingsEar: CGFloat { split != nil ? placement.rightEar : 2 * earPadding + (fitted ? rightNeed : max(leftNeed, rightNeed)) }
    var rightEar: CGFloat { readingsEar + signRoom }

    private static let signWidth: CGFloat = 21
    // The flared wings curve in just beyond the sign: room to spare, or it sits at the foot of the curve.
    private var signSpace: CGFloat { Self.signWidth + (style == .flared ? 8 : 0) }
    // Moves with the readings, so that the bar's end does not jump as the sign comes and goes.
    private var signRoom: CGFloat { split != nil ? placement.sign : hasSign ? signSpace : 0 }
    @ViewBuilder private var sign: some View {
        if let secondsBack {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1.5)
                Circle().trim(from: 0, to: max(0, min(1, secondsBack / Self.secondsAway)))
                    .stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int(max(0, secondsBack).rounded(.up)))").font(.system(size: 8, weight: .semibold, design: .rounded))
            }
            .frame(width: 14, height: 14)
        } else {
            Image(systemName: "chevron.left.2").font(.system(size: 9, weight: .semibold)).opacity(0.65)
        }
    }
    // Where along a bar `width` wide a click means the sign; nil without one.
    func uncoverZone(width: CGFloat) -> ClosedRange<CGFloat>? {
        hasSign ? max(0, width - swell.width - flare - signRoom - (notchWidth > 0 ? 0 : pillPadding))...width : nil
    }

    // Where a moving bar has its readings: the two ears, and each reading's left edge counted from the notch's.
    struct Placement {
        var leftEar: CGFloat
        var rightEar: CGFloat
        var x: [Block: CGFloat]
        // Room after the readings for the sign.
        var sign: CGFloat = 0
        // Part of the way from here to `end`; a reading that was not here yet stands where it ends.
        func toward(_ end: Placement, _ part: CGFloat) -> Placement {
            func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
            return Placement(leftEar: between(leftEar, end.leftEar), rightEar: between(rightEar, end.rightEar),
                             x: Dictionary(uniqueKeysWithValues: end.x.map { ($0.key, between(x[$0.key] ?? $0.value, $0.value)) }),
                             sign: between(sign, end.sign))
        }
    }
    // Set while the readings are on their way to a new split.
    var glide: Placement?
    var placement: Placement { glide ?? settled }
    // At rest: each side held against its outer end, spare room next to the notch.
    var settled: Placement {
        var place = Placement(leftEar: ear(of: leftBlocks), rightEar: ear(of: rightBlocks), x: [:], sign: hasSign ? signSpace : 0)
        if let rightReach { place.rightEar = max(place.rightEar, rightReach - place.sign) }
        var x = earPadding - place.leftEar
        for block in leftBlocks { place.x[block] = x; x += width(of: block) + gap }
        x = notchWidth + place.rightEar - earPadding - (rightBlocks.contains(.folder) ? folderMargin : 0)
        for block in rightBlocks.reversed() { x -= width(of: block); place.x[block] = x; x -= gap }
        return place
    }

    // The readings one by one, for a bar that moves them across the notch.
    enum Block: Hashable { case rings, cpu, gpu, temperature, ram, power, network, disk, timer, awake, battery, offender, folder }
    var blocks: [Block] {
        var all: [Block] = rings.isEmpty ? [] : [.rings]
        all += [.cpu, .gpu]
        if temperatureText != nil { all.append(.temperature) }
        all.append(.ram)
        if powerText != nil { all.append(.power) }
        if networkText != nil { all.append(.network) }
        if diskText != nil { all.append(.disk) }
        if timerText != nil { all.append(.timer) }
        if awake { all.append(.awake) }
        if lowDevice { all.append(.battery) }
        if offender != nil { all.append(.offender) }
        if hasFolder { all.append(.folder) }
        return all
    }
    // As the fixed arrangement has it: everything before RAM is on the left.
    var usualSplit: Int { blocks.firstIndex(of: .ram) ?? 0 }
    // The sign is there to reach icons: with none under the bar it has no work. `end` is where the bar would end
    // without the sign, `icons` where the leftmost icon begins; unread, it counts as under the bar.
    func needsSign(endingAt end: (CompactView) -> CGFloat, icons: CGFloat?) -> Bool {
        var bare = self
        bare.uncoverSign = false
        return icons.map { end(bare) > $0 } ?? true
    }
    // The bar moved out of the way of the icons. `room` points lie between the screen's edge and the notch;
    // `clear`, where known, between the notch and the leftmost icon. Then no more readings go left than it takes,
    // and the bar ends just short of that icon; otherwise as many go as there is room for.
    func cleared(room: CGFloat, clear: CGFloat?) -> CompactView {
        var candidate = self
        let fitting = (usualSplit...blocks.count).filter { split in
            candidate.split = split
            return candidate.leftEar + candidate.flare <= room
        }
        let free = fitting.first { split in
            guard let clear else { return false }
            candidate.split = split
            return candidate.rightEar + candidate.flare <= clear
        }
        candidate.split = free ?? fitting.last ?? usualSplit
        if let clear, free != nil, candidate.split != usualSplit { candidate.rightReach = clear - candidate.flare }
        return candidate
    }
    // Whether a reading shown in both arrangements stands on another side of the notch.
    func changesSides(from old: CompactView) -> Bool {
        blocks.contains { old.blocks.contains($0) && old.leftBlocks.contains($0) != leftBlocks.contains($0) }
    }
    private var leftBlocks: [Block] { Array(blocks.prefix(split ?? usualSplit)) }
    private var rightBlocks: [Block] { Array(blocks.dropFirst(split ?? usualSplit)) }
    private func width(of block: Block) -> CGFloat {
        switch block {
        case .rings: ringsWidth - gap
        case .cpu: cpuWidth
        case .gpu: gpuWidth
        case .temperature: temperatureWidth
        case .ram: ramWidth
        case .power: powerWidth
        case .network: networkWidth
        case .disk: diskWidth
        case .timer: timerWidth
        case .awake, .battery, .folder: iconWidth
        case .offender: offender.map { offenderWidth($0) } ?? 0
        }
    }
    // Room kept for a third digit, next to the notch.
    private func spare(of block: Block) -> CGFloat {
        guard tight else { return 0 }
        return switch block {
        case .cpu: spare(cpuWidth, "CPU 100%")
        case .gpu: spare(gpuWidth, "GPU 100%")
        case .power: spare(powerWidth, "100 W")
        default: 0
        }
    }
    private func ear(of side: [Block]) -> CGFloat {
        let readings = side.reduce(0) { $0 + width(of: $1) + spare(of: $1) } + gap * CGFloat(max(0, side.count - 1))
        return 2 * earPadding + readings + (side.contains(.folder) ? folderMargin : 0)
    }
    @ViewBuilder private func view(of block: Block) -> some View {
        switch block {
        case .rings: ringRow
        case .cpu: Text(cpuText).frame(width: cpuWidth, alignment: .trailing)
        case .gpu: Text(gpuText).frame(width: gpuWidth, alignment: .leading)
        case .temperature: if let temperatureText { temperatureView(temperatureText) }
        case .ram: ramLabel.frame(width: ramWidth, alignment: .trailing)
        case .power: if let powerText { Text(powerText).frame(width: powerWidth, alignment: .leading) }
        case .network: if let networkText { faint(networkText, networkWidth) }
        case .disk: if let diskText { faint(diskText, diskWidth) }
        case .timer: if let timerText { Text(timerText).frame(width: timerWidth) }
        case .awake: icon("cup.and.saucer.fill")
        case .battery: icon("battery.25percent")
        case .offender: if let offender { offenderText(offender) }
        case .folder: folderSign
        }
    }
    // A dot, on a compact bar a line, parts text readings that stand together on one side; the rings and the signs
    // part themselves. The temperature belongs to GPU: only a compact bar parts them.
    private func parted(_ block: Block) -> Bool {
        guard [.gpu, .ram, .power].contains(block) || tight && block == .temperature else { return false }
        return [leftBlocks, rightBlocks].contains { side in side.firstIndex(of: block).map { $0 > 0 && side[$0 - 1] != .rings } ?? false }
    }
    // The temperature drawn closer to GPU leaves more room before RAM: the dot keeps to the middle of it.
    private var ramDotPull: CGFloat {
        temperatureText != nil && [.gpu, .temperature].allSatisfy { leftBlocks.contains($0) == leftBlocks.contains(.ram) } ? temperaturePull / 2 : 0
    }
    // Every reading placed by hand, so that it can travel under the notch from one side to the other.
    private var movingRow: some View {
        let place = placement
        return ZStack(alignment: .leading) {
            ForEach(blocks, id: \.self) { block in
                view(of: block)
                    .frame(width: width(of: block))
                    .overlay(alignment: .leading) { if parted(block) { divider.offset(x: -half + (block == .ram ? ramDotPull : 0)) } }
                    .offset(x: place.leftEar + (place.x[block] ?? 0) + (block == .temperature && leftBlocks.contains(.gpu) == leftBlocks.contains(.temperature) ? temperaturePull : 0))
            }
        }
        .frame(width: place.leftEar + notchWidth + place.rightEar, alignment: .leading)
    }

    // A very pale dot, on a compact bar an upright line, in the middle of the gap before a reading; drawn over it,
    // so it takes no room of its own.
    @ViewBuilder private var divider: some View {
        if tight { Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1, height: points).offset(x: -0.5) }
        else { Circle().fill(Color.primary.opacity(0.28)).frame(width: 2, height: 2).offset(x: -1) }
    }
    // Between readings on a screen without a notch.
    @ViewBuilder private var between: some View {
        if tight { Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1, height: points) }
        else { Circle().fill(Color.primary.opacity(0.28)).frame(width: 2, height: 2).padding(.horizontal, -2) }
    }

    private func offenderText(_ process: ProcessSample) -> some View {
        Text(process.name).truncationMode(.tail).frame(width: offenderWidth(process))
    }

    var body: some View {
        HStack(spacing: notchWidth > 0 ? 0 : tight ? 4 : 8) {
            if notchWidth > 0 && split != nil {
                movingRow
            } else if notchWidth > 0 {
                HStack(spacing: half) {
                    if hasFolder && !folderOnRight { folderSign.padding(.trailing, half) }
                    if !rings.isEmpty { ringRow.padding(.trailing, half) }
                    Text(cpuText).frame(width: cpuWidth, alignment: .trailing)
                    Text(gpuText).frame(width: gpuWidth, alignment: .leading).padding(.leading, half).overlay(alignment: .leading) { divider }
                    if let temperatureText { temperatureView(temperatureText).padding(.leading, half).overlay(alignment: .leading) { if tight { divider } }.offset(x: temperaturePull) }
                }
                .padding(.leading, leftMargin + (tight ? earPadding : 0))
                .frame(width: leftEar, alignment: tight ? .leading : .center)
                Color.clear.frame(width: notchWidth)
                HStack(spacing: half) {
                    ramLabel.frame(width: ramWidth, alignment: .trailing)
                    if let powerText { Text(powerText).frame(width: powerWidth, alignment: .leading).padding(.leading, half).overlay(alignment: .leading) { divider } }
                    tail.padding(.leading, half)
                    if let offender { offenderText(offender) }
                    if folderOnRight { folderSign.padding(.leading, half) }
                }
                .padding(.trailing, rightMargin + (tight ? earPadding : 0))
                .frame(width: readingsEar, alignment: tight ? .trailing : .center)
            } else {
                if hasFolder { folderSign.padding(.leading, folderMargin) }
                if !rings.isEmpty { ringRow }
                Text(cpuText).frame(width: cpuWidth, alignment: tight ? .center : .trailing)
                between
                // The temperature belongs to the chip's readings: next to GPU, as on a notched screen.
                if tight {
                    HStack(spacing: 2) {
                        Text(gpuText).frame(width: gpuWidth)
                        if let temperatureText { temperatureView(temperatureText) }
                    }
                } else {
                    // Close together as one: what GPU's figure leaves free goes behind the temperature.
                    HStack(spacing: 4) {
                        Text(gpuText)
                        if let temperatureText { temperatureView(temperatureText) }
                    }.frame(width: gpuWidth + (temperatureText == nil ? 0 : 4 + temperatureWidth), alignment: .leading)
                }
                between
                ramLabel.frame(width: ramWidth, alignment: tight ? .center : .trailing)
                if let powerText {
                    between
                    Text(powerText).frame(width: powerWidth, alignment: tight ? .center : .leading)
                }
                // A thin line keeps the extras apart from the main readings.
                if tailWidth > 0 { Rectangle().fill(Color.primary.opacity(0.22)).frame(width: 1, height: points - 1) }
                tail
                if let offender { offenderText(offender) }
            }
        }
        .padding(.trailing, signRoom)
        .overlay(alignment: .trailing) {
            if signRoom > 0 { sign.frame(width: Self.signWidth).frame(width: signRoom, alignment: .leading).opacity(min(1, signRoom / signSpace)) }
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .font(.system(size: points, weight: .medium, design: .monospaced))
        // Warnings do not recolour the bar: tinted text is hard to read there, above all on white glass.
        .foregroundStyle(barColor.ink(textColor))
        .shadow(color: glows ? barColor.halo : .clear, radius: glows ? 2 : 0)
        .padding(.horizontal, (notchWidth > 0 ? 0 : pillPadding) + flare + swell.width)
        .frame(height: height + swell.height)
        .background {
            outline.fill(barColor.color(opacity: opacity))
            // The rim stops where the panel's shoulders take over. White glass has none: it reads as part of the menu bar.
            if barColor.hasRim && !barColor.isLight { GlassFinish(outline: outline, rim: rim, topGlare: !attached, bottomGlare: !attached, rimInset: joinLift) }
        }
        .environment(\.colorScheme, barColor.isLight ? .light : .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("CPU \(percent(sample.cpu)), GPU \(percent(sample.gpu)), RAM used \(ramUsage)\(powerText.map { ", power \($0)" } ?? "")\(spoken)")
        .accessibilityActions { Button("Open or close panel", action: togglePanel);if hasFolder { Button("Open folder", action: openFolder) };if uncoverSign { Button("Show covered icons", action: uncover) } }
    }
}
struct Sparkline: View {
    let values:[Double?];let color:Color
    var body:some View {
        GeometryReader { g in
            Path { p in for line in 0...2 { let y=g.size.height*CGFloat(line)/2;p.move(to:CGPoint(x:0,y:y));p.addLine(to:CGPoint(x:g.size.width,y:y)) } }.stroke(hairline,lineWidth:0.5)
            Path { p in var started=false;for (i,v) in values.enumerated() { guard let v else { started=false;continue };let point=CGPoint(x:g.size.width*CGFloat(i)/CGFloat(max(values.count-1,1)),y:g.size.height*(1-CGFloat(min(100,max(0,v)))/100));if started { p.addLine(to:point) } else { p.move(to:point);started=true } } }.stroke(color,style:StrokeStyle(lineWidth:1.6,lineJoin:.round))
        }.frame(height:35).accessibilityHidden(true)
    }
}
// How long the pointer rests on the bar before the panel opens; a click opens it at once whatever is chosen.
// A stored choice is its name here, so the names stay as they are.
enum HoverDelay: String, CaseIterable {
    case none, half, one, two
    private static let key = "hoverDelay"
    static var current: HoverDelay {
        get { UserDefaults.standard.string(forKey: key).flatMap(HoverDelay.init) ?? .one }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String {
        switch self {
        case .none: return "Immediately"
        case .half: return "After 0.5 seconds"
        case .one: return "After 1 second"
        case .two: return "After 2 seconds"
        }
    }
    // "Immediately" still waits a moment, so that a cursor flying across does not flash the panel.
    var seconds: TimeInterval {
        switch self {
        case .none: return 0.15
        case .half: return 0.5
        case .one: return 1
        case .two: return 2
        }
    }
}

enum PanelLayout: String, CaseIterable {
    case vertical, wide
    private static let key = "panelLayout"
    static var current: PanelLayout {
        get { UserDefaults.standard.string(forKey: key).flatMap(PanelLayout.init) ?? .vertical }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { self == .wide ? "Wide" : "Vertical" }
}
struct ExpandedView: View {
    static let wideWidth: CGFloat = 1100
    static let verticalWidth: CGFloat = 440
    // Width of the bar body the panel hangs from.
    var neck: CGFloat? = nil
    var barColor = BarColor.black
    var barOpacity: Double? = nil
    private var opacity: Double { barOpacity ?? barColor.defaultOpacity }
    var textColor = TextColor.white
    var alerts = true
    var showDevices = false
    var showBusiest = false
    var showAILimits = false
    // The places, empty ones included; shown once any of them has a folder.
    var folders: [String] = []
    var openFolder: (Int) -> Void = { _ in }
    private var hasFolders: Bool { folders.contains { !$0.isEmpty } }
    var quit: ((QuitTarget) -> Void)? = nil
    var hold: (UUID, Bool) -> Void = { _, _ in }
    static func width(neck: CGFloat?, wide: Bool) -> CGFloat { wide ? wideWidth : max(verticalWidth, neck ?? 0) }
    static func lift(neck: CGFloat?, wide: Bool) -> CGFloat {
        PanelShape.lift(width: width(neck: neck, wide: wide), neck: neck, fillet: wide ? PanelShape.wideFillet : PanelShape.fillet)
    }
    private var width: CGFloat { Self.width(neck: neck, wide: wide) }
    let sample:Sample;let history:[HistoryPoint];let pinned:Bool;let wide:Bool;let wideFits:Bool;let togglePin:()->Void;let toggleLayout:()->Void
    private let topCPU:[ProcessSample];private let topMemory:[ProcessSample]
    init(sample:Sample,history:[HistoryPoint],neck:CGFloat?=nil,barColor:BarColor = .black,textColor:TextColor = .white,alerts:Bool=true,pinned:Bool=false,wide:Bool=false,wideFits:Bool=true,togglePin:@escaping ()->Void={},toggleLayout:@escaping ()->Void={}) {
        self.sample=sample;self.history=history;self.neck=neck;self.barColor=barColor;self.textColor=textColor;self.alerts=alerts;self.pinned=pinned;self.wide=wide;self.wideFits=wideFits;self.togglePin=togglePin;self.toggleLayout=toggleLayout
        topCPU=Array(sample.processes.sorted { $0.cpu>$1.cpu }.prefix(5))
        topMemory=Array(sample.processes.sorted { $0.memory>$1.memory }.prefix(5))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            // No title row in the wide layout: its charts start right under the bar.
            if wide { wideContent } else { header;verticalContent }
        }.shadow(color:barColor.hasHalo(opacity:opacity) ? barColor.halo:.clear,radius:barColor.hasHalo(opacity:opacity) ? 2:0).padding(.horizontal,20).padding(.bottom,wide ? 14:20).padding(.top,topPadding).frame(width:width).foregroundStyle(ink).background { barColor.color(opacity:opacity);if barColor.hasRim { GlassFinish(outline:AnyShape(outline),rim:AnyShape(PanelShape(neck:neck,fillet:fillet,rim:true)),topGlare:false) } }.clipShape(outline).environment(\.colorScheme,barColor.isLight ? .light:.dark)
    }
    private var ink:Color { barColor.ink(textColor) }
    var outline:PanelShape { PanelShape(neck:neck,fillet:fillet) }
    var lift:CGFloat { PanelShape.lift(width:width,neck:neck,fillet:fillet) }
    private var fillet:CGFloat { wide ? PanelShape.wideFillet : PanelShape.fillet }
    private var topPadding:CGFloat { PanelShape.shoulder(width:width,neck:neck) > 0.5 ? fillet + (wide ? 8:14) : (wide ? 10:12) }
    @ViewBuilder private var verticalContent:some View {
        HStack(spacing:16) { cpuChart;gpuChart;ramChart }
        historyCaption
        cores
        separator
        memory
        memoryStats
        if hasFolders { separator;folderGrid }
        if showAILimits { separator;aiLimits }
        separator
        processError
        ramList
        cpuList
        gpuList
        hint
        separator
        network
        separator
        diskSpace
        separator
        loadUptime
        power
        if showDevices { separator;devices }
        if showBusiest { separator;busiest }
        HStack { Spacer();version }
    }
    // One column per resource: chart and top list stay level across the columns, details go below.
    private var wideContent:some View {
        VStack(alignment:.leading,spacing:12) {
            processError
            HStack(alignment:.top,spacing:0) {
                column { ramChart;ramList;separator;levelled { memory;memoryStats };if hasFolders { separator;folderGrid } }
                columnSeparator
                column { cpuChart;cpuList;separator;levelled { cores;loadUptime };separator;power;if showAILimits { separator;aiLimits };if showBusiest { separator;busiest } }
                columnSeparator
                column { gpuChart;gpuList;separator;levelled { network };separator;diskSpace;if showDevices { separator;devices } }
            }.fixedSize(horizontal:false,vertical:true)
            HStack(spacing:12) { hint;Spacer();Text("History · 2 minutes").font(.system(size:9)).foregroundStyle(muted);version;controls }
        }
    }
    private func column<Content:View>(@ViewBuilder _ content:()->Content) -> some View { VStack(alignment:.leading,spacing:12,content:content).frame(maxWidth:.infinity,alignment:.topLeading) }
    // The block under the process lists has one height in all three columns, so the lines below it run level.
    private func levelled<Content:View>(@ViewBuilder _ content:()->Content) -> some View { column(content).frame(minHeight:Self.levelHeight,alignment:.top) }
    private static let levelHeight:CGFloat = 128
    private var columnSeparator:some View { Rectangle().fill(hairline).frame(width:1).padding(.horizontal,12) }
    private var separator:some View { Divider().overlay(hairline) }
    private var header:some View {
        HStack(spacing:12) {
            HStack(spacing:8) { Text("SergeoStat").font(.system(size:16,weight:.semibold));Text("SYSTEM").font(.system(size:9,weight:.medium)).tracking(1.3).foregroundStyle(muted) }
            Spacer()
            controls
        }
    }
    private var controls:some View {
        HStack(spacing:12) {
            Button(action:toggleLayout) { Image(systemName:wide ? "rectangle.portrait":"rectangle.split.3x1").frame(width:20,height:16).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(!wideFits).opacity(wideFits ? 1:0.35).help(!wideFits ? "The wide layout does not fit on this screen" : wide ? "Vertical layout":"Wide layout").accessibilityLabel(wide ? "Switch to vertical layout":"Switch to wide layout")
            Button(action:togglePin) { Image(systemName:pinned ? "pin.fill":"pin") }.buttonStyle(.plain).help(pinned ? "Unpin":"Pin").accessibilityLabel(pinned ? "Unpin panel":"Pin panel")
        }
    }
    private var cpuChart:some View { chart("CPU",percent(sample.cpu),history.map { $0.cpu },chartBlue) }
    private var gpuChart:some View { chart("GPU",percent(sample.gpu),history.map { $0.gpu },chartViolet) }
    private var ramChart:some View { chart("RAM",sample.total>0 ? percent(Double(sample.used)/Double(sample.total)*100):"—",history.map { $0.ram },chartGreen) }
    private var historyCaption:some View { HStack { Text("History · 2 minutes");Spacer();Text("100% = all cores") }.font(.system(size:9)).foregroundStyle(muted) }
    private var cores:some View { VStack(alignment:.leading,spacing:6) { HStack { label("PER-CORE LOAD");Spacer();Text("\(sample.cores.count) cores").font(.system(size:10)).foregroundStyle(muted) };HStack(alignment:.bottom,spacing:3) { ForEach(Array(sample.cores.enumerated()),id:\.offset) { i,v in VStack(spacing:3) { GeometryReader { g in RoundedRectangle(cornerRadius:2).fill(hairline);RoundedRectangle(cornerRadius:2).fill(chartBlue).frame(height:max(2,g.size.height*v/100)).frame(maxHeight:.infinity,alignment:.bottom) }.frame(height:28);Text("\(i+1)").font(.system(size:7)).lineLimit(1).fixedSize().frame(maxWidth:.infinity).foregroundStyle(muted) }.accessibilityLabel("Core \(i+1): \(percent(v))") } } } }
    @ViewBuilder private var memory:some View {
        HStack { label("RAM");Spacer();Text("\(bytes(sample.used)) / \(bytes(sample.total))").monospacedDigit().foregroundStyle(ink) }.font(.system(size:11))
        GeometryReader { g in HStack(spacing:1) { ramPart(sample.apps,g.size.width,chartBlue);ramPart(sample.wired,g.size.width,chartViolet);ramPart(sample.compressed,g.size.width,chartGreen);ramPart(sample.free,g.size.width,Color.primary.opacity(0.15)) } }.frame(height:5).clipShape(Capsule())
        HStack { memoryDetail("Apps",sample.apps);Spacer();memoryDetail("Wired",sample.wired);Spacer();memoryDetail("Compressed",sample.compressed);Spacer();memoryDetail("Free",sample.free) }
    }
    private var memoryStats:some View { HStack { detail("Swap",bytes(sample.swap));Spacer();detail("Pressure",sample.pressureName);Spacer();detail("Thermal",sample.thermalName,statusColor(alerts ? sample.alert : 0,normal:ink)) } }
    @ViewBuilder private var processError:some View { if let error=sample.processError { Text(error).font(.system(size:10)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true) } }
    private var ramList:some View { processList("TOP BY RAM","RAM") { ForEach(topMemory) { p in processRow(p.name,p.pid,(p.memoryApproximate ? "≈":"")+bytes(p.memory)) } } }
    private var cpuList:some View { processList("TOP BY CPU","CPU") { ForEach(topCPU) { p in processRow(p.name,p.pid,percent(p.cpu)) } } }
    private var gpuList:some View {
        processList("TOP BY GPU","GPU") {
            if sample.gpuState == .unavailable { placeholder("—") }
            else if sample.gpuState == .measuring { placeholder("measuring…") }
            else if sample.topGPU.isEmpty { placeholder("no activity") }
            else { ForEach(sample.topGPU) { p in processRow(p.name,p.pid,p.gpu<1 ? "<1%":percent(p.gpu)) } }
        }
    }
    private var hint:some View { Text("Process CPU: 100% = one core · GPU: share of time per interval · click a row for Activity Monitor, × to close").font(.system(size:9)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true) }
    private var network:some View { VStack(alignment:.leading,spacing:9) { detail("Network ↓ / ↑","\(rate(sample.received)) / \(rate(sample.sent))");SpeedTestRow(ink:ink);ProbeRow(ink:ink);TimerRow() } }
    private var diskSpace:some View { VStack(alignment:.leading,spacing:5) { label("DISK");HStack { Text("Free / total");Spacer();Text("\(bytes(sample.diskFree)) / \(bytes(sample.diskTotal))").monospacedDigit() }.font(.system(size:11)).foregroundStyle(ink) } }
    private var loadUptime:some View { HStack { detail("Load average",sample.load.map { String(format:"%.2f",$0) }.joined(separator:" · "));Spacer();if let value=sample.temperature { detail("Chip temp · CPU + GPU","\(Int(value.rounded()))°C");Spacer() };detail("Uptime",uptime(sample.uptime)) } }
    private var power:some View { HStack { if let battery=sample.battery { detail(sample.power=="AC power" ? "Battery · AC power":"Battery","\(battery)%") } else { Text("Power: no battery").font(.system(size:10)).foregroundStyle(muted) };if let input=sample.powerIn { Spacer();detail("From charger",watts(input)+(sample.adapterWatts.map { " of \($0) W" } ?? "")) };if let use=sample.powerUse { Spacer();detail("Mac uses",watts(use)) };Spacer();Text(sample.date,style:.time).font(.system(size:10,design:.monospaced)).foregroundStyle(muted) } }
    // Which copy is running, quietly at the foot of the panel. Nothing when run outside the app bundle.
    @ViewBuilder private var version: some View { if let number = Updater.currentVersion { Text("SergeoStat \(number)").font(.system(size: 9)).foregroundStyle(muted) } }
    private var aiLimits: some View { VStack(alignment: .leading, spacing: 6) { label("AI LIMITS"); UsageRow(ink: ink) } }
    private var folderGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("FOLDERS")
            ForEach(Array(stride(from: 0, to: FolderShortcuts.shown(folders), by: 2)), id: \.self) { first in
                HStack(spacing: 6) { folderButton(first); folderButton(first + 1) }
            }
        }
    }
    private func folderButton(_ slot: Int) -> some View {
        let path = folders.indices.contains(slot) ? folders[slot] : ""
        return Button { openFolder(slot) } label: {
            Text(path.isEmpty ? "+ Add folder" : FolderShortcuts.title(path))
                .font(.system(size: 11, weight: path.isEmpty ? .regular : .medium))
                .foregroundStyle(path.isEmpty ? muted : ink)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(path.isEmpty ? 0.04 : 0.09)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path.isEmpty ? "Choose a folder for this place" : path)
    }
    private var devices: some View {
        VStack(alignment: .leading, spacing: 5) {
            label("DEVICE BATTERIES")
            if sample.devices.isEmpty { placeholder("no device reports its charge") }
            ForEach(sample.devices) { device in
                HStack {
                    Text(device.name).lineLimit(1)
                    Spacer()
                    Text(device.text).monospacedDigit().foregroundStyle(device.isLow ? statusColor(2, normal: ink) : ink)
                }
                .font(.system(size: 11))
            }
        }
    }
    // The time actually watched: shorter than an hour after a start, a sleep or a pause.
    private var busiest: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                label(sample.busiestSpan >= 3540 ? "BUSIEST · LAST HOUR" : "BUSIEST · LAST \(max(1, Int(sample.busiestSpan / 60))) MIN")
                Spacer()
                Text("AVG CPU").frame(width: 56, alignment: .trailing)
                Text("PEAK RAM").frame(width: 64, alignment: .trailing)
            }
            .font(.system(size: 9)).foregroundStyle(muted).padding(.bottom, 3)
            VStack(alignment: .leading, spacing: 0) {
                if sample.busiest.isEmpty { placeholder("collecting…") }
                ForEach(sample.busiest) { app in
                    HStack(spacing: 8) {
                        Text(app.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(app.cpu < 1 ? "<1%" : percent(app.cpu)).frame(width: 56, alignment: .trailing)
                        Text(bytes(app.memory)).frame(width: 64, alignment: .trailing)
                    }
                    .font(.system(size: 11)).monospacedDigit().frame(height: Self.rowHeight)
                }
            }
            .frame(minHeight: 5 * Self.rowHeight, alignment: .top)
        }
    }
    private func chart(_ name:String,_ value:String,_ values:[Double?],_ color:Color) -> some View { VStack(alignment:.leading,spacing:5) { HStack { Text(name).font(.system(size:10,weight:.medium)).foregroundStyle(muted);Spacer();Text(value).font(.system(size:17,weight:.medium,design:.rounded)).monospacedDigit() };Sparkline(values:values,color:color) }.frame(maxWidth:.infinity) }
    // The rows keep the height of a full list, so the panel does not jump while a list fills up.
    private func processList<Rows:View>(_ title:String,_ column:String,@ViewBuilder rows:()->Rows) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                label(title)
                Spacer()
                Text(column).frame(width:72,alignment:.trailing)
            }
            .font(.system(size:9))
            .foregroundStyle(muted)
            .padding(.bottom,3)
            VStack(alignment:.leading,spacing:0,content:rows).frame(minHeight:5*Self.rowHeight,alignment:.top)
        }
    }
    private static let rowHeight=ProcessRow.height
    private func placeholder(_ text:String) -> some View { Text(text).font(.system(size:11)).foregroundStyle(muted).frame(height:Self.rowHeight) }
    private func processRow(_ name:String,_ pid:Int32,_ value:String) -> some View { ProcessRow(name:name,pid:pid,value:value,seenAt:sample.processesAt ?? sample.date,hold:hold,quit:quit) }
    private func label(_ text:String) -> some View { Text(text).font(.system(size:9,weight:.semibold)).tracking(1).foregroundStyle(muted) }
    private func ramPart(_ size:UInt64,_ width:CGFloat,_ color:Color) -> some View { color.frame(width:sample.total>0 ? max(0,(width-3)*Double(size)/Double(sample.total)):0) }
    private func memoryDetail(_ name:String,_ value:UInt64) -> some View { VStack(alignment:.leading,spacing:3) { Text(name).font(.system(size:9)).foregroundStyle(muted);Text(bytes(value)).font(.system(size:11)).monospacedDigit() } }
    private func detail(_ name:String,_ value:String,_ color:Color? = nil) -> some View { VStack(alignment:.leading,spacing:3) { Text(name).font(.system(size:9)).foregroundStyle(muted);Text(value).font(.system(size:11)).foregroundStyle(color ?? ink).monospacedDigit() } }
}
func watts(_ v:Double) -> String { String(format:v<9.95 ? "%.1f W":"%.0f W",v) }
// Short form for the bar, in bytes per second.
func shortRate(_ v:Double) -> String {
    let kilo = v / 1024
    if kilo < 999.5 { return String(format: "%.0fK", kilo) }
    let mega = kilo / 1024
    return String(format: mega < 9.95 ? "%.1fM" : "%.0fM", mega)
}
func rate(_ v:Double) -> String { v >= 1_048_576 ? String(format:"%.1f MB/s",v/1_048_576):String(format:"%.0f KB/s",v/1024) }
func uptime(_ v:Double) -> String { let h=Int(v)/3600;return h>=24 ? "\(h/24) d \(h%24) h":"\(h) h \(Int(v)/60%60) min" }

// A fan that turns while the Mac's fans do. Ten frames a second are enough to read as turning, and cost next to nothing.
struct FanIcon: View {
    var size: CGFloat = 9
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { context in
            Image(systemName: "fan.fill").font(.system(size: size))
                .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate * 540))
                .frame(width: 12).opacity(0.65)
        }.accessibilityLabel("Fan running")
    }
}

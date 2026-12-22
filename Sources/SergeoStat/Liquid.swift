import SwiftUI
import AppKit

// Everything that pops up leaves the bar like a drop: a bulge grows on the bar's lower edge, stretches a neck
// behind it, and the neck snaps as the card settles a little way off. Closing runs the same backwards.
// (The idea and the numbers come from DeskCalendar.)
//
// The popup's own window stands still where it comes to rest. A second window, reaching up to the bar, plays the
// drop with a picture of the popup, and then gives way to it.

// Points from the top left corner of the playing window, whose top edge is the bar's lower edge.
struct LiquidShape: Equatable {
    var window: CGSize
    var card: CGRect
    var radius: CGFloat
    var anchor: CGFloat   // where along the bar's edge the drop is born
    var lipLength: CGFloat

    static func smooth(_ from: CGFloat, _ to: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // The body of the drop at a moment of the animation.
    func body(_ p: CGFloat) -> CGRect {
        let small = CGSize(width: min(70, card.width), height: min(36, card.height))
        let height = small.height + (card.height - small.height) * Self.smooth(0, 1, p)
        let width = small.width + (card.width - small.width) * Self.smooth(0.3, 1, p)
        // Stays at its birthplace until it has left the bar, only then spreads to where it comes to rest.
        let middle = anchor + (card.midX - anchor) * Self.smooth(0.6, 1, p)
        // Starts hidden inside the bar.
        let top = -small.height * (1 - Self.smooth(0, 0.55, p)) + card.minY * Self.smooth(0.6, 0.95, p)
        return CGRect(x: middle - width / 2, y: top, width: width, height: height)
    }

    // The corners go from those of a round drop to those of the card.
    func corner(_ p: CGFloat) -> CGFloat {
        let body = body(p), turn = Self.smooth(0.3, 0.8, p)
        return min(body.width, body.height) / 2 * (1 - turn) + min(radius, body.height / 2) * turn
    }

    // The bulge left on the bar's edge; it thins out so the neck can break.
    func lip(_ p: CGFloat) -> CGRect {
        let keep = 1 - Self.smooth(0.6, 0.95, p)
        let length = lipLength * keep
        return CGRect(x: anchor - length / 2, y: -40, width: length, height: 40 + 7 * keep)
    }
}

struct LiquidView: View, Animatable {
    var progress: CGFloat
    let shape: LiquidShape
    let ink: Color
    let picture: NSImage

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = min(max(progress, 0), 1)
        let body = shape.body(p)
        // How far the drop has given way to the popup's picture.
        let turned = LiquidShape.smooth(0.7, 0.96, p)
        ZStack(alignment: .topLeading) {
            // Blur, then cut at half opacity: shapes that are close flow into each other.
            Canvas { context, _ in
                context.addFilter(.alphaThreshold(min: 0.5, color: ink))
                context.addFilter(.blur(radius: 14))
                context.drawLayer { layer in
                    layer.fill(Path(roundedRect: body, cornerRadius: shape.corner(p)), with: .color(.black))
                    let lip = shape.lip(p)
                    if lip.width > 1 && lip.height > 1 {
                        layer.fill(Path(roundedRect: lip, cornerRadius: min(lip.width, lip.height) / 2), with: .color(.black))
                    }
                }
            }
            .opacity(p < 0.02 ? 0 : 1 - turned)

            Image(nsImage: picture)
                .resizable()
                .frame(width: shape.card.width, height: shape.card.height)
                .offset(x: shape.card.minX, y: shape.card.minY)
                .mask(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: shape.corner(p), style: .continuous).frame(width: body.width, height: body.height)
                        .offset(x: body.minX, y: body.minY)
                }
                .opacity(turned)
                // Added to what is left of the drop, not laid over it: with a see-through bar the two together would
                // be darker than either, and the popup would seem to flicker.
                .blendMode(.plusLighter)
        }
        .compositingGroup()
        .frame(width: shape.window.width, height: shape.window.height, alignment: .topLeading)
        .clipped()
    }
}

@MainActor private final class LiquidState: ObservableObject {
    @Published var progress: CGFloat = 0
    @Published var picture = NSImage()
}

private struct LiquidStage: View {
    @ObservedObject var state: LiquidState
    let shape: LiquidShape
    let ink: Color
    var body: some View { LiquidView(progress: state.progress, shape: shape, ink: ink, picture: state.picture) }
}

// One per popup window.
@MainActor final class LiquidDrop {
    static let openTime = 0.9, closeTime = 0.6
    // How far off the bar a popup comes to rest.
    static let gap: CGFloat = 8
    // Room round the card for the blur.
    private static let margin: CGFloat = 30

    private var stage: NSPanel?
    private var state = LiquidState()
    private var shape: LiquidShape?
    // The frosted glass under the drop, for a popup that has it.
    private var glass: GlassView?
    private var target: NSWindow?
    // A later opening or closing overtakes what an earlier one had still to do.
    private var turn = 0

    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // Where the drop is born along the bar: under the card's middle, kept on the straight part of the bar's edge.
    // `inset` is what the curved corners take off each end.
    static func birth(card: NSRect, bar: NSRect, inset: CGFloat) -> (x: CGFloat, length: CGFloat) {
        let flat = max(0, bar.width - 2 * inset)
        let length = min(100, flat)
        let low = bar.minX + inset + length / 2, high = bar.maxX - inset - length / 2
        return (min(max(card.midX, low), max(low, high)), length)
    }

    static func shape(card: NSRect, bar: NSRect, inset: CGFloat, radius: CGFloat) -> (shape: LiquidShape, frame: NSRect) {
        let birth = birth(card: card, bar: bar, inset: inset)
        let left = (min(card.minX, birth.x - 60) - margin).rounded(.down)
        let right = (max(card.maxX, birth.x + 60) + margin).rounded(.up)
        let bottom = card.minY - margin
        let frame = NSRect(x: left, y: bottom, width: right - left, height: bar.minY - bottom)
        let inside = CGRect(x: card.minX - left, y: bar.minY - card.maxY, width: card.width, height: card.height)
        return (LiquidShape(window: frame.size, card: inside, radius: radius, anchor: birth.x - left, lipLength: birth.length), frame)
    }

    // `window` already stands where it comes to rest, and is on screen or about to be. `card` is the part of it that
    // is seen, on screen; the whole window when not given.
    func open(_ window: NSWindow, card: NSRect? = nil, bar: NSRect, inset: CGFloat, radius: CGFloat, ink: Color, done: @escaping () -> Void = {}) {
        turn += 1
        let now = turn
        target = window
        guard !Self.still else { window.alphaValue = 1; remove(); done(); return }
        let card = card ?? window.frame
        let wanted = Self.shape(card: card, bar: bar, inset: inset, radius: radius)
        window.alphaValue = 0
        // Nor is it to be clicked while unseen.
        window.ignoresMouseEvents = true
        // A turn of the loop, for the popup's content to be laid out before its picture is taken.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.turn == now else { return }
            let picture = Self.picture(of: window, card: card)
            // Still on its way back: turned round where it is.
            let reverses = self.stage != nil && self.shape == wanted.shape
            if !reverses { self.raise(wanted.shape, frame: wanted.frame, ink: ink, progress: 0, window: window) }
            self.state.picture = picture
            self.stage?.rejoinAllDesktops()
            self.stage?.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.turn == now else { return }
                withAnimation(.timingCurve(0.35, 0.1, 0.25, 1, duration: Self.openTime)) { self.state.progress = 1 }
                // The blur has one size, so it comes once the drop has nearly taken it.
                self.fadeGlass(to: 1, after: Self.openTime * 0.55, over: Self.openTime * 0.4)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.openTime + 0.03) { [weak self] in
                guard let self, self.turn == now else { return }
                // In one go: with both on screen a see-through popup would darken for a moment.
                window.alphaValue = 1
                window.ignoresMouseEvents = false
                done()
                self.remove()
            }
        }
    }

    // The popup's window goes at once; what is seen going back into the bar is its picture.
    func close(_ window: NSWindow, card: NSRect? = nil, bar: NSRect, inset: CGFloat, radius: CGFloat, ink: Color) {
        guard window.isVisible else { return }
        turn += 1
        let now = turn
        defer { window.orderOut(nil); window.alphaValue = 1; window.ignoresMouseEvents = false }
        // Closed before anything of it was seen: there is nothing to take back.
        guard !Self.still, stage != nil || window.alphaValue > 0 else { remove(); return }
        // Half open, it turns back from where it is.
        if stage == nil || window.alphaValue > 0 {
            let card = card ?? window.frame
            let wanted = Self.shape(card: card, bar: bar, inset: inset, radius: radius)
            let picture = Self.picture(of: window, card: card)
            raise(wanted.shape, frame: wanted.frame, ink: ink, progress: 1, window: window)
            glass?.alphaValue = 1
            state.picture = picture
            stage?.rejoinAllDesktops()
            stage?.orderFrontRegardless()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.turn == now else { return }
            withAnimation(.timingCurve(0.45, 0, 0.55, 1, duration: Self.closeTime)) { self.state.progress = 0 }
            self.fadeGlass(to: 0, after: 0, over: Self.closeTime * 0.4)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeTime + 0.03) { [weak self] in
            guard let self, self.turn == now else { return }
            self.remove()
        }
    }

    // Everything at once: the popup is left visible or is put away by whoever asked.
    func cancel() {
        turn += 1
        target?.alphaValue = 1
        target?.ignoresMouseEvents = false
        remove()
    }

    private func fadeGlass(to alpha: CGFloat, after delay: Double, over time: Double) {
        guard let glass else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak glass] in
            guard let glass, self?.glass === glass else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = time
                glass.animator().alphaValue = alpha
            }
        }
    }

    private func raise(_ shape: LiquidShape, frame: NSRect, ink: Color, progress: CGFloat, window: NSWindow) {
        remove()
        let panel = FloatingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = window.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        state = LiquidState()
        state.progress = progress
        let host = NSHostingView(rootView: LiquidStage(state: state, shape: shape, ink: ink))
        host.sizingOptions = []
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        // The same blur as under the popup, in the same place.
        if let used = window.contentView?.subviews.compactMap({ $0 as? GlassView }).first {
            let card = shape.card
            let under = GlassView(frame: NSRect(x: card.minX, y: frame.height - card.maxY, width: card.width, height: card.height))
            content.addSubview(under)
            under.isLight = used.isLight
            under.density = used.density
            under.cut(to: RoundedRectangle(cornerRadius: shape.radius, style: .continuous), size: card.size)
            under.frame.origin = CGPoint(x: card.minX, y: frame.height - card.maxY)
            under.alphaValue = 0
            glass = under
        }
        host.frame = content.bounds
        content.addSubview(host)
        panel.contentView = content
        panel.setFrame(frame, display: false)
        stage = panel
        self.shape = shape
    }

    private func remove() {
        stage?.orderOut(nil)
        stage?.close()
        stage = nil
        shape = nil
        glass = nil
    }

    // What the window shows inside `card`. The frosted glass cannot be pictured and is left out.
    private static func picture(of window: NSWindow, card: NSRect) -> NSImage {
        guard let view = window.contentView else { return NSImage(size: card.size) }
        view.layoutSubtreeIfNeeded()
        let part = NSRect(x: card.minX - window.frame.minX, y: card.minY - window.frame.minY, width: card.width, height: card.height)
        let glass = view.subviews.filter { $0 is GlassView && !$0.isHidden }
        glass.forEach { $0.isHidden = true }
        defer { glass.forEach { $0.isHidden = false } }
        let image = NSImage(size: card.size)
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: part) {
            view.cacheDisplay(in: part, to: bitmap)
            image.addRepresentation(bitmap)
        }
        return image
    }
}

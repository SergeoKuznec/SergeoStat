import SwiftUI
import AppKit

// The running timer in "bubble" mode. It hangs beside the right end of the bar, as a bubble with two small circles,
// like a notification. When another window covers that place (a browser over the whole screen, say) it jumps to the
// bottom right corner of the screen, and when the place is free again it flies back. Windows are found by their
// frames alone, which needs no permission.
@MainActor final class TimerChip {
    private let panel = FloatingPanel()
    private let state = ChipState()
    private let beside: @MainActor () -> NSRect?
    private let corner: @MainActor () -> NSRect?
    private let occupied: @MainActor () -> [NSRect]
    private var poll: Timer?
    private var frames: Timer?
    private var flight: (from: NSRect, to: NSRect, start: TimeInterval)?
    private var freeCount = 0
    private static let flightTime: TimeInterval = 0.75
    static let size = TimerChipView.size

    // `beside` and `corner` give the window's frame at the bar and in the corner; `occupied` the frames of the app's own open panels.
    init(beside: @escaping @MainActor () -> NSRect?, corner: @escaping @MainActor () -> NSRect?, occupied: @escaping @MainActor () -> [NSRect]) {
        self.beside = beside
        self.corner = corner
        self.occupied = occupied
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
    }

    var isShown: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var isBeside: Bool { state.tail }

    // `from`: where it came from, such as the bubble that asked for the minutes.
    func show(from: NSRect?) {
        guard !panel.isVisible else { return }
        let view = TimerChipView(state: state, barColor: .current, textColor: .current, opacity: BarColor.current.opacity, stop: { Countdown.shared.stop() })
        panel.contentView = FirstMouseHostingView(rootView: view)
        state.tail = !blocked(at: beside())
        guard let target = place() else { return }
        panel.setFrame(target, display: true)
        if let from, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(NSRect(x: from.midX - target.width / 2, y: from.midY - target.height / 2, width: target.width, height: target.height), display: true)
            panel.alphaValue = 0
        } else {
            panel.alphaValue = 1
        }
        panel.orderFrontRegardless()
        if panel.frame != target { fly(to: target) }
        freeCount = 0
        poll = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        poll?.tolerance = 0.1
    }

    func hide() {
        poll?.invalidate()
        poll = nil
        frames?.invalidate()
        frames = nil
        flight = nil
        panel.orderOut(nil)
    }

    struct Seen { let id: Int; let frame: NSRect }

    // The windows of other apps on this desktop, front to back. Tiny ones and parts of the system are left out.
    nonisolated static func windows() -> [Seen] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let tallest = NSScreen.screens.first?.frame.height ?? 0
        var seen: [Seen] = []
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? Int32).map({ $0 != getpid() }) == true,
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let id = window[kCGWindowNumber as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  w >= 200, h >= 120 else { continue }
            seen.append(Seen(id: id, frame: NSRect(x: x, y: tallest - y - h, width: w, height: h)))
        }
        return seen
    }

    // Is the bubble's place, with a little room round it, covered by a window or by one of our own panels?
    nonisolated static func covered(_ place: NSRect, by others: [NSRect]) -> Bool {
        let bubble = NSRect(x: place.minX + TimerChipView.capsuleX, y: place.maxY - TimerChipView.capsuleY - TimerChipView.capsuleHeight,
                            width: TimerChipView.capsuleWidth, height: TimerChipView.capsuleHeight).insetBy(dx: -6, dy: -6)
        return others.contains { $0.intersects(bubble) }
    }

    private func blocked(at place: NSRect?) -> Bool {
        guard let place else { return false }
        return Self.covered(place, by: Self.windows().map(\.frame) + occupied())
    }

    private func place() -> NSRect? { state.tail ? beside() : corner() }

    private func follow() {
        guard panel.isVisible else { return }
        let blockedNow = blocked(at: beside())
        if blockedNow {
            freeCount = 0
            if state.tail { state.tail = false; if let c = corner() { fly(to: c) } }
        } else if !state.tail {
            // Back to the bar only when the place has been free for a while, so it does not flicker.
            freeCount += 1
            if freeCount >= 2, let b = beside() { state.tail = true; fly(to: b) }
        } else if flight != nil {
            if let b = beside() { flight?.to = b }
        } else if let b = beside(), panel.frame != b {
            panel.setFrame(b, display: true)
        }
        if !state.tail, flight == nil, let c = corner(), panel.frame != c { panel.setFrame(c, display: true) }
    }

    private func fly(to target: NSRect) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(target, display: true)
            panel.alphaValue = 1
            flight = nil
            return
        }
        flight = (panel.frame, target, ProcessInfo.processInfo.systemUptime)
        if frames == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
            RunLoop.main.add(timer, forMode: .common)
            frames = timer
        }
        step()
    }

    // Along a small arc, rising over the middle of the way, slow at both ends.
    private func step() {
        guard let flight else { frames?.invalidate(); frames = nil; return }
        let p = min(1, (ProcessInfo.processInfo.systemUptime - flight.start) / Self.flightTime)
        let e = CGFloat(p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2)
        let a = flight.from.origin, b = flight.to.origin
        let lift = min(90, hypot(b.x - a.x, b.y - a.y) * 0.25)
        let c = CGPoint(x: (a.x + b.x) / 2, y: max(a.y, b.y) + lift)
        let u = 1 - e
        let origin = CGPoint(x: u * u * a.x + 2 * u * e * c.x + e * e * b.x, y: u * u * a.y + 2 * u * e * c.y + e * e * b.y)
        panel.setFrame(NSRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: flight.to.size), display: true)
        panel.alphaValue = min(1, CGFloat(ProcessInfo.processInfo.systemUptime - flight.start) / 0.25)
        if p >= 1 {
            self.flight = nil
            frames?.invalidate()
            frames = nil
            panel.alphaValue = 1
        }
    }
}

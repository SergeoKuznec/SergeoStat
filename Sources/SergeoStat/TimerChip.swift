import SwiftUI
import AppKit

// The running timer in "bubble" mode. It hangs beside the right end of the bar, as a bubble with two small circles,
// like a notification. When another window covers that place (a browser over the whole screen, say) it jumps to the
// bottom right corner of the screen, and when the place is free again it flies back. Windows are found by their
// frames alone, which needs no permission.
@MainActor final class TimerChip {
    private let panel = FloatingPanel()
    private let state = ChipState()
    private let spot: @MainActor (ChipSide) -> NSRect?
    private let occupied: @MainActor () -> [NSRect]
    private var poll: Timer?
    private var frames: Timer?
    private var flight: (from: NSRect, to: NSRect, start: TimeInterval)?
    private var freeCount = 0
    // Set when you drag the bubble in the corner somewhere else: it stays there until a place beside the bar is free.
    private var moved = false
    private var lastSet = NSRect.zero
    private static let flightTime: TimeInterval = 0.75
    static let size = TimerChipView.size

    // `spot` gives the window's frame beside the right end of the bar, beside its left end, and in the corner;
    // `occupied` the frames of the app's own open panels.
    init(spot: @escaping @MainActor (ChipSide) -> NSRect?, occupied: @escaping @MainActor () -> [NSRect]) {
        self.spot = spot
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
        // Only in the corner: beside the bar it keeps to its place.
        panel.isMovableByWindowBackground = false
    }

    var isShown: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    var side: ChipSide { state.side }

    // `from`: where it came from, such as the bubble that asked for the minutes.
    func show(from: NSRect?) {
        guard !panel.isVisible else { return }
        let view = TimerChipView(state: state, barColor: .current, textColor: .current, opacity: BarColor.current.opacity, stop: { Countdown.shared.stop() })
        panel.contentView = FirstMouseHostingView(rootView: view)
        state.side = chooseSide()
        moved = false
        guard let target = spot(state.side) else { return }
        panel.setFrame(target, display: true)
        lastSet = target
        panel.isMovableByWindowBackground = state.side == .corner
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

    struct Seen { let id: Int; let pid: Int32; let frame: NSRect }

    // The windows of other apps on this desktop, front to back. Tiny ones and parts of the system are left out.
    nonisolated static func windows() -> [Seen] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let tallest = NSScreen.screens.first?.frame.height ?? 0
        var seen: [Seen] = []
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
                  ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0.05,
                  let id = window[kCGWindowNumber as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  w >= 200, h >= 120 else { continue }
            seen.append(Seen(id: id, pid: pid, frame: NSRect(x: x, y: tallest - y - h, width: w, height: h)))
        }
        return seen
    }

    // The window you work in: the front one of the app that is in front.
    nonisolated static func active(in seen: [Seen], frontPID: Int32?) -> Seen? {
        seen.first { $0.pid == frontPID } ?? seen.first
    }

    // Is the bubble's place, with a little room round it, covered by one of these frames?
    nonisolated static func covered(_ place: NSRect, side: ChipSide, by others: [NSRect]) -> Bool {
        let x = TimerChipView.capsuleLeft(side)
        let bubble = NSRect(x: place.minX + x, y: place.maxY - TimerChipView.capsuleY - TimerChipView.capsuleHeight,
                            width: TimerChipView.capsuleWidth, height: TimerChipView.capsuleHeight).insetBy(dx: -6, dy: -6)
        return others.contains { $0.intersects(bubble) }
    }

    // Beside the right end of the bar; if the window you work in is there, beside its left end; if it is there too, the corner.
    private func chooseSide() -> ChipSide {
        var taken = occupied()
        if let active = Self.active(in: Self.windows(), frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier) { taken.append(active.frame) }
        for side in [ChipSide.right, .left] {
            if let place = spot(side), !Self.covered(place, side: side, by: taken) { return side }
        }
        return .corner
    }

    private func follow() {
        guard panel.isVisible else { return }
        // A frame that is not the one set last is the work of the mouse.
        if state.side == .corner, flight == nil, !moved, hypot(panel.frame.minX - lastSet.minX, panel.frame.minY - lastSet.minY) > 3 { moved = true }
        let want = chooseSide()
        if state.side == .corner, want == .corner, moved { return }
        if want.rawValue > state.side.rawValue {
            freeCount = 0
            move(to: want)
        } else if want.rawValue < state.side.rawValue {
            // A better place only when it has been free for a while, so the bubble does not flicker.
            freeCount += 1
            if freeCount >= 2 { freeCount = 0; move(to: want) }
        } else {
            freeCount = 0
            if let target = spot(state.side) {
                if flight != nil { flight?.to = target; lastSet = target } else if panel.frame != target { panel.setFrame(target, display: true); lastSet = target }
            }
        }
    }

    private func move(to side: ChipSide) {
        state.side = side
        moved = false
        panel.isMovableByWindowBackground = side == .corner
        if let target = spot(side) { fly(to: target) }
    }

    private func fly(to target: NSRect) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(target, display: true)
            lastSet = target
            panel.alphaValue = 1
            flight = nil
            return
        }
        lastSet = target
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

import SwiftUI
import AppKit

// The running timer in "bubble" mode. A small chip sits in the top right corner of a window that is not the one you
// work in (the one at the front is yours), and flies along an arc to another when you change windows. With no other
// window it rests under the right end of the bar. Windows are found by their frames alone, which needs no permission.
@MainActor final class TimerChip {
    private let panel = FloatingPanel()
    private var host: FirstMouseHostingView<TimerChipView>?
    private let home: (NSSize) -> NSRect?
    private var poll: Timer?
    private var frames: Timer?
    private var windowID: Int?
    private var flight: (from: NSRect, to: NSRect, start: TimeInterval)?
    private static let flightTime: TimeInterval = 0.75

    init(home: @escaping (NSSize) -> NSRect?) {
        self.home = home
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
    }

    var isShown: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    // The id of the window it sits on; nil when it rests at the bar.
    var sitsOn: Int? { windowID }

    // `from`: where it came from, such as the bubble that asked for the minutes.
    func show(from: NSRect?) {
        guard !panel.isVisible else { return }
        let view = TimerChipView(barColor: .current, textColor: .current, opacity: BarColor.current.opacity, stop: { Countdown.shared.stop() })
        let host = FirstMouseHostingView(rootView: view)
        panel.contentView = host
        self.host = host
        let size = host.fittingSize
        let (id, target) = locate(size)
        windowID = id
        let start = from.map { NSRect(x: $0.midX - size.width / 2, y: $0.midY - size.height / 2, width: size.width, height: size.height) } ?? target
        panel.setFrame(start, display: true)
        panel.alphaValue = from == nil ? 1 : 0
        panel.orderFrontRegardless()
        fly(to: target)
        poll = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        poll?.tolerance = 0.1
    }

    func hide() {
        poll?.invalidate()
        poll = nil
        frames?.invalidate()
        frames = nil
        flight = nil
        windowID = nil
        panel.orderOut(nil)
    }

    struct Seen { let id: Int; let frame: NSRect }

    // The windows of other apps and of folders on this desktop, front to back. Tiny ones and parts of the system are left out.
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

    // The window to sit on: the first one behind the one at the front, if it is not hidden inside it.
    nonisolated static func pick(from seen: [Seen]) -> Seen? {
        guard let active = seen.first else { return nil }
        return seen.dropFirst().first { !active.frame.contains($0.frame) }
    }

    private func locate(_ size: NSSize) -> (Int?, NSRect) {
        if let other = Self.pick(from: Self.windows()) {
            let f = other.frame
            let x = max(f.minX + 8, f.maxX - size.width - 14)
            // Under the title bar, in the corner.
            return (other.id, NSRect(x: x.rounded(), y: (f.maxY - 36 - size.height).rounded(), width: size.width, height: size.height))
        }
        return (nil, home(size) ?? panel.frame)
    }

    private func follow() {
        guard let host, panel.isVisible else { return }
        let size = host.fittingSize
        let (id, target) = locate(size)
        if id != windowID {
            windowID = id
            fly(to: target)
        } else if flight != nil {
            flight?.to = target
        } else if panel.frame != target {
            panel.setFrame(target, display: true)
        }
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
        let size = NSSize(width: flight.from.width + (flight.to.width - flight.from.width) * e, height: flight.to.height)
        panel.setFrame(NSRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size), display: true)
        panel.alphaValue = min(1, CGFloat(ProcessInfo.processInfo.systemUptime - flight.start) / 0.25)
        if p >= 1 {
            self.flight = nil
            frames?.invalidate()
            frames = nil
            panel.alphaValue = 1
        }
    }
}

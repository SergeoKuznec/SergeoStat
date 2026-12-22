import SwiftUI
import AppKit

// The running timer in "bubble" mode. It hangs beside the right end of the bar, as a bubble with two small circles,
// like a notification. When another window covers that place (a browser over the whole screen, say) it jumps to the
// bottom right corner of the screen, and when the place is free again it flies back. Windows are found by their
// frames alone, which needs no permission.
@MainActor final class TimerChip {
    private let panel = FloatingPanel()
    private let state = ChipState()
    private let liquid = LiquidDrop()
    // The bar it drops from and goes back into, with what its corners take off each end.
    private let bar: @MainActor () -> (NSRect, CGFloat)?
    private var waiting: DispatchWorkItem?
    private let spot: @MainActor (ChipSide) -> NSRect?
    private let occupied: @MainActor () -> [NSRect]
    private var poll: Timer?
    private var frames: Timer?
    private var flight: (from: NSRect, to: NSRect, start: TimeInterval)?
    private var freeCount = 0
    // Set when you drag the bubble in the corner somewhere else: it stays there until a place beside the bar is free.
    private var moved = false
    private var lastSet = NSRect.zero
    // In the corner the bubble rises out of the way of what is under it while the pointer rests on it.
    private var lifted = false
    private var hoverTimer: Timer?
    private var liftFrames: Timer?
    private var mouseMonitor: Any?
    private var drag: (mouse: NSPoint, origin: NSPoint, active: Bool)?
    static let liftHeight: CGFloat = 80
    private static let flightTime: TimeInterval = 0.75
    static let size = TimerChipView.size

    // `spot` gives the window's frame beside the right end of the bar, beside its left end, and in the corner;
    // `occupied` the frames of the app's own open panels.
    init(spot: @escaping @MainActor (ChipSide) -> NSRect?, occupied: @escaping @MainActor () -> [NSRect], bar: @escaping @MainActor () -> (NSRect, CGFloat)?) {
        self.spot = spot
        self.bar = bar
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
    var side: ChipSide { state.side }

    // The bar the bubble stands right under; none when it has gone to another screen meanwhile.
    private func barAbove() -> (NSRect, CGFloat)? {
        guard let found = bar(), abs(panel.frame.maxY - found.0.minY) < 2, abs(panel.frame.midX - found.0.midX) < found.0.width else { return nil }
        return found
    }

    private var ink: Color { state.barColor.color(opacity: max(state.opacity, 0.92)) }

    // `from`: where it came from, such as the bubble that asked for the minutes. Beside the bar it drops from the
    // bar once that bubble has gone back; to the corner it flies.
    func show(from: NSRect?) {
        guard !panel.isVisible else { return }
        let view = TimerChipView(state: state, stop: { Countdown.shared.stop() })
        panel.contentView = FirstMouseHostingView(rootView: view)
        state.side = chooseSide()
        moved = false
        syncColors()
        guard let target = spot(state.side) else { return }
        panel.setFrame(target, display: true)
        lastSet = target
        if let from, state.side == .corner, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(NSRect(x: from.midX - target.width / 2, y: from.midY - target.height / 2, width: target.width, height: target.height), display: true)
            panel.alphaValue = 0
        } else {
            panel.alphaValue = 1
        }
        panel.rejoinAllDesktops()
        panel.orderFrontRegardless()
        if panel.frame != target { fly(to: target) }
        else if state.side != .corner {
            panel.alphaValue = 0
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.panel.isVisible, let (rect, inset) = self.barAbove() else { self?.panel.alphaValue = 1; return }
                self.liquid.open(self.panel, card: Self.bubbleRect(self.panel.frame, side: self.state.side), bar: rect, inset: inset,
                                 radius: TimerChipView.capsuleHeight / 2, ink: self.ink)
            }
            waiting = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (from == nil || LiquidDrop.still ? 0 : LiquidDrop.closeTime), execute: work)
        }
        freeCount = 0
        poll = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        poll?.tolerance = 0.1
        lifted = false
        let hover = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watchPointer() } }
        RunLoop.main.add(hover, forMode: .common)
        hoverTimer = hover
        // The panel never takes the mouse itself, so the drag is read here, from the events sent to it.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.mouse(event) ?? event }
        }
    }

    // The bubble itself, without the empty window around it.
    nonisolated static func bubbleRect(_ place: NSRect, side: ChipSide) -> NSRect {
        NSRect(x: place.minX + TimerChipView.capsuleLeft(side), y: place.maxY - TimerChipView.capsuleY - TimerChipView.capsuleHeight,
               width: TimerChipView.capsuleWidth, height: TimerChipView.capsuleHeight)
    }

    // Where the bubble stands in the corner: raised while the pointer is on it.
    private func rest(_ side: ChipSide) -> NSRect? {
        guard var place = spot(side) else { return nil }
        if side == .corner && lifted { place.origin.y += Self.liftHeight }
        return place
    }

    private func watchPointer() {
        guard panel.isVisible, state.side == .corner, !moved, drag == nil, flight == nil,
              let low = spot(.corner) else { return }
        let point = NSEvent.mouseLocation
        let down = Self.bubbleRect(low, side: .corner).insetBy(dx: -4, dy: -4)
        var zone = down
        if lifted { zone = zone.union(Self.bubbleRect(low.offsetBy(dx: 0, dy: Self.liftHeight), side: .corner).insetBy(dx: -6, dy: -6)) }
        let inside = zone.contains(point)
        if inside == lifted { return }
        lifted = inside
        if let target = rest(.corner) { glide(to: target) }
    }

    // A quick move, for the rise and the drop.
    private func glide(to target: NSRect) {
        liftFrames?.invalidate()
        lastSet = target
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.setFrame(target, display: true); return }
        let from = panel.frame.origin, start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let p = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.18)
                let e = CGFloat(1 - pow(1 - p, 3))
                self.panel.setFrameOrigin(NSPoint(x: (from.x + (target.minX - from.x) * e).rounded(), y: (from.y + (target.minY - from.y) * e).rounded()))
                if p >= 1 { timer.invalidate(); self.liftFrames = nil }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        liftFrames = timer
    }

    // Drag with the mouse, in the corner only. A click that does not move still reaches the stop button.
    private func mouse(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel, state.side == .corner else { return event }
        let point = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            drag = (point, panel.frame.origin, false)
            return event
        case .leftMouseDragged:
            guard var current = drag else { return event }
            if !current.active {
                guard hypot(point.x - current.mouse.x, point.y - current.mouse.y) > 3 else { return event }
                current.active = true
                moved = true
                lifted = false
                liftFrames?.invalidate()
                liftFrames = nil
                flight = nil
            }
            panel.setFrameOrigin(NSPoint(x: current.origin.x + point.x - current.mouse.x, y: current.origin.y + point.y - current.mouse.y))
            lastSet = panel.frame
            drag = current
            return nil
        case .leftMouseUp:
            let was = drag?.active == true
            drag = nil
            return was ? nil : event
        default:
            return event
        }
    }

    // When the time is up the bubble swells slightly and settles, three times and slowly, to be noticed.
    private var pulseFrames: Timer?
    static let pulseCount = 3
    static let pulseTime: TimeInterval = 1.1
    func pulse() {
        guard panel.isVisible else { return }
        pulseFrames?.invalidate()
        pulseFrames = nil
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        let start = ProcessInfo.processInfo.systemUptime, total = Self.pulseTime * Double(Self.pulseCount)
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let t = ProcessInfo.processInfo.systemUptime - start
                if t >= total { self.state.scale = 1; timer.invalidate(); self.pulseFrames = nil; return }
                // Rises and falls once per beat.
                self.state.scale = 1 + 0.15 * CGFloat(0.5 - 0.5 * cos(2 * .pi * t / Self.pulseTime))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pulseFrames = timer
    }

    func hide() {
        pulseFrames?.invalidate()
        pulseFrames = nil
        state.scale = 1
        hoverTimer?.invalidate()
        hoverTimer = nil
        liftFrames?.invalidate()
        liftFrames = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        drag = nil
        lifted = false
        poll?.invalidate()
        poll = nil
        frames?.invalidate()
        frames = nil
        flight = nil
        let unseen = panel.alphaValue == 0
        waiting?.cancel()
        waiting = nil
        if panel.isVisible, state.side != .corner, !unseen, let (rect, inset) = barAbove() {
            liquid.close(panel, card: Self.bubbleRect(panel.frame, side: state.side), bar: rect, inset: inset,
                         radius: TimerChipView.capsuleHeight / 2, ink: ink)
        } else {
            liquid.cancel()
            panel.orderOut(nil)
        }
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
        let bubble = bubbleRect(place, side: side).insetBy(dx: -6, dy: -6)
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

    // The built-in screen can be kept black whatever the bar colour is; the bubble follows the bar on its own screen.
    private func syncColors() {
        let screen = panel.screen ?? NSScreen.main
        let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let kept = MainScreenBlack.isOn && id != 0 && CGDisplayIsBuiltin(id) != 0
        let bar: BarColor = kept ? .black : .current
        if state.barColor != bar { state.barColor = bar }
        if state.textColor != TextColor.current { state.textColor = TextColor.current }
        let opacity = kept ? 1 : BarColor.current.opacity
        if state.opacity != opacity { state.opacity = opacity }
    }

    private func follow() {
        guard panel.isVisible else { return }
        syncColors()
        // A frame that is not the one set last is the work of the mouse.
        if state.side == .corner, flight == nil, !moved, liftFrames == nil, drag == nil, hypot(panel.frame.minX - lastSet.minX, panel.frame.minY - lastSet.minY) > 3 { moved = true }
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
            if let target = rest(state.side) {
                if flight != nil { flight?.to = target; lastSet = target } else if panel.frame != target, liftFrames == nil { panel.setFrame(target, display: true); lastSet = target }
            }
        }
    }

    private func move(to side: ChipSide) {
        waiting?.cancel()
        liquid.cancel()
        state.side = side
        moved = false
        lifted = false
        liftFrames?.invalidate()
        liftFrames = nil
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

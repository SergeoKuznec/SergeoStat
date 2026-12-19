import AppKit
import SwiftUI
import Combine
import ServiceManagement

extension NSWindow {
    // Told again, before a window is shown, that it belongs to every desktop. A window that has been hidden for a
    // while can lose that on the window server's side, while AppKit still believes it has it: it then opens on one
    // desktop only, not on the full screen one in front. Setting the same value again does nothing, so it is
    // taken off first.
    func rejoinAllDesktops() {
        // A window already to be seen here has nothing to rejoin, and one with the keyboard is left in peace.
        guard !(isVisible && isOnActiveSpace) else { return }
        let wanted = collectionBehavior
        collectionBehavior = []
        collectionBehavior = wanted
    }
}

// The one panel that takes the keyboard: it holds the address field of the ping and trace bubble.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
final class FloatingPanel: NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}
// The drop's own view: a click on the bubble sends it back at once.
final class DropContainer: NSView {
    var clicked: (() -> Void)?
    // Where the bubble stands; the rest of the window is clear air.
    var bubble = NSRect.zero
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if bubble.contains(convert(event.locationInWindow, from: nil)) { clicked?() } }
}
final class TrackingView: NSView {
    var entered:(()->Void)?;var exited:(()->Void)?;var clicked:(()->Void)?;var menuProvider:(()->NSMenu)?
    // Clicks within `cornerZone` have a meaning of their own.
    var cornerZone:ClosedRange<CGFloat>?;var cornerClicked:(()->Void)?
    var uncoverZone:ClosedRange<CGFloat>?;var uncoverClicked:(()->Void)?
    var menuOpening:(()->Void)?
    // Curved wings at the sides are decoration: hover and left clicks count only between them. The menu opens anywhere.
    var sideInset:CGFloat=0 { didSet { if sideInset != oldValue { updateTrackingAreas() } } }
    private var activeRect:NSRect { bounds.insetBy(dx:sideInset,dy:0) }
    override func updateTrackingAreas() { super.updateTrackingAreas();trackingAreas.forEach(removeTrackingArea);addTrackingArea(NSTrackingArea(rect:activeRect,options:[.activeAlways,.mouseEnteredAndExited],owner:self,userInfo:nil)) }
    override func setFrameSize(_ size:NSSize) { super.setFrameSize(size);updateTrackingAreas() }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
    override func mouseEntered(with event:NSEvent) { entered?() }
    override func mouseExited(with event:NSEvent) { exited?() }
    override func mouseDown(with event:NSEvent) { let point=convert(event.locationInWindow,from:nil);guard sideInset == 0 || activeRect.contains(point) else { return };if uncoverZone?.contains(point.x) == true { uncoverClicked?() } else if cornerZone?.contains(point.x) == true { cornerClicked?() } else { clicked?() } }
    override func rightMouseDown(with event:NSEvent) { if let menu=menuProvider?() { menuOpening?();NSMenu.popUpContextMenu(menu,with:event,for:self) } }
}
// Let AppKit route compact clicks to its tracking container.
private final class DisplayHostingView<Content:View>: NSHostingView<Content> { override func hitTest(_ point:NSPoint)->NSView? { nil } }
// The panel never becomes key, so the very first click must already reach the controls.
final class FirstMouseHostingView<Content:View>: NSHostingView<Content> { override func acceptsFirstMouse(for event:NSEvent?)->Bool { true } }

@MainActor final class ScreenWidget {
    let screen: NSScreen
    let monitor: Monitor
    let compact = FloatingPanel()
    let expanded = FloatingPanel()
    private(set) var pinned = false
    var isExpanded = false
    var hoverWork: DispatchWorkItem?
    var leaveWork: DispatchWorkItem?
    var subscriptions: Set<AnyCancellable> = []
    var menuProvider: (() -> NSMenu)?
    var toggleLayout: (() -> Void)?
    var quitProcess: ((QuitTarget) -> Void)?
    var openFolder: ((Int) -> Void)?
    // What the panel shows now, and the copy of its lists kept while the cursor rests on a row.
    private var shown: Sample?
    private var held: Sample?
    private var unholdWork: DispatchWorkItem?
    // Counted by row: the next row may report the cursor before the previous one reports losing it.
    private var hoveredRows: Set<UUID> = []
    // Set after a layout switch leaves the cursor outside the new frame.
    private var holdWork: DispatchWorkItem?
    // Critical state: a short side-to-side wobble with a slight puff of the compact bar.
    private static let shakePause: TimeInterval = 4
    private static let calmBeforeWobble: TimeInterval = 60
    private var criticalSeen: TimeInterval?
    private static let shakeDuration: TimeInterval = 0.6
    private static let shakeAmplitude: CGFloat = 6
    private static let shakeSwings = 3.0
    // Peak growth, about 2 mm on screen: per side and downwards.
    private static let swellPeak = CGSize(width: 5, height: 8)
    private static let demoShake = CommandLine.arguments.contains("--demo-shake")
    private var shakeCycle: Timer?
    private var shakeFrames: Timer?
    private var shakeOffset: CGFloat = 0
    private var swell = CGSize.zero
    private var compactRoot: CompactView?
    // Where the compact bar rests; the wobble is applied on top of it.
    private var compactRest = NSRect.zero
    private var header: TrackingView!
    private var expandedHost: FirstMouseHostingView<ExpandedView>?
    private var expandedScroll: NSScrollView?
    private var compactHost: DisplayHostingView<CompactView>?
    private var compactGlass: GlassView?
    private var expandedGlass: GlassView?
    private var outlineMask: CAShapeLayer?
    private let shadow = PanelShadow()
    let drop = FloatingPanel()
    let probe = KeyPanel()
    let timerPanel = KeyPanel()

    init(screen: NSScreen, monitor: Monitor) {
        self.screen = screen
        self.monitor = monitor
        for panel in [compact, expanded, drop, probe, timerPanel] as [NSPanel] {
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
        header = TrackingView()
        header.entered = { [weak self] in self?.enter() }
        header.exited = { [weak self] in self?.leave() }
        header.clicked = { [weak self] in self?.clickBar() }
        // Having chosen something else on the bar, the cursor resting there is no longer a wish for the panel.
        header.cornerClicked = { [weak self] in self?.hoverWork?.cancel();if let slot = FolderShortcuts.barSlot { self?.openFolder?(slot) } }
        header.uncoverClicked = { [weak self] in self?.uncover() }
        header.menuOpening = { [weak self] in self?.hoverWork?.cancel() }
        header.menuProvider = { [weak self] in self?.menuProvider?() ?? NSMenu() }
        compact.contentView = header
        let body = TrackingView()
        body.entered = { [weak self] in self?.enter() }
        body.exited = { [weak self] in self?.leave() }
        body.menuProvider = { [weak self] in self?.menuProvider?() ?? NSMenu() }
        expanded.contentView = body
        monitor.$sample.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &subscriptions)
        refresh()
        compact.rejoinAllDesktops()
        compact.orderFrontRegardless()
    }

    private var notchWidth: CGFloat {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return 0 }
        return max(0, right.minX - left.maxX)
    }
    private var headerCenter: CGFloat {
        if notchWidth > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return (left.maxX + right.minX) / 2
        }
        return screen.frame.midX
    }
    // On a notched screen the menu bar can reach a point below the notch: the bar ends where the menu bar does.
    // Without a notch it ends a point higher, above the menu bar's edge line, so it does not seem to hang below it.
    private var headerHeight: CGFloat {
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return notchWidth > 0 ? max(screen.safeAreaInsets.top, menuBar) : max(24, menuBar - 1)
    }

    func refresh() {
        // A queued refresh may arrive after the widget was closed.
        guard !subscriptions.isEmpty else { return }
        updateCompact()
        updateShake()
        if isExpanded {
            updateExpanded()
            if mouseIsInside { releaseHold() }
            else if !pinned { leave() }
        }
    }

    // The countdown moves every second; the panel does not need to.
    func tickBar() {
        guard !subscriptions.isEmpty else { return }
        updateCompact()
    }

    // The main screen option keeps the built-in display solid black, to match its notch, whatever is chosen.
    private var keptBlack: Bool { MainScreenBlack.isOn && CGDisplayIsBuiltin(screen.displayID) != 0 }
    private var barColor: BarColor { keptBlack ? .black : .current }
    private var barOpacity: Double { keptBlack ? 1 : barColor.opacity }

    // The dynamic bar moves on the built-in screen; on a Mac without one, on the main monitor.
    private var movesWithMenus: Bool {
        DynamicBar.isOn && !MenuSpace.shared.menus.isEmpty
            && (CGDisplayIsBuiltin(screen.displayID) != 0
                || CGDisplayIsMain(screen.displayID) != 0 && !NSScreen.screens.contains { CGDisplayIsBuiltin($0.displayID) != 0 })
    }

    // Without a notch there is no other side to go to: the whole bar steps right, clear of the menus.
    // Distances are from the screen's left edge.
    private var clearOfMenus: CGFloat?
    private var pillShown: CGFloat?
    private var slideFrom: CGFloat?
    private var slideStart: TimeInterval = 0
    private var slideFrames: Timer?

    private func pillLeft(_ width: CGFloat) -> CGFloat {
        let centred = headerCenter - screen.frame.minX - width / 2
        let now = ProcessInfo.processInfo.systemUptime
        // Like the split, it stays put under the cursor and under an open panel.
        let steps = movesWithMenus && !uncovering
        if !steps || !(drawingFrame || isExpanded || mouseIsInside) {
            let end = steps ? MenuSpace.shared.menus.map(\.upperBound).max() : nil
            let wanted = end.map { min($0 + 8, screen.frame.width - width).rounded() }.flatMap { $0 > centred ? $0 : nil }
            if wanted != clearOfMenus {
                clearOfMenus = wanted
                if let pillShown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    slideFrom = pillShown
                    slideStart = now
                    if slideFrames == nil {
                        slideFrames = repeatingTimer(1.0 / 60) { widget in widget.drawingFrame = true; widget.updateCompact(); widget.drawingFrame = false }
                    }
                }
            }
        }
        // Readings may widen while the bar is held at the right end.
        var left = min(clearOfMenus ?? centred, screen.frame.width - width)
        if let from = slideFrom {
            let part = (now - slideStart) / Self.glideDuration
            if part < 1 && !isExpanded { left = from + (left - from) * Self.eased(part) }
            else { endSlide() }
        }
        pillShown = left
        return left
    }

    private func endSlide() {
        slideFrames?.invalidate()
        slideFrames = nil
        slideFrom = nil
    }

    private static func eased(_ part: Double) -> CGFloat {
        CGFloat(part < 0.5 ? 4 * part * part * part : 1 - pow(2 - 2 * part, 3) / 2)
    }

    // The arrangement now on screen, kept while the bar is in use.
    private var shownSplit: Int?

    // The split that hides the least of the menus; among equals the one nearest the usual arrangement.
    private func split(for root: CompactView) -> Int {
        // Asked for by a click on the bar itself, so the cursor resting there does not hold it back.
        if uncovering { shownSplit = root.usualSplit; return root.usualSplit }
        let count = root.blocks.count
        // Not under the cursor, nor under an open panel.
        if let shownSplit, drawingFrame || isExpanded || mouseIsInside { return min(shownSplit, count - 1) }
        let notchLeft = headerCenter - notchWidth / 2 - screen.frame.minX
        var candidate = root
        let best = (0..<count).map { split -> (split: Int, hidden: CGFloat) in
            candidate.split = split
            // The wings of the flared style cover menus too.
            let bar = (notchLeft - candidate.leftEar - candidate.flare)...(notchLeft + notchWidth + candidate.rightEar + candidate.flare)
            return (split, MenuSpace.covered(MenuSpace.shared.menus, by: bar).rounded())
        }.min { ($0.hidden, abs($0.split - root.usualSplit)) < ($1.hidden, abs($1.split - root.usualSplit)) }
        shownSplit = best?.split ?? root.usualSplit
        return shownSplit ?? 0
    }

    // The sign at the end of a bar that stepped aside: back to its usual place for a few seconds, then aside again.
    private var uncovering = false
    // The readings are on their way back to the right side of a bar that keeps still.
    private var returning = false
    private var uncoverUntil: TimeInterval = 0
    private var uncoverTimer: Timer?
    private var asideFrame = NSRect.zero

    func uncover() {
        guard NSApp.modalWindow == nil else { return }
        // What was last seen serves at once; should the icons have changed, the bar follows.
        IconSpace.shared.refresh()
        // A click on the countdown starts it over.
        if uncovering { uncoverUntil = ProcessInfo.processInfo.systemUptime + CompactView.secondsAway; watchUncover(every: 0.05); return updateCompact() }
        pinned = false
        fold()
        asideFrame = compactRest
        uncovering = true
        returning = false
        uncoverUntil = ProcessInfo.processInfo.systemUptime + CompactView.secondsAway
        watchUncover(every: 0.05)
        updateCompact()
    }

    private func watchUncover(every interval: TimeInterval) {
        uncoverTimer?.invalidate()
        uncoverTimer = repeatingTimer(interval) { widget in
            let left = widget.uncoverUntil - ProcessInfo.processInfo.systemUptime
            // The ring runs down; once empty there is nothing more to draw, only a cursor to wait out.
            if left > -0.1 { widget.updateCompact() }
            else if interval < 0.2 { return widget.watchUncover(every: 0.25) }
            // Not back onto a cursor busy with an icon, nor away from under an open panel.
            guard left <= 0, !widget.isExpanded, !widget.mouseIsInside, !widget.mouseIsWhereBarStood else { return }
            widget.endUncover()
            widget.updateCompact()
        }
    }

    private func endUncover() {
        uncoverTimer?.invalidate()
        uncoverTimer = nil
        uncovering = false
        returning = !movesWithMenus && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && compactRoot.map { ($0.split ?? 0) > $0.usualSplit } == true
    }

    private var mouseIsWhereBarStood: Bool {
        let point = NSEvent.mouseLocation
        return asideFrame.insetBy(dx: 0, dy: -1).contains(point)
    }

    // Resting on the sign is no wish for the panel.
    private var mouseIsOnSign: Bool {
        let point = NSEvent.mouseLocation
        return header.uncoverZone?.contains(point.x - compact.frame.minX) == true && point.y >= compact.frame.minY - 1
    }

    // The answer of a speed check or an AI limit: two small circles roll out from the end of the bar, to the right and
    // down, then a bubble with the figures. It stays five seconds with a ring running down, and goes back the same way.
    private static let dropStay: TimeInterval = 5
    private static let dropIn: TimeInterval = 0.95
    private static let dropOut: TimeInterval = 0.7
    private var dropHost: DisplayHostingView<DropView>?
    private var dropSize = NSSize.zero
    private var dropText = ""
    private var dropService: AIService?
    private var dropUsed: Double?
    private var dropQueue: [(text: String, service: AIService?, used: Double?, sound: SoundKind?)] = []
    private var dropStart: TimeInterval = 0
    private var dropRetract: TimeInterval?
    // How far out the three pieces were when it was sent back.
    private var dropFrom: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    private var dropFrames: Timer?
    private var dropGrown: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)

    func showDrop(_ text: String, service: AIService? = nil, used: Double? = nil, sound: SoundKind? = nil) {
        guard !tucked else { return }
        guard NSApp.modalWindow == nil, !isExpanded else { return }
        // One at a time: the next waits for the one on show to go back.
        if dropFrames != nil { dropQueue.append((text, service, used, sound)); return }
        dropText = text
        dropService = service
        dropUsed = used
        dropStart = ProcessInfo.processInfo.systemUptime
        dropRetract = nil
        dropGrown = (0, 0, 0)
        if !(drop.contentView is DropContainer) {
            let container = DropContainer()
            container.clicked = { [weak self] in self?.retractDrop() }
            drop.contentView = container
        }
        let host = DisplayHostingView(rootView: dropView(left: Self.dropStay))
        dropHost?.removeFromSuperview()
        drop.contentView?.addSubview(host)
        dropHost = host
        dropSize = NSSize(width: ceil(DropView.bubbleLeft + dropView(left: Self.dropStay).bubbleWidth), height: DropView.height)
        host.frame = NSRect(origin: .zero, size: dropSize)
        (drop.contentView as? DropContainer)?.bubble = NSRect(x: DropView.bubbleLeft, y: 0, width: dropSize.width - DropView.bubbleLeft, height: DropView.bubbleHeight + 4)
        // Under the end of the bar, kept on the screen.
        let x = min(compactRest.maxX - 46, screen.frame.maxX - dropSize.width - 6)
        drop.setFrame(NSRect(x: x.rounded(), y: compactRest.minY - dropSize.height + DropView.lift, width: dropSize.width, height: dropSize.height), display: false)
        drop.rejoinAllDesktops()
        drop.orderFrontRegardless()
        if let sound { Sounds.play(sound) }
        if dropFrames == nil { dropFrames = repeatingTimer(1.0 / 60) { $0.dropFrame() } }
        dropFrame()
    }

    private func dropView(left: Double) -> DropView {
        var view = DropView(text: dropText, service: dropService, used: dropUsed, secondsLeft: left, total: Self.dropStay, grown: dropGrown, barColor: barColor, textColor: TextColor.current)
        view.opacity = barOpacity
        return view
    }

    // The panel opening shows the same figures: the drop goes back at once.
    private func retractDrop() {
        guard dropFrames != nil, dropRetract == nil else { return }
        dropRetract = ProcessInfo.processInfo.systemUptime
        dropFrom = dropGrown
    }

    private func dropFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let backAt = dropRetract ?? dropStart + Self.dropIn + Self.dropStay
        // Out: the circles first, the bubble springs a little past its size. Back: the bubble, then the circles.
        func ease(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); return CGFloat(1 - pow(1 - c, 3)) }
        func spring(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); let k = 1.9; return CGFloat(1 + (k + 1) * pow(c - 1, 3) + k * pow(c - 1, 2)) }
        var left = min(Self.dropStay, max(0, dropStart + Self.dropIn + Self.dropStay - now))
        if now < backAt {
            let t = now - dropStart
            dropGrown = still ? (1, 1, 1) : (ease(t / 0.38), ease((t - 0.14) / 0.42), spring((t - 0.34) / 0.6))
        } else {
            let r = (now - backAt) / Self.dropOut
            if r >= 1 || still { return endDrop() }
            dropGrown = (min(dropFrom.0, 1 - ease((r - 0.55) / 0.45)), min(dropFrom.1, 1 - ease((r - 0.3) / 0.4)), min(dropFrom.2, 1 - ease(r / 0.55)))
            left = min(Self.dropStay, max(0, dropStart + Self.dropIn + Self.dropStay - (dropRetract ?? now)))
        }
        dropHost?.rootView = dropView(left: left)
    }

    // An unticked service takes its bubbles with it, the one on show and those waiting.
    func forgetDrops(of service: AIService) {
        dropQueue.removeAll { $0.service == service }
        if dropService == service { retractDrop() }
    }

    private func endDrop(clearing: Bool = false) {
        dropFrames?.invalidate()
        dropFrames = nil
        drop.orderOut(nil)
        if clearing { dropQueue.removeAll(); return }
        if !dropQueue.isEmpty {
            let next = dropQueue.removeFirst()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showDrop(next.text, service: next.service, used: next.used, sound: next.sound) }
        }
    }

    // The ping and trace bubble: the same two circles and bubble as the drop, but it stays until it is closed.
    private let growth = BubbleGrowth()
    private var probeFrames: Timer?
    private var probeStart: TimeInterval = 0
    private var probeRetract: TimeInterval?
    private var probeFrom: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    var probeIsOpen: Bool { probe.isVisible && probeRetract == nil }

    // The panel gives way to the bubble, so that the two do not lie over each other.
    func foldPanel() {
        hoverWork?.cancel()
        leaveWork?.cancel()
        releaseHold()
        if pinned { pinned = false }
        if isExpanded { setExpanded(false) }
    }

    func showProbe() {
        guard !tucked else { return }
        if probeIsOpen { probe.rejoinAllDesktops(); probe.makeKeyAndOrderFront(nil); return }
        closeTimer()
        retractDrop()
        probeRetract = nil
        probeStart = ProcessInfo.processInfo.systemUptime
        growth.all = (0, 0, 0)
        if !(probe.contentView is FirstMouseHostingView<ProbeView>) {
            probe.contentView = FirstMouseHostingView(rootView: ProbeView(growth: growth, barColor: barColor, textColor: TextColor.current, opacity: barOpacity, close: { [weak self] in self?.closeProbe() }))
        } else {
            (probe.contentView as? FirstMouseHostingView<ProbeView>)?.rootView = ProbeView(growth: growth, barColor: barColor, textColor: TextColor.current, opacity: barOpacity, close: { [weak self] in self?.closeProbe() })
        }
        growth.height = ProbeView.bubbleHeight(rows: NetProbe.shared.rows.count, limit: probeLimit)
        let size = NSSize(width: ProbeView.width, height: ProbeView.windowHeight(bubble: growth.height))
        let x = min(compactRest.maxX - 46, screen.frame.maxX - size.width - 6)
        probe.setFrame(NSRect(x: x.rounded(), y: compactRest.minY - size.height + DropView.lift, width: size.width, height: size.height), display: false)
        probe.rejoinAllDesktops()
        probe.makeKeyAndOrderFront(nil)
        probeSub = NetProbe.shared.$rows.sink { [weak self] rows in self?.fitProbe(rows.count) }
        // A panel that does not activate the app may still not get the keys; then the app steps forward.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.probeIsOpen, !self.probe.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.probe.rejoinAllDesktops()
            self.probe.makeKeyAndOrderFront(nil)
        }
        if probeFrames == nil { probeFrames = repeatingTimer(1.0 / 60) { $0.probeFrame() } }
        probeFrame()
    }

    // The bubble grows down with the answer, but never past half the height of the screen.
    private var probeLimit: CGFloat { (screen.frame.height * 0.5).rounded() }
    private var probeSub: AnyCancellable?

    private func fitProbe(_ rows: Int) {
        guard probe.isVisible, probeRetract == nil else { return }
        let target = ProbeView.bubbleHeight(rows: rows, limit: probeLimit)
        let old = growth.height
        guard target != old else { return }
        func resize(_ bubble: CGFloat) {
            let height = ProbeView.windowHeight(bubble: bubble)
            var frame = probe.frame
            frame.origin.y = frame.maxY - height
            frame.size.height = height
            probe.setFrame(frame, display: true)
        }
        // Growing: the window first, the bubble follows. Shrinking: the bubble first, the window after.
        if target > old { resize(target); growth.height = target }
        else {
            growth.height = target
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                if let self, self.probe.isVisible, self.growth.height == target { resize(target) }
            }
        }
    }

    func closeProbe(at once: Bool = false) {
        guard probe.isVisible else { return }
        NetProbe.shared.stop()
        if once || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return endProbe() }
        guard probeRetract == nil else { return }
        probeRetract = ProcessInfo.processInfo.systemUptime
        probeFrom = growth.all
        if probeFrames == nil { probeFrames = repeatingTimer(1.0 / 60) { $0.probeFrame() } }
    }

    private func probeFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        func ease(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); return CGFloat(1 - pow(1 - c, 3)) }
        func spring(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); let k = 1.9; return CGFloat(1 + (k + 1) * pow(c - 1, 3) + k * pow(c - 1, 2)) }
        if let back = probeRetract {
            let r = (now - back) / Self.dropOut
            if r >= 1 { return endProbe() }
            growth.all = (min(probeFrom.0, 1 - ease((r - 0.55) / 0.45)), min(probeFrom.1, 1 - ease((r - 0.3) / 0.4)), min(probeFrom.2, 1 - ease(r / 0.55)))
        } else {
            let t = now - probeStart
            if t >= Self.dropIn || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                growth.all = (1, 1, 1)
                probeFrames?.invalidate()
                probeFrames = nil
            } else {
                growth.all = (ease(t / 0.38), ease((t - 0.14) / 0.42), spring((t - 0.34) / 0.6))
            }
        }
    }

    private func endProbe() {
        probeSub = nil
        probeFrames?.invalidate()
        probeFrames = nil
        probeRetract = nil
        probe.orderOut(nil)
    }

    // For the tour of the bar's abilities: the panel opened or closed, and everything of the tour put away.
    func showForDemo(_ open: Bool) {
        if open != pinned { togglePin() }
    }
    func resetForDemo() {
        if pinned { togglePin() }
        endDrop(clearing: true)
    }

    // The bubble that asks for the minutes: it hangs from the right end of the bar, like the ping and trace bubble.
    private let timerGrowth = BubbleGrowth()
    private var timerFrames: Timer?
    private var timerStart: TimeInterval = 0
    private var timerRetract: TimeInterval?
    private var timerFrom: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    var timerIsOpen: Bool { timerPanel.isVisible && timerRetract == nil }

    // Where the running timer's bubble hangs: beside the right end of the bar, its circles leading from it; beside
    // the left end when the first place is taken; or in the bottom right corner, the bubble 6 points from both edges.
    func chipSpot(_ side: ChipSide) -> NSRect {
        let size = TimerChip.size
        switch side {
        case .right:
            return NSRect(x: min(compactRest.maxX - 46, screen.frame.maxX - size.width - 6).rounded(),
                          y: (compactRest.minY - size.height + DropView.lift).rounded(), width: size.width, height: size.height)
        case .left:
            return NSRect(x: max(compactRest.minX + 46 - size.width, screen.frame.minX + 6).rounded(),
                          y: (compactRest.minY - size.height + DropView.lift).rounded(), width: size.width, height: size.height)
        case .corner:
            let area = screen.visibleFrame
            return NSRect(x: (area.maxX - 6 - TimerChipView.capsuleX - TimerChipView.capsuleWidth).rounded(),
                          y: (area.minY + 6 - (size.height - TimerChipView.capsuleY - TimerChipView.capsuleHeight)).rounded(), width: size.width, height: size.height)
        }
    }

    private func placeTimer() {
        let height = ProbeView.windowHeight(bubble: TimerBubbleView.bubbleHeight)
        let x = min(compactRest.maxX - 46, screen.frame.maxX - TimerBubbleView.width - 6)
        timerPanel.setFrame(NSRect(x: x.rounded(), y: compactRest.minY - height + DropView.lift, width: TimerBubbleView.width, height: height), display: true)
    }

    func showTimer() {
        guard !tucked else { return }
        if timerIsOpen { timerPanel.rejoinAllDesktops(); timerPanel.makeKeyAndOrderFront(nil); return }
        retractDrop()
        closeProbe()
        timerRetract = nil
        timerStart = ProcessInfo.processInfo.systemUptime
        timerGrowth.all = (0, 0, 0)
        let view = TimerBubbleView(growth: timerGrowth, barColor: barColor, textColor: TextColor.current, opacity: barOpacity,
                                   close: { [weak self] in self?.closeTimer() })
        if let host = timerPanel.contentView as? FirstMouseHostingView<TimerBubbleView> { host.rootView = view }
        else { timerPanel.contentView = FirstMouseHostingView(rootView: view) }
        placeTimer()
        timerPanel.rejoinAllDesktops()
        timerPanel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.timerIsOpen, !self.timerPanel.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.timerPanel.rejoinAllDesktops()
            self.timerPanel.makeKeyAndOrderFront(nil)
        }
        runTimerFrames()
    }

    func closeTimer(at once: Bool = false) {
        guard timerPanel.isVisible else { return }
        if once || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return endTimer() }
        guard timerRetract == nil else { return }
        timerRetract = ProcessInfo.processInfo.systemUptime
        timerFrom = timerGrowth.all
        runTimerFrames()
    }

    private func runTimerFrames() {
        if timerFrames == nil { timerFrames = repeatingTimer(1.0 / 60) { $0.timerFrame() } }
        timerFrame()
    }

    private func timerFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        func ease(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); return CGFloat(1 - pow(1 - c, 3)) }
        func spring(_ t: Double) -> CGFloat { let c = max(0, min(1, t)); let k = 1.9; return CGFloat(1 + (k + 1) * pow(c - 1, 3) + k * pow(c - 1, 2)) }
        if let back = timerRetract {
            let r = (now - back) / Self.dropOut
            if r >= 1 { return endTimer() }
            timerGrowth.all = (min(timerFrom.0, 1 - ease((r - 0.55) / 0.45)), min(timerFrom.1, 1 - ease((r - 0.3) / 0.4)), min(timerFrom.2, 1 - ease(r / 0.55)))
        } else {
            let t = now - timerStart
            if t >= Self.dropIn || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                timerGrowth.all = (1, 1, 1)
                timerFrames?.invalidate()
                timerFrames = nil
            } else {
                timerGrowth.all = (ease(t / 0.38), ease((t - 0.14) / 0.42), spring((t - 0.34) / 0.6))
            }
        }
    }

    private func endTimer() {
        timerFrames?.invalidate()
        timerFrames = nil
        timerRetract = nil
        timerPanel.orderOut(nil)
    }

    // A change of arrangement is travelled, not jumped: unhurried, easing out of rest and into it.
    private static let glideDuration: TimeInterval = 0.9
    private var glideFrom: CompactView.Placement?
    private var glideStart: TimeInterval = 0
    private var glideFrames: Timer?
    private var drawingFrame = false

    private func glide(_ root: inout CompactView) {
        let now = ProcessInfo.processInfo.systemUptime
        // From wherever the readings are at this moment, should the menus change again on the way.
        // The bar starts out in its plain arrangement, before any menu has been read: it travels from there too.
        var before = compactRoot
        if let plain = before, plain.split == nil { before?.split = plain.usualSplit }
        if let shown = before, root.split != nil, root.changesSides(from: shown),
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            glideFrom = shown.placement
            glideStart = now
            if glideFrames == nil {
                // A frame only moves the bar along: where it is going was settled when the menus changed.
                glideFrames = repeatingTimer(1.0 / 60) { widget in widget.drawingFrame = true; widget.updateCompact(); widget.drawingFrame = false }
            }
        }
        guard let from = glideFrom else { return }
        let part = (now - glideStart) / Self.glideDuration
        // An opening panel finds the bar already there: it hangs from where the bar ends up.
        guard root.split != nil, !isExpanded, part < 1 else { return endGlide() }
        root.glide = from.toward(root.settled, Self.eased(part))
    }

    private func endGlide() {
        glideFrames?.invalidate()
        glideFrames = nil
        glideFrom = nil
        // Back where it came from: from the next turn of the loop the bar is as it was.
        if returning { returning = false; DispatchQueue.main.async { [weak self] in self?.updateCompact() } }
    }

    private func updateCompact() {
        var root = CompactView(sample: monitor.sample, notchWidth: notchWidth, height: headerHeight, style: BarStyle.current, attached: isExpanded,
                               barColor: barColor, textColor: TextColor.current, showOffender: false,
                               alerts: !Alerts.muted, showPower: PowerReading.isShown)
        root.barOpacity = barOpacity
        let builtIn = CGDisplayIsBuiltin(screen.displayID) != 0
        root.showTemperature = Extra.temperature.isOnBar(builtIn: builtIn)
        root.showNetwork = Extra.network.isOn
        root.showDisk = Extra.disk.isOnBar(builtIn: builtIn)
        root.timerText = TimerDisplay.current == .bar ? Countdown.shared.text : nil
        root.awake = KeepAwake.shared.isOn
        root.showDevices = Extra.devices.isOn
        root.hasFolder = FolderShortcuts.barSlot != nil
        root.textSize = BarTextSize.current
        root.fitted = FittedBar.isOn
        root.tight = CompactBar.isOn && CGDisplayIsBuiltin(screen.displayID) != 0
        root.openFolder = { [weak header] in header?.cornerClicked?() }
        root.togglePanel = { [weak self] in self?.togglePin() }
        root.uncover = { [weak self] in self?.uncover() }
        if Extra.aiLimits.isOn && Extra.aiLimitsInBar.isOnBar(builtIn: builtIn) {
            // Only services with figures: an empty ring would be a permanent blank on a Mac without that tool.
            root.rings = AIService.allCases.filter(\.isShown).compactMap { service in
                AILimits.shared.usage[service].map { (service: service, used: $0.isSpent ? 100 : $0.session?.used, back: $0.comeback()) }
            }
        }
        // The arrow takes the readings off the right side; the dynamic bar's own sign brings them back to it.
        let clears = ClearArrow.isOn && notchWidth > 0
        if clears || movesWithMenus { IconSpace.shared.refresh(olderThan: 30) }
        if notchWidth > 0 && (movesWithMenus || clears) {
            // Set before the room is measured: the sign has its place on the bar.
            root.uncoverSign = clears
            // A bar that keeps still is split only for the trip and the way back: otherwise it stays as it was,
            // even on both sides of the notch.
            if clears && uncovering {
                let edge = headerCenter + notchWidth / 2
                root = root.cleared(room: headerCenter - notchWidth / 2 - screen.frame.minX,
                                    clear: IconSpace.shared.reach.map { screen.frame.maxX - $0 - 6 - edge })
            }
            else if movesWithMenus { root.split = split(for: root) }
            else if returning { root.split = root.usualSplit }
            root.uncoverSign = clears || root.split.map { $0 < root.usualSplit } == true
        }
        if notchWidth == 0 { root.uncoverSign = clearOfMenus != nil && movesWithMenus }
        if root.uncoverSign && !uncovering {
            let edge = notchWidth > 0 ? headerCenter + notchWidth / 2 : screen.frame.minX + (clearOfMenus ?? 0)
            root.uncoverSign = root.needsSign(endingAt: { edge + (notchWidth > 0 ? 0 : $0.leftEar + $0.flare) + $0.rightEar + $0.flare },
                                              icons: IconSpace.shared.reach.map { screen.frame.maxX - $0 })
        }
        if uncovering { root.secondsBack = max(0, uncoverUntil - ProcessInfo.processInfo.systemUptime) }
        // The panel hangs centred under the bar. Where the screen edge would push it aside, the bar is even while it is open.
        if isExpanded && (root.fitted || root.split != nil) && notchWidth > 0 {
            let width = ExpandedView.width(neck: root.leftEar + notchWidth + root.rightEar, wide: wideFits && PanelLayout.current == .wide)
            let middle = headerCenter + (root.rightEar - root.leftEar) / 2
            if middle - width / 2 < screen.frame.minX || middle + width / 2 > screen.frame.maxX { root.fitted = false;root.split = nil;root.uncoverSign = false }
        }
        glide(&root)
        let host: DisplayHostingView<CompactView>
        if let existing = compactHost {
            host = existing
            host.rootView = root
        } else {
            host = DisplayHostingView(rootView: root)
            compactHost = host
            header.addSubview(host)
        }
        let fitting = host.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        if host.frame.size != size {
            host.frame = NSRect(origin: .zero, size: size)
        }
        // Ears differ in width, so anchor by the left one to keep the gap on the real notch.
        let x = notchWidth > 0 ? headerCenter - notchWidth / 2 - root.leftEar - root.flare : screen.frame.minX + pillLeft(size.width)
        compactRest = NSRect(x: x.rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        var joined = root
        if isExpanded {
            joined.joinLift = ExpandedView.lift(neck: neck(flare: root.flare), wide: wideFits && PanelLayout.current == .wide)
        }
        compactRoot = joined
        header.sideInset = root.flare
        // Same size, different outline: the host has to take the new view even when no swell changes.
        host.rootView = joined
        placeCompact()
    }

    private func place(_ panel: NSPanel, _ frame: NSRect) {
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // The top edge stays on the screen edge and the centre stays put while the bar grows.
    private func placeCompact() {
        guard var view = compactRoot, let host = compactHost else { return }
        let size = NSSize(width: compactRest.width + 2 * swell.width, height: compactRest.height + swell.height)
        if view.swell != swell || host.rootView.swell != swell {
            view.swell = swell
            host.rootView = view
        }
        if host.frame.size != size { host.frame = NSRect(origin: .zero, size: size) }
        view.swell = swell
        header.cornerZone = view.folderZone(width: size.width)
        header.uncoverZone = view.uncoverZone(width: size.width)
        glaze(&compactGlass, in: header, shape: view.outline, size: size, on: view.barColor.blurs(opacity: barOpacity), light: view.barColor.isLight, density: view.barColor.density(opacity: barOpacity))
        place(compact, NSRect(x: compactRest.minX - swell.width + shakeOffset, y: compactRest.maxY - size.height + tuck * (size.height + 4),
                              width: size.width, height: size.height))
    }

    // The bar slides up off the screen while a remote desktop is in front, and comes back down afterwards.
    // 0 is the bar in its place, 1 is all of it above the screen.
    private var tuck: CGFloat = 0
    private(set) var tucked = false
    private var tuckFrames: Timer?
    private var tuckFrom: CGFloat = 0
    private var tuckStart: TimeInterval = 0
    private static let tuckTime: TimeInterval = 0.5
    // Where the bar stands when it is in its place, in screen coordinates.
    var barRect: NSRect { compactRest }
    var isBuiltIn: Bool { CGDisplayIsBuiltin(screen.displayID) != 0 }

    // The bar waits until the window has finished opening out, then leaves calmly. A window that only passes
    // under it, on its way somewhere else, never moves it. It comes back as soon as the window is gone.
    var coveredSince: TimeInterval?
    private static let coverWait: TimeInterval = 1
    func cover(_ covered: Bool) {
        guard covered else { coveredSince = nil; setTucked(false); return }
        let now = ProcessInfo.processInfo.systemUptime
        let since = coveredSince ?? now
        coveredSince = since
        if now - since >= Self.coverWait { setTucked(true) }
    }
    func setTucked(_ value: Bool) {
        guard value != tucked, !subscriptions.isEmpty else { return }
        tucked = value
        if value {
            // Nothing the bar owns stays behind on the screen.
            pinned = false
            foldPanel()
            endDrop(clearing: true)
            closeProbe(at: true)
            if probe.isVisible { endProbe() }
            closeTimer(at: true)
            endBurst()
        } else {
            compact.rejoinAllDesktops()
            compact.orderFrontRegardless()
        }
        let target: CGFloat = value ? 1 : 0
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            tuck = target
            placeCompact()
            if value { compact.orderOut(nil) }
            return
        }
        tuckFrom = tuck
        tuckStart = ProcessInfo.processInfo.systemUptime
        tuckFrames?.invalidate()
        tuckFrames = repeatingTimer(1.0 / 60) { widget in widget.stepTuck() }
        stepTuck()
    }

    private func stepTuck() {
        let p = min(1, (ProcessInfo.processInfo.systemUptime - tuckStart) / Self.tuckTime)
        // Soft at both ends.
        let e = CGFloat(p * p * (3 - 2 * p))
        let target: CGFloat = tucked ? 1 : 0
        tuck = tuckFrom + (target - tuckFrom) * e
        placeCompact()
        if p >= 1 {
            tuckFrames?.invalidate()
            tuckFrames = nil
            if tucked { compact.orderOut(nil) }
        }
    }

    // Adds, reshapes or removes the blur under the SwiftUI content.
    private func glaze<S: Shape>(_ glass: inout GlassView?, in parent: NSView, shape: S, size: NSSize, on: Bool, light: Bool, density: Double) {
        guard on else {
            glass?.removeFromSuperview()
            glass = nil
            return
        }
        let view = glass ?? GlassView(frame: .zero)
        if glass == nil {
            parent.addSubview(view, positioned: .below, relativeTo: nil)
            glass = view
        }
        view.isLight = light
        view.density = density
        view.cut(to: shape, size: size)
    }

    // The window keeps the panel's outline while the content scrolls or slides inside it: nothing but the
    // shoulders may enter the strip beside the bar.
    private func clip(_ view: NSView, to shape: PanelShape, size: NSSize) {
        view.wantsLayer = true
        let mask = outlineMask ?? CAShapeLayer()
        // The shape counts from the top; this view's layer counts from the bottom.
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.path = shape.path(in: CGRect(origin: .zero, size: size)).cgPath.copy(using: &flip)
        view.layer?.mask = mask
        CATransaction.commit()
        outlineMask = mask
    }

    // One wobble when a state turns critical; another only after a minute without it. The demo wobbles on and on.
    private func updateShake() {
        if Self.demoShake {
            guard shakeCycle == nil else { return }
            shakeCycle = repeatingTimer(Self.shakePause) { $0.startBurst() }
            startBurst()
        } else if !Alerts.muted && monitor.sample.alert >= 2 {
            let now = ProcessInfo.processInfo.systemUptime
            if criticalSeen.map({ now - $0 > Self.calmBeforeWobble }) ?? true { startBurst() }
            criticalSeen = now
        }
    }

    // One wobble as a reminder, also with alerts off: the user asked for what has just finished.
    func nudge() { startBurst() }

    // Common modes keep the motion going while a menu is tracking.
    private func repeatingTimer(_ interval: TimeInterval, _ action: @escaping @MainActor (ScreenWidget) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // Everything the bar can cover during a burst: wobble and puff to the sides, puff downwards.
    private var mouseIsNearBurst: Bool {
        let side = Self.shakeAmplitude + Self.swellPeak.width + 1
        let area = NSRect(x: compactRest.minX - side, y: compactRest.minY - Self.swellPeak.height - 1,
                          width: compactRest.width + 2 * side, height: compactRest.height + Self.swellPeak.height + 2)
        return area.contains(NSEvent.mouseLocation)
    }

    // Never move the bar under or away from the cursor, away from an open panel, or on a sleeping display.
    private func startBurst() {
        guard shakeFrames == nil, !isExpanded, !tucked, !mouseIsNearBurst, CGDisplayIsAsleep(screen.displayID) == 0,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let start = ProcessInfo.processInfo.systemUptime
        shakeFrames = repeatingTimer(1.0 / 60) { widget in
            let progress = (ProcessInfo.processInfo.systemUptime - start) / Self.shakeDuration
            guard progress < 1, !widget.mouseIsNearBurst else { widget.endBurst(); return }
            widget.shakeOffset = (Self.shakeAmplitude * CGFloat(sin(progress * Self.shakeSwings * 2 * .pi) * (1 - progress))).rounded()
            let puff = CGFloat(sin(progress * .pi))
            widget.swell = CGSize(width: (Self.swellPeak.width * puff).rounded(), height: (Self.swellPeak.height * puff).rounded())
            widget.placeCompact()
        }
    }

    private func endBurst() {
        shakeFrames?.invalidate()
        shakeFrames = nil
        guard shakeOffset != 0 || swell != .zero else { return }
        shakeOffset = 0
        swell = .zero
        placeCompact()
    }

    private func stopShake() {
        shakeCycle?.invalidate()
        shakeCycle = nil
        endBurst()
    }

    // The cursor at the very top of a screen sits on the frame's excluded edge, hence the 1 pt margin.
    private var mouseIsInside: Bool {
        let point = NSEvent.mouseLocation
        return compact.frame.insetBy(dx: (compactRoot?.flare ?? 0) - 1, dy: -1).contains(point)
            || (isExpanded && expanded.frame.insetBy(dx: -1, dy: -1).contains(point) && !isBesideNeck(point))
    }

    // A panel wider than the bar has empty strips on both sides of the bar's lower edge.
    private func isBesideNeck(_ point: NSPoint) -> Bool {
        let flare = compactRoot?.flare ?? 0
        let left = compactRest.minX + flare, right = compactRest.maxX - flare
        let lift = expandedHost?.rootView.lift ?? 0
        return expanded.frame.width > right - left + 1 && point.y > expanded.frame.maxY - lift
            && (point.x < left - lift || point.x > right + lift)
    }

    private static let edgeMargin: CGFloat = 8
    private var wideFits: Bool { screen.frame.width >= ExpandedView.wideWidth + 2 * Self.edgeMargin }

    // The new frame may no longer be under the cursor: stay open until it returns, or for a short grace period.
    func applyLayout() {
        guard isExpanded else { return }
        releaseHold()
        releaseLists()
        // The bar too: where its lit edge stops depends on the layout.
        updateCompact()
        updateExpanded()
        guard !pinned, !mouseIsInside else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.holdWork = nil
            self?.leave()
        }
        holdWork = work
        leaveWork?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private func releaseHold() {
        holdWork?.cancel()
        holdWork = nil
    }

    // The width of the bar the panel's shoulders embrace. None where a bar without a notch stands so near the screen
    // edge that the panel cannot centre under it: it then hangs from the bar with a straight top.
    private func neck(flare: CGFloat) -> CGFloat? {
        let width = compactRest.width - 2 * flare
        let half = ExpandedView.width(neck: width, wide: wideFits && PanelLayout.current == .wide) / 2
        return compactRest.midX - half < screen.frame.minX - 1 || compactRest.midX + half > screen.frame.maxX + 1 ? nil : width
    }

    private func updateExpanded() {
        guard let content = expanded.contentView else { return }
        let flare = compactRoot?.flare ?? 0
        let neck = neck(flare: flare)
        var sample = monitor.sample
        if let held { sample.processes = held.processes; sample.processesAt = held.processesAt; sample.topGPU = held.topGPU; sample.gpuState = held.gpuState }
        shown = sample
        var root = ExpandedView(sample: sample, history: monitor.history, neck: neck,
                                barColor: barColor, textColor: TextColor.current, alerts: !Alerts.muted, pinned: pinned,
                                wide: wideFits && PanelLayout.current == .wide, wideFits: wideFits,
                                togglePin: { [weak self] in self?.togglePin() },
                                // Deferred: switching replaces the view whose button is still handling the click.
                                toggleLayout: { [weak self] in DispatchQueue.main.async { self?.toggleLayout?() } })
        root.barOpacity = barOpacity
        root.showDevices = Extra.devices.isOn
        root.showBusiest = Extra.busiest.isOn
        root.showAILimits = Extra.aiLimits.isOn
        root.folders = FolderShortcuts.paths
        var view = root
        // Deferred: the dialog replaces the panel whose button is still handling the click.
        // A timer, not the main queue: a dialog run from a main-queue block would stall every update behind it.
        view.quit = { [weak self] target in Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated { self?.quitProcess?(target) } } }
        // Deferred like quitting: choosing a folder opens a dialog over the panel.
        view.openFolder = { [weak self] slot in Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { _ in MainActor.assumeIsolated { self?.openFolder?(slot) } } }
        view.hold = { [weak self] row, inside in self?.holdLists(row, inside) }
        let host: FirstMouseHostingView<ExpandedView>
        if let existing = expandedHost {
            host = existing
            host.rootView = view
        } else {
            host = FirstMouseHostingView(rootView: view)
            expandedHost = host
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = host
            content.addSubview(scroll)
            expandedScroll = scroll
        }
        let fitting = host.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        if host.frame.size != size { host.setFrameSize(size) }
        let height = min(size.height, floor(screen.frame.height - headerHeight - 12))
        let scrollFrame = NSRect(x: 0, y: 0, width: size.width, height: height)
        if expandedScroll?.frame != scrollFrame { expandedScroll?.frame = scrollFrame }
        if let scroll = expandedScroll { scroll.verticalScrollElasticity = .none }
        glaze(&expandedGlass, in: content, shape: root.outline, size: scrollFrame.size, on: root.barColor.blurs(opacity: barOpacity), light: root.barColor.isLight, density: root.barColor.density(opacity: barOpacity))
        clip(content, to: root.outline, size: scrollFrame.size)
        // Centred under the bar's body, its top edge level with the bar's lower one, so the two read as one shape.
        let x = max(screen.frame.minX, min(compactRest.midX - size.width / 2, screen.frame.maxX - size.width))
        place(expanded, NSRect(x: x.rounded(), y: compactRest.minY - height + root.lift, width: size.width, height: height))
        if let bar = compactRoot {
            shadow.cast([(bar.outline.path(in: CGRect(origin: .zero, size: compactRest.size)).cgPath, compactRest),
                         (root.outline.path(in: CGRect(origin: .zero, size: scrollFrame.size)).cgPath, expanded.frame)], below: compactRest.minY)
        }
    }

    func enter(again: Bool = false) {
        guard NSApp.modalWindow == nil, !tucked else { return }
        endBurst()
        // Reaching for the bar means "Time!" has been seen.
        Countdown.shared.acknowledge()
        releaseHold()
        leaveWork?.cancel()
        hoverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, NSApp.modalWindow == nil, self.mouseIsInside else { return }
            if self.mouseIsOnSign { return self.enter(again: true) }
            self.setExpanded(true)
        }
        hoverWork = work
        let delay = again ? max(0.2, HoverDelay.current.seconds) : HoverDelay.current.seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func leave() {
        hoverWork?.cancel()
        leaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.pinned, self.holdWork == nil, !self.mouseIsInside else { return }
            self.setExpanded(false)
        }
        leaveWork = work
        // Half a second of grace: a cursor that slips off the edge can come back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // A click on the bar opens at once, without waiting out the hover; it does not keep the panel open, that is
    // what the pin in the panel is for. On a pinned panel it lets go of the pin.
    func clickBar() {
        // Not while the bar is on its way out: the panel would be left without it.
        guard NSApp.modalWindow == nil, !tucked else { return }
        if pinned { togglePin(); return }
        releaseHold()
        hoverWork?.cancel()
        leaveWork?.cancel()
        setExpanded(true)
        updateExpanded()
    }

    func togglePin() {
        guard NSApp.modalWindow == nil else { return }
        releaseHold()
        hoverWork?.cancel()
        pinned.toggle()
        if pinned || mouseIsInside {
            setExpanded(true)
            updateExpanded()
        } else {
            setExpanded(false)
        }
    }

    // Rows must not trade places between aiming at a cross and clicking it.
    private func holdLists(_ row: UUID, _ inside: Bool) {
        if inside { hoveredRows.insert(row) } else { hoveredRows.remove(row) }
        unholdWork?.cancel()
        if !hoveredRows.isEmpty { if held == nil { held = shown }; return }
        // A short wait, so moving from one row to the next does not re-sort in between.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.held = nil
            if self.isExpanded { self.updateExpanded() }
        }
        unholdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // Forgets every hovered row, also those that vanished without saying so.
    private func releaseLists() {
        unholdWork?.cancel()
        hoveredRows = []
        held = nil
    }

    // A panel opened again starts without leftover hover marks or a held list.
    private func discardPanelContent() {
        releaseLists()
        expandedScroll?.removeFromSuperview()
        expandedScroll = nil
        expandedHost = nil
    }

    // Out of the way of a dialog; the pin is kept for afterwards.
    func fold() {
        hoverWork?.cancel()
        setExpanded(false)
    }

    func restorePin() {
        pinned = true
        setExpanded(true)
    }

    func setExpanded(_ value: Bool) {
        guard isExpanded != value else { return }
        isExpanded = value
        if value { endBurst(); retractDrop(); dropQueue.removeAll() }
        if !value { releaseHold() }
        monitor.expandedCount += value ? 1 : -1
        updateCompact()
        if value {
            discardPanelContent()
            updateExpanded()
            // Glass starts invisible, so no frame of it shows before the fade.
            expanded.alphaValue = barColor.blurs(opacity: barOpacity) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 1
            expanded.rejoinAllDesktops()
            expanded.orderFrontRegardless()
            shadow.show(duration: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.unrollDuration)
            unroll()
        } else {
            shadow.hide()
            expanded.orderOut(nil)
        }
    }

    private static let unrollDuration: TimeInterval = 0.48
    // A gentle start and a long soft landing.
    private static let unrollCurve = CAMediaTimingFunction(controlPoints: 0.33, 0.6, 0.2, 1)

    // The panel flows out from under the bar: its content slides down inside its own final outline.
    private func unroll() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let view = expanded.contentView else { return }
        // The blur ignores layer masks and would stand there at full size, so glass fades in instead.
        guard !barColor.blurs(opacity: barOpacity) else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.unrollDuration * 0.7
                expanded.animator().alphaValue = 1
            }
            return
        }
        view.layoutSubtreeIfNeeded()
        let slide = CABasicAnimation(keyPath: "sublayerTransform.translation.y")
        slide.fromValue = view.bounds.height
        slide.toValue = 0
        slide.duration = Self.unrollDuration
        slide.timingFunction = Self.unrollCurve
        view.layer?.add(slide, forKey: "unroll")
    }

    func close() {
        tuckFrames?.invalidate()
        tuckFrames = nil
        // Nothing is to be drawn again once closed.
        returning = false
        endGlide()
        endSlide()
        endUncover()
        returning = false
        endDrop(clearing: true)
        closeProbe(at: true)
        if probe.isVisible { endProbe() }
        closeTimer(at: true)
        stopShake()
        releaseHold()
        hoverWork?.cancel()
        leaveWork?.cancel()
        if isExpanded {
            isExpanded = false
            monitor.expandedCount -= 1
        }
        subscriptions.removeAll()
        compact.orderOut(nil)
        expanded.orderOut(nil)
        shadow.close()
        compact.close()
        expanded.close()
        drop.close()
        probe.close()
        timerPanel.close()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    var widgets: [ScreenWidget] = []
    lazy var demo = Demo(self)
    lazy var chip = TimerChip(
        spot: { [weak self] side in self?.chipWidget()?.chipSpot(side) },
        occupied: { [weak self] in (self?.widgets ?? []).filter(\.isExpanded).map { $0.expanded.frame } })
    func chipWidget() -> ScreenWidget? { widgets.first { $0.screen.frame.contains(NSEvent.mouseLocation) } ?? widgets.first }
    private var alertSub: AnyCancellable?
    private var lastAlert = 0
    // A warning has begun and the bubble that names the heaviest process waits for a fresh list of processes.
    private var alertSince: Date?
    var observers: [(NotificationCenter, NSObjectProtocol)] = []
    var restoreTimer: Timer?
    private var rebuildWork: DispatchWorkItem?
    private var pinnedDisplays: Set<CGDirectDisplayID> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything reads a setting.
        Demo.recoverAfterCrash()
        FirstRun.apply()
        monitor.start()
        alertSub = monitor.$sample.sink { [weak self] sample in DispatchQueue.main.async { self?.noteAlert(sample) } }
        rebuild()
        startExtras()
        // An open panel already shows the result.
        SpeedTest.shared.onFinish = { [weak self] in
            guard let self, !self.widgets.contains(where: \.isExpanded) else { return }
            self.widgets.forEach { $0.nudge() }
            // The result drops from the bar of the screen the pointer is on.
            let test = SpeedTest.shared
            let text = test.failed ? "Speed check failed" : test.last.map { "↓ \(speed($0.download))   ↑ \(speed($0.upload))" }
            let target = self.widgets.first { $0.screen.frame.contains(NSEvent.mouseLocation) } ?? self.widgets.first
            if let text { target?.showDrop(text, sound: .speed) }
        }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.scheduleRebuild() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.monitor.setPaused(.screensAsleep, true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.monitor.setPaused(.screensAsleep, false) }
        startTuckWatch()
        // Shortly after launch, then a few times a day.
        later(2) { $0.askForMenus() }
        later(15) { $0.checkForUpdates(asked: false) }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdates(asked: false) }
        }
    }

    // The dynamic bar stands still until allowed: said at every launch for as long as that is so.
    private func askForMenus() {
        guard DynamicBar.isOn, !MenuSpace.isAllowed else { return }
        // Not over another dialog: asked once that is gone.
        guard !confirming, NSApp.modalWindow == nil else { return later(30) { $0.askForMenus() } }
        let alert = NSAlert()
        alert.messageText = "The dynamic bar needs your permission"
        alert.informativeText = "To stay off the menus, SergeoStat has to know where they are. Choose Open Settings, then turn SergeoStat on in the list."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Not now")
        alert.addButton(withTitle: "Turn off dynamic bar")
        switch folded({ NSApp.activate(); return alert.runModal() }) {
        case .alertFirstButtonReturn: openAccessibility()
        case .alertThirdButtonReturn: toggleDynamic()
        default: break
        }
    }

    private var updateTimer: Timer?
    private var lowDevices: Set<String> = []
    private var extras: AnyCancellable?

    private func startExtras() {
        Countdown.shared.onTick = { [weak self] in self?.widgets.forEach { $0.tickBar() } }
        Countdown.shared.onChange = { [weak self] in self?.widgets.forEach { $0.refresh() }; self?.syncTimerChip() }
        TimerModel.shared.onOpen = { [weak self] in
            guard let self else { return }
            let widget = self.widgets.first { $0.isExpanded } ?? self.widgets.first
            DispatchQueue.main.async { widget?.foldPanel(); widget?.showTimer() }
        }
        Countdown.shared.onFinish = { [weak self] in
            // A timer that ends while the bar is hidden brings it back.
            self?.unhide()
            self?.wobble(times: 3)
            self?.chip.pulse()
            Sounds.ring(.timer)
        }
        KeepAwake.shared.onChange = { [weak self] in self?.widgets.forEach { $0.refresh() } }
        AILimits.shared.onChange = { [weak self] in self?.widgets.forEach { $0.refresh() } }
        NetProbe.shared.onOpen = { [weak self] in
            guard let self else { return }
            let widget = self.widgets.first { $0.isExpanded } ?? self.widgets.first
            // Not from inside the click that is still being handled in the panel.
            DispatchQueue.main.async { widget?.foldPanel(); widget?.showProbe() }
        }
        AILimits.shared.onAlarm = { [weak self] service, window, limit, line in
            guard let self else { return }
            let monthly = AILimits.shared.usage[service]?.monthly == true
            let name = window == 0 ? "5h" : monthly ? "month" : "week"
            var text = line >= 100 ? "\(service.title) \(name) limit used up" : "\(service.title) \(name) \(Int(limit.used.rounded()))%"
            if let resets = limit.resets {
                let when = Calendar.current.isDateInToday(resets) ? resets.formatted(date: .omitted, time: .shortened)
                    : monthly ? resets.formatted(.dateTime.day().month(.abbreviated)) : resets.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                text += " · back \(when)"
            }
            let target = self.widgets.first { $0.screen.frame.contains(NSEvent.mouseLocation) } ?? self.widgets.first
            target?.nudge()
            target?.showDrop(text, service: service, used: limit.used, sound: .limits)
        }
        AILimits.shared.apply()
        IconSpace.shared.onChange = { [weak self] in self?.widgets.forEach { $0.refresh() } }
        MenuSpace.shared.onChange = { [weak self] in self?.widgets.forEach { $0.refresh() } }
        // Another app, another menu. Asked again a moment later: some apps build their menu after coming forward.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification) {
            guard DynamicBar.isOn else { return }
            $0.later(0.15) { _ in MenuSpace.shared.refresh() }
            $0.later(1.2) { _ in MenuSpace.shared.refresh() }
        }
        // With alerts on, one wobble when a device's battery runs low, not again until it has been charged or reconnected.
        extras = monitor.$sample.sink { [weak self] sample in
            guard let self else { return }
            if DynamicBar.isOn { MenuSpace.shared.refresh() }
            let low = Set(sample.devices.filter(\.isLow).map(\.name))
            let fresh = !low.subtracting(self.lowDevices).isEmpty
            self.lowDevices = low
            // After the bars have taken this sample.
            if fresh && !Alerts.muted { self.later(0.3) { $0.wobble(times: 1); Sounds.play(.battery) } }
        }
    }

    private func wobble(times: Int) {
        widgets.forEach { $0.nudge() }
        if times > 1 { later(1.2) { $0.wobble(times: times - 1) } }
    }

    private var available: Update?
    private var checking = false
    // A click that arrives during a check of its own accord still gets an answer.
    private var answerOwed = false
    private var installing = false

    // A timer, not the main queue: a dialog run from a main-queue block would stall every update behind it.
    private func later(_ delay: TimeInterval, _ action: @escaping @MainActor (AppDelegate) -> Void) {
        Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    // `asked`: from the menu, so the outcome is always told. On its own it speaks only of a version not announced yet.
    func checkForUpdates(asked: Bool) {
        guard asked || Updater.checksAutomatically, !installing, Updater.currentVersion != nil else { return }
        if asked { answerOwed = true }
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            do {
                let update = try await Updater.latest()
                checking = false
                let asked = answerOwed
                answerOwed = false
                available = update
                if let update {
                    if !asked && Updater.installsAutomatically { later(0) { $0.installQuietly(update) } }
                    else if asked || Updater.announced != update.version { later(0) { $0.offer(update, asked: asked) } }
                } else if asked {
                    later(0) { $0.tell("SergeoStat is up to date", "Version \(Updater.currentVersion ?? "") is the latest release.") }
                }
            } catch {
                checking = false
                let asked = answerOwed
                answerOwed = false
                // Without a connection the next check will try again; only a click deserves an error.
                if asked { later(0) { $0.tell("Could not check for updates", error.localizedDescription) } }
            }
        }
    }

    private func tell(_ title: String, _ text: String) {
        guard !confirming else { return }
        _ = ask(title, text, nil)
    }

    private func offer(_ update: Update, asked: Bool) {
        // Not over another dialog, and not while the bar is hidden: the menu or the next check offers it again.
        // Found while a dialog was up, such as the one at launch: offered once that is gone.
        if confirming && !asked { return later(60) { $0.offer(update, asked: false) } }
        guard !confirming, !installing, asked || restoreTimer == nil else { return }
        Updater.announced = update.version
        let text = "You have \(Updater.currentVersion ?? ""). SergeoStat downloads the new version from GitHub, checks its signature, replaces itself and starts again."
        guard ask("SergeoStat \(update.version) is available", text, "Update") else { return }
        install(update)
    }

    private func install(_ update: Update) {
        installing = true
        let bundle = Bundle.main.bundleURL
        Task { @MainActor in
            do {
                try await Updater.install(update, over: bundle)
                do {
                    try Updater.openAfterQuit(bundle)
                    NSApp.terminate(nil)
                } catch {
                    // The new version is already in place: only the restart is left to the user.
                    available = nil
                    installing = false
                    later(0) { $0.tell("SergeoStat \(update.version) is installed", "Quit SergeoStat and open it again to use it.") }
                }
            } catch {
                installing = false
                later(0) { $0.offerDownload(error.localizedDescription) }
            }
        }
    }

    private var wantsSilentUpdates: Bool { Updater.installsAutomatically && Updater.checksAutomatically }

    // Nothing a restart would cut short or take away: no menu, panel or dialog in use, no timer, no keeping awake,
    // no speed test, and not while the bar is hidden.
    private var isQuiet: Bool {
        // An open menu runs the run loop in its tracking mode.
        RunLoop.main.currentMode != .eventTracking && !confirming && NSApp.modalWindow == nil && restoreTimer == nil && !widgets.contains(where: \.isExpanded)
            && Countdown.shared.text == nil && !KeepAwake.shared.isOn && !SpeedTest.shared.running && !NetProbe.shared.running && !demo.running
    }

    private var quietWait: Timer?
    private func whenQuiet(_ action: @escaping @MainActor (AppDelegate) -> Void) {
        quietWait?.invalidate()
        if isQuiet { return action(self) }
        quietWait = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.whenQuiet(action) }
        }
    }

    // Installs without a word, at a moment nobody is busy with the app. Should it fail, the old copy stays, the
    // new version is announced once like any other, and the next check tries again.
    private func installQuietly(_ update: Update) {
        whenQuiet { app in
            guard app.wantsSilentUpdates, !app.installing else { return }
            app.installing = true
            let bundle = Bundle.main.bundleURL
            Task { @MainActor in
                do {
                    try await Updater.install(update, over: bundle) { app.wantsSilentUpdates }
                    app.whenQuiet { app in
                        // Unticked meanwhile: no restart. The new version, in place already, starts the next time.
                        guard app.wantsSilentUpdates else { app.available = nil;app.installing = false;return }
                        do {
                            try Updater.openAfterQuit(bundle)
                            NSApp.terminate(nil)
                        } catch {
                            // In place already: it starts the next time the app does.
                            app.available = nil
                            app.installing = false
                        }
                    }
                } catch is CancellationError {
                    app.installing = false
                } catch {
                    app.installing = false
                    if Updater.announced != update.version { app.later(0) { $0.offer(update, asked: false) } }
                }
            }
        }
    }

    private func offerDownload(_ reason: String) {
        guard !confirming, ask("Could not update", "\(reason)\n\nYou can download the new version by hand.", "Open GitHub") else { return }
        NSWorkspace.shared.open(Updater.releasesPage)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (AppDelegate) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }

    private func scheduleRebuild() {
        rebuildWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuild() }
        rebuildWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func closeWidgets() {
        for widget in widgets {
            if widget.pinned { pinnedDisplays.insert(widget.screen.displayID) }
            else { pinnedDisplays.remove(widget.screen.displayID) }
            widget.close()
        }
        widgets = []
    }

    func rebuild() {
        // A restored panel would open on top of the dialog.
        guard !confirming else { return scheduleRebuild() }
        closeWidgets()
        guard restoreTimer == nil else { return }
        widgets = MainScreenOnly.pick(NSScreen.screens) { CGDisplayIsBuiltin($0.displayID) != 0 }.map { screen in
            let widget = ScreenWidget(screen: screen, monitor: monitor)
            widget.menuProvider = { [weak self] in self?.menu() ?? NSMenu() }
            widget.toggleLayout = { [weak self] in self?.setLayout(PanelLayout.current == .wide ? .vertical : .wide) }
            widget.quitProcess = { [weak self] in self?.confirmQuit($0) }
            widget.openFolder = { [weak self] in self?.openFolder($0) }
            if pinnedDisplays.contains(screen.displayID) { widget.restorePin() }
            return widget
        }
    }

    private var confirming = false
    private var awaiting: Set<pid_t> = []
    private static let quitPatience: TimeInterval = 5

    func confirmQuit(_ target: QuitTarget) {
        guard !confirming, !awaiting.contains(target.pid) else { return }
        let details = "PID \(target.pid)\n\(target.path)\n\nUnsaved work in it may be lost."
        guard ask("Close “\(target.label)”?", details, "Close") else { return }
        guard target.close(force: false) else { return report(target) }
        awaiting.insert(target.pid)
        offerForceLater(target)
    }

    // Still there after a while: it ignored the request or is waiting at a save dialog.
    private func offerForceLater(_ target: QuitTarget) {
        Timer.scheduledTimer(withTimeInterval: Self.quitPatience, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.offerForce(target) }
        }
    }

    func offerForce(_ target: QuitTarget) {
        guard target.isRunning else { awaiting.remove(target.pid); return }
        guard !confirming else { return offerForceLater(target) }
        defer { awaiting.remove(target.pid) }
        guard ask("“\(target.label)” is still running", "PID \(target.pid). It may be waiting for an answer in its own window. Forcing it to close loses unsaved work.", "Force Close") else { return }
        if !target.close(force: true) { report(target) }
    }

    private func report(_ target: QuitTarget) {
        _ = ask("Could not close “\(target.label)”", "macOS refused the request.", nil)
    }

    // The panels sit above ordinary windows, so they fold away while a dialog is up. true: the action was chosen.
    private func ask(_ title: String, _ text: String, _ action: String?) -> Bool {
        folded { run(title, text, action) }
    }

    private func folded<T>(_ dialog: () -> T) -> T {
        confirming = true
        let pinned = widgets.filter(\.pinned)
        widgets.forEach { $0.fold() }
        defer {
            confirming = false
            pinned.filter { widget in widgets.contains { $0 === widget } }.forEach { $0.restorePin() }
        }
        return dialog()
    }

    private func run(_ title: String, _ text: String, _ action: String?) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        if let action {
            alert.addButton(withTitle: action)
            alert.addButton(withTitle: "Cancel")
            // Closing takes a deliberate click: Return does nothing, Escape cancels.
            alert.buttons[0].keyEquivalent = ""
        } else {
            alert.addButton(withTitle: "OK")
        }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn && action != nil
    }

    func openFolder(_ slot: Int) {
        let paths = FolderShortcuts.paths
        guard !confirming, paths.indices.contains(slot) else { return }
        guard !paths[slot].isEmpty else { return chooseFolder(slot) }
        if NSWorkspace.shared.open(URL(fileURLWithPath: paths[slot], isDirectory: true)) {
            // The panel floats above windows and would cover the one just opened. A pinned one stays.
            widgets.filter { !$0.pinned }.forEach { $0.fold() }
        } else if ask("Could not open “\(FolderShortcuts.title(paths[slot]))”", "It may have been moved, renamed or deleted.\n\(paths[slot])", "Choose Another") {
            chooseFolder(slot)
        }
    }

    func chooseFolder(_ slot: Int) {
        guard !confirming else { return }
        folded {
            let dialog = NSOpenPanel()
            dialog.canChooseDirectories = true
            dialog.canChooseFiles = false
            dialog.canCreateDirectories = true
            dialog.message = "Folder for place \(slot + 1) in the SergeoStat panel"
            dialog.prompt = "Choose"
            NSApp.activate()
            if dialog.runModal() == .OK, let url = dialog.url { FolderShortcuts.set(url.path, at: slot) }
        }
        widgets.forEach { $0.refresh() }
    }

    private func folderMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Folder shortcuts", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        func item(_ title: String, _ action: Selector, _ slot: Int) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.tag = slot
            return entry
        }
        for (slot, path) in FolderShortcuts.paths.enumerated() {
            if !path.isEmpty {
                let place = NSMenuItem(title: "\(slot + 1). \(FolderShortcuts.title(path))", action: nil, keyEquivalent: "")
                let actions = NSMenu()
                let onBar = item("Show in bar", #selector(toggleBarFolder(_:)), slot)
                onBar.state = FolderShortcuts.barSlot == slot ? .on : .off
                actions.addItem(onBar)
                actions.addItem(.separator())
                actions.addItem(item("Change…", #selector(pickFolder(_:)), slot))
                actions.addItem(item("Remove", #selector(removeFolder(_:)), slot))
                place.submenu = actions
                submenu.addItem(place)
            }
        }
        // One entry for a new folder: it takes the first free place.
        if !submenu.items.isEmpty { submenu.addItem(.separator()) }
        if let free = FolderShortcuts.paths.firstIndex(of: "") {
            submenu.addItem(item("Add folder…", #selector(pickFolder(_:)), free))
        } else {
            submenu.addItem(withTitle: "All \(FolderShortcuts.count) places are taken", action: nil, keyEquivalent: "")
        }
        parent.submenu = submenu
        return parent
    }
    @objc func pickFolder(_ item: NSMenuItem) { let slot = item.tag; later(0) { $0.chooseFolder(slot) } }
    @objc func removeFolder(_ item: NSMenuItem) {
        // A removed folder leaves the bar too, and a later one in this place does not appear there by itself.
        if FolderShortcuts.barSlot == item.tag { FolderShortcuts.barSlot = nil }
        FolderShortcuts.set("", at: item.tag)
        widgets.forEach { $0.refresh() }
    }
    @objc func toggleBarFolder(_ item: NSMenuItem) {
        FolderShortcuts.barSlot = FolderShortcuts.barSlot == item.tag ? nil : item.tag
        widgets.forEach { $0.refresh() }
    }

    func menu()->NSMenu {
        let menu=NSMenu();let login=NSMenuItem(title:"Launch at login",action:#selector(toggleLogin),keyEquivalent:"");login.target=self;login.state=SMAppService.mainApp.status == .enabled ? .on:.off;menu.addItem(login)

        let layoutItem=NSMenuItem(title:"Panel layout",action:nil,keyEquivalent:"");let layoutMenu=NSMenu()
        for layout in PanelLayout.allCases { let item=NSMenuItem(title:layout.title,action:#selector(selectLayout(_:)),keyEquivalent:"");item.target=self;item.representedObject=layout.rawValue;item.state=PanelLayout.current == layout ? .on:.off;layoutMenu.addItem(item) }
        layoutItem.submenu=layoutMenu;menu.addItem(layoutItem)
        let delayItem=NSMenuItem(title:"Open panel on hover",action:nil,keyEquivalent:"");let delayMenu=NSMenu()
        for delay in HoverDelay.allCases { let item=NSMenuItem(title:delay.title,action:#selector(selectHoverDelay(_:)),keyEquivalent:"");item.target=self;item.representedObject=delay.rawValue;item.state=HoverDelay.current == delay ? .on:.off;delayMenu.addItem(item) }
        delayItem.submenu=delayMenu;menu.addItem(delayItem)
        let styleItem=NSMenuItem(title:"Bar style",action:nil,keyEquivalent:"");let styleMenu=NSMenu()
        for style in BarStyle.allCases { let item=NSMenuItem(title:style.title,action:#selector(selectStyle(_:)),keyEquivalent:"");item.target=self;item.representedObject=style.rawValue;item.state=BarStyle.current == style ? .on:.off;styleMenu.addItem(item) }
        styleItem.submenu=styleMenu;menu.addItem(styleItem)
        let barItem=colorMenu("Bar color",BarColor.allCases.map { ($0.title,$0.rawValue,$0.nsColor) },BarColor.current.rawValue,#selector(selectBarColor(_:)))
        barItem.submenu?.addItem(.separator());barItem.submenu?.addItem(opacityMenu());menu.addItem(barItem)
        let mainItem=NSMenuItem(title:"Main display",action:nil,keyEquivalent:"");let mainMenu=NSMenu()
        for (title, on, action, tip) in [("Black design", MainScreenBlack.isOn, #selector(toggleMainBlack), "The built-in screen stays black, whatever the bar colour"),
                                         ("Fitted bar", FittedBar.isOn, #selector(toggleFitted), "Beside the notch, each side is only as wide as what it shows"),
                                         ("Compact bar", CompactBar.isOn, #selector(toggleCompact), "Readings closer together, with pale lines between them"),
                                         ("Dynamic bar", DynamicBar.isOn, #selector(toggleDynamic), "The bar moves aside to stay off the menus. Needs Accessibility permission"),
                                         ("Arrow to reach covered icons", ClearArrow.isOn, #selector(toggleArrow), "Beside the notch: a click on the arrow at the end of the bar moves it left for a few seconds"),
                                         ("Bar only on this screen", MainScreenOnly.isOn, #selector(toggleMainOnly), "No bar on other monitors")] {
            let item=NSMenuItem(title:title,action:action,keyEquivalent:"");item.target=self;item.state=on ? .on:.off;item.toolTip=tip;mainMenu.addItem(item) }
        if DynamicBar.isOn && !MenuSpace.isAllowed {
            let allow=NSMenuItem(title:"Allow in Accessibility…",action:#selector(openAccessibility),keyEquivalent:"");allow.target=self;mainMenu.addItem(allow) }
        else if DynamicBar.isOn {
            let state=NSMenuItem(title:MenuSpace.shared.menus.isEmpty ? "Dynamic bar: no menus read yet" : "Dynamic bar: sees the menus",action:nil,keyEquivalent:"");state.isEnabled=false;mainMenu.addItem(state) }
        mainItem.submenu=mainMenu;menu.addItem(mainItem)
        let textItem=colorMenu("Text color",TextColor.allCases.map { ($0.title,$0.rawValue,$0.nsColor) },TextColor.current.rawValue,#selector(selectTextColor(_:)))
        // White glass always has dark text; with the main screen kept black, the choice still counts there.
        if BarColor.current.isLight && !MainScreenBlack.isOn { textItem.submenu=nil }
        menu.addItem(textItem)
        let sizeItem=NSMenuItem(title:"Text size in bar",action:nil,keyEquivalent:"");let sizes=NSMenu()
        for size in BarTextSize.allCases { let item=NSMenuItem(title:size.title,action:#selector(selectTextSize(_:)),keyEquivalent:"");item.target=self;item.representedObject=size.rawValue;item.state=size == BarTextSize.current ? .on:.off;sizes.addItem(item) }
        sizeItem.submenu=sizes;menu.addItem(sizeItem)
        let power=NSMenuItem(title:"Power use in bar (watts)",action:#selector(togglePower),keyEquivalent:"");power.target=self;power.state=PowerReading.isShown ? .on:.off;menu.addItem(power)
        menu.addItem(extrasMenu())
        let muted=NSMenuItem(title:"No alerts",action:#selector(toggleAlerts),keyEquivalent:"");muted.target=self;muted.state=Alerts.muted ? .on:.off;menu.addItem(muted)
        // Greyed out while alerts are off: there is no warning to name a process in.
        let offender=NSMenuItem(title:"Process name on warnings (bubble)",action:Alerts.muted ? nil:#selector(toggleOffender),keyEquivalent:"");offender.target=self;offender.state=OffenderName.isShown ? .on:.off;menu.addItem(offender)
        menu.addItem(soundMenu(.process, title: "Sound for process name"))
        let update=NSMenuItem(title:installing ? "Updating…" : available.map { "Update to \($0.version)…" } ?? "Check for updates",action:installing ? nil:#selector(updateNow),keyEquivalent:"");update.target=self;menu.addItem(update)
        let automatic=NSMenuItem(title:"Check for updates automatically",action:#selector(toggleUpdateCheck),keyEquivalent:"");automatic.target=self;automatic.state=Updater.checksAutomatically ? .on:.off;menu.addItem(automatic)
        let silent=NSMenuItem(title:"Install updates automatically",action:#selector(toggleSilentUpdate),keyEquivalent:"");silent.target=self;silent.state=Updater.installsAutomatically && Updater.checksAutomatically ? .on:.off;silent.toolTip="A new version installs itself and restarts the app, when it is not in use";menu.addItem(silent)
        let tour=NSMenuItem(title:demo.running ? "Stop demo":"Demo",action:#selector(toggleDemo),keyEquivalent:"");tour.target=self;menu.addItem(tour)
        let tuck=NSMenuItem(title:"Slide up over full-screen windows",action:#selector(toggleTuck),keyEquivalent:"");tuck.target=self;tuck.state=TuckAway.isOn ? .on:.off
        tuck.toolTip="On other monitors the bar goes up out of sight while a window covers the whole screen, and on every screen while Remote Desktop, a virtual machine or a screen sharing window is in front. It comes back when you leave";menu.addItem(tuck)
        if TuckAway.isOn, let app=lastApp, let id=app.bundleIdentifier, let name=app.localizedName {
            let known=TuckAway.known.contains(id)
            let also=NSMenuItem(title:"Also over \(name)",action:known ? nil:#selector(toggleTuckApp(_:)),keyEquivalent:"");also.target=self;also.representedObject=id;also.state=known||TuckAway.added.contains(id) ? .on:.off;menu.addItem(also)
        }
        let hide=NSMenuItem(title:"Hide for 1 hour",action:#selector(hideHour),keyEquivalent:"");hide.target=self;menu.addItem(hide);menu.addItem(.separator());let quit=NSMenuItem(title:"Quit",action:#selector(quit),keyEquivalent:"q");quit.target=self;menu.addItem(quit);return menu
    }
    private func extrasMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Extras", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        func item(_ title: String, _ action: Selector?, on: Bool = false, value: Int = 0, in menu: NSMenu) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = on ? .on : .off
            entry.tag = value
            menu.addItem(entry)
        }
        let timer = NSMenuItem(title: Countdown.shared.ends == nil ? "Timer" : "Timer (\(Countdown.shared.text ?? ""))", action: nil, keyEquivalent: "")
        let timerMenu = NSMenu()
        for minutes in Countdown.choices { item("\(minutes) minutes", #selector(startTimer(_:)), value: minutes, in: timerMenu) }
        item("Custom…", #selector(openTimerChooser), in: timerMenu)
        timerMenu.addItem(.separator())
        for display in TimerDisplay.allCases {
            let entry = NSMenuItem(title: display.title, action: #selector(selectTimerDisplay(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = display.rawValue
            entry.state = TimerDisplay.current == display ? .on : .off
            timerMenu.addItem(entry)
        }
        timerMenu.addItem(.separator())
        timerMenu.addItem(soundMenu(.timer, title: "Sound at the end"))
        timerMenu.addItem(.separator())
        item("Stop timer", Countdown.shared.text == nil ? nil : #selector(stopTimer), in: timerMenu)
        timer.submenu = timerMenu
        submenu.addItem(timer)
        let sounds = NSMenuItem(title: "Sounds", action: nil, keyEquivalent: "")
        let soundsMenu = NSMenu()
        for kind in SoundKind.allCases { soundsMenu.addItem(soundMenu(kind, title: "\(kind.title): \(Sounds.name(kind) ?? "off")")) }
        sounds.submenu = soundsMenu
        submenu.addItem(sounds)
        let awake = NSMenuItem(title: "Keep Mac awake", action: nil, keyEquivalent: "")
        awake.state = KeepAwake.shared.isOn ? .on : .off
        let awakeMenu = NSMenu()
        for (title, mode) in [("Off", KeepAwake.Mode.off), ("For 1 hour", .hour), ("Until I turn it off", .untilOff)] {
            item(title, #selector(keepAwake(_:)), on: KeepAwake.shared.mode == mode, value: mode.rawValue, in: awakeMenu)
        }
        awake.submenu = awakeMenu
        submenu.addItem(awake)
        submenu.addItem(folderMenu())
        submenu.addItem(.separator())
        let readings: [(String, Extra)] = [("Chip temperature in bar", .temperature), ("Chip temperature in bar, other monitors only", .temperatureElsewhere),
                                           ("Network speed in bar", .network),
                                           ("Free disk space in bar", .disk), ("Free disk space in bar, other monitors only", .diskElsewhere),
                                           ("Device batteries", .devices), ("Busiest apps in the last hour", .busiest)]
        for (title, extra) in readings {
            let entry = NSMenuItem(title: title, action: #selector(toggleExtra(_:)), keyEquivalent: "")
            entry.target = self
            entry.state = extra.isOn ? .on : .off
            entry.representedObject = extra.rawValue
            submenu.addItem(entry)
            if extra == .devices { submenu.addItem(soundMenu(.battery, title: "Sound on low device battery")) }
        }
        let limits = NSMenuItem(title: "AI limits (Claude, Codex, Kimi, Agy)", action: nil, keyEquivalent: "")
        limits.state = Extra.aiLimits.isOn ? .on : .off
        let limitsMenu = NSMenu()
        for (title, extra) in [("Show in panel", Extra.aiLimits), ("Also in bar", .aiLimitsInBar), ("Also in bar, other monitors only", .aiLimitsElsewhere)] {
            // The bar rings need the limits to be read.
            let usable = extra == .aiLimits || Extra.aiLimits.isOn
            let entry = NSMenuItem(title: title, action: usable ? #selector(toggleExtra(_:)) : nil, keyEquivalent: "")
            entry.target = self
            entry.state = usable && extra.isOn ? .on : .off
            entry.representedObject = extra.rawValue
            limitsMenu.addItem(entry)
        }
        // Which of those on this Mac are shown.
        let available = AIService.allCases.filter(\.isAvailable)
        if !available.isEmpty {
            limitsMenu.addItem(.separator())
            for service in available {
                let entry = NSMenuItem(title: service.title, action: #selector(toggleService(_:)), keyEquivalent: "")
                entry.target = self
                entry.state = service.isShown ? .on : .off
                entry.representedObject = service.rawValue
                entry.toolTip = "Unticked: not on the bar, not in the panel, and not asked"
                limitsMenu.addItem(entry)
            }
            limitsMenu.addItem(.separator())
        }
        limitsMenu.addItem(colorMenu("Ring color", RingColors.allCases.map { ($0.title, $0.rawValue, $0.swatch) }, RingColors.current.rawValue, #selector(selectRingColors(_:))))
        limitsMenu.addItem(.separator())
        let alarms = NSMenuItem(title: "Turn off alarms", action: #selector(toggleAIAlarms), keyEquivalent: "")
        alarms.target = self
        alarms.state = AILimits.alarmsOff ? .on : .off
        alarms.toolTip = "No bubble when a limit passes 90, 95, 99 and 100 percent"
        limitsMenu.addItem(alarms)
        limitsMenu.addItem(soundMenu(.limits, title: "Sound on alarms"))
        limits.submenu = limitsMenu
        submenu.addItem(limits)
        parent.submenu = submenu
        return parent
    }
    @objc func startTimer(_ item: NSMenuItem) { Countdown.shared.start(seconds: TimeInterval(item.tag * 60)) }
    @objc func stopTimer() { Countdown.shared.stop() }
    @objc func openTimerChooser() { TimerModel.shared.onOpen?() }
    // The sounds to choose from for one kind of notice, or none. A choice plays once, so it can be heard before it is kept.
    private func soundMenu(_ kind: SoundKind, title: String) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let current = Sounds.name(kind)
        for name in [Sounds.off] + Sounds.choices {
            let entry = NSMenuItem(title: name == Sounds.off ? "No sound" : name, action: #selector(selectSound(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = "\(kind.rawValue)|\(name)"
            entry.state = (name == Sounds.off ? current == nil : current == name) ? .on : .off
            menu.addItem(entry)
            if name == Sounds.off { menu.addItem(.separator()) }
        }
        parent.submenu = menu
        return parent
    }
    @objc func selectSound(_ item: NSMenuItem) {
        guard let pair = item.representedObject as? String else { return }
        let parts = pair.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let kind = SoundKind(rawValue: parts[0]) else { return }
        Sounds.set(kind, parts[1])
        if parts[1] != Sounds.off { Sounds.play(named: parts[1]) }
    }
    @objc func selectTimerDisplay(_ item: NSMenuItem) {
        guard let display = (item.representedObject as? String).flatMap(TimerDisplay.init) else { return }
        TimerDisplay.current = display
        widgets.forEach { $0.refresh() }
        syncTimerChip()
    }
    @objc func keepAwake(_ item: NSMenuItem) { if let mode = KeepAwake.Mode(rawValue: item.tag) { KeepAwake.shared.set(mode) } }
    @objc func toggleExtra(_ item: NSMenuItem) {
        guard let extra = (item.representedObject as? String).flatMap(Extra.init) else { return }
        extra.toggle()
        if extra == .aiLimits { AILimits.shared.apply() }
        widgets.forEach { $0.refresh() }
    }
    private func opacityMenu() -> NSMenuItem {
        let color=BarColor.current
        let parent=NSMenuItem(title:"Opacity",action:nil,keyEquivalent:"");let submenu=NSMenu()
        let slider=NSMenuItem();slider.view=OpacitySlider(value:color.opacity) { [weak self] value in color.setOpacity(value);self?.widgets.forEach { $0.refresh() } };submenu.addItem(slider)
        let reset=NSMenuItem(title:"Default (\(Int((color.defaultOpacity*100).rounded()))%)",action:#selector(resetOpacity),keyEquivalent:"");reset.target=self;submenu.addItem(reset)
        parent.submenu=submenu;return parent
    }
    @objc func resetOpacity() { BarColor.current.resetOpacity();widgets.forEach { $0.refresh() } }
    private func colorMenu(_ title:String,_ choices:[(title:String,value:String,color:NSColor)],_ selected:String,_ action:Selector) -> NSMenuItem {
        let parent=NSMenuItem(title:title,action:nil,keyEquivalent:"");let submenu=NSMenu()
        for choice in choices { let item=NSMenuItem(title:choice.title,action:action,keyEquivalent:"");item.target=self;item.representedObject=choice.value;item.image=swatch(choice.color);item.state=choice.value == selected ? .on:.off;submenu.addItem(item) }
        parent.submenu=submenu;return parent
    }
    @objc func selectBarColor(_ item:NSMenuItem) { if let color=(item.representedObject as? String).flatMap(BarColor.init) { BarColor.current=color;widgets.forEach { $0.refresh() } } }
    @objc func selectTextSize(_ item:NSMenuItem) { if let size=(item.representedObject as? String).flatMap(BarTextSize.init) { BarTextSize.current=size;widgets.forEach { $0.refresh() } } }
    @objc func toggleFitted() { FittedBar.isOn.toggle();widgets.forEach { $0.refresh() } }
    @objc func toggleArrow() { ClearArrow.isOn.toggle();widgets.forEach { $0.refresh() } }
    @objc func toggleCompact() { CompactBar.isOn.toggle();widgets.forEach { $0.refresh() } }
    @objc func toggleDynamic() {
        DynamicBar.isOn.toggle()
        if DynamicBar.isOn && !MenuSpace.isAllowed { MenuSpace.askAfresh() }
        MenuSpace.shared.refresh()
        widgets.forEach { $0.refresh() }
    }
    @objc func openAccessibility() {
        MenuSpace.askAfresh()
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(page) }
    }
    @objc func toggleMainOnly() { MainScreenOnly.isOn.toggle();rebuild() }
    @objc func toggleMainBlack() { MainScreenBlack.isOn.toggle();widgets.forEach { $0.refresh() } }
    @objc func selectTextColor(_ item:NSMenuItem) { if let color=(item.representedObject as? String).flatMap(TextColor.init) { TextColor.current=color;widgets.forEach { $0.refresh() } } }
    @objc func toggleAlerts() { Alerts.muted.toggle();widgets.forEach { $0.refresh() } }
    @objc func togglePower() { PowerReading.isShown.toggle();widgets.forEach { $0.refresh() } }
    @objc func toggleOffender() { OffenderName.isShown.toggle();widgets.forEach { $0.refresh() } }
    @objc func selectStyle(_ item:NSMenuItem) { if let style=(item.representedObject as? String).flatMap(BarStyle.init) { setStyle(style) } }
    func setStyle(_ style:BarStyle) { BarStyle.current=style;widgets.forEach { $0.refresh() } }
    @objc func selectLayout(_ item:NSMenuItem) { if let layout=(item.representedObject as? String).flatMap(PanelLayout.init) { setLayout(layout) } }
    func setLayout(_ layout:PanelLayout) { PanelLayout.current=layout;widgets.forEach { $0.applyLayout() } }
    @objc func selectHoverDelay(_ sender: NSMenuItem) {
        if let delay = (sender.representedObject as? String).flatMap(HoverDelay.init) { HoverDelay.current = delay }
    }
    @objc func toggleLogin() { do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register();if SMAppService.mainApp.status == .requiresApproval { showError("Allow it in System Settings → General → Login Items.") } } } catch { showError(error.localizedDescription) } }
    func showError(_ text:String) { let alert=NSAlert();alert.messageText="Launch at login";alert.informativeText=text;NSApp.activate();alert.runModal() }
    // The bar goes up out of sight while a remote desktop (or a virtual machine) has the screen, and comes back when
    // it has not. Windows are found by their frames alone, which needs no permission.
    private var tuckTimer: Timer?
    private var lastApp: NSRunningApplication?
    private func startTuckWatch() {
        noteFrontApp()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.noteFrontApp(); $0.updateTuck() }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { app in app.widgets.forEach { $0.coveredSince = nil }; app.updateTuck() }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updateTuck() } }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        tuckTimer = timer
    }
    private func noteFrontApp() {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(), app.bundleIdentifier != nil { lastApp = app }
    }
    private func updateTuck() {
        // The windows of the app in front. A remote desktop or virtual machine hides the bar on every screen; any
        // other window only on a screen that is not the built-in one, and only when it reaches up to the bar, as a
        // full-screen window does. The built-in screen has its notch and keeps its bar.
        var covered: [NSRect] = []
        var listed = false
        if TuckAway.isOn, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
            covered = TimerChip.windows().filter { $0.pid == app.processIdentifier }.map(\.frame)
            listed = TuckAway.matches(app.bundleIdentifier)
        }
        for widget in widgets {
            let reaches = covered.contains { $0.intersects(widget.barRect) }
            widget.cover(reaches && (listed || !widget.isBuiltIn))
        }
    }
    @objc func toggleTuck() { TuckAway.isOn.toggle(); updateTuck() }
    @objc func toggleTuckApp(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { TuckAway.toggle(id); updateTuck() }
    }
    private func unhide() {
        guard restoreTimer != nil else { return }
        restoreTimer?.invalidate()
        restoreTimer = nil
        monitor.setPaused(.hidden, false)
        rebuild()
    }
    @objc func hideHour() {
        closeWidgets()
        monitor.setPaused(.hidden, true)
        restoreTimer?.invalidate()
        restoreTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.unhide() }
        }
    }
    // In "bubble" mode a running timer is a bubble beside the bar.
    private func syncTimerChip() {
        if TimerDisplay.current == .bubble, Countdown.shared.text != nil {
            chip.show(from: widgets.first(where: \.timerIsOpen)?.timerPanel.frame)
        } else {
            chip.hide()
        }
    }

    // When a warning begins or grows worse, a bubble names the process that weighs most: by memory when memory is
    // the trouble, by processor otherwise. `WindowServer` and `kernel_task` are never named: they cannot be quit.
    private func noteAlert(_ sample: Sample) {
        let rose = sample.alert > lastAlert
        lastAlert = sample.alert
        if sample.alert == 0 || Alerts.muted || !OffenderName.isShown { alertSince = nil; return }
        if rose { alertSince = Date() }
        guard let since = alertSince else { return }
        // The list of processes is read less often than the readings: wait for one taken after the warning began,
        // and after fifteen seconds make do with what there is.
        let fresh = sample.processesAt.map { $0 >= since } ?? false
        guard fresh || Date().timeIntervalSince(since) > 15 else { return }
        alertSince = nil
        let memory = sample.pressure >= 2
        guard let process = sample.processes.filter({ !["WindowServer", "kernel_task"].contains($0.name) }).max(by: { memory ? $0.memory < $1.memory : $0.cpu < $1.cpu }) else { return }
        let name = process.name.count > 24 ? String(process.name.prefix(23)) + "…" : process.name
        let text = memory ? "\(name) · \(bytes(process.memory)) RAM" : "\(name) · \(Int(process.cpu.rounded()))% CPU"
        let target = widgets.first { $0.screen.frame.contains(NSEvent.mouseLocation) } ?? widgets.first
        target?.showDrop(text, sound: .process)
    }
    @objc func selectRingColors(_ item: NSMenuItem) { if let colors = (item.representedObject as? String).flatMap(RingColors.init) { RingColors.current = colors; widgets.forEach { $0.refresh() } } }
    @objc func toggleAIAlarms() { AILimits.alarmsOff.toggle() }
    @objc func toggleService(_ item: NSMenuItem) {
        guard let service = (item.representedObject as? String).flatMap(AIService.init) else { return }
        AILimits.shared.choose(service, shown: !service.isShown)
        if !service.isShown { widgets.forEach { $0.forgetDrops(of: service) } }
        widgets.forEach { $0.refresh() }
    }
    @objc func toggleDemo() { demo.toggle() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func updateNow() { if let available { later(0) { $0.offer(available, asked: true) } } else { checkForUpdates(asked: true) } }
    @objc func toggleSilentUpdate() {
        Updater.installsAutomatically = !(Updater.installsAutomatically && Updater.checksAutomatically)
        // Installing needs the checking.
        if Updater.installsAutomatically { Updater.checksAutomatically = true;checkForUpdates(asked: false) }
    }
    @objc func toggleUpdateCheck() { Updater.checksAutomatically.toggle();checkForUpdates(asked: false) }
    func applicationWillTerminate(_ notification: Notification) {
        rebuildWork?.cancel()
        closeWidgets()
        observers.forEach { $0.0.removeObserver($0.1) }
        restoreTimer?.invalidate()
        updateTimer?.invalidate()
        tuckTimer?.invalidate()
        SpeedTest.shared.cancel()
        NetProbe.shared.stop()
        if demo.running { Demo.recoverAfterCrash() }
        chip.hide()
        ClaudeUsage.running.cancel()
        CodexUsage.running.cancel()
        KimiUsage.running.cancel()
        AgyUsage.running.cancel()
        KeepAwake.shared.set(.off)
    }
}

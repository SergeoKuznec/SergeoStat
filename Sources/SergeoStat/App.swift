import AppKit
import SwiftUI
import Combine
import ServiceManagement

final class FloatingPanel: NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}
final class TrackingView: NSView {
    var entered:(()->Void)?;var exited:(()->Void)?;var clicked:(()->Void)?;var menuProvider:(()->NSMenu)?
    override func updateTrackingAreas() { super.updateTrackingAreas();trackingAreas.forEach(removeTrackingArea);addTrackingArea(NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)) }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
    override func mouseEntered(with event:NSEvent) { entered?() }
    override func mouseExited(with event:NSEvent) { exited?() }
    override func mouseDown(with event:NSEvent) { clicked?() }
    override func rightMouseDown(with event:NSEvent) { if let menu=menuProvider?() { NSMenu.popUpContextMenu(menu,with:event,for:self) } }
}
// Let AppKit route compact clicks to its tracking container.
private final class DisplayHostingView<Content:View>: NSHostingView<Content> { override func hitTest(_ point:NSPoint)->NSView? { nil } }
// The panel never becomes key, so the very first click must already reach the controls.
private final class FirstMouseHostingView<Content:View>: NSHostingView<Content> { override func acceptsFirstMouse(for event:NSEvent?)->Bool { true } }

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
    // Set after a layout switch leaves the cursor outside the new frame.
    private var holdWork: DispatchWorkItem?
    // Critical state: a short side-to-side wobble with a slight puff of the compact bar, repeated until the level drops.
    private static let shakePause: TimeInterval = 4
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

    init(screen: NSScreen, monitor: Monitor) {
        self.screen = screen
        self.monitor = monitor
        for panel in [compact, expanded] {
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
        header.clicked = { [weak self] in self?.togglePin() }
        header.menuProvider = { [weak self] in self?.menuProvider?() ?? NSMenu() }
        compact.contentView = header
        let body = TrackingView()
        body.entered = { [weak self] in self?.enter() }
        body.exited = { [weak self] in self?.leave() }
        body.menuProvider = { [weak self] in self?.menuProvider?() ?? NSMenu() }
        expanded.contentView = body
        monitor.$sample.sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }.store(in: &subscriptions)
        refresh()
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
    private var headerHeight: CGFloat { notchWidth > 0 ? screen.safeAreaInsets.top : max(24, screen.frame.maxY - screen.visibleFrame.maxY) }

    func refresh() {
        // A queued refresh may arrive after the widget was closed.
        guard !subscriptions.isEmpty else { return }
        let root = CompactView(sample: monitor.sample, notchWidth: notchWidth, height: headerHeight)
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
        let x = notchWidth > 0 ? headerCenter - notchWidth / 2 - root.earWidth : headerCenter - size.width / 2
        compactRest = NSRect(x: x.rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        compactRoot = root
        placeCompact()
        updateShake()
        if isExpanded {
            updateExpanded()
            if mouseIsInside { releaseHold() }
            else if !pinned { leave() }
        }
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
        place(compact, NSRect(x: compactRest.minX - swell.width + shakeOffset, y: compactRest.maxY - size.height,
                              width: size.width, height: size.height))
    }

    private func updateShake() {
        guard Self.demoShake || monitor.sample.alert >= 2 else { stopShake(); return }
        guard shakeCycle == nil else { return }
        shakeCycle = repeatingTimer(Self.shakePause) { $0.startBurst() }
        startBurst()
    }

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
        guard shakeFrames == nil, !isExpanded, !mouseIsNearBurst, CGDisplayIsAsleep(screen.displayID) == 0,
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
        return compact.frame.insetBy(dx: -1, dy: -1).contains(point)
            || (isExpanded && expanded.frame.insetBy(dx: -1, dy: -1).contains(point))
    }

    private static let edgeMargin: CGFloat = 8

    // The new frame may no longer be under the cursor: stay open until it returns, or for a short grace period.
    func applyLayout() {
        guard isExpanded else { return }
        releaseHold()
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

    private func updateExpanded() {
        guard let content = expanded.contentView else { return }
        let wideFits = screen.frame.width >= ExpandedView.wideWidth + 2 * Self.edgeMargin
        let root = ExpandedView(sample: monitor.sample, history: monitor.history, pinned: pinned,
                                wide: wideFits && PanelLayout.current == .wide, wideFits: wideFits,
                                togglePin: { [weak self] in self?.togglePin() },
                                // Deferred: switching replaces the view whose button is still handling the click.
                                toggleLayout: { [weak self] in DispatchQueue.main.async { self?.toggleLayout?() } })
        let host: FirstMouseHostingView<ExpandedView>
        if let existing = expandedHost {
            host = existing
            host.rootView = root
        } else {
            host = FirstMouseHostingView(rootView: root)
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
        let x = max(screen.frame.minX, min(headerCenter - size.width / 2, screen.frame.maxX - size.width))
        place(expanded, NSRect(x: x.rounded(), y: screen.frame.maxY - headerHeight - height, width: size.width, height: height))
    }

    func enter() {
        endBurst()
        releaseHold()
        leaveWork?.cancel()
        hoverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.setExpanded(true) }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func leave() {
        hoverWork?.cancel()
        leaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.pinned, self.holdWork == nil, !self.mouseIsInside else { return }
            self.setExpanded(false)
        }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func togglePin() {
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

    func restorePin() {
        pinned = true
        setExpanded(true)
    }

    func setExpanded(_ value: Bool) {
        guard isExpanded != value else { return }
        isExpanded = value
        if value { endBurst() }
        if !value { releaseHold() }
        monitor.expandedCount += value ? 1 : -1
        if value {
            updateExpanded()
            expanded.alphaValue = 0
            expanded.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
                expanded.animator().alphaValue = 1
            }
        } else {
            expanded.orderOut(nil)
        }
    }

    func close() {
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
        compact.close()
        expanded.close()
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    var widgets: [ScreenWidget] = []
    var observers: [(NotificationCenter, NSObjectProtocol)] = []
    var restoreTimer: Timer?
    private var rebuildWork: DispatchWorkItem?
    private var pinnedDisplays: Set<CGDirectDisplayID> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        monitor.start()
        rebuild()
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.scheduleRebuild() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.monitor.setPaused(.screensAsleep, true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.monitor.setPaused(.screensAsleep, false) }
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
        closeWidgets()
        guard restoreTimer == nil else { return }
        widgets = NSScreen.screens.map { screen in
            let widget = ScreenWidget(screen: screen, monitor: monitor)
            widget.menuProvider = { [weak self] in self?.menu() ?? NSMenu() }
            widget.toggleLayout = { [weak self] in self?.setLayout(PanelLayout.current == .wide ? .vertical : .wide) }
            if pinnedDisplays.contains(screen.displayID) { widget.restorePin() }
            return widget
        }
    }

    func menu()->NSMenu {
        let menu=NSMenu();let login=NSMenuItem(title:"Launch at login",action:#selector(toggleLogin),keyEquivalent:"");login.target=self;login.state=SMAppService.mainApp.status == .enabled ? .on:.off;menu.addItem(login)

        let layoutItem=NSMenuItem(title:"Panel layout",action:nil,keyEquivalent:"");let layoutMenu=NSMenu()
        for layout in PanelLayout.allCases { let item=NSMenuItem(title:layout.title,action:#selector(selectLayout(_:)),keyEquivalent:"");item.target=self;item.representedObject=layout.rawValue;item.state=PanelLayout.current == layout ? .on:.off;layoutMenu.addItem(item) }
        layoutItem.submenu=layoutMenu;menu.addItem(layoutItem)
        let hide=NSMenuItem(title:"Hide for 1 hour",action:#selector(hideHour),keyEquivalent:"");hide.target=self;menu.addItem(hide);menu.addItem(.separator());let quit=NSMenuItem(title:"Quit",action:#selector(quit),keyEquivalent:"q");quit.target=self;menu.addItem(quit);return menu
    }
    @objc func selectLayout(_ item:NSMenuItem) { if let layout=(item.representedObject as? String).flatMap(PanelLayout.init) { setLayout(layout) } }
    func setLayout(_ layout:PanelLayout) { PanelLayout.current=layout;widgets.forEach { $0.applyLayout() } }
    @objc func toggleLogin() { do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register();if SMAppService.mainApp.status == .requiresApproval { showError("Allow it in System Settings → General → Login Items.") } } } catch { showError(error.localizedDescription) } }
    func showError(_ text:String) { let alert=NSAlert();alert.messageText="Launch at login";alert.informativeText=text;NSApp.activate();alert.runModal() }
    @objc func hideHour() {
        closeWidgets()
        monitor.setPaused(.hidden, true)
        restoreTimer?.invalidate()
        restoreTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.restoreTimer = nil
                self?.monitor.setPaused(.hidden, false)
                self?.rebuild()
            }
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        rebuildWork?.cancel()
        closeWidgets()
        observers.forEach { $0.0.removeObserver($0.1) }
        restoreTimer?.invalidate()
    }
}

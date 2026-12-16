import AppKit

// The bar moves its readings across the notch to stay off the menus of the app in front.
enum DynamicBar {
    private static let key = "dynamicBar"
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// Where the menu titles of the app in front stand. macOS tells this only to an app allowed under
// Privacy & Security → Accessibility; nothing else is asked of that permission: no titles, no windows, no keys.
@MainActor final class MenuSpace {
    static let shared = MenuSpace()
    // Spans from the left edge of the screen whose menu bar was read; empty while unknown.
    private(set) var menus: [ClosedRange<CGFloat>] = []
    var onChange: () -> Void = {}
    private var reading = false
    private var owner: pid_t?
    private let queue = DispatchQueue(label: "SergeoStat.menus", qos: .utility)

    static var isAllowed: Bool { AXIsProcessTrusted() }

    // Asks with a clean slate. A permission given to a copy signed otherwise (every release before 3.0) stays in
    // the list, looking switched on, and never counts again: only this app's own entry is cleared, and only while
    // it is not allowed.
    static func askAfresh() {
        if !isAllowed, let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            let finished = DispatchSemaphore(value: 0)
            reset.terminationHandler = { _ in finished.signal() }
            // Waited for, so that the request below meets the clean slate; never for long, this is the main thread.
            if (try? reset.run()) != nil && finished.wait(timeout: .now() + 3) != .success { reset.terminate() }
        }
        // Shows the system's request and puts the app in the list.
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func refresh() {
        guard DynamicBar.isOn, Self.isAllowed else { return publish([]) }
        // Our own dialogs have no menus: what was read before them stays.
        guard !reading, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return }
        let pid = app.processIdentifier
        // Only one screen's bar moves (the built-in one, else the main monitor). While you work on another screen,
        // what was read for this one stays: macOS keeps showing that screen its own menu, not the one in front.
        let screens = NSScreen.screens
        if screens.count > 1, let screen = screens.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }) ?? screens.first {
            let windows = TimerChip.windows()
            if !Self.isWorking(on: screen.frame, pid: pid, windows: windows, mouse: NSEvent.mouseLocation) {
                // The app whose menus these are has left that screen: they are not there any more.
                if let owner, !windows.contains(where: { $0.pid == owner && Self.stands($0.frame, on: screen.frame) }) {
                    self.owner = nil
                    publish([])
                }
                return
            }
        }
        reading = true
        queue.async {
            let items = Self.read(pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.reading = false
                    // Another app came forward during the reading: these are not its menus.
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return self.refresh() }
                    // Nothing read (a busy app, a full screen one): better the last answer than a jump.
                    if DynamicBar.isOn && !items.isEmpty { self.owner = pid; self.publish(Self.spans(items)) }
                }
            }
        }
    }

    nonisolated static func stands(_ window: NSRect, on screen: NSRect) -> Bool {
        screen.contains(NSPoint(x: window.midX, y: window.midY))
    }

    // The front window of the app in front says which screen you work on; an app without a window, the cursor.
    nonisolated static func isWorking(on screen: NSRect, pid: pid_t, windows: [TimerChip.Seen], mouse: NSPoint) -> Bool {
        if let front = windows.first(where: { $0.pid == pid }) { return stands(front.frame, on: screen) }
        return screen.contains(mouse)
    }

    private func publish(_ spans: [ClosedRange<CGFloat>]) {
        guard spans != menus else { return }
        menus = spans
        onChange()
    }

    // The frames of the menu bar's titles, in screen coordinates counted from the top.
    private nonisolated static func read(_ pid: pid_t) -> [CGRect] {
        // An app that does not answer must not hold the queue for the default six seconds. Set on the system-wide
        // element it covers every later call; on the app's own it would leave out the bar and its items.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        let app = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success,
              let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return [] }
        return items.compactMap { item in
            var position: CFTypeRef?, size: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &position) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &size) == .success,
                  let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var origin = CGPoint.zero, extent = CGSize.zero
            guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent),
                  extent.width > 0 else { return nil }
            return CGRect(origin: origin, size: extent)
        }
    }

    // Counted from the left of the screen that shows them: every screen lays the menus out from its left edge.
    private static func spans(_ items: [CGRect]) -> [ClosedRange<CGFloat>] {
        guard let first = items.first else { return [] }
        var display = CGDirectDisplayID(0), count = UInt32(0)
        CGGetDisplaysWithPoint(CGPoint(x: first.midX, y: first.midY), 1, &display, &count)
        let left = count > 0 ? CGDisplayBounds(display).minX : 0
        return items.map { ($0.minX - left)...($0.maxX - left) }
    }

    // How much of the menus a bar spanning `bar` would hide.
    nonisolated static func covered(_ menus: [ClosedRange<CGFloat>], by bar: ClosedRange<CGFloat>) -> CGFloat {
        menus.reduce(0) { $0 + max(0, min($1.upperBound, bar.upperBound) - max($1.lowerBound, bar.lowerBound)) }
    }
}

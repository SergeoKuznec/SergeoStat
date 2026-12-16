import AppKit
import ApplicationServices

// Where the menu bar icons begin, so that the arrow takes the bar no further than the leftmost of them. Read
// through Accessibility, the permission the dynamic bar asks for; without it the figure stays unknown.
@MainActor final class IconSpace {
    static let shared = IconSpace()
    // From the right edge of a screen to the left edge of the leftmost icon: the icons stand by the right edge,
    // so the figure is the same on every screen, whichever one macOS reports them on.
    private(set) var reach: CGFloat?
    var onChange: (() -> Void)?
    private var reading = false
    private var read: Date?
    private let queue = DispatchQueue(label: "io.github.sergeokuznec.sergeostat.icons", qos: .userInitiated)

    // Asks again unless it was asked less than `age` seconds ago.
    func refresh(olderThan age: TimeInterval = 0) {
        guard !reading, read.map({ Date().timeIntervalSince($0) >= age }) != false, AXIsProcessTrusted() else { return }
        reading = true
        let apps = NSWorkspace.shared.runningApplications.map(\.processIdentifier).filter { $0 != getpid() }
        // Each screen as Accessibility counts it: from the top left corner of the first, downwards.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        // Left of the notch there are no icons: anything said to be there is not shown.
        let widest = NSScreen.screens.compactMap { screen in screen.auxiliaryTopRightArea.map(\.width) }.min()
        queue.async { [weak self] in
            let found = Self.reach(of: Self.icons(of: apps), screens: screens, widest: widest)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reading = false
                    self.read = Date()
                    guard found != self.reach else { return }
                    self.reach = found
                    self.onChange?()
                }
            }
        }
    }

    nonisolated static func reach(of icons: [CGRect], screens: [CGRect], widest: CGFloat?) -> CGFloat? {
        icons.compactMap { icon -> CGFloat? in
            // In a menu bar of one of the screens; hidden icons are parked elsewhere.
            guard icon.width > 0, let screen = screens.first(where: { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: 40).contains(CGPoint(x: icon.midX, y: icon.minY + 1)) }) else { return nil }
            let distance = screen.maxX - icon.minX
            return widest.map({ distance <= $0 }) == false ? nil : distance
        }.max()
    }

    // Every program is asked at once: one that is slow to answer does not hold up the rest.
    nonisolated static func icons(of apps: [pid_t]) -> [CGRect] {
        let lock = NSLock()
        var all: [CGRect] = []
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let application = AXUIElementCreateApplication(apps[index])
            AXUIElementSetMessagingTimeout(application, 0.2)
            var bar: CFTypeRef?, children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(application, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar,
                  CFGetTypeID(bar) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
                  let items = children as? [AXUIElement] else { return }
            for item in items {
                var position: CFTypeRef?, size: CFTypeRef?
                var frame = CGRect.zero
                guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &position) == .success, let position,
                      AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &size) == .success, let size,
                      AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { continue }
                lock.lock(); all.append(frame); lock.unlock()
            }
        }
        return all
    }
}

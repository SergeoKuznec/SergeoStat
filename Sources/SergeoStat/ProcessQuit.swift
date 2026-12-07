import AppKit
import SwiftUI
import Darwin

// A process the user may close from a list. The start time tells it apart from a later process that got the same PID.
struct QuitTarget: Equatable {
    let pid: pid_t
    // The name the row showed, which is what the user chose.
    let label: String
    let path: String
    let started: UInt64

    // Closing these logs the user out or takes the system down.
    private static let protected: Set<String> = ["kernel_task", "launchd", "loginwindow", "WindowServer"]

    // Start time in microseconds of a process this user may close; nil if it is gone, foreign, protected or SergeoStat.
    private static func startTime(of pid: pid_t) -> UInt64? {
        guard pid > 1, pid != getpid() else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        func text<T>(_ field: T) -> String { withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        guard !protected.contains(text(info.pbi_name)), !protected.contains(text(info.pbi_comm)) else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    // seenAt is when the list holding the row was read: a process born later only inherited the PID.
    init?(pid: pid_t, label: String, seenAt: Date) {
        guard let started = Self.startTime(of: pid), Double(started) / 1_000_000 <= seenAt.timeIntervalSince1970 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        self.pid = pid
        self.label = label
        path = String(decoding: buffer.prefix(max(0, length)), as: UTF8.self)
        self.started = started
    }

    var isRunning: Bool { Self.startTime(of: pid) == started }

    // An app is only ever asked through AppKit, so it can offer to save; other processes get SIGTERM.
    // Force kills. Returns false when the request was refused.
    func close(force: Bool) -> Bool {
        guard isRunning else { return true }
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited {
            return force ? app.forceTerminate() : app.terminate()
        }
        return kill(pid, force ? SIGKILL : SIGTERM) == 0 || errno == ESRCH
    }
}

// Hover that also works in a panel that never becomes key.
struct HoverArea: NSViewRepresentable {
    let changed: (Bool) -> Void
    final class Tracker: NSView {
        var changed: ((Bool) -> Void)?
        override init(frame: NSRect) {
            super.init(frame: frame)
            // Added here: AppKit does not ask a view inside a hosting view to update its tracking areas on its own.
            // inVisibleRect keeps the area on the view as it moves and resizes.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil))
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { changed?(true) }
        // A row that arrives under a resting cursor gets no enter event, only the next movement.
        override func mouseMoved(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
    }
    func makeNSView(context: Context) -> Tracker { let view = Tracker(frame: .zero); view.changed = changed; return view }
    func updateNSView(_ view: Tracker, context: Context) { view.changed = changed }
}

// A line of a top list: a click opens Activity Monitor; under the cursor a cross offers to close the process.
struct ProcessRow: View {
    static let height: CGFloat = 22
    private static let crossWidth: CGFloat = 18
    private static let valueWidth: CGFloat = 72
    let name: String
    let pid: Int32
    let value: String
    let seenAt: Date
    // Told while the cursor is on the row, so the lists can stand still under it.
    var hold: (UUID, Bool) -> Void = { _, _ in }
    @State private var row = UUID()
    // nil in rendered pictures: no cross, and no AppKit view that the renderer cannot draw.
    let quit: ((QuitTarget) -> Void)?
    @State var hovered = false

    var body: some View {
        let target = hovered ? QuitTarget(pid: pid, label: name, seenAt: seenAt) : nil
        Button {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
        } label: {
            HStack(spacing: 8) {
                Text(name).lineLimit(1)
                Text("\(pid)").font(.system(size: 9, design: .monospaced)).foregroundStyle(muted).fixedSize()
                Spacer(minLength: 0)
                // Kept free at all times, so the row does not shift when the cross appears.
                Color.clear.frame(width: Self.crossWidth, height: 1)
                Text(value).monospacedDigit().frame(width: Self.valueWidth, alignment: .trailing)
            }
            .font(.system(size: 11))
            .frame(height: Self.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Activity Monitor · PID \(pid)")
        .overlay(alignment: .trailing) {
            if let target, let quit {
                Button { quit(target) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).frame(width: Self.crossWidth, height: Self.height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close \(name)")
                .accessibilityLabel("Close \(name)")
                .padding(.trailing, Self.valueWidth + 8)
            }
        }
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(hovered ? 0.09 : 0)))
        .background { if quit != nil { HoverArea { inside in hold(row, inside); if inside != hovered { hovered = inside } } } }
    }
}

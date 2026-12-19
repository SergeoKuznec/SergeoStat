import AppKit

// A tour of what the bar can do: the colours and styles, the extra readings, the panel in both layouts, then the
// bubbles. The user's own settings are put away first and come back at the end, or when the tour is stopped.
// The put-away copy also lives in the defaults while the tour runs, so that a quit or a crash in the middle does
// not leave the tour's settings behind: the next launch puts them right.
@MainActor final class Demo {
    private unowned let app: AppDelegate
    private var task: Task<Void, Never>?
    private var savedTarget = ""
    var running: Bool { task != nil }

    private static let backupKey = "demoBackup"
    // Everything the tour changes.
    private static let keys = ["barStyle", "barColor", "textColor", "panelLayout", "compactBar", "showTemperature", "showTemperatureElsewhere",
                               "showPower", "showOffender", "showNetwork", "showBusiest"]

    init(_ app: AppDelegate) { self.app = app }

    // At launch: a tour that never finished leaves its copy behind.
    static func recoverAfterCrash() {
        let defaults = UserDefaults.standard
        guard let backup = defaults.dictionary(forKey: backupKey) else { return }
        restore(backup)
    }

    private static func restore(_ backup: [String: Any]) {
        let defaults = UserDefaults.standard
        let values = backup["values"] as? [String: Any] ?? [:]
        for key in keys {
            if let value = values[key] { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        defaults.removeObject(forKey: backupKey)
    }

    func toggle() { running ? stop() : start() }

    func start() {
        guard task == nil else { return }
        let defaults = UserDefaults.standard
        savedTarget = NetProbe.shared.target
        var values: [String: Any] = [:]
        for key in Self.keys { if let value = defaults.object(forKey: key) { values[key] = value } }
        defaults.set(["values": values], forKey: Self.backupKey)
        task = Task { [weak self] in
            await self?.tour()
            self?.finish()
        }
    }

    func stop() { task?.cancel() }

    private func finish() {
        if let backup = UserDefaults.standard.dictionary(forKey: Self.backupKey) { Self.restore(backup) }
        app.widgets.forEach { $0.closeProbe(at: true); $0.resetForDemo() }
        NetProbe.shared.stop()
        NetProbe.shared.target = savedTarget
        app.widgets.forEach { $0.applyLayout(); $0.refresh() }
        task = nil
    }

    // False when the tour was stopped.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled
    }

    private func repaint() { app.widgets.forEach { $0.refresh() } }
    private var lead: ScreenWidget? { app.widgets.first }

    private func tour() async {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "compactBar")
        // The colours, then the flared style.
        BarStyle.current = .standard
        for color in BarColor.allCases {
            BarColor.current = color
            repaint()
            guard await pause(1.2) else { return }
        }
        BarColor.current = .black
        BarStyle.current = .flared
        repaint()
        guard await pause(1.8) else { return }
        BarColor.current = .glassWhite
        repaint()
        guard await pause(1.8) else { return }
        BarColor.current = .navy
        repaint()
        // The optional readings, one after another.
        for step in [{ Extra.temperature.setOn() }, { PowerReading.isShown = true }, { OffenderName.isShown = true }] as [() -> Void] {
            step()
            repaint()
            guard await pause(1.6) else { return }
        }
        // The panel, in both layouts.
        PanelLayout.current = .vertical
        app.widgets.forEach { $0.applyLayout() }
        app.widgets.forEach { $0.showForDemo(true) }
        guard await pause(4.2) else { return }
        PanelLayout.current = .wide
        app.widgets.forEach { $0.applyLayout() }
        guard await pause(4.2) else { return }
        app.widgets.forEach { $0.showForDemo(false) }
        guard await pause(1.0) else { return }
        // The bubbles.
        lead?.showDrop("↓ 312 Mbps   ↑ 45 Mbps")
        guard await pause(7.2) else { return }
        if AIService.codex.isShown {
            lead?.showDrop("Codex 5h 96% · back 14:30", service: .codex, used: 96)
            guard await pause(7.2) else { return }
        }
        lead?.showDrop("Safari · 87% CPU")
        guard await pause(7.2) else { return }
        NetProbe.shared.target = "1.1.1.1"
        lead?.showProbe()
        guard await pause(1.6) else { return }
        NetProbe.shared.start(.trace)
        guard await pause(8.0) else { return }
        lead?.closeProbe()
        _ = await pause(1.2)
    }
}

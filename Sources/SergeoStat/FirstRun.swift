import Foundation
import ServiceManagement

// How a new installation looks. Written once, as ordinary settings, so that every choice stays changeable.
// A Mac that already had SergeoStat keeps what it had, including everything it left at the old defaults.
enum FirstRun {
    private static let done = "firstRunDone"

    static let settings: [String: Any] = [
        "barStyle": "standard", "barColor": "glassWhite", "opacity.glassWhite": 0.8, "textColor": "white",
        "panelLayout": "wide", "hoverDelay": "half",
        "compactBar": true, "fittedBar": true,
        // Moves only once allowed under Accessibility; the app says so once, and the menu leads there.
        "dynamicBar": true,
        "showTemperature": true, "showPower": true, "showDevices": true, "showAILimits": true,
        "noAlerts": false,
    ]

    // Anything an earlier version may have stored: the choices, and what it noted by itself.
    private static let traces = ["barStyle", "barColor", "textColor", "barTextSize", "panelLayout", "hoverDelay", "noAlerts", "showPower", "showOffender",
                                 "showTemperature", "showNetwork", "showDisk", "showDiskElsewhere", "showDevices", "showBusiest", "showAILimits", "showAILimitsInBar", "ringColors", "aiHidden",
                                 "mainScreenBlack", "mainScreenOnly", "fittedBar", "compactBar", "dynamicBar", "clearArrow", "folders", "barFolder",
                                 "autoUpdateCheck", "autoUpdateInstall", "updateAnnounced", "speedTest"]

    // The update check leaves these folders behind, also on a Mac where nothing was ever chosen. Neither is there
    // at the first launch of a new installation.
    private static var ranBefore: Bool {
        guard let id = Bundle.main.bundleIdentifier, let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return false }
        return ["Caches", "HTTPStorages"].contains { FileManager.default.fileExists(atPath: library.appendingPathComponent("\($0)/\(id)").path) }
    }
    private static var loginItemKnown: Bool { [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) }

    static func apply(to defaults: UserDefaults = .standard, usedElsewise: Bool = loginItemKnown || ranBefore) {
        guard !defaults.bool(forKey: done) else { return }
        defaults.set(true, forKey: done)
        let usedBefore = usedElsewise || traces.contains { defaults.object(forKey: $0) != nil }
            || defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("opacity.") }
        guard !usedBefore else { return }
        for (key, value) in settings { defaults.set(value, forKey: key) }
    }
}

import Foundation
import IOKit
import IOKit.pwr_mgt

// Optional readings and tools. A fresh install has only the device batteries on; the rest wait for the right-click menu.
// A reading that is off is not collected.
enum Extra: String {
    case temperature = "showTemperature", network = "showNetwork", disk = "showDisk", devices = "showDevices", busiest = "showBusiest"
    case aiLimits = "showAILimits", aiLimitsInBar = "showAILimitsInBar"
    // The bar choices again, for every screen but the Mac's built-in one.
    case temperatureElsewhere = "showTemperatureElsewhere", diskElsewhere = "showDiskElsewhere", aiLimitsElsewhere = "showAILimitsElsewhere"
    var isOn: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? (self == .devices) }
    // "Everywhere" and "other screens only" are one choice: ticking either unticks the other.
    private var partner: Extra? {
        switch self {
        case .temperature: .temperatureElsewhere
        case .temperatureElsewhere: .temperature
        case .disk: .diskElsewhere
        case .diskElsewhere: .disk
        case .aiLimitsInBar: .aiLimitsElsewhere
        case .aiLimitsElsewhere: .aiLimitsInBar
        default: nil
        }
    }
    func setOn() {
        UserDefaults.standard.set(true, forKey: rawValue)
        if let partner { UserDefaults.standard.set(false, forKey: partner.rawValue) }
    }
    func toggle() {
        let on = !isOn
        UserDefaults.standard.set(on, forKey: rawValue)
        if on, let partner { UserDefaults.standard.set(false, forKey: partner.rawValue) }
    }
    // Whether the bar of one screen shows the reading this choice and its "elsewhere" twin stand for.
    func isOnBar(builtIn: Bool) -> Bool { isOn || !builtIn && partner?.isOn == true }
}

// MARK: - Folder shortcuts

// Up to six folders one click away in the panel. An empty string is a free place.
enum FolderShortcuts {
    static let count = 6
    // How many places the panel draws: four, and one more row once those are full or a later one is taken.
    static func shown(_ paths: [String]) -> Int {
        let last = paths.lastIndex { !$0.isEmpty } ?? -1
        return min(count, max(4, (last + 3) / 2 * 2))
    }
    private static let key = "folders"
    static var paths: [String] {
        let stored = UserDefaults.standard.stringArray(forKey: key) ?? []
        return (0..<count).map { $0 < stored.count ? stored[$0] : "" }
    }
    static func set(_ path: String, at slot: Int) {
        var next = paths
        guard next.indices.contains(slot) else { return }
        next[slot] = path
        UserDefaults.standard.set(next, forKey: key)
    }
    // The one place that also has a sign on the bar; nil when none or when it has no folder.
    private static let barKey = "barFolder"
    static var barSlot: Int? {
        get {
            guard let slot = UserDefaults.standard.object(forKey: barKey) as? Int, paths.indices.contains(slot), !paths[slot].isEmpty else { return nil }
            return slot
        }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: barKey) } else { UserDefaults.standard.removeObject(forKey: barKey) }
        }
    }
    // The name alone: looking the folder up on disk could make macOS ask for access to it.
    static func title(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
}

// MARK: - Batteries of wireless devices

struct DeviceBattery: Codable, Equatable, Identifiable {
    let name: String
    // The weakest part that is in use, for the warning; the text names every part.
    let level: Int
    let text: String
    var id: String { name }
    static let low = 15
    var isLow: Bool { level <= Self.low }
}

enum DeviceBatteries {
    // Keyboards, mice and trackpads report to the I/O registry; headphones only to the Bluetooth report.
    static func read() -> [DeviceBattery] {
        var found = registry()
        let report = runCommand("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 5)
        // A device the registry already lists may be in the report as well.
        if let data = report.data { found += parse(data).filter { device in !found.contains { $0.name == device.name } } }
        return numbered(found)
    }

    // Two devices of one name must both stay visible: the second one gets a number.
    static func numbered(_ devices: [DeviceBattery]) -> [DeviceBattery] {
        var seen: [String: Int] = [:]
        return devices.sorted { ($0.name, $0.level) < ($1.name, $1.level) }.map { device in
            let count = seen[device.name, default: 0] + 1
            seen[device.name] = count
            return count == 1 ? device : DeviceBattery(name: "\(device.name) \(count)", level: device.level, text: device.text)
        }
    }

    // "Anna’s Keyboard" is "Keyboard": the owner's name only takes up room.
    static func shortName(_ name: String) -> String {
        for mark in ["’s ", "'s "] {
            if let range = name.range(of: mark), range.upperBound < name.endIndex { return String(name[range.upperBound...]) }
        }
        return name
    }

    private static func registry() -> [DeviceBattery] {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &services) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(services) }
        var result: [DeviceBattery] = []
        // One device may appear as several services: they share its serial number or address.
        var counted: Set<String> = []
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let level = (property("BatteryPercent") as? NSNumber)?.intValue, (0...100).contains(level),
                  let product = property("Product") as? String else { continue }
            let identity = property("SerialNumber") as? String ?? property("DeviceAddress") as? String ?? product
            if counted.insert(identity).inserted { result.append(DeviceBattery(name: shortName(product), level: level, text: "\(level)%")) }
        }
        return result
    }

    static func parse(_ data: Data) -> [DeviceBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var result: [DeviceBattery] = []
        for section in sections {
            for entry in section["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let info = value as? [String: Any] else { continue }
                    func level(_ part: String) -> Int? {
                        guard let text = info["device_batteryLevel\(part)"] as? String,
                              let number = Int(text.filter(\.isNumber)), (0...100).contains(number) else { return nil }
                        return number
                    }
                    let parts = [("", level("Main")), ("L ", level("Left")), ("R ", level("Right")), ("Case ", level("Case"))]
                        .compactMap { label, number in number.map { (label, $0) } }
                    // A charging case left in a pocket is no reason to warn while the earbuds are fine.
                    let inUse = parts.filter { $0.0 != "Case " }
                    guard let lowest = (inUse.isEmpty ? parts : inUse).map(\.1).min() else { continue }
                    result.append(DeviceBattery(name: shortName(name), level: lowest, text: parts.map { "\($0.0)\($0.1)%" }.joined(separator: " · ")))
                }
            }
        }
        return result
    }
}

// MARK: - What loaded the Mac

struct BusyApp: Codable, Equatable, Identifiable {
    let name: String
    // Average over the covered time, 100% = one core; and the largest memory seen.
    let cpu: Double
    let memory: UInt64
    var id: String { name }
}

// Totals per name from the process lists, kept for an hour. Processes born and gone between two lists are missed.
struct LoadLog {
    private struct Slice {
        let time: TimeInterval
        let span: TimeInterval
        let apps: [String: (seconds: Double, memory: UInt64)]
    }
    private var slices: [Slice] = []
    private var last: TimeInterval?
    static let window: TimeInterval = 3600

    var covered: TimeInterval { slices.reduce(0) { $0 + $1.span } }

    // Called after a pause: the time spent in it was not watched.
    mutating func interrupt() { last = nil }

    mutating func add(_ processes: [ProcessSample], now: TimeInterval) {
        slices.removeAll { $0.time < now - Self.window }
        guard let previous = last else { last = now; return }
        let span = now - previous
        // Too short for the CPU figures to mean anything: wait for the next list.
        guard span >= 1 else { return }
        last = now
        // A long silence is a gap, not a measurement.
        guard span <= 30, !processes.isEmpty else { return }
        var apps: [String: (seconds: Double, memory: UInt64)] = [:]
        for process in processes {
            var total = apps[process.name] ?? (0, 0)
            total.seconds += process.cpu / 100 * span
            total.memory += process.memory
            apps[process.name] = total
        }
        // Idle helpers would only take room.
        slices.append(Slice(time: now, span: span, apps: apps.filter { $0.value.seconds > 0.01 || $0.value.memory > 200_000_000 }))
    }

    func top(_ count: Int) -> [BusyApp] {
        let covered = covered
        guard covered > 0 else { return [] }
        var totals: [String: (seconds: Double, memory: UInt64)] = [:]
        for slice in slices {
            for (name, value) in slice.apps {
                var total = totals[name] ?? (0, 0)
                total.seconds += value.seconds
                total.memory = max(total.memory, value.memory)
                totals[name] = total
            }
        }
        return Array(totals.map { BusyApp(name: $0.key, cpu: $0.value.seconds / covered * 100, memory: $0.value.memory) }
            .sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.name < $1.name }
            .prefix(count))
    }
}

// MARK: - Timer

// One countdown, shown in the bar. When it ends the bar says so until the panel is opened, or for five minutes.
@MainActor final class Countdown {
    static let shared = Countdown()
    static let choices = [5, 10, 15, 20, 30, 40, 45, 60]
    private(set) var ends: Date?
    // How long the running timer was set for.
    private(set) var total: TimeInterval = 0
    private(set) var finished: Date?
    private var clock: Timer?
    // Every second while counting; on a start, stop or end; and once when the time is up.
    var onTick: (() -> Void)?
    var onChange: (() -> Void)?
    var onFinish: (() -> Void)?

    var text: String? {
        if finished != nil { return "Time!" }
        return ends.map { Self.format($0.timeIntervalSinceNow) }
    }

    nonisolated static func format(_ seconds: TimeInterval) -> String {
        let left = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", left / 60, left % 60)
    }

    func start(seconds: TimeInterval) {
        ends = Date().addingTimeInterval(seconds)
        total = seconds
        finished = nil
        run()
        onChange?()
    }

    func stop() {
        ends = nil
        finished = nil
        clock?.invalidate()
        clock = nil
        onChange?()
    }

    // The user has seen that the time is up.
    func acknowledge() { if finished != nil { stop() } }

    // A clock time, not a count of ticks: a Mac that slept still ends on time.
    func tick(now: Date = Date()) {
        if let ends, now >= ends {
            self.ends = nil
            finished = now
            onChange?()
            onFinish?()
        } else if let finished, now.timeIntervalSince(finished) >= 300 {
            stop()
        } else if ends != nil {
            onTick?()
        }
    }

    private func run() {
        clock?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }
}

// MARK: - Keep the Mac awake

// Holds off idle sleep of the Mac and its display. Closing the lid or choosing Sleep still works.
@MainActor final class KeepAwake {
    static let shared = KeepAwake()
    enum Mode: Int { case off, hour, untilOff }
    private(set) var mode = Mode.off
    private var assertion = IOPMAssertionID(0)
    private var ends: Date?
    private var clock: Timer?
    var onChange: (() -> Void)?
    var isOn: Bool { mode != .off }

    // False when macOS refused the request.
    @discardableResult func set(_ next: Mode) -> Bool {
        release()
        var granted = true
        if next != .off {
            granted = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                  "SergeoStat: Keep Mac awake" as CFString, &assertion) == kIOReturnSuccess
        }
        mode = granted ? next : .off
        if mode == .hour {
            ends = Date().addingTimeInterval(3600)
            let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(timer, forMode: .common)
            clock = timer
        }
        onChange?()
        return granted
    }

    func check(now: Date = Date()) { if let ends, now >= ends { set(.off) } }

    private func release() {
        clock?.invalidate()
        clock = nil
        ends = nil
        if assertion != 0 { IOPMAssertionRelease(assertion) }
        assertion = 0
    }
}

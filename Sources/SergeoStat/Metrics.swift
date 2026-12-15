import Foundation
import Combine
import IOKit
import IOKit.ps
import SystemBridge

func bytes(_ value: UInt64) -> String { value >= 1_073_741_824 ? String(format: "%.1f GB", Double(value) / 1_073_741_824) : String(format: "%.0f MB", Double(value) / 1_048_576) }
func usedOfTotal(_ used: UInt64, _ total: UInt64) -> String { String(format: "%.1f/%.0f GB", Double(used) / 1_073_741_824, Double(total) / 1_073_741_824) }
func percent(_ value: Double?) -> String { value.map { String(format: "%.0f%%", $0) } ?? "—" }
struct ProcessSample: Identifiable, Codable {
    let pid: Int32
    let name: String
    let cpu: Double
    let memory: UInt64
    var memoryApproximate = false
    var id: Int32 { pid }
}
struct GPUProcessSample: Identifiable, Codable { let pid: Int32; let name: String; let gpu: Double; var id: Int32 { pid } }
enum GPUState: String, Codable { case measuring, ready, unavailable }
struct HistoryPoint: Codable { let date: Date; let cpu: Double; let gpu: Double?; let ram: Double }
struct Sample: Codable {
    var date = Date(); var cpu = 0.0; var cores: [Double] = []; var gpu: Double?
    var total: UInt64 = 0; var apps: UInt64 = 0; var wired: UInt64 = 0; var compressed: UInt64 = 0; var free: UInt64 = 0; var swap: UInt64 = 0
    var pressure = 0; var thermal = 0; var received = 0.0; var sent = 0.0; var diskFree: UInt64 = 0; var diskTotal: UInt64 = 0; var load: [Double] = []; var uptime = 0.0; var battery: Int?; var power: String?; var powerIn: Double?; var powerUse: Double?; var adapterWatts: Int?; var processes: [ProcessSample] = []; var processesAt: Date?; var processError:String?; var alert = 0
    var used: UInt64 = 0
    var topGPU: [GPUProcessSample] = []; var gpuState = GPUState.measuring
    // Filled only while the matching extra is on.
    var temperature: Double?; var fan: Double?; var devices: [DeviceBattery] = []; var busiest: [BusyApp] = []; var busiestSpan = 0.0
    var thermalName: String { ["Normal", "Fair", "Serious", "Critical"][min(max(thermal, 0), 3)] }
    var pressureName: String { pressure == 4 ? "Critical" : pressure == 2 ? "Elevated" : pressure == 1 ? "Normal" : "Unavailable" }
}
// Runs a short-lived tool without risking a pipe deadlock or a hang of the collector queue.
func runCommand(_ path: String, _ arguments: [String], timeout: TimeInterval = 3, environment: [String: String]? = nil,
                directory: URL? = nil, keep: Int? = nil, anyStatus: Bool = false, started: (pid_t) -> Void = { _ in }) -> (data: Data?, error: String?) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    if let environment { task.environment = environment }
    if let directory { task.currentDirectoryURL = directory }
    task.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    let exited = DispatchSemaphore(value: 0)
    task.terminationHandler = { _ in exited.signal() }
    do {
        try task.run()
    } catch {
        return (nil, "Could not run \(path): \(error.localizedDescription)")
    }
    started(task.processIdentifier)
    defer { try? pipe.fileHandleForReading.close() }

    let deadline = DispatchTime.now() + timeout
    let descriptor = pipe.fileHandleForReading.fileDescriptor
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65_536)
    var finished = false
    while !finished {
        let now = DispatchTime.now()
        guard now < deadline else { break }
        var request = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        let milliseconds = Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000) + 1
        let ready = poll(&request, 1, milliseconds)
        if ready < 0 && errno != EINTR { break }
        if ready <= 0 { continue }
        let count = read(descriptor, &buffer, buffer.count)
        if count > 0 {
            data.append(buffer, count: count)
            // Only the end is wanted: the rest is let go as it arrives.
            if let keep, data.count > 2 * keep { data = Data(data.suffix(keep)) }
        }
        else if count == 0 { finished = true }
        else if errno != EINTR { break }
    }
    if !finished || exited.wait(timeout: deadline) == .timedOut {
        task.terminate()
        if exited.wait(timeout: .now() + 0.5) == .timedOut {
            kill(task.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 1)
        }
        return (nil, "\(path) did not respond within \(Int(timeout)) s")
    }
    guard anyStatus || task.terminationStatus == 0 else { return (nil, "\(path) exited with code \(task.terminationStatus)") }
    return (keep.map { Data(data.suffix($0)) } ?? data, nil)
}

func timeSinceBoot() -> Double {
    var boot = timeval()
    var size = MemoryLayout<timeval>.stride
    guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return 0 }
    return max(0, Date().timeIntervalSince1970 - Double(boot.tv_sec))
}

struct Dump: Codable { let sample: Sample; let topCPU: [ProcessSample]; let topMemory: [ProcessSample]; let topGPU: [GPUProcessSample]; let cpuConvention: String; let unavailable: [String] }
// Per-process GPU time from the accelerator's user clients (readable without root).
final class GPUSampler {
    private var baselines: [UInt64: UInt64] = [:]
    private var time: TimeInterval?
    private var usage: [Int32: (creator: String, percent: Double)] = [:]
    private(set) var state = GPUState.measuring
    private var busy = 0.0

    // Share of the last interval the GPU spent on all clients together; nil until there are two readings.
    var total: Double? { state == .ready ? min(100, busy) : nil }

    func reset() { baselines = [:]; time = nil; usage = [:]; busy = 0; state = .measuring }

    func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        // Too short for a meaningful delta: keep the baseline and the previous result.
        if let time, now - time < 1 { return }
        guard let clients = readClients() else { reset(); state = .unavailable; return }
        if let time {
            let interval = now - time
            var next: [Int32: (creator: String, percent: Double)] = [:]
            var sum = 0.0
            for (id, client) in clients {
                // A new client or a counter that went backwards contributes nothing this time.
                guard let old = baselines[id], client.total >= old else { continue }
                let percent = Double(client.total - old) / (interval * 1e9) * 100
                sum += percent
                next[client.pid] = (client.creator, min(100, (next[client.pid]?.percent ?? 0) + percent))
            }
            usage = next
            busy = sum
            state = .ready
        } else {
            state = .measuring
        }
        baselines = clients.mapValues { $0.total }
        time = now
    }

    func apply(to s: inout Sample) {
        let names = Dictionary(s.processes.map { ($0.pid, $0.name) }, uniquingKeysWith: { first, _ in first })
        s.gpuState = state
        s.topGPU = Array(usage.filter { $0.value.percent > 0 }
            .map { GPUProcessSample(pid: $0.key, name: names[$0.key] ?? $0.value.creator, gpu: $0.value.percent) }
            .sorted { $0.gpu != $1.gpu ? $0.gpu > $1.gpu : $0.pid < $1.pid }
            .prefix(5))
    }

    // User clients are not registered services, so they are reached as children of the accelerator.
    private func readClients() -> [UInt64: (pid: Int32, creator: String, total: UInt64)]? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        var result: [UInt64: (pid: Int32, creator: String, total: UInt64)] = [:]
        var hasCounters = false
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(child, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                var id: UInt64 = 0
                guard let creator = property("IOUserClientCreator") as? String,
                      let apps = property("AppUsage") as? [[String: Any]],
                      IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS else { continue }
                // Format: "pid 410, WindowServer".
                let parts = creator.split(separator: ",", maxSplits: 1)
                guard parts.count == 2, parts[0].hasPrefix("pid "), let pid = Int32(parts[0].dropFirst(4)) else { continue }
                if apps.contains(where: { $0["accumulatedGPUTime"] != nil }) { hasCounters = true }
                let total = apps.reduce(UInt64(0)) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
                result[id] = (pid, parts[1].trimmingCharacters(in: .whitespaces), total)
            }
        }
        // Without a single time counter the sum would read 0% forever; report it as unavailable instead.
        return hasCounters ? result : nil
    }
}
final class Collector {
    let gpuSampler = GPUSampler()
    private(set) var processError:String?
    private var previousCores: [NSCore] = []; private var previousTotal:NSCore?; private var previousNetwork: (counters: [String: (UInt64, UInt64)], time: TimeInterval)?
    private var previousProcesses: [Int32: (time: Double, name: String, cpu: Double)] = [:]; private var processTime: TimeInterval?
    private var cpuWindow: [(time: TimeInterval, cpu: Double)] = []; private var lowerSince: TimeInterval?; private var alert = 0

    // Forget every delta baseline after a pause, so the first sample does not show a spike.
    func reset() {
        previousCores = []; previousTotal = nil; previousNetwork = nil
        previousProcesses = [:]; processTime = nil
        topMemoryCache = [:]; lastTopRun = nil
        cpuWindow = []; lowerSince = nil; alert = 0
        gpuSampler.reset()
    }
    func collect() -> Sample {
        var s = Sample(); let now = ProcessInfo.processInfo.systemUptime
        var raw = Array(repeating: NSCore(), count: 512); let count = Int(ns_cpu(&raw, 512)); raw = Array(raw.prefix(count))
        func delta(_ a:UInt64,_ b:UInt64)->Double { Double(UInt32(truncatingIfNeeded:a) &- UInt32(truncatingIfNeeded:b)) }
        s.cores = raw.enumerated().map { index, c in
            guard index < previousCores.count else { return 0 }
            let p = previousCores[index]
            let busy = delta(c.user,p.user) + delta(c.system,p.system) + delta(c.nice,p.nice)
            let all = busy + delta(c.idle,p.idle)
            return all > 0 ? min(100, 100 * busy / all) : 0
        }; previousCores = raw
        let aggregate=ns_cpu_total()
        if let p=previousTotal { let busy=delta(aggregate.user,p.user)+delta(aggregate.system,p.system)+delta(aggregate.nice,p.nice);let total=busy+delta(aggregate.idle,p.idle);s.cpu=total>0 ? 100*busy/total:0 };previousTotal=aggregate
        let m = ns_memory(); s.total=m.total;s.apps=m.apps;s.wired=m.wired;s.compressed=m.compressed;s.free=m.free;s.swap=m.swap;s.pressure=Int(m.pressure);s.used=m.apps+m.wired+m.compressed
        s.thermal = ProcessInfo.processInfo.thermalState.rawValue
        // Total GPU load is the sum over processes. The driver's "Device Utilization %" is only the fallback
        // for drivers without per-process counters: under a steady load it jumps and reads low.
        gpuSampler.sample(); s.gpu = gpuSampler.state == .unavailable ? gpu() : gpuSampler.total
        var interfaces = Array(repeating: NSInterface(), count: 64)
        let interfaceCount = Int(ns_network(&interfaces, 64))
        var counters: [String: (UInt64, UInt64)] = [:]
        for interface in interfaces.prefix(interfaceCount) {
            let name = withUnsafeBytes(of: interface.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            counters[name] = (interface.received, interface.sent)
        }
        if let previous = previousNetwork, now > previous.time {
            var received: UInt64 = 0, sent: UInt64 = 0
            for (name, current) in counters {
                guard let old = previous.counters[name] else { continue }
                if current.0 >= old.0 { received += current.0 - old.0 }
                if current.1 >= old.1 { sent += current.1 - old.1 }
            }
            s.received = Double(received) / (now - previous.time)
            s.sent = Double(sent) / (now - previous.time)
        }
        previousNetwork = (counters, now)
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/") { s.diskFree=(attrs[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0;s.diskTotal=(attrs[.systemSize] as? NSNumber)?.uint64Value ?? 0 }
        var loads = [Double](repeating: 0,count: 3); if getloadavg(&loads,3)==3 { s.load=loads };s.uptime=timeSinceBoot()
        if let info=IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources=IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources { if let d=IOPSGetPowerSourceDescription(info,source)?.takeUnretainedValue() as? [String:Any], (d[kIOPSTypeKey] as? String)==kIOPSInternalBatteryType {
                let current=d[kIOPSCurrentCapacityKey] as? Int ?? 0, max=d[kIOPSMaxCapacityKey] as? Int ?? 100
                s.battery=max > 0 ? Int(Double(current)*100/Double(max)) : nil
                s.power=(d[kIOPSPowerSourceStateKey] as? String)==kIOPSACPowerValue ? "AC power" : "Battery"
            } }
        }
        readWatts(into: &s)
        s.alert = updateAlert(s,now:now); return s
    }
    // Watts from the battery controller's telemetry (milliwatts there). Absent on Macs without a battery;
    // the keys are undocumented, so anything missing or implausible is left out.
    private func readWatts(into s: inout Sample) {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return }
        defer { IOObjectRelease(battery) }
        func property(_ name: String) -> Any? { IORegistryEntryCreateCFProperty(battery, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        func watts(_ milliwatts: Any?) -> Double? {
            guard let value = (milliwatts as? NSNumber)?.doubleValue, value > 0, value < 1_000_000 else { return nil }
            return value / 1000
        }
        let telemetry = property("PowerTelemetryData") as? [String: Any]
        s.powerUse = watts(telemetry?["SystemLoad"])
        guard property("ExternalConnected") as? Bool == true else { return }
        s.powerIn = watts(telemetry?["SystemPowerIn"])
        if let rating = ((property("AdapterDetails") as? [String: Any])?["Watts"] as? NSNumber)?.intValue, rating > 0, rating < 1000 { s.adapterWatts = rating }
    }
    func updateAlert(_ s: Sample, now: TimeInterval) -> Int {
        // Keep one entry at or before the 15 s boundary: each later entry covers the time since its predecessor.
        cpuWindow.append((now, s.cpu))
        while cpuWindow.count > 1 && cpuWindow[1].time <= now - 15 { cpuWindow.removeFirst() }
        let span = now - cpuWindow[0].time
        let full = span >= 15
        let average = full
            ? zip(cpuWindow, cpuWindow.dropFirst()).reduce(0) { $0 + $1.1.cpu * ($1.1.time - $1.0.time) } / span
            : s.cpu
        let critical = s.thermal >= 2 || s.pressure == 4 || (full && average > 85)
        let elevated = s.thermal >= 1 || s.pressure == 2 || (full && average > 60)
        let requested = critical ? 2 : elevated ? 1 : 0
        if requested >= alert {
            alert = requested
            lowerSince = nil
        } else if average < (alert == 2 ? 80 : 55) {
            if lowerSince == nil { lowerSince = now }
            if now - (lowerSince ?? now) >= 10 {
                alert = requested
                lowerSince = nil
            }
        } else {
            lowerSince = nil
        }
        return alert
    }

    private var topMemoryCache: [Int32: (name: String, memory: UInt64, time: TimeInterval)] = [:]
    private var lastTopRun: TimeInterval?

    // top is expensive (~0.6 s of CPU), so it is allowed only for an expanded panel and at most every 12 s.
    func processes(allowTopMemory: Bool = false) -> [ProcessSample] {
        let output = runCommand("/bin/ps", ["-axo", "pid=,time=,rss=,comm="])
        guard let data = output.data, let text = String(data: data, encoding: .utf8) else {
            processError = output.error ?? "Could not read /bin/ps output"
            return []
        }
        processError = nil
        let now = ProcessInfo.processInfo.systemUptime
        let interval = processTime.map { now - $0 } ?? 0
        // An extra refresh right after the previous one is too short for a meaningful delta.
        let keepBaseline = processTime != nil && interval < 1
        var topMemory: [Int32: UInt64] = [:]
        if allowTopMemory && lastTopRun.map({ now - $0 >= 12 }) != false {
            lastTopRun = now
            topMemory = readTopMemory()
        }
        let memoryTime = ProcessInfo.processInfo.systemUptime
        var nextMemory: [Int32: (name: String, memory: UInt64, time: TimeInterval)] = [:]
        var next: [Int32: (time: Double, name: String, cpu: Double)] = [:]
        var result: [ProcessSample] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4, let pid = Int32(parts[0]), let rss = UInt64(parts[2]) else { continue }
            let time = cpuSeconds(String(parts[1]))
            let name = URL(fileURLWithPath: String(parts[3])).lastPathComponent
            let old = previousProcesses[pid].flatMap { $0.name == name ? $0 : nil }
            let cpu: Double
            if keepBaseline { cpu = old?.cpu ?? 0 }
            else if interval > 0, let old { cpu = max(0, (time - old.time) / interval * 100) }
            else { cpu = 0 }
            var cached = topMemoryCache[pid].flatMap { $0.name == name ? $0 : nil }
            if let memory = topMemory[pid] { cached = (name, memory, memoryTime) }
            if let cached { nextMemory[pid] = cached }
            let footprint = ns_footprint(pid)
            let stale = cached.map { memoryTime - $0.time > 60 } ?? true
            result.append(ProcessSample(
                pid: pid,
                name: name,
                cpu: cpu,
                memory: footprint > 0 ? footprint : (cached?.memory ?? rss * 1024),
                memoryApproximate: footprint == 0 && stale
            ))
            next[pid] = (time, name, cpu)
        }
        topMemoryCache = nextMemory
        if !keepBaseline {
            previousProcesses = next
            processTime = now
        }
        return result
    }

    private func readTopMemory() -> [Int32: UInt64] {
        guard let data = runCommand("/usr/bin/top", ["-l", "1", "-stats", "pid,mem"]).data,
              let text = String(data: data, encoding: .utf8) else {
            return [:]
        }
        var result: [Int32: UInt64] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0.isWhitespace })
            guard fields.count == 2, let pid = Int32(fields[0]),
                  let memory = parseTopMemory(String(fields[1])) else { continue }
            result[pid] = memory
        }
        return result
    }

    private func parseTopMemory(_ text: String) -> UInt64? {
        let value = text.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard let suffix = value.last else { return nil }
        let multiplier: Double
        switch suffix.uppercased() {
        case "K": multiplier = 1_024
        case "M": multiplier = 1_048_576
        case "G": multiplier = 1_073_741_824
        default: return nil
        }
        guard let number = Double(value.dropLast()), number >= 0,
              number.isFinite, number * multiplier < Double(UInt64.max) else { return nil }
        return UInt64(number * multiplier)
    }

    private func cpuSeconds(_ str: String) -> Double {
        let day=str.split(separator:"-");let days=day.count==2 ? Double(day[0]) ?? 0 : 0
        let pieces=(day.last ?? "0").split(separator:":").compactMap { Double($0) }
        return pieces.reduce(0) { $0*60+$1 } + days*86400
    }
    private func gpu() -> Double? {
        var iterator: io_iterator_t=0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOAccelerator"),&iterator)==KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) };var values:[Double]=[]
        while true { let service=IOIteratorNext(iterator);if service==0 { break };defer { IOObjectRelease(service) }
            if let stats=IORegistryEntryCreateCFProperty(service,"PerformanceStatistics" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? [String:Any],let value=stats["Device Utilization %"] as? NSNumber { values.append(min(100,max(0,value.doubleValue))) }
        };return values.max()
    }
}
final class Monitor: ObservableObject, @unchecked Sendable {
    enum PauseReason { case hidden, screensAsleep }
    @Published var sample = Sample()
    @Published var history: [HistoryPoint] = []
    // expandedCount, pauses, busy, expandPending and timer belong to the main queue; the rest to queue.
    var expandedCount = 0 {
        didSet { if oldValue == 0 && expandedCount > 0 { refresh(justExpanded: true) } }
    }
    private var pauses: Set<PauseReason> = []
    private var busy = false
    private var expandPending = false
    private var timer: Timer?
    private let queue = DispatchQueue(label: "io.github.sergeokuznec.sergeostat.collector", qos: .utility)
    private let collector = Collector()
    private var lastProcesses: TimeInterval = -100
    private var cached: [ProcessSample] = []
    private var cachedAt: Date?
    private var latest = Sample()
    private var devices: [DeviceBattery] = []
    private var lastDevices: TimeInterval?
    private var loadLog = LoadLog()

    func start() {
        refresh()
        startTimer()
    }

    func setPaused(_ reason: PauseReason, _ value: Bool) {
        let wasPaused = !pauses.isEmpty
        if value { pauses.insert(reason) } else { pauses.remove(reason) }
        if !wasPaused && !pauses.isEmpty {
            timer?.invalidate()
            timer = nil
            expandPending = false
        } else if wasPaused && pauses.isEmpty {
            queue.async { [weak self] in self?.prime() }
            startTimer()
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let next = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        next.tolerance = 0.2
        // Common modes: the readings keep moving behind a dialog or an open menu.
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func refresh(justExpanded: Bool = false) {
        guard pauses.isEmpty else { return }
        if busy {
            if justExpanded { expandPending = true }
            return
        }
        busy = true
        let expanded = expandedCount > 0
        queue.async { [weak self] in
            guard let self else { return }
            let result = self.tick(expanded: expanded, justExpanded: justExpanded)
            DispatchQueue.main.async {
                if let result { self.publish(result.sample, totals: result.totals) }
                self.busy = false
                if self.expandPending {
                    self.expandPending = false
                    if self.expandedCount > 0 { self.refresh(justExpanded: true) }
                }
            }
        }
    }

    private func prime() {
        collector.reset()
        _ = collector.collect()
        _ = collector.processes()
        cached = []
        loadLog.interrupt()
        lastDevices = nil
        lastProcesses = ProcessInfo.processInfo.systemUptime
    }

    // An expansion refreshes only the process lists; totals follow the timer.
    private func tick(expanded: Bool, justExpanded: Bool) -> (sample: Sample, totals: Bool)? {
        let totals = !justExpanded
        if totals { latest = collector.collect() }
        // The open panel always shows it; the closed bar only when asked to, so otherwise the sensor is left alone.
        if expanded || (totals && (Extra.temperature.isOn || Extra.temperatureElsewhere.isOn)) { let value = ns_temperature(); latest.temperature = value > 0 ? value : nil; latest.fan = ns_fan_level() }
        let now = ProcessInfo.processInfo.systemUptime
        let interval = (expanded || (latest.alert > 0 && !Alerts.muted && OffenderName.isShown)) ? 2.9 : 9.5
        let listProcesses = justExpanded || now - lastProcesses >= interval
        if listProcesses {
            // Taken before listing: anything born during it is treated as newer than the list.
            cachedAt = Date()
            cached = collector.processes(allowTopMemory: expanded)
            lastProcesses = now
            if Extra.busiest.isOn { loadLog.add(cached, now: Date().timeIntervalSince1970) }
        }
        // Forgotten as soon as it is turned off, not at the next list.
        if !Extra.busiest.isOn { loadLog = LoadLog() }
        guard totals || listProcesses else { return nil }
        latest.processes = cached
        latest.processesAt = cachedAt
        latest.processError = collector.processError
        collector.gpuSampler.apply(to: &latest)
        if Extra.devices.isOn {
            // Charge moves slowly, and the Bluetooth report starts a tool.
            if lastDevices.map({ now - $0 >= 60 }) != false { lastDevices = now; devices = DeviceBatteries.read() }
        } else {
            lastDevices = nil
            devices = []
        }
        latest.devices = devices
        latest.busiest = Extra.busiest.isOn ? loadLog.top(5) : []
        latest.busiestSpan = loadLog.covered
        return (latest, totals)
    }

    private func publish(_ s: Sample, totals: Bool) {
        if totals {
            var points = history
            points.append(HistoryPoint(date: s.date, cpu: s.cpu, gpu: s.gpu, ram: s.total > 0 ? Double(s.used) / Double(s.total) * 100 : 0))
            points.removeAll { $0.date < s.date.addingTimeInterval(-120) }
            history = points
        }
        sample = s
    }
}

import SwiftUI

struct SpeedResult: Equatable {
    let download: Double
    let upload: Double
    let date: Date
}

// A speed check on request, run by macOS's own `networkQuality` against Apple's servers. Only the last result is
// kept. It lives outside the panel, so a check goes on while the panel is closed.
@MainActor final class SpeedTest: ObservableObject {
    static let shared = SpeedTest()
    @Published private(set) var last = SpeedTest.stored()
    // While a check runs: when it began, and the download speed once that half is done.
    @Published private(set) var started: Date?
    @Published private(set) var downloaded: Double?
    @Published private(set) var failed = false
    var running: Bool { started != nil }
    // Called when a check ends, whether it succeeded or not.
    var onFinish: (() -> Void)?
    private var process: Process?
    private static let key = "speedTest"
    private static let tool = "/usr/bin/networkQuality"
    // Seconds for each direction, and the point at which a stuck tool is stopped.
    private static let each = 15
    private static let longest: TimeInterval = 40

    private static func stored() -> SpeedResult? {
        guard let value = UserDefaults.standard.array(forKey: key) as? [Double], value.count == 3 else { return nil }
        return SpeedResult(download: value[0], upload: value[1], date: Date(timeIntervalSince1970: value[2]))
    }

    // Bits per second under `key`; nil when the answer holds no measurement.
    nonisolated static func parse(_ data: Data, key: String) -> Double? {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (answer["error_code"] as? NSNumber)?.intValue ?? 0 == 0,
              let value = (answer[key] as? NSNumber)?.doubleValue, value > 0 else { return nil }
        return value
    }

    // Download first, then upload: its figure shows while the second half runs.
    func start() {
        guard !running else { return }
        started = Date()
        downloaded = nil
        failed = false
        measure(skipping: "-u", key: "dl_throughput") { [weak self] down in
            self?.downloaded = down
            self?.measure(skipping: "-d", key: "ul_throughput") { up in self?.finish(SpeedResult(download: down, upload: up, date: Date())) }
        }
    }

    private func measure(skipping: String, key: String, then: @escaping @MainActor (Double) -> Void) {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: Self.tool)
        process.arguments = ["-c", "-s", skipping, "-M", String(Self.each)]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return finish(nil) }
        self.process = process
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longest) { [weak process] in
            guard let process, process.isRunning else { return }
            process.terminate()
            // A tool that ignores the request would leave the button greyed out for good.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak process] in
                if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global(qos: .utility).async {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let value = Self.parse(data, key: key)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let value { then(value) } else { self.finish(nil) }
                }
            }
        }
    }

    private func finish(_ result: SpeedResult?) {
        process = nil
        started = nil
        downloaded = nil
        defer { onFinish?() }
        guard let result else { failed = true; return }
        last = result
        UserDefaults.standard.set([result.download, result.upload, result.date.timeIntervalSince1970], forKey: Self.key)
    }

    // On quit there is no time to wait for a polite exit, and nobody left to read the answer.
    func cancel() {
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    // Snapshots show demo figures, never this Mac's own last result.
    func forget() { last = nil }
}

func speed(_ bitsPerSecond: Double) -> String {
    let mega = bitsPerSecond / 1_000_000
    if mega >= 1000 { return String(format: "%.2f Gbps", mega / 1000) }
    return String(format: mega < 9.95 ? "%.1f Mbps" : "%.0f Mbps", mega)
}

// Download, upload and when they were measured, in the same style as the readings around it.
struct SpeedTestRow: View {
    @ObservedObject private var test = SpeedTest.shared
    let ink: Color

    private var when: String {
        guard let date = test.last?.date else { return "Speed test" }
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "Checked \(time)" : "Checked \(date.formatted(.dateTime.day().month(.abbreviated))), \(time)"
    }

    var body: some View {
        HStack(alignment: .top) {
            reading("Download", test.running ? test.downloaded : test.last?.download)
            Spacer()
            reading("Upload", test.running ? nil : test.last?.upload)
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Group {
                    // A running clock shows that the check is alive.
                    if let started = test.started { Text("Testing ") + Text(started, style: .timer) }
                    else { Text(test.failed ? "Check failed" : when) }
                }
                .font(.system(size: 9)).foregroundStyle(muted).monospacedDigit()
                Button(action: test.start) {
                    Label(test.last == nil && !test.failed ? "Check speed" : "Check again", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(chartBlue).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(test.running)
                .opacity(test.running ? 0.35 : 1)
                .help("Measures this connection with Apple's servers. It transfers a lot of data, so avoid it on a metered one.")
            }
        }
        // A fixed height: the panel must not jump when the circles give way to numbers.
        .frame(height: 30, alignment: .top)
    }

    private func reading(_ name: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 9)).foregroundStyle(muted)
            if test.running && value == nil {
                ProgressView().controlSize(.mini).frame(height: 14).accessibilityLabel("Measuring \(name.lowercased())")
            } else {
                Text(value.map(speed) ?? "—").font(.system(size: 11)).foregroundStyle(ink).monospacedDigit()
            }
        }
        .frame(width: 80, alignment: .leading)
    }
}

import SwiftUI
import AppKit

// How much of the Claude, Codex, Kimi and Agy (Antigravity) subscription limits is used: the 5 hour window and the longer one.
// Nothing is signed in to here. Claude's, Kimi's and Agy's figures come from their own command line tools, Codex's
// from the records its tool keeps on disk, so they are as fresh as the last use of Codex on this Mac.

struct Limit: Equatable {
    // 0...100; 100 means used up.
    let used: Double
    let resets: Date?
    // A window whose reset time has passed is full again, whatever was recorded before.
    func now(_ date: Date = Date()) -> Limit { resets.map { $0 <= date } == true ? Limit(used: 0, resets: nil) : self }
}

struct Usage: Equatable {
    var session: Limit?
    // The week, or the month on a plan that is counted by months.
    var long: Limit?
    var monthly = false

    // A used up window stops the service, whichever of the two it is.
    var isSpent: Bool { [session, long].contains { ($0?.used.rounded() ?? 0) >= 100 } }
    // When a stopped service works again: at the later reset of its used up windows, so one time and not two.
    func comeback(now: Date = Date()) -> Comeback? {
        let week: TimeInterval = 7 * 86_400
        return [(session, false), (long, true)].compactMap { limit, isLong -> Comeback? in
            guard let limit, limit.used.rounded() >= 100, let resets = limit.resets, resets > now else { return nil }
            guard isLong else { return Comeback(resets: resets, length: 5 * 3600) }
            let month = monthly ? Calendar.current.date(byAdding: .month, value: -1, to: resets).map { resets.timeIntervalSince($0) } : nil
            return Comeback(resets: resets, length: month ?? week)
        }.max { $0.resets < $1.resets }
    }
}

// The wait for a used up limit: when it ends and how long the whole window is.
struct Comeback: Equatable {
    let resets: Date
    let length: TimeInterval
    // The part of the window already behind, 0...1.
    func passed(_ date: Date = Date()) -> Double { min(1, max(0, 1 - resets.timeIntervalSince(date) / length)) }
    // "3 d 4 h", "2 h 15 min", "7 min": whole minutes, rounded up.
    func left(_ date: Date = Date()) -> String {
        let minutes = max(1, Int((resets.timeIntervalSince(date) / 60).rounded(.up)))
        if minutes >= 1440 { return "\(minutes / 1440) d \(minutes % 1440 / 60) h" }
        if minutes >= 60 { return "\(minutes / 60) h \(minutes % 60) min" }
        return "\(minutes) min"
    }
}

// Why a service that is on this Mac gives no figures, in a word for its card and in full for the pointer.
struct UsageProblem: Equatable {
    let short: String
    let detail: String
    static let signedOut = UsageProblem(short: "not signed in", detail: "Claude Code on this Mac is not signed in (the desktop app signs in separately). In Terminal run: claude auth login")
    static let noPlan = UsageProblem(short: "no plan limits", detail: "Claude Code is signed in without a Claude subscription, so there are no plan limits to show.")
    static let outdated = UsageProblem(short: "update Claude Code", detail: "This Claude Code is too old to tell its limits. In Terminal run: claude update")
    static let silent = UsageProblem(short: "no figures", detail: "Claude Code gave no figures. Try updating it: claude update")
    static let agySilent = UsageProblem(short: "no figures", detail: "agy gave no figures. If it is not signed in, run agy in Terminal and sign in; otherwise try: agy update")
}

enum AIService: String, CaseIterable, Identifiable {
    case claude, codex, kimi, agy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .kimi: return "Kimi"
        case .agy: return "Agy"
        }
    }
    // Whether this Mac has anything to read: a command line tool, or the records Codex keeps.
    var isAvailable: Bool {
        switch self {
        case .claude: return ClaudeUsage.tool != nil
        case .codex: return FileManager.default.fileExists(atPath: CodexUsage.sessions.path)
        case .kimi: return KimiUsage.tool != nil
        case .agy: return AgyUsage.tool != nil
        }
    }
    // Services unticked in the menu are neither shown nor asked. The hidden ones are remembered, so that a service
    // added later starts out shown.
    static let hiddenKey = "aiHidden"
    var isShown: Bool {
        get { !(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []).contains(rawValue) }
        nonmutating set {
            var hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? [])
            if newValue { hidden.remove(rawValue) } else { hidden.insert(rawValue) }
            UserDefaults.standard.set(hidden.sorted(), forKey: Self.hiddenKey)
        }
    }
    // Shown when the tool is here but has nothing to say. One common reason is that this Mac was never
    // signed in to it, which SergeoStat cannot do on your behalf.
    var signInHint: String {
        switch self {
        case .claude: return "No figures yet. If this Mac isn't signed in to Claude Code, run: claude auth login"
        case .codex: return "No figures yet. Codex writes them as you use it on this Mac."
        case .kimi: return "No figures yet. If this Mac isn't signed in to Kimi Code, sign in there."
        case .agy: return "No figures yet. If this Mac isn't signed in to Antigravity's command line tool, run agy and sign in."
        }
    }
    // Antigravity comes as two apps with the same sign; a Mac may have either.
    private var bundleIdentifiers: [String] {
        switch self {
        case .claude: return ["com.anthropic.claudefordesktop"]
        case .codex: return ["com.openai.codex"]
        case .kimi: return ["com.moonshot.kimichat"]
        case .agy: return ["com.google.antigravity", "com.google.antigravity-ide"]
        }
    }

    // The logo is taken from the app installed on this Mac, so none of these marks ships with SergeoStat.
    @MainActor private static var marks: [AIService: NSImage?] = [:]
    // The sign alone, cut out of the app's icon, to be painted in the colour of the text.
    @MainActor var mark: NSImage? {
        if let known = Self.marks[self] { return known }
        let image = bundleIdentifiers.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .compactMap { cutOut(NSWorkspace.shared.icon(forFile: $0.path)) }.first
        Self.marks[self] = image
        return image
    }

    // Claude's sign is white on orange, Codex's is dark on white, Kimi's white and blue on black,
    // Antigravity's in many colours on white or, for the IDE, on dark: each is told from its tile by brightness or colour.
    // Nil when the icon no longer looks like that, and a letter stands in.
    @MainActor private func cutOut(_ icon: NSImage) -> NSImage? {
        let side = 128
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let pixels = bitmap.bitmapData else { return nil }
        var left = side, right = -1, top = side, bottom = -1
        for y in 0..<side {
            for x in 0..<side {
                let at = pixels + y * side * 4 + x * 4
                let alpha = Double(at[3]) / 255
                // The middle of the tile only: its rim and shadow are bright or dark too. Kimi's tile is
                // sprayed with specks, so its letter and the dot above it are boxed in separately.
                let boxed = (34...86 ~= x && 34...89 ~= y) || (86...101 ~= x && 27...42 ~= y)
                // Antigravity's arch is wide and low.
                let wide = 18...110 ~= x && 24...104 ~= y
                let inside = (self == .kimi ? boxed : self == .agy ? wide : hypot(Double(x) - 63.5, Double(y) - 63.5) < 41) && alpha > 0.5
                let green = alpha > 0 ? Double(at[1]) / 255 / alpha : 0
                let amount: Double
                switch self {
                case .claude: amount = (green - 0.6) / 0.3
                case .codex: amount = (0.75 - green) / 0.35
                case .kimi: amount = (green - 0.25) / 0.25
                // Its colours differ widely in their three parts; a white or a dark grey tile does not.
                case .agy: amount = alpha > 0 ? (Double(max(at[0], at[1], at[2]) - min(at[0], at[1], at[2])) / 255 / alpha - 0.08) / 0.12 : 0
                }
                let value = inside ? UInt8(min(1, max(0, amount)) * 255) : 0
                at[0] = 0; at[1] = 0; at[2] = 0; at[3] = value
                if value > 127 { left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y) }
            }
        }
        guard right - left > 20, bottom - top > 20, let full = bitmap.cgImage,
              let cropped = full.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)) else { return nil }
        let image = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        image.isTemplate = true
        return image
    }
}

// MARK: - Reading the sources

// The tool being asked right now, so that quitting can end it.
final class RunningTool {
    private let lock = NSLock()
    private var running: pid_t = 0
    func mark(_ pid: pid_t) { lock.lock(); running = pid; lock.unlock() }
    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        // Only a process that is still our own child: the number of one that has ended may be another's by now.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        if running > 0, proc_pidinfo(running, PROC_PIDTBSDINFO, 0, &info, size) == size, pid_t(info.pbi_ppid) == getpid() { kill(running, SIGKILL) }
        running = 0
    }
}

// An app started at login gets a bare PATH; a script version of a tool needs to find its interpreter.
private func toolEnvironment(_ tool: String) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = "\(URL(fileURLWithPath: tool).deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    return environment
}

enum ClaudeUsage {
    // A Mac may hold more than one copy, and the first one found may be an old one.
    static var tools: [String] {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static var tool: String? { tools.first }

    static let running = RunningTool()
    // The copy that answered last time is asked first. Used only from the reading queue.
    private static var answered: String?

    // `/usage` is answered by the tool itself: no model is called. No hooks, servers or saved session.
    // Without figures from any copy, says why.
    static func read(from tools: [String] = tools) -> (usage: Usage?, problem: UsageProblem?) {
        var tooOld = false
        // Several copies that hang must not hold up the other services for minutes.
        let end = Date().addingTimeInterval(40)
        for tool in tools.filter({ $0 == answered }) + tools.filter({ $0 != answered }) where Date() < end {
            let answer = ask(tool, ["-p", "/usage", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""])
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
            if let usage = parse(answer) { answered = tool; return (usage, nil) }
            // What a version from before the command could be asked this way replies.
            if answer.hasPrefix("Unknown skill") || answer.hasPrefix("Unknown command") { tooOld = true }
        }
        answered = nil
        guard let first = tools.first else { return (nil, nil) }
        // `auth status` ends with 1 when signed out, and is a short question: no long wait for it.
        // Its answer also names the account: only the two facts in `problem(in:)` are looked at.
        let sign = problem(in: ask(first, ["auth", "status"], timeout: 10, anyStatus: true) ?? Data())
        return (nil, sign == .silent && tooOld ? .outdated : sign)
    }

    static func problem(in status: Data) -> UsageProblem {
        let facts = try? JSONSerialization.jsonObject(with: status) as? [String: Any]
        if facts?["loggedIn"] as? Bool == false { return .signedOut }
        if let method = facts?["authMethod"] as? String, method != "claude.ai" { return .noPlan }
        return .silent
    }

    // Figures are taken only from an answer that ended well.
    private static func ask(_ tool: String, _ arguments: [String], timeout: TimeInterval = 30, anyStatus: Bool = false) -> Data? {
        // Gives up on time even if a child of the tool keeps the pipe open.
        let answer = runCommand(tool, arguments, timeout: timeout, environment: toolEnvironment(tool),
                                directory: FileManager.default.temporaryDirectory, anyStatus: anyStatus, started: running.mark)
        running.mark(0)
        return answer.data
    }

    // "Current session: 29% used · resets Dec 7 at 5:59pm (Europe/Riga)"
    static func parse(_ text: String, now: Date = Date()) -> Usage? {
        var usage = Usage()
        for line in text.split(separator: "\n").map(String.init) {
            let isSession = line.hasPrefix("Current session:"), isWeek = line.hasPrefix("Current week (all models):")
            guard isSession || isWeek,
                  let match = line.firstMatch(of: #/([0-9]+(?:\.[0-9]+)?)% used(?:.*?resets (.+?)(?: \(([^)]+)\))?$)?/#),
                  let used = Double(match.1) else { continue }
            let zone = match.3.flatMap { TimeZone(identifier: String($0)) } ?? .current
            let limit = Limit(used: min(100, used), resets: match.2.flatMap { date(String($0), zone: zone, now: now) })
            if isSession { usage.session = limit } else { usage.long = limit }
        }
        return usage.session == nil && usage.long == nil ? nil : usage
    }

    // The reset time is written without a year, and without a date or minutes when those go without saying.
    static func date(_ text: String, zone: TimeZone, now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        let cleaned = text.replacingOccurrences(of: " at ", with: " ").replacingOccurrences(of: ",", with: "")
        let year = calendar.component(.year, from: now)
        for time in ["h:mma", "ha"] {
            // With a date: of the three possible years the one nearest to now, so New Year is crossed either way.
            formatter.dateFormat = "yyyy MMM d \(time)"
            let dated = [year - 1, year, year + 1].compactMap { formatter.date(from: "\($0) \(cleaned)") }
            if let nearest = dated.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }) { return nearest }
            // A time alone: yesterday's if it has only just passed, otherwise the next one to come.
            formatter.dateFormat = "yyyy-MM-dd \(time)"
            let timed = [-1, 0, 1].compactMap { offset -> Date? in
                guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { return nil }
                let parts = calendar.dateComponents([.year, .month, .day], from: day)
                return formatter.date(from: String(format: "%04d-%02d-%02d ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0) + cleaned)
            }
            if let next = timed.first(where: { $0 > now.addingTimeInterval(-3600) }) { return next }
        }
        return nil
    }
}

enum CodexUsage {
    static var sessions: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions") }

    static var tool: String? {
        ["\(NSHomeDirectory())/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "/Applications/Codex.app/Contents/Resources/codex",
         "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static let running = RunningTool()
    // Ended after this long, should SergeoStat be gone before it could stop it.
    static let life = 30

    // The account's limits as they are now, asked of Codex's own server, started for this one question: no model
    // is called. What the records on this Mac say is as old as the last use of Codex here, and knows nothing of
    // use elsewhere.
    static func ask() -> Usage? {
        guard let tool else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = ["-e", "alarm shift; exec { $ARGV[0] } @ARGV", String(life), tool, "app-server"]
        task.environment = toolEnvironment(tool)
        task.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        // A tool that ends at once must not take SergeoStat with it when written to.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal() }
        guard (try? task.run()) != nil else { return nil }
        running.mark(task.processIdentifier)
        defer {
            try? input.fileHandleForWriting.close()
            task.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(task.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 1)
            }
            running.mark(0)
            try? output.fileHandleForReading.close()
        }
        func send(_ line: String) -> Bool { (try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))) != nil }
        guard send(#"{"method":"initialize","id":0,"params":{"clientInfo":{"name":"sergeostat","title":"SergeoStat","version":"1"}}}"#) else { return nil }
        let deadline = Date().addingTimeInterval(20)
        var text = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let descriptor = output.fileHandleForReading.fileDescriptor
        while Date() < deadline, text.count < 1_048_576 {
            var request = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, 200)
            if ready < 0 && errno != EINTR { return nil }
            if ready <= 0 { continue }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            text.append(buffer, count: count)
            while let end = text.firstIndex(of: 0x0A) {
                let line = Data(text[text.startIndex..<end])
                text = Data(text[text.index(after: end)...])
                guard let id = (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["id"] as? Int else { continue }
                if id == 1 { return answer(line) }
                if id == 0, !(send(#"{"method":"initialized"}"#) && send(#"{"method":"account/rateLimits/read","id":1}"#)) { return nil }
            }
        }
        return nil
    }

    // Of the several limits an account may have, the one named for Codex.
    static func answer(_ line: Data) -> Usage? {
        guard let result = (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["result"] as? [String: Any],
              let limits = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any] ?? result["rateLimits"] as? [String: Any],
              (limits["limitId"] as? String ?? "codex") == "codex" else { return nil }
        func limit(_ key: String) -> Limit? {
            guard let window = limits[key] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Limit(used: min(100, max(0, used)), resets: resets)
        }
        let usage = Usage(session: limit("primary"), long: limit("secondary"))
        return usage.session == nil && usage.long == nil ? nil : usage
    }

    // Of the last answer and the latest record, the newer: Codex used here since the question knows better.
    static func newer(_ asked: (at: Date, usage: Usage)?, _ record: (at: Date, usage: Usage)?) -> Usage? {
        guard let asked else { return record?.usage }
        return record.map { $0.at > asked.at } == true ? record?.usage : asked.usage
    }

    // The latest record among the most recently written sessions.
    static func read(from root: URL = sessions) -> (at: Date, usage: Usage)? {
        let files = FileManager.default
        func newest(_ folder: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        // Sessions are filed by year/month/day; a session still in use may sit a few days back.
        var found: [URL] = [], days = 0
        search: for year in newest(root) {
            for month in newest(year) {
                for day in newest(month) {
                    found += newest(day).filter { $0.pathExtension == "jsonl" || ($0.pathExtension == "zst" && $0.deletingPathExtension().pathExtension == "jsonl") }
                    days += 1
                    if days >= 10 { break search }
                }
            }
        }
        func written(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        var best: (time: String, usage: Usage)?
        let picked = found.map({ ($0, written($0)) }).sorted(by: { $0.1 > $1.1 }).prefix(8).map(\.0)
        // Nothing is remembered about files that are no longer looked at.
        let paths = Set(picked.map(\.path))
        unpacked = unpacked.filter { paths.contains($0.key) }
        for file in picked {
            if let record = latest(in: file), best.map({ record.time > $0.time }) != false { best = record }
        }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return best.map { (precise.date(from: $0.time) ?? ISO8601DateFormatter().date(from: $0.time) ?? .distantPast, $0.usage) }
    }

    // zstd's own tool, if this Mac has one: not bundled with SergeoStat, so a compressed session is read
    // only when it is there, and skipped like a missing file otherwise.
    static var zstdTool: String? {
        ["/opt/homebrew/bin/unzstd", "/usr/local/bin/unzstd", "/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd", "/usr/bin/zstd"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // What a compressed session said, so that it is unpacked once and not every minute. Codex compresses
    // sessions it no longer writes to. Used only from the reading queue.
    private static var unpacked: [String: (stamp: String, record: (time: String, usage: Usage)?)] = [:]

    // A compressed session has no offset to seek to: all of it is unpacked, and only the tail is kept.
    private static func compressed(_ file: URL, tail: Int) -> (time: String, usage: Usage)? {
        guard let tool = zstdTool else { return nil }
        let facts = try? FileManager.default.attributesOfItem(atPath: file.path)
        let stamp = "\(facts?[.size] ?? 0) \((facts?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        if let known = unpacked[file.path], known.stamp == stamp { return known.record }
        // "unzstd" and "zstd" both take these. A file that is damaged or too slow to unpack says nothing,
        // and is not tried again until it changes.
        let record = runCommand(tool, ["-d", "-c", "-q", "--", file.path], timeout: 10, keep: tail).data.flatMap { last(in: $0) }
        unpacked[file.path] = (stamp, record)
        return record
    }

    private static func last(in data: Data) -> (time: String, usage: Usage)? {
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            if let record = parse(Data(line.utf8)) { return record }
        }
        return nil
    }

    // The records are near the end; sessions grow to tens of megabytes.
    static func latest(in file: URL, tail: Int = 1_048_576) -> (time: String, usage: Usage)? {
        if file.pathExtension == "zst" { return compressed(file, tail: tail) }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(tail) ? size - UInt64(tail) : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return last(in: data)
    }

    static func parse(_ line: Data) -> (time: String, usage: Usage)? {
        guard let root = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let time = root["timestamp"] as? String,
              let limits = (root["payload"] as? [String: Any])?["rate_limits"] as? [String: Any],
              (limits["limit_id"] as? String ?? "codex") == "codex" else { return nil }
        func limit(_ key: String) -> Limit? {
            guard let window = limits[key] as? [String: Any], let used = (window["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Limit(used: min(100, max(0, used)), resets: resets)
        }
        let usage = Usage(session: limit("primary"), long: limit("secondary"))
        return usage.session == nil && usage.long == nil ? nil : (time, usage)
    }
}

// Kimi's tool gives its limits only through its own local server: it is started on this Mac alone,
// asked once and stopped. The key of that server is new talk between the two and is kept nowhere.
enum KimiUsage {
    static var tool: String? {
        ["\(NSHomeDirectory())/.kimi-code/bin/kimi", "/opt/homebrew/bin/kimi", "/usr/local/bin/kimi"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static let running = RunningTool()
    // The server ends itself after this long, should SergeoStat be gone before it could stop it.
    static let life = 30

    static func read() -> Usage? {
        guard let tool else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // The alarm stays set when perl turns into the tool. Port 0: any free one.
        task.arguments = ["-e", "alarm shift; exec { $ARGV[0] } @ARGV", String(life), tool, "web", "--no-open", "--port", "0"]
        task.environment = toolEnvironment(tool)
        task.currentDirectoryURL = FileManager.default.temporaryDirectory
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        task.standardOutput = pipe
        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal() }
        guard (try? task.run()) != nil else { return nil }
        running.mark(task.processIdentifier)
        defer {
            task.terminate()
            if exited.wait(timeout: .now() + 2) == .timedOut {
                kill(task.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 1)
            }
            running.mark(0)
            try? pipe.fileHandleForReading.close()
        }
        guard let server = address(from: pipe.fileHandleForReading.fileDescriptor, timeout: 15) else { return nil }
        return ask(port: server.port, token: server.token).flatMap { parse($0) }
    }

    // Waits for the line with the address and the key.
    private static func address(from descriptor: Int32, timeout: TimeInterval) -> (port: Int, token: String)? {
        let deadline = Date().addingTimeInterval(timeout)
        var text = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline, text.count < 65_536 {
            var request = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, 200)
            if ready < 0 && errno != EINTR { return nil }
            if ready <= 0 { continue }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            text.append(buffer, count: count)
            if let found = address(in: String(decoding: text, as: UTF8.self)) { return found }
        }
        return nil
    }

    // "Local:    http://127.0.0.1:58699/#token=…"; the space after it shows the key has arrived whole.
    static func address(in text: String) -> (port: Int, token: String)? {
        let plain = text.replacing(#/\x1b\[[0-9;?]*[A-Za-z]/#, with: "")
        guard let match = plain.firstMatch(of: ##/http://127\.0\.0\.1:([0-9]+)/#token=([A-Za-z0-9._~+=-]+)\s/##), let port = Int(match.1) else { return nil }
        return (port, String(match.2))
    }

    private static func ask(port: Int, token: String) -> Data? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/v1/oauth/usage") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let setup = URLSessionConfiguration.ephemeral
        // Never by way of a proxy: this stays on the Mac.
        setup.connectionProxyDictionary = [:]
        let session = URLSession(configuration: setup)
        defer { session.invalidateAndCancel() }
        let done = DispatchSemaphore(value: 0)
        var answer: Data?
        session.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { answer = data }
            done.signal()
        }.resume()
        return done.wait(timeout: .now() + 12) == .success ? answer : nil
    }

    static func parse(_ data: Data, now: Date = Date()) -> Usage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quota = (root["data"] as? [String: Any])?["quota"] as? [String: Any],
              let windows = quota["usages"] as? [String: Any] else { return nil }
        let plain = ISO8601DateFormatter(), precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func limit(_ key: String) -> Limit? {
            guard let window = windows[key] as? [String: Any], let ratio = (window["usedRatio"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (window["resetAt"] as? String).flatMap { plain.date(from: $0) ?? precise.date(from: $0) }
            // A window already over must not win the choice between the week and the month.
            return Limit(used: min(100, max(0, ratio * 100)), resets: resets).now(now)
        }
        let week = limit("limit7d"), month = limit("monthTotal") ?? limit("monthCode")
        // Of a week and a month, the one closer to running out.
        let monthly = month.map { month in week.map { month.used > $0.used } ?? true } ?? false
        let usage = Usage(session: limit("limit5h"), long: monthly ? month : week, monthly: monthly)
        return usage.session == nil && usage.long == nil ? nil : usage
    }
}

// Antigravity's command line tool answers `usage` itself: no model is called. Only its Gemini models are shown;
// the Claude and GPT ones it also offers are counted apart and are not the subscriptions of the other cards.
enum AgyUsage {
    static var tool: String? {
        ["\(NSHomeDirectory())/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static let running = RunningTool()

    // When agy last wrote to its log. Signing in is done in agy itself, which writes one; the question asked here
    // writes none.
    static var lastUsed: Date? {
        let log = URL(fileURLWithPath: "\(NSHomeDirectory())/.gemini/antigravity-cli/cli.log").resolvingSymlinksInPath()
        return (try? FileManager.default.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date
    }

    // Every ten minutes. Without figures, also at the next minute tick after agy has been used: most likely someone signed in.
    static func isDue(last: Date?, hasFigures: Bool, used: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        let age = now.timeIntervalSince(last)
        return age >= 590 || (!hasFigures && used.map { $0 > last } == true)
    }

    static func read() -> Usage? {
        guard let tool else { return nil }
        // Without a log file: otherwise every question would leave one behind.
        let answer = runCommand(tool, ["--log-file", "/dev/null", "usage", "--json"], timeout: 30, environment: toolEnvironment(tool),
                                directory: FileManager.default.temporaryDirectory, started: running.mark)
        running.mark(0)
        return answer.data.flatMap { parse($0) }
    }

    static func parse(_ data: Data) -> Usage? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let facts = (root["command"] as? [String: Any])?["data"] as? [String: Any],
              let groups = facts["groups"] as? [[String: Any]] else { return nil }
        let buckets = groups.flatMap { $0["buckets"] as? [[String: Any]] ?? [] }
        let plain = ISO8601DateFormatter(), precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // A bucket without a remaining part says nothing: not the same as used up.
        func limit(_ id: String) -> Limit? {
            guard let bucket = buckets.first(where: { $0["bucket_id"] as? String == id || $0["id"] as? String == id }),
                  let left = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (bucket["reset_time"] as? String).flatMap { plain.date(from: $0) ?? precise.date(from: $0) }
            return Limit(used: min(100, max(0, (1 - left) * 100)), resets: resets)
        }
        let usage = Usage(session: limit("gemini-5h"), long: limit("gemini-weekly"))
        return usage.session == nil && usage.long == nil ? nil : usage
    }
}

// MARK: - Keeping them current

// Reads only while the extra is on: Codex's records every minute and Codex itself every five, Claude's tool every
// five, as it starts a program,
// Kimi's every ten, as its server takes about 400 MB for the two seconds it runs, and Agy's every ten as well
// (about 200 MB for two seconds).
@MainActor final class AILimits: ObservableObject {
    static let shared = AILimits()
    @Published private(set) var usage: [AIService: Usage] = [:]
    @Published private(set) var problem: [AIService: UsageProblem] = [:]
    var onChange: (() -> Void)?
    // Called when the 5 hour window or the longer one of a service passes 90, 95, 99 or 100 percent used: which
    // service, whether it is the 5 hour window (0) or the longer one (1), the limit, and the line it passed.
    var onAlarm: ((AIService, Int, Limit, Double) -> Void)?
    static let lines: [Double] = [90, 95, 99, 100]
    private static let alarmsKey = "aiAlarmsOff"
    static var alarmsOff: Bool {
        get { UserDefaults.standard.bool(forKey: alarmsKey) }
        set { UserDefaults.standard.set(newValue, forKey: alarmsKey) }
    }
    // The highest line a limit is at; 0 below the first.
    static func line(_ used: Double) -> Double { used >= 99.5 ? 100 : (lines.last { used >= $0 } ?? 0) }
    // The line each window was last told about, until it is clearly below it again.
    private var told: [String: Double] = [:]
    private var timer: Timer?
    private var lastClaude: Date?
    private var lastCodex: Date?
    // What Codex last said when asked, and when.
    private var codexAsked: (at: Date, usage: Usage)?
    private var lastKimi: Date?
    private var lastAgy: Date?
    private var reading = false
    // A service was ticked while a reading was under way: it is asked as soon as that one is in.
    private var again = false
    // Counts the times the extra was turned off, so that a reading begun before is not taken afterwards.
    private var turn = 0
    private let queue = DispatchQueue(label: "io.github.sergeokuznec.sergeostat.ailimits", qos: .utility)

    // Called at launch and whenever the setting changes.
    func apply() {
        guard Extra.aiLimits.isOn else {
            timer?.invalidate()
            timer = nil
            lastClaude = nil
            lastCodex = nil
            codexAsked = nil
            lastKimi = nil
            lastAgy = nil
            turn += 1
            problem = [:]
            told = [:]
            if !usage.isEmpty { usage = [:]; onChange?() }
            return
        }
        guard timer == nil else { return }
        let next = Timer(timeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        next.tolerance = 5
        RunLoop.main.add(next, forMode: .common)
        timer = next
        refresh()
    }

    // A service ticked or unticked: what is hidden goes at once, what came back is asked at once.
    func choose(_ service: AIService, shown: Bool) {
        service.isShown = shown
        if !shown {
            for index in 0...1 { told["\(service.rawValue)-\(index)"] = nil }
            usage[service] = nil
            problem[service] = nil
            if service == .codex { codexAsked = nil }
        } else {
            switch service {
            case .claude: lastClaude = nil
            case .codex: lastCodex = nil
            case .kimi: lastKimi = nil
            case .agy: lastAgy = nil
            }
            if reading { again = true } else { refresh() }
        }
        onChange?()
    }

    func refresh() {
        guard Extra.aiLimits.isOn, !reading, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        reading = true
        again = false
        let begun = turn
        let readRecords = AIService.codex.isShown
        let askClaude = AIService.claude.isShown && lastClaude.map { Date().timeIntervalSince($0) >= 290 } != false
        if askClaude { lastClaude = Date() }
        let askCodex = AIService.codex.isShown && lastCodex.map { Date().timeIntervalSince($0) >= 290 } != false
        if askCodex { lastCodex = Date() }
        let askKimi = AIService.kimi.isShown && lastKimi.map { Date().timeIntervalSince($0) >= 590 } != false
        if askKimi { lastKimi = Date() }
        let askAgy = AIService.agy.isShown && AgyUsage.isDue(last: lastAgy, hasFigures: usage[.agy] != nil, used: AgyUsage.lastUsed)
        if askAgy { lastAgy = Date() }
        queue.async { [weak self] in
            // The questions take a while: one unticked in the meantime is not asked any more.
            let record = readRecords && AIService.codex.isShown ? CodexUsage.read() : nil
            let asked = askCodex && AIService.codex.isShown ? CodexUsage.ask().map { (at: Date(), usage: $0) } : nil
            let (claude, claudeProblem) = askClaude && AIService.claude.isShown ? ClaudeUsage.read() : (nil, nil)
            let kimi = askKimi && AIService.kimi.isShown ? KimiUsage.read() : nil
            let agy = askAgy && AIService.agy.isShown ? AgyUsage.read() : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.turn == begun {
                        // One failed question must not bring back older figures: the last answer stands for half an
                        // hour, unless the records have something newer.
                        if let asked, AIService.codex.isShown { self.codexAsked = asked }
                        else if self.codexAsked.map({ Date().timeIntervalSince($0.at) > 1800 }) == true { self.codexAsked = nil }
                        self.take(claude: claude, claudeProblem: claudeProblem, askedClaude: askClaude, kimi: kimi, askedKimi: askKimi, agy: agy, askedAgy: askAgy, codex: CodexUsage.newer(self.codexAsked, record))
                        if self.again { self.refresh() }
                    }
                    // Turned off and on meanwhile: what was read is stale, so ask afresh.
                    else { self.reading = false; self.lastClaude = nil; self.lastCodex = nil; self.lastKimi = nil; self.lastAgy = nil; self.refresh() }
                }
            }
        }
    }

    private func take(claude: Usage?, claudeProblem: UsageProblem?, askedClaude: Bool, kimi: Usage?, askedKimi: Bool, agy: Usage?, askedAgy: Bool, codex: Usage?) {
        reading = false
        guard Extra.aiLimits.isOn else { return }
        if askedClaude && problem[.claude] != claudeProblem { problem[.claude] = claudeProblem }
        var next = usage
        // A failed question leaves a dash, not figures that may be long out of date.
        if askedClaude { next[.claude] = claude }
        if askedKimi { next[.kimi] = kimi }
        if askedAgy {
            next[.agy] = agy
            let trouble: UsageProblem? = agy == nil && AgyUsage.tool != nil ? .agySilent : nil
            if problem[.agy] != trouble { problem[.agy] = trouble }
        }
        next[.codex] = codex
        // Also one unticked while it was being asked.
        for service in AIService.allCases where !service.isShown { next[service] = nil; problem[service] = nil }
        next = next.mapValues { Usage(session: $0.session?.now(), long: $0.long?.now(), monthly: $0.monthly) }
        for (service, now) in next {
            for (index, limit) in [now.session, now.long].enumerated() {
                guard let limit else { continue }
                let key = "\(service.rawValue)-\(index)"
                let line = Self.line(limit.used)
                let before = index == 0 ? usage[service]?.session : usage[service]?.long
                // What was already so at the first reading is not news.
                guard before != nil, let last = told[key] else { told[key] = line; continue }
                if line > last {
                    told[key] = line
                    if !Self.alarmsOff { onAlarm?(service, index, limit, line) }
                } else if line < last && limit.used < last - 3 {
                    told[key] = line
                }
            }
        }
        guard next != usage else { return }
        usage = next
        onChange?()
    }
}

// MARK: - Views

// The colours of the rings: what is left (and what comes back) and the last tenth. The grey that eats it stays.
enum RingColors: String, CaseIterable {
    case green, mint, blue, white
    static let key = "ringColors"
    static var current: RingColors {
        get { UserDefaults.standard.string(forKey: key).flatMap(RingColors.init) ?? .green }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { rawValue.capitalized }
    // White turns to dark on a light bar, as the text does. Solid colours: the arrowhead overlaps its stripe.
    func left(_ scheme: ColorScheme) -> Color {
        switch self {
        case .green: return Color(.sRGB, red: 0.2, green: 0.78, blue: 0.35)
        case .mint: return Color(.sRGB, red: 0.43, green: 0.86, blue: 0.75)
        case .blue: return Color(.sRGB, red: 0.25, green: 0.61, blue: 1)
        case .white: return Color(white: scheme == .dark ? 0.9 : 0.22)
        }
    }
    var low: Color {
        switch self {
        case .mint: return Color(.sRGB, red: 1, green: 0.63, blue: 0.48)
        case .white: return Color(.sRGB, red: 1, green: 0.72, blue: 0.3)
        case .green, .blue: return Color(.sRGB, red: 1, green: 0.69, blue: 0.13)
        }
    }
    // For the menu, where "primary" has no surface to stand on.
    var swatch: NSColor { NSColor(left(.dark)) }
}

// The logo inside a ring of what is left of the 5 hour limit: a full circle, green by default, when nothing is used. A grey
// stripe runs with the clock and eats it; over the last tenth the rest turns to the warning colour. Used up, the
// logo fades and the ring's colour comes back against the clock, the circle closing when the limit returns. An arrowhead on the end of the
// moving stripe shows which way it goes.
struct UsageRing: View {
    let service: AIService
    let used: Double?
    var size: CGFloat = 28
    // Of a used up limit: how long until it is back.
    var back: Comeback? = nil

    // Read here, so that a ring redraws as soon as another choice is made in the menu.
    @AppStorage(RingColors.key) private var colors: RingColors = .green
    @Environment(\.colorScheme) private var scheme
    private static let grey = Color(.sRGB, red: 0.49, green: 0.49, blue: 0.53)

    private var spent: Bool { (used?.rounded() ?? 0) >= 100 }
    private var line: CGFloat { max(1.5, size * 0.095) }
    private var head: CGFloat { line * 2.3 }
    // The ring stands in from the edge by half the arrowhead, which is wider than the stripe.
    private var radius: CGFloat { (size - head) / 2 }

    var body: some View {
        ZStack {
            if let used, !spent {
                // What is left, drawn only where the grey has not been: under it the colour would show as a rim.
                // The grey never quite closes: what is left stays in sight until it is all gone.
                let part = used >= 1 ? min(used / 100, 0.93) : 0
                Circle().trim(from: CGFloat(bodyEnd(part)), to: 1).stroke(used >= 90 ? colors.low : colors.left(scheme), style: StrokeStyle(lineWidth: line, lineCap: .butt))
                    .rotationEffect(.degrees(-90)).padding(head / 2)
                if part > 0 { stripe(part, Self.grey, way: 1) }
            } else {
                circle(used == nil ? Color.primary.opacity(0.15) : Self.grey.opacity(0.4))
            }
            if spent {
                if let back {
                    TimelineView(.periodic(from: .now, by: 30)) { time in
                        stripe(back.passed(time.date), colors.left(scheme), way: -1)
                    }
                }
            }
            logo.frame(width: size * 0.5, height: size * 0.5).opacity(used == nil || spent ? 0.35 : 0.9)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(back.map { "\(service.title) limit used up, back in \($0.left())" }
            ?? "\(service.title) 5 hour limit \(used.map { "\(Int($0.rounded()))% used" } ?? "unknown")")
    }
    private func circle(_ colour: Color) -> some View { Circle().stroke(colour, lineWidth: line).padding(head / 2) }
    // Where the stripe itself stops, short of `part` by what the arrowhead takes.
    private func bodyEnd(_ part: Double) -> Double { max(0, part - Double(head * 0.6 / radius) / (2 * .pi)) }
    // `part` of the circle from twelve o'clock, with the clock (`way` 1) or against it (-1); the tip of the
    // arrowhead stands exactly at its end.
    private func stripe(_ part: Double, _ colour: Color, way: CGFloat) -> some View {
        let turn = 2 * Double.pi
        let angle = part * turn - Double(head * 0.9 * 0.75 / radius)
        return ZStack {
            Circle().trim(from: 0, to: CGFloat(bodyEnd(part))).stroke(colour, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                .rotationEffect(.degrees(-90)).scaleEffect(x: way, y: 1).padding(head / 2)
            Path { path in
                let end = CGPoint(x: size / 2 + way * radius * CGFloat(sin(angle)), y: size / 2 - radius * CGFloat(cos(angle)))
                let ahead = CGVector(dx: way * CGFloat(cos(angle)), dy: CGFloat(sin(angle)))
                let long = head * 0.9
                func point(_ along: CGFloat, _ aside: CGFloat) -> CGPoint {
                    CGPoint(x: end.x + ahead.dx * along - ahead.dy * aside, y: end.y + ahead.dy * along + ahead.dx * aside)
                }
                path.move(to: point(long * 0.75, 0))
                path.addLine(to: point(-long * 0.25, head / 2))
                path.addLine(to: point(-long * 0.25, -head / 2))
                path.closeSubpath()
            }
            .fill(colour)
        }
    }
    @ViewBuilder private var logo: some View {
        if let mark = service.mark {
            Image(nsImage: mark).renderingMode(.template).resizable().interpolation(.high).scaledToFit()
        } else {
            Text(String(service.title.prefix(1))).font(.system(size: size * 0.4, weight: .semibold))
        }
    }
}

// One service in the panel: the ring with the 5 hour percentage and reset beside it, the week or month as a short bar below with its reset.
struct UsageCard: View {
    let service: AIService
    let usage: Usage?
    let ink: Color
    var width: CGFloat = 106
    var problem: UsageProblem? = nil

    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    private func day(_ date: Date?) -> String { date.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? "" }

    var body: some View {
        let session = usage?.session, long = usage?.long
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                UsageRing(service: service, used: usage?.isSpent == true ? 100 : session?.used, back: usage?.comeback())
                // How much of the 5 hours is used (100% = nothing left), and under it when it comes back.
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.map { "\(Int($0.used.rounded()))%" } ?? "—").font(.system(size: 11, weight: .semibold))
                    if let resets = session?.resets { Text(clock(resets)).font(.system(size: 10)) }
                }
                .monospacedDigit().foregroundStyle(ink)
            }
            .help(usage == nil ? problem?.detail ?? "\(service.title): \(service.signInHint)" : "\(service.title), 5 hour limit" + (session.map { ": \(Int($0.used.rounded()))% used" } ?? ""))
            HStack(spacing: 6) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.15))
                    Capsule().fill(Color.primary.opacity(0.85)).frame(width: 62 * CGFloat((long?.used ?? 0) / 100))
                }
                .frame(width: 62, height: 5)
                Text(long.map { "\(Int($0.used.rounded()))%" } ?? "—").font(.system(size: 10)).monospacedDigit().foregroundStyle(ink)
            }
            .help("\(service.title), \(usage?.monthly == true ? "monthly" : "weekly") limit")
            // Without figures the last line says why, in sight rather than only under the pointer.
            // While a limit is used up, the time left to wait takes the place of the week's date.
            TimelineView(.periodic(from: .now, by: 30)) { time in
                if let back = usage?.comeback(now: time.date) {
                    Text("back in \(back.left(time.date))").font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(ink)
                        .help("Back \(day(back.resets))")
                } else {
                    Text(usage == nil ? problem?.short ?? "" : day(long?.resets)).font(.system(size: 9)).foregroundStyle(muted)
                        .help(usage == nil ? problem?.detail ?? "" : "")
                }
            }
            .frame(height: 11)
        }
        .frame(width: width)
    }
}

// The services side by side; three need to stand closer to fit a column, and four go two by two.
struct UsageRow: View {
    @ObservedObject private var limits = AILimits.shared
    let ink: Color
    var services = AIService.allCases.filter { $0.isAvailable && $0.isShown }
    private var rows: [[AIService]] {
        guard services.count > 3 else { return [services] }
        return stride(from: 0, to: services.count, by: 2).map { Array(services[$0..<min($0 + 2, services.count)]) }
    }
    var body: some View {
        let crowded = services.count == 3
        VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: crowded ? 12 : 28) {
                    ForEach(row) { UsageCard(service: $0, usage: limits.usage[$0], ink: ink, width: crowded ? 100 : 106, problem: limits.problem[$0]) }
                    if services.isEmpty { Text(AIService.allCases.contains(where: \.isAvailable) ? "All switched off in the menu" : "No Claude Code, Codex, Kimi Code or agy on this Mac").font(.system(size: 10)).foregroundStyle(muted) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

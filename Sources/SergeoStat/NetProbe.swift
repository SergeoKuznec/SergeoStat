import SwiftUI
import AppKit

// Ping and traceroute on request, run by macOS's own tools. They need no password. The answer is read line by line
// as it comes, so that the bubble shows each hop as soon as it is known. Only one check runs at a time.
@MainActor final class NetProbe: ObservableObject {
    static let shared = NetProbe()

    struct Row: Identifiable, Equatable {
        let id: Int
        let left: String
        let middle: String
        let right: String
        // A line without an answer, or an error: shown fainter.
        let dim: Bool
    }

    enum Kind { case ping, trace }

    @Published var target = ""
    @Published private(set) var rows: [Row] = []
    @Published private(set) var heading = ""
    @Published private(set) var summary: String?
    @Published private(set) var running = false
    // Asked to open from the panel; the screen widget answers it.
    var onOpen: (() -> Void)?

    private var process: Process?
    private var token = 0
    private var counter = 0
    private var buffer = ""
    private var kind = Kind.trace
    private var hops = 0
    private static let longest: TimeInterval = 60

    // Letters, digits and the few marks a host name or an address has; never a leading dash, which a tool would
    // take for an option.
    nonisolated static func valid(_ text: String) -> Bool {
        guard (1...253).contains(text.count), text.first != "-" else { return false }
        return text.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)))) || ".-:_".unicodeScalars.contains($0) }
    }

    func start(_ kind: Kind) {
        let host = target.trimmingCharacters(in: .whitespaces)
        stop()
        rows = []
        summary = nil
        hops = 0
        guard Self.valid(host) else {
            heading = host.isEmpty ? "Type an address or a name" : "That is not an address or a name"
            return
        }
        self.kind = kind
        let six = host.contains(":")
        let path: String, arguments: [String]
        switch kind {
        case .ping: path = six ? "/sbin/ping6" : "/sbin/ping"; arguments = ["-c", "6", "-n"] + (six ? [] : ["-W", "2000"]) + [host]
        case .trace: path = six ? "/usr/sbin/traceroute6" : "/usr/sbin/traceroute"; arguments = ["-n", "-w", "2", "-q", "1", "-m", "30", host]
        }
        guard FileManager.default.isExecutableFile(atPath: path) else { heading = "This Mac has no \(kind == .ping ? "ping" : "traceroute")"; return }
        heading = (kind == .ping ? "ping " : "trace ") + host
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = out
        process.standardError = out
        token += 1
        let mine = token
        buffer = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(text, token: mine) } }
        }
        process.terminationHandler = { [weak self] _ in
            // Let the last of the output arrive first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { self?.finish(token: mine) } }
        }
        do { try process.run() } catch { heading = "Could not start"; return }
        self.process = process
        running = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longest) { [weak self] in
            MainActor.assumeIsolated { if self?.token == mine, self?.running == true { self?.stop() } }
        }
    }

    // Stops a check that runs; what has come in stays on show.
    func stop() {
        token += 1
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process = nil
        running = false
    }

    private func take(_ text: String, token mine: Int) {
        guard mine == token else { return }
        buffer += text
        var lines = buffer.components(separatedBy: "\n")
        buffer = lines.removeLast()
        for line in lines { read(line) }
    }

    private func finish(token mine: Int) {
        guard mine == token else { return }
        if !buffer.isEmpty { read(buffer); buffer = "" }
        process = nil
        running = false
        if kind == .trace, summary == nil, hops > 0 { summary = "Done · \(hops) hops" }
    }

    private func add(_ left: String, _ middle: String, _ right: String, dim: Bool = false) {
        counter += 1
        rows.append(Row(id: counter, left: left, middle: middle, right: right, dim: dim))
    }

    // One line of the tool's answer. Anything not understood is shown as it is, fainter.
    private func read(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        let words = line.split(separator: " ").map(String.init)
        switch kind {
        case .trace:
            if line.hasPrefix("traceroute"), !line.hasPrefix("traceroute:") { return }
            if let hop = words.first.flatMap({ Int($0) }) {
                hops = max(hops, hop)
                let rest = Array(words.dropFirst())
                if rest.allSatisfy({ $0 == "*" }) { add("\(hop)", "no reply", "", dim: true); return }
                let address = rest.first { $0 != "*" } ?? ""
                if let at = rest.firstIndex(of: "ms"), at > 0, let ms = Double(rest[at - 1]) { add("\(hop)", address, time(ms)) } else { add("\(hop)", address, "") }
            } else { add("", line, "", dim: true) }
        case .ping:
            if line.hasPrefix("PING") { return }
            if line.contains("bytes from"), let time = line.range(of: "time=")?.upperBound {
                let ms = Double(line[time...].prefix { $0.isNumber || $0 == "." }) ?? 0
                let sequence = line.range(of: "icmp_seq=").map { String(line[$0.upperBound...].prefix { $0.isNumber }) } ?? ""
                add(sequence.isEmpty ? "" : "\((Int(sequence) ?? 0) + 1)", "reply", self.time(ms))
            } else if line.hasPrefix("Request timeout") {
                add("", "no reply", "", dim: true)
            } else if line.contains("packet loss") {
                let loss = line.components(separatedBy: ", ").first { $0.contains("loss") } ?? line
                summary = loss.replacingOccurrences(of: " packet loss", with: " lost")
            } else if line.hasPrefix("round-trip"), let numbers = line.components(separatedBy: " = ").last?.split(separator: " ").first?.split(separator: "/"), numbers.count >= 3 {
                let figures = "min \(Self.short(numbers[0])) · avg \(Self.short(numbers[1])) · max \(Self.short(numbers[2])) ms"
                summary = summary.map { $0 + " · " + figures } ?? figures
            } else if !line.hasPrefix("---") {
                add("", line, "", dim: true)
            }
        }
    }

    private func time(_ ms: Double) -> String { ms < 10 ? String(format: "%.1f ms", ms) : String(format: "%.0f ms", ms) }
    private static func short(_ value: Substring) -> String { Double(value).map { $0 < 10 ? String(format: "%.1f", $0) : String(format: "%.0f", $0) } ?? String(value) }
}

// How far each piece of a bubble is out, 0...1 (the last may go a little past one): the small circle, the bigger one,
// then the bubble itself.
@MainActor final class BubbleGrowth: ObservableObject {
    @Published var small: CGFloat = 0
    @Published var large: CGFloat = 0
    @Published var bubble: CGFloat = 0
    // The height of the bubble itself: it grows with the answer.
    @Published var height: CGFloat = ProbeView.bubbleHeight(rows: 0, limit: 1000)
    // The width of the bubble, for the timer's: full, or the small one beside the open panel.
    @Published var width: CGFloat = 300
    var all: (CGFloat, CGFloat, CGFloat) {
        get { (small, large, bubble) }
        set { small = newValue.0; large = newValue.1; bubble = newValue.2 }
    }
}

// The bubble with the tools: an address field, Ping and Trace, a cross, and the answer as it arrives.
struct ProbeView: View {
    static let bubbleWidth: CGFloat = 420
    static let width = DropView.bubbleLeft + bubbleWidth
    // The field, the heading and the foot take 122 points; each line of the answer 18. Never above `limit`.
    static func bubbleHeight(rows: Int, limit: CGFloat) -> CGFloat { min(limit, max(176, 122 + CGFloat(rows) * 18)) }
    static func windowHeight(bubble: CGFloat) -> CGFloat { DropView.lift + DropView.bubbleTop + bubble + 4 }
    @ObservedObject private var probe = NetProbe.shared
    @ObservedObject var growth: BubbleGrowth
    let barColor: BarColor
    let textColor: TextColor
    var opacity: Double
    let close: () -> Void
    @FocusState private var focused: Bool

    private var ink: Color { barColor.ink(textColor) }
    // Black on white, or white on black: the buttons take no colour of their own.
    private var buttonFill: Color { barColor.isLight ? .black : .white }
    private var buttonText: Color { barColor.isLight ? .white : .black }
    private var fill: Color { barColor.color(opacity: max(opacity, 0.92)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            circle(7, from: CGPoint(x: 4, y: -4), via: CGPoint(x: 16, y: -5), to: CGPoint(x: 14, y: 8), growth.small)
            circle(13, from: CGPoint(x: 8, y: -2), via: CGPoint(x: 30, y: -4), to: CGPoint(x: 27, y: 16), growth.large)
            let at = DropView.arc(CGPoint(x: 24, y: 8), CGPoint(x: 38, y: 8), CGPoint(x: DropView.bubbleLeft, y: DropView.bubbleTop), min(1, growth.bubble))
            bubble.scaleEffect(max(0.001, growth.bubble), anchor: .topLeading).opacity(min(1, Double(growth.bubble) * 3))
                .offset(x: at.x, y: at.y + DropView.lift)
        }
        .frame(width: Self.width, height: Self.windowHeight(bubble: growth.height), alignment: .topLeading)
        .environment(\.colorScheme, barColor.isLight ? .light : .dark)
    }

    private func circle(_ size: CGFloat, from: CGPoint, via: CGPoint, to: CGPoint, _ t: CGFloat) -> some View {
        let at = DropView.arc(from, via, to, t)
        return Circle().fill(fill).frame(width: size, height: size).scaleEffect(max(0.01, t))
            .offset(x: at.x - size / 2, y: at.y - size / 2 + DropView.lift)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(buttonText)
                .padding(.horizontal, 12).frame(height: 28).background(Capsule().fill(buttonFill)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("IP address or name", text: $probe.target)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink)
                    .tint(ink)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(Capsule().fill(ink.opacity(0.14)))
                    .focused($focused)
                    .onSubmit { probe.start(.trace) }
                    .autocorrectionDisabled()
                if probe.running {
                    pill("Stop") { probe.stop() }
                } else {
                    pill("Ping") { probe.start(.ping) }
                    pill("Trace") { probe.start(.trace) }
                }
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                        .frame(width: 26, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            Text(probe.heading.isEmpty ? "Ping or trace an address" : probe.heading)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(probe.rows) { row in
                            HStack(spacing: 0) {
                                Text(row.left).frame(width: 28, alignment: .leading)
                                Text(row.middle).frame(maxWidth: .infinity, alignment: .leading)
                                Text(row.right).frame(width: 70, alignment: .trailing)
                            }
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(ink.opacity(row.dim ? 0.5 : 1))
                            .id(row.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .onChange(of: probe.rows.last?.id) { _, id in if let id { reader.scrollTo(id, anchor: .bottom) } }
            }
            HStack {
                Text(probe.running ? "Working…" : (probe.summary ?? ""))
                    .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(ink.opacity(0.8)).lineLimit(1)
                Spacer()
            }
            .frame(height: 14)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 14)
        .frame(width: Self.bubbleWidth, height: growth.height)
        .animation(.easeOut(duration: 0.25), value: growth.height)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(fill))
        .onAppear { focused = true }
    }
}

// The thin row at the foot of the panel that opens the bubble, in the style of the speed check's button.
struct ProbeRow: View {
    let ink: Color
    var body: some View {
        Button { NetProbe.shared.onOpen?() } label: {
            HStack {
                Text("Ping / trace").font(.system(size: 9)).foregroundStyle(muted)
                Spacer()
                HStack(spacing: 5) {
                    Text("IP or name").font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.right.2").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(chartBlue)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Opens a small window that checks the way to an address.")
    }
}

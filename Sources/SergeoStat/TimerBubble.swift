import SwiftUI
import AppKit

// Where the running timer is shown: in the bar, next to the readings, or in a small bubble that hangs from the
// left end of the bar.
enum TimerDisplay: String, CaseIterable {
    case bar, bubble
    private static let key = "timerDisplay"
    static var current: TimerDisplay {
        get { UserDefaults.standard.string(forKey: key).flatMap(TimerDisplay.init) ?? .bar }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    var title: String { self == .bar ? "Show in bar" : "Show in bubble" }
}

// What the timer bubble is asked and what it was told: the minutes chosen, or typed.
@MainActor final class TimerModel: ObservableObject {
    static let shared = TimerModel()
    @Published var minutes = 15
    @Published var custom = ""
    @Published var invalid = false
    // Asked to open from the panel or the menu; the screen widget answers it.
    var onOpen: (() -> Void)?

    static let longest = 1440

    // The minutes to run: the typed value if there is one, else the chosen preset. Nil for a value out of range.
    var chosen: Int? {
        let typed = custom.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { return minutes }
        guard let value = Int(typed), (1...Self.longest).contains(value) else { return nil }
        return value
    }
}

// The bubble that asks for the minutes hangs from the right end of the bar, like the ping and trace bubble: two small
// circles roll out to the right and down, then the bubble. The running timer is a small chip (see `TimerChip`).
struct TimerBubbleView: View {
    static let bubbleWidth: CGFloat = 300
    static let bubbleHeight: CGFloat = 176
    static let width = DropView.bubbleLeft + bubbleWidth
    @ObservedObject var growth: BubbleGrowth
    @ObservedObject private var model = TimerModel.shared
    let barColor: BarColor
    let textColor: TextColor
    var opacity: Double
    let close: () -> Void
    @FocusState private var focused: Bool

    private var ink: Color { barColor.ink(textColor) }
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
        .frame(width: Self.width, height: ProbeView.windowHeight(bubble: Self.bubbleHeight), alignment: .topLeading)
        .environment(\.colorScheme, barColor.isLight ? .light : .dark)
    }

    private func circle(_ size: CGFloat, from: CGPoint, via: CGPoint, to: CGPoint, _ t: CGFloat) -> some View {
        let at = DropView.arc(from, via, to, t)
        return Circle().fill(fill).frame(width: size, height: size).scaleEffect(max(0.01, t))
            .offset(x: at.x - size / 2, y: at.y - size / 2 + DropView.lift)
    }

    private func pill(_ title: String, width: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(buttonText)
                .padding(.horizontal, 12).frame(width: width, height: 28).background(Capsule().fill(buttonFill)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var cross: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                .frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Close")
    }

    private func preset(_ minutes: Int) -> some View {
        let on = model.custom.isEmpty && model.minutes == minutes
        return Button {
            model.minutes = minutes
            model.custom = ""
            model.invalid = false
        } label: {
            Text("\(minutes)").font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(on ? buttonText : ink)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(Capsule().fill(on ? buttonFill : ink.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Timer · minutes").font(.system(size: 11, design: .monospaced)).foregroundStyle(ink.opacity(0.6))
                Spacer()
                cross
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Countdown.choices, id: \.self) { preset($0) }
            }
            HStack(spacing: 8) {
                TextField("custom", text: $model.custom)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink)
                    .tint(ink)
                    .padding(.horizontal, 12).frame(width: 104, height: 28)
                    .background(Capsule().fill(ink.opacity(0.14)))
                    .overlay(Capsule().stroke(ink.opacity(model.invalid ? 0.9 : 0), lineWidth: 1.5))
                    .focused($focused)
                    .onSubmit(start)
                    .onChange(of: model.custom) { _, text in
                        let digits = String(text.filter(\.isNumber).prefix(4))
                        if digits != text { model.custom = digits }
                        model.invalid = false
                    }
                Text(verbatim: "1–\(TimerModel.longest)").font(.system(size: 10, design: .monospaced)).foregroundStyle(ink.opacity(0.5))
                Spacer()
                pill("Start", width: 72, action: start)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: Self.bubbleWidth, height: Self.bubbleHeight)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(fill))
        .onAppear { if !model.custom.isEmpty { focused = true } }
    }

    private func start() {
        guard let minutes = model.chosen else { model.invalid = true; return }
        Countdown.shared.start(seconds: TimeInterval(minutes * 60))
        close()
    }
}

// The running timer in "bubble" mode: a bubble with two small circles leading to it from the bar, like a notification,
// with a light shadow under it. When there is no free place beside the bar the circles go and it rests in a corner.
enum ChipSide: Int { case right, left, corner }
@MainActor final class ChipState: ObservableObject { @Published var side = ChipSide.right; @Published var scale: CGFloat = 1
    // The colours of the bar, kept up to date while the bubble stands: it is always the colour of the panel.
    @Published var barColor = BarColor.current; @Published var textColor = TextColor.current; @Published var opacity = BarColor.current.opacity
}

struct TimerChipView: View {
    // The window is always this size; the bubble keeps its place in it, so a flight is a plain move.
    static let capsuleX: CGFloat = 34
    static let capsuleXLeft: CGFloat = 12
    static let capsuleWidth: CGFloat = 112
    static let capsuleHeight: CGFloat = 30
    static var capsuleY: CGFloat { DropView.bubbleTop + DropView.lift }
    static let size = NSSize(width: capsuleX + capsuleWidth + 12, height: capsuleY + capsuleHeight + 14)
    static func capsuleLeft(_ side: ChipSide) -> CGFloat { side == .left ? capsuleXLeft : capsuleX }

    @ObservedObject var state: ChipState
    let stop: () -> Void
    private var barColor: BarColor { state.barColor }
    private var ink: Color { state.barColor.ink(state.textColor) }
    private var fill: Color { state.barColor.color(opacity: max(state.opacity, 0.92)) }

    var body: some View {
        let left = state.side == .left
        let width = Self.size.width
        ZStack(alignment: .topLeading) {
            Circle().fill(fill).frame(width: 7, height: 7).offset(x: (left ? width - 14 : 14) - 3.5, y: 8 - 3.5 + DropView.lift)
                .shadow(color: .black.opacity(0.25), radius: 2.5, y: 1.5).opacity(state.side == .corner ? 0 : 1)
            Circle().fill(fill).frame(width: 13, height: 13).offset(x: (left ? width - 27 : 27) - 6.5, y: 16 - 6.5 + DropView.lift)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2).opacity(state.side == .corner ? 0 : 1)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let timer = Countdown.shared
                let finished = timer.finished != nil
                let left = timer.ends.map { max(0, $0.timeIntervalSinceNow) } ?? 0
                HStack(spacing: 7) {
                    ZStack {
                        Circle().stroke(ink.opacity(0.25), lineWidth: 2)
                        Circle().trim(from: 0, to: finished ? 1 : CGFloat(left / max(1, timer.total)))
                            .stroke(ink, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 16, height: 16)
                    Text(timer.text ?? "").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(ink).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 0)
                    Button(action: stop) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink.opacity(0.7))
                            .frame(width: 16, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(finished ? "OK" : "Stop the timer")
                }
                .padding(.leading, 11).padding(.trailing, 7)
                .frame(width: Self.capsuleWidth, height: Self.capsuleHeight)
                .background(Capsule().fill(fill).shadow(color: .black.opacity(0.28), radius: 6, y: 3))
            }
            .scaleEffect(state.scale)
            .offset(x: Self.capsuleLeft(state.side), y: Self.capsuleY)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .animation(.easeOut(duration: 0.3), value: state.side)
        .environment(\.colorScheme, barColor.isLight ? .light : .dark)
    }
}

// The row at the foot of the panel that opens the timer bubble, in the style of the speed check's button.
struct TimerRow: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Button { TimerModel.shared.onOpen?() } label: {
                HStack {
                    Text("Timer").font(.system(size: 9)).foregroundStyle(muted)
                    Spacer()
                    HStack(spacing: 5) {
                        Text(Countdown.shared.text ?? "5 – 60 min, or your own").font(.system(size: 11, weight: .medium)).monospacedDigit()
                        Image(systemName: "chevron.right.2").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(chartBlue)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Opens a small window where you choose the minutes and start the timer.")
        }
    }
}

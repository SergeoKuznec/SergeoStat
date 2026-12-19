import AppKit

// A light shadow around the open panel, so its edge shows on a white background. The bar casts none.
// It lives in a window of its own: the panels keep their exact frames, and the system's window shadow
// would also fall across the join. Nothing is drawn under the shapes themselves, so glass stays clear.
@MainActor final class PanelShadow {
    private static let margin: CGFloat = 36
    private let window = FloatingPanel()
    private let shade = CALayer()
    private let cut = CAShapeLayer()

    init() {
        window.styleMask = [.borderless, .nonactivatingPanel]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        shade.shadowColor = NSColor.black.cgColor
        shade.shadowOpacity = 0.28
        shade.shadowRadius = 12
        shade.shadowOffset = CGSize(width: 0, height: -4)
        shade.mask = cut
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(shade)
        window.contentView = view
    }

    // Each piece is an outline counted from its top left corner, and the screen frame it is drawn in.
    // Nothing is drawn above `ceiling`, the bar's lower edge: the bar stays a plain part of the menu bar.
    func cast(_ pieces: [(outline: CGPath, frame: NSRect)], below ceiling: CGFloat) {
        guard let first = pieces.first else { return }
        let frame = pieces.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -Self.margin, dy: -Self.margin)
        var silhouette: CGPath?
        for piece in pieces {
            // Flip into this window, which counts from the bottom.
            var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: piece.frame.minX - frame.minX, ty: piece.frame.maxY - frame.minY)
            guard let path = piece.outline.copy(using: &place) else { continue }
            silhouette = silhouette.map { $0.union(path) } ?? path
        }
        guard let silhouette else { return }
        if window.frame != frame { window.setFrame(frame, display: true) }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let under = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, ceiling - frame.minY))
        let outside = CGPath(rect: under, transform: nil).subtracting(silhouette)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        cut.frame = bounds
        shade.shadowPath = silhouette
        cut.path = outside
        CATransaction.commit()
    }

    // Fades in over the panel's own opening; a zero duration shows it at once.
    func show(duration: TimeInterval) {
        window.alphaValue = duration > 0 ? 0 : 1
        window.rejoinAllDesktops()
        window.orderFrontRegardless()
        guard duration > 0 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            window.animator().alphaValue = 1
        }
    }

    func hide() { window.orderOut(nil) }
    func close() { window.orderOut(nil); window.close() }
}

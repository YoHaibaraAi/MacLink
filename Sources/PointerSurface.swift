import AppKit

enum DesktopStep: Int64 {
    case previous = 123, next = 124
}

// Compare the centroid only while the same number of fingers is touching.
// Adding a fourth finger or lifting it cannot itself generate a swipe.
struct DesktopSwipe {
    private var origin: CGPoint?
    private var fingers = 0
    private var finished = false

    mutating func update(_ points: [CGPoint]) -> DesktopStep? {
        if points.isEmpty { self = Self(); return nil }
        guard !finished else { return nil }
        if points.count > 4 { finished = true; return nil }
        guard points.count >= 3 else { origin = nil; return nil }
        let count = CGFloat(points.count)
        let center = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x / count, y: $0.y + $1.y / count) }
        guard let start = origin, fingers == points.count else {
            fingers = points.count
            origin = center
            return nil
        }
        let dx = center.x - start.x, dy = center.y - start.y
        if abs(dy) > 0.12 && abs(dy) > abs(dx) { finished = true }
        guard !finished, abs(dx) >= 0.12, abs(dx) > abs(dy) * 1.6 else { return nil }
        finished = true
        return dx < 0 ? .next : .previous
    }
}

// A Control + two-finger horizontal scroll is available even when Mission
// Control owns the unmodified three/four-finger gesture.
struct DesktopScroll {
    enum Action: Equatable { case pass, consume, step(DesktopStep) }
    private var horizontal = 0.0
    private var handling = false
    private var fired = false
    private var last = -Double.infinity

    mutating func update(x: Double, y: Double, control: Bool, began: Bool,
                         momentum: Bool, time: Double) -> Action {
        if momentum { return handling ? .consume : .pass }
        if began || time - last > 0.35 { self = Self() }
        last = time
        if !handling {
            guard control, abs(x) > abs(y) * 1.5 else { return .pass }
            handling = true
        }
        guard control, !fired else { return .consume }
        horizontal += x
        guard abs(horizontal) >= 36 else { return .consume }
        fired = true
        return .step(horizontal < 0 ? .next : .previous)
    }
}

// A small, visible, nonactivating destination for the local pointer. It does
// not make the dashboard key and is removed on every return to local control.
final class PointerSurface: NSView {
    private var swipe = DesktopSwipe()
    private var onStep: ((DesktopStep) -> Void)?
    private let blank = NSCursor(image: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true },
                                 hotSpot: .zero)

    static func anchor(in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.midX.rounded(), y: (bounds.minY + min(76, bounds.height / 2)).rounded())
    }

    static func show(at anchor: CGPoint, onStep: ((DesktopStep) -> Void)?) -> NSPanel {
        let width: CGFloat = 224, height: CGFloat = 32
        let frame = NSRect(x: anchor.x - width / 2,
                           y: CGDisplayBounds(CGMainDisplayID()).height - anchor.y - height / 2,
                           width: width, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let view = PointerSurface(frame: NSRect(origin: .zero, size: frame.size))
        view.onStep = onStep
        if onStep != nil { view.allowedTouchTypes = [.indirect] }
        panel.contentView = view
        panel.orderFrontRegardless()
        return panel
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.13, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16).fill()
        let text = NSAttributedString(string: "正在控制对端    ⌃⌥Esc 切回", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: blank) }
    private func touches(_ event: NSEvent) {
        guard let onStep = onStep else { return }
        let points = event.touches(matching: .touching, in: self)
            .filter { $0.type == .indirect && !$0.isResting }.map { $0.normalizedPosition }
        if let direction = swipe.update(points) { onStep(direction) }
    }
    override func touchesBegan(with event: NSEvent) { touches(event) }
    override func touchesMoved(with event: NSEvent) { touches(event) }
    override func touchesEnded(with event: NSEvent) { touches(event) }
    override func touchesCancelled(with event: NSEvent) { swipe = DesktopSwipe() }
}

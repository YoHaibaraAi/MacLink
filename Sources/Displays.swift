import AppKit

struct Monitor: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let bounds: CGRect
    let scale: Double
    var label: String { "\(name) · \(Int(bounds.width)) × \(Int(bounds.height)) · \(scale.formatted())×" }

    static func current() -> [Monitor] {
        var screens: [Monitor] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let display = number.uint32Value
            let rect = CGDisplayBounds(display)
            guard !rect.isEmpty, !screens.contains(where: { $0.bounds == rect }) else { continue }
            let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue()
            let id = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? String(display)
            let suffix = display == CGMainDisplayID() ? "（主屏）" : ""
            screens.append(Monitor(id: id, name: screen.localizedName + suffix, bounds: rect, scale: screen.backingScaleFactor))
        }
        return screens
    }

    var valid: Bool {
        !id.isEmpty && id.count <= 80 && name.count <= 200 && scale > 0 && scale <= 10 &&
        bounds.width >= 8 && bounds.width <= 65536 && bounds.height >= 8 && bounds.height <= 65536 &&
        abs(bounds.origin.x) <= 1000000 && abs(bounds.origin.y) <= 1000000
    }
}

extension Edge {
    var vertical: Bool { self == .left || self == .right }
    func limit(_ b: CGRect) -> CGFloat {
        switch self {
        case .right: return b.maxX
        case .left: return -b.minX
        case .top: return -b.minY
        case .bottom: return b.maxY
        }
    }
}

// Only the parts of an edge that do not lead into another local screen are available.
struct ScreenPort {
    let monitor: Monitor
    let edge: Edge
    let spans: [Range<CGFloat>]

    // The landing display can be chosen before the pointer moves. Departures
    // instead follow the pointer, including on offset or stacked displays.
    static func exposed(_ screens: [Monitor], selected: String, edge: Edge) -> [ScreenPort] {
        screens.compactMap { screen in
            guard selected.isEmpty || screen.id == selected,
                  let port = ScreenPort(screens, selected: screen.id, edge: edge),
                  !port.spans.isEmpty else { return nil }
            return port
        }
    }

    static func at(_ point: CGPoint, in screens: [Monitor], selected: String, edge: Edge) -> ScreenPort? {
        guard let screen = screens.first(where: { $0.bounds.contains(point) }),
              selected.isEmpty || selected == screen.id,
              edge.stillAt(point, in: screen.bounds),
              let port = ScreenPort(screens, selected: screen.id, edge: edge),
              port.usable(point) else { return nil }
        return port
    }

    init?(_ screens: [Monitor], selected: String, edge: Edge) {
        guard let chosen = screens.first(where: { $0.id == selected }) ??
                screens.max(by: { edge.limit($0.bounds) < edge.limit($1.bounds) }) else { return nil }
        monitor = chosen
        self.edge = edge
        let b = chosen.bounds
        var open = [edge.vertical ? b.minY..<b.maxY : b.minX..<b.maxX]
        for other in screens where other.id != chosen.id {
            let r = other.bounds
            guard abs(edge.limit(b) + edge.opposite.limit(r)) < 1 else { continue }
            let overlap = edge.vertical ? r.minY..<r.maxY : r.minX..<r.maxX
            open = open.flatMap { span -> [Range<CGFloat>] in
                guard span.overlaps(overlap) else { return [span] }
                var pieces: [Range<CGFloat>] = []
                if span.lowerBound < overlap.lowerBound { pieces.append(span.lowerBound..<overlap.lowerBound) }
                if span.upperBound > overlap.upperBound { pieces.append(overlap.upperBound..<span.upperBound) }
                return pieces
            }
        }
        spans = open.filter { $0.upperBound - $0.lowerBound >= 2 }
    }

    func usable(_ p: CGPoint) -> Bool {
        let value = edge.vertical ? p.y : p.x
        return monitor.bounds.contains(p) && spans.contains { $0.contains(value) }
    }

    func entry(_ fraction: UInt16, inset: CGFloat = 3) -> CGPoint? {
        var p = edge.entry(fraction, in: monitor.bounds, inset: inset)
        let value = edge.vertical ? p.y : p.x
        guard let best = spans.map({ min($0.upperBound - 1, max($0.lowerBound, value)) })
                .min(by: { abs($0 - value) < abs($1 - value) }) else { return nil }
        if edge.vertical { p.y = best } else { p.x = best }
        return p
    }
}

extension Array where Element == Monitor {
    // Walk the segment in small steps to avoid jumping across a gap in an L-shaped desktop.
    func move(from point: CGPoint, dx: Int64, dy: Int64) -> CGPoint {
        guard let current = first(where: { $0.bounds.contains(point) }) ?? first else { return point }
        let destination = CGPoint(x: point.x + CGFloat(dx), y: point.y + CGFloat(dy))
        if current.bounds.contains(destination) { return destination }
        if count == 1 {
            let b = current.bounds
            return CGPoint(x: Swift.min(b.maxX - 1, Swift.max(b.minX, destination.x)),
                           y: Swift.min(b.maxY - 1, Swift.max(b.minY, destination.y)))
        }
        var p = point
        let steps = Swift.max(1, Swift.min(4096, Int(Swift.max(abs(dx), abs(dy)))))
        let x = CGFloat(dx) / CGFloat(steps), y = CGFloat(dy) / CGFloat(steps)
        for _ in 0..<steps {
            let next = CGPoint(x: p.x + x, y: p.y + y)
            if contains(where: { $0.bounds.contains(next) }) { p = next; continue }
            let old = p
            if contains(where: { $0.bounds.contains(CGPoint(x: next.x, y: p.y)) }) { p.x = next.x }
            if contains(where: { $0.bounds.contains(CGPoint(x: p.x, y: next.y)) }) { p.y = next.y }
            if p == old { break }
        }
        return p
    }
}

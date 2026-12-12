import AppKit

// macOS does not expose desktop swipes as public CGEventType cases. These
// read-only identifiers follow the real Dock events described by noswoosh/iss.
// No synthetic Dock event, HID payload, or change to system settings is needed.
struct SpaceSwipe {
    static let gesture: UInt32 = 29, dock: UInt32 = 30
    static let mask: CGEventMask = (1 << gesture) | (1 << dock)
    static let supportsDock = [26, 27].contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    enum Action: Equatable { case pass, consume, step(DesktopStep) }
    private var began: Double?
    private var lastNativeSample = -Double.infinity
    private var activeAxis: Int64 = 0
    private var lastProgress: Double = 0
    private var nativeEnd = -Double.infinity
    private var rawEnd = -Double.infinity

    // Pass-through is the default. If ownership ended mid-swipe, do not
    // start processing a trailing Changed/Ended after the next handoff.
    mutating func handle(_ type: CGEventType, _ event: CGEvent, remote: Bool) -> Action {
        guard remote else { self = Self(); return .pass }
        return read(type, event)
    }

    mutating func raw(_ direction: DesktopStep, from: Double, to: Double) -> Action {
        // AppKit may also deliver the touches for the same physical swipe.
        // Measure the idle interval from the *start* of the next touch set.
        // A long hold must not turn the original gesture into a second step.
        if began != nil, from - lastNativeSample > 1.5 {
            nativeEnd = max(nativeEnd, lastNativeSample)
            began = nil
        }
        guard began == nil, from > nativeEnd, to > rawEnd else { return .consume }
        rawEnd = to
        return .step(direction)
    }

    mutating func native(type: UInt32, hid: Int64, axis: Int64, phase: Int64,
                         progress: Double, velocity: Double, at time: Double) -> Action {
        if type == Self.gesture {
            // Only consume recognisable companion events for a claimed swipe.
            return began != nil && hid == 23 && axis == activeAxis ? .consume : .pass
        }
        guard type == Self.dock, hid == 23, axis == 1 || axis == 2 else { return .pass }
        switch phase {
        case 1:
            began = time
            lastNativeSample = time
            activeAxis = axis
            lastProgress = progress.isFinite ? progress : 0
            return .consume
        case 2:
            guard began != nil, axis == activeAxis else { return .pass }
            lastNativeSample = time
            if progress.isFinite { lastProgress = progress }
            return .consume
        case 4, 8:
            guard let start = began, axis == activeAxis else { return .pass }
            began = nil
            nativeEnd = time
            guard phase == 4, start > rawEnd else { return .consume }
            let distance = progress.isFinite && progress != 0 ? progress : lastProgress
            let v = velocity.isFinite ? velocity : 0
            let signed = abs(distance) >= 0.08 ? distance : (abs(v) >= 0.5 ? v : 0)
            guard signed != 0 else { return .consume }
            if axis == 2 { return .step(signed > 0 ? .missionControl : .appWindows) }
            return .step(signed > 0 ? .next : .previous)
        default: return .pass
        }
    }

    mutating func read(_ type: CGEventType, _ e: CGEvent) -> Action {
        func i(_ n: UInt32) -> Int64 { e.getIntegerValueField(CGEventField(rawValue: n)!) }
        func d(_ n: UInt32) -> Double { e.getDoubleValueField(CGEventField(rawValue: n)!) }
        let internalType = i(55)
        let kind = internalType == Int64(Self.dock) || internalType == Int64(Self.gesture)
            ? UInt32(internalType) : type.rawValue
        return native(type: kind, hid: i(110), axis: i(123), phase: i(132),
                      progress: d(124), velocity: d(i(123) == 2 ? 130 : 129), at: Double(e.timestamp) / 1e9)
    }
}

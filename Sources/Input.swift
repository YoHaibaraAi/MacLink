import AppKit
import Carbon
import CoreGraphics

enum Shortcut {
    static let modifiers: [Int: CGEventFlags] = [
        0: [.maskControl, .maskAlternate], 1: [.maskControl, .maskShift],
        2: [.maskCommand, .maskAlternate], 3: [.maskCommand, .maskShift],
        4: [.maskControl, .maskAlternate, .maskCommand]
    ]
    static let keys: [(String, Int)] = [
        ("Esc", 53), ("Space", 49), ("Return", 36), ("Home", 115), ("End", 119),
        ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4),
        ("I", 34), ("J", 38), ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31),
        ("P", 35), ("Q", 12), ("R", 15), ("S", 1), ("T", 17), ("U", 32), ("V", 9),
        ("W", 13), ("X", 7), ("Y", 16), ("Z", 6)
    ]
}

enum Edge: UInt8, CaseIterable {
    case right, left, top, bottom
    var title: String { ["右侧", "左侧", "上方", "下方"][Int(rawValue)] }
    var opposite: Edge {
        switch self { case .right: return .left; case .left: return .right; case .top: return .bottom; case .bottom: return .top }
    }

    func crosses(_ point: CGPoint, dx: Int64, dy: Int64, in b: CGRect) -> Bool {
        guard b.insetBy(dx: -1, dy: -1).contains(point) else { return false }
        switch self {
        case .right: return point.x >= b.maxX - 2 && dx > 0
        case .left: return point.x <= b.minX + 1 && dx < 0
        case .top: return point.y <= b.minY + 1 && dy < 0
        case .bottom: return point.y >= b.maxY - 2 && dy > 0
        }
    }

    func stillAt(_ point: CGPoint, in bounds: CGRect) -> Bool {
        return crosses(point, dx: self == .left ? -1 : 1, dy: self == .top ? -1 : 1, in: bounds)
    }

    func fraction(_ p: CGPoint, in b: CGRect) -> UInt16 {
        let vertical = self == .left || self == .right
        let value = vertical ? (p.y - b.minY) / max(1, b.height - 1) : (p.x - b.minX) / max(1, b.width - 1)
        return UInt16((min(1, max(0, value)) * 65535).rounded())
    }

    func entry(_ fraction: UInt16, in b: CGRect, inset: CGFloat = 3) -> CGPoint {
        let t = CGFloat(fraction) / 65535
        let x = b.minX + t * (b.width - 1), y = b.minY + t * (b.height - 1)
        let offset = min(inset, ((vertical ? b.width : b.height) - 1) / 2)
        switch self {
        case .right: return CGPoint(x: b.maxX - 1 - offset, y: y)
        case .left: return CGPoint(x: b.minX + offset, y: y)
        case .top: return CGPoint(x: x, y: b.minY + offset)
        case .bottom: return CGPoint(x: x, y: b.maxY - 1 - offset)
        }
    }
}

// All input values travel inside a fixed-size authenticated frame.
// macOS device-independent modifier flags occupy bits 16...23.
struct InputWord {
    static func make(_ a: Int64, _ b: Int64 = 0, flags: CGEventFlags = [], detail: UInt8 = 0) -> UInt64 {
        let first = UInt64(UInt16(bitPattern: Int16(clamping: a)))
        let second = UInt64(UInt16(bitPattern: Int16(clamping: b)))
        return first | (second << 16) | (((flags.rawValue >> 16) & 255) << 32) | (UInt64(detail) << 40)
    }
    let raw: UInt64
    var a: Int64 { Int64(Int16(bitPattern: UInt16(truncatingIfNeeded: raw))) }
    var b: Int64 { Int64(Int16(bitPattern: UInt16(truncatingIfNeeded: raw >> 16))) }
    var flags: CGEventFlags { CGEventFlags(rawValue: ((raw >> 32) & 255) << 16) }
    var detail: UInt8 { UInt8(truncatingIfNeeded: raw >> 40) }
}

protocol InputDevice: AnyObject {
    var displays: [Monitor] { get }
    // Kept independent of secure input so a locked session always takes precedence.
    var sessionActive: Bool { get }
    var secureInput: Bool { get }
    var permitted: Bool { get }
    var keysHeld: Bool { get }
    func start(_ handler: @escaping (CGEventType, CGEvent) -> Bool) -> String?
    func stop()
    func captureCursor(on bounds: CGRect, onStep: ((DesktopStep) -> Void)?) -> Bool
    var cursorCaptured: Bool { get }
    func desktopBinding(_ action: DesktopStep) -> DesktopBinding?
    var desktopGestureSource: String { get }
    func releaseCursor()
    func warp(_ p: CGPoint)
    func highlightPointer(_ mode: PointerHighlightMode)
    func post(_ event: CGEvent)
}

extension InputDevice {
    var desktopGestureSource: String { "触控板" }
}

// The receiver resolves its own Mission Control shortcuts. An explicitly
// disabled or unusable binding must never turn into an ordinary arrow press.
struct DesktopBinding {
    let code: CGKeyCode
    let flags: CGEventFlags
    static func resolve(_ action: DesktopStep, in entries: [String: Any]) -> Self? {
        guard let record = entries[action.hotkeyID] else {
            return Self(code: CGKeyCode(action.rawValue), flags: [.maskControl, .maskNumericPad])
        }
        guard let record = record as? [String: Any], record["enabled"] as? Bool == true,
              let value = record["value"] as? [String: Any], value["type"] as? String == "standard",
              let args = value["parameters"] as? [NSNumber], args.count == 3,
              (0..<128).contains(args[1].intValue) else { return nil }
        return Self(code: CGKeyCode(args[1].intValue), flags: CGEventFlags(rawValue: args[2].uint64Value))
    }
}

struct InputPermissions: Equatable {
    enum Request: Equatable {
        case accessibility, postEvents, monitoring

        func send() {
            switch self {
            case .accessibility:
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            case .postEvents:
                _ = CGRequestPostEventAccess()
            case .monitoring:
                _ = CGRequestListenEventAccess()
            }
        }
    }

    let accessibility: Bool
    let posting: Bool
    let monitoring: Bool

    static func current() -> Self {
        let trusted = AXIsProcessTrusted()
        return Self(accessibility: trusted, posting: trusted && CGPreflightPostEventAccess(),
                    monitoring: CGPreflightListenEventAccess())
    }

    enum Status { case allowed, missing, waitingForAccessibility }

    // The Accessibility switch and permission to post events can take effect separately.
    func status(for request: Request) -> Status {
        switch request {
        case .accessibility: return accessibility ? .allowed : .missing
        case .monitoring: return monitoring ? .allowed : .missing
        case .postEvents:
            guard accessibility else { return .waitingForAccessibility }
            return posting ? .allowed : .missing
        }
    }

    var ready: Bool { accessibility && posting && monitoring }

    func needs(_ request: Request) -> Bool {
        status(for: request) == .missing
    }
}

// Quartz counts hides. Balance only our own successful calls, including partial failures.
final class LocalCursor {
    private let associate: (Bool) -> CGError
    private let visibility: (Bool) -> CGError
    private var hidden = false
    private var detached = false
    var captured: Bool { detached && hidden }
    var needsRestore: Bool { hidden || detached }

    init(associate: @escaping (Bool) -> CGError = { CGAssociateMouseAndMouseCursorPosition($0 ? 1 : 0) },
         visibility: @escaping (Bool) -> CGError = {
             $0 ? CGDisplayShowCursor(CGMainDisplayID()) : CGDisplayHideCursor(CGMainDisplayID())
         }) {
        self.associate = associate
        self.visibility = visibility
    }

    func capture() -> Bool {
        if captured { return true }
        if !hidden {
            guard visibility(false) == .success else { return false }
            hidden = true
        }
        if !detached {
            guard associate(false) == .success else { release(); return false }
            detached = true
        }
        return true
    }

    func release() {
        if detached && associate(true) == .success { detached = false }
        if hidden && visibility(true) == .success { hidden = false }
    }

    deinit { release() }
}

// Only the first few motion samples can include the jump to the local
// parking position. Never discard an ordinary small or unrelated movement.
struct ParkingJump {
    private let dx: CGFloat
    private let dy: CGFloat
    private var remaining = 3

    init(from: CGPoint, to: CGPoint) {
        dx = to.x - from.x
        dy = to.y - from.y
    }

    mutating func matches(x: Int64, y: Int64) -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        let distance = max(abs(dx), abs(dy))
        guard distance >= 96, abs(CGFloat(x) - dx) <= distance * 0.2,
              abs(CGFloat(y) - dy) <= distance * 0.2 else { return false }
        remaining = 0
        return true
    }
}

final class MacInput: InputDevice {
    func desktopBinding(_ action: DesktopStep) -> DesktopBinding? {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
        return DesktopBinding.resolve(action, in: domain?["AppleSymbolicHotKeys"] as? [String: Any] ?? [:])
    }
    static let marker: Int64 = 0x4D4C4E4B
    var displays: [Monitor] { Monitor.current() }
    var secureInput: Bool { IsSecureEventInputEnabled() }
    var permitted: Bool { Self.permitted }
    var sessionActive: Bool {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != "com.apple.loginwindow" else { return false }
        return true
    }
    var keysHeld: Bool {
        (0..<128).contains { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }
        || NSEvent.pressedMouseButtons != 0
    }
    static var permitted: Bool { InputPermissions.current().ready }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var handler: ((CGEventType, CGEvent) -> Bool)?
    private let cursor = LocalCursor()
    private var restoreAttempt: DispatchWorkItem?
    private var surface: NSPanel?
    private var anchor: CGPoint?
    private var parkingJump: ParkingJump?
    private var spaceSwipe = SpaceSwipe()
    private var desktopStep: ((DesktopStep) -> Void)?
    private var captureID = UUID()
    private(set) var desktopGestureSource = "触控板"
    var cursorCaptured: Bool { anchor != nil }

    func captureCursor(on bounds: CGRect, onStep: ((DesktopStep) -> Void)?) -> Bool {
        restoreAttempt?.cancel()
        restoreAttempt = nil
        guard anchor == nil, !bounds.isEmpty else { return false }
        let point = PointerSurface.anchor(in: bounds)
        let id = UUID()
        captureID = id
        desktopStep = onStep
        spaceSwipe = SpaceSwipe()
        let raw: (DesktopStep, Double, Double) -> Void = { [weak self] direction, from, to in
            guard let self = self, self.captureID == id, self.anchor != nil else { return }
            if case .step(let step) = self.spaceSwipe.raw(direction, from: from, to: to) {
                self.desktopGestureSource = "触控板触点"
                self.desktopStep?(step)
            }
        }
        surface = PointerSurface.show(at: point, onStep: onStep == nil ? nil : raw)
        // Some macOS versions restrict Quartz disassociation to the active app.
        // Keep an independent, nonactivating anchor for all other cases.
        if NSApp.isActive { _ = cursor.capture() }
        if let from = CGEvent(source: nil)?.location { parkingJump = ParkingJump(from: from, to: point) }
        guard CGWarpMouseCursorPosition(point) == .success else { releaseCursor(); return false }
        anchor = point
        return true
    }

    private func keepPointerParked(_ event: CGEvent) {
        guard let point = anchor, event.location != point else { return }
        // Warping does not generate input events. Forward the original relative deltas.
        if CGWarpMouseCursorPosition(point) != .success { anchor = nil }
    }

    private func restorePointer(retries: Int) {
        restoreAttempt?.cancel()
        restoreAttempt = nil
        cursor.release()
        guard cursor.needsRestore, retries > 0 else { return }
        let retry = DispatchWorkItem { [weak self] in self?.restorePointer(retries: retries - 1) }
        restoreAttempt = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100), execute: retry)
    }

    func releaseCursor() {
        anchor = nil
        captureID = UUID()
        desktopStep = nil
        spaceSwipe = SpaceSwipe()
        parkingJump = nil
        surface?.orderOut(nil)
        surface = nil
        restorePointer(retries: 3)
    }

    func start(_ handler: @escaping (CGEventType, CGEvent) -> Bool) -> String? {
        guard Self.permitted else { return "请在「本机权限」中申请缺少的权限，按系统提示重新打开 MacLink。" }
        guard sessionActive, !secureInput else { return "请解锁 Mac，并离开密码输入框后再启用。" }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .keyDown, .keyUp, .flagsChanged, .scrollWheel]
        let baseMask = types.reduce(UInt64(0)) { $0 | (UInt64(1) << $1.rawValue) }
        let mask = baseMask | (SpaceSwipe.supportsDock ? SpaceSwipe.mask : 0)
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context = context else { return Unmanaged.passUnretained(event) }
            let device = Unmanaged<MacInput>.fromOpaque(context).takeUnretainedValue()
            if event.getIntegerValueField(.eventSourceUserData) == MacInput.marker { return Unmanaged.passUnretained(event) }
            if type.rawValue == SpaceSwipe.dock || type.rawValue == SpaceSwipe.gesture {
                guard device.anchor != nil, let step = device.desktopStep, !device.secureInput,
                      device.sessionActive else { return Unmanaged.passUnretained(event) }
                switch device.spaceSwipe.handle(type, event, remote: true) {
                case .pass: return Unmanaged.passUnretained(event)
                case .consume: return nil
                case .step(let direction):
                    device.desktopGestureSource = "系统触控板手势"
                    step(direction)
                    return nil
                }
            }
            if type == .mouseMoved, device.anchor != nil,
               device.parkingJump?.matches(x: event.getIntegerValueField(.mouseEventDeltaX),
                                           y: event.getIntegerValueField(.mouseEventDeltaY)) == true {
                device.keepPointerParked(event)
                return nil
            }
            if device.handler?(type, event) == true {
                switch type {
                case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                    device.keepPointerParked(event)
                default: break
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
        func makeTap(_ mask: CGEventMask) -> CFMachPort? {
            CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port = makeTap(mask) ?? (mask == baseMask ? nil : makeTap(baseMask)),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return "无法启用键鼠事件监听，请检查权限并重启 MacLink。" }
        self.handler = handler
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return nil
    }
    func stop() {
        releaseCursor()
        handler = nil
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        tap = nil
    }
    private var highlight: NSPanel?
    func highlightPointer(_ mode: PointerHighlightMode) {
        (highlight?.contentView as? PointerHighlight)?.hide()
        highlight = mode == .off ? nil : PointerHighlight.show(persistent: mode == .persistent)
    }
    func warp(_ p: CGPoint) { CGWarpMouseCursorPosition(p) }
    func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        event.post(tap: .cghidEventTap)
    }
}

// Only accepted remote downs enter these sets. Balancing ups are generated on every exit path.
final class RemoteInput {
    private let device: InputDevice
    private let source = CGEventSource(stateID: .privateState)
    private var keys: [CGKeyCode: Bool] = [:] // value is true for a modifier
    private var buttons: [CGMouseButton] = []
    private var clicks: [CGMouseButton: Int64] = [:]
    var displays: [Monitor] = []
    private(set) var point = CGPoint.zero
    var canReturn: Bool { buttons.isEmpty && keys.isEmpty }

    init(device: InputDevice) {
        self.device = device
        source?.localEventsSuppressionInterval = 0
    }
    func begin(_ point: CGPoint) { self.point = point; device.warp(point) }

    private func mouse(_ type: CGEventType, _ button: CGMouseButton, _ flags: CGEventFlags, dx: Int64 = 0, dy: Int64 = 0) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.flags = flags
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        event.setIntegerValueField(.mouseEventClickState, value: clicks[button] ?? 1)
        device.post(event)
    }

    func apply(_ frame: Frame) {
        let w = InputWord(raw: frame.sequence)
        switch frame.kind {
        case .move:
            point = displays.move(from: point, dx: w.a, dy: w.b)
            let button = buttons.last ?? .left
            let type: CGEventType
            switch buttons.last { case .left: type = .leftMouseDragged; case .right: type = .rightMouseDragged
            case nil: type = .mouseMoved; default: type = .otherMouseDragged }
            mouse(type, button, w.flags, dx: w.a, dy: w.b)
        case .button:
            guard (0...2).contains(w.a), let button = CGMouseButton(rawValue: UInt32(w.a)), w.b == 0 || w.b == 1 else { return }
            let down = w.b == 1
            guard buttons.contains(button) != down else { return }
            if down { buttons.append(button); clicks[button] = Int64(max(1, w.detail)) }
            else { buttons.removeAll { $0 == button } }
            let types: [CGEventType] = down ? [.leftMouseDown, .rightMouseDown, .otherMouseDown] : [.leftMouseUp, .rightMouseUp, .otherMouseUp]
            mouse(types[Int(w.a)], button, w.flags)
            if !down { clicks[button] = nil }
        case .key:
            guard (0..<128).contains(w.a), (0...3).contains(w.b) else { return }
            let code = CGKeyCode(w.a), down = w.b & 1 == 1, modifier = w.b >= 2
            if !down && keys[code] == nil { return }
            if down { keys[code] = modifier } else { keys[code] = nil }
            keyboard(code, down: down, modifier: modifier, flags: w.flags, repeatKey: w.detail != 0)
        case .scroll:
            guard let e = CGEvent(scrollWheelEvent2Source: source, units: w.detail == 1 ? .pixel : .line,
                                  wheelCount: 2, wheel1: Int32(w.a), wheel2: Int32(w.b), wheel3: 0) else { return }
            e.flags = w.flags
            e.location = point
            device.post(e)
        default: break
        }
    }

    // Construct the whole sequence before posting it. Only the private event
    // source's forwarded Control may be lifted, never a receiver's own key.
    func perform(_ action: DesktopStep, controlScroll: Bool = false) -> DesktopDelivery {
        guard let binding = device.desktopBinding(action) else { return .disabled }
        guard buttons.isEmpty, !device.keysHeld else { return .busy }
        let held = keys.keys.reduce(into: CGEventFlags()) { result, key in
            switch key {
            case 59, 62: result.insert(.maskControl)
            case 56, 60: result.insert(.maskShift)
            case 58, 61: result.insert(.maskAlternate)
            case 54, 55: result.insert(.maskCommand)
            default: break
            }
        }
        guard keys.allSatisfy({ key, isModifier in
            isModifier && [54,55,56,58,59,60,61,62].contains(key)
        }) else { return .busy }
        let suspendedControl: CGKeyCode?
        if binding.flags.isSuperset(of: held) {
            suspendedControl = nil
        } else {
            // Only the explicit Control + two-finger command may substitute a
            // shortcut without Control. Preserve the side and logical key state
            // so the real key-up and disconnect cleanup still release it.
            guard controlScroll, action == .previous || action == .next,
                  keys.count == 1, let key = keys.keys.first, key == 59 || key == 62 else { return .busy }
            suspendedControl = key
        }
        let modifiers: [(CGEventFlags, CGKeyCode)] = [
            (.maskControl, 59), (.maskShift, 56), (.maskAlternate, 58), (.maskCommand, 55)
        ].filter { binding.flags.contains($0.0) && !held.contains($0.0) }
        var events: [CGEvent] = [], flags: CGEventFlags = suspendedControl == nil ? held : []
        func add(_ code: CGKeyCode, _ down: Bool, _ modifier: Bool, _ mods: CGEventFlags) -> Bool {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
            if modifier { e.type = .flagsChanged }
            e.flags = mods
            e.location = point
            events.append(e)
            return true
        }
        if let key = suspendedControl, !add(key, false, true, []) { return .failed }
        for (mask, code) in modifiers {
            flags.insert(mask)
            guard add(code, true, true, flags) else { return .failed }
        }
        guard add(binding.code, true, false, binding.flags), add(binding.code, false, false, binding.flags)
        else { return .failed }
        for (mask, code) in modifiers.reversed() {
            flags.remove(mask)
            guard add(code, false, true, flags) else { return .failed }
        }
        if let key = suspendedControl, !add(key, true, true, .maskControl) { return .failed }
        events.forEach(device.post)
        return .posted
    }

    private func keyboard(_ code: CGKeyCode, down: Bool, modifier: Bool, flags: CGEventFlags, repeatKey: Bool = false) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        if modifier { e.type = .flagsChanged }
        e.flags = flags
        e.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
        device.post(e)
    }

    func release() {
        for (code, modifier) in keys { keyboard(code, down: false, modifier: modifier, flags: []) }
        for button in buttons {
            let type: CGEventType = button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp
            mouse(type, button, [])
        }
        keys.removeAll()
        buttons.removeAll()
        clicks.removeAll()
    }
}

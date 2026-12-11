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

    func entry(_ fraction: UInt16, in b: CGRect) -> CGPoint {
        let t = CGFloat(fraction) / 65535
        let x = b.minX + t * (b.width - 1), y = b.minY + t * (b.height - 1)
        switch self {
        case .right: return CGPoint(x: b.maxX - 4, y: y)
        case .left: return CGPoint(x: b.minX + 3, y: y)
        case .top: return CGPoint(x: x, y: b.minY + 3)
        case .bottom: return CGPoint(x: x, y: b.maxY - 4)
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
    var environmentOK: Bool { get }
    var secureInput: Bool { get }
    var permitted: Bool { get }
    var keysHeld: Bool { get }
    func start(_ handler: @escaping (CGEventType, CGEvent) -> Bool) -> String?
    func stop()
    func captureCursor() -> CursorCaptureResult
    var cursorCaptured: Bool { get }
    func releaseCursor()
    func warp(_ p: CGPoint)
    func post(_ event: CGEvent)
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

enum CursorCaptureResult { case waitingForFocus, captured, failed }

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

final class MacInput: InputDevice {
    static let marker: Int64 = 0x4D4C4E4B
    var displays: [Monitor] { Monitor.current() }
    var secureInput: Bool { IsSecureEventInputEnabled() }
    var permitted: Bool { Self.permitted }
    var environmentOK: Bool {
        guard !secureInput,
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
    private var requestedFocus = false
    private var restoreAttempt: DispatchWorkItem?
    private var previousApp: NSRunningApplication?
    private weak var parkedWindow: NSWindow?
    var cursorCaptured: Bool { cursor.captured && NSApp.isActive }

    func captureCursor() -> CursorCaptureResult {
        restoreAttempt?.cancel()
        restoreAttempt = nil
        // Quartz needs the foreground app. Don't raise the dashboard over the user's workspace.
        if !NSApp.isActive {
            if !requestedFocus {
                requestedFocus = true
                previousApp = NSWorkspace.shared.frontmostApplication
                parkedWindow = NSApp.windows.first {
                    $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized && !$0.styleMask.contains(.fullScreen)
                }
                parkedWindow?.orderOut(nil)
                if #available(macOS 14, *) { NSApp.activate() }
                else { NSApp.activate(ignoringOtherApps: true) }
            }
            return .waitingForFocus
        }
        return cursor.capture() ? .captured : .failed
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
        restorePointer(retries: 3)
        guard requestedFocus else { return }
        requestedFocus = false
        let previous = previousApp
        previousApp = nil
        if let window = parkedWindow, !window.isVisible { window.orderBack(nil) }
        parkedWindow = nil
        if NSApp.isActive, let previous = previous, !previous.isTerminated,
           previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            if #available(macOS 14, *) {
                NSApp.yieldActivation(to: previous)
                previous.activate(from: .current, options: [])
            } else {
                previous.activate(options: [.activateIgnoringOtherApps])
            }
        }
    }

    func start(_ handler: @escaping (CGEventType, CGEvent) -> Bool) -> String? {
        guard Self.permitted else { return "请在「本机权限」中申请缺少的权限，按系统提示重新打开 MacLink。" }
        guard environmentOK else { return "请解锁 Mac，并离开密码输入框后再启用。" }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .keyDown, .keyUp, .flagsChanged, .scrollWheel]
        let mask = types.reduce(UInt64(0)) { $0 | (UInt64(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context = context else { return Unmanaged.passUnretained(event) }
            let device = Unmanaged<MacInput>.fromOpaque(context).takeUnretainedValue()
            if event.getIntegerValueField(.eventSourceUserData) == MacInput.marker { return Unmanaged.passUnretained(event) }
            return device.handler?(type, event) == true ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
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

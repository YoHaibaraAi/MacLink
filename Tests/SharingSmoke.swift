import AppKit
import Foundation

// This adapter takes synthetic events directly to the production event handler.
// It neither monitors nor posts to the desktop.
final class TestInput: InputDevice {
    let bounds: CGRect
    var displays: [Monitor] = []
    var environmentOK = true
    var secureInput = false
    var permitted = true
    var keysHeld = false
    var posted: [CGEvent] = []
    var cursor = CGPoint.zero
    var captureResult = CursorCaptureResult.captured
    var focused = true
    private var captured = false
    var cursorCaptured: Bool { focused && captured }
    var captures = 0, releases = 0
    func captureCursor() -> CursorCaptureResult {
        if captureResult == .captured && !captured {
            captures += 1
            captured = true
        }
        return captureResult
    }
    func releaseCursor() {
        if captured { releases += 1 }
        captured = false
    }
    var handler: ((CGEventType, CGEvent) -> Bool)?
    init(_ bounds: CGRect) {
        self.bounds = bounds
        displays = [Monitor(id: "main", name: "Main", bounds: bounds, scale: 1)]
    }
    func start(_ handler: @escaping (CGEventType, CGEvent) -> Bool) -> String? {
        self.handler = handler
        return nil
    }
    func stop() { handler = nil }
    func warp(_ p: CGPoint) { cursor = p }
    func post(_ e: CGEvent) { posted.append(e) }

    @discardableResult
    func physical(_ type: CGEventType, point: CGPoint = .zero, x: Int64 = 0, y: Int64 = 0,
                  key: Int64 = 0, flags: CGEventFlags = []) -> Bool {
        let event = CGEvent(source: nil)!
        event.type = type
        event.location = point
        event.flags = flags
        event.setIntegerValueField(.mouseEventDeltaX, value: x)
        event.setIntegerValueField(.mouseEventDeltaY, value: y)
        event.setIntegerValueField(.keyboardEventKeycode, value: key)
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        if type == .scrollWheel { event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -2) }
        return handler?(type, event) ?? false
    }
}

extension Smoke {
    static func cursorLifecycle() {
        var calls: [String] = []
        var failHide = true, failDetach = true
        let cursor = LocalCursor(associate: { connected in
            calls.append(connected ? "attach" : "detach")
            return !connected && failDetach ? .failure : .success
        }, visibility: { visible in
            calls.append(visible ? "show" : "hide")
            return !visible && failHide ? .failure : .success
        })
        check(!cursor.capture() && calls == ["hide"], "failed hide leaves pointer connected")
        failHide = false
        calls.removeAll()
        check(!cursor.capture() && !cursor.captured && calls == ["hide", "detach", "show"],
              "failed mouse detachment balances cursor hide")
        failDetach = false
        calls.removeAll()
        check(cursor.capture() && cursor.capture() && cursor.captured, "capture is idempotent")
        cursor.release()
        cursor.release()
        check(!cursor.captured && calls == ["hide", "detach", "attach", "show"],
              "exactly one show and reattach per capture")
        var attempts = 0, shows = 0
        let transient = LocalCursor(associate: { connected in
            if connected { attempts += 1 }
            return connected && attempts == 1 ? .failure : .success
        }, visibility: { visible in
            if visible { shows += 1 }
            return .success
        })
        check(transient.capture(), "capture before transient release failure")
        transient.release()
        check(transient.needsRestore && shows == 1, "show cursor even if reattachment fails")
        transient.release()
        check(!transient.needsRestore && attempts == 2 && shows == 1, "retry only the failed cursor operation")

        let device = TestInput(CGRect(x: -1440, y: -200, width: 1440, height: 900))
        let sharing = Sharing(device: device)
        var sent: [Frame] = []
        sharing.connect(controller: true) { sent.append($0) }
        defer { sharing.disconnect() }
        sharing.enable()
        sharing.receive(Frame(.arm, 0))
        func accept() {
            check(wait(2) {
                if sharing.phase == .local { device.physical(.mouseMoved, point: CGPoint(x: -1, y: 200), x: 3) }
                return sharing.phase == .requesting
            } && !device.cursorCaptured, "pointer stays local until peer accepts")
            let token = sent.last!.sequence & 0xffffffff00000000
            sharing.receive(Frame(.accept, token))
        }
        device.captureResult = .failed
        accept()
        check(sharing.phase == .local && !device.cursorCaptured && sent.last?.kind == .leave,
              "capture failure cancels the peer handoff")
        device.captureResult = .waitingForFocus
        accept()
        sharing.receive(Frame(.disarm, 0))
        device.captureResult = .captured
        check(!wait(0.1) { device.cursorCaptured } && device.captures == 0, "late focus cannot steal cursor after disarm")
        sharing.receive(Frame(.arm, 0))
        device.captureResult = .waitingForFocus
        accept()
        device.captureResult = .captured
        check(wait(1) { sharing.phase == .controlling && device.cursorCaptured }, "delayed foreground capture")
        check(device.physical(.mouseMoved, x: 17, y: 5) && wait(1) { sent.last?.kind == .move }
              && InputWord(raw: sent.last!.sequence).a == 17 && device.cursorCaptured,
              "relative motion forwarded while local cursor remains captured")
        device.physical(.tapDisabledByTimeout)
        check(!sharing.armed && device.releases == 1 && !device.cursorCaptured && device.cursor.x == -4,
              "tap timeout restores selected external display cursor")
        sharing.enable()
        accept()
        device.focused = false
        check(wait(1) { sharing.phase == .local } && device.captures == device.releases && sent.last?.kind == .leave,
              "losing foreground returns control without another input event")
        device.focused = true
        accept()
        device.displays.removeAll()
        sharing.refreshDisplays()
        check(!sharing.armed && !device.cursorCaptured && device.captures == device.releases,
              "unplugged display cannot strand controller cursor")
    }

    static func sharing(_ invitation: Invitation) {
        let keyboard = TestInput(CGRect(x: 0, y: 0, width: 1440, height: 900))
        let desktop = TestInput(CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let controller = Sharing(device: keyboard), receiver = Sharing(device: desktop)
        let host = Probe(sharing: controller), peer = Probe(sharing: receiver)
        defer { host.stop(); peer.stop() }
        host.start(.listen, invitation: invitation, p2p: false)
        peer.start(.browse, invitation: invitation, p2p: false)
        check(wait(15) { controller.connected && receiver.connected }, "sharing over authenticated Bonjour session")
        controller.enable()
        check(wait(2) { receiver.peerArmed }, "controller consent delivered")
        check(!keyboard.physical(.keyDown, key: 12) && desktop.posted.isEmpty, "local keys pass with one-sided consent")
        let edge = CGPoint(x: keyboard.bounds.maxX - 1, y: 450)
        keyboard.physical(.mouseMoved, point: edge, x: 4)
        check(controller.phase == .local, "edge stays local before receiver consents")
        receiver.enable()
        check(wait(2) { controller.peerArmed }, "receiver consent delivered")

        func enter() {
            // Repeated deliberate pushes also exercise the short post-return cooldown.
            check(wait(3) {
                if controller.phase == .local { keyboard.physical(.mouseMoved, point: edge, x: 4) }
                return controller.phase == .controlling && receiver.phase == .receiving
            }, "confirmed edge handoff")
        }
        enter()
        check(keyboard.cursorCaptured && !desktop.cursorCaptured && desktop.captures == 0,
              "only the controller captures its pointer")
        check(desktop.cursor.x == 3 && abs(desktop.cursor.y - 720) < 2, "entry point mapped between display sizes")
        let consumed = keyboard.physical(.leftMouseDown)
        keyboard.physical(.leftMouseDragged, x: 81, y: 7)
        keyboard.physical(.leftMouseUp)
        keyboard.physical(.scrollWheel)
        keyboard.physical(.keyDown, key: 8, flags: .maskShift)
        keyboard.physical(.keyUp, key: 8)
        check(wait(2) { desktop.posted.count == 6 } && consumed, "remote events delivered and local input suppressed")
        check(desktop.posted.map { $0.type } == [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel, .keyDown, .keyUp],
              "movement flushed before button up and key order preserved")
        check(desktop.posted[1].location.x == 84 && desktop.posted[4].flags.contains(.maskShift), "drag coordinates and modifier flags")
        keyboard.physical(.mouseMoved, x: -100)
        check(wait(2) { controller.phase == .local && receiver.phase == .local }, "shared edge returns control")
        check(keyboard.cursor.x == 1436 && !keyboard.cursorCaptured && !keyboard.physical(.keyDown, key: 8), "local cursor restored and typing passes through")

        enter()
        keyboard.physical(.leftMouseDown)
        keyboard.physical(.keyDown, key: 12)
        check(keyboard.physical(.keyDown, key: 53, flags: [.maskControl, .maskAlternate]), "emergency shortcut intercepted")
        check(!controller.armed && controller.phase == .local && !keyboard.cursorCaptured && !keyboard.physical(.keyDown, key: 8), "local recovery without network acknowledgement")
        check(wait(2) { !receiver.peerArmed && receiver.phase == .local }, "remote emergency cleanup")
        check(desktop.posted.suffix(2).map { $0.type } == [.keyUp, .leftMouseUp], "emergency releases held inputs")

        controller.enable()
        check(wait(2) { receiver.peerArmed }, "explicit re-arm")
        enter()
        let beforeSecure = desktop.posted.count
        desktop.secureInput = true
        keyboard.physical(.keyDown, key: 12)
        check(wait(2) { !receiver.armed && controller.phase == .local } && desktop.posted.count == beforeSecure,
              "secure input refuses remote key and returns control")
        desktop.secureInput = false
        receiver.enable()
        check(wait(2) { controller.peerArmed }, "receiver re-armed after secure input")
        enter()
        desktop.permitted = false
        check(wait(2) { !receiver.armed && controller.phase == .local }, "permission loss disarms and restores controller")
        desktop.permitted = true
        receiver.enable()
        check(wait(2) { controller.peerArmed }, "receiver re-armed after permission restore")
        enter()
        keyboard.physical(.leftMouseDown)
        keyboard.physical(.keyDown, key: 12)
        check(wait(2) { desktop.posted.last?.type == .keyDown }, "remote key and button held")
        host.stop()
        check(!keyboard.cursorCaptured && keyboard.captures == keyboard.releases && desktop.captures == 0,
              "disconnect restores pointer and balances all handoffs")
        check(wait(3) { !receiver.connected && !receiver.armed && receiver.phase == .local }, "peer loss disarms receiver")
        check(desktop.posted.suffix(2).map { $0.type } == [.keyUp, .leftMouseUp], "disconnect releases held inputs")
        for e in Edge.allCases {
            let p = e.entry(49151, in: keyboard.bounds)
            check(abs(Int(e.fraction(p, in: keyboard.bounds)) - 49151) < 2, "coordinate mapping " + e.title)
        }
    }
}

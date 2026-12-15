import AppKit
import Foundation

// This adapter takes synthetic events directly to the production event handler.
// It neither monitors nor posts to the desktop.
final class TestInput: InputDevice {
    let bounds: CGRect
    var displays: [Monitor] = []
    var sessionActive = true
    var secureInput = false
    var permitted = true
    var keysHeld = false
    var posted: [CGEvent] = []
    var bindings: [String: Any] = [:]
    func desktopBinding(_ action: DesktopStep) -> DesktopBinding? { DesktopBinding.resolve(action, in: bindings) }
    var highlights = 0
    var highlight = PointerHighlightMode.off
    var highlighted: Bool { highlight != .off }
    func highlightPointer(_ mode: PointerHighlightMode) {
        highlight = mode
        if highlighted { highlights += 1 }
    }
    var cursor = CGPoint.zero
    var allowCapture = true
    var cursorCaptured = false
    var captures = 0, releases = 0
    var swipe: ((DesktopStep) -> Void)?
    func captureCursor(on bounds: CGRect, onStep: ((DesktopStep) -> Void)?) -> Bool {
        guard allowCapture else { return false }
        captures += 1
        swipe = onStep
        cursor = PointerSurface.anchor(in: bounds)
        cursorCaptured = true
        return true
    }
    func releaseCursor() {
        if captures > releases { releases += 1 }
        swipe = nil
        cursorCaptured = false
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
    static func desktopGestures() {
        var swipe = DesktopSwipe()
        func points(_ count: Int, _ x: Double, _ y: Double = 0.5) -> [CGPoint] {
            (0..<count).map { CGPoint(x: x + Double($0) * 0.04, y: y) }
        }
        check(swipe.update(points(2, 0.8)) == nil && swipe.update(points(2, 0.2)) == nil,
              "two-finger scroll is not a desktop swipe")
        check(swipe.update(points(3, 0.6)) == nil && swipe.update(points(3, 0.56)) == nil
              && swipe.update(points(3, 0.38)) == .next && swipe.update(points(3, 0.2)) == nil,
              "three-finger left swipe fires once after threshold")
        _ = swipe.update([])
        check(swipe.update(points(3, 0.6)) == nil && swipe.update(points(4, 0.25)) == nil
              && swipe.update(points(4, 0.45)) == .previous,
              "finger-count changes reset origin and four-finger right moves back")
        _ = swipe.update([])
        check(swipe.update(points(4, 0.5)) == nil && swipe.update(points(4, 0.49, 0.8)) == .missionControl
              && swipe.update(points(4, 0.2, 0.8)) == nil, "upward swipe opens Mission Control once")
        var scroll = DesktopScroll()
        check(scroll.update(x: 90, y: 0, control: false, began: true, momentum: false, time: 1) == .pass
              && scroll.update(x: 1, y: 70, control: true, began: true, momentum: false, time: 2) == .pass,
              "normal horizontal scrolling and control-vertical scrolling pass through")
        check(scroll.update(x: -20, y: 1, control: true, began: true, momentum: false, time: 3) == .consume
              && scroll.update(x: -24, y: 0, control: true, began: false, momentum: false, time: 3.1) == .step(.next)
              && scroll.update(x: -58, y: 0, control: true, began: false, momentum: false, time: 3.2) == .consume
              && scroll.update(x: -64, y: 0, control: false, began: false, momentum: true, time: 3.4) == .consume
              && scroll.update(x: 82, y: 0, control: true, began: true, momentum: false, time: 3.5) == .step(.previous),
              "control scroll emits one step per gesture and suppresses its momentum")
    }

    static func cursorLifecycle() {
        var jump = ParkingJump(from: CGPoint(x: 1631, y: -540), to: CGPoint(x: 672, y: -1004))
        check(!jump.matches(x: 9, y: 2) && jump.matches(x: -958, y: -461)
              && !jump.matches(x: -958, y: -461), "filter one parking jump, not ordinary pointer motion")
        let landing = Monitor(id: "landing", name: "Landing", bounds: CGRect(x: -288, y: -1080, width: 1920, height: 1080), scale: 1)
        for edge in Edge.allCases {
            let port = ScreenPort([landing], selected: "", edge: edge)!
            let boundary = port.entry(32000, inset: 0)!
            var bounce = ReturnGuard()
            check(!bounce.allowsReturn(at: boundary, from: port, now: 50)
                  && !bounce.allowsReturn(at: boundary, from: port, now: 50.25)
                  && bounce.allowsReturn(at: boundary, from: port, now: 50.45),
                  "first motion cannot bounce back, sustained return works " + edge.title)
            var deliberate = ReturnGuard()
            _ = deliberate.allowsReturn(at: port.entry(32000, inset: 40)!, from: port, now: 50)
            check(deliberate.allowsReturn(at: boundary, from: port, now: 50.01),
                  "deliberate reversal after moving inside " + edge.title)
        }
        let transientDevice = TestInput(CGRect(x: 0, y: 0, width: 1280, height: 800))
        let recovery = Sharing(device: transientDevice)
        recovery.canRecover = { true }
        recovery.connect(controller: true) { _ in }
        transientDevice.secureInput = true
        recovery.enable()
        check(recovery.recovering && transientDevice.handler == nil, "connection during secure input waits without a tap")
        transientDevice.sessionActive = false
        check(!wait(1.3) { recovery.armed } && recovery.recovering && transientDevice.handler == nil, "lock during secure input waits without resuming")
        transientDevice.sessionActive = true
        recovery.enable()
        transientDevice.permitted = false
        check(wait(1) { !recovery.requested }, "permission loss cancels recovery")
        transientDevice.permitted = true
        recovery.enable()
        recovery.disconnect()
        transientDevice.secureInput = false
        check(!recovery.requested && transientDevice.handler == nil, "disconnect cancels recovery without keeping a tap")
        recovery.connect(controller: true) { _ in }
        recovery.enable()
        transientDevice.physical(.tapDisabledByUserInput)
        check(!recovery.requested, "user-disabled input monitoring stays off")
        recovery.disconnect()
        transientDevice.keysHeld = true
        recovery.connect(controller: true) { _ in }
        recovery.enable(automatic: true)
        check(recovery.recovering && transientDevice.handler == nil, "trusted reconnect waits for held keys")
        transientDevice.keysHeld = false
        check(wait(3) { recovery.armed }, "reconnect arms after held keys are released")
        recovery.disconnect()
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
        sharing.relayTrackpad = false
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
        device.allowCapture = false
        accept()
        check(sharing.phase == .local && !device.cursorCaptured && sent.last?.kind == .leave,
              "capture failure cancels the peer handoff")
        device.allowCapture = true
        accept()
        check(sharing.phase == .controlling && device.cursorCaptured && device.swipe == nil,
              "background handoff works without a swipe handler after opting out")
        let beforeLocate = sent.count
        sharing.locatePointer()
        check(sent.count == beforeLocate && !device.highlighted, "old peer never receives an unknown locator frame")
        check(device.bounds.contains(device.cursor) && device.cursor.x < 0 && device.cursor.y < 0,
              "cursor stays inside selected negative-coordinate display")
        let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                             wheel1: 0, wheel2: 86, wheel3: 0)!
        scroll.flags = .maskControl
        scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        let beforeScroll = sent.count
        check(device.handler?(.scrollWheel, scroll) == true && sent.count == beforeScroll + 2
              && sent.suffix(2).allSatisfy { $0.kind == .key && InputWord(raw: $0.sequence).flags.contains(.maskControl) }
              && sent.suffix(2).map { InputWord(raw: $0.sequence).b } == [1, 0],
              "continuous control scroll becomes a balanced remote shortcut")
        check(device.physical(.mouseMoved, x: 17, y: 5) && wait(1) { sent.last?.kind == .move }
              && InputWord(raw: sent.last!.sequence).a == 17 && device.cursorCaptured,
              "relative motion forwarded while local cursor remains captured")
        device.physical(.tapDisabledByTimeout)
        check(!sharing.armed && device.releases == 1 && !device.cursorCaptured && device.cursor.x == -4,
              "tap timeout restores selected external display cursor")
        sharing.enable()
        accept()
        check(!wait(0.35) { sharing.phase != .controlling }, "controller stays active without foreground focus")
        device.cursorCaptured = false
        check(wait(1) { sharing.phase == .local } && sent.last?.kind == .leave,
              "losing the pointer anchor still returns control")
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
        check(desktop.cursor.x == 24 && abs(desktop.cursor.y - 720) < 2, "entry point mapped inside remote display")
        let gesture = keyboard.swipe
        check(gesture != nil && desktop.swipe == nil, "only the confirmed controller installs a gesture handler")
        gesture?(.next)
        gesture?(.previous)
        gesture?(.missionControl)
        check(wait(2) { desktop.posted.count == 12 }
              && desktop.posted.filter { $0.type == .keyDown }.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [124, 123, 126]
              && desktop.posted.filter { $0.type == .keyDown }.allSatisfy { $0.flags.contains([.maskControl, .maskNumericPad]) }
              && desktop.posted.last?.flags == [] && keyboard.posted.isEmpty,
              "receiver applies horizontal and Mission Control gestures with balanced shortcuts")
        desktop.bindings["79"] = ["enabled": false]
        gesture?(.previous)
        check(wait(2) { controller.message.contains("快捷键关闭") } && desktop.posted.count == 12,
              "disabled receiver shortcut reported without posting keys")
        let nonControlShortcut = ["enabled": true, "value": ["type": "standard",
            "parameters": [65535, 15, CGEventFlags.maskCommand.rawValue]]] as [String: Any]
        desktop.bindings = ["79": nonControlShortcut, "81": nonControlShortcut]
        receiver.receive(Frame(.key, InputWord.make(59, 3, flags: .maskControl)))
        desktop.posted.removeAll()
        let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                             wheel1: 0, wheel2: 86, wheel3: 0)!
        scroll.flags = .maskControl
        scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        check(keyboard.handler?(.scrollWheel, scroll) == true && wait(2) { desktop.posted.count == 6 }
              && desktop.posted.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [59, 55, 15, 15, 55, 59]
              && desktop.posted.last?.flags == .maskControl,
              "Control scroll capability and origin travel over Bonjour to a custom receiver shortcut")
        receiver.receive(Frame(.key, InputWord.make(59, 2)))
        check(desktop.posted.last?.flags == [], "forwarded Control releases normally after the shortcut")
        desktop.bindings.removeAll()
        desktop.posted.removeAll()
        let consumed = keyboard.physical(.leftMouseDown)
        keyboard.physical(.leftMouseDragged, x: 81, y: 7)
        keyboard.physical(.leftMouseUp)
        keyboard.physical(.scrollWheel)
        keyboard.physical(.keyDown, key: 8, flags: .maskShift)
        keyboard.physical(.keyUp, key: 8)
        check(wait(2) { desktop.posted.count == 6 } && consumed, "remote events delivered and local input suppressed")
        check(desktop.posted.map { $0.type } == [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel, .keyDown, .keyUp],
              "movement flushed before button up and key order preserved")
        check(desktop.posted[1].location.x == 105 && desktop.posted[4].flags.contains(.maskShift), "drag coordinates and modifier flags")
        keyboard.physical(.mouseMoved, x: -120)
        check(wait(2) { controller.phase == .local && receiver.phase == .local }, "shared edge returns control")
        let postedBefore = desktop.posted.count
        gesture?(.next)
        check(keyboard.swipe == nil && !wait(0.12) { desktop.posted.count != postedBefore },
              "late swipe after return does not change desktop")
        check(keyboard.cursor.x == 1436 && !keyboard.cursorCaptured && !keyboard.physical(.keyDown, key: 8), "local cursor restored and typing passes through")

        enter()
        gesture?(.previous)
        check(!wait(0.1) { desktop.posted.count != postedBefore }, "obsolete gesture cannot control a new handoff")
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

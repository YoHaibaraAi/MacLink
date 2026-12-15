import AppKit
import Carbon

private final class TestRecoveryShortcuts: RecoveryShortcuts {
    var keys: [RecoveryShortcut] = []
    var callback: (() -> Void)?
    var available = true

    func start(_ shortcuts: [RecoveryShortcut], onPress: @escaping () -> Void) -> Bool {
        stop()
        guard available else { return false }
        keys = shortcuts
        callback = onPress
        return true
    }
    func stop() { keys = []; callback = nil }
    func press(_ key: RecoveryShortcut) {
        if keys.contains(key) { callback?() }
    }
}

extension Smoke {
    static func safetyTransitions() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let a = TestInput(bounds), b = TestInput(bounds)
        let shortcuts = TestRecoveryShortcuts()
        let host = Sharing(device: a, recoveryShortcuts: shortcuts)
        let peer = Sharing(device: b)
        var motionSent = 0, pauses = 0
        host.onPause = { pauses += 1 }
        host.canRecover = { true }
        host.connect(controller: true) { [weak peer] frame in
            if frame.kind == .move { motionSent += 1 }
            peer?.receive(frame)
        }
        peer.connect(controller: false) { [weak host] in host?.receive($0) }
        defer { host.disconnect(); peer.disconnect() }
        func enter() {
            a.sessionActive = true
            b.sessionActive = true
            if host.recovering {
                check(wait(3) { host.armed && host.phase == .local }, "unlocked controller resumes locally")
            } else {
                host.enable()
            }
            peer.enable()
            host.switchToPeer()
            check(host.phase == .controlling && peer.phase == .receiving, "safety test established handoff")
        }

        enter()
        b.sessionActive = false
        peer.receive(Frame(.move, InputWord.make(10, 30)))
        check(!peer.requested && !a.cursorCaptured && b.posted.isEmpty,
              "inactive receiver refuses motion immediately, before watchdog")
        enter()
        a.physical(.leftMouseDown)
        b.sessionActive = false
        peer.receive(Frame(.move, InputWord.make(15, 0)))
        check(!peer.armed && b.posted.map { $0.type } == [.leftMouseDown, .leftMouseUp],
              "inactive receiver releases the button without posting a drag")
        enter()
        a.sessionActive = false
        check(!a.physical(.mouseMoved, x: 12) && !host.armed && peer.phase == .local && motionSent == 0,
              "inactive controller immediately aborts motion and releases peer")
        enter()
        a.physical(.mouseMoved, x: 10)
        a.sessionActive = false
        check(wait(0.15) { !host.armed } && motionSent == 0 && peer.phase == .local,
              "queued controller motion is revalidated at flush")

        enter()
        host.setSleeping(true)
        check(!host.armed && host.recovering && a.handler == nil && !a.cursorCaptured && !peer.peerArmed,
              "display sleep immediately stops sharing and releases control")
        check(!wait(1.4) { host.armed }, "a sleeping display never auto-arms even if the session is active")
        a.keysHeld = true
        host.setSleeping(false)
        check(!wait(1.5) { host.armed }, "wake waits for the user to release keys")
        a.keysHeld = false
        check(wait(3) { host.armed && peer.peerArmed } && host.phase == .local && !a.cursorCaptured,
              "wake resumes locally after stable input")
        host.setSleeping(true)
        shortcuts.press(.standard)
        host.setSleeping(false)
        check(!host.requested && !wait(1.5) { host.armed }, "emergency cancellation survives wake")
        enter()
        let priorPauses = pauses
        a.secureInput = true
        a.physical(.mouseMoved, x: 1)
        check(host.recovering && a.handler == nil && shortcuts.keys == [.standard]
              && RecoveryShortcut.standard.carbonModifiers == UInt32(controlKey | optionKey),
              "secure pause registers only the emergency hotkey and stops input")
        shortcuts.press(.standard)
        a.secureInput = false
        check(!host.requested && pauses == priorPauses + 1 && shortcuts.callback == nil
              && !wait(1.6) { host.armed }, "emergency during secure pause cancels automatic recovery")

        host.enable()
        a.physical(.tapDisabledByTimeout)
        host.escapeKey = 40
        host.escapeModifiers = [.maskControl, .maskShift]
        let custom = RecoveryShortcut(key: 40, modifiers: [.maskControl, .maskShift])
        check(shortcuts.keys == [.standard, custom] && a.handler == nil
              && custom.carbonModifiers == UInt32(controlKey | shiftKey), "custom emergency binding refreshes during recovery")
        shortcuts.press(custom)
        check(!host.requested && pauses == priorPauses + 2 && shortcuts.keys.isEmpty,
              "custom emergency cancels recovery after tap timeout")

        a.secureInput = true
        host.enable()
        let stale = shortcuts.callback
        a.secureInput = false
        check(wait(3) { host.armed } && shortcuts.keys.isEmpty, "normal recovery removes temporary shortcuts")
        stale?()
        check(host.armed, "expired recovery callback cannot disable active input")
        shortcuts.available = false
        a.secureInput = true
        a.physical(.mouseMoved)
        check(!host.requested && !peer.peerArmed && a.handler == nil
              && host.message.contains("手动启用") && pauses == priorPauses + 3,
              "hotkey registration failure leaves sharing paused for manual restart")
    }
}

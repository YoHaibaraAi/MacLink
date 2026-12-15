import AppKit
import Foundation

final class MemoryPairStore: PairStore {
    var record: PairRecord?
    func load() throws -> PairRecord? { record }
    func save(_ pair: PairRecord) throws { record = pair }
    func delete() throws { record = nil }
}

extension Smoke {
    static func savedSharingChoices() {
        let name = "test.maclink.preferences." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MemoryPairStore()
        let device = TestInput(CGRect(x: 0, y: 0, width: 1440, height: 900))
        let sharing = Sharing(device: device)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        defaults.set(false, forKey: "autoShare")
        defaults.set(false, forKey: "clipboard")
        defaults.set(false, forKey: "resume")
        let saved = Companion(sharing: sharing, store: store, preferences: defaults, textSync: TextSync(board: board))
        check(!saved.autoShare && !saved.clipboard && !defaults.bool(forKey: "resume"),
              "existing opt-outs and paused state override new defaults")
        check(saved.sharing.relayTrackpad && defaults.persistentDomain(forName: name)?["relayTrackpad"] == nil,
              "upgrade enables swipes without writing an explicit choice")
        saved.sharing.pointerHighlight = .persistent
        saved.sharing.relayTrackpad = false
        let reopened = Companion(sharing: Sharing(device: device), store: store, preferences: defaults,
                                 textSync: TextSync(board: board))
        check(reopened.sharing.pointerHighlight == .persistent, "persistent pointer mode survives relaunch")
        check(!reopened.sharing.relayTrackpad, "explicit swipe opt-out survives relaunch")
        reopened.sharing.relayTrackpad = true
        check(defaults.persistentDomain(forName: name)?["relayTrackpad"] as? Bool == true,
              "re-enabling swipes saves the choice")
    }

    static func screens() {
        let main = Monitor(id: "main", name: "Main", bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let external = Monitor(id: "external", name: "External", bounds: CGRect(x: 1440, y: -200, width: 1920, height: 1080), scale: 1)
        let layout = [main, external]
        let auto = ScreenPort(layout, selected: "", edge: .right)!
        check(auto.monitor == external && auto.spans.count == 1, "right edge automatically uses farthest external display")
        let manual = ScreenPort(layout, selected: main.id, edge: .right)!
        check(!manual.usable(CGPoint(x: 1439, y: 500)) && manual.usable(CGPoint(x: 1439, y: 895)), "shared seam blocked and exposed segment usable")
        check(ScreenPort.at(CGPoint(x: 1439, y: 500), in: layout, selected: "", edge: .right) == nil
              && ScreenPort.at(CGPoint(x: 1439, y: 895), in: layout, selected: "", edge: .right)?.monitor == main,
              "auto mode respects partial seams and exposed ends")
        stackedDisplays(main)
        check(manual.entry(20000)!.y >= 880, "return projects to available edge")
        check(layout.move(from: CGPoint(x: 1430, y: 250), dx: 40, dy: 0) == CGPoint(x: 1470, y: 250), "remote cursor traverses attached monitor")
        check(layout.move(from: CGPoint(x: 1430, y: 898), dx: 40, dy: 0).x == 1439, "cursor cannot jump across desktop gaps")
        let device = TestInput(main.bounds)
        device.displays = layout
        let sharing = Sharing(device: device)
        sharing.selectedDisplay = external.id
        sharing.connect(controller: true) { _ in }
        sharing.enable()
        device.displays = [external, main]
        sharing.refreshDisplays()
        check(sharing.armed && sharing.selectedDisplay == external.id, "enumeration order alone does not interrupt sharing")
        device.displays = [main]
        sharing.refreshDisplays()
        check(!sharing.armed && sharing.selectedDisplay.isEmpty && sharing.displays == [main], "unplug disarms and falls back to automatic selection")
        sharing.disconnect()
    }

    static func stackedDisplays(_ main: Monitor) {
        let upper = Monitor(id: "upper", name: "Upper", bounds: CGRect(x: -288, y: -1080, width: 1920, height: 1080), scale: 1)
        let screens = [main, upper]
        let lowerEdge = CGPoint(x: 1439, y: 450), upperEdge = CGPoint(x: 1631, y: -540)
        check(ScreenPort.exposed(screens, selected: "", edge: .right).map { $0.monitor } == screens,
              "both stacked right edges are visible in automatic mode")
        check(ScreenPort.at(lowerEdge, in: screens, selected: upper.id, edge: .right) == nil
              && ScreenPort.at(upperEdge, in: screens, selected: upper.id, edge: .right)?.monitor == upper,
              "explicit display selection still limits the entry edge")
        check(ScreenPort.at(CGPoint(x: 720, y: 0), in: screens, selected: "", edge: .top) == nil
              && ScreenPort.at(CGPoint(x: 720, y: -1), in: screens, selected: "", edge: .bottom) == nil,
              "the vertical seam stays local in either direction")
        let a = TestInput(main.bounds), b = TestInput(main.bounds)
        a.displays = screens
        b.displays = screens
        let host = Sharing(device: a), peer = Sharing(device: b)
        var log: [String] = []
        host.note = { log.append($0) }
        host.connect(controller: true) { [weak peer] frame in peer?.receive(frame) }
        peer.connect(controller: false) { [weak host] frame in host?.receive(frame) }
        defer { host.disconnect(); peer.disconnect() }
        host.enable()
        host.switchToPeer()
        check(host.phase == .local && !a.cursorCaptured, "button cannot bypass peer consent")
        peer.enable()
        let locateFlags: CGEventFlags = [.maskControl, .maskAlternate]
        check(a.physical(.keyDown, key: 37, flags: locateFlags) && a.physical(.keyUp, key: 37)
              && a.highlights == 1 && b.highlights == 0, "locator targets only the local pointer before handoff")
        check(!a.physical(.keyDown, key: 37) && !a.physical(.keyUp, key: 37), "plain L is unaffected")
        host.delayMS = 100
        for (point, screen) in [(lowerEdge, main), (upperEdge, upper)] {
            check(wait(2) {
                if host.phase == .local { a.physical(.mouseMoved, point: point, x: 6) }
                return host.phase == .controlling && peer.phase == .receiving
            } && screen.bounds.contains(a.cursor), "automatic handoff from stacked screen " + screen.id)
            let prior = b.posted.count
            check(!a.highlighted && b.highlighted, "entry highlights only the receiving screen")
            let count = b.highlights
            peer.receive(Frame(.locatePointer, 0))
            check(b.highlights == count, "receiver rejects a stale pointer token")
            check(a.physical(.keyDown, key: 37, flags: locateFlags) && a.physical(.keyUp, key: 37)
                  && b.highlights == count + 1 && b.posted.count == prior && !a.highlighted,
                  "locator shortcut reaches the active peer without typing L")
            a.physical(.mouseMoved, x: -960, y: -200)
            check(wait(1) { b.posted.count > prior } && host.phase == .controlling && peer.phase == .receiving,
                  "initial reverse jump stays on peer from " + screen.id)
            a.physical(.mouseMoved, x: 50)
            check(wait(1) { b.posted.count > prior + 1 }, "pointer can move inward immediately")
            a.physical(.mouseMoved, x: -60)
            check(wait(1) { host.phase == .local && peer.phase == .local }
                  && screen.bounds.contains(a.cursor), "returns to originating screen " + screen.id)
            check(a.highlighted && !b.highlighted, "return highlights only the originating screen")
        }
        host.pointerHighlight = .off
        a.keysHeld = true
        host.switchToPeer()
        check(host.phase == .local, "button refuses a handoff with held input")
        a.keysHeld = false
        host.switchToPeer()
        check(host.phase == .controlling && peer.phase == .receiving
              && log.contains { $0.contains("按钮跨屏") }, "button uses the verified handoff path")
        check(!b.highlighted, "automatic highlight can be disabled")
        host.locatePointer()
        check(b.highlighted, "manual location still works when automatic highlighting is off")
        host.pointerHighlight = .persistent
        check(b.highlight == .persistent && !a.highlighted, "persistent locator moves to the active peer")
        host.locatePointer()
        check(b.highlight == .persistent, "manual location keeps persistent mode")
        // Land on the upper display, move down to the inset display, then return from its left edge.
        a.physical(.mouseMoved, x: 400, y: 800)
        check(wait(1) { b.posted.last.map { main.bounds.contains($0.location) } == true },
              "remote pointer moves through the native vertical seam")
        a.physical(.mouseMoved, x: -200)
        check(wait(1) { host.phase == .local && peer.phase == .local } && !a.cursorCaptured,
              "return from the inset remote screen releases the pointer")
        check(a.highlight == .persistent && !b.highlighted, "persistent locator follows return")
        host.disable()
        check(!a.highlighted && !b.highlighted, "pause hides the persistent locator")
        host.enable()
        check(a.highlight == .persistent, "persistent locator returns on enable")
        host.switchToPeer()
        check(!a.highlighted && b.highlight == .persistent, "persistent mode follows a new handoff automatically")
        host.pointerHighlight = .off
        check(!a.highlighted && !b.highlighted, "manual-only mode immediately dismisses the remote ring")
    }

    static func pairing() {
        let a = TestInput(CGRect(x: 0, y: 0, width: 1440, height: 900))
        let b = TestInput(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let external = Monitor(id: "external", name: "External", bounds: CGRect(x: -1600, y: -200, width: 1600, height: 1200), scale: 2)
        b.displays.append(external)
        let first = Probe(sharing: Sharing(device: a)), second = Probe(sharing: Sharing(device: b))
        let aStore = MemoryPairStore(), bStore = MemoryPairStore()
        let suiteA = "test.maclink." + UUID().uuidString
        let suiteB = "test.maclink." + UUID().uuidString
        let prefA = UserDefaults(suiteName: suiteA)!, prefB = UserDefaults(suiteName: suiteB)!
        let boardA = NSPasteboard.withUniqueName(), boardB = NSPasteboard.withUniqueName()
        let host = Companion(sharing: first.sharing, store: aStore, preferences: prefA, textSync: TextSync(board: boardA))
        let peer = Companion(sharing: second.sharing, store: bStore, preferences: prefB, textSync: TextSync(board: boardB))
        first.configure(host)
        second.configure(peer)
        defer {
            first.stop(); second.stop()
            boardA.releaseGlobally(); boardB.releaseGlobally()
            prefA.removePersistentDomain(forName: suiteA); prefB.removePersistentDomain(forName: suiteB)
        }
        let invitation = Invitation(Invitation.generate())!
        check(host.autoShare && peer.autoShare && host.clipboard && peer.clipboard && host.autoConnect && peer.autoConnect,
              "new installations default to reconnect, sharing and plain text sync")
        check(host.sharing.relayTrackpad && peer.sharing.relayTrackpad, "new installations enable desktop swipes")
        boardA.clearContents(); boardA.setString("before pairing", forType: .string)
        boardB.clearContents(); boardB.setString("keep local", forType: .string)
        first.start(.listen, invitation: invitation, p2p: false)
        second.start(.browse, invitation: invitation, p2p: false)
        check(wait(12) { host.code.count == 6 && peer.code == host.code }, "fresh two-sided pairing code")
        host.confirm()
        host.syncClipboard()
        check(!first.sharing.armed && !second.sharing.armed && boardB.string(forType: .string) == "keep local",
              "no sharing or clipboard transfer before mutual confirmation")
        check(!first.sharing.connected && !second.sharing.connected && aStore.record == nil, "one confirmation cannot authorize control")
        peer.confirm()
        check(wait(5) { host.verified && peer.verified && host.profile?.monitors.count == 2 }, "confirmed pairing exchanges actual monitor metadata")
        check(aStore.record?.secret == bStore.record?.secret && aStore.record?.secret.count == 32, "independent persistent shared secret")
        check(wait(3) { first.sharing.armed && second.sharing.armed && first.sharing.peerArmed && second.sharing.peerArmed },
              "both sides automatically armed after mutual confirmation")
        check(boardB.string(forType: .string) == "keep local", "pre-pairing clipboard stays local")
        boardA.clearContents(); boardA.setString("first after sharing", forType: .string)
        host.syncClipboard()
        check(wait(2) { boardB.string(forType: .string) == "first after sharing" },
              "first copy before the initial service timer is delivered")
        boardB.clearContents(); boardB.setString("older on B", forType: .string)
        peer.syncClipboard()
        boardA.clearContents(); boardA.setString("newer on A", forType: .string)
        check(wait(2) { boardB.string(forType: .string) == "newer on A" }
              && boardA.string(forType: .string) == "newer on A",
              "late clipboard update yields to unpolled local text over authenticated transport")
        boardA.clearContents(); boardA.setString("copy A", forType: .string)
        boardB.clearContents(); boardB.setString("copy B", forType: .string)
        host.syncClipboard(); peer.syncClipboard()
        check(wait(2) { boardB.string(forType: .string) == "copy A" }
              && !wait(0.15) { boardA.string(forType: .string) != "copy A" },
              "concurrent network messages do not swap the two clipboards")
        first.sharing.disable()
        second.sharing.disable()
        check(wait(2) { !first.sharing.peerArmed && !second.sharing.peerArmed }, "both sides pause for layout changes")
        host.selectRemote(external.id)
        check(wait(2) { host.profile?.selection == external.id && second.sharing.selectedDisplay == external.id }, "controller selects remote external display")
        first.sharing.enable()
        second.sharing.enable()
        check(wait(3) { first.sharing.peerArmed && second.sharing.peerArmed }, "both sides explicitly enabled")
        let edge = CGPoint(x: 1439, y: 450)
        check(wait(3) { first.count >= 2 }, "heartbeat survives pairing")
        a.physical(.mouseMoved, point: edge, x: 4)
        a.physical(.mouseMoved, point: CGPoint(x: 1200, y: 450), x: -10)
        check(!wait(0.2) { first.sharing.phase != .local }, "moving away cancels delayed handoff")
        boardA.clearContents(); boardA.setString("before crossing", forType: .string)
        a.physical(.mouseMoved, point: edge, x: 4)
        check(wait(2) { first.sharing.phase == .controlling && b.cursor.x == -1576 }, "delayed entry on selected negative-coordinate display")
        check(boardB.string(forType: .string) == "before crossing", "pending clipboard is delivered before handoff")
        a.physical(.mouseMoved, x: -10)
        check(wait(1) { b.posted.last?.location.x == -1586 } && first.sharing.phase == .controlling,
              "small reverse motion after handoff does not trigger a return")
        a.physical(.mouseMoved, x: 40)
        check(wait(1) { b.posted.last?.location.x == -1546 }, "move into selected display before reversing")
        boardB.clearContents(); boardB.setString("before returning", forType: .string)
        a.physical(.mouseMoved, x: -80)
        check(wait(2) { first.sharing.phase == .local }, "return from external display")
        check(boardA.string(forType: .string) == "before returning", "pending clipboard is delivered before return")
        check(wait(3) {
            if first.sharing.phase == .local { a.physical(.mouseMoved, point: edge, x: 4) }
            return first.sharing.phase == .controlling
        }, "handoff before temporary input interruption")
        b.secureInput = true
        let posted = b.posted.count
        a.physical(.keyDown, key: 12)
        check(wait(2) { second.sharing.recovering && !first.sharing.peerArmed && !a.cursorCaptured }
              && b.handler == nil && b.posted.count == posted && prefB.bool(forKey: "resume"),
              "secure input stops the tap, refuses remote keys and preserves the trusted preference")
        boardA.clearContents(); boardA.setString("while suspended", forType: .string)
        host.syncClipboard(); peer.syncClipboard()
        b.keysHeld = true
        b.secureInput = false
        check(!wait(1.6) { second.sharing.armed }, "held keys prevent automatic recovery")
        b.keysHeld = false
        check(wait(3) { first.sharing.peerArmed && second.sharing.armed }
              && first.sharing.phase == .local && second.sharing.phase == .local && !a.cursorCaptured,
              "secure input recovery restores sharing without taking control")
        host.syncClipboard(); peer.syncClipboard()
        check(!wait(0.2) { boardB.string(forType: .string) == "while suspended" },
              "clipboard changes during recovery are not replayed")
        a.physical(.tapDisabledByTimeout)
        check(first.sharing.recovering && wait(2) { !second.sharing.peerArmed }
              && wait(3) { second.sharing.peerArmed && first.sharing.armed },
              "isolated input timeout recovers on an authenticated connection")
        check(first.diagnostics.contains("输入监听超时") && first.diagnostics.contains("已自动恢复")
              && second.diagnostics.contains("对端键鼠共享已暂停"), "diagnostics distinguish input interruption from disconnect")
        a.physical(.tapDisabledByTimeout)
        check(!first.sharing.requested && !prefA.bool(forKey: "resume"), "repeated timeouts stop automatic retries")
        first.sharing.enable()
        check(wait(2) { second.sharing.peerArmed && first.sharing.armed }, "manual recovery after repeated timeout")
        check(wait(2) { host.profile?.clipboard == true && peer.profile?.clipboard == true }, "clipboard flags negotiated")
        host.syncClipboard(); peer.syncClipboard()
        boardA.clearContents(); boardA.setString("文字 123", forType: .string)
        host.syncClipboard()
        check(wait(2) { boardB.string(forType: .string) == "文字 123" }, "UTF-8 clipboard transferred")
        let count = boardA.changeCount
        peer.syncClipboard()
        check(!wait(0.2) { boardA.changeCount != count }, "clipboard echo prevented")
        boardA.clearContents(); boardA.setString(String(repeating: "a", count: 65537), forType: .string)
        host.syncClipboard()
        check(!wait(0.2) { boardB.string(forType: .string) != "文字 123" }, "oversized clipboard refused")
        peer.clipboard = false
        check(wait(2) { host.profile?.clipboard == false }, "clipboard opt-out reaches peer")
        boardA.clearContents(); boardA.setString("disabled", forType: .string)
        host.syncClipboard()
        peer.clipboard = true
        check(wait(2) { host.profile?.clipboard == true }, "clipboard re-enabled")
        host.syncClipboard(); peer.syncClipboard()
        check(!wait(0.15) { boardB.string(forType: .string) != "文字 123" }, "disabled-period clipboard stays local")
        second.stop()
        check(wait(4) { !host.verified }, "session cleanup on disconnect")
        boardA.clearContents(); boardA.setString("offline", forType: .string)
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(14) { host.verified && peer.verified && first.sharing.peerArmed && second.sharing.peerArmed }, "trusted reconnect restores sharing by default after key rotation")
        host.syncClipboard(); peer.syncClipboard()
        check(!wait(0.15) { boardB.string(forType: .string) != "文字 123" }, "offline clipboard not replayed on reconnect")
        boardB.clearContents(); boardB.setString("reconnected", forType: .string)
        peer.syncClipboard()
        check(wait(2) { boardA.string(forType: .string) == "reconnected" }, "new text syncs after reconnect in reverse direction")
        if CommandLine.arguments.contains("--stress") {
            first.sharing.delayMS = 0
            for _ in 0..<30 {
                guard wait(2, until: {
                    if first.sharing.phase == .local { a.physical(.mouseMoved, point: edge, x: 4) }
                    return first.sharing.phase == .controlling
                }) else { check(false, "repeated entry"); return }
                let count = b.posted.count
                a.physical(.mouseMoved, x: 32)
                guard wait(1, until: { b.posted.count > count }) else { check(false, "repeated inward motion"); return }
                a.physical(.mouseMoved, x: -64)
                guard wait(2, until: { first.sharing.phase == .local && second.sharing.phase == .local }) else {
                    check(false, "repeated return"); return
                }
            }
            check(!a.cursorCaptured && a.captures == a.releases && b.captures == 0, "balanced pointer after 30 repeated handoff and return cycles")
            for _ in 0..<20 {
                first.stop()
                guard wait(3, until: { !peer.verified }) else { check(false, "disconnect cleanly"); return }
                first.start(.listen, invitation: Invitation(key: aStore.record!.secret), p2p: false)
                guard wait(12, until: { host.verified && peer.verified && first.sharing.peerArmed && second.sharing.peerArmed }) else {
                    check(false, "automatic discovery after restart"); return
                }
            }
            check(true, "20 automatic reconnects with trusted keys")
        }
        second.stop()
        check(wait(4) { !host.verified }, "disconnect before unplugging display")
        b.displays.removeLast()
        second.sharing.refreshDisplays()
        check(!prefB.bool(forKey: "resume") && second.sharing.selectedDisplay.isEmpty,
              "offline unplug cancels the receiver's pending resume and invalid selection")
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(12) { host.verified && peer.verified && second.sharing.peerArmed }
              && !second.sharing.armed && !first.sharing.peerArmed, "changed offline layout requires manual enable")
        second.sharing.enable()
        check(wait(2) { first.sharing.peerArmed }, "manual enable approves current layout")
        second.stop()
        check(wait(4) { !host.verified }, "disconnect before missing display notification")
        b.displays.append(external)
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(12) { host.verified && peer.verified && second.sharing.peerArmed }
              && !second.sharing.armed && !prefB.bool(forKey: "resume"),
              "reconnect rechecks layout even if display-change notification was missed")
        second.sharing.enable()
        check(wait(2) { first.sharing.peerArmed }, "resume after verifying reattached display")
        second.stop()
        check(wait(4) { !host.verified }, "disconnect before inactive login session")
        b.sessionActive = false
        peer.runServices()
        check(!wait(0.5) { !prefB.bool(forKey: "resume") }, "offline lock preserves automatic sharing")
        peer.stopServices()
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(12) { host.verified && peer.verified && second.sharing.recovering }
              && !first.sharing.peerArmed && b.handler == nil, "locked reconnect waits without monitoring input")
        b.sessionActive = true
        check(wait(3) { first.sharing.peerArmed && second.sharing.armed }, "unlock resumes the trusted connection")
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        check(!wait(1.5) { first.sharing.armed || second.sharing.armed }, "system wake waits for display wake")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check(wait(3) { first.sharing.peerArmed && second.sharing.peerArmed }, "both sides resume after display wake")
        first.sharing.escapeModifiers = [.maskControl, .maskShift]
        first.sharing.escapeKey = 40
        check(a.physical(.keyDown, key: 40, flags: [.maskControl, .maskShift]) && !first.sharing.armed, "custom emergency shortcut")
        check(!prefA.bool(forKey: "resume"), "pause blocks automatic recovery")
        second.stop()
        check(wait(4) { !host.verified }, "disconnect after emergency")
        b.permitted = false
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(12) { host.verified && peer.verified && host.profile != nil && peer.profile != nil }
              && !first.sharing.armed && !second.sharing.armed, "emergency pause and missing permission survive reconnect")
        b.permitted = true
        peer.permissionsBecameReady()
        host.permissionsBecameReady()
        check(wait(2) { first.sharing.peerArmed } && !first.sharing.armed, "grant completes pending start without undoing emergency pause")
        first.sharing.enable()
        check(wait(2) { second.sharing.peerArmed }, "manual re-enable after emergency")
        a.secureInput = true
        check(wait(1) { first.sharing.recovering }, "watchdog pauses even without physical input")
        first.sharing.disable()
        a.secureInput = false
        check(!first.sharing.requested && !prefA.bool(forKey: "resume"), "cancelling recovery is a persistent manual pause")
        second.sharing.disable()
        second.stop()
        check(wait(4) { !host.verified }, "disconnect after manual pause")
        second.start(.browse, invitation: Invitation(key: bStore.record!.secret), p2p: false)
        check(wait(12) { host.verified && peer.verified && host.profile != nil && peer.profile != nil }
              && !first.sharing.armed && !second.sharing.armed, "manual pause persists on both sides after reconnect")
        host.forget()
        check(aStore.record == nil && !first.sharing.armed && !first.running, "forget revokes local access")
    }
}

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
    }

    static func screens() {
        let main = Monitor(id: "main", name: "Main", bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let external = Monitor(id: "external", name: "External", bounds: CGRect(x: 1440, y: -200, width: 1920, height: 1080), scale: 1)
        let layout = [main, external]
        let auto = ScreenPort(layout, selected: "", edge: .right)!
        check(auto.monitor == external && auto.spans.count == 1, "right edge automatically uses farthest external display")
        let manual = ScreenPort(layout, selected: main.id, edge: .right)!
        check(!manual.usable(CGPoint(x: 1439, y: 500)) && manual.usable(CGPoint(x: 1439, y: 895)), "shared seam blocked and exposed segment usable")
        check(manual.entry(20000)!.y >= 880, "return projects to available edge")
        check(layout.move(from: CGPoint(x: 1430, y: 250), dx: 40, dy: 0) == CGPoint(x: 1470, y: 250), "remote cursor traverses attached monitor")
        check(layout.move(from: CGPoint(x: 1430, y: 898), dx: 40, dy: 0).x == 1439, "cursor cannot jump across desktop gaps")
        let device = TestInput(main.bounds)
        device.displays = layout
        let sharing = Sharing(device: device)
        sharing.selectedDisplay = external.id
        sharing.connect(controller: true) { _ in }
        sharing.enable()
        device.displays = [main]
        sharing.refreshDisplays()
        check(!sharing.armed && sharing.selectedDisplay.isEmpty && sharing.localPort?.monitor == main, "unplug disarms and falls back to automatic selection")
        sharing.disconnect()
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
        host.syncClipboard(); peer.syncClipboard()
        check(!wait(0.15) { boardB.string(forType: .string) != "keep local" }, "pre-pairing clipboard stays local")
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
        a.physical(.mouseMoved, point: edge, x: 4)
        check(wait(2) { first.sharing.phase == .controlling && b.cursor.x == -1597 }, "delayed entry on selected negative-coordinate display")
        a.physical(.mouseMoved, x: -10)
        check(wait(2) { first.sharing.phase == .local }, "return from external display")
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
                a.physical(.mouseMoved, x: -12)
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
        first.sharing.disable()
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

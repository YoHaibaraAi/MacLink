import AppKit

extension Smoke {
    static func reconnectChoices() {
        // Both peers belong to this test. No login keychain, real input or
        // general pasteboard is touched, even if automatic sharing is enabled.
        let invitation = Invitation(key: Invitation(Invitation.generate())!.key + Invitation(Invitation.generate())!.key)
        let suite = "test.maclink.reconnect." + UUID().uuidString
        let boards = [NSPasteboard.withUniqueName(), NSPasteboard.withUniqueName()]
        let prefs = [UserDefaults(suiteName: suite + ".host")!, UserDefaults(suiteName: suite + ".peer")!]
        func endpoint(_ index: Int) -> (Probe, Companion) {
            let device = TestInput(CGRect(x: 0, y: 0, width: 1440, height: 900))
            let probe = Probe(sharing: Sharing(device: device))
            let store = MemoryPairStore()
            store.record = PairRecord(name: "Smoke", secret: invitation.key, controller: index == 0)
            let companion = Companion(sharing: probe.sharing, store: store, preferences: prefs[index],
                                      textSync: TextSync(board: boards[index]))
            probe.configure(companion)
            return (probe, companion)
        }
        let (listener, host) = endpoint(0), (browser, peer) = endpoint(1)
        defer {
            listener.stop()
            browser.stop()
            boards.forEach { $0.releaseGlobally() }
            prefs[0].removePersistentDomain(forName: suite + ".host")
            prefs[1].removePersistentDomain(forName: suite + ".peer")
        }

        browser.start(.browse, invitation: invitation, p2p: false, automatic: true)
        peer.autoConnect = false
        check(!browser.running, "opt-out cancels automatic startup discovery")
        peer.autoConnect = true
        browser.start(.browse, invitation: invitation, p2p: false)
        peer.autoConnect = false
        check(browser.running, "opt-out preserves manual discovery")
        listener.start(.listen, invitation: invitation, p2p: false)
        host.autoConnect = false
        check(listener.running && wait(12) { host.verified && peer.verified },
              "manual listening and connection work with auto-connect off")
        host.autoConnect = true
        peer.autoConnect = true
        listener.stop()
        check(wait(4) { !peer.verified && browser.running }, "browser enters automatic reconnect")
        peer.autoConnect = false
        check(!browser.running, "opt-out cancels the browser retry immediately")
        host.autoConnect = true
        listener.start(.listen, invitation: invitation, p2p: false, automatic: true)
        check(!wait(0.9) { browser.running || host.verified }, "cancelled retry cannot reconnect to a returning listener")
        browser.start(.browse, invitation: invitation, p2p: false)
        check(wait(12) { host.verified && peer.verified }, "manual connection after cancelling a retry")
        browser.stop()
        check(wait(4) { !host.verified && listener.running }, "listener waits for automatic reconnect")
        host.autoConnect = false
        check(!listener.running, "opt-out also cancels a waiting listener")
        peer.autoConnect = true
        host.autoConnect = true
        listener.start(.listen, invitation: invitation, p2p: false, automatic: true)
        browser.start(.browse, invitation: invitation, p2p: false, automatic: true)
        check(wait(12) { host.verified && peer.verified }, "automatic sessions reach verification")
        host.autoConnect = false
        peer.autoConnect = false
        check(host.verified && peer.verified && listener.running && browser.running,
              "opt-out does not end a verified session")
        listener.stop()
        check(wait(4) { !browser.running && !peer.verified }, "opt-out stops the next reconnect after a live session")
    }
}

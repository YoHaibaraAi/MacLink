import Foundation
import Network

@main
enum Smoke {
    static func wait(_ seconds: Double, until predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline && !predicate() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return predicate()
    }

    static func check(_ success: Bool, _ message: String) {
        print(success ? "PASS " + message : "FAIL " + message)
        if !success { exit(1) }
    }

    static func main() throws {
        permissions()
        savedSharingChoices()
        desktopGestures()
        systemDesktopSwipes()
        cursorLifecycle()
        safetyTransitions()
        clipboardOrdering()
        let invite = Invitation(Invitation.generate())!
        check(Invitation("wrong") == nil, "invalid invitation rejected")
        let frame = Frame(.ping, 0x123456789abcdef0)
        check(Frame(frame.data)?.sequence == frame.sequence && Frame(Data([1, 1])) == nil, "v3 framing")
        screens()
        try loopback(invite)
        if CommandLine.arguments.contains("--bonjour") { bonjour(invite); sharing(invite); pairing(); reconnectChoices() }
    }

    static func permissions() {
        for bits in 0..<8 {
            let ax = bits & 1 != 0, post = bits & 2 != 0, listen = bits & 4 != 0
            let state = InputPermissions(accessibility: ax, posting: post, monitoring: listen)
            check(state.status(for: .accessibility) == (ax ? .allowed : .missing)
                  && state.status(for: .monitoring) == (listen ? .allowed : .missing)
                  && state.status(for: .postEvents) == (!ax ? .waitingForAccessibility : (post ? .allowed : .missing)),
                  "independent permission labels, combination \(bits)")
            check(state.ready == (ax && post && listen)
                  && state.needs(.accessibility) == !ax
                  && state.needs(.postEvents) == (ax && !post)
                  && state.needs(.monitoring) == !listen,
                  "permission routing and sharing gate, combination \(bits)")
        }
    }

    static func loopback(_ invitation: Invitation) throws {
        let parameters = invitation.parameters(peerToPeer: false)
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters)
        var port: NWEndpoint.Port?
        var server: ProbeSession?
        var serverCount = 0
        var clientCount = 0
        var rejected = false
        var path = ""
        listener.newConnectionHandler = { conn in
            server = ProbeSession(conn, status: { _ in }, measured: { _ in serverCount += 1 },
                                  route: { _ in }, ended: { _ in })
            server?.start()
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state { port = listener.port }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); server?.stop(); listener.stateUpdateHandler = nil }
        check(wait(5) { port != nil }, "loopback listener")
        func client(_ key: Invitation) -> ProbeSession {
            let conn = NWConnection(host: "127.0.0.1", port: port!, using: key.parameters(peerToPeer: false))
            return ProbeSession(conn, status: { _ in }, measured: { _ in clientCount += 1 },
                                route: { path = $0 }, ended: { _ in rejected = true })
        }
        let wrong = client(Invitation(Invitation.generate())!)
        wrong.start()
        check(wait(14) { rejected } && clientCount == 0 && serverCount == 0, "wrong TLS key rejected before probe data")
        wrong.stop()
        let right = client(invitation)
        right.start()
        defer { right.stop() }
        check(wait(10) { serverCount >= 3 && clientCount >= 3 }, "bidirectional authenticated heartbeat")
        check(wait(6) { path.contains("lo0") }, "measured loopback transport: " + path)
    }

    static func bonjour(_ invitation: Invitation) {
        let host = Probe()
        let peer = Probe()
        defer { host.stop(); peer.stop() }
        host.start(.listen, invitation: invitation, p2p: false)
        peer.start(.browse, invitation: invitation, p2p: false)
        let connected = wait(20) { host.count >= 3 && peer.count >= 3 }
        print((host.log + peer.log).joined(separator: "\n"))
        check(connected, "Bonjour discovery and bidirectional measurements")
        host.stop()
        check(wait(8) { peer.count == 0 && peer.route.isEmpty }, "clear measurements on disconnect")
        host.start(.listen, invitation: invitation, p2p: false)
        check(wait(20) { host.count >= 3 && peer.count >= 3 }, "automatic reconnect with same invitation")
        peer.stop()
        check(wait(8) { host.count == 0 }, "listener cleared disconnected client")
        peer.start(.browse, invitation: invitation, p2p: false)
        check(wait(20) { host.count >= 2 && peer.count >= 2 }, "discovery restart")
    }
}

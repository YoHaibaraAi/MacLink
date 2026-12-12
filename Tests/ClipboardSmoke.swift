import AppKit

extension Smoke {
    static func clipboardOrdering() {
        let left = NSPasteboard.withUniqueName(), right = NSPasteboard.withUniqueName()
        defer { left.releaseGlobally(); right.releaseGlobally() }
        let a = TextSync(board: left), b = TextSync(board: right)
        func put(_ value: String, on board: NSPasteboard) {
            board.clearContents()
            board.setString(value, forType: .string)
        }
        func fromA(active: Bool = true) -> Data {
            a.outgoing(peerEpoch: b.epoch, controller: true, active: active)!.1
        }
        func fromB(active: Bool = false) -> Data {
            b.outgoing(peerEpoch: a.epoch, controller: false, active: active)!.1
        }
        put("before consent", on: left)
        a.reset(rotate: true)
        b.reset(rotate: true)
        check(a.outgoing(peerEpoch: b.epoch, controller: true, active: true) == nil, "consent never replays old text")
        put("remote older", on: right)
        let old = fromB()
        put("local newer", on: left)
        check(a.receive(old, versioned: true, controller: true) && left.string(forType:.string) == "local newer",
              "late remote packet cannot overwrite unpolled local copy")
        let newer = fromA()
        _ = b.receive(newer, versioned: true, controller: false)
        check(right.string(forType:.string) == "local newer" && b.outgoing(peerEpoch: a.epoch, controller: false, active: true) == nil,
              "pending local copy wins on both sides without echo")
        let previous = left.changeCount
        _ = a.receive(old, versioned: true, controller: true)
        check(left.changeCount == previous, "late replay does not rewrite clipboard")
        for activeHost in [true, false] {
            put("A", on: left)
            put("B", on: right)
            let first = fromA(active: activeHost), second = fromB(active: !activeHost)
            _ = b.receive(first, versioned: true, controller: false)
            _ = a.receive(second, versioned: true, controller: true)
            let expected = activeHost ? "A" : "B"
            check(left.string(forType: .string) == expected && right.string(forType: .string) == expected,
                  "simultaneous copies converge on the controlled desktop, controller active = \(activeHost)")
        }
        put("old interval", on: left)
        let stale = fromA()
        b.reset(rotate: true)
        let prior = right.changeCount
        _ = b.receive(stale, versioned: true, controller: false)
        check(right.changeCount == prior, "late packet from a previous consent interval is ignored")
        put(String(repeating: "x", count: 65536), on: left)
        let full = fromA()
        _ = b.receive(full, versioned: true, controller: false)
        check(full.count == Frame.Kind.clipboardUpdate.limit && right.string(forType: .string)?.utf8.count == 65536,
              "version header does not reduce 64 KiB text limit")
        let bad = ClipboardUpdate(epoch: b.epoch, stamp: 101, text: Data([255])).data
        check(ClipboardUpdate(bad) == nil && ClipboardUpdate(Data()) == nil, "reject invalid clipboard bodies")
        right.clearContents()
        for _ in 0..<2 { _ = b.outgoing(peerEpoch: a.epoch, controller: false, active: false) }
        put("after clear", on: left)
        _ = b.receive(fromA(), versioned: true, controller: false)
        check(right.string(forType: .string) == "after clear", "empty board does not disable incoming sync")
        put("legacy", on: left)
        let legacy = a.outgoing(peerEpoch: nil, controller: true, active: true)
        check(legacy?.0 == .clipboard && legacy?.1 == Data("legacy".utf8), "older version receives plain text only")
        put("private", on: right)
        right.setString("yes", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        check(b.receive(legacy!.1, versioned: false, controller: false)
              && b.outgoing(peerEpoch: a.epoch, controller: false, active: false) == nil
              && right.string(forType: .string) == "private", "protected local content neither overwritten nor sent")
    }
}

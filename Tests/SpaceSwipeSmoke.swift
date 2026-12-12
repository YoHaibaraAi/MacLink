import AppKit

extension Smoke {
    static func systemDesktopSwipes() {
        let fixture = TestInput(CGRect(x: 0, y: 0, width: 800, height: 600))
        let remote = RemoteInput(device: fixture)
        let target = CGPoint(x: 610, y: 425)
        remote.begin(target)
        fixture.bindings["81"] = ["enabled": true, "value": ["type": "standard",
            "parameters": [65535, 15, CGEventFlags.maskCommand.rawValue]]]
        check(remote.perform(.next) == .posted && fixture.posted.count == 4
              && fixture.posted[1].getIntegerValueField(.keyboardEventKeycode) == 15
              && fixture.posted[1].flags == .maskCommand && fixture.posted.allSatisfy { $0.location == target },
              "custom receiver shortcut uses receiver display and configured modifiers")
        fixture.posted.removeAll()
        fixture.keysHeld = true
        check(remote.perform(.previous) == .busy && fixture.posted.isEmpty, "physical input not disturbed by remote gesture")
        fixture.keysHeld = false
        remote.apply(Frame(.key, InputWord.make(59, 3, flags: .maskControl)))
        fixture.posted.removeAll()
        check(remote.perform(.previous) == .posted && fixture.posted.map { $0.type } == [.keyDown, .keyUp]
              && !remote.canReturn, "borrow already-forwarded Control without releasing it")
        fixture.posted.removeAll()
        check(remote.perform(.next) == .busy && fixture.posted.isEmpty,
              "ordinary desktop gestures cannot lift a forwarded Control")
        fixture.keysHeld = true
        check(remote.perform(.next, controlScroll: true) == .busy && fixture.posted.isEmpty,
              "Control scroll cannot lift a receiver's physical key")
        fixture.keysHeld = false
        check(remote.perform(.next, controlScroll: true) == .posted
              && fixture.posted.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [59, 55, 15, 15, 55, 59]
              && fixture.posted.map { $0.type } == [.flagsChanged, .flagsChanged, .keyDown, .keyUp, .flagsChanged, .flagsChanged]
              && fixture.posted.map { $0.flags } == [[], .maskCommand, .maskCommand, .maskCommand, [], .maskControl]
              && !remote.canReturn, "Control scroll lifts and restores only its own forwarded modifier")
        remote.apply(Frame(.key, InputWord.make(59, 2)))
        check(remote.canReturn && fixture.posted.count == 7 && fixture.posted.last?.flags == [],
              "normal Control release is preserved after remapped shortcut")
        remote.apply(Frame(.key, InputWord.make(62, 3, flags: .maskControl)))
        remote.apply(Frame(.key, InputWord.make(56, 3, flags: [.maskControl, .maskShift])))
        fixture.posted.removeAll()
        check(remote.perform(.next, controlScroll: true) == .busy && fixture.posted.isEmpty,
              "other held keys block temporary Control release")
        remote.apply(Frame(.key, InputWord.make(56, 2, flags: .maskControl)))
        fixture.posted.removeAll()
        check(remote.perform(.next, controlScroll: true) == .posted
              && fixture.posted.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [62, 55, 15, 15, 55, 62],
              "Control scroll restores the same right Control key")
        remote.release()
        check(remote.canReturn && fixture.posted.count == 7 && fixture.posted.last?.flags == [],
              "disconnect releases restored right Control")
        var state = SpaceSwipe()
        var steps: [DesktopStep] = []
        func send(_ phase: Int64, _ t: Double, _ progress: Double = 0, _ velocity: Double = 0,
                  remote: Bool = true, kind: UInt32 = 30, hid: Int64 = 23, axis: Int64 = 1) -> Bool {
            let e = CGEvent(source: nil)!
            e.type = CGEventType(rawValue: kind)!
            e.timestamp = UInt64(t * 1e9)
            for (field, value) in [(UInt32(110), hid), (123, axis), (132, phase)] {
                e.setIntegerValueField(CGEventField(rawValue: field)!, value: value)
            }
            e.setDoubleValueField(CGEventField(rawValue: 124)!, value: progress)
            e.setDoubleValueField(CGEventField(rawValue: 129)!, value: velocity)
            switch state.handle(e.type, e, remote: remote) {
            case .pass: return false
            case .consume: return true
            case .step(let step): steps.append(step); return true
            }
        }
        check(!send(1,1,remote:false) && !send(2,2,0.9,remote:false) && !send(4,3,remote:false)
              && steps.isEmpty, "local desktop swipe passes to macOS unchanged")
        check(!send(1,4,axis:3) && !send(1,4,hid:5) && !send(2,4,0.8)
              && !send(4,5,0.8), "pinch, unknown and pre-handoff swipe tails pass")
        check(send(1,6) && send(2,7,0.5) && state.raw(.next,from:5.9,to:7.5) == .consume
              && send(4,8) && steps == [.next], "native swipe consumes all phases and sends only one remote step")
        check(state.raw(.next,from:5.9,to:8.1) == .consume
              && state.raw(.previous,from:8.2,to:8.6) == .step(.previous), "duplicate touch end ignored; subsequent raw swipe still works")
        check(send(1,9) && send(2,9.1,-0.7) && send(8,9.2) && steps == [.next],
              "cancelled swipe has no desktop action")
        check(send(1,10) && send(4,10.1,0,-2) && steps == [.next,.previous],
              "discrete and reversed swipe delivered once")
        check(send(1,11) && !send(2,11.1,0.7,remote:false) && !send(4,11.2,0.7)
              && steps.count == 2, "return or emergency invalidates a partial gesture")
        check(!send(1,11.3,remote:false,axis:2) && send(1,11.4,axis:2)
              && !send(2,11.5,1,axis:1) && send(4,11.6,0.6,axis:2)
              && steps.last == .missionControl, "claimed vertical gesture goes to Mission Control, other axes pass")
        check(send(1,11.7,axis:2) && send(8,11.8,-1,axis:2) && steps.count == 3,
              "cancelled vertical does not open anything")
        check(send(1,12) && send(4,12.1,0.01) && steps.count == 3,
              "brief stationary touches do not switch desktops")
        check(send(1,13) && send(2,14,0.5) && send(2,15,0.6)
              && state.raw(.next, from: 14.9, to: 18) == .consume,
              "a long overlapping AppKit gesture does not escape native deduplication")
        check(state.raw(.missionControl, from: 19, to: 19.3) == .step(.missionControl)
              && !send(4,19.4,0.6) && steps.count == 3,
              "a lost native ending cannot swallow a new touch sequence or deliver a stale step")
        check(send(1,20) && state.raw(.next, from: 80, to: 80.3) == .step(.next)
              && send(1,81) && send(4,81.1,-0.3) && steps.count == 4 && steps.last == .previous,
              "a lost native begin-only sequence recovers both touch and native routing")
        check(send(1,82) && send(2,82.2,0.4) && send(4,86,0.4)
              && steps.count == 5 && steps.last == .next,
              "a held native swipe still owns its terminal event after a long stationary pause")
    }
}

import AppKit
import Carbon
import Combine

final class Sharing: ObservableObject {
    enum Phase { case local, requesting, controlling, receiving }
    @Published private(set) var connected = false
    @Published private(set) var armed = false
    @Published private(set) var peerArmed = false
    @Published private(set) var controller = false
    @Published private(set) var phase = Phase.local
    @Published private(set) var message = ""
    @Published var edge = Edge.right
    @Published var selectedDisplay = ""
    @Published private(set) var displays: [Monitor] = []
    var delayMS = 0
    var escapeKey: Int64 = 53
    var escapeModifiers: CGEventFlags = [.maskControl, .maskAlternate]
    private func isEmergency(_ event: CGEvent) -> Bool {
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        return (key == 53 && event.flags.contains([.maskControl, .maskAlternate])) ||
               (key == escapeKey && event.flags.contains(escapeModifiers))
    }
    var wakeOnEdge: (() -> Bool)?
    var onPause: (() -> Void)?
    private var pendingEdge: DispatchWorkItem?
    private var activePort: ScreenPort?
    var localPort: ScreenPort? { ScreenPort(displays, selected: selectedDisplay, edge: controller ? edge : edge.opposite) }

    func refreshDisplays() {
        let updated = device.displays
        guard updated != displays else { return }
        if armed { disable("屏幕排列已变更，请确认布局并重新启用。") }
        displays = updated
        remote.displays = updated
        if !updated.contains(where: { $0.id == selectedDisplay }) { selectedDisplay = "" }
    }

    var hasInputPermissions: Bool { device.permitted }
    var inputSafe: Bool { device.environmentOK && !device.secureInput && device.permitted }
    private let device: InputDevice
    private let remote: RemoteInput
    private var send: ((Frame) -> Void)?
    private var id: UInt32 = 0
    private var returnEdge = Edge.left
    private var fraction: UInt16 = 32768
    private var retryAfter = 0.0
    private var requestTime = 0.0
    @Published var relayTrackpad = false
    private var desktopScroll = DesktopScroll()
    private var watchdog: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var motion: DispatchWorkItem?
    private var dx: Int64 = 0, dy: Int64 = 0
    private var motionFlags = CGEventFlags()

    init(device: InputDevice = MacInput()) {
        self.device = device
        remote = RemoteInput(device: device)
        refreshDisplays()
    }

    func connect(controller: Bool, send: @escaping (Frame) -> Void) {
        disconnect()
        self.controller = controller
        self.send = send
        connected = true
        message = ""
    }

    func disconnect() {
        disable("共享已停止", preserveResume: true)
        peerArmed = false
        connected = false
        send = nil
    }

    func enable() {
        guard connected, !armed else { return }
        guard hasInputPermissions else { message = "等待本机权限，请完成授权后重新检查。"; return }
        guard device.environmentOK, !device.secureInput else {
            message = "请解锁 Mac，并离开密码输入框后手动开启共享。"
            return
        }
        if let issue = device.start({ [weak self] in self?.physical($0, $1) ?? false }) {
            message = issue
            return
        }
        armed = true
        message = ""
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkEnvironment() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            observe(workspace, name)
        }
        observe(NotificationCenter.default, NSApplication.willTerminateNotification, preserveResume: true)
        let center = NotificationCenter.default
        let token = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refreshDisplays() }
        observers.append((center, token))
        send?(Frame(.arm, 0))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, preserveResume: Bool = false) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            self?.disable("系统会话或屏幕已变更，请重新启用共享。", preserveResume: preserveResume)
        }
        observers.append((center, token))
    }

    private func checkEnvironment() {
        if !device.environmentOK || !device.permitted {
            disable("系统权限、锁屏或安全输入状态已变更，请重新启用共享。")
        } else if phase == .controlling && !device.cursorCaptured {
            leave()
            message = "本机指针控制已中断，已切回本机。"
        } else if phase == .requesting && ProcessInfo.processInfo.systemUptime - requestTime > 1.5 {
            leave()
            message = "对端未及时确认跨屏"
        }
    }

    func disable(_ reason: String = "已暂停共享", preserveResume: Bool = false) {
        let wasArmed = armed
        resetControl()
        armed = false
        watchdog?.invalidate()
        watchdog = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        device.stop()
        message = reason
        if wasArmed {
            send?(Frame(.disarm, 0))
            if !preserveResume { onPause?() }
        }
    }

    private func resetControl() {
        cancelEdge()
        let previous = phase
        desktopScroll = DesktopScroll()
        motion?.cancel()
        motion = nil
        dx = 0; dy = 0
        phase = .local
        remote.release()
        if previous == .controlling, let p = activePort?.entry(fraction),
           device.displays.contains(where: { $0.bounds.contains(p) }) { device.warp(p) }
        activePort = nil
        retryAfter = ProcessInfo.processInfo.systemUptime + 0.35
        if previous == .controlling || previous == .requesting { device.releaseCursor() }
    }

    private var token: UInt64 { UInt64(id) << 32 }
    private func leave() {
        let value = token | UInt64(fraction)
        resetControl()
        send?(Frame(.leave, value))
    }

    func receive(_ frame: Frame) {
        guard connected else { return }
        switch frame.kind {
        case .arm: peerArmed = true
        case .disarm:
            peerArmed = false
            resetControl()
        case .enter:
            guard !controller, armed, peerArmed, phase == .local, device.environmentOK,
                  let edge = Edge(rawValue: UInt8(truncatingIfNeeded: frame.sequence >> 16)) else { return }
            id = UInt32(frame.sequence >> 32)
            returnEdge = edge.opposite
            fraction = UInt16(truncatingIfNeeded: frame.sequence)
            guard let port = ScreenPort(displays, selected: selectedDisplay, edge: returnEdge),
                  let point = port.entry(fraction) else {
                send?(Frame(.leave, token | UInt64(fraction)))
                message = "所选屏幕的返回边缘被其他显示器占用。"
                return
            }
            activePort = port
            remote.begin(point)
            phase = .receiving
            send?(Frame(.accept, token))
        case .accept:
            guard controller, phase == .requesting, armed, peerArmed,
                  frame.sequence == token, let port = activePort else { return }
            guard inputSafe, !device.keysHeld else { leave(); return }
            let expected = token
            let step: (DesktopStep) -> Void = { [weak self] direction in
                guard let self = self, self.token == expected, self.relayTrackpad else { return }
                self.switchDesktop(direction)
            }
            guard device.captureCursor(on: port.monitor.bounds, onStep: relayTrackpad ? step : nil) else {
                leave()
                message = "无法固定本机指针，已取消跨屏。请检查本机权限。"
                return
            }
            phase = .controlling
            message = ""
        case .leave:
            guard phase != .local, token == (frame.sequence & 0xffffffff00000000) else { return }
            fraction = UInt16(truncatingIfNeeded: frame.sequence)
            resetControl()
        case .move, .button, .key, .scroll:
            guard !controller, phase == .receiving, armed, peerArmed else { return }
            guard !device.secureInput, frame.kind == .move || device.environmentOK else { disable("系统已进入受保护的输入状态"); return }
            remote.apply(frame)
            if frame.kind == .move && remote.canReturn {
                let value = InputWord(raw: frame.sequence)
                if let port = activePort, port.usable(remote.point), returnEdge.crosses(remote.point, dx: value.a, dy: value.b, in: port.monitor.bounds) {
                    fraction = returnEdge.fraction(remote.point, in: port.monitor.bounds)
                    leave()
                }
            }
        default: break
        }
    }

    private func switchDesktop(_ step: DesktopStep) {
        guard controller, phase == .controlling, connected, armed, peerArmed,
              device.cursorCaptured, inputSafe else { return }
        // Reuse normal key frames, including their disconnect cleanup. Never
        // post the shortcut to the controller or inject a local modifier release.
        forward(.key, InputWord.make(step.rawValue, 1, flags: .maskControl))
        forward(.key, InputWord.make(step.rawValue, 0, flags: .maskControl))
    }

    // True consumes a physical event. Local control continues during the enter/accept handshake.
    private func physical(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            disable("系统已停用输入监听，请重新启用共享。")
            return false
        }
        guard armed else { return false }
        if device.secureInput { disable("安全输入已启用"); return false }
        if phase == .controlling && type != .mouseMoved && !device.environmentOK {
            disable("当前系统会话不支持共享")
            return false
        }
        if type == .keyDown && isEmergency(e) {
            disable("已紧急切回本机")
            return true
        }
        if phase == .controlling && !device.cursorCaptured {
            leave()
            return false
        }
        guard controller else { return false }
        let x = e.getIntegerValueField(.mouseEventDeltaX), y = e.getIntegerValueField(.mouseEventDeltaY)
        switch phase {
        case .local:
            guard type == .mouseMoved, let port = localPort, port.usable(e.location),
                  edge.stillAt(e.location, in: port.monitor.bounds) else { cancelEdge(); return false }
            guard edge.crosses(e.location, dx: x, dy: y, in: port.monitor.bounds),
                  ProcessInfo.processInfo.systemUptime >= retryAfter, !device.keysHeld else { return false }
            fraction = edge.fraction(e.location, in: port.monitor.bounds)
            guard pendingEdge == nil else { return false }
            if delayMS == 0 { requestEntry(port) }
            else {
                let work = DispatchWorkItem { [weak self] in self?.requestEntry(port) }
                pendingEdge = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMS), execute: work)
            }
            return false
        case .requesting:
            guard type == .mouseMoved, let port = activePort, port.usable(e.location),
                  edge.stillAt(e.location, in: port.monitor.bounds) else { leave(); return false }
            return false
        case .receiving: return false
        case .controlling: break
        }
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if motionFlags != e.flags { flushMotion() }
            motionFlags = e.flags
            dx += x; dy += y
            if motion == nil {
                let work = DispatchWorkItem { [weak self] in self?.flushMotion() }
                motion = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(8), execute: work)
            }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            let button = e.getIntegerValueField(.mouseEventButtonNumber)
            let down = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            if (0...2).contains(button) {
                forward(.button, InputWord.make(button, down ? 1 : 0, flags: e.flags,
                    detail: UInt8(clamping: e.getIntegerValueField(.mouseEventClickState))))
            }
        case .scrollWheel:
            let pixel = e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            if pixel, let scroll = NSEvent(cgEvent: e), scroll.type == .scrollWheel {
                let flags = e.flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
                let action = desktopScroll.update(
                    x: scroll.scrollingDeltaX * (scroll.isDirectionInvertedFromDevice ? 1 : -1),
                    y: scroll.scrollingDeltaY, control: flags == .maskControl,
                    began: scroll.phase.contains(.began), momentum: !scroll.momentumPhase.isEmpty,
                    time: ProcessInfo.processInfo.systemUptime)
                switch action {
                case .step(let direction): switchDesktop(direction); return true
                case .consume: return true
                case .pass: break
                }
            }
            forward(.scroll, InputWord.make(e.getIntegerValueField(pixel ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventDeltaAxis1),
                e.getIntegerValueField(pixel ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventDeltaAxis2), flags: e.flags, detail: pixel ? 1 : 0))
        case .keyDown, .keyUp, .flagsChanged:
            let key = e.getIntegerValueField(.keyboardEventKeycode)
            guard (0..<128).contains(key) else { return true }
            let modifier = type == .flagsChanged
            let down = modifier ? CGEventSource.keyState(.hidSystemState, key: CGKeyCode(key)) : type == .keyDown
            forward(.key, InputWord.make(key, (modifier ? 2 : 0) + (down ? 1 : 0), flags: e.flags,
                detail: e.getIntegerValueField(.keyboardEventAutorepeat) != 0 ? 1 : 0))
        default: return false
        }
        return true
    }

    private func cancelEdge() {
        pendingEdge?.cancel()
        pendingEdge = nil
    }

    private func requestEntry(_ port: ScreenPort) {
        pendingEdge = nil
        guard connected, armed, controller, phase == .local, !device.keysHeld, device.environmentOK else { return }
        if wakeOnEdge?() == true { retryAfter = ProcessInfo.processInfo.systemUptime + 1; return }
        guard peerArmed else { return }
        activePort = port
        id &+= 1
        requestTime = ProcessInfo.processInfo.systemUptime
        phase = .requesting
        send?(Frame(.enter, token | UInt64(edge.rawValue) << 16 | UInt64(fraction)))
    }

    private func flushMotion() {
        motion?.cancel()
        motion = nil
        let value = InputWord.make(dx, dy, flags: motionFlags)
        let moved = dx != 0 || dy != 0
        dx = 0; dy = 0
        if phase == .controlling && moved { send?(Frame(.move, value)) }
    }

    private func forward(_ kind: Frame.Kind, _ word: UInt64) {
        flushMotion()
        if phase == .controlling { send?(Frame(kind, word)) }
    }
}

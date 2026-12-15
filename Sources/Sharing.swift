import AppKit
import Carbon
import Combine

// Start the grace period on the first received move, not when sending
// .accept. An entire round trip can elapse before the first delta arrives.
struct ReturnGuard {
    private var firstMove: TimeInterval?
    private var ready = false

    mutating func allowsReturn(at point: CGPoint, from port: ScreenPort, now: TimeInterval) -> Bool {
        if ready { return true }
        let b = port.monitor.bounds
        let distance: CGFloat
        switch port.edge {
        case .left: distance = point.x - b.minX
        case .right: distance = b.maxX - 1 - point.x
        case .top: distance = point.y - b.minY
        case .bottom: distance = b.maxY - 1 - point.y
        }
        let start = firstMove ?? now
        firstMove = start
        ready = !b.contains(point) || distance >= 36 || now - start >= 0.4
        return ready
    }
}

enum DesktopDelivery: UInt8 {
    case posted, disabled, busy, failed
    var description: String {
        switch self {
        case .posted: return "已向系统投递快捷键"
        case .disabled: return "快捷键关闭或不可用，请检查受控 Mac 的「键盘快捷键 → 调度中心」"
        case .busy: return "请先松开键盘按键和鼠标按钮"
        case .failed: return "系统键盘事件创建失败"
        }
    }
}

final class Sharing: ObservableObject {
    enum Phase { case local, requesting, controlling, receiving }
    @Published private(set) var connected = false
    @Published private(set) var armed = false
    @Published private(set) var recovering = false
    var requested: Bool { armed || recovering }
    @Published private(set) var peerArmed = false
    @Published private(set) var controller = false
    @Published private(set) var phase = Phase.local
    @Published private(set) var message = ""
    @Published var edge = Edge.right
    @Published var selectedDisplay = ""
    @Published var relayTrackpad = true
    @Published var pointerHighlight = PointerHighlightMode.temporary {
        didSet {
            guard controller, armed, pointerHighlight != oldValue else { return }
            updatePointerHighlight(pointerHighlight)
        }
    }
    private var receivingHighlight = PointerHighlightMode.off
    private var locating = false
    @Published private(set) var displays: [Monitor] = []
    var delayMS = 0
    var escapeKey: Int64 = 53 { didSet { refreshRecoveryShortcuts() } }
    var escapeModifiers: CGEventFlags = [.maskControl, .maskAlternate] { didSet { refreshRecoveryShortcuts() } }
    private func isEmergency(_ event: CGEvent) -> Bool {
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        return (key == 53 && event.flags.contains([.maskControl, .maskAlternate])) ||
               (key == escapeKey && event.flags.contains(escapeModifiers))
    }
    var wakeOnEdge: (() -> Bool)?
    var onPause: (() -> Void)?
    var beforeHandoff: (() -> Void)?
    var canRecover: (() -> Bool)?
    var note: ((String) -> Void)?
    private var safeSince: TimeInterval?
    private var lastTapTimeout = -Double.infinity
    private var pendingEdge: (screen: String, work: DispatchWorkItem)?
    private var activePort: ScreenPort?

    private var sleeping = false

    func setSleeping(_ value: Bool) {
        sleeping = value
        if value { pauseForSession() }
        else if !recovering { refreshDisplays() }
    }

    func pauseForSession() {
        guard requested else { return }
        suspend("屏幕休眠或会话已锁定，等待亮屏并解锁")
    }

    func refreshDisplays() {
        // Sleeping monitors may temporarily disappear from NSScreen.screens.
        guard !sleeping else { return }
        let updated = device.displays
        // AppKit can enumerate the same displays in a different order.
        guard updated != displays else { return }
        if updated.count == displays.count && updated.allSatisfy({ displays.contains($0) }) { return }
        if requested { disable("屏幕排列已变更，请确认布局并重新启用。") }
        else { onPause?() } // A disconnect must not hide an offline layout change.
        displays = updated
        remote.displays = updated
        if !updated.contains(where: { $0.id == selectedDisplay }) { selectedDisplay = "" }
    }

    var sessionActive: Bool { !sleeping && device.sessionActive }
    var hasInputPermissions: Bool { device.permitted }
    var inputSafe: Bool { sessionActive && !device.secureInput && device.permitted }
    private let device: InputDevice
    private let remote: RemoteInput
    private let recoveryShortcuts: RecoveryShortcuts?
    private var send: ((Frame) -> Void)?
    private var id: UInt32 = 0
    private var returnEdge = Edge.left
    private var returnGuard = ReturnGuard()
    private var fraction: UInt16 = 32768
    private var retryAfter = 0.0
    private var peerCapabilities: UInt64 = 0
    private var peerPointerHighlight: Bool { peerCapabilities & 4 != 0 }
    private var peerDesktopActions: Bool { peerCapabilities & 1 != 0 }
    private var peerControlScroll: Bool { peerCapabilities & 2 != 0 }
    private var requestTime = 0.0
    private var requestedByButton = false
    private var desktopScroll = DesktopScroll()
    private var watchdog: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var motion: DispatchWorkItem?
    private var dx: Int64 = 0, dy: Int64 = 0
    private var motionFlags = CGEventFlags()

    convenience init() {
        self.init(device: MacInput(), recoveryShortcuts: SystemRecoveryShortcuts())
    }

    // Synthetic input adapters do not register shortcuts on the user's desktop.
    init(device: InputDevice, recoveryShortcuts: RecoveryShortcuts? = nil) {
        self.device = device
        self.recoveryShortcuts = recoveryShortcuts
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
        peerCapabilities = 0
        connected = false
        send = nil
    }

    func enable(automatic: Bool = false) {
        guard connected, !requested else { return }
        guard hasInputPermissions else { message = "等待本机权限，请完成授权后重新检查。"; return }
        guard sessionActive else {
            guard canRecover?() == true else { message = "请亮屏并解锁 Mac 后开启共享。"; return }
            monitorEnvironment()
            suspend("等待亮屏并解锁")
            return
        }
        if device.secureInput {
            guard canRecover?() == true else { message = "请离开密码输入框后手动开启共享。"; return }
            monitorEnvironment()
            suspend("安全输入已启用")
            return
        }
        monitorEnvironment()
        if automatic && device.keysHeld {
            suspend("等待松开按键和鼠标按钮")
        } else {
            startInput()
        }
    }

    private func startInput() {
        let resuming = recovering
        recoveryShortcuts?.stop()
        if let issue = device.start({ [weak self] in self?.physical($0, $1) ?? false }) {
            disable(issue)
            return
        }
        armed = true
        recovering = false
        safeSince = nil
        message = ""
        note?(resuming ? "本机键鼠共享已自动恢复，指针留在本机" : "本机键鼠共享已开启")
        if controller && pointerHighlight == .persistent { device.highlightPointer(.persistent) }
        send?(Frame(.arm, 7)) // Desktop actions, Control-scroll and pointer location.
    }

    private func monitorEnvironment() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkEnvironment() }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        observe(NotificationCenter.default, NSApplication.willTerminateNotification, "应用退出", preserveResume: true)
        let center = NotificationCenter.default
        let token = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refreshDisplays() }
        observers.append((center, token))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ reason: String, preserveResume: Bool = false) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            self?.disable(reason, preserveResume: preserveResume)
        }
        observers.append((center, token))
    }

    private func refreshRecoveryShortcuts() {
        guard recovering, let shortcuts = recoveryShortcuts else { return }
        let custom = RecoveryShortcut(key: escapeKey, modifiers: escapeModifiers)
        let keys: [RecoveryShortcut] = custom == .standard ? [.standard] : [.standard, custom]
        let registered = shortcuts.start(keys) { [weak self] in
            guard let self = self, self.recovering else { return }
            self.disable("已紧急切回本机，自动恢复已取消。")
        }
        if !registered {
            disable("紧急切回快捷键不可用，已取消自动恢复。请在菜单栏手动启用共享。")
        }
    }

    // Keep only the environment watchdog and emergency shortcuts while paused.
    // No ordinary input tap or remote key state survives the interruption.
    private func suspend(_ reason: String) {
        guard connected, device.permitted, canRecover?() == true else {
            disable(reason + "，请在确认系统状态后手动开启共享。")
            return
        }
        if recovering { safeSince = nil; return }
        let wasArmed = armed
        resetControl()
        device.highlightPointer(.off)
        armed = false
        recovering = true
        locating = false
        safeSince = nil
        device.stop()
        message = reason + "，已暂停键鼠和剪贴板。按 ⌃⌥Esc 或从菜单栏取消自动恢复。"
        note?(message)
        if wasArmed { send?(Frame(.disarm, 0)) }
        refreshRecoveryShortcuts()
    }

    private func checkEnvironment() {
        guard requested else { return }
        if !device.permitted {
            disable("本机输入权限已失效，请重新授权并启用共享。")
        } else if recovering {
            guard connected, canRecover?() == true else { disable("自动恢复已取消"); return }
            guard sessionActive, !device.secureInput, !device.keysHeld else { safeSince = nil; return }
            let now = ProcessInfo.processInfo.systemUptime
            guard let since = safeSince else { safeSince = now; return }
            if now - since >= 1 {
                refreshDisplays()
                if recovering { startInput() }
            }
        } else if !sessionActive {
            pauseForSession()
        } else if device.secureInput {
            suspend("安全输入已启用")
        } else if phase == .controlling && !device.cursorCaptured {
            leave()
            message = "本机指针控制已中断，已切回本机。"
            note?(message)
        } else if phase == .requesting && ProcessInfo.processInfo.systemUptime - requestTime > 1.5 {
            leave()
            message = "对端未及时确认跨屏"
            note?(message)
        }
    }

    func disable(_ reason: String = "已暂停共享", preserveResume: Bool = false) {
        let wasArmed = armed
        let wasRequested = requested
        resetControl()
        device.highlightPointer(.off)
        armed = false
        recovering = false
        recoveryShortcuts?.stop()
        locating = false
        safeSince = nil
        watchdog?.invalidate()
        watchdog = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        device.stop()
        message = reason
        if wasRequested {
            note?("本机 · " + reason)
            if !preserveResume { onPause?() }
        }
        if wasArmed { send?(Frame(.disarm, 0)) }
    }

    func locatePointer() {
        let current = phase == .receiving ? receivingHighlight : pointerHighlight
        let persistent = armed && (controller || phase == .receiving) && current == .persistent
        updatePointerHighlight(persistent ? .persistent : .temporary)
    }

    private func updatePointerHighlight(_ mode: PointerHighlightMode) {
        guard sessionActive else { return }
        if phase == .controlling {
            guard armed, peerArmed, inputSafe else { return }
            guard peerPointerHighlight else {
                message = "请将对端升级至 1.0.12 或更高版本后再定位指针。"
                return
            }
            forward(.locatePointer, token | mode.rawValue)
        } else {
            device.highlightPointer(mode)
        }
    }

    private func resetControl(showReturn: Bool = false) {
        if phase == .receiving {
            receivingHighlight = .off
            device.highlightPointer(.off)
        }
        cancelEdge()
        requestedByButton = false
        let previous = phase
        desktopScroll = DesktopScroll()
        motion?.cancel()
        motion = nil
        dx = 0; dy = 0
        phase = .local
        remote.release()
        if previous == .controlling, sessionActive, let p = activePort?.entry(fraction),
           device.displays.contains(where: { $0.bounds.contains(p) }) { device.warp(p) }
        activePort = nil
        retryAfter = ProcessInfo.processInfo.systemUptime + 0.35
        if previous == .controlling || previous == .requesting { device.releaseCursor() }
        if showReturn && previous == .controlling && inputSafe { device.highlightPointer(pointerHighlight) }
    }

    private var token: UInt64 { UInt64(id) << 32 }
    private func leave() {
        if phase == .receiving { beforeHandoff?() }
        let value = token | UInt64(fraction)
        resetControl(showReturn: true)
        send?(Frame(.leave, value))
    }

    func receive(_ frame: Frame) {
        guard connected else { return }
        switch frame.kind {
        case .arm:
            peerCapabilities = frame.sequence
            peerArmed = true
            note?("对端键鼠共享已开启")
        case .disarm:
            peerCapabilities = 0
            peerArmed = false
            note?("对端键鼠共享已暂停，连接仍在")
            resetControl(showReturn: armed)
        case .enter:
            guard !controller, armed, peerArmed, phase == .local, inputSafe,
                  let edge = Edge(rawValue: UInt8(truncatingIfNeeded: frame.sequence >> 16)) else { return }
            id = UInt32(frame.sequence >> 32)
            returnEdge = edge.opposite
            fraction = UInt16(truncatingIfNeeded: frame.sequence)
            guard let port = ScreenPort(displays, selected: selectedDisplay, edge: returnEdge),
                  let point = port.entry(fraction, inset: 24) else {
                send?(Frame(.leave, token | UInt64(fraction)))
                message = "所选屏幕的返回边缘被其他显示器占用。"
                note?(message)
                return
            }
            activePort = port
            returnGuard = ReturnGuard()
            remote.begin(point)
            phase = .receiving
            note?("已接收跨屏请求")
            send?(Frame(.accept, token))
        case .accept:
            guard controller, phase == .requesting, armed, peerArmed,
                  frame.sequence == token, let port = activePort else { return }
            guard inputSafe, !device.keysHeld else { note?("跨屏确认时输入尚未就绪，已取消"); leave(); return }
            let expected = token
            let step: (DesktopStep) -> Void = { [weak self] direction in
                guard let self = self, self.token == expected, self.relayTrackpad else { return }
                self.switchDesktop(direction, source: self.device.desktopGestureSource)
            }
            guard device.captureCursor(on: port.monitor.bounds, onStep: relayTrackpad ? step : nil) else {
                leave()
                message = "无法固定本机指针，已取消跨屏。请检查本机权限。"
                note?(message)
                return
            }
            device.highlightPointer(.off)
            phase = .controlling
            message = ""
            if peerPointerHighlight && pointerHighlight != .off {
                updatePointerHighlight(pointerHighlight)
            }
            note?("跨屏已确认 · 正在控制对端")
        case .leave:
            guard phase != .local, token == (frame.sequence & 0xffffffff00000000) else { return }
            if phase == .requesting {
                message = "对端未接受跨屏，请检查对端的屏幕边缘。"
                note?(message)
            } else { note?("对端结束跨屏，已回到本机") }
            fraction = UInt16(truncatingIfNeeded: frame.sequence)
            resetControl(showReturn: true)
        case .locatePointer:
            guard !controller, phase == .receiving, armed, peerArmed, peerPointerHighlight,
                  frame.sequence & ~UInt64(255) == token, inputSafe,
                  let mode = PointerHighlightMode(rawValue: frame.sequence & 255) else { return }
            receivingHighlight = mode
            device.highlightPointer(mode)
        case .desktopAction:
            guard !controller, phase == .receiving, armed, peerArmed, peerDesktopActions,
                  frame.sequence & ~UInt64(511) == token,
                  let action = DesktopStep(rawValue: Int64(frame.sequence & 255)),
                  inputSafe else { return }
            let controlScroll = frame.sequence & 0x100 != 0
            guard !controlScroll || (peerControlScroll && (action == .previous || action == .next)) else { return }
            let status = remote.perform(action, controlScroll: controlScroll)
            let receipt = token | UInt64(status.rawValue) << 8 | UInt64(action.rawValue)
            note?("本机 · " + action.title + " · " + status.description)
            send?(Frame(.desktopReceipt, receipt))
        case .desktopReceipt:
            guard controller, phase == .controlling, armed, peerArmed, peerDesktopActions,
                  frame.sequence & ~UInt64(65535) == token,
                  let action = DesktopStep(rawValue: Int64(frame.sequence & 255)),
                  let status = DesktopDelivery(rawValue: UInt8(truncatingIfNeeded: frame.sequence >> 8)) else { return }
            note?("对端 · " + action.title + " · " + status.description)
            if status != .posted { message = action.title + " · " + status.description }
        case .move, .button, .key, .scroll:
            guard !controller, phase == .receiving, armed, peerArmed else { return }
            guard sessionAllowsInput() else { return }
            remote.apply(frame)
            if frame.kind == .move, let landing = activePort,
               returnGuard.allowsReturn(at: remote.point, from: landing, now: ProcessInfo.processInfo.systemUptime),
               remote.canReturn {
                let value = InputWord(raw: frame.sequence)
                if let port = ScreenPort.at(remote.point, in: displays, selected: selectedDisplay, edge: returnEdge),
                   returnEdge.crosses(remote.point, dx: value.a, dy: value.b, in: port.monitor.bounds) {
                    fraction = returnEdge.fraction(remote.point, in: port.monitor.bounds)
                    note?("指针从对端返回边缘移出，已结束跨屏")
                    leave()
                }
            }
        default: break
        }
    }

    private func switchDesktop(_ step: DesktopStep, source: String, controlScroll: Bool = false) {
        guard controller, phase == .controlling, connected, armed, peerArmed,
              device.cursorCaptured, inputSafe else { return }
        if peerDesktopActions {
            note?(source + " · 已请求对端执行「" + step.title + "」")
            let origin: UInt64 = controlScroll && peerControlScroll ? 0x100 : 0
            forward(.desktopAction, token | origin | UInt64(step.rawValue))
        } else {
            // Old peers ignore the capability bit in arm. Never send them new frame types.
            let flags: CGEventFlags = [.maskControl, .maskNumericPad]
            forward(.key, InputWord.make(step.rawValue, 1, flags: flags))
            forward(.key, InputWord.make(step.rawValue, 0, flags: flags))
            note?(source + " · 已向旧版对端发送默认快捷键 · " + step.title)
        }
    }

    // Session loss takes precedence over temporary secure input. Both sides
    // check at delivery, including delayed motion, without waiting for the watchdog.
    private func sessionAllowsInput() -> Bool {
        guard sessionActive else { pauseForSession(); return false }
        guard !device.secureInput else { suspend("安全输入已启用"); return false }
        return true
    }

    // True consumes a physical event. Local control continues during the enter/accept handshake.
    private func physical(_ type: CGEventType, _ e: CGEvent) -> Bool {
        guard armed else { return false }
        if type == .tapDisabledByTimeout {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastTapTimeout < 30 {
                disable("输入监听连续超时，请检查系统负载后重新启用共享。")
            } else {
                lastTapTimeout = now
                suspend("系统输入监听超时")
            }
            return false
        }
        if type == .tapDisabledByUserInput {
            disable("系统已停用输入监听，请重新启用共享。")
            return false
        }
        if type == .keyDown && isEmergency(e) {
            disable("已紧急切回本机")
            return true
        }
        if phase == .local {
            if device.secureInput { suspend("安全输入已启用"); return false }
        } else if !sessionAllowsInput() { return false }
        if phase == .controlling && !device.cursorCaptured {
            leave()
            return false
        }
        if (type == .keyDown || type == .keyUp), e.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_L {
            if locating {
                if type == .keyUp { locating = false }
                return true
            }
            let modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
            if type == .keyDown, e.flags.intersection(modifiers) == [.maskControl, .maskAlternate],
               e.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                locating = true
                locatePointer()
                return true
            }
        }
        guard controller else { return false }
        let x = e.getIntegerValueField(.mouseEventDeltaX), y = e.getIntegerValueField(.mouseEventDeltaY)
        switch phase {
        case .local:
            guard type == .mouseMoved,
                  let port = ScreenPort.at(e.location, in: displays, selected: selectedDisplay, edge: edge)
            else { cancelEdge(); return false }
            if pendingEdge?.screen != port.monitor.id { cancelEdge() }
            guard edge.crosses(e.location, dx: x, dy: y, in: port.monitor.bounds),
                  ProcessInfo.processInfo.systemUptime >= retryAfter, !device.keysHeld else { return false }
            fraction = edge.fraction(e.location, in: port.monitor.bounds)
            guard pendingEdge == nil else { return false }
            if delayMS == 0 { requestEntry(port) }
            else {
                let work = DispatchWorkItem { [weak self] in self?.requestEntry(port) }
                pendingEdge = (port.monitor.id, work)
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMS), execute: work)
            }
            return false
        case .requesting:
            if requestedByButton && type == .mouseMoved { return false }
            guard type == .mouseMoved, let port = activePort, port.usable(e.location),
                  edge.stillAt(e.location, in: port.monitor.bounds) else {
                note?("等待确认时离开边缘或发生其他输入，已取消跨屏")
                leave()
                return false
            }
            return false
        case .receiving: return false
        case .controlling: break
        }
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if motionFlags != e.flags {
                flushMotion()
                guard phase == .controlling else { return false }
            }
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
                case .step(let direction): switchDesktop(direction, source: "Control 双指横滑", controlScroll: true); return true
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
        pendingEdge?.work.cancel()
        pendingEdge = nil
    }

    func switchToPeer() {
        guard controller, connected, armed, peerArmed, phase == .local else { return }
        cancelEdge()
        guard let port = ScreenPort(displays, selected: selectedDisplay, edge: edge), !port.spans.isEmpty else {
            message = "所选显示器没有可用的返回边缘，请检查屏幕布局。"
            return
        }
        guard inputSafe, !device.keysHeld else {
            message = "请确认输入权限，并松开按键和鼠标按钮后重试。"
            return
        }
        fraction = 32768
        requestEntry(port, byButton: true)
    }

    private func requestEntry(_ port: ScreenPort, byButton: Bool = false) {
        pendingEdge = nil
        guard connected, armed, controller, phase == .local, !device.keysHeld, inputSafe else { return }
        if wakeOnEdge?() == true { retryAfter = ProcessInfo.processInfo.systemUptime + 1; return }
        guard peerArmed else { return }
        activePort = port
        requestedByButton = byButton
        message = ""
        id &+= 1
        requestTime = ProcessInfo.processInfo.systemUptime
        phase = .requesting
        let index = (displays.firstIndex(of: port.monitor) ?? 0) + 1
        note?((byButton ? "按钮跨屏" : "边缘跨屏") + " · 显示器 \(index) · \(edge.title)")
        beforeHandoff?()
        if phase == .requesting { send?(Frame(.enter, token | UInt64(edge.rawValue) << 16 | UInt64(fraction))) }
    }

    private func flushMotion() {
        motion?.cancel()
        motion = nil
        let value = InputWord.make(dx, dy, flags: motionFlags)
        let moved = dx != 0 || dy != 0
        dx = 0; dy = 0
        if phase == .controlling && moved && sessionAllowsInput() { send?(Frame(.move, value)) }
    }

    private func forward(_ kind: Frame.Kind, _ word: UInt64) {
        flushMotion()
        if phase == .controlling { send?(Frame(kind, word)) }
    }
}

import AppKit
import CryptoKit
import Combine

struct PeerProfile: Codable, Equatable {
    let monitors: [Monitor]
    let selection: String
    let direction: UInt8
    let displayState: String
    let allowsPower: Bool
    let standby: Bool
    let clipboard: Bool
}

private struct Hello: Codable {
    let name: String
    let publicKey: Data
    let remembered: Bool
    let controller: Bool
}

// The initial invitation authenticates TLS. Both users compare a short code derived
// from fresh X25519 keys. Only the new pair secret is kept in the login Keychain.
final class Companion: ObservableObject {
    @Published private(set) var pair: PairRecord?
    @Published private(set) var verified = false
    @Published private(set) var code = ""
    @Published private(set) var peerName = ""
    @Published private(set) var confirmed = false
    @Published private(set) var profile: PeerProfile?
    @Published private(set) var onAC = false
    @Published private(set) var holding = false
    @Published private(set) var localDisplay = "未知"
    @Published private(set) var error = ""
    @Published var autoConnect: Bool { didSet { preferences.set(autoConnect, forKey: "autoConnect") } }
    @Published var autoShare: Bool { didSet { preferences.set(autoShare, forKey: "autoShare") } }
    @Published var clipboard: Bool {
        didSet {
            preferences.set(clipboard, forKey: "clipboard")
            clipboardActive = false
            textSync.reset()
            publish()
        }
    }
    @Published var allowPower: Bool { didSet { preferences.set(allowPower, forKey: "power"); publish() } }
    @Published var autoWake: Bool { didSet { preferences.set(autoWake, forKey: "autoWake") } }
    @Published var standby: Bool { didSet { preferences.set(standby, forKey: "standby"); refreshPower() } }
    @Published var acOnly: Bool { didSet { preferences.set(acOnly, forKey: "acOnly"); refreshPower() } }
    let sharing: Sharing
    let preferences: UserDefaults
    private let store: PairStore
    private let power = PowerManager()
    private let textSync: TextSync
    private var session: ProbeSession?
    private var privateKey: Curve25519.KeyAgreement.PrivateKey?
    private var invitation: Invitation?
    private var pending: PairRecord?
    private var otherConfirmed = false
    private var otherSaved = false
    private var controller = false
    private var timeout: DispatchWorkItem?
    private var lastProfile: PeerProfile?
    private var lastPowerCommand = -Double.infinity
    private var clipboardActive = false
    private var waitingForPermissions = false
    private var sessionActivity: NSObjectProtocol?
    private var screensOff = false
    private var timer: Timer?
    private var tick = 0
    private var subscriptions = Set<AnyCancellable>()
    var abort: ((String) -> Void)?
    var onVerified: (() -> Void)?
    var localName: String { String((Host.current().localizedName ?? "Mac").prefix(80)) }

    init(sharing: Sharing, store: PairStore = KeychainStore(), preferences: UserDefaults = .standard,
         textSync: TextSync = TextSync()) {
        self.sharing = sharing
        self.store = store
        self.preferences = preferences
        self.textSync = textSync
        // Registered defaults never overwrite an explicit opt-out or an emergency pause.
        preferences.register(defaults: ["autoConnect": true, "autoShare": true, "resume": true,
                                        "clipboard": true, "acOnly": true, "delay": 100, "escape": 53])
        autoConnect = preferences.bool(forKey: "autoConnect")
        autoShare = preferences.bool(forKey: "autoShare")
        clipboard = preferences.bool(forKey: "clipboard")
        allowPower = preferences.bool(forKey: "power")
        autoWake = preferences.bool(forKey: "autoWake")
        standby = preferences.bool(forKey: "standby")
        acOnly = preferences.bool(forKey: "acOnly")
        do { pair = try store.load() } catch { self.error = "无法读取钥匙串 · " + error.localizedDescription }
        sharing.delayMS = preferences.integer(forKey: "delay")
        sharing.relayTrackpad = preferences.bool(forKey: "relayTrackpad")
        sharing.escapeKey = Int64(preferences.integer(forKey: "escape"))
        sharing.escapeModifiers = Shortcut.modifiers[preferences.integer(forKey: "modifiers")] ?? [.maskControl, .maskAlternate]
        sharing.edge = Edge(rawValue: UInt8(clamping: preferences.integer(forKey: "direction"))) ?? .right
        if let id = preferences.string(forKey: "display"), sharing.displays.contains(where: { $0.id == id }) {
            sharing.selectedDisplay = id
        }
        sharing.onPause = { [weak self] in self?.preferences.set(false, forKey: "resume") }
        sharing.wakeOnEdge = { [weak self] in
            guard let self = self, self.autoWake, self.profile?.allowsPower == true,
                  self.profile?.displayState == "屏幕已关闭" else { return false }
            self.powerCommand(wake: true)
            return true
        }
        sharing.$armed.dropFirst().sink { [weak self] armed in
            guard let self = self else { return }
            self.clipboardActive = false
            if armed {
                self.waitingForPermissions = false
                self.preferences.set(true, forKey: "resume")
            }
        }.store(in: &subscriptions)
        sharing.$peerArmed.removeDuplicates().sink { [weak self] _ in
            self?.clipboardActive = false
        }.store(in: &subscriptions)
        sharing.$selectedDisplay.sink { [weak self] id in self?.preferences.set(id, forKey: "display") }.store(in: &subscriptions)
        sharing.$edge.sink { [weak self] edge in self?.preferences.set(Int(edge.rawValue), forKey: "direction") }.store(in: &subscriptions)
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.publisher(for: NSWorkspace.screensDidSleepNotification).sink { [weak self] _ in
            self?.screensOff = true
            self?.refreshPower()
        }.store(in: &subscriptions)
        notifications.publisher(for: NSWorkspace.screensDidWakeNotification).sink { [weak self] _ in
            self?.screensOff = false
            self?.refreshPower()
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.sharing.refreshDisplays(); self?.publish() }.store(in: &subscriptions)
    }

    func runServices() {
        guard timer == nil else { return }
        refreshPower()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.tick += 1
            if self.tick % 2 == 0 { self.refreshPower() }
            self.syncClipboard()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopServices() {
        timer?.invalidate()
        timer = nil
        power.stop()
    }

    func begin(session: ProbeSession, controller: Bool, invitation: Invitation) {
        end()
        self.session = session
        self.invitation = invitation
        self.controller = controller
        let key = Curve25519.KeyAgreement.PrivateKey()
        privateKey = key
        let hello = Hello(name: localName, publicKey: key.publicKey.rawRepresentation,
                          remembered: pair != nil, controller: controller)
        if let data = try? JSONEncoder().encode(hello) { session.sendPacket(.hello, data) }
        let timeout = DispatchWorkItem { [weak self] in self?.abort?("配对超时，请重新连接") }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: timeout)
    }

    func end() {
        timeout?.cancel()
        timeout = nil
        if let activity = sessionActivity { ProcessInfo.processInfo.endActivity(activity) }
        sessionActivity = nil
        waitingForPermissions = false
        verified = false
        session = nil
        invitation = nil
        privateKey = nil
        pending = nil
        profile = nil
        lastProfile = nil
        confirmed = false
        otherConfirmed = false
        otherSaved = false
        code = ""
        peerName = ""
        clipboardActive = false
        power.releaseActivity()
    }

    private func hello(_ data: Data) {
        guard let invitation = invitation, let key = privateKey, peerName.isEmpty,
              let hello = try? JSONDecoder().decode(Hello.self, from: data),
              hello.controller != controller, hello.remembered == (pair != nil),
              !hello.name.isEmpty, hello.name.count <= 80,
              let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: hello.publicKey),
              let secret = try? key.sharedSecretFromKeyAgreement(with: peerKey) else {
            abort?("对端身份或角色不匹配，请检查配对记录"); return
        }
        privateKey = nil
        peerName = hello.name
        if let pair = pair {
            guard pair.secret == invitation.key, pair.controller == controller else { abort?("配对密钥不匹配"); return }
            activate()
            return
        }
        let derived = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: invitation.key,
            sharedInfo: Data("MacLink pair v3".utf8), outputByteCount: 32)
        let bytes = derived.withUnsafeBytes { Data($0) }
        pending = PairRecord(name: hello.name, secret: bytes, controller: controller)
        let digits = SHA256.hash(data: bytes).prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        code = String(format: "%06u", digits % 1_000_000)
    }

    func confirm() {
        guard pending != nil, !confirmed, !verified else { return }
        confirmed = true
        session?.send(Frame(.confirm, 0))
        saveIfReady()
    }

    private func saveIfReady() {
        guard let record = pending, confirmed, otherConfirmed, pair == nil else { return }
        do {
            try store.save(record)
            pair = record
            // Both sides explicitly confirmed the new pairing and its displayed choices.
            preferences.set(true, forKey: "resume")
            pending = nil
            session?.send(Frame(.saved, 0))
            if otherSaved { activate() }
        } catch { abort?("未能写入钥匙串 · " + error.localizedDescription) }
    }

    private func activate() {
        guard let session = session, !verified, pair != nil else { return }
        timeout?.cancel()
        code = ""
        sessionActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                               reason: "MacLink 已配对设备通信与心跳")
        verified = true
        sharing.connect(controller: controller) { [weak session] in session?.send($0) }
        publish()
        onVerified?()
        enableIfRequested()
    }

    private func enableIfRequested() {
        guard verified, pair != nil, autoShare, preferences.bool(forKey: "resume"), !sharing.armed else { return }
        waitingForPermissions = !sharing.hasInputPermissions
        sharing.enable()
    }

    func permissionsBecameReady() {
        guard waitingForPermissions else { return }
        waitingForPermissions = false
        enableIfRequested()
    }

    func forget(notify: Bool = true) {
        if notify && verified { session?.send(Frame(.forget, 0)) }
        verified = false
        sharing.disconnect()
        do {
            try store.delete()
            pair = nil
            preferences.set(false, forKey: "resume")
            allowPower = false
            abort?("已撤销信任")
        } catch { abort?("删除钥匙串记录失败 · " + error.localizedDescription) }
    }

    func packet(_ kind: Frame.Kind, _ data: Data) {
        if kind == .hello { hello(data); return }
        guard verified else { return }
        if kind == .selectDisplay, !controller, !sharing.armed,
           let id = String(data: data, encoding: .utf8), id == "auto" || sharing.displays.contains(where: { $0.id == id }) {
            sharing.selectedDisplay = id == "auto" ? "" : id
            publish()
        } else if kind == .clipboard {
            if canSync { textSync.write(data) }
        } else if kind == .profile, let info = try? JSONDecoder().decode(PeerProfile.self, from: data),
                  info.monitors.count <= 32, info.monitors.allSatisfy({ $0.valid }),
                  Set(info.monitors.map(\.id)).count == info.monitors.count,
                  let direction = Edge(rawValue: info.direction) {
            if profile?.clipboard != info.clipboard { clipboardActive = false }
            profile = info
            if !controller && sharing.edge != direction {
                if sharing.phase != .local { sharing.disable("对端布局变更") }
                sharing.edge = direction
            }
        }
    }

    func receive(_ frame: Frame) {
        if !verified {
            if frame.kind == .confirm && pending != nil { otherConfirmed = true; saveIfReady() }
            if frame.kind == .saved && confirmed && otherConfirmed {
                otherSaved = true
                if pair != nil { activate() }
            }
            return
        }
        switch frame.kind {
        case .wake, .sleepDisplay:
            let now = ProcessInfo.processInfo.systemUptime
            guard allowPower, now - lastPowerCommand > 1 else { return }
            lastPowerCommand = now
            if frame.kind == .wake {
                if !power.wake() { session?.send(Frame(.powerError, 0)) }
            } else {
                power.darken { [weak session] success in if !success { session?.send(Frame(.powerError, 0)) } }
            }
        case .powerError: error = "对端系统未能执行显示器操作"
        case .forget: forget(notify: false)
        default: sharing.receive(frame)
        }
    }

    func selectRemote(_ id: String) {
        guard controller, verified, !sharing.peerArmed else { return }
        session?.sendPacket(.selectDisplay, Data((id.isEmpty ? "auto" : id).utf8))
    }

    func powerCommand(wake: Bool) {
        guard verified, profile?.allowsPower == true else { return }
        error = ""
        session?.send(Frame(wake ? .wake : .sleepDisplay, 0))
    }

    private var canSync: Bool {
        verified && clipboard && profile?.clipboard == true && sharing.armed && sharing.peerArmed && sharing.inputSafe
    }
    func syncClipboard() {
        guard canSync else { clipboardActive = false; return }
        if !clipboardActive { textSync.reset(); clipboardActive = true; return }
        if let data = textSync.read() { session?.sendPacket(.clipboard, data) }
    }

    private func refreshPower() {
        let ac = PowerManager.onAC
        if onAC != ac { onAC = ac }
        power.setStandby(standby && (!acOnly || ac))
        if holding != power.holding { holding = power.holding }
        if !power.error.isEmpty && error != power.error { error = power.error }
        let state = screensOff ? "屏幕已关闭" : PowerManager.displayState
        if localDisplay != state { localDisplay = state }
        publish()
    }

    func publish() {
        guard verified else { return }
        let current = PeerProfile(monitors: sharing.displays, selection: sharing.selectedDisplay, direction: sharing.edge.rawValue,
                                displayState: localDisplay, allowsPower: allowPower, standby: holding, clipboard: clipboard)
        guard current != lastProfile, let data = try? JSONEncoder().encode(current) else { return }
        lastProfile = current
        session?.sendPacket(.profile, data)
    }
}

import Combine
import Foundation
import Network

enum Role: String, CaseIterable { case listen = "主控（键鼠所在 Mac）", browse = "受控" }

final class Probe: ObservableObject {
    static let serviceType = "_maclink-share._tcp"
    @Published private(set) var running = false
    @Published private(set) var status = "尚未开始"
    @Published private(set) var route = ""
    @Published private(set) var samples: [Double] = []
    @Published private(set) var count = 0
    @Published private(set) var log: [String] = []
    let sharing: Sharing
    var companion: Companion?
    private var invitation: Invitation?
    private var p2p = false
    private var role = Role.listen
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var session: ProbeSession?
    private var candidates: [NWEndpoint] = []
    private var attempts = 0
    private var failures = 0
    private var retry: DispatchWorkItem?
    private var automaticAttempt = false
    private var autoConnectObservation: AnyCancellable?
    private var discoveryTimeout: DispatchWorkItem?
    private let clock = DateFormatter()

    init(sharing: Sharing = Sharing()) {
        self.sharing = sharing
        clock.dateFormat = "HH:mm:ss"
        sharing.note = { [weak self] message in self?.note(message) }
    }

    func note(_ message: String) {
        log.append(clock.string(from: Date()) + "  " + message)
        if log.count > 100 { log.removeFirst() }
    }

    private func update(_ message: String) {
        status = message
        note(message)
    }

    func start(_ role: Role, invitation: Invitation, p2p: Bool, automatic: Bool = false) {
        guard !automatic || companion?.autoConnect == true else { return }
        failures = 0
        log = []
        begin(role, invitation: invitation, p2p: p2p, automatic: automatic)
    }

    private func begin(_ role: Role, invitation: Invitation, p2p: Bool, automatic: Bool) {
        stop()
        automaticAttempt = automatic
        self.role = role
        self.p2p = p2p
        self.invitation = invitation
        running = true
        attempts = 0
        note("协议 v3 · \(role.rawValue) · P2P \(p2p ? "允许" : "关闭") · " + ProcessInfo.processInfo.operatingSystemVersionString)
        let parameters = invitation.parameters(peerToPeer: p2p)
        if role == .listen {
            do {
                let server = try NWListener(using: parameters)
                listener = server
                server.service = NWListener.Service(name: invitation.serviceName, type: Self.serviceType)
                server.stateUpdateHandler = { [weak self, weak server] state in
                    guard let self = self, let server = server, self.listener === server else { return }
                    switch state {
                    case .failed(let error): self.fail(error)
                    case .waiting(let error): self.update("监听等待 · " + networkReason(error))
                    default: break
                    }
                }
                server.serviceRegistrationUpdateHandler = { [weak self, weak server] change in
                    guard let self = self, let server = server, self.listener === server else { return }
                    if case .add = change {
                        if self.session == nil { self.update("Bonjour 已发布 · 等待受控端") }
                        else { self.note("Bonjour 已发布") }
                    }
                }
                server.newConnectionHandler = { [weak self, weak server] connection in
                    guard let self = self, let server = server, self.listener === server, self.session == nil
                    else { connection.cancel(); return }
                    self.attach(connection)
                }
                server.start(queue: .main)
                update("正在发布 Bonjour 服务")
            } catch { fail(error) }
        } else {
            let discovery = NWParameters.tcp
            discovery.includePeerToPeer = p2p
            let finder = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: discovery)
            browser = finder
            finder.stateUpdateHandler = { [weak self, weak finder] state in
                guard let self = self, let finder = finder, self.browser === finder else { return }
                switch state {
                case .failed(let error): self.fail(error)
                case .waiting(let error): self.update("发现等待 · " + networkReason(error))
                default: break
                }
            }
            finder.browseResultsChangedHandler = { [weak self, weak finder] results, _ in
                guard let self = self, let finder = finder, self.browser === finder else { return }
                self.candidates = results.compactMap {
                    if case let .service(name, _, _, _) = $0.endpoint, name == invitation.serviceName { return $0.endpoint }
                    return nil
                }.sorted { String(describing: $0) < String(describing: $1) }
                self.connectIfPossible(parameters)
            }
            reconnectParameters = parameters
            finder.start(queue: .main)
            awaitDiscovery()
        }
    }

    private var reconnectParameters: NWParameters?

    private func awaitDiscovery() {
        update("正在发现匹配的主控端")
        discoveryTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.running, self.session == nil, self.candidates.isEmpty else { return }
            self.update("尚未发现 · 请核对会话密钥、本地网络权限及两端网络")
        }
        discoveryTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
    }

    private func connectIfPossible(_ parameters: NWParameters) {
        guard running, session == nil, retry == nil, !candidates.isEmpty else { return }
        discoveryTimeout?.cancel()
        let endpoint = candidates[attempts % candidates.count]
        attempts += 1
        attach(NWConnection(to: endpoint, using: parameters))
    }

    private func attach(_ connection: NWConnection) {
        update("正在建立加密连接")
        let session = ProbeSession(connection, status: { [weak self] in self?.update($0) },
            measured: { [weak self] value in
                guard let self = self else { return }
                self.samples.append(value)
                if self.samples.count > 120 { self.samples.removeFirst() }
                self.count += 1
                if self.count == 1 || self.count % 10 == 0 || value >= 500 {
                    self.note(String(format: "收到应答 #%d · RTT %.2f ms", self.count, value))
                }
            }, route: { [weak self] value in
                self?.route = value
                if !value.isEmpty { self?.note("传输接口 " + value) }
            }, ended: { [weak self] reason in
                guard let self = self else { return }
                let hadTrust = self.companion?.verified == true
                self.companion?.end()
                self.sharing.disconnect()
                self.session = nil
                self.resetMetrics()
                self.note("会话结束 · " + reason)
                if let companion = self.companion, let pair = companion.pair {
                    // Keep this state through key rotation, rediscovery and failed
                    // handshakes. Only verification ends an automatic attempt.
                    if hadTrust { self.automaticAttempt = true }
                    if self.automaticAttempt && !companion.autoConnect {
                        self.cancelAutomaticAttempt()
                        return
                    }
                    if self.invitation?.key != pair.secret {
                        self.begin(self.role, invitation: Invitation(key: pair.secret), p2p: self.p2p,
                                   automatic: self.automaticAttempt)
                        return
                    }
                }
                if let parameters = self.reconnectParameters {
                    let delay = self.nextRetryDelay()
                    self.update("连接中断 · 正在自动重连")
                    let work = DispatchWorkItem { [weak self] in
                        guard let self = self, self.running else { return }
                        self.retry = nil
                        if self.candidates.isEmpty { self.awaitDiscovery() }
                        self.connectIfPossible(parameters)
                    }
                    self.retry = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                } else { self.update("监听中 · 等待重新连接") }
            })
        session.authenticated = { [weak self, weak session] in
            guard let self = self else { return }
            if let companion = self.companion, let session = session, let invitation = self.invitation {
                companion.begin(session: session, controller: self.role == .listen, invitation: invitation)
                self.update(companion.pair == nil ? "请核对两台 Mac 的配对码" : "正在核验已配对设备")
                return
            }
            self.sharing.connect(controller: self.role == .listen) { [weak session] frame in session?.send(frame) }
        }
        session.packet = { [weak self] kind, data in self?.companion?.packet(kind, data) }
        session.input = { [weak self] frame in
            if let companion = self?.companion { companion.receive(frame) }
            else { self?.sharing.receive(frame) }
        }
        self.session = session
        session.start()
    }

    func percentile(_ fraction: Double) -> Double? {
        let values = samples.sorted()
        guard !values.isEmpty else { return nil }
        return values[Int(ceil(Double(values.count) * fraction)) - 1]
    }

    private var measurementSummary: String? {
        guard let median = percentile(0.5), let p95 = percentile(0.95) else { return nil }
        return String(format: "共 %d 次应答 · 最近 %d 次 RTT 中位数 %.2f ms · P95 %.2f ms",
                      count, samples.count, median, p95)
    }

    var diagnostics: String {
        (log + [measurementSummary].compactMap { $0 }).joined(separator: "\n")
    }

    private func resetMetrics() {
        if let summary = measurementSummary { note(summary) }
        samples = []
        count = 0
        route = ""
    }

    private func nextRetryDelay() -> Double {
        let delays = [0.5, 1, 2, 4, 8]
        let delay = delays[failures]
        failures = min(failures + 1, delays.count - 1)
        return delay
    }

    private func fail(_ error: Error) {
        let reason = networkReason(error)
        stop()
        // A failed NWBrowser/NWListener is terminal. Recreate it only for an existing pairing.
        if let network = error as? NWError, case .dns(let code) = network, code == -65555 || code == -65570 {
            update("网络服务失败 · " + reason)
            return
        }
        guard let companion = companion, companion.autoConnect, companion.pair != nil else {
            update("网络服务失败 · " + reason)
            return
        }
        running = true
        automaticAttempt = true
        update("网络服务中断 · 正在自动重试 · " + reason)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.running else { return }
            self.retry = nil
            guard let companion = self.companion, companion.autoConnect, let pair = companion.pair else {
                self.stop()
                return
            }
            self.begin(self.role, invitation: Invitation(key: pair.secret), p2p: self.p2p, automatic: true)
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + nextRetryDelay(), execute: work)
    }

    func configure(_ companion: Companion) {
        self.companion = companion
        autoConnectObservation = companion.$autoConnect.dropFirst().sink { [weak self] enabled in
            if !enabled { self?.cancelAutomaticAttempt() }
        }
        companion.abort = { [weak self] reason in self?.stop(); self?.update(reason) }
        companion.onVerified = { [weak self] in
            self?.automaticAttempt = false
            self?.failures = 0
            self?.update("已连接 · 已验证身份")
        }
    }

    private func cancelAutomaticAttempt() {
        guard automaticAttempt else { return }
        stop()
        update("自动连接已关闭 · 可手动开始连接")
    }

    func stop() {
        automaticAttempt = false
        companion?.end()
        invitation = nil
        sharing.disconnect()
        discoveryTimeout?.cancel()
        retry?.cancel()
        retry = nil
        reconnectParameters = nil
        candidates = []
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        session?.stop()
        session = nil
        resetMetrics()
        if running { update("已停止") }
        running = false
    }
}

private func networkReason(_ error: Error) -> String {
    if let network = error as? NWError, case .dns(let code) = network {
        switch code {
        case -65555:
            return "系统拒绝了 Bonjour 服务声明（-65555）。请退出旧版本，确认两端都在使用最新的键鼠共享版。"
        case -65570:
            return "本地网络访问受限（-65570）。请在系统设置 → 隐私与安全性 → 本地网络中检查 MacLink 权限后重试。"
        default: break
        }
    }
    return error.localizedDescription
}

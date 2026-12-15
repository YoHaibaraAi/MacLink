import CryptoKit
import Foundation
import Network
import Security

struct Invitation {
    let key: Data

    init(key: Data) { self.key = key }

    static func generate() -> String {
        SymmetricKey(size: .bits128).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
    }

    init?(_ text: String) {
        let digits = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard digits.count == 32, digits.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        var key = Data()
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(decoding: digits[i...i+1], as: UTF8.self), radix: 16) else { return nil }
            key.append(byte)
        }
        self.key = key
    }

    var serviceName: String {
        "MacLink3-" + SHA256.hash(data: key).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    func parameters(peerToPeer: Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("MacLink-Share-v3".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = peerToPeer
        return parameters
    }
}

// Fixed 10-byte frames: version, kind, big-endian sequence or payload. TLS delimits sessions.
struct Frame {
    enum Kind: UInt8 {
        case ping = 1, pong, arm, disarm, enter, accept, leave, move, button, key, scroll
        case hello, confirm, profile, clipboard, wake, sleepDisplay, forget, saved, powerError, selectDisplay

        case desktopAction, desktopReceipt, clipboardUpdate, locatePointer

        var limit: Int {
            switch self {
            case .selectDisplay: return 160
            case .hello: return 2048
            case .profile: return 32768
            case .clipboard: return 65536
            case .clipboardUpdate: return Kind.clipboard.limit + 16
            default: return 0
            }
        }
    }
    let kind: Kind
    let sequence: UInt64
    static let size = 10

    init(_ kind: Kind, _ sequence: UInt64) { self.kind = kind; self.sequence = sequence }

    init?(_ data: Data) {
        guard data.count == Self.size, data.first == 3,
              let kind = Kind(rawValue: data[data.startIndex + 1]) else { return nil }
        self.init(kind, data.dropFirst(2).reduce(0) { ($0 << 8) | UInt64($1) })
    }

    var data: Data {
        withUnsafeBytes(of: sequence.bigEndian) { Data([3, kind.rawValue]) + Data($0) }
    }
}

final class ProbeSession {
    let connection: NWConnection
    let status: (String) -> Void
    let measured: (Double) -> Void
    let route: (String) -> Void
    let ended: (String) -> Void
    private var timer: DispatchSourceTimer?
    var authenticated: (() -> Void)?
    var input: ((Frame) -> Void)?
    var packet: ((Frame.Kind, Data) -> Void)?
    private var queued = 0
    private var live = false
    private var closed = false
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    private var pendingSince: UInt64?
    private let started = DispatchTime.now().uptimeNanoseconds
    private var report: NWConnection.PendingDataTransferReport?

    init(_ connection: NWConnection, status: @escaping (String) -> Void,
         measured: @escaping (Double) -> Void, route: @escaping (String) -> Void,
         ended: @escaping (String) -> Void) {
        self.connection = connection
        self.status = status
        self.measured = measured
        self.route = route
        self.ended = ended
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self, !self.closed else { return }
            switch state {
            case .ready:
                guard !self.live else { return }
                guard let tls = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                      sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue == UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)
                else { self.finish("加密会话未使用预共享密钥"); return }
                self.live = true
                self.status("已连接 · TLS-PSK")
                self.report = self.connection.startDataTransferReport()
                self.authenticated?()
                self.receive()
                self.tick()
            case .waiting(let error): self.status("等待网络 · " + error.localizedDescription)
            case .failed(let error): self.finish(error.localizedDescription)
            case .cancelled: self.finish("连接已取消")
            default: break
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
        connection.start(queue: .main)
    }

    func stop() {
        closed = true
        timer?.cancel()
        timer = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func finish(_ reason: String) {
        guard !closed else { return }
        stop()
        ended(reason)
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        guard live else {
            if now - started >= 12_000_000_000 { finish("连接或认证超时") }
            return
        }
        if let start = pendingSince {
            if now - start >= 5_000_000_000 { finish("心跳超时") }
            return
        }
        sent += 1
        pendingSince = now
        send(Frame(.ping, sent))
    }

    func send(_ frame: Frame) { write(frame.data) }

    func sendPacket(_ kind: Frame.Kind, _ body: Data) {
        guard !body.isEmpty, body.count <= kind.limit else { return }
        write(Frame(kind, UInt64(body.count)).data + body)
    }

    private func write(_ data: Data) {
        guard live, !closed else { return }
        guard queued < 256 else { finish("发送队列拥塞"); return }
        queued += 1
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            self?.queued -= 1
            if let error = error { self?.finish(error.localizedDescription) }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: Frame.size, maximumLength: Frame.size) { [weak self] data, _, eof, error in
            guard let self = self, !self.closed else { return }
            if let error = error { self.finish(error.localizedDescription); return }
            if let data = data {
                guard let frame = Frame(data) else { self.finish("无效的探测帧"); return }
                if frame.kind.limit > 0 {
                    guard !eof, frame.sequence > 0, frame.sequence <= UInt64(frame.kind.limit) else {
                        self.finish("消息长度异常"); return
                    }
                    self.receiveBody(frame.kind, count: Int(frame.sequence))
                    return
                }
                switch frame.kind {
                case .ping:
                    guard frame.sequence == self.received + 1 else { self.finish("探测序号异常"); return }
                    self.received = frame.sequence
                    self.send(Frame(.pong, frame.sequence))
                case .pong:
                    guard let start = self.pendingSince, frame.sequence == self.sent else {
                        self.finish("应答序号异常"); return
                    }
                    self.pendingSince = nil
                    self.measured(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                    if self.sent == 1 || self.sent % 5 == 0 { self.collectRoute() }
                default: self.input?(frame)
                }
            }
            if eof { self.finish("对端已关闭连接") } else { self.receive() }
        }
    }

    private func receiveBody(_ kind: Frame.Kind, count: Int) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, eof, error in
            guard let self = self, !self.closed else { return }
            guard let data = data, data.count == count, error == nil else { self.finish("消息不完整"); return }
            self.packet?(kind, data)
            if eof { self.finish("对端已关闭连接") }
            else if !self.closed { self.receive() }
        }
    }

    private func collectRoute() {
        report?.collect(queue: .main) { [weak self] result in
            guard let self = self, !self.closed else { return }
            let paths = result.pathReports.filter {
                $0.sentTransportByteCount > 0 || $0.receivedTransportByteCount > 0
            }
            self.route(paths.map { path in
                "\(path.interface.name)  ↑\(path.sentTransportByteCount) B  ↓\(path.receivedTransportByteCount) B"
            }.joined(separator: "  /  "))
        }
        report = connection.startDataTransferReport()
    }
}

import AppKit
import Security
import IOKit.pwr_mgt
import IOKit.ps
import ServiceManagement

struct PairRecord: Codable {
    let name: String
    let secret: Data
    let controller: Bool
}

protocol PairStore {
    func load() throws -> PairRecord?
    func save(_ pair: PairRecord) throws
    func delete() throws
}

struct KeychainStore: PairStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.maclink.share.pair",
         kSecAttrAccount as String: "trusted-peer-v3"]
    }
    func load() throws -> PairRecord? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        let pair = try JSONDecoder().decode(PairRecord.self, from: data)
        guard pair.secret.count == 32 else { throw failure(errSecDecode) }
        return pair
    }
    func save(_ pair: PairRecord) throws {
        let data = try JSONEncoder().encode(pair)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "MacLink 配对"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure(status) }
    }
    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }
    private func failure(_ status: OSStatus) -> NSError { NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
}

final class PowerManager {
    private var idle: IOPMAssertionID = 0
    private var activity: IOPMAssertionID = 0
    private(set) var error = ""
    var holding: Bool { idle != 0 }
    static var onAC: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return source as String == kIOPSACPowerValue
    }
    static var displayState: String {
        guard !NSScreen.screens.isEmpty else { return "未知" }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return "屏幕已关闭" }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return "未知" }
        if session["CGSSessionScreenIsLocked"] as? Bool == true ||
            session[kCGSessionOnConsoleKey as String] as? Bool != true ||
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow" { return "已锁屏" }
        return "屏幕已开启"
    }

    func setStandby(_ enabled: Bool) {
        guard enabled != holding else { if !enabled { error = "" }; return }
        if enabled {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "MacLink 智能待机" as CFString, &idle)
            if result != kIOReturnSuccess { idle = 0; error = "创建电源断言失败（\(result)）" }
            else { error = "" }
        } else {
            IOPMAssertionRelease(idle)
            idle = 0
        }
    }

    func wake() -> Bool {
        releaseActivity()
        return IOPMAssertionDeclareUserActivity("MacLink 亮屏" as CFString, kIOPMUserActiveLocal, &activity) == kIOReturnSuccess
    }
    func darken(completion: @escaping (Bool) -> Void) {
        releaseActivity()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.terminationHandler = { task in DispatchQueue.main.async { completion(task.terminationStatus == 0) } }
        do { try process.run() } catch { completion(false) }
    }
    func releaseActivity() {
        if activity != 0 { IOPMAssertionRelease(activity); activity = 0 }
    }
    func stop() { setStandby(false); releaseActivity() }
    deinit { stop() }
}

enum LoginItem {
    static var enabled: Bool {
        if #available(macOS 13, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }
    static func change(_ enabled: Bool) throws -> String {
        if #available(macOS 13, *) {
            let service = SMAppService.mainApp
            if enabled { try service.register() } else { try service.unregister() }
            return service.status == .requiresApproval ? "请在系统设置的「登录项」中批准 MacLink。" : ""
        }
        return "登录启动需要 macOS 13 或更高版本。"
    }
}

import AppKit
import SwiftUI
import Combine

enum Page: String, CaseIterable {
    case home = "控制中心", devices = "连接管理", energy = "电源与唤醒", settings = "偏好设置"
    var symbol: String {
        switch self {
        case .home: return "rectangle.grid.2x2"
        case .devices: return "link"
        case .energy: return "power"
        case .settings: return "gearshape"
        }
    }
}

final class Desktop: ObservableObject {
    let probe = Probe()
    let companion: Companion
    var sharing: Sharing { probe.sharing }
    @Published var page: Page = .devices
    @Published var role: Role { didSet { UserDefaults.standard.set(role == .listen, forKey: "host") } }
    @Published var p2p: Bool { didSet { UserDefaults.standard.set(p2p, forKey: "p2p") } }
    @Published var invitation = Invitation.generate()
    @Published var typedKey = ""
    @Published var reveal = false
    private var observers = Set<AnyCancellable>()

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["host": true])
        role = defaults.bool(forKey: "host") ? .listen : .browse
        p2p = defaults.bool(forKey: "p2p")
        companion = Companion(sharing: probe.sharing)
        probe.configure(companion)
        if let record = companion.pair {
            role = record.controller ? .listen : .browse
            page = .home
        }
        companion.$verified.removeDuplicates().sink { [weak self] verified in
            if verified {
                self?.page = .home
                self?.typedKey = ""
                self?.reveal = false
                self?.invitation = Invitation.generate()
            }
        }.store(in: &observers)
        companion.$code.sink { [weak self] code in if !code.isEmpty { self?.page = .devices } }.store(in: &observers)
        companion.runServices()
        if companion.pair != nil && companion.autoConnect { connect(automatic: true) }
    }

    var key: Invitation? {
        if let record = companion.pair { return Invitation(key: record.secret) }
        return Invitation(role == .listen ? invitation : typedKey)
    }

    func connect(automatic: Bool = false) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if let key = key { probe.start(role, invitation: key, p2p: p2p, automatic: automatic) }
    }

    func toggleSharing() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if sharing.requested { sharing.disable() } else { sharing.enable() }
    }

    var controlStatus: String {
        if !companion.verified { return probe.status }
        if sharing.recovering { return "键鼠共享暂时中断 · 等待安全恢复" }
        if !sharing.armed { return "本机共享已暂停" }
        if !sharing.peerArmed { return "等待对端启用共享" }
        switch sharing.phase {
        case .local: return sharing.controller ? "正在控制本机" : "等待主控跨屏"
        case .requesting: return "正在请求跨屏"
        case .controlling: return "正在控制另一台 Mac"
        case .receiving: return "正在接收对端输入"
        }
    }
}

@main
final class MacLinkApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var desktop: Desktop!
    private var window: NSWindow!
    private var item: NSStatusItem!
    private var subscriptions = Set<AnyCancellable>()

    static func main() {
        let app = NSApplication.shared
        let delegate = MacLinkApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        desktop = Desktop()
        let root = Dashboard(desktop: desktop, probe: desktop.probe, sharing: desktop.sharing, companion: desktop.companion)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 740),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "MacLink"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.contentMinSize = NSSize(width: 790, height: 580)
        window.center()
        window.setFrameAutosaveName("MacLinkDashboard")
        let menu = NSMenu()
        let main = NSMenu()
        let appEntry = NSMenuItem(); main.addItem(appEntry); appEntry.submenu = menu
        menu.addItem(withTitle: "打开 MacLink", action: #selector(openWindow), keyEquivalent: "0").target = self
        menu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "退出 MacLink", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "编辑")
        let editEntry = NSMenuItem(); main.addItem(editEntry); editEntry.submenu = edit
        for (title, selector, key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let statusMenu = NSMenu()
        statusMenu.delegate = self
        item.menu = statusMenu
        desktop.sharing.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refreshItem() }.store(in: &subscriptions)
        refreshItem()
        openWindow()
    }
    private func refreshItem() {
        let active = desktop.sharing.armed && desktop.sharing.peerArmed
        item.button?.image = NSImage(systemSymbolName: active ? "rectangle.connected.to.line.below" : "display.2",
                                     accessibilityDescription: "MacLink") ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "MacLink")
        item.button?.toolTip = "MacLink · " + desktop.controlStatus
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func add(_ title: String, _ selector: Selector?, enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled && selector != nil
        }
        add(desktop.controlStatus, nil)
        if let name = desktop.companion.pair?.name { add(name, nil) }
        menu.addItem(.separator())
        add("打开控制中心", #selector(home))
        add("定位指针", #selector(locatePointer))
        add(desktop.sharing.recovering ? "取消自动恢复" : (desktop.sharing.armed ? "暂停共享" : "启用键鼠共享"),
            #selector(toggle), enabled: desktop.companion.verified)
        add("立即切回本机  ⌃⌥Esc", #selector(emergency), enabled: desktop.sharing.requested)
        add("电源与唤醒", #selector(energy))
        menu.addItem(.separator())
        add("退出 MacLink", #selector(quit))
    }
    @objc private func locatePointer() { desktop.sharing.locatePointer() }
    @objc private func toggle() { desktop.toggleSharing() }
    @objc private func emergency() { desktop.sharing.disable("已紧急切回本机") }
    @objc private func home() { desktop.page = .home; openWindow() }
    @objc private func energy() { desktop.page = .energy; openWindow() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        desktop.probe.stop()
        desktop.companion.stopServices()
    }
}

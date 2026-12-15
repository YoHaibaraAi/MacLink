import AppKit
import SwiftUI

struct Dashboard: View {
    @ObservedObject var desktop: Desktop
    @ObservedObject var probe: Probe
    @ObservedObject var sharing: Sharing
    @ObservedObject var companion: Companion
    @State private var showLog = false
    @State private var forget = false
    @State private var login = LoginItem.enabled
    @State private var loginMessage = ""
    @State private var delay = UserDefaults.standard.integer(forKey: "delay")
    @State private var modifiers = UserDefaults.standard.integer(forKey: "modifiers")
    @State private var escape = UserDefaults.standard.integer(forKey: "escape")
    @State private var access = InputPermissions.current()
    @State private var pending: InputPermissions.Request?
    @State private var timedOut: InputPermissions.Request?
    @State private var settingsFailed = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(desktop.page.rawValue).font(.system(size: 24, weight: .semibold))
                    Spacer()
                    if desktop.page == .home && sharing.recovering {
                        Button("取消自动恢复") { sharing.disable() }
                    } else if desktop.page == .home && companion.verified {
                        if sharing.controller {
                            Button("切到对端") { sharing.switchToPeer() }
                                .disabled(!sharing.armed || !sharing.peerArmed || sharing.phase != .local)
                        }
                        Toggle("键鼠共享", isOn: Binding(get: { sharing.armed }, set: { _ in desktop.toggleSharing() }))
                            .toggleStyle(.switch)
                    } else if desktop.page == .home {
                        Text("键鼠共享 · 等待连接").foregroundColor(.secondary)
                    }
                }.padding(.horizontal, 24).padding(.vertical, 18)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !companion.error.isEmpty { warning(companion.error) }
                        if !companion.code.isEmpty { confirmation }
                        switch desktop.page {
                        case .home: home
                        case .devices: devices
                        case .energy: energy
                        case .settings: settings
                        }
                    }.padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    Circle().fill(companion.verified ? Color.green : Color.secondary).frame(width: 7, height: 7)
                    Text(desktop.controlStatus).lineLimit(2)
                    Spacer()
                    Button("切回本机  ⌃⌥Esc") { sharing.disable("已紧急切回本机") }.disabled(!sharing.requested)
                }.font(.callout).padding(.horizontal, 20).padding(.vertical, 10)
            }
        }.frame(minWidth: 790, minHeight: 580).background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: desktop.page) { _ in refreshAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = LoginItem.enabled
            refreshAccess()
            sharing.refreshDisplays()
        }
        .task(id: pending) {
            // System prompts are asynchronous. Only recheck, never reissue the request.
            guard let request = pending else { return }
            for _ in 0..<30 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled, pending == request else { return }
                refreshAccess()
                if pending == nil { return }
            }
            timedOut = request
            pending = nil
        }
        .alert("撤销设备信任？", isPresented: $forget) {
            Button("取消", role: .cancel) {}
            Button("撤销信任", role: .destructive) {
                companion.forget()
                desktop.invitation = Invitation.generate()
                desktop.typedKey = ""
            }
        } message: { Text("将立即断开连接并删除本机保存的配对密钥。离线的另一台 Mac 也需手动撤销后才能重新配对。") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
                Text("MacLink").font(.title2.bold())
            }.padding(.vertical, 16)
            ForEach(Page.allCases, id: \.self) { page in
                Button { desktop.page = page } label: {
                    HStack(spacing: 9) {
                        Image(systemName: page.symbol).frame(width: 19)
                        Text(page.rawValue)
                        Spacer()
                    }.padding(9).contentShape(Rectangle())
                        .background(desktop.page == page ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundColor(desktop.page == page ? .white : .primary)
                }.buttonStyle(.plain)
            }
            Divider().padding(.vertical, 10)
            Text("我的设备").font(.caption).foregroundColor(.secondary)
            Label(companion.localName, systemImage: "laptopcomputer").lineLimit(1)
            if let pair = companion.pair {
                Label(pair.name, systemImage: companion.verified ? "link" : "display").lineLimit(1)
            }
            Spacer()
            Text("MacLink  " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                .font(.caption).foregroundColor(.secondary)
        }.padding(14).frame(width: 185).background(Color(nsColor: .controlBackgroundColor))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.09)))
    }
    private func warning(_ s: String) -> some View {
        Label(s, systemImage: "exclamationmark.triangle").foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
    }
    private func row(_ name: String, _ value: String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
    }

    private var confirmation: some View {
        card {
            Text("与 \(companion.peerName) 配对").font(.headline)
            Text(companion.code).font(.system(size: 28, weight: .semibold, design: .monospaced))
            Text("核对两台 Mac 显示的六位数字。双方确认后，配对密钥将保存在本机钥匙串。").foregroundColor(.secondary)
            Toggle("连接后自动开启键鼠共享", isOn: $companion.autoShare)
            Toggle("同步双方新复制的纯文本", isOn: $companion.clipboard)
            Text("只与信任的 Mac 配对。同步的普通文本可能包含验证码等敏感信息。")
                .font(.callout).foregroundColor(.secondary)
            HStack {
                Button(companion.confirmed ? "等待另一台 Mac 确认" : "数字一致，确认配对") { companion.confirm() }
                    .disabled(companion.confirmed).buttonStyle(.borderedProminent)
                Button("取消配对") { probe.stop(); desktop.invitation = Invitation.generate() }
            }
        }
    }

    @ViewBuilder private var home: some View {
        if !companion.verified {
            card {
                Text(probe.status).font(.headline)
                Button("前往连接管理") { desktop.page = .devices }
            }
        } else {
            if !sharing.message.isEmpty { Text(sharing.message).foregroundColor(.secondary) }
        }
        if !access.ready { permissions }
        card { Arrangement(sharing: sharing, companion: companion, controller: desktop.role == .listen) }
        if desktop.role == .listen {
            Text("按住 Control 双指左右滑动，或按 Control + ← / → 切换对端桌面。三指和四指手势可在「偏好设置」中配置。")
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        card {
            HStack {
                metric("传输接口", probe.route.isEmpty ? "—" : String(probe.route.prefix(while: { !$0.isWhitespace })))
                metric("最新 RTT", latency(probe.samples.last))
                metric("中位数", latency(probe.percentile(0.5)))
                metric("P95", latency(probe.percentile(0.95)))
            }
        }
        remotePower
        card {
            Toggle("跨屏时自动亮屏", isOn: $companion.autoWake).disabled(desktop.role != .listen)
            Toggle("同步文本剪贴板", isOn: $companion.clipboard)
            Text("双方均启用共享与文本同步后生效。").font(.callout).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var devices: some View {
        card {
            Picker("本机角色", selection: $desktop.role) {
                ForEach(Role.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(probe.running || companion.pair != nil)
            if let pair = companion.pair {
                row("已信任设备", pair.name)
                Button("撤销信任", role: .destructive) { forget = true }
            } else if desktop.role == .listen {
                HStack {
                    Text("首次连接密钥")
                    Button(desktop.reveal ? "隐藏" : "查看") { desktop.reveal.toggle() }
                    Button("重新生成") { desktop.invitation = Invitation.generate() }.disabled(probe.running)
                }
                if desktop.reveal {
                    Text(desktop.invitation).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Text("另一台 Mac 选择受控，输入这串密钥。配对后无需再次输入。").foregroundColor(.secondary)
            } else {
                SecureField("输入主控显示的 32 位密钥", text: $desktop.typedKey).textFieldStyle(.roundedBorder).disabled(probe.running)
                if !desktop.typedKey.isEmpty && desktop.key == nil { warning("请检查密钥长度和十六进制字符。") }
            }
            Divider()
            Toggle("允许点对点 Wi-Fi", isOn: $desktop.p2p).disabled(probe.running)
            Text("使用不同 Wi-Fi 时，请在两台 Mac 上都启用。").font(.callout).foregroundColor(.secondary)
            HStack {
                Button(probe.running ? "断开连接" : "开始连接") {
                    if probe.running { probe.stop() } else { desktop.connect() }
                }.buttonStyle(.borderedProminent).disabled(!probe.running && desktop.key == nil)
                Text(probe.status).fixedSize(horizontal: false, vertical: true)
            }
            if companion.verified { Button("前往控制中心") { desktop.page = .home } }
        }
        permissions
        card {
            Text("连接诊断").font(.headline)
            row("传输接口与字节数", probe.route.isEmpty ? "等待传输报告" : probe.route)
            row("应答次数", String(probe.count))
            DisclosureGroup("诊断记录", isExpanded: $showLog) {
                VStack(alignment: .leading, spacing: 8) {
                    Button("复制诊断记录") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(probe.diagnostics, forType: .string)
                    }.disabled(probe.log.isEmpty)
                    Text(probe.diagnostics).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var remotePower: some View {
        card {
            HStack {
                Text("对端显示器").font(.headline)
                Spacer()
                Text(companion.profile?.displayState ?? (companion.verified ? "状态未知" : "离线")).foregroundColor(.secondary)
            }
            HStack {
                Button("远程亮屏") { companion.powerCommand(wake: true) }
                Button("关闭对端显示器") { companion.powerCommand(wake: false) }
            }.disabled(!companion.verified || companion.profile?.allowsPower != true)
            if let profile = companion.profile {
                Text(profile.allowsPower ? (profile.standby ? "对端智能待机生效中" : "对端智能待机未生效") : "请在对端的「电源与唤醒」中允许显示器控制。")
                    .font(.callout).foregroundColor(.secondary)
            }
        }
    }
    @ViewBuilder private var energy: some View {
        remotePower
        card {
            Text("本机电源").font(.headline)
            row("显示器状态", companion.localDisplay)
            row("供电情况", companion.onAC ? "已接通电源" : "电池或未知")
            Toggle("智能待机", isOn: $companion.standby)
            Toggle("仅接通电源时保持运行", isOn: $companion.acOnly).disabled(!companion.standby)
            Text(companion.holding ? "本机保持运行，显示器仍可自动关闭。" : "当前按系统设置休眠。").foregroundColor(.secondary)
        }
        card {
            Toggle("允许已配对的 Mac 控制本机显示器", isOn: $companion.allowPower)
            Toggle("跨屏时自动亮屏", isOn: $companion.autoWake).disabled(desktop.role != .listen)
            Text("亮屏需要对端在线。系统睡眠或合盖后可能离线，锁屏后需在本机解锁。").foregroundColor(.secondary)
        }
    }
    @ViewBuilder private var settings: some View {
        card {
            Text("启动与连接").font(.headline)
            if #available(macOS 13, *) {
                Toggle("登录时启动", isOn: Binding(get: { login }, set: { value in
                    do { loginMessage = try LoginItem.change(value) } catch { loginMessage = error.localizedDescription }
                    login = LoginItem.enabled
                }))
                if !loginMessage.isEmpty { Text(loginMessage).foregroundColor(.secondary) }
            } else { Text("登录启动需要 macOS 13 或更高版本。") }
            Toggle("启动和掉线后自动连接已信任设备", isOn: $companion.autoConnect)
            Toggle("连接已信任设备后自动开启键鼠共享", isOn: $companion.autoShare)
            Text("亮屏解锁、网络重连或安全输入结束后自动恢复。手动暂停、紧急切回、撤权或屏幕布局变化后须重新开启。").font(.callout).foregroundColor(.secondary)
        }
        card {
            Text("跨屏与输入").font(.headline)
            if desktop.role == .listen {
                Picker("指针定位", selection: $sharing.pointerHighlight) {
                    Text("仅手动").tag(PointerHighlightMode.off)
                    Text("跨屏时短暂显示").tag(PointerHighlightMode.temporary)
                    Text("始终显示").tag(PointerHighlightMode.persistent)
                }.pickerStyle(.segmented)
            } else {
                Text("跨屏时的指针定位方式由主控 Mac 设置。").font(.callout).foregroundColor(.secondary)
            }
            HStack {
                Button("定位指针") { sharing.locatePointer() }
                Text(modifiers == 0 && escape == 37 ? "⌃⌥L 已用作紧急切回，请使用定位按钮。" : "共享期间按 ⌃⌥L，在指针所在的 Mac 上显示圆环。")
                    .font(.callout).foregroundColor(.secondary)
            }
            Toggle("跨屏后将三指或四指桌面手势发给对端", isOn: $sharing.relayTrackpad)
                .disabled(sharing.phase != .local)
            Text("默认开启。控制对端时，左右滑切换对端桌面，上划打开对端调度中心。切回本机后手势照常使用。")
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("主控为 macOS 26 或 27 时可实验性转发系统手势。两台都用 1.0.11 或更高版本时，对端按自己的键盘快捷键设置执行。若无响应，请查看「连接管理 → 诊断记录」。")
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Picker("边缘停留时间", selection: $delay) {
                ForEach([0, 100, 250, 500], id: \.self) { Text("\($0) ms").tag($0) }
            }.onChange(of: delay) { value in
                sharing.delayMS = value
                UserDefaults.standard.set(value, forKey: "delay")
            }
            HStack {
                Picker("紧急切回", selection: $modifiers) {
                    Text("⌃ Control + ⌥ Option").tag(0)
                    Text("⌃ Control + ⇧ Shift").tag(1)
                    Text("⌘ Command + ⌥ Option").tag(2)
                    Text("⌘ Command + ⇧ Shift").tag(3)
                    Text("⌃ Control + ⌥ Option + ⌘ Command").tag(4)
                }.onChange(of: modifiers) { value in
                    sharing.escapeModifiers = Shortcut.modifiers[value] ?? [.maskControl, .maskAlternate]
                    UserDefaults.standard.set(value, forKey: "modifiers")
                }
                Picker("按键", selection: $escape) {
                    ForEach(Shortcut.keys, id: \.1) { name, code in Text(name).tag(code) }
                }.onChange(of: escape) { value in
                    sharing.escapeKey = Int64(value)
                    UserDefaults.standard.set(value, forKey: "escape")
                }
            }
            Text("等待自动恢复时也可按 ⌃⌥Esc 取消恢复。若系统未响应，可从菜单栏取消自动恢复。").foregroundColor(.secondary)
            Divider()
            Toggle("同步文本剪贴板", isOn: $companion.clipboard)
            Text("仅同步双方开启后复制的纯文本，每次最多 64 KiB。暂停共享时停止同步。").font(.callout).foregroundColor(.secondary)
        }
        permissions
    }

    private var permissions: some View {
        card {
            HStack {
                Text("本机权限").font(.headline)
                Spacer()
                Button("重新检查") { refreshAccess() }
            }
            permission(.accessibility)
            permission(.monitoring)
            permission(.postEvents)
            if !access.ready {
                if access.needs(.postEvents) {
                    warning("「\(controlTitle)」已允许。发送键鼠事件尚未生效，请先按 ⌘Q 退出并重开 MacLink。若仍未生效，点「发送键鼠事件」旁的「申请权限」。")
                } else if !access.accessibility {
                    Text("如果「\(controlTitle)」开关已开启，请按 ⌘Q 完全退出并重开 MacLink，再核对授权的应用路径。")
                        .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if settingsFailed { warning("无法打开设置，请手动进入系统设置的隐私与安全页面。") }
                Text(permissionHint)
                    .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("列表里没有 MacLink？复制当前应用路径，点系统列表下方的「＋」，按 ⇧⌘G 粘贴路径并回车。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(Bundle.main.bundleURL.path).font(.caption).foregroundColor(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("复制路径") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Bundle.main.bundleURL.path, forType: .string)
                    }
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
            }
        }
    }
    private var permissionHint: String {
        if pending != nil { return "已发出申请，正在检查权限。如果没有弹窗，请点对应的「打开设置」。" }
        if let request = timedOut {
            let title = permissionName(request)
            return "「\(title)」尚未生效。请打开设置确认开关，按系统提示退出并重新打开 MacLink。"
        }
        return "请在两台 Mac 上分别申请权限，按系统提示退出并重新打开 MacLink。"
    }
    private var controlTitle: String {
        if #available(macOS 27, *) { return "设备控制和数据访问" }
        return "辅助功能"
    }
    private func refreshAccess() {
        access = .current()
        if access.ready { companion.permissionsBecameReady() }
        if let request = pending, !access.needs(request) { pending = nil }
        if let request = timedOut, !access.needs(request) { timedOut = nil }
    }
    private func permissionName(_ request: InputPermissions.Request) -> String {
        switch request {
        case .accessibility: return controlTitle
        case .monitoring: return "输入监控"
        case .postEvents: return "发送键鼠事件"
        }
    }
    private func permission(_ request: InputPermissions.Request) -> some View {
        HStack {
            Text(permissionName(request))
            Spacer()
            switch access.status(for: request) {
            case .waitingForAccessibility:
                Text("等待「\(controlTitle)」授权").foregroundColor(.secondary)
            case .missing:
                Button(pending == request ? "已申请" : "申请权限") {
                    refreshAccess()
                    guard access.needs(request), pending != request else { return }
                    pending = request
                    timedOut = nil
                    settingsFailed = false
                    request.send()
                    refreshAccess()
                }.disabled(pending == request)
                Button("打开设置") {
                    let anchor = request == .monitoring ? "ListenEvent" : "Accessibility"
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + anchor)
                    settingsFailed = !(url.map { NSWorkspace.shared.open($0) } ?? false)
                }
            case .allowed:
                Label("已允许", systemImage: "checkmark.circle").foregroundColor(.secondary)
            }
        }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundColor(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func latency(_ value: Double?) -> String { value.map { String(format: "%.2f ms", $0) } ?? "—" }
}

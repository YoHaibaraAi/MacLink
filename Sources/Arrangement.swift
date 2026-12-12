import SwiftUI

struct Arrangement: View {
    @ObservedObject var sharing: Sharing
    @ObservedObject var companion: Companion
    let controller: Bool
    @State private var translation = CGSize.zero

    var body: some View {
        let direction = controller ? sharing.edge : sharing.edge.opposite
        let peer = companion.profile
        let localPorts = ScreenPort.exposed(sharing.displays, selected: sharing.selectedDisplay, edge: direction)
        let peerPorts = ScreenPort.exposed(peer?.monitors ?? [], selected: peer?.selection ?? "", edge: direction.opposite)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("屏幕布局").font(.headline)
                Spacer()
                if controller {
                    Picker("对端位置", selection: $sharing.edge) {
                        ForEach(Edge.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).frame(maxWidth: 320)
                    Button { sharing.edge = sharing.edge.opposite } label: { Image(systemName: "arrow.left.arrow.right") }.help("交换方向")
                } else { Text("主控位于本机" + direction.title).foregroundColor(.secondary) }
            }.disabled(sharing.requested || sharing.peerArmed)
            GeometryReader { geo in
                let size = geo.size
                let vertical = !direction.vertical
                let reverse = direction == .left || direction == .top
                let w = vertical ? size.width : (size.width - 40) / 2
                let h = vertical ? (size.height - 30) / 2 : size.height
                let shift = CGSize(width: vertical ? 0 : w + 40, height: vertical ? h + 30 : 0)
                ZStack(alignment: .topLeading) {
                    ScreenGroup(screens: sharing.displays, ports: localPorts, title: "本机", color: .blue)
                        .frame(width: w, height: h).offset(reverse ? shift : .zero)
                    ScreenGroup(screens: peer?.monitors ?? [], ports: peerPorts, title: companion.peerName, color: .indigo)
                        .frame(width: w, height: h).contentShape(Rectangle())
                        .offset(reverse ? .zero : shift).offset(translation)
                        .gesture(DragGesture(minimumDistance: 8).onChanged { value in
                            if controller && !sharing.requested && !sharing.peerArmed { translation = value.translation }
                        }.onEnded { value in
                            defer { translation = .zero }
                            guard controller && !sharing.requested && !sharing.peerArmed else { return }
                            let x = value.translation.width + (reverse ? -shift.width : shift.width) / 2
                            let y = value.translation.height + (reverse ? -shift.height : shift.height) / 2
                            sharing.edge = abs(x) > abs(y) ? (x < 0 ? .left : .right) : (y < 0 ? .top : .bottom)
                        })
                    Image(systemName: vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                        .foregroundColor(.secondary).position(x: size.width / 2, y: size.height / 2)
                }
            }.frame(height: direction.vertical ? 162 : 252).padding(12)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            displayPicker("本机显示器", $sharing.selectedDisplay, sharing.displays).disabled(sharing.requested)
            if controller, let peer = peer {
                displayPicker("对端显示器", Binding(get: { peer.selection }, set: companion.selectRemote), peer.monitors)
                    .disabled(sharing.peerArmed || sharing.requested)
            }
            if localPorts.isEmpty || (peer != nil && peerPorts.isEmpty) {
                Label("所选边缘被其他屏幕占满，请改选显示器或切回自动。", systemImage: "exclamationmark.triangle").foregroundColor(.orange)
            } else {
                Text(sharing.requested || sharing.peerArmed ? "亮色边线是跨屏入口。暂停两端共享后可调整布局。" :
                    "亮色边线是可用入口，自动避开本机屏幕接缝。主控可拖动对端调整方向。").foregroundColor(.secondary).font(.callout)
            }
        }
        .onChange(of: sharing.edge) { _ in companion.publish() }
        .onChange(of: sharing.selectedDisplay) { _ in companion.publish() }
    }

    private func displayPicker(_ title: String, _ selection: Binding<String>, _ monitors: [Monitor]) -> some View {
        Picker(title, selection: selection) {
            Text("自动 · 所有外露边缘").tag("")
            ForEach(Array(monitors.enumerated()), id: \.element.id) { i, m in Text("\(i + 1) · " + m.label).tag(m.id) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ScreenGroup: View {
    let screens: [Monitor]
    let ports: [ScreenPort]
    let title: String
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            if screens.isEmpty {
                Spacer()
                Image(systemName: "display").font(.largeTitle).foregroundColor(.secondary)
                Text("等待对端显示器").foregroundColor(.secondary)
                Spacer()
            } else {
                GeometryReader { g in
                    let rect = screens.reduce(CGRect.null) { $0.union($1.bounds) }
                    let ratio = min(g.size.width / rect.width, g.size.height / rect.height)
                    let left = (g.size.width - rect.width * ratio) / 2
                    let top = (g.size.height - rect.height * ratio) / 2
                    ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                        let b = screen.bounds
                        let port = ports.first { $0.monitor.id == screen.id }
                        let w = b.width * ratio, h = b.height * ratio
                        ZStack {
                            RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [color.opacity(0.82),color.opacity(0.48)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .padding(2).opacity(port != nil ? 1 : 0.48)
                            Text("\(index + 1)").font(.headline).foregroundColor(.white)
                            if let port = port {
                                Path { path in
                                    let e = port.edge
                                    for segment in port.spans {
                                        let start = (segment.lowerBound - (e.vertical ? b.minY : b.minX)) * ratio
                                        let end = (segment.upperBound - (e.vertical ? b.minY : b.minX)) * ratio
                                        let x = e == .right ? w - 2 : 2, y = e == .bottom ? h - 2 : 2
                                        path.move(to: e.vertical ? CGPoint(x: x, y: start) : CGPoint(x: start, y: y))
                                        path.addLine(to: e.vertical ? CGPoint(x: x, y: end) : CGPoint(x: end, y: y))
                                    }
                                }.stroke(Color.cyan, lineWidth: 4)
                            }
                        }.frame(width: w, height: h)
                        .position(x: left + (b.midX - rect.minX) * ratio, y: top + (b.midY - rect.minY) * ratio)
                        .accessibilityLabel(screen.label)
                    }
                }
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
            }
        }
    }
}

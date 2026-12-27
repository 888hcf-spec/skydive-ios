import DeviceHubMedia
import SwiftUI
import DeviceHubClient
import DeviceHubCore
import NetworkExtension
import UIKit

struct PhoneSetup: View {
    @Bindable var model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("glide.connectedOnce") private var returning = false
    @AppStorage("skydive.tunnelMode") private var tunnelMode = "embedded"
    @State private var stage: Stage = .welcome
    @State private var work: Task<Void,Never>?
    @State private var issue = ""
    @State private var openSettings = false
    @State private var retryPair = false
    @State private var tools = false
    @State private var confirmClearPairing = false

    enum Stage {
        case welcome, starting, pair, pairing, choose, finding, ready, failed
        var progress: Int {
            switch self {
            case .welcome, .starting: 1
            case .pair, .pairing: 2
            default: 3
            }
        }
    }

    private var busy: Bool { [.starting,.pairing,.finding].contains(stage) }
    private var title: String {
        switch stage {
        case .welcome: returning ? "重新连接你的 iPhone" : "让 Skydive 控制手机"
        case .starting: "正在设置 Skydive"
        case .pair: "配对这台 iPhone"
        case .pairing: model.pairingCode != nil ? "你的配对码" : "正在准备配对码"
        case .choose: "这是哪台 iPhone？"
        case .finding: "正在检查你的 iPhone"
        case .ready: "一切就绪"
        case .failed: "再试一次"
        }
    }
    private var detail: String {
        switch stage {
        case .welcome: return returning ? "Skydive 会使用已保存的配对。请保持 iPhone 解锁并打开 Wi-Fi。" : "Skydive 需要本地连接才能看到屏幕并替你点击。何时与 OpenAI 共享由你决定。"
        case .starting: return "请允许 iOS 的请求，可能需要输入 iPhone 密码。"
        case .pair: return "你需要快速去一趟「设置」。先看步骤，知道要去哪里。"
        case .pairing:
            return model.pairingCode == nil ? "请留在这里，直到六位配对码出现。" : "切换到「设置」前请记住这些数字，只在这台 iPhone 上输入。"
        case .choose: return "只选择你手里这台 iPhone。"
        case .finding: return "保持 Wi-Fi 打开、手机竖直。Skydive 正在检查屏幕和触控。"
        case .ready: return "iPhone 已连接。只有开始实时会话时才会与 OpenAI 共享屏幕。"
        case .failed: return issue
        }
    }
    private var symbol: String {
        switch stage {
        case .welcome, .starting: "lock.shield.fill"
        case .pair, .pairing: "gearshape.fill"
        case .ready: "checkmark"
        case .failed: "arrow.clockwise"
        default: "iphone"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing:20) {
                if stage != .ready && stage != .failed && !returning {
                    HStack(spacing:6) {
                        ForEach(1...3,id:\.self) { i in
                            Capsule().fill(i <= stage.progress ? Color.blue : Color.blue.opacity(0.14)).frame(height:5)
                        }
                    }.frame(width:116).accessibilityLabel("第 \(stage.progress) 步，共 3 步")
                }
                Image(systemName:symbol).font(.system(size:36,weight:.medium))
                    .foregroundStyle(.white).frame(width:86,height:86)
                    .background(LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    .shadow(color:.blue.opacity(0.2),radius:14,y:7).accessibilityHidden(true)
                VStack(spacing:10) {
                    Text(title).font(.title.bold()).tracking(-0.6).accessibilityAddTraits(.isHeader)
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.multilineTextAlignment(.center)
                if busy && !(stage == .pairing && model.pairingCode != nil) { ProgressView().accessibilityLabel(title) }
                instructions
            }.padding(.horizontal,24).padding(.vertical,20).frame(maxWidth:.infinity)
        }
        .background(LinearGradient(colors:[Color(red:0.9,green:0.95,blue:1),.white],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .safeAreaInset(edge:.bottom) {
            if !busy && stage != .choose {
                VStack(spacing:12) { buttons }.frame(maxWidth:.infinity)
                    .padding(.horizontal,24).padding(.vertical,12)
            }
        }
        .navigationTitle("手机设置").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button(busy || stage == .choose ? "取消" : "关闭") {
                    if busy || stage == .choose { disconnect() }
                    dismiss()
                }
            }
            if !busy && (model.hasSession || !model.devices.isEmpty || model.usesExternalTunnel || model.localConnection.status == .connected) {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        if model.hasSession || model.agentRun != nil {
                            Button("其他控制",systemImage:"slider.horizontal.3") { tools = true }
                        }
                        if model.hasSession || (!model.usesExternalTunnel && model.localConnection.status == .connected) {
                            Button("断开连接",systemImage:"power",role:.destructive) { disconnect() }
                        }
                        if !model.devices.isEmpty {
                            Button("重新配对",systemImage:"arrow.clockwise") { begin(forcePair:true) }
                        }
                        if !model.devices.isEmpty {
                            Button("清除配对记录",systemImage:"trash",role:.destructive) { confirmClearPairing = true }
                        }
                    } label: { Image(systemName:"ellipsis.circle") }.accessibilityLabel("更多选项")
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .confirmationDialog("清除配对记录？",isPresented:$confirmClearPairing,titleVisibility:.visible) {
            Button("清除并重新配对",role:.destructive) {
                returning = false
                work = Task {
                    await model.clearPairingRecord()
                    guard !Task.isCancelled else { return }
                    begin(forcePair:true)
                }
            }
            Button("取消",role:.cancel) {}
        } message: {
            Text("只清除 Skydive 保存在本机的配对记录，不影响其他 App。清除后需要重新输入六位配对码。")
        }
        .onAppear {
            if model.phoneReady { stage = .ready }
            else if (model.usesExternalTunnel || model.localConnection.status == .connected) && model.initialized && !model.hasSession {
                if model.devices.isEmpty { stage = .pair }
                else if model.devices.count > 1 || (UserDefaults.standard.string(forKey:"glide.lastPhone").map { saved in
                    !model.devices.contains { $0.id.rawValue == saved }
                } ?? false) { stage = .choose }
            }
            else if model.agentRun != nil { tools = true }
        }
        .onChange(of:model.phoneReady) { _, ready in
            if stage == .ready && !ready && !tools { stage = .welcome }
        }
        .sheet(isPresented:$tools,onDismiss:{ stage = model.phoneReady ? .ready : .welcome }) {
            NavigationStack {
                ScrollView { GlidePanel(model:model).padding() }
                    .navigationTitle("其他控制").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { tools = false } }
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        switch stage {
        case .welcome, .starting:
            VStack(spacing:18) {
                item("network","本地网络","点「允许」，Skydive 才能找到这台 iPhone。")
                if model.embeddedTunnelAvailable {
                    Picker("连接路线",selection:$tunnelMode) {
                        Text("内置 VPN").tag("embedded")
                        Text("LocalDevVPN App").tag("external")
                    }.pickerStyle(.segmented)
                    if tunnelMode == "external" {
                        item("shield","LocalDevVPN","打开 LocalDevVPN，设置 Device IP 10.7.0.1/32、Tunnel IP 10.7.1.1/32，在那边点连接后再继续。Skydive 不是用付费开发者团队签名时用这条路线。")
                    } else {
                        item("shield","VPN 配置","点「允许」把 Skydive 连接到这台手机。这可能替换其他正在运行的 VPN，你的正常上网流量不会经过 Skydive。")
                    }
                } else {
                    item("shield","LocalDevVPN（免费路线）","此版本没有内置 VPN 扩展，通过免费的 LocalDevVPN App 连接。步骤：1. 安装并打开 LocalDevVPN；2. 设置 Device IP 10.7.0.1/32、Tunnel IP 10.7.1.1/32；3. 在 LocalDevVPN 里点连接；4. 回到 Skydive 点继续。控制手机期间请保持它连接。注意：内置 VPN 版需要付费开发者账号签名，免费签名请用这个 external 版 + LocalDevVPN，不要装错版本。")
                }
            }.card()
        case .pair, .pairing:
            if let code = model.pairingCode, stage == .pairing {
                Text(code).font(.system(size:40,weight:.bold,design:.monospaced))
                    .tracking(4).minimumScaleFactor(0.65).lineLimit(1)
                    .foregroundStyle(.blue).privacySensitive().card()
            }
            VStack(spacing:18) {
                item("1.circle.fill","打开「设置」","前往「隐私与安全性 → 开发者模式」。")
                item("2.circle.fill","点「与 Skydive 配对」","如有提示，先输入 iPhone 密码。")
                item("3.circle.fill","输入 Skydive 的六位码","配对后返回 Skydive。忘记配对码可切回来再看。")
            }.card()
            if stage == .pairing && model.pairingCode != nil {
                Button("重新开始配对") {
                    work?.cancel()
                    stage = .starting
                    work = Task {
                        await model.stop()
                        guard !Task.isCancelled else { return }
                        pair()
                    }
                }.buttonStyle(.bordered)
            }
        case .choose:
            ForEach(model.devices) { device in
                Button(device.name) { work = Task { await find(device) } }.buttonStyle(.bordered)
            }
        case .ready:
            VStack(spacing:16) {
                item("checkmark.circle.fill","屏幕已连接","Skydive 已能在本地看到这台 iPhone。")
                item("hand.tap.fill","触控就绪","实时会话中回到 Skydive 即可停止。")
            }.card()
        default: EmptyView()
        }
    }

    private func item(_ icon:String,_ name:String,_ body:String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).font(.title3).foregroundStyle(.blue).frame(width:26)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.headline)
                Text(body).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private var buttons: some View {
        switch stage {
        case .welcome: primary(returning ? "重新连接" : "继续") { begin() }
        case .pair: primary("开始配对") { pair() }
        case .ready: primary("完成") { dismiss() }
        case .failed:
            if openSettings { Button("打开 Skydive 设置") { UIApplication.shared.open(URL(string:UIApplication.openSettingsURLString)!) } }
            primary(retryPair ? "重新配对" : "重试") { begin(forcePair:retryPair) }
            if !model.devices.isEmpty && !retryPair {
                Button("清除配对重新配对") { confirmClearPairing = true }
            }
        default: EmptyView()
        }
    }

    private func primary(_ text:String, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Text(text).font(.headline).frame(maxWidth:.infinity,minHeight:56)
                .foregroundStyle(.white).background(Color(red:0.14,green:0.35,blue:0.88),in:RoundedRectangle(cornerRadius:20))
        }.disabled(model.closing)
    }

    private func disconnect() {
        work?.cancel()
        // In external mode the VPN belongs to LocalDevVPN; leave it running.
        if !model.usesExternalTunnel { model.localConnection.disconnect() }
        stage = .welcome
        work = Task { await model.stop() }
    }

    private func begin(forcePair:Bool = false) {
        stage = .starting
        openSettings = false
        retryPair = false
        work = Task {
            if model.hasSession || model.agentRun != nil || model.initialized { await model.stop() }
            guard !Task.isCancelled else { return }
            if !model.usesExternalTunnel {
                do { try await model.localConnection.connect(displayName:"Skydive") }
                catch {
                    if !Task.isCancelled { fail("请允许 Skydive 添加 VPN 配置。如果有其他 VPN 正在运行，请先暂停。如果 Skydive 是用免费 Apple ID 签名的，请返回改选 LocalDevVPN 路线。") }
                    return
                }
            }
            guard !Task.isCancelled else { return }
            await model.prepare()
            guard !Task.isCancelled else { return }
            guard model.initialized else {
                fail(model.usesExternalTunnel
                    ? "请打开 Wi-Fi、在 Skydive 设置里允许本地网络，并保持 LocalDevVPN 连接（Device IP 10.7.0.1）。"
                    : "请打开 Wi-Fi，并在 Skydive 设置里允许本地网络。",settings:true)
                return
            }
            model.startDiscovery()
            if forcePair || model.devices.isEmpty { stage = .pair }
            else if model.devices.count == 1 { await find(model.devices[0]) }
            else { stage = .choose }
        }
    }

    private func pair() {
        stage = .pairing
        guard model.canStart else { fail("请稍等片刻再重试。",pair:true); return }
        model.startPairing()
        work = Task {
            let start = Date()
            while model.pairing {
                let limit: TimeInterval = model.pairingCode == nil ? 20 : 120
                if Date().timeIntervalSince(start) > limit && !model.pairedNow {
                    await model.stop()
                    guard !Task.isCancelled else { return }
                    fail("配对超时。请打开 Wi-Fi，重新开始获取新配对码。",pair:true)
                    return
                }
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard model.pairedNow, let selected = model.justPairedDevice else {
                explain("配对未完成。请重新开始，在开发者模式里选择 Skydive 并及时输入新配对码。",pair:true)
                return
            }
            await find(selected)
        }
    }

    private func find(_ selected: DeviceSummary) async {
        stage = .finding
        while model.backgrounded {
            do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
        }
        do {
            try await model.waitForPhone(selected)
            returning = true
            stage = .ready
            return
        } catch {
            guard !Task.isCancelled else { return }
        }
        if model.hasSession || model.connecting { await model.stop() }
        guard !Task.isCancelled else { return }
        await model.refreshRouteDiagnostics()
        guard !Task.isCancelled else { return }
        explain("无法连接到这台 iPhone。请保持 Wi-Fi 打开、解锁手机，并检查 Skydive 设置里的本地网络权限。",settings:true)
    }

    private func fail(_ text:String,settings:Bool = false,pair:Bool = false) {
        issue = text; openSettings = settings; retryPair = pair; stage = .failed
    }

    private func explain(_ fallback:String,settings:Bool = false,pair:Bool = false) {
        switch model.lastFailure {
        case .localNetworkDenied: fail("请为 Skydive 打开本地网络权限，然后回来重试。",settings:true)
        case .developerModeDisabled: fail("打开「设置 → 隐私与安全性 → 开发者模式」，打开它并按提示重启。")
        case .deviceLocked: fail("请解锁 iPhone 后重试。")
        case .deviceBusy: fail("请先结束其他手机控制会话，再重试。")
        case .developerImageUnavailable,.developerImageIncompatible:
            fail("这台 iPhone 的开发者服务尚未准备好。请连接 Mac 上的 Xcode 一次完成准备，或用兼容的手机端工具挂载匹配的开发者镜像，然后重试。Skydive 无法自己完成这一步。")
        case .needsPairing,.pairingTimedOut,.pairingRejected,.incorrectPairingCode,.corruptPairingRecord,.peerAuthenticationFailed:
            fail("请重新配对，在开发者模式里选择 Skydive 并输入最新配对码。",pair:true)
        case .decoderFailed,.mediaStalled: fail("请保持 iPhone 竖直并解锁，然后重试。")
        default:
            if model.routePeerIsLocalAddress {
                fail("地址填反了：Device IP 应为 10.7.0.1/32、Tunnel IP 应为 10.7.1.1/32。请在 LocalDevVPN 里改好并重新连接，再回来重试。")
            } else if model.externalRouteBlocked {
                fail("没检测到 LocalDevVPN 通道。请打开 LocalDevVPN，确认 Device IP 10.7.0.1/32、Tunnel IP 10.7.1.1/32 并已连接，再回来重试。如果之前装过内置 VPN 版，旧 VPN 配置已被自动清理，连接 LocalDevVPN 后重试即可。")
            } else {
                fail(fallback,settings:settings,pair:pair)
            }
        }
    }
}

private extension View {
    func card() -> some View {
        padding(20).frame(maxWidth:.infinity).background(.white,in:RoundedRectangle(cornerRadius:24))
            .shadow(color:.blue.opacity(0.07),radius:16,y:6)
    }
}

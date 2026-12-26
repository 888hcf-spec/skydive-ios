# Skydive iOS 免电脑适配报告

分支：`iphone-standalone-ipa`（基于 JuanQuenga/skydive-ios main，
v0.30.0 build 76，Apache-2.0；本分支 build 号递增为 77）
目标设备：iPhone 13（iPhone14,5）/ iOS 27.0.1 / 全能签 / 不越狱

> 说明：Hu 对原仓库无写权限，无法在原仓库建分支。按委托预案，Fork 到
> 888hcf-spec（保留完整 Git 历史、LICENSE、NOTICE、作者信息），在 Fork
> 内建 `iphone-standalone-ipa` 分支。不是独立新项目，未重写核心模块。

## 一、机制结论（源码核实）

### 配对：已是 iOS 27 设置输码的免电脑配对
- App 广播 pairable host，用户到「设置 → 隐私与安全性 → 开发者模式」
  选择 Skydive 并输入 App 显示的六位码（`Examples/CellUseDemo/PhoneSetup.swift`
  配对阶段文案与流程；`ProbeModel.startPairing()` 消费
  `client.pair(PairingRequest())` 的 `.waitingForCodeEntry(code)` 事件）。
- 底层是 DeviceHub/idevice 的 RemotePairing（Ed25519，六位码由
  `Scripts/build-glide-pairing.sh` 补丁注入 responder），Bonjour 服务
  `_remotepairing-manual-pairing._tcp` 等在 `Config/Info.plist`
  `NSBonjourServices` 声明。App 以 `controllerModel: "Mac17,7"` 向
  传输层表明身份（`ProbeModel.configureClient()`、
  `Runtime/Sources/CellUseRuntime/CellUseConnection.swift`）。
- 配对记录存 Keychain vault（service = `<bundleID>.pairing`），后续
  会话自动复用，不需要电脑参与。
- 与 Pinky 对照：Pinky 在 iOS 27 同样是「设置里输码配对」
  （pinky-upstream README 第 252 行）。Skydive 这一步已经免电脑，
  无需借鉴改造；Pinky 低于 iOS 27 需 Mac 配对的路径与本项目无关
  （本项目最低 iOS 27）。

### 隧道：内置 packet tunnel 与 LocalDevVPN 同原理
- 内置隧道 `Sources/CellUseTunnel/`：`NETunnelProviderManager` 启动
  `GlideTunnel.appex`（`Templates/EmbeddedTunnel/PacketTunnelProvider.swift`
  仅 4 行，子类化 `CellUsePacketTunnelProvider`）。Provider 只反射
  10.7.1.1（隧道接口）↔ 10.7.0.1（开发者服务 peer）之间的 IPv4
  TCP/UDP 包（`LocalPacketRoute.swift` 交换源/目的地址），只包含
  10.7.0.1/32 路由、排除默认路由，无 DNS/IPv6/远程服务器
  （`TunnelConfiguration.standard`、`Docs/embedded-tunnel.md`）。
- 这与 LocalDevVPN 的回环原理完全相同，peer 地址也相同（10.7.0.1）。
  因此隧道可以外置：原项目 cell-use 演示版一直支持外置隧道 +
  免费账号签名（`Docs/setup.md`、`Docs/faq.md`），只是 Skydive App
  的 UI 流程写死了先启动内置隧道（`PhoneSetup.begin()`、
  `GlideReconnect.restorePhone()`）。本分支补上了外置路线选择。
- Pinky 对照：其带自有 VPN 的 App 同样需要付费开发者账号，免费
  Apple ID 版改用 LocalDevVPN 外置（pinky-upstream README 第 252
  行）。本分支采用同一合法架构。

### 屏幕获取与控制：真实控制，非模拟
- 会话经 DeviceHub Rust FFI（`dependencies.json` 锁定
  JaviSoto/device-hub-ios 修订 + 校验和补丁）连接本机开发者服务：
  截图服务取帧（`probeScreenshots: true`，刻意不用 HEVC 显示流，
  原因见 README）、HID 通道投递 tap/swipe/type/Home
  （`GlideLive.swift`、`GlideCommands.swift`；动作集见
  `Docs/api.md`：tap/swipe/typeText 限 32 个可打印 ASCII/wait/finish）。
- 快速启动 Spotify/Clock/Maps 与闹钟快捷指令走 app-service 通道
  （`Patches/quick-launch.rs`、`Scripts/enable-quick-launch.py`）。
- 帧与麦克风经 WebRTC 发往 OpenAI，指令经 data channel 返回
  （`GlideLive.swift` RTCPeerConnection/RTCDataChannel）。

### 后台与 Live Activity
- `Config/Info.plist`：`UIBackgroundModes = [audio, processing]`，
  `BGTaskSchedulerPermittedIdentifiers = $(PRODUCT_BUNDLE_IDENTIFIER).probe.*`。
  实时会话靠音频后台模式维持；Extended run 用
  `BGContinuedProcessingTask`（iOS 26+，`ContinuedWork.swift`），
  通配符与最终签名 Bundle ID 不匹配时该功能注册失败（有
  `Scripts/configure-background-identifier.py` 预修正）。
- Live Activity / 灵动岛：`Examples/SkydiveActivity/SkydiveWidget.swift`
  + `SessionActivity.swift`。iPhone 13 无灵动岛，只显示锁屏
  Live Activity；外置变体剥离该扩展后无 Live Activity，状态在
  App 内查看（代码对扩展缺失是优雅降级的）。

### ChatGPT 账号与 API Key
- 实时语音**必须** ChatGPT 账号登录：OAuth 设备码或浏览器 PKCE
  （`GlideAccount.swift`、`BrowserLogin.swift`，client 为 Codex 的
  `app_EMoamEEZ73f0CkXaXp7hrann`），会话存 Keychain，SDP POST 到
  `chatgpt.com/realtime/sd`，session type `skydive`。这是 ChatGPT
  账号专有协议，不是公开 OpenAI Realtime API，**自备 API Key 无法
  替代**，也不支持 OpenAI 兼容接口替换。账号需有 Skydive 访问权限
  （README 注明）。
- App 内另有受限测试模式「OpenAI Vision」（`GlidePanel.swift` +
  `GlideAgent.swift`）：手动输入 API Key（不持久化，启动后清空）、
  固定 `api.openai.com/v1/responses` + 模型 `gpt-4.1-mini`、最多
  3 步动作。无自定义 Base URL/模型配置。本地模式（滚动/OCR 标签
  点击/输入）不联网。
- 未将任何 API Key 写入源码或仓库；原有接入能力全部保留，未为增加
  模型数量破坏实时语音。

## 二、核心阻塞：Network Extension entitlement 与全能签

- Host 与 Tunnel 两个 `.entitlements` 都只有
  `com.apple.developer.networking.networkextension = [packet-tunnel-provider]`
  （`Templates/EmbeddedTunnel/Host.entitlements`、`Tunnel.entitlements`）。
- `packet-tunnel-provider` capability 只对付费 Apple Developer
  Program 团队开放（原项目文档亦明示：
  `Docs/embedded-tunnel.md` 第 4 步「publishing developer needs paid
  signing for this capability」、`Docs/connection.md`、
  `Docs/setup.md` 首段）。免费 Apple ID / 全能签个人签名的
  provisioning profile 不包含该 entitlement。
- 后果：内置变体用免费签名时，签名工具要么拒绝、要么剥离
  entitlement；即使装上，`NETunnelProviderManager` 启动 provider
  也会失败，App 卡在 VPN 配置步骤。**安装成功但核心功能不可用**
  正是这种情况，不能把内置变体宣称为免费签名可用。
- 合法替代（本分支实现）：外置隧道变体剥离 `GlideTunnel.appex`
  （同时剥离 Live Activity 扩展，保持单 bundle 结构以提高全能签
  导入成功率——Hu 的全能签此前导入带 PlugIns 的 GlassPilot 失败过），
  隧道改由 App Store 免费 LocalDevVPN 提供（其开发者付费签名），
  Skydive 本体无需特殊 entitlement。App 运行时检测扩展缺失自动
  切换外置路线；内置变体也可在设置里手动选 LocalDevVPN 路线。
  核心控制能力（配对/截图/点击/语音）完整保留，未删除、未模拟。
- 未签名 IPA 中不嵌入 entitlement（`CODE_SIGNING_ALLOWED=NO` 编译），
  最终权限由签名者的 profile 决定；打包脚本还会剔除任何
  `_CodeSignature`/`embedded.mobileprovision`，保证产物真未签名。

## 三、免电脑分类

**结论：B（首次可能需要电脑一次），且有条件达到 A。**

- 安装：全能签在 iPhone 上完成（免费签名约 7 天需续签）。
- 首次配对：iPhone 设置输码，免电脑（源码核实，见上）。
- API/账号配置：ChatGPT 登录在 iPhone 上完成；API Key 测试模式
  在 App 内输入。
- 日常运行：全部在 iPhone 上，无电脑后台服务、无画面转发。
- 唯一可能需要电脑的一步：**开发者服务准备**（personalized
  developer image / DDI 挂载）。Skydive 无法自己完成，未准备时
  明确报错 `developerImageUnavailable`
  （`PhoneSetup.explain`、`Docs/setup.md`「Prepare developer
  services」）。若 Hu 的 iPhone 此前已被 Xcode 准备过或已挂载匹配
  镜像（iOS 27 重启保留；2026-12-13 Henge 曾报告 DDI ready，
  现状未核实），则全程免电脑（A）。否则需 Mac/Xcode 或桌面工具
  一次性准备（B）。StikDebug 手机端挂载 DDI 原理可行，但**未与
  Skydive 真机验证**，不作为保证路线。
- 系统大版本更新后可能需重新准备开发者服务；免费签名续签在
  iPhone 上完成。

## 四、iPhone 13 / iOS 27.0.1 兼容性

- 部署目标 iOS 27.0（`project.yml`、`Runtime/Package.swift`），
  原因：DeviceHub 传输与 Device Hub 配对流程要求 iOS 27
  （`Docs/faq.md`）。Hu 的 27.0.1 满足；不做版本号伪装降级。
- 架构 arm64（`UIRequiredDeviceCapabilities`、打包校验断言
  Mach-O arm64），iPhone14,5 适配；`TARGETED_DEVICE_FAMILY=1`
  （仅 iPhone），竖屏。
- Swift 6 严格并发、Xcode 27 编译；WebRTC 159.0.0（SPM 锁定）、
  Rust 1.95.0 构建 DeviceHubFFI。
- 无灵动岛：Live Activity 仅锁屏（内置变体）；外置变体无
  Live Activity。Action Button 快捷方式在 iPhone 13 上不存在，
  相关代码不影响运行（未核实真机表现）。

## 五、本分支改动清单

| 文件 | 改动与理由 |
|---|---|
| `Examples/CellUseDemo/ProbeModel.swift` | 新增 `embeddedTunnelAvailable`（检测 PlugIns/GlideTunnel.appex）与 `usesExternalTunnel`（扩展缺失强制外置；否则读 `skydive.tunnelMode` 设置） |
| `Examples/CellUseDemo/PhoneSetup.swift` | 欢迎页增加路线选择（Built-in VPN / LocalDevVPN app）与外置配置说明；`begin()` 外置模式跳过内置隧道启动；`disconnect()` 外置模式不关 LocalDevVPN；失败文案指向外置路线；开发者镜像报错文案如实说明需一次性准备 |
| `Examples/CellUseDemo/GlideReconnect.swift` | `restorePhone()` 外置模式跳过内置隧道启动 |
| `Examples/CellUseDemo/GlideHome.swift` | 隧道失败提示区分外置/内置并给出 LocalDevVPN 指引 |
| `Config/Project.xcconfig` | Fork 默认 Bundle ID 改 `com.888hcf.skydive`（原 `com.raynan.celluse` 为原作者 ID）；Local.xcconfig 仍可覆盖 |
| `Config/Info.plist`、`Config/Activity.plist`、`Templates/EmbeddedTunnel/Info.plist` | build 号 76 → 77 |
| `Scripts/package-unsigned.py` | 参数化 `--app/--output/--strip-appex`，默认行为与原脚本一致；始终剔除 `_CodeSignature` 与 provisioning profile |
| `Scripts/build-standalone-ipa.sh`（新） | macOS/Xcode 27 Release 未签名编译，产出双变体 IPA + SHA256SUMS + build-info.json，跑 Swift 测试（可 SKIP_TESTS） |
| `Scripts/verify-standalone-ipa.py`（新） | 双变体校验：真未签名、Bundle ID/后台通配符一致、arm64、许可证齐全、appex 构成符合变体定义；写校验和与构建元数据 |
| `.github/workflows/iphone-standalone-ipa.yml`（新） | xcode-27 runner 云端编译；workflow_dispatch 手动触发 + 分支推送自动编译；可选 publish_release 发布 Release（contents: write 仅 publish job） |
| `Docs/standalone-ipa.md`（新） | 双变体、签名要求、LocalDevVPN 配置、配对步骤、免电脑边界（中英双语） |
| `README.md` | Build 章节加 standalone 分支说明链接 |
| `ADAPTATION-REPORT.md`（新） | 本报告 |

未改动：核心控制/语音/配对逻辑、DeviceHub 依赖与补丁、许可证与
作者信息、main 分支历史。

## 六、Actions 工作流设计

- 触发：`workflow_dispatch`（可选 `publish_release` + `release_tag`，
  默认 `v0.30.0-standalone.1`）；推送到 `iphone-standalone-ipa`
  分支且路径命中源码/脚本/配置时自动编译。
- build job：`runs-on: xcode-27`（与原仓库 validate.yml 的
  ios-build 同一镜像；App 目标 iOS 27，旧 Xcode 编不了），
  brew 装 xcodegen/ripgrep，rustup 按需安装，跑
  `Scripts/build-standalone-ipa.sh`（bootstrap 锁定依赖 →
  Rust FFI → xcodegen → Release 未签名编译 → 双变体打包 → 校验 →
  Swift 测试），上传 artifact `skydive-standalone-unsigned`
  （两个 IPA + SHA256SUMS + build-info.json）。
- publish job：仅手动勾选时运行，`permissions: contents: write`，
  下载 artifact 后 `gh release create` 直接发布（非 Draft），
  附双 IPA 与校验文件，Release 说明写明未签名与变体区别。
- 无任何签名密钥/证书参与；产物为未签名 IPA，不宣称可直接安装。

## 七、已知限制与真机待验证

已实现（代码层）：外置隧道路线与自动切换、双变体打包、云端编译
与发布工作流、诚实报错文案。
已编译但未真机验证：全部（本地无 Xcode，未本地编译；Swift 改动
已回读并做损坏模式 grep 与括号平衡检查，打包/校验脚本已用合成
.app 实测，workflow YAML 已做语法校验）。
真机待验证（需 Hu 安装后确认）：
1. 全能签导入并签名外置变体是否成功（单 bundle 结构预期可导入，
   未实测）。
2. LocalDevVPN 配置（Device IP 10.7.0.1/32、Tunnel IP
   10.7.1.1/32）下 Skydive 发现/配对/截图/点击是否打通。
3. Hu 的 iPhone 开发者服务是否已准备（DDI 现状未核实）；未准备时
   的一次性准备路径。
4. ChatGPT 账号是否有 Skydive 访问权限、实时语音会话是否可用
   （协议为非官方，服务端变更可致失效，README 已注明）。
5. 免费签名续签后配对记录是否保留（保持 Bundle ID 不变预期保留）。
6. iPhone 13 性能（帧处理/WebRTC）与后台音频维持时长。
受 iOS 系统限制：packet-tunnel entitlement 需付费团队；开发者
镜像准备需外部工具一次；后台执行窗口由系统授予、可被终止；
typeText 仅 ASCII 且需英文键盘布局。
暂时无法实现：自备 API Key / OpenAI 兼容接口替代实时语音
（协议专有）；App 内自备开发者镜像挂载（无公开 API 路径，
未做绕过尝试）。

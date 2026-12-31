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

## 八、build 78：中文版 + 多厂商模型 API + 免 GPT 语音模式（2026-12-26）

范围（只动 `iphone-standalone-ipa` 分支，main 与核心控制/配对/隧道/
实时语音协议未动）：

- 中文版：主界面、设置、配对引导、其他控制面板、回复收件箱、
  麦克风测试、实时会话状态/错误提示、Live Activity 标题、权限用途
  说明、快捷指令标题与 zh-Hans 短语全部简体中文；本地指令支持中文
  （向下滚动/点击 X/输入 X，英文指令保留）。未翻译：未接入主界面的
  开发者诊断面板（AgentRunnerPanel/SequencePanel/TargetPicker）、
  代码注释、日志与协议字符串、给模型的系统提示词。
- 多厂商模型 API（文字模式）：原「OpenAI Vision」固定接口扩展为
  OpenAI 兼容 chat/completions 可配置接口。预设 DeepSeek
  （https://api.deepseek.com，deepseek-chat）、OpenAI
  （https://api.openai.com/v1，gpt-4.1-mini）、自定义
  （自填 Base URL/模型名）。设置入口在「设置 → 模型 API（文字模式）」
  与其他控制面板内；含厂商选择、Base URL、模型、Key 输入、连接
  测试。API Key 只存钥匙串（service = `<bundleID>.modelapi`，
  按厂商分 account），不进仓库。3 步上限、动作校验与安全提示词
  与原测试模式一致，未放宽。
- DeepSeek 限制如实标注：deepseek-chat 不支持看图，每步只发送
  本机 OCR（zh-Hans + en-US）识别出的屏幕文字清单与坐标，不发送
  截图；支持看图的模型（OpenAI 预设/自定义开启「模型支持看图」）
  才发送截图。实时语音仍是 ChatGPT 账号专有协议，DeepSeek 等
  厂商无兼容接口，未做任何绕过登录/地区限制的处理。
- 免 GPT 语音模式：iOS 原生 SFSpeechRecognizer（zh-CN，设备支持
  时 requiresOnDeviceRecognition）+ AVAudioEngine 采集，点按开始/
  停止；识别文本填入指令，文字模式下经原有确认弹窗后送入同一
  Agent 循环。AVSpeechSynthesizer 中文播报 Agent 状态/结果，
  界面可开关。Info.plist 新增
  NSSpeechRecognitionUsageDescription（简体中文），麦克风用途
  说明同步中文化并注明语音输入用途；权限拒绝时界面提示并可退回
  打字。界面如实标注「语音转文字 + 模型执行」，不是 ChatGPT
  实时语音；ChatGPT 路径原样保留。
- 版本 0.30.0 不变，build 77 → 78（三处 Info.plist 同步）。

真机待验证（新增）：中文界面完整性、DeepSeek 文字模式 OCR 坐标
点击准确率、自定义厂商接口兼容性、语音识别权限弹窗与设备端
识别可用性、播报开关、语音识别与实时会话音频互不干扰。

补记（同为 build 78）：可配置语音识别 API。识别方式可选 iOS 原生
（默认，原路径不变）/ 云端识别 API，设置入口「语音识别 API」
（设置页与控制面板内）。云端预设：豆包（火山引擎，原生
WebSocket 二进制协议，wss://openspeech.bytedance.com/api/v3/sauc/
bigmodel_async，鉴权头 X-Api-Key/X-Api-Resource-Id，资源 ID 默认
volc.seedasr.sauc.duration 模型 2.0 小时版可改；PCM 16kHz/16bit/
单声道边录边发、约 200ms 一包、负包结束，临时文本实时显示）；
Groq（whisper-large-v3-turbo）、硅基流动 SiliconFlow
（FunAudioLLM/SenseVoiceSmall）、OpenAI（whisper-1）、自定义，
后四者为 OpenAI 兼容 /audio/transcriptions，录音为 wav
（16kHz 单声道 PCM，Whisper 与 SenseVoice 均接受）停止后上传，
language=zh。Key 只存钥匙串（service = `<bundleID>.speechapi`，
按厂商分 account），不进仓库。识别文本与原生模式走完全相同后续
路径（填入指令、确认弹窗、同一 Agent 循环与安全限制）；失败如实
报错，可退回打字/原生模式，不伪造识别结果。界面如实标注云端
识别需联网、自备 Key、按厂商计费，豆包标注火山引擎开通方式。
帧编解码为纯函数并已用脚本镜像验证帧头/长度/sequence/末包/
错误帧；无真实 Key，未做豆包在线验证。

补记（build 79）：主界面入口改为 API 模式默认。Hu 真机反馈主按钮
仍是「连接 ChatGPT」、他无法登录 GPT。现主按钮为「开始语音操控」
（已配置模型 API 时）直接进入 GlidePanel（默认模型 API 文字模式），
未配置时为「先填模型 API Key」引导到模型 API 设置；手机未连接时
先走原 PhoneSetup 配对。主界面副标题显示当前模式（如
「DeepSeek + 豆包（火山引擎）」）或首次引导文案，写明不用登录
ChatGPT。ChatGPT 登录降为次要小字入口「连接 ChatGPT（实时语音，
可选）」/「验证码登录」，已登录用户保留「ChatGPT 实时语音」入口，
原实时语音流程不动。只动入口/导航层（GlideHome、GlidePanel 默认
模式参数），配对/隧道/屏幕/点击滑动/ChatGPT 协议/Agent 循环/
安全限制/打包脚本未动。版本 0.30.0，build 78 → 79。

补记（build 80）：豆包实时语音模式。开始页三入口并存：API 模式
大按钮、「豆包实时语音」入口、ChatGPT 小字入口。实时协议为火山
引擎 Doubao-Seed-Realtime-1.0（wss://openspeech.bytedance.com/
api/v3/seedrealtime，建连头 X-Api-Key 复用语音识别 API 里豆包
同一把 Key；需另行开通「豆包实时音视频通话模型」，约 0.2 元/
分钟，设置与会话页均有说明）。JSON 文本事件：session.create
（model 1.3.0.0、中文系统提示、audio pcm 输入 16kHz/输出
24kHz 常量集中标注、tools 标准 JSON Schema）、上行
input_audio_buffer.append 约 20ms 一包 Base64 PCM、下行
response.output_audio.delta 流式播放、response.canceled 立即
停播清队列、字幕事件仅展示、错误事件如实报错；静音/恢复发
input_audio_mute.commit / input_audio_unmute.commit，结束先
session.close 等回复再断开。工具与现有动作集等价（observe_screen/
tap/swipe/type_text/wait，未加 launch_app 等新权限），下行
response.function_call_arguments.done 聚合（response.done 时
一并执行，3 秒兜底）后以 conversation.item.create（role=tool、
原 call_id、input_text 结果）回传并 response.create；执行复用
PhoneInputDelivery + DeviceSession.command，坐标/输入校验与
GlideAgent 一致，要求手机已连接、竖屏且 Skydive 在后台，开始前
经用户确认，系统提示禁止发送/付款/删除/敏感操作。画面策略：
observe_screen 触发或动作执行后发一帧 input_image_buffer.append
（JPEG 质量约 75、逐级缩小保证 ≤100KB、至多每秒 1 帧），拿不到
截图时工具结果如实说明，不伪造。未填豆包 Key 时引导去语音识别
API 设置。只新增 DoubaoRealtime.swift 并改 GlideHome 入口、
SpeechProvider 说明文案；main、配对、隧道、屏幕获取、点击滑动
执行层、ChatGPT 协议、已有 API/识别模式、打包脚本未动。
版本 0.30.0，build 79 → 80。无真实 Key，未在线验证协议细节
（事件字段、采样率、工具回传格式以官方文档要点为准）。

补记（build 81）：修复「embedded 版配对后覆盖装回 external 版
连接测试失败」。诊断（源码级）：同 Bundle ID 覆盖安装保留
Keychain 配对与 UserDefaults；external 版 usesExternalTunnel
因无 GlideTunnel.appex 恒为 true，prepare() 也强制
routeMode/vpnPeer 为标准值，故路线默认值本身不残留；但
embedded 版写入系统的 NETunnelProviderManager VPN 配置不随
覆盖安装消失，旧内置隧道可能仍占用 10.7.0.1 路由，与
LocalDevVPN 冲突（未真机证实，为最可能原因）；同时失败时
routeSnapshot 从未刷新、explain() 只给笼统文案，用户无从
自救。修复：external 版 prepare() 前自动规范化——写回
tunnelMode=external、probe.routeMode/vpnPeer 标准值，停止并
移除本 App 旧内置 VPN 配置（配对记录不动）；连接失败前刷新
路由诊断，按分类给中文原因与下一步（LocalDevVPN 未连接/
地址填反、配对失效、本地网络权限、DDI 未准备，沿用
lastFailure 分类）；失败页与菜单新增「清除配对重新配对」
（确认弹窗，只删本机配对 Keychain 与已保存手机记录）；
手机设置页补齐 external 完整步骤并明确「内置 VPN 版需
付费开发者账号，免费签名请用 external 版 + LocalDevVPN」。
main、配对协议、隧道执行层、屏幕获取、点击滑动、ChatGPT
协议、API/豆包实时模式、打包脚本未动。版本 0.30.0，
build 80 → 81。未真机验证：旧 VPN 配置移除是否需系统
确认、签名身份变化时 Keychain 配对项能否删除、路由分类
在真机上的命中情况。

补记（build 82）：豆包实时语音连接中断诊断与协议字段修正。
Hu 真机 build 81 点开始后立即「已结束：连接中断」，真实原因被
receiveLoop 通用文案吞掉。按官方 PDF（Doubao-Seed-Realtime-1.0）
逐项核对：请求路径与仅 X-Api-Key 请求头、model 1.3.0.0 原本
正确；不符之处修正——audio format 应为对象 {type, rate}
（原发字符串 + sample_rate），输入 pcm/16000、输出须
pcm_s16le/24000（pcm 为 32bit）；audio.output.voice 为必选
（原缺失，补官方示例音色 zh_female_vv_jupiter_bigtts）；
tool_choice 官方未记载已删除；补 video {frame_format: JPEG,
frame_rate: 2} 声明与图片帧一致；工具下行
response.function_call_arguments.done 为 items 数组（原按顶层
call_id/name 解析），回传 conversation.item.create 亦为 items
数组聚合一次性回传（原发单数 item），删除官方未记载的
response.create；助手字幕事件 response.output_text.delta
原未命中已补；上行事件补可选 event_id。诊断可见：URLSession
delegate 捕获握手 HTTP 状态（401=Key 无效/未开通、403=无
权限/未开通、404=地址问题、429=限流）与连接错误域/码，服务端
error 事件显示错误码+原文，区分 session.created 前被拒绝与
建立后中断，界面保留最近错误详情可选中截图；开始前文案引导
开通「豆包实时音视频通话模型」并确认分钟额度。只改
DoubaoRealtime.swift 与三处 Info.plist；其他模式与核心未动。
版本 0.30.0，build 81 → 82。未真机验证：修正后能否建连
（取决于 Hu 账号模型开通/额度）、握手状态捕获、工具回传后
模型是否继续、音色可用性。

补记（build 83）：全面复审 + 去文字模式 + 多厂商实时语音 + UI 融合。
Hu 要求：复审全部自改代码修漏洞；新增 UI 与原 SwiftUI 融合；
去掉文字模式，只留实时语音与 GPT 账号登录；实时语音兼容多厂商。

审计修复（高/中优先项）：实时工具单轮上限 4、会话总动作上限 30、
总时长上限 30 分钟、call_id 去重（原无上限可无限点击/计费）；
工具执行校验画面帧龄 ≤1.5s 且无其他 agentRun 并发（原绕过）；
swipe 起止点同 tap 范围（原可滑到系统手势区）；自定义地址只许
https/wss（原明文 http/ws 可泄漏 Key/截图/录音）；开始同步置
connecting 防双击重入；连接 15s 超时、session.closed 一律结束；
字幕/播放队列/单包大小上限；JPEG 超 100KB 不发送；静音清残留
音频；工具回传失败上抛；过期文案「实时语音仍需登录 ChatGPT」
已改。未修（记录在案）：ProbeModel stop/agentRun 状态残留、
DoubaoSpeech continuation 终局、VoiceInput 旧回调、配置按厂商
分存、打包脚本符号链接校验——相关入口已随文字模式移除不可达，
或属原版代码未动。

去文字模式：开始页主按钮改为「开始实时语音」，设置只留
「实时语音 API」一行（带当前厂商尾随值）；GlidePanel 只留本地
一步指令（手机设置内部工具），语音输入/模型 API/语音识别入口
移除；ModelProvider/SpeechProvider/VoiceInput/DoubaoSpeech 代码
保留但 UI 不可达（豆包旧 Key 自动迁移沿用）。

多厂商实时语音（设置选厂商填 Key 直接用，Key 只存钥匙串；
统一会话界面与工具集/安全限制/确认弹窗）：
- 豆包 SeedRealtime：保留 build 82 官方 PDF 核对修正。
- OpenAI Realtime（GA）：wss api.openai.com/v1/realtime，
  Bearer，session.update 嵌套 audio，24kHz，
  response.output_audio.delta，function_call_output + response.create。
- 通义千问 Qwen-Omni-Realtime：DashScope wss（可填业务空间
  专属地址），Bearer，beta 式扁平 session.update，tools 嵌套
  function，输入 16kHz/输出 24kHz，response.audio.delta。
- Google Gemini Live：BidiGenerateContent，?key= 鉴权，
  setup 首条，realtimeInput 16kHz，serverContent 24kHz，
  toolCall/toolResponse，interrupted 停播。
- 自定义：填 wss 地址 + Key，按 OpenAI Realtime 兼容协议。
协议 2026-12-31 按各厂商官方文档核对；无各厂商 Key，
全部未在线/真机验证（模型名、音色、图片帧格式、打断时序、
工具回传后模型是否继续均待实测）。

UI 融合：抽 SkydiveTheme（ink/blue/浅蓝渐变）与主/次胶囊
样式（按原版主按钮/暂停键规格）；实时会话页套首页骨架
（渐变背景、玻璃球、30pt 大标题、字幕白胶囊、按钮沉底、
确认改 alert、说明收成小字）；开始页只留主胶囊 + ChatGPT
文字链；GlidePanel 卡片色 indigo 改 blue。版本 0.30.0，
build 82 → 83，Bundle ID 不变。

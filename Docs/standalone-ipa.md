# Standalone IPA：免电脑适配说明 / Standalone IPA guide

本页说明 `iphone-standalone-ipa` 分支的两个未签名 IPA 变体、签名要求和
免电脑边界。原项目架构、功能和许可证均未改动；适配只增加了外置隧道
（LocalDevVPN）路线、打包变体和云端编译工作流。

This page covers the two unsigned IPA variants built from the
`iphone-standalone-ipa` branch, their signing requirements, and exactly
which steps still need a computer. The original architecture, features and
license are unchanged.

## 两个变体 / Two variants

| | `Skydive-external-unsigned.ipa` | `Skydive-embedded-unsigned.ipa` |
|---|---|---|
| 适用签名 | 免费 Apple ID / 个人团队（如全能签） | 付费 Apple Developer Program 团队 |
| 内置 VPN 扩展 | 无（已剥离 `GlideTunnel.appex`） | 有（`GlideTunnel.appex`） |
| 隧道路线 | 外置 LocalDevVPN App | App 内置 packet tunnel |
| Live Activity 扩展 | 无（已剥离） | 有 |
| Bundle ID | `com.888hcf.skydive` | `com.888hcf.skydive` |
| 最低系统 | iOS 27.0 | iOS 27.0 |

两个 IPA 都是**未签名**的，不能直接安装，必须先用自己的 Apple ID 签名。
用 SHA256SUMS 核对下载完整性。

Both IPAs are unsigned and must be signed with your own Apple ID/team before
installing. Verify downloads against `SHA256SUMS`.

### 为什么免费签名用不了内置隧道 / Why free signing cannot use the embedded tunnel

内置隧道是 Network Extension packet-tunnel provider，需要
`com.apple.developer.networking.networkextension` entitlement 中的
`packet-tunnel-provider` 值。该 capability 只对付费 Apple Developer
Program 团队开放，免费个人团队的 provisioning profile 不包含它：
签名工具要么拒绝签名，要么剥离 entitlement，扩展即使装上也无法启动。
这不是本项目能绕开的限制，也不应伪造。

外置变体把隧道外置给 App Store 上的免费 LocalDevVPN（它由其开发者用
付费团队签名），Skydive 本体不再需要任何特殊 entitlement，免费签名即可
安装。App 运行时检测不到 `GlideTunnel.appex` 会自动切换到外置路线；
内置变体也可以在设置里手动选择 LocalDevVPN 路线。

The packet-tunnel-provider entitlement requires a paid Developer Program
team; a free personal team cannot obtain it, so the embedded provider can
never start under free signing. The external variant delegates the tunnel to
the free LocalDevVPN app (signed by its own developer) and needs no special
entitlement itself.

## 外置路线设置 / External-route setup

1. 从 App Store 安装 LocalDevVPN。
2. 在 LocalDevVPN 设置中配置：Device IP `10.7.0.1/32`，
   Tunnel IP `10.7.1.1/32`（本项目实测配置，见
   [setup.md](setup.md)），然后点 Connect 并保持连接。
3. 打开 Skydive → Settings → Phone control，按提示允许本地网络权限。
4. 首次配对：在 Skydive 里点 Start pairing，记下六位码，到
   iPhone「设置 → 隐私与安全性 → 开发者模式」选择 Skydive 并输入
   六位码。配对全程在 iPhone 上完成，不需要电脑；配对记录保存在
   Skydive 的 Keychain 中，后续会话自动复用。
5. 登录 ChatGPT 账号（设备码或浏览器授权），点 Start session，
   允许麦克风后即可语音操控。

注意：LocalDevVPN 连接期间会占用系统的 VPN 槽位，其他 VPN 会被断开；
Skydive 的普通网络流量不经过该隧道（只路由到 10.7.0.1 的开发者服务
流量）。

## 仍然需要电脑的一步：开发者服务准备 / The one computer step

配对本身免电脑，但 iPhone 上的**开发者服务（personalized developer
image / DDI）必须已准备好**，Skydive 无法自己完成这一步：

- 如果这台 iPhone 以前被 Xcode 27 准备过、或已通过其他工具挂载过
  匹配的开发者镜像（iOS 27 重启后仍保留），可直接使用，全程免电脑。
- 如果没有，需要一次性准备：用 Mac 上的 Xcode 连接一次，或用
  pymobiledevice3 等桌面工具安装匹配的 personalized Cryptex1 镜像。
- 手机端挂载工具（如 StikDebug 的 on-device pairing/DDI mount）原理上
  可以免电脑完成这一步，但**尚未与 Skydive 做过真机验证**，不要当作
  已保证可用的路线。
- 系统大版本更新后可能需要重新准备。

未准备时 App 会明确报错（developer image unavailable），不会伪造
连接成功。

Pairing is computer-free, but the phone's personalized developer image must
already be prepared (Xcode once, a desktop tool, or a previously mounted
image that iOS 27 retains across restarts). Skydive cannot prepare it
itself and reports the error honestly.

## 账号与 API / Account and API

- 实时语音会话走 ChatGPT 账号登录（OAuth 设备码/浏览器授权），连接
  `chatgpt.com/realtime/sd` 的 Skydive 协议；账号需有 Skydive 访问
  权限。会话保存在 iPhone Keychain，不写入源码或仓库。
- 不支持用自备 OpenAI API Key 替代实时语音：该协议是 ChatGPT 账号
  专有能力，不是公开 Realtime API。
- App 内另有受限的「OpenAI Vision」测试模式（Other controls）：手动
  输入 API Key（不持久化）、固定模型 `gpt-4.1-mini`、最多 3 步动作，
  走 `api.openai.com/v1/responses`。它不支持自定义 Base URL/模型，
  也不是语音会话的替代品。本地模式（滚动/OCR 标签点击/输入）不联网。

## 设备说明 / Device notes

- 目标设备 iPhone 13（iPhone14,5）/ iOS 27.0.1：arm64、部署目标
  iOS 27.0，满足要求。iPhone 13 没有灵动岛，Live Activity 只显示在
  锁屏；外置变体没有 Live Activity 扩展，状态在 App 内查看。
- 免费签名通常 7 天过期，需要定期用签名工具续签；续签时保持
  Bundle ID 不变可保留配对记录。若签名工具改写了 Bundle ID，
  后台任务通配符会不匹配（仅影响 Extended run），可用
  `Scripts/configure-background-identifier.py` 预先修正未签名包。
- 后台运行依赖音频后台模式与系统授予的执行窗口；系统仍可随时终止
  App，这不是无限后台。

## 云端编译 / Cloud build

`.github/workflows/iphone-standalone-ipa.yml` 在 GitHub 的 Xcode 27
runner 上编译 Release 未签名产物，手动触发（workflow_dispatch）或
推送到 `iphone-standalone-ipa` 分支时自动运行；勾选
`publish_release` 时把两个 IPA、SHA256SUMS、build-info.json 发布到
GitHub Releases。本地等价命令：`bash Scripts/build-standalone-ipa.sh`
（需要 macOS + Xcode 27）。

# VOXORA

> 云 SIM 电话客户端的 iOS 编译源。手机本身不插卡，通话与短信由插着真实 SIM 卡的网关执行。

`2.0.11 (build 200168)` · iOS 18.0+ · Swift 6 · iPhone

---

## 目录

- [1. 项目定位](#1-项目定位)
- [2. 环境要求](#2-环境要求)
- [3. 快速开始](#3-快速开始)
- [4. 目录结构](#4-目录结构)
- [5. 架构](#5-架构)
- [6. 核心概念](#6-核心概念)
- [7. 关键机制](#7-关键机制)
- [8. 功能清单](#8-功能清单)
- [9. 构建、签名与发布](#9-构建签名与发布)
- [10. 测试](#10-测试)
- [11. 常见问题](#11-常见问题)
- [12. 许可与致谢](#12-许可与致谢)

---

## 1. 项目定位

这不是一个普通 VoIP App。它把「SIM 卡」和「手机」拆开了：

- **客户端（本仓库）** 只负责界面、系统集成和音频采集播放，本地没有蜂窝能力。
- **云端** 负责账号、设备授权、命令下发、事件同步和媒体中继。
- **网关**（U30 Air Linux 盒子或安卓机）持有真实 SIM 卡，负责真正拨号、收发短信、接续运营商媒体。

所以一次拨号的完整链路是：App 发命令 → 云端转给网关 → 网关用指定 SIM 卡拨出 → 运营商接通 → 音频以加密帧在 App 与网关之间双向流动。

```mermaid
flowchart LR
  A["iPhone 客户端<br/>SwiftUI · CallKit · PushKit"]
  B["云端 API<br/>HTTPS /v2"]
  C["媒体中继<br/>WSS /v2/media"]
  D["网关<br/>U30 Air · Android"]
  E["物理 SIM<br/>运营商"]

  A -- 命令 / 事件 --> B
  A -- 加密 PCM 帧 --> C
  B --> D
  C --> D
  D --> E
```

---

## 2. 环境要求

| 项 | 版本 / 说明 |
| --- | --- |
| macOS | 必需（无法在 Windows / Linux 构建 iOS 应用） |
| Xcode | 27.0（对应 iOS 27 SDK） |
| Swift | 6.0（语言模式已在 `project.yml` 锁定） |
| XcodeGen | 用于从 `project.yml` 生成 `.xcodeproj`（不进版本库） |
| librsvg | 提供 `rsvg-convert`，把品牌 SVG 转成 App 图标 PNG |
| 部署目标 | iOS 18.0 |

```bash
brew install xcodegen librsvg
```

---

## 3. 快速开始

```bash
git clone https://github.com/2017754545/Voxora-iOS.git
cd Voxora-iOS

# 1) 生成 App 图标（图标 PNG 被 .gitignore 排除，必须自己生成一次）
rsvg-convert -w 1024 -h 1024 v2/ios/Brand/AppIcon.svg \
  -o v2/ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png

# 2) 生成 Xcode 工程
cd v2/ios && xcodegen generate

# 3) 打开
open *.xcodeproj
```

打开后需要先做一件事：把 `project.yml` 里的 `DEVELOPMENT_TEAM` 换成你自己的 Team ID，否则签名会失败。工程名、Scheme、Bundle ID 也都在 `project.yml` 里统一配置。

**只用命令行验证编译（不签名）**：

```bash
cd v2/ios && xcodegen generate

# 工程与 scheme 同名，用通配符取，避免手写
xcodebuild -project *.xcodeproj -scheme "$(basename *.xcodeproj .xcodeproj)" \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath ../build/ios-device CODE_SIGNING_ALLOWED=NO build
```

产物落在 `build/ios-device/Build/Products/Release-iphoneos/` 下的 `.app`。它**没有签名，装不上真机**，仅用于验证编译。

**跑领域与媒体包的单元测试（不需要模拟器，秒级）**：

```bash
swift test --package-path v2/ios
```

---

## 4. 目录结构

```
.
├── README.md                     本文件
├── ATTRIBUTIONS.md               UI 设计流程的第三方署名
├── SOURCE.json                   源码清单：revision + 逐文件 SHA-256
├── codemagic.yaml                三段 CI 工作流
├── .github/workflows/
│   └── ios-audit.yml             审计工作流
├── ci/                           构建与测试编排脚本
│   ├── test-ios.sh               主测试入口（模拟器准备 + 原生测试 + 截图矩阵）
│   ├── ensure-simulator.py       固定 iPhone 16 Pro Max / iOS 27+ 模拟器
│   ├── merge-ios-test-summaries.py
│   ├── sample-native-hangs.py    卡死采样
│   ├── inspect-native-result.py  解析保留的 xcresult
│   ├── decrypt-ios-verification.swift
│   └── verify-ios-audit-baseline.py
└── v2/ios/
    ├── Package.swift             两个 SPM 包：领域模型 + 媒体加密
    ├── project.yml               XcodeGen 工程定义（工程名 / Bundle ID / Team）
    ├── README.md                 实现细节与版本演进记录（比根 README 详细）
    ├── IOS27_UI_RESEARCH.md      iOS 27 系统电话风格调研
    ├── App/                      主 App target
    │   ├── CloudStore.swift      全局状态（最大的单文件）
    │   ├── Network/              HTTPS 客户端与传输模型
    │   ├── Platform/             CallKit / PushKit / 音频 / 媒体 / 录音 / 留言
    │   ├── UI/                   SwiftUI 视图
    │   ├── Resources/            离线号码归属地库
    │   └── Assets.xcassets/
    ├── Sources/                  SPM 源码：领域模型 + 媒体帧加密
    ├── Tests/                    SPM 包测试
    ├── AppTests/                 App 单元测试
    ├── UITests/                  UI 测试（主题截图矩阵）
    ├── Config/                   Info.plist / entitlements
    ├── Brand/                    AppIcon.svg
    └── tools/                    verify-signed-package.py 等
```

---

## 5. 架构

### 5.1 分层

| 层 | 位置 | 职责 | 依赖 |
| --- | --- | --- | --- |
| 领域层 | `Sources/` 领域包 | 账号、通话、事件、线路模型与路由规则 | 无（纯 Swift） |
| 媒体层 | `Sources/` 媒体包 | PCM 帧格式、密钥派生、加解密、防重放 | CryptoKit |
| 网络层 | `App/Network` | HTTPS 客户端、DTO、错误码映射、重定向白名单 | 领域层 |
| 平台层 | `App/Platform` | CallKit、PushKit、音频会话、媒体传输、录音、留言、更新 | 网络层 + 媒体层 |
| 状态层 | `App/CloudStore.swift` | 单一可观察状态源，串起登录、事件同步、通话生命周期 | 全部下层 |
| 视图层 | `App/UI` | SwiftUI 五标签界面与主题 | 状态层 |

设计意图很明确：**领域和加密独立成 SPM 包，App 只做胶水**。这样 `swift test` 可以在没有模拟器、没有 UI 的情况下验证核心逻辑，CI 才跑得动。

### 5.2 两条通道

| | 控制面 | 媒体面 |
| --- | --- | --- |
| 协议 | HTTPS | WSS |
| 端点 | `https://<服务端域名>/v2/` | `wss://<服务端域名>/v2/media/socket` |
| 承载 | 命令下发、状态查询、事件同步、短信、账号 | 双向加密 PCM 帧 |
| 可靠性 | 命令幂等 + 轮询确认 | 序号单调 + 租约到期 + 重连不重置序号 |

域名在 `CloudAPI.baseURL` 与 `CloudMediaTransport` 两处配置，改服务端时两处要一起改。

### 5.3 并发模型

- 视图与状态：`@MainActor`，`CloudStore` 是唯一写入口。
- 网络与媒体：`actor`（`CloudAPI`、`CloudMediaTransport`），天然串行化。
- 回调跨界：一律 `@MainActor @Sendable` 闭包，避免在 actor 上直接碰 UI。

---

## 6. 核心概念

读懂代码前先统一术语，这些词在代码里反复出现：

| 术语 | 代码字段 | 含义 |
| --- | --- | --- |
| 账号 | `accountId` | 计费与数据归属的顶层实体 |
| 成员 | `principalId` | 账号下的操作者，有角色与权限 |
| 设备 | `deviceId` | 一台登录中的 iPhone，授权可撤销、可续期 |
| 网关 | `gatewayId` | 持有 SIM 卡的执行端，`kind` 为 `u30air` / `android` |
| 线路 | `lineId` / `actualLineId` | 网关上的某个 SIM 卡槽；拨号必须明确到具体线路 |
| 代次 | `generation` | 同一 `callId` 的第几次生命周期，防止旧命令串到新通话 |
| 媒体租约 | `sessionId` + `expiresAt` | 一次媒体会话的授权凭证，约 3590 秒后强制失效 |
| 命令 | `commandId` / `operationId` | 幂等单元；两者相同即「同一操作重试」 |
| 事件游标 | `nextAfter` | 事件流的增量拉取位置 |

一个通话的唯一标识是四元组拼接：`gatewayId/callId/generation/actualLineId`。**不按号码或时间猜**，这是这套代码里最值得学的一条纪律。

---

## 7. 关键机制

### 7.1 命令幂等与确认

所有对网关的动作都是「发一条命令，再确认它被执行」：

```swift
struct CommandRequest {
    let commandId: String      // 幂等键
    let operationId: String    // 与 commandId 相同 → 重试不产生新副作用
    let gatewayId: String
    let kind: String           // start_media / stop_media / answer / hangup / dtmf / dial ...
    var requestedLineId: String?
    var call: CommandCall?     // callId + generation + actualLineId
    var payload: [String: String]
}
```

发出后**不信任 HTTP 200**，继续轮询 `commands/{commandId}`，最多 20 次、每次间隔 250 ms：

- `leased` / `completed` → 成立
- `failed` / `expired` / `cancelled` → 立即失败，不重试（终态不会自己变好）
- 超时 → 视为**结果未知**，用同一个 `operationId` 重试，而不是新建操作

代码注释原话：`A lease is usable only after the gateway has claimed the start command.` 云电话最常见的翻车就是「以为拨出去了，其实网关没接」，这套确认流程就是为了堵住它。

### 7.2 媒体帧与加密

`MediaFrameCipher` 是自研的帧格式，跨 iOS / Android / 网关三端一致：

```
┌──────────── 16 B 头 ────────────┬──── 320 B PCM ────┬── 16 B tag ──┐
│ "ASM2" │ dir │ seq(4) │ ts(4) │ ver │ len │  160×16bit   │  GCM tag  │
└─────────────────────────────────┴───────────────────┴───────────────┘
                                                          总长 352 B
```

- **帧长固定**：`pcmBytes = 320`（160 个 16-bit 采样，20 ms），`frameBytes = 352`。定长意味着解析不需要长度前缀，也不会有粘包问题。
- **密钥派生**：`rootKey`（32 B 随机）经 HKDF-SHA256 派生上下行两把独立密钥，`salt = SHA256(binding JSON)`，`info` 为上下行两个固定标签（`/uplink`、`/downlink`）。
- **绑定上下文**：`binding` 把 `accountId / deviceId / gatewayId / callId / generation / actualLineId / sessionId / expiresAt` 全部纳入 salt。错卡、错会话、错代次的帧**在数学上就解不开**，不需要额外校验分支。
- **防重放**：序号严格单调递增，收到 `sequence <= previous` 直接抛 `replay`；发送端序号回退抛 `nonceReuse`（AES-GCM 下 nonce 复用是致命的）。**伪造帧不推进接收窗口**，避免攻击者用垃圾帧把合法帧挤掉。
- **生命周期**：租约与密钥同生共死。`close()` 主动清零 context 与密钥；新租约必须换新根密钥。

### 7.3 CallKit 身份映射

VoIP push 可能被重复投递，但系统通话卡片不能重复。解决办法是把事件 ID 直接哈希成 CallKit UUID：

```swift
static func callUUID(_ eventId: String) -> UUID {
    UUID(uuid: Array(SHA256.hash(data: Data(eventId.utf8)).prefix(16)))
}
```

同一条 push 无论重投多少次，都落到同一个 `UUID`，`reportNewIncomingCall` 天然幂等。

配套的还有两处防御：

- **用户抢先接听**：事件还没拉回来、`calls[id]` 还没绑定时用户就点了接听，`control()` 会等最多 30 × 100 ms 再判定失败，而不是直接报错。
- **静音早到**：`CallMuteRegistry` 记录「通话尚未绑定时的静音意图」，绑定后再补一次 `onMute`，避免开机静音状态丢失。

### 7.4 事件同步

- 按游标分页拉取（`nextAfter`），本地匹配到云端记录后才确认。
- 拨号只对**本次命令**做最多 30 秒的结果核对，**不轮询对端网关**，避免把「网关慢」误判成「拨号失败」。
- 最近回拨使用历史线路，不借用另一张卡。
- 推送到达时先同步事件再展示，保证点开通知看到的是最新状态。

### 7.5 音频链路

`App/Platform` 下的 C 环形缓冲（`CallHardwareIO.c` + `CallPCMRing.h`）配合 `CloudAudioController` 完成：

- 采集 → 分帧 → 加密 → WSS 上行
- WSS 下行 → 解密 → 环形缓冲 → 播放
- 听筒 / 扬声器切换、静音、以及「早期下行」到「活动双向」的租约状态切换
- 双声道本机录音、媒体质量指标

用 C 写环形缓冲而不是纯 Swift，是为了让音频回调里没有 ARC 和 actor 跳转，避免爆音与卡顿。

---

## 8. 功能清单

| 模块 | 内容 | 状态 |
| --- | --- | --- |
| 登录与账号 | 密码 + TOTP、MFA、成员与权限、密码修改、会话管理、保持登录开关 | 已实现 |
| 设备授权 | 串行续期、钥匙串中断标记、跨任务凭据隔离、上限提示 | 已实现 |
| 通话 | CallKit 拨号 / 接听 / 拒接 / 挂断 / DTMF、双卡选线、原线路回拨 | 已实现，真机声音待验收 |
| 来电 | PushKit 精确身份关联、APNs 令牌注册与重试 | 已实现 |
| 媒体 | PCM 采放、加密 WSS、静音、听筒/扬声器、租约切换 | 已实现，两端可听性待真机验收 |
| 短信 | 会话列表、发送确认、事件同步 | 已实现 |
| 语音留言 | 留言列表、转写 | 已实现 |
| 录音 | 本机双声道录音 | 已实现 |
| 同声传译 | 中英离线识别、翻译、中文输入转英语上行 | 已实现 |
| 联系人 | 系统联系人读写、头像、号码安全校验 | 已实现 |
| 号码归属地 | 离线库（`Resources/PhoneLocation.*`，由 `tools/build-phone-location.py` 生成） | 已实现 |
| 应用内更新 | 更新包验签（`UpdateTrustKey`） | 已实现 |
| 主题 | 浅色 / 深色 / 跟随系统 | 已实现 |
| 桌面小组件 / 灵动岛 | 曾在 200104 加入，200106 按要求移除，回归系统 CallKit | 已移除 |
| 真机验收 | 物理麦克风、听筒贴耳、双向可听、运营商媒体 | **未完成** |

界面是五个主导航：**通话、联系人、拨号键盘、消息、我的**。iOS 27 上用 prominent 角色把「我的」独立放到右侧，旧系统走兼容底栏。「我的」内部使用原生 `Form` / `Section`，含账号、设备、线路、录音、权限、外观、支持等二三级菜单。

---

## 9. 构建、签名与发布

### 9.1 本地签名

仓库不提供任何证书。做法是：CI 产出未签名产物 → 在本机安全目录用**自己的开发证书**签名 → 用 `tools/verify-signed-package.py` 校验。

```bash
python3 v2/ios/tools/verify-signed-package.py <ipa 路径> <期望的 sha256>
```

它会逐项检查：包名、版本、Team、签名证书、描述文件到期时间、设备覆盖、最小权限。**扩展签名验证会逐包检查**，不允许「移除扩展来冒充完整构建」。

### 9.2 Codemagic 三段工作流

| 工作流 | 作用 |
| --- | --- |
| `ios-v2-build` | 装工具 → `swift test` → 包策略测试 → `xcodegen` → 无签名 Release 编译 → 打 BUILD-ONLY IPA → 模拟器原生测试 + 截图矩阵 |
| `ios-verify-signed` | 从私有 Release 拉签名 IPA（校验 host 与 sha256），在 macOS 上跑 `codesign` / `security` 校验 |
| `ios-inspect-native-result` | 解析保留的 `xcresult`，导出诊断与测试详情 |

`ios-v2-build` 的关键脚本顺序：

```bash
swift test --package-path v2/ios --parallel
python3 v2/ios/tools/test-package-policy.py
cp v2/ios/Brand/AppIcon.png v2/ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
cd v2/ios && xcodegen generate
# 随后用生成的工程做 Release 无签名编译（完整参数见 codemagic.yaml）
```

### 9.3 模拟器

固定 **iPhone 16 Pro Max / iOS 27+**（由 `ci/ensure-simulator.py` 保证）。浅色、深色、跟随系统三种都要验证；`ci/test-ios.sh` 会跑出主题截图矩阵与 `manifest.json`。

---

## 10. 测试

三层，从快到慢：

| 层 | 位置 | 命令 | 特点 |
| --- | --- | --- | --- |
| 领域 / 媒体包 | `v2/ios/Tests/` | `swift test --package-path v2/ios` | 纯 Swift，不需要模拟器，可并行 |
| App 单元测试 | `v2/ios/AppTests/` | xcodebuild test | 覆盖 CallKit 呈现、静音边界、音频会话、推送注册、号码安全、通知路由、历史删除、录音失败等 |
| UI 测试 | `v2/ios/UITests/` | `bash ci/test-ios.sh` | 主题截图矩阵、启动权限、历史删除流程 |

另有几项非典型但很实用的检查：

- `tools/test-package-policy.py`：合成策略测试，防止扩展被悄悄移除。
- `ci/sample-native-hangs.py`：卡死时抓采样，便于事后定位。
- `ci/verify-ios-audit-baseline.py`：审计基线比对。

**重要**：单测通过 ≠ 功能可用。真实声音、真实网关、真实运营商链路只能真机验收。

---

## 11. 常见问题

**Q：`xcodegen generate` 之后 `.xcodeproj` 找不到？**
A：`.xcodeproj` 被 `.gitignore` 排除，必须自己生成；且要在 `v2/ios/` 目录下执行。

**Q：编译报缺 `AppIcon.png`？**
A：图标 PNG 也被忽略，先跑一次 `rsvg-convert`。

**Q：登录一直失败？**
A：先确认网络可达，再核对 `CloudAPI.baseURL` 是否与你实际部署的服务端一致。账号、密码、TOTP 三者任一不匹配都会返回 `invalid_credentials`。

**Q：能装到真机吗？**
A：需要你自己的开发证书 + 主 App 与每个内嵌扩展各自的描述文件，且测试设备必须在描述文件名单内。证书有效 ≠ 设备可用。

**Q：为什么模拟器里没有真实通话？**
A：模拟器没有蜂窝与真实音频路由。代码里有 `DiagnosticCallPlayback` 专门给模拟器造通话场景，仅用于 UI 验证。

**Q：为什么通话 ID 要带 `generation` 和 `actualLineId`？**
A：同一个 `callId` 可能因为重拨、换卡而进入新的生命周期。只靠号码或时间匹配会把旧命令打到新通话上。

---

## 12. 许可与致谢

- UI 设计流程参考 **unslop** by Damir Sokolovsky（[@heydamir](https://github.com/heydamir)），采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 许可。署名不构成对整个应用源码的新授权，详见 [ATTRIBUTIONS.md](ATTRIBUTIONS.md)。
- 品牌资产与原有视觉方向由项目方保留。

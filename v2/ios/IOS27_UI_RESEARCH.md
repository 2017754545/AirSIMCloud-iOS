# iOS 27 原生界面校准（200128）

> 历史设计记录，以下不是当前发布说明。当前要求以 AGENTS.md 最新约定为准：五个标签合为一栏、密码登录与浅色小图标入口、品牌图标位于卡片外、清透玻璃和正常字号；不提供大字模式，拨号及通话布局保持不变。本版加入扫码认证配对。任何当前视觉验收须使用本版源码重新生成的原生截图。

## 对照结论

此前截图来自 iOS 18.5 / Xcode 16.4，不能用来证明 iOS 27 的原生观感。平面底栏、强制栏背景、灰色拨号圆片、行距及缺少字母索引构成主要差异。目标改为 iPhone 16 Pro Max 的 iOS 27 运行时；音频与录音修复保留。

## 采用系统能力

| 页面 | 改动 |
| --- | --- |
| 底部导航 | 采用 Tab，iOS 27 上将“我的”设为 prominent，独立置于右侧。保留通话、联系人、拨号、消息与我的；不将“我的”伪装成 search 角色。 |
| 栏背景 | 移除强制的不透明 tab/navigation toolbar 背景，让系统控制材质、滚动边缘和压缩行为。 |
| 拨号 | 依据用户原生电话截图，将大屏按键校准为 88pt、数字 40pt、行距 20pt，使用系统交互玻璃材质并用 GlassEffectContainer 管理。线路用系统 Menu/Picker 显示选中状态与“每次询问”。 |
| 联系人 | 使用系统 List/Section，增加系统 sectionIndexLabel；详情提供 Voxora 呼叫和信息入口，不展示不可用的 FaceTime 等动作。 |
| 信息与我的 | 保留所有已实现的二三级功能，使用系统列表、表单、菜单、确认框和返回导航；内容层不铺玻璃效果。 |
| 通话 | 数字输入可见并保留，按钮采用系统材质，保持录音、同传、质量和音频路由功能。 |

prominent 的最低系统为 iOS 27；玻璃和字母索引从 iOS 26 起使用。旧系统保留兼容样式，正式视觉验收必须在 27+ 进行。保持浅色/深色/跟随系统，遵循系统的透明度和辅助功能设置。

## 构建与验收

Codemagic 使用 Xcode 27；当前验证镜像为 27.0，保留 27+ 运行时要求。若预创建列表没有 iPhone 16 Pro Max，按设备类型在 27+ 的可用运行时创建；不存在合格运行时则失败，不回退到 18.x 冒充新版截图。构建保留 simulator-identity.json、build-info.json、原生 xcresult 和系统截图。

## 官方资料

- Apple，Adopting Liquid Glass：https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
- Apple，SwiftUI updates（prominent 标签）：https://developer.apple.com/documentation/Updates/SwiftUI
- Apple，TabRole.prominent：https://developer.apple.com/documentation/SwiftUI/TabRole/prominent
- Apple，WWDC26 What’s new in SwiftUI：https://developer.apple.com/videos/play/wwdc2026/269/
- Apple，WWDC26 Modernize your UIKit app：https://developer.apple.com/videos/play/wwdc2026/278/
- Apple，Applying Liquid Glass to custom views：https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views
- Apple，sectionIndexLabel：https://developer.apple.com/documentation/swiftui/view/sectionindexlabel(_:)
- Apple，listSectionIndexVisibility：https://developer.apple.com/documentation/swiftui/view/listsectionindexvisibility(_:)
- Apple，HIG Materials：https://developer.apple.com/design/human-interface-guidelines/materials
- Apple，HIG Layout：https://developer.apple.com/design/human-interface-guidelines/layout
- Apple，iOS 27 release notes：https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes
- Apple，原生电话 Unified layout：https://support.apple.com/en-by/126076
- Codemagic，Xcode 27.2 环境与运行时：https://docs.codemagic.io/specs-macos/xcode-27-2/

以上为设计和实现依据；是否达到视觉目标仍需核对新运行时截图，不以编译成功代替视觉验收。

## 扩展至全部页面（200128）

独立查阅 Apple iOS 27 用户指南与官方图片，不仅以用户拨号截图作为参照。

| Voxora 界面 | 采用的系统页面模式 | 已实现的对应关系 |
| --- | --- | --- |
| 我的 | 设置主列表、Apple 账户入口 | 整行账号入口，圆形身份图标，原生分组、设置图标与说明层级；保留所有功能菜单 |
| 账号、安全、设备、会话 | Apple 账户及登录设备列表 | 居中身份头部，系统数据行，独立危险操作分组，真实权限与状态 |
| 外观 | 系统外观选择 | 浅色/深色预览和勾选，独立“自动”开关；手选外观时关闭自动 |
| 短信列表/会话 | 信息列表与 SMS 会话 | 联系人入口、真实线路菜单、紧凑绿/灰气泡、时间分组、圆角输入框；不伪造已读回执或附件能力 |
| 通讯录 | 联系人列表与详情 | 字母索引、无竞争的尾部控件，姓名/号码/呼叫/信息；保持 Voxora 路由 |
| 登录 | 系统账号登录表单 | 账号、密码、验证器字段，原生开关与底部确认按钮 |
| 同传/质量/录音 | 系统分组表单及媒体列表 | 原生 Section、Toggle、数据行、播放/分享/删除；实际录音与通话算法不被界面改动替换 |
| 权限/帮助/关于 | 系统设置二三级页面 | 说明放入页脚，使用真实授权状态与系统导航返回 |

额外资料：
- 设置（iOS 27）：https://support.apple.com/en-mide/guide/iphone/iph079e1fe9d/27/ios/27
- Apple 账户设备列表：https://support.apple.com/en-us/102649
- 信息与短信会话（iOS 27）：https://support.apple.com/en-gb/guide/iphone/iph82fb73ba3/27/ios/27
- 联系人卡片（iOS 27）：https://support.apple.com/guide/iphone/add-your-contact-info-iph18b749db1/27/ios/27
- Apple 列表规范：https://developer.apple.com/design/human-interface-guidelines/lists-and-tables

原生没有 Voxora“我的”的直接对应页，采用“设置 → Apple 账户”的交互模式组合，内容依然是 Voxora 自身的功能，不添加不存在的 Apple 服务。

## 原生通话控制区（200128）

另行核对 Apple 的通话及实时翻译截图：通话计时与姓名靠上，底部两排圆形控制，挂断位于控制区中央，键盘在当前页面切换。Voxora 保留扬声器、静音、键盘和挂断；通话质量替代本应用不支持的 FaceTime，同传和录音遵循原生“更多”入口。同传开启后在通话页显示双方原文与译文。辅助功能大字号时控制可滚动，挂断仍固定可达。

- 通话控制：https://support.apple.com/en-by/guide/iphone/iph3c9951d7/27/ios/27
- 通话翻译：https://support.apple.com/guide/iphone/see-translations-during-phone-calls-ly3pl0v38sek/27/ios/27
- 外观：https://support.apple.com/guide/iphone/adjust-iphone-display-and-text-settings-iphd6804774e/27/ios/27

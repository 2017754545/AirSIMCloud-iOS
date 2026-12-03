# iOS 27 原生界面校准（200125）

## 对照结论

此前截图来自 iOS 18.5 / Xcode 16.4，不能用来证明 iOS 27 的原生观感。平面底栏、强制栏背景、灰色拨号圆片、行距及缺少字母索引构成主要差异。目标改为 iPhone 16 Pro Max 的 iOS 27 运行时；音频与录音修复保留。

## 采用系统能力

| 页面 | 改动 |
| --- | --- |
| 底部导航 | 采用 Tab，iOS 27 上将“我的”设为 prominent，独立置于右侧。保留通话、联系人、拨号、消息与我的；不将“我的”伪装成 search 角色。 |
| 栏背景 | 移除强制的不透明 tab/navigation toolbar 背景，让系统控制材质、滚动边缘和压缩行为。 |
| 拨号 | 依据用户原生电话截图，将大屏按键校准为 88pt、数字 40pt、行距 20pt，使用系统交互玻璃材质并用 GlassEffectContainer 管理。线路用系统 Menu/Picker 显示选中状态与“每次询问”。 |
| 联系人 | 使用系统 List/Section，增加系统 sectionIndexLabel；详情提供 AirSIM 呼叫和信息入口，不展示不可用的 FaceTime 等动作。 |
| 信息与我的 | 保留所有已实现的二三级功能，使用系统列表、表单、菜单、确认框和返回导航；内容层不铺玻璃效果。 |
| 通话 | 数字输入可见并保留，按钮采用系统材质，保持录音、同传、质量和音频路由功能。 |

prominent 的最低系统为 iOS 27；玻璃和字母索引从 iOS 26 起使用。旧系统保留兼容样式，正式视觉验收必须在 27+ 进行。保持浅色/深色/跟随系统，遵循系统的透明度和辅助功能设置。

## 构建与验收

Codemagic 使用稳定 Xcode 27.2。若预创建列表没有 iPhone 16 Pro Max，按设备类型在 27+ 的可用运行时创建；不存在合格运行时则失败，不回退到 18.x 冒充新版截图。构建保留 simulator-identity.json、build-info.json、原生 xcresult 和系统截图。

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

# Voxora Linux 网关 2.0.12（200032）

与当前 Voxora iPhone 2.0.12 和独立云端服务配套。iPhone 登录后扫描 Linux 面板的二维码，自动加入当前独立账号并配置端到端密钥；网关无需输入账号密码。缺少有效认证或设备密钥时拒绝通信，不回退到明文。

| 架构 | 下载 | SHA-256 |
| --- | --- | --- |
| arm64 | [arm64 安装包](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-Gateway-arm64.tar.gz) | `6d33c8d71078420709fdd18a18d51762ef854f79e2c1fc4ba8722318ac7c0e57` |
| amd64 | [amd64 安装包](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-Gateway-amd64.tar.gz) | `a8d50234887001ee7539f44aa3e7acfca52ce8d1f681c2557aa2c7b0f655323f` |
| armv7 | [armv7 安装包](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-Gateway-armv7.tar.gz) | `2f048f9c85d2cb67acb225dcd0d23174f8318fe7e8c0b665a91b80faa5b8a5a6` |

[完整安装与配对说明](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-Linux-SETUP.md) · [签名清单](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-Linux-manifest.json) · [发布公钥](https://raw.githubusercontent.com/2017754545/Voxora-iOS/voxora-linux-gateway-download/Voxora-release-public.pem)

公钥文件 SHA-256：`ea945a4f4983bb09156f206be0720d0b4f1886d0238ea41c991e10a8c09b825e`。签名为 Ed25519，校验消息为 UTF-8 的 `voxora.gateway-release.v1` 后接一个 NUL 字节，再接 payload 的 UTF-8 JSON（键排序、无额外空白、非 ASCII 不转义）。先核对公钥固定指纹与清单签名，再核对所选安装包的完整 SHA-256。

面板、CLI、RPC、服务、目录和交付文件统一使用 Voxora。使用独立服务 `voxora-testflight-gateway` 和配置目录 `/etc/voxora-testflight/`；解包不启动服务，不替换正在运行的原 V2，不修改内核、设备插件或音频驱动。已绑定测试网关覆盖升级保留原配置与设备密钥。完整面板需要 OpenWrt 的 LuCI、rpcd、jsonfilter 和 procd，以及本机既有的电话 / SIM / PCM 接口；不是通用 Linux 调制解调器驱动。

本版修复长二维码容量、并发配对刷新、启动失败提示和窄屏显示。100 项 Go 竞态测试、静态检查、53 项独立 QR 矩阵对照及 6 组深浅色/屏宽页面检查通过。页面检查使用隔离虚拟数据，尚未完成本版实体 SIM 通话验收，也未自动安装到真实网关。

必要的外部固件接口、已有身份与密码学规范字节、第三方原始许可保持兼容；这些不作为产品显示名称。底层固件与设备插件的历史文件保持原样，见 [历史归档](https://github.com/2017754545/Voxora-iOS/tree/voxora-linux-archive-before-200032)，不属于本次构建或验收。旧网关包也保留在该不可变归档；新包版本不可用于宣称旧底层固件已升级。

源码：私有主仓库 `2017754545/Voxora-cloud`，提交 `ef725f16b589165c53c7e5bc07ca06882d110718`。本页的 `Voxora-Testflight-Gateway-*` 文件为对应完整包的兼容下载别名，内容和哈希相同。

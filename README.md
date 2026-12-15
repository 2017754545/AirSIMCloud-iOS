# Voxora Linux 网关交付包（2026-12-15）

源码提交：`Voxora-cloud` main `8f2826a1fd91045bf8c6662601122e480efadbd1`
工具链：`go1.27.5`，`CGO_ENABLED=0` 静态链接，`-trimpath -ldflags "-s -w"`
构建机：`192.168.77.10`（Ubuntu 22.04 x86_64）

## 交付文件

| 文件 | 适用 | 说明 |
| --- | --- | --- |
| `AirSIM-U30-Air-arm64.tar.gz` | U30 Air（arm64 OpenWrt） | 正式网关二进制 + procd init + LuCI「服务 → Voxora 云端网关」 |
| `AirSIM-U30-Air-amd64.tar.gz` | x86_64 Linux / OpenWrt | 同上，amd64 版 |
| `Voxora-Testflight-Gateway-arm64.tar.gz` | U30 Air（arm64） | 测试网关（`distribution=testflight`，独立路径 `/etc/voxora-testflight/`、独立服务名与 LuCI，含法务文档与第三方声明） |
| `Voxora-Testflight-Gateway-amd64.tar.gz` | x86_64 Linux | 测试网关 amd64 版 |
| `airsim-cloud-u30air-v2-linux-arm` | ARMv7（32 位） | 仅裸二进制，无 OpenWrt 打包 |

SHA-256：

```
78698e88b7cd6f2e9e15930dc9e3c7c33a7b1e24798537b41ab80b47d2c4ec60  AirSIM-U30-Air-arm64.tar.gz
84534b0c5817af9e0180ebf7d446a9a0c734217407c738000b850ad78015e334  AirSIM-U30-Air-amd64.tar.gz
de2fd71aaf5709ee3f07c2830198a0f66efb11472eb3b04cdd9785e058124431  Voxora-Testflight-Gateway-arm64.tar.gz
de4b0d4938b4068b05672b002be8540addf9b79b03e9ce5183e4bcd459f5bced  Voxora-Testflight-Gateway-amd64.tar.gz
05f959e210ff5aecc1837ccf4ce5883ce23b6e5eddab47a3f40e8e628da52a19  airsim-cloud-u30air-v2-linux-arm
```

## 校验记录

- 构建机原生 Linux：`gofmt -l` 无输出；`go vet -mod=vendor ./...` 通过；`go test -mod=vendor -race -count=1 ./...` 全部通过（15.1s）。
- 二进制 `version` 输出：`Voxora 8f2826a1fd91045bf8c6662601122e480efadbd1 (dev)`。
- 扫码配对写入的 `gateway.json` 会记录 `kind: "android"`（云端二维码入网统一以该 kind 登记），网关心跳按此上报；未设置时保持历史默认 `u30air`，旧直连配对不受影响。已在 192.168.77.1 实测：配对后 `online:true`、`connected:true`、`approved:true`，与云端 443 连接保持。
- `check-media` 只读冒烟在无硬件构建机上正常返回 JSON（`audio_capture_started:false`），不拨号、不打开采集。
- 包内路径以 OpenWrt 根目录为基准；二进制 `0755`、init `0755`、rpcd 插件 `0755`、LuCI 静态资源 `0644`。
- 未包含任何网关密钥、配对文件、号码、短信或音频；真实电话/短信/声音仍需在装有 U30 Air 硬件的设备上验收。

## OpenWrt / U30 Air 安装（arm64 正式网关）

安装包不会自动启动服务。按仓库 README 要求：先备份旧程序和 init 脚本，在设备无通话时替换，健康检查失败立即回滚。

```sh
# 1. 上传并核对哈希（示例）
sha256sum AirSIM-U30-Air-arm64.tar.gz

# 2. 备份现有版本
cp /usr/bin/airsim-cloud-u30air-v2 /root/airsim-cloud-u30air-v2.bak 2>/dev/null || true
cp /etc/init.d/airsim-cloud-u30air-v2 /root/airsim-cloud-u30air-v2.init.bak 2>/dev/null || true

# 3. 解包到根目录（包内路径已是 usr/... etc/... www/...）
tar -xzf AirSIM-U30-Air-arm64.tar.gz -C /

# 4. 让 rpcd 重新加载 ACL 与可执行插件，再新开 LuCI 会话
/etc/init.d/rpcd reload

# 5. 配对（配对文件须为 0600 普通文件；成功后命令才会删除它）
/usr/bin/airsim-cloud-u30air-v2 pair /root/u30-pairing.json

# 6. 启动并设为开机自启
/etc/init.d/airsim-cloud-u30air-v2 enable
/etc/init.d/airsim-cloud-u30air-v2 start
```

LuCI 入口：登录后「服务 → Voxora 云端网关」（原「服务 → Voxora」与旧书签自动进入新版页面）。

## 测试网关 LuCI 面板（「服务 → Voxora 测试网关」）

- **扫码配对**（与 TestFlight 版 iPhone 的「扫码添加网关」一致）：页面显示配对二维码与倒计时，iPhone 扫码后自动完成账号加入与端到端加密配置；可刷新二维码（轮换一次性密钥）、查看配对进度，完成后自动启动网关。二维码只含一次性引导密钥与网关公钥，私钥不出本机。
- **配对后的完整界面**：网关状态（连接状态、设备名称、版本、网关服务、本机号码、运营商、信号强度 dBm 与网络注册、SIM、通话状态、通话音频、端到端加密、事件队列、本机短信数、最近在线）；已配对网关（网关 ID、本机/对端公钥指纹、启动/停止、重新扫码配对、退出登录）；本机短信（按发件人聚合的会话，可展开全文，只读）；通话记录（本机基带代理最近通话）；权限说明。

## 测试网关（TestFlight 通道）

与正式网关完全隔离：二进制 `/usr/bin/voxora-gateway-testflight`、init `/etc/init.d/voxora-testflight-gateway`、状态目录 `/etc/voxora-testflight/`、LuCI「Voxora 测试网关」。已有 V2 网关运行时测试网关拒绝启动，不要同时让两个服务控制同一实体 SIM。

```sh
tar -xzf Voxora-Testflight-Gateway-arm64.tar.gz -C /
/etc/init.d/rpcd reload
# 在 LuCI「服务 → Voxora 测试网关」显示二维码，用 TestFlight 版 iPhone 扫码配对
# （配对完成后自动启动网关；旧版直接登录/导入密钥命令仍保留）
voxora-gateway-testflight request-code /绝对路径/凭据.json
voxora-gateway-testflight join-account /绝对路径/凭据.json
voxora-gateway-testflight import-key /绝对路径/设备密钥.json
/etc/init.d/voxora-testflight-gateway start
```

详见包内 `usr/share/doc/voxora-testflight-gateway/` 与仓库 `v2/u30air/TESTFLIGHT.md`。

## 通用 Linux（amd64 / arm64 非 OpenWrt）

解包后直接使用裸二进制（无需 LuCI / procd）：

```sh
tar -xzf AirSIM-U30-Air-amd64.tar.gz -C /tmp/gw && install -m 0755 /tmp/gw/usr/bin/airsim-cloud-u30air-v2 /usr/bin/
mkdir -p /etc/airsim-cloud-v2 && chmod 0700 /etc/airsim-cloud-v2
/usr/bin/airsim-cloud-u30air-v2 pair /root/u30-pairing.json
/usr/bin/airsim-cloud-u30air-v2 serve /etc/airsim-cloud-v2/u30air.json
```

早期媒体采集（MU300 声卡、`arecord`、本机 127.0.0.1:7580 代理）依赖具体硬件，通用 Linux 上可用 `airsim-cloud-u30air-v2 check-media` 只读检查前置条件。

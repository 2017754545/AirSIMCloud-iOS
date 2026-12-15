# Voxora Linux 网关交付包（2026-12-15）

源码提交：`Voxora-cloud` main `cd3c0af4eaea5afca06222c6f0e5210a834e12d5`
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
8d44abe95a2bdb43f4ea8a28fea815eb9fc812d483b27072ae38924e315de673  AirSIM-U30-Air-arm64.tar.gz
5816f0a4022e456f082e06a7d760593c6e8e3abef5570a53c6881a78abdc4d00  AirSIM-U30-Air-amd64.tar.gz
de529016e4eb775ad56b2cf77eb69188be0c08148355149fa5a696a12fb6653c  Voxora-Testflight-Gateway-arm64.tar.gz
755fd63cd0c9e349a0f7c631fd87c9c970d5e03eb3557bf2b4bee88090d6f4d3  Voxora-Testflight-Gateway-amd64.tar.gz
222ab9b5caed835bbe1e53d155a020f19f06a1e5f85528971284eb1228dbbb61  airsim-cloud-u30air-v2-linux-arm
```

## 校验记录

- 构建机原生 Linux：`go vet -mod=vendor ./...` 通过；`go test -mod=vendor -race -count=1 ./...` 全部通过（15.4s）。
- 二进制 `version` 输出：`Voxora cd3c0af4eaea5afca06222c6f0e5210a834e12d5 (dev)`。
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

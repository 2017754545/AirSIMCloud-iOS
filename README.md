# Voxora Linux 网关 + MU300 设备侧交付包（2026-12-16）

源码提交：`Voxora-cloud` main `8f2826a1fd91045bf8c6662601122e480efadbd1` + 全量 Voxora 重命名提交（`dcdb7de`）
工具链：`go1.27.5`，`CGO_ENABLED=0` 静态链接，`-trimpath -ldflags "-s -w"`
构建机：`192.168.77.10`（Ubuntu 22.04 x86_64）

## 项目名称与归属

本目录所有产物统一使用 **Voxora** 命名；仅上游第三方项目的名称（固件 `mu300-openwrt`、上游插件 `airsim-mu300`、内核/音频上游）作为来源说明保留：

| 文件 | 所属项目 | 说明 |
| --- | --- | --- |
| `Voxora-Gateway-*` / `voxora-cloud-u30air-v2-linux-arm` | Voxora Linux 网关（`Voxora-cloud` `v2/u30air`） | 云端网关二进制与 LuCI「服务 → Voxora 云端网关」 |
| `Voxora-Testflight-Gateway-*` | Voxora Linux 测试网关（`distribution=testflight`） | 独立服务名、目录与 LuCI「服务 → Voxora 测试网关」 |
| `mu300-openwrt-voxora-mu300-r25-arm64.*` | Voxora 设备插件（由上游 `airsim-mu300` r25 重命名并编译） | 设备守护、音频栈、LuCI「服务 → Voxora」 |
| `mu300-openwrt-kernel-7.3.0-arm64.tar.gz` / `mu300-update-7.3-capable` | 上游固件 `mu300-openwrt`（`dikeckaan/mu300-linux`） | 7.3.0 内核包与支持 7.3 的更新器 |

## 交付文件

| 文件 | 适用 | 说明 |
| --- | --- | --- |
| `Voxora-Gateway-arm64.tar.gz` | U30 Air（arm64 OpenWrt） | 正式网关：`/usr/bin/voxora-cloud-u30air-v2`、`/etc/init.d/voxora-cloud-u30air-v2`、LuCI「Voxora 云端网关」 |
| `Voxora-Gateway-amd64.tar.gz` | x86_64 Linux / OpenWrt | 同上，amd64 版 |
| `Voxora-Testflight-Gateway-arm64.tar.gz` | U30 Air（arm64） | 测试网关：`/usr/bin/voxora-gateway-testflight`、`/etc/init.d/voxora-testflight-gateway`、`/etc/voxora-testflight/`、LuCI「Voxora 测试网关」 |
| `Voxora-Testflight-Gateway-amd64.tar.gz` | x86_64 Linux | 测试网关 amd64 版 |
| `voxora-cloud-u30air-v2-linux-arm` | ARMv7（32 位） | 仅裸二进制，无 OpenWrt 打包 |
| `mu300-openwrt-voxora-mu300-r25-arm64.tar.gz` | U30 Air（aarch64 OpenWrt 7.3.0 内核） | 设备运行包（tar 根布局）：`/usr/lib/voxora/`、`/usr/lib/voxora-extra/`、`/etc/config/voxora`、`/etc/init.d/voxora*`、LuCI「服务 → Voxora」 |
| `mu300-openwrt-voxora-mu300-r25-arm64.apk` | U30 Air（OpenWrt 25.12 `apk`） | 同上内容的 apk：包名 `voxora-mu300` 0.1.0-r25，`arch aarch64_generic`，`provides/replaces: luci-app-airsim` |
| `mu300-openwrt-kernel-7.3.0-arm64.tar.gz` | U30 Air（aarch64） | 7.3.0 内核包（`Image` + `ramdisk-generic.lz4` + 59 模块，含全部 `snd-*`/`audio_*` 音频栈） |
| `mu300-update-7.3-capable` | U30 Air（aarch64） | 替换 `/opt/mu300/bin/mu300-update`，`KERNELS="5.4 6.18 7.2 7.3"` |

SHA-256：

```
4b4e9c21f816e6307775c7a1c3d89fb1567bdfe1057edd4c5cefac7593103e3c  Voxora-Gateway-arm64.tar.gz
db6fbdb41a9ba152b12777c36806f185a9f95137af847a8050a46eba3efd0c8c  Voxora-Gateway-amd64.tar.gz
ca75da6d688b0aef08b37e159347ce3e6038d8aa2f775cdc367927c355fec75b  Voxora-Testflight-Gateway-arm64.tar.gz
e89d95ac514ebc63882b80707c405e3fd82880ab4a6a5ab4fade777bbe3e8ee0  Voxora-Testflight-Gateway-amd64.tar.gz
990b1cbdc063005aa0eb3d3e038f03e6fe0edc59a80c14850ae9af1c474e854c  voxora-cloud-u30air-v2-linux-arm
aaf7d4e2c51cfe5a0a00c7f94b581d5abb0c47359f82dc3a1b9dc28e6ffd050c  mu300-openwrt-voxora-mu300-r25-arm64.tar.gz
2303702c5b06ea167ceab56e92a367d6e9c44f51dee7419a709d350e81ab1287  mu300-openwrt-voxora-mu300-r25-arm64.apk
b6f5b9c3266c767812581b2e1a15676e94fdbec5ab2014471f37248893693c48  mu300-openwrt-kernel-7.3.0-arm64.tar.gz
cda543e8c077e92fffbea947a4662f571a5718ae9b82fba6491801674a6df12e  mu300-update-7.3-capable
```

## 校验记录

- 网关（`v2/u30air`）：`gofmt -l` 无输出；`go vet -mod=vendor ./...` 通过；`go test -mod=vendor -count=1 ./...` 全部通过（13.8s，含重新生成的媒体向量与 `media_mu300_test.go`）；`voxora-gateway-testflight-linux-amd64 version` 输出 `Voxora 8f2826a1fd91045bf8c6662601122e480efadbd1 (dev)`。
- `v2/e2ee`：`go test ./...` 通过。
- 云端 server：`node --test` 461/461 通过（含更新后的 `security-v1.json` 与 `media-vectors.json`）。
- Android Java 校验：`MediaFrameCipherTest`（15 项）、`MediaBindingJSONTest`（50 项）、`CallOutputSilencerTest`（14 项）在 JDK 17 下全部通过。
- 设备插件：`voxora-mu300d` 由重命名后的 r25 源码 `go build -mod=vendor` 编译（9294087 字节），上游 `voxora-agent` 以新文件名随包提供；`voxora-mu300` apk 用 `apk-tools 3.0.12` `mkpkg` 生成，在 x86_64 上用 `apk.static add --allow-untrusted` 装入临时根目录通过（`OK: 32.6 MiB in 5 packages`）；apk 解包内容与 tar.gz 逐项 `diff -r` 一致。
- 未包含任何网关密钥、配对文件、号码、短信或音频；真实电话/短信/声音仍需在装有 U30 Air 硬件的设备上验收。

## 原始固件对照：还缺什么（音频 + 媒体面）

对照原始固件 `mu300-openwrt-25.12.5-r20261119.194352-g1ebe6dd0-sa293216f-k7.2.8.zip`：

| 项 | 原始固件（7.2.8） | 交付包补齐 |
| --- | --- | --- |
| 内核 `CONFIG_SOUND` | `# CONFIG_SOUND is not set`，无任何 `SND*` 配置 | 7.3.0 内核包（`CONFIG_SOUND=y`、`snd-pcm/snd-timer` 等 + 59 模块） |
| `/lib/modules/*/` 音频模块 | 209 个模块里无 `snd-*`、无 `audio_*`/`agdsp_access` | 25 个音频模块放 `/usr/lib/voxora-extra/audio/modules/7.3.0/`，由 `voxora-bootstrap` 同步到 `/lib/modules/7.3.0/` |
| `/lib/firmware/` 音频固件 | 无 `agdsp.bin`、`cvs`、`audio_structure`、`dsp_vbc` | `/usr/lib/voxora-extra/audio/firmware/` 四件套（`agdsp.bin` 6291456B），bootstrap 拷入 `/lib/firmware/` |
| 音频用户态 | 无 `mu300-audio-dsp`、`mu300-voice`、`pcmhost`、`ctlset`、`mu300-hfp` | `/usr/lib/voxora-extra/audio/bin/`，并链到 `/opt/mu300/bin/` |
| ALSA 用户态 | 无 alsa | `/usr/lib/voxora/alsa/usr/` + `/usr/lib/voxora/bin/{amixer,aplay,arecord}` wrapper |
| `mu300-voice` 依赖 | 无 `/opt/mu300/lib/run-dir.sh` | `/usr/lib/voxora-extra/run-dir.sh` + bootstrap 建链 |
| `/etc/init.d/mu300-audio` | 空壳（call-audio 已移除） | `voxora-bootstrap`（START=15）统一完成模块/固件/链接/运行目录准备 |
| 媒体面（设备守护） | 无 airsim / voxora | `/usr/lib/voxora/voxora-mu300d`（:7581 控制面、:8575 代理）+ `voxora-agent` |
| 管理面 | 无 | `/usr/libexec/rpcd/voxora` + LuCI `www/luci-static/resources/view/voxora/*.js` |
| 内核切换器 | `mu300-update` 的 `KERNELS="5.4 6.18 7.2"` | `mu300-update-7.3-capable`（`KERNELS="5.4 6.18 7.2 7.3"`） |

### 关于 7.2.8 内核（重要）

- 原始固件最新版内核是 **7.2.8**，但该内核 `kernel.config` 中 `# CONFIG_SOUND is not set`，`/lib/modules/7.2.8/` 下没有任何音频模块，**无法加载 `snd-*` / `audio_*`，即 7.2.8 上不能通话**。
- 上游 `dikeckaan/mu300-linux` 的 `mu300-kernel-7.2.tar.gz` 资产实测 `kernel.release=7.2.13`（不是 7.2.8），且其中不含 `snd-soc-sprd*`/`audio_mem`/`agdsp_access` 等厂商音频模块；`mu300-audio` 的 `kits.lock` 中 7.2 只支持 `7.2.11`/`7.2.12`，**上游从未发布 7.2.8 的音频套件**。
- 因此交付包提供的是设备上已验证可用的 **7.3.0 内核包**（含 59 个模块与全部音频栈）与 7.3.0 音频模块；安装后 `uname -r` 为 `7.3.0`。

### 安装顺序（设备 192.168.77.1，root/root）

```sh
# 0. 上传 3 个设备文件到设备 /tmp 并核对 sha256sum

# 1. 替换支持 7.3 的内核更新器
cp /tmp/mu300-update-7.3-capable /opt/mu300/bin/mu300-update
chmod 0755 /opt/mu300/bin/mu300-update
mu300-update kernel 7.3   # 查看可用内核，应列出 5.4 6.18 7.2 7.3

# 2. 安装 7.3.0 内核包并重启
MU300_KERNEL_BUNDLE=/tmp/mu300-openwrt-kernel-7.3.0-arm64.tar.gz mu300-update kernel 7.3
reboot
# 重启后确认：uname -r  →  7.3.0
```

### 方式 A：OpenWrt apk 安装（推荐，OpenWrt 25.12 `apk`）

```sh
sha256sum mu300-openwrt-voxora-mu300-r25-arm64.apk
apk add --allow-untrusted /tmp/mu300-openwrt-voxora-mu300-r25-arm64.apk
apk info voxora-mu300
wget -qO- http://127.0.0.1:7581/status     # version 0.1.0-r25、audio_available:true、agent.reachable:true
wget -qO- http://127.0.0.1:8575/api/health
lsmod | grep -E 'snd|audio|agdsp'          # 应看到 7.3.0 音频模块
```

安装脚本行为：

| 脚本 | 行为 |
| --- | --- |
| `pre-install` | 校验 root、OpenWrt、aarch64、`/mnt/mu300-disk` 已挂载、无进行中的通话；内核非 7.3.0 仅告警 |
| `post-install` | 清 LuCI 缓存 → `dashboard-setup --install` → `voxora-bootstrap enable && start` → 启用 `voxora-device-settings`/`voxora-update` → `rpcd restart` → `voxora.main.enabled=1` 时启动 `voxora` |
| `pre-deinstall` | 通话中拒绝卸载；停用并禁用全部 voxora 服务、撤销 dashboard 适配 |
| `pre-upgrade` | 通话中拒绝升级；停止 `voxora` |
| `post-upgrade` | 同 `post-install` |

若设备上已装旧包 `luci-app-airsim`（r30 或更早），先 `apk del luci-app-airsim` 再装本包（本包声明 `provides/replaces: luci-app-airsim`）。

### 方式 B：tar 安装

```sh
tar -xzf /tmp/mu300-openwrt-voxora-mu300-r25-arm64.tar.gz -C /
/etc/init.d/voxora-bootstrap start
/etc/init.d/voxora start
/etc/init.d/rpcd reload
```

### 未包含的组件

- 历史设备上的 `mu300-at-shim`、`mu300-vol.sh`、`ulpeak.sh` 未纳入本包，如现网依赖 AT 通道或音量脚本，请从旧设备 `/usr/lib/airsim-extra/` 备份拷回。
- `/etc/init.d/voxora-audio-setup` 随包提供但**不启用**（音频栈由 `voxora-bootstrap` 直接准备 `status=ready`）。
- 从旧 airsim 命名版本升级时，旧数据目录 `/mnt/mu300-disk/extra/airsim/data` 不会自动迁移，需停机后复制到 `/mnt/mu300-disk/extra/voxora/data`。

## Voxora 网关安装（arm64 正式网关）

安装包不会自动启动服务。先备份旧程序和 init 脚本，在设备无通话时替换，健康检查失败立即回滚。

```sh
sha256sum Voxora-Gateway-arm64.tar.gz
cp /usr/bin/voxora-cloud-u30air-v2 /root/voxora-cloud-u30air-v2.bak 2>/dev/null || true
cp /etc/init.d/voxora-cloud-u30air-v2 /root/voxora-cloud-u30air-v2.init.bak 2>/dev/null || true
tar -xzf Voxora-Gateway-arm64.tar.gz -C /
/etc/init.d/rpcd reload
# 配对（配对文件须为 0600 普通文件；成功后命令才会删除它）
/usr/bin/voxora-cloud-u30air-v2 pair /root/u30-pairing.json
/etc/init.d/voxora-cloud-u30air-v2 enable
/etc/init.d/voxora-cloud-u30air-v2 start
```

LuCI 入口：登录后「服务 → Voxora 云端网关」（旧书签自动进入新版页面）。

## 测试网关 LuCI 面板（「服务 → Voxora 测试网关」）

- **扫码配对**：页面显示配对二维码与倒计时，iPhone 扫码后自动完成账号加入与端到端加密配置；可刷新二维码、查看配对进度，完成后自动启动网关。
- **配对后的完整界面**：网关状态、已配对网关、本机短信会话、通话记录、权限说明。

## 测试网关（TestFlight 通道）

与正式网关完全隔离：二进制 `/usr/bin/voxora-gateway-testflight`、init `/etc/init.d/voxora-testflight-gateway`、状态目录 `/etc/voxora-testflight/`、LuCI「Voxora 测试网关」。已有 V2 网关运行时测试网关拒绝启动。

```sh
tar -xzf Voxora-Testflight-Gateway-arm64.tar.gz -C /
/etc/init.d/rpcd reload
# 在 LuCI「服务 → Voxora 测试网关」显示二维码，用 TestFlight 版 iPhone 扫码配对
/usr/bin/voxora-gateway-testflight request-code /绝对路径/凭据.json
/usr/bin/voxora-gateway-testflight join-account /绝对路径/凭据.json
/usr/bin/voxora-gateway-testflight import-key /绝对路径/设备密钥.json
/etc/init.d/voxora-testflight-gateway start
```

详见包内 `usr/share/doc/voxora-testflight-gateway/` 与仓库 `v2/u30air/TESTFLIGHT.md`。

## 通用 Linux（amd64 / arm64 非 OpenWrt）

```sh
tar -xzf Voxora-Gateway-amd64.tar.gz -C /tmp/gw && install -m 0755 /tmp/gw/usr/bin/voxora-cloud-u30air-v2 /usr/bin/
mkdir -p /etc/voxora-cloud-v2 && chmod 0700 /etc/voxora-cloud-v2
/usr/bin/voxora-cloud-u30air-v2 pair /root/u30-pairing.json
/usr/bin/voxora-cloud-u30air-v2 serve /etc/voxora-cloud-v2/u30air.json
```

## 本次全量重命名范围与保留项

已统一为 Voxora 的标识：Go 模块 `github.com/2017754545/voxora-cloud/v2/*`、云端环境变量 `VOXORA_*`、HTTP 头 `x-voxora-*`、媒体 HKDF 标签 `VOXORA-MEDIA-V2/*`、签名域 `VOXORA-CLOUD-V2`、DB 角色 `voxora_*` 与库 `voxora`、LISTEN 通道 `voxora_device_events`、服务/路径 `voxora-cloud-v2-*` `/opt/voxora-cloud-v2`、网关二进制 `voxora-cloud-u30air-v2`、Android 包名 `com.voxora.android`（testflight flavor 仍为 `com.voxora.gateway`）、iOS target `VoxoraCloudV2`/`VoxoraDomain`/`VoxoraMedia`（bundle 统一 `com.voxora.ios`）、设备侧 `/usr/lib/voxora*`、`/etc/config/voxora`、`/etc/init.d/voxora*`、包名 `voxora-mu300`。

有意保留（外部事实 / 兼容约束）：

- 生产域名 `airsim.bg5ipl.top`（DNS 与证书未变；测试网关域名为 `voxora.bg5ipl.top`）。
- 上游许可声明中的 `AirSIM` 字样（`v2/legal/Upstream-NOTICE` 等，PolyForm 要求保留）。
- 预编译设备代理 `voxora-agent`（上游二进制，无法在本机构建）内部固定字符串：`AIRSIMPCM1`/`AIRSIMREADY`、`X-AirSIM-Internal-Call-Owner`、环境变量 `AIRSIM_*`、`/var/lib/airsim`、`/dev/airsim_data`、`/etc/mu300/airsim-sms-send-mode`、`AIRSIM_DNAT`、UA `AirSIM-QDC507`。
- 已持久化哈希的域分隔符：`airsim-login-name-v1`、`airsim-apns-token-v1`、`airsim-audit-target-v1`、`airsim-audit-actor-v1`（改动会使存量账号/推送/审计查询失效）。
- 存量部署迁移：`v2/server/migrations/025_voxora_notify_channel.sql` 与 `v2/deploy/migrate-legacy-database.sh`；历史发布记录中的旧仓库链接 `AirSIMCloud-iOS` 保持原样。
- Android 主应用 applicationId 由 `com.starryxhs.airsim` 改为 `com.voxora.android`，已装旧版无法覆盖升级，需卸载重装（本地配对数据会清除）。

# Voxora Linux 网关 + MU300 设备侧交付包（2026-12-15）

源码提交：`Voxora-cloud` main `8f2826a1fd91045bf8c6662601122e480efadbd1`
工具链：`go1.27.5`，`CGO_ENABLED=0` 静态链接，`-trimpath -ldflags "-s -w"`
构建机：`192.168.77.10`（Ubuntu 22.04 x86_64）

## 项目名称与归属

本目录同时交付三类产物，命名前缀对应各自的项目，请勿混淆：

| 前缀 / 名称 | 项目 | 仓库 | 说明 |
| --- | --- | --- | --- |
| `mu300-openwrt-*` | 固件 / 设备系统 | `dikeckaan/mu300-linux`（原始固件 `mu300-openwrt`） | 内核包与设备运行包都按 OpenWrt 根目录布局，解到 `/` 生效 |
| `mu300-openwrt-airsim-mu300-r25-arm64.tar.gz` | 设备插件 | `kai-wu-cortex/airsim-mu300`（`airsim-mu300` 0.1.0-r25） | AirSIM 设备守护进程、音频 extra、LuCI「AirSIM」面板 |
| `Voxora-Testflight-Gateway-*` / `AirSIM-U30-Air-*` / `airsim-cloud-u30air-v2-linux-arm` | Linux 网关 | `2017754545/Voxora-cloud`（`Voxora Linux gateway` 2.0.11） | 云端网关二进制与 LuCI「Voxora 云端网关 / 测试网关」 |

> 说明：网关 4 个旧包名（`AirSIM-U30-Air-*`、`Voxora-Testflight-Gateway-*`）保持不变，因为 `linux-gateway.json` 与云端下载地址已引用；项目归属以上表为准。新增设备侧产物统一使用 `mu300-openwrt-` 前缀。

## 交付文件

| 文件 | 适用 | 说明 |
| --- | --- | --- |
| `AirSIM-U30-Air-arm64.tar.gz` | U30 Air（arm64 OpenWrt） | 正式网关二进制 + procd init + LuCI「服务 → Voxora 云端网关」 |
| `AirSIM-U30-Air-amd64.tar.gz` | x86_64 Linux / OpenWrt | 同上，amd64 版 |
| `Voxora-Testflight-Gateway-arm64.tar.gz` | U30 Air（arm64） | 测试网关（`distribution=testflight`，独立路径 `/etc/voxora-testflight/`、独立服务名与 LuCI，含法务文档与第三方声明） |
| `Voxora-Testflight-Gateway-amd64.tar.gz` | x86_64 Linux | 测试网关 amd64 版 |
| `airsim-cloud-u30air-v2-linux-arm` | ARMv7（32 位） | 仅裸二进制，无 OpenWrt 打包 |
| `mu300-openwrt-airsim-mu300-r25-arm64.tar.gz` | U30 Air（aarch64 OpenWrt 7.3.0 内核） | **设备侧音频 + 媒体面运行包**（tar 根目录布局）：`airsim-mu300d`、`airsim-agent`、音频 extra（DSP/voice/pcmhost/固件/7.3.0 模块 25 个）、alsa 用户态、r25 init/配置/LuCI 面板 |
| `mu300-openwrt-airsim-mu300-r25-arm64.apk` | U30 Air（aarch64 OpenWrt 25.12 `apk`） | 同上内容的 **OpenWrt apk 包**（包名 `luci-app-airsim` 版本 `0.1.0-r25`，arch `aarch64_generic`，依赖 `ca-bundle luci-base rpcd uclient-fetch`，带 pre/post-install、pre/post-deinstall、pre/post-upgrade 脚本），用 `apk add --allow-untrusted` 安装 |
| `mu300-openwrt-kernel-7.3.0-arm64.tar.gz` | U30 Air（aarch64） | 7.3.0 内核包（`Image` + `ramdisk-generic.lz4` + 59 个模块，含全部 `snd-*`/`audio_*` 音频栈） |
| `mu300-update-7.3-capable` | U30 Air（aarch64） | 替换 `/opt/mu300/bin/mu300-update`，`KERNELS="5.4 6.18 7.2 7.3"`，用于安装/切换 7.3.0 内核 |

SHA-256：

```
78698e88b7cd6f2e9e15930dc9e3c7c33a7b1e24798537b41ab80b47d2c4ec60  AirSIM-U30-Air-arm64.tar.gz
84534b0c5817af9e0180ebf7d446a9a0c734217407c738000b850ad78015e334  AirSIM-U30-Air-amd64.tar.gz
de2fd71aaf5709ee3f07c2830198a0f66efb11472eb3b04cdd9785e058124431  Voxora-Testflight-Gateway-arm64.tar.gz
de4b0d4938b4068b05672b002be8540addf9b79b03e9ce5183e4bcd459f5bced  Voxora-Testflight-Gateway-amd64.tar.gz
05f959e210ff5aecc1837ccf4ce5883ce23b6e5eddab47a3f40e8e628da52a19  airsim-cloud-u30air-v2-linux-arm
73162529e24a84b860343fbd4cb90d5922b6237267a04832bc9c301cc3c23497  mu300-openwrt-airsim-mu300-r25-arm64.tar.gz
56e88039c229a18e94082162afde115d5ff463c269d9e2683a8d877d49e94add  mu300-openwrt-airsim-mu300-r25-arm64.apk
b6f5b9c3266c767812581b2e1a15676e94fdbec5ab2014471f37248893693c48  mu300-openwrt-kernel-7.3.0-arm64.tar.gz
cda543e8c077e92fffbea947a4662f571a5718ae9b82fba6491801674a6df12e  mu300-update-7.3-capable
```

## 校验记录

- 构建机原生 Linux：`gofmt -l` 无输出；`go vet -mod=vendor ./...` 通过；`go test -mod=vendor -race -count=1 ./...` 全部通过（15.1s）。
- 二进制 `version` 输出：`Voxora 8f2826a1fd91045bf8c6662601122e480efadbd1 (dev)`。
- 扫码配对写入的 `gateway.json` 会记录 `kind: "android"`（云端二维码入网统一以该 kind 登记），网关心跳按此上报；未设置时保持历史默认 `u30air`，旧直连配对不受影响。已在 192.168.77.1 实测：配对后 `online:true`、`connected:true`、`approved:true`，与云端 443 连接保持。
- `check-media` 只读冒烟在无硬件构建机上正常返回 JSON（`audio_capture_started:false`），不拨号、不打开采集。
- 设备运行包：`airsim-mu300d` 用 r25 源码 `go build -mod=vendor`（`CGO_ENABLED=0 GOARCH=arm64 -trimpath -ldflags "-s -w -X main.version=0.1.0-r25"`）编译，8585376 字节；`airsim-agent` 为 7.3.0 配套版（8192160 字节）；音频 extra 的 25 个 7.3.0 `.ko` 取自与 `mu300-openwrt-kernel-7.3.0-arm64.tar.gz` 同一套 7.3.0 模块树；alsa-lib/alsa-utils 1.2.11-r1 为 aarch64 musl apk 解包（`libasound.so.2.0.0`、`libatopology.so.2.0.0`、`amixer/aplay/arecord/alsamixer/alsactl`）。
- 包内路径以 OpenWrt 根目录为基准；二进制 `0755`、init `0755`、rpcd 插件 `0755`、LuCI 静态资源 `0644`、`usr/lib/airsim/VERSION` `0600`。
- apk 包：由 `apk-tools 3.0.12`（`apk mkpkg --compat 3.0.0_pre3`）生成，11920936 字节；用 `adb_extract.py` 解包与 tar.gz 逐项 `diff -r` 一致（181 文件 + 2 符号链接）；在 x86_64 上用 `apk.static 3.0.12 add --allow-untrusted` 装入临时根目录通过（`OK: 31.9 MiB in 5 packages`，6 个脚本均写入 `scripts.tar.gz`）。
- 未包含任何网关密钥、配对文件、号码、短信或音频；真实电话/短信/声音仍需在装有 U30 Air 硬件的设备上验收。

## 原始固件对照：还缺什么（音频 + 媒体面）

对照原始固件 `mu300-openwrt-25.12.5-r20261119.194352-g1ebe6dd0-sa293216f-k7.2.8.zip`：

| 项 | 原始固件（7.2.8） | 交付包补齐 |
| --- | --- | --- |
| 内核 `CONFIG_SOUND` | `# CONFIG_SOUND is not set`，无任何 `SND*` 配置 | 7.3.0 内核包（`CONFIG_SOUND=y`、`snd-pcm/snd-timer` 等 + 59 模块） |
| `/lib/modules/*/` 音频模块 | 209 个模块里无 `snd-*`、无 `audio_*`/`agdsp_access` | 25 个音频模块放 `usr/lib/airsim-extra/audio/modules/7.3.0/`，由 `airsim-bootstrap` 同步到 `/lib/modules/7.3.0/` |
| `/lib/firmware/` 音频固件 | 无 `agdsp.bin`、`cvs`、`audio_structure`、`dsp_vbc` | `usr/lib/airsim-extra/audio/firmware/` 四件套（`agdsp.bin` 6291456B），bootstrap 拷入 `/lib/firmware/` |
| 音频用户态 | 无 `mu300-audio-dsp`、`mu300-voice`、`pcmhost`、`ctlset`、`mu300-hfp` | `usr/lib/airsim-extra/audio/bin/`，并链到 `/opt/mu300/bin/` |
| ALSA 用户态 | 无 alsa（`asound`/`alsa` 0 项） | `usr/lib/airsim/alsa/usr/` + `usr/lib/airsim/bin/{amixer,aplay,arecord}` wrapper（`LD_LIBRARY_PATH`/`ALSA_CONFIG_PATH` 指向包内） |
| `mu300-voice` 依赖 | 无 `/opt/mu300/lib/run-dir.sh`（`mu300-voice` 启动即失败） | `usr/lib/airsim-extra/run-dir.sh` + bootstrap 建链 |
| `/etc/init.d/mu300-audio` | 空壳（call-audio 已移除） | `airsim-bootstrap`（START=15）统一完成模块/固件/链接/运行目录准备 |
| 媒体面（设备守护） | 无 airsim / voxora | `usr/lib/airsim/airsim-mu300d`（:7581 控制面、:8575 媒体/信令桥）+ `airsim-agent` |
| 管理面 | 无 | `usr/libexec/rpcd/airsim` + LuCI `www/luci-static/resources/view/airsim/*.js`（19 个视图） |
| 内核切换器 | `mu300-update` 的 `KERNELS="5.4 6.18 7.2"` | `mu300-update-7.3-capable`（`KERNELS="5.4 6.18 7.2 7.3"`） |

### 关于 7.2.8 内核（重要）

- 原始固件最新版内核是 **7.2.8**，但该内核 `kernel.config` 中 `# CONFIG_SOUND is not set`，`/lib/modules/7.2.8/` 下没有任何音频模块，**无法加载 `snd-*` / `audio_*`，即 7.2.8 上不能通话**。
- 上游 `dikeckaan/mu300-linux` 的 `mu300-kernel-7.2.tar.gz` 资产实测 `kernel.release=7.2.13`（不是 7.2.8），且其中不含 `snd-soc-sprd*`/`audio_mem`/`agdsp_access` 等厂商音频模块；`mu300-audio` 的 `kits.lock` 中 7.2 只支持 `7.2.11`/`7.2.12`，**上游从未发布 7.2.8 的音频套件**。
- 因此交付包提供的是设备上已验证可用的 **7.3.0 内核包**（`mu300-openwrt-kernel-7.3.0-arm64.tar.gz`，含 59 个模块与全部音频栈）与 7.3.0 音频模块；安装后 `uname -r` 为 `7.3.0`。

### 安装顺序（设备 192.168.77.1，root/root）

```sh
# 0. 上传 3 个 mu300-openwrt-* 文件到设备 /tmp 并核对 sha256sum

# 1. 替换支持 7.3 的内核更新器
cp /tmp/mu300-update-7.3-capable /opt/mu300/bin/mu300-update
chmod 0755 /opt/mu300/bin/mu300-update
mu300-update kernel 7.3   # 查看可用内核，应列出 5.4 6.18 7.2 7.3

# 2. 安装 7.3.0 内核包并重启
MU300_KERNEL_BUNDLE=/tmp/mu300-openwrt-kernel-7.3.0-arm64.tar.gz mu300-update kernel 7.3
reboot
# 重启后确认：uname -r  →  7.3.0

# 3. 解包设备运行包到根目录（包内为 etc/ usr/ www/）
tar -xzf /tmp/mu300-openwrt-airsim-mu300-r25-arm64.tar.gz -C /

# 4. 启动引导（同步模块/固件/链接、准备 /mnt/mu300-disk/extra/audio 与 .airsim-complete-install/status）
/etc/init.d/airsim-bootstrap start

# 5. 启动设备守护与网关，重载 rpcd
/etc/init.d/airsim start
/etc/init.d/rpcd reload
```

验证：

```sh
wget -qO- http://127.0.0.1:7581/status     # version 0.1.0-r25、audio_available:true、agent.reachable:true
wget -qO- http://127.0.0.1:8575/api/health # version/platform/voice_backend
cat /mnt/mu300-disk/extra/audio.path
lsmod | grep -E 'snd|audio|agdsp'          # 应看到 7.3.0 音频模块
```

### 方式 B：OpenWrt apk 安装（推荐，OpenWrt 25.12 `apk`）

`mu300-openwrt-airsim-mu300-r25-arm64.apk` 与 tar.gz 内容完全一致（181 文件 + 2 符号链接），由 `apk mkpkg --compat 3.0.0_pre3` 生成，`ADBd` 容器；内部包名 `luci-app-airsim`、版本 `0.1.0-r25`、架构 `aarch64_generic`，依赖 `ca-bundle luci-base rpcd uclient-fetch`。安装脚本已内置 tar 方式的手工步骤：

| 脚本 | 行为 |
| --- | --- |
| `pre-install` | 校验 root、OpenWrt、aarch64、`/mnt/mu300-disk` 已挂载、无进行中的 AirSIM 通话；内核非 7.3.0 时仅告警 |
| `post-install` | 清 LuCI 缓存 → `dashboard-setup --install` → `airsim-bootstrap enable && start`（同步模块/固件/链接、写 `audio.path`、置 `status=ready`）→ 启用 `airsim-device-settings`/`airsim-update` → `rpcd restart` → `airsim.main.enabled=1` 时启动 `airsim` |
| `pre-deinstall` | 通话中拒绝卸载；停用并禁用全部 airsim 服务、撤销 dashboard 适配 |
| `pre-upgrade` | 通话中拒绝升级；停止 `airsim` |
| `post-upgrade` | 同 `post-install` |

```sh
# 先按上面步骤 0~2 装好 7.3.0 内核并重启（uname -r → 7.3.0）
sha256sum mu300-openwrt-airsim-mu300-r25-arm64.apk
apk add --allow-untrusted /tmp/mu300-openwrt-airsim-mu300-r25-arm64.apk
# 验证
apk info luci-app-airsim
wget -qO- http://127.0.0.1:7581/status
wget -qO- http://127.0.0.1:8575/api/health
```

注意：

- 若设备上已装上游 `luci-app-airsim` 0.1.0-r30（其 apk 仅适配 5.4 内核，且版本号 r30 > r25 会被判定为降级），请先 `apk del luci-app-airsim` 再安装本包；若此前用 tar 方式装过同名文件（未被 apk 记录），apk 会直接覆盖，无需先删。
- apk 安装后同样可用 `tar -xzf` 方式覆盖升级；两种方式安装的文件路径一致。

### 未包含的组件

- 历史设备上的 `mu300-at-shim`、`mu300-vol.sh`、`ulpeak.sh` 未纳入本包（源码未在上游 r25 与 recovery 资产中找到），如现网依赖 AT 通道或音量脚本，请从旧设备 `/usr/lib/airsim-extra/` 备份拷回。
- `/etc/init.d/airsim-audio-setup` 仍随包提供但**不启用**（`audio-setup` 依赖完整安装态标记，本包已由 `airsim-bootstrap` 直接准备 `status=ready`）。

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

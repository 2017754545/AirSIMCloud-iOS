# Voxora Linux 网关交付包（2026-12-15）

源码提交：`Voxora-cloud` main `3a387087432870f53ea411ee30ca10ffd9afdc7e`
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
7b8ed4c72103d13d3de9e29c23b46517cd2bf55bb097f1ce2d920095578b8568  AirSIM-U30-Air-arm64.tar.gz
33f85ef3238b6398ad179cf086af5d4c31fd58879adce2bced17312c67aff093  AirSIM-U30-Air-amd64.tar.gz
7b815cbe1c344de1492ac93c163d6914fbbc5d1f3ad33019b4ce042020540242  Voxora-Testflight-Gateway-arm64.tar.gz
96fc81352815593758f30e1b3d3b18732afa21a5678f933122672d278c830cf4  Voxora-Testflight-Gateway-amd64.tar.gz
2db21eb8e7286fe8bbf6352e8187257c1c6c94d25b4a0580b02426ce9fe05747  airsim-cloud-u30air-v2-linux-arm
```

## 校验记录

- 构建机原生 Linux：`go vet -mod=vendor ./...` 通过；`go test -mod=vendor -race -count=1 ./...` 全部通过（14.7s）。
- 二进制 `version` 输出：`Voxora 3a387087432870f53ea411ee30ca10ffd9afdc7e (dev)`。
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

## 测试网关（TestFlight 通道）

与正式网关完全隔离：二进制 `/usr/bin/voxora-gateway-testflight`、init `/etc/init.d/voxora-testflight-gateway`、状态目录 `/etc/voxora-testflight/`、LuCI「Voxora 测试网关」。已有 V2 网关运行时测试网关拒绝启动，不要同时让两个服务控制同一实体 SIM。

```sh
tar -xzf Voxora-Testflight-Gateway-arm64.tar.gz -C /
# 首次登录（凭据文件 0600，勿放进命令行/历史）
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

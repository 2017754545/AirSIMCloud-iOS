# Voxora Linux 测试网关

此安装包用于已有本机电话、SIM 和 PCM 设备接口的 arm64 OpenWrt 网关。amd64 包用于同一接口协议的 Linux 测试环境。

安装前核对发布文件的 SHA-256 与签名。包内使用独立的 `/usr/bin/voxora-gateway-testflight`、`/etc/init.d/voxora-testflight-gateway` 和 `/etc/voxora-testflight/`，解包不会启动服务。已有 V2 网关运行时，测试网关拒绝启动；不要同时让两个服务控制同一实体 SIM。

## 首次登录

通过 SSH 在本机建立权限为 `0600` 的临时 JSON 文件，内容为 `username` 和 `password`。不要把密码放入命令行参数、截图或 shell 历史。

运行 `voxora-gateway-testflight request-code /绝对路径/临时文件.json`，验证码发送至账号绑定邮箱。将返回的 `email_challenge` 与收到的六位 `email_code` 加入同一私有 JSON，再运行 `voxora-gateway-testflight join-account /绝对路径/临时文件.json`。完成后删除该临时凭据文件。

首次登录使用邮箱验证码；后续 `voxora-gateway-testflight renew-code` 通过当前网关独立密钥签名直接重新获取加入码，不需要账号密码或邮箱验证码。`join-code` 可再次查看有效加入码。加入码保留前导零、五分钟有效，重新获取后旧码立即失效。

如果上次退出中断并留下旧账号的状态，首次登录会在验证邮箱代码前拒绝继续。先执行 `voxora-gateway-testflight logout` 完成清理，再加入新账号；旧账号队列与通话绑定不会被新账号复用。

在 iPhone 的「我的 → 设备状态」打开此待加入网关并确认，或输入六位加入码。服务端校验原租户、绑定设备、未消费申请和管理员权限。确认加入不会导入或信任任何端到端密钥。

## 设备密钥

使用可信离线渠道提供、与当前账号/iPhone/网关/成员完全对应的网关密钥文件。文件权限必须为 `0600`；运行 `voxora-gateway-testflight import-key /绝对路径/设备密钥.json`，并独立核对 iPhone 与网关两端指纹。密钥文件和私钥不得上传到云端、公共仓库或反馈截图。

测试网关对短信正文、通话音频密钥及语音信箱传输密钥执行端到端加密。缺失设备密钥、指纹不符、租户/设备/成员/通话绑定不符或密钥回退时拒绝操作，不回退到明文。

准备好后再手动启动测试网关：`/etc/init.d/voxora-testflight-gateway start`。LuCI 的「Voxora 测试网关」提供状态、加入码查看/重领与退出入口。它不修改旧服务的配置或更新入口。

`status` 不显示云端地址、签名密钥或端点私钥。`logout` 在本机空闲且云端确认撤销后停止测试服务并清除本次登录与设备密钥。保留显式撤销和密钥到期检查。

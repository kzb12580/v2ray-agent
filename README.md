# v2ray-agent (精简五协议版)

> **基于 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent) 修改**
> 原作者: [mack-a](https://github.com/mack-a) | 原项目遵循 AGPL-3.0 协议

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

精简五协议 VPS 一键代理脚本：**彻底移除 Nginx 运行时依赖**，只保留当下最稳、客户端兼容性最好的 5 个主力协议（含支持 Cloudflare 小黄云 / 优选 IP 的 `VMess+TLS+WS`）。

## 支持协议（`v3.7.6-lite`）

| 核心 | 支持协议 | 是否需要域名/证书 | 是否需要 Nginx |
|------|----------|-------------------|----------------|
| **sing-box**（推荐） | `3. VMess+WS`（默认 **CF Argo 临时隧道**，可选直连/CF小黄云）、`6. Hysteria2`、`7. VLESS+Reality+Vision`、`9. TUIC`、`13. AnyTLS` | 仅 `6 / 9 / 13` 及直连模式 `3` 需要 TLS 证书；Argo 临时隧道无需域名/证书/固定隧道 | ❌ 不需要 |
| **Xray-core** | `7. VLESS+Reality+Vision` | ❌ 不需要 | ❌ 不需要 |

> `3. VMess+WS` 默认使用 **Cloudflare Argo 临时隧道（`*.trycloudflare.com`）**，不配置固定隧道、无需域名和证书，仅监听 `127.0.0.1` 随机端口并在菜单 `10.CF Argo临时隧道管理` 提供完整 6 步验证（二进制 ELF/SHA256、源站 WS 握手、systemd 服务、临时域名格式、DNS 解析、公网 HTTPS/1.1 WS 握手）。如需直连/小黄云模式，可在安装时选择模式 `2`（自动优先 `2087/2053/2083/2096/8443/443`）。
> 已精简移除不常用、需要额外 Nginx/ALPN/伪装站配置或不稳定协议：`VLESS+TCP+TLS`、`VLESS+WS+TLS`、`Trojan+TLS`、`Trojan+gRPC`、`VLESS+gRPC`、`VLESS+Reality+gRPC`、`VLESS+Reality+XHTTP`、`Naive`、`VMess+HTTPUpgrade`。

## 快速开始

```bash
wget -P /root -N "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh" && chmod 700 /root/install.sh && /root/install.sh
```

安装完成后，随时输入 `vasma` 重新打开管理菜单。

### Docker 极简版（仅 Reality）

```bash
wget -P /root -N "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/shell/docker_reality.sh" && chmod 700 /root/docker_reality.sh && /root/docker_reality.sh
```

## 本次审查与优化（`v3.6.0-lite` ～ `v3.7.6-lite`）

### `v3.7.6-lite` 修复多协议添加用户篡改旧用户凭据 Bug
- **重大修复（`addUser` 覆盖原有用户 UUID 与 TUIC/AnyTLS 密码）**：
  - `readConfigHostPathUUID()` 原先按字典序取最后一个入站 `13_anytls_inbounds.json` 作为用户源，因 AnyTLS 仅有 `password` 无 `uuid`，添加新用户时会把旧用户的 `VMess / VLESS / Hysteria2 / TUIC` UUID 错误覆盖为 AnyTLS 密码；现优先从含 `uuid` 的入站读取用户列表。
  - `initSingBoxClients()` 为 `TUIC` / `AnyTLS` 保留已有用户密码，仅给新用户生成随机密码。

### `v3.7.5-lite` 修复多级子域名通配符误判与 Hysteria2 速率校验
- **重大修复（普通多级子域名证书被误判为通配符证书）**：`readAcmeTLS()` 与 `renewalTLS()` 中 `find -name "*.${dnsTLSDomain}.cer"` 将 `*` 当作通配符而非字面量，导致复用或续期 `cesi.kzb.kdns.fr` 时误触发 `--installcert -d "*.kzb.kdns.fr"` 失败 → 已改为精确匹配字面量 `"$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.cer"`。
- **修复 Hysteria2 速率非法输入写坏 JSON**：`initHysteria2Network()` 增加正整数校验，误输字符时自动回退默认 `100 / 50` Mbps。

### `v3.7.4-lite` 移除 `checkPortOpen()` 对 Nginx 的隐藏依赖
- **重大修复（直连 `VMess+TLS+WS` 在无 Nginx 环境下必败）**：原 `checkPortOpen()` 仍写入 `/etc/nginx/conf.d/checkPortOpen.conf` 并调用 Nginx，在无 Nginx 环境下直接报 `No such file or directory` 并退出安装 → 现已改为无 Nginx 时自动使用内置 `python3` 临时 HTTP 探针检测端口开放（兼容 IPv4/IPv6），回环受限时改为友好警告而不中断安装。
- **修复重复 `acme.sh` 续期定时任务**：`setupCertRenewalCron()` 检测到已存在 `acme.sh --cron` 任务时跳过重复写入。

### `v3.7.3-lite` 真实域名证书签发修复（`acme.sh` 2026 `ec-384`）
- **重大修复（证书签发必败）**：实测最新 `acme.sh` 已弃用并默认拒绝 `-k ec-256`（提示 `--keylength ec-256 is no longer recommended, please use ec-384 instead`）→ 统一升级 `install.sh`（5 处）、`shell/init_tls.sh` 与 `shell/install_en.sh`（2 处）为 `-k ec-384`，并在 `ci.yml` 新增防回归检查。
- **修复证书签发失败仍误跑 `--installcert`**：`selectAcmeInstallSSL()` 捕获并返回 `PIPESTATUS[0]`，仅在签发成功（`0` / `2`）后安装证书；同时修正非通配符 DNS API 模式的 `--installcert` 域名参数。

### `v3.7.2-lite` 真实用户 PTY 全流程模拟优化
- **严重修复（`添加用户` 静默失效）**：原 `addUser()` 调用的 `customUUID` / `customUserEmail` 函数已不存在，导致提示“添加完成”但用户列表未变 → 已补全并增加 UUID 正则校验与随机生成回退。
- **严重修复（`删除用户` 越界仍执行删除与重启）**：原 `removeUser()` 在输入非法/越界编号时仍继续 `jq del` 并重启核心 → 已改为严格校验 `1-N` 范围、至少保留 1 个用户、取消/异常直接退出不动配置。
- **消除主菜单 `find: Broken pipe`**：将 `checkWgetShowProgress()`、`handleHysteria()`、`portHoppingMenu()` 中的 `find | grep` 全部替换为 `command -v`。
- **交互与显示优化**：
  - `showInstallStatus()` 区分 `VMess+WS[Argo临时]`、`VMess+WS[Argo已停]` 与 `VMess+WS[TLS]`；
  - `customSingBoxInstall()` 进度编号改为连续无跳号（免证书模式 `1/6 ~ 6/6`）；
  - `installTools()` 增加 `apt update` 提示避免用户误判卡死；`cleanUp()` 仅在对方核心已安装时停止，减少无关输出；
  - `selectCoreInstall()` 同步文案 `VMess+WS[默认Argo临时隧道]`；`manageAccount()` 补充 `0.返回主菜单`。

### `v3.7.1-lite` 全新 Ubuntu 26.04.1 LTS 实机全量验证修复
- **重大修复（Xray `v26.12.22` Reality 公钥解析失败）**：实测最新 `xray x25519` 输出格式已变为 `Password (PublicKey):`（而非 `Password:`），导致 `initRealityKey()` 解析为空并引发 `empty "privateKey"` → 已兼容 `Password (PublicKey):` 并实测通过 `xray run -test`。
- **重大修复（Argo WS 探针 `HTTP 101000`）**：`curl -w '%{http_code}' ... || echo "000"` 在 WebSocket `101` 长连接达到 `--max-time` 超时（`rc=28`）后会把 `101` 与 `000` 拼成 `101000` 导致误判失败 → 改为 `|| true` 并在空值时回退 `000`（`ci.yml` 已加入防回归扫描）。
- **重大修复（Argo 临时域名 DNS 负缓存）**：刚拿到 `*.trycloudflare.com` 就查询本机 DNS 会触发 `systemd-resolved` NXDOMAIN 负缓存 → Step 4 增加等待日志 `Registered tunnel connection`，Step 6 优先通过 `dig @1.1.1.1` 查询并在系统 DNS 未同步时使用 `curl --resolve` 直连验证。
- **重大修复（`sing-box v1.14` `IPv4_out`/`IPv6_out` 缺 `dns.json` 启动崩溃）**：实测无 `dns.json` 时 `domain_resolver.server: "local"` 会直接报 `FATAL: domain resolver not found: local` → 新增 `_ensureSingBoxLocalDNS()` 自动补齐 `"tag": "local"`。
- **健壮性修复**：`installXray()` 缺失 `unzip` 时自动回退 `python3 zipfile` 并校验解压后二进制存在；`initXrayConfig()` 增加可执行二进制检查；将 `_readArgoState()` 提前至 `readConfigHostPathUUID()` 之前消除启动报错；默认随机用户名后缀由旧协议名 `VLESS_TCP/TLS_Vision` 清理为 `user`。

### `v3.7.0-lite` Argo 临时隧道（全链路验证）+ 全面清理与 CI
- **WS + CF Argo 临时隧道（默认免固定隧道）**：
  - 安装 `3. VMess+WS` 时默认启用 **CF Argo 临时隧道（Quick Tunnel）**，无需 Cloudflare 账号/固定隧道/域名/证书，仅在 `127.0.0.1` 随机端口监听明文 WS；单装协议 `3` 时自动跳过 `acme.sh` 与证书步骤。
  - **6 步全流程验证**：① `cloudflared` 架构检测 + ELF 头 + GitHub API SHA256 + `--version` 原子安装校验；② 本地 `sing-box` JSON、进程、端口监听与 HTTP/1.1 WebSocket 握手（`101`）；③ `v2ray-agent-argo` systemd 服务（强制 `--protocol http2` 避开 UDP 7844 受限）启动状态校验；④ 30s 轮询并正则校验 `*.trycloudflare.com`（排除 `api.trycloudflare.com`）；⑤ 状态文件落盘回读校验；⑥ 公网 DNS 解析与 `https://` HTTP/1.1 WS 握手复检。
  - 菜单 `10` 升级为 **`CF Argo临时隧道管理`**（启动/重启并验证、全面复检、查看临时域名与节点链接、查看日志、停止清理），`vmess://` / Clash Meta / sing-box 订阅自动绑定 `443` + `tls` + `Host` 头；卸载脚本同步清理 Argo 服务。
- **`sing-box v1.14` 分流/黑名单彻底现代化**：移除已废弃的 `downloadSingBoxGeositeDB()`（`geosite.db`）和 `"type": "block"` outbound，屏蔽规则统一迁移为 `"action": "reject"`，规则集继续使用 SagerNet `.srs` 二进制格式；黑名单查看增加文件存在性保护。
- **死代码与残留清理**：移除无调用者的 `updateRedirectNginxConf()`、`singBoxNginxConfig()`、主菜单占位项 `8.伪装站管理` / `12.添加新端口` 及对应 TODO 函数；清理 `readInstallType` / `readInstallProtocolType` / `readConfigHostPathUUID` / `showInstallStatus` / `initXrayClients` / `initSingBoxClients` / `addUser` / `removeUser` / `showAccounts` 中已精简协议（`0/1/2/4/5/8/12`）的死分支。
- **英文旧脚本与 CI**：清理 `shell/install_en.sh` 全部 4 处 `--no-check-certificate` 与 6 处旧上游 Raw URL；新增 `.github/workflows/ci.yml` 自动执行 LF/BOM 校验、`bash -n` 语法检查与核心回归红线扫描。

### `v3.6.3-lite` 全量复审修复（`sing-box v1.14` / `Xray v26` 兼容性）
- **重大修复（Xray v25/v26 Reality 密钥生成必崩）**：`initRealityKey()` 原先只匹配旧版 `Private key` / `Public key`，而 Xray v25/v26 输出为 `PrivateKey:` / `Password:`，会导致空密钥并**无限递归崩栈** → 现已同时兼容新旧两种标签并改为最多 3 次 `while` 循环。
- **重大修复（`sing-box v1.14` 移除字段）**：`addSingBoxOutbound()` 中已在 `sing-box 1.14.0` 移除的 `domain_strategy` 替换为 `domain_resolver: { "server": "local", "strategy": ... }`，并确保默认 `dns.json` 包含 `"tag": "local"`。
- **修复 Xray Reality 路由标签不匹配**：`07_VLESS_vision_reality_inbounds.json` 中 `inboundTag` 由 `dokodemo-in` 修正为实际的 `dokodemo-in-VLESSReality`。
- **修复 `initRealityMldsa65()` 空值报错**：`[ "$length" -gt 3500 ]` 增加数字校验防止空值报 `integer expression expected`。
- **清理残留死代码与小隐患**：移除 `showAccounts()` 中已删除的 `10_naive_inbounds.json` 与 `11_VMess_HTTPUpgrade_inbounds.json` 分支；修复 `allowPort()` 中 `firewall-cmd` 的 `grep -qw` 标点边界误判；`renewalTLS()` 改用跨 GNU/BusyBox 的 `stat -c %Y`；为 14 处 `rm` 补齐 `-f`；将 `shell/init_tls.sh` 的 `curl | sh` 改为先下载校验脚本头再执行。

### `v3.6.2-lite` 菜单 / 端口 / 证书 / 订阅 / 终端兼容全面修复
- **退格键乱码彻底修复**：移除开头强行覆盖终端按键的 `stty erase '\177'`（该行会破坏 FinalShell / PuTTY / Xshell 等发送 `^H` 的终端），并将全部交互 `read -r -p` 升级为 `read -r -e -p`（启用 GNU Readline，同时兼容 `^H`、`^?`、方向键和中文 UTF-8 退格），并按需自动补充 UTF-8 `LANG`。
- **端口生成与防火墙修复**：
  - `_gen_unique_port()` 改为同时检测 **TCP + UDP** 监听端口（含 `netstat` 回退与精确端口边界匹配），防止和 Hysteria2 / TUIC 等 UDP 协议冲突；
  - 修复 `initHysteriaPort()`、`initTuicPort()`、`initXrayRealityPort()` 输入非法端口时未清空变量导致的**无限递归死循环**，全部改为 `while` 循环 + `_gen_unique_port()` 自动避冲突；
  - 修复 `allowPort()` 中 `ufw` / `iptables` 子串误匹配（如 `208` 误匹配 `2087/tcp`）。
- **域名解析与证书申请修复**：
  - **重大 Bug**：修复 `checkDomainResolution()` 把三级/多级子域名截断成根域名去查询的问题（如 `node.example.com` 被错查为 `example.com`），改为查完整子域名并支持 `dig` / `getent` / `nslookup` 回退及多 A/AAAA 记录匹配；
  - `installTLS()` 改为先选证书模式（DNS API / standalone），仅在 80 端口 standalone 模式下校验直连 IP，并按当前域名精确检查自身证书（避免旧域名状态误跳过）；
  - `releasePort80()` 改用 `ss`/`lsof` 列出占用进程并**询问确认后再停止**，避免误杀线上 Caddy/Nginx/Docker；
  - `renewalTLS()` 补齐通配符证书 `--installcert` 分支、WARP 自动暂停/恢复与空 `certFile` 保护；`installCronTLS()` 兼容空 crontab；
  - 修复 `readAcmeTLS()` 未重置 `installedDNSAPIStatus` 与空域名通配符误判问题。
- **配置域名证书后自动升级/更新 HTTPS 订阅**：
  - 修复 `readNginxSubscribe()` 多行 `listen` 解析成两行损坏端口的 Bug；
  - 新增 `_findValidTLSDomain()`、`_writeSubscribeNginxConf()`（`nginx -t` 校验失败自动回滚）与 `autoUpgradeSubscribeTLS()`：后续无论何时申请/续期了域名证书，**订阅服务都会自动复用该域名证书升级为 HTTPS**（不再卡在旧 HTTP 或旧域名订阅）。
- **管理菜单稳健性**：`manageHysteria()` / `manageTuic()` 进入前自动刷新配置状态；主菜单增加无效选项提示。

### 严重 Bug 修复
- **行尾格式**：将全部 7 个 `.sh` 脚本由 Windows `CRLF` 转为标准 Unix `LF`，并新增 `.gitattributes` 防止以后再次损坏（原版在 Linux 上会直接报错 `/usr/bin/env: 'bash\r': No such file or directory`）。
- **SHA256 校验失效修复**：
  - `SagerNet/sing-box` 并不发布 `.dgst` 文件，原校验必然 404 阻断安装 → 改从 GitHub Release API `assets[].digest` 读取 `sha256:...`；
  - `XTLS/Xray-core` 的 `.dgst` 字段名为 `SHA2-256=` 而非 `SHA-256=`，原 grep 必然为空 → 优先读取 API `digest`，回退匹配 `SHA2?-256=`。
- **`RealiTLScanner` 架构修复**：原硬编码 `RealiTLScanner-linux-64` 在 `amd64` 与 `arm64` 上均 404 → 按 `uname -m` 动态选择 `RealiTLScanner-linux-amd64` / `RealiTLScanner-linux-arm64`。
- **安全与 SSL 校验**：清理残留的 4 处 `curl -k` 与 `--no-check-certificate`。
- **协议选择与自更新修复**：
  - 重写 `_normalizeProtocolSelection()` 修复 `selectCustomInstallType` 双逗号（`,7,,`）与错误正则 `^[0-7]+$`；
  - 修复 `installTools()` 中 `selectCustomInstallType == "7"` 因带逗号永远不匹配而误装 `acme.sh` 的问题；
  - `updateV2RayAgent()` 改为临时文件校验后原子 `mv` 替换，去除冲突的 `wget -c -N`；
  - 修复 `aliasInstall()` 检测 `作者:mack-a`（半角冒号）与菜单 `作者：mack-a`（全角冒号）不匹配的问题。
- **文件清理与卸载安全**：
  - 修复 `nginxBlog()` 中引号包裹通配符 `rm -rf "${nginxStaticPath}*"` 失效的 Bug，并将 `fodder/blog/unable/` 9 个压缩包（~36 MB）精简为仅保留 `html9.zip`（90 KB）；
  - 修复 `unInstall()` 误删系统 Nginx 与 `/etc/nginx/conf.d/sing*` 的风险，改为仅清理本脚本生成的配置，并补全 `/usr/bin/vasma` / `/usr/sbin/vasma` 清理。
  - 为入站配置清理统一补齐 `rm -f`。

## 致谢

感谢 [mack-a](https://github.com/mack-a) 开发的 [v2ray-agent](https://github.com/mack-a/v2ray-agent) 原项目。

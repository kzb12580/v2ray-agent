# v2ray-agent (精简五协议版)

> **基于 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent) 修改**
> 原作者: [mack-a](https://github.com/mack-a) | 原项目遵循 AGPL-3.0 协议

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

精简五协议 VPS 一键代理脚本：**彻底移除 Nginx 运行时依赖**，只保留当下最稳、客户端兼容性最好的 5 个主力协议（含支持 Cloudflare 小黄云 / 优选 IP 的 `VMess+TLS+WS`）。

## 支持协议（`v3.6.3-lite`）

| 核心 | 支持协议 | 是否需要域名/证书 | 是否需要 Nginx |
|------|----------|-------------------|----------------|
| **sing-box**（推荐） | `3. VMess+TLS+WS`（CF 可用）、`6. Hysteria2`、`7. VLESS+Reality+Vision`、`9. TUIC`、`13. AnyTLS` | 仅 `3 / 6 / 9 / 13` 需要 TLS 证书（`acme.sh --standalone` / DNS API 申请） | ❌ 不需要 |
| **Xray-core** | `7. VLESS+Reality+Vision` | ❌ 不需要 | ❌ 不需要 |

> `3. VMess+TLS+WS` 会优先自动分配 **Cloudflare 小黄云支持的 HTTPS/WSS 端口**（`2087 / 2053 / 2083 / 2096 / 8443 / 443`），开启 CF 代理时请将 SSL/TLS 模式设为 **Full** 或 **Full (strict)**。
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

## 本次审查与优化（`v3.6.0-lite` ～ `v3.6.3-lite`）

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

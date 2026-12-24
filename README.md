# v2ray-agent (精简五协议版)

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

精简五协议 VPS 一键代理脚本：**默认自签证书 + CF Argo 临时隧道**，无需域名、无需 Token、无需 Nginx，选 `1 -> 2` 一路回车即可安装全部 5 个协议；同时支持随时切换 **ACME 正式域名证书** 与可选 **Argo 固定隧道（与临时隧道可共存）**。

## 安装与日常使用

### 一键拉取并启动（推荐 `curl`）

```bash
curl -fsSL "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh" -o /root/install.sh && chmod 700 /root/install.sh && /root/install.sh
```

### 备选（`wget`）

```bash
wget -qO /root/install.sh "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh" && chmod 700 /root/install.sh && /root/install.sh
```

### 退出后重新打开脚本

```bash
vasma
```

> 若输入 `vasma` 提示找不到命令，可直接执行：
> ```bash
> bash /etc/v2ray-agent/install.sh
> ```

### 查看代理节点（无需安装 Nginx）

- 进入菜单后选择 **`7.用户管理` → `1.查看账号`**，直接查看各协议节点链接（**不需要选 `2.查看订阅`**，该项仅在需要 HTTP/HTTPS 在线订阅服务时才会按需安装 Nginx）。
- 本地生成的聚合节点文件也会保存在：
  - 通用链接：`/etc/v2ray-agent/subscribe_local/default/`
  - Clash/Mihomo：`/etc/v2ray-agent/subscribe_local/clashMeta/`
  - sing-box：`/etc/v2ray-agent/subscribe_local/sing-box/`

### 常用菜单

- `1.安装` → `2.sing-box`：一路回车即装（默认自签证书 + Argo 临时隧道）
- `7.用户管理`：查看账号（`1`）、添加/删除用户（`4`/`5`）
- `9.证书管理（自签/ACME切换）`：自签证书与 ACME 正式域名证书随时一键互切，自动重载 `sing-box` 并更新客户端 `insecure` 参数
- `10.CF Argo隧道管理（临时/固定）`：独立启停与全链路验证临时隧道 / 固定隧道（可共存）
- `17.更新脚本` / `20.卸载脚本`

### Docker 极简版（仅 VLESS+Reality+Vision）

```bash
curl -fsSL "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/shell/docker_reality.sh" -o /root/docker_reality.sh && chmod 700 /root/docker_reality.sh && /root/docker_reality.sh
```

## 支持协议说明

| 核心 | 协议 | 传输方式 | 证书 / 域名要求 | 说明 |
|------|------|----------|-----------------|------|
| **sing-box**（推荐） | `3. VMess+WS` | TCP / WSS | 默认不需要（可选） | 默认走 **CF Argo 临时隧道**（`*.trycloudflare.com`，免 Token/域名/证书）；可选 **CF Argo 固定隧道**（需 Token + 固定域名，与临时隧道可共存）或 **直连 / CF 小黄云 TLS**（自动优先 `2087 / 2053 / 2083 / 2096 / 8443 / 443`） |
| **sing-box** | `6. Hysteria2` | UDP / QUIC | 自签默认（可切 ACME） | 自签模式自动生成 `www.bing.com` EC 证书并写入 `insecure=1`；切 ACME 后自动改为严格校验 |
| **sing-box** | `7. VLESS+Reality+Vision` | TCP | 不需要 | 免域名免证书，开箱即用 |
| **sing-box** | `9. TUIC` | UDP / QUIC | 自签默认（可切 ACME） | 支持 `bbr` / `cubic` / `new_reno` 拥塞控制，随证书模式自动切换 `allow_insecure` |
| **sing-box** | `13. AnyTLS` | TCP / TLS | 自签默认（可切 ACME） | 轻量 TLS 协议，客户端兼容性好，随证书模式自动切换 `insecure` |
| **Xray-core** | `7. VLESS+Reality+Vision` | TCP | 不需要 | 精简单协议模式 |

## 开源许可与致谢

本项目基于 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent)（原作者 [mack-a](https://github.com/mack-a)）修改，双证书与双隧道交互思路参考了 `sing-box-yg`，继续遵循 **AGPL-3.0** 协议开源。

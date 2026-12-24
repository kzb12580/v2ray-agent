# v2ray-agent (精简五协议版)

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

精简五协议 VPS 一键代理脚本，核心协议**无需 Nginx 依赖**，只保留稳定、客户端兼容性好的常用协议。

## 安装方式

### 一键拉取并启动（推荐 `curl`）

```bash
curl -fsSL "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh" -o /root/install.sh && chmod 700 /root/install.sh && /root/install.sh
```

### 备选（`wget`）

```bash
wget -qO /root/install.sh "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/install.sh" && chmod 700 /root/install.sh && /root/install.sh
```

安装完成后，随时输入 `vasma` 重新打开管理菜单（更新脚本选菜单 `17`，卸载选菜单 `20`）。

### Docker 极简版（仅 VLESS+Reality+Vision）

```bash
curl -fsSL "https://raw.githubusercontent.com/kzb12580/v2ray-agent/master/shell/docker_reality.sh" -o /root/docker_reality.sh && chmod 700 /root/docker_reality.sh && /root/docker_reality.sh
```

## 支持协议说明

| 核心 | 协议 | 传输方式 | 是否需要域名/证书 | 说明 |
|------|------|----------|-------------------|------|
| **sing-box**（推荐） | `3. VMess+WS` | TCP / WSS | 默认不需要（可选需要） | 默认走 **CF Argo 临时隧道**（`*.trycloudflare.com`，免固定隧道/域名/证书，仅监听 `127.0.0.1`）；也可切换为**直连 / CF 小黄云**模式（自动优先 `2087 / 2053 / 2083 / 2096 / 8443 / 443`，开启小黄云时 CF SSL/TLS 设为 `Full` 或 `Full (strict)`） |
| **sing-box** | `6. Hysteria2` | UDP / QUIC | 需要 | 适合丢包或高延迟链路，证书通过 `acme.sh`（`ec-384`）自动申请与续期 |
| **sing-box** | `7. VLESS+Reality+Vision` | TCP | 不需要 | 免域名免证书，开箱即用 |
| **sing-box** | `9. TUIC` | UDP / QUIC | 需要 | 支持 `bbr` / `cubic` / `new_reno` 拥塞控制 |
| **sing-box** | `13. AnyTLS` | TCP / TLS | 需要 | 轻量 TLS 协议，客户端兼容性好 |
| **Xray-core** | `7. VLESS+Reality+Vision` | TCP | 不需要 | 精简单协议模式 |

> Argo 临时隧道可在主菜单 `10.CF Argo临时隧道管理` 中启动/重启、全链路验证、查看临时域名与日志或停止清理；重启 VPS 或隧道服务后会分配新的 `*.trycloudflare.com` 临时域名，重新查看账号（`7 -> 1` 或 `10 -> 3`）即可获取最新链接。

## 开源许可与致谢

本项目基于 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent)（原作者 [mack-a](https://github.com/mack-a)）修改，继续遵循 **AGPL-3.0** 协议开源。

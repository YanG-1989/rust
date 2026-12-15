<div align="center">

**[中文](#-smt) | [English](#-smt-1)**

</div>

<div align="center">

# 📺 smt

**直播流代理 · 一键部署**

上游 UDP 隧道转本地 HTTP/HLS · 多 TID 自愈 · 频道表热启动

![arch](https://img.shields.io/badge/arch-amd64%20%7C%20arm64%20%7C%20armv7-blue)
![systemd](https://img.shields.io/badge/service-systemd-green)
![panel](https://img.shields.io/badge/panel-Web%20UI-orange)

</div>

---

## 🚀 安装

自动识别 CPU 架构（amd64 / arm64 / armv7），装到 `/opt/smt`，systemd 常驻 + 开机自启（Alpine 走 OpenRC），二进制软链到 `PATH`，全局可用 `smt.sh` 管理菜单。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/YanG-1989/rust/main/SMT/smt.sh)
```

装好后：

1. 打开 `http://服务器IP:11989/tid`，添加你的 TID（可添加多个）；
2. 回到首页刷新频道列表；
3. 把 `http://服务器IP:11989/smt.m3u` 填进播放器即可。

> 不同 TID 在上游的权限不同，拿到的频道数量也不同。建议只保留有效的 TID；存了多个时，程序会自动避开失效的那个，不会乱切。

---

## 🎛️ 页面

| 地址 | 作用 |
| :-- | :-- |
| `http://服务器IP:11989/` | 首页：频道列表与刷新 |
| `http://服务器IP:11989/tid` | TID 管理：添加 / 删除 / 切换生效 TID |
| `http://服务器IP:11989/smt.m3u` | M3U 播放列表 |
| `http://服务器IP:11989/smt/<频道ID>` | 单频道播放地址（列表里已生成好） |

---

## 🧰 常用命令

| 命令 | 作用 |
| :-- | :-- |
| `smt.sh` | 打开管理菜单 |
| `smt.sh install` / `update` | 安装 / 更新到最新版 |
| `smt.sh start` / `stop` / `restart` | 启停服务 |
| `smt.sh status` | 状态与访问地址 |
| `smt.sh logs` | 查看最近日志 |
| `smt.sh uninstall` | 卸载（保留 TID 与频道缓存数据） |

---

## ✨ 功能特性

- **多 TID 自愈**：正常 TID 一直用着不乱切；取流被上游拒绝（403）时只为本次请求试另一个 TID，成功才切换，失效 TID 不会拖垮全台。
- **频道表热启动**：频道表落盘缓存，重启后列表立刻可用，后台再刷新，不用等上游拉完。
- **刷新不丢数据**：逐分类串行拉取（避开上游限流），拉到即合并，失败分类保留旧数据；上游间歇回空会自动复核，不误判 TID 失效。
- **多节点容错**：每频道多备用节点，播放列表与切片都逐节点尝试，节点挂了自动换。
- **一键部署**：amd64 / arm64 / armv7，musl 静态二进制，systemd / OpenRC 常驻。

---

<div align="center">
<sub>放行提醒：需在防火墙 / 云安全组开放 <b>TCP 11989</b>。TID 是你的设备凭据，不要分享给别人；本项目不内置任何 TID。</sub>
</div>

---

<div align="center">

# 📺 smt

**Live Stream Proxy · One-Click Deployment**

Upstream UDP tunnel to local HTTP/HLS · Multi-TID self-healing · Hot-start channel cache

![arch](https://img.shields.io/badge/arch-amd64%20%7C%20arm64%20%7C%20armv7-blue)
![systemd](https://img.shields.io/badge/service-systemd-green)
![panel](https://img.shields.io/badge/panel-Web%20UI-orange)

</div>

---

## 🚀 Installation

Auto-detects CPU architecture (amd64 / arm64 / armv7), installs to `/opt/smt`, runs as a systemd service with auto-start on boot (OpenRC on Alpine), and links the binary into `PATH` with a global `smt.sh` management menu.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/YanG-1989/rust/main/SMT/smt.sh)
```

After installation:

1. Open `http://ServerIP:11989/tid` and add your TID (multiple TIDs supported);
2. Go back to the home page and refresh the channel list;
3. Put `http://ServerIP:11989/smt.m3u` into your player.

> Different TIDs have different entitlements upstream and return different channel sets. Keep only valid TIDs; with multiple TIDs the program automatically avoids a dead one instead of switching randomly.

---

## 🎛️ Pages

| URL | Description |
| :-- | :-- |
| `http://ServerIP:11989/` | Home: channel list and refresh |
| `http://ServerIP:11989/tid` | TID management: add / remove / switch active TID |
| `http://ServerIP:11989/smt.m3u` | M3U playlist |
| `http://ServerIP:11989/smt/<channel-id>` | Per-channel playback URL (already in the playlist) |

---

## 🧰 Common Commands

| Command | Description |
| :-- | :-- |
| `smt.sh` | Open management menu |
| `smt.sh install` / `update` | Install / update to latest |
| `smt.sh start` / `stop` / `restart` | Control the service |
| `smt.sh status` | Status and access URLs |
| `smt.sh logs` | Recent logs |
| `smt.sh uninstall` | Uninstall (keeps TID and channel cache data) |

---

## ✨ Features

- **Multi-TID self-healing**: a working TID is kept in use; on upstream rejection (403) only that request tries another TID, switching only on success — a dead TID never takes all channels down.
- **Hot-start channel cache**: the channel table is persisted to disk, so the playlist is available immediately after restart while refresh runs in the background.
- **Lossless refresh**: categories are fetched serially (avoiding upstream rate limits), merged incrementally, and failed categories keep their old data; intermittent empty responses are rechecked instead of misjudging a TID as dead.
- **Multi-node failover**: multiple backup nodes per channel for both playlists and segments.
- **One-click deployment**: amd64 / arm64 / armv7, static musl binaries, systemd / OpenRC service.

---

<div align="center">
<sub>Firewall reminder: open <b>TCP 11989</b> in your firewall / cloud security group. Your TID is a device credential — do not share it. This project ships with no built-in TID.</sub>
</div>

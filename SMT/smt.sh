#!/usr/bin/env bash
#
#  smt · 一键安装 / 管理脚本
#  --------------------------------------------------------------------
#  · 自动识别 CPU 架构 (amd64 / arm64 / armv7)，从 GitHub 下载编译好的二进制
#  · 下载旁有同名 .sha256 校验文件时强制验 SHA-256，验不过不安装
#  · 安装到 /opt/smt，systemd 常驻 + 开机自启（Alpine 走 OpenRC）
#  · 内置：安装 / 更新 / 卸载 / 启停 / 状态 / 日志 / 查看地址
#

set -uo pipefail

VERSION="1.0.0"

# ============================================================
#  ★ 下载地址（与仓库布局一致）★
# ============================================================
#   SMT/smt-linux-amd64
#   SMT/smt-linux-arm64
#   SMT/smt-linux-armv7
SMT_URL="${SMT_URL:-https://raw.githubusercontent.com/YanG-1989/rust/main/SMT/smt-linux-{arch}}"
SELF_URL="${SMT_SELF_URL:-https://raw.githubusercontent.com/YanG-1989/rust/main/SMT/smt.sh}"
# ============================================================

APP_DIR="/opt/smt"
BIN="$APP_DIR/smt"
SERVICE_NAME="smt"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
OPENRC_FILE="/etc/init.d/${SERVICE_NAME}"
CLI_LINK="/usr/local/bin/smt"
SCRIPT_LINK="/usr/local/bin/smt.sh"
PORT=11989

RED='\033[0;31m'; GRN='\033[0;32m'; YEL='\033[1;33m'; BLU='\033[0;36m'
DIM='\033[2m'; NC='\033[0m'
[ -t 1 ] || { RED=''; GRN=''; YEL=''; BLU=''; DIM=''; NC=''; }
info() { echo -e "${GRN}[✓]${NC} $*"; }
warn() { echo -e "${YEL}[!]${NC} $*"; }
err()  { echo -e "${RED}[✗]${NC} $*" >&2; }
step() { echo -e "${BLU}==>${NC} $*"; }

# ============================================================
#  远程执行自举
# ============================================================
self_path() {
    local s="${BASH_SOURCE[0]}" d
    while [ -L "$s" ]; do
        d="$(cd -P "$(dirname "$s")" && pwd)"; s="$(readlink "$s")"
        [[ "$s" != /* ]] && s="$d/$s"
    done
    echo "$(cd -P "$(dirname "$s")" && pwd)/$(basename "$s")"
}

bootstrap_if_remote() {
    local src="${BASH_SOURCE[0]}"
    case "$src" in
        /dev/fd/*|/proc/self/fd/*|-|"") ;;
        *) [ -f "$src" ] && return 0 ;;
    esac
    [ "${SMT_BOOTSTRAPPED:-}" = "1" ] && return 0
    local tmp
    tmp="$(mktemp /tmp/smt.XXXXXX)" || { err "无法创建临时文件"; exit 1; }
    step "远程模式：抓取脚本到 $tmp"
    if ! curl -fsSL "$SELF_URL" -o "$tmp" 2>/dev/null; then
        rm -f "$tmp"; err "下载脚本失败: $SELF_URL"; exit 1
    fi
    local ssz; ssz="$(wc -c < "$tmp" 2>/dev/null | tr -d ' ')"
    if [ "${ssz:-0}" -lt 5000 ]; then
        rm -f "$tmp"; err "下载到的脚本只有 ${ssz:-0} 字节，不完整，已丢弃"; exit 1
    fi
    head -1 "$tmp" | grep -q '^#!' || { rm -f "$tmp"; err "下载到的不是脚本"; exit 1; }
    chmod +x "$tmp"
    export SMT_BOOTSTRAPPED=1
    exec bash "$tmp" "$@"
}
bootstrap_if_remote "$@"

if [ ! -t 0 ] && (exec < /dev/tty) 2>/dev/null; then
    exec < /dev/tty
fi
SELF="$(self_path)"

# ============================================================
#  通用工具
# ============================================================
has_systemd() { [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; }
has_openrc()  { command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1; }
file_size() { wc -c < "$1" 2>/dev/null | tr -d ' '; }
looks_like_elf() {
    local magic; magic="$(od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n')"
    [ "$magic" = "7f454c46" ]
}
is_installed() { [ -x "$BIN" ] && looks_like_elf "$BIN" && [ "$(file_size "$BIN")" -ge 1048576 ]; }

need_root() {
    [ "$(id -u)" -eq 0 ] && return 0
    command -v sudo >/dev/null 2>&1 || { err "请用 root 运行"; return 1; }
    warn "需要 root 权限，sudo 重新执行 ..."
    exec sudo -E bash "$SELF" "$@"
}

fetch() { # url outfile
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$1" -o "$2"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$2" "$1"
    else
        err "系统里既没有 curl 也没有 wget"; return 1
    fi
}

detect_arch() {
    local m; m="$(uname -m)"
    case "$m" in
        x86_64|amd64)   echo "amd64" ;;
        aarch64|arm64)  echo "arm64" ;;
        armv7l|armv7)   echo "armv7" ;;
        *) err "不支持的架构: $m（支持 amd64 / arm64 / armv7）"; return 1 ;;
    esac
}

verify_checksum() { # file url
    local f="$1" sumurl="$2.sha256" sumfile expect actual
    sumfile="$(mktemp /tmp/smt.sum.XXXXXX)" || { warn "无法创建临时文件，跳过 SHA-256 校验"; return 0; }
    if ! fetch "$sumurl" "$sumfile" 2>/dev/null; then
        rm -f "$sumfile"; warn "未找到校验文件，跳过 SHA-256 校验"; return 0
    fi
    expect="$(awk 'NR==1{print $1}' "$sumfile" | tr -d ' \r\n' | tr 'A-F' 'a-f')"
    rm -f "$sumfile"
    if ! [[ "$expect" =~ ^[0-9a-f]{64}$ ]]; then
        warn "校验文件内容异常，跳过 SHA-256 校验"; return 0
    fi
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "$f" | awk '{print $1}')"
    elif command -v shasum >/dev/null 2>&1; then
        actual="$(shasum -a 256 "$f" | awk '{print $1}')"
    else
        warn "没有 sha256sum / shasum，跳过 SHA-256 校验"; return 0
    fi
    if [ "$actual" != "$expect" ]; then
        err "SHA-256 校验不通过，已中止。期望 $expect，实际 $actual"; return 1
    fi
    info "SHA-256 校验通过"
}

public_ip() {
    local ip src
    for src in "https://api.ipify.org" "https://ipv4.icanhazip.com" "https://ip.sb"; do
        ip="$(curl -fsL --max-time 5 "$src" 2>/dev/null | tr -d ' \r\n')"
        [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && { echo "$ip"; return 0; }
    done
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K[0-9.]+' | head -1)"
    [ -n "$ip" ] && { echo "$ip"; return 0; }
    echo "服务器IP"
}

# ============================================================
#  服务管理
# ============================================================
write_service() {
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=smt live stream proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$APP_DIR
ExecStart=$BIN
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

write_openrc() {
    cat > "$OPENRC_FILE" <<EOF
#!/sbin/openrc-run
name="smt"
description="smt live stream proxy"
command="$BIN"
command_background=true
directory="$APP_DIR"
pidfile="/run/smt.pid"
output_log="/var/log/smt.log"
error_log="/var/log/smt.log"
respawn_delay=3
respawn_max=0
EOF
    chmod +x "$OPENRC_FILE"
}

svc_write_and_enable() {
    if has_systemd; then
        write_service
        systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
    elif has_openrc; then
        write_openrc
        rc-update add "$SERVICE_NAME" default >/dev/null 2>&1
    else
        warn "未检测到 systemd / OpenRC，需手动运行 $BIN"
    fi
}

svc_do() { # start|stop|restart
    if has_systemd && [ -f "$SERVICE_FILE" ]; then
        systemctl "$1" "$SERVICE_NAME"
    elif has_openrc && [ -f "$OPENRC_FILE" ]; then
        rc-service "$SERVICE_NAME" "$1"
    else
        return 2
    fi
}

svc_active() {
    if has_systemd && [ -f "$SERVICE_FILE" ]; then
        systemctl is-active --quiet "$SERVICE_NAME"
    elif has_openrc && [ -f "$OPENRC_FILE" ]; then
        rc-service "$SERVICE_NAME" status >/dev/null 2>&1
    else
        return 1
    fi
}

show_info() {
    local ip; ip="$(public_ip)"
    echo
    echo -e "  ${GRN}smt 已就绪${NC}"
    echo -e "  首页 / TID 管理 : ${BLU}http://${ip}:${PORT}/${NC}  （TID 在 /tid 页添加）"
    echo -e "  播放列表        : ${BLU}http://${ip}:${PORT}/smt.m3u${NC}"
    echo -e "  安装目录        : $APP_DIR"
    echo -e "  ${DIM}首次使用先打开 /tid 页添加你的 TID，再刷新频道列表。${NC}"
    echo -e "  ${DIM}防火墙 / 安全组需放行 TCP ${PORT}。${NC}"
    echo
}

# ============================================================
#  安装 / 更新 / 卸载
# ============================================================
cmd_install() {
    need_root "$@"
    local arch url tmp
    arch="$(detect_arch)" || return 1
    url="${SMT_URL//\{arch\}/$arch}"
    step "架构 $arch，下载 $url"
    tmp="$(mktemp /tmp/smt.bin.XXXXXX)" || return 1
    if ! fetch "$url" "$tmp"; then
        rm -f "$tmp"; err "下载失败: $url"; return 1
    fi
    if ! looks_like_elf "$tmp" || [ "$(file_size "$tmp")" -lt 1048576 ]; then
        rm -f "$tmp"; err "下载到的不是有效的二进制（体积或格式不对），已丢弃"; return 1
    fi
    verify_checksum "$tmp" "$url" || { rm -f "$tmp"; return 1; }

    mkdir -p "$APP_DIR"
    svc_do stop >/dev/null 2>&1 || true
    install -m 755 "$tmp" "$BIN"
    rm -f "$tmp"
    ln -sf "$BIN" "$CLI_LINK"
    if [ -f "$SELF" ]; then
        install -m 755 "$SELF" "$APP_DIR/smt.sh" 2>/dev/null || true
        ln -sf "$APP_DIR/smt.sh" "$SCRIPT_LINK"
    fi
    svc_write_and_enable
    svc_do restart || svc_do start || true
    sleep 2
    if svc_active; then
        info "服务已启动"
    else
        warn "服务未确认启动，查看日志: smt.sh logs"
    fi
    show_info
}

cmd_uninstall() {
    need_root "$@"
    local c; read -r -p "确认卸载 smt（保留 $APP_DIR 里的 TID 与频道缓存）? [y/N] " c
    [[ "$c" =~ ^[Yy]$ ]] || { warn "已取消"; return 1; }
    svc_do stop >/dev/null 2>&1 || true
    if has_systemd; then
        systemctl disable "$SERVICE_NAME" >/dev/null 2>&1 || true
        rm -f "$SERVICE_FILE"; systemctl daemon-reload
    fi
    if has_openrc; then
        rc-update del "$SERVICE_NAME" default >/dev/null 2>&1 || true
        rm -f "$OPENRC_FILE"
    fi
    rm -f "$BIN" "$CLI_LINK" "$SCRIPT_LINK"
    info "已卸载（数据保留在 $APP_DIR，彻底删除请手动 rm -rf $APP_DIR）"
}

cmd_status() {
    if is_installed; then info "已安装: $BIN"; else warn "未安装"; fi
    if svc_active; then info "服务运行中"; else warn "服务未运行"; fi
    show_info
}

cmd_logs() {
    if has_systemd && [ -f "$SERVICE_FILE" ]; then
        journalctl -u "$SERVICE_NAME" -n 100 --no-pager
    elif [ -f /var/log/smt.log ]; then
        tail -n 100 /var/log/smt.log
    else
        err "没有可查看的日志"
    fi
}

# ============================================================
#  菜单
# ============================================================
menu() {
    while true; do
        echo
        echo -e "${BLU}=============================================${NC}"
        echo -e "  ${GRN}smt 管理菜单${NC}  ${DIM}v${VERSION}${NC}"
        if is_installed; then
            svc_active && echo -e "  状态: ${GRN}运行中${NC}" || echo -e "  状态: ${YEL}已安装，未运行${NC}"
        else
            echo -e "  状态: ${YEL}未安装${NC}"
        fi
        echo -e "${BLU}---------------------------------------------${NC}"
        echo "  1) 安装 / 更新"
        echo "  2) 启动"
        echo "  3) 停止"
        echo "  4) 重启"
        echo "  5) 状态与地址"
        echo "  6) 查看日志"
        echo "  7) 卸载"
        echo "  0) 退出"
        local c; read -r -p "请选择: " c
        case "$c" in
            1) cmd_install ;;
            2) need_root; svc_do start && info "已启动" ;;
            3) need_root; svc_do stop && info "已停止" ;;
            4) need_root; svc_do restart && info "已重启" ;;
            5) cmd_status ;;
            6) cmd_logs ;;
            7) cmd_uninstall ;;
            0|"") break ;;
            *) warn "无效选择" ;;
        esac
    done
}

case "${1:-}" in
    install|update) cmd_install "$@" ;;
    uninstall)      cmd_uninstall "$@" ;;
    start)          need_root "$@"; svc_do start ;;
    stop)           need_root "$@"; svc_do stop ;;
    restart)        need_root "$@"; svc_do restart ;;
    status)         cmd_status ;;
    logs)           cmd_logs ;;
    "")             if is_installed; then menu; else cmd_install; fi ;;
    *)              err "未知命令: $1（install|update|uninstall|start|stop|restart|status|logs）"; exit 1 ;;
esac

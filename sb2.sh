#!/usr/bin/env bash
# sb2 - 轻量 sing-box (Vless) + Naive + Cloudflare Argo 管理脚本
# Author: flyto23
# License: GPL-3.0

SB_VER="v1.1.0"
SB_REPO="flyto23/sb2"
SB_RAW="https://raw.githubusercontent.com/${SB_REPO}/main/sb2.sh"
SB_API="https://api.github.com/repos/${SB_REPO}/contents/sb2.sh?ref=main"
SB_CORE_FALLBACK="v1.14.9"

SB_DIR="${SB_DIR:-/etc/sb2}"
SB_CORE="$SB_DIR/bin/sing-box"
SB_CADDY="$SB_DIR/bin/caddy"
SB_CONFIG="$SB_DIR/config.json"
SB_META="$SB_DIR/meta.conf"
SB_LINKS="$SB_DIR/links.txt"
SB_CLASH="$SB_DIR/clash.yaml"
SB_THRONE="$SB_DIR/throne.json"
SB_CLIENT="$SB_DIR/sing-box.json"
SB_CADDYFILE="$SB_DIR/Caddyfile"
SB_WWW="$SB_DIR/www"
SB_LOG="$SB_DIR/log"
SB_BIN="/usr/local/bin/sb2"
SB_SERVICE="sb2"
SB_NAIVE_SERVICE="sb2-naive"
SB_ARGO_SERVICE="sb2-argo"
SB_ARGO_NODE_SERVICE="sb2-argo-node"

ARGO_BIN="$SB_DIR/bin/cloudflared"
ARGO_CFG="$SB_DIR/argo.yml"
ARGO_LOG="$SB_LOG/argo.log"
ARGO_PID="$SB_DIR/argo.pid"
ARGO_NODE_CONFIG="$SB_DIR/argo-node.json"
ARGO_LINKS="$SB_DIR/argo-links.txt"

VLESS_PORT=55201
NAIVE_PORT=55301
REALITY_SNI="www.microsoft.com"
VLESS_INSTALLED=1
NAIVE_DOMAIN=""
NAIVE_USER=""
NAIVE_PASS=""
NAIVE_INSTALLED=0
VLESS_UUID=""
REALITY_PVK=""
REALITY_PBK=""
IPV4=""
IPV6=""
V4_COUNTRY=""
V6_COUNTRY=""
ARGO_NODE_PORT=""
ARGO_NODE_PROTOCOL=""
ARGO_NODE_UUID=""
ARGO_NODE_PATH=""
ARGO_IP_VERSION="4"
ARGO_QUICK_HOST=""
ARGO_DOMAIN=""

CADDY_NAIVE_URL="https://github.com/klzgrad/forwardproxy/releases/download/v2.11.7-naive2/caddy-forwardproxy-naive.tar.xz"

if [[ -t 1 ]]; then
    C_RED=$'\033[31m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_CYAN=$'\033[36m'
    C_GREY=$'\033[90m'
    C_BOLD=$'\033[1m'
    C_END=$'\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_CYAN='' C_GREY='' C_BOLD='' C_END=''
fi

err() {
    echo -e "${C_RED}错误:${C_END} $*" >&2
    exit 1
}

info() { echo -e "${C_CYAN}$*${C_END}"; }
ok() { echo -e "${C_GREEN}$*${C_END}"; }
warn() { echo -e "${C_YELLOW}$*${C_END}"; }

pause() {
    echo
    read -rp "按回车继续..." _
}

clear_screen() {
    [[ -t 1 ]] && clear 2>/dev/null
    return 0
}

confirm() {
    local a
    read -rp "$1 [y/N]: " a
    [[ $a == [yY] || $a == yes ]]
}

check_root() {
    [[ ${EUID:-$(id -u)} -eq 0 ]] || err "请使用 root 运行"
}

# ---------------------------------------------------------------- 交互
read_tty() {
    local prompt="$1" out=""
    if [[ -r /dev/tty ]]; then
        printf '%s' "$prompt" >/dev/tty
        IFS= read -r out </dev/tty || true
    elif [[ -t 0 ]]; then
        printf '%s' "$prompt" >&2
        IFS= read -r out || true
    fi
    printf '%s' "$out"
}

tty_print() {
    printf '%s\n' "$*" >/dev/tty 2>/dev/null || printf '%s\n' "$*" >&2
}

tty_red() {
    local msg="${C_RED}$*${C_END}"
    printf '%b\n' "$msg" >/dev/tty 2>/dev/null || printf '%b\n' "$msg" >&2
}

need_tty() {
    [[ -r /dev/tty || -t 0 ]] || err "需要交互终端，请下载脚本后执行：bash sb2.sh"
}

ask() {
    local input def="${2:-}"
    input=$(read_tty "$1${def:+ [$def]}: ")
    if [[ -z $input && -n $def ]]; then
        tty_print "  → 已采用默认值：$def"
    fi
    printf '%s' "${input:-$def}"
}

ask_port() {
    local label=$1 def=$2 other=${3:-} p
    while :; do
        p=$(ask "$label" "$def")
        if ! valid_port "$p"; then
            tty_red "  端口无效（1-65535）"
            continue
        fi
        p=$((10#$p))
        if [[ $p == 80 ]]; then
            tty_red "  80 端口需保留给证书申请，请换一个"
        elif [[ -n $other && $p == "$other" ]]; then
            tty_red "  端口不能与其他协议相同"
        elif port_listening tcp "$p"; then
            tty_red "  端口 $p 已被占用"
        else
            printf '%s' "$p"
            return 0
        fi
    done
}

ask_domain() {
    local v
    while :; do
        v=$(ask "$1" "$2")
        if [[ -z $v ]]; then
            tty_red "  域名不能为空"
            continue
        fi
        v="${v#http://}"
        v="${v#https://}"
        v="${v%%/*}"
        if valid_domain "$v"; then
            printf '%s' "$v"
            return 0
        fi
        tty_red "  请输入有效域名，例如 example.com"
    done
}

ask_user() {
    local v
    while :; do
        v=$(ask "$1" "$2")
        if [[ $v =~ ^[A-Za-z0-9_.@-]{1,64}$ ]]; then
            printf '%s' "$v"
            return 0
        fi
        tty_red "  用户名仅支持字母、数字、_ . @ -（1-64 位）"
    done
}

ask_pass() {
    local v
    while :; do
        v=$(ask "$1" "$2")
        if [[ ${#v} -ge 6 && ${#v} -le 128 && $v != *$'\n'* && $v != *$'\r'* ]]; then
            printf '%s' "$v"
            return 0
        fi
        tty_red "  密码需为 6-128 位且不能包含换行"
    done
}

# ---------------------------------------------------------------- 基础环境
detect_pm() {
    PM=""
    local c
    for c in apt-get dnf yum zypper apk; do
        if command -v "$c" >/dev/null 2>&1; then
            PM=$c
            break
        fi
    done
}

pkg_install() {
    [[ $PM ]] || err "未找到可用的包管理器"
    case $PM in
    apt-get)
        apt-get update -qq >/dev/null 2>&1
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$@" >/dev/null 2>&1
        ;;
    dnf | yum)
        "$PM" install -y "$@" >/dev/null 2>&1
        ;;
    zypper)
        zypper --non-interactive install -y "$@" >/dev/null 2>&1
        ;;
    apk)
        apk update >/dev/null 2>&1
        apk add "$@" >/dev/null 2>&1
        ;;
    esac
}

ensure_deps() {
    local need=() c
    for c in curl tar; do
        command -v "$c" >/dev/null 2>&1 || need+=("$c")
    done
    if ! command -v xz >/dev/null 2>&1; then
        case $PM in
        apt-get) need+=(xz-utils) ;;
        *) need+=(xz) ;;
        esac
    fi
    if ! command -v ss >/dev/null 2>&1 && ! command -v netstat >/dev/null 2>&1; then
        case $PM in
        apt-get | zypper | apk) need+=(iproute2) ;;
        dnf | yum) need+=(iproute) ;;
        esac
    fi
    if [[ ! -f /etc/ssl/certs/ca-certificates.crt && ! -f /etc/pki/tls/certs/ca-bundle.crt ]]; then
        need+=(ca-certificates)
    fi
    if [[ ${#need[@]} -gt 0 ]]; then
        pkg_install "${need[@]}" || err "依赖安装失败，请手动安装: ${need[*]}"
    fi
    command -v curl >/dev/null 2>&1 || err "缺少 curl"
    command -v tar >/dev/null 2>&1 || err "缺少 tar"
    command -v xz >/dev/null 2>&1 || err "缺少 xz"
}

detect_arch() {
    case $(uname -m) in
    x86_64 | amd64) ARCH=amd64 ;;
    aarch64 | arm64 | armv8*) ARCH=arm64 ;;
    armv7l | armv7) ARCH=armv7 ;;
    *) err "暂不支持此架构: $(uname -m)（仅支持 amd64 / arm64 / armv7）" ;;
    esac
}

detect_init() {
    if command -v systemctl >/dev/null 2>&1; then
        INIT=systemd
    elif command -v rc-service >/dev/null 2>&1; then
        INIT=openrc
    else
        err "需要 systemd 或 OpenRC"
    fi
}

# ---------------------------------------------------------------- 下载 / 安装
http_get() {
    local url=$1 out=${2:-}
    if [[ $out ]]; then
        curl -fsSL --retry 3 --connect-timeout 15 -o "$out" "$url"
    else
        curl -fsSL --retry 3 --connect-timeout 15 "$url"
    fi
}

fetch_script() {
    local out=$1
    if curl -fsSL --retry 2 --connect-timeout 15 \
        -H "Accept: application/vnd.github.raw" \
        -H "User-Agent: sb2-script" \
        "$SB_API" -o "$out"; then
        return 0
    fi
    curl -fsSL --retry 3 --connect-timeout 15 -o "$out" "${SB_RAW}?v=$(date +%s)"
}

latest_core_ver() {
    local v
    v=$(http_get "https://api.github.com/repos/SagerNet/sing-box/releases/latest" 2>/dev/null |
        sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
    [[ $v ]] || v=$SB_CORE_FALLBACK
    printf '%s\n' "$v"
}

install_core() {
    local ver tmp url libc=""
    ver=$(latest_core_ver)
    tmp=$(mktemp -d) || err "mktemp 失败"
    [[ $PM == apk ]] && libc="-musl"
    url="https://github.com/SagerNet/sing-box/releases/download/${ver}/sing-box-${ver#v}-linux-${ARCH}${libc}.tar.gz"
    if ! http_get "$url" "$tmp/core.tar.gz"; then
        rm -rf "$tmp"
        err "sing-box 下载失败: $url"
    fi
    tar -xzf "$tmp/core.tar.gz" -C "$tmp" --strip-components=1 || {
        rm -rf "$tmp"
        err "解压 sing-box 失败"
    }
    mkdir -p "$SB_DIR/bin"
    mv -f "$tmp/sing-box" "$SB_CORE" || {
        rm -rf "$tmp"
        err "安装 sing-box 失败"
    }
    chmod 755 "$SB_CORE"
    rm -rf "$tmp"
    "$SB_CORE" version >/dev/null 2>&1 || err "sing-box 无法运行"
}

core_ver() {
    [[ -x $SB_CORE ]] || {
        echo "未安装"
        return
    }
    "$SB_CORE" version 2>/dev/null | head -n1 | awk '{print $3}'
}

install_self() {
    local src="" tmp="" real
    if [[ -f $0 && $0 != /dev/fd/* && $0 != /proc/*/fd/* ]]; then
        src=$(readlink -f "$0" 2>/dev/null || echo "$0")
    else
        tmp=$(mktemp) || err "mktemp 失败"
        fetch_script "$tmp" || {
            rm -f "$tmp"
            err "下载脚本失败: $SB_RAW"
        }
        src=$tmp
    fi
    real=$(readlink -f "$SB_DIR/sb2.sh" 2>/dev/null || echo "$SB_DIR/sb2.sh")
    if [[ $src != "$real" && $src != "$SB_DIR/sb2.sh" ]]; then
        cp -f "$src" "$SB_DIR/sb2.sh" || err "写入脚本失败"
    fi
    chmod 755 "$SB_DIR/sb2.sh"
    mkdir -p /usr/local/bin
    [[ -d $SB_BIN && ! -L $SB_BIN ]] && err "$SB_BIN 是目录，请先处理"
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb2.sh" "$SB_BIN"
    [[ -n $tmp ]] && rm -f "$tmp"
    return 0
}

clean_alias_file() {
    local f=$1
    [[ -f $f ]] || return 0
    sed -i \
        -e '/^[[:space:]]*alias[[:space:]]\+sb2=/d' \
        -e '/^[[:space:]]*alias[[:space:]]\+sing-box=/d' \
        -e '/^[[:space:]]*alias[[:space:]]\+suoha=/d' \
        "$f" 2>/dev/null
}

remove_old_shortcuts() {
    local f
    for f in /usr/local/bin/sing-box /usr/bin/sing-box /usr/local/bin/suoha /usr/bin/suoha; do
        [[ -L $f ]] && rm -f "$f" && continue
        if [[ -f $f ]] && head -c 2 "$f" 2>/dev/null | grep -q '^#!'; then
            rm -f "$f"
        fi
    done
    for f in /root/.bashrc /root/.bash_profile /root/.bash_login /root/.profile /root/.zshrc; do
        clean_alias_file "$f"
    done
}

# ---------------------------------------------------------------- 公网 IP
valid_ipv4() {
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS=. a
    for a in $1; do
        ((10#$a >= 0 && 10#$a <= 255)) || return 1
    done
    return 0
}

valid_ipv6() {
    [[ $1 == *:* ]] || return 1
    [[ $1 =~ ^[0-9a-fA-F:]+$ ]] || return 1
    [[ $1 == fe80* || $1 == ::1 ]] && return 1
    return 0
}

fetch_ip() {
    local v=$1 ip u
    local -a urls
    if [[ $v == 4 ]]; then
        urls=(https://api.ipify.org https://ipv4.icanhazip.com https://ifconfig.me/ip)
    else
        urls=(https://ipv6.icanhazip.com https://ifconfig.co/ip)
    fi
    for u in "${urls[@]}"; do
        ip=$(curl -"$v" -fsS --max-time 8 "$u" 2>/dev/null | tr -d '[:space:]')
        if [[ $v == 4 ]] && valid_ipv4 "$ip"; then
            printf '%s\n' "$ip"
            return 0
        fi
        if [[ $v == 6 ]] && valid_ipv6 "$ip"; then
            printf '%s\n' "${ip%%\%*}"
            return 0
        fi
    done
    ip=$(curl -"$v" -fsS --max-time 8 https://one.one.one.one/cdn-cgi/trace 2>/dev/null |
        sed -n 's/^ip=//p' | tr -d '[:space:]')
    if [[ $v == 4 ]] && valid_ipv4 "$ip"; then
        printf '%s\n' "$ip"
        return 0
    fi
    if [[ $v == 6 ]] && valid_ipv6 "$ip"; then
        printf '%s\n' "${ip%%\%*}"
        return 0
    fi
    return 1
}

fetch_country() {
    local v=$1 cc url
    for url in "https://www.cloudflare.com/cdn-cgi/trace" "https://one.one.one.one/cdn-cgi/trace"; do
        cc=$(curl -"$v" -fsS --max-time 6 "$url" 2>/dev/null |
            sed -n 's/^loc=//p' | head -n1 | tr -d '\r' | tr '[:upper:]' '[:lower:]')
        if [[ $cc =~ ^[a-z]{2}$ && $cc != xx ]]; then
            printf '%s' "$cc"
            return 0
        fi
    done
    for url in "https://ipinfo.io/country" "https://ipapi.co/country/"; do
        cc=$(curl -"$v" -fsS --max-time 6 "$url" 2>/dev/null |
            tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
        if [[ $cc =~ ^[a-z]{2}$ && $cc != xx ]]; then
            printf '%s' "$cc"
            return 0
        fi
    done
    return 1
}

refresh_countries() {
    if [[ -n $IPV4 ]]; then
        V4_COUNTRY=$(fetch_country 4) || V4_COUNTRY=""
    else
        V4_COUNTRY=""
    fi
    if [[ -n $IPV6 ]]; then
        V6_COUNTRY=$(fetch_country 6) || V6_COUNTRY=""
    else
        V6_COUNTRY=""
    fi
}

refresh_ips() {
    local v4 v6
    v4=$(fetch_ip 4) || v4=""
    v6=$(fetch_ip 6) || v6=""
    [[ -n $v4 ]] && IPV4=$v4
    [[ -n $v6 ]] && IPV6=$v6
    [[ -z $IPV4 && -z $IPV6 ]] && return 1
    refresh_countries
    return 0
}

check_naive_ipv6() {
    local v6
    v6=$(fetch_ip 6) || v6=""
    if [[ -n $v6 ]]; then
        IPV6=$v6
        [[ -n $V6_COUNTRY ]] || V6_COUNTRY=$(fetch_country 6) || V6_COUNTRY=""
        return 0
    fi
    IPV6=""
    V6_COUNTRY=""
    warn "IPv6 不可用，跳过 IPv6 节点创建"
    return 1
}

# ---------------------------------------------------------------- 配置工具
gen_uuid() {
    if [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    else
        "$SB_CORE" generate uuid
    fi
}

gen_reality() {
    local out
    out=$("$SB_CORE" generate reality-keypair) || err "生成 REALITY 密钥失败"
    REALITY_PVK=$(sed -n 's/^PrivateKey:[[:space:]]*//p' <<<"$out")
    REALITY_PBK=$(sed -n 's/^PublicKey:[[:space:]]*//p' <<<"$out")
    [[ -n $REALITY_PVK && -n $REALITY_PBK ]] || err "解析 REALITY 密钥失败"
}

rand_str() {
    local n="$1"
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -base64 64 2>/dev/null | tr -dc 'A-Za-z0-9' | head -c "$n"
    else
        head -c 256 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-"$n"
    fi
}

esc() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

urlencode() {
    local s="$1" i c out="" LC_ALL=C
    for ((i = 0; i < ${#s}; i++)); do
        c="${s:i:1}"
        case "$c" in
        [a-zA-Z0-9.~_-]) out+="$c" ;;
        *)
            printf -v c '%%%02X' "'$c"
            out+="$c"
            ;;
        esac
    done
    printf '%s' "$out"
}

valid_port() {
    [[ $1 =~ ^[0-9]+$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535))
}

valid_domain() {
    [[ $1 =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && $1 == *.* ]]
}

valid_uuid() {
    [[ $1 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}

valid_pass() {
    [[ ${#1} -ge 6 && ${#1} -le 128 && $1 != *$'\n'* && $1 != *$'\r'* ]]
}

naive_enabled() {
    [[ ${NAIVE_INSTALLED:-0} == 1 && -n ${NAIVE_DOMAIN:-} && -n ${NAIVE_USER:-} && -n ${NAIVE_PASS:-} ]]
}

vless_enabled() {
    [[ ${VLESS_INSTALLED:-1} == 1 ]]
}

save_meta() {
    umask 077
    mkdir -p "$SB_DIR"
    {
        printf 'VLESS_PORT=%q\n' "$VLESS_PORT"
        printf 'VLESS_UUID=%q\n' "$VLESS_UUID"
        printf 'REALITY_SNI=%q\n' "$REALITY_SNI"
        printf 'REALITY_PVK=%q\n' "$REALITY_PVK"
        printf 'REALITY_PBK=%q\n' "$REALITY_PBK"
        printf 'NAIVE_PORT=%q\n' "$NAIVE_PORT"
        printf 'NAIVE_DOMAIN=%q\n' "$NAIVE_DOMAIN"
        printf 'NAIVE_USER=%q\n' "$NAIVE_USER"
        printf 'NAIVE_PASS=%q\n' "$NAIVE_PASS"
        printf 'NAIVE_INSTALLED=%q\n' "$NAIVE_INSTALLED"
        printf 'VLESS_INSTALLED=%q\n' "$VLESS_INSTALLED"
        printf 'IPV4=%q\n' "$IPV4"
        printf 'IPV6=%q\n' "$IPV6"
        printf 'V4_COUNTRY=%q\n' "$V4_COUNTRY"
        printf 'V6_COUNTRY=%q\n' "$V6_COUNTRY"
        printf 'ARGO_NODE_PORT=%q\n' "$ARGO_NODE_PORT"
        printf 'ARGO_NODE_PROTOCOL=%q\n' "$ARGO_NODE_PROTOCOL"
        printf 'ARGO_NODE_UUID=%q\n' "$ARGO_NODE_UUID"
        printf 'ARGO_NODE_PATH=%q\n' "$ARGO_NODE_PATH"
        printf 'ARGO_IP_VERSION=%q\n' "$ARGO_IP_VERSION"
        printf 'ARGO_QUICK_HOST=%q\n' "$ARGO_QUICK_HOST"
        printf 'ARGO_DOMAIN=%q\n' "$ARGO_DOMAIN"
    } >"$SB_META.tmp"
    mv -f "$SB_META.tmp" "$SB_META"
    chmod 600 "$SB_META"
}

load_meta() {
    [[ -f $SB_META ]] || err "配置文件不存在: $SB_META"
    # shellcheck disable=SC1090
    . "$SB_META"
    : "${VLESS_PORT:=55201}" "${NAIVE_PORT:=55301}"
    : "${REALITY_SNI:=www.microsoft.com}"
    : "${VLESS_UUID:=}" "${REALITY_PVK:=}" "${REALITY_PBK:=}"
    : "${NAIVE_DOMAIN:=}" "${NAIVE_USER:=}" "${NAIVE_PASS:=}"
    : "${NAIVE_INSTALLED:=0}"
    : "${VLESS_INSTALLED:=1}"
    : "${IPV4:=}" "${IPV6:=}"
    : "${V4_COUNTRY:=}" "${V6_COUNTRY:=}"
    : "${ARGO_NODE_PORT:=}" "${ARGO_NODE_PROTOCOL:=}" "${ARGO_NODE_UUID:=}" "${ARGO_NODE_PATH:=}"
    : "${ARGO_IP_VERSION:=4}" "${ARGO_QUICK_HOST:=}" "${ARGO_DOMAIN:=}"
}

# ---------------------------------------------------------------- sing-box 配置
write_config() {
    local tmp="$SB_CONFIG.tmp" listen="0.0.0.0"
    [[ -n $IPV6 ]] && listen="::"
    mkdir -p "$SB_LOG"
    cat >"$tmp" <<EOF
{
  "log": {
    "level": "info",
    "timestamp": true,
    "output": "$SB_LOG/access.log"
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless",
      "listen": "$listen",
      "listen_port": $VLESS_PORT,
      "users": [
        {
          "uuid": "$VLESS_UUID",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "$REALITY_SNI",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "$REALITY_SNI",
            "server_port": 443
          },
          "private_key": "$REALITY_PVK",
          "short_id": [""]
        }
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
    if [[ ${SB_SKIP_CHECK:-0} != 1 ]]; then
        if ! "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1; then
            cat "$SB_DIR/.check.log" >&2
            rm -f "$tmp" "$SB_DIR/.check.log"
            err "sing-box 配置校验失败"
        fi
        rm -f "$SB_DIR/.check.log"
    fi
    mv -f "$tmp" "$SB_CONFIG"
    chmod 600 "$SB_CONFIG"
}

# ---------------------------------------------------------------- Naive 配置
write_naive_config() {
    [[ -n $NAIVE_DOMAIN ]] || {
        warn "未配置 Naive 域名"
        return 1
    }
    local tmp="$SB_CADDYFILE.tmp"
    mkdir -p "$SB_DIR/bin" "$SB_WWW" "$SB_DIR/caddy/data" "$SB_DIR/caddy/config" "$SB_DIR/caddy/home"
    if [[ ! -f $SB_WWW/index.html ]]; then
        cat >"$SB_WWW/index.html" <<'EOF'
<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Welcome</title></head>
<body style="font-family:system-ui,sans-serif;max-width:720px;margin:10vh auto;padding:0 20px;line-height:1.7"><h1>Hello</h1></body>
</html>
EOF
        chmod 644 "$SB_WWW/index.html"
    fi
    chmod 755 "$SB_WWW"
    cat >"$tmp" <<EOF
{
    order forward_proxy first
    storage file_system $SB_DIR/caddy/data
    admin off
    persist_config off
}

https://:${NAIVE_PORT}, https://${NAIVE_DOMAIN}:${NAIVE_PORT} {
    forward_proxy {
        basic_auth "$(esc "$NAIVE_USER")" "$(esc "$NAIVE_PASS")"
        hide_ip
        hide_via
        probe_resistance
    }
    file_server {
        root $SB_WWW
    }
}
EOF
    chmod 600 "$tmp"
    if [[ -x $SB_CADDY ]]; then
        if ! "$SB_CADDY" validate --config "$tmp" --adapter caddyfile >/dev/null 2>&1; then
            warn "naive 配置校验失败"
            rm -f "$tmp"
            return 1
        fi
    fi
    mv -f "$tmp" "$SB_CADDYFILE"
    chmod 600 "$SB_CADDYFILE"
}

ensure_naive_binary() {
    if [[ -x $SB_CADDY ]]; then
        case "$("$SB_CADDY" list-modules 2>/dev/null)" in
        *http.handlers.forward_proxy*) return 0 ;;
        esac
    fi
    if [[ $ARCH != amd64 ]]; then
        warn "Naive 目前仅提供 amd64 版本（当前架构: $ARCH），跳过"
        return 1
    fi
    if ! command -v xz >/dev/null 2>&1; then
        case $PM in
        apt-get) pkg_install xz-utils ;;
        *) pkg_install xz ;;
        esac
    fi
    local tmp f
    tmp=$(mktemp -d) || {
        warn "创建临时目录失败"
        return 1
    }
    if ! curl -fL --retry 2 --connect-timeout 8 --max-time 180 \
        -o "$tmp/caddy.tar.xz" "$CADDY_NAIVE_URL" >/dev/null 2>&1; then
        rm -rf "$tmp"
        warn "naive 程序下载失败"
        return 1
    fi
    if ! tar -xJf "$tmp/caddy.tar.xz" -C "$tmp" >/dev/null 2>&1; then
        rm -rf "$tmp"
        warn "naive 程序解压失败"
        return 1
    fi
    f="$tmp/caddy-forwardproxy-naive/caddy"
    [[ -f $f ]] || f=$(find "$tmp" -type f -name caddy 2>/dev/null | head -n1)
    if [[ -z $f || ! -f $f ]]; then
        rm -rf "$tmp"
        warn "naive 程序文件缺失"
        return 1
    fi
    mkdir -p "$SB_DIR/bin"
    if ! install -m 755 "$f" "$SB_CADDY" >/dev/null 2>&1; then
        rm -rf "$tmp"
        warn "naive 程序安装失败"
        return 1
    fi
    rm -rf "$tmp"
    case "$("$SB_CADDY" list-modules 2>/dev/null)" in
    *http.handlers.forward_proxy*) return 0 ;;
    esac
    warn "naive 程序缺少 forward_proxy 模块"
    rm -f "$SB_CADDY"
    return 1
}

naive_selftest() {
    [[ -n $NAIVE_DOMAIN ]] || return 0
    local i
    for i in 1 2 3 4; do
        curl -sS -o /dev/null --connect-timeout 3 --max-time 5 \
            --resolve "${NAIVE_DOMAIN}:${NAIVE_PORT}:127.0.0.1" \
            "https://${NAIVE_DOMAIN}:${NAIVE_PORT}/" >/dev/null 2>&1 && return 0
        sleep 2
    done
    return 1
}

# ---------------------------------------------------------------- 输出文件
node_name() {
    local proto=$1 ver=$2 cc
    if [[ $ver == v4 ]]; then
        cc=${V4_COUNTRY:-}
    else
        cc=${V6_COUNTRY:-}
    fi
    [[ -n $cc ]] || cc=xx
    printf '%s-%s-%s' "$(printf '%s' "$cc" | tr '[:upper:]' '[:lower:]')" "$proto" "$ver"
}

has_nodes() {
    [[ -n ${IPV4:-} || -n ${IPV6:-} ]] && { vless_enabled || naive_enabled; }
}

vless_link() {
    printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&type=tcp#%s\n' \
        "$VLESS_UUID" "$1" "$VLESS_PORT" "$REALITY_SNI" "$(urlencode "$REALITY_PBK")" "$2"
}

naive_link() {
    printf 'naive+https://%s:%s@%s:%s?sni=%s#%s\n' \
        "$(urlencode "$NAIVE_USER")" "$(urlencode "$NAIVE_PASS")" "$1" "$NAIVE_PORT" "$NAIVE_DOMAIN" "$2"
}

write_links() {
    local tmp="$SB_LINKS.tmp"
    if ! has_nodes; then
        rm -f "$SB_LINKS"
        return 0
    fi
    : >"$tmp"
    if [[ -n $IPV4 ]]; then
        if vless_enabled || naive_enabled; then
            {
                echo "#V4"
                if vless_enabled; then
                    vless_link "$IPV4" "$(node_name Vless v4)"
                fi
                if naive_enabled; then
                    naive_link "$NAIVE_DOMAIN" "$(node_name Naive v4)"
                fi
            } >>"$tmp"
        fi
    fi
    if [[ -n $IPV6 ]]; then
        [[ -n $IPV4 ]] && echo >>"$tmp"
        if vless_enabled || naive_enabled; then
            {
                echo "#V6"
                if vless_enabled; then
                    vless_link "[$IPV6]" "$(node_name Vless v6)"
                fi
                if naive_enabled; then
                    naive_link "[$IPV6]" "$(node_name Naive v6)"
                fi
            } >>"$tmp"
        fi
    fi
    mv -f "$tmp" "$SB_LINKS"
    chmod 600 "$SB_LINKS"
}

yaml_vless() {
    cat <<EOF
  - name: "$1"
    type: vless
    server: "$2"
    port: $VLESS_PORT
    uuid: "$VLESS_UUID"
    network: tcp
    udp: true
    tls: true
    flow: xtls-rprx-vision
    servername: "$REALITY_SNI"
    client-fingerprint: chrome
    reality-opts:
      public-key: "$REALITY_PBK"
      short-id: ""
EOF
}

# mihomo / Clash 目前不支持 naive 出站，YAML 仅放 Vless，避免整份配置失效
write_clash() {
    if ! vless_enabled || [[ -z $IPV4 && -z $IPV6 ]]; then
        rm -f "$SB_CLASH"
        return 0
    fi
    local tmp="$SB_CLASH.tmp"
    local names=() n
    {
        cat <<'EOF'
# generated by sb2
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true
dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query
  fake-ip-filter:
    - "+.lan"
    - "+.local"
proxies:
EOF
        if [[ -n $IPV4 ]]; then
            yaml_vless "$(node_name Vless v4)" "$IPV4"
            names+=("$(node_name Vless v4)")
        fi
        if [[ -n $IPV6 ]]; then
            yaml_vless "$(node_name Vless v6)" "$IPV6"
            names+=("$(node_name Vless v6)")
        fi
        echo "proxy-groups:"
        echo "  - name: PROXY"
        echo "    type: select"
        echo "    proxies:"
        for n in "${names[@]}"; do
            printf '      - "%s"\n' "$n"
        done
        echo '      - DIRECT'
        echo
        cat <<'EOF'
rules:
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
    } >"$tmp"
    mv -f "$tmp" "$SB_CLASH"
    chmod 600 "$SB_CLASH"
}

json_vless() {
    cat <<EOF
  {
    "type": "vless",
    "tag": "$1",
    "server": "$2",
    "server_port": $VLESS_PORT,
    "uuid": "$VLESS_UUID",
    "flow": "xtls-rprx-vision",
    "tls": {
      "enabled": true,
      "server_name": "$REALITY_SNI",
      "utls": {
        "enabled": true,
        "fingerprint": "chrome"
      },
      "reality": {
        "enabled": true,
        "public_key": "$REALITY_PBK",
        "short_id": ""
      }
    }
  }
EOF
}

json_naive() {
    cat <<EOF
  {
    "type": "naive",
    "tag": "$1",
    "server": "$2",
    "server_port": $NAIVE_PORT,
    "username": "$(esc "$NAIVE_USER")",
    "password": "$(esc "$NAIVE_PASS")",
    "tls": {
      "enabled": true,
      "server_name": "$(esc "$NAIVE_DOMAIN")"
    }
  }
EOF
}

join_commas() {
    local first=1 x
    for x in "$@"; do
        if ((first)); then
            printf '%s' "$x"
            first=0
        else
            printf ',\n%s' "$x"
        fi
    done
}

build_client_nodes() {
    CLIENT_NAMES=()
    CLIENT_NODES=()
    if [[ -n $IPV4 ]]; then
        if vless_enabled; then
            CLIENT_NAMES+=("$(node_name Vless v4)")
            CLIENT_NODES+=("$(json_vless "$(node_name Vless v4)" "$IPV4")")
        fi
        if naive_enabled; then
            CLIENT_NAMES+=("$(node_name Naive v4)")
            CLIENT_NODES+=("$(json_naive "$(node_name Naive v4)" "$NAIVE_DOMAIN")")
        fi
    fi
    if [[ -n $IPV6 ]]; then
        if vless_enabled; then
            CLIENT_NAMES+=("$(node_name Vless v6)")
            CLIENT_NODES+=("$(json_vless "$(node_name Vless v6)" "$IPV6")")
        fi
        if naive_enabled; then
            CLIENT_NAMES+=("$(node_name Naive v6)")
            CLIENT_NODES+=("$(json_naive "$(node_name Naive v6)" "$IPV6")")
        fi
    fi
}

write_throne() {
    build_client_nodes
    if [[ ${#CLIENT_NODES[@]} -eq 0 ]]; then
        rm -f "$SB_THRONE"
        return 0
    fi
    local tmp="$SB_THRONE.tmp" nodes
    nodes=$(join_commas "${CLIENT_NODES[@]}")
    printf '[\n%s\n]\n' "$nodes" >"$tmp"
    mv -f "$tmp" "$SB_THRONE"
    chmod 600 "$SB_THRONE"
}

write_singbox_client() {
    build_client_nodes
    if [[ ${#CLIENT_NAMES[@]} -eq 0 ]]; then
        rm -f "$SB_CLIENT"
        return 0
    fi
    local tmp="$SB_CLIENT.tmp" tags="" n nodes
    for n in "${CLIENT_NAMES[@]}"; do
        [[ -n $tags ]] && tags+=","
        tags+="\"$n\""
    done
    nodes=$(join_commas "${CLIENT_NODES[@]}")
    cat >"$tmp" <<EOF
{
  "log": { "level": "info", "timestamp": true },
  "dns": {
    "servers": [
      { "tag": "remote", "type": "tls", "server": "8.8.8.8" },
      { "tag": "local", "type": "udp", "server": "223.5.5.5" }
    ],
    "final": "remote"
  },
  "inbounds": [
    { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }
  ],
  "outbounds": [
    {
      "type": "selector",
      "tag": "PROXY",
      "outbounds": [$tags],
      "default": "${CLIENT_NAMES[0]}"
    },
$nodes,
    { "type": "direct", "tag": "direct" }
  ],
  "route": {
    "rules": [
      { "action": "sniff" },
      { "protocol": "dns", "action": "hijack-dns" },
      { "ip_is_private": true, "outbound": "direct" }
    ],
    "final": "PROXY",
    "auto_detect_interface": true,
    "default_domain_resolver": "local"
  }
}
EOF
    mv -f "$tmp" "$SB_CLIENT"
    chmod 600 "$SB_CLIENT"
}

write_outputs() {
    write_links
    write_clash
    write_throne
    write_singbox_client
}

show_result() {
    if [[ ! -s $SB_LINKS ]]; then
        warn "当前没有可用的节点配置"
        return 0
    fi
    echo
    echo "========== 分享链接 =========="
    cat "$SB_LINKS"
    echo
    echo "========== 文件位置 =========="
    echo "分享链接: $SB_LINKS"
    [[ -f $SB_CLASH ]] && echo "Clash YAML: $SB_CLASH"
    [[ -f $SB_CLIENT ]] && echo "sing-box JSON: $SB_CLIENT"
    [[ -f $SB_THRONE ]] && echo "Throne JSON: $SB_THRONE"
    [[ -s $ARGO_LINKS ]] && echo "Argo 节点: $ARGO_LINKS"
    echo "配置目录: $SB_DIR"
    echo "=============================="
    echo
}

# ---------------------------------------------------------------- 服务
proc_running() {
    local exe=$1 pid real
    for pid in $(pgrep -f "$exe" 2>/dev/null); do
        [[ -d /proc/$pid ]] || continue
        real=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
        real=${real% (deleted)}
        [[ $real == "$exe" ]] && return 0
    done
    return 1
}

kill_by_exe() {
    local exe=$1 sig=${2:-TERM} pid real
    for pid in $(pgrep -f "$exe" 2>/dev/null); do
        [[ -d /proc/$pid ]] || continue
        real=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
        real=${real% (deleted)}
        [[ $real == "$exe" ]] && kill -s "$sig" "$pid" 2>/dev/null
    done
}

kill_by_pattern() {
    local pat=$1 sig=${2:-TERM} pid
    for pid in $(pgrep -f "$pat" 2>/dev/null); do
        kill -s "$sig" "$pid" 2>/dev/null
    done
}

service_active() {
    local name=$1
    if [[ $INIT == systemd ]] && systemctl is-active --quiet "${name}.service" 2>/dev/null; then
        return 0
    fi
    if [[ $INIT == openrc ]] && rc-service "$name" status >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

is_running() {
    service_active "$SB_SERVICE" || pgrep -f "$SB_CORE run -c $SB_CONFIG" >/dev/null 2>&1
}

naive_running() {
    service_active "$SB_NAIVE_SERVICE" || proc_running "$SB_CADDY"
}

argo_fixed_running() {
    service_active "$SB_ARGO_SERVICE" || pgrep -f "$ARGO_BIN.*--config $ARGO_CFG" >/dev/null 2>&1
}

argo_quick_running() {
    [[ -f $ARGO_PID ]] || return 1
    local pid
    pid=$(cat "$ARGO_PID" 2>/dev/null)
    [[ $pid =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null
}

argo_running() {
    argo_fixed_running || argo_quick_running
}

argo_node_running() {
    service_active "$SB_ARGO_NODE_SERVICE" || pgrep -f "$SB_CORE run -c $ARGO_NODE_CONFIG" >/dev/null 2>&1
}

wait_running() {
    local i
    for ((i = 0; i < 5; i++)); do
        is_running && return 0
        sleep 1
    done
    return 1
}

port_check_available() {
    command -v ss >/dev/null 2>&1 || command -v netstat >/dev/null 2>&1
}

port_listening() {
    local proto=$1 port=$2 flag
    [[ $proto == udp ]] && flag="-lun" || flag="-ltn"
    if command -v ss >/dev/null 2>&1; then
        ss "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    elif command -v netstat >/dev/null 2>&1; then
        netstat "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {found=1} END{exit !found}'
    else
        return 1
    fi
}

wait_port() {
    local proto=$1 port=$2 i
    port_check_available || return 0
    for ((i = 0; i < 10; i++)); do
        port_listening "$proto" "$port" && return 0
        sleep 1
    done
    return 1
}

unit_ctl() {
    local action=$1 name=$2
    case $INIT in
    systemd)
        systemctl "$action" "${name}.service" >/dev/null 2>&1
        ;;
    openrc)
        case $action in
        enable) rc-update add "$name" default >/dev/null 2>&1 ;;
        disable) rc-update del "$name" default >/dev/null 2>&1 ;;
        *) rc-service "$name" "$action" >/dev/null 2>&1 ;;
        esac
        ;;
    esac
}

unit_remove() {
    local name=$1
    unit_ctl stop "$name"
    unit_ctl disable "$name"
    case $INIT in
    systemd)
        rm -f "/etc/systemd/system/${name}.service"
        rm -rf "/etc/systemd/system/${name}.service.d"
        systemctl reset-failed "${name}.service" >/dev/null 2>&1 || true
        systemctl daemon-reload >/dev/null 2>&1
        ;;
    openrc)
        rm -f "/etc/init.d/${name}"
        ;;
    esac
}

install_vless_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_SERVICE}.service" <<EOF
[Unit]
Description=sb2 (sing-box)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$SB_CORE run -c $SB_CONFIG
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_SERVICE}" <<EOF
#!/sbin/openrc-run

name="$SB_SERVICE"
description="sb2 (sing-box)"

command="$SB_CORE"
command_args="run -c $SB_CONFIG"
command_background=true
pidfile="/run/${SB_SERVICE}.pid"
output_log="$SB_LOG/access.log"
error_log="$SB_LOG/error.log"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_SERVICE}"
        unit_ctl enable "$SB_SERVICE"
        ;;
    esac
}

install_naive_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_NAIVE_SERVICE}.service" <<EOF
[Unit]
Description=sb2 naive (Caddy)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
Environment=HOME=$SB_DIR/caddy/home
Environment=XDG_DATA_HOME=$SB_DIR/caddy/data
Environment=XDG_CONFIG_HOME=$SB_DIR/caddy/config
ExecStart=$SB_CADDY run --config $SB_CADDYFILE --adapter caddyfile
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_NAIVE_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_NAIVE_SERVICE}" <<EOF
#!/sbin/openrc-run

name="$SB_NAIVE_SERVICE"
description="sb2 naive (Caddy)"

export HOME="$SB_DIR/caddy/home"
export XDG_DATA_HOME="$SB_DIR/caddy/data"
export XDG_CONFIG_HOME="$SB_DIR/caddy/config"

command="$SB_CADDY"
command_args="run --config $SB_CADDYFILE --adapter caddyfile"
command_background=true
pidfile="/run/${SB_NAIVE_SERVICE}.pid"
output_log="$SB_LOG/naive.log"
error_log="$SB_LOG/naive-error.log"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_NAIVE_SERVICE}"
        unit_ctl enable "$SB_NAIVE_SERVICE"
        ;;
    esac
}

svc_start() {
    unit_ctl start "$SB_SERVICE"
    if ! wait_running || ! wait_port tcp "$VLESS_PORT"; then
        warn "sing-box 启动未就绪"
        [[ -f $SB_LOG/access.log ]] && tail -n 20 "$SB_LOG/access.log"
        [[ $INIT == systemd ]] && journalctl -u "${SB_SERVICE}.service" -n 20 --no-pager 2>/dev/null
        return 1
    fi
}

svc_restart() {
    if is_running; then
        unit_ctl restart "$SB_SERVICE"
    else
        svc_start
        return
    fi
    if ! wait_running || ! wait_port tcp "$VLESS_PORT"; then
        warn "sing-box 重启未就绪"
        [[ -f $SB_LOG/access.log ]] && tail -n 20 "$SB_LOG/access.log"
        return 1
    fi
}

naive_svc_start() {
    unit_ctl start "$SB_NAIVE_SERVICE"
    if ! wait_port tcp "$NAIVE_PORT"; then
        warn "naive 服务启动未就绪"
        [[ -f $SB_LOG/naive.log ]] && tail -n 10 "$SB_LOG/naive.log"
        return 1
    fi
}

naive_svc_restart() {
    if naive_running; then
        unit_ctl restart "$SB_NAIVE_SERVICE"
    else
        naive_svc_start
        return
    fi
    if ! wait_port tcp "$NAIVE_PORT"; then
        warn "naive 服务重启未就绪"
        [[ -f $SB_LOG/naive.log ]] && tail -n 10 "$SB_LOG/naive.log"
        return 1
    fi
}

apply_config() {
    if vless_enabled; then
        write_config || return 1
    fi
    if naive_enabled; then
        write_naive_config || return 1
    fi
    write_outputs || return 1
    if vless_enabled; then
        svc_restart || return 1
    fi
    if naive_enabled; then
        naive_svc_restart || return 1
    fi
    return 0
}

# ---------------------------------------------------------------- 防火墙
open_port() {
    local p="$1"
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
        ufw allow "$p/tcp" >/dev/null 2>&1 || true
    elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="$p/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    [[ $p == 80 && -d $SB_DIR ]] && : >"$SB_DIR/.port80"
    return 0
}

close_port() {
    local p="$1"
    [[ -n $p ]] || return 0
    command -v ufw >/dev/null 2>&1 && ufw delete allow "$p/tcp" >/dev/null 2>&1 || true
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --remove-port="$p/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
    return 0
}

# ---------------------------------------------------------------- 安装流程
prompt_naive_details() {
    info "Naive 需要一个已解析到本机的域名（Cloudflare 请使用「仅限 DNS / 灰云」）"
    NAIVE_DOMAIN=$(ask_domain "Naive 域名" "${NAIVE_DOMAIN:-}")
    NAIVE_USER=$(ask_user "Naive 用户名" "${NAIVE_USER:-u$(rand_str 8)}")
    NAIVE_PASS=$(ask_pass "Naive 密码" "${NAIVE_PASS:-$(rand_str 24)}")
    echo
}

prompt_install_params() {
    need_tty
    echo
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" "")
    NAIVE_PORT=$(ask_port "Naive 端口" "${NAIVE_PORT:-55301}" "$VLESS_PORT")
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    prompt_naive_details
}

prompt_naive_params() {
    need_tty
    if [[ -z $NAIVE_PORT || $NAIVE_PORT == "$VLESS_PORT" ]]; then
        NAIVE_PORT=55301
    fi
    [[ $NAIVE_PORT == "$VLESS_PORT" ]] && NAIVE_PORT=55302
    prompt_naive_details
}

install_vless() {
    write_config || return 1
    install_vless_service
    open_port "$VLESS_PORT"
    svc_restart || return 1
    return 0
}

install_naive() {
    local prev=${NAIVE_INSTALLED:-0}
    [[ -n $NAIVE_USER ]] || NAIVE_USER="u$(rand_str 8)"
    [[ -n $NAIVE_PASS ]] || NAIVE_PASS=$(rand_str 24)
    if [[ $NAIVE_PORT == "$VLESS_PORT" ]]; then
        warn "Naive 端口不能与 Vless 端口相同"
        [[ $prev == 1 ]] || NAIVE_INSTALLED=2
        save_meta
        return 1
    fi
    check_naive_ipv6 || true
    if ! ensure_naive_binary; then
        [[ $prev == 1 ]] || NAIVE_INSTALLED=2
        save_meta
        return 1
    fi
    if ! write_naive_config; then
        [[ $prev == 1 ]] || NAIVE_INSTALLED=2
        save_meta
        return 1
    fi
    install_naive_service
    open_port 80
    open_port "$NAIVE_PORT"
    if ! naive_svc_restart; then
        [[ $prev == 1 ]] || NAIVE_INSTALLED=2
        save_meta
        return 1
    fi
    NAIVE_INSTALLED=1
    save_meta
    if ! naive_selftest; then
        warn "naive 证书尚未生效，请确认域名已解析到本机且 80 端口可访问"
    fi
    return 0
}

do_install() {
    check_root
    detect_pm
    detect_arch
    detect_init
    ensure_deps

    mkdir -p "$SB_DIR/bin" "$SB_LOG" "$SB_WWW" \
        "$SB_DIR/caddy/data" "$SB_DIR/caddy/config" "$SB_DIR/caddy/home"
    chmod 700 "$SB_DIR"

    install_self

    if [[ -f $SB_META ]]; then
        load_meta
        IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
        refresh_ips || true
        [[ -z $IPV4 && -z $IPV6 ]] && err "无法获取公网 IP，请检查网络"
        if [[ ${NAIVE_INSTALLED:-0} != 1 && ${NAIVE_INSTALLED:-0} != 3 && -z $NAIVE_DOMAIN ]]; then
            prompt_naive_params
        fi
    else
        IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
        refresh_ips || err "无法获取公网 IP，请检查网络"
        prompt_install_params
        NAIVE_INSTALLED=0
    fi

    [[ -x $SB_CORE ]] || install_core
    if vless_enabled; then
        [[ -n $VLESS_UUID ]] || VLESS_UUID=$(gen_uuid)
        if [[ -z $REALITY_PVK || -z $REALITY_PBK ]]; then
            gen_reality
        fi
    fi

    save_meta
    if vless_enabled; then
        if install_vless; then
            ok "Vless 安装完成"
        else
            err "Vless 安装失败"
        fi
    fi
    if [[ ${NAIVE_INSTALLED:-0} != 3 ]]; then
        if install_naive; then
            ok "Naive 安装完成"
        else
            warn "Naive 安装失败，可稍后执行 sb2 --install 重试"
        fi
    fi
    save_meta
    write_outputs || warn "客户端配置生成失败"
    remove_old_shortcuts
    ok "安装完成，输入 sb2 进入主菜单"
    show_result
}

# ---------------------------------------------------------------- 菜单功能
update_script() {
    local tmp="$SB_DIR/.sb2.new"
    info "检查更新..."
    if ! fetch_script "$tmp"; then
        rm -f "$tmp"
        warn "下载失败，请检查网络"
        return 1
    fi
    if ! bash -n "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        warn "新脚本语法校验失败，已取消更新"
        return 1
    fi
    if cmp -s "$tmp" "$SB_DIR/sb2.sh"; then
        rm -f "$tmp"
        ok "当前已是最新版本"
        return 0
    fi
    chmod 755 "$tmp"
    mv -f "$tmp" "$SB_DIR/sb2.sh"
    rm -f "$SB_BIN"
    ln -sf "$SB_DIR/sb2.sh" "$SB_BIN"
    remove_old_shortcuts
    ok "脚本已更新，重新输入 sb2 生效"
}

show_info() {
    local st
    if vless_enabled; then
        if is_running; then st="${C_GREEN}运行中${C_END}"; else st="${C_RED}已停止${C_END}"; fi
        echo "Vless 状态: $st"
    else
        echo "Vless 状态: ${C_GREY}未安装${C_END}"
    fi
    if naive_enabled; then
        if naive_running; then st="${C_GREEN}运行中${C_END}"; else st="${C_RED}已停止${C_END}"; fi
        echo "Naive 状态: $st"
    else
        echo "Naive 状态: ${C_GREY}未安装${C_END}"
    fi
    echo "sing-box: $(core_ver)"
    echo
    [[ -f $SB_LINKS ]] || write_outputs
    show_result
    if [[ -s $ARGO_LINKS ]]; then
        show_argo_result
    fi
}

commit_change() {
    save_meta
    if apply_config; then
        ok "已修改并重启"
        return 0
    fi
    warn "应用失败，请检查配置或日志"
    return 1
}

change_port() {
    local var=$1 other=$2 proto=$3 v old
    old=${!var}
    read -rp "新端口: " v
    if ! valid_port "$v"; then
        warn "端口无效"
        pause
        return
    fi
    v=$((10#$v))
    if [[ $v == "$old" ]]; then
        ok "端口未改变"
        pause
        return
    fi
    if [[ $v == "$other" ]]; then
        warn "两个端口不能相同"
        pause
        return
    fi
    if [[ $v == 80 ]]; then
        warn "80 端口需保留给证书申请"
        pause
        return
    fi
    if port_listening "$proto" "$v"; then
        warn "端口 $v 已被占用"
        pause
        return
    fi
    printf -v "$var" '%s' "$v"
    if commit_change; then
        close_port "$old"
        open_port "$v"
    fi
    pause
}

change_uuid() {
    local v
    read -rp "新 UUID: " v
    if ! valid_uuid "$v"; then
        warn "UUID 格式不正确"
        pause
        return
    fi
    VLESS_UUID=$v
    commit_change
    pause
}

change_vless_sni() {
    local v
    read -rp "新 REALITY SNI: " v
    if ! valid_domain "$v"; then
        warn "域名格式不正确"
        pause
        return
    fi
    REALITY_SNI=$v
    commit_change
    pause
}

change_naive_domain() {
    local v
    read -rp "新 Naive 域名: " v
    v="${v#http://}"
    v="${v#https://}"
    v="${v%%/*}"
    if ! valid_domain "$v"; then
        warn "域名格式不正确"
        pause
        return
    fi
    NAIVE_DOMAIN=$v
    commit_change
    pause
}

change_naive_user() {
    local v
    read -rp "新 Naive 用户名: " v
    if [[ ! $v =~ ^[A-Za-z0-9_.@-]{1,64}$ ]]; then
        warn "用户名格式不正确"
        pause
        return
    fi
    NAIVE_USER=$v
    commit_change
    pause
}

change_naive_pass() {
    local v
    read -rp "新 Naive 密码（6-128 位）: " v
    if ! valid_pass "$v"; then
        warn "密码格式不正确"
        pause
        return
    fi
    NAIVE_PASS=$v
    commit_change
    pause
}

regenerate_naive_creds() {
    NAIVE_USER="u$(rand_str 8)"
    NAIVE_PASS=$(rand_str 24)
    commit_change
    pause
}

modify_vless() {
    if ! vless_enabled; then
        warn "Vless 未安装，请先到「增删配置」中添加"
        pause
        return
    fi
    local c
    while :; do
        clear_screen
        section_header "Vless" "配置"
        printf '  %s[1]%s 端口  %s/tcp\n' "$C_GREEN" "$C_END" "$VLESS_PORT"
        printf '  %s[2]%s UUID\n' "$C_GREEN" "$C_END"
        printf '  %s[3]%s SNI   %s\n' "$C_GREEN" "$C_END" "$REALITY_SNI"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) change_port VLESS_PORT "$NAIVE_PORT" tcp ;;
        2) change_uuid ;;
        3) change_vless_sni ;;
        0 | "") return ;;
        esac
    done
}

modify_naive() {
    if ! naive_enabled; then
        warn "Naive 未安装，请先到「增删配置」中添加"
        pause
        return
    fi
    local c
    while :; do
        clear_screen
        section_header "Naive" "配置"
        printf '  %s[1]%s 端口    %s/tcp\n' "$C_GREEN" "$C_END" "$NAIVE_PORT"
        printf '  %s[2]%s 域名    %s\n' "$C_GREEN" "$C_END" "${NAIVE_DOMAIN:-未配置}"
        printf '  %s[3]%s 用户名  %s\n' "$C_GREEN" "$C_END" "${NAIVE_USER:-未配置}"
        printf '  %s[4]%s 密码\n' "$C_GREEN" "$C_END"
        printf '  %s[5]%s 重新生成用户名和密码\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) change_port NAIVE_PORT "$VLESS_PORT" tcp ;;
        2) change_naive_domain ;;
        3) change_naive_user ;;
        4) change_naive_pass ;;
        5) regenerate_naive_creds ;;
        0 | "") return ;;
        esac
    done
}

modify_menu() {
    local c
    while :; do
        clear_screen
        section_header "修改配置"
        printf '  %s[1]%s Vless  %s/tcp\n' "$C_GREEN" "$C_END" "$VLESS_PORT"
        printf '  %s[2]%s Naive  %s/tcp\n' "$C_GREEN" "$C_END" "$NAIVE_PORT"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) modify_vless ;;
        2) modify_naive ;;
        0 | "") return ;;
        esac
    done
}

regenerate() {
    if ! confirm "将重新生成密码/UUID/密钥并重启，端口保持不变，继续？"; then
        return
    fi
    info "重新生成节点..."
    IPV4="" IPV6="" V4_COUNTRY="" V6_COUNTRY=""
    refresh_ips || true
    if [[ -z $IPV4 && -z $IPV6 ]]; then
        warn "无法获取公网 IP"
        pause
        return
    fi
    if naive_enabled; then
        check_naive_ipv6 || true
    fi
    if vless_enabled; then
        VLESS_UUID=$(gen_uuid)
        [[ -n $VLESS_UUID ]] || {
            warn "生成 UUID 失败"
            pause
            return
        }
        gen_reality
    fi
    if naive_enabled; then
        NAIVE_USER="u$(rand_str 8)"
        NAIVE_PASS=$(rand_str 24)
    fi
    if apply_config; then
        ok "已重新生成"
        show_result
    else
        warn "应用失败"
    fi
    pause
}

remove_vless_files() {
    unit_remove "$SB_SERVICE"
    kill_by_pattern "$SB_CORE run -c $SB_CONFIG" TERM
    sleep 1
    kill_by_pattern "$SB_CORE run -c $SB_CONFIG" KILL
    close_port "$VLESS_PORT"
    rm -f "$SB_CONFIG" "$SB_DIR/.check.log"
}

remove_naive_files() {
    unit_remove "$SB_NAIVE_SERVICE"
    kill_by_exe "$SB_CADDY" TERM
    sleep 1
    kill_by_exe "$SB_CADDY" KILL
    close_port "$NAIVE_PORT"
    [[ -f $SB_DIR/.port80 ]] && close_port 80
    rm -f "$SB_CADDYFILE" "$SB_DIR/.port80"
    rm -rf "$SB_DIR/caddy" "$SB_WWW"
}

add_vless() {
    if vless_enabled; then
        warn "Vless 配置已存在"
        pause
        return
    fi
    need_tty
    local other=""
    [[ ${NAIVE_INSTALLED:-0} == 1 ]] && other=$NAIVE_PORT
    VLESS_PORT=$(ask_port "Vless 端口" "${VLESS_PORT:-55201}" "$other")
    REALITY_SNI=$(ask_domain "Vless SNI" "${REALITY_SNI:-www.microsoft.com}")
    [[ -x $SB_CORE ]] || install_core
    VLESS_UUID=$(gen_uuid)
    gen_reality
    VLESS_INSTALLED=1
    save_meta
    if install_vless; then
        save_meta
        write_outputs
        ok "Vless 添加完成"
        show_result
    else
        remove_vless_files
        VLESS_INSTALLED=0
        VLESS_UUID=""
        REALITY_PVK=""
        REALITY_PBK=""
        save_meta
        write_outputs
        warn "Vless 添加失败"
    fi
    pause
}

add_naive() {
    if naive_enabled; then
        warn "Naive 配置已存在"
        pause
        return
    fi
    need_tty
    local other=""
    vless_enabled && other=$VLESS_PORT
    NAIVE_PORT=$(ask_port "Naive 端口" "${NAIVE_PORT:-55301}" "$other")
    prompt_naive_details
    NAIVE_INSTALLED=0
    save_meta
    if install_naive; then
        save_meta
        write_outputs
        ok "Naive 添加完成"
        show_result
    else
        warn "Naive 添加失败"
    fi
    pause
}

remove_vless() {
    if ! vless_enabled; then
        warn "Vless 未安装"
        pause
        return
    fi
    confirm "删除 Vless 配置？" || return
    remove_vless_files
    VLESS_INSTALLED=0
    VLESS_UUID=""
    REALITY_PVK=""
    REALITY_PBK=""
    save_meta
    write_outputs
    ok "Vless 已删除"
    pause
}

remove_naive() {
    if ! naive_enabled; then
        warn "Naive 未安装"
        pause
        return
    fi
    confirm "删除 Naive 配置？" || return
    remove_naive_files
    NAIVE_INSTALLED=3
    NAIVE_DOMAIN=""
    NAIVE_USER=""
    NAIVE_PASS=""
    save_meta
    write_outputs
    ok "Naive 已删除"
    pause
}

addremove_menu() {
    local c
    while :; do
        clear_screen
        section_header "增删配置"
        printf '  %s[1]%s 添加 Vless    %s\n' "$C_GREEN" "$C_END" "$(vless_state)"
        printf '  %s[2]%s 添加 Naive    %s\n' "$C_GREEN" "$C_END" "$(naive_state)"
        printf '  %s[3]%s 删除 Vless\n' "$C_GREEN" "$C_END"
        printf '  %s[4]%s 删除 Naive\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) add_vless ;;
        2) add_naive ;;
        3) remove_vless ;;
        4) remove_naive ;;
        0 | "") return ;;
        esac
    done
}

# ---------------------------------------------------------------- Argo
argo_install() {
    [[ -x $ARGO_BIN ]] && return 0
    local a
    case $ARCH in
    amd64) a=amd64 ;;
    arm64) a=arm64 ;;
    armv7) a=arm ;;
    *) warn "Argo 不支持此架构"; return 1 ;;
    esac
    mkdir -p "$SB_DIR/bin"
    info "下载 cloudflared..."
    http_get "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${a}" "$ARGO_BIN" || {
        rm -f "$ARGO_BIN"
        warn "cloudflared 下载失败"
        return 1
    }
    chmod 755 "$ARGO_BIN"
    "$ARGO_BIN" --version >/dev/null 2>&1 || {
        warn "cloudflared 无法运行"
        return 1
    }
}

argo_node_enabled() {
    [[ -n ${ARGO_NODE_PORT:-} && -n ${ARGO_NODE_UUID:-} && -n ${ARGO_NODE_PATH:-} ]] &&
        [[ ${ARGO_NODE_PROTOCOL:-} == vless || ${ARGO_NODE_PROTOCOL:-} == vmess ]]
}

argo_proto_label() {
    case ${ARGO_NODE_PROTOCOL:-vless} in
    vmess) printf 'Vmess' ;;
    *) printf 'Vless' ;;
    esac
}

argo_node_name() {
    local cc
    if [[ ${ARGO_IP_VERSION:-4} == 6 ]]; then
        cc=${V6_COUNTRY:-}
    else
        cc=${V4_COUNTRY:-}
    fi
    [[ -n $cc ]] || cc=xx
    printf '%s-%s-v%s' "$(printf '%s' "$cc" | tr '[:upper:]' '[:lower:]')" "$(argo_proto_label)" "${ARGO_IP_VERSION:-4}"
}

pick_port() {
    local p i
    for ((i = 0; i < 50; i++)); do
        p=$((10000 + RANDOM % 50000))
        port_listening tcp "$p" && continue
        printf '%s' "$p"
        return 0
    done
    printf '%s' "$((20000 + RANDOM % 20000))"
}

argo_state() {
    if [[ ! -x $ARGO_BIN ]]; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif argo_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

argo_node_state() {
    if ! argo_node_enabled; then
        printf '%s○ 未配置%s' "$C_GREY" "$C_END"
    elif argo_node_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

argo_quick_state() {
    if argo_quick_running && [[ -n ${ARGO_QUICK_HOST:-} ]]; then
        printf '%s%s%s' "$C_GREEN" "$ARGO_QUICK_HOST" "$C_END"
    else
        printf '%s未运行%s' "$C_GREY" "$C_END"
    fi
}

argo_domain() {
    local d=${ARGO_DOMAIN:-}
    if [[ -z $d && -f $ARGO_CFG ]]; then
        d=$(awk '/^[[:space:]]*-[[:space:]]*hostname:/{print $3; exit}' "$ARGO_CFG")
    fi
    printf '%s' "${d:-未配置}"
}

argo_fixed_state() {
    local d
    d=$(argo_domain)
    if [[ $d == 未配置 ]]; then
        printf '%s%s%s' "$C_GREY" "$d" "$C_END"
    elif argo_fixed_running; then
        printf '%s%s%s' "$C_GREEN" "$d" "$C_END"
    else
        printf '%s%s%s' "$C_YELLOW" "$d" "$C_END"
    fi
}

argo_header() {
    printf '\n  %s%ssb2%s  %s·%s  %s%sArgo%s\n' \
        "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$C_END" "$C_BOLD" "$C_CYAN" "$C_END"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
    printf '  cloudflared   %s\n' "$(argo_state)"
    printf '  节点服务      %s\n' "$(argo_node_state)"
    printf '  快速隧道      %s\n' "$(argo_quick_state)"
    printf '  固定隧道      %s\n' "$(argo_fixed_state)"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
}

write_argo_node_config() {
    if ! argo_node_enabled; then
        warn "Argo 节点未配置"
        return 1
    fi
    local tmp="$ARGO_NODE_CONFIG.tmp"
    mkdir -p "$SB_LOG"
    if [[ $ARGO_NODE_PROTOCOL == vmess ]]; then
        cat >"$tmp" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true,
    "output": "$SB_LOG/argo-node.log"
  },
  "inbounds": [
    {
      "type": "vmess",
      "tag": "argo-in",
      "listen": "127.0.0.1",
      "listen_port": $ARGO_NODE_PORT,
      "users": [
        {
          "name": "sb2",
          "uuid": "$ARGO_NODE_UUID",
          "alterId": 0
        }
      ],
      "transport": {
        "type": "ws",
        "path": "$ARGO_NODE_PATH"
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
    else
        cat >"$tmp" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true,
    "output": "$SB_LOG/argo-node.log"
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "argo-in",
      "listen": "127.0.0.1",
      "listen_port": $ARGO_NODE_PORT,
      "users": [
        {
          "name": "sb2",
          "uuid": "$ARGO_NODE_UUID",
          "flow": ""
        }
      ],
      "transport": {
        "type": "ws",
        "path": "$ARGO_NODE_PATH"
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
    fi
    if ! "$SB_CORE" check -c "$tmp" >"$SB_DIR/.check.log" 2>&1; then
        tail -n 5 "$SB_DIR/.check.log"
        rm -f "$tmp" "$SB_DIR/.check.log"
        warn "Argo 节点配置校验失败"
        return 1
    fi
    rm -f "$SB_DIR/.check.log"
    mv -f "$tmp" "$ARGO_NODE_CONFIG"
    chmod 600 "$ARGO_NODE_CONFIG"
}

install_argo_node_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service" <<EOF
[Unit]
Description=sb2 argo node (sing-box)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$SB_CORE run -c $ARGO_NODE_CONFIG
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_ARGO_NODE_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_ARGO_NODE_SERVICE}" <<EOF
#!/sbin/openrc-run

name="$SB_ARGO_NODE_SERVICE"
description="sb2 argo node (sing-box)"

command="$SB_CORE"
command_args="run -c $ARGO_NODE_CONFIG"
command_background=true
pidfile="/run/${SB_ARGO_NODE_SERVICE}.pid"
output_log="$SB_LOG/argo-node.out.log"
error_log="$SB_LOG/argo-node.err.log"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_ARGO_NODE_SERVICE}"
        unit_ctl enable "$SB_ARGO_NODE_SERVICE"
        ;;
    esac
}

argo_node_restart() {
    if ! argo_node_enabled; then
        warn "Argo 节点未配置"
        return 1
    fi
    if argo_node_running; then
        unit_ctl restart "$SB_ARGO_NODE_SERVICE"
    else
        unit_ctl start "$SB_ARGO_NODE_SERVICE"
    fi
    if ! wait_port tcp "$ARGO_NODE_PORT"; then
        warn "Argo 节点服务启动失败"
        [[ -f $SB_LOG/argo-node.log ]] && tail -n 10 "$SB_LOG/argo-node.log"
        return 1
    fi
}

argo_service() {
    case $INIT in
    systemd)
        cat >"/etc/systemd/system/${SB_ARGO_SERVICE}.service" <<EOF
[Unit]
Description=sb2 argo tunnel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=$ARGO_BIN --edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        unit_ctl enable "$SB_ARGO_SERVICE"
        ;;
    openrc)
        cat >"/etc/init.d/${SB_ARGO_SERVICE}" <<EOF
#!/sbin/openrc-run

name="$SB_ARGO_SERVICE"
description="sb2 argo tunnel"

command="$ARGO_BIN"
command_args="--edge-ip-version $ARGO_IP_VERSION --protocol http2 tunnel --config $ARGO_CFG run"
command_background=true
pidfile="/run/${SB_ARGO_SERVICE}.pid"

supervisor=supervise-daemon

depend() {
    need net
    after firewall
}
EOF
        chmod +x "/etc/init.d/${SB_ARGO_SERVICE}"
        unit_ctl enable "$SB_ARGO_SERVICE"
        ;;
    esac
}

argo_svc_start() {
    if [[ ! -f $ARGO_CFG ]]; then
        warn "固定隧道未配置"
        return 1
    fi
    if [[ -f $ARGO_NODE_CONFIG ]]; then
        argo_node_restart || return 1
    fi
    if argo_fixed_running; then
        unit_ctl restart "$SB_ARGO_SERVICE"
    else
        unit_ctl start "$SB_ARGO_SERVICE"
    fi
    sleep 2
    if ! argo_fixed_running; then
        warn "cloudflared 启动失败"
        [[ -f $ARGO_LOG ]] && tail -n 20 "$ARGO_LOG"
        return 1
    fi
}

argo_svc_stop() {
    unit_ctl stop "$SB_ARGO_SERVICE"
}

argo_quick_stop() {
    local pid
    if argo_quick_running; then
        pid=$(cat "$ARGO_PID" 2>/dev/null)
        kill "$pid" 2>/dev/null
        rm -f "$ARGO_PID"
    fi
    if [[ -n ${ARGO_QUICK_HOST:-} ]]; then
        ARGO_QUICK_HOST=""
        save_meta
    fi
}

choose_argo_protocol() {
    local c
    while :; do
        c=$(ask "协议 [1] Vless / [2] Vmess" "1")
        case $c in
        1 | Vless | vless)
            printf 'vless'
            return 0
            ;;
        2 | Vmess | vmess)
            printf 'vmess'
            return 0
            ;;
        *) tty_red "  请输入 1 或 2" ;;
        esac
    done
}

choose_argo_ipver() {
    local v
    while :; do
        v=$(ask "Argo 边缘 IP 版本 [4/6]" "4")
        case $v in
        4)
            printf '4'
            return 0
            ;;
        6)
            if [[ -z $IPV6 ]]; then
                tty_red "  IPv6 不可用，请选择 4"
                continue
            fi
            printf '6'
            return 0
            ;;
        *) tty_red "  请输入 4 或 6" ;;
        esac
    done
}

setup_argo_node() {
    local proto=$1 ipver=$2
    [[ -x $SB_CORE ]] || {
        warn "sing-box 未安装"
        return 1
    }
    ARGO_NODE_PROTOCOL=$proto
    ARGO_IP_VERSION=$ipver
    ARGO_NODE_PORT=$(pick_port)
    ARGO_NODE_UUID=$(gen_uuid)
    [[ -n $ARGO_NODE_UUID ]] || {
        warn "生成 UUID 失败"
        return 1
    }
    ARGO_NODE_PATH="/${ARGO_NODE_UUID%%-*}"
    if [[ $ipver == 6 ]]; then
        [[ -n $V6_COUNTRY ]] || V6_COUNTRY=$(fetch_country 6) || V6_COUNTRY=""
    else
        [[ -n $V4_COUNTRY ]] || V4_COUNTRY=$(fetch_country 4) || V4_COUNTRY=""
    fi
    write_argo_node_config || return 1
    install_argo_node_service
    argo_node_restart || return 1
    save_meta
    return 0
}

vless_ws_link() {
    local name=$1 addr=$2 port=$3 host=$4 path=$5 security=$6 params
    params="encryption=none&security=$security&type=ws&host=$(urlencode "$host")&path=$(urlencode "$path")"
    [[ $security == tls ]] && params+="&sni=$(urlencode "$host")"
    printf 'vless://%s@%s:%s?%s#%s\n' "$ARGO_NODE_UUID" "$addr" "$port" "$params" "$(urlencode "$name")"
}

vmess_ws_link() {
    local name=$1 addr=$2 port=$3 host=$4 path=$5 tls=$6 json sni=""
    [[ $tls == tls ]] && sni=$host
    json=$(printf '{"v":"2","ps":"%s","add":"%s","port":"%s","id":"%s","aid":"0","scy":"auto","net":"ws","type":"none","host":"%s","path":"%s","tls":"%s","sni":"%s"}' \
        "$(esc "$name")" "$(esc "$addr")" "$port" "$ARGO_NODE_UUID" "$(esc "$host")" "$(esc "$path")" "$tls" "$(esc "$sni")")
    printf 'vmess://%s\n' "$(printf '%s' "$json" | base64 | tr -d '\n')"
}

write_argo_links() {
    local host=$1 name tmp="$ARGO_LINKS.tmp"
    if [[ -z $host || -z $ARGO_NODE_UUID || -z $ARGO_NODE_PATH ]]; then
        warn "Argo 节点信息不完整"
        return 1
    fi
    name=$(argo_node_name)
    {
        echo "# Argo 节点（${ARGO_NODE_PROTOCOL}）"
        if [[ $ARGO_NODE_PROTOCOL == vmess ]]; then
            vmess_ws_link "$name" "$host" 443 "$host" "$ARGO_NODE_PATH" tls
            vmess_ws_link "${name}-80" "$host" 80 "$host" "$ARGO_NODE_PATH" ""
        else
            vless_ws_link "$name" "$host" 443 "$host" "$ARGO_NODE_PATH" tls
            vless_ws_link "${name}-80" "$host" 80 "$host" "$ARGO_NODE_PATH" none
        fi
        echo "# TLS 端口可改为 2053 2083 2087 2096 8443"
        echo "# 非 TLS 端口可改为 8080 8880 2052 2082 2086 2095（Cloudflare 需关闭 Always Use HTTPS）"
    } >"$tmp"
    mv -f "$tmp" "$ARGO_LINKS"
    chmod 600 "$ARGO_LINKS"
}

show_argo_result() {
    if [[ ! -s $ARGO_LINKS ]]; then
        warn "尚未生成 Argo 节点信息"
        return 1
    fi
    echo
    echo "========== Argo 节点信息 =========="
    cat "$ARGO_LINKS"
    echo
    echo "节点文件: $ARGO_LINKS"
    echo "本地入站: 127.0.0.1:$ARGO_NODE_PORT"
    echo "=================================="
    echo
}

argo_quick() {
    section_header "快速隧道"
    argo_install || return 1
    if argo_fixed_running; then
        warn "固定隧道正在运行，请先在「状态/启停」中停止固定隧道"
        return 1
    fi
    unit_remove "$SB_ARGO_SERVICE"
    rm -f "$ARGO_CFG"
    ARGO_DOMAIN=""
    save_meta
    rm -f "$ARGO_LINKS"
    local proto ipver host i url
    proto=$(choose_argo_protocol) || return 1
    ipver=$(choose_argo_ipver) || return 1
    if argo_quick_running; then
        kill "$(cat "$ARGO_PID")" 2>/dev/null
        rm -f "$ARGO_PID"
        sleep 1
    fi
    ARGO_QUICK_HOST=""
    save_meta
    setup_argo_node "$proto" "$ipver" || return 1
    nohup "$ARGO_BIN" tunnel --url "http://localhost:$ARGO_NODE_PORT" --no-autoupdate \
        --edge-ip-version "$ipver" --protocol http2 >"$ARGO_LOG" 2>&1 &
    echo $! >"$ARGO_PID"
    info "等待 Argo 分配地址..."
    for ((i = 0; i < 20; i++)); do
        url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$ARGO_LOG" 2>/dev/null | head -n1)
        [[ $url ]] && break
        sleep 1
    done
    if [[ -z $url ]]; then
        warn "获取地址失败，查看日志: $ARGO_LOG"
        return 1
    fi
    host=${url#https://}
    ARGO_QUICK_HOST=$host
    save_meta
    write_argo_links "$host" || return 1
    ok "快速隧道已启动: https://$host"
    show_argo_result
    echo "注意：快速隧道在重启服务器或重新创建后失效"
}

argo_fixed() {
    section_header "固定隧道"
    argo_install || return 1
    if argo_quick_running; then
        warn "检测到快速隧道正在运行，已停止快速隧道"
        argo_quick_stop
    fi
    ARGO_QUICK_HOST=""
    rm -f "$ARGO_LINKS"
    save_meta
    local domain name tunnel_id proto ipver
    proto=$(choose_argo_protocol) || return 1
    ipver=$(choose_argo_ipver) || return 1
    [[ -f /root/.cloudflared/cert.pem ]] || {
        info "首次使用，请按提示登录 Cloudflare..."
        "$ARGO_BIN" tunnel login || {
            warn "登录失败"
            return 1
        }
    }
    "$ARGO_BIN" tunnel list 2>/dev/null
    echo
    domain=$(ask_domain "绑定域名（如 sb.example.com）" "")
    [[ -n $domain ]] || {
        warn "域名不能为空"
        return 1
    }
    name="sb2-$(tr '[:upper:]' '[:lower:]' <<<"$domain" | tr '.' '-')"
    name=${name:0:40}
    name=${name%-}
    if ! "$ARGO_BIN" tunnel list 2>/dev/null | awk '{print $2}' | grep -qx "$name"; then
        "$ARGO_BIN" tunnel create "$name" >/dev/null || {
            warn "创建隧道失败"
            return 1
        }
    fi
    tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    [[ $tunnel_id ]] || {
        warn "未找到隧道"
        return 1
    }
    if [[ ! -f /root/.cloudflared/$tunnel_id.json ]]; then
        "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
        "$ARGO_BIN" tunnel create "$name" >/dev/null || {
            warn "重建隧道失败"
            return 1
        }
        tunnel_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
        [[ $tunnel_id ]] || {
            warn "重建隧道失败"
            return 1
        }
        [[ -f /root/.cloudflared/$tunnel_id.json ]] || {
            warn "隧道凭据缺失"
            return 1
        }
    fi
    "$ARGO_BIN" tunnel route dns --overwrite-dns "$name" "$domain" >/dev/null 2>&1 || {
        warn "绑定域名失败"
        return 1
    }
    setup_argo_node "$proto" "$ipver" || return 1
    ARGO_DOMAIN=$domain
    cat >"$ARGO_CFG" <<EOF
tunnel: $tunnel_id
credentials-file: /root/.cloudflared/$tunnel_id.json

ingress:
  - hostname: $domain
    service: http://localhost:$ARGO_NODE_PORT
  - service: http_status:404
EOF
    chmod 600 "$ARGO_CFG"
    argo_service
    if argo_svc_start; then
        save_meta
        write_argo_links "$domain" || return 1
        ok "固定隧道已启动: https://$domain"
        show_argo_result
    else
        warn "固定隧道启动失败"
        return 1
    fi
}

argo_status() {
    clear_screen
    section_header "Argo 状态"
    if [[ ! -x $ARGO_BIN ]]; then
        warn "cloudflared 未安装"
        pause
        return
    fi
    printf '  cloudflared: %s\n' "$(argo_state)"
    printf '  Argo 节点: %s\n' "$(argo_node_state)"
    printf '  快速隧道: %s\n' "$(argo_quick_state)"
    printf '  固定隧道: %s\n\n' "$(argo_fixed_state)"
    "$ARGO_BIN" tunnel list 2>/dev/null
    printf '\n%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
    printf '  %s[1]%s 启动固定隧道  %s[2]%s 停止全部隧道  %s[3]%s 重启固定隧道\n' \
        "$C_GREEN" "$C_END" "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
    printf '  %s[0]%s 返回\n\n' "$C_GREEN" "$C_END"
    local a
    read -rp "请选择: " a
    case $a in
    1)
        if argo_svc_start; then ok "已启动"; fi
        ;;
    2)
        argo_svc_stop
        argo_quick_stop
        ok "已停止"
        ;;
    3)
        argo_svc_stop
        sleep 1
        if argo_svc_start; then ok "已重启"; fi
        ;;
    0 | "") return ;;
    esac
    [[ $a != 0 && $a != "" ]] && pause
}

argo_delete_tunnel() {
    clear_screen
    section_header "删除 Argo 隧道"
    if [[ ! -x $ARGO_BIN ]]; then
        warn "cloudflared 未安装"
        return
    fi
    "$ARGO_BIN" tunnel list 2>/dev/null
    local name current_id del_id
    read -rp "要删除的隧道名称: " name
    [[ -n $name ]] || return
    confirm "确认删除隧道 $name？" || return
    current_id=$(awk '/^tunnel:/{print $2; exit}' "$ARGO_CFG" 2>/dev/null)
    del_id=$("$ARGO_BIN" tunnel list 2>/dev/null | awk -v n="$name" '$2==n{print $1; exit}')
    "$ARGO_BIN" tunnel cleanup "$name" >/dev/null 2>&1
    "$ARGO_BIN" tunnel delete "$name" >/dev/null 2>&1
    if [[ -n $current_id && $current_id == "$del_id" ]]; then
        argo_svc_stop
        rm -f "$ARGO_CFG"
        ARGO_DOMAIN=""
        save_meta
        if ! argo_quick_running; then
            rm -f "$ARGO_LINKS"
        fi
    fi
    ok "已删除隧道: $name"
}

argo_uninstall() {
    clear_screen
    section_header "卸载 Argo"
    confirm "卸载 Argo（保留 Vless/Naive 主节点）？" || return
    unit_remove "$SB_ARGO_SERVICE"
    unit_remove "$SB_ARGO_NODE_SERVICE"
    kill_by_exe "$ARGO_BIN" TERM
    kill_by_pattern "$SB_CORE run -c $ARGO_NODE_CONFIG" TERM
    sleep 1
    kill_by_exe "$ARGO_BIN" KILL
    kill_by_pattern "$SB_CORE run -c $ARGO_NODE_CONFIG" KILL
    rm -f "$ARGO_BIN" "$ARGO_CFG" "$ARGO_LOG" "$ARGO_PID" "$ARGO_NODE_CONFIG" "$ARGO_LINKS" \
        "/run/${SB_ARGO_SERVICE}.pid" "/run/${SB_ARGO_NODE_SERVICE}.pid"
    rm -rf /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared
    ARGO_NODE_PORT=""
    ARGO_NODE_PROTOCOL=""
    ARGO_NODE_UUID=""
    ARGO_NODE_PATH=""
    ARGO_IP_VERSION="4"
    ARGO_QUICK_HOST=""
    ARGO_DOMAIN=""
    save_meta
    ok "Argo 已卸载"
}

argo_menu() {
    local c
    while :; do
        clear_screen
        argo_header
        printf '  %s[1]%s 快速隧道      %s[2]%s 固定隧道\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 状态/启停     %s[4]%s 删除隧道\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[5]%s 卸载 Argo\n' "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[0]%s 返回主菜单\n\n' "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) argo_quick; pause ;;
        2) argo_fixed; pause ;;
        3) argo_status ;;
        4) argo_delete_tunnel; pause ;;
        5) argo_uninstall; pause ;;
        0 | "") return ;;
        esac
    done
}

# ---------------------------------------------------------------- 删除
remove_self() {
    local self p
    self=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]:-$0}")
    for p in "$self" "$SB_BIN" "$SB_DIR/sb2.sh" /root/sb2.sh /tmp/sb2.sh /usr/bin/sb2; do
        [[ -n $p ]] || continue
        case $p in
        /bin/* | /usr/bin/bash | /usr/bin/sh | /dev/* | /proc/* | /) continue ;;
        esac
        [[ -L $p || -f $p ]] || continue
        if [[ $p == "$self" || $p == "$SB_BIN" || $p == "$SB_DIR/sb2.sh" ]] ||
            grep -q 'SB_REPO="flyto23/sb2"' "$p" 2>/dev/null; then
            rm -f -- "$p" 2>/dev/null || true
        fi
    done
}

delete_all() {
    local ans i left=() p
    echo -e "${C_RED}${C_BOLD}警告: 将删除脚本、节点配置、证书、服务、日志和 Argo 文件，且不可恢复。${C_END}"
    read -rp "确认删除? [y/N]: " ans
    [[ $ans == [yY] ]] || {
        echo "已取消"
        return
    }

    if [[ -f $SB_META ]]; then
        load_meta
    fi

    info "停止并删除服务"
    unit_remove "$SB_SERVICE"
    unit_remove "$SB_NAIVE_SERVICE"
    unit_remove "$SB_ARGO_SERVICE"
    unit_remove "$SB_ARGO_NODE_SERVICE"

    kill_by_exe "$SB_CORE" TERM
    kill_by_exe "$SB_CADDY" TERM
    kill_by_exe "$ARGO_BIN" TERM
    for ((i = 0; i < 5; i++)); do
        if ! proc_running "$SB_CORE" && ! proc_running "$SB_CADDY" && ! proc_running "$ARGO_BIN"; then
            break
        fi
        sleep 1
    done
    kill_by_exe "$SB_CORE" KILL
    kill_by_exe "$SB_CADDY" KILL
    kill_by_exe "$ARGO_BIN" KILL
    sleep 1

    info "清理防火墙放行"
    close_port "$VLESS_PORT"
    close_port "$NAIVE_PORT"
    [[ -f $SB_DIR/.port80 ]] && close_port 80

    info "删除文件和配置"
    rm -f "$SB_BIN" /usr/bin/sb2
    rm -f "/etc/systemd/system/${SB_SERVICE}.service" \
        "/etc/systemd/system/${SB_NAIVE_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service"
    rm -f "/etc/systemd/system/multi-user.target.wants/${SB_SERVICE}.service" \
        "/etc/systemd/system/multi-user.target.wants/${SB_NAIVE_SERVICE}.service" \
        "/etc/systemd/system/multi-user.target.wants/${SB_ARGO_SERVICE}.service" \
        "/etc/systemd/system/multi-user.target.wants/${SB_ARGO_NODE_SERVICE}.service"
    rm -f "/etc/init.d/${SB_SERVICE}" "/etc/init.d/${SB_NAIVE_SERVICE}" "/etc/init.d/${SB_ARGO_SERVICE}" \
        "/etc/init.d/${SB_ARGO_NODE_SERVICE}"
    rm -f "/run/${SB_SERVICE}.pid" "/run/${SB_NAIVE_SERVICE}.pid" "/run/${SB_ARGO_SERVICE}.pid" \
        "/run/${SB_ARGO_NODE_SERVICE}.pid"
    rm -rf "$SB_DIR" /var/log/sb2
    rm -rf /root/.cloudflared /etc/cloudflared /root/.cache/cloudflared
    if [[ $INIT == systemd ]]; then
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    remove_old_shortcuts

    info "删除脚本自身"
    remove_self
    hash -r 2>/dev/null || true

    for p in "$SB_DIR" "$SB_BIN" /root/.cloudflared "/etc/systemd/system/${SB_SERVICE}.service" \
        "/etc/systemd/system/${SB_NAIVE_SERVICE}.service" "/etc/systemd/system/${SB_ARGO_SERVICE}.service" \
        "/etc/systemd/system/${SB_ARGO_NODE_SERVICE}.service"; do
        if [[ -e $p || -L $p ]]; then
            left+=("$p")
        fi
    done
    command -v sb2 >/dev/null 2>&1 && left+=("命令 sb2 仍在: $(command -v sb2)")
    for p in "$VLESS_PORT" "$NAIVE_PORT"; do
        [[ -n $p ]] || continue
        port_listening tcp "$p" && left+=("端口 $p 仍被监听")
    done

    echo
    if [[ ${#left[@]} -eq 0 ]]; then
        ok "卸载完成，已无残留"
    else
        warn "卸载完成，但以下内容仍在，需手动处理："
        printf '  - %s\n' "${left[@]}"
    fi
    exit 0
}

# ---------------------------------------------------------------- 主菜单
vless_state() {
    if ! vless_enabled; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif is_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

naive_state() {
    if ! naive_enabled; then
        printf '%s○ 未安装%s' "$C_GREY" "$C_END"
    elif naive_running; then
        printf '%s● 运行中%s' "$C_GREEN" "$C_END"
    else
        printf '%s● 已停止%s' "$C_RED" "$C_END"
    fi
}

menu_header() {
    printf '\n  %s%ssb2%s  %s·%s  %ssing-box %s%s\n' \
        "$C_BOLD" "$C_CYAN" "$C_END" "$C_GREY" "$C_END" "$C_GREY" "$(core_ver)" "$C_END"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
    printf '  %-14s %s%-10s%s  %s\n' "Vless" "$C_GREY" "${VLESS_PORT}/tcp" "$C_END" "$(vless_state)"
    printf '  %-14s %s%-10s%s  %s\n' "Naive" "$C_GREY" "${NAIVE_PORT}/tcp" "$C_END" "$(naive_state)"
    printf '  %s──────────────────────────────────────────────%s\n' "$C_GREY" "$C_END"
}

section_header() {
    local title=$1 sub=${2:-}
    printf '\n%s------------------------------------------------%s\n' "$C_CYAN" "$C_END"
    printf '  %s%s%s' "$C_BOLD" "$title" "$C_END"
    [[ -n $sub ]] && printf '  %s%s%s' "$C_GREY" "$sub" "$C_END"
    printf '\n%s------------------------------------------------%s\n' "$C_CYAN" "$C_END"
}

menu() {
    local c
    while :; do
        clear_screen
        menu_header
        printf '  %s[1]%s 更新脚本        %s[4]%s 增删配置\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[2]%s 配置信息        %s[5]%s 重新生成配置\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '  %s[3]%s 修改配置        %s[6]%s Argo 管理\n' \
            "$C_GREEN" "$C_END" "$C_GREEN" "$C_END"
        printf '%s------------------------------------------------%s\n' "$C_GREY" "$C_END"
        printf '  %s[88]%s 删除脚本      %s[0]%s 退出脚本\n\n' \
            "$C_RED" "$C_END" "$C_GREEN" "$C_END"
        read -rp "请选择: " c
        case $c in
        1) update_script; pause ;;
        2) show_info; pause ;;
        3) modify_menu ;;
        4) addremove_menu ;;
        5) regenerate ;;
        6) argo_menu ;;
        88) delete_all ;;
        0 | "") show_result; echo "已退出"; return ;;
        esac
    done
}

# ---------------------------------------------------------------- 入口
main() {
    check_root
    case ${1:-} in
    -v | --version)
        echo "sb2 $SB_VER"
        return
        ;;
    install | --install)
        do_install
        return
        ;;
    esac
    if [[ ! -f $SB_META || ! -x $SB_CORE ]]; then
        do_install
        return
    fi
    detect_pm
    detect_arch
    detect_init
    load_meta
    if [[ -n $IPV4 && -z $V4_COUNTRY ]] || [[ -n $IPV6 && -z $V6_COUNTRY ]]; then
        refresh_countries
        save_meta
        write_outputs >/dev/null 2>&1 || true
    fi
    menu
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi

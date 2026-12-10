#!/usr/bin/env bash
# ==============================================================================
#  LissVPN Node Orchestrator & Diagnostic Toolkit v5.0.0 (node-mgr)
#  Repository: https://github.com/Lissovich-Liss/vpn-node
#  Remnawave API Auto-Deploy • Caddy L4 (Reality Vision + XHTTP Reality)
#  nftables Shield (Blocklists + CGNAT-safe Fail2ban) • Censor/Geo/IPQuality
#  Cloudflare WARP AI Routing (Gemini + OpenAI) • Highload + CAKE
# ==============================================================================

set -Eeuo pipefail

# Принудительная UTF-8 локаль без побайтового разрыва символов
if locale -a 2>/dev/null | grep -qiE '^C\.UTF-8$|^C\.utf8$'; then
    export LC_ALL=C.UTF-8 LANG=C.UTF-8
elif locale -a 2>/dev/null | grep -qiE '^en_US\.UTF-8$|^en_US\.utf8$'; then
    export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
fi

if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
    echo "Ошибка: требуется bash версии 4.0 или выше (текущая: $BASH_VERSION)" >&2
    exit 1
fi

# ═══════════════════════════════════════════════════════════════════
#  Фирменная палитра LissVPN (Dark Graphite #151419 + Lava Orange #F56E0F)
# ═══════════════════════════════════════════════════════════════════
readonly ORANGE=$'\033[38;2;245;110;15m'
readonly GRAPHITE=$'\033[38;2;110;118;129m'
readonly SLATE=$'\033[38;2;175;184;193m'
readonly WHITE=$'\033[38;2;251;251;251m'
readonly GREEN=$'\033[38;2;46;204;113m'
readonly YELLOW=$'\033[38;2;241;196;15m'
readonly RED=$'\033[38;2;231;76;60m'
readonly CYAN=$'\033[38;2;52;152;219m'
readonly NC=$'\033[0m'
readonly BOLD=$'\033[1m'
readonly DIM=$'\033[2m'

# ═══════════════════════════════════════════════════════════════════
#  Константы, пути и стейт диагностики
# ═══════════════════════════════════════════════════════════════════
readonly SCRIPT_VERSION="5.0.0"
readonly BIN_PATH="/usr/local/bin/node-mgr"
readonly REPO_RAW_URL="https://raw.githubusercontent.com/Lissovich-Liss/vpn-node/main/node-mgr.sh"
readonly INSTALL_LOG="/var/log/remnanode-install.log"

readonly ND_STATE_DIR="/var/lib/node-mgr"
readonly FINDINGS_FILE="${ND_STATE_DIR}/findings.env"
readonly FIX_LOG="${ND_STATE_DIR}/applied-fixes.log"
readonly API_STATE_FILE="${ND_STATE_DIR}/remnawave-api.env"
readonly WARP_STATE_FILE="${ND_STATE_DIR}/warp.env"
readonly PROTECT_OUT_DIR="${ND_STATE_DIR}/protect"
readonly SHIELD_CONF="/etc/node-mgr-shield.conf"
readonly SHIELD_DIR="${ND_STATE_DIR}/shield"
readonly SHIELD_NFT_TABLE="liss_shield"
readonly RC_CANCEL=130
readonly ND_DROPIN_PREFIX="99-lissvpn"
readonly ND_BOX_W=70

readonly INSTALL_DIR="/opt"
readonly REMNANODE_DIR="${INSTALL_DIR}/remnanode"
readonly REMNANODE_DATA_DIR="/var/lib/remnanode"
readonly CADDY_DIR="${INSTALL_DIR}/selfsteel"
readonly CADDY_HTML_DIR="${INSTALL_DIR}/html"
readonly MONITORING_DIR="${INSTALL_DIR}/monitoring"
readonly WARP_DIR="${INSTALL_DIR}/warp"
readonly CADDY_CONTAINER_NAME="caddy-remnawave"
readonly WARP_CONTAINER_NAME="warp-proxy"
readonly CADDY_DATA_VOL="selfsteel_caddy_data_selfsteal"
readonly CADDY_CONFIG_VOL="selfsteel_caddy_config_selfsteal"
readonly DEFAULT_PORT="9443"
readonly DEFAULT_VISION_PORT="10443"
readonly DEFAULT_XHTTP_PORT="10444"
readonly DEFAULT_WARP_SOCKS_PORT="40000"
readonly DEFAULT_XHTTP_PATH="/api/v3/sync/r1"

CADVISOR_VERSION="0.53.0"
NODE_EXPORTER_VERSION="1.9.1"
VMAGENT_VERSION="1.123.0"

mkdir -p "$(dirname "$INSTALL_LOG")" "$ND_STATE_DIR" 2>/dev/null || true
if [ -f "$INSTALL_LOG" ] && [ "$(stat -c%s "$INSTALL_LOG" 2>/dev/null || echo 0)" -gt 5242880 ]; then
    tail -n 2000 "$INSTALL_LOG" > "${INSTALL_LOG}.tmp" && mv -f "${INSTALL_LOG}.tmp" "$INSTALL_LOG"
fi
echo "--- Запуск LissVPN Node Orchestrator v${SCRIPT_VERSION}: $(date -u +'%Y-%m-%d %H:%M:%S UTC') ---" >> "$INSTALL_LOG" 2>/dev/null || true

TEMP_FILES=()

_cleanup_on_exit() {
    local exit_code=$?
    if [ "${_RESTORE_AUTO_UPDATES:-false}" = true ]; then
        restore_auto_updates 2>/dev/null || true
    fi
    for f in "${TEMP_FILES[@]}"; do
        rm -f "$f" 2>/dev/null || true
    done
    return $exit_code
}

trap 'log_error "Сбой на строке $LINENO (код: $?). Команда: $BASH_COMMAND"' ERR
trap '_cleanup_on_exit' EXIT

# ═══════════════════════════════════════════════════════════════════
#  Переменные окружения и Non-interactive параметры
# ═══════════════════════════════════════════════════════════════════
NON_INTERACTIVE="${NON_INTERACTIVE:-false}"
CONFIG_FILE="${CONFIG_FILE:-/etc/remnanode-install.conf}"

# Переменные для API-автоматизации Remnawave (Caddy L4: Reality Vision + XHTTP Reality + WARP)
REMNAWAVE_API_URL="${REMNAWAVE_API_URL:-}"
REMNAWAVE_API_TOKEN="${REMNAWAVE_API_TOKEN:-}"
NODE_NAME="${NODE_NAME:-}"
NODE_ADDRESS="${NODE_ADDRESS:-}"
SELF_STEAL_DOMAIN="${SELF_STEAL_DOMAIN:-}"
XHTTP_STEAL_DOMAIN="${XHTTP_STEAL_DOMAIN:-}"
XHTTP_PATH="${XHTTP_PATH:-}"
CFG_FINGERPRINT="${CFG_FINGERPRINT:-chrome}"
CFG_HOST_TAG="${CFG_HOST_TAG:-}"
CFG_HOST_HIDDEN="${CFG_HOST_HIDDEN:-n}"
SELF_STEAL_PORT="${SELF_STEAL_PORT:-$DEFAULT_PORT}"
VISION_INBOUND_PORT="${VISION_INBOUND_PORT:-$DEFAULT_VISION_PORT}"
XHTTP_INBOUND_PORT="${XHTTP_INBOUND_PORT:-$DEFAULT_XHTTP_PORT}"

# Роль сервера: exit (зарубежная выходная нода + WARP для ИИ) | relay (РФ-мост на зарубежную ноду + YouTube/.ru DIRECT)
CFG_NODE_ROLE="${CFG_NODE_ROLE:-exit}"
RELAY_EXIT_ADDRESS="${RELAY_EXIT_ADDRESS:-}"
RELAY_EXIT_SNI="${RELAY_EXIT_SNI:-}"
RELAY_EXIT_PORT="${RELAY_EXIT_PORT:-443}"
RELAY_EXIT_UUID="${RELAY_EXIT_UUID:-}"
RELAY_EXIT_PBK="${RELAY_EXIT_PBK:-}"
RELAY_EXIT_SID="${RELAY_EXIT_SID:-}"
RELAY_EXIT_FP="${RELAY_EXIT_FP:-chrome}"
CFG_RELAY_YOUTUBE_DIRECT="${CFG_RELAY_YOUTUBE_DIRECT:-n}"
CFG_RELAY_RU_DIRECT="${CFG_RELAY_RU_DIRECT:-y}"

# Cloudflare WARP SOCKS5 Proxy (caomingjun/warp -> 127.0.0.1:40000 для Gemini + всех ИИ)
CFG_ENABLE_WARP="${CFG_ENABLE_WARP:-y}"
WARP_SOCKS_PORT="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"
WARP_LICENSE_KEY="${WARP_LICENSE_KEY:-}"
WARP_EXIT_IP=""
WARP_COLO=""
WARP_PRIVATE_KEY="${WARP_PRIVATE_KEY:-}"
WARP_IPV6="${WARP_IPV6:-}"
WARP_RESERVED="${WARP_RESERVED:-}"
WARP_ENDPOINT="${WARP_ENDPOINT:-engage.cloudflareclient.com:2408}"
WARP_PUBLIC_KEY="${WARP_PUBLIC_KEY:-bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=}"

# Классические CFG_* переменные (совместимость)
CFG_SECRET_KEY="${CFG_SECRET_KEY:-}"
CFG_NODE_PORT="${CFG_NODE_PORT:-3000}"
CFG_PANEL_IP="${CFG_PANEL_IP:-}"
CFG_INSTALL_XRAY="${CFG_INSTALL_XRAY:-y}"
CFG_DOMAIN="${CFG_DOMAIN:-}"
CFG_CERT_TYPE="${CFG_CERT_TYPE:-1}"
CFG_CLOUDFLARE_TOKEN="${CFG_CLOUDFLARE_TOKEN:-}"
CFG_CADDY_PORT="${CFG_CADDY_PORT:-$DEFAULT_PORT}"
CFG_APPLY_NETWORK="${CFG_APPLY_NETWORK:-y}"
CFG_SETUP_UFW="${CFG_SETUP_UFW:-y}"
CFG_INSTALL_FAIL2BAN="${CFG_INSTALL_FAIL2BAN:-y}"
CFG_INSTALL_NETBIRD="${CFG_INSTALL_NETBIRD:-n}"
CFG_NETBIRD_SETUP_KEY="${CFG_NETBIRD_SETUP_KEY:-}"
CFG_INSTALL_MONITORING="${CFG_INSTALL_MONITORING:-n}"
CFG_INSTANCE_NAME="${CFG_INSTANCE_NAME:-}"
CFG_GRAFANA_IP="${CFG_GRAFANA_IP:-}"

# Shield / nftables Anti-Scanner / CGNAT-safe Fail2ban / IPQuality
CFG_STEALTH_ICMP="${CFG_STEALTH_ICMP:-y}"
CFG_DOCKER_GUARD="${CFG_DOCKER_GUARD:-y}"
CFG_BAN_SCOPE="${CFG_BAN_SCOPE:-except-xray}"
CFG_BLOCKLISTS="${CFG_BLOCKLISTS:-antiscanner skipa}"
BLOCKLIST_URL_antiscanner="${BLOCKLIST_URL_antiscanner:-https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/main/public/antiscanner.list}"
BLOCKLIST_URL_skipa="${BLOCKLIST_URL_skipa:-https://raw.githubusercontent.com/tread-lightly/CyberOK_Skipa_ips/main/lists/skipa_cidr.txt}"
CFG_TRUSTED_IPS="${CFG_TRUSTED_IPS:-}"
CFG_TG_BOT_TOKEN="${CFG_TG_BOT_TOKEN:-}"
CFG_TG_CHAT_ID="${CFG_TG_CHAT_ID:-}"
CFG_ABUSEIPDB_KEY="${CFG_ABUSEIPDB_KEY:-}"

STATUS_NETWORK="пропущен"
STATUS_DOCKER="пропущен"
STATUS_CADDY="пропущен"
STATUS_WARP="пропущен"
STATUS_API="пропущен"
STATUS_REMNANODE="пропущен"
STATUS_UFW="пропущен"
STATUS_FAIL2BAN="пропущен"
STATUS_NETBIRD="пропущен"
STATUS_MONITORING="пропущен"

DETAIL_REMNANODE_PORT=""
DETAIL_PANEL_IP=""
DETAIL_CADDY_DOMAIN=""
DETAIL_XHTTP_DOMAIN=""
DETAIL_CADDY_PORT=""
DETAIL_NODE_UUID=""
DETAIL_PROFILE_UUID=""
DETAIL_HOST_UUID=""
DETAIL_XHTTP_HOST_UUID=""
DETAIL_WARP_IPV6=""
DETAIL_NETBIRD_IP=""
DETAIL_GRAFANA_IP=""
NODE_IP=""
OS=""
PKG_MANAGER=""

# ═══════════════════════════════════════════════════════════════════
#  UI-примитивы (прямой вывод в TTY)
# ═══════════════════════════════════════════════════════════════════
_write_log() {
    printf '[%s] %s\n' "$(date +'%H:%M:%S')" "$*" >> "$INSTALL_LOG" 2>/dev/null || true
}

log_info()    { _write_log "[INFO] $*"; echo -e "  ${ORANGE}${BOLD}[i]${NC}  ${WHITE}$*${NC}"; }
log_success() { _write_log "[ OK ] $*"; echo -e "  ${GREEN}${BOLD}[+]${NC}  ${WHITE}$*${NC}"; }
log_warning() { _write_log "[WARN] $*"; echo -e "  ${YELLOW}${BOLD}[!]${NC}  ${YELLOW}$*${NC}"; }
log_error()   { _write_log "[FAIL] $*"; echo -e "  ${RED}${BOLD}[x]${NC}  ${RED}$*${NC}" >&2; }

ui_rule() {
    local char="${1:--}"
    local width="${2:-$ND_BOX_W}"
    printf "  %s" "${GRAPHITE}"
    for ((i=1; i<=width; i++)); do printf "%s" "$char"; done
    printf "%s\n" "${NC}"
}

box_top() {
    local title="$1"
    local tlen=${#title}
    local pad=$(( ND_BOX_W - tlen - 4 ))
    if [ $pad -lt 2 ]; then pad=2; fi
    printf "  %s┌─ %s%s%s " "${GRAPHITE}" "${ORANGE}${BOLD}" "$title" "${NC}${GRAPHITE}"
    for ((i=1; i<=pad; i++)); do printf "─"; done
    printf "┐%s\n" "${NC}"
}

box_row() {
    printf "  %s│%s %b\n" "${GRAPHITE}" "${NC}" "$1"
}

box_kv() {
    local key="$1"
    local val="$2"
    printf "  %s│%s  ${SLATE}%-24s${NC} %b\n" "${GRAPHITE}" "${NC}" "${key}:" "${WHITE}${val}${NC}"
}

box_bottom() {
    printf "  %s└" "${GRAPHITE}"
    for ((i=1; i<=ND_BOX_W; i++)); do printf "─"; done
    printf "┘%s\n" "${NC}"
}

print_header() {
    local title="$1"
    echo
    box_top "$title"
    box_bottom
    echo
}

detect_virt() {
    local v="bare-metal"
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        v=$(systemd-detect-virt 2>/dev/null || echo "bare-metal")
        if [ "$v" = "none" ]; then v="bare-metal"; fi
    fi
    echo "$v"
}

print_banner() {
    local cc qdisc
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "?")
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "?")
    echo
    echo -e "  ${ORANGE}${BOLD}🦊 LISSVPN NODE ORCHESTRATOR${NC}  ${GRAPHITE}v${SCRIPT_VERSION} · Caddy L4 (Reality Vision + XHTTP Reality) + WARP${NC}"
    ui_rule "━"
    echo -e "  ${GRAPHITE}$(date -u +'%Y-%m-%d %H:%M UTC') · ${WHITE}$(hostname)${GRAPHITE} · $(detect_virt) · TCP: ${ORANGE}${cc}+${qdisc}${GRAPHITE} · IP: ${WHITE}${NODE_IP:-...}${NC}"
}

print_live_statusbar() {
    local rn_pill cd_pill ufw_pill f2b_pill nb_pill
    if is_container_running "remnanode"; then
        rn_pill="${GREEN}${BOLD}●${NC} ${WHITE}RemnaNode${NC}"
    else
        rn_pill="${GRAPHITE}○ RemnaNode${NC}"
    fi
    if is_caddy_running; then
        cd_pill="${GREEN}${BOLD}●${NC} ${WHITE}Caddy Selfsteal${NC}"
    else
        cd_pill="${GRAPHITE}○ Caddy Selfsteal${NC}"
    fi
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        ufw_pill="${GREEN}${BOLD}●${NC} ${WHITE}UFW${NC}"
    else
        ufw_pill="${YELLOW}○ UFW${NC}"
    fi
    if systemctl is-active --quiet fail2ban 2>/dev/null; then
        f2b_pill="${GREEN}${BOLD}●${NC} ${WHITE}Fail2ban${NC}"
    else
        f2b_pill="${YELLOW}○ Fail2ban${NC}"
    fi
    local nb_ip=""
    nb_ip=$(ip -4 addr show wt0 2>/dev/null | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1 || true)
    if [ -n "$nb_ip" ]; then
        nb_pill="${GREEN}${BOLD}●${NC} ${WHITE}NetBird (${nb_ip})${NC}"
    else
        nb_pill="${GRAPHITE}○ NetBird${NC}"
    fi
    echo -e "  ${rn_pill}   ${cd_pill}   ${ufw_pill}   ${f2b_pill}   ${nb_pill}"
    ui_rule "─"
}

# ═══════════════════════════════════════════════════════════════════
#  Базовые хелперы и безопасные детекторы
# ═══════════════════════════════════════════════════════════════════
check_root() {
    if [ "$(id -u)" != "0" ]; then
        log_error "Требуются права суперпользователя (запустите через sudo или от root)"
        exit 1
    fi
}

self_install() {
    local src_script
    if [ -f "$0" ]; then
        src_script="$(readlink -f "$0" 2>/dev/null || realpath "$0" 2>/dev/null || echo "$0")"
        if [[ "$src_script" != "$BIN_PATH" ]] && [[ "$src_script" != /dev/fd/* ]] && [[ "$src_script" != /proc/* ]]; then
            if [ ! -f "$BIN_PATH" ] || ! cmp -s "$src_script" "$BIN_PATH"; then
                cp -f "$src_script" "$BIN_PATH"
                chmod 755 "$BIN_PATH"
                log_success "Утилита зарегистрирована глобально: ${ORANGE}node-mgr${NC}"
            fi
        fi
    fi
}

create_temp_file() {
    local tmp
    tmp=$(mktemp)
    TEMP_FILES+=("$tmp")
    echo "$tmp"
}

is_container_running() {
    local cname="$1"
    if ! command -v docker >/dev/null 2>&1; then
        return 1
    fi
    local st
    st=$(docker inspect -f '{{.State.Running}}' "$cname" 2>/dev/null || echo "false")
    if [ "$st" = "true" ]; then
        return 0
    fi
    return 1
}

is_caddy_running() {
    if is_container_running "$CADDY_CONTAINER_NAME" || is_container_running "caddy-selfsteal"; then
        return 0
    fi
    return 1
}

check_container_health() {
    local cname="$1"
    local max_wait="${2:-30}"
    local waited=0
    while [ $waited -lt "$max_wait" ]; do
        if is_container_running "$cname"; then
            local restarting=""
            restarting=$(docker inspect -f '{{.State.Restarting}}' "$cname" 2>/dev/null || echo "false")
            if [ "$restarting" != "true" ]; then
                sleep 1
                if is_container_running "$cname"; then
                    return 0
                fi
            fi
        fi
        sleep 2
        waited=$((waited + 2))
    done
    return 1
}

get_server_ip() {
    local ip=""
    ip=$(curl -s -4 --connect-timeout 3 --max-time 5 https://ifconfig.io 2>/dev/null | tr -d '[:space:]') || true
    if [[ ! "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        ip=$(curl -s -4 --connect-timeout 3 --max-time 5 https://icanhazip.com 2>/dev/null | tr -d '[:space:]') || true
    fi
    if [[ ! "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1); exit}') || true
    fi
    echo "${ip:-127.0.0.1}"
}

detect_default_iface() {
    ip route show default 2>/dev/null | awk '/default/ {print $5; exit}'
}

detect_ssh_port() {
    local port=""
    if [ -n "${SSH_CONNECTION:-}" ]; then
        port="$(awk '{print $4}' <<< "$SSH_CONNECTION")"
    fi
    if [ -z "$port" ] && command -v sshd >/dev/null 2>&1; then
        port="$(sshd -T 2>/dev/null | awk '/^port / {print $2; exit}' || true)"
    fi
    if [ -z "$port" ] && [ -f /etc/ssh/sshd_config ]; then
        port="$(grep -Ei '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | awk '{print $NF; exit}' || true)"
    fi
    if ! [[ "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
        port="22"
    fi
    echo "$port"
}

validate_ip_or_cidr() {
    local ip="$1"
    if [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})(/([0-9]{1,2}))?$ ]]; then
        local o1="${BASH_REMATCH[1]}" o2="${BASH_REMATCH[2]}" o3="${BASH_REMATCH[3]}" o4="${BASH_REMATCH[4]}" mask="${BASH_REMATCH[6]:-32}"
        if [ "$o1" -le 255 ] && [ "$o2" -le 255 ] && [ "$o3" -le 255 ] && [ "$o4" -le 255 ] && [ "$mask" -le 32 ]; then
            return 0
        fi
        return 1
    fi
    if [[ "$ip" =~ : ]]; then
        return 0
    fi
    return 1
}

resolve_host_to_ip() {
    local host="$1"
    host=$(echo "$host" | sed -E 's|^https?://||; s|/.*$||; s|:.*$||')
    if validate_ip_or_cidr "$host"; then
        echo "$host"
        return 0
    fi
    local resolved=""
    resolved=$(getent ahostsv4 "$host" 2>/dev/null | awk '{print $1; exit}' || true)
    if [ -z "$resolved" ] && command -v dig >/dev/null 2>&1; then
        resolved=$(dig +short "$host" A 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -1 || true)
    fi
    echo "$resolved"
}

get_saved_panel_ip() {
    local pip="${DETAIL_PANEL_IP:-${CFG_PANEL_IP:-}}"
    if [ -z "$pip" ] && [ -f "$REMNANODE_DIR/.env" ]; then
        pip=$(grep -E '^PANEL_IP=' "$REMNANODE_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$pip" ] && [ -f "$API_STATE_FILE" ]; then
        pip=$(grep -E '^PANEL_IP=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "$pip"
}

get_saved_node_port() {
    local nport="${DETAIL_REMNANODE_PORT:-}"
    if [ -z "$nport" ] && [ -f "$REMNANODE_DIR/.env" ]; then
        nport=$(grep -E '^NODE_PORT=' "$REMNANODE_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$nport" ] && [ -f "$REMNANODE_DIR/docker-compose.yml" ]; then
        nport=$(grep -E 'NODE_PORT=' "$REMNANODE_DIR/docker-compose.yml" 2>/dev/null | head -1 | sed -E 's/.*NODE_PORT=([0-9]+).*/\1/' | tr -d '[:space:]"'\''' || true)
    fi
    echo "${nport:-3000}"
}

get_saved_caddy_port() {
    local cport="${DETAIL_CADDY_PORT:-}"
    if [ -z "$cport" ] && [ -f "$CADDY_DIR/.env" ]; then
        cport=$(grep -E '^SELF_STEAL_PORT=' "$CADDY_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$cport" ] && [ -f "/opt/caddy/.env" ]; then
        cport=$(grep -E '^SELF_STEAL_PORT=' "/opt/caddy/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "${cport:-$DEFAULT_PORT}"
}

get_saved_caddy_domain() {
    local cdom="${DETAIL_CADDY_DOMAIN:-${SELF_STEAL_DOMAIN:-}}"
    if [ -z "$cdom" ] && [ -f "$CADDY_DIR/.env" ]; then
        cdom=$(grep -E '^SELF_STEAL_DOMAIN=' "$CADDY_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$cdom" ] && [ -f "/opt/caddy/.env" ]; then
        cdom=$(grep -E '^SELF_STEAL_DOMAIN=' "/opt/caddy/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "$cdom"
}

suggest_xhttp_domain() {
    local base="$1"
    if [[ "$base" == *.*.* ]]; then
        local first="${base%%.*}"
        local rest="${base#*.}"
        if [[ "$first" == x-* ]]; then
            echo "x2-${first#x-}.${rest}"
        else
            echo "x-${first}.${rest}"
        fi
    else
        echo "x.${base}"
    fi
}

get_saved_xhttp_domain() {
    local xdom="${DETAIL_XHTTP_DOMAIN:-${XHTTP_STEAL_DOMAIN:-}}"
    if [ -z "$xdom" ] && [ -f "$CADDY_DIR/.env" ]; then
        xdom=$(grep -E '^XHTTP_STEAL_DOMAIN=' "$CADDY_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$xdom" ] && [ -f "$API_STATE_FILE" ]; then
        xdom=$(grep -E '^XHTTP_STEAL_DOMAIN=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "$xdom"
}

generate_random_xhttp_path() {
    local prefixes=("/api/v2/telemetry" "/api/v3/events" "/cdn/assets/v1" "/rpc/v2/batch" "/graphql/v1/sync")
    local prefix="${prefixes[$((RANDOM % ${#prefixes[@]}))]}"
    local suffix
    suffix=$(openssl rand -hex 4 2>/dev/null || printf '%08x' "$$")
    echo "${prefix}/${suffix}"
}

get_saved_xhttp_path() {
    local xp="${XHTTP_PATH:-}"
    if [ -z "$xp" ] && [ -f "$API_STATE_FILE" ]; then
        xp=$(grep -E '^XHTTP_PATH=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "${xp:-$DEFAULT_XHTTP_PATH}"
}

get_saved_cert_type() {
    local ct=""
    if [ -f "$CADDY_DIR/.env" ]; then
        ct=$(grep -E '^CERT_TYPE=' "$CADDY_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    if [ -z "$ct" ] && [ -f "$CADDY_DIR/Caddyfile" ] && grep -q 'dns cloudflare' "$CADDY_DIR/Caddyfile" 2>/dev/null; then
        ct="2"
    fi
    echo "${ct:-${CFG_CERT_TYPE:-1}}"
}

get_saved_node_role() {
    local nr=""
    if [ -f "$API_STATE_FILE" ]; then
        nr=$(grep -E '^CFG_NODE_ROLE=' "$API_STATE_FILE" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
    fi
    echo "${nr:-${CFG_NODE_ROLE:-exit}}"
}

get_caddy_cert_paths() {
    local clean_dom="${1#\*.}"
    local default_crt="/certs/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${clean_dom}/${clean_dom}.crt"
    local default_key="/certs/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${clean_dom}/${clean_dom}.key"
    local found_crt="" found_key="" cname=""

    if is_container_running "$CADDY_CONTAINER_NAME"; then
        cname="$CADDY_CONTAINER_NAME"
    elif is_container_running "caddy-selfsteal"; then
        cname="caddy-selfsteal"
    fi

    if [ -n "$cname" ]; then
        found_crt=$(docker exec "$cname" sh -c "find /data/caddy/certificates -type f -name '${clean_dom}.crt' 2>/dev/null | head -1" 2>/dev/null || true)
        if [ -n "$found_crt" ]; then
            found_key="${found_crt%.crt}.key"
            if docker exec "$cname" test -s "$found_key" 2>/dev/null; then
                echo "/certs${found_crt#/data}|/certs${found_key#/data}"
                return 0
            fi
        fi
    fi

    echo "${default_crt}|${default_key}"
}

spinner() {
    local pid=$1
    local msg="${2:-Выполнение...}"
    local -a frames=('|' '/' '-' '\')
    local i=0

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        wait "$pid" 2>/dev/null
        return $?
    fi

    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  ${ORANGE}[%s]${NC} ${WHITE}%s${NC}" "${frames[$i]}" "$msg"
        i=$(( (i + 1) % ${#frames[@]} ))
        sleep 0.12
    done
    printf "\r\033[K"
    wait "$pid" 2>/dev/null
    return $?
}

download_with_progress() {
    local url="$1"
    local output="$2"
    local msg="${3:-Скачивание...}"

    wget --timeout=60 --tries=5 --waitretry=2 "$url" -q -O "$output" &
    local pid=$!
    if spinner "$pid" "$msg"; then
        return 0
    fi
    return 1
}

is_cancel_token() {
    local val="${1:-}" allow_zero="${2:-0}"
    val=$(printf '%s' "$val" | tr '[:upper:]' '[:lower:]' | xargs 2>/dev/null || printf '%s' "$val")
    if [ "$allow_zero" = "0" ] && [ "$val" = "0" ]; then
        return 0
    fi
    case "$val" in
        q|quit|b|back|cancel|отмена|назад) return 0 ;;
        *) return 1 ;;
    esac
}

prompt_input() {
    local prompt="$1"
    local result_var="$2"
    local default="${3:-}"
    local secret="${4:-0}"
    local allow_zero="${5:-0}"

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        printf -v "$result_var" '%s' "$default"
        return 0
    fi

    local _inp=""
    if [ "$secret" = "1" ]; then
        read -s -p "  ${ORANGE}>${NC} ${prompt} ${DIM}(0/q=отмена)${NC}: " -r _inp || { echo; return "$RC_CANCEL"; }
        echo
    else
        read -p "  ${ORANGE}>${NC} ${prompt} ${DIM}(0/q=отмена)${NC}: " -r _inp || return "$RC_CANCEL"
    fi

    if is_cancel_token "$_inp" "$allow_zero"; then
        log_info "Отменено — возврат в предыдущее меню."
        return "$RC_CANCEL"
    fi

    if [ -z "$_inp" ] && [ -n "$default" ]; then
        _inp="$default"
    fi
    printf -v "$result_var" '%s' "$_inp"
    return 0
}

prompt_choice() {
    local prompt="$1"
    local max="$2"
    local result_var="$3"
    local default="${4:-}"

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        printf -v "$result_var" '%s' "${default:-1}"
        return 0
    fi

    local _choice=""
    while true; do
        read -p "  ${ORANGE}>${NC} $prompt" -r _choice || { printf -v "$result_var" '%s' "0"; return "$RC_CANCEL"; }
        if is_cancel_token "$_choice" "0"; then
            printf -v "$result_var" '%s' "0"
            return "$RC_CANCEL"
        fi
        if [ -z "$_choice" ] && [ -n "$default" ]; then
            printf -v "$result_var" '%s' "$default"
            return 0
        fi
        if [[ "$_choice" =~ ^[0-9]+$ ]] && [ "$_choice" -ge 1 ] && [ "$_choice" -le "$max" ]; then
            printf -v "$result_var" '%s' "$_choice"
            return 0
        fi
        log_warning "Неверный выбор. Введите число от 1 до $max (или 0/q для возврата)."
    done
}

prompt_yn() {
    local prompt="$1"
    local default="${2:-}"
    local config_val="${3:-}"

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        local val="${config_val:-$default}"
        if [[ "$val" =~ ^[Yy]$ ]]; then return 0; else return 1; fi
    fi

    local _answer=""
    while true; do
        read -p "  ${ORANGE}>${NC} $prompt ${DIM}(0/q=назад)${NC}: " -r _answer || return "$RC_CANCEL"
        if is_cancel_token "$_answer" "0"; then
            log_info "Отменено — возврат в предыдущее меню."
            return "$RC_CANCEL"
        fi
        _answer="${_answer:-$default}"
        case "${_answer,,}" in
            y|yes|д|да) return 0 ;;
            n|no|н|нет) return 1 ;;
            *) log_warning "Введите y/n (или 0/q для отмены)." ;;
        esac
    done
}

# ═══════════════════════════════════════════════════════════════════
#  Определение ОС и пакетный менеджер
# ═══════════════════════════════════════════════════════════════════
detect_os() {
    if [ -f /etc/os-release ]; then
        OS=$(awk -F= '/^NAME=/{print $2}' /etc/os-release | tr -d '"')
        if [[ "$OS" == "Amazon Linux"* ]]; then OS="Amazon"; fi
    elif [ -f /etc/lsb-release ]; then
        OS=$(grep -E '^DISTRIB_ID=' /etc/lsb-release | cut -d= -f2 | tr -d '"')
    elif [ -f /etc/redhat-release ]; then
        OS=$(awk '{print $1}' /etc/redhat-release)
    elif [ -f /etc/arch-release ]; then
        OS="Arch"
    else
        OS="Linux"
    fi
}

detect_arch() {
    local format="${1:-generic}"
    local arch
    arch=$(uname -m)

    case "$format" in
        xray)
            case "$arch" in
                x86_64) echo "64" ;;
                aarch64|arm64) echo "arm64-v8a" ;;
                armv7l|armv6l) echo "arm32-v7a" ;;
                *) log_error "Неподдерживаемая архитектура: $arch"; return 1 ;;
            esac
            ;;
        *)
            case "$arch" in
                x86_64) echo "amd64" ;;
                aarch64|arm64) echo "arm64" ;;
                armv7l|armv6l) echo "armv7" ;;
                *) log_error "Неподдерживаемая архитектура: $arch"; return 1 ;;
            esac
            ;;
    esac
}

detect_package_manager() {
    if [[ "$OS" == "Ubuntu"* ]] || [[ "$OS" == "Debian"* ]]; then
        PKG_MANAGER="apt-get"
    elif [[ "$OS" == "CentOS"* ]] || [[ "$OS" == "AlmaLinux"* ]] || [[ "$OS" == "Rocky"* ]] || [[ "$OS" == "Amazon"* ]]; then
        PKG_MANAGER="yum"
    elif [[ "$OS" == "Fedora"* ]]; then
        PKG_MANAGER="dnf"
    elif [[ "$OS" == "Arch"* ]]; then
        PKG_MANAGER="pacman"
    else
        PKG_MANAGER="apt-get"
    fi
}

_init_env() {
    check_root
    self_install
    load_shield_conf
    if [ -z "${NODE_IP:-}" ]; then
        NODE_IP=$(get_server_ip)
    fi
    if [ -z "${OS:-}" ]; then
        detect_os
    fi
    if [ -z "${PKG_MANAGER:-}" ]; then
        detect_package_manager
    fi
}

is_dpkg_locked() {
    if pgrep -x 'dpkg' >/dev/null 2>&1 || \
       pgrep -x 'apt-get' >/dev/null 2>&1 || \
       pgrep -x 'apt' >/dev/null 2>&1 || \
       pgrep -f 'unattended-upgr' >/dev/null 2>&1; then
        return 0
    fi
    if command -v fuser >/dev/null 2>&1; then
        if fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || \
           fuser /var/lib/dpkg/lock >/dev/null 2>&1 || \
           fuser /var/lib/apt/lists/lock >/dev/null 2>&1; then
            return 0
        fi
    fi
    return 1
}

wait_for_dpkg_lock() {
    local max_wait=30
    local waited=0
    if ! is_dpkg_locked; then return 0; fi
    log_warning "Ожидание освобождения пакетного менеджера APT (до ${max_wait} сек)..."
    while [ $waited -lt $max_wait ]; do
        if ! is_dpkg_locked; then
            DEBIAN_FRONTEND=noninteractive dpkg --configure -a </dev/null >/dev/null 2>&1 || true
            return 0
        fi
        sleep 3
        waited=$((waited + 3))
    done
    return 1
}

ensure_package_manager_available() {
    if [[ "$PKG_MANAGER" != "apt-get" ]]; then return 0; fi
    local services_to_stop=("unattended-upgrades" "apt-daily.timer" "apt-daily-upgrade.timer" "apt-daily.service" "apt-daily-upgrade.service")
    for svc in "${services_to_stop[@]}"; do
        systemctl stop "$svc" 2>/dev/null || true
    done
    if is_dpkg_locked; then
        if ! wait_for_dpkg_lock; then
            log_warning "Принудительное снятие зависшей блокировки APT/dpkg..."
            killall -9 unattended-upgr apt-get apt 2>/dev/null || true
            rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock /var/cache/apt/archives/lock 2>/dev/null || true
            DEBIAN_FRONTEND=noninteractive dpkg --configure -a </dev/null >/dev/null 2>&1 || true
        fi
    fi
}

restore_auto_updates() {
    if [[ "${PKG_MANAGER:-}" != "apt-get" ]]; then return 0; fi
    systemctl start apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true
}

install_package() {
    local package="$1"
    local install_log
    install_log=$(create_temp_file)
    local ok=false
    local -a apt_opts=(
        -y -qq
        -o Dpkg::Options::="--force-confdef"
        -o Dpkg::Options::="--force-confold"
        -o Acquire::http::Timeout="15"
        -o Acquire::https::Timeout="15"
        -o Acquire::Retries="2"
    )

    if [[ "$PKG_MANAGER" == "apt-get" ]]; then
        if is_dpkg_locked; then
            ensure_package_manager_available
        fi
        if [ "${_APT_UPDATED:-}" != "true" ]; then
            timeout 90 env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 \
                apt-get update -qq -o Acquire::http::Timeout="15" -o Acquire::https::Timeout="15" -o Acquire::Retries="2" \
                </dev/null >"$install_log" 2>&1 || true
            _APT_UPDATED=true
        fi
        if timeout 120 env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 APT_LISTCHANGES_FRONTEND=none \
            apt-get install "${apt_opts[@]}" "$package" </dev/null >>"$install_log" 2>&1; then
            ok=true
        fi
    elif [[ "$PKG_MANAGER" == "yum" ]] || [[ "$PKG_MANAGER" == "dnf" ]]; then
        if timeout 120 $PKG_MANAGER install -y -q "$package" </dev/null >"$install_log" 2>&1; then
            ok=true
        fi
    elif [[ "$PKG_MANAGER" == "pacman" ]]; then
        if timeout 120 pacman -S --noconfirm --quiet "$package" </dev/null >"$install_log" 2>&1; then
            ok=true
        fi
    fi

    rm -f "$install_log"
    if [ "$ok" = true ]; then return 0; else return 1; fi
}

install_base_utilities() {
    log_info "Проверка и установка базовых системных утилит (curl, jq, openssl, ethtool)..."
    local -a required=("curl" "wget" "openssl" "tar" "jq" "ethtool" "iproute2" "ca-certificates")
    for pkg in "${required[@]}"; do
        local bin="$pkg"
        if [ "$pkg" = "iproute2" ]; then bin="ss"; fi
        if [ "$pkg" = "ca-certificates" ]; then bin="update-ca-certificates"; fi
        if ! command -v "$bin" >/dev/null 2>&1 && [ ! -x "/usr/sbin/$bin" ] && [ ! -x "/sbin/$bin" ]; then
            install_package "$pkg" || true
        fi
    done
}

check_disk_space() {
    local required_mb="${1:-500}"
    local target_dir="${2:-/opt}"
    mkdir -p "$target_dir" 2>/dev/null || true
    local available_mb
    available_mb=$(df -Pm "$target_dir" 2>/dev/null | awk 'NR==2 {print $4}')
    if [ -n "$available_mb" ] && [ "$available_mb" -lt "$required_mb" ]; then
        log_error "Мало места на диске: ${available_mb} МБ (требуется >= ${required_mb} МБ)"
        return 1
    fi
    return 0
}

backup_existing_config() {
    local dir="$1"
    local backup_dir="${dir}.backup.$(date +%Y%m%d_%H%M%S)"
    if [ -d "$dir" ]; then
        mkdir -p "$backup_dir"
        for f in "$dir"/.env "$dir"/docker-compose.yml "$dir"/Caddyfile "$dir"/Dockerfile; do
            if [ -f "$f" ]; then cp -f "$f" "$backup_dir/" 2>/dev/null || true; fi
        done
        chmod 700 "$backup_dir"
        log_info "Бэкап сохранен: $backup_dir"
    fi
}

load_shield_conf() {
    [ -f "$SHIELD_CONF" ] || return 0
    local _shield_vars="CFG_STEALTH_ICMP CFG_DOCKER_GUARD CFG_BAN_SCOPE CFG_BLOCKLISTS CFG_TRUSTED_IPS CFG_TG_BOT_TOKEN CFG_TG_CHAT_ID CFG_ABUSEIPDB_KEY"
    local key value
    while IFS='=' read -r key value; do
        if [[ "$key" =~ ^[[:space:]]*# ]] || [ -z "$key" ]; then continue; fi
        key=$(echo "$key" | xargs)
        value="${value#\"}" ; value="${value%\"}"
        value="${value#\'}" ; value="${value%\'}"
        if echo " $_shield_vars " | grep -q " $key "; then
            printf -v "$key" '%s' "$value"
        fi
    done < "$SHIELD_CONF"
}

save_shield_conf() {
    mkdir -p "$(dirname "$SHIELD_CONF")" "$SHIELD_DIR"
    umask 077
    cat > "$SHIELD_CONF" << EOF
# LissVPN Shield & Anti-Scanner Config (v${SCRIPT_VERSION})
CFG_STEALTH_ICMP="${CFG_STEALTH_ICMP:-y}"
CFG_DOCKER_GUARD="${CFG_DOCKER_GUARD:-y}"
CFG_BAN_SCOPE="${CFG_BAN_SCOPE:-except-xray}"
CFG_BLOCKLISTS="${CFG_BLOCKLISTS:-antiscanner skipa}"
CFG_TRUSTED_IPS="${CFG_TRUSTED_IPS:-}"
CFG_TG_BOT_TOKEN="${CFG_TG_BOT_TOKEN:-}"
CFG_TG_CHAT_ID="${CFG_TG_CHAT_ID:-}"
CFG_ABUSEIPDB_KEY="${CFG_ABUSEIPDB_KEY:-}"
EOF
    chmod 600 "$SHIELD_CONF"
    umask 022
}

load_config_file() {
    local config_file="${1:-$CONFIG_FILE}"
    if [ -f "$config_file" ]; then
        local file_owner file_perms
        file_owner=$(stat -c '%U' "$config_file" 2>/dev/null || echo "root")
        file_perms=$(stat -c '%a' "$config_file" 2>/dev/null || echo "600")
        if [ "$file_owner" != "root" ]; then
            log_warning "Конфиг-файл $config_file принадлежит $file_owner (рекомендуется root)"
        fi
        if [[ "$file_perms" =~ [0-7][2367][0-7] ]]; then
            log_warning "Конфиг-файл $config_file доступен на запись группе/другим (права: $file_perms)"
        fi
        log_info "Загрузка конфигурации из $config_file"
        local _allowed_vars="REMNAWAVE_API_URL REMNAWAVE_API_TOKEN NODE_NAME NODE_ADDRESS SELF_STEAL_DOMAIN XHTTP_STEAL_DOMAIN XHTTP_PATH CFG_XHTTP_CDN CFG_FINGERPRINT CFG_HOST_TAG CFG_HOST_HIDDEN CFG_NODE_ROLE RELAY_EXIT_ADDRESS RELAY_EXIT_SNI RELAY_EXIT_PORT RELAY_EXIT_UUID RELAY_EXIT_PBK RELAY_EXIT_SID RELAY_EXIT_FP CFG_RELAY_YOUTUBE_DIRECT CFG_RELAY_RU_DIRECT SELF_STEAL_PORT VISION_INBOUND_PORT XHTTP_INBOUND_PORT CFG_ENABLE_WARP WARP_SOCKS_PORT WARP_LICENSE_KEY WARP_PRIVATE_KEY WARP_IPV6 WARP_RESERVED WARP_ENDPOINT WARP_PUBLIC_KEY CFG_SECRET_KEY CFG_NODE_PORT CFG_PANEL_IP CFG_INSTALL_XRAY CFG_DOMAIN CFG_CERT_TYPE CFG_CLOUDFLARE_TOKEN CFG_CADDY_PORT CFG_APPLY_NETWORK CFG_SETUP_UFW CFG_INSTALL_FAIL2BAN CFG_INSTALL_NETBIRD CFG_NETBIRD_SETUP_KEY CFG_INSTALL_MONITORING CFG_INSTANCE_NAME CFG_GRAFANA_IP CFG_STEALTH_ICMP CFG_DOCKER_GUARD CFG_BAN_SCOPE CFG_BLOCKLISTS CFG_TRUSTED_IPS CFG_TG_BOT_TOKEN CFG_TG_CHAT_ID CFG_ABUSEIPDB_KEY NON_INTERACTIVE"
        while IFS='=' read -r key value; do
            if [[ "$key" =~ ^[[:space:]]*# ]]; then continue; fi
            if [ -z "$key" ]; then continue; fi
            key=$(echo "$key" | xargs)
            value="${value#\"}" ; value="${value%\"}"
            value="${value#\'}" ; value="${value%\'}"
            if echo " $_allowed_vars " | grep -q " $key "; then
                printf -v "$key" '%s' "$value"
            fi
        done < "$config_file"
        NON_INTERACTIVE=true
    fi
}

validate_cloudflare_token() {
    local token="$1"
    log_info "Проверка Cloudflare API Token через Cloudflare API..."
    local response
    response=$(curl -s --connect-timeout 8 --max-time 12 \
        -H "Authorization: Bearer $token" \
        "https://api.cloudflare.com/client/v4/user/tokens/verify" 2>/dev/null) || true
    if echo "$response" | grep -q '"success":true'; then
        log_success "Cloudflare API Token валиден"
        return 0
    else
        local error_msg
        error_msg=$(echo "$response" | sed -n 's/.*"message":"\([^"]*\)".*/\1/p' | head -1)
        log_error "Cloudflare API Token невалиден${error_msg:+: $error_msg}"
        return 1
    fi
}

validate_domain_dns() {
    local domain="${1#\*.}"
    local server_ip="${2:-$NODE_IP}"
    log_info "Проверка DNS A-записи для ${domain}..."
    local dns_ip=""
    if command -v dig >/dev/null 2>&1; then
        dns_ip=$(dig +short "$domain" A 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -1 || true)
    fi
    if [ -z "$dns_ip" ]; then
        dns_ip=$(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1; exit}' || true)
    fi
    if [ -z "$dns_ip" ]; then
        log_warning "Не удалось получить IPv4 для домена ${domain}"
        return 1
    fi
    if [ "$dns_ip" != "$server_ip" ]; then
        log_warning "DNS не совпадает: ${domain} -> ${dns_ip}, а IP этого сервера: ${server_ip}"
        return 1
    fi
    log_success "DNS настроен корректно: ${domain} -> ${dns_ip}"
    return 0
}

fetch_latest_version() {
    local repo="$1"
    local default="$2"
    local version="" api_response=""
    api_response=$(curl -s --connect-timeout 5 --max-time 10 \
        "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null) || true
    if [ -n "$api_response" ]; then
        if command -v jq >/dev/null 2>&1; then
            version=$(echo "$api_response" | jq -r '.tag_name // empty' 2>/dev/null | sed 's/^v//')
        else
            version=$(echo "$api_response" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1 | sed 's/^v//')
        fi
    fi
    echo "${version:-$default}"
}

fetch_latest_vmagent_version() {
    local default="$1"
    local version="" api_response=""
    api_response=$(curl -s --connect-timeout 5 --max-time 15 \
        "https://api.github.com/repos/VictoriaMetrics/VictoriaMetrics/releases?per_page=15" 2>/dev/null) || true
    if [ -n "$api_response" ] && command -v jq >/dev/null 2>&1; then
        version=$(echo "$api_response" | jq -r '
            [.[] | select(.assets[]?.name | test("^vmutils-linux-.*\\.tar\\.gz$") and (test("enterprise") | not))][0].tag_name // empty
        ' 2>/dev/null | sed 's/^v//')
    fi
    echo "${version:-$default}"
}

update_component_versions() {
    local new_ver
    new_ver=$(fetch_latest_version "google/cadvisor" "$CADVISOR_VERSION")
    [ -n "$new_ver" ] && CADVISOR_VERSION="$new_ver"
    new_ver=$(fetch_latest_version "prometheus/node_exporter" "$NODE_EXPORTER_VERSION")
    [ -n "$new_ver" ] && NODE_EXPORTER_VERSION="$new_ver"
    new_ver=$(fetch_latest_vmagent_version "$VMAGENT_VERSION")
    [ -n "$new_ver" ] && VMAGENT_VERSION="$new_ver"
}

validate_ip() {
    local ip="$1"
    if [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
        local o1="${BASH_REMATCH[1]}" o2="${BASH_REMATCH[2]}" o3="${BASH_REMATCH[3]}" o4="${BASH_REMATCH[4]}"
        if [ "$o1" -le 255 ] && [ "$o2" -le 255 ] && [ "$o3" -le 255 ] && [ "$o4" -le 255 ]; then
            return 0
        fi
    fi
    return 1
}

validate_setup_key() {
    local key="$1"
    if [[ "$key" =~ ^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$ ]] || [[ "${#key}" -ge 16 ]]; then
        return 0
    fi
    log_warning "Неверный формат Setup Key (ожидается UUID вида XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX)"
    return 1
}

validate_instance_name() {
    local name="$1"
    if [[ "$name" =~ ^[a-zA-Z0-9_.-]{1,64}$ ]]; then
        return 0
    fi
    log_warning "Имя инстанса должно содержать только буквы, цифры, дефис, точку или подчеркивание (1..64 симв.)"
    return 1
}

check_existing_netbird() {
    if ! command -v netbird >/dev/null 2>&1; then
        return 1
    fi
    local nb_ip=""
    nb_ip=$(ip -4 addr show wt0 2>/dev/null | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1 || true)
    if [ -n "$nb_ip" ]; then
        DETAIL_NETBIRD_IP="$nb_ip"
        return 0
    fi
    if netbird status 2>/dev/null | grep -qi "Connected"; then
        return 0
    fi
    return 2
}

check_existing_monitoring() {
    if [ -d "$MONITORING_DIR" ] && [ -f "$MONITORING_DIR/docker-compose.yml" ]; then
        local g_ip=""
        g_ip=$(grep -oE 'remoteWrite\.url=http://[0-9.]+' "$MONITORING_DIR/docker-compose.yml" 2>/dev/null | sed 's|.*http://||' | head -1 || true)
        [ -n "$g_ip" ] && DETAIL_GRAFANA_IP="$g_ip"
        if is_container_running "vmagent" || is_container_running "node-exporter"; then
            return 0
        fi
    fi
    return 1
}

# ═══════════════════════════════════════════════════════════════════
#  МОДУЛЬ 1: ДИАГНОСТИКА НОДЫ (33 чека, дашборд, findings, JSON, вердикт)
# ═══════════════════════════════════════════════════════════════════
run_diagnose() {
    _init_env
    local mode="${1:-full}"
    local emit_json_mode=false
    if [ "$mode" = "--json" ]; then
        emit_json_mode=true
        exec 3>&1 1>>"$INSTALL_LOG" 2>&1
    fi
    local pass_cnt=0 warn_cnt=0 fail_cnt=0
    local summary_txt="/tmp/node-diagnostic-summary-$(date +%Y%m%d-%H%M%S).txt"
    : > "$summary_txt" 2>/dev/null || true

    cat > "$FINDINGS_FILE" << EOF
# Generated by node-mgr diagnose on $(date -u +'%Y-%m-%dT%H:%M:%SZ')
NEED_SYSCTL=0
NEED_LIMITS=0
NEED_RPS=0
NEED_NIC=0
NEED_MSS=0
NEED_IRQBALANCE=0
NEED_JOURNALD=0
NEED_ZRAM=0
NEED_UFW_FIX=0
NEED_F2B_FIX=0
EOF

    _mark_finding() {
        local key="$1"
        sed -i "s/^${key}=0/${key}=1/" "$FINDINGS_FILE" 2>/dev/null || true
    }

    _chk_ok()   { pass_cnt=$((pass_cnt + 1)); echo "[PASS] $1: $2" >> "$summary_txt" 2>/dev/null || true; box_row "${GREEN}${BOLD}[ PASS ]${NC} $(printf '%-26s' "$1") ${SLATE}$2${NC}"; }
    _chk_warn() { warn_cnt=$((warn_cnt + 1)); echo "[WARN] $1: $2" >> "$summary_txt" 2>/dev/null || true; box_row "${YELLOW}${BOLD}[ WARN ]${NC} $(printf '%-26s' "$1") ${YELLOW}$2${NC}"; }
    _chk_fail() { fail_cnt=$((fail_cnt + 1)); echo "[FAIL] $1: $2" >> "$summary_txt" 2>/dev/null || true; box_row "${RED}${BOLD}[ FAIL ]${NC} $(printf '%-26s' "$1") ${RED}$2${NC}"; }

    print_banner
    echo

    # ── Блок 1: Аппаратные ресурсы и ОС (Чеки 1-5) ─────────────────
    box_top "1/6 · СИСТЕМА И РЕСУРСЫ (ЧЕКИ 1–5)"

    local cores load1
    cores=$(nproc 2>/dev/null || echo 1)
    load1=$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo "0.00")
    if awk "BEGIN {exit !($load1 < $cores * 1.5)}"; then
        _chk_ok "01. CPU & Load Average" "${cores} vCPU, LA 1m: ${load1}"
    else
        _chk_warn "01. CPU & Load Average" "Высокая нагрузка: LA ${load1} на ${cores} vCPU"
    fi

    local steal="0.0"
    if [ -r /proc/stat ]; then
        local s1 t1 s2 t2
        read -r _ u1 n1 sy1 id1 io1 ir1 so1 st1 _ < /proc/stat
        s1=${st1:-0}; t1=$((u1+n1+sy1+id1+io1+ir1+so1+s1))
        sleep 0.2
        read -r _ u2 n2 sy2 id2 io2 ir2 so2 st2 _ < /proc/stat
        s2=${st2:-0}; t2=$((u2+n2+sy2+id2+io2+ir2+so2+s2))
        local dt=$((t2 - t1)) ds=$((s2 - s1))
        if [ $dt -gt 0 ]; then
            steal=$(awk "BEGIN {printf \"%.1f\", ($ds * 100.0) / $dt}")
        fi
    fi
    if awk "BEGIN {exit !($steal < 5.0)}"; then
        _chk_ok "02. CPU Steal Time" "${steal}% (хост не перегружен)"
    elif awk "BEGIN {exit !($steal < 15.0)}"; then
        _chk_warn "02. CPU Steal Time" "${steal}% (заметен оверселлинг гипервизора)"
    else
        _chk_fail "02. CPU Steal Time" "${steal}% (критический Steal CPU у хостера!)"
    fi

    local ram_total ram_avail swap_total
    ram_total=$(free -m | awk '/^Mem:/ {print $2}')
    ram_avail=$(free -m | awk '/^Mem:/ {print $7}')
    swap_total=$(free -m | awk '/^Swap:/ {print $2}')
    if [ "${ram_avail:-0}" -ge 256 ]; then
        if [ "${swap_total:-0}" -gt 0 ]; then
            _chk_ok "03. Память RAM & Swap" "Доступно ${ram_avail}/${ram_total} МБ, Swap: ${swap_total} МБ"
        else
            _chk_warn "03. Память RAM & Swap" "RAM ${ram_avail}/${ram_total} МБ, Swap/Zram отсутствует"
            _mark_finding "NEED_ZRAM"
        fi
    else
        _chk_fail "03. Память RAM & Swap" "Критически мало свободной RAM: ${ram_avail} МБ"
        _mark_finding "NEED_ZRAM"
    fi

    local disk_mb inode_use
    disk_mb=$(df -Pm / | awk 'NR==2 {print $4}')
    inode_use=$(df -Pi / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
    if [ "${disk_mb:-0}" -ge 1024 ] && [ "${inode_use:-0}" -lt 85 ]; then
        _chk_ok "04. Диск и Inodes (/)" "Свободно ${disk_mb} МБ, Inodes: ${inode_use}%"
    else
        _chk_warn "04. Диск и Inodes (/)" "Свободно ${disk_mb} МБ, Inodes: ${inode_use}%"
    fi

    local fs_max ulim_nofile
    fs_max=$(sysctl -n fs.file-max 2>/dev/null || echo 0)
    ulim_nofile=$(ulimit -n 2>/dev/null || echo 1024)
    if [ "$fs_max" -ge 1000000 ] && [ "$ulim_nofile" -ge 65535 ]; then
        _chk_ok "05. Лимиты дескрипторов" "fs.file-max=${fs_max}, ulimit -n=${ulim_nofile}"
    else
        _chk_warn "05. Лимиты дескрипторов" "fs.file-max=${fs_max}, ulimit=${ulim_nofile} (низкий лимит)"
        _mark_finding "NEED_LIMITS"
        _mark_finding "NEED_SYSCTL"
    fi
    box_bottom
    echo

    # ── Блок 2: Сетевой стек ядра sysctl (Чеки 6-13) ───────────────
    box_top "2/6 · СЕТЕВОЙ СТЕК ЯДРА И SYSCTL (ЧЕКИ 6–13)"

    local tcp_cc
    tcp_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "cubic")
    if [[ "$tcp_cc" =~ ^bbr ]]; then
        _chk_ok "06. TCP Congestion" "${tcp_cc} активен"
    else
        _chk_fail "06. TCP Congestion" "${tcp_cc} (требуется BBR / BBRv3)"
        _mark_finding "NEED_SYSCTL"
    fi

    local qdisc
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "pfifo_fast")
    if [[ "$qdisc" == "fq" ]] || [[ "$qdisc" == "fq_pie" ]] || [[ "$qdisc" == "cake" ]]; then
        _chk_ok "07. Дисциплина очереди" "default_qdisc = ${qdisc}"
    else
        _chk_warn "07. Дисциплина очереди" "default_qdisc = ${qdisc} (рекомендуется fq)"
        _mark_finding "NEED_SYSCTL"
    fi

    local rmem_max
    rmem_max=$(sysctl -n net.core.rmem_max 2>/dev/null || echo 0)
    if [ "$rmem_max" -ge 16777216 ]; then
        _chk_ok "08. Буферы сокетов BDP" "rmem_max = $((rmem_max / 1048576)) МБ"
    else
        _chk_warn "08. Буферы сокетов BDP" "rmem_max = $((rmem_max / 1024)) КБ (узкое окно)"
        _mark_finding "NEED_SYSCTL"
    fi

    local tfo ss_idle
    tfo=$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || echo 0)
    ss_idle=$(sysctl -n net.ipv4.tcp_slow_start_after_idle 2>/dev/null || echo 1)
    if [ "$tfo" -ge 3 ] && [ "$ss_idle" -eq 0 ]; then
        _chk_ok "09. TFO & SlowStart Idle" "tcp_fastopen=${tfo}, slow_start_after_idle=0"
    else
        _chk_warn "09. TFO & SlowStart Idle" "fastopen=${tfo}, slow_start_after_idle=${ss_idle}"
        _mark_finding "NEED_SYSCTL"
    fi

    local tw_reuse port_range
    tw_reuse=$(sysctl -n net.ipv4.tcp_tw_reuse 2>/dev/null || echo 0)
    port_range=$(sysctl -n net.ipv4.ip_local_port_range 2>/dev/null | tr '\t' ' ')
    if [ "$tw_reuse" -ge 1 ]; then
        _chk_ok "10. TIME_WAIT & Порты" "tw_reuse=${tw_reuse}, range: ${port_range}"
    else
        _chk_warn "10. TIME_WAIT & Порты" "tcp_tw_reuse=${tw_reuse} (риск исчерпания сокетов)"
        _mark_finding "NEED_SYSCTL"
    fi

    local somax syn_bl
    somax=$(sysctl -n net.core.somaxconn 2>/dev/null || echo 128)
    syn_bl=$(sysctl -n net.ipv4.tcp_max_syn_backlog 2>/dev/null || echo 128)
    if [ "$somax" -ge 8192 ] && [ "$syn_bl" -ge 8192 ]; then
        _chk_ok "11. Очереди SYN/Accept" "somaxconn=${somax}, syn_backlog=${syn_bl}"
    else
        _chk_warn "11. Очереди SYN/Accept" "somaxconn=${somax}, syn_backlog=${syn_bl} (мало для пиков)"
        _mark_finding "NEED_SYSCTL"
    fi

    local mtu_p lowat
    mtu_p=$(sysctl -n net.ipv4.tcp_mtu_probing 2>/dev/null || echo 0)
    lowat=$(sysctl -n net.ipv4.tcp_notsent_lowat 2>/dev/null || echo 4294967295)
    if [ "$mtu_p" -ge 1 ] && [ "$lowat" -le 131072 ]; then
        _chk_ok "12. MTU Probing & Lowat" "mtu_probing=${mtu_p}, notsent_lowat=${lowat}"
    else
        _chk_warn "12. MTU Probing & Lowat" "mtu_probing=${mtu_p}, notsent_lowat не ограничен"
        _mark_finding "NEED_SYSCTL"
    fi

    local ct_max ct_cnt
    ct_max=$(sysctl -n net.netfilter.nf_conntrack_max 2>/dev/null || echo 0)
    ct_cnt=$(sysctl -n net.netfilter.nf_conntrack_count 2>/dev/null || echo 0)
    if [ "$ct_max" -eq 0 ] || [ "$ct_max" -ge 262144 ]; then
        _chk_ok "13. Таблица nf_conntrack" "Активно: ${ct_cnt} / Лимит: ${ct_max:-модуль не загружен}"
    else
        _chk_warn "13. Таблица nf_conntrack" "Лимит мал: ${ct_cnt}/${ct_max}"
        _mark_finding "NEED_SYSCTL"
    fi
    box_bottom
    echo

    # ── Блок 3: Сетевой интерфейс, RPS, NIC, MSS, Сервисы (14-18) ──
    box_top "3/6 · СЕТЕВАЯ КАРТА, RPS, MSS И СИСТЕМНЫЕ СЛУЖБЫ (ЧЕКИ 14–18)"
    local iface
    iface=$(detect_default_iface)

    local rps_val=""
    if [ -n "$iface" ] && [ -r "/sys/class/net/${iface}/queues/rx-0/rps_cpus" ]; then
        rps_val=$(tr -d '0,\n ' < "/sys/class/net/${iface}/queues/rx-0/rps_cpus" 2>/dev/null || true)
    fi
    if [ "$cores" -le 1 ] || [ -n "$rps_val" ]; then
        _chk_ok "14. Балансировка RPS/XPS" "Активна на интерфейсе ${iface:-?}"
    else
        _chk_warn "14. Балансировка RPS/XPS" "RPS выключен на ${iface:-eth0} (сеть на 1 ядре)"
        _mark_finding "NEED_RPS"
    fi

    local txq="0"
    if [ -n "$iface" ] && [ -r "/sys/class/net/${iface}/tx_queue_len" ]; then
        txq=$(cat "/sys/class/net/${iface}/tx_queue_len" 2>/dev/null || echo 0)
    fi
    if [ "${txq:-0}" -ge 5000 ]; then
        _chk_ok "15. Очередь NIC (txqueuelen)" "${iface}: txqueuelen = ${txq}"
    else
        _chk_warn "15. Очередь NIC (txqueuelen)" "${iface:-eth0}: txqueuelen = ${txq} (рекомендуется >= 5000)"
        _mark_finding "NEED_NIC"
    fi

    if command -v iptables >/dev/null 2>&1 \
       && iptables -t mangle -C OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null \
       && iptables -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
        _chk_ok "16. TCPMSS Clamp to PMTU" "Правила mangle OUTPUT + FORWARD активны"
    else
        _chk_warn "16. TCPMSS Clamp to PMTU" "Не активно на OUTPUT/FORWARD (возможен PMTU blackhole)"
        _mark_finding "NEED_MSS"
    fi

    if [ "$cores" -le 1 ] || systemctl is-active --quiet irqbalance 2>/dev/null; then
        _chk_ok "17. Служба irqbalance" "Активна"
    else
        _chk_warn "17. Служба irqbalance" "Не запущена (прерывания NIC не распределяются)"
        _mark_finding "NEED_IRQBALANCE"
    fi

    if [ -f "/etc/systemd/journald.conf.d/${ND_DROPIN_PREFIX}.conf" ] || grep -Eq '^[[:space:]]*SystemMaxUse=' /etc/systemd/journald.conf 2>/dev/null; then
        _chk_ok "18. Журнал systemd-journald" "Размер логов ограничен"
    else
        _chk_warn "18. Журнал systemd-journald" "SystemMaxUse не задан (логи могут занять диск)"
        _mark_finding "NEED_JOURNALD"
    fi
    box_bottom
    echo

    # ── Блок 4: Контейнеры RemnawaveNode и Caddy L4 Selfsteal (19-23) ─
    box_top "4/6 · DOCKER, REMNANODE И CADDY L4 SELFSTEAL (ЧЕКИ 19–23)"
    local node_port caddy_port caddy_domain xhttp_domain
    node_port=$(get_saved_node_port)
    caddy_port=$(get_saved_caddy_port)
    caddy_domain=$(get_saved_caddy_domain)
    xhttp_domain=$(get_saved_xhttp_domain)
    local ss_listening
    ss_listening=$(ss -tln 2>/dev/null || true)

    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        _chk_ok "19. Служба Docker Engine" "Работает ($(docker --version | awk '{print $3}' | tr -d ','))"
    else
        _chk_fail "19. Служба Docker Engine" "Docker не установлен или не запущен"
    fi

    if is_container_running "remnanode"; then
        if grep -qE ":${node_port}[[:space:]]" <<< "$ss_listening"; then
            _chk_ok "20. Контейнер RemnawaveNode" "Запущен, слушает порт ${node_port}/tcp"
        else
            _chk_warn "20. Контейнер RemnawaveNode" "Контейнер Up, но порт ${node_port}/tcp не отвечает"
        fi
    else
        _chk_fail "20. Контейнер RemnawaveNode" "Не установлен или остановлен"
    fi

    if is_caddy_running; then
        _chk_ok "21. Контейнер Caddy L4" "Запущен (Vision: ${caddy_domain:-?} | XHTTP: ${xhttp_domain:-?})"
    else
        _chk_fail "21. Контейнер Caddy L4" "Не установлен или остановлен"
    fi

    if awk '{print $4}' <<< "$ss_listening" | grep -q "^127\.0\.0\.1:${caddy_port}$"; then
        _chk_ok "22. Изоляция Selfsteal сокета" "Слушает строго на 127.0.0.1:${caddy_port} (Vision:${VISION_INBOUND_PORT} / XHTTP:${XHTTP_INBOUND_PORT})"
    elif grep -qE ":${caddy_port}[[:space:]]" <<< "$ss_listening"; then
        _chk_fail "22. Изоляция Selfsteal сокета" "УТЕЧКА: порт ${caddy_port} слушает публично!"
    else
        _chk_warn "22. Изоляция Selfsteal сокета" "Порт 127.0.0.1:${caddy_port} не прослушивается"
    fi

    if is_caddy_running && [ -n "$caddy_domain" ]; then
        local clean_dom="${caddy_domain#\*.}" clean_xdom="${xhttp_domain#\*.}"
        local active_cname="$CADDY_CONTAINER_NAME"
        if ! is_container_running "$active_cname"; then active_cname="caddy-selfsteal"; fi
        local cert_v="" cert_x="" certs_ok=true cert_note=""
        cert_v=$(docker exec "$active_cname" sh -c "find /data/caddy/certificates -type f -name '*${clean_dom}*.crt' 2>/dev/null | head -1" 2>/dev/null || true)
        if [ -z "$cert_v" ]; then certs_ok=false; fi
        if [ -n "$clean_xdom" ]; then
            cert_x=$(docker exec "$active_cname" sh -c "find /data/caddy/certificates -type f -name '*${clean_xdom}*.crt' 2>/dev/null | head -1" 2>/dev/null || true)
            if [ -z "$cert_x" ]; then certs_ok=false; fi
            if is_container_running "remnanode" && [ -n "$cert_x" ]; then
                local mounted_crt="/certs${cert_x#/data}"
                if docker exec remnanode test -r "$mounted_crt" 2>/dev/null; then
                    cert_note=" + /certs:ro OK"
                else
                    certs_ok=false
                    cert_note=" (нет в /certs:ro!)"
                fi
            fi
        fi
        if [ "$certs_ok" = true ]; then
            _chk_ok "23. TLS-сертификаты (/certs:ro)" "Выпущены: ${clean_dom}${clean_xdom:+, ${clean_xdom}}${cert_note}"
        else
            _chk_warn "23. TLS-сертификаты (/certs:ro)" "Не все сертификаты готовы (${clean_dom}${clean_xdom:+, ${clean_xdom}})${cert_note}"
        fi
    else
        _chk_warn "23. TLS-сертификаты (/certs:ro)" "Контейнер Caddy или домен не активен"
    fi
    box_bottom
    echo

    # ── Блок 5: Периметр безопасности и связность (Чеки 24-27) ────
    box_top "5/6 · ЗАЩИТА ПЕРИМЕТРА И СВЯЗНОСТЬ (ЧЕКИ 24–27)"
    local panel_ip ufw_out=""
    panel_ip=$(get_saved_panel_ip)
    if command -v ufw >/dev/null 2>&1; then
        ufw_out=$(ufw status 2>/dev/null || true)
    fi

    if grep -qi "Status: active" <<< "$ufw_out"; then
        _chk_ok "24. Межсетевой экран UFW" "Активен (политика deny incoming)"
    else
        _chk_fail "24. Межсетевой экран UFW" "UFW выключен!"
        _mark_finding "NEED_UFW_FIX"
    fi

    if grep -qi "Status: active" <<< "$ufw_out"; then
        if grep -E "^${node_port}(/tcp)?[[:space:]]+ALLOW[[:space:]]+Anywhere" <<< "$ufw_out" >/dev/null 2>&1; then
            _chk_fail "25. ACL порта RemnaNode" "УЯЗВИМОСТЬ: порт ${node_port} открыт всему миру (Anywhere)!"
            _mark_finding "NEED_UFW_FIX"
        elif [ -n "$panel_ip" ] && grep -F "${node_port}" <<< "$ufw_out" | grep -F "${panel_ip}" >/dev/null 2>&1; then
            _chk_ok "25. ACL порта RemnaNode" "Порт ${node_port}/tcp открыт ТОЛЬКО для ${panel_ip}"
        else
            _chk_warn "25. ACL порта RemnaNode" "Правило для панели (${panel_ip:-не задан}) не найдено в UFW"
            _mark_finding "NEED_UFW_FIX"
        fi
    else
        _chk_fail "25. ACL порта RemnaNode" "UFW неактивен, порт ${node_port} не защищен"
        _mark_finding "NEED_UFW_FIX"
    fi

    if command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active --quiet fail2ban && fail2ban-client ping >/dev/null 2>&1; then
        local jails
        jails=$(fail2ban-client status 2>/dev/null | awk -F'Jail list:' '/Jail list:/ {gsub(/^[ \t]+/, "", $2); print $2}')
        _chk_ok "26. Защита Fail2ban" "Активен (Jails: ${jails:-нет})"
    else
        _chk_fail "26. Защита Fail2ban" "Fail2ban не запущен или аварийно остановился"
        _mark_finding "NEED_F2B_FIX"
    fi

    if [ "$mode" != "--no-net" ] && [ "$mode" != "-q" ]; then
        if curl -fsSIL --connect-timeout 4 --max-time 6 https://1.1.1.1 >/dev/null 2>&1; then
            _chk_ok "27. Внешняя связность TLS" "HTTPS до 1.1.1.1 работает штатно"
        else
            _chk_fail "27. Внешняя связность TLS" "Сбой исходящего HTTPS-соединения"
        fi
    else
        _chk_ok "27. Внешняя связность TLS" "Пропущено (${mode})"
    fi
    box_bottom
    echo

    # ── Блок 6: Углубленный аудит ядра, сокетов, портов и репутации (Чеки 28-33) ─
    box_top "6/6 · PSI, UDP-БУФЕРЫ, MSS-КОЛЛАПС, ПОРТЫ И РЕПУТАЦИЯ (ЧЕКИ 28–33)"

    # 28. PSI (/proc/pressure)
    if [ -d /proc/pressure ]; then
        local psi_cpu="0.00" psi_mem="0.00" psi_io="0.00"
        [ -r /proc/pressure/cpu ]    && psi_cpu=$(awk '/^some/{for(i=1;i<=NF;i++)if($i~/^avg10=/){sub("avg10=","",$i);print $i;exit}}' /proc/pressure/cpu 2>/dev/null || echo "0.00")
        [ -r /proc/pressure/memory ] && psi_mem=$(awk '/^some/{for(i=1;i<=NF;i++)if($i~/^avg10=/){sub("avg10=","",$i);print $i;exit}}' /proc/pressure/memory 2>/dev/null || echo "0.00")
        [ -r /proc/pressure/io ]     && psi_io=$(awk '/^some/{for(i=1;i<=NF;i++)if($i~/^avg10=/){sub("avg10=","",$i);print $i;exit}}' /proc/pressure/io 2>/dev/null || echo "0.00")
        if awk -v c="${psi_cpu:-0}" -v m="${psi_mem:-0}" -v io="${psi_io:-0}" 'BEGIN{exit !(c<10 && m<10 && io<10)}'; then
            _chk_ok "28. PSI Давление ресурсов" "avg10: cpu=${psi_cpu}% mem=${psi_mem}% io=${psi_io}%"
        else
            _chk_warn "28. PSI Давление ресурсов" "Высокое ожидание PSI: cpu=${psi_cpu}% mem=${psi_mem}% io=${psi_io}%"
        fi
    else
        _chk_ok "28. PSI Давление ресурсов" "Пропущено (CONFIG_PSI не активен)"
    fi

    # 29. UDP RcvbufErrors / SndbufErrors (/proc/net/snmp)
    local udp_rcv_err=0 udp_snd_err=0
    if [ -r /proc/net/snmp ]; then
        while IFS='=' read -r uk uv; do
            case "$uk" in
                RcvbufErrors) udp_rcv_err="${uv:-0}" ;;
                SndbufErrors) udp_snd_err="${uv:-0}" ;;
            esac
        done < <(awk '/^Udp:/{if(!h){for(i=2;i<=NF;i++)n[i]=$i;h=1;next} for(i=2;i<=NF;i++)printf "%s=%d\n",n[i],$i}' /proc/net/snmp 2>/dev/null)
    fi
    if [ "${udp_rcv_err:-0}" -le 1000 ]; then
        _chk_ok "29. Ошибки буферов UDP/QUIC" "RcvbufErrors=${udp_rcv_err}, SndbufErrors=${udp_snd_err}"
    else
        _chk_warn "29. Ошибки буферов UDP/QUIC" "Дропы UDP буфера: RcvbufErrors=${udp_rcv_err} (нужен тюнинг sysctl)"
        _mark_finding "NEED_SYSCTL"
    fi

    # 30. Живые сокеты: MSS-коллапс (<256) и переполнение Accept-Queue
    local mss_low=0 full_q=""
    if command -v ss >/dev/null 2>&1; then
        mss_low=$(ss -tin 2>/dev/null | grep -oE 'mss:[0-9]+' | awk -F: '$2<256{c++} END{print c+0}')
        full_q=$(ss -tlnH 2>/dev/null | awk '$1=="LISTEN" && $3+0>0 && $2+0>=$3+0 {print $4}' | head -3 | tr '\n' ' ')
    fi
    if [ "${mss_low:-0}" -eq 0 ] && [ -z "$full_q" ]; then
        _chk_ok "30. Живые сокеты (MSS/Queue)" "Коллапсов MSS<256 нет, Accept-Queue в норме"
    else
        _chk_warn "30. Живые сокеты (MSS/Queue)" "MSS<256: ${mss_low} сок.${full_q:+ | Переполнена очередь: $full_q}"
        _mark_finding "NEED_SYSCTL"
        _mark_finding "NEED_MSS"
    fi

    # 31. Туннели, WARP SOCKS5 (Gemini/OpenAI), NetBird и стек мониторинга
    local tun_info=()
    if is_container_running "$WARP_CONTAINER_NAME"; then
        local w_port="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}" w_tr=""
        w_tr=$(curl -fsSL --socks5-hostname "127.0.0.1:${w_port}" --connect-timeout 4 --max-time 6 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
        if echo "$w_tr" | grep -qE '^warp=(on|plus)'; then
            local w_colo
            w_colo=$(echo "$w_tr" | awk -F= '/^colo=/{print $2; exit}')
            tun_info+=("WARP:OK(127.0.0.1:${w_port}/${w_colo:-CF})")
        else
            tun_info+=("WARP:WARN(not-connected)")
        fi
    elif [ -d "$WARP_DIR" ]; then
        tun_info+=("WARP:WARN(stopped)")
    fi
    if command -v netbird >/dev/null 2>&1; then
        local nb_st=0
        check_existing_netbird || nb_st=$?
        if [ $nb_st -eq 0 ]; then
            tun_info+=("NetBird:OK(${DETAIL_NETBIRD_IP:-wt0})")
        else
            tun_info+=("NetBird:WARN(disconnected)")
        fi
    fi
    if [ -d "$MONITORING_DIR" ] && [ -f "$MONITORING_DIR/docker-compose.yml" ]; then
        if is_container_running "vmagent" && is_container_running "node-exporter"; then
            tun_info+=("Monitoring:OK(vmagent+exporters)")
        else
            tun_info+=("Monitoring:WARN(stopped)")
        fi
    fi
    if [ ${#tun_info[@]} -eq 0 ]; then
        _chk_ok "31. Агенты WARP / NetBird & Метрики" "Не установлены (опциональные модули)"
    elif [[ "${tun_info[*]}" == *"WARN"* ]]; then
        _chk_warn "31. Агенты WARP / NetBird & Метрики" "${tun_info[*]}"
    else
        _chk_ok "31. Агенты WARP / NetBird & Метрики" "${tun_info[*]}"
    fi

    # 32. Аудит публично открытых портов (0.0.0.0 / [::])
    local danger_ports="" extra_ports="" ssh_p_cur
    ssh_p_cur=$(detect_ssh_port)
    if command -v ss >/dev/null 2>&1; then
        local pub_ports
        pub_ports=$(ss -tulnp 2>/dev/null | tail -n +2 | awk '
            $5 ~ /^(0\.0\.0\.0|\[::\]|\*):[0-9]+$/ {
                p=$5; sub(/.*:/,"",p); print p
            }' | sort -u -n)
        local p_item
        for p_item in $pub_ports; do
            case "$p_item" in
                80|443|"$ssh_p_cur"|"$node_port"|51820) ;;
                2375|2376|5432|3306|6379|27017|9200) danger_ports="${danger_ports}${p_item} " ;;
                *) extra_ports="${extra_ports}${p_item} " ;;
            esac
        done
    fi
    if [ -n "$danger_ports" ]; then
        _chk_fail "32. Аудит открытых портов" "ОПАСНЫЕ ПОРТЫ НАРУЖУ: ${danger_ports}(закройте через UFW/protect!)"
        _mark_finding "NEED_UFW_FIX"
    elif [ -n "$extra_ports" ]; then
        _chk_warn "32. Аудит открытых портов" "Нестандартные внешние порты: ${extra_ports}"
    else
        _chk_ok "32. Аудит открытых портов" "Слушают только штатные порты (80, 443, SSH, Node)"
    fi

    # 33. IP-репутация, Cloudflare Trace и доступность сервисов (YouTube / Google / ChatGPT / Gemini)
    if [ "$mode" != "--no-net" ] && [ "$mode" != "-q" ]; then
        local cf_trace cf_colo="?" cf_loc="?" g_code="000" yt_code="000" ai_code="000"
        cf_trace=$(curl -4 -sS --connect-timeout 4 --max-time 5 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
        if [ -n "$cf_trace" ]; then
            cf_colo=$(awk -F= '/^colo=/{print $2}' <<< "$cf_trace")
            cf_loc=$(awk -F= '/^loc=/{print $2}' <<< "$cf_trace")
        fi
        yt_code=$(curl -4 -sS -o /dev/null --connect-timeout 4 --max-time 6 -w "%{http_code}" "https://www.youtube.com/" 2>/dev/null || echo "000")
        g_code=$(curl -4 -sS -o /dev/null --connect-timeout 4 --max-time 6 -w "%{http_code}" "https://www.google.com/generate_204" 2>/dev/null || echo "000")
        ai_code=$(curl -4 -sS -o /dev/null --connect-timeout 4 --max-time 6 -w "%{http_code}" "https://chatgpt.com/" 2>/dev/null || echo "000")
        if [[ "$yt_code" =~ ^(200|301|302)$ ]] && [[ "$g_code" =~ ^(200|204)$ ]]; then
            _chk_ok "33. Репутация IP и Сервисы" "CF=${cf_colo}/${cf_loc} | YouTube=${yt_code} | Google=${g_code} | ChatGPT=${ai_code}"
        else
            _chk_warn "33. Репутация IP и Сервисы" "CF=${cf_colo}/${cf_loc} | YouTube=${yt_code} | Google=${g_code} | ChatGPT=${ai_code}"
        fi
    else
        _chk_ok "33. Репутация IP и Сервисы" "Пропущено (${mode})"
    fi
    box_bottom
    echo

    local score=$(( 100 - fail_cnt * 12 - warn_cnt * 4 ))
    [ "$score" -lt 0 ] && score=0

    box_top "ВЕРДИКТ ДИАГНОСТИКИ (33 ЧЕКА · ОЦЕНКА: ${score}/100)"
    box_row "Успешно: ${GREEN}${BOLD}${pass_cnt}${NC}   |   Предупреждений: ${YELLOW}${BOLD}${warn_cnt}${NC}   |   Ошибок: ${RED}${BOLD}${fail_cnt}${NC}   |   Сводка: ${DIM}${summary_txt}${NC}"
    if [ $fail_cnt -eq 0 ] && [ $warn_cnt -eq 0 ]; then
        box_row "${GREEN}${BOLD}Идеальное состояние! Узел полностью оптимизирован и защищен.${NC}"
    else
        box_row "${SLATE}Для авто-исправления находок запустите: ${ORANGE}${BOLD}node-mgr optimize --from-findings${NC}"
        box_row "${SLATE}Для полного профиля оптимизации:       ${ORANGE}${BOLD}node-mgr optimize --all${NC}"
        box_row "${SLATE}Для генерации nftables/SSH защиты:     ${ORANGE}${BOLD}node-mgr protect${NC}"
    fi
    box_bottom
    echo

    if [ "$emit_json_mode" = true ]; then
        exec 1>&3
        printf '{"version":"%s","host":"%s","ip":"%s","ts":"%s","score":%d,"pass":%d,"warn":%d,"fail":%d,"summary_file":"%s"}\n' \
            "$SCRIPT_VERSION" "$(hostname 2>/dev/null || echo node)" "${NODE_IP:-0.0.0.0}" \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$score" "$pass_cnt" "$warn_cnt" "$fail_cnt" "$summary_txt"
    fi
}

# ═══════════════════════════════════════════════════════════════════
#  МОДУЛЬ 2: ОПТИМИЗАЦИЯ УЗЛА (optimize / rollback / bbr3)
# ═══════════════════════════════════════════════════════════════════
_log_fix() {
    echo "$(date -u +'%Y-%m-%d %H:%M UTC') · $*" >> "$FIX_LOG"
}

opt_sysctl() {
    log_info "Применение адаптивного Highload-профиля sysctl и nf_conntrack..."
    local sysctl_file="/etc/sysctl.d/${ND_DROPIN_PREFIX}-sysctl.conf"
    rm -f /etc/sysctl.d/99-bbr.conf /etc/sysctl.d/99-xray-highload.conf /etc/sysctl.d/99-remnawave-tuning.conf 2>/dev/null || true

    local total_ram_mb rmem_max conntrack_max conntrack_buckets profile_tier
    total_ram_mb=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)

    if [ "$total_ram_mb" -lt 1800 ]; then
        profile_tier="Lite (1GB RAM)"
        rmem_max=16777216
        conntrack_max=262144
        conntrack_buckets=65536
    elif [ "$total_ram_mb" -lt 6000 ]; then
        profile_tier="Standard (2-4GB RAM)"
        rmem_max=33554432
        conntrack_max=524288
        conntrack_buckets=131072
    else
        profile_tier="Highload (8GB+ RAM)"
        rmem_max=67108864
        conntrack_max=1048576
        conntrack_buckets=262144
    fi

    local BBR_ALGO="bbr"
    if grep -q "bbr3" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        BBR_ALGO="bbr3"
    elif grep -q "bbr2" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || modprobe tcp_bbr2 2>/dev/null; then
        BBR_ALGO="bbr2"
    else
        modprobe tcp_bbr 2>/dev/null || true
        BBR_ALGO="bbr"
    fi

    local QDISC_ALGO="fq"
    if modprobe sch_cake 2>/dev/null || [ -d /sys/module/sch_cake ]; then
        QDISC_ALGO="cake"
    fi

    modprobe nf_conntrack 2>/dev/null || true
    mkdir -p /etc/modules-load.d /etc/modprobe.d
    {
        echo "nf_conntrack"
        [ "$QDISC_ALGO" = "cake" ] && echo "sch_cake"
    } > "/etc/modules-load.d/${ND_DROPIN_PREFIX}.conf"
    echo "options nf_conntrack hashsize=${conntrack_buckets}" > "/etc/modprobe.d/${ND_DROPIN_PREFIX}-conntrack.conf"
    if [ -w /sys/module/nf_conntrack/parameters/hashsize ]; then
        echo "$conntrack_buckets" > /sys/module/nf_conntrack/parameters/hashsize 2>/dev/null || true
    fi

    local reserved_node_port reserved_caddy_port
    reserved_node_port=$(get_saved_node_port)
    reserved_caddy_port=$(get_saved_caddy_port)

    cat > "$sysctl_file" << EOF
# LissVPN Node Diagnostic & Highload Kernel Profile (${profile_tier})
fs.file-max = 2097152
fs.nr_open = 2097152
fs.inotify.max_user_instances = 8192
fs.inotify.max_user_watches = 524288

net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 0
net.ipv4.ip_forward = 1

net.core.default_qdisc = ${QDISC_ALGO}
net.ipv4.tcp_congestion_control = ${BBR_ALGO}
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_ecn = 2

net.core.rmem_max = ${rmem_max}
net.core.wmem_max = ${rmem_max}
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.core.optmem_max = 65536
net.ipv4.tcp_rmem = 4096 131072 ${rmem_max}
net.ipv4.tcp_wmem = 4096 131072 ${rmem_max}
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384

net.core.netdev_max_backlog = 65536
net.core.netdev_budget = 600
net.core.netdev_budget_usecs = 8000
net.core.somaxconn = 32768
net.ipv4.tcp_max_syn_backlog = 32768
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_syn_retries = 2

net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.ip_local_reserved_ports = ${reserved_node_port},${reserved_caddy_port}
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 262144
net.ipv4.tcp_max_orphans = 65536
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_min_snd_mss = 512
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_keepalive_probes = 3

-net.netfilter.nf_conntrack_max = ${conntrack_max}
-net.netfilter.nf_conntrack_buckets = ${conntrack_buckets}
-net.netfilter.nf_conntrack_tcp_timeout_established = 1800
-net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
-net.netfilter.nf_conntrack_tcp_timeout_close_wait = 15
-net.netfilter.nf_conntrack_tcp_timeout_fin_wait = 30
-net.netfilter.nf_conntrack_udp_timeout = 15
-net.netfilter.nf_conntrack_udp_timeout_stream = 60

net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.all.src_valid_mark = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
vm.swappiness = 10
vm.overcommit_memory = 1
EOF

    sysctl --system >/dev/null 2>&1 || true
    _log_fix "sysctl profile applied (${profile_tier}, ${BBR_ALGO}+${QDISC_ALGO}, conntrack=${conntrack_max})"
    log_success "Профиль sysctl применен (${profile_tier}, ${BBR_ALGO}+${QDISC_ALGO})"
}

opt_limits() {
    log_info "Настройка системных лимитов дескрипторов (PAM & Systemd)..."
    mkdir -p /etc/security/limits.d /etc/systemd/system.conf.d /etc/systemd/user.conf.d
    cat > "/etc/security/limits.d/${ND_DROPIN_PREFIX}-limits.conf" << 'EOF'
*    soft nofile 1048576
*    hard nofile 1048576
*    soft nproc  65535
*    hard nproc  65535
root soft nofile 1048576
root hard nofile 1048576
root soft nproc  65535
root hard nproc  65535
EOF

    cat > "/etc/systemd/system.conf.d/${ND_DROPIN_PREFIX}-limits.conf" << 'EOF'
[Manager]
DefaultLimitNOFILE=1048576
DefaultLimitNPROC=1048576
EOF
    cp -f "/etc/systemd/system.conf.d/${ND_DROPIN_PREFIX}-limits.conf" "/etc/systemd/user.conf.d/${ND_DROPIN_PREFIX}-limits.conf" 2>/dev/null || true
    ulimit -n 1048576 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
    _log_fix "FD limits set to 1048576 (PAM + systemd system/user)"
    log_success "Лимиты файловых дескрипторов установлены (1048576)"
}

opt_rps() {
    log_info "Настройка Receive/Transmit Packet Steering (RPS/RFS/XPS) по всем ядрам CPU..."
    cat > /usr/local/sbin/node-mgr-rps << 'EOF'
#!/usr/bin/env bash
cores=$(nproc 2>/dev/null || echo 1)
if [ "$cores" -le 1 ]; then exit 0; fi

full_groups=$(( cores / 32 ))
rem_bits=$(( cores % 32 ))
mask=""
if [ "$rem_bits" -gt 0 ]; then
    mask=$(printf '%x' $(( (1 << rem_bits) - 1 )))
fi
for ((g=0; g<full_groups; g++)); do
    if [ -n "$mask" ]; then
        mask="${mask},ffffffff"
    else
        mask="ffffffff"
    fi
done

entries=32768
sysctl -w net.core.rps_sock_flow_entries=$entries >/dev/null 2>&1 || true
for iface_dir in /sys/class/net/*; do
    iface=$(basename "$iface_dir")
    if [ "$iface" = "lo" ]; then continue; fi
    rx_queues=( "${iface_dir}/queues/rx-"* )
    if [ -d "${rx_queues[0]}" ]; then
        rx_cnt=${#rx_queues[@]}
        flow_cnt=$(( entries / rx_cnt ))
        for q in "${rx_queues[@]}"; do
            echo "$mask" > "$q/rps_cpus" 2>/dev/null || true
            echo "$flow_cnt" > "$q/rps_flow_cnt" 2>/dev/null || true
        done
    fi
    tx_queues=( "${iface_dir}/queues/tx-"* )
    if [ -d "${tx_queues[0]}" ]; then
        for tq in "${tx_queues[@]}"; do
            [ -w "$tq/xps_cpus" ] && echo "$mask" > "$tq/xps_cpus" 2>/dev/null || true
        done
    fi
done
EOF
    chmod 755 /usr/local/sbin/node-mgr-rps
    /usr/local/sbin/node-mgr-rps || true

    cat > /etc/systemd/system/node-diagnostic-rps.service << 'EOF'
[Unit]
Description=LissVPN RPS/RFS/XPS Multi-Queue Packet Steering
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/node-mgr-rps
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now node-diagnostic-rps.service >/dev/null 2>&1 || true
    _log_fix "RPS/RFS/XPS packet steering enabled"
    log_success "RPS/RFS/XPS распределение пакетов по ядрам активировано"
}

opt_nic() {
    log_info "Тюнинг сетевой карты (GRO/GSO/TSO on, LRO off, txqueuelen 10000 & TCPMSS)..."
    if ! command -v ethtool >/dev/null 2>&1 && [ ! -x /usr/sbin/ethtool ] && [ ! -x /sbin/ethtool ]; then
        install_package ethtool || true
    fi
    cat > /usr/local/sbin/node-mgr-nic << 'EOF'
#!/usr/bin/env bash
iface=$(ip route show default 2>/dev/null | awk '/default/ {print $5; exit}')
if [ -n "$iface" ]; then
    ip link set dev "$iface" txqueuelen 10000 2>/dev/null || true
    if command -v ethtool >/dev/null 2>&1; then
        ethtool -K "$iface" gro on gso on tso on lro off 2>/dev/null || true
        ethtool -G "$iface" rx 4096 tx 4096 2>/dev/null || true
    fi
fi
if command -v iptables >/dev/null 2>&1; then
    if ! iptables -t mangle -C OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
        iptables -t mangle -A OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
    fi
    if ! iptables -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
        iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
    fi
fi
EOF
    chmod 755 /usr/local/sbin/node-mgr-nic
    /usr/local/sbin/node-mgr-nic || true

    cat > /etc/systemd/system/node-diagnostic-nic.service << 'EOF'
[Unit]
Description=LissVPN NIC Offloads, Queue & TCPMSS Clamp
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/node-mgr-nic
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now node-diagnostic-nic.service >/dev/null 2>&1 || true
    _log_fix "NIC offloads (GRO/GSO/TSO on, LRO off), txqueuelen=10000 & TCPMSS applied"
    log_success "Аппаратные оффлоады NIC (LRO off), txqueuelen=10000 и TCPMSS настроены"
}

opt_mss() {
    log_info "Включение iptables TCPMSS clamp to PMTU..."
    if command -v iptables >/dev/null 2>&1; then
        if ! iptables -t mangle -C OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
            iptables -t mangle -A OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
        fi
        if ! iptables -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
            iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
        fi
        _log_fix "iptables TCPMSS clamp-mss-to-pmtu enabled"
        log_success "Правило TCPMSS clamp-mss-to-pmtu активно"
    fi
}

opt_irqbalance() {
    local cores
    cores=$(nproc 2>/dev/null || echo 1)
    if [ "$cores" -le 1 ]; then
        return 0
    fi
    log_info "Установка и запуск службы irqbalance..."
    if ! command -v irqbalance >/dev/null 2>&1 && [ ! -x /usr/sbin/irqbalance ]; then
        if ! install_package irqbalance; then
            log_warning "Не удалось установить пакет irqbalance (пропускаем)"
            return 0
        fi
    fi
    systemctl enable --now --no-block irqbalance >/dev/null 2>&1 || true
    _log_fix "irqbalance enabled"
    log_success "Служба irqbalance активна"
}

opt_journald() {
    log_info "Ограничение размера системного журнала systemd-journald (200M)..."
    mkdir -p /etc/systemd/journald.conf.d
    cat > "/etc/systemd/journald.conf.d/${ND_DROPIN_PREFIX}.conf" << 'EOF'
[Journal]
SystemMaxUse=200M
RuntimeMaxUse=100M
MaxRetentionSec=14day
Compress=yes
EOF
    systemctl restart systemd-journald >/dev/null 2>&1 || true
    journalctl --vacuum-size=200M >/dev/null 2>&1 || true
    _log_fix "journald capped at 200M"
    log_success "Журнал systemd-journald ограничен до 200 МБ"
}

opt_zram() {
    log_info "Настройка сжатого swap в памяти (Zram)..."
    if ! modprobe zram 2>/dev/null; then
        log_warning "Модуль ядра zram недоступен на данной виртуализации"
        return 0
    fi
    cat > /usr/local/sbin/node-mgr-zram << 'EOF'
#!/usr/bin/env bash
if ! modprobe zram num_devices=1 2>/dev/null; then exit 0; fi
swapoff /dev/zram0 2>/dev/null || true
echo 1 > /sys/block/zram0/reset 2>/dev/null || true
echo lz4 > /sys/block/zram0/comp_algorithm 2>/dev/null || echo zstd > /sys/block/zram0/comp_algorithm 2>/dev/null || true
ram_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
zram_bytes=$(( (ram_kb / 2) * 1024 ))
echo "$zram_bytes" > /sys/block/zram0/disksize
mkswap /dev/zram0 >/dev/null 2>&1
swapon -p 100 /dev/zram0
EOF
    chmod 755 /usr/local/sbin/node-mgr-zram
    /usr/local/sbin/node-mgr-zram || true

    cat > /etc/systemd/system/node-diagnostic-zram.service << 'EOF'
[Unit]
Description=LissVPN Zram Compressed Swap
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/node-mgr-zram
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now node-diagnostic-zram.service >/dev/null 2>&1 || true
    _log_fix "zram-swap enabled (50% RAM)"
    log_success "Zram-swap успешно активирован"
}

opt_shaper() {
    local bw_mbit="${1:-}"
    local def_if
    def_if=$(detect_default_iface)
    if [ -z "$def_if" ]; then
        log_error "Не удалось определить основной сетевой интерфейс для шейпинга"
        return 1
    fi

    if [ -z "$bw_mbit" ] && [ "${NON_INTERACTIVE:-false}" != true ]; then
        local link_spd=""
        link_spd=$(cat "/sys/class/net/${def_if}/speed" 2>/dev/null || echo "")
        local def_bw="950"
        if [[ "$link_spd" =~ ^[0-9]+$ ]] && [ "$link_spd" -gt 10 ] && [ "$link_spd" -le 25000 ]; then
            def_bw=$(( link_spd * 95 / 100 ))
        fi
        prompt_input "Лимит канала для CAKE Fair Queueing в Мбит/с (95% от порта VPS) [${def_bw}]" bw_mbit "$def_bw" || return $?
    fi
    bw_mbit="${bw_mbit:-950}"
    if ! [[ "$bw_mbit" =~ ^[0-9]+$ ]] || [ "$bw_mbit" -lt 10 ]; then
        bw_mbit=950
    fi

    log_info "Настройка Smart Traffic Shaper (CAKE dual-srchost / fq_codel) на ${def_if} (${bw_mbit} Mbit/s)..."
    modprobe sch_cake 2>/dev/null || true

    cat > /usr/local/sbin/node-mgr-shaper << EOF
#!/usr/bin/env bash
IFACE="${def_if}"
BW="${bw_mbit}mbit"
modprobe sch_cake 2>/dev/null || true
if tc qdisc replace dev "\$IFACE" root cake bandwidth "\$BW" diffserv4 nat dual-srchost 2>/dev/null; then
    exit 0
fi
tc qdisc replace dev "\$IFACE" root fq_codel 2>/dev/null || true
EOF
    chmod 755 /usr/local/sbin/node-mgr-shaper
    /usr/local/sbin/node-mgr-shaper || true

    cat > /etc/systemd/system/node-diagnostic-shaper.service << EOF
[Unit]
Description=LissVPN Smart Traffic Shaper (CAKE Fair Queueing)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/node-mgr-shaper
ExecStop=/sbin/tc qdisc replace dev ${def_if} root fq
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now node-diagnostic-shaper.service >/dev/null 2>&1 || true
    _log_fix "CAKE traffic shaper enabled on ${def_if} (${bw_mbit}mbit, dual-srchost)"
    log_success "Smart Traffic Shaper активирован на ${def_if} (${bw_mbit} Мбит/с, честное деление канала между клиентами)"
}

run_optimize() {
    _init_env
    local flag="${1:---all}"
    local arg2="${2:-}"
    print_header "ОПТИМИЗАЦИЯ И ТЮНИНГ УЗЛА (${flag})"

    case "$flag" in
        --all)
            opt_sysctl
            opt_limits
            opt_rps
            opt_nic
            opt_mss
            opt_irqbalance
            opt_journald
            STATUS_NETWORK="применены"
            ;;
        --from-findings)
            if [ ! -f "$FINDINGS_FILE" ]; then
                log_info "Файл находок не найден, запускаем предварительную диагностику..."
                run_diagnose "--no-net"
            fi
            if grep -q "^NEED_SYSCTL=1" "$FINDINGS_FILE" 2>/dev/null; then opt_sysctl; fi
            if grep -q "^NEED_LIMITS=1" "$FINDINGS_FILE" 2>/dev/null; then opt_limits; fi
            if grep -q "^NEED_RPS=1" "$FINDINGS_FILE" 2>/dev/null; then opt_rps; fi
            if grep -q "^NEED_NIC=1" "$FINDINGS_FILE" 2>/dev/null; then opt_nic; fi
            if grep -q "^NEED_MSS=1" "$FINDINGS_FILE" 2>/dev/null; then opt_mss; fi
            if grep -q "^NEED_IRQBALANCE=1" "$FINDINGS_FILE" 2>/dev/null; then opt_irqbalance; fi
            if grep -q "^NEED_JOURNALD=1" "$FINDINGS_FILE" 2>/dev/null; then opt_journald; fi
            if grep -q "^NEED_ZRAM=1" "$FINDINGS_FILE" 2>/dev/null; then opt_zram; fi
            if grep -q "^NEED_UFW_FIX=1" "$FINDINGS_FILE" 2>/dev/null; then setup_ufw; fi
            if grep -q "^NEED_F2B_FIX=1" "$FINDINGS_FILE" 2>/dev/null; then install_fail2ban; fi
            ;;
        --zram)            opt_zram ;;
        --shaper|--shape)  opt_shaper "$arg2" ;;
        --sysctl)          opt_sysctl ;;
        --limits)          opt_limits ;;
        --rps)             opt_rps ;;
        --nic)             opt_nic ;;
        --mss)             opt_mss ;;
        --irqbalance)      opt_irqbalance ;;
        --journald)        opt_journald ;;
        *)
            opt_sysctl
            opt_limits
            opt_rps
            opt_nic
            opt_mss
            opt_irqbalance
            opt_journald
            ;;
    esac
    echo
    log_success "Оптимизация завершена."
}

run_rollback() {
    _init_env
    print_header "ОТКАТ НАЛОЖЕННЫХ ОПТИМИЗАЦИЙ (ROLLBACK)"

    rm -f "/etc/sysctl.d/${ND_DROPIN_PREFIX}-sysctl.conf" \
          "/etc/security/limits.d/${ND_DROPIN_PREFIX}-limits.conf" \
          "/etc/systemd/system.conf.d/${ND_DROPIN_PREFIX}-limits.conf" \
          "/etc/systemd/user.conf.d/${ND_DROPIN_PREFIX}-limits.conf" \
          "/etc/modules-load.d/${ND_DROPIN_PREFIX}.conf" \
          "/etc/modprobe.d/${ND_DROPIN_PREFIX}-conntrack.conf" \
          "/etc/systemd/journald.conf.d/${ND_DROPIN_PREFIX}.conf" 2>/dev/null || true

    for svc in node-diagnostic-rps node-diagnostic-nic node-diagnostic-zram node-diagnostic-shaper; do
        systemctl disable --now "${svc}.service" 2>/dev/null || true
        rm -f "/etc/systemd/system/${svc}.service"
    done
    rm -f /usr/local/sbin/node-mgr-rps /usr/local/sbin/node-mgr-nic /usr/local/sbin/node-mgr-zram /usr/local/sbin/node-mgr-shaper

    local def_if
    def_if=$(detect_default_iface)
    if [ -n "$def_if" ] && command -v tc >/dev/null 2>&1; then
        tc qdisc replace dev "$def_if" root fq 2>/dev/null || true
    fi

    if command -v iptables >/dev/null 2>&1; then
        iptables -t mangle -D OUTPUT -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
        iptables -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
    fi

    sysctl --system >/dev/null 2>&1 || true
    systemctl daemon-reload
    _log_fix "rollback executed"
    log_success "Все кастомные оптимизации сняты, восстановлены параметры ОС по умолчанию."
}

run_bbr3_xanmod() {
    _init_env
    print_header "УСТАНОВКА ЯДРА XANMOD (BBRv3)"

    if [ "$(uname -m)" != "x86_64" ] || [[ "$PKG_MANAGER" != "apt-get" ]]; then
        log_error "Ядро XanMod поддерживается только на Debian/Ubuntu x86_64"
        return 1
    fi

    local virt_type
    virt_type=$(detect_virt)
    case "$virt_type" in
        lxc|lxc-libvirt|openvz|docker|podman|systemd-nspawn)
            log_error "Контейнерная виртуализация ($virt_type): ядро общее с хостом, замена невозможна"
            return 1
            ;;
    esac

    local cpu_model xanmod_level="x64v1"
    cpu_model=$(awk -F: '/model name/{gsub(/^ +/,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null || echo "unknown")
    if grep -q "avx512" /proc/cpuinfo 2>/dev/null; then
        xanmod_level="x64v4"
    elif grep -q "avx2" /proc/cpuinfo 2>/dev/null; then
        xanmod_level="x64v3"
    elif grep -q "sse4_2" /proc/cpuinfo 2>/dev/null; then
        xanmod_level="x64v2"
    fi
    log_info "Текущее ядро: $(uname -r) | CPU: ${cpu_model} | Профиль ISA: ${ORANGE}${xanmod_level}${NC}"
    if echo "$cpu_model" | grep -qiE 'QEMU Virtual CPU|Common KVM processor|Common 32-bit KVM|kvm64|qemu64'; then
        log_warning "Гипервизор маскирует модель CPU (${cpu_model}) — выбран безопасный профиль ${xanmod_level}"
    fi

    local codename=""
    codename=$(. /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}" || true)
    [ -z "$codename" ] && codename=$(lsb_release -cs 2>/dev/null || echo "releases")
    local suite="$codename"
    local http_code
    http_code=$(curl -fsSL -o /dev/null -w '%{http_code}' --connect-timeout 6 "https://deb.xanmod.org/dists/${suite}/Release" 2>/dev/null || echo "000")
    if [ "$http_code" != "200" ]; then
        http_code=$(curl -fsSL -o /dev/null -w '%{http_code}' --connect-timeout 6 "https://deb.xanmod.org/dists/releases/Release" 2>/dev/null || echo "000")
        if [ "$http_code" = "200" ]; then
            suite="releases"
        else
            log_error "Репозиторий XanMod не отвечает или не поддерживает дистрибутив '${codename}' (HTTP ${http_code})"
            return 1
        fi
    fi

    local yn_rc=0
    prompt_yn "Установить пакет linux-xanmod-${xanmod_level} из ветки '${suite}' (потребуется перезагрузка)? (y/n)" "y" || yn_rc=$?
    if [ "$yn_rc" -ne 0 ]; then
        return "$yn_rc"
    fi

    if ! command -v gpg >/dev/null 2>&1; then install_package gnupg; fi
    local xanmod_key="/usr/share/keyrings/xanmod-archive-keyring.gpg"
    local raw_key
    raw_key=$(create_temp_file)
    if ! curl -fsSL --connect-timeout 10 https://dl.xanmod.org/archive.key -o "$raw_key"; then
        log_error "Не удалось скачать GPG-ключ XanMod"
        return 1
    fi
    local expected_fpr="D38D7D1DA1349567ADED882D86F7D09EE734E623"
    local got_fpr
    got_fpr=$(gpg --batch --with-colons --import-options show-only --import < "$raw_key" 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}' || true)
    if [ -n "$got_fpr" ] && [ "$got_fpr" != "$expected_fpr" ]; then
        log_error "Несовпадение GPG fingerprint ключа XanMod: получен ${got_fpr}, ожидался ${expected_fpr}"
        return 1
    fi
    gpg --batch --yes --dearmor -o "$xanmod_key" < "$raw_key"
    echo "deb [signed-by=$xanmod_key] https://deb.xanmod.org ${suite} main" > /etc/apt/sources.list.d/xanmod-release.list
    apt-get update -qq >/dev/null 2>&1

    log_info "Установка linux-xanmod-${xanmod_level}..."
    if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "linux-xanmod-${xanmod_level}"; then
        _log_fix "XanMod kernel (${xanmod_level}) installed"
        log_success "Ядро XanMod (${xanmod_level}) успешно установлено!"
        local k_cnt
        k_cnt=$(find /boot -maxdepth 1 -name 'vmlinuz-*' 2>/dev/null | wc -l)
        log_info "Пре-ребут проверка: ядер в /boot = ${k_cnt} (старое ядро сохранено для отката в GRUB)"
        log_warning "Выполните 'reboot' в удобное время для загрузки с ядром BBRv3."
    else
        log_error "Не удалось установить пакет ядра XanMod"
        rm -f /etc/apt/sources.list.d/xanmod-release.list
        return 1
    fi
}

# ═══════════════════════════════════════════════════════════════════
#  МОДУЛЬ 3: DOCKER, CADDY (/opt/selfsteel), REMNAWAVE API & REMNANODE
# ═══════════════════════════════════════════════════════════════════
install_docker() {
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        log_success "Docker Engine уже установлен и работает"
        return 0
    fi

    if [[ "$PKG_MANAGER" == "apt-get" ]]; then wait_for_dpkg_lock || true; fi

    log_info "Установка официального Docker Engine и Docker Compose v2..."
    local docker_install_log docker_script
    docker_install_log=$(create_temp_file)
    docker_script=$(create_temp_file)

    if ! curl -fsSL https://get.docker.com -o "$docker_script" 2>/dev/null; then
        return 1
    fi
    sh "$docker_script" >"$docker_install_log" 2>&1 &
    spinner $! "Установка Docker Engine..."

    systemctl enable --now docker >/dev/null 2>&1 || true
    sleep 2
    if docker info >/dev/null 2>&1; then return 0; fi
    return 1
}

check_docker_compose() {
    local retries=0
    while [ $retries -lt 5 ]; do
        if docker compose version >/dev/null 2>&1; then return 0; fi
        sleep 2
        retries=$((retries + 1))
    done
    return 1
}

check_existing_remnanode() {
    if [ -d "$REMNANODE_DIR" ] && [ -f "$REMNANODE_DIR/docker-compose.yml" ]; then
        return 0
    fi
    return 1
}

check_existing_caddy() {
    if [ -d "$CADDY_DIR" ] && [ -f "$CADDY_DIR/docker-compose.yml" ]; then
        return 0
    fi
    return 1
}

setup_logrotate() {
    if ! command -v logrotate >/dev/null 2>&1; then
        install_package logrotate 2>/dev/null || true
    fi
    if command -v logrotate >/dev/null 2>&1; then
        cat > /etc/logrotate.d/remnanode << 'EOF'
/var/log/remnanode/*.log {
    size 50M
    rotate 5
    compress
    missingok
    notifempty
    copytruncate
}
EOF
    fi
}

install_xray_core() {
    log_info "Скачивание свежего релиза Xray-core с GitHub..."
    local ARCH
    ARCH=$(detect_arch xray) || return 1
    if ! command -v unzip >/dev/null 2>&1; then
        install_package unzip || return 1
    fi

    local api_response latest_release
    # У XTLS релизы помечаются pre-release, поэтому берем первый из /releases?per_page=1
    api_response=$(curl -s --connect-timeout 10 --max-time 25 "https://api.github.com/repos/XTLS/Xray-core/releases?per_page=1" 2>/dev/null) || true
    latest_release=$(echo "$api_response" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
    if [ -z "$latest_release" ]; then
        api_response=$(curl -s --connect-timeout 10 --max-time 25 "https://api.github.com/repos/XTLS/Xray-core/releases/latest" 2>/dev/null) || true
        latest_release=$(echo "$api_response" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
    fi
    if [ -z "$latest_release" ]; then return 1; fi

    local xray_filename="Xray-linux-$ARCH.zip"
    mkdir -p "$REMNANODE_DATA_DIR"
    if ! download_with_progress "https://github.com/XTLS/Xray-core/releases/download/${latest_release}/${xray_filename}" "${REMNANODE_DATA_DIR}/${xray_filename}" "Загрузка Xray-core ${latest_release}..."; then
        return 1
    fi

    unzip -o "${REMNANODE_DATA_DIR}/${xray_filename}" -d "$REMNANODE_DATA_DIR" >/dev/null 2>&1
    rm -f "${REMNANODE_DATA_DIR}/${xray_filename}"
    chmod +x "$REMNANODE_DATA_DIR/xray"
    log_success "Xray-core (${latest_release}) установлен в ${REMNANODE_DATA_DIR}/xray"
    return 0
}

# Генерация пары ключей X25519 (Private / Public) для Reality
generate_x25519_keypair() {
    local out=""
    if [ -x "$REMNANODE_DATA_DIR/xray" ]; then
        out=$("$REMNANODE_DATA_DIR/xray" x25519 2>/dev/null || true)
    fi
    if [ -z "$out" ] && is_container_running "remnanode"; then
        out=$(docker exec remnanode xray x25519 2>/dev/null || true)
    fi
    if [ -z "$out" ] && command -v docker >/dev/null 2>&1; then
        out=$(docker run --rm ghcr.io/xtls/xray-core:latest x25519 2>/dev/null || true)
    fi
    local priv pub
    priv=$(echo "$out" | awk -F': ' '/Private key|PrivateKey/ {print $2; exit}' | tr -d '[:space:]')
    pub=$(echo "$out" | awk -F': ' '/Public key|PublicKey|Password/ {print $2; exit}' | tr -d '[:space:]')

    if [ -z "$priv" ] || [ -z "$pub" ]; then
        # Fallback генерация через openssl x25519
        local pem
        pem=$(openssl genpkey -algorithm X25519 2>/dev/null || true)
        if [ -n "$pem" ]; then
            priv=$(echo "$pem" | openssl pkey -outform DER 2>/dev/null | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=')
            pub=$(echo "$pem" | openssl pkey -pubout -outform DER 2>/dev/null | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=')
        fi
    fi
    echo "${priv}:${pub}"
}

# Вычисление Reality Public Key (X25519) из Private Key (PKCS8 DER ASN.1 prefix)
x25519_pubkey() {
    local priv="${1:-}" b64
    [ -n "$priv" ] || return 1
    b64=$(printf '%s' "$priv" | tr -- '-_' '+/' | tr -d '\r\n ')
    case $(( ${#b64} % 4 )) in
        2) b64="${b64}==" ;;
        3) b64="${b64}=" ;;
    esac
    {
        printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x6e\x04\x22\x04\x20'
        { printf '%s' "$b64" | base64 -d 2>/dev/null || printf '%s' "$b64" | base64 -D 2>/dev/null; }
    } | openssl pkey -inform DER -pubout -outform DER 2>/dev/null \
      | tail -c 32 | base64 | tr '+/' '-_' | tr -d '=\n'
}

# ── Шаблоны маскировки в /opt/html ────────────────────────────────
TEMPLATES=(
    "10gag:Сайт мемов (10gag)"
    "503-1:Техническая страница 503 (v1)"
    "503-2:Техническая страница 503 (v2)"
    "convertit:Конвертер документов (Convertit)"
    "converter:Студия медиа-конвертации"
    "downloader:Загрузчик файлов"
    "filecloud:Облачное хранилище (FileCloud)"
    "games-site:Игровой ретро-портал"
    "modmanager:Менеджер модификаций"
    "speedtest:Измеритель скорости сети"
    "YouTube:Видео-шлюз с проверкой"
)

inject_antifingerprint_hash() {
    local target_html="$CADDY_HTML_DIR/index.html"
    if [ -f "$target_html" ]; then
        local fp_hash
        fp_hash=$(openssl rand -hex 6 2>/dev/null || echo "8a4f1c9e2b01")
        sed -i "s/<html/<html data-edge-rev=\"${fp_hash}\"/I" "$target_html" 2>/dev/null || true
        echo "<!-- edge-node-signature: ${fp_hash} -->" >> "$target_html"
        log_success "Внедрена уникальная anti-fingerprint сигнатура: ${fp_hash}"
    fi
}

create_default_fallback_html() {
    mkdir -p "$CADDY_HTML_DIR"
    cat > "$CADDY_HTML_DIR/index.html" << 'EOF'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1.0">
<title>Edge AST Schema Gateway</title>
<style>body{background:#151419;color:#fbfbfb;font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}.box{border:1px solid #2b2933;padding:2rem 2.5rem;border-radius:10px;max-width:460px;text-align:center}.tag{color:#F56E0F;font-family:monospace;font-size:.85rem;margin-top:1rem}</style>
</head>
<body><div class="box"><h3>Edge Gateway Ready</h3><p>Deterministic payload inspection endpoint is active.</p><div class="tag">status: operational</div></div></body>
</html>
EOF
    inject_antifingerprint_hash
}

download_template() {
    local template_folder="$1"
    local template_label="${2:-$1}"
    log_info "Установка шаблона маскировки в ${CADDY_HTML_DIR}: ${template_label}..."

    mkdir -p "$CADDY_HTML_DIR"
    find "${CADDY_HTML_DIR:?}" -mindepth 1 -delete 2>/dev/null || true

    local base_url="https://raw.githubusercontent.com/Case211/remnanode-install/main/sni-templates/$template_folder"
    if curl -fsSL --connect-timeout 8 "$base_url/index.html" -o "$CADDY_HTML_DIR/index.html" 2>/dev/null; then
        curl -fsSL --connect-timeout 5 "$base_url/favicon.ico" -o "$CADDY_HTML_DIR/favicon.ico" 2>/dev/null || true
        inject_antifingerprint_hash
    else
        create_default_fallback_html
    fi
}

select_and_download_template() {
    echo -e "  ${WHITE}Выберите HTML-шаблон для маскировки Reality (${CADDY_HTML_DIR}):${NC}"
    local i=1
    for entry in "${TEMPLATES[@]}"; do
        printf "    ${ORANGE}%2d)${NC} %s\n" "$i" "${entry#*:}"
        i=$((i + 1))
    done
    printf "    ${ORANGE}%2d)${NC} ${YELLOW}Случайный шаблон${NC}\n" "$i"
    printf "     ${ORANGE}0)${NC} ${GRAPHITE}Назад / Отмена${NC}\n"
    echo

    local tmpl_choice="$i"
    if [ "${NON_INTERACTIVE:-false}" != true ]; then
        prompt_choice "Номер шаблона [1-$i, 0=Назад]: " "$i" tmpl_choice "$i" || return $?
    fi

    local entry
    if [ "$tmpl_choice" -eq "$i" ]; then
        entry="${TEMPLATES[$RANDOM % ${#TEMPLATES[@]}]}"
    else
        entry="${TEMPLATES[$((tmpl_choice - 1))]}"
    fi
    download_template "${entry%%:*}" "${entry#*:}"
}

# ── Ожидание выписки ACME сертификата в томе Caddy ───────────────
wait_for_caddy_certificate() {
    local domain="$1"
    local max_wait="${2:-90}"
    local waited=0

    log_info "Ожидание выпуска SSL-сертификата для ${domain} (до ${max_wait} сек)..."
    while [ $waited -lt "$max_wait" ]; do
        local c_running="" c_restarting=""
        c_running=$(docker inspect -f '{{.State.Running}}' "$CADDY_CONTAINER_NAME" 2>/dev/null || echo "false")
        c_restarting=$(docker inspect -f '{{.State.Restarting}}' "$CADDY_CONTAINER_NAME" 2>/dev/null || echo "false")
        if [ "$c_running" != "true" ] || [ "$c_restarting" = "true" ]; then
            log_error "Контейнер ${CADDY_CONTAINER_NAME} остановился или перезапускается во время выпуска сертификата!"
            docker logs --tail 25 "$CADDY_CONTAINER_NAME" 2>&1 | sed 's/^/    /' || true
            return 1
        fi
        local found_crt=""
        found_crt=$(docker exec "$CADDY_CONTAINER_NAME" sh -c "find /data/caddy/certificates -type f -name '${domain}.crt' 2>/dev/null | head -1" 2>/dev/null || true)
        if [ -n "$found_crt" ]; then
            log_success "SSL-сертификат успешно получен: ${found_crt}"
            return 0
        fi
        sleep 3
        waited=$((waited + 3))
    done

    log_warning "Таймаут ожидания сертификата для ${domain} (${max_wait}с)."
    log_info "Последние ошибки ACME/TLS из логов ${CADDY_CONTAINER_NAME}:"
    docker logs --tail 40 "$CADDY_CONTAINER_NAME" 2>&1 | grep -iE 'error|err|acme|challenge|obtain|tls|nxdomain|timeout|refused|rate|unauthorized|cloudflare' | tail -n 12 | sed 's/^/    /' || true
    log_warning "Проверьте DNS A/AAAA запись ${domain} -> ${NODE_IP} (Cloudflare: серое облако DNS-only) и открытость 80/tcp в облачном фаерволе."
    return 0
}

# ── Сборка/загрузка образа Caddy L4 (быстрая предсборка + OOM-safe fallback) ─
build_caddy_l4_image() {
    local cert_choice="${1:-1}"
    local force_rebuild="${2:-false}"

    local need_build=false
    if [ "$force_rebuild" = "true" ] || ! docker image inspect caddy-l4:local >/dev/null 2>&1; then
        need_build=true
    elif ! docker run --rm caddy-l4:local caddy list-modules 2>/dev/null | grep -q "layer4"; then
        need_build=true
    elif [ "$cert_choice" = "2" ] && ! docker run --rm caddy-l4:local caddy list-modules 2>/dev/null | grep -q "dns.providers.cloudflare"; then
        need_build=true
    fi

    if [ "$need_build" != "true" ]; then
        return 0
    fi

    # Шаг A: Быстрая загрузка официальной предсборки с caddyserver.com/api/download (без компиляции Go на VPS)
    local caddy_arch=""
    case "$(uname -m)" in
        x86_64|amd64) caddy_arch="amd64" ;;
        aarch64|arm64) caddy_arch="arm64" ;;
    esac

    if [ -n "$caddy_arch" ]; then
        local dl_url="https://caddyserver.com/api/download?os=linux&arch=${caddy_arch}&p=github.com/mholt/caddy-l4"
        local mod_check="layer4"
        if [ "$cert_choice" = "2" ]; then
            dl_url="${dl_url}&p=github.com/caddy-dns/cloudflare"
            mod_check="dns.providers.cloudflare"
        fi

        log_info "Загрузка официальной сборки Caddy L4 (${caddy_arch}) без нагрузки на RAM/CPU..."
        rm -f "$CADDY_DIR/caddy.bin.tmp"
        if curl -fsSL --connect-timeout 15 --max-time 120 "$dl_url" -o "$CADDY_DIR/caddy.bin.tmp" 2>/dev/null; then
            local bin_size elf_magic
            bin_size=$(stat -c%s "$CADDY_DIR/caddy.bin.tmp" 2>/dev/null || wc -c < "$CADDY_DIR/caddy.bin.tmp" 2>/dev/null || echo 0)
            elf_magic=$(od -An -N4 -tx1 "$CADDY_DIR/caddy.bin.tmp" 2>/dev/null | tr -d ' \n' || true)
            if [ "${bin_size:-0}" -gt 15000000 ] && [ "$elf_magic" = "7f454c46" ]; then
                mv -f "$CADDY_DIR/caddy.bin.tmp" "$CADDY_DIR/caddy.bin"
                chmod 755 "$CADDY_DIR/caddy.bin"
                cat > "$CADDY_DIR/Dockerfile" << EOF
FROM caddy:2-alpine
COPY caddy.bin /usr/bin/caddy
RUN chmod 755 /usr/bin/caddy && /usr/bin/caddy list-modules | grep -q "${mod_check}"
EOF
                if docker compose --project-directory "$CADDY_DIR" build --pull; then
                    log_success "Образ caddy-l4:local собран из официальной предсборки за секунды"
                    return 0
                fi
            fi
        fi
        rm -f "$CADDY_DIR/caddy.bin.tmp" "$CADDY_DIR/caddy.bin"
        log_warning "Быстрая загрузка предсборки Caddy не удалась, переходим к xcaddy fallback (1 поток + swap-защита)..."
    fi

    # Шаг B (Fallback): Локальная компиляция xcaddy с ограничением памяти Go и временным swap при RAM+Swap < 2.5 GB
    local total_mem_swap_mb free_disk_mb temp_swap=""
    total_mem_swap_mb=$(awk '/MemTotal|SwapTotal/ {sum+=$2} END {print int(sum/1024)}' /proc/meminfo 2>/dev/null || echo 2048)
    if [ "${total_mem_swap_mb:-0}" -lt 2500 ]; then
        free_disk_mb=$(df -Pm /var/tmp 2>/dev/null | awk 'NR==2 {print $4}' || echo 0)
        if [ "${free_disk_mb:-0}" -gt 2200 ]; then
            temp_swap="/var/tmp/node-mgr-caddy.swap"
            log_info "Мало памяти (${total_mem_swap_mb} МБ RAM+Swap): подключаем временный swap 1.5 ГБ для Go build..."
            rm -f "$temp_swap"
            if fallocate -l 1536M "$temp_swap" 2>/dev/null || dd if=/dev/zero of="$temp_swap" bs=1M count=1536 status=none 2>/dev/null; then
                chmod 600 "$temp_swap"
                if mkswap "$temp_swap" >/dev/null 2>&1 && swapon "$temp_swap" 2>/dev/null; then
                    true
                else
                    rm -f "$temp_swap"
                    temp_swap=""
                fi
            else
                rm -f "$temp_swap"
                temp_swap=""
            fi
        fi
    fi

    if [ "$cert_choice" = "2" ]; then
        cat > "$CADDY_DIR/Dockerfile" << 'EOF'
FROM caddy:2-builder AS builder
ENV GOMAXPROCS=1 CGO_ENABLED=0 GOFLAGS="-p=1" GOMEMLIMIT=700MiB
RUN xcaddy build --with github.com/mholt/caddy-l4 --with github.com/caddy-dns/cloudflare

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
EOF
    else
        cat > "$CADDY_DIR/Dockerfile" << 'EOF'
FROM caddy:2-builder AS builder
ENV GOMAXPROCS=1 CGO_ENABLED=0 GOFLAGS="-p=1" GOMEMLIMIT=700MiB
RUN xcaddy build --with github.com/mholt/caddy-l4

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
EOF
    fi

    log_info "Сборка образа Caddy с модулем layer4 через xcaddy (1 поток; на 1 vCPU занимает 2-5 мин)..."
    local build_rc=0
    docker compose --project-directory "$CADDY_DIR" build || build_rc=$?

    if [ -n "$temp_swap" ]; then
        swapoff "$temp_swap" 2>/dev/null || true
        rm -f "$temp_swap" 2>/dev/null || true
    fi
    return "$build_rc"
}

# ── Развертывание Caddy Selfsteal в /opt/selfsteel ────────────────
install_caddy_selfsteal() {
    print_header "РАЗВЕРТЫВАНИЕ CADDY SELFSTEAL (/opt/selfsteel)"

    if check_existing_caddy && [ "${NON_INTERACTIVE:-false}" != true ]; then
        log_warning "Caddy L4 Selfsteal уже установлен в $CADDY_DIR"
        echo -e "    ${ORANGE}1)${NC} Пропустить   ${ORANGE}2)${NC} Перезаписать (с бэкапом)   ${ORANGE}0)${NC} Назад"
        local cc=""
        prompt_choice "Выбор [1-2, 0=Назад, Enter=1]: " 2 cc "1" || return $?
        if [ "$cc" = "1" ]; then
            STATUS_CADDY="уже установлен"
            DETAIL_CADDY_DOMAIN=$(get_saved_caddy_domain)
            DETAIL_XHTTP_DOMAIN=$(get_saved_xhttp_domain)
            DETAIL_CADDY_PORT=$(get_saved_caddy_port)
            return 0
        fi
        backup_existing_config "$CADDY_DIR"
        docker compose --project-directory "$CADDY_DIR" down 2>/dev/null || true
    fi

    local domain="${SELF_STEAL_DOMAIN:-${CFG_DOMAIN:-}}"
    if [ "${NON_INTERACTIVE:-false}" != true ] && [ -z "$domain" ]; then
        while [ -z "$domain" ]; do
            prompt_input "1-й поддомен для VLESS Reality Vision (SELF_STEAL_DOMAIN)" domain || return $?
            domain=$(echo "$domain" | tr -d '[:space:]' | sed 's|^https\?://||;s|/.*$||')
            if ! [[ "$domain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?\.[a-zA-Z]{2,}$ ]]; then
                log_warning "Некорректный формат домена!"
                domain=""
            fi
        done
    fi
    SELF_STEAL_DOMAIN="$domain"
    DETAIL_CADDY_DOMAIN="$domain"

    local def_xhttp_dom
    def_xhttp_dom=$(suggest_xhttp_domain "$SELF_STEAL_DOMAIN")
    local xdomain="${XHTTP_STEAL_DOMAIN:-}"
    if [ -z "$xdomain" ]; then
        if [ "${NON_INTERACTIVE:-false}" = true ]; then
            xdomain="$def_xhttp_dom"
        else
            while [ -z "$xdomain" ]; do
                prompt_input "2-й поддомен для VLESS XHTTP Reality (XHTTP_STEAL_DOMAIN) [${def_xhttp_dom}]" xdomain "$def_xhttp_dom" || return $?
                xdomain=$(echo "$xdomain" | tr -d '[:space:]' | sed 's|^https\?://||;s|/.*$||')
                if ! [[ "$xdomain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?\.[a-zA-Z]{2,}$ ]]; then
                    log_warning "Некорректный формат домена!"
                    xdomain=""
                elif [ "$xdomain" = "$SELF_STEAL_DOMAIN" ]; then
                    log_warning "Поддомен для XHTTP должен отличаться от Vision (${SELF_STEAL_DOMAIN}) для L4 SNI-маршрутизации!"
                    xdomain=""
                fi
            done
        fi
    fi
    XHTTP_STEAL_DOMAIN="$xdomain"
    DETAIL_XHTTP_DOMAIN="$xdomain"

    local port="${SELF_STEAL_PORT:-${CFG_CADDY_PORT:-$DEFAULT_PORT}}"
    if [ "${NON_INTERACTIVE:-false}" != true ] && [ -z "${SELF_STEAL_PORT:-}" ]; then
        while true; do
            prompt_input "Внутренний порт fallback SELF_STEAL_PORT [${DEFAULT_PORT}]" port "$DEFAULT_PORT" || return $?
            if [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] && [ "$port" -ne 443 ]; then
                break
            fi
            log_warning "Укажите порт от 1024 до 65535 (кроме 443)."
        done
    fi
    SELF_STEAL_PORT="$port"
    DETAIL_CADDY_PORT="$port"

    # Выбор типа сертификата: 1 = HTTP-01 (стандарт), 2 = DNS-01 (Cloudflare API Token)
    local def_cert_choice="${CFG_CERT_TYPE:-1}"
    local cert_choice="$def_cert_choice"
    local cf_token="${CFG_CLOUDFLARE_TOKEN:-}"
    if [ "${NON_INTERACTIVE:-false}" != true ]; then
        echo -e "  ${WHITE}Способ выпуска SSL-сертификатов ACME:${NC}"
        echo -e "    ${ORANGE}1)${NC} Обычный HTTP-01 challenge (требует открытый порт :80)"
        echo -e "    ${ORANGE}2)${NC} Cloudflare DNS-01 challenge ${GREEN}(закрывает порт 80, рекомендуемый способ)${NC}"
        echo -e "    ${ORANGE}0)${NC} ${GRAPHITE}Назад${NC}"
        prompt_choice "Выберите способ [1-2, 0=Назад, Enter=${def_cert_choice}]: " 2 cert_choice "$def_cert_choice" || return $?
    fi
    if [ "$cert_choice" = "2" ]; then
        if [ -z "$cf_token" ] && [ "${NON_INTERACTIVE:-false}" != true ]; then
            while [ -z "$cf_token" ]; do
                prompt_input "Введите Cloudflare API Token (Zone:Read, DNS:Edit)" cf_token "" "1" || return $?
                cf_token=$(echo "$cf_token" | tr -d '\r\n ' | sed 's/[^a-zA-Z0-9_-]//g')
            done
        fi
        if [ -n "$cf_token" ]; then
            validate_cloudflare_token "$cf_token" || log_warning "Продолжаем с указанным Cloudflare API Token"
            CFG_CERT_TYPE="2"
            CFG_CLOUDFLARE_TOKEN="$cf_token"
        else
            log_warning "Cloudflare API Token не задан — переключаемся на стандартный HTTP-01"
            cert_choice="1"
        fi
    fi

    # Проверка DNS перед стартом Caddy (в интерактивном режиме)
    if [ "${NON_INTERACTIVE:-false}" != true ]; then
        validate_domain_dns "$SELF_STEAL_DOMAIN" "$NODE_IP" || true
        validate_domain_dns "$XHTTP_STEAL_DOMAIN" "$NODE_IP" || true
    fi

    # 1. Создание /opt/html/index.html и директории /opt/selfsteel
    mkdir -p "$CADDY_DIR" "$CADDY_HTML_DIR" "$CADDY_DIR/logs"
    touch "$CADDY_DIR/logs/access.log"
    chmod 644 "$CADDY_DIR/logs/access.log"

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        if [ ! -f "$CADDY_HTML_DIR/index.html" ]; then
            download_template "filecloud" "FileCloud"
        fi
    else
        select_and_download_template || create_default_fallback_html
    fi

    # 2. Генерация /opt/selfsteel/.env
    umask 077
    cat > "$CADDY_DIR/.env" << EOF
SELF_STEAL_DOMAIN=${SELF_STEAL_DOMAIN}
XHTTP_STEAL_DOMAIN=${XHTTP_STEAL_DOMAIN}
SELF_STEAL_PORT=${SELF_STEAL_PORT}
VISION_INBOUND_PORT=${VISION_INBOUND_PORT}
XHTTP_INBOUND_PORT=${XHTTP_INBOUND_PORT}
CERT_TYPE=${cert_choice}
${cf_token:+CLOUDFLARE_API_TOKEN=${cf_token}}
EOF
    chmod 600 "$CADDY_DIR/.env"
    umask 022

    # 3. Заготовка Dockerfile (при наличии caddy.bin или xcaddy fallback в build_caddy_l4_image)
    if [ "$cert_choice" = "2" ]; then
        cat > "$CADDY_DIR/Dockerfile" << 'EOF'
FROM caddy:2-builder AS builder
ENV GOMAXPROCS=1 CGO_ENABLED=0 GOFLAGS="-p=1" GOMEMLIMIT=700MiB
RUN xcaddy build --with github.com/mholt/caddy-l4 --with github.com/caddy-dns/cloudflare

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
EOF
    else
        cat > "$CADDY_DIR/Dockerfile" << 'EOF'
FROM caddy:2-builder AS builder
ENV GOMAXPROCS=1 CGO_ENABLED=0 GOFLAGS="-p=1" GOMEMLIMIT=700MiB
RUN xcaddy build --with github.com/mholt/caddy-l4

FROM caddy:2-alpine
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
EOF
    fi

    local tls_block_cfg=""
    if [ "$cert_choice" = "2" ]; then
        tls_block_cfg="dns cloudflare {env.CLOUDFLARE_API_TOKEN}"
    else
        # Не фиксируем ca — Caddy сам откатится на ZeroSSL при лимитах/сбое Let's Encrypt
        tls_block_cfg="issuer acme {
            disable_tlsalpn_challenge
        }"
    fi

    # 4. Генерация /opt/selfsteel/Caddyfile (L4 SNI-роутинг на :443 с PROXY protocol v1 + Selfsteal HTTPS на 127.0.0.1:9443)
    # ВАЖНО: servers 127.0.0.1:{$SELF_STEAL_PORT} строго скоупирован на loopback-порт заглушки, чтобы :80 (HTTP-01) не требовал PROXY-заголовок.
    # При Cloudflare DNS-01 (cert_choice=2) блоки :80 не создаются вообще — порт 80 остаётся закрытым.
    local http_blocks_cfg=""
    if [ "$cert_choice" != "2" ]; then
        http_blocks_cfg='
http://{$SELF_STEAL_DOMAIN}, http://{$XHTTP_STEAL_DOMAIN} {
    redir https://{host}{uri} permanent
}

:80 {
    @not_acme not path /.well-known/acme-challenge/*
    header -Server
    respond @not_acme 204
}'
    fi

    cat > "$CADDY_DIR/Caddyfile" << EOF
{
    https_port {\$SELF_STEAL_PORT}
    servers 127.0.0.1:{\$SELF_STEAL_PORT} {
        listener_wrappers {
            proxy_protocol {
                allow 127.0.0.1/32
                timeout 5s
            }
            tls
        }
        protocols h1 h2
    }
    auto_https disable_redirects
    admin off

    layer4 {
        0.0.0.0:443 {
            @vision tls sni {\$SELF_STEAL_DOMAIN}
            route @vision {
                proxy {
                    proxy_protocol v1
                    upstream 127.0.0.1:{\$VISION_INBOUND_PORT}
                }
            }

            @xhttp tls sni {\$XHTTP_STEAL_DOMAIN}
            route @xhttp {
                proxy 127.0.0.1:{\$XHTTP_INBOUND_PORT}
            }

            route {
                proxy {
                    proxy_protocol v1
                    upstream 127.0.0.1:{\$SELF_STEAL_PORT}
                }
            }
        }
    }
}
${http_blocks_cfg}

https://{\$SELF_STEAL_DOMAIN}, https://{\$XHTTP_STEAL_DOMAIN} {
    bind 127.0.0.1
    tls {
        ${tls_block_cfg}
    }
    root * /var/www/html
    encode zstd gzip
    header {
        -Server
        Strict-Transport-Security "max-age=31536000; includeSubDomains"
        X-Content-Type-Options "nosniff"
        X-Frame-Options "SAMEORIGIN"
        Referrer-Policy "strict-origin-when-cross-origin"
    }
    try_files {path} /index.html
    file_server
    log {
        output file /var/log/caddy/access.log {
            roll_size 10MB
            roll_keep 5
        }
        format json
    }
}

:{\$SELF_STEAL_PORT} {
    bind 127.0.0.1
    tls internal
    header -Server
    respond 204
}
EOF

    # 5. Генерация /opt/selfsteel/docker-compose.yml (образ caddy-l4:local)
    cat > "$CADDY_DIR/docker-compose.yml" << 'EOF'
services:
  caddy:
    build:
      context: .
      dockerfile: Dockerfile
    image: caddy-l4:local
    container_name: caddy-remnawave
    restart: unless-stopped
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile
      - /opt/html:/var/www/html
      - ./logs:/var/log/caddy
      - caddy_data_selfsteal:/data
      - caddy_config_selfsteal:/config
    env_file:
      - .env
    network_mode: "host"

volumes:
  caddy_data_selfsteal:
    name: selfsteel_caddy_data_selfsteal
  caddy_config_selfsteal:
    name: selfsteel_caddy_config_selfsteal
EOF

    # 6. Pre-flight портов 80/443, сборка образа, валидация Caddyfile и запуск
    docker rm -f caddy-selfsteal "$CADDY_CONTAINER_NAME" 2>/dev/null || true
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        if [ "$cert_choice" = "2" ]; then
            ufw delete allow 80/tcp >/dev/null 2>&1 || true
            ufw delete allow 80 >/dev/null 2>&1 || true
            log_info "Cloudflare DNS-01 активен: порт 80/tcp закрыт в UFW"
        else
            ufw allow 80/tcp comment 'Caddy ACME HTTP-01' >/dev/null 2>&1 || true
        fi
        ufw allow 443/tcp comment 'Xray Reality TCP' >/dev/null 2>&1 || true
        ufw allow 443/udp comment 'Xray Reality QUIC' >/dev/null 2>&1 || true
    fi
    local port_conflict
    if [ "$cert_choice" = "2" ]; then
        port_conflict=$(ss -tlnp 2>/dev/null | grep -E ':443\s' || true)
    else
        port_conflict=$(ss -tlnp 2>/dev/null | grep -E ':(80|443)\s' || true)
    fi
    if [ -n "$port_conflict" ]; then
        log_warning "Обнаружены процессы на портах 80/443 перед запуском Caddy:"
        echo "$port_conflict" | sed 's/^/    /'
    fi

    if ! build_caddy_l4_image "$cert_choice" "false"; then
        log_error "Не удалось собрать образ caddy-l4:local"
        STATUS_CADDY="ошибка"
        return 1
    fi

    local validate_out=""
    if ! validate_out=$(docker compose --project-directory "$CADDY_DIR" run --rm --no-deps --entrypoint caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile 2>&1); then
        log_error "Ошибка синтаксиса Caddyfile:"
        echo "$validate_out" | tail -n 15 | sed 's/^/    /'
        STATUS_CADDY="ошибка"
        return 1
    fi

    docker compose --project-directory "$CADDY_DIR" up -d --remove-orphans

    if check_container_health "$CADDY_CONTAINER_NAME" 30; then
        log_success "Контейнер ${CADDY_CONTAINER_NAME} запущен (L4 :443 -> Vision :${VISION_INBOUND_PORT} / XHTTP :${XHTTP_INBOUND_PORT} | Selfsteal 127.0.0.1:${SELF_STEAL_PORT})"
        wait_for_caddy_certificate "$SELF_STEAL_DOMAIN" 90
        wait_for_caddy_certificate "$XHTTP_STEAL_DOMAIN" 90
        STATUS_CADDY="установлен"
    else
        log_error "Контейнер ${CADDY_CONTAINER_NAME} не запустился. Последние логи:"
        docker logs --tail 25 "$CADDY_CONTAINER_NAME" 2>&1 | sed 's/^/    /' || true
        STATUS_CADDY="ошибка"
        return 1
    fi
}

# ── Развертывание контейнера Remnanode с пробросом тома сертификатов ─
deploy_remnanode_container() {
    local node_port="$1"
    local secret_key="$2"
    local panel_ip="${3:-}"

    mkdir -p "$REMNANODE_DIR" "$REMNANODE_DATA_DIR" /var/log/remnanode
    DETAIL_REMNANODE_PORT="$node_port"
    if [ -n "$panel_ip" ]; then
        DETAIL_PANEL_IP="$panel_ip"
    fi

    # Сохраняем .env для диагностики и UFW ACL
    umask 077
    cat > "$REMNANODE_DIR/.env" << EOF
NODE_PORT=${node_port}
PANEL_IP=${panel_ip}
SECRET_KEY=${secret_key}
EOF
    chmod 600 "$REMNANODE_DIR/.env"
    umask 022

    # Убеждаемся, что внешний том сертификатов существует
    if ! docker volume inspect "$CADDY_DATA_VOL" >/dev/null 2>&1; then
        docker volume create "$CADDY_DATA_VOL" >/dev/null 2>&1 || true
    fi

    # Генерация /opt/remnanode/docker-compose.yml по спецификации
    cat > "$REMNANODE_DIR/docker-compose.yml" << EOF
services:
  remnanode:
    container_name: remnanode
    hostname: remnanode
    image: remnawave/node:latest
    network_mode: host
    restart: always
    cap_add:
      - NET_ADMIN
    ulimits:
      nofile:
        soft: 1048576
        hard: 1048576
    environment:
      - NODE_PORT=${node_port}
      - SECRET_KEY=${secret_key}
    volumes:
      - ${CADDY_DATA_VOL}:/certs:ro
      - /var/log/remnanode:/var/log/remnanode
      - /dev/shm:/dev/shm

volumes:
  ${CADDY_DATA_VOL}:
    external: true
EOF

    setup_logrotate
    docker rm -f remnanode 2>/dev/null || true
    docker compose --project-directory "$REMNANODE_DIR" pull --quiet 2>/dev/null || true
    docker compose --project-directory "$REMNANODE_DIR" up -d --remove-orphans

    if check_container_health "remnanode" 30; then
        log_success "Контейнер remnanode успешно запущен (порт: ${node_port}, том сертификатов: /certs:ro)"
        local xdom_chk="${XHTTP_STEAL_DOMAIN:-$(get_saved_xhttp_domain)}"
        if [ -n "$xdom_chk" ]; then
            local cert_pair crt_in_node
            cert_pair=$(get_caddy_cert_paths "$xdom_chk")
            crt_in_node="${cert_pair%%|*}"
            if docker exec remnanode test -r "$crt_in_node" 2>/dev/null; then
                log_success "TLS-сертификат XHTTP доступен внутри remnanode: ${crt_in_node}"
            else
                log_warning "Сертификат ${crt_in_node} ещё не виден в remnanode (убедитесь, что Caddy выпустил SSL для ${xdom_chk})"
            fi
        fi
        STATUS_REMNANODE="установлен"
        return 0
    else
        log_error "Контейнер remnanode не вышел в статус Up"
        STATUS_REMNANODE="ошибка"
        return 1
    fi
}

# ── Ручная установка Remnanode (если API-токен не используется) ───
install_remnanode_manual() {
    print_header "РУЧНАЯ УСТАНОВКА REMNANODE (/opt/remnanode)"

    if check_existing_remnanode && [ "${NON_INTERACTIVE:-false}" != true ]; then
        log_warning "RemnawaveNode уже установлен в $REMNANODE_DIR"
        echo -e "    ${ORANGE}1)${NC} Пропустить   ${ORANGE}2)${NC} Перезаписать (с бэкапом)   ${ORANGE}0)${NC} Назад"
        local rc=""
        prompt_choice "Выбор [1-2, 0=Назад, Enter=1]: " 2 rc "1" || return $?
        if [ "$rc" = "1" ]; then
            STATUS_REMNANODE="уже установлен"
            DETAIL_REMNANODE_PORT=$(get_saved_node_port)
            DETAIL_PANEL_IP=$(get_saved_panel_ip)
            return 0
        fi
        backup_existing_config "$REMNANODE_DIR"
        docker compose --project-directory "$REMNANODE_DIR" down 2>/dev/null || true
    fi

    local SECRET_KEY_VALUE=""
    if [ "${NON_INTERACTIVE:-false}" = true ] && [ -n "$CFG_SECRET_KEY" ]; then
        SECRET_KEY_VALUE="$CFG_SECRET_KEY"
    else
        echo -e "  ${ORANGE}[KEY] Вставьте SECRET_KEY из панели Remnawave (Enter на пустой строке = готово, 0/q = отмена):${NC}"
        while IFS= read -r line; do
            if is_cancel_token "$line" "0" && [ -z "$SECRET_KEY_VALUE" ]; then
                log_info "Отменено — возврат в предыдущее меню."
                return "$RC_CANCEL"
            fi
            if [ -z "$line" ]; then break; fi
            SECRET_KEY_VALUE="${SECRET_KEY_VALUE}${line}"
        done
    fi
    if [ -z "$SECRET_KEY_VALUE" ]; then
        log_error "SECRET_KEY не может быть пустым!"
        STATUS_REMNANODE="ошибка"
        return 1
    fi

    local NODE_PORT="${CFG_NODE_PORT:-3000}"
    if [ "${NON_INTERACTIVE:-false}" != true ]; then
        while true; do
            prompt_input "Порт управления NODE_PORT [3000]" NODE_PORT "3000" || return $?
            if [[ "$NODE_PORT" =~ ^[0-9]+$ ]] && [ "$NODE_PORT" -ge 1 ] && [ "$NODE_PORT" -le 65535 ]; then
                break
            fi
            log_warning "Порт должен быть числом от 1 до 65535."
        done
    fi

    local PANEL_IP_VALUE="${CFG_PANEL_IP:-}"
    if [ "${NON_INTERACTIVE:-false}" != true ] || [ -z "$PANEL_IP_VALUE" ]; then
        local current_pip; current_pip=$(get_saved_panel_ip)
        while [ -z "$PANEL_IP_VALUE" ]; do
            prompt_input "Белый IP-адрес панели Remnawave (для ACL порта ${NODE_PORT})${current_pip:+ [Enter=$current_pip]}" PANEL_IP_VALUE "$current_pip" || return $?
            PANEL_IP_VALUE=$(echo "$PANEL_IP_VALUE" | tr -d '[:space:]')
            if ! validate_ip_or_cidr "$PANEL_IP_VALUE"; then
                log_warning "Введите корректный IPv4-адрес панели!"
                PANEL_IP_VALUE=""
            fi
        done
    fi

    deploy_remnanode_container "$NODE_PORT" "$SECRET_KEY_VALUE" "$PANEL_IP_VALUE"
}

# ═══════════════════════════════════════════════════════════════════
#  CLOUDFLARE WARP WIREGUARD (АВТО-РЕГИСТРАЦИЯ ДЛЯ GEMINI / OPENAI)
# ═══════════════════════════════════════════════════════════════════
generate_wireguard_keypair() {
    if ! command -v wg >/dev/null 2>&1; then
        install_package wireguard-tools >/dev/null 2>&1 || true
    fi

    if command -v wg >/dev/null 2>&1; then
        local priv pub
        priv=$(wg genkey 2>/dev/null || true)
        if [ -n "$priv" ]; then
            pub=$(printf '%s\n' "$priv" | wg pubkey 2>/dev/null || true)
            if [ -n "$pub" ]; then
                echo "${priv}:${pub}"
                return 0
            fi
        fi
    fi

    local tmp_pem priv pub
    tmp_pem=$(create_temp_file)
    if command -v openssl >/dev/null 2>&1 && openssl genpkey -algorithm X25519 -out "$tmp_pem" 2>/dev/null; then
        priv=$(openssl pkey -in "$tmp_pem" -outform DER 2>/dev/null | tail -c 32 | base64 | tr -d '\r\n ')
        pub=$(openssl pkey -in "$tmp_pem" -pubout -outform DER 2>/dev/null | tail -c 32 | base64 | tr -d '\r\n ')
        if [ -n "$priv" ] && [ -n "$pub" ]; then
            echo "${priv}:${pub}"
            return 0
        fi
    fi
    return 1
}

load_warp_credentials() {
    if [ -f "$WARP_STATE_FILE" ]; then
        local k="" v6="" res="" ep="" pub=""
        k=$(grep -E '^WARP_PRIVATE_KEY=' "$WARP_STATE_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        v6=$(grep -E '^WARP_IPV6=' "$WARP_STATE_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        res=$(grep -E '^WARP_RESERVED=' "$WARP_STATE_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        ep=$(grep -E '^WARP_ENDPOINT=' "$WARP_STATE_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        pub=$(grep -E '^WARP_PUBLIC_KEY=' "$WARP_STATE_FILE" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        if [ -n "$k" ]; then
            WARP_PRIVATE_KEY="${WARP_PRIVATE_KEY:-$k}"
            WARP_IPV6="${WARP_IPV6:-$v6}"
            WARP_RESERVED="${WARP_RESERVED:-$res}"
            WARP_ENDPOINT="${WARP_ENDPOINT:-$ep}"
            WARP_PUBLIC_KEY="${WARP_PUBLIC_KEY:-$pub}"
            DETAIL_WARP_IPV6="$WARP_IPV6"
            STATUS_WARP="настроен"
            return 0
        fi
    fi
    return 1
}

ensure_warp_credentials() {
    local force="${1:-}"
    if [ "$force" != "--force" ]; then
        load_warp_credentials >/dev/null 2>&1 || true
        if [ -n "${WARP_PRIVATE_KEY:-}" ]; then
            DETAIL_WARP_IPV6="${WARP_IPV6:-}"
            STATUS_WARP="настроен"
            return 0
        fi
    fi

    log_info "Авто-регистрация бесплатного аккаунта Cloudflare WARP (WireGuard)..."
    local wg_pair wg_priv wg_pub
    if ! wg_pair=$(generate_wireguard_keypair); then
        log_warning "Не удалось сгенерировать WireGuard X25519 ключ (проверьте wg/openssl)."
        STATUS_WARP="ошибка (пропущен)"
        return 1
    fi
    wg_priv="${wg_pair%%:*}"
    wg_pub="${wg_pair##*:}"

    local tos payload resp_file http_code="" ep_url
    tos=$(date -u +"%Y-%m-%dT%H:%M:%S.000Z")
    payload=$(jq -n --arg pub "$wg_pub" --arg tos "$tos" '{
        key: $pub,
        install_id: "",
        fcm_token: "",
        tos: $tos,
        type: "Android",
        locale: "en_US"
    }')
    resp_file=$(create_temp_file)

    for ep_url in "https://api.cloudflareclient.com/v0a2483/reg" "https://api.cloudflareclient.com/v0a2158/reg"; do
        http_code=$(curl -sS -w "%{http_code}" -o "$resp_file" \
            -X POST "$ep_url" \
            -H "User-Agent: okhttp/3.12.1" \
            -H "CF-Client-Version: a-6.30-3596" \
            -H "Content-Type: application/json; charset=UTF-8" \
            --connect-timeout 10 --max-time 20 \
            -d "$payload" 2>/dev/null || echo "000")
        if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
            break
        fi
    done

    if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        log_warning "Cloudflare WARP API вернул HTTP ${http_code} — WARP outbound будет пропущен."
        STATUS_WARP="ошибка (HTTP ${http_code})"
        return 1
    fi

    local cf_v6 cf_pub cf_ep cf_cid cf_res=""
    cf_v6=$(jq -r '.config.interface.addresses.v6 // empty' "$resp_file" 2>/dev/null | sed 's|/.*||' || true)
    cf_pub=$(jq -r '.config.peers[0].public_key // empty' "$resp_file" 2>/dev/null || true)
    cf_ep=$(jq -r '.config.peers[0].endpoint.host // empty' "$resp_file" 2>/dev/null || true)
    cf_cid=$(jq -r '.config.client_id // empty' "$resp_file" 2>/dev/null || true)

    if [ -n "$cf_cid" ]; then
        cf_res=$(printf '%s' "$cf_cid" | (base64 -d 2>/dev/null || base64 -D 2>/dev/null) | od -An -tu1 2>/dev/null | awk '
            { for (i = 1; i <= NF; i++) out = out (out != "" ? "," : "") $i }
            END { if (out != "") print out }
        ' || true)
    fi

    WARP_PRIVATE_KEY="$wg_priv"
    WARP_IPV6="${cf_v6:-}"
    WARP_RESERVED="${cf_res:-}"
    WARP_ENDPOINT="${cf_ep:-engage.cloudflareclient.com:2408}"
    WARP_PUBLIC_KEY="${cf_pub:-bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=}"
    DETAIL_WARP_IPV6="$WARP_IPV6"
    STATUS_WARP="настроен"

    umask 077
    cat > "$WARP_STATE_FILE" << EOF
WARP_PRIVATE_KEY="${WARP_PRIVATE_KEY}"
WARP_IPV6="${WARP_IPV6}"
WARP_RESERVED="${WARP_RESERVED}"
WARP_ENDPOINT="${WARP_ENDPOINT}"
WARP_PUBLIC_KEY="${WARP_PUBLIC_KEY}"
EOF
    chmod 600 "$WARP_STATE_FILE"
    umask 022

    log_success "WARP WireGuard зарегистрирован (IPv6: ${WARP_IPV6:-n/a}, Endpoint: ${WARP_ENDPOINT}${WARP_RESERVED:+, Reserved: [${WARP_RESERVED}]})"
    return 0
}

# ── Развертывание локального Cloudflare WARP SOCKS5 (caomingjun/warp -> 127.0.0.1:40000) ─
deploy_warp_proxy() {
    local force_recreate="${1:-}"
    local w_port="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"

    # Быстрая проверка: если контейнер уже работает и реально выдаёт warp=on — не пересоздаём
    if [ "$force_recreate" != "--force" ] && is_container_running "$WARP_CONTAINER_NAME"; then
        local live_trace=""
        live_trace=$(curl -fsSL --socks5-hostname "127.0.0.1:${w_port}" --connect-timeout 5 --max-time 10 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
        if echo "$live_trace" | grep -qE '^warp=(on|plus)'; then
            WARP_EXIT_IP=$(echo "$live_trace" | awk -F= '/^ip=/{print $2; exit}')
            WARP_COLO=$(echo "$live_trace" | awk -F= '/^colo=/{print $2; exit}')
            DETAIL_WARP_IPV6="$WARP_EXIT_IP"
            STATUS_WARP="активен (SOCKS5 127.0.0.1:${w_port})"
            log_success "Cloudflare WARP SOCKS5 уже активен на 127.0.0.1:${w_port} (warp=on, IP: ${WARP_EXIT_IP:-?}, colo: ${WARP_COLO:-?})"
            return 0
        fi
    fi

    if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
        log_warning "Docker не запущен — установка контейнера ${WARP_CONTAINER_NAME} невозможна."
        STATUS_WARP="ошибка (нет Docker)"
        return 1
    fi

    mkdir -p "$WARP_DIR/data"
    if [ "$force_recreate" = "--force" ]; then
        docker compose --project-directory "$WARP_DIR" down 2>/dev/null || true
        rm -rf "$WARP_DIR/data"/* 2>/dev/null || true
    fi

    local ipv6_sysctl=""
    if [ -d /proc/sys/net/ipv6 ]; then
        ipv6_sysctl="      - net.ipv6.conf.all.disable_ipv6=0"
    fi

    local license_env=""
    if [ -n "${WARP_LICENSE_KEY:-}" ]; then
        license_env="      - WARP_LICENSE_KEY=${WARP_LICENSE_KEY}"
    fi

    cat > "$WARP_DIR/docker-compose.yml" << EOF
services:
  warp:
    image: caomingjun/warp:latest
    container_name: ${WARP_CONTAINER_NAME}
    restart: unless-stopped
    device_cgroup_rules:
      - 'c 10:200 rwm'
    ports:
      - "127.0.0.1:${w_port}:1080"
    environment:
      - WARP_SLEEP=2
${license_env}
    cap_add:
      - NET_ADMIN
      - MKNOD
      - AUDIT_WRITE
    sysctls:
      - net.ipv4.conf.all.src_valid_mark=1
${ipv6_sysctl}
    volumes:
      - ./data:/var/lib/cloudflare-warp
EOF

    log_info "Запуск Cloudflare WARP SOCKS5 контейнера (caomingjun/warp -> 127.0.0.1:${w_port})..."
    docker rm -f "$WARP_CONTAINER_NAME" 2>/dev/null || true
    docker compose --project-directory "$WARP_DIR" pull --quiet 2>/dev/null || true
    if ! docker compose --project-directory "$WARP_DIR" up -d --remove-orphans; then
        log_error "Не удалось запустить контейнер ${WARP_CONTAINER_NAME}!"
        STATUS_WARP="ошибка запуска"
        return 1
    fi

    # Живая проверка туннеля через https://www.cloudflare.com/cdn-cgi/trace (до 45с)
    log_info "Ожидание подключения Cloudflare WARP (проверка warp=on через 127.0.0.1:${w_port})..."
    local waited=0 trace_out=""
    while [ $waited -lt 45 ]; do
        trace_out=$(curl -fsSL --socks5-hostname "127.0.0.1:${w_port}" --connect-timeout 4 --max-time 8 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
        if echo "$trace_out" | grep -qE '^warp=(on|plus)'; then
            WARP_EXIT_IP=$(echo "$trace_out" | awk -F= '/^ip=/{print $2; exit}')
            WARP_COLO=$(echo "$trace_out" | awk -F= '/^colo=/{print $2; exit}')
            DETAIL_WARP_IPV6="$WARP_EXIT_IP"
            STATUS_WARP="активен (SOCKS5 127.0.0.1:${w_port})"

            umask 077
            cat > "$WARP_STATE_FILE" << EOF
WARP_MODE="socks5"
WARP_SOCKS_PORT="${w_port}"
WARP_EXIT_IP="${WARP_EXIT_IP}"
WARP_COLO="${WARP_COLO}"
EOF
            chmod 600 "$WARP_STATE_FILE"
            umask 022

            log_success "Cloudflare WARP SOCKS5 работает: 127.0.0.1:${w_port} (warp=on | IP: ${WARP_EXIT_IP:-?} | DC: ${WARP_COLO:-?})"
            return 0
        fi
        sleep 3
        waited=$((waited + 3))
    done

    log_warning "Таймаут ожидания warp=on на 127.0.0.1:${w_port}. Последние логи ${WARP_CONTAINER_NAME}:"
    docker logs --tail 20 "$WARP_CONTAINER_NAME" 2>&1 | sed 's/^/    /' || true
    STATUS_WARP="ошибка (нет warp=on)"
    return 1
}

configure_warp_routing() {
    _init_env
    print_header "CLOUDFLARE WARP SOCKS5 PROXY (GEMINI + OPENAI / CHATGPT)"

    if ! command -v docker >/dev/null 2>&1; then
        install_docker && check_docker_compose || return 1
    fi

    local force_arg="" yn_rc=0
    if is_container_running "$WARP_CONTAINER_NAME" && [ "${NON_INTERACTIVE:-false}" != true ]; then
        log_info "Контейнер ${WARP_CONTAINER_NAME} уже запущен (127.0.0.1:${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT})."
        prompt_yn "Перерегистрировать и пересоздать контейнер Cloudflare WARP? (y/n)" "n" || yn_rc=$?
        [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
        if [ "$yn_rc" -eq 0 ]; then
            force_arg="--force"
        fi
    fi

    if deploy_warp_proxy "$force_arg"; then
        local w_port="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"
        box_top "ПАРАМЕТРЫ XRAY OUTBOUND 'WARP' (SOCKS5 -> CLOUDFLARE WARP)"
        box_kv "Контейнер" "${WARP_CONTAINER_NAME} (caomingjun/warp:latest)"
        box_kv "Локальный SOCKS5" "127.0.0.1:${w_port} (закрыт от внешнего мира)"
        box_kv "Статус Cloudflare" "warp=on | Exit IP: ${WARP_EXIT_IP:-?} | DC: ${WARP_COLO:-?}"
        box_kv "AI-домены -> WARP" "Gemini, Google AI Studio, NotebookLM, ChatGPT, OpenAI, Sora"
        box_bottom
        echo
        echo -e "  ${WHITE}Блок для outbounds в Config Profile панели Remnawave:${NC}"
        echo -e "  ${CYAN}{\"tag\": \"WARP\", \"protocol\": \"socks\", \"settings\": {\"servers\": [{\"address\": \"127.0.0.1\", \"port\": ${w_port}}]}}${NC}"
        echo
        if [ -f "$API_STATE_FILE" ] && [ -n "${REMNAWAVE_API_TOKEN:-}" ] && [ -n "${REMNAWAVE_API_URL:-}" ]; then
            log_info "Чтобы сразу обновить Config Profile на панели, запустите: node-mgr auto-deploy"
        fi
    fi
}

# ═══════════════════════════════════════════════════════════════════
#  АВТОМАТИЗАЦИЯ ЧЕРЕЗ REMNAWAVE API (cURL + jq)
# ═══════════════════════════════════════════════════════════════════
remnawave_api_request() {
    local method="$1"
    local endpoint="$2"
    local payload="${3:-}"
    local base_url="${REMNAWAVE_API_URL%/}"
    local url="${base_url}${endpoint}"

    local resp_file http_code
    resp_file=$(create_temp_file)

    if [ -n "$payload" ]; then
        http_code=$(curl -sS -w "%{http_code}" -o "$resp_file" \
            -X "$method" "$url" \
            -H "Authorization: Bearer ${REMNAWAVE_API_TOKEN}" \
            -H "Content-Type: application/json" \
            -H "Accept: application/json" \
            --connect-timeout 10 --max-time 25 \
            -d "$payload" 2>/dev/null || echo "000")
    else
        http_code=$(curl -sS -w "%{http_code}" -o "$resp_file" \
            -X "$method" "$url" \
            -H "Authorization: Bearer ${REMNAWAVE_API_TOKEN}" \
            -H "Accept: application/json" \
            --connect-timeout 10 --max-time 25 2>/dev/null || echo "000")
    fi

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        cat "$resp_file"
        return 0
    else
        log_error "API ${method} ${endpoint} вернул HTTP ${http_code}:"
        cat "$resp_file" >&2 || true
        echo >&2
        return 1
    fi
}

relay_autofill_from_panel() {
    [ -n "${REMNAWAVE_API_URL:-}" ] && [ -n "${REMNAWAVE_API_TOKEN:-}" ] || return 1
    command -v jq >/dev/null 2>&1 || return 1

    log_info "Запрос списка выходных нод из панели для автозаполнения каскада..."
    local nodes_json profiles_json users_json
    nodes_json=$(remnawave_api_request GET "/api/nodes" 2>/dev/null) || return 1
    profiles_json=$(remnawave_api_request GET "/api/config-profiles" 2>/dev/null) || return 1
    users_json=$(remnawave_api_request GET "/api/users?size=100" 2>/dev/null || echo '{"response":{"users":[]}}')

    local candidates=()
    local line
    while IFS= read -r line; do
        [ -n "$line" ] && candidates+=("$line")
    done < <(jq -r --argjson p "$profiles_json" '
        ($p.response.configProfiles // []) as $profs |
        (.response // [])[] |
        . as $n |
        ($profs[] | select(.uuid == ($n.configProfile.activeConfigProfileUuid // ""))) as $pr |
        ($pr.config.inbounds // [] | map(select(.protocol == "vless" and (.streamSettings.security // "") == "reality")) | .[0]) as $ib |
        select($ib != null) |
        [
            $n.name,
            $n.address,
            ($ib.streamSettings.realitySettings.serverNames[0] // $n.address),
            ($ib.streamSettings.realitySettings.privateKey // ""),
            ($ib.streamSettings.realitySettings.shortIds[0] // "")
        ] | join("|")
    ' <<<"$nodes_json" 2>/dev/null)

    [ "${#candidates[@]}" -gt 0 ] || return 1

    echo -e "\n  ${WHITE}Найдены Reality-ноды в панели (выберите выходную ноду для каскада):${NC}"
    local i=1 entry n_name n_addr n_sni n_priv n_sid
    for entry in "${candidates[@]}"; do
        IFS='|' read -r n_name n_addr n_sni n_priv n_sid <<<"$entry"
        printf "    ${ORANGE}%2d)${NC} %-20s ${DIM}(%s | SNI: %s)${NC}\n" "$i" "$n_name" "$n_addr" "$n_sni"
        i=$((i + 1))
    done
    printf "     ${ORANGE}0)${NC} ${GRAPHITE}Ввести параметры выходной ноды вручную${NC}\n"

    local sel=""
    prompt_choice "Выберите выходную ноду [1-${#candidates[@]}, 0=вручную]: " "${#candidates[@]}" sel || return 1
    entry="${candidates[$((sel - 1))]}"
    IFS='|' read -r n_name n_addr n_sni n_priv n_sid <<<"$entry"

    local derived_pbk=""
    if [ -n "$n_priv" ]; then
        derived_pbk=$(x25519_pubkey "$n_priv" || true)
    fi
    local def_uuid=""
    def_uuid=$(jq -r '(.response.users // [])[] | select((.username // "") | test("^bridge"; "i")) | .vlessUuid // empty' <<<"$users_json" 2>/dev/null | head -n1 || true)

    RELAY_EXIT_ADDRESS="${RELAY_EXIT_ADDRESS:-$n_addr}"
    RELAY_EXIT_SNI="${RELAY_EXIT_SNI:-$n_sni}"
    RELAY_EXIT_PORT="${RELAY_EXIT_PORT:-443}"
    [ -n "$derived_pbk" ] && RELAY_EXIT_PBK="${RELAY_EXIT_PBK:-$derived_pbk}"
    [ -n "$n_sid" ] && RELAY_EXIT_SID="${RELAY_EXIT_SID:-$n_sid}"
    [ -n "$def_uuid" ] && RELAY_EXIT_UUID="${RELAY_EXIT_UUID:-$def_uuid}"

    log_success "Подставлены параметры '${n_name}': addr=${RELAY_EXIT_ADDRESS}, sni=${RELAY_EXIT_SNI}, pbk=${RELAY_EXIT_PBK:-?}, sid=${RELAY_EXIT_SID:-?}"
    return 0
}

collect_api_inputs() {
    print_header "ПАРАМЕТРЫ АВТОМАТИЗАЦИИ REMNAWAVE API"

    if [ -z "$REMNAWAVE_API_URL" ]; then
        while [ -z "$REMNAWAVE_API_URL" ]; do
            prompt_input "URL панели (REMNAWAVE_API_URL, напр. https://panel.example.com)" REMNAWAVE_API_URL || return $?
            REMNAWAVE_API_URL=$(echo "$REMNAWAVE_API_URL" | tr -d '[:space:]' | sed 's|/$||')
            if [[ ! "$REMNAWAVE_API_URL" =~ ^https?:// ]]; then
                log_warning "URL должен начинаться с https:// или http://"
                REMNAWAVE_API_URL=""
            fi
        done
    fi

    if [ -z "$REMNAWAVE_API_TOKEN" ]; then
        while [ -z "$REMNAWAVE_API_TOKEN" ]; do
            prompt_input "API Bearer токен (REMNAWAVE_API_TOKEN)" REMNAWAVE_API_TOKEN "" "1" || return $?
            REMNAWAVE_API_TOKEN=$(echo "$REMNAWAVE_API_TOKEN" | tr -d '\r\n ')
        done
    fi

    if [ -z "$NODE_NAME" ]; then
        local def_name
        def_name=$(hostname 2>/dev/null || echo "LissNode-01")
        prompt_input "Имя новой ноды (NODE_NAME) [${def_name}]" NODE_NAME "$def_name" || return $?
    fi

    if [ -z "$NODE_ADDRESS" ]; then
        prompt_input "Внешний IP или домен ноды (NODE_ADDRESS) [${NODE_IP}]" NODE_ADDRESS "$NODE_IP" || return $?
    fi

    if [ -z "$SELF_STEAL_DOMAIN" ]; then
        while [ -z "$SELF_STEAL_DOMAIN" ]; do
            prompt_input "1-й поддомен для VLESS Reality Vision (SELF_STEAL_DOMAIN)" SELF_STEAL_DOMAIN || return $?
            SELF_STEAL_DOMAIN=$(echo "$SELF_STEAL_DOMAIN" | tr -d '[:space:]' | sed 's|^https\?://||;s|/.*$||')
            if ! [[ "$SELF_STEAL_DOMAIN" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?\.[a-zA-Z]{2,}$ ]]; then
                log_warning "Некорректный формат домена!"
                SELF_STEAL_DOMAIN=""
            fi
        done
    fi

    local def_xhttp_dom
    def_xhttp_dom=$(suggest_xhttp_domain "$SELF_STEAL_DOMAIN")
    if [ -z "${XHTTP_STEAL_DOMAIN:-}" ]; then
        if [ "${NON_INTERACTIVE:-false}" = true ]; then
            XHTTP_STEAL_DOMAIN="$def_xhttp_dom"
        else
            while [ -z "${XHTTP_STEAL_DOMAIN:-}" ]; do
                prompt_input "2-й поддомен для VLESS XHTTP Reality (XHTTP_STEAL_DOMAIN) [${def_xhttp_dom}]" XHTTP_STEAL_DOMAIN "$def_xhttp_dom" || return $?
                XHTTP_STEAL_DOMAIN=$(echo "$XHTTP_STEAL_DOMAIN" | tr -d '[:space:]' | sed 's|^https\?://||;s|/.*$||')
                if ! [[ "$XHTTP_STEAL_DOMAIN" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?\.[a-zA-Z]{2,}$ ]]; then
                    log_warning "Некорректный формат домена!"
                    XHTTP_STEAL_DOMAIN=""
                elif [ "$XHTTP_STEAL_DOMAIN" = "$SELF_STEAL_DOMAIN" ]; then
                    log_warning "Поддомен для XHTTP должен отличаться от Vision (${SELF_STEAL_DOMAIN}) для L4 SNI-маршрутизации!"
                    XHTTP_STEAL_DOMAIN=""
                fi
            done
        fi
    fi

    if [ -z "${XHTTP_PATH:-}" ]; then
        if [ -f "$API_STATE_FILE" ]; then
            XHTTP_PATH=$(grep -E '^XHTTP_PATH=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        fi
        if [ -z "${XHTTP_PATH:-}" ]; then
            XHTTP_PATH=$(generate_random_xhttp_path)
        fi
    fi

    if [ "${NON_INTERACTIVE:-false}" != true ]; then
        echo -e "  ${WHITE}Роль сервера в сети:${NC}"
        echo -e "    ${ORANGE}1)${NC} Выходная нода (Exit Node)      ${GRAPHITE}зарубежный сервер + WARP для Gemini/всех ИИ${NC}"
        echo -e "    ${ORANGE}2)${NC} РФ-мост / Каскад (Relay Node)  ${GRAPHITE}вход в РФ -> Зарубежная нода (.ru напрямую)${NC}"
        echo -e "    ${ORANGE}0)${NC} ${GRAPHITE}Назад / Отмена${NC}"
        local def_role_num="1"
        [ "${CFG_NODE_ROLE:-exit}" = "relay" ] && def_role_num="2"
        local role_choice="$def_role_num"
        prompt_choice "Выберите роль сервера [1-2, 0=Назад, Enter=${def_role_num}]: " 2 role_choice "$def_role_num" || return $?
        if [ "$role_choice" = "2" ]; then
            CFG_NODE_ROLE="relay"
        else
            CFG_NODE_ROLE="exit"
        fi

        local input_xpath=""
        prompt_input "Путь XHTTP (XHTTP_PATH) [${XHTTP_PATH}]" input_xpath "$XHTTP_PATH" || return $?
        XHTTP_PATH="${input_xpath:-${XHTTP_PATH}}"
        if [[ "${XHTTP_PATH}" != /* ]]; then
            XHTTP_PATH="/${XHTTP_PATH}"
        fi

        if [ "$CFG_NODE_ROLE" = "relay" ]; then
            CFG_ENABLE_WARP="n"
            echo -e "\n  ${ORANGE}${BOLD}Настройка каскада РФ-мост ──► Зарубежная нода (Exit Node):${NC}"
            relay_autofill_from_panel || true
            while [ -z "${RELAY_EXIT_ADDRESS:-}" ]; do
                prompt_input "Домен или IP зарубежной ноды (RELAY_EXIT_ADDRESS)" RELAY_EXIT_ADDRESS || return $?
                RELAY_EXIT_ADDRESS=$(echo "$RELAY_EXIT_ADDRESS" | tr -d '[:space:]' | sed 's|^https\?://||;s|/.*$||')
            done
            if [ -z "${RELAY_EXIT_SNI:-}" ]; then
                prompt_input "SNI / SELF_STEAL_DOMAIN зарубежной ноды [${RELAY_EXIT_ADDRESS}]" RELAY_EXIT_SNI "$RELAY_EXIT_ADDRESS" || return $?
                RELAY_EXIT_SNI=$(echo "$RELAY_EXIT_SNI" | tr -d '[:space:]')
            fi
            local input_rport=""
            prompt_input "Порт зарубежной ноды [${RELAY_EXIT_PORT:-443}]" input_rport "${RELAY_EXIT_PORT:-443}" || return $?
            RELAY_EXIT_PORT="${input_rport:-${RELAY_EXIT_PORT:-443}}"
            while [ -z "${RELAY_EXIT_UUID:-}" ]; do
                prompt_input "UUID сервисного юзера (bridge-relay) в панели" RELAY_EXIT_UUID || return $?
                RELAY_EXIT_UUID=$(echo "$RELAY_EXIT_UUID" | tr -d '[:space:]')
            done
            while [ -z "${RELAY_EXIT_PBK:-}" ]; do
                prompt_input "Reality Public Key зарубежной ноды (REALITY_PUBLIC_KEY)" RELAY_EXIT_PBK || return $?
                RELAY_EXIT_PBK=$(echo "$RELAY_EXIT_PBK" | tr -d '[:space:]')
            done
            while [ -z "${RELAY_EXIT_SID:-}" ]; do
                prompt_input "Reality Short ID зарубежной ноды (REALITY_SHORT_ID)" RELAY_EXIT_SID || return $?
                RELAY_EXIT_SID=$(echo "$RELAY_EXIT_SID" | tr -d '[:space:]')
            done

            local yn_rc=0
            prompt_yn "Пускать YouTube напрямую (DIRECT) с РФ-моста? (рекомендуется n для YouTube через WARP без рекламы) (y/n)" "${CFG_RELAY_YOUTUBE_DIRECT:-n}" || yn_rc=$?
            [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
            if [ "$yn_rc" -eq 0 ]; then
                CFG_RELAY_YOUTUBE_DIRECT="y"
                local yt_chk=""
                yt_chk=$(curl -sS -I --tlsv1.3 --connect-timeout 4 --max-time 6 "https://www.youtube.com" 2>/dev/null | head -1 | tr -d '\r' || true)
                if echo "$yt_chk" | grep -qE "HTTP/(2|1\.1) (200|301|302)"; then
                    log_success "Прямой доступ к YouTube с этого РФ-сервера проверен: ${yt_chk}"
                else
                    log_warning "Прямой запрос к youtube.com с этого сервера не ответил (${yt_chk:-timeout}) — проверьте ТСПУ хостера."
                fi
            else
                CFG_RELAY_YOUTUBE_DIRECT="n"
            fi

            yn_rc=0
            prompt_yn "Пускать российские сайты (.ru/.рф) напрямую с РФ-моста (без DNS-утечек)? (y/n)" "${CFG_RELAY_RU_DIRECT:-y}" || yn_rc=$?
            [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
            if [ "$yn_rc" -eq 0 ]; then
                CFG_RELAY_RU_DIRECT="y"
            else
                CFG_RELAY_RU_DIRECT="n"
            fi
        fi

        local input_htag=""
        prompt_input "Тег хоста для автовыбора/балансера (напр. AUTO, Enter=без тега) [${CFG_HOST_TAG}]" input_htag "${CFG_HOST_TAG:-}" || return $?
        CFG_HOST_TAG=$(echo "${input_htag}" | tr -d '[:space:]')
        if [ -n "$CFG_HOST_TAG" ]; then
            local yn_rc=0
            prompt_yn "Скрыть хост из обычного списка (isHidden=true для injectHosts selectFrom=HIDDEN)? (y/n)" "${CFG_HOST_HIDDEN:-n}" || yn_rc=$?
            [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
            if [ "$yn_rc" -eq 0 ]; then
                CFG_HOST_HIDDEN="y"
            else
                CFG_HOST_HIDDEN="n"
            fi
        fi

        echo -e "  ${WHITE}uTLS Fingerprint хостов в подписке (анти-детект ТСПУ):${NC}"
        echo -e "    ${ORANGE}1)${NC} randomized ${GRAPHITE}(новый uTLS-отпечаток при каждом соединении, рекомендуется)${NC}"
        echo -e "    ${ORANGE}2)${NC} chrome     ${GRAPHITE}(классический отпечаток Chrome — максимальная совместимость)${NC}"
        echo -e "    ${ORANGE}3)${NC} firefox    ${GRAPHITE}(браузерный профиль Firefox)${NC}"
        echo -e "    ${ORANGE}4)${NC} ios        ${GRAPHITE}(мобильный профиль Safari/iOS)${NC}"
        echo -e "    ${ORANGE}0)${NC} ${GRAPHITE}Назад / Отмена${NC}"
        local def_fp_num="1"
        case "${CFG_FINGERPRINT:-randomized}" in
            chrome) def_fp_num="2" ;;
            firefox) def_fp_num="3" ;;
            ios) def_fp_num="4" ;;
            *) def_fp_num="1" ;;
        esac
        local fp_choice="$def_fp_num"
        prompt_choice "Выберите uTLS fingerprint [1-4, 0=Назад, Enter=${def_fp_num}]: " 4 fp_choice "$def_fp_num" || return $?
        case "$fp_choice" in
            2) CFG_FINGERPRINT="chrome" ;;
            3) CFG_FINGERPRINT="firefox" ;;
            4) CFG_FINGERPRINT="ios" ;;
            *) CFG_FINGERPRINT="randomized" ;;
        esac

        if [ "$CFG_NODE_ROLE" != "relay" ]; then
            local yn_rc=0
            prompt_yn "Маршрутизировать Gemini и все ИИ (OpenAI/Claude/Perplexity/Grok) через WARP (y/n)?" "${CFG_ENABLE_WARP:-y}" || yn_rc=$?
            [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
            if [ "$yn_rc" -eq 0 ]; then
                CFG_ENABLE_WARP="y"
            else
                CFG_ENABLE_WARP="n"
            fi
        fi
    fi
    CFG_FINGERPRINT="${CFG_FINGERPRINT:-randomized}"
    if [ "${CFG_NODE_ROLE:-exit}" = "relay" ]; then
        RELAY_EXIT_SNI="${RELAY_EXIT_SNI:-$RELAY_EXIT_ADDRESS}"
        RELAY_EXIT_PORT="${RELAY_EXIT_PORT:-443}"
        CFG_ENABLE_WARP="n"
    fi

    if [ -z "${SELF_STEAL_PORT:-}" ]; then
        SELF_STEAL_PORT="$DEFAULT_PORT"
    fi

    # Авто-резолв IP панели из REMNAWAVE_API_URL для UFW
    if [ -z "${CFG_PANEL_IP:-}" ]; then
        local resolved_pip
        resolved_pip=$(resolve_host_to_ip "$REMNAWAVE_API_URL")
        if [ -n "$resolved_pip" ] && validate_ip_or_cidr "$resolved_pip"; then
            CFG_PANEL_IP="$resolved_pip"
            DETAIL_PANEL_IP="$resolved_pip"
            log_info "IP панели определен автоматически: ${ORANGE}${CFG_PANEL_IP}${NC}"
        elif [ "${NON_INTERACTIVE:-false}" != true ]; then
            while [ -z "$CFG_PANEL_IP" ]; do
                prompt_input "Белый IP-адрес панели для UFW ACL" CFG_PANEL_IP || return $?
                if ! validate_ip_or_cidr "$CFG_PANEL_IP"; then CFG_PANEL_IP=""; fi
            done
            DETAIL_PANEL_IP="$CFG_PANEL_IP"
        fi
    fi
}

automate_remnawave_api() {
    print_header "АВТОМАТИЧЕСКАЯ РЕГИСТРАЦИЯ В REMNAWAVE API (L4: REALITY VISION + XHTTP REALITY + WARP)"

    local xhttp_dom="${XHTTP_STEAL_DOMAIN:-$(suggest_xhttp_domain "$SELF_STEAL_DOMAIN")}"
    local xhttp_path="${XHTTP_PATH:-}"
    if [ -z "$xhttp_path" ]; then
        if [ -f "$API_STATE_FILE" ]; then
            xhttp_path=$(grep -E '^XHTTP_PATH=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
        fi
        if [ -z "$xhttp_path" ]; then
            xhttp_path=$(generate_random_xhttp_path)
        fi
    fi
    XHTTP_PATH="$xhttp_path"
    local vision_port="${VISION_INBOUND_PORT:-$DEFAULT_VISION_PORT}"
    local xhttp_port="${XHTTP_INBOUND_PORT:-$DEFAULT_XHTTP_PORT}"
    local host_fp="${CFG_FINGERPRINT:-chrome}"
    local is_relay=false r_yt_direct=false r_ru_direct=false
    local r_addr="${RELAY_EXIT_ADDRESS:-}" r_sni="${RELAY_EXIT_SNI:-${RELAY_EXIT_ADDRESS:-}}"
    local r_port="${RELAY_EXIT_PORT:-443}" r_uuid="${RELAY_EXIT_UUID:-}"
    local r_pbk="${RELAY_EXIT_PBK:-}" r_sid="${RELAY_EXIT_SID:-}" r_fp="${RELAY_EXIT_FP:-chrome}"
    if [ "${CFG_NODE_ROLE:-exit}" = "relay" ]; then
        is_relay=true
        if [ -z "$r_addr" ] || [ -z "$r_uuid" ] || [ -z "$r_pbk" ] || [ -z "$r_sid" ]; then
            log_error "Для режима РФ-моста (CFG_NODE_ROLE=relay) обязательны: RELAY_EXIT_ADDRESS, RELAY_EXIT_UUID, RELAY_EXIT_PBK, RELAY_EXIT_SID!"
            STATUS_API="ошибка"
            return 1
        fi
        [[ "${CFG_RELAY_YOUTUBE_DIRECT:-y}" =~ ^[Yy]$ ]] && r_yt_direct=true
        [[ "${CFG_RELAY_RU_DIRECT:-y}" =~ ^[Yy]$ ]] && r_ru_direct=true
    fi
    DETAIL_XHTTP_DOMAIN="$xhttp_dom"

    local cert_pair xhttp_cert_file xhttp_key_file
    cert_pair=$(get_caddy_cert_paths "$xhttp_dom")
    xhttp_cert_file="${cert_pair%%|*}"
    xhttp_key_file="${cert_pair##*|}"

    local clean_node_name="${NODE_NAME//[^a-zA-Z0-9_-]/}"
    local upper_node_name
    upper_node_name=$(echo "$clean_node_name" | tr '[:lower:]-' '[:upper:]_' | tr -cd 'A-Z0-9_')
    local profile_name="Profile-${clean_node_name}"
    local vision_tag="VLESS_REALITY_${upper_node_name:-NODE}"
    local xhttp_tag="VLESS_XHTTP_${upper_node_name:-NODE}"

    # На Exit Node запускаем локальный WARP SOCKS5 (на РФ-мосте WARP не нужен — он работает на зарубежке)
    local warp_active=false
    local warp_port="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"
    if [ "$is_relay" = true ]; then
        STATUS_WARP="на зарубежной ноде (relay)"
    elif [[ "${CFG_ENABLE_WARP:-y}" =~ ^[Yy]$ ]]; then
        if deploy_warp_proxy; then
            warp_active=true
        fi
    else
        STATUS_WARP="отключен"
    fi

    # Генерация ключей Reality (X25519) и shortId
    local keypair priv_key pub_key short_id
    keypair=$(generate_x25519_keypair)
    priv_key="${keypair%%:*}"
    pub_key="${keypair##*:}"
    short_id=$(openssl rand -hex 8 2>/dev/null || echo "a1b2c3d4e5f60718")

    # ── ШАГ 1: Создание или обновление Config Profile (/api/config-profiles) ─
    if [ "$is_relay" = true ]; then
        log_info "Шаг 1/3: Синхронизация Config Profile РФ-моста '${profile_name}' (-> ${r_addr}:${r_port}, YouTube DIRECT=${r_yt_direct}, RU DIRECT=${r_ru_direct})..."
    else
        log_info "Шаг 1/3: Синхронизация Config Profile '${profile_name}' (Vision :${vision_port} + XHTTP Reality :${xhttp_port}${warp_active:+ + WARP SOCKS5 :${warp_port}})..."
    fi
    local profile_payload profile_resp="" profile_uuid="" vision_inbound_uuid="" xhttp_inbound_uuid=""

    # Формируем JSON для Exit Node (с WARP SOCKS5 для всех ИИ) или Relay Node (РФ-мост -> TO_FOREIGN + .ru DIRECT)
    profile_payload=$(jq -n \
        --arg name "$profile_name" \
        --arg v_tag "$vision_tag" \
        --arg x_tag "$xhttp_tag" \
        --argjson v_port "$vision_port" \
        --argjson x_port "$xhttp_port" \
        --arg v_dom "$SELF_STEAL_DOMAIN" \
        --arg x_dom "$xhttp_dom" \
        --arg x_path "$xhttp_path" \
        --arg dest "127.0.0.1:${SELF_STEAL_PORT}" \
        --arg pk "$priv_key" \
        --arg sid "$short_id" \
        --argjson use_warp "$warp_active" \
        --argjson w_port "$warp_port" \
        --argjson is_relay "$is_relay" \
        --arg r_addr "$r_addr" \
        --argjson r_port "$r_port" \
        --arg r_uuid "$r_uuid" \
        --arg r_sni "$r_sni" \
        --arg r_pbk "$r_pbk" \
        --arg r_sid "$r_sid" \
        --arg r_fp "$r_fp" \
        --argjson r_yt_direct "$r_yt_direct" \
        --argjson r_ru_direct "$r_ru_direct" \
        '{
            name: $name,
            config: {
                log: {
                    loglevel: "warning"
                },
                dns: {
                    servers: [
                        "https+local://1.1.1.1/dns-query",
                        "https+local://8.8.8.8/dns-query"
                    ],
                    queryStrategy: "UseIPv4"
                },
                inbounds: [
                    {
                        tag: $v_tag,
                        port: $v_port,
                        listen: "127.0.0.1",
                        protocol: "vless",
                        settings: {
                            decryption: "none"
                        },
                        sniffing: (if $is_relay then {
                            enabled: true,
                            routeOnly: true,
                            destOverride: ["http", "tls", "quic"]
                        } else {
                            enabled: true,
                            routeOnly: false,
                            destOverride: ["http", "tls", "quic"],
                            domainsExcluded: ["courier.push.apple.com"]
                        } end),
                        streamSettings: {
                            network: "raw",
                            security: "reality",
                            rawSettings: {
                                acceptProxyProtocol: true
                            },
                            realitySettings: {
                                show: false,
                                xver: 1,
                                maxTimeDiff: 300000,
                                target: $dest,
                                serverNames: [$v_dom],
                                privateKey: $pk,
                                shortIds: [$sid]
                            }
                        }
                    },
                    {
                        tag: $x_tag,
                        port: $x_port,
                        listen: "127.0.0.1",
                        protocol: "vless",
                        settings: {
                            decryption: "none"
                        },
                        sniffing: (if $is_relay then {
                            enabled: true,
                            routeOnly: true,
                            destOverride: ["http", "tls", "quic"]
                        } else {
                            enabled: true,
                            routeOnly: false,
                            destOverride: ["http", "tls", "quic"],
                            domainsExcluded: ["courier.push.apple.com"]
                        } end),
                        streamSettings: {
                            network: "xhttp",
                            security: "reality",
                            xhttpSettings: {
                                host: $x_dom,
                                path: $x_path,
                                mode: "stream-one",
                                extra: {
                                    xPaddingBytes: "100-1000",
                                    xmux: {
                                        maxConcurrency: "16-32",
                                        hMaxRequestTimes: "600-900",
                                        hMaxReusableSecs: "1800-3000"
                                    }
                                }
                            },
                            realitySettings: {
                                show: false,
                                xver: 1,
                                maxTimeDiff: 300000,
                                target: $dest,
                                serverNames: [$x_dom],
                                privateKey: $pk,
                                shortIds: [$sid]
                            }
                        }
                    }
                ],
                outbounds: (
                    (if $is_relay then [
                        {
                            tag: "TO_FOREIGN",
                            protocol: "vless",
                            settings: {
                                vnext: [
                                    {
                                        address: $r_addr,
                                        port: $r_port,
                                        users: [
                                            {
                                                id: $r_uuid,
                                                encryption: "none",
                                                flow: "xtls-rprx-vision"
                                            }
                                        ]
                                    }
                                ]
                            },
                            streamSettings: {
                                network: "raw",
                                security: "reality",
                                realitySettings: {
                                    serverName: $r_sni,
                                    fingerprint: $r_fp,
                                    password: $r_pbk,
                                    shortId: $r_sid,
                                    spiderX: "/"
                                }
                            }
                        }
                    ] else [] end) + [
                        {
                            tag: "DIRECT",
                            protocol: "freedom",
                            settings: {
                                domainStrategy: "UseIPv4"
                            }
                        },
                        {
                            tag: "BLOCK",
                            protocol: "blackhole"
                        }
                    ] + (if ($use_warp and ($is_relay | not)) then [
                        {
                            tag: "WARP",
                            protocol: "socks",
                            settings: {
                                servers: [
                                    {
                                        address: "127.0.0.1",
                                        port: $w_port
                                    }
                                ]
                            }
                        }
                    ] else [] end)
                ),
                routing: {
                    domainStrategy: (if $is_relay then "AsIs" else "IPIfNonMatch" end),
                    rules: (
                        [
                            {
                                protocol: ["bittorrent"],
                                outboundTag: "BLOCK"
                            },
                            {
                                network: "udp",
                                port: "443",
                                outboundTag: "BLOCK"
                            },
                            {
                                ip: ["geoip:private", "::/0"],
                                outboundTag: "BLOCK"
                            },
                            {
                                domain: ["geosite:private"],
                                outboundTag: "BLOCK"
                            },
                            {
                                domain: [
                                    "domain:cp.cloudflare.com",
                                    "domain:connectivitycheck.gstatic.com",
                                    "domain:connectivitycheck.android.com",
                                    "domain:clients3.google.com",
                                    "domain:captive.apple.com",
                                    "domain:www.msftconnecttest.com",
                                    "domain:msftncsi.com"
                                ],
                                outboundTag: "DIRECT"
                            }
                        ] + (if ($is_relay and $r_yt_direct) then [
                            {
                                domain: [
                                    "geosite:youtube",
                                    "domain:youtube.com",
                                    "domain:youtu.be",
                                    "domain:googlevideo.com",
                                    "domain:ytimg.com",
                                    "domain:ggpht.com",
                                    "domain:youtubei.googleapis.com"
                                ],
                                outboundTag: "DIRECT"
                            }
                        ] else [] end) + (if ($is_relay and $r_ru_direct) then [
                            {
                                domain: [
                                    "geosite:category-ru",
                                    "regexp:\\.ru$",
                                    "regexp:\\.рф$",
                                    "regexp:\\.su$"
                                ],
                                outboundTag: "DIRECT"
                            }
                        ] else [] end) + (if ($use_warp and ($is_relay | not)) then [
                            {
                                domain: [
                                    "geosite:youtube",
                                    "domain:youtube.com",
                                    "domain:youtu.be",
                                    "domain:googlevideo.com",
                                    "domain:ytimg.com",
                                    "domain:ggpht.com",
                                    "domain:youtubei.googleapis.com",
                                    "domain:youtube-nocookie.com",
                                    "geosite:google",
                                    "geosite:google-gemini",
                                    "geosite:openai",
                                    "geosite:anthropic",
                                    "domain:antigravity.google",
                                    "domain:antigravity-unleash.goog",
                                    "domain:goog",
                                    "domain:google",
                                    "domain:cloudcode-pa.googleapis.com",
                                    "domain:daily-cloudcode-pa.googleapis.com",
                                    "domain:autopush-cloudcode-pa.googleapis.com",
                                    "domain:staging-cloudcode-pa.googleapis.com",
                                    "domain:cloudaicompanion.googleapis.com",
                                    "domain:codeassist.google.com",
                                    "domain:aiplatform.googleapis.com",
                                    "domain:gemini.google.com",
                                    "domain:aistudio.google.com",
                                    "domain:generativelanguage.googleapis.com",
                                    "domain:ai.google.dev",
                                    "domain:ai.dev",
                                    "domain:makersuite.google.com",
                                    "domain:alkalimakersuite-pa.clients6.google.com",
                                    "domain:waa-pa.clients6.google.com",
                                    "domain:proactivebackend-pa.googleapis.com",
                                    "domain:geller-pa.googleapis.com",
                                    "domain:robinfrontend-pa.googleapis.com",
                                    "domain:aisandbox-pa.googleapis.com",
                                    "domain:deepmind.google",
                                    "domain:notebooklm.google.com",
                                    "domain:labs.google",
                                    "domain:bard.google.com",
                                    "domain:jules.google.com",
                                    "domain:opal.google",
                                    "domain:idx.dev",
                                    "domain:firebase.studio",
                                    "domain:openai.com",
                                    "domain:chatgpt.com",
                                    "domain:oaistatic.com",
                                    "domain:oaiusercontent.com",
                                    "domain:auth0.openai.com",
                                    "domain:sora.com",
                                    "domain:claude.ai",
                                    "domain:anthropic.com",
                                    "domain:claude.com",
                                    "domain:perplexity.ai",
                                    "domain:grok.com",
                                    "domain:x.ai",
                                    "domain:copilot.microsoft.com",
                                    "domain:cursor.com",
                                    "domain:cursor.sh",
                                    "domain:poe.com"
                                ],
                                outboundTag: "WARP"
                            }
                        ] else [] end)
                    )
                }
            }
        }')

    # 1.1 Проверяем, существует ли уже профиль с именем $profile_name
    local existing_profiles=""
    existing_profiles=$(remnawave_api_request "GET" "/api/config-profiles" "" 2>/dev/null || true)
    if [ -n "$existing_profiles" ]; then
        profile_uuid=$(echo "$existing_profiles" | jq -r --arg n "$profile_name" '
            (.response.configProfiles // .response // .data // [])
            | map(select(.name == $n))[0].uuid // empty
        ' 2>/dev/null || true)

        if [ -n "$profile_uuid" ]; then
            log_info "Найден существующий профиль '${profile_name}' (UUID: ${profile_uuid}), обновляем инбаунды и роутинг..."
            local patch_profile_payload
            patch_profile_payload=$(echo "$profile_payload" | jq --arg u "$profile_uuid" '. + {uuid: $u}')
            if profile_resp=$(remnawave_api_request "PATCH" "/api/config-profiles" "$patch_profile_payload" 2>/dev/null); then
                vision_inbound_uuid=$(echo "$profile_resp" | jq -r --arg t "$vision_tag" '
                    (.response.inbounds // .data.inbounds // .inbounds // [])
                    | (map(select(.tag == $t))[0].uuid // .[0].uuid) // empty
                ' 2>/dev/null || true)
                xhttp_inbound_uuid=$(echo "$profile_resp" | jq -r --arg t "$xhttp_tag" '
                    (.response.inbounds // .data.inbounds // .inbounds // [])
                    | map(select(.tag == $t))[0].uuid // empty
                ' 2>/dev/null || true)
            else
                vision_inbound_uuid=$(echo "$existing_profiles" | jq -r --arg n "$profile_name" --arg t "$vision_tag" '
                    (.response.configProfiles // .response // .data // [])
                    | map(select(.name == $n))[0].inbounds
                    | (map(select(.tag == $t))[0].uuid // .[0].uuid) // empty
                ' 2>/dev/null || true)
                xhttp_inbound_uuid=$(echo "$existing_profiles" | jq -r --arg n "$profile_name" --arg t "$xhttp_tag" '
                    (.response.configProfiles // .response // .data // [])
                    | map(select(.name == $n))[0].inbounds
                    | map(select(.tag == $t))[0].uuid // empty
                ' 2>/dev/null || true)
            fi
        fi
    fi

    # 1.2 Если профиль не найден — создаем новый через POST /api/config-profiles
    if [ -z "$profile_uuid" ]; then
        if profile_resp=$(remnawave_api_request "POST" "/api/config-profiles" "$profile_payload"); then
            profile_uuid=$(echo "$profile_resp" | jq -r '.response.uuid // .data.uuid // .uuid // empty')
            vision_inbound_uuid=$(echo "$profile_resp" | jq -r --arg t "$vision_tag" '
                (.response.inbounds // .data.inbounds // .inbounds // [])
                | (map(select(.tag == $t))[0].uuid // .[0].uuid) // empty
            ')
            xhttp_inbound_uuid=$(echo "$profile_resp" | jq -r --arg t "$xhttp_tag" '
                (.response.inbounds // .data.inbounds // .inbounds // [])
                | map(select(.tag == $t))[0].uuid // empty
            ')
        else
            log_error "Не удалось создать Config Profile через POST /api/config-profiles!"
            STATUS_API="ошибка"
            return 1
        fi
    fi

    # 1.3 Если UUID инбаунда ещё пуст, запрашиваем детали конкретного профиля по UUID
    if [ -n "$profile_uuid" ] && { [ -z "$vision_inbound_uuid" ] || [ -z "$xhttp_inbound_uuid" ]; }; then
        local single_prof=""
        single_prof=$(remnawave_api_request "GET" "/api/config-profiles/${profile_uuid}" "" 2>/dev/null || true)
        if [ -n "$single_prof" ]; then
            if [ -z "$vision_inbound_uuid" ]; then
                vision_inbound_uuid=$(echo "$single_prof" | jq -r --arg t "$vision_tag" '
                    (.response.inbounds // .data.inbounds // [])
                    | (map(select(.tag == $t))[0].uuid // .[0].uuid) // empty
                ')
            fi
            if [ -z "$xhttp_inbound_uuid" ]; then
                xhttp_inbound_uuid=$(echo "$single_prof" | jq -r --arg t "$xhttp_tag" '
                    (.response.inbounds // .data.inbounds // [])
                    | map(select(.tag == $t))[0].uuid // empty
                ')
            fi
        fi
    fi

    DETAIL_PROFILE_UUID="$profile_uuid"
    log_success "Профиль активен: Profile=${profile_uuid} | Vision=${vision_inbound_uuid:-?} | XHTTP=${xhttp_inbound_uuid:-?}"

    # ── ШАГ 2: Создание или получение Ноды (/api/nodes + /api/keygen) ───────
    log_info "Шаг 2/3: Регистрация ноды '${NODE_NAME}' (${NODE_ADDRESS})..."
    local req_node_port="${CFG_NODE_PORT:-3000}"
    local node_payload node_resp="" node_uuid="" node_secret="" parsed_port=""

    # 2.1 Проверяем, существует ли уже нода в GET /api/nodes
    local all_nodes=""
    all_nodes=$(remnawave_api_request "GET" "/api/nodes" "" 2>/dev/null || true)
    if [ -n "$all_nodes" ]; then
        node_uuid=$(echo "$all_nodes" | jq -r --arg a "$NODE_ADDRESS" --arg n "$NODE_NAME" '
            (.response.nodes // .response // .data.nodes // .data // [])
            | if type == "array" then map(select(.address == $a or .name == $n))[0].uuid else empty end // empty
        ' 2>/dev/null || true)
        node_secret=$(echo "$all_nodes" | jq -r --arg a "$NODE_ADDRESS" --arg n "$NODE_NAME" '
            (.response.nodes // .response // .data.nodes // .data // [])
            | if type == "array" then map(select(.address == $a or .name == $n))[0] | (.secretKey // .pubKey // .credentials.secretKey) else empty end // empty
        ' 2>/dev/null || true)
        parsed_port=$(echo "$all_nodes" | jq -r --arg a "$NODE_ADDRESS" --arg n "$NODE_NAME" '
            (.response.nodes // .response // .data.nodes // .data // [])
            | if type == "array" then map(select(.address == $a or .name == $n))[0].port else empty end // empty
        ' 2>/dev/null || true)
    fi

    # 2.2 Если нода ещё не создана — регистрируем через POST /api/nodes
    if [ -z "$node_uuid" ]; then
        node_payload=$(jq -n \
            --arg name "$NODE_NAME" \
            --arg addr "$NODE_ADDRESS" \
            --argjson port "$req_node_port" \
            --arg p_uuid "$profile_uuid" \
            --arg v_uuid "$vision_inbound_uuid" \
            --arg x_uuid "$xhttp_inbound_uuid" \
            '{
                name: $name,
                address: $addr,
                port: $port,
                isTrafficTrackingActive: false,
                configProfile: {
                    activeConfigProfileUuid: $p_uuid,
                    activeInbounds: ([$v_uuid, $x_uuid] | map(select(. != "")))
                }
            }')

        if node_resp=$(remnawave_api_request "POST" "/api/nodes" "$node_payload"); then
            node_uuid=$(echo "$node_resp" | jq -r '.response.uuid // .data.uuid // .uuid // empty' 2>/dev/null || true)
            node_secret=$(echo "$node_resp" | jq -r '.response.secretKey // .response.pubKey // .data.secretKey // .data.pubKey // .secretKey // .pubKey // empty' 2>/dev/null || true)
            parsed_port=$(echo "$node_resp" | jq -r '.response.port // .data.port // .port // empty' 2>/dev/null || true)
        else
            log_error "Не удалось зарегистрировать ноду через POST /api/nodes!"
            STATUS_API="ошибка"
            return 1
        fi
    else
        log_info "Найдена существующая нода '${NODE_NAME}' (UUID: ${node_uuid})"
        local update_node_payload
        update_node_payload=$(jq -n \
            --arg uuid "$node_uuid" \
            --arg p_uuid "$profile_uuid" \
            --arg v_uuid "$vision_inbound_uuid" \
            --arg x_uuid "$xhttp_inbound_uuid" \
            '{
                uuid: $uuid,
                configProfile: {
                    activeConfigProfileUuid: $p_uuid,
                    activeInbounds: ([$v_uuid, $x_uuid] | map(select(. != "")))
                }
            }')
        remnawave_api_request "PATCH" "/api/nodes" "$update_node_payload" >/dev/null 2>&1 || true
    fi

    # 2.3 В Remnawave Panel SECRET_KEY (pubKey) выдаётся эндпоинтом GET /api/keygen
    if [ -z "$node_secret" ] || [ "$node_secret" = "null" ]; then
        local keygen_resp=""
        keygen_resp=$(remnawave_api_request "GET" "/api/keygen" "" 2>/dev/null || true)
        if [ -n "$keygen_resp" ]; then
            node_secret=$(echo "$keygen_resp" | jq -r '
                if (.response | type) == "string" then .response
                elif (.data | type) == "string" then .data
                else (.response.pubKey // .response.secretKey // .response.key // .data.pubKey // .data.secretKey // .pubKey // .secretKey // empty)
                end
            ' 2>/dev/null || true)
        fi
    fi

    # 2.4 Fallback: проверяем GET /api/nodes/{uuid}, если ключ всё ещё не получен
    if { [ -z "$node_secret" ] || [ "$node_secret" = "null" ]; } && [ -n "$node_uuid" ]; then
        local single_node_resp=""
        single_node_resp=$(remnawave_api_request "GET" "/api/nodes/${node_uuid}" "" 2>/dev/null || true)
        if [ -n "$single_node_resp" ]; then
            node_secret=$(echo "$single_node_resp" | jq -r '
                .response.secretKey // .response.pubKey // .data.secretKey // .data.pubKey // .secretKey // .pubKey // empty
            ' 2>/dev/null || true)
        fi
    fi

    # Очищаем префиксы SECRET_KEY= / SSL_CERT= и пробельные символы, если API вернул строку формата KEY=VALUE
    node_secret=$(echo "${node_secret:-}" | sed -E 's/^(SECRET_KEY|SSL_CERT)=//; s/^"//; s/"$//' | tr -d '\r\n ')
    if [ "$node_secret" = "null" ]; then
        node_secret=""
    fi

    # 2.5 Fallback на CFG_SECRET_KEY или ручной ввод в интерактивном режиме
    if [ -z "$node_secret" ] && [ -n "${CFG_SECRET_KEY:-}" ]; then
        node_secret="$CFG_SECRET_KEY"
    fi

    if [ -z "$node_secret" ] && [ "${NON_INTERACTIVE:-false}" != true ]; then
        log_warning "API не вернул публичный ключ через /api/keygen. Вставьте SECRET_KEY из панели вручную:"
        while IFS= read -r line; do
            if [ -z "$line" ]; then break; fi
            node_secret="${node_secret}${line}"
        done
        node_secret=$(echo "$node_secret" | sed -E 's/^(SECRET_KEY|SSL_CERT)=//; s/^"//; s/"$//' | tr -d '\r\n ')
    fi

    if [ -z "$node_secret" ]; then
        log_error "Не удалось извлечь secretKey ноды из ответа API (/api/keygen и /api/nodes)!"
        STATUS_API="ошибка"
        return 1
    fi

    CFG_SECRET_KEY="$node_secret"
    CFG_NODE_PORT="${parsed_port:-$req_node_port}"
    DETAIL_REMNANODE_PORT="$CFG_NODE_PORT"
    DETAIL_NODE_UUID="$node_uuid"
    log_success "Нода синхронизирована: UUID=${node_uuid} | NODE_PORT=${CFG_NODE_PORT}"

    # ── ШАГ 3: Создание Хостов (/api/hosts) на публичном порту 443 ──────────
    log_info "Шаг 3/3: Привязка Хостов Reality (${SELF_STEAL_DOMAIN}:443) и XHTTP (${xhttp_dom}:443)..."
    local vision_host_payload xhttp_host_payload host_resp="" host_uuid="" xhost_resp="" xhost_uuid=""
    local host_tag="${CFG_HOST_TAG:-}"
    local host_hidden=false
    [[ "${CFG_HOST_HIDDEN:-n}" =~ ^[Yy]$ ]] && host_hidden=true

    if [ -n "$vision_inbound_uuid" ]; then
        local vision_remark="${NODE_NAME} [Reality]"
        if [ "$is_relay" = true ]; then
            vision_remark="${NODE_NAME} [RU-Bridge]"
        fi
        vision_host_payload=$(jq -n \
            --arg remark "$vision_remark" \
            --arg addr "$SELF_STEAL_DOMAIN" \
            --arg sni "$SELF_STEAL_DOMAIN" \
            --arg fp "$host_fp" \
            --arg h_tag "$host_tag" \
            --argjson h_hidden "$host_hidden" \
            --arg p_uuid "$profile_uuid" \
            --arg i_uuid "$vision_inbound_uuid" \
            --arg n_uuid "$node_uuid" \
            '{
                remark: $remark,
                address: $addr,
                port: 443,
                sni: $sni,
                securityLayer: "DEFAULT",
                fingerprint: $fp,
                isHidden: $h_hidden,
                nodes: (if $n_uuid != "" then [$n_uuid] else [] end),
                inbound: {
                    configProfileUuid: $p_uuid,
                    configProfileInboundUuid: $i_uuid
                }
            } + (if $h_tag != "" then {tags: [$h_tag]} else {} end)')

        if host_resp=$(remnawave_api_request "POST" "/api/hosts" "$vision_host_payload" 2>/dev/null) \
           || host_resp=$(remnawave_api_request "POST" "/api/hosts" "$(echo "$vision_host_payload" | jq --arg t "$host_tag" 'del(.tags) + (if $t != "" then {tag: $t} else {} end)')" 2>/dev/null) \
           || host_resp=$(remnawave_api_request "POST" "/api/hosts" "$(echo "$vision_host_payload" | jq 'del(.nodes, .tags, .isHidden)')" 2>/dev/null); then
            host_uuid=$(echo "$host_resp" | jq -r '.response.uuid // .data.uuid // .uuid // empty')
            DETAIL_HOST_UUID="$host_uuid"
            log_success "Хост ${vision_remark} создан: UUID=${host_uuid} (${SELF_STEAL_DOMAIN}:443, fp=${host_fp}${host_tag:+, tag=${host_tag}})"
        else
            log_warning "Хост Reality (${SELF_STEAL_DOMAIN}) уже существует или требует проверки в панели."
        fi
    fi

    if [ -n "$xhttp_inbound_uuid" ]; then
        local xhttp_remark="${NODE_NAME} [XHTTP]"
        if [ "$is_relay" = true ]; then
            xhttp_remark="${NODE_NAME} [RU-XHTTP]"
        fi
        xhttp_host_payload=$(jq -n \
            --arg remark "$xhttp_remark" \
            --arg addr "$xhttp_dom" \
            --arg sni "$xhttp_dom" \
            --arg host_hdr "$xhttp_dom" \
            --arg path "$xhttp_path" \
            --arg fp "$host_fp" \
            --arg h_tag "$host_tag" \
            --argjson h_hidden "$host_hidden" \
            --arg p_uuid "$profile_uuid" \
            --arg i_uuid "$xhttp_inbound_uuid" \
            --arg n_uuid "$node_uuid" \
            '({
                remark: $remark,
                address: $addr,
                port: 443,
                sni: $sni,
                host: $host_hdr,
                path: $path,
                securityLayer: "DEFAULT",
                fingerprint: $fp,
                isHidden: $h_hidden,
                nodes: (if $n_uuid != "" then [$n_uuid] else [] end),
                inbound: {
                    configProfileUuid: $p_uuid,
                    configProfileInboundUuid: $i_uuid
                }
            } + (if $h_tag != "" then {tags: [$h_tag]} else {} end))')

        if xhost_resp=$(remnawave_api_request "POST" "/api/hosts" "$xhttp_host_payload" 2>/dev/null) \
           || xhost_resp=$(remnawave_api_request "POST" "/api/hosts" "$(echo "$xhttp_host_payload" | jq --arg t "$host_tag" 'del(.tags) + (if $t != "" then {tag: $t} else {} end)')" 2>/dev/null) \
           || xhost_resp=$(remnawave_api_request "POST" "/api/hosts" "$(echo "$xhttp_host_payload" | jq 'del(.nodes, .tags, .isHidden)')" 2>/dev/null); then
            xhost_uuid=$(echo "$xhost_resp" | jq -r '.response.uuid // .data.uuid // .uuid // empty')
            DETAIL_XHTTP_HOST_UUID="$xhost_uuid"
            log_success "Хост ${xhttp_remark} создан: UUID=${xhost_uuid} (${xhttp_dom}:443, path=${xhttp_path}, fp=${host_fp}${host_tag:+, tag=${host_tag}})"
        else
            log_warning "Хост XHTTP (${xhttp_dom}) уже существует или требует проверки в панели."
        fi
    fi

    umask 077
    cat > "$API_STATE_FILE" << EOF
REMNAWAVE_API_URL="${REMNAWAVE_API_URL}"
NODE_NAME="${NODE_NAME}"
NODE_ADDRESS="${NODE_ADDRESS}"
NODE_UUID="${DETAIL_NODE_UUID}"
PROFILE_UUID="${DETAIL_PROFILE_UUID}"
INBOUND_UUID="${vision_inbound_uuid}"
XHTTP_INBOUND_UUID="${xhttp_inbound_uuid}"
HOST_UUID="${DETAIL_HOST_UUID}"
XHTTP_HOST_UUID="${DETAIL_XHTTP_HOST_UUID}"
SELF_STEAL_DOMAIN="${SELF_STEAL_DOMAIN}"
XHTTP_STEAL_DOMAIN="${xhttp_dom}"
XHTTP_PATH="${xhttp_path}"
CFG_HOST_TAG="${host_tag}"
CFG_HOST_HIDDEN="$([ "$host_hidden" = true ] && echo "y" || echo "n")"
CFG_NODE_ROLE="$([ "$is_relay" = true ] && echo "relay" || echo "exit")"
RELAY_EXIT_ADDRESS="${r_addr}"
RELAY_EXIT_SNI="${r_sni}"
RELAY_EXIT_PORT="${r_port}"
RELAY_EXIT_UUID="${r_uuid}"
RELAY_EXIT_PBK="${r_pbk}"
RELAY_EXIT_SID="${r_sid}"
CFG_RELAY_YOUTUBE_DIRECT="$([ "$r_yt_direct" = true ] && echo "y" || echo "n")"
CFG_RELAY_RU_DIRECT="$([ "$r_ru_direct" = true ] && echo "y" || echo "n")"
CFG_FINGERPRINT="${host_fp}"
XHTTP_CERT_FILE="${xhttp_cert_file}"
XHTTP_KEY_FILE="${xhttp_key_file}"
SELF_STEAL_PORT="${SELF_STEAL_PORT}"
VISION_INBOUND_PORT="${vision_port}"
XHTTP_INBOUND_PORT="${xhttp_port}"
REALITY_PUBLIC_KEY="${pub_key}"
REALITY_SHORT_ID="${short_id}"
WARP_ENABLED="$([ "$warp_active" = true ] && echo "y" || echo "n")"
PANEL_IP="${CFG_PANEL_IP}"
EOF
    chmod 600 "$API_STATE_FILE"
    umask 022

    STATUS_API="выполнен"
    return 0
}

change_template() {
    _init_env
    mkdir -p "$CADDY_HTML_DIR"
    print_header "СМЕНА HTML-ШАБЛОНА МАСКИРОВКИ (${CADDY_HTML_DIR})"
    select_and_download_template
    log_success "Шаблон обновлен на лету."
}

# ═══════════════════════════════════════════════════════════════════
#  МОДУЛЬ 4: ЗАЩИТА ПЕРИМЕТРА (UFW Strict Panel ACL + Fail2ban Fix)
# ═══════════════════════════════════════════════════════════════════
setup_ufw() {
    print_header "НАСТРОЙКА UFW FIREWALL (STRICT PANEL ACL)"

    local yn_rc=0
    prompt_yn "Настроить межсетевой экран UFW? (y/n)" "y" "$CFG_SETUP_UFW" || yn_rc=$?
    if [ "$yn_rc" -ne 0 ]; then
        return "$yn_rc"
    fi

    if ! command -v ufw >/dev/null 2>&1; then
        install_package ufw || { STATUS_UFW="ошибка"; return 1; }
    fi

    local ssh_port node_port caddy_port panel_ip
    ssh_port=$(detect_ssh_port)
    node_port=$(get_saved_node_port)
    caddy_port=$(get_saved_caddy_port)
    panel_ip=$(get_saved_panel_ip)

    while [ -z "$panel_ip" ]; do
        if [ "${NON_INTERACTIVE:-false}" = true ]; then
            log_error "CFG_PANEL_IP не задан! Открытие порта ноды всему миру запрещено."
            STATUS_UFW="ошибка"
            return 1
        fi
        prompt_input "Введите IP-адрес панели Remnawave (для доступа к порту ${node_port})" panel_ip || return $?
        panel_ip=$(echo "$panel_ip" | tr -d '[:space:]')
        if ! validate_ip_or_cidr "$panel_ip"; then
            log_warning "Введите корректный IPv4-адрес панели!"
            panel_ip=""
        fi
    done
    DETAIL_PANEL_IP="$panel_ip"

    if [ -f "$REMNANODE_DIR/.env" ]; then
        if grep -q "^PANEL_IP=" "$REMNANODE_DIR/.env"; then
            sed -i "s|^PANEL_IP=.*|PANEL_IP=$panel_ip|" "$REMNANODE_DIR/.env"
        else
            echo "PANEL_IP=$panel_ip" >> "$REMNANODE_DIR/.env"
        fi
    fi

    ufw default deny incoming >/dev/null 2>&1
    ufw default allow outgoing >/dev/null 2>&1
    ufw allow in on lo >/dev/null 2>&1 || true

    ufw allow "${ssh_port}/tcp" comment 'SSH Active' >/dev/null 2>&1 || true

    ufw delete allow "${node_port}/tcp" >/dev/null 2>&1 || true
    ufw delete allow "${node_port}" >/dev/null 2>&1 || true
    local old_rule_num=""
    while true; do
        old_rule_num=$(ufw status numbered 2>/dev/null | awk -v p="$node_port" '$0 ~ p && $0 ~ /ALLOW/ {gsub(/[\[\]]/,"",$1); print $1; exit}')
        if [ -n "$old_rule_num" ] && [[ "$old_rule_num" =~ ^[0-9]+$ ]]; then
            ufw --force delete "$old_rule_num" >/dev/null 2>&1 || break
        else
            break
        fi
    done

    ufw allow from "$panel_ip" to any port "$node_port" proto tcp comment 'RemnaNode API (Panel Only)' >/dev/null 2>&1

    ufw allow 443/tcp comment 'Xray Reality TCP' >/dev/null 2>&1
    ufw allow 443/udp comment 'Xray Reality QUIC' >/dev/null 2>&1
    local saved_ct
    saved_ct=$(get_saved_cert_type)
    if [ "$saved_ct" = "2" ]; then
        ufw delete allow 80/tcp >/dev/null 2>&1 || true
        ufw delete allow 80 >/dev/null 2>&1 || true
        log_info "Cloudflare DNS-01: порт 80/tcp закрыт в UFW (снаружи открыт только 443 и SSH ${ssh_port})"
    else
        ufw allow 80/tcp comment 'Caddy ACME HTTP-01' >/dev/null 2>&1
    fi

    if [ -n "$caddy_port" ] && [ "$caddy_port" != "443" ]; then
        ufw delete allow "${caddy_port}/tcp" >/dev/null 2>&1 || true
        ufw deny in to any port "$caddy_port" comment 'Block Selfsteal Fallback' >/dev/null 2>&1
    fi

    ufw --force enable >/dev/null 2>&1
    _log_fix "UFW enabled (port ${node_port} restricted to panel ${panel_ip}, ssh=${ssh_port}, cert_type=${saved_ct})"
    log_success "UFW активен: порт ${node_port}/tcp открыт ТОЛЬКО для панели ${panel_ip}, SSH: ${ssh_port}/tcp$([ "$saved_ct" = "2" ] && echo ", порт 80 закрыт")"
    STATUS_UFW="настроен"
}

change_ssh_port() {
    _init_env
    print_header "БЕЗОПАСНАЯ СМЕНА SSH-ПОРТА (ANTI-SCAN + UBUNTU 24.04 SSH.SOCKET)"

    local cur_port new_port="${1:-}"
    cur_port=$(detect_ssh_port)
    local node_port caddy_port
    node_port=$(get_saved_node_port)
    caddy_port=$(get_saved_caddy_port)

    log_info "Текущий активный SSH-порт: ${ORANGE}${cur_port}/tcp${NC}"
    if [ -z "$new_port" ]; then
        if [ "${NON_INTERACTIVE:-false}" = true ]; then
            log_error "Укажите новый SSH-порт: node-mgr ssh-port <PORT>"
            return 1
        fi
        local suggested_port=$(( 49200 + (RANDOM % 14000) ))
        while [ -z "$new_port" ]; do
            prompt_input "Новый SSH-порт [1025-65535, Enter=${suggested_port}]" new_port "$suggested_port" || return $?
            if ! [[ "$new_port" =~ ^[0-9]+$ ]] || [ "$new_port" -lt 1025 ] || [ "$new_port" -gt 65535 ]; then
                log_warning "Укажите число от 1025 до 65535."
                new_port=""
            elif [ "$new_port" = "$cur_port" ]; then
                log_info "SSH уже работает на порту ${cur_port}."
                return 0
            elif [[ " 80 443 ${caddy_port} ${VISION_INBOUND_PORT} ${XHTTP_INBOUND_PORT} ${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT} ${node_port} " == *" ${new_port} "* ]]; then
                log_warning "Порт ${new_port} зарезервирован под VPN/Caddy/RemnaNode!"
                new_port=""
            elif ss -tlnp 2>/dev/null | grep -qE ":${new_port}[[:space:]]"; then
                log_warning "Порт ${new_port} уже занят другим процессом!"
                new_port=""
            fi
        done
    else
        if ! [[ "$new_port" =~ ^[0-9]+$ ]] || [ "$new_port" -lt 1025 ] || [ "$new_port" -gt 65535 ]; then
            log_error "Некорректный порт '${new_port}' (требуется 1025..65535)."
            return 1
        fi
        if [ "$new_port" = "$cur_port" ]; then
            log_info "SSH уже работает на порту ${cur_port}."
            return 0
        fi
        if [[ " 80 443 ${caddy_port} ${VISION_INBOUND_PORT} ${XHTTP_INBOUND_PORT} ${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT} ${node_port} " == *" ${new_port} "* ]]; then
            log_error "Порт ${new_port} конфликтует с портами VPN/Caddy/RemnaNode!"
            return 1
        fi
    fi

    # 1. Сначала открываем НОВЫЙ порт в UFW (старый порт пока НЕ трогаем!)
    if command -v ufw >/dev/null 2>&1; then
        ufw allow "${new_port}/tcp" comment 'SSH Active' >/dev/null 2>&1 || true
        log_success "Новый порт ${new_port}/tcp заранее открыт в UFW (старый ${cur_port}/tcp пока оставлен)"
    fi

    # 2. Записываем drop-in для sshd (+ поддержка ssh.socket в Ubuntu 22.10/24.04)
    mkdir -p /etc/ssh/sshd_config.d
    local ssh_dropin="/etc/ssh/sshd_config.d/99-lissvpn-port.conf"
    local sock_dropin="/etc/systemd/system/ssh.socket.d/99-lissvpn-port.conf"
    local had_socket=false

    cat > "$ssh_dropin" << EOF
# Managed by node-mgr v${SCRIPT_VERSION}
Port ${new_port}
EOF
    chmod 644 "$ssh_dropin"

    # Если старый /etc/ssh/sshd_config не подключает sshd_config.d — добавляем Include
    if [ -f /etc/ssh/sshd_config ] && ! grep -qiE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' /etc/ssh/sshd_config; then
        cp -a /etc/ssh/sshd_config "/etc/ssh/sshd_config.bak.$(date +%s)"
        sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
    fi

    if systemctl is-active --quiet ssh.socket 2>/dev/null || systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
        had_socket=true
        mkdir -p /etc/systemd/system/ssh.socket.d
        cat > "$sock_dropin" << EOF
[Socket]
ListenStream=
ListenStream=${new_port}
EOF
    fi

    # 3. Обязательная проверка конфигурации sshd -t до рестарта
    if ! sshd -t 2>/dev/null; then
        log_error "Проверка 'sshd -t' провалилась! Откатываем изменения SSH..."
        rm -f "$ssh_dropin" "$sock_dropin"
        systemctl daemon-reload 2>/dev/null || true
        return 1
    fi

    # 4. Применяем порт и проверяем, что sshd реально слушает новый порт
    systemctl daemon-reload 2>/dev/null || true
    if [ "$had_socket" = true ]; then
        systemctl restart ssh.socket 2>/dev/null || systemctl restart ssh 2>/dev/null || true
    else
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
    fi
    sleep 1

    if ! ss -tlnp 2>/dev/null | grep -qE ":${new_port}[[:space:]]"; then
        log_error "SSH не поднялся на порту ${new_port}! Откатываем изменения..."
        rm -f "$ssh_dropin" "$sock_dropin"
        systemctl daemon-reload 2>/dev/null || true
        if [ "$had_socket" = true ]; then
            systemctl restart ssh.socket 2>/dev/null || true
        else
            systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
        fi
        return 1
    fi

    # 5. Синхронизация Fail2ban [sshd] с новым портом
    if [ -f /etc/fail2ban/jail.local ]; then
        sed -i -E "s|^port[[:space:]]*=[[:space:]]*${cur_port}\b|port = ${new_port}|g" /etc/fail2ban/jail.local 2>/dev/null || true
        systemctl restart fail2ban 2>/dev/null || true
    fi

    log_success "SSH успешно слушает на новом порту ${new_port}/tcp!"
    echo
    box_top "ПРОВЕРЬТЕ ВХОД ДО ЗАКРЫТИЯ СТАРОГО ПОРТА ${cur_port}/tcp"
    box_row "${YELLOW}${BOLD}[!] НЕ закрывайте текущую сессию!${NC}"
    box_row "Откройте НОВОЕ окно терминала и проверьте подключение:"
    box_row "${CYAN}ssh -p ${new_port} root@${NODE_IP}${NC}"
    box_bottom
    echo

    if [ "${NON_INTERACTIVE:-false}" != true ] && command -v ufw >/dev/null 2>&1; then
        local yn_rc=0
        prompt_yn "Вход по порту ${new_port} проверен во втором окне? Закрыть старый порт ${cur_port}/tcp в UFW? (y/n)" "n" || yn_rc=$?
        if [ "$yn_rc" -eq 0 ]; then
            ufw delete allow "${cur_port}/tcp" >/dev/null 2>&1 || true
            ufw delete allow "${cur_port}" >/dev/null 2>&1 || true
            log_success "Старый SSH-порт ${cur_port}/tcp закрыт в UFW (активен только ${new_port}/tcp)"
        else
            log_info "Старый порт ${cur_port}/tcp оставлен в UFW. Когда проверите вход, закройте его командой: ufw delete allow ${cur_port}/tcp"
        fi
    fi
    _log_fix "SSH port changed ${cur_port} -> ${new_port}"
}

# ═══════════════════════════════════════════════════════════════════
#  NFTABLES ЩИТ (ANTISCANNER + SKIPA + DOCKER_GUARD + STEALTH ICMP)
# ═══════════════════════════════════════════════════════════════════
detect_ssh_client_ip() {
    local ip=""
    if [ -n "${SSH_CLIENT:-}" ]; then
        ip="${SSH_CLIENT%% *}"
    elif [ -n "${SSH_CONNECTION:-}" ]; then
        ip="${SSH_CONNECTION%% *}"
    fi
    ip="${ip#::ffff:}"
    echo "$ip"
}

update_scanner_blocklists() {
    _init_env
    local quiet="${1:-}"
    mkdir -p "$SHIELD_DIR"
    local raw_file tmp4 tmp6
    raw_file=$(create_temp_file)
    tmp4="$SHIELD_DIR/block4.list.tmp"
    tmp6="$SHIELD_DIR/block6.list.tmp"
    : > "$raw_file"

    local name url fetched=0
    for name in ${CFG_BLOCKLISTS:-antiscanner skipa}; do
        local var_name="BLOCKLIST_URL_${name}"
        url="${!var_name:-}"
        if [ -z "$url" ]; then
            [ "$quiet" = "--quiet" ] || log_warning "Блок-лист '${name}': URL не задан"
            continue
        fi
        local part
        part=$(create_temp_file)
        if curl -fsSL --connect-timeout 10 --max-time 30 "$url" -o "$part" 2>/dev/null && [ -s "$part" ]; then
            cat "$part" >> "$raw_file"
            echo "" >> "$raw_file"
            fetched=$((fetched + 1))
            [ "$quiet" = "--quiet" ] || log_success "Скачан блок-лист '${name}' ($(wc -l < "$part" | tr -d ' ') строк)"
        else
            [ "$quiet" = "--quiet" ] || log_warning "Не удалось скачать блок-лист '${name}'"
        fi
    done

    if [ "$fetched" -eq 0 ] && [ -f "$SHIELD_DIR/block4.list" ]; then
        [ "$quiet" = "--quiet" ] || log_warning "Используем кэшированные локальные списки блок-листа"
        return 0
    fi

    local panel_ip ssh_ip
    panel_ip=$(get_saved_panel_ip)
    ssh_ip=$(detect_ssh_client_ip)
    local safe_ips="${NODE_IP:-} ${panel_ip:-} ${ssh_ip:-} ${CFG_TRUSTED_IPS:-}"

    python3 - "$raw_file" "$tmp4" "$tmp6" "$safe_ips" << 'PYEOF'
import ipaddress, re, sys

raw_path, out4_path, out6_path, safe_raw = sys.argv[1:5]
safe_nets = []
for tok in re.split(r'[\s,;]+', safe_raw.strip()):
    if not tok:
        continue
    try:
        safe_nets.append(ipaddress.ip_network(tok, strict=False))
    except ValueError:
        pass

private_v4 = [
    ipaddress.ip_network("0.0.0.0/8"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("100.64.0.0/10"),
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("224.0.0.0/3"),
]

v4_list, v6_list = [], []
dropped_wide = 0

with open(raw_path, "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        line = re.sub(r'[#;].*$', '', line).strip()
        if not line:
            continue
        tok = line.split()[0]
        try:
            net = ipaddress.ip_network(tok, strict=False)
        except ValueError:
            continue
        if net.version == 4:
            if net.prefixlen < 16:
                dropped_wide += 1
                continue
            if any(net.overlaps(p) for p in private_v4):
                continue
            if any(net.overlaps(s) for s in safe_nets if s.version == 4):
                continue
            v4_list.append(net)
        else:
            if net.prefixlen < 32:
                dropped_wide += 1
                continue
            if net.is_loopback or net.is_link_local or net.is_multicast or net.is_private:
                continue
            if any(net.overlaps(s) for s in safe_nets if s.version == 6):
                continue
            v6_list.append(net)

v4_merged = list(ipaddress.collapse_addresses(v4_list))
v6_merged = list(ipaddress.collapse_addresses(v6_list))

with open(out4_path, "w") as f4:
    for n in v4_merged:
        f4.write(str(n) + "\n")
with open(out6_path, "w") as f6:
    for n in v6_merged:
        f6.write(str(n) + "\n")

print(f"MERGED_V4={len(v4_merged)} MERGED_V6={len(v6_merged)} DROPPED_WIDE={dropped_wide}")
PYEOF

    mv -f "$tmp4" "$SHIELD_DIR/block4.list"
    mv -f "$tmp6" "$SHIELD_DIR/block6.list"
    local c4 c6
    c4=$(wc -l < "$SHIELD_DIR/block4.list" 2>/dev/null | tr -d ' ' || echo 0)
    c6=$(wc -l < "$SHIELD_DIR/block6.list" 2>/dev/null | tr -d ' ' || echo 0)
    [ "$quiet" = "--quiet" ] || log_success "Блок-листы готовы: ${c4} IPv4 + ${c6} IPv6 сетей (префиксы шире /16 отброшены)"

    if command -v nft >/dev/null 2>&1 && nft list table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1; then
        render_shield_nft
        if nft -c -f "$SHIELD_DIR/liss_shield.nft" >/dev/null 2>&1; then
            nft -f "$SHIELD_DIR/liss_shield.nft" >/dev/null 2>&1 || true
            [ "$quiet" = "--quiet" ] || log_success "Таблица inet ${SHIELD_NFT_TABLE} перезагружена с актуальными блок-листами"
        fi
    fi
}

render_shield_nft() {
    mkdir -p "$SHIELD_DIR"
    local wan ssh_port node_port panel_ip ssh_ip saved_ct
    wan=$(detect_default_iface)
    ssh_port=$(detect_ssh_port)
    node_port=$(get_saved_node_port)
    panel_ip=$(get_saved_panel_ip)
    ssh_ip=$(detect_ssh_client_ip)
    saved_ct=$(get_saved_cert_type)

    local trusted4_elems="127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10"
    local trusted6_elems="::1, fc00::/7, fe80::/10"
    local t_ip
    for t_ip in ${panel_ip:-} ${ssh_ip:-} ${CFG_TRUSTED_IPS:-}; do
        t_ip=$(echo "$t_ip" | tr -d ',')
        [ -n "$t_ip" ] || continue
        if [[ "$t_ip" == *:* ]]; then
            trusted6_elems="${trusted6_elems}, ${t_ip}"
        elif validate_ip_or_cidr "$t_ip"; then
            trusted4_elems="${trusted4_elems}, ${t_ip}"
        fi
    done

    local panel4_block="" panel6_block=""
    if [ -n "$panel_ip" ]; then
        if [[ "$panel_ip" == *:* ]]; then
            panel6_block="elements = { ${panel_ip} }"
        else
            panel4_block="elements = { ${panel_ip} }"
        fi
    fi

    local ssh_ports_csv="22, ${ssh_port}"
    [ "$ssh_port" = "22" ] && ssh_ports_csv="22"
    local pub_tcp_elems="${ssh_ports_csv}, 443"
    [ "$saved_ct" != "2" ] && pub_tcp_elems="${pub_tcp_elems}, 80"
    local pub_udp_elems="443"
    local xray_tcp_elems="443" xray_udp_elems="443"

    local b4_elems="" b6_elems=""
    if [ -s "$SHIELD_DIR/block4.list" ]; then
        b4_elems=$(paste -sd',' "$SHIELD_DIR/block4.list" | sed 's/,/, /g')
    fi
    if [ -s "$SHIELD_DIR/block6.list" ]; then
        b6_elems=$(paste -sd',' "$SHIELD_DIR/block6.list" | sed 's/,/, /g')
    fi

    cat > "$SHIELD_DIR/liss_shield.nft" << EOF
#!/usr/sbin/nft -f
# Generated by node-mgr v${SCRIPT_VERSION} (Shield module)
table inet ${SHIELD_NFT_TABLE}
delete table inet ${SHIELD_NFT_TABLE}

table inet ${SHIELD_NFT_TABLE} {
    set trusted4 {
        type ipv4_addr
        flags interval
        auto-merge
        elements = { ${trusted4_elems} }
    }
    set trusted6 {
        type ipv6_addr
        flags interval
        auto-merge
        elements = { ${trusted6_elems} }
    }
    set panel4 {
        type ipv4_addr
        flags interval
        ${panel4_block}
    }
    set panel6 {
        type ipv6_addr
        flags interval
        ${panel6_block}
    }
    set block4 {
        type ipv4_addr
        flags interval
        auto-merge
        $([ -n "$b4_elems" ] && echo "elements = { ${b4_elems} }")
    }
    set block6 {
        type ipv6_addr
        flags interval
        auto-merge
        $([ -n "$b6_elems" ] && echo "elements = { ${b6_elems} }")
    }
    set banned4 {
        type ipv4_addr
        flags timeout
    }
    set banned6 {
        type ipv6_addr
        flags timeout
    }
    set xray_tcp {
        type inet_service
        elements = { ${xray_tcp_elems} }
    }
    set xray_udp {
        type inet_service
        elements = { ${xray_udp_elems} }
    }
    set node_api {
        type inet_service
        elements = { ${node_port} }
    }
    set pub_tcp {
        type inet_service
        elements = { ${pub_tcp_elems} }
    }
    set pub_udp {
        type inet_service
        elements = { ${pub_udp_elems} }
    }

    chain input {
        type filter hook input priority filter - 10; policy accept;

        iif "lo" accept
        iifname "wt0" accept
        ip saddr @trusted4 accept
        ip6 saddr @trusted6 accept

        # Известные сети сканеров (antiscanner / skipa) — отсев до TLS-хендшейка
        ip saddr @block4 drop
        ip6 saddr @block6 drop

EOF

    if [ "${CFG_BAN_SCOPE:-except-xray}" != "all" ]; then
        cat >> "$SHIELD_DIR/liss_shield.nft" << 'EOF'
        # CGNAT-безопасный бан: не трогает порты Xray (:443), закрывает SSH/API/прочее
        ip saddr @banned4 tcp dport @xray_tcp accept
        ip saddr @banned4 udp dport @xray_udp accept
        ip6 saddr @banned6 tcp dport @xray_tcp accept
        ip6 saddr @banned6 udp dport @xray_udp accept
EOF
    fi

    cat >> "$SHIELD_DIR/liss_shield.nft" << EOF
        ip saddr @banned4 drop
        ip6 saddr @banned6 drop

        ct state established,related accept
        ct state invalid drop

        # API ноды (NODE_PORT=${node_port}) — только с внутренних интерфейсов или IP панели
        $([ -n "$wan" ] && echo "iifname != \"${wan}\" tcp dport @node_api accept")
        tcp dport @node_api ip saddr @panel4 accept
        tcp dport @node_api ip6 saddr @panel6 accept
        tcp dport @node_api limit rate 15/minute log prefix "liss-drop: " level info
        tcp dport @node_api drop
EOF

    if [[ "${CFG_STEALTH_ICMP:-y}" =~ ^[Yy]$ ]]; then
        cat >> "$SHIELD_DIR/liss_shield.nft" << 'EOF'

        # Скрытие от ping-сканеров (STEALTH_ICMP=y)
        icmp type echo-request drop
        icmpv6 type echo-request drop
EOF
    fi

    cat >> "$SHIELD_DIR/liss_shield.nft" << 'EOF'
    }

    chain forward {
        type filter hook forward priority filter - 10; policy accept;
        ip saddr @banned4 drop
        ip6 saddr @banned6 drop
        ip saddr @block4 drop
        ip6 saddr @block6 drop
EOF

    if [[ "${CFG_DOCKER_GUARD:-y}" =~ ^[Yy]$ ]] && [ -n "$wan" ]; then
        cat >> "$SHIELD_DIR/liss_shield.nft" << EOF

        # Защита от обхода UFW Докером (DOCKER_GUARD=y)
        iifname "${wan}" ct state new ct status dnat meta l4proto tcp ct original proto-dst @pub_tcp accept
        iifname "${wan}" ct state new ct status dnat meta l4proto udp ct original proto-dst @pub_udp accept
        iifname "${wan}" ct state new ct status dnat limit rate 15/minute log prefix "liss-drop: " level info
        iifname "${wan}" ct state new ct status dnat drop
EOF
    fi

    cat >> "$SHIELD_DIR/liss_shield.nft" << 'EOF'
    }
}
EOF
    chmod 644 "$SHIELD_DIR/liss_shield.nft"
}

apply_nft_shield() {
    _init_env
    print_header "ПРИМЕНЕНИЕ NFTABLES ЩИТА (ANTISCANNER + DOCKER_GUARD + STEALTH ICMP)"

    if ! command -v nft >/dev/null 2>&1; then
        install_package nftables || { log_error "Не удалось установить nftables"; return 1; }
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        install_package python3 || true
    fi

    save_shield_conf
    if [ ! -s "$SHIELD_DIR/block4.list" ]; then
        update_scanner_blocklists || true
    fi

    nft list table inet "$SHIELD_NFT_TABLE" > "$SHIELD_DIR/prev.nft" 2>/dev/null || rm -f "$SHIELD_DIR/prev.nft"
    render_shield_nft

    local nft_err=""
    if ! nft_err=$(nft -c -f "$SHIELD_DIR/liss_shield.nft" 2>&1); then
        log_error "Ошибка синтаксиса nftables:"
        echo "$nft_err" | sed 's/^/    /' >&2
        return 1
    fi

    local rollback_active=false
    if [ "${NON_INTERACTIVE:-false}" != true ] && command -v systemd-run >/dev/null 2>&1; then
        systemctl stop liss-nft-rollback.timer liss-nft-rollback.service 2>/dev/null || true
        systemd-run --on-active=60 --unit=liss-nft-rollback /usr/sbin/nft delete table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1 && rollback_active=true
    fi

    if ! nft -f "$SHIELD_DIR/liss_shield.nft"; then
        log_error "Не удалось загрузить таблицу inet ${SHIELD_NFT_TABLE}!"
        [ "$rollback_active" = true ] && systemctl stop liss-nft-rollback.timer liss-nft-rollback.service 2>/dev/null || true
        return 1
    fi

    if [ "$rollback_active" = true ]; then
        echo
        log_warning "Правила nftables применены с авто-откатом через 60 секунд!"
        local confirm_ok=""
        if read -t 55 -p "  ${ORANGE}>${NC} Подтвердите, что SSH работает [Enter=подтвердить, 0/q=откатить]: " -r confirm_ok; then
            if is_cancel_token "$confirm_ok" "0"; then
                nft delete table inet "$SHIELD_NFT_TABLE" 2>/dev/null || true
                systemctl stop liss-nft-rollback.timer liss-nft-rollback.service 2>/dev/null || true
                log_info "Щит откачен по выбору пользователя."
                return "$RC_CANCEL"
            fi
            systemctl stop liss-nft-rollback.timer liss-nft-rollback.service 2>/dev/null || true
        else
            echo
            log_error "Нет подтверждения в течение 55с — сработает авто-откат через 60с."
            return 1
        fi
    fi

    cat > /etc/systemd/system/node-mgr-shield.service << EOF
[Unit]
Description=LissVPN nftables Scanner Shield (${SHIELD_NFT_TABLE})
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f ${SHIELD_DIR}/liss_shield.nft
ExecStop=/usr/sbin/nft delete table inet ${SHIELD_NFT_TABLE}

[Install]
WantedBy=multi-user.target
EOF

    cat > /etc/systemd/system/node-mgr-blocklists.service << EOF
[Unit]
Description=Update LissVPN Scanner Blocklists (antiscanner + skipa)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=${BIN_PATH} blocklist-update --quiet
EOF

    cat > /etc/systemd/system/node-mgr-blocklists.timer << EOF
[Unit]
Description=Daily LissVPN Scanner Blocklist Update

[Timer]
OnCalendar=daily
RandomizedDelaySec=1800
Persistent=true

[Install]
WantedBy=timers.target
EOF

    systemctl daemon-reload
    systemctl enable node-mgr-shield.service >/dev/null 2>&1 || true
    systemctl enable --now node-mgr-blocklists.timer >/dev/null 2>&1 || true

    local c4 c6
    c4=$(wc -l < "$SHIELD_DIR/block4.list" 2>/dev/null | tr -d ' ' || echo 0)
    c6=$(wc -l < "$SHIELD_DIR/block6.list" 2>/dev/null | tr -d ' ' || echo 0)
    _log_fix "nftables shield active (${SHIELD_NFT_TABLE}: ${c4} v4, ${c6} v6, stealth=${CFG_STEALTH_ICMP}, docker_guard=${CFG_DOCKER_GUARD}, scope=${CFG_BAN_SCOPE})"
    log_success "Щит inet ${SHIELD_NFT_TABLE} активен! Сетей в бане: ${c4} IPv4 + ${c6} IPv6 | BAN_SCOPE=${CFG_BAN_SCOPE} | STEALTH_ICMP=${CFG_STEALTH_ICMP} | DOCKER_GUARD=${CFG_DOCKER_GUARD}"
}

shield_cmd() {
    local sub="${1:-status}"
    _init_env
    case "$sub" in
        apply|on|enable)
            apply_nft_shield
            ;;
        disable|off|stop)
            nft delete table inet "$SHIELD_NFT_TABLE" 2>/dev/null || true
            systemctl disable --now node-mgr-shield.service 2>/dev/null || true
            systemctl disable --now node-mgr-blocklists.timer 2>/dev/null || true
            log_success "Щит inet ${SHIELD_NFT_TABLE} отключён (UFW не тронут)."
            ;;
        status|*)
            print_header "СТАТУС NFTABLES ЩИТА (${SHIELD_NFT_TABLE})"
            local active="НЕТ"
            nft list table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1 && active="АКТИВЕН"
            local c4 c6 bans4
            c4=$(wc -l < "$SHIELD_DIR/block4.list" 2>/dev/null | tr -d ' ' || echo 0)
            c6=$(wc -l < "$SHIELD_DIR/block6.list" 2>/dev/null | tr -d ' ' || echo 0)
            bans4=$(nft list set inet "$SHIELD_NFT_TABLE" banned4 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | wc -l | tr -d ' ' || echo 0)
            box_top "ПАРАМЕТРЫ ЩИТА"
            box_kv "Таблица nftables" "${active} (inet ${SHIELD_NFT_TABLE})"
            box_kv "Блок-листы" "${CFG_BLOCKLISTS} (${c4} v4 / ${c6} v6 сетей)"
            box_kv "STEALTH_ICMP (anti-ping)" "${CFG_STEALTH_ICMP:-y}"
            box_kv "DOCKER_GUARD" "${CFG_DOCKER_GUARD:-y}"
            box_kv "BAN_SCOPE" "${CFG_BAN_SCOPE:-except-xray} (активных банов v4: ${bans4})"
            box_kv "Таймер автообновления" "$(systemctl is-active node-mgr-blocklists.timer 2>/dev/null || echo inactive)"
            box_kv "Telegram-алерты банов" "$([ -n "${CFG_TG_BOT_TOKEN:-}" ] && [ -n "${CFG_TG_CHAT_ID:-}" ] && echo "вкл (chat ${CFG_TG_CHAT_ID})" || echo "выкл")"
            box_bottom
            ;;
    esac
}

configure_telegram_alerts() {
    _init_env
    print_header "TELEGRAM-УВЕДОМЛЕНИЯ О БАНАХ FAIL2BAN"
    echo -e "  ${DIM}Текущий токен: $([ -n "${CFG_TG_BOT_TOKEN:-}" ] && echo "задан (***${CFG_TG_BOT_TOKEN: -6})" || echo "не задан") | Chat ID: ${CFG_TG_CHAT_ID:-не задан}${NC}"
    echo -e "    ${ORANGE}1)${NC} Настроить / изменить TG Bot Token и Chat ID"
    echo -e "    ${ORANGE}2)${NC} Отправить тестовое уведомление"
    echo -e "    ${ORANGE}3)${NC} Отключить уведомления (очистить токен)"
    echo -e "    ${ORANGE}0)${NC} ${GRAPHITE}Назад${NC}"
    local tc=""
    prompt_choice "Выбор [1-3, 0=Назад]: " 3 tc || return $?
    case "$tc" in
        1)
            prompt_input "Telegram Bot Token" CFG_TG_BOT_TOKEN "${CFG_TG_BOT_TOKEN:-}" "1" || return $?
            prompt_input "Telegram Chat ID" CFG_TG_CHAT_ID "${CFG_TG_CHAT_ID:-}" || return $?
            save_shield_conf
            log_success "Настройки Telegram сохранены в ${SHIELD_CONF}. Примените Fail2ban [7] / [4] для активации."
            ;;
        2)
            if [ -z "${CFG_TG_BOT_TOKEN:-}" ] || [ -z "${CFG_TG_CHAT_ID:-}" ]; then
                log_warning "Сначала задайте Bot Token и Chat ID (пункт 1)."
                return 0
            fi
            local host_n; host_n=$(hostname 2>/dev/null || echo "vpn-node")
            if curl -fsS --max-time 8 -X POST "https://api.telegram.org/bot${CFG_TG_BOT_TOKEN}/sendMessage" \
                -d "chat_id=${CFG_TG_CHAT_ID}" \
                --data-urlencode "text=🛡️ LissVPN Shield (${host_n}): тестовое уведомление о банах работает!" >/dev/null; then
                log_success "Тестовое сообщение отправлено в Telegram!"
            else
                log_error "Не удалось отправить сообщение — проверьте токен и Chat ID."
            fi
            ;;
        3)
            CFG_TG_BOT_TOKEN=""
            CFG_TG_CHAT_ID=""
            save_shield_conf
            log_success "Telegram-уведомления отключены."
            ;;
    esac
}

install_fail2ban() {
    print_header "УСТАНОВКА И НАСТРОЙКА FAIL2BAN (CGNAT-SAFE + DISTINCT PORTSCAN)"

    local yn_rc=0
    prompt_yn "Настроить и запустить службу Fail2ban? (y/n)" "y" "$CFG_INSTALL_FAIL2BAN" || yn_rc=$?
    if [ "$yn_rc" -ne 0 ]; then
        return "$yn_rc"
    fi

    if ! command -v fail2ban-client >/dev/null 2>&1; then
        install_package fail2ban || { STATUS_FAIL2BAN="ошибка"; return 1; }
    fi
    if [[ "$PKG_MANAGER" == "apt-get" ]]; then
        install_package python3-systemd >/dev/null 2>&1 || true
    fi

    systemctl stop fail2ban 2>/dev/null || true
    pkill -9 -f fail2ban-server 2>/dev/null || true
    rm -f /var/run/fail2ban/fail2ban.sock /run/fail2ban/fail2ban.sock /var/run/fail2ban/fail2ban.pid 2>/dev/null || true
    rm -f /etc/fail2ban/jail.d/*.local /etc/fail2ban/jail.d/*.conf 2>/dev/null || true

    mkdir -p "$CADDY_DIR/logs" /var/log/remnanode /etc/fail2ban/filter.d /etc/fail2ban/action.d /usr/local/libexec
    touch "$CADDY_DIR/logs/access.log"
    chmod 644 "$CADDY_DIR/logs/access.log"

    if [ ! -f /etc/fail2ban/action.d/ufw.conf ]; then
        cat > /etc/fail2ban/action.d/ufw.conf << 'EOF'
[Definition]
actionstart =
actionstop =
actioncheck =
actionban = [ -n "<ip>" ] && ufw insert 1 deny from <ip> to any
actionunban = [ -n "<ip>" ] && ufw delete deny from <ip> to any
EOF
    fi

    # CGNAT-safe бан через nftables (table inet liss_shield) с fallback на UFW
    cat > /etc/fail2ban/action.d/nft-liss-ban.conf << EOF
[Definition]
actionstart =
actionstop =
actioncheck =
actionban = if nft list table inet ${SHIELD_NFT_TABLE} >/dev/null 2>&1; then if echo "<ip>" | grep -q ":"; then nft add element inet ${SHIELD_NFT_TABLE} banned6 "{ <ip> timeout <bantime>s }" >/dev/null 2>&1 || true; else nft add element inet ${SHIELD_NFT_TABLE} banned4 "{ <ip> timeout <bantime>s }" >/dev/null 2>&1 || true; fi; elif command -v ufw >/dev/null 2>&1; then ufw insert 1 deny from <ip> to any >/dev/null 2>&1 || true; fi
actionunban = if nft list table inet ${SHIELD_NFT_TABLE} >/dev/null 2>&1; then if echo "<ip>" | grep -q ":"; then nft delete element inet ${SHIELD_NFT_TABLE} banned6 "{ <ip> }" >/dev/null 2>&1 || true; else nft delete element inet ${SHIELD_NFT_TABLE} banned4 "{ <ip> }" >/dev/null 2>&1 || true; fi; elif command -v ufw >/dev/null 2>&1; then ufw delete deny from <ip> to any >/dev/null 2>&1 || true; fi
EOF

    cat > /usr/local/libexec/node-mgr-tg-ban.sh << 'EOF'
#!/usr/bin/env bash
[ -f /etc/node-mgr-shield.conf ] && . /etc/node-mgr-shield.conf 2>/dev/null || true
[ -n "${CFG_TG_BOT_TOKEN:-}" ] && [ -n "${CFG_TG_CHAT_ID:-}" ] || exit 0
jail="${1:-unknown}"; ip="${2:-unknown}"; bt="${3:-0}"
host=$(hostname 2>/dev/null || echo "node")
msg="🚫 Fail2ban [${host}]
Jail: ${jail}
IP: ${ip}
Срок: ${bt}s"
curl -fsS --max-time 6 -X POST "https://api.telegram.org/bot${CFG_TG_BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CFG_TG_CHAT_ID}" \
    --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
EOF
    chmod 700 /usr/local/libexec/node-mgr-tg-ban.sh

    cat > /etc/fail2ban/action.d/telegram-notify.conf << 'EOF'
[Definition]
actionstart =
actionstop =
actioncheck =
actionban = /usr/local/libexec/node-mgr-tg-ban.sh "<name>" "<ip>" "<bantime>" >/dev/null 2>&1 &
actionunban =
EOF

    # Демон подсчёта РАЗНЫХ закрытых портов (DISTINCT DPT=), игнорируя ACK/FIN/RST/PSH хвосты CGNAT
    cat > /usr/local/libexec/node-mgr-portscan-watch.py << 'PYEOF'
#!/usr/bin/env python3
import collections, re, subprocess, sys, time

WINDOW = 600
DISTINCT_LIMIT = 6
COOLDOWN = 600

IGNORE_RE = re.compile(r'PROTO=TCP .* (ACK|FIN|RST|PSH) ')
SRC_RE = re.compile(r'(?:\[UFW BLOCK\]|liss-drop:) .*?\bSRC=([0-9a-fA-F:.]+)\b.*?\bDPT=([0-9]+)\b')

hits = collections.defaultdict(collections.deque)
last_emit = {}

proc = subprocess.Popen(["journalctl", "-f", "-k", "-n", "0", "-o", "cat"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1)
for line in proc.stdout:
    if "[UFW BLOCK]" not in line and "liss-drop:" not in line:
        continue
    if IGNORE_RE.search(line):
        continue
    m = SRC_RE.search(line)
    if not m:
        continue
    src, dpt = m.group(1), m.group(2)
    now = time.time()
    dq = hits[src]
    dq.append((now, dpt))
    while dq and now - dq[0][0] > WINDOW:
        dq.popleft()
    distinct_ports = len({p for _, p in dq})
    if distinct_ports >= DISTINCT_LIMIT and now - last_emit.get(src, 0) > COOLDOWN:
        last_emit[src] = now
        subprocess.run(["logger", "-t", "liss-portscan", f"PORTSCAN_DISTINCT SRC={src} PORTS={distinct_ports}"], check=False)
PYEOF
    chmod 755 /usr/local/libexec/node-mgr-portscan-watch.py

    cat > /etc/systemd/system/node-mgr-portscan.service << 'EOF'
[Unit]
Description=LissVPN CGNAT-safe Distinct Portscan Watcher
After=systemd-journald.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/libexec/node-mgr-portscan-watch.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    cat > /etc/fail2ban/filter.d/caddy-status.conf << 'EOF'
[Definition]
failregex = ^.*"remote_ip":"<HOST>".*"status":(400|401|403|404|405|444)\b.*$
            ^.*"client_ip":"<HOST>".*"status":(400|401|403|404|405|444)\b.*$
            ^.*"status":(400|401|403|404|405|444)\b.*"remote_ip":"<HOST>".*$
            ^.*"status":(400|401|403|404|405|444)\b.*"client_ip":"<HOST>".*$
ignoreregex =
EOF

    cat > /etc/fail2ban/filter.d/portscan.conf << 'EOF'
[Definition]
failregex = ^.*PORTSCAN_DISTINCT SRC=<HOST>\b.*$
ignoreregex =
EOF

    local ssh_port ssh_backend ssh_logpath_line=""
    ssh_port=$(detect_ssh_port)
    if python3 -c "import systemd.journal" >/dev/null 2>&1; then
        ssh_backend="systemd"
    elif [ -f /var/log/auth.log ]; then
        ssh_backend="auto"
        ssh_logpath_line="logpath = /var/log/auth.log"
    else
        touch /var/log/auth.log
        chmod 640 /var/log/auth.log
        ssh_backend="polling"
        ssh_logpath_line="logpath = /var/log/auth.log"
    fi

    local portscan_backend="systemd" portscan_extra="journalmatch = SYSLOG_IDENTIFIER=liss-portscan"
    if ! python3 -c "import systemd.journal" >/dev/null 2>&1; then
        portscan_backend="auto"
        portscan_extra="logpath = /var/log/syslog"
        [ ! -f /var/log/syslog ] && [ -f /var/log/messages ] && portscan_extra="logpath = /var/log/messages"
    fi

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        :
    elif command -v iptables >/dev/null 2>&1 && ! nft list table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1; then
        local c_port n_port
        c_port=$(get_saved_caddy_port)
        n_port=$(get_saved_node_port)
        cat > /etc/systemd/system/portscan-detect.service << PORTSCAN_EOF
[Unit]
Description=Portscan detection iptables rules for Fail2ban
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'iptables -N PORTSCAN 2>/dev/null || iptables -F PORTSCAN; iptables -A PORTSCAN -p tcp --syn -m limit --limit 10/min --limit-burst 20 -j RETURN; iptables -A PORTSCAN -p tcp --syn -j LOG --log-prefix "liss-drop: " --log-level 4; iptables -C INPUT -p tcp --syn -m multiport ! --dports ${ssh_port},80,443,${c_port},${n_port} -j PORTSCAN 2>/dev/null || iptables -A INPUT -p tcp --syn -m multiport ! --dports ${ssh_port},80,443,${c_port},${n_port} -j PORTSCAN'
ExecStop=/bin/sh -c 'iptables -D INPUT -p tcp --syn -m multiport ! --dports ${ssh_port},80,443,${c_port},${n_port} -j PORTSCAN 2>/dev/null || true; iptables -F PORTSCAN 2>/dev/null || true; iptables -X PORTSCAN 2>/dev/null || true'

[Install]
WantedBy=multi-user.target
PORTSCAN_EOF
        systemctl daemon-reload
        systemctl enable --now portscan-detect.service >/dev/null 2>&1 || true
    fi

    local panel_ip_ignore cf_ips_ignore tg_action=""
    panel_ip_ignore=$(get_saved_panel_ip)
    cf_ips_ignore="173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22 2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32"
    if [ -n "${CFG_TG_BOT_TOKEN:-}" ] && [ -n "${CFG_TG_CHAT_ID:-}" ]; then
        tg_action=$'\n          telegram-notify'
    fi

    cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
banaction = nft-liss-ban
banaction_allports = nft-liss-ban
action = %(banaction)s${tg_action}
ignoreip = 127.0.0.1/8 ::1 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 ${panel_ip_ignore} ${cf_ips_ignore} ${CFG_TRUSTED_IPS:-}
bantime = 1h
findtime = 10m
maxretry = 5
bantime.increment = true
bantime.factor = 2
bantime.maxtime = 30d

[sshd]
enabled = true
port = ${ssh_port}
filter = sshd
backend = ${ssh_backend}
${ssh_logpath_line}
maxretry = 4
bantime = 1h

[portscan]
enabled = true
filter = portscan
backend = ${portscan_backend}
${portscan_extra}
maxretry = 1
findtime = 10m
bantime = 6h
bantime.increment = true
bantime.maxtime = 30d

[caddy-status]
enabled = false
port = 80,443
filter = caddy-status
backend = auto
logpath = ${CADDY_DIR}/logs/access.log
maxretry = 15
findtime = 10m
bantime = 1h
EOF

    systemctl daemon-reload
    systemctl enable --now node-mgr-portscan.service >/dev/null 2>&1 || true
    systemctl enable fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true

    sleep 2
    if systemctl is-active --quiet fail2ban && fail2ban-client ping >/dev/null 2>&1; then
        local jails
        jails=$(fail2ban-client status 2>/dev/null | awk -F'Jail list:' '/Jail list:/ {gsub(/^[ \t]+/, "", $2); print $2}')
        _log_fix "Fail2ban CGNAT-safe started (jails: ${jails}, maxtime=30d, ban_scope=${CFG_BAN_SCOPE})"
        log_success "Fail2ban запущен (bantime.maxtime=30d, CGNAT DISTINCT portscan)! Джейлы: ${ORANGE}${jails}${NC}"
        STATUS_FAIL2BAN="установлен"
    else
        log_error "Ошибка запуска Fail2ban. Вывод fail2ban-client -t:"
        fail2ban-client -t >&2 || true
        STATUS_FAIL2BAN="ошибка"
    fi
}

# ═══════════════════════════════════════════════════════════════════
#  Установка NetBird VPN, Стека Мониторинга и Генератор Защиты (Protect)
# ═══════════════════════════════════════════════════════════════════
connect_netbird() {
    local setup_key=""
    if [ "${NON_INTERACTIVE:-false}" = true ] && [ -n "$CFG_NETBIRD_SETUP_KEY" ]; then
        setup_key="$CFG_NETBIRD_SETUP_KEY"
    else
        while [ -z "$setup_key" ]; do
            prompt_input "Введите Setup Key для NetBird" setup_key || return $?
            if [ -z "$setup_key" ]; then
                log_error "Setup Key не может быть пустым."
            elif ! validate_setup_key "$setup_key"; then
                setup_key=""
            fi
        done
    fi

    log_info "Подключение к сети NetBird..."
    if netbird up --setup-key "$setup_key"; then
        log_success "NetBird подключен!"
        local nb_ip=""
        for _ in $(seq 1 15); do
            nb_ip=$(ip -4 addr show wt0 2>/dev/null | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1 || true)
            [ -n "$nb_ip" ] && break
            sleep 1
        done
        if [ -n "$nb_ip" ]; then
            DETAIL_NETBIRD_IP="$nb_ip"
            log_info "Внутренний IP в сети NetBird (wt0): ${ORANGE}${nb_ip}${NC}"
        fi
        STATUS_NETBIRD="подключен"
        return 0
    else
        log_error "Ошибка подключения NetBird. Проверьте правильность Setup Key."
        STATUS_NETBIRD="ошибка"
        return 1
    fi
}

install_netbird() {
    print_header "УСТАНОВКА NETBIRD MESH VPN"

    local nb_status=0 yn_rc=0
    check_existing_netbird || nb_status=$?
    if [ $nb_status -eq 0 ]; then
        log_info "NetBird уже установлен и подключен (${DETAIL_NETBIRD_IP:-wt0})."
        prompt_yn "Переподключить с новым Setup Key? (y/n)" "n" "$CFG_INSTALL_NETBIRD" || yn_rc=$?
        if [ "$yn_rc" -ne 0 ]; then
            STATUS_NETBIRD="уже подключен"
            return "$yn_rc"
        fi
        connect_netbird
        return $?
    elif [ $nb_status -eq 2 ]; then
        log_info "NetBird установлен, но не подключен."
        prompt_yn "Подключить NetBird по Setup Key? (y/n)" "y" "$CFG_INSTALL_NETBIRD" || yn_rc=$?
        [ "$yn_rc" -eq "$RC_CANCEL" ] && return "$RC_CANCEL"
        if [ "$yn_rc" -eq 0 ]; then
            connect_netbird
            return $?
        fi
        return 0
    fi

    yn_rc=0
    prompt_yn "Установить и подключить NetBird VPN? (y/n)" "n" "$CFG_INSTALL_NETBIRD" || yn_rc=$?
    [ "$yn_rc" -ne 0 ] && return "$yn_rc"

    log_info "Скачивание официального установщика NetBird..."
    local nb_script
    nb_script=$(create_temp_file)
    if ! curl -fsSL https://pkgs.netbird.io/install.sh -o "$nb_script" || [ ! -s "$nb_script" ]; then
        log_error "Не удалось скачать скрипт установки NetBird."
        STATUS_NETBIRD="ошибка"
        return 1
    fi

    if sh "$nb_script"; then
        log_success "Клиент NetBird установлен."
        connect_netbird
    else
        log_error "Ошибка при установке NetBird."
        STATUS_NETBIRD="ошибка"
        return 1
    fi
}

install_monitoring() {
    print_header "УСТАНОВКА МОНИТОРИНГА (CADVISOR + NODE EXPORTER + VMAGENT)"

    if ! command -v docker >/dev/null 2>&1; then
        log_warning "Для стека мониторинга требуется Docker Engine."
        return 1
    fi

    local mon_status=0 yn_rc=0
    check_existing_monitoring || mon_status=$?
    if [ $mon_status -eq 0 ]; then
        log_info "Стек мониторинга уже запущен в ${MONITORING_DIR}."
        prompt_yn "Переустановить и перезаписать конфигурацию мониторинга? (y/n)" "n" "$CFG_INSTALL_MONITORING" || yn_rc=$?
        if [ "$yn_rc" -ne 0 ]; then
            STATUS_MONITORING="уже установлен"
            return "$yn_rc"
        fi
        docker compose --project-directory "$MONITORING_DIR" down 2>/dev/null || true
    else
        prompt_yn "Установить стек мониторинга (cAdvisor + Node Exporter + vmagent)? (y/n)" "n" "$CFG_INSTALL_MONITORING" || yn_rc=$?
        [ "$yn_rc" -ne 0 ] && return "$yn_rc"
    fi

    update_component_versions

    local instance_name="" grafana_ip=""
    if [ "${NON_INTERACTIVE:-false}" = true ] && [ -n "$CFG_INSTANCE_NAME" ]; then
        instance_name="$CFG_INSTANCE_NAME"
    else
        while [ -z "$instance_name" ]; do
            local def_inst="${NODE_NAME:-$(hostname)}"
            prompt_input "Имя ноды для меток в Grafana [${def_inst}]" instance_name "$def_inst" || return $?
            if ! validate_instance_name "$instance_name"; then
                instance_name=""
            fi
        done
    fi

    if [ "${NON_INTERACTIVE:-false}" = true ] && [ -n "$CFG_GRAFANA_IP" ]; then
        grafana_ip="$CFG_GRAFANA_IP"
    else
        while [ -z "$grafana_ip" ]; do
            prompt_input "IP сервера Grafana / VictoriaMetrics (например 100.64.0.1)" grafana_ip || return $?
            if ! validate_ip "$grafana_ip"; then
                log_error "Введите корректный IPv4-адрес."
                grafana_ip=""
            fi
        done
    fi

    mkdir -p "$MONITORING_DIR/vmagent_data"

    cat > "$MONITORING_DIR/prometheus.yml" << EOF
global:
  scrape_interval: 15s
  external_labels:
    instance: '${instance_name}'

scrape_configs:
  - job_name: 'node_exporter'
    static_configs:
      - targets: ['127.0.0.1:9100']

  - job_name: 'cadvisor'
    static_configs:
      - targets: ['127.0.0.1:9101']

  - job_name: 'vmagent'
    static_configs:
      - targets: ['127.0.0.1:8429']
EOF

    cat > "$MONITORING_DIR/docker-compose.yml" << EOF
services:
  cadvisor:
    image: ghcr.io/google/cadvisor:v${CADVISOR_VERSION}
    container_name: cadvisor
    restart: unless-stopped
    network_mode: host
    pid: host
    command:
      - '--port=9101'
      - '--listen_ip=127.0.0.1'
      - '--docker_only=true'
      - '--housekeeping_interval=15s'
      - '--disable_metrics=percpu,sched,tcp,udp,disk,diskIO,hugetlb,referenced_memory,cpu_topology,resctrl,process,advtcp,memory_numa'
      - '--store_container_labels=false'
    volumes:
      - /:/rootfs:ro
      - /var/run:/var/run:ro
      - /sys:/sys:ro
      - /var/lib/docker/:/var/lib/docker:ro
      - /dev/disk/:/dev/disk:ro
    devices:
      - /dev/kmsg
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://127.0.0.1:9101/healthz"]
      interval: 30s
      timeout: 5s
      retries: 3
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"

  node-exporter:
    image: prom/node-exporter:v${NODE_EXPORTER_VERSION}
    container_name: node-exporter
    restart: unless-stopped
    network_mode: host
    pid: host
    volumes:
      - /proc:/host/proc:ro
      - /sys:/host/sys:ro
      - /:/rootfs:ro
    command:
      - '--path.procfs=/host/proc'
      - '--path.rootfs=/rootfs'
      - '--path.sysfs=/host/sys'
      - '--collector.filesystem.mount-points-exclude=^/(sys|proc|dev|host|etc)($$|/)'
      - '--web.listen-address=127.0.0.1:9100'
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"

  vmagent:
    image: victoriametrics/vmagent:v${VMAGENT_VERSION}
    container_name: vmagent
    restart: unless-stopped
    network_mode: host
    volumes:
      - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro
      - ./vmagent_data:/vmagent_data
    command:
      - '--promscrape.config=/etc/prometheus/prometheus.yml'
      - '--remoteWrite.url=http://${grafana_ip}:8428/api/v1/write'
      - '--remoteWrite.tmpDataPath=/vmagent_data'
      - '--remoteWrite.maxDiskUsagePerURL=1073741824'
      - '--httpListenAddr=127.0.0.1:8429'
      - '--memory.allowedPercent=40'
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"
EOF

    if docker compose --project-directory "$MONITORING_DIR" up -d --remove-orphans; then
        sleep 2
        if is_container_running "cadvisor" && is_container_running "node-exporter" && is_container_running "vmagent"; then
            STATUS_MONITORING="установлен"
            DETAIL_GRAFANA_IP="$grafana_ip"
            _log_fix "Monitoring stack deployed (instance=${instance_name}, remoteWrite=${grafana_ip}:8428)"
            log_success "Мониторинг запущен! Метрики отправляются на http://${grafana_ip}:8428/api/v1/write"
        else
            STATUS_MONITORING="ошибка"
            log_error "Не все контейнеры мониторинга запустились. Проверьте: docker compose --project-directory $MONITORING_DIR ps"
            return 1
        fi
    else
        STATUS_MONITORING="ошибка"
        log_error "Ошибка при запуске контейнеров мониторинга."
        return 1
    fi
}

run_verify_stack() {
    _init_env
    print_header "E2E ВЕРИФИКАЦИЯ СТЕКА: CADDY L4 (:443) ──► VISION + XHTTP REALITY + WARP"

    local v_dom x_dom c_port v_port x_port
    v_dom=$(get_saved_caddy_domain)
    x_dom=$(get_saved_xhttp_domain)
    c_port=$(get_saved_caddy_port)
    v_port="${VISION_INBOUND_PORT:-$DEFAULT_VISION_PORT}"
    x_port="${XHTTP_INBOUND_PORT:-$DEFAULT_XHTTP_PORT}"

    local xray_ver="не запущен" caddy_ver="не запущен"
    if is_container_running "remnanode"; then
        xray_ver=$(docker exec remnanode xray version 2>/dev/null | head -1 | awk '{print $1, $2}' || echo "running")
    fi
    if is_container_running "$CADDY_CONTAINER_NAME"; then
        caddy_ver=$(docker exec "$CADDY_CONTAINER_NAME" caddy version 2>/dev/null | head -1 || echo "running")
    fi

    box_top "1/3 · ВЕРСИИ ЯДРА, СОКЕТЫ И ПРОБРОС /certs:ro"
    box_kv "Ядро Xray (remnanode)" "${xray_ver}"
    box_kv "Сервер Caddy L4" "${caddy_ver}"

    local ss_out
    ss_out=$(ss -tlnp 2>/dev/null || true)
    if echo "$ss_out" | grep -qE ':443[[:space:]]'; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Внешний сокет :443/tcp (Caddy L4 SNI Router) активен"
    else
        box_row "${RED}${BOLD}[ FAIL ]${NC} Порт :443/tcp НЕ слушается! Проверьте контейнер ${CADDY_CONTAINER_NAME}"
    fi
    if echo "$ss_out" | grep -qE "127\.0\.0\.1:${v_port}[[:space:]]"; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Внутренний Xray Vision: 127.0.0.1:${v_port}"
    else
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} Сокет Xray Vision 127.0.0.1:${v_port} не слушается"
    fi
    if echo "$ss_out" | grep -qE "127\.0\.0\.1:${x_port}[[:space:]]"; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Внутренний Xray XHTTP Reality: 127.0.0.1:${x_port}"
    else
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} Сокет Xray XHTTP Reality 127.0.0.1:${x_port} не слушается"
    fi
    if echo "$ss_out" | grep -qE "127\.0\.0\.1:${c_port}[[:space:]]"; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Внутренний Selfsteal: 127.0.0.1:${c_port}"
    else
        box_row "${RED}${BOLD}[ FAIL ]${NC} Сокет Selfsteal 127.0.0.1:${c_port} не активен"
    fi
    if [ -n "$x_dom" ] && is_container_running "remnanode"; then
        local cpair crt_p key_p
        cpair=$(get_caddy_cert_paths "$x_dom")
        crt_p="${cpair%%|*}"
        key_p="${cpair##*|}"
        if docker exec remnanode test -r "$crt_p" 2>/dev/null && docker exec remnanode test -r "$key_p" 2>/dev/null; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} Проброс /certs:ro в remnanode: ${crt_p} читается"
        else
            box_row "${RED}${BOLD}[ FAIL ]${NC} Сертификаты ${crt_p} НЕ найдены/не читаются в remnanode:/certs:ro"
        fi
    fi
    box_bottom
    echo

    box_top "2/3 · СКВОЗНОЙ ТЕСТ РУКОПОЖАТИЙ И МАСКИРОВКИ (E2E PROBE)"
    if [ -n "$v_dom" ]; then
        local c_probe="" c_pp_flag=""
        if [ -f "$CADDY_DIR/Caddyfile" ] && grep -q 'proxy_protocol' "$CADDY_DIR/Caddyfile" 2>/dev/null; then
            c_pp_flag="--haproxy-protocol"
        fi
        c_probe=$(curl -sS -I ${c_pp_flag} --http2 --tlsv1.3 --connect-timeout 5 --max-time 8 \
            --resolve "${v_dom}:${c_port}:127.0.0.1" "https://${v_dom}:${c_port}/" 2>/dev/null | head -1 | tr -d '\r' || true)
        if echo "$c_probe" | grep -qE "HTTP/(2|1\.1) 200"; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} Caddy Selfsteal (127.0.0.1:${c_port}${c_pp_flag:+, PROXY v1}, SNI ${v_dom}): ${c_probe}"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} Caddy Selfsteal (127.0.0.1:${c_port}): ${c_probe:-нет ответа HTTP 200}"
        fi

        local v_probe=""
        v_probe=$(curl -sS -I --http2 --tlsv1.3 --connect-timeout 5 --max-time 8 \
            --resolve "${v_dom}:443:127.0.0.1" "https://${v_dom}/" 2>/dev/null | head -1 | tr -d '\r' || true)
        if echo "$v_probe" | grep -qE "HTTP/(2|1\.1) 200"; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} L4 -> Reality Fallback E2E (${v_dom}:443 -> :${v_port} -> :${c_port}): ${v_probe}"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} L4 -> Reality Fallback E2E (${v_dom}:443): ${v_probe:-нет ответа HTTP 200}"
        fi
    else
        box_row "${YELLOW}${BOLD}[ SKIP ]${NC} SELF_STEAL_DOMAIN ещё не настроен"
    fi

    if [ -n "$x_dom" ]; then
        local x_code=""
        x_code=$(curl -sS -o /dev/null -w "%{http_code}" --http2 --tlsv1.2 --connect-timeout 5 --max-time 8 \
            --resolve "${x_dom}:443:127.0.0.1" "https://${x_dom}/" 2>/dev/null || true)
        x_code="${x_code:-000}"
        if [ "$x_code" = "200" ]; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} L4 -> XHTTP Reality Fallback E2E (${x_dom}:443 -> :${x_port} -> :${c_port}): HTTP 200"
        elif [ "$x_code" != "000" ]; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} L4 -> XHTTP Reality E2E (${x_dom}:443 -> :${x_port}): HTTP ${x_code}"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} L4 -> XHTTP Reality E2E (${x_dom}:443): рукопожатие не прошло (код 000)"
        fi
    fi

    local scan_probe=""
    scan_probe=$(curl -k -sS -o /dev/null -w "%{http_code}" --connect-timeout 4 --max-time 6 \
        --resolve "scanner-probe.invalid:443:127.0.0.1" "https://scanner-probe.invalid/" 2>/dev/null || true)
    scan_probe="${scan_probe:-000}"
    if [ "$scan_probe" = "204" ] || [ "$scan_probe" = "000" ]; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Защита от сканеров (чужой SNI :443 -> catch-all): HTTP ${scan_probe} (домены скрыты)"
    else
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} Защита от сканеров (чужой SNI :443): вернул HTTP ${scan_probe}"
    fi
    box_bottom
    echo

    box_top "3/3 · DNS-ЗАПИСИ (DNS-ONLY / СЕРОЕ ОБЛАКО) И CLOUDFLARE WARP"
    if [ -n "$v_dom" ]; then
        local vr_ip=""
        vr_ip=$(resolve_host_to_ip "$v_dom")
        if [ "$vr_ip" = "$NODE_IP" ]; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} DNS Vision ${v_dom} -> ${vr_ip} (DNS-only, серое облако — верно для Reality)"
        elif [ -n "$vr_ip" ]; then
            box_row "${RED}${BOLD}[ FAIL ]${NC} DNS Vision ${v_dom} -> ${vr_ip} (НЕ совпадает с IP ноды ${NODE_IP}! Для Reality нужно серое облако)"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} DNS Vision ${v_dom}: A-запись не найдена"
        fi
    fi
    if [ -n "$x_dom" ]; then
        local xr_ip=""
        xr_ip=$(resolve_host_to_ip "$x_dom")
        if [ "$xr_ip" = "$NODE_IP" ]; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} DNS XHTTP ${x_dom} -> ${xr_ip} (DNS-only, серое облако — верно для XHTTP Reality)"
        elif [ -n "$xr_ip" ]; then
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} DNS XHTTP ${x_dom} -> ${xr_ip} (отличается от IP ноды ${NODE_IP}; включите серое облако DNS-only)"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} DNS XHTTP ${x_dom}: A-запись не найдена"
        fi
    fi

    local n_role
    n_role=$(get_saved_node_role)
    if [ "$n_role" = "relay" ]; then
        local r_ex_addr="" r_ex_port="443"
        if [ -f "$API_STATE_FILE" ]; then
            r_ex_addr=$(grep -E '^RELAY_EXIT_ADDRESS=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || true)
            r_ex_port=$(grep -E '^RELAY_EXIT_PORT=' "$API_STATE_FILE" 2>/dev/null | cut -d= -f2- | tr -d '[:space:]"'\''' || echo "443")
        fi
        r_ex_addr="${r_ex_addr:-${RELAY_EXIT_ADDRESS:-}}"
        r_ex_port="${r_ex_port:-443}"
        if [ -n "$r_ex_addr" ]; then
            if timeout 4 bash -c "</dev/tcp/${r_ex_addr}/${r_ex_port}" 2>/dev/null; then
                box_row "${GREEN}${BOLD}[ PASS ]${NC} Каскад РФ-мост -> Зарубежная нода (${r_ex_addr}:${r_ex_port}): TCP доступен"
            else
                box_row "${RED}${BOLD}[ FAIL ]${NC} Каскад РФ-мост -> Зарубежная нода (${r_ex_addr}:${r_ex_port}): порт НЕ доступен"
            fi
        fi
        local yt_direct_probe=""
        yt_direct_probe=$(curl -sS -I --tlsv1.3 --connect-timeout 4 --max-time 6 "https://www.youtube.com" 2>/dev/null | head -1 | tr -d '\r' || true)
        if echo "$yt_direct_probe" | grep -qE "HTTP/(2|1\.1) (200|301|302)"; then
            box_row "${GREEN}${BOLD}[ PASS ]${NC} Прямой YouTube с РФ-моста (без рекламы): ${yt_direct_probe}"
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} Прямой YouTube с РФ-моста: ${yt_direct_probe:-таймаут (возможен ТСПУ хостера)}"
        fi
        box_row "${CYAN}${BOLD}[ INFO ]${NC} Режим Relay: WARP для Gemini/ИИ работает на зарубежной выходной ноде"
    else
        local w_port="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"
        if is_container_running "$WARP_CONTAINER_NAME"; then
            local w_trace=""
            w_trace=$(curl -fsSL --socks5-hostname "127.0.0.1:${w_port}" --connect-timeout 6 --max-time 10 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
            if echo "$w_trace" | grep -qE '^warp=(on|plus)'; then
                local w_ip w_colo
                w_ip=$(echo "$w_trace" | awk -F= '/^ip=/{print $2; exit}')
                w_colo=$(echo "$w_trace" | awk -F= '/^colo=/{print $2; exit}')
                box_row "${GREEN}${BOLD}[ PASS ]${NC} Cloudflare WARP SOCKS5 (127.0.0.1:${w_port}): warp=on (IP: ${w_ip:-?}, DC: ${w_colo:-?})"
            else
                box_row "${RED}${BOLD}[ FAIL ]${NC} Контейнер ${WARP_CONTAINER_NAME} запущен, но SOCKS5 127.0.0.1:${w_port} не отвечает warp=on (node-mgr logs warp)"
            fi
        else
            box_row "${YELLOW}${BOLD}[ WARN ]${NC} Cloudflare WARP SOCKS5 (${WARP_CONTAINER_NAME}) не запущен (запустите: node-mgr warp)"
        fi
    fi
    box_bottom
    echo
}

# ═══════════════════════════════════════════════════════════════════
#  ПЕРВИЧНАЯ ДИАГНОСТИКА VPS (PRECHECK) — ПОДОЙДЁТ ЛИ СЕРВЕР
# ═══════════════════════════════════════════════════════════════════
run_precheck() {
    _init_env
    print_header "PRECHECK — ПЕРВИЧНАЯ ДИАГНОСТИКА VPS"
    log_info "Проверка железа, ядра, IP-репутации и связности (только чтение, ~5–8 сек)..."

    local tmp_dir
    tmp_dir=$(mktemp -d)
    trap 'rm -rf "$tmp_dir"' RETURN

    local os_pretty="unknown" virt="unknown" cpu_cores=1 ram_mb=0 disk_free_gb=0
    local tcp_cc="unknown" cake_avail="no" cpu_psi="0.00" port443_busy="no" docker_ok="no"
    os_pretty=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null || echo "${OS:-Linux}")
    virt=$(detect_virt 2>/dev/null || echo "unknown")
    cpu_cores=$(nproc 2>/dev/null || echo 1)
    ram_mb=$(awk '/^MemTotal:/{printf "%d", $2/1024; exit}' /proc/meminfo 2>/dev/null || echo 0)
    disk_free_gb=$(df -BG / 2>/dev/null | awk 'NR==2{gsub(/G/,"",$4); printf "%d", $4}')
    [ -z "$disk_free_gb" ] && disk_free_gb=0
    tcp_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
    if modinfo sch_cake >/dev/null 2>&1 || grep -q '^sch_cake ' /proc/modules 2>/dev/null; then
        cake_avail="yes"
    fi
    if [ -r /proc/pressure/cpu ]; then
        cpu_psi=$(awk '/^some /{for(i=1;i<=NF;i++) if($i~/^avg10=/){split($i,a,"="); print a[2]; exit}}' /proc/pressure/cpu 2>/dev/null || echo "0.00")
    fi
    if ss -tlnH 'sport = :443' 2>/dev/null | grep -q .; then
        port443_busy="yes"
    fi
    command -v docker >/dev/null 2>&1 && docker_ok="yes"

    local ip="${NODE_IP:-}"
    if [ -z "$ip" ] || [ "$ip" = "127.0.0.1" ]; then
        ip=$(curl -4 -fsS --max-time 4 https://api.ipify.org 2>/dev/null || true)
    fi

    # Параллельный сбор IP-информации и репутации
    curl -4 -fsS --max-time 6 "https://ipinfo.io/json" > "$tmp_dir/ipinfo.json" 2>/dev/null &
    curl -4 -fsS --max-time 6 "http://ip-api.com/json?fields=status,countryCode,isp,as,proxy,hosting,mobile,query" > "$tmp_dir/ipapi.json" 2>/dev/null &
    if [ -n "$ip" ]; then
        curl -4 -fsS --max-time 6 "https://proxycheck.io/v2/${ip}?vpn=1&asn=1&risk=1" > "$tmp_dir/proxycheck.json" 2>/dev/null &
        curl -4 -fsS --max-time 7 -A "Mozilla/5.0" "https://scamalytics.com/ip/${ip}" > "$tmp_dir/scam.html" 2>/dev/null &
    fi
    wait

    local country="??" asn_org="unknown" isp="unknown" is_hosting="?" is_proxy="?" scam_score="-1" pc_risk="-1" pc_proxy="?"
    if command -v python3 >/dev/null 2>&1; then
        eval "$(python3 - "$tmp_dir" "$ip" <<'PYEOF'
import json, os, re, shlex, sys

d, ip = sys.argv[1], sys.argv[2]
def read_json(name):
    p = os.path.join(d, name)
    if not os.path.exists(p): return {}
    try:
        with open(p, 'r', encoding='utf-8', errors='ignore') as f: return json.load(f)
    except Exception: return {}

ii = read_json('ipinfo.json')
ia = read_json('ipapi.json')
pc = read_json('proxycheck.json')

if not ip:
    ip = ii.get('ip') or ia.get('query') or ''
country = ii.get('country') or ia.get('countryCode') or '??'
asn_org = ii.get('org') or ia.get('as') or 'unknown'
isp = ia.get('isp') or ii.get('org') or 'unknown'
is_hosting = 'yes' if ia.get('hosting') else ('no' if ia.get('status') == 'success' else '?')
is_proxy = 'yes' if ia.get('proxy') else ('no' if ia.get('status') == 'success' else '?')

pc_node = pc.get(ip, {}) if isinstance(pc, dict) and ip else {}
pc_risk = str(pc_node.get('risk', -1))
pc_proxy = str(pc_node.get('proxy', '?'))

scam_score = '-1'
scam_p = os.path.join(d, 'scam.html')
if os.path.exists(scam_p):
    with open(scam_p, 'r', encoding='utf-8', errors='ignore') as f:
        txt = f.read()
    m = re.search(r'"score"\s*:\s*"?(\d+)"?', txt) or re.search(r'Fraud Score:\s*(\d+)', txt)
    if m:
        scam_score = m.group(1)

for k, v in [('ip', ip), ('country', country), ('asn_org', asn_org), ('isp', isp),
             ('is_hosting', is_hosting), ('is_proxy', is_proxy),
             ('pc_risk', pc_risk), ('pc_proxy', pc_proxy), ('scam_score', scam_score)]:
    print(f"{k}={shlex.quote(str(v))}")
PYEOF
)"
    fi

    local role_guess="EXIT (Зарубежная Exit-нода)"
    [ "$country" = "RU" ] && role_guess="BRIDGE (Российский мост)"

    # Сетевые проверки в зависимости от роли (RU-мост vs Зарубежная Exit-нода)
    local eu_ok=0 eu_fail=0 eu_summary="" yt_http="000" cf_tcp="no"
    local yt_gl="?" yt_ggc="?" gem_http="000" gpt_http="000" cf_colo="?" cf_loc="?"

    if [ "$country" = "RU" ]; then
        local -a hosts=(
            "Hetzner_FSN1|https://fsn1-speed.hetzner.com/100MB.bin"
            "DO_FRA1|https://speedtest-fra1.digitalocean.com/10mb.test"
            "Linode_FRA|https://speedtest.frankfurt.linode.com/100MB-frankfurt.bin"
            "OVH_EU|https://proof.ovh.net/files/10Mb.dat"
        )
        local idx=0 entry hname hurl
        for entry in "${hosts[@]}"; do
            hname="${entry%%|*}"
            hurl="${entry#*|}"
            curl -4 -sS -o /dev/null --max-time 6 -r 0-131071 \
                -w "${hname}|%{http_code}|%{time_total}|%{speed_download}\n" "$hurl" > "$tmp_dir/eu_${idx}.txt" 2>/dev/null &
            idx=$((idx + 1))
        done
        curl -4 -sS -o /dev/null --max-time 5 -w '%{http_code}' "https://www.youtube.com/" > "$tmp_dir/yt_ru.txt" 2>/dev/null &
        (timeout 3 bash -c 'echo >/dev/tcp/1.1.1.1/443' >/dev/null 2>&1 && echo "yes" || echo "no") > "$tmp_dir/cf_tcp.txt" &
        wait

        yt_http=$(cat "$tmp_dir/yt_ru.txt" 2>/dev/null || echo "000")
        cf_tcp=$(cat "$tmp_dir/cf_tcp.txt" 2>/dev/null || echo "no")

        local line code ttot spd kbps
        for idx in 0 1 2 3; do
            line=$(cat "$tmp_dir/eu_${idx}.txt" 2>/dev/null || true)
            hname="${line%%|*}"
            [ -z "$hname" ] && continue
            IFS='|' read -r _ code ttot spd <<<"$line"
            if [[ "$code" =~ ^(200|206)$ ]]; then
                eu_ok=$((eu_ok + 1))
                kbps=$(awk -v s="${spd:-0}" 'BEGIN{printf "%.0f", s/1024}')
                eu_summary+="${hname}(${kbps}KB/s) "
            else
                eu_fail=$((eu_fail + 1))
                eu_summary+="${hname}(ERR:${code:-000}) "
            fi
        done
    else
        curl -4 -sS --max-time 6 -A "Mozilla/5.0" "https://www.youtube.com/" > "$tmp_dir/yt.html" 2>/dev/null &
        curl -4 -sS --max-time 5 "https://redirector.googlevideo.com/report_mapping?di=no" > "$tmp_dir/ggc.txt" 2>/dev/null &
        curl -4 -sS -o /dev/null --max-time 6 -w '%{http_code}' -A "Mozilla/5.0" "https://gemini.google.com/app" > "$tmp_dir/gem.txt" 2>/dev/null &
        curl -4 -sS -o /dev/null --max-time 6 -w '%{http_code}' -A "Mozilla/5.0" "https://chatgpt.com/cdn-cgi/trace" > "$tmp_dir/gpt.txt" 2>/dev/null &
        curl -4 -sS --max-time 5 "https://www.cloudflare.com/cdn-cgi/trace" > "$tmp_dir/cf.txt" 2>/dev/null &
        wait

        yt_gl=$(grep -o '"INNERTUBE_CONTEXT_GL":"[A-Z]*"' "$tmp_dir/yt.html" 2>/dev/null | head -n1 | cut -d'"' -f4 || true)
        [ -z "$yt_gl" ] && yt_gl="?"
        yt_ggc=$(sed -n 's/.*=> *\([^ ]*\).*/\1/p' "$tmp_dir/ggc.txt" 2>/dev/null | head -n1 || true)
        [ -z "$yt_ggc" ] && yt_ggc="?"
        gem_http=$(cat "$tmp_dir/gem.txt" 2>/dev/null || echo "000")
        gpt_http=$(cat "$tmp_dir/gpt.txt" 2>/dev/null || echo "000")
        cf_colo=$(awk -F= '/^colo=/{print $2; exit}' "$tmp_dir/cf.txt" 2>/dev/null || echo "?")
        cf_loc=$(awk -F= '/^loc=/{print $2; exit}' "$tmp_dir/cf.txt" 2>/dev/null || echo "?")
    fi

    # ── Оценка пригодности (Blockers & Warnings) ──
    local -a blockers=() warnings=()
    case "$virt" in
        openvz|virtuozzo) blockers+=("Виртуализация ${virt}: нет полноценного ядра/Docker/nftables/BBR") ;;
        lxc)              warnings+=("Виртуализация LXC: возможны ограничения ядра на nftables и sch_cake/BBR") ;;
    esac
    if [ "${ram_mb:-0}" -lt 450 ]; then
        blockers+=("Слишком мало RAM (${ram_mb} МБ < 512 МБ): Xray + Caddy + Docker будут падать по OOM")
    elif [ "${ram_mb:-0}" -lt 900 ]; then
        warnings+=("RAM ${ram_mb} МБ (< 1 ГБ): хватит для Xray+Caddy, но без мониторинга/тяжёлых правил")
    fi
    if [ "${disk_free_gb:-0}" -lt 3 ]; then
        blockers+=("Мало свободного места на / (${disk_free_gb} ГБ < 3 ГБ)")
    elif [ "${disk_free_gb:-0}" -lt 6 ]; then
        warnings+=("Свободно всего ${disk_free_gb} ГБ на / (желательно >= 8 ГБ с учётом Docker-логов)")
    fi
    if awk -v p="${cpu_psi:-0}" 'BEGIN{exit !(p+0 > 15.0)}'; then
        warnings+=("Высокий CPU contention (PSI avg10=${cpu_psi}%): возможен сильный overselling у хостера")
    fi
    if [ "$port443_busy" = "yes" ] && ! pgrep -x caddy >/dev/null 2>&1; then
        warnings+=("Порт 443/tcp уже занят другим процессом (не Caddy) — потребуется освободить")
    fi

    if [ "$country" = "RU" ]; then
        if [ "$eu_ok" -eq 0 ]; then
            blockers+=("Нет связи ни с одним из 4 тестовых EU-хостингов (жёсткий фильтр или нет IPv4)")
        elif [ "$eu_fail" -ge 2 ]; then
            warnings+=("Проблемы со связностью до ${eu_fail}/4 EU-хостингов (ТСПУ/слабый аплинк)")
        fi
        [ "$cf_tcp" != "yes" ] && warnings+=("TCP :443 до 1.1.1.1 не проходит — возможна блокировка зарубежного 443")
    else
        if [ "$scam_score" -ge 75 ] 2>/dev/null || [ "$pc_risk" -ge 75 ] 2>/dev/null; then
            warnings+=("Высокий Fraud Score (Scamalytics=${scam_score}, Risk=${pc_risk}) — частые капчи/баны Cloudflare/Google")
        elif [ "$scam_score" -ge 40 ] 2>/dev/null || [ "$pc_risk" -ge 40 ] 2>/dev/null; then
            warnings+=("Средний Fraud Score (Scamalytics=${scam_score}, Risk=${pc_risk}) — возможны редкие капчи")
        fi
        if [ "$yt_gl" = "RU" ]; then
            warnings+=("YouTube определяет IP как RU (GL=RU) — для YouTube без рекламы/блокировок понадобится WARP")
        fi
        if [ "$gem_http" != "200" ] && [ "$gem_http" != "302" ]; then
            warnings+=("Gemini вернул HTTP ${gem_http} — может потребоваться WARP/маршрутизация")
        fi
    fi

    # ── Вывод отчёта ──
    box_top "PRECHECK — ЖЕЛЕЗО И СИСТЕМА"
    box_kv "IP / Страна"     "${ip:-?} (${country}) -> ${role_guess}"
    box_kv "ASN / ISP"       "${asn_org} | ${isp}"
    box_kv "ОС / Виртуал."   "${os_pretty} | ${virt}"
    box_kv "CPU / RAM / Disk" "${cpu_cores} vCPU | ${ram_mb} MB RAM | ${disk_free_gb} GB free"
    box_kv "Ядро / Сеть"     "TCP=${tcp_cc} | sch_cake=${cake_avail} | PSI_cpu=${cpu_psi}% | :443_busy=${port443_busy}"
    box_kv "Репутация IP"    "Scam=${scam_score}/100 | ProxyCheck=${pc_risk}/100 (proxy=${pc_proxy}) | Hosting=${is_hosting}"
    if [ "$country" = "RU" ]; then
        box_kv "EU-связность" "${eu_ok}/4 OK — ${eu_summary:-n/a}"
        box_kv "РФ-фильтры"   "YouTube HTTP=${yt_http} | TCP 1.1.1.1:443=${cf_tcp}"
    else
        box_kv "Сервисы (Exit)" "YouTube GL=${yt_gl} (GGC=${yt_ggc}) | Gemini=${gem_http} | ChatGPT=${gpt_http}"
        box_kv "Cloudflare Edge" "colo=${cf_colo} | loc=${cf_loc}"
    fi
    box_bottom
    echo

    box_top "ИТОГОВЫЙ ВЕРДИКТ"
    if [ "${#blockers[@]}" -gt 0 ]; then
        box_row "${RED}${BOLD}❌ НЕ ПОДОЙДЁТ${NC} — обнаружены критические проблемы:"
        local b
        for b in "${blockers[@]}"; do
            box_row "  ${RED}•${NC} ${b}"
        done
        if [ "${#warnings[@]}" -gt 0 ]; then
            local w
            for w in "${warnings[@]}"; do
                box_row "  ${YELLOW}•${NC} ${w}"
            done
        fi
    elif [ "${#warnings[@]}" -gt 0 ]; then
        box_row "${YELLOW}${BOLD}⚠️  ПОДОЙДЁТ С ОГОВОРКАМИ${NC} (${role_guess}):"
        local w
        for w in "${warnings[@]}"; do
            box_row "  ${YELLOW}•${NC} ${w}"
        done
        box_row "  ${DIM}Совет: проверь замечания выше или запускай node-mgr auto-deploy / install${NC}"
    else
        box_row "${GREEN}${BOLD}✅ ПОДОЙДЁТ ИДЕАЛЬНО${NC} (${role_guess})"
        if [ "$country" = "RU" ]; then
            box_row "  ${DIM}Следующий шаг: node-mgr install -> [8] Настроить RU Bridge (HAProxy) + Shield${NC}"
        else
            box_row "  ${DIM}Следующий шаг: node-mgr auto-deploy (или node-mgr install -> [1])${NC}"
        fi
    fi
    box_row "  ${DIM}Полный аудит (saveksme/multitest) + авто-вердикт: node-mgr multitest${NC}"
    box_bottom
    echo
}

# ═══════════════════════════════════════════════════════════════════
#  ЕДИНЫЙ МУЛЬТИТЕСТ VPS (saveksme/multitest) + АВТО-ВЕРДИКТ
# ═══════════════════════════════════════════════════════════════════
MULTITEST_BIN="/usr/local/bin/multitest"
MULTITEST_URL="https://raw.githubusercontent.com/saveksme/multitest/master/multitest.sh"

_ensure_multitest() {
    local force="${1:-}"
    if ! command -v curl >/dev/null 2>&1; then
        log_error "Не найдена утилита 'curl'. Установите: apt-get install -y curl"
        return 1
    fi
    if [ "$force" = "force" ] || [ ! -x "$MULTITEST_BIN" ]; then
        log_info "Загрузка saveksme/multitest в ${MULTITEST_BIN}..."
        local tmp_mt
        tmp_mt=$(mktemp)
        if ! curl -fsSL --max-time 25 "$MULTITEST_URL" -o "$tmp_mt"; then
            rm -f "$tmp_mt"
            log_error "Не удалось скачать saveksme/multitest (${MULTITEST_URL})."
            return 1
        fi
        local first_line
        first_line=$(head -n1 "$tmp_mt" 2>/dev/null || true)
        if [ ! -s "$tmp_mt" ] || [[ "$first_line" != "#!"* ]]; then
            rm -f "$tmp_mt"
            log_error "Скачанный файл не является валидным скриптом."
            return 1
        fi
        install -m 0755 "$tmp_mt" "$MULTITEST_BIN"
        rm -f "$tmp_mt"
        log_success "Установлен: ${MULTITEST_BIN}"
    fi
}

_find_latest_multitest_summary() {
    local since_epoch="${1:-0}"
    python3 - "$since_epoch" "${MT_SUMMARY_ROOT:-/tmp}" <<'PYEOF'
import glob, os, sys
since = int(sys.argv[1] or 0)
roots = ["/tmp"]
extra = sys.argv[2]
if extra and extra not in roots:
    roots.append(extra)
cands = []
for r in roots:
    for p in glob.glob(os.path.join(r, "multitest-summary-*", "summary.txt")):
        if os.path.isfile(p) and os.path.getsize(p) > 0:
            mt = os.path.getmtime(p)
            if since <= 0 or mt >= since - 2:
                cands.append((mt, p))
if cands:
    cands.sort(reverse=True)
    print(cands[0][1])
PYEOF
}

analyze_multitest_summary() {
    local summary_path="${1:-}"
    if [ -z "$summary_path" ]; then
        summary_path=$(_find_latest_multitest_summary 0)
    fi
    if [ -z "$summary_path" ] || [ ! -s "$summary_path" ]; then
        log_warning "Отчёт Multitest (summary.txt) не найден — запустите 'node-mgr multitest' и прогоните пункт [13] Мультитест."
        return 1
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        log_error "Требуется python3 для разбора summary.txt."
        return 1
    fi

    local parsed_env py_tmp
    py_tmp=$(mktemp)
    cat <<'PYEOF' > "$py_tmp"
import os, re, shlex, sys

path = sys.argv[1]
sys_info = {}
tests = {}
metrics = {}
bests = {}
svcs = {}

with open(path, "r", encoding="utf-8", errors="ignore") as f:
    for raw in f:
        line = raw.rstrip("\r\n")
        if not line:
            continue
        parts = line.split("\x1f")
        kind = parts[0]
        if kind == "sys" and len(parts) >= 3:
            sys_info[parts[1]] = parts[2]
        elif kind == "test" and len(parts) >= 5:
            tests[parts[1]] = {"status": parts[2], "key": parts[3], "has": parts[4]}
        elif kind == "metric" and len(parts) >= 4:
            metrics.setdefault(parts[1], []).append((parts[2], parts[3]))
        elif kind == "best" and len(parts) >= 5:
            bests[parts[1]] = {"val": parts[2], "city": parts[3], "dir": parts[4]}
        elif kind == "svc" and len(parts) >= 5:
            svcs.setdefault(parts[1], []).append((parts[2], parts[3], parts[4]))

def parse_size_mb(s):
    if not s:
        return None
    m = re.findall(r"(\d+(?:[.,]\d+)?)\s*(TB|TiB|GB|GiB|MB|MiB|T|G|M)?", s, re.I)
    if not m:
        return None
    vals = []
    for num_s, unit in m:
        v = float(num_s.replace(",", "."))
        u = (unit or "").upper()
        if u in ("TB", "TIB", "T"):
            v *= 1024 * 1024
        elif u in ("GB", "GIB", "G"):
            v *= 1024
        elif u in ("",):
            if v <= 128:
                v *= 1024
        vals.append(v)
    return vals[0] if vals else None

def parse_disk_gb(s):
    if not s:
        return None
    m = re.findall(r"(\d+(?:[.,]\d+)?)\s*(TB|TiB|GB|GiB|MB|MiB|T|G|M)?", s, re.I)
    if not m:
        return None
    vals = []
    for num_s, unit in m:
        v = float(num_s.replace(",", "."))
        u = (unit or "GB").upper()
        if u in ("TB", "TIB", "T"):
            v *= 1024
        elif u in ("MB", "MIB", "M"):
            v /= 1024.0
        vals.append(v)
    if not vals:
        return None
    return vals[0] if "free" in s.lower() else max(vals)

def parse_speed_mbps(s):
    if not s:
        return None
    m = re.search(r"(\d+(?:[.,]\d+)?)\s*(Gbit/s|Gbps|Mbit/s|Mbps|Kbit/s|Kbps|GB/s|MB/s|KB/s)?", s, re.I)
    if not m:
        return None
    v = float(m.group(1).replace(",", "."))
    u = (m.group(2) or "Mbps").lower()
    if u in ("gbit/s", "gbps"):
        v *= 1000.0
    elif u in ("kbit/s", "kbps"):
        v /= 1000.0
    elif u == "gb/s":
        v *= 8000.0
    elif u == "mb/s":
        v *= 8.0
    elif u == "kb/s":
        v *= 0.008
    return v

country = (sys_info.get("country") or "??").strip().upper()
is_ru = (country == "RU")
role_guess = "BRIDGE (Российский мост)" if is_ru else "EXIT (Зарубежная Exit-нода)"

blockers = []
warnings = []
recs = []

virt = (sys_info.get("virt") or "unknown").strip()
vlow = virt.lower()
if any(x in vlow for x in ("openvz", "virtuozzo")):
    blockers.append(f"Виртуализация {virt}: нет полноценного ядра/Docker/nftables/BBR")
elif "lxc" in vlow:
    warnings.append("Виртуализация LXC: возможны ограничения ядра на nftables и sch_cake/BBR")

ram_mb = parse_size_mb(sys_info.get("ram", ""))
if ram_mb is not None:
    if ram_mb < 450:
        blockers.append(f"Слишком мало RAM ({ram_mb:.0f} МБ < 512 МБ): Xray + Caddy + Docker будут падать по OOM")
    elif ram_mb < 900:
        warnings.append(f"RAM {ram_mb:.0f} МБ (< 1 ГБ): хватит для Xray+Caddy, но без мониторинга/тяжёлых правил")

disk_gb = parse_disk_gb(sys_info.get("disk", ""))
if disk_gb is not None:
    if disk_gb < 3.0:
        blockers.append(f"Мало места на диске ({disk_gb:.1f} ГБ < 3 ГБ)")
    elif disk_gb < 6.0:
        warnings.append(f"Мало места на диске ({disk_gb:.1f} ГБ < 6 ГБ — следите за логами Docker)")

# CPU sysbench
cpu_evs = None
cpu_candidates = []
if "sysbench_cpu" in tests and tests["sysbench_cpu"]["key"]:
    cpu_candidates.append(tests["sysbench_cpu"]["key"])
for _, val in metrics.get("sysbench_cpu", []):
    cpu_candidates.append(val)
for c in cpu_candidates:
    m = re.search(r"(\d+(?:[.,]\d+)?)", c)
    if m:
        cpu_evs = float(m.group(1).replace(",", "."))
        break
if cpu_evs is not None and cpu_evs < 400.0:
    warnings.append(f"Слабый/перегруженный CPU по sysbench ({cpu_evs:.0f} ev/s < 400) — возможны просадки под Reality")

# Speed (iperf3_ru & bench_sh)
iperf_best = bests.get("iperf3_ru", {})
iperf_mbps = parse_speed_mbps(iperf_best.get("val", ""))
if iperf_mbps is not None:
    if iperf_mbps < 50.0:
        blockers.append(f"Критически низкая скорость до РФ по iPerf3 ({iperf_mbps:.0f} Мбит/с < 50)")
    elif iperf_mbps < 200.0:
        warnings.append(f"Невысокая скорость до РФ по iPerf3 ({iperf_mbps:.0f} Мбит/с < 200)")

bench_best = bests.get("bench_sh", {})
bench_mbps = parse_speed_mbps(bench_best.get("val", ""))
if bench_mbps is not None and bench_mbps < 100.0:
    warnings.append(f"Слабый зарубежный канал по bench.sh ({bench_mbps:.0f} Мбит/с < 100)")

# ТСПУ / RU reachability (tspu_check)
tspu_rows = svcs.get("tspu_check", [])
tspu_ok = sum(1 for _, st, _ in tspu_rows if st == "ok")
tspu_tot = sum(1 for _, st, _ in tspu_rows if st in ("ok", "warn", "bad"))
tspu_pct = None
if tspu_tot > 0:
    tspu_pct = int(round(tspu_ok * 100.0 / tspu_tot))
elif "tspu_check" in tests:
    m = re.search(r"(\d+)\s*%", tests["tspu_check"]["key"])
    if m:
        tspu_pct = int(m.group(1))

if not is_ru and tspu_pct is not None:
    if tspu_pct == 0:
        warnings.append("IP/порт заблокирован из РФ по ТСПУ (0% доступно) — сервер подойдёт ТОЛЬКО за РФ-мостом")
        recs.append("Подключайте только за РФ-мостом (Relay), прямой доступ из РФ не пройдёт.")
    elif tspu_pct < 60:
        warnings.append(f"Частичная блокировка ТСПУ из РФ ({tspu_pct}%) — рекомендуется работа через РФ-мост")
        recs.append("Рекомендуется поставить за РФ-мост для стабильного подключения.")

# Geoblocks & AI / YouTube & DPI
ai_bad = []
ai_re = re.compile(r"(youtube|googlevideo|google|gemini|chatgpt|openai|claude|anthropic|perplexity|copilot)", re.I)
for tid in ("ip_check_place", "censorcheck_geoblock", "censorcheck_tlab"):
    for name, st, _ in svcs.get(tid, []):
        if st == "bad" and ai_re.search(name) and name not in ai_bad:
            ai_bad.append(name)

ip_reg_key = tests.get("ip_region", {}).get("key", "")
ip_reg_ru = bool(re.search(r"(^|[\s,/|])RU($|[\s,/|])|Russia|Россия", ip_reg_key, re.I))

if not is_ru:
    if ai_bad or ip_reg_ru:
        parts_msg = []
        if ai_bad:
            parts_msg.append(", ".join(ai_bad[:5]))
        if ip_reg_ru:
            parts_msg.append("ip_region=RU")
        warnings.append(f"Ограничен доступ к сервисам ({'; '.join(parts_msg)}) — потребуется WARP или доп. маршрутизация")
        recs.append("Включите локальный WARP (CFG_ENABLE_WARP=y) для ИИ/YouTube без рекламы.")
else:
    dpi_rows = svcs.get("censorcheck_dpi", [])
    dpi_bad = sum(1 for _, st, _ in dpi_rows if st == "bad")
    dpi_tot = sum(1 for _, st, _ in dpi_rows if st in ("ok", "warn", "bad"))
    if dpi_tot > 0 and dpi_bad > 0 and dpi_bad * 2 >= dpi_tot:
        warnings.append(f"Жёсткий DPI/ТСПУ на площадке РФ-моста (bad: {dpi_bad}/{dpi_tot})")

# IPQuality
ipq_rows = svcs.get("ip_quality", [])
ipq_bad = sum(1 for _, st, _ in ipq_rows if st == "bad")
ipq_warn = sum(1 for _, st, _ in ipq_rows if st == "warn")
if (not is_ru and ipq_bad >= 1) or ipq_bad >= 2:
    warnings.append(f"Замечания по чистоте IP (IPQuality: bad={ipq_bad}, warn={ipq_warn}) — возможны капчи Cloudflare/Google")

ok_tests = [tid for tid, d in tests.items() if d["status"] == "ok"]
err_tests = [tid for tid, d in tests.items() if d["status"] == "err"]

speed_str_parts = []
if iperf_best:
    speed_str_parts.append(f"iPerf3 РФ: {iperf_best['val']} ({iperf_best['city']})")
if bench_best:
    speed_str_parts.append(f"bench.sh: {bench_best['val']} ({bench_best['city']})")
if cpu_evs is not None:
    speed_str_parts.append(f"Sysbench CPU: {cpu_evs:.0f} ev/s")

svc_parts = []
if tspu_pct is not None:
    svc_parts.append(f"ТСПУ: {tspu_pct}%" + (f" ({tspu_ok}/{tspu_tot})" if tspu_tot else ""))
if ipq_rows:
    svc_parts.append(f"IPQuality: bad={ipq_bad}, warn={ipq_warn}")
if ai_bad:
    svc_parts.append(f"AI/YT blocked: {len(ai_bad)}")
elif any(tid in svcs for tid in ("ip_check_place", "censorcheck_geoblock", "censorcheck_tlab")):
    svc_parts.append("AI/YT: OK")

if not recs:
    if is_ru:
        recs.append("Следующий шаг: node-mgr install -> [8] Настроить RU Bridge (HAProxy) + Shield.")
    else:
        recs.append("Следующий шаг: node-mgr auto-deploy (или node-mgr install -> [1]).")

out = {
    "MT_FILE": path,
    "MT_LOC": f"{sys_info.get('country', '??')} / {sys_info.get('city', '—')} | {sys_info.get('asn', '—')}",
    "MT_ROLE": role_guess,
    "MT_HW": f"{sys_info.get('cores', '?')} vCPU | {sys_info.get('ram', '?')} RAM | {sys_info.get('disk', '?')} Disk | {virt}",
    "MT_KERNEL": f"{sys_info.get('os', '?')} | {sys_info.get('kernel', '?')} | CC={sys_info.get('cc', '?')} | {sys_info.get('qdisc', '?')}",
    "MT_TESTS": f"OK: {len(ok_tests)}, ERR: {len(err_tests)}" + (f" ({', '.join(ok_tests[:6])}{'...' if len(ok_tests)>6 else ''})" if ok_tests else ""),
    "MT_SPEED": " | ".join(speed_str_parts) if speed_str_parts else "нет данных (прогоните iPerf3/bench.sh/sysbench)",
    "MT_SVCS": " | ".join(svc_parts) if svc_parts else "нет данных (прогоните ТСПУ/IPQuality/IP Check Place)",
    "MT_BLOCKERS": "\n".join(blockers),
    "MT_WARNINGS": "\n".join(warnings),
    "MT_REC": " ".join(recs),
}
for k, v in out.items():
    print(f"{k}={shlex.quote(v)}")
PYEOF
    parsed_env=$(python3 "$py_tmp" "$summary_path") || {
        rm -f "$py_tmp"
        log_error "Ошибка разбора ${summary_path}."
        return 1
    }
    rm -f "$py_tmp"

    eval "$parsed_env"

    box_top "MULTITEST — СВОДКА ИЗ ОТЧЁТА"
    box_kv "Отчёт"       "$MT_FILE"
    box_kv "Локация/ASN" "${MT_LOC} -> ${MT_ROLE}"
    box_kv "Железо"      "$MT_HW"
    box_kv "ОС / Ядро"   "$MT_KERNEL"
    box_kv "Тесты"       "$MT_TESTS"
    box_kv "Скорость/CPU" "$MT_SPEED"
    box_kv "Сеть/Репут." "$MT_SVCS"
    box_bottom
    echo

    box_top "ИТОГОВЫЙ ВЕРДИКТ ПО MULTITEST"
    if [ -n "${MT_BLOCKERS:-}" ]; then
        box_row "${RED}${BOLD}❌ НЕ ПОДОЙДЁТ${NC} — критические проблемы (${MT_ROLE}):"
        while IFS= read -r b; do
            [ -n "$b" ] && box_row "  ${RED}•${NC} ${b}"
        done <<< "$MT_BLOCKERS"
        if [ -n "${MT_WARNINGS:-}" ]; then
            while IFS= read -r w; do
                [ -n "$w" ] && box_row "  ${YELLOW}•${NC} ${w}"
            done <<< "$MT_WARNINGS"
        fi
    elif [ -n "${MT_WARNINGS:-}" ]; then
        box_row "${YELLOW}${BOLD}⚠️  ПОДОЙДЁТ С ОГОВОРКАМИ${NC} (${MT_ROLE}):"
        while IFS= read -r w; do
            [ -n "$w" ] && box_row "  ${YELLOW}•${NC} ${w}"
        done <<< "$MT_WARNINGS"
        box_row "  ${DIM}${MT_REC}${NC}"
    else
        box_row "${GREEN}${BOLD}✅ ПОДОЙДЁТ ИДЕАЛЬНО${NC} (${MT_ROLE})"
        box_row "  ${DIM}${MT_REC}${NC}"
    fi
    box_bottom
    echo
}

run_multitest() {
    local subcmd="${1:-run}"
    local arg="${2:-}"
    case "$subcmd" in
        run|"")
            _ensure_multitest || return 1
            local start_ts latest
            start_ts=$(date +%s)
            MT_SUMMARY_ROOT="/tmp" "$MULTITEST_BIN" || true
            latest=$(_find_latest_multitest_summary "$start_ts")
            if [ -n "$latest" ] && [ -s "$latest" ]; then
                echo
                analyze_multitest_summary "$latest"
            else
                echo
                log_info "Отчёт summary.txt не создан (выберите пункт [13] Мультитест внутри multitest, затем: node-mgr multitest verdict)."
            fi
            ;;
        verdict|analyze)
            analyze_multitest_summary "$arg"
            ;;
        pair)
            _ensure_multitest || return 1
            if [ -n "$arg" ]; then
                "$MULTITEST_BIN" --pair "$arg"
            else
                "$MULTITEST_BIN" --pair
            fi
            ;;
        install|update)
            _ensure_multitest force
            ;;
        -h|--help|help)
            echo "Использование: node-mgr multitest [КОМАНДА]"
            echo "  run (по умолч.) — установить/запустить saveksme/multitest и сразу вывести вердикт"
            echo "  verdict [FILE]  — разобрать последний (или указанный) summary.txt и выдать вердикт"
            echo "  pair [CODE]     — привязать сервер к Telegram-боту @multitestus_bot"
            echo "  install         — установить или обновить /usr/local/bin/multitest"
            ;;
        *)
            log_error "Неизвестная подкоманда multitest: $subcmd (используйте: node-mgr multitest --help)"
            return 2
            ;;
    esac
}

# ═══════════════════════════════════════════════════════════════════
#  ДИАГНОСТИКА СЕТИ И БЕЗОПАСНОСТИ (CENSOR, GEO, IPQUALITY, DOCTOR)
# ═══════════════════════════════════════════════════════════════════
run_censorcheck() {
    _init_env
    print_header "CENSORCHECK — ДИАГНОСТИКА ТСПУ / DPI И ОБРЫВА НА 16 КБ"

    local targets=("$@")
    local check_hosting=true
    if [ "${#targets[@]}" -gt 0 ] && [ "${targets[0]}" = "--no-hosting" ]; then
        check_hosting=false
        targets=("${targets[@]:1}")
    fi

    if [ "${#targets[@]}" -eq 0 ]; then
        targets=(youtube.com googlevideo.com instagram.com x.com discord.com openai.com gemini.google.com claude.ai github.com rutracker.org ntc.party)
    fi

    local c_ya c_vk
    c_ya=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 6 "https://ya.ru" 2>/dev/null || echo "000")
    c_vk=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 6 "https://vk.com" 2>/dev/null || echo "000")
    log_info "Контроль сети (ya.ru=${c_ya}, vk.com=${c_vk})"
    if [ "$c_ya" = "000" ] && [ "$c_vk" = "000" ]; then
        log_error "Недоступны даже ya.ru и vk.com — сломан сам выход в интернет/DNS на сервере."
        return 1
    fi

    local tmp_dir; tmp_dir=$(mktemp -d)
    log_info "Запуск параллельной проверки ${#targets[@]} доменов (DNS + HTTP + TLS + без SNI)..."
    local d
    for d in "${targets[@]}"; do
        (
            local sys_ip doh_ip http_c https_c nosni_c status
            sys_ip=$(getent ahostsv4 "$d" 2>/dev/null | awk '{print $1; exit}' || true)
            doh_ip=$(curl -fsS --max-time 5 -H 'accept: application/dns-json' "https://1.1.1.1/dns-query?name=${d}&type=A" 2>/dev/null | grep -oE '"data":"([0-9]{1,3}\.){3}[0-9]{1,3}"' | head -n1 | cut -d'"' -f4 || true)
            http_c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 6 "http://${d}/" 2>/dev/null || echo "000")
            https_c=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 6 "https://${d}/" 2>/dev/null || echo "000")
            if [ "$https_c" = "000" ] && [ -n "$doh_ip" ]; then
                nosni_c=$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 6 "https://${doh_ip}/" 2>/dev/null || echo "000")
            else
                nosni_c="-"
            fi

            if [[ "$https_c" =~ ^[234] ]]; then
                [ "$https_c" = "451" ] && status="${YELLOW}HTTP 451${NC}" || status="${GREEN}OK (${https_c})${NC}"
            elif [ -n "$sys_ip" ] && [ -n "$doh_ip" ] && [ "$sys_ip" != "$doh_ip" ] && [[ "$sys_ip" =~ ^(127\.|10\.|192\.168\.|172\.16\.) ]]; then
                status="${RED}DNS-подмена (${sys_ip} != ${doh_ip})${NC}"
            elif [ "$https_c" = "000" ] && [ "$http_c" = "000" ] && [ "$nosni_c" != "000" ]; then
                status="${RED}DPI по SNI (без SNI=${nosni_c})${NC}"
            elif [ "$https_c" = "000" ] && [ "$nosni_c" = "000" ]; then
                status="${RED}Блок IP / таймаут${NC}"
            else
                status="${YELLOW}Обрыв TLS / ${https_c}${NC}"
            fi
            printf '%s\t%s\t%s\t%s\n' "$d" "${sys_ip:-none}" "${doh_ip:-none}" "$status" > "${tmp_dir}/site_${d}"
        ) &
    done
    wait

    box_top "ДОСТУПНОСТЬ САЙТОВ И АНАЛИЗ DPI (ТСПУ)"
    for d in "${targets[@]}"; do
        if [ -f "${tmp_dir}/site_${d}" ]; then
            local sd s_ip d_ip st
            IFS=$'\t' read -r sd s_ip d_ip st < "${tmp_dir}/site_${d}"
            printf "  ${GRAPHITE}│${NC}  %-22s %-16s %b\n" "$sd" "${s_ip}" "$st"
        fi
    done
    box_bottom

    if [ "$check_hosting" = true ]; then
        echo
        log_info "Тест 16 КБ-обрыва до зарубежных хостингов (скачивание 128 КБ)..."
        local hostings=(
            "Hetzner FSN1|https://fsn1-speed.hetzner.com/100MB.bin"
            "Hetzner HEL1|https://hel1-speed.hetzner.com/100MB.bin"
            "DigitalOcean AMS2|https://speedtest-ams2.digitalocean.com/10mb.test"
            "DigitalOcean FRA1|https://speedtest-fra1.digitalocean.com/10mb.test"
            "OVH Roubaix|https://proof.ovh.net/files/10Mb.dat"
            "Linode FRA|https://speedtest.frankfurt.linode.com/100MB-frankfurt.bin"
            "Vultr FRA|https://fra-de-ping.vultr.com/vultr.com.100MB.bin"
            "DataPacket AMS|https://ams.download.datapacket.com/100mb.bin"
            "Cloudflare|https://speed.cloudflare.com/__down?bytes=262144"
        )
        local idx=0 h
        for h in "${hostings[@]}"; do
            (
                local h_name="${h%%|*}" h_url="${h#*|}" res dl_bytes t_tot h_code
                res=$(curl -sS -r 0-131071 --connect-timeout 4 --max-time 8 -o /dev/null -w '%{http_code}|%{size_download}|%{time_total}' "$h_url" 2>/dev/null || echo "000|0|0")
                IFS='|' read -r h_code dl_bytes t_tot <<<"$res"
                local kb=$(( dl_bytes / 1024 ))
                printf '%s\t%s\t%s\t%s\n' "$h_name" "$h_code" "$kb" "$t_tot" > "${tmp_dir}/h_${idx}"
            ) &
            idx=$((idx + 1))
        done
        wait

        box_top "ТЕСТ 16 КБ-ОБРЫВА ДО ЗАРУБЕЖНЫХ ХОСТИНГОВ"
        local i=0
        while [ "$i" -lt "${#hostings[@]}" ]; do
            if [ -f "${tmp_dir}/h_${i}" ]; then
                local hn hc hkb ht h_stat
                IFS=$'\t' read -r hn hc hkb ht < "${tmp_dir}/h_${i}"
                if [ "$hkb" -ge 120 ]; then
                    h_stat="${GREEN}OK (${hkb} КБ, ${ht}s)${NC}"
                elif [ "$hkb" -gt 0 ]; then
                    h_stat="${RED}ОБРЫВ на ~${hkb} КБ (ТСПУ!)${NC}"
                else
                    h_stat="${RED}TLS/Connect FAIL (code=${hc})${NC}"
                fi
                printf "  ${GRAPHITE}│${NC}  %-22s %b\n" "$hn" "$h_stat"
            fi
            i=$((i + 1))
        done
        box_bottom
    fi
    rm -rf "$tmp_dir"
    echo
}

run_geocheck() {
    _init_env
    local full_mode="${1:-}"
    print_header "GEOCHECK — КАК ВИДЯТ ЭТОТ IP СЕРВИСЫ, CDN И ГЕО-БАЗЫ"

    local ip4 ip6 ip_disp
    ip4=$(curl -4 -sS --max-time 6 https://api.ipify.org 2>/dev/null || echo "$NODE_IP")
    ip6=$(curl -6 -sS --max-time 4 https://api6.ipify.org 2>/dev/null || true)
    if [ "$full_mode" = "--full" ]; then
        ip_disp="$ip4"
    else
        ip_disp=$(echo "$ip4" | awk -F. '{if(NF==4) printf "%s.%s.*.*", $1, $2; else print $0}')
    fi
    log_info "Проверяемый IPv4: ${ORANGE}${ip_disp}${NC}${ip6:+ | IPv6: доступен}"

    local tmp_dir; tmp_dir=$(mktemp -d)
    (
        curl -4 -sS --max-time 8 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null | grep -E '^(loc|colo)=' | tr '\n' ' ' > "${tmp_dir}/cf" || true
    ) &
    (
        local gl
        gl=$(curl -4 -sS --max-time 8 -A "Mozilla/5.0" "https://www.youtube.com/" 2>/dev/null | grep -oE '"INNERTUBE_CONTEXT_GL":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)
        local ggc
        ggc=$(curl -4 -sS --max-time 6 "https://redirector.googlevideo.com/report_mapping?di=no" 2>/dev/null | head -n1 | tr -d '\r\n' || true)
        echo "${gl:-?}|${ggc:-?}" > "${tmp_dir}/yt"
    ) &
    (
        local gc; gc=$(curl -4 -sS -o /dev/null -w '%{http_code}' --max-time 8 "https://gemini.google.com/app" 2>/dev/null || echo "000")
        echo "$gc" > "${tmp_dir}/gemini"
    ) &
    (
        local og; og=$(curl -4 -sS --max-time 8 "https://chat.openai.com/cdn-cgi/trace" 2>/dev/null | awk -F= '/^(loc|colo)=/{printf "%s=%s ", $1, $2}' || true)
        echo "${og:-?}" > "${tmp_dir}/chatgpt"
    ) &
    (
        local cc; cc=$(curl -4 -sS -o /dev/null -w '%{http_code}' --max-time 8 "https://claude.ai/" 2>/dev/null || echo "000")
        echo "$cc" > "${tmp_dir}/claude"
    ) &
    (
        local nf; nf=$(curl -4 -sS --max-time 8 "https://api.fast.com/netflix/speedtest/v2?https=true&urlCount=1" 2>/dev/null | grep -oE '"country":"[^"]*"' | head -n1 | cut -d'"' -f4 || true)
        echo "${nf:-?}" > "${tmp_dir}/netflix"
    ) &
    (
        curl -4 -sS --max-time 8 "https://ipinfo.io/${ip4}/json" 2>/dev/null > "${tmp_dir}/db_ipinfo" || true
    ) &
    (
        curl -4 -sS --max-time 8 "http://ip-api.com/json/${ip4}?fields=countryCode,isp,as,hosting,proxy" 2>/dev/null > "${tmp_dir}/db_ipapi" || true
    ) &
    (
        curl -4 -sS --max-time 8 "https://ipwho.is/${ip4}" 2>/dev/null > "${tmp_dir}/db_ipwho" || true
    ) &
    (
        curl -4 -sS --max-time 8 "https://api.country.is/${ip4}" 2>/dev/null > "${tmp_dir}/db_countryis" || true
    ) &
    (
        curl -4 -sS --max-time 8 "https://get.geojs.io/v1/ip/country.json?ip=${ip4}" 2>/dev/null > "${tmp_dir}/db_geojs" || true
    ) &
    (
        curl -4 -sS --max-time 8 "https://api.ipquery.io/${ip4}" 2>/dev/null > "${tmp_dir}/db_ipquery" || true
    ) &
    wait

    local cf_res yt_res gem_c chat_res claude_c nf_res
    cf_res=$(cat "${tmp_dir}/cf" 2>/dev/null || echo "?")
    yt_res=$(cat "${tmp_dir}/yt" 2>/dev/null || echo "?|?")
    gem_c=$(cat "${tmp_dir}/gemini" 2>/dev/null || echo "000")
    chat_res=$(cat "${tmp_dir}/chatgpt" 2>/dev/null || echo "?")
    claude_c=$(cat "${tmp_dir}/claude" 2>/dev/null || echo "000")
    nf_res=$(cat "${tmp_dir}/netflix" 2>/dev/null || echo "?")

    box_top "СЕРВИСЫ И CDN"
    box_kv "Cloudflare Trace" "${cf_res:-?}"
    box_kv "YouTube GL / GGC POP" "GL=${yt_res%%|*} | POP=${yt_res#*|}"
    box_kv "Google Gemini" "HTTP ${gem_c}"
    box_kv "ChatGPT / OpenAI" "${chat_res:-?}"
    box_kv "Anthropic Claude" "HTTP ${claude_c}"
    box_kv "Netflix Fast API" "${nf_res:-?}"
    box_bottom
    echo

    local c_ipinfo c_ipapi c_ipwho c_cis c_geojs c_ipq
    c_ipinfo=$(grep -oE '"country": *"[^"]*"' "${tmp_dir}/db_ipinfo" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")
    c_ipapi=$(grep -oE '"countryCode": *"[^"]*"' "${tmp_dir}/db_ipapi" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")
    c_ipwho=$(grep -oE '"country_code": *"[^"]*"' "${tmp_dir}/db_ipwho" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")
    c_cis=$(grep -oE '"country": *"[^"]*"' "${tmp_dir}/db_countryis" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")
    c_geojs=$(grep -oE '"country": *"[^"]*"' "${tmp_dir}/db_geojs" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")
    c_ipq=$(grep -oE '"country_code": *"[^"]*"' "${tmp_dir}/db_ipquery" 2>/dev/null | head -n1 | cut -d'"' -f4 || echo "?")

    box_top "ГЕО-БАЗЫ ДАННЫХ"
    box_kv "ipinfo.io" "${c_ipinfo:-?}"
    box_kv "ip-api.com" "${c_ipapi:-?}"
    box_kv "ipwho.is" "${c_ipwho:-?}"
    box_kv "country.is" "${c_cis:-?}"
    box_kv "geojs.io" "${c_geojs:-?}"
    box_kv "ipquery.io" "${c_ipq:-?}"
    box_bottom

    rm -rf "$tmp_dir"
    echo
}

run_ipquality() {
    _init_env
    local target_ip="${1:-}"
    if [ -z "$target_ip" ]; then
        target_ip=$(curl -4 -sS --max-time 6 https://api.ipify.org 2>/dev/null || echo "$NODE_IP")
    fi
    print_header "IPQUALITY — РЕПУТАЦИЯ И ЧИСТОТА IP (${target_ip})"

    local tmp_dir; tmp_dir=$(mktemp -d)
    ( curl -sS --max-time 8 "https://ipinfo.io/widget/demo/${target_ip}" > "${tmp_dir}/ipinfo" 2>/dev/null || true ) &
    ( curl -sS --max-time 8 "http://ip-api.com/json/${target_ip}?fields=status,countryCode,regionName,city,isp,as,mobile,proxy,hosting" > "${tmp_dir}/ipapi" 2>/dev/null || true ) &
    ( curl -sS --max-time 8 "https://proxycheck.io/v2/${target_ip}?vpn=1&asn=1&risk=1" > "${tmp_dir}/proxycheck" 2>/dev/null || true ) &
    ( curl -sS --max-time 8 "https://scamalytics.com/ip/${target_ip}" > "${tmp_dir}/scam" 2>/dev/null || true ) &
    ( curl -sS --max-time 8 "https://api.db-ip.com/v2/free/${target_ip}" > "${tmp_dir}/dbip" 2>/dev/null || true ) &
    if [ -n "${CFG_ABUSEIPDB_KEY:-}" ]; then
        ( curl -sS -G --max-time 8 "https://api.abuseipdb.com/api/v2/check" --data-urlencode "ipAddress=${target_ip}" -d "maxAgeInDays=90" -H "Key: ${CFG_ABUSEIPDB_KEY}" -H "Accept: application/json" > "${tmp_dir}/abuse" 2>/dev/null || true ) &
    fi
    wait

    python3 - "$target_ip" "$tmp_dir" "${CFG_ABUSEIPDB_KEY:-}" << 'PYEOF'
import json, os, re, sys

ip, d, has_abuse = sys.argv[1:4]
def rjson(name):
    p = os.path.join(d, name)
    if not os.path.exists(p): return {}
    try: return json.load(open(p))
    except Exception: return {}

ipinfo = rjson("ipinfo").get("data", {})
ipapi = rjson("ipapi")
pc = rjson("proxycheck").get(ip, {})
dbip = rjson("dbip")
abuse = rjson("abuse").get("data", {})
scam_html = open(os.path.join(d, "scam"), errors="replace").read() if os.path.exists(os.path.join(d, "scam")) else ""
scam_score = (re.search(r'"score"\s*:\s*"?(\d+)"?', scam_html) or re.search(r'Fraud Score:\s*(\d+)', scam_html))
scam_risk = re.search(r'"risk"\s*:\s*"([^"]+)"', scam_html)

print(f"  ASN / ISP:        {ipapi.get('as', '?')} | {ipapi.get('isp', '?')}")
print(f"  Регион / Город:   {ipapi.get('countryCode', dbip.get('countryCode', '?'))} / {ipapi.get('city', dbip.get('city', '?'))}")
print(f"  Hostname (rDNS):  {ipinfo.get('hostname', '-')}")
print(f"  Тип (ipinfo/api): {ipinfo.get('asn', {}).get('type', '?')} | hosting={ipapi.get('hosting', '?')} proxy={ipapi.get('proxy', '?')} mobile={ipapi.get('mobile', '?')}")
print(f"  proxycheck.io:    proxy={pc.get('proxy', '?')} type={pc.get('type', '?')} risk={pc.get('risk', '?')}/100")
print(f"  Scamalytics:      score={scam_score.group(1) if scam_score else '?'}/100 ({scam_risk.group(1) if scam_risk else '?'})")
if has_abuse:
    print(f"  AbuseIPDB:        confidence={abuse.get('abuseConfidenceScore', '?')}% reports={abuse.get('totalReports', '?')} usage={abuse.get('usageType', '?')}")
else:
    print("  AbuseIPDB:        ключ не задан (CFG_ABUSEIPDB_KEY)")
PYEOF
    rm -rf "$tmp_dir"
    echo
}

run_doctor() {
    _init_env
    print_header "NODE-MGR DOCTOR — АУДИТ БЕЗОПАСНОСТИ И ПОРТОВ"

    local ssh_p node_p panel_ip
    ssh_p=$(detect_ssh_port)
    node_p=$(get_saved_node_port)
    panel_ip=$(get_saved_panel_ip)

    box_top "АУДИТ ПЕРИМЕТРА И СЛУЖБ"

    # 1. Внешне открытые внутренние/служебные порты
    local exposed=""
    local p
    for p in 3000 5432 6379 8428 3030 9100 9101 40000; do
        if ss -tlnp 2>/dev/null | grep -E "(\*:${p}|0\.0\.0\.0:${p}|\[::\]:${p})\b" >/dev/null; then
            exposed="${exposed} ${p}"
        fi
    done
    if [ -n "$exposed" ]; then
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} Слушают 0.0.0.0 порты:${exposed} (проверьте UFW / DOCKER_GUARD)"
    else
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Служебные порты (40000/9100/9101/DB) не торчат наружу"
    fi

    # 2. Порт API ноды
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        if ufw status 2>/dev/null | grep -E "${node_p}/tcp.*ALLOW" | grep -qiE "Anywhere|0\.0\.0\.0/0"; then
            box_row "${RED}${BOLD}[ FAIL ]${NC} Порт API ноды ${node_p}/tcp открыт всему интернету в UFW!"
        else
            box_row "${GREEN}${BOLD}[ PASS ]${NC} Порт API ноды ${node_p}/tcp закрыт от интернета (только панель ${panel_ip:-?})"
        fi
    else
        box_row "${RED}${BOLD}[ FAIL ]${NC} UFW не активен — порт ноды ${node_p}/tcp может быть открыт!"
    fi

    # 3. nftables Щит и DOCKER_GUARD
    if command -v nft >/dev/null 2>&1 && nft list table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1; then
        local c4; c4=$(wc -l < "$SHIELD_DIR/block4.list" 2>/dev/null | tr -d ' ' || echo 0)
        box_row "${GREEN}${BOLD}[ PASS ]${NC} nftables Щит inet ${SHIELD_NFT_TABLE} активен (${c4} сетей сканеров, DOCKER_GUARD=${CFG_DOCKER_GUARD:-y})"
    else
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} nftables Щит (${SHIELD_NFT_TABLE}) не активен (запустите: node-mgr shield apply)"
    fi

    # 4. SSH Hardening
    if [ "$ssh_p" = "22" ] || ss -tlnp 2>/dev/null | grep -qE ':22\s'; then
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} SSH слушает стандартный 22/tcp (после проверки ${NEW_SSH_PORT:-52122} закройте 22)"
    else
        box_row "${GREEN}${BOLD}[ PASS ]${NC} SSH работает на нестандартном порту ${ssh_p}/tcp (22/tcp закрыт)"
    fi

    if grep -qiE '^[[:space:]]*PasswordAuthentication[[:space:]]+no' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null; then
        box_row "${GREEN}${BOLD}[ PASS ]${NC} SSH PasswordAuthentication отключён (только ключи)"
    else
        box_row "${YELLOW}${BOLD}[ WARN ]${NC} Включён вход по паролю SSH (убедитесь, что используется длинный пароль и Fail2ban)"
    fi

    # 5. Fail2ban + DISTINCT portscan
    if systemctl is-active --quiet fail2ban && fail2ban-client ping >/dev/null 2>&1; then
        local jl; jl=$(fail2ban-client status 2>/dev/null | awk -F'Jail list:' '/Jail list:/ {gsub(/^[ \t]+/, "", $2); print $2}')
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Fail2ban активен (jails: ${jl:-?})"
    else
        box_row "${RED}${BOLD}[ FAIL ]${NC} Fail2ban не запущен!"
    fi

    # 6. Reality / TLS-in-TLS check
    if [ -f "$API_STATE_FILE" ]; then
        local role; role=$(get_saved_node_role)
        box_row "${GREEN}${BOLD}[ PASS ]${NC} Роль: ${role} | L4 Vision + Reality + XHTTP Reality (:443)"
    fi

    box_bottom
    echo
}

run_node_port_resync() {
    _init_env
    local arg="${1:-}"
    print_header "REMNAWAVE NODE-PORT & RE-SYNC INBOUND UUID"

    if [ ! -f "$API_STATE_FILE" ]; then
        log_error "Файл состояния ${API_STATE_FILE} не найден — эта нода не развёртывалась через API."
        return 1
    fi
    load_config_file "$API_STATE_FILE" 2>/dev/null || true
    NON_INTERACTIVE=false

    if [ -z "${REMNAWAVE_API_URL:-}" ] || [ -z "${REMNAWAVE_API_TOKEN:-}" ]; then
        prompt_input "URL панели Remnawave" REMNAWAVE_API_URL "${REMNAWAVE_API_URL:-}" || return $?
        prompt_input "API Bearer токен" REMNAWAVE_API_TOKEN "" "1" || return $?
    fi

    local profile_uuid="${PROFILE_UUID:-}" node_uuid="${NODE_UUID:-}"
    [ -n "$profile_uuid" ] || { log_error "PROFILE_UUID не найден в ${API_STATE_FILE}"; return 1; }

    local mode_port=""
    if [ "$arg" = "--resync" ]; then
        mode_port=""
    elif [[ "$arg" =~ ^[0-9]+$ ]]; then
        mode_port="$arg"
    else
        echo -e "    ${ORANGE}1)${NC} Только пересинхронизировать UUID инбаундов (--resync: профиль -> нода -> хосты -> squad)"
        echo -e "    ${ORANGE}2)${NC} Сменить внешний порт хостов/Caddy L4 + пересинхронизировать панель"
        echo -e "    ${ORANGE}0)${NC} ${GRAPHITE}Назад${NC}"
        local pc=""
        prompt_choice "Выбор [1-2, 0=Назад, Enter=1]: " 2 pc "1" || return $?
        if [ "$pc" = "2" ]; then
            while true; do
                prompt_input "Новый внешний порт [443/8443/1025-65535]" mode_port "8443" || return $?
                [[ "$mode_port" =~ ^[0-9]+$ ]] && [ "$mode_port" -ge 1 ] && [ "$mode_port" -le 65535 ] && break
                log_warning "Укажите корректный порт 1..65535."
            done
        fi
    fi

    if [ -n "$mode_port" ] && [ "$mode_port" != "443" ]; then
        if command -v ufw >/dev/null 2>&1; then
            ufw allow "${mode_port}/tcp" comment 'Xray Custom Port' >/dev/null 2>&1 || true
        fi
        if [ -f "$CADDY_DIR/Caddyfile" ] && grep -q '0.0.0.0:443' "$CADDY_DIR/Caddyfile"; then
            cp -a "$CADDY_DIR/Caddyfile" "$CADDY_DIR/Caddyfile.bak.$(date +%s)"
            sed -i "s|0\.0\.0\.0:443|0.0.0.0:${mode_port}|g" "$CADDY_DIR/Caddyfile"
            docker restart "$CADDY_CONTAINER_NAME" >/dev/null 2>&1 || true
            log_success "Caddy L4 переключён на порт ${mode_port}/tcp"
        fi
    fi

    log_info "Читаем профиль ${profile_uuid} и отправляем PATCH..."
    local prof_resp cfg_json patch_payload patch_resp
    prof_resp=$(remnawave_api_request GET "/api/config-profiles/${profile_uuid}") || return 1
    cfg_json=$(jq -c '.response.config' <<<"$prof_resp")
    local prof_name; prof_name=$(jq -r '.response.name' <<<"$prof_resp")

    patch_payload=$(jq -n --arg uuid "$profile_uuid" --arg name "$prof_name" --argjson cfg "$cfg_json" '{uuid:$uuid, name:$name, config:$cfg}')
    patch_resp=$(remnawave_api_request PATCH "/api/config-profiles" "$patch_payload") || return 1

    local new_v_uuid new_x_uuid
    new_v_uuid=$(jq -r '.response.inbounds[] | select(.tag | test("REALITY")) | .uuid' <<<"$patch_resp" | head -n1)
    new_x_uuid=$(jq -r '.response.inbounds[] | select(.tag | test("XHTTP")) | .uuid' <<<"$patch_resp" | head -n1)

    if [ -n "$node_uuid" ] && [ -n "$new_v_uuid" ]; then
        local ib_arr
        ib_arr=$(jq -cn --arg v "$new_v_uuid" --arg x "$new_x_uuid" '[ $v, ($x | select(. != "")) ]')
        local n_pay; n_pay=$(jq -n --arg nu "$node_uuid" --arg pu "$profile_uuid" --argjson ib "$ib_arr" '{uuid:$nu, configProfile:{activeConfigProfileUuid:$pu, activeInbounds:$ib}}')
        remnawave_api_request PATCH "/api/nodes" "$n_pay" >/dev/null && log_success "Нода перепривязана к новым inbound UUID"
    fi

    local hosts_resp h_uuid h_addr target_ib
    hosts_resp=$(remnawave_api_request GET "/api/hosts") || return 1
    local old_v_uuid="${INBOUND_UUID:-}" old_x_uuid="${XHTTP_INBOUND_UUID:-}"
    while IFS=$'\t' read -r h_uuid h_addr h_ib; do
        [ -n "$h_uuid" ] || continue
        target_ib=""
        if [ "$h_ib" = "$old_v_uuid" ] || [ "$h_addr" = "${SELF_STEAL_DOMAIN:-}" ]; then
            target_ib="$new_v_uuid"
        elif [ "$h_ib" = "$old_x_uuid" ] || [ "$h_addr" = "${XHTTP_STEAL_DOMAIN:-}" ]; then
            target_ib="$new_x_uuid"
        fi
        if [ -n "$target_ib" ]; then
            local hp
            if [ -n "$mode_port" ]; then
                hp=$(jq -n --arg u "$h_uuid" --arg pu "$profile_uuid" --arg iu "$target_ib" --argjson pt "$mode_port" '{uuid:$u, port:$pt, inbound:{configProfileUuid:$pu, configProfileInboundUuid:$iu}}')
            else
                hp=$(jq -n --arg u "$h_uuid" --arg pu "$profile_uuid" --arg iu "$target_ib" '{uuid:$u, inbound:{configProfileUuid:$pu, configProfileInboundUuid:$iu}}')
            fi
            remnawave_api_request PATCH "/api/hosts" "$hp" >/dev/null && log_success "Хост ${h_addr} (${h_uuid}) обновлён"
        fi
    done < <(jq -r '.response[] | [.uuid, .address, (.inbound.configProfileInboundUuid // "")] | @tsv' <<<"$hosts_resp")

    local sq_resp sq_u sq_ibs
    sq_resp=$(remnawave_api_request GET "/api/internal-squads") || true
    while IFS=$'\t' read -r sq_u sq_ibs; do
        [ -n "$sq_u" ] || continue
        if echo "$sq_ibs" | grep -qE "(${old_v_uuid:-NONE}|${old_x_uuid:-NONE})"; then
            local updated_ibs
            updated_ibs=$(jq -cn --argjson cur "$sq_ibs" --arg ov "$old_v_uuid" --arg ox "$old_x_uuid" --arg nv "$new_v_uuid" --arg nx "$new_x_uuid" '
                [ $cur[] | if . == $ov then $nv elif . == $ox then $nx else . end ] | unique
            ')
            local sqp; sqp=$(jq -n --arg u "$sq_u" --argjson ib "$updated_ibs" '{uuid:$u, inbounds:$ib}')
            remnawave_api_request PATCH "/api/internal-squads" "$sqp" >/dev/null && log_success "Squad ${sq_u} перепривязан"
        fi
    done < <(jq -r '.response.internalSquads[] | [.uuid, ([.inbounds[].uuid] | @json)] | @tsv' <<<"$sq_resp" 2>/dev/null)

    [ -n "$new_v_uuid" ] && sed -i "s|^INBOUND_UUID=.*|INBOUND_UUID=\"${new_v_uuid}\"|" "$API_STATE_FILE" 2>/dev/null || true
    [ -n "$new_x_uuid" ] && sed -i "s|^XHTTP_INBOUND_UUID=.*|XHTTP_INBOUND_UUID=\"${new_x_uuid}\"|" "$API_STATE_FILE" 2>/dev/null || true
    log_success "Перепривязка UUID завершена без простоя."
}

run_rw_update() {
    _init_env
    print_header "БЕЗОПАСНОЕ ОБНОВЛЕНИЕ REMNANODE (ТОЛЬКО ПРИ НОВОМ DIGEST)"

    if [ ! -f "$REMNANODE_DIR/docker-compose.yml" ]; then
        log_error "Remnanode не найден в ${REMNANODE_DIR}."
        return 1
    fi

    local before_id after_id
    before_id=$(docker inspect -f '{{.Image}}' remnanode 2>/dev/null || echo "none")
    log_info "Текущий image ID: ${before_id:0:19}"
    docker compose --project-directory "$REMNANODE_DIR" pull

    local img_name
    img_name=$(docker inspect -f '{{.Config.Image}}' remnanode 2>/dev/null || echo "remnawave/node:latest")
    after_id=$(docker image inspect -f '{{.Id}}' "$img_name" 2>/dev/null || echo "none")

    if [ "$before_id" = "$after_id" ] && [ "$before_id" != "none" ]; then
        log_success "У вас уже самая свежая версия Remnanode — перезапуск не требуется."
        return 0
    fi

    log_info "Найден новый образ (${after_id:0:19}), пересоздаём контейнер..."
    docker compose --project-directory "$REMNANODE_DIR" up -d --remove-orphans
    if check_container_health "remnanode" 30; then
        local xv; xv=$(docker exec remnanode xray version 2>/dev/null | head -n1 || echo "?")
        log_success "Remnanode обновлён и работает (${xv})"
    else
        log_warning "Контейнер перезапущен, проверьте логи: node-mgr logs node"
    fi
}

run_protect() {
    _init_env
    print_header "ГЕНЕРАТОР ЗАЩИТНЫХ КОНФИГОВ (NFTABLES ANTI-DDOS + SSH HARDENING)"

    mkdir -p "$PROTECT_OUT_DIR"
    local ssh_port node_port panel_ip
    ssh_port=$(detect_ssh_port)
    node_port=$(get_saved_node_port)
    panel_ip=$(get_saved_panel_ip)

    local ssh_keys_ok=0
    local ak
    for ak in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
        [ -f "$ak" ] || continue
        if grep -qE '^(ssh-(rsa|ed25519|ecdsa)|ecdsa-sha2-)' "$ak" 2>/dev/null; then
            ssh_keys_ok=1
            break
        fi
    done

    local panel_rule="# Panel API port ${node_port}/tcp (uncomment and set panel IP if needed)
        # ip saddr 127.0.0.1 tcp dport ${node_port} accept"
    if [ -n "$panel_ip" ]; then
        panel_rule="# Remnawave Panel ACL (${panel_ip} -> ${node_port}/tcp)
        ip saddr ${panel_ip} tcp dport ${node_port} accept"
    fi

    local http80_rule="# HTTP ACME port 80
        tcp dport 80 accept"
    if [ "$(get_saved_cert_type)" = "2" ]; then
        http80_rule="# Cloudflare DNS-01 активен — порт 80/tcp закрыт"
    fi

    cat > "${PROTECT_OUT_DIR}/firewall.nft" << EOF
#!/usr/sbin/nft -f
# Generated by node-mgr v${SCRIPT_VERSION} (protect module)
# Dedicated table 'inet vpn_protect' — safe alongside Docker iptables rules.

table inet vpn_protect
delete table inet vpn_protect

table inet vpn_protect {
    set ipv4_Allowlist {
        type ipv4_addr
        flags interval
        elements = { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10${panel_ip:+, ${panel_ip}} }
    }

    set ssh_meter4 {
        type ipv4_addr
        size 65535
        flags dynamic, timeout
        timeout 10m
    }

    set syn_443_meter4 {
        type ipv4_addr
        size 131072
        flags dynamic, timeout
        timeout 1m
    }

    set udp_443_meter4 {
        type ipv4_addr
        size 131072
        flags dynamic, timeout
        timeout 1m
    }

    chain input {
        type filter hook input priority filter - 5; policy accept;

        iif "lo" accept
        iifname "wt0" accept
        iifname "docker*" accept
        iifname "br-*" accept

        ct state vmap { established : accept, related : accept, invalid : drop }

        ip saddr @ipv4_Allowlist accept

        # ICMP rate-limited
        ip protocol icmp icmp type { echo-request, destination-unreachable, time-exceeded } limit rate 10/second accept
        ip6 nexthdr icmpv6 limit rate 20/second accept

        # SSH brute-force protection (port ${ssh_port})
        tcp dport ${ssh_port} ct state new add @ssh_meter4 { ip saddr limit rate 6/minute burst 10 packets } accept
        tcp dport ${ssh_port} ct state new drop

        ${panel_rule}
        tcp dport ${node_port} drop

        ${http80_rule}

        # VLESS Reality port 443/tcp per-IP new connection limit (anti-SYN flood)
        tcp dport 443 ct state new add @syn_443_meter4 { ip saddr limit rate 60/second burst 120 packets } accept
        tcp dport 443 ct state new drop

        # QUIC / Hysteria2 / UDP 443 per-IP rate limit
        udp dport 443 ct state new add @udp_443_meter4 { ip saddr limit rate 120/second burst 200 packets } accept
        udp dport 443 ct state new drop
    }
}
EOF
    chmod 644 "${PROTECT_OUT_DIR}/firewall.nft"

    local pwd_auth="no"
    local pwd_comment="# SSH-ключи обнаружены — парольный вход безопасно отключён"
    if [ "$ssh_keys_ok" -eq 0 ]; then
        pwd_auth="yes"
        pwd_comment="# ВНИМАНИЕ: SSH-ключи не найдены в authorized_keys! PasswordAuthentication оставлен 'yes' во избежание потери доступа."
    fi

    cat > "${PROTECT_OUT_DIR}/sshd-hardening.conf" << EOF
# Generated by node-mgr v${SCRIPT_VERSION} (protect module)
# Copy to /etc/ssh/sshd_config.d/99-vpn-hardening.conf and test with 'sshd -t'
${pwd_comment}
Port ${ssh_port}
PasswordAuthentication ${pwd_auth}
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PermitRootLogin prohibit-password
MaxAuthTries 3
MaxSessions 5
LoginGraceTime 20
ClientAliveInterval 60
ClientAliveCountMax 3
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
EOF

    cat > "${PROTECT_OUT_DIR}/APPLY.txt" << EOF
====================================================================
 ИНСТРУКЦИЯ ПО БЕЗОПАСНОМУ ПРИМЕНЕНИЮ ЗАЩИТЫ (AUTO-ROLLBACK 5 МИН)
====================================================================

1. Проверка синтаксиса nftables:
   nft -c -f ${PROTECT_OUT_DIR}/firewall.nft

2. Безопасное тестовое применение с авто-откатом через 5 минут
   (если вы потеряете доступ, таймер удалит таблицу автоматически):
   systemd-run --on-active=300 --unit=nft-rollback /usr/sbin/nft delete table inet vpn_protect
   nft -f ${PROTECT_OUT_DIR}/firewall.nft

3. Если SSH и VPN работают штатно — отмените таймер авто-отката:
   systemctl stop nft-rollback.timer nft-rollback.service 2>/dev/null || true

4. Применение SSH Hardening:
   cp ${PROTECT_OUT_DIR}/sshd-hardening.conf /etc/ssh/sshd_config.d/99-vpn-hardening.conf
   sshd -t && systemctl reload sshd
====================================================================
EOF

    box_top "СГЕНЕРИРОВАННЫЕ ФАЙЛЫ ЗАЩИТЫ (${PROTECT_OUT_DIR})"
    box_kv "Таблица nftables" "${PROTECT_OUT_DIR}/firewall.nft"
    box_kv "SSH Hardening" "${PROTECT_OUT_DIR}/sshd-hardening.conf"
    box_kv "Инструкция + таймер" "${PROTECT_OUT_DIR}/APPLY.txt"
    if [ "$ssh_keys_ok" -eq 1 ]; then
        box_row "${GREEN}${BOLD}[ OK ]${NC} SSH authorized_keys найдены — PasswordAuthentication no"
    else
        box_row "${YELLOW}${BOLD}[WARN]${NC} SSH authorized_keys НЕ найдены — PasswordAuthentication оставлен yes"
    fi
    box_bottom
    echo
    log_success "Файлы защиты сохранены в ${PROTECT_OUT_DIR} (система не изменена, см. APPLY.txt)"
}

dry_run() {
    _init_env
    if [ -f "$CONFIG_FILE" ]; then
        load_config_file "$CONFIG_FILE"
    fi
    print_header "РЕЖИМ ПРОВЕРКИ ПЛАНА РАЗВЕРТЫВАНИЯ (--DRY-RUN)"
    box_top "ПЛАН КОНФИГУРАЦИИ И МОДУЛЕЙ (БЕЗ ВНЕСЕНИЯ ИЗМЕНЕНИЙ)"
    box_kv "ОС / Ядро" "${OS} ($(uname -r)) | Пакетный менеджер: ${PKG_MANAGER}"
    box_kv "IP узла / SSH порт" "${NODE_ADDRESS:-$NODE_IP} | SSH: $(detect_ssh_port)/tcp"
    box_kv "Remnawave API URL" "${REMNAWAVE_API_URL:-не задан (интерактивный запрос)}"
    box_kv "Домен Vision (:10443)" "${SELF_STEAL_DOMAIN:-$(get_saved_caddy_domain)} -> Selfsteal 127.0.0.1:${SELF_STEAL_PORT}"
    box_kv "Роль сервера" "$([ "${CFG_NODE_ROLE:-exit}" = "relay" ] && echo "РФ-мост / Relay (-> ${RELAY_EXIT_ADDRESS:-?}:${RELAY_EXIT_PORT:-443}, YouTube DIRECT=${CFG_RELAY_YOUTUBE_DIRECT:-y})" || echo "Exit Node (зарубежная нода + WARP для всех ИИ)")"
    box_kv "Домен XHTTP Reality (:10444)" "${XHTTP_STEAL_DOMAIN:-$(get_saved_xhttp_domain)} (path: ${XHTTP_PATH:-auto}, mode=stream-one)"
    box_kv "Анти-детект (DPI/uTLS)" "fp=${CFG_FINGERPRINT:-randomized} | maxTimeDiff=300s | xPadding=100-1000 | rejectUnknownSni=true"
    box_kv "WARP AI Outbound" "CFG_ENABLE_WARP=${CFG_ENABLE_WARP:-y} (Gemini + OpenAI -> WireGuard WARP)"
    box_kv "Метод выпуска SSL" "$([ "${CFG_CERT_TYPE:-1}" = "2" ] && echo "Cloudflare DNS-01" || echo "Let's Encrypt HTTP-01 (:80)")"
    box_kv "Порт API Ноды" "${CFG_NODE_PORT:-$(get_saved_node_port)}/tcp (ACL для панели: ${CFG_PANEL_IP:-$(get_saved_panel_ip)})"
    box_kv "Сетевой стек Highload" "BBR + sch_cake/fq + 64MB buffers + RPS/XPS + NIC + TCPMSS + FD 1M"
    box_kv "UFW + Fail2ban" "UFW=${CFG_SETUP_UFW:-y} | Fail2ban=${CFG_INSTALL_FAIL2BAN:-y} (sshd, caddy-status, portscan)"
    box_kv "NetBird / Мониторинг" "NetBird=${CFG_INSTALL_NETBIRD:-n} | Monitoring=${CFG_INSTALL_MONITORING:-n} (${CFG_GRAFANA_IP:-нет IP})"
    box_bottom
    echo
    log_success "Dry-run завершён. Никакие изменения в систему не вносились."
}

# ═══════════════════════════════════════════════════════════════════
#  Сценарии развертывания: API Auto-Deploy и Интерактивная установка
# ═══════════════════════════════════════════════════════════════════
run_api_auto_deploy() {
    _init_env
    print_header "АВТОМАТИЧЕСКОЕ РАЗВЕРТЫВАНИЕ ЧЕРЕЗ REMNAWAVE API [1/8 .. 8/8]"

    if ! check_disk_space 500 "/opt"; then
        local yn_rc=0
        prompt_yn "Продолжить? (y/n)" "n" || yn_rc=$?
        if [ "$yn_rc" -ne 0 ]; then
            [ "${NON_INTERACTIVE:-false}" = true ] && exit 1
            return "$RC_CANCEL"
        fi
    fi

    ensure_package_manager_available
    _RESTORE_AUTO_UPDATES=true

    echo -e "\n  ${ORANGE}${BOLD}[1/8] Проверка утилит (curl, jq, openssl, ethtool) и сбор параметров API${NC}"
    install_base_utilities
    local rc=0
    collect_api_inputs || rc=$?
    if [ "$rc" -ne 0 ]; then
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        return "$rc"
    fi

    echo -e "\n  ${ORANGE}${BOLD}[2/8] Highload-оптимизация ядра, RPS/XPS, NIC и лимитов${NC}"
    run_optimize "--all"

    echo -e "\n  ${ORANGE}${BOLD}[3/8] Проверка и установка Docker Engine & Compose v2${NC}"
    if install_docker && check_docker_compose; then
        STATUS_DOCKER="установлен"
    else
        STATUS_DOCKER="ошибка"
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        [ "${NON_INTERACTIVE:-false}" = true ] && exit 1
        return 1
    fi

    echo -e "\n  ${ORANGE}${BOLD}[4/8] Развертывание Caddy L4 Selfsteal (/opt/selfsteel) и выпуск SSL${NC}"
    rc=0
    install_caddy_selfsteal || rc=$?
    if [ "$rc" -ne 0 ]; then
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        return "$rc"
    fi

    echo -e "\n  ${ORANGE}${BOLD}[5/8] Автоматическое создание Профиля (Vision + XHTTP + WARP), Ноды и Хостов по API${NC}"
    automate_remnawave_api

    echo -e "\n  ${ORANGE}${BOLD}[6/8] Развертывание Remnanode (/opt/remnanode) с пробросом /certs:ro${NC}"
    deploy_remnanode_container "$CFG_NODE_PORT" "$CFG_SECRET_KEY" "$CFG_PANEL_IP"

    echo -e "\n  ${ORANGE}${BOLD}[7/8] Опциональные модули: NetBird Mesh VPN и Стек Мониторинга${NC}"
    if [[ "${CFG_INSTALL_NETBIRD:-n}" =~ ^[Yy]$ ]]; then
        install_netbird || true
    fi
    if [[ "${CFG_INSTALL_MONITORING:-n}" =~ ^[Yy]$ ]]; then
        install_monitoring || true
    fi

    echo -e "\n  ${ORANGE}${BOLD}[8/8] Изоляция периметра UFW и запуск Fail2ban${NC}"
    setup_ufw || true
    install_fail2ban || true

    restore_auto_updates
    _RESTORE_AUTO_UPDATES=false
    show_installation_summary
}

run_full_install() {
    _init_env
    if [ -n "${REMNAWAVE_API_TOKEN:-}" ] && [ -n "${REMNAWAVE_API_URL:-}" ]; then
        run_api_auto_deploy
        return $?
    fi

    print_header "ВЫБОР РЕЖИМА ПОЛНОЙ УСТАНОВКИ УЗЛА"
    echo -e "    ${ORANGE}${BOLD}[1]${NC} ${WHITE}Автоматическая регистрация через Remnawave API${NC} ${DIM}(Caddy L4 + Reality Vision + XHTTP Reality + WARP)${NC}"
    echo -e "    ${ORANGE}${BOLD}[2]${NC} ${WHITE}Ручная установка по готовому SECRET_KEY${NC}       ${DIM}(Классический режим + опции NetBird/Monitoring)${NC}"
    echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
    echo
    local mode_c="1"
    prompt_choice "Выберите режим [1-2, 0=Назад, Enter=1]: " 2 mode_c "1" || return $?

    if [ "$mode_c" = "1" ]; then
        run_api_auto_deploy
        return $?
    fi

    print_header "КЛАССИЧЕСКАЯ УСТАНОВКА УЗЛА [1/8 .. 8/8]"
    if ! check_disk_space 500 "/opt"; then
        local yn_rc=0
        prompt_yn "Продолжить? (y/n)" "n" || yn_rc=$?
        if [ "$yn_rc" -ne 0 ]; then
            [ "${NON_INTERACTIVE:-false}" = true ] && exit 1
            return "$RC_CANCEL"
        fi
    fi
    ensure_package_manager_available
    _RESTORE_AUTO_UPDATES=true
    install_base_utilities

    echo -e "\n  ${ORANGE}${BOLD}[1/8] Оптимизация ядра, RPS/XPS, NIC и лимитов${NC}"
    run_optimize "--all"

    echo -e "\n  ${ORANGE}${BOLD}[2/8] Установка Docker Engine${NC}"
    if install_docker && check_docker_compose; then
        STATUS_DOCKER="установлен"
    else
        STATUS_DOCKER="ошибка"
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        [ "${NON_INTERACTIVE:-false}" = true ] && exit 1
        return 1
    fi

    local rc=0
    echo -e "\n  ${ORANGE}${BOLD}[3/8] Установка Caddy Selfsteal (/opt/selfsteel)${NC}"
    install_caddy_selfsteal || rc=$?
    if [ "$rc" -ne 0 ]; then
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        return "$rc"
    fi

    echo -e "\n  ${ORANGE}${BOLD}[4/8] Установка RemnawaveNode (/opt/remnanode)${NC}"
    install_remnanode_manual || rc=$?
    if [ "$rc" -ne 0 ]; then
        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        return "$rc"
    fi

    echo -e "\n  ${ORANGE}${BOLD}[5/8] Установка NetBird Mesh VPN (опционально)${NC}"
    install_netbird || true

    echo -e "\n  ${ORANGE}${BOLD}[6/8] Установка стека мониторинга Grafana/vmagent (опционально)${NC}"
    install_monitoring || true

    echo -e "\n  ${ORANGE}${BOLD}[7/8] Настройка UFW Firewall (Strict Panel ACL)${NC}"
    setup_ufw || true

    echo -e "\n  ${ORANGE}${BOLD}[8/8] Установка и запуск Fail2ban${NC}"
    install_fail2ban || true

    restore_auto_updates
    _RESTORE_AUTO_UPDATES=false
    show_installation_summary
}

run_selective_install() {
    _init_env
    while true; do
        print_header "ВЫБОРОЧНАЯ УСТАНОВКА / ПОЧИНКА МОДУЛЕЙ"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Оптимизация ядра (sysctl/BBR/sch_cake/FD/RPS+XPS/NIC/MSS/journald)"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Docker Engine & Compose v2"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Caddy L4 Selfsteal (/opt/selfsteel + /opt/html, HTTP-01 или Cloudflare DNS-01)"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Регистрация через Remnawave API (Vision + XHTTP Reality + WARP) + Remnanode"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Ручная установка Remnanode (по SECRET_KEY)"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} UFW Firewall (доступ к порту ноды только с IP панели)"
        echo -e "    ${ORANGE}${BOLD}[7]${NC} Fail2ban (sshd + DISTINCT portscan + Telegram)"
        echo -e "    ${ORANGE}${BOLD}[8]${NC} NetBird Mesh VPN (установка и подключение по Setup Key)"
        echo -e "    ${ORANGE}${BOLD}[9]${NC} Стек мониторинга (cAdvisor + Node Exporter + vmagent)"
        echo -e "   ${ORANGE}${BOLD}[10]${NC} nftables Щит от сканеров (antiscanner + skipa + STEALTH_ICMP + DOCKER_GUARD)"
        echo -e "   ${ORANGE}${BOLD}[11]${NC} Smart Traffic Shaper (CAKE dual-srchost для честного деления канала)"
        echo -e "   ${ORANGE}${BOLD}[12]${NC} Cloudflare WARP WireGuard (авто-регистрация для Gemini + OpenAI)"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в меню${NC}"
        echo

        local selection_raw=""
        prompt_input "Номера через пробел [1-12, 0=Назад]" selection_raw || return $?
        if [ -z "$selection_raw" ]; then return "$RC_CANCEL"; fi

        ensure_package_manager_available
        _RESTORE_AUTO_UPDATES=true
        install_base_utilities

        for c in $selection_raw; do
            case "$c" in
                1) run_optimize "--all" || true ;;
                2) if install_docker && check_docker_compose; then STATUS_DOCKER="установлен"; fi ;;
                3) install_caddy_selfsteal || true ;;
                4) collect_api_inputs && automate_remnawave_api && deploy_remnanode_container "$CFG_NODE_PORT" "$CFG_SECRET_KEY" "$CFG_PANEL_IP" || true ;;
                5) install_remnanode_manual || true ;;
                6) setup_ufw || true ;;
                7) install_fail2ban || true ;;
                8) install_netbird || true ;;
                9) install_monitoring || true ;;
                10) apply_nft_shield || true ;;
                11) opt_shaper || true ;;
                12) configure_warp_routing || true ;;
            esac
        done

        restore_auto_updates
        _RESTORE_AUTO_UPDATES=false
        show_installation_summary
        return 0
    done
}

# ═══════════════════════════════════════════════════════════════════
#  Статус, Логи, Автообновление с GitHub, Удаление
# ═══════════════════════════════════════════════════════════════════
show_logs() {
    local target="${1:-node}"
    case "$target" in
        node|remnanode)
            docker logs -f --tail=100 remnanode
            ;;
        caddy|selfsteal)
            if is_container_running "$CADDY_CONTAINER_NAME"; then
                docker logs -f --tail=100 "$CADDY_CONTAINER_NAME"
            else
                docker logs -f --tail=100 caddy-selfsteal
            fi
            ;;
        warp|warp-proxy)
            docker logs -f --tail=100 "$WARP_CONTAINER_NAME"
            ;;
        monitoring|vmagent|cadvisor)
            docker compose --project-directory "$MONITORING_DIR" logs -f --tail=100
            ;;
        f2b|fail2ban)
            journalctl -u fail2ban -n 100 -f
            ;;
        portscan)
            journalctl -u node-mgr-portscan -n 100 -f
            ;;
        shield|drop)
            journalctl -k -n 100 -f | grep --line-buffered -E 'liss-drop|UFW BLOCK|PORTSCAN_DISTINCT'
            ;;
        *)
            log_error "Использование: node-mgr logs {node|caddy|warp|monitoring|f2b|portscan|shield}"
            ;;
    esac
}

self_update() {
    _init_env
    print_header "АВТООБНОВЛЕНИЕ СКРИПТА С GITHUB (Lissovich-Liss/vpn-node)"
    local tmp_file
    tmp_file=$(create_temp_file)

    log_info "Скачивание свежей версии из ${REPO_RAW_URL}..."
    if ! curl -fsSL -H "Cache-Control: no-cache" --connect-timeout 10 "${REPO_RAW_URL}?t=$(date +%s)" -o "$tmp_file"; then
        log_error "Не удалось скачать файл из репозитория GitHub"
        return 1
    fi

    if ! bash -n "$tmp_file" 2>/dev/null; then
        log_error "Скачанный файл содержит синтаксические ошибки и не будет применен!"
        return 1
    fi

    local new_ver
    new_ver=$(grep -E '^readonly SCRIPT_VERSION=' "$tmp_file" | head -1 | cut -d'"' -f2 || echo "unknown")
    cp -f "$tmp_file" "$BIN_PATH"
    chmod 755 "$BIN_PATH"
    log_success "Утилита node-mgr успешно обновлена (v${SCRIPT_VERSION} -> v${new_ver})!"
}

show_status() {
    _init_env
    print_banner
    print_live_statusbar
    echo
    local cc qdisc rmem_mb ssh_p panel_ip node_p caddy_p caddy_dom xhttp_dom xhttp_p
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "?")
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "?")
    rmem_mb=$(( $(sysctl -n net.core.rmem_max 2>/dev/null || echo 0) / 1048576 ))
    ssh_p=$(detect_ssh_port)
    panel_ip=$(get_saved_panel_ip)
    node_p=$(get_saved_node_port)
    caddy_p=$(get_saved_caddy_port)
    caddy_dom=$(get_saved_caddy_domain)
    xhttp_dom=$(get_saved_xhttp_domain)
    xhttp_p=$(get_saved_xhttp_path)
    load_warp_credentials >/dev/null 2>&1 || true
    check_existing_netbird || true
    check_existing_monitoring || true

    box_top "СОСТОЯНИЕ УЗЛА И СЕТЕВОГО СТЕКА"
    box_kv "ОС / Ядро" "${OS} ($(uname -r))"
    box_kv "TCP Congestion" "${cc} + ${qdisc} (rmem_max: ${rmem_mb} MB)"
    box_kv "SSH порт" "${ssh_p}/tcp"
    box_kv "IP Панели (UFW ACL)" "${panel_ip:-не привязан} -> порт ${node_p}/tcp"
    box_kv "L4 Vision (:10443)" "${caddy_dom:-не настроен} (Selfsteal 127.0.0.1:${caddy_p})"
    box_kv "L4 XHTTP Reality (:10444)" "${xhttp_dom:-не настроен} (path: ${xhttp_p}, mode=stream-one)"
    local w_status_str="не запущен"
    if is_container_running "$WARP_CONTAINER_NAME"; then
        w_status_str="SOCKS5 127.0.0.1:${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT} (${WARP_CONTAINER_NAME})"
    fi
    box_kv "WARP AI (Gemini/OpenAI)" "$w_status_str"
    box_kv "NetBird IP (wt0)" "${DETAIL_NETBIRD_IP:-не подключен}"
    box_kv "Мониторинг Grafana" "${DETAIL_GRAFANA_IP:+http://${DETAIL_GRAFANA_IP}:8428}${DETAIL_GRAFANA_IP:-не настроен}"
    box_bottom
    echo

    box_top "СТАТУС СЛУЖБ И КОНТЕЙНЕРОВ"
    if command -v docker >/dev/null 2>&1 && systemctl is-active --quiet docker; then
        box_row "${GREEN}${BOLD}[ RUNNING ]${NC} Docker Engine"
    else
        box_row "${RED}${BOLD}[ STOPPED ]${NC} Docker Engine"
    fi

    if is_container_running "remnanode"; then
        box_row "${GREEN}${BOLD}[ RUNNING ]${NC} Контейнер remnanode (порт ${node_p}, /certs:ro)"
    else
        box_row "${YELLOW}${BOLD}[ STOPPED ]${NC} Контейнер remnanode"
    fi

    if is_caddy_running; then
        box_row "${GREEN}${BOLD}[ RUNNING ]${NC} Контейнер ${CADDY_CONTAINER_NAME} (Selfsteal 127.0.0.1:${caddy_p})"
    else
        box_row "${YELLOW}${BOLD}[ STOPPED ]${NC} Контейнер ${CADDY_CONTAINER_NAME}"
    fi

    if is_container_running "$WARP_CONTAINER_NAME"; then
        box_row "${GREEN}${BOLD}[ RUNNING ]${NC} Контейнер ${WARP_CONTAINER_NAME} (WARP SOCKS5 127.0.0.1:${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT})"
    elif [ -d "$WARP_DIR" ]; then
        box_row "${YELLOW}${BOLD}[ STOPPED ]${NC} Контейнер ${WARP_CONTAINER_NAME}"
    else
        box_row "${GRAPHITE}[ NOT SET ]${NC} Cloudflare WARP SOCKS5 (node-mgr warp)"
    fi

    if is_container_running "vmagent" && is_container_running "node-exporter" && is_container_running "cadvisor"; then
        box_row "${GREEN}${BOLD}[ RUNNING ]${NC} Мониторинг (cAdvisor + node-exporter + vmagent -> ${DETAIL_GRAFANA_IP:-remoteWrite})"
    elif [ -d "$MONITORING_DIR" ]; then
        box_row "${YELLOW}${BOLD}[ PARTIAL ]${NC} Мониторинг (${MONITORING_DIR})"
    else
        box_row "${GRAPHITE}[ NOT SET ]${NC} Мониторинг (cAdvisor + node-exporter + vmagent)"
    fi

    if [ -n "$DETAIL_NETBIRD_IP" ]; then
        box_row "${GREEN}${BOLD}[ ONLINE  ]${NC} NetBird VPN (wt0: ${DETAIL_NETBIRD_IP})"
    elif command -v netbird >/dev/null 2>&1; then
        box_row "${YELLOW}${BOLD}[ OFFLINE ]${NC} NetBird VPN (установлен, не подключен)"
    else
        box_row "${GRAPHITE}[ NOT SET ]${NC} NetBird VPN"
    fi

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        box_row "${GREEN}${BOLD}[ ACTIVE  ]${NC} UFW Firewall"
    else
        box_row "${YELLOW}${BOLD}[ INACTIVE]${NC} UFW Firewall"
    fi

    if command -v nft >/dev/null 2>&1 && nft list table inet "$SHIELD_NFT_TABLE" >/dev/null 2>&1; then
        local c4; c4=$(wc -l < "$SHIELD_DIR/block4.list" 2>/dev/null | tr -d ' ' || echo 0)
        box_row "${GREEN}${BOLD}[ SHIELD  ]${NC} nftables Щит (${SHIELD_NFT_TABLE}: ${c4} сетей, BAN_SCOPE=${CFG_BAN_SCOPE})"
    else
        box_row "${GRAPHITE}[ NOT SET ]${NC} nftables Щит сканеров (node-mgr shield apply)"
    fi

    if command -v fail2ban-client >/dev/null 2>&1 && systemctl is-active --quiet fail2ban && fail2ban-client ping >/dev/null 2>&1; then
        local jl
        jl=$(fail2ban-client status 2>/dev/null | awk -F'Jail list:' '/Jail list:/ {gsub(/^[ \t]+/, "", $2); print $2}')
        box_row "${GREEN}${BOLD}[ ACTIVE  ]${NC} Fail2ban (Jails: ${jl})"
    else
        box_row "${RED}${BOLD}[ FAILED  ]${NC} Fail2ban"
    fi
    box_bottom
    echo
}

show_installation_summary() {
    echo
    box_top "ИТОГИ РАЗВЕРТЫВАНИЯ УЗЛА LISSVPN (CADDY L4 + XHTTP REALITY + WARP)"
    box_kv "Сетевой стек Highload" "$STATUS_NETWORK"
    box_kv "Docker Engine" "$STATUS_DOCKER"
    box_kv "Caddy L4 Selfsteal" "$STATUS_CADDY ($(get_saved_caddy_domain) / $(get_saved_xhttp_domain) -> :$(get_saved_caddy_port))"
    box_kv "WARP (Gemini + OpenAI)" "${STATUS_WARP}${DETAIL_WARP_IPV6:+ (IPv6: $DETAIL_WARP_IPV6)}"
    box_kv "Remnawave API" "$STATUS_API ${DETAIL_NODE_UUID:+(Node UUID: $DETAIL_NODE_UUID)}"
    box_kv "RemnawaveNode" "$STATUS_REMNANODE (порт: $(get_saved_node_port), /certs:ro)"
    box_kv "NetBird VPN" "${STATUS_NETBIRD}${DETAIL_NETBIRD_IP:+ (IP: $DETAIL_NETBIRD_IP)}"
    box_kv "Стек Мониторинга" "${STATUS_MONITORING}${DETAIL_GRAFANA_IP:+ (-> $DETAIL_GRAFANA_IP:8428)}"
    box_kv "UFW Firewall (ACL)" "$STATUS_UFW (панель: $(get_saved_panel_ip))"
    box_kv "Fail2ban" "$STATUS_FAIL2BAN"
    box_bottom
    echo
}

update_components() {
    _init_env
    print_header "ОБНОВЛЕНИЕ КОМПОНЕНТОВ УЗЛА"
    if [ -f "$REMNANODE_DIR/docker-compose.yml" ]; then
        log_info "Обновление образа RemnawaveNode..."
        docker compose --project-directory "$REMNANODE_DIR" pull
        docker compose --project-directory "$REMNANODE_DIR" up -d --remove-orphans
    fi
    if [ -f "$CADDY_DIR/docker-compose.yml" ]; then
        log_info "Обновление образа Caddy Selfsteal..."
        if [ -f "$CADDY_DIR/Dockerfile" ]; then
            local upd_cert="1"
            if grep -q 'dns cloudflare' "$CADDY_DIR/Caddyfile" 2>/dev/null; then
                upd_cert="2"
            fi
            build_caddy_l4_image "$upd_cert" "true"
        else
            docker compose --project-directory "$CADDY_DIR" pull
        fi
        docker compose --project-directory "$CADDY_DIR" up -d --remove-orphans
    fi
    if [ -f "$WARP_DIR/docker-compose.yml" ]; then
        log_info "Обновление образа Cloudflare WARP SOCKS5 (${WARP_CONTAINER_NAME})..."
        docker compose --project-directory "$WARP_DIR" pull
        docker compose --project-directory "$WARP_DIR" up -d --remove-orphans
    fi
    if [ -f "$MONITORING_DIR/docker-compose.yml" ]; then
        log_info "Обновление версий и образов стека мониторинга (cAdvisor / node-exporter / vmagent)..."
        update_component_versions
        sed -i -E "s|(gcr\.io/cadvisor/cadvisor|ghcr\.io/google/cadvisor):v[0-9.]+|ghcr.io/google/cadvisor:v${CADVISOR_VERSION}|g" "$MONITORING_DIR/docker-compose.yml" 2>/dev/null || true
        sed -i -E "s|prom/node-exporter:v[0-9.]+|prom/node-exporter:v${NODE_EXPORTER_VERSION}|g" "$MONITORING_DIR/docker-compose.yml" 2>/dev/null || true
        sed -i -E "s|victoriametrics/vmagent:v[0-9.]+|victoriametrics/vmagent:v${VMAGENT_VERSION}|g" "$MONITORING_DIR/docker-compose.yml" 2>/dev/null || true
        docker compose --project-directory "$MONITORING_DIR" pull
        docker compose --project-directory "$MONITORING_DIR" up -d --remove-orphans
    fi
    if command -v netbird >/dev/null 2>&1; then
        log_info "Проверка обновлений пакета NetBird..."
        install_package netbird >/dev/null 2>&1 || true
    fi
    log_success "Все установленные компоненты обновлены."
}

export_config() {
    _init_env
    local output="${1:-/etc/remnanode-install.conf}"
    print_header "ЭКСПОРТ КОНФИГУРАЦИИ ДЛЯ КЛОНИРОВАНИЯ"

    local cfg_secret=""
    if [ -f "$REMNANODE_DIR/.env" ]; then
        cfg_secret=$(grep "^SECRET_KEY=" "$REMNANODE_DIR/.env" 2>/dev/null | cut -d= -f2- || true)
    fi
    check_existing_monitoring || true

    load_warp_credentials >/dev/null 2>&1 || true

    umask 077
    cat > "$output" << EOF
# LissVPN Node Orchestrator Configuration (v${SCRIPT_VERSION})
REMNAWAVE_API_URL="${REMNAWAVE_API_URL}"
REMNAWAVE_API_TOKEN="${REMNAWAVE_API_TOKEN}"
NODE_NAME="${NODE_NAME:-$(hostname)}"
NODE_ADDRESS="${NODE_ADDRESS:-$NODE_IP}"
SELF_STEAL_DOMAIN="$(get_saved_caddy_domain)"
XHTTP_STEAL_DOMAIN="$(get_saved_xhttp_domain)"
XHTTP_PATH="$(get_saved_xhttp_path)"
CFG_FINGERPRINT="${CFG_FINGERPRINT:-chrome}"
CFG_HOST_TAG="${CFG_HOST_TAG}"
CFG_HOST_HIDDEN="${CFG_HOST_HIDDEN:-n}"
CFG_NODE_ROLE="$(get_saved_node_role)"
RELAY_EXIT_ADDRESS="${RELAY_EXIT_ADDRESS}"
RELAY_EXIT_SNI="${RELAY_EXIT_SNI}"
RELAY_EXIT_PORT="${RELAY_EXIT_PORT:-443}"
RELAY_EXIT_UUID="${RELAY_EXIT_UUID}"
RELAY_EXIT_PBK="${RELAY_EXIT_PBK}"
RELAY_EXIT_SID="${RELAY_EXIT_SID}"
CFG_RELAY_YOUTUBE_DIRECT="${CFG_RELAY_YOUTUBE_DIRECT:-n}"
CFG_RELAY_RU_DIRECT="${CFG_RELAY_RU_DIRECT:-y}"
SELF_STEAL_PORT=$(get_saved_caddy_port)
VISION_INBOUND_PORT=${VISION_INBOUND_PORT}
XHTTP_INBOUND_PORT=${XHTTP_INBOUND_PORT}
CFG_ENABLE_WARP="${CFG_ENABLE_WARP:-y}"
WARP_SOCKS_PORT="${WARP_SOCKS_PORT:-$DEFAULT_WARP_SOCKS_PORT}"
WARP_LICENSE_KEY="${WARP_LICENSE_KEY}"
CFG_CERT_TYPE="${CFG_CERT_TYPE:-1}"
CFG_CLOUDFLARE_TOKEN="${CFG_CLOUDFLARE_TOKEN}"
CFG_SECRET_KEY="${cfg_secret}"
CFG_NODE_PORT=$(get_saved_node_port)
CFG_PANEL_IP="$(get_saved_panel_ip)"
CFG_APPLY_NETWORK=y
CFG_SETUP_UFW=y
CFG_INSTALL_FAIL2BAN=y
CFG_INSTALL_NETBIRD="${CFG_INSTALL_NETBIRD:-n}"
CFG_NETBIRD_SETUP_KEY="${CFG_NETBIRD_SETUP_KEY}"
CFG_INSTALL_MONITORING="$([ -d "$MONITORING_DIR" ] && echo "y" || echo "n")"
CFG_INSTANCE_NAME="${CFG_INSTANCE_NAME:-$(hostname)}"
CFG_GRAFANA_IP="${DETAIL_GRAFANA_IP:-$CFG_GRAFANA_IP}"
CFG_STEALTH_ICMP="${CFG_STEALTH_ICMP:-y}"
CFG_DOCKER_GUARD="${CFG_DOCKER_GUARD:-y}"
CFG_BAN_SCOPE="${CFG_BAN_SCOPE:-except-xray}"
CFG_BLOCKLISTS="${CFG_BLOCKLISTS:-antiscanner skipa}"
CFG_TRUSTED_IPS="${CFG_TRUSTED_IPS:-}"
CFG_TG_BOT_TOKEN="${CFG_TG_BOT_TOKEN:-}"
CFG_TG_CHAT_ID="${CFG_TG_CHAT_ID:-}"
CFG_ABUSEIPDB_KEY="${CFG_ABUSEIPDB_KEY:-}"
EOF
    chmod 600 "$output"
    umask 022
    log_success "Конфигурация сохранена в $output (права 600)"
}

uninstall_all() {
    _init_env
    print_header "ПОЛНОЕ УДАЛЕНИЕ КОМПОНЕНТОВ УЗЛА"
    local confirm=""
    prompt_input "Введите 'YES' для подтверждения удаления" confirm || return $?
    if [ "$confirm" != "YES" ]; then
        log_info "Отменено — возврат в меню."
        return "$RC_CANCEL"
    fi

    if [ -f "$REMNANODE_DIR/docker-compose.yml" ]; then
        docker compose --project-directory "$REMNANODE_DIR" down 2>/dev/null || true
    fi
    if [ -f "$CADDY_DIR/docker-compose.yml" ]; then
        docker compose --project-directory "$CADDY_DIR" down 2>/dev/null || true
    fi
    if [ -f "$WARP_DIR/docker-compose.yml" ]; then
        docker compose --project-directory "$WARP_DIR" down 2>/dev/null || true
    fi
    if [ -f "$MONITORING_DIR/docker-compose.yml" ]; then
        docker compose --project-directory "$MONITORING_DIR" down 2>/dev/null || true
    fi
    docker rm -f remnanode "$CADDY_CONTAINER_NAME" caddy-selfsteal selfsteal-caddy "$WARP_CONTAINER_NAME" cadvisor node-exporter vmagent 2>/dev/null || true

    if systemctl is-active --quiet portscan-detect.service 2>/dev/null; then
        systemctl disable --now portscan-detect.service 2>/dev/null || true
    fi
    if systemctl is-active --quiet node-mgr-portscan.service 2>/dev/null; then
        systemctl disable --now node-mgr-portscan.service 2>/dev/null || true
    fi
    if command -v nft >/dev/null 2>&1; then
        nft delete table inet "$SHIELD_NFT_TABLE" 2>/dev/null || true
    fi
    systemctl disable --now node-mgr-shield.service node-mgr-blocklists.timer 2>/dev/null || true
    rm -f /etc/systemd/system/portscan-detect.service /etc/systemd/system/node-mgr-portscan.service /etc/systemd/system/node-mgr-shield.service /etc/systemd/system/node-mgr-blocklists.service /etc/systemd/system/node-mgr-blocklists.timer
    rm -f /usr/local/libexec/node-mgr-portscan-watch.py /usr/local/libexec/node-mgr-tg-ban.sh

    run_rollback
    rm -f /etc/fail2ban/jail.local /etc/fail2ban/filter.d/caddy-status.conf /etc/fail2ban/filter.d/portscan.conf /etc/fail2ban/action.d/nft-liss-ban.conf /etc/fail2ban/action.d/telegram-notify.conf
    systemctl daemon-reload 2>/dev/null || true
    systemctl restart fail2ban 2>/dev/null || true

    rm -rf "$REMNANODE_DIR" "$REMNANODE_DATA_DIR" "$CADDY_DIR" "$CADDY_HTML_DIR" "$WARP_DIR" "$MONITORING_DIR" "$PROTECT_OUT_DIR" "$SHIELD_DIR" "$SHIELD_CONF" /var/log/remnanode /etc/logrotate.d/remnanode
    log_success "Все компоненты узла удалены."
}

show_help() {
    print_banner
    cat << 'HELP'

  Использование: node-mgr [КОМАНДА] [ОПЦИИ]

  Основные команды тулкита (v${SCRIPT_VERSION}):
    precheck | fit               Первичная проверка VPS (железо, IP-репутация, связность -> вердикт)
    multitest [run|verdict|pair|install] Единый тест VPS (saveksme/multitest) + авто-вердикт по summary.txt
    auto-deploy                  Полное авто-развертывание (Caddy L4: Vision + XHTTP Reality + WARP + API)
    diagnose [-q|--no-net|--json] Диагностика ноды (33 чека, Score 0..100, отчёт, JSON-экспорт)
    doctor                       Аудит безопасности и открытых портов (API/Docker/SSH/Shield/TLS-in-TLS)
    verify                       Сквозной E2E-тест (Caddy L4 :443 -> Vision + XHTTP Reality -> Selfsteal)
    censor [--no-hosting] [DOM]  CensorCheck: диагностика ТСПУ/DPI и обрыва на 16 КБ до зарубежных хостингов
    geo [--full]                 GeoCheck: определение страны IP (YouTube GL/GGC, Gemini, ChatGPT, гео-базы)
    ipquality [IP]               IPQuality: репутация и чистота IP (Scamalytics, proxycheck, ipinfo, AbuseIPDB)
    shield {apply|status|disable} nftables-щит от сканеров (antiscanner + skipa + DOCKER_GUARD + STEALTH_ICMP)
    blocklist-update [--quiet]   Обновление блок-листов сканеров в /var/lib/node-mgr/shield
    node-port [PORT|--resync]    Смена порта и автоматическая перепривязка UUID (профиль/нода/хосты/squad)
    rw-update                    Безопасное обновление контейнера remnanode (только при новом digest)
    optimize [--all|--from-findings|--zram|--shaper [MBIT]|--sysctl|--rps|--nic|--mss]
                                 Тюнинг ядра, BBR + sch_cake/fq, FD, RPS/XPS, NIC (LRO off), TCPMSS, Zram, Shaper
    shape [MBIT]                 Включить CAKE Traffic Shaper (dual-srchost) для защиты от перегрузки канала
    warp                         Запуск контейнера Cloudflare WARP SOCKS5 (127.0.0.1:40000 для Gemini + OpenAI)
    ssh-port [PORT]              Безопасная смена SSH-порта (UFW + Ubuntu ssh.socket + sshd -t + Fail2ban)
    protect                      Генерация защитных конфигов nftables (anti-DDoS) и sshd hardening
    bbr3                         Установка ядра XanMod с поддержкой BBRv3 (с проверкой релиза и GPG)
    rollback                     Откат всех наложенных оптимизаций
    status                       Показать состояние узла, контейнеров, WARP, NetBird, Щита и мониторинга
    logs {node|caddy|warp|monitoring|f2b|portscan|shield}
                                 Просмотр логов сервисов и срабатываний защиты
    install                      Установка ноды (с выбором API или ручного режима)
    selective                    Выборочная установка модулей (включая Caddy L4, WARP, Shield, NetBird, Monitoring)
    netbird                      Установка и подключение NetBird Mesh VPN по Setup Key
    monitoring                   Установка стека мониторинга (cAdvisor + Node Exporter + vmagent)
    change-template              Смена HTML-шаблона маскировки (/opt/html, 11 шаблонов)
    update                       Обновление Docker-образов (RemnaNode, Caddy L4, Monitoring) и NetBird
    self-update                  Обновление самого скрипта node-mgr из GitHub
    export-config [FILE]         Экспорт текущих настроек в конфиг-файл (chmod 600)
    dry-run                      Показать план развертывания без внесения изменений в систему
    uninstall                    Удаление всех компонентов и откат настроек
    --config FILE                Автоматическая установка по конфиг-файлу

  Переменные окружения для Zero-Touch API деплоя и Щита:
    REMNAWAVE_API_URL="https://panel.example.com"
    REMNAWAVE_API_TOKEN="eyJ..."
    NODE_NAME="NL-Ruby-01"
    NODE_ADDRESS="82.47.155.72"
    SELF_STEAL_DOMAIN="nl1.example.com"
    XHTTP_STEAL_DOMAIN="x-nl1.example.com"
    XHTTP_PATH="/api/v2/telemetry/a1b2c3d4" # по умолчанию генерируется уникальный путь
    CFG_FINGERPRINT="chrome"                # chrome | firefox | ios | randomized
    CFG_HOST_TAG="AUTO"                     # тег хоста для автовыбора/балансера Remnawave (injectHosts)
    CFG_HOST_HIDDEN="n"                     # y = скрыть хост из обычного списка (для selectFrom=HIDDEN)
    SELF_STEAL_PORT="9443"
    CFG_ENABLE_WARP="y"          # y = локальный WARP SOCKS5 (127.0.0.1:40000) для Gemini + всех ИИ
    CFG_NODE_ROLE="exit"         # exit = зарубежная нода | relay = РФ-мост (-> RELAY_EXIT_*)
    CFG_RELAY_YOUTUBE_DIRECT="n" # n = YouTube через зарубежный WARP без рекламы
    CFG_CERT_TYPE="1"            # 1 = Let's Encrypt HTTP-01 (:80), 2 = Cloudflare DNS-01 (закрывает :80)
    CFG_CLOUDFLARE_TOKEN="..."   # API-токен Cloudflare (при CFG_CERT_TYPE=2)
    CFG_STEALTH_ICMP="y"         # y = не отвечать на ping
    CFG_DOCKER_GUARD="y"         # y = блокировать обход UFW опубликованными портами Docker
    CFG_BAN_SCOPE="except-xray"  # except-xray (CGNAT-safe) | all
HELP
    echo
}

# ═══════════════════════════════════════════════════════════════════
#  Иерархическое интерактивное меню v5.0 (везде 0 / q = Назад)
# ═══════════════════════════════════════════════════════════════════
_menu_exec() {
    local rc=0
    "$@" || rc=$?
    if [ "$rc" -eq "$RC_CANCEL" ]; then
        return 0
    fi
    echo
    printf "  ${DIM}Нажмите Enter для возврата в меню...${NC}"
    read -r _ || true
    return 0
}

submenu_network_tests() {
    while true; do
        print_header "СЕТЕВЫЕ ТЕСТЫ (PRECHECK / CENSOR / GEO / IPQUALITY / L4)"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Precheck (подойдёт ли VPS) ${DIM}железо, IP-репутация, связность -> вердикт${NC}"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Тест L4/TLS Steal (verify) ${DIM}Caddy L4 :443 -> Vision + XHTTP Reality + WARP${NC}"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} CensorCheck (ТСПУ / 16 КБ) ${DIM}проверка DPI, DNS-подмены и обрыва зарубежных хостингов${NC}"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} GeoCheck (страна сервисов) ${DIM}YouTube GL/GGC, Gemini, ChatGPT, Cloudflare, гео-базы${NC}"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} IPQuality (репутация IP)   ${DIM}Scamalytics, proxycheck, ipinfo, IP2Location, AbuseIPDB${NC}"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} Multitest (saveksme/multitest) ${DIM}единый комбайн тестов VPS + авто-вердикт и @multitestus_bot${NC}"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local sc="" rc=0
        prompt_choice "Выбор [1-6, 0=Назад]: " 6 sc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$sc" = "0" ] && return 0
        case "$sc" in
            1) _menu_exec run_precheck ;;
            2) _menu_exec run_verify_stack ;;
            3) _menu_exec run_censorcheck ;;
            4) _menu_exec run_geocheck ;;
            5)
                local qip="" qrc=0
                prompt_input "IP для проверки [Enter = текущий IP сервера]" qip "" "0" "1" || qrc=$?
                [ "$qrc" -eq "$RC_CANCEL" ] && continue
                _menu_exec run_ipquality "$qip"
                ;;
            6) submenu_multitest ;;
        esac
    done
}

submenu_multitest() {
    while true; do
        print_header "MULTITEST (saveksme/multitest) + АВТО-ВЕРДИКТ"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Запустить Multitest             ${DIM}выбор тестов -> автоматический вердикт по summary.txt${NC}"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Вердикт по последнему отчёту    ${DIM}разбор последнего /tmp/multitest-summary-*/summary.txt${NC}"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Привязать к @multitestus_bot    ${DIM}multitest --pair (сводка-альбом и запуск из Telegram)${NC}"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Установить / обновить multitest ${DIM}/usr/local/bin/multitest${NC}"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад${NC}"
        echo
        local mc="" rc=0
        prompt_choice "Выбор [1-4, 0=Назад]: " 4 mc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$mc" = "0" ] && return 0
        case "$mc" in
            1) _menu_exec run_multitest run ;;
            2) _menu_exec analyze_multitest_summary ;;
            3) _menu_exec run_multitest pair ;;
            4) _menu_exec run_multitest install ;;
        esac
    done
}

submenu_optimize() {
    while true; do
        print_header "ТЮНИНГ ЯДРА И СЕТЕВОГО СТЕКА"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Применить всё (sysctl + BBR/CAKE + FD + RPS/XPS + NIC + MSS + journald)"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Исправить только найденное диагностикой (--from-findings)"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Включить Smart Traffic Shaper (CAKE dual-srchost — честный канал)"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Включить сжатый Zram-swap (50% RAM)"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Установить ядро XanMod с BBRv3"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} Откатить сетевые оптимизации (rollback)"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local oc="" rc=0
        prompt_choice "Выбор [1-6, 0=Назад]: " 6 oc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$oc" = "0" ] && return 0
        case "$oc" in
            1) _menu_exec run_optimize "--all" ;;
            2) _menu_exec run_optimize "--from-findings" ;;
            3) _menu_exec opt_shaper ;;
            4) _menu_exec run_optimize "--zram" ;;
            5) _menu_exec run_bbr3_xanmod ;;
            6) _menu_exec run_rollback ;;
        esac
    done
}

submenu_deploy() {
    while true; do
        print_header "РАЗВЕРТЫВАНИЕ И НАСТРОЙКА НОДЫ / МОСТА"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Авто-деплой по Remnawave API ${DIM}(Exit + WARP или РФ-мост с автоподбором)${NC}"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Выборочная установка / починка модулей"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Сменить HTML-шаблон маскировки SNI (/opt/html)"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Смена порта и re-sync UUID инбаундов в Remnawave (node-port)"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Настроить / перерегистрировать Cloudflare WARP SOCKS5"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local dc="" rc=0
        prompt_choice "Выбор [1-5, 0=Назад]: " 5 dc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$dc" = "0" ] && return 0
        case "$dc" in
            1) _menu_exec run_full_install ;;
            2) _menu_exec run_selective_install ;;
            3) _menu_exec change_template ;;
            4) _menu_exec run_node_port_resync ;;
            5) _menu_exec configure_warp_routing ;;
        esac
    done
}

submenu_security() {
    while true; do
        print_header "БЕЗОПАСНОСТЬ, NFTABLES ЩИТ И ANTI-SCAN"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Аудит безопасности (node-mgr doctor)"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Включить / обновить nftables Щит (antiscanner + skipa + DOCKER_GUARD)"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Статус nftables Щита (blocklist, баны, настройки)"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Обновить блок-листы сканеров вручную (blocklist-update)"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Отключить nftables Щит (UFW не трогается)"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} Установить / обновить Fail2ban (CGNAT-safe + DISTINCT portscan)"
        echo -e "    ${ORANGE}${BOLD}[7]${NC} Telegram-уведомления о банах Fail2ban"
        echo -e "    ${ORANGE}${BOLD}[8]${NC} Безопасно сменить SSH-порт (UFW + ssh.socket + Fail2ban)"
        echo -e "    ${ORANGE}${BOLD}[9]${NC} Генератор защитных конфигов offline (protect)"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local sec="" rc=0
        prompt_choice "Выбор [1-9, 0=Назад]: " 9 sec || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$sec" = "0" ] && return 0
        case "$sec" in
            1) _menu_exec run_doctor ;;
            2) _menu_exec shield_cmd "apply" ;;
            3) _menu_exec shield_cmd "status" ;;
            4) _menu_exec update_scanner_blocklists ;;
            5) _menu_exec shield_cmd "disable" ;;
            6) _menu_exec install_fail2ban ;;
            7) _menu_exec configure_telegram_alerts ;;
            8) _menu_exec change_ssh_port ;;
            9) _menu_exec run_protect ;;
        esac
    done
}

submenu_status_logs() {
    while true; do
        print_header "СТАТУС СЛУЖБ И ПРОСМОТР ЛОГОВ"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Общий статус узла и сервисов (status)"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Логи RemnaNode"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Логи Caddy L4 Selfsteal"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Логи Cloudflare WARP"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Логи Fail2ban"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} Логи CGNAT Portscan Watcher"
        echo -e "    ${ORANGE}${BOLD}[7]${NC} Срабатывания Shield / UFW / Drop в ядре"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local lc="" rc=0
        prompt_choice "Выбор [1-7, 0=Назад]: " 7 lc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$lc" = "0" ] && return 0
        case "$lc" in
            1) _menu_exec show_status ;;
            2) _menu_exec show_logs "node" ;;
            3) _menu_exec show_logs "caddy" ;;
            4) _menu_exec show_logs "warp" ;;
            5) _menu_exec show_logs "f2b" ;;
            6) _menu_exec show_logs "portscan" ;;
            7) _menu_exec show_logs "shield" ;;
        esac
    done
}

submenu_update() {
    while true; do
        print_header "ОБНОВЛЕНИЕ КОМПОНЕНТОВ И СКРИПТА"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Безопасно обновить RemnaNode (только при новом digest)"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Обновить все контейнеры (Node, Caddy, WARP, Monitoring) + NetBird"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Обновить сам скрипт node-mgr с GitHub (self-update)"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local uc="" rc=0
        prompt_choice "Выбор [1-3, 0=Назад]: " 3 uc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$uc" = "0" ] && return 0
        case "$uc" in
            1) _menu_exec run_rw_update ;;
            2) _menu_exec update_components ;;
            3) _menu_exec self_update ;;
        esac
    done
}

submenu_system() {
    while true; do
        print_header "NETBIRD, МОНИТОРИНГ, ЭКСПОРТ И УДАЛЕНИЕ"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} Установить / переподключить NetBird Mesh VPN"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} Установить стек мониторинга (cAdvisor + Node Exporter + vmagent)"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} Экспортировать конфигурацию в /etc/remnanode-install.conf"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} Показать план развертывания без изменений (dry-run)"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} Полностью удалить компоненты узла (uninstall)"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Назад в главное меню${NC}"
        echo
        local sc="" rc=0
        prompt_choice "Выбор [1-5, 0=Назад]: " 5 sc || rc=$?
        [ "$rc" -eq "$RC_CANCEL" ] || [ "$sc" = "0" ] && return 0
        case "$sc" in
            1) _menu_exec install_netbird ;;
            2) _menu_exec install_monitoring ;;
            3) _menu_exec export_config ;;
            4) _menu_exec dry_run ;;
            5) _menu_exec uninstall_all ;;
        esac
    done
}

show_main_menu() {
    while true; do
        print_banner
        print_live_statusbar
        echo -e "  ${SLATE}${BOLD}ДИАГНОСТИКА И СЕТЕВЫЕ ПРОВЕРКИ${NC}"
        echo -e "    ${ORANGE}${BOLD}[1]${NC} ${WHITE}Диагностика ноды${NC}       ${DIM}33 чека, Score 0..100, PSI, MSS, порт-аудит, JSON${NC}"
        echo -e "    ${ORANGE}${BOLD}[2]${NC} ${WHITE}Сетевые тесты${NC}          ${DIM}Precheck (подходит ли VPS), L4 Verify, CensorCheck, Geo, IPQuality${NC}"
        echo -e "    ${ORANGE}${BOLD}[3]${NC} ${WHITE}Тюнинг ядра и стека${NC}    ${DIM}sysctl / BBR+CAKE / Shaper / Zram / BBRv3 / rollback${NC}"
        echo
        echo -e "  ${SLATE}${BOLD}РАЗВЕРТЫВАНИЕ И КОНФИГУРАЦИЯ${NC}"
        echo -e "    ${ORANGE}${BOLD}[4]${NC} ${WHITE}Развертывание ноды/моста${NC} ${DIM}Auto-Deploy API (с подбором Exit), Selective, Шаблон, Port/UUID, WARP${NC}"
        echo
        echo -e "  ${SLATE}${BOLD}БЕЗОПАСНОСТЬ И ОБСЛУЖИВАНИЕ${NC}"
        echo -e "    ${ORANGE}${BOLD}[5]${NC} ${WHITE}Безопасность и Щит${NC}     ${DIM}Doctor, nftables Щит, Fail2ban CGNAT, Telegram, SSH-порт${NC}"
        echo -e "    ${ORANGE}${BOLD}[6]${NC} ${WHITE}Статус и Логи${NC}          ${DIM}дашборд служб, логи Node/Caddy/WARP/Fail2ban/Portscan/Shield${NC}"
        echo -e "    ${ORANGE}${BOLD}[7]${NC} ${WHITE}Обновления${NC}             ${DIM}RemnaNode (digest-check), все контейнеры, self-update${NC}"
        echo -e "    ${ORANGE}${BOLD}[8]${NC} ${WHITE}Система и Удаление${NC}     ${DIM}NetBird, Мониторинг, Экспорт конфига, Dry-Run, Uninstall${NC}"
        echo -e "    ${ORANGE}${BOLD}[0]${NC} ${GRAPHITE}Выход${NC}"
        echo
        printf "  ${BOLD}Выбор${NC} ${DIM}[0-8]${NC}: "
        local c=""
        read -r c || exit 0
        echo

        case "$c" in
            1) _menu_exec run_diagnose ;;
            2) submenu_network_tests ;;
            3) submenu_optimize ;;
            4) submenu_deploy ;;
            5) submenu_security ;;
            6) submenu_status_logs ;;
            7) submenu_update ;;
            8) submenu_system ;;
            0|q|Q|quit|exit)
                log_info "Выход."
                exit 0
                ;;
            "")
                continue
                ;;
            *)
                log_warning "Нет такого пункта меню (введите 0-8)"
                sleep 1
                ;;
        esac
    done
}

# ═══════════════════════════════════════════════════════════════════
#  Диспетчер CLI и точка входа
# ═══════════════════════════════════════════════════════════════════
main() {
    _init_env

    if [ -f "$CONFIG_FILE" ] && [ "${NON_INTERACTIVE:-false}" != true ]; then
        load_config_file "$CONFIG_FILE"
    fi

    # Если переданы переменные API в окружении — сразу запускаем авто-деплой
    if [ -n "${REMNAWAVE_API_URL:-}" ] && [ -n "${REMNAWAVE_API_TOKEN:-}" ] && [ -n "${SELF_STEAL_DOMAIN:-}" ]; then
        NON_INTERACTIVE=true
        run_api_auto_deploy
        return 0
    fi

    if [ "${NON_INTERACTIVE:-false}" = true ]; then
        run_full_install
        return 0
    fi

    if [ -t 0 ]; then
        show_main_menu
    else
        run_diagnose
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    cmd="${1:-}"
    if [ $# -gt 0 ]; then shift; fi

    case "$cmd" in
        precheck|fit|--precheck)                     run_precheck ;;
        multitest|mt|bench|vps-tests|--multitest|--bench) run_multitest "${1:-}" "${2:-}" ;;
        auto-deploy|--auto-deploy)         run_api_auto_deploy ;;
        diagnose|diag|--diagnose)          run_diagnose "${1:-full}" ;;
        doctor|--doctor)                   run_doctor ;;
        verify|check|probe|--verify)       run_verify_stack ;;
        censor|censorcheck|--censor)       run_censorcheck "$@" ;;
        geo|geocheck|--geo)                run_geocheck "${1:-}" ;;
        ipquality|ipq|--ipquality)         run_ipquality "${1:-}" ;;
        shield|--shield)                   shield_cmd "${1:-status}" ;;
        blocklist-update|--blocklist-update) update_scanner_blocklists "${1:-}" ;;
        node-port|--node-port)             run_node_port_resync "${1:-}" ;;
        rw-update|--rw-update)             run_rw_update ;;
        optimize|opt|tune|--optimize)      run_optimize "${1:---all}" "${2:-}" ;;
        shape|shaper|--shaper)             _init_env; opt_shaper "${1:-}" ;;
        warp|--warp)                       configure_warp_routing ;;
        ssh-port|ssh|--ssh-port)           change_ssh_port "${1:-}" ;;
        protect|hardening|--protect)       run_protect ;;
        bbr3|kernel|--bbr3)                run_bbr3_xanmod ;;
        rollback|revert|--rollback)        run_rollback ;;
        status|st|--status)                show_status ;;
        logs|--logs)                       show_logs "${1:-node}" ;;
        install|--install)                 run_full_install ;;
        selective|--selective)             run_selective_install ;;
        netbird|--netbird)                 _init_env; install_netbird ;;
        monitoring|--monitoring)           _init_env; install_monitoring ;;
        change-template|--change-template) change_template ;;
        update|--update)                   update_components ;;
        self-update|--self-update)         self_update ;;
        export-config|--export-config)     export_config "${1:-/etc/remnanode-install.conf}" ;;
        dry-run|--dry-run)                 dry_run ;;
        uninstall|--uninstall)             uninstall_all ;;
        --config)
            if [ -n "${1:-}" ] && [ -f "$1" ]; then
                CONFIG_FILE="$1"
                NON_INTERACTIVE=true
                load_config_file "$CONFIG_FILE"
                if [ "${1:-}" = "--dry-run" ] || [ "${2:-}" = "--dry-run" ]; then
                    dry_run
                else
                    main
                fi
            else
                log_error "Укажите существующий файл конфигурации: node-mgr --config /path/to/file"
                exit 1
            fi
            ;;
        menu)                              show_main_menu ;;
        help|-h|--help)                    show_help ;;
        --version|-V)                      echo "node-mgr v${SCRIPT_VERSION}" ;;
        "")                                main ;;
        *)
            log_error "Неизвестная команда: $cmd (используйте: node-mgr --help)"
            exit 2
            ;;
    esac
fi

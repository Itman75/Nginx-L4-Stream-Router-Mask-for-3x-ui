#!/usr/bin/env bash
#
# ==============================================================================
# Production AutoSetup Monoscript: Hardened Master Engine v4.5.0 MyPrivateCloud Ultra
# Architecture: Universal Single-IP / Dual-IP Isolation + Add-On Slave Mode + AWG
# Zero-Leak Frontend: My Private Cloud SSO Hub + Varied Decoy Shield Pool
# ==============================================================================

set -Eeuo pipefail
IFS=$'\n\t'
umask 077
# PATCH_AUDIT_V45_3_APPLIED
# PATCH_SSO_EXCHANGE_BCRYPT_V45_4_APPLIED
# PATCH_UPGRADE_UTILS_GEO_V45_5_APPLIED
# PATCH_POLISH_HARDENING_V45_6_APPLIED

ADDON_REQ_REALITY=0
ADDON_REQ_XHTTP=0
for _cli_arg in "$@"; do
    case "$_cli_arg" in
        --add-reality) ADDON_REQ_REALITY=1 ;;
        --add-xhttp)   ADDON_REQ_XHTTP=1 ;;
        --help|-h)
            echo "Использование: bash $0 [--add-reality] [--add-xhttp]"
            echo "  Без флагов     Интерактивный мастер (Clean / Safe Migration / Add-On Mode)"
            echo "  --add-reality  Добавить Steal/Classic REALITY (+ SSL/Nginx) без перенастройки системы"
            echo "  --add-xhttp    Добавить VLESS xHTTP (ML-KEM-768 + Nginx H2) без перенастройки системы"
            exit 0
            ;;
        *)
            echo -e "\033[0;31m[X] Неизвестный параметр: $_cli_arg (допустимы: --add-reality, --add-xhttp, --help)\033[0m" >&2
            exit 1
            ;;
    esac
done

export LC_ALL=C.UTF-8
export LANG=C.UTF-8
export PYTHONIOENCODING=utf-8
export PYTHONUTF8=1
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

LOCK_FILE="/var/run/hardened-master-engine-v40.lock"
exec 200>"$LOCK_FILE"
chmod 0600 "$LOCK_FILE" 2>/dev/null || true
if ! flock -n 200; then
    echo -e "\033[0;31m[X] Ошибка: Установщик уже выполняется в параллельном процессе.\033[0m" >&2
    exit 1
fi

GREEN='\033[0;32m'
CYAN='\033[0;36m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
WHITE='\033[1;37m'
BOLD='\033[1m'
NC='\033[0m'

log()  { echo -e "${CYAN}[+]${NC} $*"; }
ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
DIE_PRINTED=0
die()  { DIE_PRINTED=1; echo -e "${RED}[X] $* (строка: ${BASH_LINENO[0]:-?})${NC}" >&2; exit 1; }

ROLLBACK_ACTIVE=0
NGINX_PKG_REMOVED=0
NGINX_TEMP_HELD=0
SCRIPT_SELF_PATH=$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]:-$0}")
if [ -z "$SCRIPT_SELF_PATH" ] || [ "$SCRIPT_SELF_PATH" = "bash" ] || [ "$SCRIPT_SELF_PATH" = "-bash" ] || [ ! -f "$SCRIPT_SELF_PATH" ]; then
    SCRIPT_SELF_PATH="/root/install.sh"
fi
WORK_RUN_DIR=$(mktemp -d /run/hardened-master-engine.XXXXXX)
WORK_DISK_TMP=$(mktemp -d /var/tmp/mpc-assets.XXXXXX)
chmod 0700 "$WORK_RUN_DIR" "$WORK_DISK_TMP"
export WORK_RUN_DIR WORK_DISK_TMP
NGINX_PRE_BAK="${WORK_RUN_DIR}/nginx_pre_install_bak"
XUI_PRE_BAK="${WORK_RUN_DIR}/xui_pre_phase3.db"

# shellcheck disable=SC2317
cleanup() {
    local exit_code=${2:-$?}
    trap - ERR EXIT INT TERM
    if [ "${NGINX_TEMP_HELD:-0}" -eq 1 ]; then
        apt-mark unhold nginx >/dev/null 2>&1 || true
        NGINX_TEMP_HELD=0
    fi
    if [ "$exit_code" -ne 0 ] && [ "${ROLLBACK_ACTIVE:-0}" -eq 1 ]; then
        echo -e "\n${YELLOW}[!] Обнаружен сбой. Выполняется автоматический откат из временных снимков...${NC}" >&2
        if [ -d "${NGINX_PRE_BAK:-}" ]; then
            if [ -f "${NGINX_PRE_BAK}/nginx.conf" ]; then
                cp -a "${NGINX_PRE_BAK}/nginx.conf" /etc/nginx/nginx.conf 2>/dev/null || true
            fi
            for _ndir in conf.d stream.d sites-enabled sites-available; do
                if [ -d "${NGINX_PRE_BAK}/${_ndir}" ]; then
                    rm -rf "/etc/nginx/${_ndir}"
                    cp -a "${NGINX_PRE_BAK}/${_ndir}" "/etc/nginx/${_ndir}" 2>/dev/null || true
                fi
            done
            if command -v nginx >/dev/null 2>&1; then
                if nginx -t >/dev/null 2>&1; then
                    systemctl restart nginx 2>/dev/null || true
                fi
            elif [ "${NGINX_PKG_REMOVED:-0}" -eq 1 ]; then
                echo -e "${YELLOW}[ROLLBACK] Бинарник nginx отсутствует после сбоя установки; конфиги восстановлены, бэкап сохранён в ${NGINX_PRE_BAK}.${NC}" >&2
            fi
        fi
        local _need_xui_start=0
        if [ -f "${XUI_PRE_BAK:-}" ] && [ -n "${DB_PATH:-}" ]; then
            systemctl stop x-ui 2>/dev/null || true
            cp -a "$XUI_PRE_BAK" "$DB_PATH" 2>/dev/null || true
            rm -f "${DB_PATH}-wal" "${DB_PATH}-shm" 2>/dev/null || true
            chmod 600 "$DB_PATH" 2>/dev/null || true
            _need_xui_start=1
        fi
        if [ -f /usr/local/x-ui/x-ui.pre_upd.bak ]; then
            systemctl stop x-ui 2>/dev/null || true
            mv -f /usr/local/x-ui/x-ui.pre_upd.bak /usr/local/x-ui/x-ui 2>/dev/null || true
            chmod 0755 /usr/local/x-ui/x-ui 2>/dev/null || true
            if [ -f /usr/bin/x-ui.pre_upd.bak ]; then
                mv -f /usr/bin/x-ui.pre_upd.bak /usr/bin/x-ui 2>/dev/null || true
                chmod 0755 /usr/bin/x-ui 2>/dev/null || true
            fi
            if [ -f /etc/systemd/system/x-ui.service.pre_upd.bak ]; then
                mv -f /etc/systemd/system/x-ui.service.pre_upd.bak /etc/systemd/system/x-ui.service 2>/dev/null || true
                chmod 0644 /etc/systemd/system/x-ui.service 2>/dev/null || true
            fi
            if [ -f /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.bak ]; then
                mv -f /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.bak /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf 2>/dev/null || true
                chmod 0644 /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf 2>/dev/null || true
            fi
            if [ -f /usr/local/libexec/3x-ui-pg-maintenance.pre_upd.bak ]; then
                mv -f /usr/local/libexec/3x-ui-pg-maintenance.pre_upd.bak /usr/local/libexec/3x-ui-pg-maintenance 2>/dev/null || true
                chmod 0755 /usr/local/libexec/3x-ui-pg-maintenance 2>/dev/null || true
            fi
            systemctl daemon-reload 2>/dev/null || true
            _need_xui_start=1
        fi
        local _rb_bin_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
        local _rb_f _rb_orig _rb_abs _rb_changed=0
        for _rb_f in /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.bak "${_rb_bin_dir}"/xray*.pre_upd.bak "${_rb_bin_dir}"/*.dat.pre_upd.bak "${_rb_bin_dir}"/mtg-linux-*.pre_upd.bak; do
            [ -e "$_rb_f" ] || [ -L "$_rb_f" ] || continue
            _rb_orig="${_rb_f%.pre_upd.bak}"
            mv -Tf "$_rb_f" "$_rb_orig" 2>/dev/null || true
            if [[ "$_rb_orig" == *.conf ]] || [[ "$_rb_orig" == *.dat ]]; then
                [ -L "$_rb_orig" ] || chmod 0644 "$_rb_orig" 2>/dev/null || true
            else
                [ -L "$_rb_orig" ] || chmod 0755 "$_rb_orig" 2>/dev/null || true
            fi
            _rb_changed=1
        done
        for _rb_abs in /etc/systemd/system/x-ui.service.pre_upd.absent /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.absent /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.absent; do
            if [ -f "$_rb_abs" ]; then
                rm -f "${_rb_abs%.pre_upd.absent}" "$_rb_abs" 2>/dev/null || true
                _rb_changed=1
            fi
        done
        if [ "$_rb_changed" -eq 1 ]; then
            systemctl daemon-reload 2>/dev/null || true
        fi
        if [ "${_need_xui_start:-0}" -eq 1 ] && [ -f /etc/systemd/system/x-ui.service ]; then
            systemctl start x-ui 2>/dev/null || true
        fi
        if ! grep -qE '^\s*nameserver\s+127\.0\.0\.1\b' /etc/resolv.conf 2>/dev/null; then
            if declare -F restore_resolv_backup >/dev/null 2>&1; then
                restore_resolv_backup || true
            fi
        fi
    fi
    rm -rf /tmp/xray_unpack /tmp/xui_upd_unpack /usr/local/bin/myprivatecloud_core.py.tmp* /usr/local/bin/myprivatecloud_utils.py.tmp* /usr/local/bin/hardcore_dpi_audit.sh.tmp* /tmp/hardcore_dpi_audit_*.tmp /root/hardcore_dpi_audit_*.tmp /tmp/vpn_unified_creds.txt /tmp/3xui_install.log /tmp/3x-ui-install.sh /tmp/acme-install.sh /tmp/xray-*.zip* /tmp/x-ui-linux-*.tar.gz /tmp/agh.tar.gz /tmp/agh_checksums.txt /tmp/*.sha256sum /tmp/nginx_prev_sni_map.txt /tmp/nginx_signing.key.tmp /tmp/xui_stage2_* /tmp/awg-kernel-src /tmp/awg-tools-build /tmp/ufw_before_pre_b10.bak /tmp/ufw_before6_pre_b10.bak /tmp/resolv.conf.pre_geo_bak /tmp/resolv.conf.pre_geo_bak.symlink /tmp/resolv.conf.agh_bak /tmp/nsswitch.conf.agh_bak /tmp/ssh_cfg_bak.* /etc/ssh/sshd_config.d/00-00-hardening.conf.tmp /etc/nginx/*.tmp /etc/nginx/conf.d/*.tmp /etc/nginx/stream.d/*.tmp /etc/nginx/snippets/*.tmp /etc/systemd/system/*.tmp /etc/systemd/system/*.d/*.tmp /etc/amnezia/amneziawg/*.tmp /opt/AdGuardHome/*.tmp /etc/myprivatecloud/*.tmp /swapfile.tmp /etc/fstab.tmp /usr/local/bin/zram-swap.sh.tmp "${XUI_PRE_BAK:-}" 2>/dev/null || true
    rm -rf "${WORK_DISK_TMP:-}" 2>/dev/null || true
    if [ "$exit_code" -eq 0 ] || [ "${NGINX_PKG_REMOVED:-0}" -eq 0 ] || command -v nginx >/dev/null 2>&1; then
        rm -rf "${NGINX_PRE_BAK:-}" "${WORK_RUN_DIR:-}" 2>/dev/null || true
    fi
    if [ "$exit_code" -ne 0 ] && [ "${DIE_PRINTED:-0}" -eq 0 ]; then
        echo -e "\n${RED}[X] Скрипт аварийно прерван на строке ${1:-unknown} (код: ${exit_code}).${NC}" >&2
    fi
    exit "$exit_code"
}
trap 'cleanup $LINENO' ERR EXIT
trap 'cleanup $LINENO 130' INT
trap 'cleanup $LINENO 143' TERM

clear 2>/dev/null || true
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  Hardened Master Engine v4.5.0 (Universal Single/Dual-IP + Add-On Mode)   ${NC}"
echo -e "${CYAN}   Clean Setup / Safe Migration / Add-On Mode + Nginx L4            ${NC}"
echo -e "${WHITE}  3X-UI v3.13.5 + Xray Core v26.12.22 + Nginx 1.31.11+ + ML-KEM-768    ${NC}"
echo -e "${WHITE}  UDP Defaults: Hy2 (:40443), AWG Native (:41443), AWG v3 (:42443)       ${NC}"
echo -e "${WHITE}  Stealth SSO Hub: MyPrivateCloud In-Memory Portal (3X-UI / AWG / AGH)   ${NC}"
echo -e "${WHITE}  Ingress Shield: Zero-SNI + Port 80 444 Drop + Live Fallback 9443   ${NC}"
echo -e "${WHITE}  Universal WAN Engine (Tier 1-4) + Dual-Sync Matrix Reconciliation  ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

if [ "$EUID" -ne 0 ]; then
    die "Пожалуйста, запустите установщик с правами суперпользователя root (через sudo)."
fi

# Инициализация системных переменных для строгого режима set -u
LE_EMAIL=""
TARGET_SSH_PORT="22"
ROOT_PASSWORD=""
NEW_USERNAME=""
NEW_USER_PASS=""
HY2_PORT="40443"
NATIVE_AWG_PORT="41443"
AWG_V3_PORT="42443"
ENABLE_NATIVE_AWG=1
ENABLE_STEAL=1
ENABLE_CLASSIC=0
ENABLE_XHTTP=1
ENABLE_HY2=0
ENABLE_AWG_V3=0
ENABLE_AGH=0
AGH_DOMAIN=""
AGH_USER="admin"
AGH_PASS=""
AGH_CLIENT_ID=""
AGH_RAM_TELEMETRY="0"
PRIMARY_DOMAIN=""
NODE_DOMAIN=""
NET_TOPOLOGY="single"
ADMIN_IF=""
ADMIN_LOCAL_IP=""
ADMIN_PUBLIC_IP=""
ADMIN_GW=""
ADMIN_SUBNET=""
VPN_IF=""
VPN_LOCAL_IP=""
VPN_PUBLIC_IP=""
VPN_GW=""
VPN_SUBNET=""
USE_PBR_DUAL=0

# Загрузка ранее сохраненных канонических параметров
if [ -f /etc/myprivatecloud/config.env ]; then
    # shellcheck source=/dev/null
    . /etc/myprivatecloud/config.env 2>/dev/null || true
fi

PRIMARY_DOMAIN="${PRIMARY_DOMAIN:-}"
NODE_DOMAIN="${NODE_DOMAIN:-}"
NET_TOPOLOGY="${NET_TOPOLOGY:-single}"
ADMIN_LOCAL_IP="${ADMIN_LOCAL_IP:-}"
VPN_LOCAL_IP="${VPN_LOCAL_IP:-}"
GEO_PROFILE="2"
INSTALL_MODE="1"
SSL_ENGINE_CHOICE="1"
SSL_BASE_DIR="/etc/letsencrypt/live"
ENABLE_BBR_TUNING=1
DISABLE_IPV6=0
ENABLE_AUTO_UPDATE=0
BLOCK_PING=0
CHANGE_ROOT_PASS=0
CREATE_USER=0
SETUP_KEYS=0
EXISTING_DB_PATH=""
export EXISTING_DB_PATH
# HARDCORE_PREUPDATE_AND_AUDIT_PATCH_V1
# HARDCORE_PREUPDATE_AND_AUDIT_PATCH_V2
PRE_UPGRADE_DONE=0
PRE_UTILS_DONE=0
PRE_UPD_CHOICE="0"
PRE_UTILS_CHOICE="0"
IS_COMBAT_HOST=0

rm -f /usr/share/keyrings/nginx-archive-keyring.gpg.tmp 2>/dev/null || true
if [ -f /etc/apt/sources.list.d/nginx.list ] && [ ! -s /usr/share/keyrings/nginx-archive-keyring.gpg ]; then
    rm -f /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx 2>/dev/null || true
fi
AMNEZIA_KEY_DEFERRED=0
AMNEZIA_KEY_VALID=0
if [ -s /etc/apt/keyrings/amnezia.gpg ]; then
    if command -v gpg >/dev/null 2>&1; then
        if gpg --no-default-keyring --keyring /etc/apt/keyrings/amnezia.gpg --list-keys 4166F2C257290828 >/dev/null 2>&1; then
            AMNEZIA_KEY_VALID=1
        fi
    else
        AMNEZIA_KEY_DEFERRED=1
    fi
fi
if [ "$AMNEZIA_KEY_DEFERRED" -eq 0 ]; then
    for apt_f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$apt_f" ] || continue
        if grep -qiE 'launchpadcontent\.net/amnezia|launchpad\.net/amnezia|amnezia/ppa' "$apt_f" 2>/dev/null; then
            if [ "$AMNEZIA_KEY_VALID" -ne 1 ] || ! grep -q '/etc/apt/keyrings/amnezia.gpg' "$apt_f" 2>/dev/null; then
                rm -f "$apt_f" 2>/dev/null || true
            fi
        fi
    done
    if [ "$AMNEZIA_KEY_VALID" -ne 1 ]; then
        rm -f /etc/apt/sources.list.d/amnezia.list /etc/apt/keyrings/amnezia.gpg 2>/dev/null || true
    fi
fi
if [ -f /usr/share/keyrings/nginx-archive-keyring.gpg ] && [ ! -s /usr/share/keyrings/nginx-archive-keyring.gpg ]; then
    rm -f /usr/share/keyrings/nginx-archive-keyring.gpg 2>/dev/null || true
fi

mkdir -p /etc/needrestart/conf.d
printf "%s\n" "\$nrconf{restart} = 'a';" > /etc/needrestart/conf.d/99-disable-auto-restart.conf.tmp 2>/dev/null || true
mv -f /etc/needrestart/conf.d/99-disable-auto-restart.conf.tmp /etc/needrestart/conf.d/99-disable-auto-restart.conf 2>/dev/null || true
chmod 0644 /etc/needrestart/conf.d/99-disable-auto-restart.conf 2>/dev/null || true

if [ -f /etc/os-release ]; then
    # shellcheck source=/dev/null
    . /etc/os-release
    OS_ID="${ID:-}"
    OS_VER_ID="${VERSION_ID:-}"
    OS_CODENAME="${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
    if [ -z "$OS_CODENAME" ]; then
        OS_CODENAME=$(lsb_release -cs 2>/dev/null || echo "")
    fi
    if [ -z "$OS_CODENAME" ] && [ "$OS_ID" = "debian" ]; then
        if grep -qiE 'forky' /etc/os-release /etc/debian_version 2>/dev/null; then
            OS_CODENAME="forky"
        elif grep -qiE 'trixie' /etc/os-release /etc/debian_version 2>/dev/null; then
            OS_CODENAME="trixie"
        elif grep -qiE 'testing|sid' /etc/os-release /etc/debian_version 2>/dev/null; then
            OS_CODENAME="testing"
        fi
    fi

    OS_COMPATIBLE=0
    if [ "$OS_ID" = "ubuntu" ]; then
        if [ -n "$OS_VER_ID" ]; then
            MAJOR_VER=$(echo "$OS_VER_ID" | cut -d. -f1)
            if [[ "$MAJOR_VER" =~ ^[0-9]+$ ]] && [ "$MAJOR_VER" -ge 22 ]; then
                OS_COMPATIBLE=1
            fi
        elif [[ "$OS_CODENAME" =~ ^(jammy|noble|plucky|questing|resolute|testing)$ ]]; then
            OS_COMPATIBLE=1
        fi
    elif [ "$OS_ID" = "debian" ]; then
        if [ -n "$OS_VER_ID" ]; then
            MAJOR_VER=$(echo "$OS_VER_ID" | cut -d. -f1)
            if [[ "$MAJOR_VER" =~ ^[0-9]+$ ]] && [ "$MAJOR_VER" -ge 12 ]; then
                OS_COMPATIBLE=1
            fi
        elif [[ "$OS_CODENAME" =~ ^(bookworm|trixie|forky|testing)$ ]]; then
            OS_COMPATIBLE=1
        fi
    fi

    if [ "$OS_COMPATIBLE" -ne 1 ]; then
        die "ОС ${PRETTY_NAME:-$OS_ID $OS_VER_ID} ($OS_CODENAME) не поддерживается. Разрешены строго Ubuntu 22.04+ / 24.04+ / 26.04+ или Debian 12+ / 13+."
    fi
    ok "Операционная система валидирована: ${PRETTY_NAME:-$OS_ID $OS_VER_ID} ($OS_CODENAME)"
else
    die "Не удалось определить параметры дистрибутива."
fi

VIRT_TYPE=$(systemd-detect-virt 2>/dev/null || echo "none")

# =============================================================
#  ДИНАМИЧЕСКИЙ ТИРИНГ РЕСУРСОВ И МНОГОЯДЕРНАЯ ОПТИМИЗАЦИЯ
# =============================================================
TOTAL_RAM_MB=$(free -m 2>/dev/null | awk '/Mem:/ {print $2}' || echo "1024")
CPU_CORES=$(nproc 2>/dev/null || echo "1")

# Расчет 16-ричной битовой маски ядер (32-битные группы через запятую для sysfs RPS/XPS)
calc_cpu_mask() {
    local cores="${1:-1}"
    if ! [[ "$cores" =~ ^[0-9]+$ ]] || [ "$cores" -lt 1 ]; then
        cores=1
    fi
    if [ "$cores" -gt 256 ]; then
        cores=256
    fi
    local full_chunks=$(( cores / 32 ))
    local rem=$(( cores % 32 ))
    local parts=()
    if [ "$rem" -gt 0 ]; then
        local top_val=$(( (1 << rem) - 1 ))
        parts+=("$(printf '%x' "$top_val")")
    fi
    local i=0
    while [ "$i" -lt "$full_chunks" ]; do
        parts+=("ffffffff")
        i=$(( i + 1 ))
    done
    ( IFS=','; printf '%s' "${parts[*]}" )
}
CPU_MASK=$(calc_cpu_mask "$CPU_CORES")

# Динамический расчет квот оперативной памяти и воркеров
SYSCTL_RMEM_MAX="67108864"
SYSCTL_WMEM_MAX="67108864"
SYSCTL_TCP_RMEM="4096 87380 67108864"
SYSCTL_TCP_WMEM="4096 65536 67108864"
SYSCTL_SOMAXCONN="65535"
SYSCTL_TW_BUCKETS="524288"
SYSCTL_RPS_ENTRIES="32768"
JOURNALD_RUNTIME_MAX="16M"
NGINX_WORKER_CONNS="65535"
NGINX_H2_RECV_BUF="1m"
NGINX_H2_PREREAD="512k"
NGINX_H2_CHUNK="64k"
NGINX_XHTTP_BUF="64k"
NGINX_XHTTP_BUFS="8 64k"
NGINX_XHTTP_BUSY="128k"
NGINX_XHTTP_BODY_BUF="512k"
NGINX_STREAM_BUF="64k"
NGINX_XHTTP_KEEPALIVE="64"
AGH_CACHE_SIZE="8388608"
BUILD_MAKEFLAGS=""

if [ "$TOTAL_RAM_MB" -lt 750 ]; then
    # Micro-Profile (512 MB RAM)
    SYSCTL_RMEM_MAX="16777216"
    SYSCTL_WMEM_MAX="16777216"
    SYSCTL_TCP_RMEM="4096 87380 16777216"
    SYSCTL_TCP_WMEM="4096 65536 16777216"
    SYSCTL_SOMAXCONN="16384"
    SYSCTL_TW_BUCKETS="131072"
    SYSCTL_RPS_ENTRIES="8192"
    SYSCTL_UDP_MEM="4096 8192 16384"
    NF_CONNTRACK_MAX="32768"
    JOURNALD_RUNTIME_MAX="8M"
    NGINX_WORKER_CONNS="16384"
    NGINX_H2_RECV_BUF="512k"
    NGINX_H2_PREREAD="256k"
    NGINX_H2_CHUNK="32k"
    NGINX_XHTTP_BUF="32k"
    NGINX_XHTTP_BUFS="8 32k"
    NGINX_XHTTP_BUSY="64k"
    NGINX_XHTTP_BODY_BUF="256k"
    NGINX_STREAM_BUF="32k"
    NGINX_XHTTP_KEEPALIVE="32"
    AGH_CACHE_SIZE="2097152"
    BUILD_MAKEFLAGS="-j1"
    XUI_GOMEMLIMIT="75MiB"
    XUI_GOGC="30"
    XUI_MEM_HIGH="150M"
    XUI_MEM_MAX="220M"
    AGH_GOMEMLIMIT="100MiB"
    AGH_MEM_HIGH="130M"
    AGH_MEM_MAX="180M"
    FASTAPI_MEM_HIGH="70M"
    AGH_TMPFS_SIZE="16M"
    FASTAPI_MEM_MAX="110M"
    FASTAPI_WORKERS="1"
elif [ "$TOTAL_RAM_MB" -lt 1400 ]; then
    # Low-Memory Profile (1 GB RAM)
    SYSCTL_UDP_MEM="16384 32768 65536"
    NF_CONNTRACK_MAX="131072"
    XUI_GOMEMLIMIT="110MiB"
    XUI_GOGC="50"
    XUI_MEM_HIGH="220M"
    XUI_MEM_MAX="320M"
    AGH_GOMEMLIMIT="210MiB"
    AGH_MEM_HIGH="260M"
    AGH_MEM_MAX="340M"
    FASTAPI_MEM_HIGH="90M"
    AGH_TMPFS_SIZE="32M"
    FASTAPI_MEM_MAX="150M"
    FASTAPI_WORKERS="1"
elif [ "$TOTAL_RAM_MB" -lt 3500 ]; then
    # Standard Profile (1.5-2 GB RAM + ZRAM)
    SYSCTL_UDP_MEM="32768 65536 131072"
    NF_CONNTRACK_MAX="262144"
    XUI_GOMEMLIMIT="280MiB"
    XUI_GOGC="70"
    XUI_MEM_HIGH="380M"
    XUI_MEM_MAX="520M"
    AGH_GOMEMLIMIT="260MiB"
    AGH_MEM_HIGH="320M"
    AGH_MEM_MAX="440M"
    FASTAPI_MEM_HIGH="110M"
    AGH_TMPFS_SIZE="32M"
    FASTAPI_MEM_MAX="170M"
    FASTAPI_WORKERS="1"
    if [ "$TOTAL_RAM_MB" -lt 1800 ]; then
        BUILD_MAKEFLAGS="-j1"
    fi
elif [ "$TOTAL_RAM_MB" -lt 7500 ]; then
    # High-Load Profile (4 GB RAM)
    SYSCTL_UDP_MEM="65536 131072 262144"
    NF_CONNTRACK_MAX="524288"
    XUI_GOMEMLIMIT="1024MiB"
    XUI_GOGC="100"
    XUI_MEM_HIGH="1400M"
    XUI_MEM_MAX="1800M"
    AGH_GOMEMLIMIT="512MiB"
    AGH_MEM_HIGH="650M"
    AGH_MEM_MAX="850M"
    FASTAPI_MEM_HIGH="150M"
    NGINX_H2_RECV_BUF="2m"
    NGINX_H2_PREREAD="1m"
    NGINX_H2_CHUNK="64k"
    NGINX_XHTTP_BUF="128k"
    NGINX_XHTTP_BUFS="8 128k"
    NGINX_XHTTP_BUSY="256k"
    NGINX_XHTTP_BODY_BUF="1m"
    NGINX_STREAM_BUF="128k"
    NGINX_XHTTP_KEEPALIVE="128"
    AGH_TMPFS_SIZE="64M"
    FASTAPI_MEM_MAX="250M"
    FASTAPI_WORKERS="1"
else
    # Enterprise Profile (8 GB+ RAM)
    SYSCTL_UDP_MEM="65536 131072 262144"
    NF_CONNTRACK_MAX="524288"
    XUI_GOMEMLIMIT="2048MiB"
    XUI_GOGC="100"
    XUI_MEM_HIGH="2800M"
    XUI_MEM_MAX="3500M"
    AGH_GOMEMLIMIT="768MiB"
    AGH_MEM_HIGH="1024M"
    AGH_MEM_MAX="1280M"
    FASTAPI_MEM_HIGH="180M"
    NGINX_H2_RECV_BUF="2m"
    NGINX_H2_PREREAD="1m"
    NGINX_H2_CHUNK="64k"
    NGINX_XHTTP_BUF="128k"
    NGINX_XHTTP_BUFS="8 128k"
    NGINX_XHTTP_BUSY="256k"
    NGINX_XHTTP_BODY_BUF="1m"
    NGINX_STREAM_BUF="128k"
    NGINX_XHTTP_KEEPALIVE="128"
    AGH_TMPFS_SIZE="64M"
    FASTAPI_MEM_MAX="280M"
    FASTAPI_WORKERS="1"
fi

ok "Аппаратный профиль: ${GREEN}${CPU_CORES} vCPU${NC} / ${GREEN}${TOTAL_RAM_MB} MB RAM${NC} (Xray: ${XUI_GOMEMLIMIT}, RPS-маска: 0x${CPU_MASK})"

patch_amnezia_dkms_kernel_compat() {
    local dkms_dirs=()
    shopt -s nullglob
    dkms_dirs=(/usr/src/amneziawg-*)
    shopt -u nullglob

    [ "${#dkms_dirs[@]}" -gt 0 ] || return 0

    local root_dir target_header
    for root_dir in "${dkms_dirs[@]}"; do
        [ -d "$root_dir" ] || continue
        target_header=""
        if [ -f "${root_dir}/compat/compat.h" ]; then
            target_header="${root_dir}/compat/compat.h"
        elif [ -f "${root_dir}/src/compat/compat.h" ]; then
            target_header="${root_dir}/src/compat/compat.h"
        fi
        [ -n "$target_header" ] || continue

        log "Проверка/применение патча совместимости udp_tunnel (PR #265) к ${target_header}..."
        local rc=0
        TARGET_HEADER="$target_header" python3 - << 'EOF_AWG_COMPAT' || rc=$?
import os, re, sys

hp = os.environ["TARGET_HEADER"]
with open(hp, "r", encoding="utf-8", errors="ignore") as f:
    txt = f.read()

pr265_block = """/* PR #265: signature-based udp_tunnel sock/socket compat */
#ifndef __compat_udp_tunnel_sock_patched
#define __compat_udp_tunnel_sock_patched 1
#include <net/udp_tunnel.h>
static inline void __compat_setup_udp_tunnel_sock(struct net *net, struct sock *sk, struct udp_tunnel_sock_cfg *cfg)
{
    setup_udp_tunnel_sock(net, __builtin_choose_expr(
        __builtin_types_compatible_p(typeof(&setup_udp_tunnel_sock),
            void (*)(struct net *, struct sock *, struct udp_tunnel_sock_cfg *)),
        sk, sk->sk_socket), cfg);
}
#define setup_udp_tunnel_sock(net, sk, cfg) __compat_setup_udp_tunnel_sock((net), (sk), (cfg))
static inline void __compat_udp_tunnel_sock_release(struct sock *sk)
{
    udp_tunnel_sock_release(__builtin_choose_expr(
        __builtin_types_compatible_p(typeof(&udp_tunnel_sock_release), void (*)(struct sock *)),
        sk, sk->sk_socket));
}
#define udp_tunnel_sock_release(sk) __compat_udp_tunnel_sock_release(sk)
#endif"""

lines = txt.splitlines(keepends=True)
stack = []
ver7_blocks = []
pat_ver7 = re.compile(r"^\s*#\s*if\b.*LINUX_VERSION_CODE.*KERNEL_VERSION\s*\(\s*7\b")
pat_if = re.compile(r"^\s*#\s*(?:if|ifdef|ifndef)\b")
pat_endif = re.compile(r"^\s*#\s*endif\b")
for idx, ln in enumerate(lines):
    if pat_if.match(ln):
        stack.append((idx, bool(pat_ver7.match(ln))))
    elif pat_endif.match(ln) and stack:
        s_idx, is_v7 = stack.pop()
        if is_v7:
            ver7_blocks.append((s_idx, idx))

nested_v7 = False
target_span = None
for s_idx, e_idx in ver7_blocks:
    blk = "".join(lines[s_idx : e_idx + 1])
    if "setup_udp_tunnel_sock" in blk or "__compat_udp_tunnel_sock_patched" in blk:
        nested_v7 = True
        target_span = (s_idx, e_idx)
        break

if not nested_v7 and "__compat_udp_tunnel_sock_patched" in txt and re.search(r"^[ \t]*#define[ \t]+udp_tunnel_sock_release\(", txt, re.M):
    sys.exit(2)

changed = False
multiline_setup_re = re.compile(r"^[ \t]*#define[ \t]+setup_udp_tunnel_sock\b(?:[^\n]*\\\n)*[^\n]*sk->sk_socket[^\n]*\n?", re.M)
multiline_rel_re = re.compile(r"^[ \t]*#define[ \t]+udp_tunnel_sock_release\b(?:[^\n]*\\\n)*[^\n]*\n?", re.M)
incomplete_pr265_re = re.compile(r"/\* PR #265:.*?#ifndef __compat_udp_tunnel_sock_patched.*?#endif\n?", re.S)

if target_span is not None:
    s_idx, e_idx = target_span
    if s_idx > 0 and re.search(r"Kernel 7\.0\+ compatibility backport|PR #265:", lines[s_idx - 1]):
        s_idx -= 1
    head = multiline_rel_re.sub("", "".join(lines[:s_idx]))
    tail = multiline_rel_re.sub("", "".join(lines[e_idx + 1 :]))
    txt = head + pr265_block + "\n" + tail
    changed = True
elif "__compat_udp_tunnel_sock_patched" in txt and not re.search(r"^[ \t]*#define[ \t]+udp_tunnel_sock_release\(", txt, re.M):
    txt = incomplete_pr265_re.sub(pr265_block + "\n", txt, count=1)
    changed = True
elif multiline_setup_re.search(txt):
    txt = multiline_rel_re.sub("", txt)
    txt = multiline_setup_re.sub(pr265_block + "\n", txt, count=1)
    changed = True

if changed:
    tmp = hp + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(txt)
    os.chmod(tmp, 0o644)
    os.replace(tmp, hp)
    sys.exit(0)
sys.exit(2)
EOF_AWG_COMPAT
        if [ "$rc" -eq 0 ]; then
            chmod 0644 "$target_header"
            ok "Заголовочный файл ${target_header} пропатчен (PR #265)."
        elif [ "$rc" -ne 2 ]; then
            warn "Не удалось применить патч совместимости к ${target_header}."
        fi
    done
}

wait_for_apt_lock() {
    local max_wait=120
    local count=0
    while :; do
        local locked=0
        if command -v fuser >/dev/null 2>&1; then
            if fuser /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock /var/lib/dpkg/lock >/dev/null 2>&1; then
                locked=1
            fi
        else
            if pgrep -x apt-get >/dev/null 2>&1 || pgrep -x dpkg >/dev/null 2>&1 || pgrep -x unattended-upgrade >/dev/null 2>&1; then
                locked=1
            fi
        fi
        [ "$locked" -eq 0 ] && break
        if [ "$count" -ge "$max_wait" ]; then
            die "Блокировка APT удерживается другим процессом (dpkg/unattended-upgrades) более ${max_wait}с."
        fi
        if [ "$count" -eq 0 ]; then
            log "Ожидание завершения фонового обновления пакетов..."
        fi
        sleep 2
        count=$((count + 2))
    done
    return 0
}

log "Первичная подготовка системных утилит (Профиль: ${CPU_CORES} vCPU / ${TOTAL_RAM_MB} MB RAM)..."
wait_for_apt_lock
dpkg --configure -a >/dev/null 2>&1 || true

write_resolv_conf_safe() {
    local src_tmp="$1"
    if [ -e /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ] && command -v chattr >/dev/null 2>&1; then
        chattr -i /etc/resolv.conf 2>/dev/null || true
    fi
    if ! mv -Tf "$src_tmp" /etc/resolv.conf 2>/dev/null; then
        cat "$src_tmp" > /etc/resolv.conf 2>/dev/null || { rm -f "$src_tmp"; return 1; }
        rm -f "$src_tmp"
    fi
    chmod 0644 /etc/resolv.conf 2>/dev/null || true
    return 0
}

save_resolv_backup() {
    if [ -L /etc/resolv.conf ] && [ ! -f /tmp/resolv.conf.pre_geo_bak.symlink ]; then
        readlink /etc/resolv.conf > /tmp/resolv.conf.pre_geo_bak.symlink 2>/dev/null || true
    fi
    if [ -e /etc/resolv.conf ] && [ ! -f /tmp/resolv.conf.pre_geo_bak ]; then
        cp -L /etc/resolv.conf /tmp/resolv.conf.pre_geo_bak 2>/dev/null || true
    fi
}

restore_resolv_backup() {
    if [ -e /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ] && command -v chattr >/dev/null 2>&1; then
        chattr -i /etc/resolv.conf 2>/dev/null || true
    fi
    if [ -s /tmp/resolv.conf.pre_geo_bak.symlink ]; then
        local _r_tgt
        _r_tgt=$(cat /tmp/resolv.conf.pre_geo_bak.symlink 2>/dev/null || true)
        if [ -n "$_r_tgt" ]; then
            ln -sfn "$_r_tgt" /etc/resolv.conf 2>/dev/null || true
            return 0
        fi
    fi
    if [ -s /tmp/resolv.conf.pre_geo_bak ]; then
        cp -f /tmp/resolv.conf.pre_geo_bak /etc/resolv.conf 2>/dev/null || true
        chmod 0644 /etc/resolv.conf 2>/dev/null || true
    fi
}

if [ -e /etc/resolv.conf ] && grep -qE '^\s*nameserver\s+127\.0\.0\.(1|53)\b' /etc/resolv.conf 2>/dev/null; then
    if ! getent ahosts deb.debian.org >/dev/null 2>&1 && ! getent ahosts archive.ubuntu.com >/dev/null 2>&1; then
        warn "Обнаружен неактивный локальный DNS (127.0.0.1 / 127.0.0.53). Временное переключение /etc/resolv.conf для APT bootstrap..."
        save_resolv_backup
        cat << 'EOF_BOOT_DNS' > /etc/resolv.conf.tmp
nameserver 1.1.1.1
nameserver 77.88.8.8
nameserver 8.8.8.8
EOF_BOOT_DNS
        write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось временно обновить /etc/resolv.conf."
    fi
fi

# Очистка кэша APT для освобождения буферов памяти перед установкой
apt-get clean -q >/dev/null 2>&1 || true
apt-get -o DPkg::Lock::Timeout=120 update -q >/dev/null 2>&1 || true
wait_for_apt_lock

# Минимально необходимый набор базовых утилит
BASE_BOOTSTRAP_PKGS=(
    curl iproute2 openssl gawk python3 python3-bcrypt
    unzip jq sqlite3 gnupg psmisc ca-certificates
)

if ! apt-get -o DPkg::Lock::Timeout=120 install -y "${BASE_BOOTSTRAP_PKGS[@]}" -q --no-install-recommends >/dev/null 2>&1; then
    warn "Повторная установка базовых пакетов с выводом диагностики..."
    wait_for_apt_lock
    apt-get -o DPkg::Lock::Timeout=120 update -q || true
    apt-get -o DPkg::Lock::Timeout=120 install -y "${BASE_BOOTSTRAP_PKGS[@]}" -q --no-install-recommends || die "Сбой установки базовых пакетов APT."
fi

# Контрольная проверка наличия критических утилит
MISSING_CRITICAL=()
for tool in curl sqlite3 jq openssl python3 awk ip ss gpg fuser unzip; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        MISSING_CRITICAL+=("$tool")
    fi
done
if ! python3 -c "import bcrypt" >/dev/null 2>&1; then
    MISSING_CRITICAL+=("python3-bcrypt")
fi

if [ "${#MISSING_CRITICAL[@]}" -gt 0 ]; then
    die "Критические базовые утилиты не установлены: ${MISSING_CRITICAL[*]}. Проверьте доступ к сети и репозиториям APT."
fi

if [ "${AMNEZIA_KEY_DEFERRED:-0}" -eq 1 ]; then
    AMNEZIA_KEY_VALID=0
    if [ -s /etc/apt/keyrings/amnezia.gpg ] && gpg --no-default-keyring --keyring /etc/apt/keyrings/amnezia.gpg --list-keys 4166F2C257290828 >/dev/null 2>&1; then
        AMNEZIA_KEY_VALID=1
    fi
    for apt_f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$apt_f" ] || continue
        if grep -qiE 'launchpadcontent\.net/amnezia|launchpad\.net/amnezia|amnezia/ppa' "$apt_f" 2>/dev/null; then
            if [ "$AMNEZIA_KEY_VALID" -ne 1 ] || ! grep -q '/etc/apt/keyrings/amnezia.gpg' "$apt_f" 2>/dev/null; then
                rm -f "$apt_f" 2>/dev/null || true
            fi
        fi
    done
    if [ "$AMNEZIA_KEY_VALID" -ne 1 ]; then
        rm -f /etc/apt/sources.list.d/amnezia.list /etc/apt/keyrings/amnezia.gpg 2>/dev/null || true
    fi
    AMNEZIA_KEY_DEFERRED=0
fi

ok "Базовые утилиты готовы к работе (минимальный footprint)."

USED_TCP_PORTS_REG=()
USED_UDP_PORTS_REG=()

validate_port() {
    local p="${1:-}"
    if [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -ge 1024 ] && [ "$p" -le 65535 ]; then
        return 0
    fi
    return 1
}

validate_ssh_port() {
    local p="${1:-}"
    if [[ "$p" =~ ^[0-9]+$ ]] && { [ "$p" -eq 22 ] || { [ "$p" -ge 1024 ] && [ "$p" -le 65535 ]; }; }; then
        return 0
    fi
    return 1
}

is_tcp_port_free() {
    local p="$1"
    local mode="${2:-}"
    case "$p" in
        22|53|80|443|3000|8088|9443|11111|20443|62789) return 1 ;;
    esac
    local used
    for used in "${USED_TCP_PORTS_REG[@]:-}"; do
        if [ -n "$used" ] && [ "$used" = "$p" ]; then
            return 1
        fi
    done
    if command -v ss >/dev/null 2>&1; then
        if [ "$mode" = "strict" ]; then
            if [ "$p" = "${SSH_ACTIVE_PORT:-}" ]; then
                if ss -tlnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /(sshd|"ssh"|systemd)/ {f=1} END {exit !f}'; then
                    return 1
                fi
            else
                if ss -tlnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /(sshd|"ssh")/ {f=1} END {exit !f}'; then
                    return 1
                fi
            fi
        elif [ "$mode" = "xui_panel" ]; then
            if ss -tlnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /"x-ui"/ {f=1} END {exit !f}'; then
                return 1
            fi
        elif [ "$mode" = "xray" ]; then
            if ss -tlnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /xray/ {f=1} END {exit !f}'; then
                return 1
            fi
        else
            if ss -tlnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /(x-ui|xray|nginx|AdGuardHome|uvicorn)/ {f=1} END {exit !f}'; then
                return 1
            fi
        fi
    fi
    return 0
}

is_udp_port_free() {
    local p="$1"
    local owner="${2:-}"
    if [ "$p" = "53" ]; then
        return 1
    fi
    local used
    for used in "${USED_UDP_PORTS_REG[@]:-}"; do
        if [ -n "$used" ] && [ "$used" = "$p" ]; then
            return 1
        fi
    done
    if command -v ss >/dev/null 2>&1; then
        local cur_awg_p=""
        if [ -f /etc/amnezia/amneziawg/awg0.conf ]; then
            cur_awg_p=$(grep -E '^\s*ListenPort\s*=' /etc/amnezia/amneziawg/awg0.conf 2>/dev/null | head -n1 | sed 's/#.*//' | awk -F= '{print $2}' | tr -d '[:space:]' || echo "")
        fi
        if [ "$owner" = "awg0" ]; then
            if [ "$p" != "$cur_awg_p" ] && ss -ulnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") {f=1} END {exit !f}'; then
                return 1
            fi
        elif [ "$owner" = "xray" ]; then
            if ss -ulnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /(x-ui|xray)/ {f=1} END {exit !f}'; then
                return 1
            fi
        elif [ "$p" != "$cur_awg_p" ]; then
            if ss -ulnp 2>/dev/null | awk -v port="$p" '$4 ~ (":" port "$") && $0 !~ /(x-ui|xray|AdGuardHome)/ {f=1} END {exit !f}'; then
                return 1
            fi
        fi
    fi
    return 0
}

prompt_tcp_port() {
    local _pr_txt="$1" _pr_def="$2" _pr_var="$3" _pr_mode="${4:-}" _pr_in="" _pr_p=""
    while true; do
        echo -en "${_pr_txt} [${GREEN}${_pr_def}${NC}]: "
        read -r _pr_in
        _pr_p=$(echo "${_pr_in:-$_pr_def}" | tr -d '[:space:]')
        if validate_port "$_pr_p" && is_tcp_port_free "$_pr_p" "$_pr_mode"; then
            printf -v "$_pr_var" '%s' "$_pr_p"
            USED_TCP_PORTS_REG+=("$_pr_p")
            return 0
        fi
        warn "Порт '$_pr_p/tcp' некорректен (разрешены 1024-65535), зарезервирован системой или уже занят."
    done
}

prompt_udp_port() {
    local _pr_txt="$1" _pr_def="$2" _pr_var="$3" _pr_own="${4:-}" _pr_in="" _pr_p=""
    while true; do
        echo -en "${_pr_txt} [${GREEN}${_pr_def}${NC}]: "
        read -r _pr_in
        _pr_p=$(echo "${_pr_in:-$_pr_def}" | tr -d '[:space:]')
        if validate_port "$_pr_p" && is_udp_port_free "$_pr_p" "$_pr_own"; then
            printf -v "$_pr_var" '%s' "$_pr_p"
            USED_UDP_PORTS_REG+=("$_pr_p")
            return 0
        fi
        warn "Порт '$_pr_p/udp' некорректен (разрешены 1024-65535), зарезервирован или занят другим туннелем."
    done
}

prompt_choice() {
    local _pr_txt="$1" _pr_def="$2" _pr_var="$3"
    shift 3
    local _pr_opts=("$@") _pr_in="" _pr_ans="" _pr_opt
    while true; do
        echo -en "${_pr_txt} [${GREEN}${_pr_def}${NC}]: "
        read -r _pr_in
        _pr_ans=$(echo "${_pr_in:-$_pr_def}" | tr -d '[:space:]')
        for _pr_opt in "${_pr_opts[@]}"; do
            if [ "$_pr_ans" = "$_pr_opt" ]; then
                printf -v "$_pr_var" '%s' "$_pr_ans"
                return 0
            fi
        done
        warn "Некорректный выбор: '$_pr_ans'. Допустимые варианты: ${_pr_opts[*]}."
    done
}

validate_path_segment() {
    local p="${1:-}"
    if [[ -z "$p" ]] || [[ ! "$p" =~ ^[a-zA-Z0-9_/-]+$ ]] || [[ "$p" =~ // ]]; then
        return 1
    fi
    local trimmed="${p#/}"
    trimmed="${trimmed%/}"
    if [ -z "$trimmed" ]; then
        return 1
    fi
    if [[ "$trimmed" =~ ^(api|assets|dns-query|robots|favicon)(/|$) ]]; then
        return 1
    fi
    return 0
}

prompt_path() {
    local _pr_txt="$1" _pr_def="$2" _pr_var="$3" _pr_in="" _pr_p=""
    while true; do
        echo -en "${_pr_txt} [${GREEN}${_pr_def}${NC}]: "
        read -r _pr_in
        _pr_p="${_pr_in:-$_pr_def}"
        _pr_p=$(echo "$_pr_p" | tr -d '[:space:]')
        if validate_path_segment "$_pr_p"; then
            printf -v "$_pr_var" '%s' "$_pr_p"
            break
        fi
        warn "Недопустимый или зарезервированный путь: '$_pr_p'. Допустимы латиница, цифры, дефис, подчёркивание и слэш."
    done
}

in_array() {
    local needle="${1:-}"
    shift || return 1
    local item
    for item in "$@"; do
        if [ -n "$item" ] && [ "$item" = "$needle" ]; then
            return 0
        fi
    done
    return 1
}

is_ddns_domain() {
    local d="${1:-}"
    [[ "$d" =~ \.(duckdns\.org|no-ip\.(org|com)|ddns\.net|hopto\.org|zapto\.org|dynu\.net|ydns\.eu|dedyn\.io|nip\.io|sslip\.io)$ ]]
}

sqlite_ro() {
    local db="$1"
    local sql="$2"
    sqlite3 -cmd ".timeout 5000" "$db" "$sql" 2>/dev/null || true
}

get_local_ib_cond() {
    local db="$1"
    local cond=""
    local cols
    cols=$(sqlite_ro "$db" "PRAGMA table_info(inbounds);")
    if printf '%s\n' "$cols" | grep -qE '\|node_id\|'; then
        cond="AND (node_id IS NULL OR node_id = 0)"
    fi
    if printf '%s\n' "$cols" | grep -qE '\|origin_node_guid\|'; then
        local pguid
        pguid=$(sqlite_ro "$db" "SELECT value FROM settings WHERE key='panelGuid' LIMIT 1;" | tr -d "'\";[:space:]")
        if [[ "$pguid" =~ ^[a-zA-Z0-9_-]+$ ]]; then
            cond="${cond} AND (origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = '${pguid}')"
        else
            cond="${cond} AND (origin_node_guid IS NULL OR origin_node_guid = '')"
        fi
    fi
    printf '%s' "$cond"
}

# =============================================================
#  УНИВЕРСАЛЬНЫЙ ДЕТЕКТОР ВНЕШНЕГО СЕТЕВОГО ИНТЕРФЕЙСА (TIER 1-4)
# =============================================================
detect_wan_interface() {
    local iface=""
    local candidate=""
    local canaries=("1.1.1.1" "8.8.8.8" "77.88.8.8" "9.9.9.9")

    is_phys_wan_cand() {
        local dev="${1:-}"
        [ -n "$dev" ] && [ -d "/sys/class/net/$dev" ] || return 1
        case "$dev" in
            lo|docker*|veth*|br-*|virbr*|tun*|tap*|wg*|awg*|tailscale*|zt*|dummy*|cni*|flannel*|cali*|cilium*|podman*|warp*) return 1 ;;
        esac
        return 0
    }

    # Tier 1: Запрос FIB-кэша ядра через тестовые Anycast-маршруты (без виртуальных интерфейсов)
    for canary in "${canaries[@]}"; do
        candidate=$(ip -4 route get "$canary" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)
        if is_phys_wan_cand "$candidate"; then
            iface="$candidate"
            break
        fi
    done

    # Tier 2: Поиск шлюза по умолчанию в основной таблице маршрутизации
    if [ -z "$iface" ]; then
        candidate=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)
        if is_phys_wan_cand "$candidate"; then
            iface="$candidate"
        fi
    fi

    # Tier 3: Инспекция физических интерфейсов в /sys/class/net/ с блэклистом виртуальных
    if [ -z "$iface" ]; then
        for dev_path in /sys/class/net/*; do
            [ -e "$dev_path" ] || continue
            candidate=$(basename "$dev_path")
            case "$candidate" in
                lo|docker*|veth*|br-*|virbr*|tun*|tap*|wg*|awg*|tailscale*|zt*|dummy*|cni*|flannel*|cali*|cilium*|podman*|warp*)
                    continue
                    ;;
            esac
            if [ -f "$dev_path/operstate" ]; then
                local operstate carrier="0"
                operstate=$(cat "$dev_path/operstate" 2>/dev/null || echo "down")
                if [ -f "$dev_path/carrier" ]; then
                    carrier=$(cat "$dev_path/carrier" 2>/dev/null || echo "0")
                fi
                if [ "$operstate" = "up" ] || [ "$operstate" = "unknown" ] || [ "$carrier" = "1" ]; then
                    if ip -4 addr show dev "$candidate" 2>/dev/null | awk '/inet / && $2 !~ /^127\./ {f=1} END {exit !f}'; then
                        iface="$candidate"
                        break
                    fi
                fi
            fi
        done
    fi

    # Tier 4: Валидация и fail-safe fallback (исключая VPN-туннели)
    if [ -z "$iface" ] || [ ! -d "/sys/class/net/$iface" ]; then
        while IFS= read -r def_dev; do
            if is_phys_wan_cand "$def_dev"; then
                iface="$def_dev"
                break
            fi
        done < <(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' || true)
    fi
    if [ -z "$iface" ]; then
        for dev_path in /sys/class/net/*; do
            [ -e "$dev_path" ] || continue
            candidate=$(basename "$dev_path")
            if is_phys_wan_cand "$candidate"; then
                iface="$candidate"
                break
            fi
        done
    fi
    if [ -z "$iface" ]; then
        iface="eth0"
    fi
    echo "$iface"
}

DEFAULT_IF=$(detect_wan_interface)
export DEFAULT_IF
ok "Сетевой WAN-интерфейс ядра (Universal Engine): ${GREEN}${DEFAULT_IF}${NC}"

prompt_default() {
    local _pr_txt="$1" _pr_def="$2" _pr_var="$3" _pr_in=""
    echo -en "${_pr_txt} [${GREEN}${_pr_def}${NC}]: "
    read -r _pr_in
    printf -v "$_pr_var" '%s' "${_pr_in:-$_pr_def}"
}

prompt_yes_no() {
    local prompt_text="$1"
    local default_ans="${2:-y}"
    local ans=""
    while true; do
        if [ "$default_ans" = "y" ]; then
            echo -en "${prompt_text} [${GREEN}Y/n${NC}]: "
            read -r ans
            ans="${ans:-y}"
        else
            echo -en "${prompt_text} [${YELLOW}y/N${NC}]: "
            read -r ans
            ans="${ans:-n}"
        fi
        case "${ans,,}" in
            y|yes) return 0 ;;
            n|no) return 1 ;;
            *) warn "Введите 'y' или 'n'." ;;
        esac
    done
}

get_ssh_service_name() {
    if systemctl list-unit-files 2>/dev/null | grep -q "^sshd\.service"; then
        echo "sshd"
    else
        echo "ssh"
    fi
}

declare -A DOMAIN_EXPECTED_IP=()
DETECTED_IPS_ROWS=()
scan_ipv4_topology() {
    DETECTED_IPS_ROWS=()
    local raw_rows
    raw_rows=$(DEFAULT_IF="$DEFAULT_IF" python3 - << 'EOF_SCAN_IPS'
import ipaddress, os, re, subprocess
def_if = os.environ.get("DEFAULT_IF", "eth0")
virt = ("lo","docker","veth","br-","virbr","tun","tap","wg","awg","tailscale","zt","dummy","cni","flannel","cali","cilium","podman","warp")
def rtxt(a):
    try:
        r = subprocess.run(a, capture_output=True, text=True, timeout=4)
        return r.stdout if r.returncode == 0 else ""
    except Exception:
        return ""
gw_dev = {}
for ta in (["ip","-4","route","show","default"], ["ip","-4","route","show","table","all","default"]):
    for ln in rtxt(ta).splitlines():
        md, mv = re.search(r"\bdev\s+(\S+)", ln), re.search(r"\bvia\s+(\d+\.\d+\.\d+\.\d+)", ln)
        if md and mv and md.group(1) not in gw_dev:
            gw_dev[md.group(1)] = mv.group(1)
cands, seen = [], set()
for ln in rtxt(["ip","-4","-o","addr","show","scope","global"]).splitlines():
    ps = ln.split()
    if len(ps) < 4: continue
    dev = ps[1].split("@")[0]
    if any(dev == x or dev.startswith(x) for x in virt): continue
    mc = re.search(r"\binet\s+(\d+\.\d+\.\d+\.\d+/\d+)", ln)
    if not mc: continue
    try: ifi = ipaddress.IPv4Interface(mc.group(1))
    except Exception: continue
    ips = str(ifi.ip)
    if ifi.ip.is_loopback or ifi.ip.is_link_local or ifi.ip.is_multicast or ips in seen: continue
    seen.add(ips)
    cands.append((0 if dev == def_if else 1, 1 if "secondary" in ps else 0, dev, ips, str(ifi.network), gw_dev.get(dev, "")))
cands.sort(key=lambda x: (x[0], x[1]))
for _, _, dev, ips, net_s, gw_s in cands:
    pub = ips
    try: is_pr = ipaddress.IPv4Address(ips).is_private
    except Exception: is_pr = False
    if len(cands) >= 2 or is_pr:
        for ep in ("https://icanhazip.com", "https://ifconfig.me"):
            try:
                pc = subprocess.run(["curl","-s4","--interface",ips,"--connect-timeout","3","-m","5",ep], capture_output=True, text=True, timeout=6)
                v = pc.stdout.strip()
                if pc.returncode == 0 and v:
                    ipaddress.IPv4Address(v)
                    pub = v
                    break
            except Exception: pass
    print(f"{dev}|{ips}|{pub}|{net_s}|{gw_s}")
EOF_SCAN_IPS
    )
    local rl
    while IFS= read -r rl; do [ -n "$rl" ] && DETECTED_IPS_ROWS+=("$rl"); done <<< "$raw_rows"
}

scan_ipv4_topology
if [ "${#DETECTED_IPS_ROWS[@]}" -eq 0 ]; then
    _fb_ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || echo "")
    _fb_gw=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}' || echo "")
    [ -n "$_fb_ip" ] && DETECTED_IPS_ROWS+=("${DEFAULT_IF}|${_fb_ip}|${_fb_ip}|${_fb_ip}/32|${_fb_gw}")
fi

if [ "${#DETECTED_IPS_ROWS[@]}" -ge 2 ]; then
    echo
    echo -e "${WHITE}${BOLD}--- ОБНАРУЖЕНО НЕСКОЛЬКО IPv4: ВЫБОР АРХИТЕКТУРЫ ---${NC}"
    _ip_i=0
    for _r in "${DETECTED_IPS_ROWS[@]}"; do
        _ip_i=$((_ip_i + 1))
        IFS='|' read -r _ri _rl _rp _rn _rg <<< "$_r"
        _nn=""
        [ "$_rl" != "$_rp" ] && _nn=" (1:1 NAT -> ${_rp})"
        echo -e "  ${GREEN}[${_ip_i}]${NC} ${CYAN}${_rl}${NC} (${_ri} | ${_rn} | gw:${_rg:-on-link}${_nn})"
    done
    echo
    echo -e "  1) ${CYAN}Single-IP${NC} — классическая схема на одном IP"
    echo -e "  2) ${GREEN}${BOLD}Dual-IP Full Isolation (Эталон)${NC} — IP1: Панель/SSH/SSO | IP2: Вход+Выход нод, подписки, DoH"
    echo -e "  3) ${YELLOW}Dual-IP Split-Egress${NC} — IP1: Вход (Панель+Ноды) | IP2: Только исходящий трафик"
    _dt="2"
    [ "${NET_TOPOLOGY:-}" = "single" ] && [ -f /etc/myprivatecloud/config.env ] && _dt="1"
    [ "${NET_TOPOLOGY:-}" = "dual_split" ] && _dt="3"
    prompt_choice "Выберите сетевую архитектуру" "$_dt" TOPO_CHOICE "1" "2" "3"
    case "$TOPO_CHOICE" in 1) NET_TOPOLOGY="single" ;; 2) NET_TOPOLOGY="dual_iso" ;; 3) NET_TOPOLOGY="dual_split" ;; esac
    _vopts=()
    for (( _i=1; _i<=${#DETECTED_IPS_ROWS[@]}; _i++ )); do _vopts+=("$_i"); done
    _da="1"
    if [ -n "${ADMIN_LOCAL_IP:-}" ]; then
        for (( _i=0; _i<${#DETECTED_IPS_ROWS[@]}; _i++ )); do [[ "${DETECTED_IPS_ROWS[$_i]}" == *"|${ADMIN_LOCAL_IP}|"* ]] && _da=$((_i + 1)) && break; done
    fi
    if [ "$NET_TOPOLOGY" = "single" ]; then
        prompt_choice "Выберите IP для Single-IP" "$_da" ADM_IDX "${_vopts[@]}"
        IFS='|' read -r ADMIN_IF ADMIN_LOCAL_IP ADMIN_PUBLIC_IP ADMIN_SUBNET ADMIN_GW <<< "${DETECTED_IPS_ROWS[$((ADM_IDX - 1))]}"
        VPN_IF="$ADMIN_IF"; VPN_LOCAL_IP="$ADMIN_LOCAL_IP"; VPN_PUBLIC_IP="$ADMIN_PUBLIC_IP"; VPN_SUBNET="$ADMIN_SUBNET"; VPN_GW="$ADMIN_GW"; USE_PBR_DUAL=0
    else
        prompt_choice "Выберите IP1 (Management / Панель)" "$_da" ADM_IDX "${_vopts[@]}"
        _dv=""
        for (( _i=1; _i<=${#DETECTED_IPS_ROWS[@]}; _i++ )); do
            [ "$_i" = "$ADM_IDX" ] && continue
            if [ -n "${VPN_LOCAL_IP:-}" ] && [[ "${DETECTED_IPS_ROWS[$((_i - 1))]}" == *"|${VPN_LOCAL_IP}|"* ]]; then _dv="$_i"; break; fi
            [ -z "$_dv" ] && _dv="$_i"
        done
        while true; do
            prompt_choice "Выберите IP2 (VPN Ноды / Egress)" "$_dv" VPN_IDX "${_vopts[@]}"
            [ "$VPN_IDX" != "$ADM_IDX" ] && break
            warn "IP2 не должен совпадать с IP1!"
        done
        IFS='|' read -r ADMIN_IF ADMIN_LOCAL_IP ADMIN_PUBLIC_IP ADMIN_SUBNET ADMIN_GW <<< "${DETECTED_IPS_ROWS[$((ADM_IDX - 1))]}"
        IFS='|' read -r VPN_IF VPN_LOCAL_IP VPN_PUBLIC_IP VPN_SUBNET VPN_GW <<< "${DETECTED_IPS_ROWS[$((VPN_IDX - 1))]}"
        USE_PBR_DUAL=0
        if [ "$VPN_IF" != "$ADMIN_IF" ] || { [ -n "$VPN_GW" ] && [ "$VPN_GW" != "$ADMIN_GW" ]; }; then
            USE_PBR_DUAL=1
            if [ -z "$VPN_GW" ] && [ "$VPN_IF" != "$ADMIN_IF" ]; then
                prompt_default "Шлюз (Gateway IPv4) для ${VPN_IF} (Enter = on-link)" "" VPN_GW
                VPN_GW=$(echo "$VPN_GW" | tr -d "[:space:]")
            fi
        fi
        if [ "$NET_TOPOLOGY" = "dual_iso" ] && [ -n "${SSH_CONNECTION:-}" ]; then
            _ssh_loc=$(echo "$SSH_CONNECTION" | awk '{print $3}')
            [ "$_ssh_loc" = "$VPN_LOCAL_IP" ] && warn "Текущий SSH подключён к IP2 (${VPN_LOCAL_IP}); в Фазе 6 доступ к нему сохранится до переподключения на IP1."
        fi
        ok "Dual-IP (${NET_TOPOLOGY}): IP1=${GREEN}${ADMIN_PUBLIC_IP}${NC} (${ADMIN_IF}) | IP2=${GREEN}${VPN_PUBLIC_IP}${NC} (${VPN_IF}, PBR=${USE_PBR_DUAL})"
    fi
    DEFAULT_IF="$ADMIN_IF"
else
    NET_TOPOLOGY="single"
    USE_PBR_DUAL=0
    if [ "${#DETECTED_IPS_ROWS[@]}" -ge 1 ]; then
        IFS='|' read -r ADMIN_IF ADMIN_LOCAL_IP ADMIN_PUBLIC_IP ADMIN_SUBNET ADMIN_GW <<< "${DETECTED_IPS_ROWS[0]}"
    else
        ADMIN_IF="$DEFAULT_IF"
    fi
    VPN_IF="$ADMIN_IF"; VPN_LOCAL_IP="$ADMIN_LOCAL_IP"; VPN_PUBLIC_IP="$ADMIN_PUBLIC_IP"; VPN_SUBNET="$ADMIN_SUBNET"; VPN_GW="$ADMIN_GW"; DEFAULT_IF="$ADMIN_IF"
fi
export DEFAULT_IF NET_TOPOLOGY ADMIN_IF ADMIN_LOCAL_IP ADMIN_PUBLIC_IP ADMIN_GW ADMIN_SUBNET VPN_IF VPN_LOCAL_IP VPN_PUBLIC_IP VPN_GW VPN_SUBNET USE_PBR_DUAL

SSH_ACTIVE_PORT=""
if [ -n "${SSH_CONNECTION:-}" ]; then
    SSH_ACTIVE_PORT=$(echo "$SSH_CONNECTION" | awk '{print $4}')
fi
if [ -z "$SSH_ACTIVE_PORT" ] || ! validate_ssh_port "$SSH_ACTIVE_PORT"; then
    if systemctl is-active --quiet ssh.socket 2>/dev/null || systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
        SSH_ACTIVE_PORT=$(systemctl show ssh.socket -p Listen --value 2>/dev/null | sed -nE 's/.*:([0-9]+).*/\1/p' | head -n1 || echo "")
    fi
fi
if [ -z "$SSH_ACTIVE_PORT" ] || ! validate_ssh_port "$SSH_ACTIVE_PORT"; then
    SSH_ACTIVE_PORT=$(ss -tlnp 2>/dev/null | grep -E 'sshd|"ssh"' | grep -vE '127\.0\.0\.1|::1' | awk '{print $4}' | sed -nE 's/.*:([0-9]+)$/\1/p' | grep -vE '^60[0-9]{2}$' | sort -n | tail -n1 || echo "")
fi
if [ -z "$SSH_ACTIVE_PORT" ] || ! validate_ssh_port "$SSH_ACTIVE_PORT"; then
    if [ -x /usr/sbin/sshd ]; then
        mkdir -p /run/sshd 2>/dev/null || true
        SSH_ACTIVE_PORT=$(/usr/sbin/sshd -T 2>/dev/null | awk '/^port[[:space:]]+/ {print $2; exit}' || echo "")
    fi
fi
if [ -z "$SSH_ACTIVE_PORT" ] || ! validate_ssh_port "$SSH_ACTIVE_PORT"; then
    SSH_ACTIVE_PORT="22"
fi
TARGET_SSH_PORT="$SSH_ACTIVE_PORT"

GH_MIRRORS_INITIALIZED=0
GH_DIRECT_OK=1
ACTIVE_GH_PROXIES=()
GH_BUILT_URLS=()
RAW_BUILT_URLS=()
DOWNLOAD_LAST_URL=""
DOWNLOAD_LAST_ORIGIN=""

url_origin_key() {
    local u="${1:-}"
    case "$u" in
        https://github.com/*|https://raw.githubusercontent.com/*|https://objects.githubusercontent.com/*|https://release-assets.githubusercontent.com/*)
            printf '%s' "github_direct"
            ;;
        https://static.adguard.com/*)
            printf '%s' "vendor_adguard"
            ;;
        https://cdn.jsdelivr.net/*|https://gcore.jsdelivr.net/*|https://fastly.jsdelivr.net/*)
            printf '%s' "jsdelivr_cdn"
            ;;
        *)
            printf '%s' "$u" | awk -F/ '{print $1"//"$3}'
            ;;
    esac
}

init_gh_mirrors() {
    if [ "${GH_MIRRORS_INITIALIZED:-0}" -eq 1 ]; then
        return 0
    fi
    ACTIVE_GH_PROXIES=()
    if curl -fsSIL --connect-timeout 3 -m 5 "https://github.com/XTLS/Xray-core" >/dev/null 2>&1; then
        GH_DIRECT_OK=1
    else
        GH_DIRECT_OK=0
        warn "Прямой доступ к github.com ограничен или замедлен; выполняется подбор активных зеркал..."
    fi

    local cand_proxies=()
    if [ -n "${CUSTOM_GH_MIRROR:-}" ]; then
        cand_proxies+=("${CUSTOM_GH_MIRROR}")
    fi
    cand_proxies+=("https://gh-proxy.com/" "https://gh-proxy.org/" "https://ghproxy.net/" "https://github.akams.cn/")

    local p norm_p
    for p in "${cand_proxies[@]}"; do
        [ -n "$p" ] || continue
        norm_p="${p%/}/"
        if curl -fsSL --connect-timeout 3 -m 5 -r 0-64 "${norm_p}https://raw.githubusercontent.com/XTLS/Xray-core/main/README.md" >/dev/null 2>&1; then
            ACTIVE_GH_PROXIES+=("$norm_p")
        fi
    done

    if [ "${#ACTIVE_GH_PROXIES[@]}" -eq 0 ] && [ "${GH_DIRECT_OK:-1}" -eq 0 ]; then
        ACTIVE_GH_PROXIES=("https://gh-proxy.com/" "https://gh-proxy.org/" "https://ghproxy.net/")
    fi
    GH_MIRRORS_INITIALIZED=1
    if [ "${#ACTIVE_GH_PROXIES[@]}" -gt 0 ]; then
        ok "Пул GitHub-зеркал готов (direct=${GH_DIRECT_OK}, зеркала: ${ACTIVE_GH_PROXIES[*]})."
    fi
}

build_github_urls() {
    local orig_url="$1"
    GH_BUILT_URLS=()
    init_gh_mirrors
    if [ "${GH_DIRECT_OK:-1}" -eq 1 ]; then
        GH_BUILT_URLS+=("$orig_url")
    fi
    local p
    if [ "${#ACTIVE_GH_PROXIES[@]}" -gt 0 ]; then
        for p in "${ACTIVE_GH_PROXIES[@]}"; do
            GH_BUILT_URLS+=("${p}${orig_url}")
        done
    fi
    if [ "${GH_DIRECT_OK:-1}" -eq 0 ]; then
        GH_BUILT_URLS+=("$orig_url")
    fi
}

build_raw_cdn_urls() {
    local owner="$1"
    local repo="$2"
    local branch="$3"
    local fpath="$4"
    local raw_u="https://raw.githubusercontent.com/${owner}/${repo}/${branch}/${fpath}"
    RAW_BUILT_URLS=()
    init_gh_mirrors
    if [ "${GH_DIRECT_OK:-1}" -eq 1 ]; then
        RAW_BUILT_URLS+=("$raw_u")
    fi
    RAW_BUILT_URLS+=(
        "https://cdn.jsdelivr.net/gh/${owner}/${repo}@${branch}/${fpath}"
        "https://gcore.jsdelivr.net/gh/${owner}/${repo}@${branch}/${fpath}"
        "https://fastly.jsdelivr.net/gh/${owner}/${repo}@${branch}/${fpath}"
    )
    local p
    if [ "${#ACTIVE_GH_PROXIES[@]}" -gt 0 ]; then
        for p in "${ACTIVE_GH_PROXIES[@]}"; do
            RAW_BUILT_URLS+=("${p}${raw_u}")
        done
    fi
    if [ "${GH_DIRECT_OK:-1}" -eq 0 ]; then
        RAW_BUILT_URLS+=("$raw_u")
    fi
}

download_asset() {
    local target_file="$1"
    shift
    local urls=("$@")
    local u
    DOWNLOAD_LAST_URL=""
    DOWNLOAD_LAST_ORIGIN=""
    for u in "${urls[@]}"; do
        [ -n "$u" ] || continue
        log "Попытка загрузки: $u"
        if curl -fsSL --connect-timeout 8 -m 120 --speed-time 15 --speed-limit 10240 --retry 1 "$u" -o "$target_file" 2>/dev/null; then
            if [ -s "$target_file" ]; then
                DOWNLOAD_LAST_URL="$u"
                DOWNLOAD_LAST_ORIGIN=$(url_origin_key "$u")
                ok "Успешно загружено из: $u"
                return 0
            fi
        fi
        warn "Источник недоступен или завис, переключение..."
    done
    return 1
}

_extract_sha_from_manifest() {
    local m_file="$1"
    local p_mode="$2"
    local fn_hint="$3"
    case "$p_mode" in
        dgst)
            awk -F'[=[:space:]]+' '/SHA2-256|SHA256/{for(i=1;i<=NF;i++) if($i ~ /^[0-9a-fA-F]{64}$/){print tolower($i); exit}}' "$m_file" 2>/dev/null || true
            ;;
        ag_checksums)
            awk -v fn="$fn_hint" '{f=$2; sub(/^(\*|\.\/)/, "", f); if (f == fn) {print tolower($1); exit}}' "$m_file" 2>/dev/null || true
            ;;
        *)
            awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9a-fA-F]{64}$/){print tolower($i); exit}}' "$m_file" 2>/dev/null || true
            ;;
    esac
}

verify_cross_source_checksum() {
    local target_file="$1"
    local pinned_sha="$2"
    local p_mode="$3"
    local fn_hint="$4"
    shift 4
    local chk_urls=("$@")
    local act_sha
    act_sha=$(sha256sum "$target_file" | awk '{print tolower($1)}')

    if [[ "$pinned_sha" =~ ^[0-9a-fA-F]{64}$ ]]; then
        if [ "$act_sha" != "${pinned_sha,,}" ]; then
            echo "[X] КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 (${act_sha}) != эталон (${pinned_sha,,})!" >&2
            return 2
        fi
        ok "SHA-256 верифицирован по зашитому эталону (${act_sha})."
        return 0
    fi

    local indep_urls=()
    local same_urls=()
    local cu c_org
    for cu in "${chk_urls[@]}"; do
        [ -n "$cu" ] || continue
        c_org=$(url_origin_key "$cu")
        if [ -z "${DOWNLOAD_LAST_ORIGIN:-}" ] || [ "$c_org" != "$DOWNLOAD_LAST_ORIGIN" ] || [ "$c_org" = "github_direct" ] || [ "$c_org" = "vendor_adguard" ] || [ "$c_org" = "jsdelivr_cdn" ]; then
            indep_urls+=("$cu")
        else
            same_urls+=("$cu")
        fi
    done

    local chk_tmp="${WORK_DISK_TMP}/chk_verify.tmp"
    local exp_sha=""
    if [ "${#indep_urls[@]}" -gt 0 ]; then
        rm -f "$chk_tmp"
        if download_asset "$chk_tmp" "${indep_urls[@]}"; then
            exp_sha=$(_extract_sha_from_manifest "$chk_tmp" "$p_mode" "$fn_hint")
            rm -f "$chk_tmp"
            if [[ "$exp_sha" =~ ^[0-9a-f]{64}$ ]]; then
                if [ "$act_sha" != "$exp_sha" ]; then
                    echo "[X] КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 (${act_sha}) != независимый манифест (${exp_sha})!" >&2
                    return 2
                fi
                ok "SHA-256 верифицирован с независимого источника (${act_sha})."
                return 0
            fi
        fi
        rm -f "$chk_tmp"
    fi

    if [ "${#same_urls[@]}" -gt 0 ]; then
        rm -f "$chk_tmp"
        if download_asset "$chk_tmp" "${same_urls[@]}"; then
            exp_sha=$(_extract_sha_from_manifest "$chk_tmp" "$p_mode" "$fn_hint")
            rm -f "$chk_tmp"
            if [[ "$exp_sha" =~ ^[0-9a-f]{64}$ ]]; then
                if [ "$act_sha" != "$exp_sha" ]; then
                    echo "[X] КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 (${act_sha}) != манифест (${exp_sha})!" >&2
                    return 2
                fi
                warn "SHA-256 совпал (${act_sha}), но манифест получен с того же прокси-зеркала."
                return 10
            fi
        fi
        rm -f "$chk_tmp"
    fi
    return 1
}

benchmark_sni() {
    # Исключены зоны .ru/.ir/.cn, массовые техногиганты (apple/icloud/google/microsoft/nvidia/samsung) и Cloudflare
    local candidates=("www.tixeo.com" "meet.opentalk.eu" "kmeet.infomaniak.com" "app.alfaview.com")
    local best_sni="www.tixeo.com"
    local min_rtt=999999

    echo -e "${CYAN}[+] Тестирование европейских B2B/ВКС SNI для Classic REALITY...${NC}" >&2
    for sni in "${candidates[@]}"; do
        local rtt=""
        local is_valid=0
        if rtt=$(LC_ALL=C curl -s -o /dev/null -w "%{time_appconnect}" --connect-timeout 2 --http2 --tlsv1.3 "https://${sni}" 2>/dev/null); then
            if [[ "$rtt" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
                is_valid=$(awk -v r="$rtt" 'BEGIN {print (r > 0.0001) ? 1 : 0}' 2>/dev/null || echo "0")
            fi
        fi

        if [ "$is_valid" = "1" ]; then
            local rtt_ms
            rtt_ms=$(awk -v r="$rtt" 'BEGIN {v = int(r * 1000); print (v < 1) ? 1 : v}')
            echo -e "  - ${CYAN}${sni}${NC}: RTT = ${GREEN}${rtt_ms} ms${NC} (TLS 1.3 OK)" >&2
            if [ "$rtt_ms" -lt "$min_rtt" ]; then
                min_rtt="$rtt_ms"
                best_sni="$sni"
            fi
        else
            echo -e "  - ${CYAN}${sni}${NC}: ${RED}Таймаут или недоступен${NC}" >&2
        fi
    done
    echo -e "${GREEN}[OK]${NC} Выбран оптимальный глобальный SNI: ${GREEN}${best_sni}${NC} (${min_rtt} ms)" >&2
    echo -n "$best_sni"
}

REALITY_SCAN_SNIS=()
REALITY_SCAN_DONE=0

scan_subnet_reality_sni() {
    REALITY_SCAN_SNIS=()
    local arch asset_name exp_sha
    arch=$(uname -m)
    case "$arch" in
        x86_64)
            asset_name="RealiTLScanner-linux-amd64"
            exp_sha="a55595446de9f1c2e6c5c3cd766a7320a11115947df48f101749bb62c8055592"
            ;;
        aarch64|arm64)
            asset_name="RealiTLScanner-linux-arm64"
            exp_sha="27bdd3e53d4391c66c8df3391d3c3fb5eb2dc356125f2fb33ac58fcaaf8f88b3"
            ;;
        *)
            warn "RealiTLScanner не поддерживает архитектуру ${arch}; используется benchmark_sni()."
            return 1
            ;;
    esac

    local self_ip="" scan_cidr=""
    if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && [ -n "${VPN_PUBLIC_IP:-}" ]; then
        self_ip="$VPN_PUBLIC_IP"
    else
        self_ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}' || true)
    fi
    scan_cidr=$(SELF_IP="$self_ip" python3 - << 'EOF_CHK_SELFIP'
import ipaddress, os
raw = os.environ.get("SELF_IP", "").strip()
try:
    ip = ipaddress.IPv4Address(raw)
    if ip.is_global and not ip.is_private and not ip.is_loopback and not ip.is_link_local and not ip.is_multicast:
        net = ipaddress.IPv4Network(f"{raw}/24", strict=False)
        print(f"{raw}|{net}")
except Exception:
    pass
EOF_CHK_SELFIP
    )
    if [ -z "$scan_cidr" ]; then
        self_ip=$(curl -s4 --connect-timeout 3 icanhazip.com || curl -s4 --connect-timeout 3 ifconfig.me || echo "")
        scan_cidr=$(SELF_IP="$self_ip" python3 - << 'EOF_CHK_EXTIP'
import ipaddress, os
raw = os.environ.get("SELF_IP", "").strip()
try:
    ip = ipaddress.IPv4Address(raw)
    if ip.is_global and not ip.is_private and not ip.is_loopback and not ip.is_link_local and not ip.is_multicast:
        net = ipaddress.IPv4Network(f"{raw}/24", strict=False)
        print(f"{raw}|{net}")
except Exception:
    pass
EOF_CHK_EXTIP
        )
    fi

    if [ -z "$scan_cidr" ]; then
        warn "Не удалось определить публичный IPv4/CIDR /24 для RealiTLScanner."
        return 1
    fi
    self_ip="${scan_cidr%%|*}"
    scan_cidr="${scan_cidr#*|}"

    local scanner_bin="${WORK_DISK_TMP}/realitlscanner"
    local csv_out="${WORK_DISK_TMP}/realitl_scan.csv"
    rm -f "$scanner_bin" "$csv_out"

    local -a scan_urls=()
    local base_url="https://github.com/XTLS/RealiTLScanner/releases/download/v0.2.3/${asset_name}"
    build_github_urls "$base_url"
    scan_urls=("${GH_BUILT_URLS[@]}")

    log "Загрузка XTLS/RealiTLScanner v0.2.3 (${asset_name})..."
    if ! download_asset "$scanner_bin" "${scan_urls[@]}"; then
        rm -f "$scanner_bin"
        warn "Не удалось загрузить RealiTLScanner v0.2.3; откат на глобальный benchmark_sni()."
        return 1
    fi

    local act_sha
    act_sha=$(sha256sum "$scanner_bin" | awk '{print tolower($1)}')
    if [ "$act_sha" != "$exp_sha" ]; then
        rm -f "$scanner_bin"
        warn "SHA-256 RealiTLScanner ($act_sha) != $exp_sha! Бинарник удалён."
        return 1
    fi
    chmod 0700 "$scanner_bin"
    ok "SHA-256 RealiTLScanner v0.2.3 верифицирован ($act_sha)."

    log "Сканирование подсети ${scan_cidr} (16 потоков, лимит 25с)..."
    timeout 25 "$scanner_bin" -addr "$scan_cidr" -port 443 -thread 16 -timeout 3 -out "$csv_out" >/dev/null 2>&1 || true
    rm -f "$scanner_bin"

    if [ ! -s "$csv_out" ]; then
        rm -f "$csv_out"
        warn "RealiTLScanner не вернул подходящих кандидатов в ${scan_cidr}."
        return 1
    fi

    local excl_list="${PRIMARY_DOMAIN} ${NODE_DOMAIN:-} ${AGH_DOMAIN:-} ${STEAL_DOMAINS[*]:-}"
    local filtered_rows=""
    filtered_rows=$(SCAN_CSV="$csv_out" SELF_IP="$self_ip" EXCLUDE_DOMAINS="$excl_list" python3 - << 'EOF_REALITL_FILTER'
import csv
import os
import re
import socket
import subprocess
from urllib.parse import urlparse

csv_p = os.environ.get("SCAN_CSV", "")
self_ip = os.environ.get("SELF_IP", "").strip()
excl = {d.strip().lower() for d in os.environ.get("EXCLUDE_DOMAINS", "").split() if d.strip()}

ddns_sfx = (
    "duckdns.org", "no-ip.org", "no-ip.com", "ddns.net", "hopto.org",
    "zapto.org", "dynu.net", "ydns.eu", "dedyn.io", "nip.io", "sslip.io",
)
noise_kws = (
    "localhost", "invalid", "localdomain", "plesk", "ispmanager",
    "cpanel", "directadmin", "webmin", "traefik", "kubernetes",
    "k8s", "docker", "unifi", "proxmox", "example.", "test.",
)
fqdn_re = re.compile(r"^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$")

candidates = {}
with open(csv_p, "r", encoding="utf-8", errors="ignore") as fh:
    reader = csv.DictReader(fh)
    for row in reader:
        norm = {str(k or "").strip().upper(): str(v or "").strip() for k, v in row.items()}
        ip = norm.get("IP", "")
        tls = norm.get("TLS", "")
        alpn = norm.get("ALPN", "").lower()
        curve = norm.get("CURVE", "")
        clen_s = norm.get("CERT_LENGTH", "")
        dom = norm.get("CERT_DOMAIN", "").lower().rstrip(".")
        issuer = norm.get("CERT_ISSUER", "")

        if not ip or ip == self_ip:
            continue
        if "1.3" not in tls or alpn != "h2":
            continue
        if curve not in ("X25519", "X25519MLKEM768"):
            continue
        if not clen_s.isdigit():
            continue
        clen = int(clen_s)
        if clen <= 0 or clen > 7500:
            continue
        if not dom or "*" in dom or not fqdn_re.match(dom):
            continue
        if dom in excl or dom.endswith((".ru", ".ir", ".cn")) or any(dom.endswith("." + s) or dom == s for s in ddns_sfx):
            continue
        if any(kw in dom for kw in noise_kws):
            continue
        iss_l = issuer.lower()
        if not issuer or "cloudflare origin" in iss_l or "self-signed" in iss_l:
            continue
        if dom not in candidates:
            candidates[dom] = (ip, issuer[:32], curve, clen)

verified = []
for dom, (ip, issuer, curve, clen) in list(candidates.items())[:24]:
    try:
        infos = socket.getaddrinfo(dom, 443, socket.AF_INET, socket.SOCK_STREAM)
        resolved = {sa[0] for _, _, _, _, sa in infos}
    except Exception:
        continue
    if ip not in resolved:
        continue

    try:
        p = subprocess.run(
            [
                "curl", "-s", "-o", "/dev/null",
                "-w", "%{http_code}|%{time_appconnect}|%{redirect_url}",
                "--connect-timeout", "2", "-m", "4",
                "--http2", "--tlsv1.3",
                f"https://{dom}/",
            ],
            capture_output=True,
            text=True,
            timeout=6,
        )
        if p.returncode != 0:
            continue
        parts = p.stdout.strip().split("|", 2)
        code = parts[0] if parts else "000"
        rtt_s = parts[1] if len(parts) > 1 else "0"
        redir = parts[2] if len(parts) > 2 else ""
        if code == "000":
            continue
        if redir:
            rh = (urlparse(redir).hostname or "").lower()
            if rh and rh != dom and not rh.endswith("." + dom) and not dom.endswith("." + rh):
                continue
        rtt_f = float(rtt_s)
        if rtt_f <= 0.0001:
            continue
        rtt_ms = max(1, int(rtt_f * 1000))
        verified.append((rtt_ms, dom, ip, issuer, curve, clen))
    except Exception:
        continue

verified.sort(key=lambda x: (x[0], x[5]))
for rtt_ms, dom, ip, issuer, curve, clen in verified[:8]:
    clean_iss = issuer.replace("|", "/")
    print(f"{dom}|{ip}|{clean_iss}|{curve}|{clen}|{rtt_ms}")
EOF_REALITL_FILTER
    )
    rm -f "$csv_out"

    if [ -z "$filtered_rows" ]; then
        warn "После проверки A-записей, CERT_LENGTH<=7500 и TLS 1.3 подходящих соседей в ${scan_cidr} не найдено."
        return 1
    fi

    echo -e "${GREEN}[OK]${NC} Оптимальные SNI в подсети ${CYAN}${scan_cidr}${NC} (отфильтрованы по A-записи, TLS 1.3 + h2, <=7500B):" >&2
    local idx=0
    local r_dom r_ip r_iss r_curve r_clen r_rtt
    while IFS='|' read -r r_dom r_ip r_iss r_curve r_clen r_rtt; do
        [ -n "$r_dom" ] || continue
        idx=$((idx + 1))
        REALITY_SCAN_SNIS+=("$r_dom")
        echo -e "  ${GREEN}[${idx}]${NC} ${CYAN}${r_dom}${NC} (${r_ip} | ${r_iss} | ${r_curve} | ${r_clen}B | ${GREEN}${r_rtt} ms${NC})" >&2
    done <<< "$filtered_rows"
    return 0
}

is_valid_real_cert() {
    local cert_f="$1"
    local key_f="$2"
    [ -s "$cert_f" ] && [ -s "$key_f" ] || return 1
    openssl x509 -in "$cert_f" -noout -checkend 604800 >/dev/null 2>&1 || return 1
    local iss subj
    iss=$(openssl x509 -in "$cert_f" -noout -issuer 2>/dev/null | sed 's/^issuer=//' || echo "")
    subj=$(openssl x509 -in "$cert_f" -noout -subject 2>/dev/null | sed 's/^subject=//' || echo "")
    [ -n "$iss" ] && [ "$iss" != "$subj" ] || return 1
    local c_pub k_pub
    c_pub=$(openssl x509 -in "$cert_f" -noout -pubkey 2>/dev/null | openssl dgst -sha256 2>/dev/null || echo "c")
    k_pub=$(openssl pkey -in "$key_f" -pubout 2>/dev/null | openssl dgst -sha256 2>/dev/null || echo "k")
    [ "$c_pub" = "$k_pub" ]
}

SSL_EMERGENCY_DIR="/etc/ssl/emergency"

get_ssl_cert_dir() {
    local dom="$1"
    if [ -s "${SSL_BASE_DIR}/$dom/fullchain.pem" ] && [ -s "${SSL_BASE_DIR}/$dom/privkey.pem" ]; then
        printf '%s' "${SSL_BASE_DIR}/$dom"
    elif [ -s "${SSL_EMERGENCY_DIR}/$dom/fullchain.pem" ] && [ -s "${SSL_EMERGENCY_DIR}/$dom/privkey.pem" ]; then
        printf '%s' "${SSL_EMERGENCY_DIR}/$dom"
    else
        printf '%s' "${SSL_BASE_DIR}/$dom"
    fi
}

gen_emergency_selfsigned() {
    local dom="$1"
    local ed="${SSL_EMERGENCY_DIR}/$dom"
    mkdir -p "$SSL_EMERGENCY_DIR" "$ed"
    chmod 755 "$SSL_EMERGENCY_DIR" "$ed"
    (
        umask 077
        openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
            -keyout "${ed}/privkey.pem" \
            -out "${ed}/fullchain.pem" \
            -subj "/CN=$dom" \
            -addext "subjectAltName=DNS:$dom" >/dev/null 2>&1
    )
    chmod 644 "${ed}/fullchain.pem"
    chmod 600 "${ed}/privkey.pem"
}

generate_decoy_site() {
    local site_type="${1:-steal}"
    local target_dir="$2"
    local dom_label="${3:-edge}"
    local ngx_u="${4:-${NGINX_USER:-www-data}}"
    local force_regen="${5:-0}"

    mkdir -p "$target_dir"
    chmod 0755 "$target_dir"

    if [ -f "${target_dir}/.custom" ]; then
        chown -R "${ngx_u}:${ngx_u}" "$target_dir" 2>/dev/null || true
        ok "Сохранена пользовательская заглушка (.custom) в ${target_dir}."
        return 0
    fi
    if [ "$force_regen" -eq 0 ] && [ -s "${target_dir}/index.html" ] && [ -s "${target_dir}/favicon.svg" ] && ls "${target_dir}"/*.css >/dev/null 2>&1; then
        chown -R "${ngx_u}:${ngx_u}" "$target_dir" 2>/dev/null || true
        return 0
    fi

    SITE_TYPE="$site_type" TARGET_DIR="$target_dir" DOM_LABEL="$dom_label" python3 - << 'EOF_DECOY_GEN'
# -*- coding: utf-8 -*-
import glob
import hashlib
import html
import os
import secrets

site_type = os.environ.get("SITE_TYPE", "steal")
target_dir = os.environ["TARGET_DIR"]
dom_label = os.environ.get("DOM_LABEL", "edge")

PALETTES = [
    ("#0b0f14", "#131922", "#263040", "#f0f6fc", "#8b949e", "#58a6ff", "rgba(56,139,253,0.14)", "rgba(56,139,253,0.35)"),
    ("#0d1117", "#161b22", "#30363d", "#f0f6fc", "#8b949e", "#3fb950", "rgba(46,160,67,0.15)", "rgba(46,160,67,0.4)"),
    ("#111318", "#1a1d24", "#2d323d", "#f3f4f6", "#9ca3af", "#38bdf8", "rgba(56,189,248,0.14)", "rgba(56,189,248,0.35)"),
    ("#0f1419", "#182029", "#2c3643", "#e7e9ea", "#8b98a5", "#f59e0b", "rgba(245,158,11,0.14)", "rgba(245,158,11,0.35)"),
    ("#121316", "#1b1d22", "#2e313a", "#eceef2", "#9aa0aa", "#34d399", "rgba(52,211,153,0.14)", "rgba(52,211,153,0.35)"),
    ("#090d16", "#111827", "#1f2937", "#f9fafb", "#9ca3af", "#a78bfa", "rgba(167,139,250,0.14)", "rgba(167,139,250,0.35)"),
    ("#141218", "#1d1a24", "#332e40", "#f4f3f8", "#a19bb0", "#fb7185", "rgba(251,113,133,0.14)", "rgba(251,113,133,0.35)"),
    ("#0c1415", "#142022", "#25383b", "#ecfeff", "#88a4a8", "#2dd4bf", "rgba(45,212,191,0.14)", "rgba(45,212,191,0.35)"),
    ("#151412", "#201e1a", "#38342d", "#fafaf9", "#a8a29e", "#fbbf24", "rgba(251,191,36,0.14)", "rgba(251,191,36,0.35)"),
    ("#0e1017", "#171a26", "#2b3044", "#eef2ff", "#94a3b8", "#818cf8", "rgba(129,140,248,0.14)", "rgba(129,140,248,0.35)"),
]

THEMES = [
    ("Telemetry Ingestion Gateway", "High-throughput event collection and metric aggregation collector. Direct browser directory listing is disabled.", "Collector: Ready", "telemetry", "v2.4"),
    ("Regional Artifact Mirror", "Immutable build artifact cache and checksum verification endpoint for automated pipelines.", "Mirror: Synced", "mirror", "v3.1"),
    ("Snapshot Replication Endpoint", "Incremental block snapshot receiver and cold-storage index synchronization service.", "Replication: Active", "snap", "v1.9"),
    ("Time-Series Buffer Node", "Low-latency metric ring-buffer and rollup storage partition. Public query API requires client certificate.", "Buffer: Online", "tsdb", "v4.0"),
    ("Edge Storage Index", "Stateless object manifest resolver and segmented chunk delivery worker.", "Index: Operational", "chunk", "v2.8"),
    ("Package Cache Relay", "Internal dependency mirror and verified tarball caching endpoint for CI runners.", "Cache: Warm", "pkg", "v3.6"),
    ("Webhook Dispatch Worker", "Asynchronous event delivery queue and signed payload retry worker.", "Queue: Healthy", "dispatch", "v2.1"),
    ("Binary Distribution Mirror", "Checksummed release distribution node for automated deployment agents.", "Sync: Verified", "dist", "v5.2"),
    ("Archive Sync Gateway", "Deduplicated cold-archive ingest service with append-only segment integrity checks.", "Archive: Locked", "arc", "v1.7"),
    ("Cluster Health Probe", "Internal availability beacon and latency telemetry responder for regional nodes.", "Probe: Nominal", "beacon", "v3.0"),
]

USED_MARK = "/var/www/.mpc_used_decoy_themes"
used_set = set()
if os.path.isfile(USED_MARK):
    try:
        with open(USED_MARK, "r", encoding="utf-8", errors="ignore") as f:
            used_set = {ln.strip() for ln in f if ln.strip()}
    except Exception:
        used_set = set()

avail_idx = [i for i in range(len(THEMES)) if str(i) not in used_set]
if not avail_idx:
    avail_idx = list(range(len(THEMES)))
t_idx = avail_idx[secrets.randbelow(len(avail_idx))]
used_set.add(str(t_idx))
if len(used_set) >= len(THEMES):
    used_set = {str(t_idx)}
try:
    with os.fdopen(os.open(USED_MARK + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as fw:
        fw.write("\n".join(sorted(used_set)) + "\n")
    os.replace(USED_MARK + ".tmp", USED_MARK)
except Exception:
    pass

pal = PALETTES[secrets.randbelow(len(PALETTES))]
title_txt, desc_txt, badge_txt, slug_p, ver_lbl = THEMES[t_idx]
bg, card_bg, border_c, fg, muted, accent, tag_bg, tag_bd = pal
uid_hex = secrets.token_hex(3)
node_tag = hashlib.sha256(f"{dom_label}:{uid_hex}:{site_type}".encode("utf-8")).hexdigest()[:8]
css_name = f"{slug_p}-{uid_hex}.css"
cls_card = f"panel-{uid_hex}"
cls_badge = f"state-{uid_hex}"
cls_meta = f"meta-{uid_hex}"
rad_card = 10 + secrets.randbelow(12)
pad_y = 28 + secrets.randbelow(14)
pad_x = 24 + secrets.randbelow(14)
align_mode = "left" if secrets.randbelow(2) == 0 else "center"
font_stack = (
    'system-ui, -apple-system, "Segoe UI", Roboto, sans-serif'
    if secrets.randbelow(2) == 0
    else '"Inter", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif'
)
layout_kind = secrets.randbelow(3)

svg_kind = secrets.randbelow(4)
c1 = accent
c2 = PALETTES[(PALETTES.index(pal) + 3) % len(PALETTES)][5]
c3 = PALETTES[(PALETTES.index(pal) + 6) % len(PALETTES)][5]
svg_uid = f"{site_type}-{secrets.token_hex(5)}"
if svg_kind == 0:
    svg_body = (
        f'<rect width="100" height="100" rx="22" fill="{card_bg}"/>'
        f'<polygon points="50,14 84,34 84,66 50,86 16,66 16,34" fill="none" stroke="{c1}" stroke-width="6"/>'
        f'<circle cx="50" cy="50" r="14" fill="{c2}"/>'
    )
elif svg_kind == 1:
    svg_body = (
        f'<circle cx="50" cy="50" r="46" fill="{card_bg}" stroke="{border_c}" stroke-width="4"/>'
        f'<rect x="26" y="26" width="20" height="20" rx="4" fill="{c1}"/>'
        f'<rect x="54" y="26" width="20" height="20" rx="4" fill="{c2}"/>'
        f'<rect x="26" y="54" width="20" height="20" rx="4" fill="{c3}"/>'
        f'<rect x="54" y="54" width="20" height="20" rx="4" fill="{c1}"/>'
    )
elif svg_kind == 2:
    svg_body = (
        f'<rect width="100" height="100" rx="18" fill="{bg}"/>'
        f'<circle cx="50" cy="50" r="34" fill="none" stroke="{c1}" stroke-width="6" stroke-dasharray="140 60"/>'
        f'<circle cx="50" cy="50" r="18" fill="none" stroke="{c2}" stroke-width="5"/>'
        f'<circle cx="50" cy="50" r="6" fill="{fg}"/>'
    )
else:
    svg_body = (
        f'<rect width="100" height="100" rx="20" fill="{card_bg}"/>'
        f'<path d="M50 14 L82 28 V52 C82 70 68 82 50 88 C32 82 18 70 18 52 V28 Z" fill="none" stroke="{c1}" stroke-width="6"/>'
        f'<polyline points="36,52 46,62 66,40" fill="none" stroke="{c2}" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/>'
    )
svg_str = f'<svg viewBox="0 0 100 100" width="100" height="100" xmlns="http://www.w3.org/2000/svg" data-v="{svg_uid}">{svg_body}</svg>\n'

css_str = f""":root {{ color-scheme: dark; }}
* {{ box-sizing: border-box; margin: 0; padding: 0; }}
body {{
    min-height: 100vh; display: flex; flex-direction: column; align-items: center; justify-content: center;
    background: {bg}; color: {fg}; font-family: {font_stack}; text-align: {align_mode}; padding: 24px;
}}
.{cls_card} {{
    width: 100%; max-width: {520 + secrets.randbelow(90)}px; background: {card_bg};
    border: 1px solid {border_c}; border-radius: {rad_card}px; padding: {pad_y}px {pad_x}px;
}}
.{cls_card} h1 {{ font-size: {20 + secrets.randbelow(4)}px; font-weight: 600; color: {fg}; margin-bottom: 10px; }}
.{cls_card} p {{ font-size: 14px; color: {muted}; line-height: 1.55; }}
.{cls_badge} {{
    display: inline-block; margin-top: 16px; padding: 4px 12px; font-size: 12px; border-radius: 999px;
    background: {tag_bg}; color: {accent}; border: 1px solid {tag_bd};
}}
.{cls_meta} {{
    margin-top: 14px; font-size: 12px; color: {muted}; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
}}
"""

t_esc = html.escape(title_txt)
d_esc = html.escape(desc_txt)
b_esc = html.escape(badge_txt)

if layout_kind == 0:
    main_html = f'<main class="{cls_card}"><h1>{t_esc}</h1><p>{d_esc}</p><span class="{cls_badge}">{b_esc}</span></main>'
elif layout_kind == 1:
    main_html = f'<main class="{cls_card}"><span class="{cls_badge}">{b_esc}</span><h1>{t_esc}</h1><p>{d_esc}</p><div class="{cls_meta}">build:{ver_lbl} | slot:{node_tag}</div></main>'
else:
    main_html = f'<main class="{cls_card}"><h1>{t_esc}</h1><p>{d_esc}</p><div class="{cls_meta}">instance:{node_tag} ({ver_lbl})</div><span class="{cls_badge}">{b_esc}</span></main>'

html_str = (
    f'<!DOCTYPE html>\n<html lang="en">\n<head>\n'
    f'    <meta charset="UTF-8">\n'
    f'    <meta name="viewport" content="width=device-width, initial-scale=1.0">\n'
    f'    <title>{t_esc}</title>\n'
    f'    <link rel="icon" type="image/svg+xml" href="/favicon.svg">\n'
    f'    <link rel="stylesheet" href="/{css_name}">\n'
    f'</head>\n<body data-rel="{node_tag}">\n    {main_html}\n</body>\n</html>\n'
)

robots_variants = [
    "User-agent: *\nDisallow: /\n",
    "User-agent: *\nDisallow: /internal/\nAllow: /\n",
    "User-agent: *\nAllow: /\n",
]
robots_str = robots_variants[secrets.randbelow(len(robots_variants))]

for old_css in glob.glob(os.path.join(target_dir, "*.css")):
    try:
        os.remove(old_css)
    except Exception:
        pass

for fn, body in (("favicon.svg", svg_str), (css_name, css_str), ("index.html", html_str), ("robots.txt", robots_str)):
    fp = os.path.join(target_dir, fn)
    tp = fp + ".tmp"
    with open(tp, "w", encoding="utf-8") as fw:
        fw.write(body)
    os.chmod(tp, 0o644)
    os.replace(tp, fp)
EOF_DECOY_GEN
    chown -R "${ngx_u}:${ngx_u}" "$target_dir" 2>/dev/null || true
    return 0
}

run_addon_inbound_mode() {
    echo
    echo -e "${CYAN}=====================================================================${NC}"
    echo -e "${GREEN}  РЕЖИМ [3]: Точечное добавление REALITY / xHTTP (Add-On / Slave)     ${NC}"
    echo -e "${CYAN}=====================================================================${NC}"

    local db_p="${EXISTING_DB_PATH:-${XUI_DB_DIR:-/etc/x-ui}/x-ui.db}"
    [ -f "$db_p" ] || die "База 3X-UI не найдена: $db_p"
    [ -f /etc/nginx/nginx.conf ] || die "Конфигурация /etc/nginx/nginx.conf не найдена; выполните сначала базовую установку."
    [ -f /etc/nginx/stream.d/00-stream.conf ] || die "Не найден /etc/nginx/stream.d/00-stream.conf; выполните сначала базовую установку."
    [ -f /etc/nginx/conf.d/01-main.conf ] || die "Не найден /etc/nginx/conf.d/01-main.conf; выполните сначала базовую установку."
    command -v nginx >/dev/null 2>&1 || die "Nginx не установлен."
    nginx -t >/dev/null 2>&1 || die "Текущая конфигурация Nginx содержит ошибки (nginx -t); исправьте перед добавлением инбаунда."

    local xui_bin="/usr/local/x-ui/x-ui"
    [ -x "$xui_bin" ] || die "Бинарник 3X-UI не найден: $xui_bin"

    local sys_arch xray_bin=""
    sys_arch=$(uname -m)
    local -a xray_cands=("${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray")
    case "$sys_arch" in
        x86_64) xray_cands=("${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray-linux-amd64" "${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray") ;;
        aarch64|arm64) xray_cands=("${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray-linux-arm64" "${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray-linux-arm64-v8a" "${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray") ;;
    esac
    for _xc in "${xray_cands[@]}"; do
        if [ -x "$_xc" ]; then xray_bin="$_xc"; break; fi
    done
    [ -x "$xray_bin" ] || die "Бинарник Xray-core не найден в ${XUI_BIN_DIR:-/usr/local/x-ui/bin}/."

    NGINX_USER="nginx"
    id -u nginx >/dev/null 2>&1 || NGINX_USER="www-data"
    WEBROOT="/var/www/html"
    REALITY_FALLBACK_PORT="9443"

    local addon_cfg_raw
    addon_cfg_raw=$(python3 - << 'EOF_ADDON_CFG_READ'
import json, os, re
p_dom = ""
n_dom = ""
topo = "single"
adm_pub = ""
vpn_pub = ""
agh_dom = ""
p_path = "/my-3x-panel/"
s_path = "/my-post-key/"
if os.path.isfile("/etc/myprivatecloud/config.json"):
    try:
        d = json.load(open("/etc/myprivatecloud/config.json", "r", encoding="utf-8"))
        topo = str(d.get("net_topology") or "single").strip()
        p_dom = str(d.get("primary_domain") or "").strip().lower()
        n_dom = str(d.get("node_domain") or "").strip().lower()
        adm_pub = str(d.get("admin_public_ip") or "").strip()
        vpn_pub = str(d.get("vpn_public_ip") or "").strip()
        agh_dom = str(d.get("agh_domain") or "").strip().lower()
        p_path = str(d.get("panel_path") or p_path).strip()
        s_path = str(d.get("sub_path") or s_path).strip()
    except Exception:
        pass
if os.path.isfile("/etc/nginx/conf.d/01-main.conf"):
    m_txt = open("/etc/nginx/conf.d/01-main.conf", "r", encoding="utf-8", errors="ignore").read()
    if not p_dom:
        m1 = re.search(r"server_name\s+([^;\s_]+);", m_txt)
        if m1:
            p_dom = m1.group(1).strip().lower()
    if not n_dom and topo == "dual_iso":
        names = re.findall(r"server_name\s+([^;\s_]+);", m_txt)
        for nm in names:
            if nm.lower() != p_dom:
                n_dom = nm.lower()
                break
print("|".join([topo, p_dom, n_dom or p_dom, adm_pub, vpn_pub, agh_dom, p_path, s_path]))
EOF_ADDON_CFG_READ
    )
    IFS='|' read -r NET_TOPOLOGY PRIMARY_DOMAIN NODE_DOMAIN ADMIN_PUBLIC_IP VPN_PUBLIC_IP AGH_DOMAIN PANEL_PATH SUB_PATH <<< "$addon_cfg_raw"
    [ -n "${PRIMARY_DOMAIN:-}" ] || die "Не удалось определить PRIMARY_DOMAIN из /etc/myprivatecloud/config.json или /etc/nginx/conf.d/01-main.conf."
    NODE_DOMAIN="${NODE_DOMAIN:-$PRIMARY_DOMAIN}"

    SSL_ENGINE_CHOICE="1"
    SSL_BASE_DIR="/etc/letsencrypt/live"
    if grep -q '/etc/ssl/acme/' /etc/nginx/conf.d/01-main.conf 2>/dev/null || { [ -x /root/.acme.sh/acme.sh ] && [ -d /etc/ssl/acme ] && [ -n "$(ls -A /etc/ssl/acme 2>/dev/null || true)" ]; }; then
        SSL_ENGINE_CHOICE="2"
        SSL_BASE_DIR="/etc/ssl/acme"
    fi

    NGINX_PQ_CURVES_LINE=""
    local ngx_ossl_ver
    ngx_ossl_ver=$(nginx -V 2>&1 | sed -nE 's/.*(running|built) with OpenSSL ([0-9]+\.[0-9]+\.[0-9]+).*/\2/p' | tail -n1 || true)
    if openssl list -tls-groups 2>/dev/null | grep -qi 'X25519MLKEM768'; then
        if [ -n "$ngx_ossl_ver" ] && dpkg --compare-versions "$ngx_ossl_ver" "ge" "3.5.0" 2>/dev/null; then
            NGINX_PQ_CURVES_LINE="    ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;"
        fi
    fi

    # Сканирование уже занятых портов, доменов и URI-путей в БД и Nginx
    local scan_state_raw
    scan_state_raw=$(DB_P="$db_p" python3 - << 'EOF_ADDON_SCAN_DB'
import glob, json, os, re, sqlite3
db_p = os.environ["DB_P"]
ports = {}
used_doms = set()
used_paths = set()
conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
cur = conn.cursor()
ib_cols = {r[1] for r in cur.execute("PRAGMA table_info(inbounds)").fetchall()}
parts, params = [], []
if "node_id" in ib_cols:
    parts.append("(node_id IS NULL OR node_id = 0)")
if "origin_node_guid" in ib_cols:
    pg = cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
    pgv = str(pg[0]).strip() if pg and pg[0] else ""
    if pgv:
        parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
        params.append(pgv)
    else:
        parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
nc = (" WHERE " + " AND ".join(parts)) if parts else ""
for p, proto, tag, st_raw in cur.execute(f"SELECT port, protocol, tag, stream_settings FROM inbounds{nc}", params).fetchall():
    if str(p).isdigit():
        ports[int(p)] = f"{proto}:{tag}"
    try:
        st = json.loads(st_raw) if st_raw else {}
    except Exception:
        st = {}
    for sn in st.get("realitySettings", {}).get("serverNames", []):
        if sn:
            used_doms.add(str(sn).strip().lower())
    xp = str(st.get("xhttpSettings", {}).get("path", "")).strip()
    if xp:
        used_paths.add("/" + xp.strip("/") + "/")
for k, v in cur.execute("SELECT key, value FROM settings WHERE key IN ('webBasePath','subPath','subJsonPath','subClashPath')").fetchall():
    if v:
        used_paths.add("/" + str(v).strip().strip("/") + "/")
conn.close()
for cf in glob.glob("/etc/nginx/conf.d/*.conf") + glob.glob("/etc/nginx/stream.d/*.conf"):
    try:
        txt = open(cf, "r", encoding="utf-8", errors="ignore").read()
    except Exception:
        continue
    for m in re.findall(r"server_name\s+([^;]+);", txt):
        for tok in m.split():
            if tok != "_" and "." in tok:
                used_doms.add(tok.strip().lower())
    for m in re.findall(r"^\s*([a-z0-9.-]+\.[a-z]{2,})\s+\S+;", txt, re.M):
        used_doms.add(m.strip().lower())
print(json.dumps({"ports": ports, "domains": sorted(used_doms), "paths": sorted(used_paths)}))
EOF_ADDON_SCAN_DB
    )

    local addon_do_steal=0 addon_do_classic=0 addon_do_xhttp=0
    if [ "$ADDON_REQ_REALITY" -eq 0 ] && [ "$ADDON_REQ_XHTTP" -eq 0 ]; then
        echo -e "  ${WHITE}Выберите, что добавить на существующий сервер:${NC}"
        prompt_yes_no "  1) Добавить Steal-Oneself REALITY (+ SSL + Nginx SNI/Fallback)" "y" && addon_do_steal=1 || addon_do_steal=0
        prompt_yes_no "  2) Добавить Classic External REALITY (+ Nginx SNI)" "n" && addon_do_classic=1 || addon_do_classic=0
        prompt_yes_no "  3) Добавить VLESS xHTTP (ML-KEM-768 + Nginx H2)" "n" && addon_do_xhttp=1 || addon_do_xhttp=0
    else
        if [ "$ADDON_REQ_REALITY" -eq 1 ]; then
            echo -e "  ${WHITE}Тип REALITY для добавления:${NC}"
            echo -e "    1) ${GREEN}Steal-Oneself REALITY${NC} (свой поддомен + SSL + Fallback :9443)"
            echo -e "    2) ${CYAN}Classic External REALITY${NC} (сторонний глобальный SNI)"
            echo -e "    3) ${YELLOW}Оба варианта${NC}"
            local r_type_ch="1"
            prompt_choice "  Выберите тип REALITY" "1" r_type_ch "1" "2" "3"
            case "$r_type_ch" in
                1) addon_do_steal=1 ;;
                2) addon_do_classic=1 ;;
                3) addon_do_steal=1; addon_do_classic=1 ;;
            esac
        fi
        if [ "$ADDON_REQ_XHTTP" -eq 1 ]; then
            addon_do_xhttp=1
        fi
    fi

    if [ "$addon_do_steal" -eq 0 ] && [ "$addon_do_classic" -eq 0 ] && [ "$addon_do_xhttp" -eq 0 ]; then
        ok "Ничего не выбрано для добавления. Выход без изменений."
        return 0
    fi

    _addon_next_free_port() {
        local p="$1"
        while [ "$p" -le 65535 ]; do
            local in_db
            in_db=$(SCAN_JSON="$scan_state_raw" P_CHK="$p" python3 -c "import json,os; d=json.loads(os.environ['SCAN_JSON']); print('1' if os.environ['P_CHK'] in {str(k) for k in d['ports']} else '0')")
            if [ "$in_db" = "0" ] && validate_port "$p" && is_tcp_port_free "$p" "strict"; then
                echo "$p"
                return 0
            fi
            p=$((p + 1))
        done
        echo "$1"
    }

    _addon_port_in_db_info() {
        SCAN_JSON="$scan_state_raw" P_CHK="$1" python3 -c "import json,os; d=json.loads(os.environ['SCAN_JSON']); print(d['ports'].get(str(os.environ['P_CHK']), ''))"
    }

    local -a NEW_STEAL_ITEMS=()   # "port|doms_csv|db_mode" (db_mode: create|wrap_only)
    local -a NEW_STEAL_DOMS=()
    local -a NEW_CLASSIC_ITEMS=() # "port|snis_csv|db_mode"
    local -a NEW_XHTTP_ITEMS=()   # "port|path|db_mode|flow_pol|mlkem"
    local -a ALL_USED_DOMS=()
    mapfile -t ALL_USED_DOMS < <(SCAN_JSON="$scan_state_raw" python3 -c "import json,os; print('\n'.join(json.loads(os.environ['SCAN_JSON'])['domains']))")
    local -a ALL_USED_PATHS=()
    mapfile -t ALL_USED_PATHS < <(SCAN_JSON="$scan_state_raw" python3 -c "import json,os; print('\n'.join(json.loads(os.environ['SCAN_JSON'])['paths']))")

    local addon_need_db=0
    local attach_all_clients="0"

    # Сбор параметров Steal-Oneself REALITY
    if [ "$addon_do_steal" -eq 1 ]; then
        while true; do
            local def_sp p_val="" db_info db_mode="create"
            def_sp=$(_addon_next_free_port 45443)
            while true; do
                prompt_default "  Локальный порт Xray для Steal-Oneself" "$def_sp" p_val
                p_val=$(echo "$p_val" | tr -d '[:space:]')
                if ! validate_port "$p_val"; then
                    warn "Некорректный порт '$p_val' (допустимы 1024-65535)."
                    continue
                fi
                if in_array "$p_val" "${USED_TCP_PORTS_REG[@]:-}"; then
                    warn "Порт $p_val уже выбран на этом шаге."
                    continue
                fi
                db_info=$(_addon_port_in_db_info "$p_val")
                if [ -n "$db_info" ]; then
                    if [[ "$db_info" == vless:* ]]; then
                        warn "Порт $p_val уже есть в x-ui.db (${db_info})."
                        echo -e "    1) ${GREEN}Добавить только SSL + Nginx-обвязку для порта $p_val (БД/инбаунд не менять)${NC}"
                        echo -e "    2) ${CYAN}Выбрать другой свободный порт для нового инбаунда${NC}"
                        local pw_ch="1"
                        prompt_choice "    Ваш выбор" "1" pw_ch "1" "2"
                        if [ "$pw_ch" = "1" ]; then
                            db_mode="wrap_only"
                            break
                        fi
                        continue
                    else
                        warn "Порт $p_val занят другим протоколом в x-ui.db (${db_info})."
                        continue
                    fi
                elif ! is_tcp_port_free "$p_val" "strict"; then
                    warn "Порт $p_val/tcp уже занят другим процессом или зарезервирован."
                    continue
                fi
                break
            done
            USED_TCP_PORTS_REG+=("$p_val")
            [ "$db_mode" = "create" ] && addon_need_db=1

            local base_s_dom="${PRIMARY_DOMAIN#www.}"
            [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && base_s_dom="${NODE_DOMAIN#www.}"
            local def_s_dom="cdn2.${base_s_dom}"
            if ! in_array "cdn.${base_s_dom}" "${ALL_USED_DOMS[@]:-}"; then
                def_s_dom="cdn.${base_s_dom}"
            fi
            local doms_csv="" added_s=0 s_dom=""
            echo -e "${CYAN}  Введите Steal-домены для порта $p_val (для завершения — пусто и Enter):${NC}"
            while true; do
                if [ "$added_s" -eq 0 ]; then
                    prompt_default "    Поддомен Steal-Oneself" "$def_s_dom" s_dom
                else
                    echo -en "    Поддомен Steal-Oneself (Enter для завершения): "
                    read -r s_dom
                fi
                s_dom=$(echo "$s_dom" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
                if [ -z "$s_dom" ]; then
                    if [ "$added_s" -eq 0 ]; then
                        warn "    Укажите хотя бы один домен!"
                        continue
                    fi
                    break
                fi
                if [ "$s_dom" = "$PRIMARY_DOMAIN" ] || [ "$s_dom" = "$NODE_DOMAIN" ] || [ "$s_dom" = "${AGH_DOMAIN:-}" ]; then
                    warn "    ОШИБКА КОЛЛИЗИИ: '$s_dom' уже используется панелью/нодой/AGH!"
                    continue
                fi
                if [[ ! "$s_dom" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
                    warn "    Некорректный формат домена: '$s_dom'."
                    continue
                fi
                if in_array "$s_dom" "${ALL_USED_DOMS[@]:-}"; then
                    warn "    Домен '$s_dom' уже прописан в конфигурации Nginx/БД."
                    continue
                fi
                ALL_USED_DOMS+=("$s_dom")
                NEW_STEAL_DOMS+=("$s_dom")
                doms_csv="${doms_csv:+${doms_csv},}${s_dom}"
                added_s=$((added_s + 1))
                ok "    Домен $s_dom подготовлен для порта $p_val"
            done
            NEW_STEAL_ITEMS+=("${p_val}|${doms_csv}|${db_mode}")
            if ! prompt_yes_no "  Добавить ещё один порт Steal-Oneself?" "n"; then
                break
            fi
        done
    fi

    # Сбор параметров Classic External REALITY
    if [ "$addon_do_classic" -eq 1 ]; then
        if [ "${REALITY_SCAN_DONE:-0}" -eq 0 ]; then
            if prompt_yes_no "  Просканировать подсеть /24 через RealiTLScanner v0.2.3 для подбора соседних SNI?" "n"; then
                scan_subnet_reality_sni || true
            fi
            REALITY_SCAN_DONE=1
        fi
        while true; do
            local def_cp cp_val="" c_db_info c_db_mode="create"
            def_cp=$(_addon_next_free_port 46443)
            while true; do
                prompt_default "  Локальный порт Xray для Classic REALITY" "$def_cp" cp_val
                cp_val=$(echo "$cp_val" | tr -d '[:space:]')
                if ! validate_port "$cp_val"; then
                    warn "Некорректный порт '$cp_val' (1024-65535)."
                    continue
                fi
                if in_array "$cp_val" "${USED_TCP_PORTS_REG[@]:-}"; then
                    warn "Порт $cp_val уже выбран на этом шаге."
                    continue
                fi
                c_db_info=$(_addon_port_in_db_info "$cp_val")
                if [ -n "$c_db_info" ]; then
                    if [[ "$c_db_info" == vless:* ]]; then
                        warn "Порт $cp_val уже есть в x-ui.db (${c_db_info})."
                        echo -e "    1) ${GREEN}Добавить только Nginx SNI-маршрут для порта $cp_val (БД/инбаунд не менять)${NC}"
                        echo -e "    2) ${CYAN}Выбрать другой свободный порт для нового инбаунда${NC}"
                        local cw_ch="1"
                        prompt_choice "    Ваш выбор" "1" cw_ch "1" "2"
                        if [ "$cw_ch" = "1" ]; then
                            c_db_mode="wrap_only"
                            break
                        fi
                        continue
                    else
                        warn "Порт $cp_val занят другим протоколом в x-ui.db (${c_db_info})."
                        continue
                    fi
                elif ! is_tcp_port_free "$cp_val" "strict"; then
                    warn "Порт $cp_val/tcp занят другим процессом или зарезервирован."
                    continue
                fi
                break
            done
            USED_TCP_PORTS_REG+=("$cp_val")
            [ "$c_db_mode" = "create" ] && addon_need_db=1

            local auto_c_sni
            if [ "${#REALITY_SCAN_SNIS[@]}" -gt 0 ]; then
                auto_c_sni="${REALITY_SCAN_SNIS[0]}"
            else
                auto_c_sni=$(benchmark_sni)
            fi
            local snis_csv="" added_c=0 c_sni=""
            echo -e "${CYAN}  Введите внешние SNI для порта $cp_val (для завершения — пусто и Enter):${NC}"
            while true; do
                if [ "$added_c" -eq 0 ]; then
                    prompt_default "    Внешний SNI маскировки" "$auto_c_sni" c_sni
                else
                    echo -en "    Внешний SNI маскировки (Enter для завершения): "
                    read -r c_sni
                fi
                c_sni=$(echo "$c_sni" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
                if [ -z "$c_sni" ]; then
                    if [ "$added_c" -eq 0 ]; then
                        warn "    Укажите хотя бы один SNI!"
                        continue
                    fi
                    break
                fi
                if [[ "$c_sni" =~ ^[0-9]+$ ]] && [ "${#REALITY_SCAN_SNIS[@]}" -gt 0 ]; then
                    if [ "$c_sni" -ge 1 ] && [ "$c_sni" -le "${#REALITY_SCAN_SNIS[@]}" ]; then
                        c_sni="${REALITY_SCAN_SNIS[$((c_sni - 1))]}"
                    else
                        warn "    Некорректный номер: '$c_sni'."
                        continue
                    fi
                fi
                if [[ ! "$c_sni" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
                    warn "    Некорректный формат SNI: '$c_sni'."
                    continue
                fi
                if in_array "$c_sni" "${ALL_USED_DOMS[@]:-}"; then
                    warn "    ОШИБКА КОЛЛИЗИИ: '$c_sni' является вашим локальным доменом или уже используется!"
                    continue
                fi
                ALL_USED_DOMS+=("$c_sni")
                snis_csv="${snis_csv:+${snis_csv},}${c_sni}"
                added_c=$((added_c + 1))
                ok "    SNI $c_sni подготовлен для порта $cp_val"
            done
            NEW_CLASSIC_ITEMS+=("${cp_val}|${snis_csv}|${c_db_mode}")
            if ! prompt_yes_no "  Добавить ещё один порт Classic REALITY?" "n"; then
                break
            fi
        done
    fi

    # Сбор параметров VLESS xHTTP
    if [ "$addon_do_xhttp" -eq 1 ]; then
        local def_xp xp_val="" x_db_info x_db_mode="create" x_path_def="Stream-One-Path" db_xp="" x_orig_norm=""
        def_xp=$(_addon_next_free_port 50443)
        while true; do
            prompt_default "  Внутренний порт инбаунда VLESS xHTTP" "$def_xp" xp_val
            xp_val=$(echo "$xp_val" | tr -d '[:space:]')
            if ! validate_port "$xp_val"; then
                warn "Некорректный порт '$xp_val' (1024-65535)."
                continue
            fi
            if in_array "$xp_val" "${USED_TCP_PORTS_REG[@]:-}"; then
                warn "Порт $xp_val уже выбран на этом шаге."
                continue
            fi
            x_db_info=$(_addon_port_in_db_info "$xp_val")
            if [ -n "$x_db_info" ]; then
                if [[ "$x_db_info" == vless:* ]]; then
                    warn "Порт $xp_val уже есть в x-ui.db (${x_db_info})."
                    echo -e "    1) ${GREEN}Добавить только Nginx HTTP/2 location для порта $xp_val (БД/инбаунд не менять)${NC}"
                    echo -e "    2) ${CYAN}Выбрать другой свободный порт для нового инбаунда${NC}"
                    local xw_ch="1"
                    prompt_choice "    Ваш выбор" "1" xw_ch "1" "2"
                    if [ "$xw_ch" = "1" ]; then
                        x_db_mode="wrap_only"
                        db_xp=$(sqlite_ro "$db_p" "SELECT json_extract(stream_settings, '$.xhttpSettings.path') FROM inbounds WHERE port=${xp_val} AND protocol='vless' LIMIT 1;")
                        if [ -n "$db_xp" ]; then
                            x_path_def="${db_xp#/}"
                            x_path_def="${x_path_def%/}"
                            x_orig_norm="/${x_path_def}/"
                        fi
                        break
                    fi
                    continue
                else
                    warn "Порт $xp_val занят другим протоколом в x-ui.db (${x_db_info})."
                    continue
                fi
            elif ! is_tcp_port_free "$xp_val" "strict"; then
                warn "Порт $xp_val/tcp занят другим процессом или зарезервирован."
                continue
            fi
            break
        done
        USED_TCP_PORTS_REG+=("$xp_val")
        [ "$x_db_mode" = "create" ] && addon_need_db=1

        if [ "$x_db_mode" != "wrap_only" ] && in_array "/${x_path_def}/" "${ALL_USED_PATHS[@]:-}"; then
            x_path_def="Stream-H2-$(openssl rand -hex 3)"
        fi
        local raw_xp="" x_clean x_norm x_final_path
        while true; do
            prompt_path "  Секретный URI-путь для xHTTP (например: ${x_path_def})" "$x_path_def" raw_xp
            x_clean="${raw_xp#/}"
            x_clean="${x_clean%/}"
            x_final_path="/${x_clean}/"
            if [ "$x_db_mode" = "wrap_only" ] && [ -n "$db_xp" ] && [ "$x_clean" = "$x_path_def" ] && [[ "$db_xp" != */ ]]; then
                x_final_path="/${x_clean}"
            fi
            x_norm="/${x_clean}/"
            local p_conflict=0 up
            for up in "${ALL_USED_PATHS[@]:-}"; do
                [ -n "$up" ] || continue
                if [ "$x_db_mode" = "wrap_only" ] && [ -n "$x_orig_norm" ] && [ "$up" = "$x_orig_norm" ]; then
                    continue
                fi
                if [ "$x_norm" = "$up" ] || [[ "$x_norm" == "$up"* ]] || [[ "$up" == "$x_norm"* ]]; then
                    p_conflict=1
                    break
                fi
            done
            if [ "$p_conflict" -eq 0 ] && [[ "$x_norm" != "/api/v1/myprivatecloud/"* ]]; then
                ALL_USED_PATHS+=("$x_norm")
                break
            fi
            warn "URI-путь '$x_final_path' пересекается с существующими путями панели, подписок или другого xHTTP."
        done
        NEW_XHTTP_ITEMS+=("${xp_val}|${x_final_path}|${x_db_mode}")
    fi

    if [ "$addon_need_db" -eq 1 ]; then
        local cl_cnt
        cl_cnt=$(sqlite_ro "$db_p" "SELECT COUNT(*) FROM clients WHERE enable = 1 AND uuid IS NOT NULL AND uuid != '' AND LOWER(email) != 'awg-v3-client';")
        if [ "${cl_cnt:-0}" -gt 0 ]; then
            if prompt_yes_no "  Привязать к новым инбаундам всех активных клиентов (${cl_cnt})? (n = только Test)" "n"; then
                attach_all_clients="1"
            fi
        fi
    fi

    # Pre-flight проверка DNS для новых Steal-доменов
    if [ "${#NEW_STEAL_DOMS[@]}" -gt 0 ]; then
        local wan_chk="${VPN_PUBLIC_IP:-${ADMIN_PUBLIC_IP:-}}"
        [ -z "$wan_chk" ] && wan_chk=$(curl -s4 --connect-timeout 4 icanhazip.com || curl -s4 --connect-timeout 4 ifconfig.me || echo "")
        [ "${NET_TOPOLOGY:-single}" != "dual_iso" ] && [ -n "${ADMIN_PUBLIC_IP:-}" ] && wan_chk="$ADMIN_PUBLIC_IP"
        local sd_chk res_ip
        for sd_chk in "${NEW_STEAL_DOMS[@]}"; do
            res_ip=""
            if command -v dig >/dev/null 2>&1; then
                res_ip=$(dig +short +time=2 +tries=1 "$sd_chk" @77.88.8.8 2>/dev/null | grep -Eo '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n1 || echo "")
                [ -z "$res_ip" ] && res_ip=$(dig +short +time=2 +tries=1 "$sd_chk" @8.8.8.8 2>/dev/null | grep -Eo '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n1 || echo "")
            fi
            [ -z "$res_ip" ] && res_ip=$(getent ahostsv4 "$sd_chk" 2>/dev/null | awk '{print $1; exit}' || echo "")
            if [ -z "$res_ip" ]; then
                warn "Домен $sd_chk пока не резолвится в IP."
                prompt_yes_no "Продолжить выпуск SSL для $sd_chk?" "y" || die "Отменено пользователем."
            elif [ -n "$wan_chk" ] && [ "$res_ip" != "$wan_chk" ]; then
                warn "Несовпадение IP: $sd_chk -> $res_ip (ожидается $wan_chk)."
                prompt_yes_no "Продолжить выпуск SSL для $sd_chk?" "y" || die "Отменено пользователем."
            else
                ok "DNS проверен: $sd_chk -> $res_ip"
            fi
        done
    fi

    # Снятие консистентных снимков Nginx и x-ui.db перед изменениями (Rollback active)
    rm -rf "$NGINX_PRE_BAK"
    mkdir -p "$NGINX_PRE_BAK"
    chmod 0700 "$NGINX_PRE_BAK"
    [ -f /etc/nginx/nginx.conf ] && cp -a /etc/nginx/nginx.conf "$NGINX_PRE_BAK/"
    [ -d /etc/nginx/conf.d ] && cp -a /etc/nginx/conf.d "$NGINX_PRE_BAK/"
    [ -d /etc/nginx/stream.d ] && cp -a /etc/nginx/stream.d "$NGINX_PRE_BAK/"
    if [ "$addon_need_db" -eq 1 ]; then
        rm -f "$XUI_PRE_BAK"
        if ! sqlite3 -cmd ".timeout 10000" "$db_p" ".backup '${XUI_PRE_BAK}'" >/dev/null 2>&1; then
            sqlite3 -cmd ".timeout 10000" "$db_p" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null 2>&1 || true
            cp -a "$db_p" "$XUI_PRE_BAK"
        fi
        chmod 0600 "$XUI_PRE_BAK"
    fi
    DB_PATH="$db_p"
    ROLLBACK_ACTIVE=1

    # Выпуск SSL-сертификатов только для новых Steal-доменов без остановки Nginx
    if [ "${#NEW_STEAL_DOMS[@]}" -gt 0 ]; then
        local sd_ssl
        for sd_ssl in "${NEW_STEAL_DOMS[@]}"; do
            if [ "$SSL_ENGINE_CHOICE" = "1" ]; then
                if is_valid_real_cert "/etc/letsencrypt/live/$sd_ssl/fullchain.pem" "/etc/letsencrypt/live/$sd_ssl/privkey.pem"; then
                    ok "Сертификат для $sd_ssl уже существует и валиден."
                else
                    command -v certbot >/dev/null 2>&1 || { wait_for_apt_lock; apt-get -o DPkg::Lock::Timeout=120 install -y certbot -q; }
                    log "Выпуск сертификата Certbot для $sd_ssl (без остановки Nginx)..."
                    local -a cb_email_args=("--register-unsafely-without-email")
                    if [ -f /etc/letsencrypt/cli.ini ]; then
                        cb_email_args=()
                    fi
                    if certbot certonly --webroot -w "$WEBROOT" --cert-name "$sd_ssl" --expand --non-interactive --agree-tos "${cb_email_args[@]}" -d "$sd_ssl"; then
                        ok "Сертификат для $sd_ssl получен."
                    else
                        warn "Не удалось выпустить Let's Encrypt для $sd_ssl."
                        if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $sd_ssl (будет заменён при продлении)?" "y"; then
                            gen_emergency_selfsigned "$sd_ssl"
                            ok "Аварийный Self-Signed SSL для $sd_ssl создан."
                        else
                            die "Отменено из-за отсутствия SSL для $sd_ssl."
                        fi
                    fi
                fi
            else
                local acme_bin="/root/.acme.sh/acme.sh"
                if is_valid_real_cert "/etc/ssl/acme/$sd_ssl/fullchain.pem" "/etc/ssl/acme/$sd_ssl/privkey.pem"; then
                    ok "Сертификат acme.sh для $sd_ssl уже существует и валиден."
                elif [ -x "$acme_bin" ] && "$acme_bin" --issue --dns dns_cf -d "$sd_ssl" --server letsencrypt --force; then
                    mkdir -p "/etc/ssl/acme/$sd_ssl"
                    chmod 755 "/etc/ssl/acme/$sd_ssl"
                    "$acme_bin" --install-cert -d "$sd_ssl" \
                        --key-file "/etc/ssl/acme/$sd_ssl/privkey.pem" \
                        --fullchain-file "/etc/ssl/acme/$sd_ssl/fullchain.pem" \
                        --reloadcmd "/etc/ssl/acme/nginx-reload.sh"
                    ok "Сертификат acme.sh для $sd_ssl получен."
                else
                    warn "Не удалось выпустить SSL через acme.sh для $sd_ssl."
                    if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $sd_ssl?" "y"; then
                        gen_emergency_selfsigned "$sd_ssl"
                        ok "Аварийный Self-Signed SSL для $sd_ssl создан."
                    else
                        die "Отменено из-за отсутствия SSL для $sd_ssl."
                    fi
                fi
            fi
            chmod 755 /etc/letsencrypt /etc/letsencrypt/live /etc/letsencrypt/archive /etc/ssl/acme /etc/ssl/emergency 2>/dev/null || true
            find -L /etc/letsencrypt/live/ /etc/ssl/acme/ /etc/ssl/emergency/ -maxdepth 2 -type f ! -name 'privkey*.pem' -exec chmod 644 {} + 2>/dev/null || true
            find -L /etc/letsencrypt/live/ /etc/ssl/acme/ /etc/ssl/emergency/ -maxdepth 2 -type f -name 'privkey*.pem' -exec chmod 600 {} + 2>/dev/null || true
        done
    fi

    # Генерация ML-KEM-768 при создании нового xHTTP инбаунда
    local addon_need_xhttp_create=0 _xi_chk
    for _xi_chk in "${NEW_XHTTP_ITEMS[@]:-}"; do
        if [[ "$_xi_chk" == *"|create" ]]; then
            addon_need_xhttp_create=1
        fi
    done
    local addon_xhttp_dec="none" addon_xhttp_enc="none"
    if [ "$addon_need_xhttp_create" -eq 1 ]; then
        log "Генерация постквантового ключа ML-KEM-768 ($xray_bin vlessenc)..."
        local vl_out vl_pair
        if vl_out=$("$xray_bin" vlessenc 2>&1); then
            vl_pair=$(VL_OUT="$vl_out" python3 - << 'EOF_VLESSENC'
import os, re
txt = os.environ.get("VL_OUT", "")
blocks = re.split(r"(?=Authentication:\s*)", txt)
ml_blocks = [b for b in blocks if re.search(r"Authentication:\s*ML-KEM-768", b, re.I)]
chosen = ""
for b in ml_blocks:
    if ".native." in b:
        chosen = b
        break
if not chosen and ml_blocks:
    chosen = ml_blocks[0]
if chosen:
    dec_m = re.search(r'"decryption"\s*:\s*"(mlkem768[^"]+)"', chosen)
    enc_m = re.search(r'"encryption"\s*:\s*"(mlkem768[^"]+)"', chosen)
    print(f"{dec_m.group(1) if dec_m else ''}|{enc_m.group(1) if enc_m else ''}")
else:
    pairs = re.findall(r'"decryption"\s*:\s*"(mlkem768[^"]+)"[\s\S]{0,200}?"encryption"\s*:\s*"(mlkem768[^"]+)"', txt)
    if pairs:
        best = max(pairs, key=lambda p: len(p[1]))
        print(f"{best[0]}|{best[1]}")
    else:
        print("|")
EOF_VLESSENC
            )
            addon_xhttp_dec="${vl_pair%%|*}"
            addon_xhttp_enc="${vl_pair#*|}"
        fi
        if [[ ! "$addon_xhttp_dec" =~ ^mlkem768 ]] || [ -z "$addon_xhttp_enc" ]; then
            warn "Не удалось сгенерировать ML-KEM-768 через vlessenc!"
            prompt_yes_no "Продолжить добавление xHTTP БЕЗ ML-KEM-768 (decryption=none)?" "n" || die "Добавление xHTTP отменено."
            addon_xhttp_dec="none"
            addon_xhttp_enc="none"
        else
            ok "Ключ ML-KEM-768 для нового xHTTP сгенерирован."
        fi
    fi

    # 1) Обновление БД 3X-UI (только для новых инбаундов с db_mode=create)
    if [ "$addon_need_db" -eq 1 ]; then
        log "Остановка x-ui и точечное добавление инбаунда(ов) в $db_p..."
        systemctl stop x-ui 2>/dev/null || true
        local _aw=0
        while [ "$_aw" -lt 15 ]; do
            pgrep -x x-ui >/dev/null 2>&1 || break
            sleep 1
            _aw=$((_aw + 1))
        done

        local steal_ser classic_ser xhttp_ser
        steal_ser=$(IFS=';'; echo "${NEW_STEAL_ITEMS[*]:-}")
        classic_ser=$(IFS=';'; echo "${NEW_CLASSIC_ITEMS[*]:-}")
        xhttp_ser=$(IFS=';'; echo "${NEW_XHTTP_ITEMS[*]:-}")

        DB_PATH="$db_p" NODE_DOMAIN="$NODE_DOMAIN" PRIMARY_DOMAIN="$PRIMARY_DOMAIN" \
        STEAL_SER="$steal_ser" CLASSIC_SER="$classic_ser" XHTTP_SER="$xhttp_ser" \
        VLESS_DEC="$addon_xhttp_dec" VLESS_ENC="$addon_xhttp_enc" ATTACH_ALL="$attach_all_clients" \
        python3 - << 'EOF_ADDON_APPLY_DB'
# -*- coding: utf-8 -*-
import base64, json, os, secrets, sqlite3, time, uuid

P = 2**255 - 19
A24 = 121665

def x25519(k, u=9):
    x1, x2, z2, x3, z3 = u, 1, 0, u, 1
    for i in range(254, -1, -1):
        bit = (k >> i) & 1
        if bit: x2, x3 = x3, x2; z2, z3 = z3, z2
        A = (x2 + z2) % P; AA = (A * A) % P; B = (x2 - z2) % P; BB = (B * B) % P
        E = (AA - BB) % P; C = (x3 + z3) % P; D = (x3 - z3) % P
        DA = (D * A) % P; CB = (C * B) % P
        x3 = pow(DA + CB, 2, P); z3 = (x1 * pow(DA - CB, 2, P)) % P
        x2 = (AA * BB) % P; z2 = (E * (AA + A24 * E)) % P
        if bit: x2, x3 = x3, x2; z2, z3 = z3, z2
    return (x2 * pow(z2, P - 2, P)) % P

def gen_reality_kp():
    raw_b = bytearray(os.urandom(32))
    raw_b[0] &= 248; raw_b[31] &= 127; raw_b[31] |= 64
    pub = x25519(int.from_bytes(raw_b, "little"), 9).to_bytes(32, "little")
    return base64.urlsafe_b64encode(bytes(raw_b)).decode().rstrip("="), base64.urlsafe_b64encode(pub).decode().rstrip("=")

db_p = os.environ["DB_PATH"]
conn = sqlite3.connect(db_p, timeout=60.0)
cur = conn.cursor()
cur.execute("PRAGMA busy_timeout = 60000")
cur.execute("PRAGMA journal_mode = WAL")
cur.execute("PRAGMA synchronous = NORMAL")

uid_row = cur.execute("SELECT id FROM users LIMIT 1").fetchone()
uid = uid_row[0] if uid_row else 1
pg_row = cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
panel_guid = str(pg_row[0]).strip() if pg_row and pg_row[0] else ""
node_domain = os.environ["NODE_DOMAIN"]
attach_all = os.environ.get("ATTACH_ALL", "0") == "1"
now_ms = int(time.time() * 1000)

tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
ib_cols = {r[1] for r in cur.execute("PRAGMA table_info(inbounds)").fetchall()}
cl_cols = {r[1] for r in cur.execute("PRAGMA table_info(clients)").fetchall()} if "clients" in tables else set()
h_cols = {r[1] for r in cur.execute("PRAGMA table_info(hosts)").fetchall()} if "hosts" in tables else set()
ci_cols = {r[1] for r in cur.execute("PRAGMA table_info(client_inbounds)").fetchall()} if "client_inbounds" in tables else set()
ct_cols = {r[1] for r in cur.execute("PRAGMA table_info(client_traffics)").fetchall()} if "client_traffics" in tables else set()

enable_agh = os.path.exists("/opt/AdGuardHome/AdGuardHome.yaml")
sniff_json = json.dumps(
    {"enabled": True, "destOverride": ["http", "tls", "quic"], "routeOnly": True}
    if enable_agh
    else {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]}
)

def pick_clients_for_inbound(flow_val):
    out_json = []
    out_links = []
    if "clients" not in tables:
        return out_json, out_links
    opt = [c for c in ("enable", "expiry_time", "total_gb", "reset", "limit_ip", "tg_id", "comment", "security") if c in cl_cols]
    sel = "id, email, uuid, password, auth, sub_id" + ((", " + ", ".join(opt)) if opt else "")
    if attach_all:
        rows = cur.execute(f"SELECT {sel} FROM clients WHERE enable = 1 AND uuid IS NOT NULL AND uuid != '' AND LOWER(email) != 'awg-v3-client' ORDER BY id ASC").fetchall()
    else:
        rows = cur.execute(f"SELECT {sel} FROM clients WHERE LOWER(email) = 'test' LIMIT 1").fetchall()
        if not rows:
            t_pwd = secrets.token_hex(8)
            t_uid = str(uuid.uuid4())
            t_sub = f"sub_{secrets.token_hex(10)}"
            t_map = {
                "email": "Test", "sub_id": t_sub, "uuid": t_uid, "password": t_pwd, "auth": t_pwd,
                "flow": "xtls-rprx-vision", "security": "auto", "reverse": "",
                "wg_private_key": "", "wg_public_key": "", "wg_allowed_ips": "", "wg_pre_shared_key": "",
                "wg_keep_alive": 25, "wg_forwarded_ports": "", "secret": "", "ad_tag": "",
                "limit_ip": 0, "limit_hwid": 0, "total_gb": 0, "expiry_time": 0, "enable": 1,
                "tg_id": 0, "group_name": "", "comment": "", "reset": 0, "reset_day": 0, "reset_max": 0,
                "traffic_reset": "never", "traffic_reset_day": 1, "created_at": now_ms, "updated_at": now_ms, "sync_orphaned_at": 0,
            }
            flt = {k: v for k, v in t_map.items() if k in cl_cols}
            ks = list(flt.keys())
            cur.execute(f"INSERT INTO clients ({','.join(f'\"{k}\"' for k in ks)}) VALUES ({','.join(['?'] * len(ks))})", [flt[k] for k in ks])
            rows = cur.execute(f"SELECT {sel} FROM clients WHERE id = ?", (cur.lastrowid,)).fetchall()
    for r in rows:
        cid, em, cuuid, cpwd, cauth, csub = r[:6]
        ex = dict(zip(opt, r[6:]))
        csub = str(csub or "").strip() or f"sub_{secrets.token_hex(10)}"
        entry = {
            "id": str(cuuid), "email": str(em), "subId": csub, "flow": flow_val,
            "enable": bool(ex["enable"]) if "enable" in ex and ex["enable"] is not None else True,
            "expiryTime": int(ex.get("expiry_time") or 0), "totalGB": int(ex.get("total_gb") or 0),
            "reset": int(ex.get("reset") or 0), "limitIp": int(ex.get("limit_ip") or 0),
            "tgId": int(ex.get("tg_id") or 0), "comment": str(ex.get("comment") or ""),
            "security": str(ex.get("security") or "auto"),
        }
        if cpwd: entry["password"] = cpwd
        if cauth: entry["auth"] = cauth
        out_json.append(entry)
        out_links.append((cid, em, flow_val, int(ex.get("expiry_time") or 0), int(ex.get("total_gb") or 0), int(ex.get("reset") or 0)))
    return out_json, out_links

def alloc_unique_tag(base_tag):
    cand = base_tag
    n = 2
    while cur.execute("SELECT 1 FROM inbounds WHERE tag = ? LIMIT 1", (cand,)).fetchone() is not None:
        cand = f"{base_tag}-{n}"
        n += 1
    return cand

def insert_inbound_and_links(port, tag, remark, s_obj, st_obj, links, host_addr, host_sec, host_sni, host_path, host_alpn, sort_o):
    ins = {
        "user_id": uid, "up": 0, "down": 0, "total": 0, "remark": remark, "enable": 1, "expiry_time": 0,
        "listen": "127.0.0.1", "port": port, "protocol": "vless",
        "settings": json.dumps(s_obj, ensure_ascii=False), "stream_settings": json.dumps(st_obj, ensure_ascii=False),
        "tag": tag, "sniffing": sniff_json, "share_addr_strategy": "node", "share_addr": "",
        "exclude_from_sub": 0, "disable_flow": 0,
    }
    if panel_guid and "origin_node_guid" in ib_cols:
        ins["origin_node_guid"] = panel_guid
    flt = {k: v for k, v in ins.items() if k in ib_cols}
    ks = list(flt.keys())
    cur.execute(f"INSERT INTO inbounds ({','.join(ks)}) VALUES ({','.join(['?'] * len(ks))})", [flt[k] for k in ks])
    ib_id = cur.lastrowid

    if "client_inbounds" in tables:
        for cid, em, fv, exp_t, tot_gb, rst in links:
            ci_d = {"client_id": cid, "inbound_id": ib_id, "flow_override": fv, "created_at": now_ms}
            if "incarnation" in ci_cols:
                ci_d["incarnation"] = secrets.token_hex(16)
            ci_f = {k: v for k, v in ci_d.items() if k in ci_cols}
            ci_k = list(ci_f.keys())
            cur.execute(f"INSERT OR IGNORE INTO client_inbounds ({','.join(ci_k)}) VALUES ({','.join(['?'] * len(ci_k))})", [ci_f[k] for k in ci_k])
            if "client_traffics" in tables and ct_cols:
                if cur.execute("SELECT 1 FROM client_traffics WHERE LOWER(email) = LOWER(?) LIMIT 1", (em,)).fetchone() is None:
                    ct_d = {"inbound_id": ib_id, "enable": 1, "email": em, "up": 0, "down": 0, "expiry_time": exp_t, "total": tot_gb, "reset": rst}
                    ct_f = {k: v for k, v in ct_d.items() if k in ct_cols}
                    ct_k = list(ct_f.keys())
                    cur.execute(f"INSERT OR IGNORE INTO client_traffics ({','.join(ct_k)}) VALUES ({','.join(['?'] * len(ct_k))})", [ct_f[k] for k in ct_k])

    if "hosts" in tables and h_cols:
        gid = str(uuid.uuid4())
        h_d = {
            "group_id": gid, "groupId": gid, "inbound_id": ib_id, "inboundId": ib_id,
            "sort_order": sort_o, "sortOrder": sort_o, "remark": remark, "address": host_addr,
            "port": 443, "security": host_sec, "sni": host_sni, "host_header": "", "hostHeader": "",
            "path": host_path, "alpn": json.dumps(host_alpn), "fingerprint": "firefox",
            "allow_insecure": 0, "allowInsecure": 0, "is_disabled": 0, "isDisabled": 0,
            "is_hidden": 0, "isHidden": 0, "tags": "[]", "ech_config_list": "", "mux_params": "",
            "sockopt_params": "", "final_mask": "", "exclude_from_sub_types": "[]",
            "pinned_peer_cert_sha256": "[]", "node_guids": "[]", "random_count": 1,
        }
        hf = {k: v for k, v in h_d.items() if k in h_cols}
        hk = list(hf.keys())
        cur.execute(f"INSERT INTO hosts ({','.join(hk)}) VALUES ({','.join(['?'] * len(hk))})", [hf[k] for k in hk])

for item in [x for x in os.environ.get("STEAL_SER", "").split(";") if x]:
    p_s, doms_csv, mode_s = item.split("|", 2)
    if mode_s != "create":
        continue
    p_i = int(p_s)
    doms = [d.strip() for d in doms_csv.split(",") if d.strip()]
    prim_sni = doms[0]
    r_priv, r_pub = gen_reality_kp()
    sids = [secrets.token_hex(8) for _ in range(6)]
    c_json, c_links = pick_clients_for_inbound("xtls-rprx-vision")
    tag = alloc_unique_tag("in-steal-reality" if p_i == 45443 else f"in-steal-reality-{p_i}")
    rem = f"REALITY Steal-OneSelf ({prim_sni})"
    s_obj = {"clients": c_json, "decryption": "none", "encryption": "none"}
    st_obj = {
        "network": "tcp", "security": "reality",
        "tcpSettings": {"acceptProxyProtocol": True, "header": {"type": "none"}},
        "realitySettings": {
            "show": False, "xver": 1, "target": "127.0.0.1:9443", "dest": "127.0.0.1:9443",
            "serverNames": doms, "privateKey": r_priv, "minClientVer": "0.0.0",
            "maxClientVer": "", "maxTimediff": 0, "shortIds": sids, "mldsa65Seed": "",
            "settings": {"publicKey": r_pub, "fingerprint": "firefox", "serverName": prim_sni, "shortId": sids[0], "spiderX": "/", "mldsa65Verify": ""},
            "spiderX": "/"
        },
        "externalProxy": [{"dest": prim_sni, "port": 443, "forceTls": "same", "sni": prim_sni, "remark": rem}]
    }
    insert_inbound_and_links(p_i, tag, rem, s_obj, st_obj, c_links, prim_sni, "same", prim_sni, "", [], 1)

for item in [x for x in os.environ.get("CLASSIC_SER", "").split(";") if x]:
    p_s, snis_csv, mode_s = item.split("|", 2)
    if mode_s != "create":
        continue
    p_i = int(p_s)
    snis = [s.strip() for s in snis_csv.split(",") if s.strip()]
    prim_sni = snis[0]
    r_priv, r_pub = gen_reality_kp()
    sids = [secrets.token_hex(8) for _ in range(6)]
    c_json, c_links = pick_clients_for_inbound("xtls-rprx-vision")
    tag = alloc_unique_tag("in-classic-reality" if p_i == 46443 else f"in-classic-reality-{p_i}")
    rem = f"REALITY Classic ({prim_sni})"
    s_obj = {"clients": c_json, "decryption": "none", "encryption": "none"}
    st_obj = {
        "network": "tcp", "security": "reality",
        "tcpSettings": {"acceptProxyProtocol": True, "header": {"type": "none"}},
        "realitySettings": {
            "show": False, "xver": 0, "target": f"{prim_sni}:443", "dest": f"{prim_sni}:443",
            "serverNames": snis, "privateKey": r_priv, "minClientVer": "0.0.0",
            "maxClientVer": "", "maxTimediff": 0, "shortIds": sids, "mldsa65Seed": "",
            "settings": {"publicKey": r_pub, "fingerprint": "firefox", "serverName": prim_sni, "shortId": sids[0], "spiderX": "/", "mldsa65Verify": ""},
            "spiderX": "/"
        },
        "externalProxy": [{"dest": node_domain, "port": 443, "forceTls": "same", "sni": prim_sni, "remark": rem}]
    }
    insert_inbound_and_links(p_i, tag, rem, s_obj, st_obj, c_links, node_domain, "same", prim_sni, "", [], 1)

v_dec = os.environ.get("VLESS_DEC", "none").strip() or "none"
v_enc = os.environ.get("VLESS_ENC", "none").strip() or "none"
for item in [x for x in os.environ.get("XHTTP_SER", "").split(";") if x]:
    p_s, xpath, mode_s = item.split("|", 2)
    if mode_s != "create":
        continue
    p_i = int(p_s)
    f_val = "xtls-rprx-vision" if v_dec.startswith("mlkem768") else ""
    c_json, c_links = pick_clients_for_inbound(f_val)
    tag = alloc_unique_tag("in-xhttp-stream" if p_i == 50443 else f"in-xhttp-stream-{p_i}")
    rem = f"VLESS xHTTP ({node_domain})"
    s_obj = {"clients": c_json, "decryption": v_dec, "encryption": v_enc}
    st_obj = {
        "network": "xhttp",
        "xhttpSettings": {
            "path": xpath, "host": node_domain, "mode": "stream-one", "noSSEHeader": True,
            "xPaddingBytes": "120-1120", "xPaddingObfsMode": True,
            "xPaddingPlacement": "header", "xPaddingHeader": "X-Amz-Meta-Trace", "xPaddingMethod": "tokenish",
            "xPaddingKey": "X-Amz-Meta-Trace",
            "xmux": {"maxConcurrency": "0", "maxConnections": "2-3", "cMaxReuseTimes": "150-300", "hMaxRequestTimes": "300-500", "hMaxReusableSecs": "900-1800", "hKeepAlivePeriod": 3000},
            "enableXmux": True
        },
        "security": "none",
        "sockopt": {"trustedXForwardedFor": ["X-Forwarded-For"]},
        "externalProxy": [{"dest": node_domain, "port": 443, "forceTls": "tls", "sni": node_domain, "fingerprint": "firefox", "alpn": ["h2"], "remark": rem}]
    }
    insert_inbound_and_links(p_i, tag, rem, s_obj, st_obj, c_links, node_domain, "tls", node_domain, xpath, ["h2"], 2)

if "client_inbounds" in tables and "incarnation" in ci_cols:
    cur.execute("UPDATE client_inbounds SET incarnation = lower(hex(randomblob(16))) WHERE incarnation IS NULL OR incarnation = ''")

conn.commit()
try:
    cur.execute("PRAGMA wal_checkpoint(TRUNCATE)")
except Exception:
    pass
conn.close()
EOF_ADDON_APPLY_DB

        chmod 0600 "$db_p" "${db_p}-wal" "${db_p}-shm" 2>/dev/null || true
    fi

    # 2) Точечное обновление /etc/nginx/stream.d/00-stream.conf и /etc/nginx/conf.d/02-steal-fallback.conf
    if [ "${#NEW_STEAL_ITEMS[@]}" -gt 0 ] || [ "${#NEW_CLASSIC_ITEMS[@]}" -gt 0 ]; then
        local stream_pairs=""
        local itm p_i d_csv d_m sni_x
        for itm in "${NEW_STEAL_ITEMS[@]:-}" "${NEW_CLASSIC_ITEMS[@]:-}"; do
            [ -n "$itm" ] || continue
            IFS='|' read -r p_i d_csv d_m <<< "$itm"
            IFS=',' read -r -a _s_arr <<< "$d_csv"
            for sni_x in "${_s_arr[@]}"; do
                [ -n "$sni_x" ] && stream_pairs="${stream_pairs}${sni_x}:${p_i};"
            done
        done

        STREAM_PAIRS="$stream_pairs" NET_TOPOLOGY="$NET_TOPOLOGY" python3 - << 'EOF_ADDON_PATCH_STREAM'
import os, re

sp_path = "/etc/nginx/stream.d/00-stream.conf"
with open(sp_path, "r", encoding="utf-8") as f:
    txt = f.read()

pairs = []
for it in [x for x in os.environ.get("STREAM_PAIRS", "").split(";") if x]:
    sni, port = it.split(":", 1)
    pairs.append((sni.strip().lower(), port.strip()))

map_name = r"\$sni_gate_vpn" if "sni_gate_vpn" in txt else r"\$sni_gate"
m_map = re.search(rf"(map\s+\$ssl_preread_server_name\s+{map_name}\s*\{{[\s\S]*?)(\n\s*default\s+[^;]+;\s*\}})", txt)
if not m_map:
    raise RuntimeError("Не найден блок map $ssl_preread_server_name в 00-stream.conf")

map_head = m_map.group(1)
add_map = ""
needed_ports = []
for sni, port in pairs:
    if not re.search(rf"^\s*{re.escape(sni)}\s+", map_head, re.M):
        add_map += f"        {sni}     reality_backend_{port};\n"
    if port not in needed_ports:
        needed_ports.append(port)

if add_map:
    txt = txt[:m_map.start(2)] + "\n" + add_map.rstrip("\n") + txt[m_map.start(2):]

add_up = ""
for port in needed_ports:
    if not re.search(rf"upstream\s+reality_backend_{re.escape(port)}\s*\{{", txt):
        add_up += f"\n    upstream reality_backend_{port} {{\n        server 127.0.0.1:{port} max_fails=0;\n    }}\n"

if add_up:
    m_srv = re.search(r"(^\s*server\s*\{\s*listen\s+(?:\d+\.\d+\.\d+\.\d+:)?443\b)", txt, re.M)
    if not m_srv:
        raise RuntimeError("Не найден server { listen ... 443 } в 00-stream.conf")
    txt = txt[:m_srv.start(1)] + add_up + "\n" + txt[m_srv.start(1):]

tmp = sp_path + ".tmp"
with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), "w", encoding="utf-8") as fw:
    fw.write(txt)
os.replace(tmp, sp_path)
EOF_ADDON_PATCH_STREAM

        # Добавление уникальных заглушек и server{} блоков в 02-steal-fallback.conf для новых Steal-доменов
        if [ "${#NEW_STEAL_DOMS[@]}" -gt 0 ]; then
            local fb_conf="/etc/nginx/conf.d/02-steal-fallback.conf"
            local _ssock="/dev/shm/nginx-http.sock"
            [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && _ssock="/dev/shm/nginx-vpn.sock"
            cp -a "$fb_conf" "${fb_conf}.tmp" 2>/dev/null || : > "${fb_conf}.tmp"
            local s_dom s_cert_dir s_dom_esc
            for s_dom in "${NEW_STEAL_DOMS[@]}"; do
                generate_decoy_site "steal" "/var/www/steal/${s_dom}" "$s_dom" "$NGINX_USER" 0
                if grep -qE "server_name[[:space:]]+${s_dom//./\\.}[[:space:]]*;" "${fb_conf}.tmp" 2>/dev/null; then
                    continue
                fi
                s_dom_esc="${s_dom//./\\.}"
                s_cert_dir=$(get_ssl_cert_dir "$s_dom")
                cat << EOF >> "${fb_conf}.tmp"
server {
    listen unix:${_ssock} ssl proxy_protocol;
    listen 127.0.0.1:$REALITY_FALLBACK_PORT ssl proxy_protocol;
    http2 on;
    server_name $s_dom;
    set \$sni_mismatch 0;
    if (\$ssl_server_name !~* "^${s_dom_esc}\$") { set \$sni_mismatch 1; }
    if (\$ssl_server_name = "") { set \$sni_mismatch 0; }
    if (\$uri = /404.html) { set \$sni_mismatch 0; }
    if (\$sni_mismatch = 1) { return 421; }
    root $WEBROOT;

    ssl_certificate ${s_cert_dir}/fullchain.pem;
    ssl_certificate_key ${s_cert_dir}/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
${NGINX_PQ_CURVES_LINE}
    ssl_session_tickets off;
    ssl_session_cache shared:SSL_FALLBACK:1m;
    ssl_session_timeout 4h;

    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;

    set \$do_drop 0;
    if (\$badbot) { set \$do_drop 1; }
    if (\$uri = /404.html) { set \$do_drop 0; }
    if (\$do_drop = 1) { return 404; }
    if (\$request_method !~ ^(GET|HEAD|POST)\$) { return 405; }
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;

    location = /robots.txt { root /var/www/steal/${s_dom}; access_log off; }
    location ~ ^/(favicon\\.ico|favicon\\.svg)\$ { root /var/www/steal/${s_dom}; try_files /favicon.svg =404; access_log off; expires 30d; }
    location = /assets/img/favicon.svg { root /var/www/steal/${s_dom}; try_files /favicon.svg =404; access_log off; expires 7d; }
    location ~ ^/[a-z0-9_-]+\\.css\$ { root /var/www/steal/${s_dom}; expires 7d; access_log off; include /etc/nginx/snippets/hardened-headers.conf; add_header Cache-Control "public, max-age=604800, immutable" always; try_files \$uri =404; }
    location /assets/ { return 404; }
    location = / { default_type text/html; root /var/www/steal/${s_dom}; try_files /index.html =404; }
    location / { return 404; }
    location = /404.html { root $WEBROOT; internal; }
    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
EOF
            done
            chmod 0644 "${fb_conf}.tmp"
            mv -f "${fb_conf}.tmp" "$fb_conf"
        fi
    fi

    # 3) Точечное добавление VLESS xHTTP в /etc/nginx/nginx.conf и /etc/nginx/conf.d/01-main.conf
    if [ "${#NEW_XHTTP_ITEMS[@]}" -gt 0 ]; then
        local x_itm xp_p xp_path xp_m
        for x_itm in "${NEW_XHTTP_ITEMS[@]}"; do
            IFS='|' read -r xp_p xp_path xp_m <<< "$x_itm"
            TARGET_DOM="$NODE_DOMAIN"
            [ "${NET_TOPOLOGY:-single}" != "dual_iso" ] && TARGET_DOM="$PRIMARY_DOMAIN"

            XP_PORT="$xp_p" XP_PATH="$xp_path" TARGET_DOM="$TARGET_DOM" \
            XH_KA="${NGINX_XHTTP_KEEPALIVE:-64}" XH_BUF="${NGINX_XHTTP_BUF:-64k}" \
            XH_BUFS="${NGINX_XHTTP_BUFS:-8 64k}" XH_BUSY="${NGINX_XHTTP_BUSY:-128k}" \
            XH_BODY="${NGINX_XHTTP_BODY_BUF:-512k}" python3 - << 'EOF_ADDON_PATCH_XHTTP_NGX'
import os, re

xp_port = os.environ["XP_PORT"]
xp_path = os.environ["XP_PATH"]
xp_base = xp_path.rstrip("/")
t_dom = os.environ["TARGET_DOM"]

ngx_path = "/etc/nginx/nginx.conf"
with open(ngx_path, "r", encoding="utf-8") as f:
    ntxt = f.read()

m_up = re.search(rf"upstream\s+([A-Za-z0-9_]+)\s*\{{[^}}]*\b127\.0\.0\.1:{re.escape(xp_port)}\b", ntxt)
if m_up:
    up_name = m_up.group(1)
else:
    up_name = "xray_xhttp_stream" if not re.search(r"\bupstream\s+xray_xhttp_stream\b", ntxt) else f"xray_xhttp_stream_{xp_port}"
    up_line = (
        f"    upstream {up_name} {{ server 127.0.0.1:{xp_port}; "
        f"keepalive {os.environ['XH_KA']}; keepalive_requests 100000; keepalive_timeout 300s; }}\n"
    )
    m_sub = re.search(r"(^\s*upstream\s+sub_backend\s*\{[^\n]*\}\s*\n)", ntxt, re.M)
    if not m_sub:
        raise RuntimeError("Не найден upstream sub_backend в nginx.conf")
    ntxt = ntxt[:m_sub.end(1)] + up_line + ntxt[m_sub.end(1):]

esc_base = xp_base.replace(".", r"\.")
if xp_path.endswith("/"):
    bb_rule = f"        ~^[01]:[01]:{esc_base}/ 0;\n"
else:
    bb_rule = f"        ~^[01]:[01]:{esc_base}(?:/|\\?|$) 0;\n"
m_bb_blk = re.search(r'(map\s+"\$badbot_raw:\$is_scan_attempt:\$request_uri"\s+\$badbot\s*\{[\s\S]*?\})', ntxt)
if not m_bb_blk:
    raise RuntimeError("Не найден блок map $badbot в nginx.conf")
if bb_rule.strip() not in m_bb_blk.group(1):
    m_bb = re.search(r"(^\s*~\^\(\?:1:\[01\]\|0:1\):)", m_bb_blk.group(1), re.M)
    if not m_bb:
        raise RuntimeError("Не найден якорь в map $badbot в nginx.conf")
    ins_pos = m_bb_blk.start(1) + m_bb.start(1)
    ntxt = ntxt[:ins_pos] + bb_rule + ntxt[ins_pos:]

ntmp = ngx_path + ".tmp"
with os.fdopen(os.open(ntmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), "w", encoding="utf-8") as fw:
    fw.write(ntxt)
os.replace(ntmp, ngx_path)

m_path = "/etc/nginx/conf.d/01-main.conf"
with open(m_path, "r", encoding="utf-8") as f:
    mtxt = f.read()

loc_spec = f"location ^~ {xp_path}" if xp_path.endswith("/") else f"location ~ ^{esc_base}(?:/|$)"
loc_block = f"""    {loc_spec} {{
        if ($xhttp_allow = 0) {{ return 404; }}
        gzip off;
        proxy_http_version 2;
        proxy_set_header Connection "";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $ak_real_ip;
        proxy_set_header X-Forwarded-For $ak_real_ip;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_buffer_size {os.environ['XH_BUF']};
        proxy_buffers {os.environ['XH_BUFS']};
        proxy_busy_buffers_size {os.environ['XH_BUSY']};
        client_body_buffer_size {os.environ['XH_BODY']};
        proxy_max_temp_file_size 0;
        tcp_nodelay on;
        tcp_nopush off;
        proxy_socket_keepalive on;
        client_body_timeout 1h;
        send_timeout 1h;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        client_max_body_size 0;
        proxy_intercept_errors on;
        error_page 400 403 404 405 421 429 500 502 503 504 =404 /404.html;
        proxy_pass http://{up_name};
    }}
"""

m_srv = None
for m_open in re.finditer(r"^server\s*\{", mtxt, re.M):
    depth = 0
    i_ch = m_open.start()
    while i_ch < len(mtxt):
        ch = mtxt[i_ch]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                blk = mtxt[m_open.start():i_ch + 1]
                if re.search(r"listen\s+unix:/dev/shm/nginx-[^;]+;", blk) and re.search(rf"server_name\s+{re.escape(t_dom)}\s*;", blk):
                    m_ins = re.search(r"(\n\s*location\s+\^~\s+/\.well-known/acme-challenge/)", blk)
                    if m_ins:
                        m_srv = (blk, m_open.start() + m_ins.start(1))
                break
        i_ch += 1
    if m_srv is not None:
        break
if m_srv is None:
    raise RuntimeError(f"Не найден HTTPS server-блок для {t_dom} в 01-main.conf")

dup_re = rf"location\s+(?:\^~\s+{re.escape(xp_path)}|~\s+{re.escape(xp_path)}|~\s+\^{re.escape(esc_base)}\(\?:/\|\$\))\s*\{{"
if not re.search(dup_re, m_srv[0]):
    mtxt = mtxt[:m_srv[1]] + "\n" + loc_block + mtxt[m_srv[1]:]
    mtmp = m_path + ".tmp"
    with os.fdopen(os.open(mtmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), "w", encoding="utf-8") as fw:
        fw.write(mtxt)
    os.replace(mtmp, m_path)
EOF_ADDON_PATCH_XHTTP_NGX
        done
    fi

    # 4) Тест и горячая перезагрузка Nginx, а при изменении БД — перезапуск x-ui и xray -test
    nginx -t || die "Ошибка конфигурации Nginx после добавления инбаунда!"
    systemctl reload nginx
    ok "Nginx проверен и перезагружен без разрыва активных соединений."

    if [ "$addon_need_db" -eq 1 ]; then
        local restart_ts
        restart_ts=$(date +%s)
        systemctl restart x-ui || die "Не удалось перезапустить службу x-ui."
        local xui_ok=0
        local _addon_bin_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
        local _addon_xcfg="${_addon_bin_dir}/config.json"
        for _ in {1..15}; do
            if systemctl is-active --quiet x-ui && [ -s "$_addon_xcfg" ]; then
                local c_mt
                c_mt=$(stat -c %Y "$_addon_xcfg" 2>/dev/null || echo "0")
                if [ "$c_mt" -ge "$restart_ts" ]; then
                    xui_ok=1
                    break
                fi
            fi
            sleep 1
        done
        [ "$xui_ok" -eq 1 ] || die "3X-UI не обновил ${_addon_xcfg} за 15с после перезапуска (проверьте journalctl -u x-ui)."
        if [ -f "$_addon_xcfg" ]; then
            XRAY_LOCATION_ASSET="$_addon_bin_dir" "$xray_bin" -test -config "$_addon_xcfg" >/dev/null 2>&1 || \
                die "Ошибка валидации сгенерированного Xray-конфига (xray -test)."
            ok "Ядро Xray перезапущено и прошло xray -test."
        fi
    fi

    ROLLBACK_ACTIVE=0
    rm -rf "${NGINX_PRE_BAK:-}" "${XUI_PRE_BAK:-}" 2>/dev/null || true

    echo
    echo -e "${GREEN}=====================================================================${NC}"
    echo -e "${GREEN}  ADD-ON РЕЖИМ ВЫПОЛНЕН УСПЕШНО (Система, SSH, AWG, AGH не тронуты)  ${NC}"
    echo -e "${GREEN}=====================================================================${NC}"
    for itm in "${NEW_STEAL_ITEMS[@]:-}"; do
        [ -n "$itm" ] || continue
        IFS='|' read -r p_i d_csv d_m <<< "$itm"
        echo -e "  ${WHITE}Steal-Oneself REALITY:${NC} ${GREEN}127.0.0.1:${p_i} | Домены: ${d_csv} (${d_m})${NC}"
    done
    for itm in "${NEW_CLASSIC_ITEMS[@]:-}"; do
        [ -n "$itm" ] || continue
        IFS='|' read -r p_i d_csv d_m <<< "$itm"
        echo -e "  ${WHITE}Classic REALITY:${NC}       ${GREEN}127.0.0.1:${p_i} | SNI: ${d_csv} (${d_m})${NC}"
    done
    for itm in "${NEW_XHTTP_ITEMS[@]:-}"; do
        [ -n "$itm" ] || continue
        IFS='|' read -r p_i xp_p d_m <<< "$itm"
        echo -e "  ${WHITE}VLESS xHTTP (ML-KEM):${NC}  ${GREEN}${NODE_DOMAIN}:443 -> 127.0.0.1:${p_i} (Путь: ${xp_p}, ${d_m})${NC}"
    done
    echo -e "${GREEN}=====================================================================${NC}"
    return 0
}

XUI_ENV_LINE=$(python3 - << 'EOF_XUI_ENV_EARLY' 
import os, re
d = {"XUI_BIN_FOLDER": "/usr/local/x-ui/bin", "XUI_DB_FOLDER": "/etc/x-ui", "XUI_LOG_FOLDER": "/var/log/x-ui", "XUI_DB_TYPE": "sqlite"}
p = "/etc/default/x-ui"
if os.path.isfile(p):
    with open(p, "r", encoding="utf-8", errors="ignore") as f:
        for ln in f:
            m = re.match(r"^\s*(XUI_[A-Z0-9_]+)\s*=\s*(.+?)\s*$", ln)
            if m and m.group(1) in d:
                v = m.group(2).strip().strip('"').strip("'")
                if v:
                    d[m.group(1)] = v
print("|".join([d["XUI_BIN_FOLDER"], d["XUI_DB_FOLDER"], d["XUI_LOG_FOLDER"], d["XUI_DB_TYPE"]]))
EOF_XUI_ENV_EARLY
)
IFS='|' read -r XUI_BIN_DIR XUI_DB_DIR XUI_LOG_DIR XUI_DB_TYPE <<< "$XUI_ENV_LINE"
export XUI_BIN_DIR XUI_DB_DIR XUI_LOG_DIR XUI_DB_TYPE

if [ "${XUI_DB_TYPE,,}" != "sqlite" ] && [ -n "${XUI_DB_TYPE:-}" ]; then
    die "В /etc/default/x-ui задан XUI_DB_TYPE=${XUI_DB_TYPE}. Данный скрипт оркестрирует только SQLite (x-ui.db) во избежание потери данных PostgreSQL."
fi

for alt_db in "${XUI_DB_DIR}/x-ui.db" "/etc/x-ui/x-ui.db" "/usr/local/x-ui/bin/x-ui.db" "/etc/x-ui/db/x-ui.db"; do
    if [ -f "$alt_db" ]; then
        EXISTING_DB_PATH="$alt_db"
        export EXISTING_DB_PATH
        break
    fi
done

INSTALL_MODE="1"
if [ -n "$EXISTING_DB_PATH" ]; then
    if [ "${ADDON_REQ_REALITY:-0}" -eq 1 ] || [ "${ADDON_REQ_XHTTP:-0}" -eq 1 ]; then
        INSTALL_MODE="3"
        ok "Активирован точечный режим ADD-ON (--add-reality=${ADDON_REQ_REALITY}, --add-xhttp=${ADDON_REQ_XHTTP})."
    else
        echo
        echo -e "${YELLOW}=====================================================================${NC}"
        echo -e "${YELLOW}${BOLD}  ОБНАРУЖЕНА ДЕЙСТВУЮЩАЯ БАЗА 3X-UI: ${CYAN}${EXISTING_DB_PATH}${NC}"
        echo -e "${YELLOW}=====================================================================${NC}"
        echo -e "  1) ${RED}Чистая установка (Clean Install)${NC} — Сброс базы, новые ключи и клиенты"
        echo -e "  2) ${GREEN}${BOLD}Безопасное обновление (Safe Migration Mode)${NC} — Сохранение ВСЕХ клиентов,"
        echo -e "     их UUID, ключей, паролей, статистики и хостов + Dual-Sync реконсиляция инбаундов"
        echo -e "  3) ${CYAN}${BOLD}Точечное добавление REALITY / xHTTP (Add-On / Slave Mode)${NC} — добавить"
        echo -e "     новый инбаунд + SSL/Nginx-обвязку, не трогая ОС, UFW, AWG, AGH и настройки панели"
        prompt_choice "Выберите режим работы" "2" INSTALL_MODE "1" "2" "3"
    fi
elif [ "${ADDON_REQ_REALITY:-0}" -eq 1 ] || [ "${ADDON_REQ_XHTTP:-0}" -eq 1 ]; then
    die "Флаги --add-reality / --add-xhttp применимы только к уже развёрнутому серверу (база x-ui.db не найдена)."
fi

if [ -n "$EXISTING_DB_PATH" ]; then
    if [ "$INSTALL_MODE" = "2" ]; then
        ok "Активирован режим БЕЗОПАСНОГО ОБНОВЛЕНИЯ (Safe Migration Mode)!"
        log "Создание консистентного резервного бэкапа перед миграцией (stop -> wal_checkpoint TRUNCATE)..."
        _xui_was_active=0
        if systemctl is-active --quiet x-ui 2>/dev/null; then
            _xui_was_active=1
            systemctl stop x-ui 2>/dev/null || true
            _w_i=0
            while [ "$_w_i" -lt 15 ]; do
                pgrep -x x-ui >/dev/null 2>&1 || break
                sleep 1
                _w_i=$((_w_i + 1))
            done
        fi

        if [ -f "$EXISTING_DB_PATH" ]; then
            sqlite3 -cmd ".timeout 10000" "$EXISTING_DB_PATH" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null 2>&1 || true
            _mig_ic=$(sqlite3 -cmd ".timeout 10000" "$EXISTING_DB_PATH" "PRAGMA integrity_check;" 2>/dev/null | head -n1 || echo "err")
            if [ "$_mig_ic" != "ok" ]; then
                warn "PRAGMA integrity_check для ${EXISTING_DB_PATH} вернул: ${_mig_ic}"
            fi
        fi

        BACKUP_TAR="/root/backup_before_migration_$(date +%F_%H%M%S).tar.gz"
        MIG_BAK_PATHS=()
        for _mp in /etc/x-ui "${XUI_DB_DIR:-/etc/x-ui}" "${XUI_BIN_DIR:-/usr/local/x-ui/bin}" /usr/local/x-ui /etc/default/x-ui /etc/systemd/system/x-ui.service /etc/systemd/system/x-ui.service.d /etc/nginx /etc/letsencrypt /etc/ssl/acme /etc/amnezia/amneziawg /etc/myprivatecloud /etc/ufw/before.rules /etc/ufw/before6.rules /etc/ufw/after.init /usr/local/bin/apply-mss-clamp.sh /etc/sysctl.d/99-hardened-network.conf /opt/AdGuardHome/AdGuardHome.yaml; do
            if [ -e "$_mp" ] && ! in_array "${_mp#/}" "${MIG_BAK_PATHS[@]:-}"; then
                MIG_BAK_PATHS+=("${_mp#/}")
            fi
        done
        if [ "${#MIG_BAK_PATHS[@]}" -gt 0 ]; then
            _tar_rc=0
            tar -C / -czf "${BACKUP_TAR}.tmp" -- "${MIG_BAK_PATHS[@]}" 2>/dev/null || _tar_rc=$?
            if [ "$_tar_rc" -le 1 ] && [ -s "${BACKUP_TAR}.tmp" ]; then
                chmod 600 "${BACKUP_TAR}.tmp"
                mv -f "${BACKUP_TAR}.tmp" "$BACKUP_TAR"
            else
                rm -f "${BACKUP_TAR}.tmp" 2>/dev/null || true
                if [ "$_xui_was_active" -eq 1 ]; then
                    systemctl start x-ui 2>/dev/null || true
                fi
                die "Не удалось создать резервную копию миграции: $BACKUP_TAR"
            fi
        fi
        if [ "$_xui_was_active" -eq 1 ]; then
            systemctl start x-ui 2>/dev/null || true
        fi
        ok "Резервная копия создана: $BACKUP_TAR"
    elif [ "$INSTALL_MODE" = "1" ]; then
        EXISTING_DB_PATH=""
        export EXISTING_DB_PATH
        PRIMARY_DOMAIN=""
        NODE_DOMAIN=""
        AGH_DOMAIN=""
        AGH_USER="admin"
        AGH_PASS=""
        AGH_CLIENT_ID=""
        AGH_RAM_TELEMETRY="0"
        ENABLE_AGH=0
        PANEL_PORT=""
        PANEL_PATH=""
        SUB_PORT=""
        SUB_PATH=""
        warn "Выбрана ЧИСТАЯ УСТАНОВКА. Прежние клиенты, ключи и унаследованные переменные config.env сброшены!"
    fi
fi

if [ "$INSTALL_MODE" = "3" ]; then
    run_addon_inbound_mode
    exit 0
fi

DETECTED_COUNTRY=$(curl -s4 --connect-timeout 3 https://ipinfo.io/country 2>/dev/null || echo "")
if [ -z "$DETECTED_COUNTRY" ]; then
    DETECTED_COUNTRY=$(curl -s4 --connect-timeout 3 http://ip-api.com/line/?fields=countryCode 2>/dev/null || echo "")
fi

DEFAULT_GEO_PROFILE="2"
if [[ "${DETECTED_COUNTRY^^}" == "RU" ]]; then
    DEFAULT_GEO_PROFILE="1"
    ok "Сервер расположен в РФ (Геолокация: RU). Рекомендуется профиль [1]."
else
    ok "Сервер расположен за пределами РФ (Геолокация: ${DETECTED_COUNTRY:-Unknown}). Рекомендуется профиль [2]."
fi

echo -e "\n${WHITE}${BOLD}--- ВЫБОР СЕТЕВОГО ПРОФИЛЯ РАЗВЁРТЫВАНИЯ ---${NC}"
echo -e "  1) ${GREEN}[RU] Сервер в РФ${NC} (Яндекс DNS 77.88.8.8, CDN-зеркала, DoH over TCP)"
echo -e "  2) ${GREEN}[EU/World] Зарубежный сервер${NC} (Cloudflare DNS, прямой GitHub, DoQ)"
prompt_choice "Выберите сетевой профиль" "$DEFAULT_GEO_PROFILE" GEO_PROFILE "1" "2"
export GEO_PROFILE

save_resolv_backup
if [ "$GEO_PROFILE" = "1" ]; then
    log "Активация сетевой стратегии для РФ (Яндекс DNS Primary)..."
    cat << 'EOF' > /etc/resolv.conf.tmp
nameserver 77.88.8.8
nameserver 77.88.8.1
nameserver 8.8.8.8
EOF
    write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось обновить /etc/resolv.conf."
else
    log "Активация сетевой стратегии для зарубежного сервера (Cloudflare Primary)..."
    cat << 'EOF' > /etc/resolv.conf.tmp
nameserver 1.1.1.1
nameserver 8.8.8.8
nameserver 9.9.9.9
EOF
    write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось обновить /etc/resolv.conf."
fi

has_active_zram() {
    grep -qE '^(/dev/)?zram[0-9]+\b' /proc/swaps 2>/dev/null
}

has_active_disk_swap() {
    awk 'NR>1 && $1 !~ /^(\/dev\/)?zram[0-9]+$/ {f=1} END{exit !f}' /proc/swaps 2>/dev/null
}

get_total_active_swap_mb() {
    awk 'NR>1 {s+=$3} END{printf "%d", int(s/1024)}' /proc/swaps 2>/dev/null || echo "0"
}

get_active_swap_summary() {
    local sum
    sum=$(awk 'NR>1 && $1 != "" {printf "%s (%d MB, pri=%s); ", $1, int($3/1024), $5}' /proc/swaps 2>/dev/null | sed 's/; $//' || true)
    printf '%s' "${sum:-Отсутствует}"
}

disable_managed_swapfile() {
    if grep -qE '^/swapfile[[:space:]]' /proc/swaps 2>/dev/null; then
        swapoff /swapfile 2>/dev/null || true
    fi
    if [ -f /etc/fstab ] && grep -qE '^[[:space:]]*/swapfile[[:space:]]|# hardened-master-swap' /etc/fstab 2>/dev/null; then
        awk '$1 != "/swapfile" && $0 !~ /# hardened-master-swap/' /etc/fstab > /etc/fstab.tmp 2>/dev/null || true
        chmod 0644 /etc/fstab.tmp 2>/dev/null || true
        mv -f /etc/fstab.tmp /etc/fstab 2>/dev/null || true
    fi
    rm -f /swapfile /swapfile.tmp 2>/dev/null || true
}

disable_managed_zram() {
    if systemctl list-unit-files zram-swap.service >/dev/null 2>&1; then
        systemctl disable --now zram-swap.service >/dev/null 2>&1 || true
    fi
    swapoff /dev/zram0 2>/dev/null || swapoff /zram0 2>/dev/null || true
    if [ -w /sys/block/zram0/reset ]; then
        echo 1 > /sys/block/zram0/reset 2>/dev/null || true
    fi
    rm -f /etc/systemd/system/zram-swap.service /usr/local/bin/zram-swap.sh /usr/local/bin/zram-swap.sh.tmp /etc/modules-load.d/zram.conf /etc/modules-load.d/zram.conf.tmp 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
}

setup_disk_swapfile() {
    local free_root_mb old_swap_mb avail_mb swap_mb root_fstype dd_needed btrfs_mkswap_ok min_req_mb
    free_root_mb=$(df -Pm / 2>/dev/null | awk 'NR==2 {print $4}' || echo "0")
    old_swap_mb=0
    if [ -f /swapfile ]; then
        old_swap_mb=$(du -m /swapfile 2>/dev/null | awk '{print $1}' || echo "0")
    fi
    avail_mb=$(( free_root_mb + old_swap_mb ))

    if [ "$avail_mb" -ge 6144 ]; then
        swap_mb=2048
    elif [ "$avail_mb" -ge 2560 ]; then
        swap_mb=1024
    elif [ "$TOTAL_RAM_MB" -lt 750 ] && [ "$avail_mb" -ge 1536 ]; then
        swap_mb=512
    else
        min_req_mb=2560
        if [ "$TOTAL_RAM_MB" -lt 750 ]; then
            min_req_mb=1536
        fi
        warn "Недостаточно свободного места на '/' (${avail_mb} MB доступно; требуется >= ${min_req_mb} MB). Создание /swapfile пропущено."
        return 1
    fi

    log "Настройка дискового Swap-файла (/swapfile, ${swap_mb} MB)..."
    if grep -qE '^/swapfile[[:space:]]' /proc/swaps 2>/dev/null; then
        swapoff /swapfile 2>/dev/null || true
    fi
    rm -f /swapfile /swapfile.tmp

    root_fstype=$(findmnt -n -o FSTYPE / 2>/dev/null || df -PT / 2>/dev/null | awk 'NR==2{print $2}' || echo "ext4")
    dd_needed=0
    btrfs_mkswap_ok=0
    if [ "$root_fstype" = "btrfs" ]; then
        if command -v btrfs >/dev/null 2>&1 && btrfs filesystem mkswapfile --size "${swap_mb}m" /swapfile.tmp >/dev/null 2>&1; then
            btrfs_mkswap_ok=1
        else
            truncate -s 0 /swapfile.tmp
            chattr +C /swapfile.tmp 2>/dev/null || true
            dd if=/dev/zero of=/swapfile.tmp bs=1M count="$swap_mb" status=none
        fi
    else
        if ! fallocate -l "${swap_mb}M" /swapfile.tmp 2>/dev/null; then
            dd if=/dev/zero of=/swapfile.tmp bs=1M count="$swap_mb" status=none
            dd_needed=1
        fi
    fi

    chmod 0600 /swapfile.tmp
    if [ "$btrfs_mkswap_ok" -eq 0 ]; then
        mkswap /swapfile.tmp >/dev/null
    fi
    mv -f /swapfile.tmp /swapfile
    chmod 0600 /swapfile

    if ! swapon /swapfile 2>/dev/null; then
        if [ "$dd_needed" -eq 0 ]; then
            warn "swapon после fallocate не поддерживается ФС ${root_fstype}; пересоздание /swapfile через dd..."
            rm -f /swapfile /swapfile.tmp
            truncate -s 0 /swapfile.tmp 2>/dev/null || true
            if [ "$root_fstype" = "btrfs" ]; then
                chattr +C /swapfile.tmp 2>/dev/null || true
            fi
            dd if=/dev/zero of=/swapfile.tmp bs=1M count="$swap_mb" status=none
            chmod 0600 /swapfile.tmp
            mkswap /swapfile.tmp >/dev/null
            mv -f /swapfile.tmp /swapfile
            chmod 0600 /swapfile
            if ! swapon /swapfile 2>/dev/null; then
                rm -f /swapfile
                warn "Не удалось активировать /swapfile (запрет ядра или ФС)."
                return 1
            fi
        else
            rm -f /swapfile
            warn "Не удалось активировать /swapfile (запрет ядра или ФС)."
            return 1
        fi
    fi

    if [ -f /etc/fstab ]; then
        awk '$1 != "/swapfile" && $0 !~ /# hardened-master-swap/' /etc/fstab > /etc/fstab.tmp 2>/dev/null || true
    else
        : > /etc/fstab.tmp
    fi
    printf '/swapfile none swap sw 0 0 # hardened-master-swap\n' >> /etc/fstab.tmp
    chmod 0644 /etc/fstab.tmp
    mv -f /etc/fstab.tmp /etc/fstab

    sysctl -w vm.swappiness=10 >/dev/null 2>&1 || true
    ok "Дисковый Swap (/swapfile, ${swap_mb} MB) активирован и закреплён в /etc/fstab."
    return 0
}

setup_native_zram() {
    local zram_mb k_rel
    zram_mb=$(( TOTAL_RAM_MB / 2 ))
    [ "$zram_mb" -lt 512 ] && zram_mb=512
    [ "$zram_mb" -gt 4096 ] && zram_mb=4096

    for _zsvc in zramswap.service systemd-zram-setup@zram0.service; do
        if systemctl list-unit-files "$_zsvc" >/dev/null 2>&1; then
            systemctl stop "$_zsvc" >/dev/null 2>&1 || true
            systemctl mask "$_zsvc" >/dev/null 2>&1 || true
        fi
    done
    modprobe zram num_devices=1 2>/dev/null || modprobe zram 2>/dev/null || true
    if command -v udevadm >/dev/null 2>&1; then
        udevadm settle --timeout=5 2>/dev/null || true
    fi
    if [ ! -e /sys/block/zram0 ] && [ -r /sys/class/zram-control/hot_add ]; then
        cat /sys/class/zram-control/hot_add >/dev/null 2>&1 || true
        if command -v udevadm >/dev/null 2>&1; then
            udevadm settle --timeout=5 2>/dev/null || true
        fi
    fi

    if [ ! -b /dev/zram0 ] && [ "${OS_ID:-}" = "ubuntu" ]; then
        k_rel=$(uname -r)
        log "Модуль zram отсутствует в базовом образе; установка linux-modules-extra-${k_rel}..."
        wait_for_apt_lock
        if ! DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q "linux-modules-extra-${k_rel}" >/dev/null 2>&1; then
            wait_for_apt_lock
            apt-get -o DPkg::Lock::Timeout=120 update -q >/dev/null 2>&1 || true
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q "linux-modules-extra-${k_rel}" >/dev/null 2>&1 || true
        fi
        depmod -a "$k_rel" 2>/dev/null || true
        modprobe zram num_devices=1 2>/dev/null || modprobe zram 2>/dev/null || true
        if command -v udevadm >/dev/null 2>&1; then
            udevadm settle --timeout=5 2>/dev/null || true
        fi
        if [ ! -e /sys/block/zram0 ] && [ -r /sys/class/zram-control/hot_add ]; then
            cat /sys/class/zram-control/hot_add >/dev/null 2>&1 || true
            if command -v udevadm >/dev/null 2>&1; then
                udevadm settle --timeout=5 2>/dev/null || true
            fi
        fi
    fi

    if [ ! -b /dev/zram0 ]; then
        warn "Модуль ядра zram отсутствует или /dev/zram0 недоступен в текущем ядре ($(uname -r))."
        return 1
    fi

    log "Настройка нативного ZRAM Swap (/dev/zram0, ${zram_mb} MB, priority=100)..."
    mkdir -p /usr/local/bin /etc/systemd/system /etc/modules-load.d
    chmod 0755 /usr/local/bin /etc/systemd/system /etc/modules-load.d 2>/dev/null || true

    printf 'zram\n' > /etc/modules-load.d/zram.conf.tmp
    chmod 0644 /etc/modules-load.d/zram.conf.tmp
    mv -f /etc/modules-load.d/zram.conf.tmp /etc/modules-load.d/zram.conf

    cat << 'EOF_ZRAM_SH' > /usr/local/bin/zram-swap.sh.tmp
#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

ACTION="${1:-start}"
ZRAM_SIZE_MB="__ZRAM_SIZE_MB__"

if [ "$ACTION" = "stop" ]; then
    swapoff /dev/zram0 2>/dev/null || swapoff /zram0 2>/dev/null || true
    if [ -w /sys/block/zram0/reset ]; then
        echo 1 > /sys/block/zram0/reset 2>/dev/null || true
    fi
    exit 0
fi

modprobe zram num_devices=1 2>/dev/null || modprobe zram 2>/dev/null || true
if command -v udevadm >/dev/null 2>&1; then
    udevadm settle --timeout=5 2>/dev/null || true
fi
if [ ! -e /sys/block/zram0 ] && [ -r /sys/class/zram-control/hot_add ]; then
    cat /sys/class/zram-control/hot_add >/dev/null 2>&1 || true
    if command -v udevadm >/dev/null 2>&1; then
        udevadm settle --timeout=5 2>/dev/null || true
    fi
fi
[ -b /dev/zram0 ] || { echo "zram0 device unavailable" >&2; exit 1; }

swapoff /dev/zram0 2>/dev/null || swapoff /zram0 2>/dev/null || true
echo 1 > /sys/block/zram0/reset 2>/dev/null || true

if [ -r /sys/block/zram0/comp_algorithm ]; then
    avail_algos=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null || echo "")
    for algo in zstd lz4 lzo-rle lzo; do
        if printf '%s' "$avail_algos" | grep -qw "$algo"; then
            if echo "$algo" > /sys/block/zram0/comp_algorithm 2>/dev/null; then
                break
            fi
        fi
    done
fi

echo "${ZRAM_SIZE_MB}M" > /sys/block/zram0/disksize
mkswap /dev/zram0 >/dev/null
swapon -p 100 /dev/zram0
EOF_ZRAM_SH
    sed -i "s/__ZRAM_SIZE_MB__/${zram_mb}/" /usr/local/bin/zram-swap.sh.tmp
    chmod 0700 /usr/local/bin/zram-swap.sh.tmp
    mv -f /usr/local/bin/zram-swap.sh.tmp /usr/local/bin/zram-swap.sh

    cat << 'EOF_ZRAM_SVC' > /etc/systemd/system/zram-swap.service.tmp
[Unit]
Description=Native Kernel ZRAM Swap Device (/dev/zram0)
After=local-fs.target systemd-modules-load.service
Wants=systemd-modules-load.service
Before=x-ui.service nginx.service AdGuardHome.service myprivatecloud-core.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/zram-swap.sh start
ExecStop=/usr/local/bin/zram-swap.sh stop
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF_ZRAM_SVC
    chmod 0644 /etc/systemd/system/zram-swap.service.tmp
    mv -f /etc/systemd/system/zram-swap.service.tmp /etc/systemd/system/zram-swap.service

    systemctl daemon-reload
    if systemctl enable zram-swap.service >/dev/null 2>&1 && systemctl restart zram-swap.service >/dev/null 2>&1 && grep -qE '^(/dev/)?zram0\b' /proc/swaps 2>/dev/null; then
        sysctl -w vm.swappiness=100 >/dev/null 2>&1 || true
        sysctl -w vm.page-cluster=0 >/dev/null 2>&1 || true
        ok "Нативный ZRAM (/dev/zram0, ${zram_mb} MB) успешно активирован."
        return 0
    fi

    warn "Сбой запуска zram-swap.service; диагностика:"
    journalctl -u zram-swap.service --no-pager -n 15 >&2 2>/dev/null || true
    disable_managed_zram
    return 1
}

echo
echo -e "${WHITE}${BOLD}--- ПОДСИСТЕМА ПАМЯТИ (SWAP / ZRAM) ДО ОБНОВЛЕНИЯ ОС ---${NC}"
CUR_SWAP_SUM=$(get_active_swap_summary)
CUR_SWAP_MB=$(get_total_active_swap_mb)
MEM_CHOICE="0"
echo -e "  Обнаружено RAM: ${GREEN}${TOTAL_RAM_MB} MB${NC} | Активная подкачка: ${CYAN}${CUR_SWAP_SUM}${NC}"

if [ "$VIRT_TYPE" = "lxc" ] || [ "$VIRT_TYPE" = "openvz" ] || [ "$VIRT_TYPE" = "docker" ]; then
    warn "Обнаружена контейнеризация (${VIRT_TYPE}): управление swap/zram со стороны гостевой ОС обычно заблокировано хост-ядром. Этап пропущен."
    if [ "$TOTAL_RAM_MB" -lt 750 ] && [ "${CUR_SWAP_MB:-0}" -lt 256 ]; then
        warn "КРИТИЧНО (Micro-Profile ${TOTAL_RAM_MB} MB RAM): при ОЗУ <= 512 МБ в контейнере без swap от хоста полный стек (особенно AGH и сборка DKMS) не поместится в память."
    fi
elif [ "$TOTAL_RAM_MB" -lt 1400 ]; then
    if [ "$TOTAL_RAM_MB" -lt 750 ] && [ "${CUR_SWAP_MB:-0}" -lt 512 ]; then
        warn "Micro-Profile (${TOTAL_RAM_MB} MB RAM): подключение дискового /swapfile обязательно во избежание OOM при установке пакетов и работе стека."
    fi
    if has_active_disk_swap && [ "$CUR_SWAP_MB" -ge 900 ]; then
        echo -e "  0) ${GREEN}Сохранить текущую конфигурацию подкачки (${CUR_SWAP_MB} MB)${NC}"
        echo -e "  1) ${CYAN}Создать / пересоздать управляемый дисковый Swap (/swapfile)${NC}"
        echo -e "  2) ${YELLOW}Пропустить / не изменять${NC}"
        prompt_choice "Выберите режим подкачки (ОЗУ < 1.5 ГБ)" "0" MEM_CHOICE "0" "1" "2"
        if [ "$MEM_CHOICE" = "1" ]; then
            disable_managed_zram
            setup_disk_swapfile || true
        fi
    else
        echo -e "  1) ${GREEN}Подключить дисковый Swap (/swapfile)${NC} (Рекомендуется для ОЗУ < 1.5 ГБ — защита apt/DKMS от OOM)"
        echo -e "  2) ${CYAN}Пропустить${NC} создание Swap"
        prompt_choice "Выберите режим подкачки (ОЗУ < 1.5 ГБ)" "1" MEM_CHOICE "1" "2"
        if [ "$MEM_CHOICE" = "1" ]; then
            disable_managed_zram
            setup_disk_swapfile || true
        fi
    fi
else
    if has_active_zram; then
        echo -e "  0) ${GREEN}Сохранить текущий ZRAM без изменений (${CUR_SWAP_MB} MB)${NC}"
        echo -e "  1) ${CYAN}Перенастроить ZRAM (zstd, 50% RAM до 4096 MB)${NC}"
        echo -e "  2) ${YELLOW}Переключиться на дисковый Swap (/swapfile)${NC}"
        echo -e "  3) ${CYAN}Пропустить${NC}"
        prompt_choice "Выберите режим подкачки (ОЗУ >= 1.5 ГБ)" "0" MEM_CHOICE "0" "1" "2" "3"
        case "$MEM_CHOICE" in
            1)
                if setup_native_zram; then
                    disable_managed_swapfile
                else
                    if prompt_yes_no "Подключить вместо ZRAM дисковый Swap (/swapfile)?" "y"; then
                        disable_managed_swapfile
                        setup_disk_swapfile || true
                    fi
                fi
                ;;
            2)
                disable_managed_zram
                setup_disk_swapfile || true
                ;;
        esac
    else
        echo -e "  1) ${GREEN}Подключить ZRAM (сжатый swap в RAM, алгоритм zstd)${NC} (Рекомендуется для ОЗУ >= 1.5 ГБ)"
        echo -e "  2) ${CYAN}Подключить дисковый Swap (/swapfile)${NC}"
        echo -e "  3) ${YELLOW}Пропустить${NC}"
        prompt_choice "Выберите режим подкачки (ОЗУ >= 1.5 ГБ)" "1" MEM_CHOICE "1" "2" "3"
        case "$MEM_CHOICE" in
            1)
                if setup_native_zram; then
                    disable_managed_swapfile
                else
                    if prompt_yes_no "Подключить вместо ZRAM дисковый Swap (/swapfile)?" "y"; then
                        disable_managed_swapfile
                        setup_disk_swapfile || true
                    fi
                fi
                ;;
            2)
                disable_managed_zram
                setup_disk_swapfile || true
                ;;
        esac
    fi
fi

IS_COMBAT_HOST=0
if [ "$INSTALL_MODE" = "2" ] || [ -n "${EXISTING_DB_PATH:-}" ] || \
   [ -f /etc/amnezia/amneziawg/awg0.conf ] || [ -f /opt/AdGuardHome/AdGuardHome.yaml ] || \
   [ -f /etc/nginx/conf.d/01-main.conf ]; then
    IS_COMBAT_HOST=1
elif systemctl is-active --quiet x-ui 2>/dev/null || \
     systemctl is-active --quiet nginx 2>/dev/null || \
     systemctl is-active --quiet AdGuardHome 2>/dev/null || \
     systemctl is-active --quiet awg-quick@awg0 2>/dev/null; then
    IS_COMBAT_HOST=1
fi

echo
echo -e "${WHITE}${BOLD}--- ПРЕДВАРИТЕЛЬНОЕ ОБНОВЛЕНИЕ И УТИЛИТЫ СЕРВЕРА ---${NC}"
if [ "$IS_COMBAT_HOST" -eq 1 ]; then
    ok "Статус сервера: ${YELLOW}${BOLD}БОЕВОЙ СЕРВЕР${NC} (обнаружены активные компоненты/конфиги)."
    DEFAULT_PRE_UPD_MODE="2"
else
    ok "Статус сервера: ${GREEN}${BOLD}ГОЛЫЙ СЕРВЕР${NC} (чистое окружение)."
    DEFAULT_PRE_UPD_MODE="1"
fi

echo -e "  1) ${GREEN}Голый сервер (Full Upgrade)${NC} — apt full-upgrade + autoremove --purge + clean"
echo -e "  2) ${YELLOW}Боевой сервер (Safe Upgrade)${NC} — apt upgrade --with-new-pkgs + autoclean + dkms/systemd аудит"
echo -e "  3) ${CYAN}Пропустить${NC} обновление пакетов ОС на этом этапе"
prompt_choice "Выберите стратегию обновления сервера" "$DEFAULT_PRE_UPD_MODE" PRE_UPD_CHOICE "1" "2" "3"

if [ "$PRE_UPD_CHOICE" = "1" ] || [ "$PRE_UPD_CHOICE" = "2" ]; then
    if [ "$IS_COMBAT_HOST" -eq 1 ] && [ "$INSTALL_MODE" != "2" ]; then
        BAK_PATHS=()
        for bp in /etc/x-ui "${XUI_DB_DIR:-/etc/x-ui}" /etc/nginx /etc/letsencrypt /etc/ssl/acme /etc/amnezia/amneziawg /etc/myprivatecloud /etc/ufw/before.rules /etc/ufw/after.init /opt/AdGuardHome/AdGuardHome.yaml; do
            if [ -e "$bp" ] && ! in_array "$bp" "${BAK_PATHS[@]:-}"; then
                BAK_PATHS+=("$bp")
            fi
        done
        if [ -n "${EXISTING_DB_PATH:-}" ] && [ -f "$EXISTING_DB_PATH" ]; then
            _preupd_db_snap="${WORK_RUN_DIR}/xui_preupd_snap.db"
            rm -f "$_preupd_db_snap"
            if sqlite3 -cmd ".timeout 5000" "$EXISTING_DB_PATH" ".backup '${_preupd_db_snap}'" >/dev/null 2>&1; then
                chmod 0600 "$_preupd_db_snap" 2>/dev/null || true
                BAK_PATHS+=("$_preupd_db_snap")
            fi
        fi
        if [ "${#BAK_PATHS[@]}" -gt 0 ]; then
            PRE_BAK_TAR="/root/backup_before_preupdate_$(date +%F_%H%M%S).tar.gz"
            log "Создание страховочного архива перед обновлением боевого хоста ($PRE_BAK_TAR)..."
            _pt_rc=0
            tar -czf "${PRE_BAK_TAR}.tmp" -- "${BAK_PATHS[@]}" 2>/dev/null || _pt_rc=$?
            if [ "$_pt_rc" -le 1 ] && [ -s "${PRE_BAK_TAR}.tmp" ]; then
                chmod 0600 "${PRE_BAK_TAR}.tmp" 2>/dev/null || true
                mv -f "${PRE_BAK_TAR}.tmp" "$PRE_BAK_TAR"
            else
                rm -f "${PRE_BAK_TAR}.tmp" 2>/dev/null || true
                warn "Не удалось создать страховочный архив: $PRE_BAK_TAR"
            fi
            rm -f "${WORK_RUN_DIR}/xui_preupd_snap.db" 2>/dev/null || true
        fi
    fi

    for apt_f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$apt_f" ] || continue
        if grep -qiE 'launchpadcontent\.net/amnezia|launchpad\.net/amnezia|amnezia/ppa' "$apt_f" 2>/dev/null; then
            if [ ! -s /etc/apt/keyrings/amnezia.gpg ] || ! grep -q '/etc/apt/keyrings/amnezia.gpg' "$apt_f" 2>/dev/null; then
                rm -f "$apt_f" 2>/dev/null || true
            fi
        fi
    done

    wait_for_apt_lock
    dpkg --configure -a >/dev/null 2>&1 || true

    if [ "$PRE_UPD_CHOICE" = "1" ]; then
        log "Запуск оптимального обновления голого сервера (full-upgrade + autoremove --purge + clean)..."
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 update -q
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 full-upgrade -y -q \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold"
        wait_for_apt_lock
        apt-get -o DPkg::Lock::Timeout=120 autoremove --purge -y -q
        apt-get clean -q
        PRE_UPGRADE_DONE=1
        if [ -f /var/run/reboot-required ]; then
            warn "[!] Требуется reboot перед деплоем (при смене ABI ядра на Debian отказ от reboot заблокирует сборку AmneziaWG awg0)."
            if [ -f /var/run/reboot-required.pkgs ]; then
                cat /var/run/reboot-required.pkgs 2>/dev/null || true
            fi
            if prompt_yes_no "Перезагрузить сервер сейчас перед продолжением деплоя?" "y"; then
                if declare -F restore_resolv_backup >/dev/null 2>&1; then
                    restore_resolv_backup || true
                fi
                ok "Выполняется перезагрузка. После входа запустите ${SCRIPT_SELF_PATH} повторно."
                trap - ERR EXIT INT TERM
                exec 200>&- || true
                rm -rf "${WORK_DISK_TMP:-}" "${WORK_RUN_DIR:-}" 2>/dev/null || true
                rm -f "$LOCK_FILE" /tmp/resolv.conf.pre_geo_bak /tmp/resolv.conf.pre_geo_bak.symlink 2>/dev/null || true
                systemctl reboot
                exit 0
            fi
        else
            ok "[OK] Система актуальна, reboot не требуется."
        fi
    else
        log "Запуск безопасного обновления боевого сервера (upgrade --with-new-pkgs + autoclean)..."
        patch_amnezia_dkms_kernel_compat
        if dpkg -s amneziawg-dkms >/dev/null 2>&1 && dpkg -l amneziawg-dkms 2>/dev/null | grep -qE '^i[UHRF]|^r[cF]'; then
            dpkg --configure -a || true
        fi
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 update -q
        if dpkg -s amneziawg-dkms >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q "linux-headers-$(uname -r)" 2>/dev/null || true
            _hwe_img=$(dpkg-query -W -f='${Package} ${Status}\n' 'linux-image-generic-hwe-*' 2>/dev/null | awk '/install ok installed/{print $1}' | sort -Vr | head -n1 || true)
            if [ -n "$_hwe_img" ]; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q "${_hwe_img/linux-image-/linux-headers-}" 2>/dev/null || true
            fi
            if dpkg-query -W -f='${Status}' linux-image-generic 2>/dev/null | grep -q "install ok installed"; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-generic 2>/dev/null || true
            elif dpkg-query -W -f='${Status}' linux-image-cloud-amd64 2>/dev/null | grep -q "install ok installed" || [[ "$(uname -r)" == *"-cloud-amd64" ]]; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-cloud-amd64 2>/dev/null || true
            elif dpkg-query -W -f='${Status}' linux-image-cloud-arm64 2>/dev/null | grep -q "install ok installed" || [[ "$(uname -r)" == *"-cloud-arm64" ]]; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-cloud-arm64 2>/dev/null || true
            elif dpkg-query -W -f='${Status}' linux-image-amd64 2>/dev/null | grep -q "install ok installed"; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-amd64 2>/dev/null || true
            elif dpkg-query -W -f='${Status}' linux-image-arm64 2>/dev/null | grep -q "install ok installed"; then
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-arm64 2>/dev/null || true
            fi
        fi
        NGINX_WAS_HELD=0
        NGINX_TEMP_HELD=0
        if apt-mark showhold 2>/dev/null | grep -qx 'nginx'; then
            NGINX_WAS_HELD=1
        elif dpkg -s nginx >/dev/null 2>&1; then
            if apt-mark hold nginx >/dev/null 2>&1; then
                NGINX_TEMP_HELD=1
            fi
        fi
        if ! DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 upgrade --with-new-pkgs -y -q \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold"; then
            warn "Обновление завершилось с ошибкой (возможен DKMS postinst под новое ядро). Применение патча PR #265 и восстановление dpkg..."
            patch_amnezia_dkms_kernel_compat
            dpkg --configure -a || true
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -f -y -q \
                -o Dpkg::Options::="--force-confdef" \
                -o Dpkg::Options::="--force-confold" || die "Не удалось завершить безопасное обновление боевого сервера."
        fi
        if [ "${NGINX_TEMP_HELD:-0}" -eq 1 ]; then
            apt-mark unhold nginx >/dev/null 2>&1 || true
            NGINX_TEMP_HELD=0
        fi
        if [ "${NGINX_WAS_HELD:-0}" -eq 0 ] && dpkg -s nginx >/dev/null 2>&1; then
            NGINX_CAND=$(apt-cache policy nginx 2>/dev/null | awk '/Candidate:/{print $2; exit}' || echo "")
            NGINX_INST=$(apt-cache policy nginx 2>/dev/null | awk '/Installed:/{print $2; exit}' || echo "")
            if [ -n "$NGINX_CAND" ] && [ "$NGINX_CAND" != "(none)" ] && [ -n "$NGINX_INST" ] && [ "$NGINX_INST" != "(none)" ] && [ "$NGINX_CAND" != "$NGINX_INST" ]; then
                _ngx_ts=$(date +%F_%H%M%S)
                _ngx_bak_wrap=$(mktemp -d /root/nginx_pre_safeupd.XXXXXX)
                chmod 0700 "$_ngx_bak_wrap"
                cp -a /etc/nginx "${_ngx_bak_wrap}/nginx"
                log "Безопасное обновление Nginx (${NGINX_INST} -> ${NGINX_CAND}) с бэкапом в ${_ngx_bak_wrap}/nginx..."
                wait_for_apt_lock
                if DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y -q --only-upgrade \
                    -o Dpkg::Options::="--force-confdef" \
                    -o Dpkg::Options::="--force-confold" nginx; then
                    if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
                        if systemctl is-active --quiet nginx 2>/dev/null; then
                            _ngx_mpid=$(systemctl show nginx -p ExecMainPID --value 2>/dev/null || echo "0")
                            if [[ "$_ngx_mpid" =~ ^[0-9]+$ ]] && [ "$_ngx_mpid" -gt 1 ] && readlink "/proc/${_ngx_mpid}/exe" 2>/dev/null | grep -q ' (deleted)$'; then
                                log "Процесс Nginx (PID ${_ngx_mpid}) удерживает старый бинарник; выполняется systemctl restart nginx..."
                                systemctl restart nginx 2>/dev/null || true
                            else
                                systemctl reload nginx 2>/dev/null || true
                            fi
                        fi
                        rm -rf "$_ngx_bak_wrap"
                        ok "Nginx безопасно обновлён до ${NGINX_CAND} (nginx -t PASS)."
                    else
                        warn "КРИТИЧНО: nginx -t провалился после обновления до ${NGINX_CAND}! Выполняется откат /etc/nginx..."
                        mv -f /etc/nginx "/etc/nginx.failed_${_ngx_ts}" 2>/dev/null || true
                        cp -a "${_ngx_bak_wrap}/nginx" /etc/nginx
                        if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
                            if systemctl is-active --quiet nginx 2>/dev/null; then
                                systemctl reload nginx 2>/dev/null || true
                            fi
                            warn "Конфигурация /etc/nginx восстановлена (nginx -t PASS). Перезагрузка и дальнейший деплой остановлены."
                        fi
                        die "Откат Nginx выполнен после сбоя nginx -t на версии ${NGINX_CAND} (артефакты: ${_ngx_bak_wrap}/nginx, /etc/nginx.failed_${_ngx_ts})."
                    fi
                else
                    warn "Не удалось обновить пакет nginx (${NGINX_INST} -> ${NGINX_CAND}); проверяю целостность текущей конфигурации..."
                    if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
                        rm -rf "$_ngx_bak_wrap"
                    else
                        warn "Текущий /etc/nginx повреждён; бэкап сохранён в ${_ngx_bak_wrap}/nginx."
                    fi
                fi
            fi
        fi
        wait_for_apt_lock
        apt-get -o DPkg::Lock::Timeout=120 autoclean -y -q
        patch_amnezia_dkms_kernel_compat
        if dpkg -s amneziawg-dkms >/dev/null 2>&1 && dpkg -l amneziawg-dkms 2>/dev/null | grep -qE '^i[UHRF]|^r[cF]'; then
            dpkg --configure -a || true
        fi
        if command -v dkms >/dev/null 2>&1; then
            log "Статус модулей DKMS:"
            dkms status || true
        fi
        log "Проверка сбойных юнитов systemd:"
        systemctl --failed --no-pager || true
        PRE_UPGRADE_DONE=1
        if [ -f /var/run/reboot-required ]; then
            warn "[!] Требуется плановый reboot. Пакеты:"
            cat /var/run/reboot-required.pkgs 2>/dev/null || true
            if ! prompt_yes_no "Продолжить развёртывание/миграцию сейчас (плановый reboot выполнить в конце)?" "y"; then
                if [ -s /tmp/resolv.conf.pre_geo_bak ] || [ -s /tmp/resolv.conf.pre_geo_bak.symlink ]; then
                    restore_resolv_backup
                    ok "Исходный /etc/resolv.conf боевого сервера восстановлен."
                fi
                warn "Установка приостановлена для плановой перезагрузки. После reboot запустите ${SCRIPT_SELF_PATH} повторно."
                exit 0
            fi
        else
            ok "[OK] Обновление завершено, reboot не требуется."
        fi
    fi
fi

DEFAULT_PRE_UTILS="2"
if [ "$VIRT_TYPE" = "lxc" ] || [ "$VIRT_TYPE" = "openvz" ] || [ "$VIRT_TYPE" = "docker" ]; then
    DEFAULT_PRE_UTILS="1"
fi

echo
echo -e "${WHITE}${BOLD}--- НАБОР СИСТЕМНЫХ И ДИАГНОСТИЧЕСКИХ УТИЛИТ ---${NC}"
echo -e "  1) ${GREEN}Вариант 1 — Базовый набор${NC} (curl, jq, sqlite3, python3-bcrypt, openssl, gawk, shellcheck, mtr-tiny, tcpdump, iperf3, btop, iftop, tmux, ncdu, htop)"
echo -e "  2) ${GREEN}Вариант 2 — Базовый + сборка модулей ядра (amneziawg-dkms)${NC} (+ build-essential, git, dkms, wireguard-tools, libmnl-dev, make, gcc, pkgconf, linux-headers)"
echo -e "  3) ${CYAN}Пропустить${NC} установку дополнительных утилит"
prompt_choice "Выберите набор утилит для установки" "$DEFAULT_PRE_UTILS" PRE_UTILS_CHOICE "1" "2" "3"

if [ "$PRE_UTILS_CHOICE" = "1" ] || [ "$PRE_UTILS_CHOICE" = "2" ]; then
    wait_for_apt_lock
    dpkg --configure -a >/dev/null 2>&1 || true
    if [ "$PRE_UPGRADE_DONE" -eq 0 ]; then
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 update -q || true
    fi
    PRE_UTIL_BASE=(
        curl ca-certificates gnupg unzip psmisc jq sqlite3 python3
        python3-bcrypt openssl gawk bind9-dnsutils iproute2
        mtr-tiny tcpdump iperf3 iftop tmux ncdu
    )
    PRE_UTIL_OPT=(btop shellcheck htop)
    PRE_UTIL_FULL=("${PRE_UTIL_BASE[@]}" "${PRE_UTIL_OPT[@]}")
    if [ "$PRE_UTILS_CHOICE" = "2" ]; then
        PRE_UTIL_FULL+=(build-essential git dkms wireguard-tools libmnl-dev make gcc pkgconf)
    fi

    log "Установка выбранного набора утилит..."
    if ! DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "${PRE_UTIL_FULL[@]}"; then
        warn "Единый пакетный запрос не прошёл (возможна недоступность btop/shellcheck/htop/pkgconf в текущем репо). Выполняется резервная установка..."
        wait_for_apt_lock
        PRE_UTIL_FALLBACK=("${PRE_UTIL_BASE[@]}")
        if [ "$PRE_UTILS_CHOICE" = "2" ]; then
            PRE_UTIL_FALLBACK+=(build-essential git dkms wireguard-tools libmnl-dev make gcc)
        fi
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "${PRE_UTIL_FALLBACK[@]}" || warn "Часть базовых утилит не установлена."
        if [ "$PRE_UTILS_CHOICE" = "2" ]; then
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q pkgconf 2>/dev/null || \
                DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q pkg-config 2>/dev/null || true
        fi
        for opt_pkg in "${PRE_UTIL_OPT[@]}"; do
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "$opt_pkg" 2>/dev/null || true
        done
    fi
    if [ "$PRE_UTILS_CHOICE" = "2" ]; then
        if [ "$VIRT_TYPE" != "lxc" ] && [ "$VIRT_TYPE" != "openvz" ] && [ "$VIRT_TYPE" != "docker" ]; then
            _u_krel=$(uname -r)
            _u_khdr="linux-headers-amd64"
            if [ "$OS_ID" = "ubuntu" ]; then
                _u_khdr="linux-headers-generic"
            elif [ "$(uname -m)" = "aarch64" ] || [ "$(uname -m)" = "arm64" ]; then
                if [[ "$_u_krel" == *"-cloud-arm64" ]]; then
                    _u_khdr="linux-headers-cloud-arm64"
                else
                    _u_khdr="linux-headers-arm64"
                fi
            elif [[ "$_u_krel" == *"-cloud-amd64" ]]; then
                _u_khdr="linux-headers-cloud-amd64"
            fi
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "linux-headers-${_u_krel}" 2>/dev/null || true
            if [ "$OS_ID" = "ubuntu" ]; then
                _u_hwe_img=$(dpkg-query -W -f='${Package} ${Status}\n' 'linux-image-generic-hwe-*' 2>/dev/null | awk '/install ok installed/{print $1}' | sort -Vr | head -n1 || true)
                if [ -n "$_u_hwe_img" ]; then
                    DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "${_u_hwe_img/linux-image-/linux-headers-}" 2>/dev/null || true
                fi
            fi
            DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends -q "$_u_khdr" 2>/dev/null || true
        else
            warn "Контейнерная среда (${VIRT_TYPE}): установка linux-headers пропущена."
        fi
    fi
    PRE_UTILS_DONE=1
    ok "Набор системных утилит установлен."
fi

echo
echo -e "${WHITE}${BOLD}--- ШАГ 1: Конфигурация доменов и SSL ---${NC}"

DETECTED_MAIN_DOM="${PRIMARY_DOMAIN:-}"
if [ -z "$DETECTED_MAIN_DOM" ] && [ "$INSTALL_MODE" = "2" ] && [ -f /etc/nginx/conf.d/01-main.conf ]; then
    DETECTED_MAIN_DOM=$(grep -E 'server_name\s+[^;]+;' /etc/nginx/conf.d/01-main.conf 2>/dev/null | grep -v '_' | awk '{print $2}' | tr -d ';' | head -n1 || echo "")
fi
if [ -z "$DETECTED_MAIN_DOM" ] && [ -f /etc/myprivatecloud/config.json ]; then
    DETECTED_MAIN_DOM=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/config.json')).get('primary_domain') or '')" 2>/dev/null || echo "")
fi

MAIN_DOM_PROMPT="Введите ваш основной домен (FQDN для Nginx L7, панели и xHTTP)"
[ "$NET_TOPOLOGY" = "dual_iso" ] && MAIN_DOM_PROMPT="Введите домен УПРАВЛЕНИЯ (FQDN на IP1: ${ADMIN_PUBLIC_IP:-IP1} для панели 3X-UI и SSO)"
while true; do
    prompt_default "$MAIN_DOM_PROMPT" "${DETECTED_MAIN_DOM:-yourdomain.online}" PRIMARY_DOMAIN
    PRIMARY_DOMAIN=$(echo "$PRIMARY_DOMAIN" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    if [[ "$PRIMARY_DOMAIN" =~ ^(yourdomain\.online|example\.(com|org|net)|localhost\.localdomain)$ ]]; then
        warn "Укажите реальное доменное имя вместо шаблона '$PRIMARY_DOMAIN'."
        continue
    fi
    if [[ "$PRIMARY_DOMAIN" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
        if is_ddns_domain "$PRIMARY_DOMAIN"; then
            warn "Обнаружен публичный DDNS-домен '$PRIMARY_DOMAIN' (аудит R1-04 / DPI отдаёт приоритет собственным доменам 2+ уровня)."
            if ! prompt_yes_no "Всё равно использовать '$PRIMARY_DOMAIN'?" "n"; then
                continue
            fi
        fi
        break
    fi
    warn "Некорректный формат доменного имени."
done
ok "Домен управления / L7 (PRIMARY_DOMAIN): ${GREEN}${PRIMARY_DOMAIN}${NC}"
ALL_DOMAINS=("$PRIMARY_DOMAIN")
DOMAIN_EXPECTED_IP["$PRIMARY_DOMAIN"]="${ADMIN_PUBLIC_IP:-}"

if [ "$NET_TOPOLOGY" = "dual_iso" ]; then
    DETECTED_NODE_DOM="${NODE_DOMAIN:-}"
    [ "$DETECTED_NODE_DOM" = "$PRIMARY_DOMAIN" ] && DETECTED_NODE_DOM=""
    if [ -z "$DETECTED_NODE_DOM" ] && [ -f /etc/myprivatecloud/config.json ]; then
        DETECTED_NODE_DOM=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/config.json')).get('node_domain') or '')" 2>/dev/null || echo "")
        [ "$DETECTED_NODE_DOM" = "$PRIMARY_DOMAIN" ] && DETECTED_NODE_DOM=""
    fi
    _def_nd="${DETECTED_NODE_DOM:-edge.${PRIMARY_DOMAIN#www.}}"
    while true; do
        prompt_default "Введите домен VPN-НОД (FQDN на IP2: ${VPN_PUBLIC_IP:-IP2} для xHTTP/Hy2/AWG/подписок/DoH)" "$_def_nd" NODE_DOMAIN
        NODE_DOMAIN=$(echo "$NODE_DOMAIN" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
        if [[ "$NODE_DOMAIN" =~ ^(yourdomain\.online|example\.(com|org|net)|localhost\.localdomain)$ ]]; then
            warn "Укажите реальное доменное имя вместо шаблона '$NODE_DOMAIN'." && continue
        fi
        if [ "$NODE_DOMAIN" = "$PRIMARY_DOMAIN" ]; then
            warn "В режиме Dual-IP домен нод (IP2) должен отличаться от домена панели (${PRIMARY_DOMAIN}, IP1)." && continue
        fi
        if [[ "$NODE_DOMAIN" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
            if is_ddns_domain "$NODE_DOMAIN"; then
                warn "Обнаружен публичный DDNS-домен '$NODE_DOMAIN'."
                prompt_yes_no "Всё равно использовать '$NODE_DOMAIN'?" "n" || continue
            fi
            break
        fi
        warn "Некорректный формат домена нод: '$NODE_DOMAIN'."
    done
    ALL_DOMAINS+=("$NODE_DOMAIN")
    DOMAIN_EXPECTED_IP["$NODE_DOMAIN"]="${VPN_PUBLIC_IP:-}"
    ok "Домен VPN-нод IP2 (NODE_DOMAIN): ${GREEN}${NODE_DOMAIN}${NC}"
else
    NODE_DOMAIN="$PRIMARY_DOMAIN"
fi
export NODE_DOMAIN
declare -A DOMAIN_TO_PORT=()
declare -A EXT_SNI_TO_PORT=()
STEAL_PORTS_LIST=()
CLASSIC_PORTS_LIST=()
ALL_REALITY_PORTS=()
STEAL_DOMAINS=()
EXT_SNI_LIST=()

REALITY_FALLBACK_PORT="9443"

while true; do
    echo -en "Введите контактный Email (для Let's Encrypt SSL): "
    read -r LE_EMAIL
    LE_EMAIL=$(echo "$LE_EMAIL" | tr -d '[:space:]')
    if [[ -z "$LE_EMAIL" ]] || [[ "$LE_EMAIL" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
        break
    fi
    warn "Некорректный формат email."
done

echo
echo -e "${WHITE}${BOLD}--- ШАГ 2: Системные настройки и безопасность ОС ---${NC}"
if [ "${PRE_UPGRADE_DONE:-0}" -eq 1 ]; then
    ok "Обновление пакетов ОС уже выполнено на предварительном этапе."
else
    log "Обновление пакетов ОС пропущено согласно предварительному выбору."
fi

if [ "${PRE_UTILS_DONE:-0}" -eq 1 ]; then
    ok "Набор диагностических утилит уже установлен на предварительном этапе (Вариант ${PRE_UTILS_CHOICE})."
else
    log "Установка дополнительных утилит пропущена согласно предварительному выбору."
fi

if prompt_yes_no "Включить сетевой тюнинг ядра (TCP BBR, somaxconn, буферы, MTU probing)?" "y"; then
    ENABLE_BBR_TUNING=1
else
    ENABLE_BBR_TUNING=0
fi

DEF_DV6="n"
MSG_DV6="Отключить стек IPv6 в ядре и фаерволе?"
[ "$NET_TOPOLOGY" != "single" ] && DEF_DV6="y" && MSG_DV6="Отключить стек IPv6 в ядре и фаерволе (рекомендуется для Dual-IP от корреляции /64)?"
if prompt_yes_no "$MSG_DV6" "$DEF_DV6"; then DISABLE_IPV6=1; else DISABLE_IPV6=0; fi

if prompt_yes_no "Включить еженедельное автообновление ОС/ядра и пересборку AWG (Circuit Breaker)?" "y"; then
    ENABLE_AUTO_UPDATE=1
else
    ENABLE_AUTO_UPDATE=0
fi

if prompt_yes_no "Блокировать входящие ICMP (Ping) запросы в фаерволе?" "n"; then
    BLOCK_PING=1
else
    BLOCK_PING=0
fi

echo -e "Текущий активный порт SSH: ${GREEN}${SSH_ACTIVE_PORT}${NC}"
if prompt_yes_no "Сменить порт SSH на нестандартный?" "n"; then
    while true; do
        echo -en "Введите новый порт SSH (1024-65535) [${GREEN}20022${NC}]: "
        read -r input_ssh_p
        p_ssh=$(echo "${input_ssh_p:-20022}" | tr -d '[:space:]')
        if [[ "$p_ssh" =~ ^[0-9]+$ ]] && [ "$p_ssh" -ge 1024 ] && [ "$p_ssh" -le 65535 ] && is_tcp_port_free "$p_ssh" "strict"; then
            TARGET_SSH_PORT="$p_ssh"
            break
        fi
        warn "Недопустимый или зарезервированный порт SSH: '$p_ssh'. Выберите 1024-65535."
    done
else
    TARGET_SSH_PORT="$SSH_ACTIVE_PORT"
    case "$TARGET_SSH_PORT" in
        53|80|443|3000|8088|9443|11111|20443|62789)
            warn "Текущий активный порт SSH ($TARGET_SSH_PORT) конфликтует со служебными портами стека! Требуется выбрать другой порт."
            while true; do
                echo -en "Введите новый порт SSH (1024-65535) [${GREEN}20022${NC}]: "
                read -r input_ssh_p
                p_ssh=$(echo "${input_ssh_p:-20022}" | tr -d '[:space:]')
                if [[ "$p_ssh" =~ ^[0-9]+$ ]] && [ "$p_ssh" -ge 1024 ] && [ "$p_ssh" -le 65535 ] && is_tcp_port_free "$p_ssh" "strict"; then
                    TARGET_SSH_PORT="$p_ssh"
                    break
                fi
                warn "Недопустимый или зарезервированный порт SSH: '$p_ssh'. Выберите 1024-65535."
            done
            ;;
    esac
fi
USED_TCP_PORTS_REG+=("$TARGET_SSH_PORT")

if [ "$INSTALL_MODE" = "1" ]; then
    if prompt_yes_no "Сменить пароль root?" "n"; then
        CHANGE_ROOT_PASS=1
        while true; do
            read -rsp "Введите новый пароль root: " _p1; echo
            _p1="${_p1%$'\r'}"
            if [ -z "$_p1" ]; then
                warn "Пароль root не может быть пустым."
                unset _p1
                if ! prompt_yes_no "Повторить ввод пароля root?" "y"; then
                    CHANGE_ROOT_PASS=0
                    ROOT_PASSWORD=""
                    break
                fi
                continue
            fi
            read -rsp "Повторите новый пароль root: " _p2; echo
            _p2="${_p2%$'\r'}"
            if [ "$_p1" != "$_p2" ]; then
                warn "Пароли root не совпадают."
                unset _p1 _p2
                continue
            fi
            ROOT_PASSWORD="$_p1"
            unset _p1 _p2
            break
        done
    fi
    if prompt_yes_no "Создать непривилегированного пользователя с sudo?" "n"; then
        CREATE_USER=1
        while true; do
            read -rp "Имя пользователя (латиница, не root, Enter = отмена): " NEW_USERNAME
            NEW_USERNAME=$(echo "${NEW_USERNAME%$'\r'}" | tr -d '[:space:]')
            if [ -z "$NEW_USERNAME" ]; then
                CREATE_USER=0
                break
            fi
            if [[ ! "$NEW_USERNAME" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || [ "$NEW_USERNAME" = "root" ]; then
                warn "Некорректное имя '$NEW_USERNAME' (допустимы a-z, 0-9, _, -)."
                continue
            fi
            if id "$NEW_USERNAME" &>/dev/null; then
                warn "Пользователь '$NEW_USERNAME' уже существует — создание/смена пароля пропущены."
                if prompt_yes_no "Использовать '$NEW_USERNAME' только для привязки SSH-ключей?" "y"; then
                    CREATE_USER=0
                    NEW_USER_PASS=""
                    break
                fi
                NEW_USERNAME=""
                continue
            fi
            while true; do
                read -rsp "Введите пароль для $NEW_USERNAME: " _up1; echo
                _up1="${_up1%$'\r'}"
                if [ -z "$_up1" ]; then
                    warn "Пароль пользователя не может быть пустым."
                    unset _up1
                    continue
                fi
                read -rsp "Повторите пароль для $NEW_USERNAME: " _up2; echo
                _up2="${_up2%$'\r'}"
                if [ "$_up1" != "$_up2" ]; then
                    warn "Пароли не совпадают."
                    unset _up1 _up2
                    continue
                fi
                NEW_USER_PASS="$_up1"
                unset _up1 _up2
                break
            done
            break
        done
    fi
fi

if [ "$INSTALL_MODE" = "2" ]; then
    DEFAULT_SSH_KEY="n"
else
    DEFAULT_SSH_KEY="y"
fi
if prompt_yes_no "Настроить SSH ключи Ed25519?" "$DEFAULT_SSH_KEY"; then
    SETUP_KEYS=1
else
    SETUP_KEYS=0
fi

echo
echo -e "${WHITE}${BOLD}--- ШАГ 3: Настройка панели 3X-UI и секретных путей ---${NC}"

DETECTED_PANEL_PATH="my-3x-panel"
DETECTED_SUB_PATH="my-post-key"
DETECTED_PANEL_PORT="10443"
DETECTED_SUB_PORT="55443"
DETECTED_XHTTP_PATH="Stream-One-Path"
DETECTED_XHTTP_PORT="50443"
DB_XHTTP_HAS_TRAILING_SLASH=1

if [ -n "$EXISTING_DB_PATH" ]; then
    DETECTED_PANEL_PATH=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT value FROM settings WHERE key='webBasePath';")
    DETECTED_PANEL_PATH="${DETECTED_PANEL_PATH#/}"
    DETECTED_PANEL_PATH="${DETECTED_PANEL_PATH%/}"
    DETECTED_PANEL_PATH="${DETECTED_PANEL_PATH:-my-3x-panel}"
    DETECTED_SUB_PATH=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT value FROM settings WHERE key='subPath';")
    DETECTED_SUB_PATH="${DETECTED_SUB_PATH#/}"
    DETECTED_SUB_PATH="${DETECTED_SUB_PATH%/}"
    DETECTED_SUB_PATH="${DETECTED_SUB_PATH:-my-post-key}"
    DETECTED_PANEL_PORT=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT value FROM settings WHERE key='webPort';")
    DETECTED_PANEL_PORT="${DETECTED_PANEL_PORT:-10443}"
    DETECTED_SUB_PORT=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT value FROM settings WHERE key='subPort';")
    DETECTED_SUB_PORT="${DETECTED_SUB_PORT:-55443}"

    LOCAL_IB_COND=$(get_local_ib_cond "$EXISTING_DB_PATH")
    DB_XHTTP_PATH=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT json_extract(stream_settings, '$.xhttpSettings.path') FROM inbounds WHERE protocol='vless' AND stream_settings LIKE '%xhttp%' ${LOCAL_IB_COND} ORDER BY enable DESC, id ASC LIMIT 1;")
    if [ -n "$DB_XHTTP_PATH" ]; then
        if [[ "$DB_XHTTP_PATH" != */ ]]; then
            DB_XHTTP_HAS_TRAILING_SLASH=0
        fi
        DETECTED_XHTTP_PATH="${DB_XHTTP_PATH#/}"
        DETECTED_XHTTP_PATH="${DETECTED_XHTTP_PATH%/}"
    fi
    DB_XHTTP_PORT=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT port FROM inbounds WHERE protocol='vless' AND stream_settings LIKE '%xhttp%' ${LOCAL_IB_COND} ORDER BY enable DESC, id ASC LIMIT 1;")
    if [ -n "$DB_XHTTP_PORT" ] && validate_port "$DB_XHTTP_PORT"; then
        DETECTED_XHTTP_PORT="$DB_XHTTP_PORT"
    fi
fi

prompt_tcp_port "Внутренний локальный порт панели 3X-UI" "${DETECTED_PANEL_PORT:-10443}" PANEL_PORT "xui_panel"
prompt_path "Секретный URI-путь к веб-панели (например: my-3x-panel)" "${DETECTED_PANEL_PATH:-my-3x-panel}" RAW_PATH
PANEL_PATH="/${RAW_PATH#/}"
PANEL_PATH="${PANEL_PATH%/}/"

prompt_tcp_port "Внутренний порт сервера подписок 3X-UI" "${DETECTED_SUB_PORT:-55443}" SUB_PORT "xui_panel"
while true; do
    prompt_path "Секретный URI-путь подписок (например: my-post-key)" "${DETECTED_SUB_PATH:-my-post-key}" RAW_SUB_PATH
    SUB_PATH="/${RAW_SUB_PATH#/}"
    SUB_PATH="${SUB_PATH%/}/"
    if [ "$SUB_PATH" != "$PANEL_PATH" ] && [[ "$SUB_PATH" != "$PANEL_PATH"* ]] && [[ "$PANEL_PATH" != "$SUB_PATH"* ]]; then
        break
    fi
    warn "URI-путь подписок ($SUB_PATH) не должен совпадать или пересекаться с путём панели ($PANEL_PATH)."
done

SUB_JSON_PATH="${SUB_PATH}sub-json/"
SUB_CLASH_PATH="${SUB_PATH}sub-clash/"

ADMIN_USER="admin"
ADMIN_PASS=""
if [ "$INSTALL_MODE" = "1" ]; then
    while true; do
        prompt_default "Логин администратора панели 3X-UI" "admin" ADMIN_USER
        ADMIN_USER=$(echo "$ADMIN_USER" | tr -d '[:space:]')
        if [[ "$ADMIN_USER" =~ ^[a-zA-Z0-9._-]+$ ]]; then
            break
        fi
        warn "Некорректный логин '$ADMIN_USER'. Допустимы латиница, цифры, '.', '_' и '-'."
    done
    DEFAULT_XP="3X_$(openssl rand -hex 4)"
    prompt_default "Пароль администратора панели 3X-UI" "$DEFAULT_XP" ADMIN_PASS
else
    ok "В режиме Safe Migration учетные данные администратора панели сохраняются из базы."
fi

echo
echo -e "${WHITE}${BOLD}--- ШАГ 4: Настройка протоколов маскировки REALITY и xHTTP ---${NC}"
DETECTED_STEAL_PORT="45443"
DETECTED_STEAL_DOM=""
if [ -n "${EXISTING_DB_PATH:-}" ] && [ -f "$EXISTING_DB_PATH" ]; then
    DB_STEAL_INFO=$(EXISTING_DB_PATH="$EXISTING_DB_PATH" PRIMARY_DOMAIN="$PRIMARY_DOMAIN" AGH_DOMAIN="${AGH_DOMAIN:-}" python3 - << 'EOF_DET_STEAL'
import json, os, sqlite3
db_p = os.environ.get("EXISTING_DB_PATH", "")
p_dom = os.environ.get("PRIMARY_DOMAIN", "").strip().lower()
a_dom = os.environ.get("AGH_DOMAIN", "").strip().lower()
if not a_dom and os.path.exists("/etc/myprivatecloud/config.json"):
    try:
        a_dom = str(json.load(open("/etc/myprivatecloud/config.json", "r", encoding="utf-8")).get("agh_domain") or "").strip().lower()
    except Exception:
        pass
port_out, dom_out = "", ""
if db_p and os.path.exists(db_p):
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
        cur = conn.cursor()
        cur.execute("PRAGMA table_info(inbounds)")
        _cols_det = {r[1] for r in cur.fetchall()}
        _nc_det_parts = []
        _nc_det_params = []
        if "node_id" in _cols_det:
            _nc_det_parts.append("(node_id IS NULL OR node_id = 0)")
        if "origin_node_guid" in _cols_det:
            cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1")
            _pg_det = cur.fetchone()
            _pg_val = str(_pg_det[0]).strip() if _pg_det and _pg_det[0] else ""
            if _pg_val:
                _nc_det_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                _nc_det_params.append(_pg_val)
            else:
                _nc_det_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
        _nc_det = (" AND " + " AND ".join(_nc_det_parts)) if _nc_det_parts else ""
        cur.execute(f"SELECT port, tag, stream_settings FROM inbounds WHERE protocol='vless' AND stream_settings LIKE '%reality%'{_nc_det} ORDER BY enable DESC, id ASC", _nc_det_params)
        for p, tag, st_raw in cur.fetchall():
            st = json.loads(st_raw) if st_raw else {}
            rs = st.get("realitySettings", {})
            dest = str(rs.get("dest", rs.get("target", ""))).strip()
            if "in-steal" in str(tag or "").lower() or dest == "127.0.0.1:9443":
                if not port_out and str(p).isdigit():
                    port_out = str(p)
                for s in rs.get("serverNames", []):
                    s_clean = str(s).strip().lower()
                    if s_clean and s_clean not in (p_dom, a_dom) and not dom_out:
                        dom_out = s_clean
        conn.close()
    except Exception:
        pass
print(f"{port_out}|{dom_out}")
EOF_DET_STEAL
    )
    DB_S_PORT="${DB_STEAL_INFO%%|*}"
    DB_S_DOM="${DB_STEAL_INFO#*|}"
    if validate_port "$DB_S_PORT"; then DETECTED_STEAL_PORT="$DB_S_PORT"; fi
    if [ -n "$DB_S_DOM" ]; then DETECTED_STEAL_DOM="$DB_S_DOM"; fi
fi

if prompt_yes_no "Включить Steal-Oneself REALITY (Кража у своего поддомена с Anti-Loop Fallback 9443)?" "y"; then
    ENABLE_STEAL=1
else
    ENABLE_STEAL=0
fi

declare -A STEAL_PORT_DOMAINS=()
if [ "$ENABLE_STEAL" -eq 1 ]; then
    while true; do
        prompt_tcp_port "  Локальный порт Xray для Steal-Oneself" "$DETECTED_STEAL_PORT" PORT_VAL "xray"

        if ! in_array "$PORT_VAL" "${STEAL_PORTS_LIST[@]:-}"; then
            STEAL_PORTS_LIST+=("$PORT_VAL")
            ALL_REALITY_PORTS+=("$PORT_VAL")
        fi

        echo -e "${CYAN}  Введите домены для порта $PORT_VAL (для завершения - пусто и Enter):${NC}"
        added_count_for_port=0
        port_doms_str=""
        while true; do
            _def_steal_base="${PRIMARY_DOMAIN#www.}"
            [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && _def_steal_base="${NODE_DOMAIN#www.}"
            if [ "${#STEAL_PORTS_LIST[@]}" -le 1 ] && [ -n "${DETECTED_STEAL_DOM:-}" ]; then
                local_def="$DETECTED_STEAL_DOM"
            else
                local_def="cdn.${_def_steal_base}"
                if in_array "$local_def" "${ALL_DOMAINS[@]:-}"; then
                    local_def=""
                fi
            fi
            if [ "$added_count_for_port" -gt 0 ]; then
                local_def=""
            fi
            if [ -n "$local_def" ]; then
                prompt_default "    Собственный поддомен для порта $PORT_VAL" "$local_def" S_DOM
            else
                echo -en "    Собственный поддомен для порта $PORT_VAL (Enter для завершения): "
                read -r S_DOM
            fi
            S_DOM=$(echo "$S_DOM" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')

            if [ -z "$S_DOM" ]; then
                if [ "$added_count_for_port" -eq 0 ]; then
                    warn "    Необходимо указать как минимум один домен!"
                    continue
                fi
                break
            fi

            if [ "$S_DOM" = "$PRIMARY_DOMAIN" ] || [ "$S_DOM" = "$NODE_DOMAIN" ]; then
                warn "    ОШИБКА КОЛЛИЗИИ: '$S_DOM' совпадает с основным доменом L7! Укажите отдельный поддомен (например, cdn.${NODE_DOMAIN:-$PRIMARY_DOMAIN})."
                continue
            fi
            if [[ ! "$S_DOM" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
                warn "    Некорректный синтаксис домена: '$S_DOM'."
                continue
            fi
            if in_array "$S_DOM" "${ALL_DOMAINS[@]:-}"; then
                warn "    Домен '$S_DOM' уже используется или добавлен в список."
                continue
            fi
            ALL_DOMAINS+=("$S_DOM")
            [ "$NET_TOPOLOGY" = "dual_iso" ] && DOMAIN_EXPECTED_IP["$S_DOM"]="${VPN_PUBLIC_IP:-}" || DOMAIN_EXPECTED_IP["$S_DOM"]="${ADMIN_PUBLIC_IP:-}"

            STEAL_DOMAINS+=("$S_DOM")
            DOMAIN_TO_PORT["$S_DOM"]="$PORT_VAL"
            port_doms_str="${port_doms_str} ${S_DOM}"
            added_count_for_port=$((added_count_for_port + 1))
            ok "    Домен $S_DOM привязан к инбаунд-порту $PORT_VAL (Anti-Loop Fallback 9443)"
        done
        STEAL_PORT_DOMAINS["$PORT_VAL"]="$(echo "$port_doms_str" | xargs)"

        if ! prompt_yes_no "  Сконфигурировать еще один порт Steal-Oneself?" "n"; then
            break
        fi
    done
fi

if prompt_yes_no "Включить VLESS xHTTP (Native H2 Stream-One + Post-Quantum ML-KEM-768)?" "y"; then
    ENABLE_XHTTP=1
    prompt_tcp_port "  Внутренний порт инбаунда VLESS xHTTP (Native H2 Stream-One)" "${DETECTED_XHTTP_PORT:-50443}" XHTTP_STREAM_PORT "xray"
    while true; do
        prompt_path "  Секретный URI-путь для xHTTP (например: Stream-One-Path)" "${DETECTED_XHTTP_PATH:-Stream-One-Path}" RAW_XHTTP_STREAM_PATH
        _XHTTP_CLEAN="${RAW_XHTTP_STREAM_PATH#/}"
        _XHTTP_CLEAN="${_XHTTP_CLEAN%/}"
        if [ "$INSTALL_MODE" = "2" ] && [ "${DB_XHTTP_HAS_TRAILING_SLASH:-1}" -eq 0 ] && [ "$_XHTTP_CLEAN" = "${DETECTED_XHTTP_PATH:-}" ]; then
            XHTTP_STREAM_PATH="/${_XHTTP_CLEAN}"
        else
            XHTTP_STREAM_PATH="/${_XHTTP_CLEAN}/"
        fi
        _XHTTP_NORM="/${_XHTTP_CLEAN}/"
        if [ "$_XHTTP_NORM" != "$PANEL_PATH" ] && [ "$_XHTTP_NORM" != "$SUB_PATH" ] && \
           [[ "$_XHTTP_NORM" != "$PANEL_PATH"* ]] && [[ "$PANEL_PATH" != "$_XHTTP_NORM"* ]] && \
           [[ "$_XHTTP_NORM" != "$SUB_PATH"* ]] && [[ "$SUB_PATH" != "$_XHTTP_NORM"* ]] && \
           [[ "$_XHTTP_NORM" != "/api/v1/myprivatecloud/"* ]]; then
            break
        fi
        warn "URI-путь xHTTP конфликтует или пересекается с путём панели, подписок или системного API."
    done
    BASE_XHTTP_PATH="${XHTTP_STREAM_PATH%/}"
else
    ENABLE_XHTTP=0
    XHTTP_STREAM_PORT=""
    XHTTP_STREAM_PATH=""
    BASE_XHTTP_PATH=""
fi

DETECTED_CLASSIC_PORT="46443"
DETECTED_CLASSIC_SNI=""
DB_C_SNI=""
if [ -n "${EXISTING_DB_PATH:-}" ] && [ -f "$EXISTING_DB_PATH" ]; then
    DB_CLASSIC_INFO=$(EXISTING_DB_PATH="$EXISTING_DB_PATH" python3 - << 'EOF_DET_CLASSIC'
import json, os, sqlite3
db_p = os.environ.get("EXISTING_DB_PATH", "")
port_out, sni_out = "", ""
if db_p and os.path.exists(db_p):
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
        cur = conn.cursor()
        cur.execute("PRAGMA table_info(inbounds)")
        _cols_cls = {r[1] for r in cur.fetchall()}
        _cls_parts = []
        _cls_params = []
        if "node_id" in _cols_cls:
            _cls_parts.append("(node_id IS NULL OR node_id = 0)")
        if "origin_node_guid" in _cols_cls:
            cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1")
            _pg_cls = cur.fetchone()
            _pg_cv = str(_pg_cls[0]).strip() if _pg_cls and _pg_cls[0] else ""
            if _pg_cv:
                _cls_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                _cls_params.append(_pg_cv)
            else:
                _cls_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
        _nc_cls = (" AND " + " AND ".join(_cls_parts)) if _cls_parts else ""
        cur.execute(f"SELECT port, tag, stream_settings FROM inbounds WHERE protocol='vless' AND stream_settings LIKE '%reality%'{_nc_cls} ORDER BY enable DESC, id ASC", _cls_params)
        for p, tag, st_raw in cur.fetchall():
            st = json.loads(st_raw) if st_raw else {}
            rs = st.get("realitySettings", {})
            dest = str(rs.get("dest", rs.get("target", ""))).strip()
            if "in-classic" in str(tag or "").lower() or (dest and dest != "127.0.0.1:9443"):
                if not port_out and str(p).isdigit():
                    port_out = str(p)
                for s in rs.get("serverNames", []):
                    sc = str(s).strip().lower()
                    if sc and not sni_out:
                        sni_out = sc
        conn.close()
    except Exception:
        pass
print(f"{port_out}|{sni_out}")
EOF_DET_CLASSIC
    )
    DB_C_PORT="${DB_CLASSIC_INFO%%|*}"
    DB_C_SNI="${DB_CLASSIC_INFO#*|}"
    if validate_port "$DB_C_PORT"; then DETECTED_CLASSIC_PORT="$DB_C_PORT"; fi
    if [ -n "$DB_C_SNI" ]; then DETECTED_CLASSIC_SNI="$DB_C_SNI"; fi
fi

DEF_CLASSIC_YN="n"
if [ "$INSTALL_MODE" = "2" ] && [ -n "$DB_C_SNI" ]; then DEF_CLASSIC_YN="y"; fi
if prompt_yes_no "Включить Classic External REALITY (Сторонний доверенный глобальный SNI)?" "$DEF_CLASSIC_YN"; then
    ENABLE_CLASSIC=1
else
    ENABLE_CLASSIC=0
fi

declare -A CLASSIC_PORT_SNIS=()
if [ "$ENABLE_CLASSIC" -eq 1 ]; then
    if [ "${REALITY_SCAN_DONE:-0}" -eq 0 ]; then
        if prompt_yes_no "  Просканировать подсеть /24 вашего VPS утилитой RealiTLScanner v0.2.3 (16 потоков, 25с) для подбора соседних SNI?" "n"; then
            scan_subnet_reality_sni || true
        fi
        REALITY_SCAN_DONE=1
    fi

    while true; do
        prompt_tcp_port "  Локальный порт Xray для Classic REALITY" "$DETECTED_CLASSIC_PORT" PORT_VAL "xray"

        if ! in_array "$PORT_VAL" "${CLASSIC_PORTS_LIST[@]:-}"; then
            CLASSIC_PORTS_LIST+=("$PORT_VAL")
            ALL_REALITY_PORTS+=("$PORT_VAL")
        fi

        if [ "${#REALITY_SCAN_SNIS[@]}" -gt 0 ]; then
            AUTO_BENCH_SNI="${DETECTED_CLASSIC_SNI:-${REALITY_SCAN_SNIS[0]}}"
        else
            AUTO_BENCH_SNI="${DETECTED_CLASSIC_SNI:-$(benchmark_sni)}"
        fi
        if [ "${#REALITY_SCAN_SNIS[@]}" -gt 0 ]; then
            echo -e "${CYAN}  Введите номер (1-${#REALITY_SCAN_SNIS[@]}) или внешний SNI для порта $PORT_VAL (для завершения - пусто и Enter):${NC}"
        else
            echo -e "${CYAN}  Введите внешние SNI для порта $PORT_VAL (для завершения - пусто и Enter):${NC}"
        fi
        added_sni_count=0
        port_snis_str=""
        while true; do
            local_def="$AUTO_BENCH_SNI"
            if [ "$added_sni_count" -gt 0 ]; then
                local_def=""
            fi
            if [ -n "$local_def" ]; then
                prompt_default "    Внешний SNI маскировки" "$local_def" C_SNI
            else
                echo -en "    Внешний SNI маскировки (Enter для завершения): "
                read -r C_SNI
            fi
            C_SNI=$(echo "$C_SNI" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')

            if [ -z "$C_SNI" ]; then
                if [ "$added_sni_count" -eq 0 ]; then
                    warn "    Необходимо указать как минимум один SNI!"
                    continue
                fi
                break
            fi

            if [[ "$C_SNI" =~ ^[0-9]+$ ]] && [ "${#REALITY_SCAN_SNIS[@]}" -gt 0 ]; then
                if [ "$C_SNI" -ge 1 ] && [ "$C_SNI" -le "${#REALITY_SCAN_SNIS[@]}" ]; then
                    C_SNI="${REALITY_SCAN_SNIS[$((C_SNI - 1))]}"
                else
                    warn "    Некорректный номер кандидата: '$C_SNI'. Допустимы 1-${#REALITY_SCAN_SNIS[@]} или домен."
                    continue
                fi
            fi

            if [[ ! "$C_SNI" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
                warn "    Некорректный формат SNI: '$C_SNI'."
                continue
            fi
            if [ "$C_SNI" = "$PRIMARY_DOMAIN" ] || [ "$C_SNI" = "$NODE_DOMAIN" ] || in_array "$C_SNI" "${STEAL_DOMAINS[@]:-}"; then
                warn "    ОШИБКА КОЛЛИЗИИ: '$C_SNI' является вашим локальным доменом (Nginx/Steal). Укажите сторонний глобальный SNI!"
                continue
            fi
            if in_array "$C_SNI" "${EXT_SNI_LIST[@]:-}"; then
                warn "    ОШИБКА КОЛЛИЗИИ: '$C_SNI' уже привязан к Classic REALITY!"
                continue
            fi

            EXT_SNI_TO_PORT["$C_SNI"]="$PORT_VAL"
            EXT_SNI_LIST+=("$C_SNI")
            port_snis_str="${port_snis_str} ${C_SNI}"
            added_sni_count=$((added_sni_count + 1))
            ok "    SNI $C_SNI привязан к порту $PORT_VAL"
        done
        CLASSIC_PORT_SNIS["$PORT_VAL"]="$(echo "$port_snis_str" | xargs)"

        if ! prompt_yes_no "  Сконфигурировать еще один порт Classic REALITY?" "n"; then
            break
        fi
    done
fi

echo
echo -e "${WHITE}${BOLD}--- ШАГ 5: Дополнительные SSL-домены ---${NC}"
while true; do
    echo -en "Добавить собственный домен для выпуска SSL-сертификата? (Enter для завершения): "
    read -r EXTRA_DOM
    EXTRA_DOM=$(echo "$EXTRA_DOM" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    if [ -z "$EXTRA_DOM" ]; then
        break
    fi
    if [[ "$EXTRA_DOM" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
        if in_array "$EXTRA_DOM" "${ALL_DOMAINS[@]:-}"; then
            warn "Домен '$EXTRA_DOM' уже добавлен в очередь сертификации."
        elif in_array "$EXTRA_DOM" "${EXT_SNI_LIST[@]:-}"; then
            warn "ОШИБКА КОЛЛИЗИИ: '$EXTRA_DOM' используется как внешний SNI Classic REALITY."
        else
            ALL_DOMAINS+=("$EXTRA_DOM")
            ok "Добавлен в очередь SSL: $EXTRA_DOM"
        fi
    else
        warn "Некорректный формат домена: '$EXTRA_DOM'."
    fi
done

echo
echo -e "${WHITE}${BOLD}--- ШАГ 6: Выделенные порты UDP VPN туннелей ---${NC}"
DETECTED_HY2_PORT="40443"
DETECTED_AWG_V3_PORT="42443"
DETECTED_NATIVE_AWG_PORT="41443"
if [ -n "${EXISTING_DB_PATH:-}" ] && [ -f "$EXISTING_DB_PATH" ]; then
    LOCAL_IB_COND=$(get_local_ib_cond "$EXISTING_DB_PATH")
    DB_HY2_P=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT port FROM inbounds WHERE protocol='hysteria' ${LOCAL_IB_COND} ORDER BY enable DESC, id ASC LIMIT 1;")
    if validate_port "$DB_HY2_P"; then DETECTED_HY2_PORT="$DB_HY2_P"; fi
    DB_AWG3_P=$(sqlite_ro "$EXISTING_DB_PATH" "SELECT port FROM inbounds WHERE protocol='amneziawg' ${LOCAL_IB_COND} ORDER BY enable DESC, id ASC LIMIT 1;")
    if validate_port "$DB_AWG3_P"; then DETECTED_AWG_V3_PORT="$DB_AWG3_P"; fi
fi
if [ -f /etc/amnezia/amneziawg/awg0.conf ]; then
    CONF_AWG_P=$(grep -E '^\s*ListenPort\s*=' /etc/amnezia/amneziawg/awg0.conf 2>/dev/null | head -n1 | sed 's/#.*//' | awk -F= '{print $2}' | tr -d '[:space:]' || echo "")
    if validate_port "$CONF_AWG_P"; then DETECTED_NATIVE_AWG_PORT="$CONF_AWG_P"; fi
fi

if prompt_yes_no "Установить Hysteria 2 (UDP)?" "y"; then
    ENABLE_HY2=1
    prompt_udp_port "  Внешний UDP-порт для Hysteria 2" "$DETECTED_HY2_PORT" HY2_PORT "xray"
else
    ENABLE_HY2=0
fi

if [ "$VIRT_TYPE" = "lxc" ] || [ "$VIRT_TYPE" = "openvz" ] || [ "$VIRT_TYPE" = "docker" ]; then
    warn "Обнаружена среда контейнеризации ($VIRT_TYPE). Нативный DKMS AmneziaWG отключён (требуется KVM/Bare-Metal)."
    ENABLE_NATIVE_AWG=0
else
    if prompt_yes_no "Установить НА ТЕХНОЛОГИЯХ ЯДРА нативный сервер AmneziaWG (Bare-Metal awg0)?" "y"; then
        ENABLE_NATIVE_AWG=1
        prompt_udp_port "  Выделенный UDP-порт для нативного сервера AmneziaWG awg0" "$DETECTED_NATIVE_AWG_PORT" NATIVE_AWG_PORT "awg0"
    else
        ENABLE_NATIVE_AWG=0
    fi
fi
if prompt_yes_no "Установить AmneziaWG v3.2 в 3X-UI (UDP)?" "y"; then
    ENABLE_AWG_V3=1
    prompt_udp_port "  Выделенный UDP-порт для AmneziaWG v3.2 (3X-UI)" "$DETECTED_AWG_V3_PORT" AWG_V3_PORT "xray"
else
    ENABLE_AWG_V3=0
fi
echo

DETECTED_AGH_DOM=""
if [ -f /etc/nginx/conf.d/03-adguard.conf ]; then
    DETECTED_AGH_DOM=$(grep -E 'server_name\s+[^;]+;' /etc/nginx/conf.d/03-adguard.conf 2>/dev/null | awk '{print $2}' | tr -d ';' | head -n1 || echo "")
fi
if [ -z "$DETECTED_AGH_DOM" ] && [ -f /etc/myprivatecloud/config.json ]; then
    DETECTED_AGH_DOM=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/config.json')).get('agh_domain') or '')" 2>/dev/null || echo "")
fi
if [ -z "$DETECTED_AGH_DOM" ] && [ -f /etc/myprivatecloud/sso_agh.json ]; then
    DETECTED_AGH_DOM=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/sso_agh.json')).get('domain') or '')" 2>/dev/null || echo "")
fi
DETECTED_AGH_USER="${AGH_USER:-admin}"
DETECTED_AGH_PASS=""
if [ -f /etc/myprivatecloud/sso_agh.json ]; then
    DETECTED_AGH_PASS=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/sso_agh.json')).get('pass') or '')" 2>/dev/null || echo "")
    DETECTED_AGH_USER=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/sso_agh.json')).get('user') or 'admin')" 2>/dev/null || echo "admin")
fi
if [ -z "$DETECTED_AGH_PASS" ] && [ -f /etc/myprivatecloud/config.json ]; then
    DETECTED_AGH_PASS=$(python3 -c "import json; print(json.load(open('/etc/myprivatecloud/config.json')).get('agh_pass') or '')" 2>/dev/null || echo "")
fi
if [ -z "$DETECTED_AGH_PASS" ] && [ -f /root/vpn_credentials.txt ]; then
    DETECTED_AGH_PASS=$(awk '/\[ ПРИВАТНЫЙ ADGUARD HOME DOH \]/{f=1} f&&/Пароль администратора:/{if($3 !~ /^\[СКРЫТО/) print $3; exit}' /root/vpn_credentials.txt 2>/dev/null || echo "")
fi
if [ -z "$DETECTED_AGH_PASS" ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
    DETECTED_AGH_USER=$(awk '/^users:/{u=1;next} /^[^[:space:]]/{u=0} u && /name:/{sub(/^.*name:[[:space:]]*/, ""); gsub(/["'\''[:space:]]/, ""); print; exit}' /opt/AdGuardHome/AdGuardHome.yaml 2>/dev/null || echo "admin")
    DETECTED_AGH_USER="${DETECTED_AGH_USER:-admin}"
fi
if [ -z "${AGH_CLIENT_ID:-}" ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
    DETECTED_AGH_CID=$(python3 -c "import re; txt=open('/opt/AdGuardHome/AdGuardHome.yaml','r',encoding='utf-8',errors='ignore').read(); m=re.search(r'persistent:\s*\n\s*-\s*name:[^\n]*\n\s*ids:\s*\n\s*-\s*([^\s\n]+)', txt); print(m.group(1) if m else '')" 2>/dev/null || echo "")
    if [ -n "$DETECTED_AGH_CID" ]; then
        AGH_CLIENT_ID="$DETECTED_AGH_CID"
    fi
fi

AGH_INSTALLED=0
if [ -f /opt/AdGuardHome/AdGuardHome.yaml ] || [ -x /opt/AdGuardHome/AdGuardHome ]; then
    AGH_INSTALLED=1
fi

echo -e "${WHITE}${BOLD}--- ШАГ 7: Приватный DNS AdGuard Home (DoH) ---${NC}"
DEFAULT_AGH_CHOICE="y"
if [ "$TOTAL_RAM_MB" -lt 750 ] && [ "$AGH_INSTALLED" -eq 0 ]; then
    DEFAULT_AGH_CHOICE="n"
    warn "Micro-Profile (${TOTAL_RAM_MB} MB RAM): установка AdGuard Home при ОЗУ <= 512 МБ не рекомендуется (риск swap-thrashing)."
elif [ "$INSTALL_MODE" = "2" ] && [ "$AGH_INSTALLED" -eq 0 ] && [ -z "$DETECTED_AGH_DOM" ]; then
    DEFAULT_AGH_CHOICE="n"
fi

if [ "$AGH_INSTALLED" -eq 1 ]; then
    AGH_PROMPT_MSG="Сохранить/обновить интеграцию AdGuard Home DoH со Split-DNS (предыдущие настройки AGH сохраняются)?"
else
    AGH_PROMPT_MSG="Установить приватный AdGuard Home DoH со Split-DNS?"
fi

if prompt_yes_no "$AGH_PROMPT_MSG" "$DEFAULT_AGH_CHOICE"; then
    ENABLE_AGH=1
else
    ENABLE_AGH=0
    AGH_DOMAIN=""
    AGH_PASS=""
    AGH_CLIENT_ID=""
    AGH_RAM_TELEMETRY=0
fi
if [ "$ENABLE_AGH" -eq 1 ]; then
    CLEAN_BASE_DOM=$(echo "${PRIMARY_DOMAIN}" | sed -E "s/^www\.//")
    DEF_AGH_DOM="${AGH_DOMAIN:-${DETECTED_AGH_DOM:-dns.$CLEAN_BASE_DOM}}"
    if [ "$DEF_AGH_DOM" = "$PRIMARY_DOMAIN" ] || [ "$DEF_AGH_DOM" = "$NODE_DOMAIN" ] || in_array "$DEF_AGH_DOM" "${STEAL_DOMAINS[@]:-}"; then
        DEF_AGH_DOM="dns.$CLEAN_BASE_DOM"
    fi
    while true; do
        prompt_default "  Поддомен для AdGuard Home (веб-админка)" "$DEF_AGH_DOM" AGH_DOMAIN
        AGH_DOMAIN=$(echo "$AGH_DOMAIN" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
        if [[ ! "$AGH_DOMAIN" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]; then
            warn "  Некорректный формат домена: '$AGH_DOMAIN'."
            continue
        fi
        if [ "$AGH_DOMAIN" = "$PRIMARY_DOMAIN" ] || [ "$AGH_DOMAIN" = "$NODE_DOMAIN" ]; then
            warn "  ОШИБКА КОЛЛИЗИИ: '$AGH_DOMAIN' совпадает с доменом панели или нод."
            continue
        fi
        if in_array "$AGH_DOMAIN" "${STEAL_DOMAINS[@]:-}"; then
            warn "  ОШИБКА КОЛЛИЗИИ: '$AGH_DOMAIN' уже используется для Steal-REALITY."
            continue
        fi
        if in_array "$AGH_DOMAIN" "${EXT_SNI_LIST[@]:-}"; then
            warn "  ОШИБКА КОЛЛИЗИИ: '$AGH_DOMAIN' уже используется как внешний SNI Classic REALITY."
            continue
        fi
        break
    done
    if ! in_array "$AGH_DOMAIN" "${ALL_DOMAINS[@]:-}"; then
        ALL_DOMAINS+=("$AGH_DOMAIN")
    fi
    DOMAIN_EXPECTED_IP["$AGH_DOMAIN"]="${ADMIN_PUBLIC_IP:-}"
    while true; do
        prompt_default "  Логин администратора AdGuard Home" "${DETECTED_AGH_USER:-admin}" AGH_USER
        AGH_USER=$(echo "$AGH_USER" | tr -d '[:space:]')
        if [[ "$AGH_USER" =~ ^[a-zA-Z0-9._-]+$ ]]; then
            break
        fi
        warn "  Некорректный логин '$AGH_USER'. Допустимы латиница, цифры, '.', '_' и '-'."
    done
    if [ "$INSTALL_MODE" = "2" ] && [ "$AGH_INSTALLED" -eq 1 ] && [ -z "$DETECTED_AGH_PASS" ]; then
        warn "  Действующий пароль AdGuard Home не найден в локальных кешах; при нажатии Enter будет задан новый случайный пароль."
    fi
    DEFAULT_AG_PASS="${DETECTED_AGH_PASS:-AgHome_$(openssl rand -hex 4)}"
    prompt_default "  Пароль администратора AdGuard Home" "$DEFAULT_AG_PASS" AGH_PASS
    _def_cid=$(echo "${AGH_CLIENT_ID:-home-router}" | tr '[:upper:]' '[:lower:]' | tr '._' '-')
    while true; do
        prompt_default "  Секретный ClientID токен для роутера (строго [a-z0-9-])" "${_def_cid:-home-router}" AGH_CLIENT_ID
        AGH_CLIENT_ID=$(echo "$AGH_CLIENT_ID" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
        if [[ "$AGH_CLIENT_ID" =~ ^[a-z0-9-]+$ ]] && [ "${#AGH_CLIENT_ID}" -ge 3 ]; then
            break
        fi
        warn "  Некорректный ClientID '$AGH_CLIENT_ID'. Допустимы строчные латинские буквы, цифры и '-' (от 3 символов)."
    done
    DEF_AGH_RAM_LOG="n"
    if [ "${AGH_RAM_TELEMETRY:-0}" = "1" ]; then
        DEF_AGH_RAM_LOG="y"
    elif [ "$INSTALL_MODE" = "2" ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
        if python3 -c "import re; t=open('/opt/AdGuardHome/AdGuardHome.yaml','r',encoding='utf-8',errors='ignore').read(); m=re.search(r'^querylog:\n([\s\S]*?)(?=^\S|\Z)',t,re.M); raise SystemExit(0 if (m and re.search(r'^  enabled:\s*true\b',m.group(1),re.M)) else 1)" 2>/dev/null; then
            DEF_AGH_RAM_LOG="y"
        fi
    fi
    if prompt_yes_no "  Включить журнал запросов и статистику AGH в RAM (tmpfs /run/adguardhome, ротация 24ч, квота ${AGH_TMPFS_SIZE})?" "$DEF_AGH_RAM_LOG"; then
        AGH_RAM_TELEMETRY=1
    else
        AGH_RAM_TELEMETRY=0
    fi
fi

mkdir -p /etc/myprivatecloud
chmod 0700 /etc/myprivatecloud
(
    umask 077
    cat << EOF_CFG_ENV > /etc/myprivatecloud/config.env.tmp
PRIMARY_DOMAIN="${PRIMARY_DOMAIN}"
NODE_DOMAIN="${NODE_DOMAIN}"
NET_TOPOLOGY="${NET_TOPOLOGY}"
ADMIN_IF="${ADMIN_IF}"
ADMIN_LOCAL_IP="${ADMIN_LOCAL_IP}"
ADMIN_PUBLIC_IP="${ADMIN_PUBLIC_IP}"
VPN_IF="${VPN_IF}"
VPN_LOCAL_IP="${VPN_LOCAL_IP}"
VPN_PUBLIC_IP="${VPN_PUBLIC_IP}"
USE_PBR_DUAL="${USE_PBR_DUAL}"
AGH_DOMAIN="${AGH_DOMAIN}"
ENABLE_AGH="${ENABLE_AGH}"
PANEL_PORT="${PANEL_PORT}"
PANEL_PATH="${PANEL_PATH}"
SUB_PORT="${SUB_PORT}"
SUB_PATH="${SUB_PATH}"
AGH_USER="${AGH_USER}"
AGH_CLIENT_ID="${AGH_CLIENT_ID}"
AGH_RAM_TELEMETRY="${AGH_RAM_TELEMETRY}"
GEO_PROFILE="${GEO_PROFILE}"
NATIVE_AWG_PORT="${NATIVE_AWG_PORT}"
EOF_CFG_ENV
)
chmod 0600 /etc/myprivatecloud/config.env.tmp
mv -f /etc/myprivatecloud/config.env.tmp /etc/myprivatecloud/config.env

AGH_PASS_ENV="$AGH_PASS" PRIMARY_DOMAIN_ENV="$PRIMARY_DOMAIN" NODE_DOMAIN_ENV="$NODE_DOMAIN" AGH_DOMAIN_ENV="$AGH_DOMAIN" \
NET_TOPOLOGY_ENV="$NET_TOPOLOGY" ADMIN_LOCAL_IP_ENV="$ADMIN_LOCAL_IP" ADMIN_PUBLIC_IP_ENV="$ADMIN_PUBLIC_IP" \
VPN_LOCAL_IP_ENV="$VPN_LOCAL_IP" VPN_PUBLIC_IP_ENV="$VPN_PUBLIC_IP" ADMIN_IF_ENV="$ADMIN_IF" VPN_IF_ENV="$VPN_IF" \
PANEL_PORT_ENV="$PANEL_PORT" PANEL_PATH_ENV="$PANEL_PATH" SUB_PORT_ENV="$SUB_PORT" \
SUB_PATH_ENV="$SUB_PATH" ENABLE_AGH_ENV="$ENABLE_AGH" AGH_USER_ENV="$AGH_USER" \
AGH_CLIENT_ID_ENV="${AGH_CLIENT_ID:-}" AGH_RAM_TELEMETRY_ENV="${AGH_RAM_TELEMETRY:-0}" \
python3 - << 'EOF_CANON_JSON'
import json, os
cfg = {
    "net_topology": os.environ.get("NET_TOPOLOGY_ENV", "single"),
    "primary_domain": os.environ.get("PRIMARY_DOMAIN_ENV", ""),
    "node_domain": os.environ.get("NODE_DOMAIN_ENV", ""),
    "admin_if": os.environ.get("ADMIN_IF_ENV", ""),
    "admin_local_ip": os.environ.get("ADMIN_LOCAL_IP_ENV", ""),
    "admin_public_ip": os.environ.get("ADMIN_PUBLIC_IP_ENV", ""),
    "vpn_if": os.environ.get("VPN_IF_ENV", ""),
    "vpn_local_ip": os.environ.get("VPN_LOCAL_IP_ENV", ""),
    "vpn_public_ip": os.environ.get("VPN_PUBLIC_IP_ENV", ""),
    "agh_domain": os.environ.get("AGH_DOMAIN_ENV", ""),
    "enable_agh": os.environ.get("ENABLE_AGH_ENV", "0") == "1",
    "panel_port": os.environ.get("PANEL_PORT_ENV", "10443"),
    "panel_path": os.environ.get("PANEL_PATH_ENV", "/my-3x-panel/"),
    "sub_port": os.environ.get("SUB_PORT_ENV", "55443"),
    "sub_path": os.environ.get("SUB_PATH_ENV", "/my-post-key/"),
    "agh_user": os.environ.get("AGH_USER_ENV", "admin"),
    "agh_client_id": os.environ.get("AGH_CLIENT_ID_ENV", ""),
    "agh_ram_telemetry": os.environ.get("AGH_RAM_TELEMETRY_ENV", "0") == "1"
}
if cfg["enable_agh"] and os.environ.get("AGH_PASS_ENV"):
    cfg["agh_pass"] = os.environ.get("AGH_PASS_ENV", "")
tmp_p = "/etc/myprivatecloud/config.json.tmp"
with os.fdopen(os.open(tmp_p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
os.replace(tmp_p, "/etc/myprivatecloud/config.json")
EOF_CANON_JSON

echo
echo -e "Метод выпуска SSL-сертификатов:"
echo -e "  1) ${GREEN}Нативный Certbot HTTP-01 (Рекомендуется)${NC}"
echo -e "  2) ${GREEN}acme.sh + Cloudflare DNS-01${NC} (Каталог: /etc/ssl/acme/)"
prompt_choice "Ваш выбор" "1" SSL_ENGINE_CHOICE "1" "2"

if [ "$SSL_ENGINE_CHOICE" = "2" ]; then
    prompt_choice "Вариант аутентификации Cloudflare (1-Token, 2-Global Key)" "1" CF_AUTH_METHOD "1" "2"
    if [ "$CF_AUTH_METHOD" = "1" ]; then
        read -rsp "Cloudflare API Token: " CF_Token; echo
        export CF_Token
    else
        read -rp "Cloudflare Email: " CF_Email
        read -rsp "Cloudflare Global Key: " CF_Key; echo
        export CF_Email CF_Key
    fi
fi

if [ "$SSL_ENGINE_CHOICE" = "1" ]; then
    SSL_BASE_DIR="/etc/letsencrypt/live"
else
    SSL_BASE_DIR="/etc/ssl/acme"
fi

# =============================================================
#  ФАЗА 1: СИСТЕМНЫЙ ХАРДЕНИНГ (ОС, BBR, NO IPV6, SOMAXCONN)
# =============================================================
echo
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  ФАЗА 1: Hardening ОС, TCP BBR, somaxconn и Zero-Log Storage        ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

log "Обновление пакетных репозиториев..."
wait_for_apt_lock
if ! apt-get -o DPkg::Lock::Timeout=120 update -q; then
    warn "Сбой apt-get update (возможен неподписанный сторонний PPA). Изоляция списков Amnezia PPA..."
    for apt_f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$apt_f" ] || continue
        if grep -qiE 'launchpadcontent\.net/amnezia|launchpad\.net/amnezia|amnezia/ppa' "$apt_f" 2>/dev/null; then
            rm -f "$apt_f" 2>/dev/null || true
        fi
    done
    rm -f /etc/apt/keyrings/amnezia.gpg 2>/dev/null || true
    wait_for_apt_lock
    apt-get -o DPkg::Lock::Timeout=120 update -q || die "Не удалось обновить пакетные репозитории APT."
fi

log "Установка системного набора утилит..."
wait_for_apt_lock
CORE_PKGS=(
    curl iproute2 bind9-dnsutils ca-certificates ufw iptables systemd
    sudo bash psmisc openssl gnupg sqlite3 jq unzip gawk tar
    python3 python3-bcrypt python3-systemd qrencode fail2ban openssh-client
)
if ! apt-get -o DPkg::Lock::Timeout=120 install -y "${CORE_PKGS[@]}" -q >/dev/null 2>&1; then
    warn "Повторная установка системных пакетов с выводом диагностики..."
    wait_for_apt_lock
    apt-get -o DPkg::Lock::Timeout=120 update -q || true
    apt-get -o DPkg::Lock::Timeout=120 install -y "${CORE_PKGS[@]}" -q || die "Сбой установки критических системных пакетов."
fi
for req_bin in ufw iptables qrencode fail2ban-client; do
    if ! command -v "$req_bin" >/dev/null 2>&1; then
        die "Критическая утилита '$req_bin' не найдена после установки пакетов."
    fi
done
ok "Системные утилиты установлены."

mkdir -p /etc/systemd/journald.conf.d/
cat << EOF > /etc/systemd/journald.conf.d/00-volatile.conf.tmp
[Journal]
Storage=volatile
RuntimeMaxUse=${JOURNALD_RUNTIME_MAX:-16M}
RuntimeMaxFileSize=4M
MaxRetentionSec=1day
EOF
mv -f /etc/systemd/journald.conf.d/00-volatile.conf.tmp /etc/systemd/journald.conf.d/00-volatile.conf
chmod 0644 /etc/systemd/journald.conf.d/00-volatile.conf 2>/dev/null || true
rm -rf /var/log/journal 2>/dev/null || true
systemctl restart systemd-journald 2>/dev/null || true
if systemctl list-unit-files rsyslog.service >/dev/null 2>&1; then
    systemctl stop rsyslog.service 2>/dev/null || true
    systemctl disable rsyslog.service 2>/dev/null || true
    systemctl mask rsyslog.service 2>/dev/null || true
fi
rm -f /var/log/auth.log* /var/log/syslog* /var/log/kern.log* /var/log/daemon.log* 2>/dev/null || true
ok "Политика Zero-Log активирована в RAM (journald=volatile, rsyslog отключён/замаскирован)."

SYSCTL_IF="${DEFAULT_IF//./\/}"
mkdir -p /etc/modules-load.d
cat << 'EOF_NET_MODS' > /etc/modules-load.d/99-hardened-net.conf.tmp
nf_conntrack
tcp_bbr
EOF_NET_MODS
mv -f /etc/modules-load.d/99-hardened-net.conf.tmp /etc/modules-load.d/99-hardened-net.conf
chmod 0644 /etc/modules-load.d/99-hardened-net.conf 2>/dev/null || true
modprobe nf_conntrack 2>/dev/null || true
cat << 'EOF_SCTP_BL' > /etc/modprobe.d/99-disable-sctp.conf.tmp
install sctp /bin/false
blacklist sctp
EOF_SCTP_BL
mv -f /etc/modprobe.d/99-disable-sctp.conf.tmp /etc/modprobe.d/99-disable-sctp.conf
chmod 0644 /etc/modprobe.d/99-disable-sctp.conf 2>/dev/null || true
modprobe -r sctp 2>/dev/null || true

mkdir -p /etc/sysctl.d/
cat << EOF > /etc/sysctl.d/99-hardened-network.conf.tmp
net.ipv4.ip_forward = 1
net.ipv4.ip_nonlocal_bind = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.${SYSCTL_IF}.rp_filter = 2
EOF
if [ -n "${VPN_IF:-}" ] && [ "${VPN_IF}" != "${DEFAULT_IF}" ]; then
    VPN_SYSCTL_IF="${VPN_IF//./\/}"
    printf 'net.ipv4.conf.%s.rp_filter = 2\n' "$VPN_SYSCTL_IF" >> /etc/sysctl.d/99-hardened-network.conf.tmp
fi

if [ "${ENABLE_BBR_TUNING:-0}" -eq 1 ]; then
    log "Настройка TCP BBR, fq, somaxconn, Path MTU probing и loose rp_filter..."
    modprobe tcp_bbr 2>/dev/null || true
    {
        cat << 'EOF_BBR_SYSCTL'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_syncookies = 1
net.ipv4.ip_local_port_range = 1024 65535
net.core.netdev_max_backlog = 100000
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.udp_rmem_min = 65536
net.ipv4.udp_wmem_min = 65536
fs.file-max = 524288
net.ipv4.tcp_fastopen = 3
net.netfilter.nf_conntrack_udp_timeout = 60
net.netfilter.nf_conntrack_udp_timeout_stream = 120
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_mtu_probe_floor = 1024
net.ipv4.tcp_orphan_retries = 2
fs.inotify.max_user_watches = 131072
fs.inotify.max_user_instances = 2048
vm.dirty_ratio = 20
vm.dirty_background_ratio = 10
vm.vfs_cache_pressure = 100
EOF_BBR_SYSCTL
        printf 'net.core.somaxconn = %s\n' "${SYSCTL_SOMAXCONN:-65535}"
        printf 'net.ipv4.tcp_max_syn_backlog = %s\n' "${SYSCTL_SOMAXCONN:-65535}"
        printf 'net.ipv4.tcp_max_tw_buckets = %s\n' "${SYSCTL_TW_BUCKETS:-524288}"
        _def_sock_buf=2097152
        if [ "${TOTAL_RAM_MB:-1024}" -lt 750 ]; then _def_sock_buf=524288; fi
        printf 'net.core.rmem_max = %s\n' "${SYSCTL_RMEM_MAX:-67108864}"
        printf 'net.core.wmem_max = %s\n' "${SYSCTL_WMEM_MAX:-67108864}"
        printf 'net.core.rmem_default = %s\n' "$_def_sock_buf"
        printf 'net.core.wmem_default = %s\n' "$_def_sock_buf"
        printf 'net.ipv4.tcp_rmem = %s\n' "${SYSCTL_TCP_RMEM:-4096 87380 67108864}"
        printf 'net.ipv4.tcp_wmem = %s\n' "${SYSCTL_TCP_WMEM:-4096 65536 67108864}"
        printf 'net.core.rps_sock_flow_entries = %s\n' "${SYSCTL_RPS_ENTRIES:-32768}"
        printf 'net.ipv4.udp_mem = %s\n' "${SYSCTL_UDP_MEM:-65536 131072 262144}"
        printf 'net.netfilter.nf_conntrack_max = %s\n' "${NF_CONNTRACK_MAX:-262144}"
    } >> /etc/sysctl.d/99-hardened-network.conf.tmp
fi

if has_active_zram && ! has_active_disk_swap; then
    cat << 'EOF_VM_ZRAM' >> /etc/sysctl.d/99-hardened-network.conf.tmp
vm.swappiness = 100
vm.page-cluster = 0
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
EOF_VM_ZRAM
elif [ "${ENABLE_BBR_TUNING:-0}" -eq 1 ] || has_active_disk_swap; then
    printf 'vm.swappiness = 10\n' >> /etc/sysctl.d/99-hardened-network.conf.tmp
fi

if [ "${DISABLE_IPV6:-0}" -eq 1 ]; then
    log "Отключение стека IPv6 в sysctl (/etc/sysctl.d/99-hardened-network.conf)..."
    cat << 'EOF_IPV6' >> /etc/sysctl.d/99-hardened-network.conf.tmp
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF_IPV6
else
    cat << 'EOF_IPV6' >> /etc/sysctl.d/99-hardened-network.conf.tmp
net.ipv6.conf.all.disable_ipv6 = 0
net.ipv6.conf.default.disable_ipv6 = 0
net.ipv6.conf.lo.disable_ipv6 = 0
EOF_IPV6
fi

if [ -e /proc/sys/net/mptcp/enabled ]; then
    printf 'net.mptcp.enabled = 0\n' >> /etc/sysctl.d/99-hardened-network.conf.tmp
fi

mv -f /etc/sysctl.d/99-hardened-network.conf.tmp /etc/sysctl.d/99-hardened-network.conf
chmod 0644 /etc/sysctl.d/99-hardened-network.conf 2>/dev/null || true
sysctl --system >/dev/null 2>&1 || true

if [ "${ENABLE_BBR_TUNING:-0}" -eq 1 ] && [ "${CPU_CORES:-1}" -le 1 ]; then
    systemctl disable --now network-rps.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/network-rps.service 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
fi
if [ "${ENABLE_BBR_TUNING:-0}" -eq 1 ] && [ "${CPU_CORES:-1}" -gt 1 ]; then
    if [ "$VIRT_TYPE" = "lxc" ] || [ "$VIRT_TYPE" = "openvz" ] || [ "$VIRT_TYPE" = "docker" ] || [ ! -w "/sys/class/net/${DEFAULT_IF}/queues/rx-0/rps_cpus" ]; then
        warn "Балансировка RPS/RFS/XPS пропущена (среда '$VIRT_TYPE' или sysfs очередей недоступен для записи)."
        systemctl disable --now network-rps.service >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/network-rps.service 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
    else
        _rps_devs=("$DEFAULT_IF")
        if [ -n "${VPN_IF:-}" ] && [ "${VPN_IF}" != "${DEFAULT_IF}" ] && [ -w "/sys/class/net/${VPN_IF}/queues/rx-0/rps_cpus" ]; then
            _rps_devs+=("$VPN_IF")
        fi
        log "Настройка сквозной балансировки прерываний сетевых карт (${_rps_devs[*]}, маска: 0x$CPU_MASK)..."
        for _rd in "${_rps_devs[@]}"; do
            q_cnt=$({ find /sys/class/net/"$_rd"/queues -maxdepth 1 -type d -name "rx-*" 2>/dev/null || true; } | wc -l)
            [ "${q_cnt:-1}" -lt 1 ] && q_cnt=1
            rfs_flow_val=$(( ${SYSCTL_RPS_ENTRIES:-32768} / q_cnt ))
            for f in /sys/class/net/"$_rd"/queues/rx-*/rps_cpus /sys/class/net/"$_rd"/queues/tx-*/xps_cpus; do
                if [ -e "$f" ]; then echo "$CPU_MASK" > "$f" 2>/dev/null || true; fi
            done
            for f in /sys/class/net/"$_rd"/queues/rx-*/rps_flow_cnt; do
                if [ -e "$f" ]; then echo "$rfs_flow_val" > "$f" 2>/dev/null || true; fi
            done
        done

        _rps_devs_str="${_rps_devs[*]}"
        cat << EOF > /etc/systemd/system/network-rps.service.tmp
[Unit]
Description=Network RPS/RFS/XPS Multi-Core Scaling on ${_rps_devs_str}
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash -c 'for dev in ${_rps_devs_str}; do q_cnt=\$({ find /sys/class/net/\$dev/queues -maxdepth 1 -type d -name "rx-*" 2>/dev/null || true; } | wc -l); [ "\$q_cnt" -lt 1 ] && q_cnt=1; flow_val=\$((${SYSCTL_RPS_ENTRIES:-32768} / q_cnt)); for f in /sys/class/net/\$dev/queues/rx-*/rps_cpus /sys/class/net/\$dev/queues/tx-*/xps_cpus; do [ -e "\$f" ] && echo "$CPU_MASK" > "\$f" || true; done; for f in /sys/class/net/\$dev/queues/rx-*/rps_flow_cnt; do [ -e "\$f" ] && echo "\$flow_val" > "\$f" || true; done; done'

[Install]
WantedBy=multi-user.target
EOF
        mv -f /etc/systemd/system/network-rps.service.tmp /etc/systemd/system/network-rps.service
        chmod 0644 /etc/systemd/system/network-rps.service 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
        systemctl enable --now network-rps.service >/dev/null 2>&1 || true
    fi
fi

cat << 'EOF' > /etc/security/limits.d/99-proxy-limits.conf.tmp
* soft nofile 1048576
* hard nofile 1048576
root soft nofile 1048576
root hard nofile 1048576
www-data soft nofile 1048576
www-data hard nofile 1048576
nginx soft nofile 1048576
nginx hard nofile 1048576
EOF
mv -f /etc/security/limits.d/99-proxy-limits.conf.tmp /etc/security/limits.d/99-proxy-limits.conf
chmod 0644 /etc/security/limits.d/99-proxy-limits.conf 2>/dev/null || true
if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ "${USE_PBR_DUAL:-0}" -eq 1 ] && [ -n "${VPN_LOCAL_IP:-}" ] && [ -n "${VPN_IF:-}" ]; then
    log "Настройка Policy-Based Routing (таблица 200) для IP2 (${VPN_LOCAL_IP} через ${VPN_IF})..."
    mkdir -p /usr/local/bin /etc/systemd/system
    cat << EOF_PBR_SH > /usr/local/bin/apply-dual-pbr.sh.tmp
#!/usr/bin/env bash
set -Eeuo pipefail
for _pbr_src in "${VPN_LOCAL_IP}/32" "10.9.0.0/24" "10.8.1.0/24"; do
    while ip rule del from "\$_pbr_src" lookup 200 2>/dev/null; do :; done
    while ip rule del from "\$_pbr_src" lookup main suppress_prefixlength 0 2>/dev/null; do :; done
done
ip route flush table 200 2>/dev/null || true
if [ -n "${VPN_SUBNET:-}" ] && [ "${VPN_SUBNET}" != "${VPN_LOCAL_IP}/32" ]; then
    ip route replace "${VPN_SUBNET}" dev "${VPN_IF}" src "${VPN_LOCAL_IP}" table 200
fi
if [ -n "${VPN_GW:-}" ]; then
    ip route replace "${VPN_GW}/32" dev "${VPN_IF}" src "${VPN_LOCAL_IP}" scope link table 200 2>/dev/null || true
    ip route replace default via "${VPN_GW}" dev "${VPN_IF}" src "${VPN_LOCAL_IP}" onlink table 200 2>/dev/null || \
    ip route replace default via "${VPN_GW}" dev "${VPN_IF}" src "${VPN_LOCAL_IP}" table 200
else
    ip route replace default dev "${VPN_IF}" src "${VPN_LOCAL_IP}" table 200
fi
ip rule add from "${VPN_LOCAL_IP}/32" lookup main suppress_prefixlength 0 priority 950 2>/dev/null || true
ip rule add from "10.9.0.0/24" lookup main suppress_prefixlength 0 priority 950 2>/dev/null || true
ip rule add from "10.8.1.0/24" lookup main suppress_prefixlength 0 priority 950 2>/dev/null || true
ip rule add from "${VPN_LOCAL_IP}/32" lookup 200 priority 1000
ip rule add from "10.9.0.0/24" lookup 200 priority 1000
ip rule add from "10.8.1.0/24" lookup 200 priority 1000
EOF_PBR_SH
    chmod 0700 /usr/local/bin/apply-dual-pbr.sh.tmp && mv -f /usr/local/bin/apply-dual-pbr.sh.tmp /usr/local/bin/apply-dual-pbr.sh
    cat << 'EOF_PBR_SVC' > /etc/systemd/system/network-pbr-dual.service.tmp
[Unit]
Description=Dual-IP Policy-Based Routing (Table 200)
After=network-online.target
Wants=network-online.target
Before=nginx.service x-ui.service awg-quick@awg0.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/apply-dual-pbr.sh

[Install]
WantedBy=multi-user.target
EOF_PBR_SVC
    chmod 0644 /etc/systemd/system/network-pbr-dual.service.tmp && mv -f /etc/systemd/system/network-pbr-dual.service.tmp /etc/systemd/system/network-pbr-dual.service
    systemctl daemon-reload && systemctl enable network-pbr-dual.service >/dev/null 2>&1 || true
    /usr/local/bin/apply-dual-pbr.sh || die "Сбой настройки PBR для IP2!"
    ok "Policy-Based Routing (таблица 200 -> ${VPN_IF} / ${VPN_GW:-on-link}) активирован."
else
    systemctl disable --now network-pbr-dual.service >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/network-pbr-dual.service /usr/local/bin/apply-dual-pbr.sh 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
fi
ok "Ядро и лимиты успешно оптимизированы."

log "Настройка параметров безопасности SSH..."
if [ "${CHANGE_ROOT_PASS:-0}" -eq 1 ] && [ -n "${ROOT_PASSWORD:-}" ]; then
    printf 'root:%s\n' "$ROOT_PASSWORD" | chpasswd
fi

if [ "${CREATE_USER:-0}" -eq 1 ] && [ -n "${NEW_USERNAME:-}" ]; then
    if ! id "$NEW_USERNAME" &>/dev/null; then
        adduser --disabled-password --gecos "" "$NEW_USERNAME"
        printf '%s:%s\n' "$NEW_USERNAME" "$NEW_USER_PASS" | chpasswd
        usermod -aG sudo "$NEW_USERNAME"
        printf "%s ALL=(ALL:ALL) ALL\n" "$NEW_USERNAME" > "/etc/sudoers.d/${NEW_USERNAME}.tmp"
        if command -v visudo >/dev/null 2>&1 && ! visudo -cf "/etc/sudoers.d/${NEW_USERNAME}.tmp" >/dev/null 2>&1; then
            rm -f "/etc/sudoers.d/${NEW_USERNAME}.tmp"
            warn "Ошибка валидации sudoers для $NEW_USERNAME."
        else
            chmod 440 "/etc/sudoers.d/${NEW_USERNAME}.tmp"
            mv -f "/etc/sudoers.d/${NEW_USERNAME}.tmp" "/etc/sudoers.d/$NEW_USERNAME"
        fi
    fi
fi

NOPASSWD_FILES=()
if [ -d /etc/sudoers.d ]; then
    while IFS= read -r -d '' sf; do
        if [ -f "$sf" ] && grep -qE '^[[:space:]]*[^#].*NOPASSWD' "$sf" 2>/dev/null; then
            NOPASSWD_FILES+=("$sf")
        fi
    done < <(find /etc/sudoers.d -maxdepth 1 -type f -print0 2>/dev/null)
fi
if [ "${#NOPASSWD_FILES[@]}" -gt 0 ]; then
    warn "Обнаружены правила sudo NOPASSWD в: ${NOPASSWD_FILES[*]}"
    DEF_RM_NOPW="n"
    if [ -z "${SUDO_USER:-}" ]; then
        DEF_RM_NOPW="y"
    fi
    if prompt_yes_no "Удалить NOPASSWD из /etc/sudoers.d/ (для sudo потребуется пароль)?" "$DEF_RM_NOPW"; then
        for sf in "${NOPASSWD_FILES[@]}"; do
            sed -E 's/NOPASSWD:[[:space:]]*//g' "$sf" > "${sf}.tmp"
            if command -v visudo >/dev/null 2>&1 && ! visudo -cf "${sf}.tmp" >/dev/null 2>&1; then
                rm -f "${sf}.tmp"
                warn "Ошибка валидации visudo для $sf; файл оставлен без изменений."
            else
                chmod 440 "${sf}.tmp"
                mv -f "${sf}.tmp" "$sf"
                ok "Правило NOPASSWD удалено из $sf."
            fi
        done
    fi
fi

KEYS_APPLIED=0
USER_HOME="/root"
if [ "${SETUP_KEYS:-0}" -eq 1 ]; then
    TARGET_KEY_USER="root"
    if [ -n "${NEW_USERNAME:-}" ] && id "$NEW_USERNAME" &>/dev/null; then
        TARGET_KEY_USER="$NEW_USERNAME"
    fi
    TARGET_KEY_GRP=$(id -gn "$TARGET_KEY_USER" 2>/dev/null || echo "$TARGET_KEY_USER")
    USER_HOME=$(getent passwd "$TARGET_KEY_USER" | cut -d: -f6)
    read -rp "SSH ключи: 1-Сгенерировать Ed25519, 2-Вставить, 3-Пропустить [1]: " KEY_CHOICE
    KEY_CHOICE="${KEY_CHOICE:-1}"
    mkdir -p "$USER_HOME/.ssh" && chmod 700 "$USER_HOME/.ssh"
    if [ "$KEY_CHOICE" = "1" ]; then
        GEN_NEW_SSH_KEY=1
        if [ -f "$USER_HOME/.ssh/id_ed25519" ]; then
            warn "Ключ $USER_HOME/.ssh/id_ed25519 уже существует."
            if ! prompt_yes_no "Перезаписать существующий SSH-ключ id_ed25519?" "n"; then
                GEN_NEW_SSH_KEY=0
                if [ ! -f "$USER_HOME/.ssh/id_ed25519.pub" ]; then
                    ssh-keygen -y -f "$USER_HOME/.ssh/id_ed25519" > "$USER_HOME/.ssh/id_ed25519.pub" 2>/dev/null || true
                fi
            fi
        fi
        if [ "$GEN_NEW_SSH_KEY" -eq 1 ]; then
            (umask 077 && ssh-keygen -t ed25519 -f "$USER_HOME/.ssh/id_ed25519" -C "vps-$TARGET_KEY_USER" -N "" -q <<< "y")
        fi
        if [ -s "$USER_HOME/.ssh/id_ed25519.pub" ]; then
            touch "$USER_HOME/.ssh/authorized_keys"
            chmod 600 "$USER_HOME/.ssh/authorized_keys" "$USER_HOME/.ssh/id_ed25519"
            PUB_KEY_VAL=$(cat "$USER_HOME/.ssh/id_ed25519.pub")
            if ! grep -qxF "$PUB_KEY_VAL" "$USER_HOME/.ssh/authorized_keys" 2>/dev/null; then
                printf '%s\n' "$PUB_KEY_VAL" >> "$USER_HOME/.ssh/authorized_keys"
            fi
            chown -R "${TARGET_KEY_USER}:${TARGET_KEY_GRP}" "$USER_HOME/.ssh" 2>/dev/null || true
            if [ "$GEN_NEW_SSH_KEY" -eq 1 ]; then
                echo -e "\n${YELLOW}ПРИВАТНЫЙ КЛЮЧ:${NC}"
                cat "$USER_HOME/.ssh/id_ed25519"
                read -rp "Нажмите Enter после сохранения..." || true
            fi
            KEYS_APPLIED=1
        fi
    elif [ "$KEY_CHOICE" = "2" ]; then
        while true; do
            read -rp "Вставьте публичный ключ одной строкой ('skip' для пропуска): " PUB_INPUT
            PUB_INPUT="${PUB_INPUT%$'\r'}"
            if [ "$PUB_INPUT" = "skip" ] || [ -z "$PUB_INPUT" ]; then
                warn "Добавление публичного SSH-ключа пропущено."
                PUB_INPUT=""
                break
            fi
            _pub_ok=0
            if command -v ssh-keygen >/dev/null 2>&1; then
                if printf '%s\n' "$PUB_INPUT" | ssh-keygen -l -f - >/dev/null 2>&1; then _pub_ok=1; fi
            elif printf '%s' "$PUB_INPUT" | grep -qE '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp|sk-ssh-|sk-ecdsa-)[[:space:]]+[A-Za-z0-9+/=]+'; then
                _pub_ok=1
            fi
            if [ "$_pub_ok" -eq 1 ]; then
                touch "$USER_HOME/.ssh/authorized_keys"
                chmod 600 "$USER_HOME/.ssh/authorized_keys"
                grep -qxF "$PUB_INPUT" "$USER_HOME/.ssh/authorized_keys" 2>/dev/null || printf '%s\n' "$PUB_INPUT" >> "$USER_HOME/.ssh/authorized_keys"
                chown -R "${TARGET_KEY_USER}:${TARGET_KEY_GRP}" "$USER_HOME/.ssh" 2>/dev/null || true
                KEYS_APPLIED=1
                ok "Публичный SSH-ключ валидирован и добавлен для ${TARGET_KEY_USER}."
                break
            fi
            warn "Некорректный формат ключа! Проверьте строку или введите 'skip'."
        done
    fi
fi

if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ -n "${ADMIN_LOCAL_IP:-}" ]; then
    ufw allow to "${ADMIN_LOCAL_IP}" port "${TARGET_SSH_PORT}" proto tcp comment 'SSH Target Port' >/dev/null 2>&1 || true
else
    ufw allow "${TARGET_SSH_PORT}/tcp" comment 'SSH Target Port' >/dev/null 2>&1 || true
fi

mkdir -p /etc/ssh/sshd_config.d/
SSH_BAK_DIR=$(mktemp -d /tmp/ssh_cfg_bak.XXXXXX)
if [ -f /etc/ssh/sshd_config ]; then cp -a /etc/ssh/sshd_config "${SSH_BAK_DIR}/sshd_config"; fi
if [ -d /etc/ssh/sshd_config.d ]; then cp -a /etc/ssh/sshd_config.d "${SSH_BAK_DIR}/sshd_config.d"; fi

if [ -s /etc/ssh/sshd_config ]; then
    if awk 'BEGIN{m=0;f=0} /^[[:space:]]*Match[[:space:]]/{m=1} !m && /^[[:space:]]*Port[[:space:]]+[0-9]+/{f=1} END{exit !f}' /etc/ssh/sshd_config; then
        awk -v port="$TARGET_SSH_PORT" 'BEGIN{m=0} /^[[:space:]]*Match[[:space:]]/{m=1} { if (!m && $0 ~ /^[[:space:]]*Port[[:space:]]+[0-9]+/) { print "Port " port } else { print $0 } }' /etc/ssh/sshd_config > /etc/ssh/sshd_config.tmp
        chmod 0644 /etc/ssh/sshd_config.tmp
        mv -f /etc/ssh/sshd_config.tmp /etc/ssh/sshd_config
    fi
    if ! head -n 1 /etc/ssh/sshd_config 2>/dev/null | grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf'; then
        sed -i -E '/^[[:space:]]*Include[[:space:]]+\/etc\/ssh\/sshd_config\.d\/\*\.conf/d' /etc/ssh/sshd_config
        if [ -s /etc/ssh/sshd_config ]; then sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config; else printf 'Include /etc/ssh/sshd_config.d/*.conf\n' > /etc/ssh/sshd_config; fi
    fi
elif [ ! -f /etc/ssh/sshd_config ]; then
    printf 'Include /etc/ssh/sshd_config.d/*.conf\nPort %s\n' "$TARGET_SSH_PORT" > /etc/ssh/sshd_config
    chmod 0644 /etc/ssh/sshd_config
fi

SSH_SERVICE=$(get_ssh_service_name)
systemctl stop ssh.socket 2>/dev/null || true
systemctl disable ssh.socket 2>/dev/null || true
systemctl enable "$SSH_SERVICE.service" 2>/dev/null || true

HAS_ROOT_SSH_KEYS=0
if [ -s /root/.ssh/authorized_keys ] && grep -qE '^(ssh-(ed25519|rsa)|ecdsa-sha2-|sk-ssh-|sk-ecdsa-)' /root/.ssh/authorized_keys 2>/dev/null; then
    HAS_ROOT_SSH_KEYS=1
fi
HAS_TARGET_SSH_KEYS=0
if [ "$KEYS_APPLIED" -eq 1 ] || [ "$HAS_ROOT_SSH_KEYS" -eq 1 ]; then
    HAS_TARGET_SSH_KEYS=1
elif [ -n "${NEW_USERNAME:-}" ] && [ -s "${USER_HOME:-/nonexistent}/.ssh/authorized_keys" ] && grep -qE '^(ssh-(ed25519|rsa)|ecdsa-sha2-|sk-ssh-|sk-ecdsa-)' "${USER_HOME}/.ssh/authorized_keys" 2>/dev/null; then
    HAS_TARGET_SSH_KEYS=1
fi
HAS_FOREIGN_HOME_KEYS=0
for ak_file in /home/*/.ssh/authorized_keys; do
    if [ -s "$ak_file" ] && grep -qE '^(ssh-(ed25519|rsa)|ecdsa-sha2-|sk-ssh-|sk-ecdsa-)' "$ak_file" 2>/dev/null; then
        HAS_FOREIGN_HOME_KEYS=1
        break
    fi
done

SSH_HARD_FILE="/etc/ssh/sshd_config.d/00-00-hardening.conf"
rm -f "${SSH_HARD_FILE}.tmp" /etc/ssh/sshd_config.d/99-hardening.conf

SSH_ADDR_FAMILY="any"
if [ "${DISABLE_IPV6:-0}" -eq 1 ]; then
    SSH_ADDR_FAMILY="inet"
fi
cat << EOF_SSH_HEAD > "${SSH_HARD_FILE}.tmp"
Port $TARGET_SSH_PORT
AddressFamily $SSH_ADDR_FAMILY
PubkeyAuthentication yes
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF_SSH_HEAD

SSH_PWD_DISABLED=0
SSH_NO_KEYS_WARN=0
if [ "$HAS_TARGET_SSH_KEYS" -eq 1 ] || [ "$HAS_FOREIGN_HOME_KEYS" -eq 1 ]; then
    DEF_PWD_DISABLE="y"
    if [ "$HAS_TARGET_SSH_KEYS" -eq 0 ]; then
        DEF_PWD_DISABLE="n"
        warn "ВНИМАНИЕ: Ключи SSH найдены только в /home/*/.ssh/authorized_keys, но ОТСУТСТВУЮТ в /root/.ssh/authorized_keys! Отключение пароля заблокирует вход под root."
    fi
    if prompt_yes_no "Отключить вход по паролю SSH (PasswordAuthentication no)?" "$DEF_PWD_DISABLE"; then
        cat << 'EOF_SSH_NO_PWD' >> "${SSH_HARD_FILE}.tmp"
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthenticationMethods publickey
UsePAM yes
EOF_SSH_NO_PWD
        SSH_PWD_DISABLED=1
    else
        warn "Вход по паролю оставлен включенным (PermitRootLogin yes, PasswordAuthentication yes)."
    fi
else
    SSH_NO_KEYS_WARN=1
    warn "Публичные ключи SSH в authorized_keys не найдены! Парольный вход сохранён во избежание блокировки доступа."
fi

if [ "$SSH_PWD_DISABLED" -eq 0 ]; then
    cat << 'EOF_SSH_ALLOW_PWD' >> "${SSH_HARD_FILE}.tmp"
PermitRootLogin yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
AuthenticationMethods any
UsePAM yes
EOF_SSH_ALLOW_PWD
fi

mv -f "${SSH_HARD_FILE}.tmp" "$SSH_HARD_FILE"
chmod 0600 "$SSH_HARD_FILE"
rm -f /etc/ssh/sshd_config.d/00-hardening.conf /etc/ssh/sshd_config.d/00-hardening.conf.bak

mkdir -p /run/sshd
if [ "$SSH_PWD_DISABLED" -eq 1 ]; then
    for scf in /etc/ssh/sshd_config.d/*.conf; do
        if [ ! -f "$scf" ] || [ "$scf" = "$SSH_HARD_FILE" ]; then continue; fi
        sed -i -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]+yes\b.*/PasswordAuthentication no/I; s/^[[:space:]]*KbdInteractiveAuthentication[[:space:]]+yes\b.*/KbdInteractiveAuthentication no/I; s/^[[:space:]]*ChallengeResponseAuthentication[[:space:]]+yes\b.*/ChallengeResponseAuthentication no/I; s/^[[:space:]]*PermitRootLogin[[:space:]]+yes\b.*/PermitRootLogin prohibit-password/I' "$scf" 2>/dev/null || true
    done
    if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^(passwordauthentication yes|permitrootlogin yes)$'; then
        if [ -f /etc/ssh/sshd_config ]; then
            sed -i -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]+yes\b.*/PasswordAuthentication no/I; s/^[[:space:]]*KbdInteractiveAuthentication[[:space:]]+yes\b.*/KbdInteractiveAuthentication no/I; s/^[[:space:]]*ChallengeResponseAuthentication[[:space:]]+yes\b.*/ChallengeResponseAuthentication no/I; s/^[[:space:]]*PermitRootLogin[[:space:]]+yes\b.*/PermitRootLogin prohibit-password/I' /etc/ssh/sshd_config 2>/dev/null || true
        fi
    fi
fi

if /usr/sbin/sshd -t; then
    systemctl restart "$SSH_SERVICE.service" || true
    ok "Служба SSH перезапущена на порту $TARGET_SSH_PORT."
    if [ "$SSH_PWD_DISABLED" -eq 1 ]; then
        if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^permitrootlogin[[:space:]]+yes$'; then
            warn "sshd -T сообщает permitrootlogin yes; проверьте конфликты в /etc/ssh/sshd_config."
        fi
        if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^passwordauthentication[[:space:]]+yes$'; then
            warn "sshd -T сообщает passwordauthentication yes; проверьте конфликты в /etc/ssh/sshd_config."
        fi
    else
        if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^passwordauthentication[[:space:]]+no$'; then
            warn "sshd -T сообщает passwordauthentication no; проверьте файлы до Include в /etc/ssh/sshd_config."
        fi
        if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^permitrootlogin[[:space:]]+(prohibit-password|without-password|no)$'; then
            warn "sshd -T сообщает запрет пароля root; проверьте файлы до Include в /etc/ssh/sshd_config."
        fi
        if /usr/sbin/sshd -T 2>/dev/null | grep -qiE '^authenticationmethods[[:space:]]+publickey$'; then
            warn "sshd -T сообщает authenticationmethods publickey; проверьте файлы до Include в /etc/ssh/sshd_config."
        fi
    fi
else
    warn "Ошибка конфигурации SSH! Полный откат /etc/ssh/sshd_config и sshd_config.d."
    if [ -f "${SSH_BAK_DIR}/sshd_config" ]; then cp -a "${SSH_BAK_DIR}/sshd_config" /etc/ssh/sshd_config; fi
    if [ -d "${SSH_BAK_DIR}/sshd_config.d" ]; then rm -rf /etc/ssh/sshd_config.d && cp -a "${SSH_BAK_DIR}/sshd_config.d" /etc/ssh/sshd_config.d; fi
    if /usr/sbin/sshd -t >/dev/null 2>&1; then systemctl restart "$SSH_SERVICE.service" || true; fi
fi
rm -rf "${SSH_BAK_DIR:-}"

if command -v fail2ban-client >/dev/null 2>&1; then
    F2B_BACKEND="systemd"
    if ! python3 -c "import systemd.journal" >/dev/null 2>&1; then
        F2B_BACKEND="auto"
    fi
    mkdir -p /etc/fail2ban
    cat << 'EOF_F2B_LOC' > /etc/fail2ban/fail2ban.local.tmp
[Definition]
loglevel = WARNING
logtarget = SYSLOG
EOF_F2B_LOC
    mv -f /etc/fail2ban/fail2ban.local.tmp /etc/fail2ban/fail2ban.local
    chmod 0644 /etc/fail2ban/fail2ban.local 2>/dev/null || true
    rm -f /var/log/fail2ban.log* 2>/dev/null || true
    cat << EOF > /etc/fail2ban/jail.local.tmp
[sshd]
enabled = true
port = $TARGET_SSH_PORT
maxretry = 5
findtime = 10m
bantime = 1h
backend = $F2B_BACKEND
EOF
    mv -f /etc/fail2ban/jail.local.tmp /etc/fail2ban/jail.local
    chmod 0644 /etc/fail2ban/jail.local 2>/dev/null || true
    systemctl enable fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban 2>/dev/null || true
    sleep 1
    if fail2ban-client status sshd >/dev/null 2>&1; then
        ok "Служба Fail2ban активна (jail sshd, backend=$F2B_BACKEND)."
    else
        warn "Fail2ban запущен, но jail sshd не отвечает на проверку fail2ban-client status sshd."
    fi
fi

# =============================================================
#  ФАЗА 2: ВНЕШНИЙ ШЛЮЗ NGINX MAINLINE, SSL И ADGUARD HOME DOH
# =============================================================
echo
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  ФАЗА 2: Внешний шлюз Nginx Mainline, SSL и AdGuard Home            ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ -n "${ADMIN_LOCAL_IP:-}" ]; then
    ufw allow to "${ADMIN_LOCAL_IP}" port 80 proto tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
    ufw allow to "${ADMIN_LOCAL_IP}" port 443 proto tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
    if [ "$NET_TOPOLOGY" = "dual_iso" ] && [ -n "${VPN_LOCAL_IP:-}" ]; then
        ufw allow to "${VPN_LOCAL_IP}" port 80 proto tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
        ufw allow to "${VPN_LOCAL_IP}" port 443 proto tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
    fi
else
    ufw allow 80/tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
    ufw allow 443/tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
fi

log "Pre-flight проверка DNS A-записей доменов..."
WAN_IP="${ADMIN_PUBLIC_IP:-$(curl -s4 --connect-timeout 4 icanhazip.com || curl -s4 --connect-timeout 4 ifconfig.me || echo "")}"
for dom in "${ALL_DOMAINS[@]}"; do
    expected_ip="${DOMAIN_EXPECTED_IP[$dom]:-}"
    resolved_ip=$(dig +short +time=2 +tries=1 "$dom" @77.88.8.8 2>/dev/null | grep -Eo '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n1 || echo "")
    [ -z "$resolved_ip" ] && resolved_ip=$(dig +short +time=2 +tries=1 "$dom" @8.8.8.8 2>/dev/null | grep -Eo '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n1 || echo "")
    if [ -z "$resolved_ip" ]; then
        warn "Домен $dom пока не резолвится в IP. Убедитесь, что прокси-режим Cloudflare выключен."
        prompt_yes_no "Продолжить установку SSL для $dom?" "y" || die "Установка отменена."
    elif [ -n "$expected_ip" ] && [ "$resolved_ip" != "$expected_ip" ]; then
        warn "Несовпадение IP: $dom указывает на $resolved_ip, ожидается: $expected_ip."
        prompt_yes_no "Продолжить установку SSL для $dom?" "y" || die "Установка отменена."
    elif [ -z "$expected_ip" ] && [ "$NET_TOPOLOGY" = "dual_iso" ] && [ "$resolved_ip" != "$ADMIN_PUBLIC_IP" ] && [ "$resolved_ip" != "$VPN_PUBLIC_IP" ]; then
        warn "Несовпадение IP: $dom указывает на $resolved_ip (ожидается ${ADMIN_PUBLIC_IP} или ${VPN_PUBLIC_IP})."
        prompt_yes_no "Продолжить установку SSL для $dom?" "y" || die "Установка отменена."
    elif [ -z "$expected_ip" ] && [ "$NET_TOPOLOGY" != "dual_iso" ] && [ -n "$WAN_IP" ] && [ "$resolved_ip" != "$WAN_IP" ]; then
        warn "Несовпадение IP: $dom указывает на $resolved_ip, ожидается: $WAN_IP."
        prompt_yes_no "Продолжить установку SSL для $dom?" "y" || die "Установка отменена."
    else
        ok "DNS проверен: $dom -> ${resolved_ip}"
    fi
done

log "Оркестрация официального репозитория Nginx для $OS_ID ($OS_CODENAME)..."
systemctl stop nginx 2>/dev/null || true
rm -f /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx 2>/dev/null || true

if systemctl is-active --quiet apache2 2>/dev/null || systemctl list-unit-files apache2.service 2>/dev/null | grep -q "apache2"; then
    systemctl stop apache2 2>/dev/null || true
    systemctl disable apache2 2>/dev/null || true
fi
BUSY_PORT_HOLDERS=$(ss -tlnp 2>/dev/null | awk '$4 ~ /:(80|443)$/ {print $0}' | grep -vE 'nginx|apache2' || true)
if [ -n "$BUSY_PORT_HOLDERS" ]; then
    warn "Обнаружены сторонние процессы на портах 80/443:"
    echo "$BUSY_PORT_HOLDERS" >&2
    die "Освободите порты 80/443 (caddy/traefik/haproxy/docker) перед установкой Nginx."
fi

NGINX_KEYRING="/usr/share/keyrings/nginx-archive-keyring.gpg"
mkdir -p /usr/share/keyrings
chmod 0755 /usr/share/keyrings

verify_nginx_keyring_fpr() {
    local kr="$1"
    [ -s "$kr" ] || return 1
    local gpg_home now_ts rc=1
    gpg_home=$(mktemp -d "${WORK_RUN_DIR}/gnupg.XXXXXX")
    chmod 0700 "$gpg_home"
    now_ts=$(date +%s)
    if gpg --homedir "$gpg_home" --no-default-keyring --keyring "$kr" --with-colons --list-keys 2>/dev/null | \
        awk -F: -v now="$now_ts" '
            $1=="pub" { valid = ($2 != "e" && $2 != "r" && ($7 == "" || ($7 + 0) > now)) }
            $1=="fpr" && valid && ($10=="573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62" || $10=="8540A6F18833A80E9C1653A42FD21310B49F6B46" || $10=="9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3") { found=1; exit 0 }
            END { exit !found }
        '; then
        rc=0
    fi
    rm -rf "$gpg_home"
    return "$rc"
}

NGINX_KEY_OK=0
if verify_nginx_keyring_fpr "$NGINX_KEYRING"; then
    NGINX_KEY_OK=1
    ok "Действующий Keyring Nginx успешно верифицирован по PGP-отпечатку (загрузка пропущена)."
fi

if [ "$NGINX_KEY_OK" -eq 0 ]; then
    NGINX_TMP_KEY="/tmp/nginx_signing.key.tmp"
    rm -f "$NGINX_TMP_KEY" "${NGINX_KEYRING}.tmp"
    key_url="https://nginx.org/keys/nginx_signing.key"
    log "Запрос официального ключа Nginx: $key_url"
    if curl -fsSL --connect-timeout 8 -m 25 --retry 2 "$key_url" -o "$NGINX_TMP_KEY" 2>/dev/null; then
        if [ -s "$NGINX_TMP_KEY" ] && gpg --batch --yes --dearmor -o "${NGINX_KEYRING}.tmp" < "$NGINX_TMP_KEY" 2>/dev/null; then
            if verify_nginx_keyring_fpr "${NGINX_KEYRING}.tmp"; then
                chmod 644 "${NGINX_KEYRING}.tmp"
                mv -f "${NGINX_KEYRING}.tmp" "$NGINX_KEYRING"
                chmod 644 "$NGINX_KEYRING"
                NGINX_KEY_OK=1
                ok "Ключ Nginx успешно загружен и верифицирован по PGP-отпечатку."
            else
                warn "КРИТИЧНО: Отпечаток загруженного PGP-ключа Nginx не совпадает с эталонным! Ключ отклонён."
            fi
        fi
    fi
    rm -f "$NGINX_TMP_KEY" "${NGINX_KEYRING}.tmp"
fi

if [ "$NGINX_KEY_OK" -eq 0 ]; then
    warn "Официальный PGP-ключ nginx.org не загружен (сеть недоступна). Пропуск подключения репозитория nginx.org."
fi

EXISTING_NGINX_VER="0"
if command -v nginx >/dev/null 2>&1; then
    EXISTING_NGINX_VER=$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || echo "0")
fi

is_cve_safe_nginx() {
    local v="${1:-0}"
    [[ "$v" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
    local maj="${BASH_REMATCH[1]}" mn="${BASH_REMATCH[2]}"
    if [ "$maj" -gt 1 ]; then return 0; fi
    if [ $((mn % 2)) -eq 1 ]; then
        dpkg --compare-versions "$v" "ge" "1.31.11"
    else
        dpkg --compare-versions "$v" "ge" "1.30.9"
    fi
}

MIN_NGINX_VER="1.29.4"
USE_OFFICIAL_NGINX_REPO=0
if [ "$NGINX_KEY_OK" -eq 1 ] && [ -s "$NGINX_KEYRING" ]; then
    NGINX_REPO_CODENAME="$OS_CODENAME"
    if ! curl -fsSL -I --connect-timeout 6 -m 10 "https://nginx.org/packages/mainline/$OS_ID/dists/$OS_CODENAME/Release" >/dev/null 2>&1; then
        if [ "$OS_ID" = "ubuntu" ]; then
            NGINX_REPO_CODENAME="noble"
        elif curl -fsSL -I --connect-timeout 6 -m 10 "https://nginx.org/packages/mainline/$OS_ID/dists/trixie/Release" >/dev/null 2>&1; then
            NGINX_REPO_CODENAME="trixie"
        else
            NGINX_REPO_CODENAME="bookworm"
        fi
    fi

    echo "deb [signed-by=$NGINX_KEYRING] https://nginx.org/packages/mainline/$OS_ID $NGINX_REPO_CODENAME nginx" \
        | tee /etc/apt/sources.list.d/nginx.list >/dev/null
    chmod 0644 /etc/apt/sources.list.d/nginx.list 2>/dev/null || true

    cat << 'EOF' > /etc/apt/preferences.d/99nginx.tmp
Package: *
Pin: origin nginx.org
Pin-Priority: 1001
EOF
    mv -f /etc/apt/preferences.d/99nginx.tmp /etc/apt/preferences.d/99nginx
    chmod 0644 /etc/apt/preferences.d/99nginx 2>/dev/null || true

    wait_for_apt_lock
    if apt-get -o DPkg::Lock::Timeout=120 update -q -o Dir::Etc::sourcelist="sources.list.d/nginx.list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0" >/dev/null 2>&1; then
        USE_OFFICIAL_NGINX_REPO=1
        ok "Репозиторий Nginx Mainline ($NGINX_REPO_CODENAME) верифицирован."
    else
        warn "Сбой обновления репозитория nginx.org. Откат репозиторных списков..."
        rm -f /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx
    fi
fi

wait_for_apt_lock
if [ "$USE_OFFICIAL_NGINX_REPO" -eq 1 ]; then
    CANDIDATE_NGINX_VER=$(apt-cache policy nginx 2>/dev/null | awk '/Candidate:/ {print $2}' | sed -E 's/^([0-9]+:)?([0-9]+\.[0-9]+\.[0-9]+).*/\2/' || echo "0")
    if [[ ! "$CANDIDATE_NGINX_VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || dpkg --compare-versions "$CANDIDATE_NGINX_VER" "lt" "$MIN_NGINX_VER"; then
        die "Версия-кандидат Nginx ($CANDIDATE_NGINX_VER) ниже минимально требуемой $MIN_NGINX_VER (необходим proxy_http_version 2). Установка отменена."
    fi
    rm -f /etc/nginx/modules-enabled/*stream*.conf 2>/dev/null || true
    CONFLICT_NGINX_PKGS=()
    for npkg in nginx-common nginx-core nginx-full nginx-light nginx-extras; do
        if dpkg-query -W -f='${Status}' "$npkg" 2>/dev/null | grep -q "install ok installed"; then
            CONFLICT_NGINX_PKGS+=("$npkg")
        fi
    done
    while IFS= read -r mpkg; do
        [ -n "$mpkg" ] && CONFLICT_NGINX_PKGS+=("$mpkg")
    done < <(dpkg-query -W -f='${Package}\n' 'libnginx-mod-*' 2>/dev/null || true)
    if [ "${#CONFLICT_NGINX_PKGS[@]}" -gt 0 ]; then
        log "Удаление конфликтующих дистрибутивных пакетов Nginx (${CONFLICT_NGINX_PKGS[*]}) перед переходом на nginx.org..."
        rm -rf "$NGINX_PRE_BAK"
        mkdir -p "$NGINX_PRE_BAK"
        if [ -f /etc/nginx/nginx.conf ]; then cp -a /etc/nginx/nginx.conf "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
        if [ -d /etc/nginx/conf.d ]; then cp -a /etc/nginx/conf.d "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
        if [ -d /etc/nginx/stream.d ]; then cp -a /etc/nginx/stream.d "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
        if [ -d /etc/nginx/sites-enabled ]; then cp -a /etc/nginx/sites-enabled "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
        if [ -d /etc/nginx/sites-available ]; then cp -a /etc/nginx/sites-available "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
        ROLLBACK_ACTIVE=1
        if apt-get -o DPkg::Lock::Timeout=120 remove -y -q "${CONFLICT_NGINX_PKGS[@]}"; then
            NGINX_PKG_REMOVED=1
        fi
    fi
    wait_for_apt_lock
    apt-get -o DPkg::Lock::Timeout=120 install -y -q -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" nginx
    NGINX_PKG_REMOVED=0
    ok "Nginx Mainline ($CANDIDATE_NGINX_VER) успешно актуализирован/установлен."
else
    if [ "$EXISTING_NGINX_VER" != "0" ] && is_cve_safe_nginx "$EXISTING_NGINX_VER"; then
        ok "Сохранена актуальная версия Nginx ($EXISTING_NGINX_VER, CVE-patched)."
    else
        die "Активный Nginx ($EXISTING_NGINX_VER) отсутствует или уязвим (требуется >= 1.31.11 mainline / >= 1.30.9 stable), а репозиторий nginx.org недоступен."
    fi
fi

INSTALLED_NGINX_VER=$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || echo "0")
if [ "$INSTALLED_NGINX_VER" = "0" ] || dpkg --compare-versions "$INSTALLED_NGINX_VER" "lt" "$MIN_NGINX_VER"; then
    die "Установленная версия Nginx ($INSTALLED_NGINX_VER) ниже допустимой $MIN_NGINX_VER. Прекращение работы."
fi
if ! is_cve_safe_nginx "$INSTALLED_NGINX_VER"; then
    warn "Установленный Nginx ($INSTALLED_NGINX_VER) ниже CVE-патч уровня (1.31.11 mainline / 1.30.9 stable). Проверьте обновления nginx.org."
    if ! prompt_yes_no "Продолжить установку с CVE-уязвимой версией Nginx ($INSTALLED_NGINX_VER)?" "n"; then
        die "Прекращение работы: требуется Nginx >= 1.31.11 mainline или >= 1.30.9 stable."
    fi
fi
ok "Версия Nginx верифицирована: ${GREEN}${INSTALLED_NGINX_VER}${NC} (>= ${MIN_NGINX_VER}, proxy_http_version 2 активен)."

if nginx -V 2>&1 | grep -qE -- '--with-stream($|[^-=])'; then
    rm -f /etc/nginx/modules-enabled/*stream*.conf 2>/dev/null || true
fi

NGINX_USER="nginx"
id -u nginx >/dev/null 2>&1 || NGINX_USER="www-data"

WEBROOT="/var/www/html"
mkdir -p "$WEBROOT/.well-known/acme-challenge"
mkdir -p "$WEBROOT/assets/css" "$WEBROOT/assets/js" "$WEBROOT/assets/img"
mkdir -p /var/log/nginx /var/cache/nginx /var/www/mirror /var/www/proxy_temp /etc/nginx/stream.d /etc/nginx/conf.d /etc/nginx/modules-enabled
chmod 0755 /etc/nginx/stream.d /etc/nginx/conf.d /etc/nginx/modules-enabled

if [ ! -d "$NGINX_PRE_BAK" ]; then
    mkdir -p "$NGINX_PRE_BAK"
    chmod 0700 "$NGINX_PRE_BAK"
    if [ -f /etc/nginx/nginx.conf ]; then cp -a /etc/nginx/nginx.conf "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
    if [ -d /etc/nginx/conf.d ]; then cp -a /etc/nginx/conf.d "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
    if [ -d /etc/nginx/stream.d ]; then cp -a /etc/nginx/stream.d "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
    if [ -d /etc/nginx/sites-enabled ]; then cp -a /etc/nginx/sites-enabled "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
    if [ -d /etc/nginx/sites-available ]; then cp -a /etc/nginx/sites-available "$NGINX_PRE_BAK/" 2>/dev/null || true; fi
fi
ROLLBACK_ACTIVE=1

rm -rf /etc/nginx/sites-enabled/* /etc/nginx/sites-available/* 2>/dev/null || true
rm -rf /etc/nginx/conf.d/* /etc/nginx/stream.d/* 2>/dev/null || true

chmod 755 /var /var/www "$WEBROOT"
chmod -R 755 "$WEBROOT/.well-known"
find "$WEBROOT" -type d -exec chmod 755 {} +
chown -R "$NGINX_USER:$NGINX_USER" "$WEBROOT" /var/cache/nginx /var/www/mirror /var/www/proxy_temp /var/log/nginx 2>/dev/null || true

if [ ! -s /etc/nginx/mime.types ] || ! grep -q "text/css" /etc/nginx/mime.types 2>/dev/null; then
    log "Синтез канонической таблицы MIME-типов (/etc/nginx/mime.types)..."
    cat << 'EOF_MIME' > /etc/nginx/mime.types.tmp
types {
    text/html                             html htm shtml;
    text/css                              css;
    text/xml                              xml;
    image/gif                             gif;
    image/jpeg                            jpeg jpg;
    application/javascript                js;
    application/atom+xml                  atom;
    application/rss+xml                   rss;
    text/mathml                           mml;
    text/plain                            txt;
    text/vnd.sun.j2me.app-descriptor      jad;
    text/vnd.wap.wml                      wml;
    text/x-component                      htc;
    image/png                             png;
    image/svg+xml                         svg svgz;
    image/tiff                            tif tiff;
    image/vnd.wap.wbmp                    wbmp;
    image/webp                            webp;
    image/x-icon                          ico;
    image/x-jng                           jng;
    image/x-ms-bmp                        bmp;
    font/woff                             woff;
    font/woff2                            woff2;
    application/java-archive              jar war ear;
    application/json                      json;
    application/pdf                       pdf;
    application/zip                       zip;
    application/octet-stream              bin exe dll deb dmg iso img msi msp msm;
}
EOF_MIME
    mv -f /etc/nginx/mime.types.tmp /etc/nginx/mime.types
    chmod 0644 /etc/nginx/mime.types 2>/dev/null || true
fi

cat << EOF > /etc/nginx/nginx.conf.tmp
user $NGINX_USER;
worker_processes auto;
worker_cpu_affinity auto;
pid /run/nginx.pid;
error_log /var/log/nginx/error.log warn;

events {
    worker_connections 1024;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log off;
    server_tokens off;
    include /etc/nginx/conf.d/*.conf;
}
EOF
mv -f /etc/nginx/nginx.conf.tmp /etc/nginx/nginx.conf
chmod 0644 /etc/nginx/nginx.conf 2>/dev/null || true

HAS_IPV6_STACK=0
if [ "${DISABLE_IPV6:-0}" -eq 0 ] && [ -f /proc/net/if_inet6 ] && grep -q '00000000000000000000000000000001' /proc/net/if_inet6 2>/dev/null; then
    HAS_IPV6_STACK=1
fi
NGINX_V6_80=""
NGINX_V6_443=""
if [ "$HAS_IPV6_STACK" -eq 1 ]; then
    NGINX_V6_80="    listen [::]:80 default_server;"
    NGINX_V6_443="    listen [::]:443 backlog=65535 reuseport;"
fi

cat << EOF > /etc/nginx/conf.d/00-acme.conf.tmp
server {
    listen 80 default_server;
${NGINX_V6_80}
    server_name _;
    server_tokens off;
    root /var/www/html;

    location ^~ /.well-known/acme-challenge/ {
        default_type "text/plain";
        try_files \$uri =404;
    }

    location / {
        return 444;
    }
}
EOF
mv -f /etc/nginx/conf.d/00-acme.conf.tmp /etc/nginx/conf.d/00-acme.conf
chmod 0644 /etc/nginx/conf.d/00-acme.conf 2>/dev/null || true

if [ -f /usr/sbin/policy-rc.d ]; then
    rm -f /usr/sbin/policy-rc.d 2>/dev/null || true
fi

if systemctl is-active --quiet apache2 2>/dev/null || systemctl list-unit-files apache2.service 2>/dev/null | grep -q "apache2"; then
    systemctl stop apache2 2>/dev/null || true
    systemctl disable apache2 2>/dev/null || true
fi

nginx -t || die "Ошибка конфигурации ACME Bootstrap сервера Nginx."

systemctl unmask nginx.service 2>/dev/null || true
systemctl daemon-reload
systemctl reset-failed nginx.service 2>/dev/null || true
killall -9 nginx 2>/dev/null || true

systemctl restart nginx || {
    journalctl -xeu nginx.service --no-pager | tail -n 20 >&2
    die "Не удалось запустить службу Nginx после актуализации systemd."
}
ok "Служба Nginx успешно запущена (ACME Bootstrap)."

log "Локальный Pre-flight Loopback Smoke Test для ACME..."
mkdir -p "$WEBROOT/.well-known/acme-challenge"
chmod 755 /var /var/www "$WEBROOT" "$WEBROOT/.well-known" "$WEBROOT/.well-known/acme-challenge"
SMOKE_FILE="$WEBROOT/.well-known/acme-challenge/smoke-test.txt"
echo "acme-smoke-test-payload-ok" > "$SMOKE_FILE"
chmod 644 "$SMOKE_FILE"
chown "$NGINX_USER:$NGINX_USER" "$SMOKE_FILE"

SMOKE_RESPONSE=$(curl -s4 -m 5 "http://127.0.0.1/.well-known/acme-challenge/smoke-test.txt" || echo "FAIL")
rm -f "$SMOKE_FILE"

if [ "$SMOKE_RESPONSE" != "acme-smoke-test-payload-ok" ]; then
    warn "Pre-flight тест отдачи ACME токена вернул: '$SMOKE_RESPONSE'."
    if ! prompt_yes_no "Продолжить установку, несмотря на предупреждение теста порта 80?" "y"; then
        warn "Пользователь решил скорректировать окружение. Выход."
        exit 1
    fi
fi
ok "Pre-flight Loopback Smoke Test успешно пройден: Nginx отдает ACME токены."

# SSL helpers initialized before Phase 0/Add-On Mode

if [ "$SSL_ENGINE_CHOICE" = "1" ]; then
    log "Настройка Certbot через системный APT..."
    wait_for_apt_lock
    apt-get -o DPkg::Lock::Timeout=120 install -y certbot -q

    mkdir -p /etc/letsencrypt
    if [ -n "$LE_EMAIL" ]; then
        cat << EOF > /etc/letsencrypt/cli.ini.tmp
email = $LE_EMAIL
agree-tos = true
non-interactive = true
EOF
        mv -f /etc/letsencrypt/cli.ini.tmp /etc/letsencrypt/cli.ini
        chmod 0644 /etc/letsencrypt/cli.ini 2>/dev/null || true
    else
        cat << EOF > /etc/letsencrypt/cli.ini.tmp
register-unsafely-without-email = true
agree-tos = true
non-interactive = true
EOF
        mv -f /etc/letsencrypt/cli.ini.tmp /etc/letsencrypt/cli.ini
        chmod 0644 /etc/letsencrypt/cli.ini 2>/dev/null || true
    fi

    for dom in "${ALL_DOMAINS[@]}"; do
        if is_valid_real_cert "/etc/letsencrypt/live/$dom/fullchain.pem" "/etc/letsencrypt/live/$dom/privkey.pem"; then
            ok "Сертификат для $dom уже существует, доверенный и действителен >7 дней (пропуск выпуска)."
            continue
        fi
        if [ -d "/etc/letsencrypt/live/$dom" ] && [ ! -f "/etc/letsencrypt/renewal/$dom.conf" ]; then
            mkdir -p "$SSL_EMERGENCY_DIR"
            chmod 755 "$SSL_EMERGENCY_DIR"
            rm -rf "${SSL_EMERGENCY_DIR}/${dom}.pre_certbot.bak"
            mv -f "/etc/letsencrypt/live/$dom" "${SSL_EMERGENCY_DIR}/${dom}.pre_certbot.bak" 2>/dev/null || rm -rf "/etc/letsencrypt/live/$dom"
        fi

        log "Выпуск сертификата для $dom..."
        certbot_email_args=("--register-unsafely-without-email")
        if [ -n "$LE_EMAIL" ]; then
            certbot_email_args=("--email" "$LE_EMAIL")
        fi

        if certbot certonly --webroot -w "$WEBROOT" --cert-name "$dom" --expand --non-interactive --agree-tos "${certbot_email_args[@]}" -d "$dom"; then
            ok "Сертификат для $dom получен."
        else
            warn "Ошибка выпуска SSL для $dom."
            if [ "$dom" = "$PRIMARY_DOMAIN" ]; then
                warn "Не удалось выпустить Let's Encrypt для $PRIMARY_DOMAIN."
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL, чтобы поднять шлюз и продолжить?" "y"; then
                    gen_emergency_selfsigned "$PRIMARY_DOMAIN"
                    ok "Аварийный самоподписанный SSL успешно сгенерирован."
                else
                    warn "Установка прервана пользователем из-за отсутствия SSL."
                    exit 1
                fi
            elif [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && [ "$dom" = "${NODE_DOMAIN:-}" ]; then
                warn "Не удалось выпустить Let's Encrypt для домена нод ($NODE_DOMAIN)."
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $NODE_DOMAIN, чтобы поднять шлюз IP2?" "y"; then
                    gen_emergency_selfsigned "$NODE_DOMAIN"
                    ok "Аварийный Self-Signed SSL для $NODE_DOMAIN сгенерирован."
                else
                    die "Установка прервана из-за отсутствия SSL для $NODE_DOMAIN."
                fi
            elif [ "${ENABLE_AGH:-0}" -eq 1 ] && [ "$dom" = "${AGH_DOMAIN:-}" ]; then
                warn "Не удалось выпустить Let's Encrypt для AdGuard Home ($AGH_DOMAIN)."
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $AGH_DOMAIN?" "y"; then
                    gen_emergency_selfsigned "$AGH_DOMAIN"
                    ok "Аварийный Self-Signed SSL для $AGH_DOMAIN сгенерирован."
                else
                    warn "Веб-интерфейс/DoH AdGuard Home будет отключён (нет SSL)."
                    ENABLE_AGH=0
                    AGH_DOMAIN=""
                    sed -i -E 's/^ENABLE_AGH=.*/ENABLE_AGH="0"/; s/^AGH_DOMAIN=.*/AGH_DOMAIN=""/' /etc/myprivatecloud/config.env 2>/dev/null || true
                    python3 -c 'import json, os; p="/etc/myprivatecloud/config.json"; d=json.load(open(p,"r",encoding="utf-8")); d["enable_agh"]=False; d["agh_domain"]=""; tp=p+".tmp"; fw=os.fdopen(os.open(tp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600),"w",encoding="utf-8"); fw.write(json.dumps(d,indent=2,ensure_ascii=False)); fw.close(); os.replace(tp,p)' 2>/dev/null || true
                fi
            fi
        fi
    done

    mkdir -p /etc/letsencrypt/renewal-hooks/deploy/
    cat << 'EOF' > /etc/letsencrypt/renewal-hooks/deploy/nginx-reload.sh.tmp
#!/bin/bash
chmod 755 /etc/letsencrypt /etc/letsencrypt/live /etc/letsencrypt/archive 2>/dev/null || true
find -L /etc/letsencrypt/live/ -maxdepth 2 -type f ! -name 'privkey*.pem' -exec chmod 644 {} + 2>/dev/null || true
find -L /etc/letsencrypt/live/ -maxdepth 2 -type f -name 'privkey*.pem' -exec chmod 600 {} + 2>/dev/null || true
python3 - << 'EOF_PROMOTE_CERT' 2>/dev/null || true
import glob, os, re
for cf in glob.glob("/etc/nginx/conf.d/*.conf"):
    with open(cf, "r", encoding="utf-8", errors="ignore") as f:
        src = f.read()
    def _repl(m):
        dom = m.group(1)
        le_dir = f"/etc/letsencrypt/live/{dom}"
        if os.path.isfile(f"{le_dir}/fullchain.pem") and os.path.isfile(f"{le_dir}/privkey.pem"):
            return le_dir
        return m.group(0)
    upd = re.sub(r"/etc/ssl/emergency/([A-Za-z0-9._-]+)", _repl, src)
    if upd != src:
        with os.fdopen(os.open(cf + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), "w", encoding="utf-8") as fw:
            fw.write(upd)
        os.replace(cf + ".tmp", cf)
EOF_PROMOTE_CERT
if nginx -t >/dev/null 2>&1; then
    systemctl reload nginx
fi
systemctl try-restart x-ui 2>/dev/null || true
EOF
    mv -f /etc/letsencrypt/renewal-hooks/deploy/nginx-reload.sh.tmp /etc/letsencrypt/renewal-hooks/deploy/nginx-reload.sh
    chmod 0755 /etc/letsencrypt/renewal-hooks/deploy/nginx-reload.sh 2>/dev/null || true
else
    log "Выпуск SSL через acme.sh..."
    ACME_INST="/tmp/acme-install.sh"
    rm -f "$ACME_INST"
    build_raw_cdn_urls "acmesh-official" "acme.sh" "master" "acme.sh"
    download_asset "$ACME_INST" "https://get.acme.sh" "${RAW_BUILT_URLS[@]}" || die "Не удалось загрузить установщик acme.sh."
    if ! head -n 5 "$ACME_INST" | grep -qE '^#!/' || ! bash -n "$ACME_INST" 2>/dev/null; then
        rm -f "$ACME_INST"
        die "Загруженный скрипт acme.sh не прошёл проверку целостности."
    fi
    HOME=/root bash "$ACME_INST" email="${LE_EMAIL:-admin@$PRIMARY_DOMAIN}" || die "Ошибка установки acme.sh."
    rm -f "$ACME_INST"
    _ACME="/root/.acme.sh/acme.sh"
    chmod +x "$_ACME"
    "$_ACME" --register-account -m "${LE_EMAIL:-admin@$PRIMARY_DOMAIN}" --server letsencrypt >/dev/null 2>&1 || true
    mkdir -p /etc/ssl/acme && chmod 755 /etc/ssl /etc/ssl/acme
    cat << 'EOF_ACME_HOOK' > /etc/ssl/acme/nginx-reload.sh.tmp
#!/usr/bin/env bash
set -Eeuo pipefail
chmod 755 /etc/ssl/acme 2>/dev/null || true
find /etc/ssl/acme -mindepth 1 -maxdepth 1 -type d -exec chmod 755 {} + 2>/dev/null || true
find /etc/ssl/acme -mindepth 2 -maxdepth 2 -type f ! -name 'privkey*.pem' -exec chmod 644 {} + 2>/dev/null || true
find /etc/ssl/acme -mindepth 2 -maxdepth 2 -type f -name 'privkey*.pem' -exec chmod 600 {} + 2>/dev/null || true
python3 - << 'EOF_PROMOTE_ACME' 2>/dev/null || true
import glob, os, re
for cf in glob.glob("/etc/nginx/conf.d/*.conf"):
    with open(cf, "r", encoding="utf-8", errors="ignore") as f:
        src = f.read()
    def _repl(m):
        dom = m.group(1)
        ac_dir = f"/etc/ssl/acme/{dom}"
        if os.path.isfile(f"{ac_dir}/fullchain.pem") and os.path.isfile(f"{ac_dir}/privkey.pem"):
            return ac_dir
        return m.group(0)
    upd = re.sub(r"/etc/ssl/emergency/([A-Za-z0-9._-]+)", _repl, src)
    if upd != src:
        with os.fdopen(os.open(cf + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), "w", encoding="utf-8") as fw:
            fw.write(upd)
        os.replace(cf + ".tmp", cf)
EOF_PROMOTE_ACME
if nginx -t >/dev/null 2>&1; then
    systemctl reload nginx
fi
systemctl try-restart x-ui 2>/dev/null || true
EOF_ACME_HOOK
    mv -f /etc/ssl/acme/nginx-reload.sh.tmp /etc/ssl/acme/nginx-reload.sh
    chmod 0755 /etc/ssl/acme/nginx-reload.sh

    for dom in "${ALL_DOMAINS[@]}"; do
        if is_valid_real_cert "/etc/ssl/acme/$dom/fullchain.pem" "/etc/ssl/acme/$dom/privkey.pem"; then
            ok "Сертификат для $dom уже существует, доверенный и действителен >7 дней."
            continue
        fi

        if "$_ACME" --issue --dns dns_cf -d "$dom" --server letsencrypt --force; then
            mkdir -p "/etc/ssl/acme/$dom"
            chmod 755 "/etc/ssl/acme/$dom"
            "$_ACME" --install-cert -d "$dom" \
                --key-file "/etc/ssl/acme/$dom/privkey.pem" \
                --fullchain-file "/etc/ssl/acme/$dom/fullchain.pem" \
                --reloadcmd "/etc/ssl/acme/nginx-reload.sh"
            ok "Сертификат для $dom получен."
        else
            warn "Ошибка выпуска SSL через acme.sh для $dom."
            if [ "$dom" = "$PRIMARY_DOMAIN" ]; then
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $PRIMARY_DOMAIN, чтобы поднять шлюз?" "y"; then
                    gen_emergency_selfsigned "$PRIMARY_DOMAIN"
                    ok "Аварийный самоподписанный SSL успешно сгенерирован."
                else
                    die "Установка прервана из-за отсутствия SSL для $PRIMARY_DOMAIN."
                fi
            elif [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && [ "$dom" = "${NODE_DOMAIN:-}" ]; then
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $NODE_DOMAIN, чтобы поднять шлюз IP2?" "y"; then
                    gen_emergency_selfsigned "$NODE_DOMAIN"
                    ok "Аварийный Self-Signed SSL для $NODE_DOMAIN сгенерирован."
                else
                    die "Установка прервана из-за отсутствия SSL для $NODE_DOMAIN."
                fi
            elif [ "${ENABLE_AGH:-0}" -eq 1 ] && [ "$dom" = "${AGH_DOMAIN:-}" ]; then
                if prompt_yes_no "Сгенерировать аварийный Self-Signed SSL для $AGH_DOMAIN?" "y"; then
                    gen_emergency_selfsigned "$AGH_DOMAIN"
                    ok "Аварийный Self-Signed SSL для $AGH_DOMAIN сгенерирован."
                else
                    warn "Веб-интерфейс/DoH AdGuard Home будет отключён (нет SSL)."
                    ENABLE_AGH=0
                    AGH_DOMAIN=""
                    sed -i -E 's/^ENABLE_AGH=.*/ENABLE_AGH="0"/; s/^AGH_DOMAIN=.*/AGH_DOMAIN=""/' /etc/myprivatecloud/config.env 2>/dev/null || true
                    python3 -c 'import json, os; p="/etc/myprivatecloud/config.json"; d=json.load(open(p,"r",encoding="utf-8")); d["enable_agh"]=False; d["agh_domain"]=""; tp=p+".tmp"; fw=os.fdopen(os.open(tp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600),"w",encoding="utf-8"); fw.write(json.dumps(d,indent=2,ensure_ascii=False)); fw.close(); os.replace(tp,p)' 2>/dev/null || true
                fi
            fi
        fi
    done
fi

chmod 755 /etc/letsencrypt /etc/letsencrypt/live /etc/letsencrypt/archive /etc/ssl/acme /etc/ssl/emergency 2>/dev/null || true
find -L /etc/letsencrypt/live/ /etc/ssl/acme/ /etc/ssl/emergency/ -maxdepth 2 -type f ! -name 'privkey*.pem' -exec chmod 644 {} + 2>/dev/null || true
find -L /etc/letsencrypt/live/ /etc/ssl/acme/ /etc/ssl/emergency/ -maxdepth 2 -type f -name 'privkey*.pem' -exec chmod 600 {} + 2>/dev/null || true

if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
    log "Установка AdGuard Home (DoH + Split-DNS)..."
    if systemctl is-active --quiet systemd-resolved 2>/dev/null || systemctl list-unit-files systemd-resolved.service 2>/dev/null | grep -q "systemd-resolved"; then
        mkdir -p /etc/systemd/resolved.conf.d
        cat << 'EOF' > /etc/systemd/resolved.conf.d/adguard-disable-stub.conf.tmp
[Resolve]
DNSStubListener=no
EOF
        mv -f /etc/systemd/resolved.conf.d/adguard-disable-stub.conf.tmp /etc/systemd/resolved.conf.d/adguard-disable-stub.conf
        chmod 0644 /etc/systemd/resolved.conf.d/adguard-disable-stub.conf 2>/dev/null || true
        systemctl restart systemd-resolved 2>/dev/null || true
        sleep 1
    fi

    if [ "$GEO_PROFILE" = "1" ]; then
        cat << 'EOF' > /etc/resolv.conf.tmp
nameserver 77.88.8.8
nameserver 77.88.8.1
EOF
        write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось обновить /etc/resolv.conf для AGH."
    else
        cat << 'EOF' > /etc/resolv.conf.tmp
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
        write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось обновить /etc/resolv.conf для AGH."
    fi

    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64) AGH_ARCH="amd64" ;;
        aarch64|arm64) AGH_ARCH="arm64" ;;
        armv7l|armhf) AGH_ARCH="armv7" ;;
        *) AGH_ARCH="amd64" ;;
    esac

    AGH_TAR="${WORK_DISK_TMP}/agh.tar.gz"
    rm -f "$AGH_TAR"

    local_agh_fn="AdGuardHome_linux_${AGH_ARCH}.tar.gz"
    build_github_urls "https://github.com/AdguardTeam/AdGuardHome/releases/latest/download/${local_agh_fn}"
    if [ "${GH_DIRECT_OK:-1}" -eq 1 ]; then
        AGH_URLS=("${GH_BUILT_URLS[0]}" "https://static.adguard.com/adguardhome/release/${local_agh_fn}" "${GH_BUILT_URLS[@]:1}")
    else
        AGH_URLS=("https://static.adguard.com/adguardhome/release/${local_agh_fn}" "${GH_BUILT_URLS[@]}")
    fi

    if ! download_asset "$AGH_TAR" "${AGH_URLS[@]}"; then
        warn "Не удалось загрузить AdGuard Home. Модуль AGH отключен, продолжаю установку остальных служб..."
        ENABLE_AGH=0
        AGH_DOMAIN=""
        if [ -f /etc/myprivatecloud/config.env ]; then
            sed -i -E 's/^ENABLE_AGH=.*/ENABLE_AGH="0"/; s/^AGH_DOMAIN=.*/AGH_DOMAIN=""/' /etc/myprivatecloud/config.env 2>/dev/null || true
        fi
        if [ -f /etc/myprivatecloud/config.json ]; then
            python3 -c 'import json, os; p="/etc/myprivatecloud/config.json"; d=json.load(open(p,"r",encoding="utf-8")); d["enable_agh"]=False; d["agh_domain"]=""; tp=p+".tmp"; fw=os.fdopen(os.open(tp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600),"w",encoding="utf-8"); fw.write(json.dumps(d,indent=2,ensure_ascii=False)); fw.close(); os.replace(tp,p)' 2>/dev/null || true
        fi
    fi
    if [ "$ENABLE_AGH" -eq 1 ]; then
        AGH_SAVED_ORIG="${DOWNLOAD_LAST_ORIGIN:-}"
        build_github_urls "https://github.com/AdguardTeam/AdGuardHome/releases/latest/download/checksums.txt"
        if [ "${GH_DIRECT_OK:-1}" -eq 1 ]; then
            AGH_CHK_URLS=("${GH_BUILT_URLS[0]}" "https://static.adguard.com/adguardhome/release/checksums.txt" "${GH_BUILT_URLS[@]:1}")
        else
            AGH_CHK_URLS=("https://static.adguard.com/adguardhome/release/checksums.txt" "${GH_BUILT_URLS[@]}")
        fi
        DOWNLOAD_LAST_ORIGIN="$AGH_SAVED_ORIG"
        _agh_sha_rc=0
        verify_cross_source_checksum "$AGH_TAR" "" "ag_checksums" "$local_agh_fn" "${AGH_CHK_URLS[@]}" || _agh_sha_rc=$?
        if [ "$_agh_sha_rc" -eq 2 ]; then
            rm -f "$AGH_TAR"
            die "КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 AdGuard Home не прошёл проверку!"
        elif [ "$_agh_sha_rc" -eq 1 ] || [ "$_agh_sha_rc" -eq 10 ]; then
            if ! prompt_yes_no "Продолжить установку AdGuard Home без независимой верификации SHA-256?" "n"; then
                rm -f "$AGH_TAR"
                die "Установка AdGuard Home прервана пользователем."
            fi
        fi
        systemctl stop AdGuardHome 2>/dev/null || true
        tar -zxvf "$AGH_TAR" -C /opt/ >/dev/null
        rm -f "$AGH_TAR"

        AGH_PASS_HASH=$(AGH_PASS="$AGH_PASS" python3 -c "import bcrypt, os; print(bcrypt.hashpw(os.environ['AGH_PASS'].encode('utf-8')[:72], bcrypt.gensalt(10)).decode('utf-8'))")

        if [ "$GEO_PROFILE" = "1" ]; then
            AGH_UPSTREAMS="  - \"[/ru/kz/by/su/xn--p1ai/]https://77.88.8.8:443/dns-query\"
  - \"https://common.dot.dns.yandex.net/dns-query\"
  - \"https://dns.google/dns-query\"
  - \"https://cloudflare-dns.com/dns-query\"
  - \"tls://dns.google:853\""
        else
            AGH_UPSTREAMS="  - \"quic://dns.adguard-dns.com\"
  - \"quic://dns.nextdns.io\"
  - \"quic://dns.quad9.net\"
  - \"h3://dns.google/dns-query\"
  - \"h3://cloudflare-dns.com/dns-query\""
        fi

        # На этапе Фазы 2 awg0 (10.9.0.1) ещё не поднят: привязываем 127.0.0.1, а 10.9.0.1 добавляется в Фазе 4 после старта awg0
        AGH_BIND_HOSTS="  - 127.0.0.1"
        AGH_BOOT_DNS="  - 9.9.9.11
  - 8.8.4.4
  - 1.0.0.1"
        if [ "$GEO_PROFILE" = "1" ]; then
            AGH_BOOT_DNS="  - 77.88.8.8
  - 77.88.8.1
${AGH_BOOT_DNS}"
        fi

        AGH_QL_ENABLED="false"
        AGH_QL_FILE_ENABLED="false"
        AGH_QL_INTERVAL="1h"
        AGH_QL_SIZE_MEM="0"
        AGH_STAT_ENABLED="false"
        if [ "${AGH_RAM_TELEMETRY:-0}" = "1" ]; then
            AGH_QL_ENABLED="true"
            AGH_QL_FILE_ENABLED="true"
            AGH_QL_INTERVAL="24h"
            AGH_QL_SIZE_MEM="200"
            AGH_STAT_ENABLED="true"
        fi

        if [ "$INSTALL_MODE" = "1" ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
            if prompt_yes_no "Обнаружен прежний конфиг /opt/AdGuardHome/AdGuardHome.yaml. Сбросить его (Clean Install)?" "y"; then
                cp -a /opt/AdGuardHome/AdGuardHome.yaml /opt/AdGuardHome/AdGuardHome.yaml.pre_clean.bak 2>/dev/null || true
                chmod 0600 /opt/AdGuardHome/AdGuardHome.yaml.pre_clean.bak 2>/dev/null || true
                rm -f /opt/AdGuardHome/AdGuardHome.yaml
            fi
        fi

        if [ ! -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
            cat << EOF > /opt/AdGuardHome/AdGuardHome.yaml.tmp
http:
  address: 127.0.0.1:3000
  doh:
    routes:
    - GET /dns-query
    - POST /dns-query
    - GET /dns-query/{ClientID}
    - POST /dns-query/{ClientID}
    insecure_enabled: true
users:
  - name: "${AGH_USER}"
    password: "${AGH_PASS_HASH}"
querylog:
  dir_path: /run/adguardhome
  enabled: ${AGH_QL_ENABLED}
  file_enabled: ${AGH_QL_FILE_ENABLED}
  interval: ${AGH_QL_INTERVAL}
  size_memory: ${AGH_QL_SIZE_MEM}
statistics:
  dir_path: /run/adguardhome
  enabled: ${AGH_STAT_ENABLED}
  interval: 24h
dns:
  bind_hosts:
${AGH_BIND_HOSTS}
  port: 53
  upstream_mode: parallel
  bootstrap_dns:
${AGH_BOOT_DNS}
  ratelimit: 0
  cache_size: ${AGH_CACHE_SIZE:-8388608}
  cache_optimistic: true
  enable_dnssec: false
  use_http3_upstreams: true
  aaaa_disabled: $([ "${DISABLE_IPV6:-0}" -eq 1 ] && echo "true" || echo "false")
  trusted_proxies:
  - 127.0.0.1/32
  - 10.8.1.0/24
  - 10.8.2.0/24
  - 10.8.3.0/24
  - 10.9.0.0/24
  allowed_clients:
  - ${AGH_CLIENT_ID,,}
  - "10.8.1.0/24"
  - "10.8.2.0/24"
  - "10.8.3.0/24"
  - "10.9.0.0/24"
  - "127.0.0.1"
  disallowed_clients: []
  blocked_hosts:
  - version.bind
  - id.server
  - hostname.bind
  upstream_dns:
${AGH_UPSTREAMS}
clients:
  runtime_sources:
    whois: false
    dhcp: false
  persistent:
  - name: Home-Router
    ids:
    - ${AGH_CLIENT_ID}
    use_global_settings: true
tls:
  enabled: false
log:
  enabled: false
schema_version: 34
EOF
            mv -f /opt/AdGuardHome/AdGuardHome.yaml.tmp /opt/AdGuardHome/AdGuardHome.yaml
        else
            ok "Предыдущие настройки AdGuard Home (/opt/AdGuardHome/AdGuardHome.yaml) сохранены с реконсиляцией."
            GEO_PROFILE="${GEO_PROFILE:-2}" AGH_CID_ENV="${AGH_CLIENT_ID:-}" AGH_USER_ENV="${AGH_USER:-admin}" AGH_HASH_ENV="${AGH_PASS_HASH:-}" \
            ENABLE_NAWG_ENV="${ENABLE_NATIVE_AWG:-0}" DISABLE_IPV6_ENV="${DISABLE_IPV6:-0}" AGH_RAM_TEL_ENV="${AGH_RAM_TELEMETRY:-0}" AGH_CACHE_SIZE_ENV="${AGH_CACHE_SIZE:-8388608}" python3 - << 'EOF_AGH_YAML_AC'
import os, re

yaml_p = "/opt/AdGuardHome/AdGuardHome.yaml"
with open(yaml_p, "r", encoding="utf-8") as f:
    raw_lines = f.readlines()

env_cid = os.environ.get("AGH_CID_ENV", "").strip()
agh_user = os.environ.get("AGH_USER_ENV", "admin").strip() or "admin"
agh_hash = os.environ.get("AGH_HASH_ENV", "").strip()
ipv6_off = os.environ.get("DISABLE_IPV6_ENV", "0").strip() == "1"
ram_tel = os.environ.get("AGH_RAM_TEL_ENV", "0").strip() == "1"

preamble = []
sections = []
cur_name = None
cur_lines = []
for ln in raw_lines:
    st = ln.strip()
    if st and not ln[0].isspace() and not st.startswith("#"):
        if cur_name is None:
            cur_name = st.split(":", 1)[0].strip()
            cur_lines = [ln]
        else:
            sections.append((cur_name, cur_lines))
            cur_name = st.split(":", 1)[0].strip()
            cur_lines = [ln]
    else:
        if cur_name is None:
            preamble.append(ln)
        else:
            cur_lines.append(ln)
if cur_name is not None:
    sections.append((cur_name, cur_lines))

sec_map = {n: ls for n, ls in sections}
sec_order = [n for n, _ in sections]

def ensure_section(name, default_lines):
    if name not in sec_map:
        sec_map[name] = list(default_lines)
        sec_order.append(name)

def _subblock_span(lines, key):
    pat = re.compile(rf"^(\s*){re.escape(key)}:(?:\s*(.*))?$")
    i = 0
    while i < len(lines):
        m = pat.match(lines[i])
        if m and len(m.group(1)) == 2:
            k_ind = len(m.group(1))
            j = i + 1
            while j < len(lines):
                ln = lines[j]
                st = ln.strip()
                if not st or st.startswith("#"):
                    j += 1
                    continue
                ind = len(ln) - len(ln.lstrip(" "))
                if ind < k_ind or (ind == k_ind and not (st.startswith("- ") or st == "-")):
                    break
                j += 1
            while j > i + 1 and not lines[j - 1].strip():
                j -= 1
            return i, j, m.group(2) or ""
        i += 1
    return None

def replace_subblock(lines, key, new_block_lines):
    sp = _subblock_span(lines, key)
    if sp is None:
        out = list(lines)
        ins_idx = len(out)
        while ins_idx > 1 and not out[ins_idx - 1].strip():
            ins_idx -= 1
        out[ins_idx:ins_idx] = new_block_lines
        return out
    i, j, _ = sp
    return lines[:i] + list(new_block_lines) + lines[j:]

def set_scalar(lines, key, val):
    out = []
    found = False
    pat = re.compile(rf"^  {re.escape(key)}:(?:\s*.*)?$")
    for ln in lines:
        if pat.match(ln) and not found:
            out.append(f"  {key}: {val}\n")
            found = True
        else:
            out.append(ln)
    if not found:
        ins_idx = len(out)
        while ins_idx > 1 and not out[ins_idx - 1].strip():
            ins_idx -= 1
        out.insert(ins_idx, f"  {key}: {val}\n")
    return out

def _unquote(s):
    v = re.sub(r"\s+#.*$", "", s).strip()
    if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
        return v[1:-1]
    return v

def get_list_items(lines, key):
    sp = _subblock_span(lines, key)
    if sp is None:
        return []
    i, j, rest = sp
    rest_clean = re.sub(r"\s+#.*$", "", rest).strip()
    if rest_clean.startswith("[") and rest_clean.endswith("]"):
        if rest_clean == "[]":
            return []
        return [_unquote(p) for p in rest_clean[1:-1].split(",") if _unquote(p)]
    items = []
    for ln in lines[i + 1 : j]:
        st = ln.strip()
        if not st or st.startswith("#"):
            continue
        m_it = re.match(r"^\s*-\s+(.+?)\s*$", ln)
        if m_it:
            v = _unquote(m_it.group(1))
            if v:
                items.append(v)
    return items

def extract_client_ids(lines):
    out = []
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s*)ids:(?:\s*(.*))?$", lines[i])
        if m:
            id_ind = len(m.group(1))
            rest = re.sub(r"\s+#.*$", "", (m.group(2) or "").strip())
            if rest.startswith("[") and rest.endswith("]"):
                for p in rest[1:-1].split(","):
                    v = _unquote(p)
                    if v and re.match(r"^[a-zA-Z0-9._-]+$", v):
                        out.append(v)
                i += 1
                continue
            i += 1
            while i < len(lines):
                ln = lines[i]
                st = ln.strip()
                if not st or st.startswith("#"):
                    i += 1
                    continue
                ind = len(ln) - len(ln.lstrip(" "))
                if ind < id_ind or (ind == id_ind and not (st.startswith("- ") or st == "-")):
                    break
                m_v = re.match(r"^\s*-\s+(.+?)\s*$", ln)
                if m_v:
                    v = _unquote(m_v.group(1))
                    if v and re.match(r"^[a-zA-Z0-9._-]+$", v):
                        out.append(v)
                i += 1
            continue
        i += 1
    return out

# 1. http + doh
ensure_section("http", ["http:\n", "  address: 127.0.0.1:3000\n"])
sec_map["http"] = set_scalar(sec_map["http"], "address", "127.0.0.1:3000")
sec_map["http"] = replace_subblock(
    sec_map["http"],
    "doh",
    [
        "  doh:\n",
        "    routes:\n",
        "    - GET /dns-query\n",
        "    - POST /dns-query\n",
        "    - GET /dns-query/{ClientID}\n",
        "    - POST /dns-query/{ClientID}\n",
        "    insecure_enabled: true\n",
    ],
)

# 2. users
if agh_hash:
    ensure_section("users", ["users:\n"])
    user_blocks = []
    cur_blk = None
    for ln in sec_map["users"][1:]:
        if re.match(r"^\s+-\s+", ln):
            if cur_blk is not None:
                user_blocks.append(cur_blk)
            cur_blk = [ln]
        elif cur_blk is not None and ln.strip():
            cur_blk.append(ln)
    if cur_blk is not None:
        user_blocks.append(cur_blk)
    u_lines = ["users:\n"]
    updated_u = False
    for blk in user_blocks:
        blk_txt = "".join(blk)
        m_un = re.search(r"^\s*(?:-\s*)?name:\s*(.+)$", blk_txt, re.M)
        uname = _unquote(m_un.group(1)) if m_un else ""
        if uname == agh_user:
            new_blk = []
            pwd_set = False
            for bln in blk:
                m_pw = re.match(r"^(\s*(?:-\s*)?)password:\s*.*$", bln)
                if m_pw:
                    new_blk.append(f'{m_pw.group(1)}password: "{agh_hash}"\n')
                    pwd_set = True
                else:
                    new_blk.append(bln)
            if not pwd_set:
                new_blk.append(f'    password: "{agh_hash}"\n')
            u_lines.extend(new_blk)
            updated_u = True
        else:
            u_lines.extend(blk)
    if not updated_u:
        u_lines.append(f"  - name: {agh_user}\n")
        u_lines.append(f'    password: "{agh_hash}"\n')
    sec_map["users"] = u_lines

# 3. querylog, statistics, log (Zero-Log / RAM-Only 24h с сохранением ignored)
ensure_section("querylog", ["querylog:\n"])
ql_lines = sec_map["querylog"]
ql_lines = set_scalar(ql_lines, "dir_path", "/run/adguardhome")
ql_lines = set_scalar(ql_lines, "enabled", "true" if ram_tel else "false")
ql_lines = set_scalar(ql_lines, "file_enabled", "true" if ram_tel else "false")
ql_lines = set_scalar(ql_lines, "interval", "24h" if ram_tel else "1h")
ql_lines = set_scalar(ql_lines, "size_memory", "200" if ram_tel else "0")
sec_map["querylog"] = ql_lines

stats_key = "stats" if "stats" in sec_map and "statistics" not in sec_map else "statistics"
ensure_section(stats_key, [f"{stats_key}:\n"])
st_lines = sec_map[stats_key]
st_lines = set_scalar(st_lines, "dir_path", "/run/adguardhome")
st_lines = set_scalar(st_lines, "enabled", "true" if ram_tel else "false")
st_lines = set_scalar(st_lines, "interval", "24h")
sec_map[stats_key] = st_lines

ensure_section("log", ["log:\n"])
sec_map["log"] = set_scalar(sec_map["log"], "enabled", "false")

# 4. tls (в схемах >= 34 ключ перенесён в http.doh.insecure_enabled)
m_sv = re.search(r"^schema_version:\s*(\d+)\b", "".join(raw_lines), re.M)
schema_ver = int(m_sv.group(1)) if m_sv else 34
if "tls" in sec_map:
    if schema_ver < 34:
        sec_map["tls"] = set_scalar(sec_map["tls"], "allow_unencrypted_doh", "true")
    else:
        sec_map["tls"] = [ln for ln in sec_map["tls"] if not re.match(r"^  allow_unencrypted_doh\s*:", ln)]
        if not any(ln.strip() and not ln.lstrip().startswith("#") for ln in sec_map["tls"][1:]):
            sec_map["tls"].append("  enabled: false\n")

# 5. dns
ensure_section("dns", ["dns:\n", "  port: 53\n"])
d_lines = sec_map["dns"]
d_lines = replace_subblock(d_lines, "bind_hosts", ["  bind_hosts:\n", "  - 127.0.0.1\n"])
if os.environ.get("GEO_PROFILE", "2") == "1":
    d_lines = replace_subblock(
        d_lines,
        "bootstrap_dns",
        ["  bootstrap_dns:\n", "  - 77.88.8.8\n", "  - 77.88.8.1\n", "  - 9.9.9.11\n", "  - 8.8.4.4\n", "  - 1.0.0.1\n"],
    )

req_proxies = ["127.0.0.1/32", "10.8.1.0/24", "10.8.2.0/24", "10.8.3.0/24", "10.9.0.0/24"]
cur_proxies = get_list_items(d_lines, "trusted_proxies")
merged_proxies = list(cur_proxies)
for p in req_proxies:
    if p not in merged_proxies:
        merged_proxies.append(p)
d_lines = replace_subblock(d_lines, "trusted_proxies", ["  trusted_proxies:\n"] + [f"  - {p}\n" for p in merged_proxies])

cur_allowed = get_list_items(d_lines, "allowed_clients")
cids_to_ensure = []
if env_cid and re.match(r"^[a-zA-Z0-9._-]+$", env_cid):
    cids_to_ensure.append(env_cid.lower())
existing_cids = extract_client_ids(sec_map["clients"]) if "clients" in sec_map else []
for v in existing_cids:
    if v.lower() not in cids_to_ensure:
        cids_to_ensure.append(v.lower())
merged_allowed = list(cur_allowed)
for x in cids_to_ensure + ["10.8.1.0/24", "10.8.2.0/24", "10.8.3.0/24", "10.9.0.0/24", "127.0.0.1"]:
    if x not in merged_allowed and x.lower() not in [m.lower() for m in merged_allowed]:
        merged_allowed.append(x)
if merged_allowed:
    d_lines = replace_subblock(
        d_lines,
        "allowed_clients",
        ["  allowed_clients:\n"] + [f'  - "{x}"\n' if ("." in x or "/" in x) else f"  - {x}\n" for x in merged_allowed],
    )

for dk, dv in {
    "upstream_mode": "parallel",
    "cache_size": os.environ.get("AGH_CACHE_SIZE_ENV", "8388608"),
    "cache_optimistic": "true",
    "enable_dnssec": "false",
    "use_http3_upstreams": "true",
    "aaaa_disabled": "true" if ipv6_off else "false",
}.items():
    d_lines = set_scalar(d_lines, dk, dv)
sec_map["dns"] = d_lines

# 6. clients.persistent
ensure_section("clients", ["clients:\n", "  runtime_sources:\n", "    whois: false\n", "    dhcp: false\n", "  persistent: []\n"])
if env_cid and re.match(r"^[a-zA-Z0-9._-]+$", env_cid):
    existing_cids_lower = [c.lower() for c in extract_client_ids(sec_map["clients"])]
    if env_cid.lower() not in existing_cids_lower:
        sp_p = _subblock_span(sec_map["clients"], "persistent")
        has_p_items = bool(
            sp_p is not None
            and any(re.match(r"^\s*-\s+", pln) for pln in sec_map["clients"][sp_p[0] + 1 : sp_p[1]])
        )
        if sp_p is None or re.match(r"^\s+persistent:\s*(?:\[\]|null|~)?\s*(?:#.*)?$", sec_map["clients"][sp_p[0]], re.I) or not has_p_items:
            sec_map["clients"] = replace_subblock(
                sec_map["clients"],
                "persistent",
                ["  persistent:\n", "  - name: Home-Router\n", "    ids:\n", f"    - {env_cid}\n", "    use_global_settings: true\n"],
            )
        else:
            p_blk = list(sec_map["clients"][sp_p[0] : sp_p[1]])
            item_ind = "  "
            for pln in p_blk[1:]:
                m_pi = re.match(r"^( +)-\s+", pln)
                if m_pi:
                    item_ind = m_pi.group(1)
                    break
            child_ind = item_ind + "  "
            p_blk.extend([
                f"{item_ind}- name: Home-Router\n",
                f"{child_ind}ids:\n",
                f"{child_ind}- {env_cid}\n",
                f"{child_ind}use_global_settings: true\n",
            ])
            sec_map["clients"] = replace_subblock(sec_map["clients"], "persistent", p_blk)

out_all = list(preamble)
for sn in sec_order:
    lines_s = sec_map[sn]
    if lines_s and not lines_s[-1].endswith("\n"):
        lines_s[-1] += "\n"
    out_all.extend(lines_s)

with os.fdopen(os.open(yaml_p + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    f.writelines(out_all)
os.replace(yaml_p + ".tmp", yaml_p)
EOF_AGH_YAML_AC
        fi
        chmod 0600 /opt/AdGuardHome/AdGuardHome.yaml 2>/dev/null || true
        rm -f /opt/AdGuardHome/data/querylog.json* /opt/AdGuardHome/data/stats.db* 2>/dev/null || true
        if [ "${AGH_RAM_TELEMETRY:-0}" != "1" ]; then
            rm -f /run/adguardhome/querylog.json* /run/adguardhome/stats.db* 2>/dev/null || true
        fi

        mkdir -p /etc/systemd/system/AdGuardHome.service.d/
        if [ "${AGH_RAM_TELEMETRY:-0}" = "1" ]; then
            cat << EOF_AGH_MOUNT > /etc/systemd/system/run-adguardhome.mount.tmp
[Unit]
Description=AdGuard Home Volatile RAM Storage (/run/adguardhome)
DefaultDependencies=no
After=local-fs.target
Before=AdGuardHome.service umount.target
Conflicts=umount.target

[Mount]
What=tmpfs
Where=/run/adguardhome
Type=tmpfs
DirectoryMode=0700
Options=mode=0700,uid=0,gid=0,nosuid,nodev,noexec,size=${AGH_TMPFS_SIZE}

[Install]
WantedBy=multi-user.target
EOF_AGH_MOUNT
            mv -f /etc/systemd/system/run-adguardhome.mount.tmp /etc/systemd/system/run-adguardhome.mount
            chmod 0644 /etc/systemd/system/run-adguardhome.mount 2>/dev/null || true
            mkdir -p /run/adguardhome
            chmod 0700 /run/adguardhome
            systemctl daemon-reload 2>/dev/null || true
            systemctl enable run-adguardhome.mount >/dev/null 2>&1 || true
            if systemctl restart run-adguardhome.mount 2>/dev/null && findmnt -n -o FSTYPE /run/adguardhome 2>/dev/null | grep -qx 'tmpfs'; then
                cat << EOF > /etc/systemd/system/AdGuardHome.service.d/10-memory.conf.tmp
[Unit]
Wants=run-adguardhome.mount
After=run-adguardhome.mount

[Service]
EOF
            else
                warn "tmpfs-монтирование /run/adguardhome недоступно в текущей среде; используется RuntimeDirectory=adguardhome."
                systemctl disable --now run-adguardhome.mount >/dev/null 2>&1 || true
                rm -f /etc/systemd/system/run-adguardhome.mount 2>/dev/null || true
                cat << EOF > /etc/systemd/system/AdGuardHome.service.d/10-memory.conf.tmp
[Service]
RuntimeDirectory=adguardhome
RuntimeDirectoryMode=0700
EOF
            fi
            cat << EOF >> /etc/systemd/system/AdGuardHome.service.d/10-memory.conf.tmp
Environment="GOMEMLIMIT=$AGH_GOMEMLIMIT"
Environment="GODEBUG=madvdontneed=1"
MemoryHigh=$AGH_MEM_HIGH
MemoryMax=$AGH_MEM_MAX
LimitNOFILE=1048576
LimitNPROC=512
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
ProtectControlGroups=true
RestrictNamespaces=true
RestrictSUIDSGID=true
LockPersonality=true
TimeoutStopSec=15s
ReadWritePaths=-/opt/AdGuardHome -/run/adguardhome
EOF
        else
            systemctl disable --now run-adguardhome.mount >/dev/null 2>&1 || true
            rm -f /etc/systemd/system/run-adguardhome.mount 2>/dev/null || true
            cat << EOF > /etc/systemd/system/AdGuardHome.service.d/10-memory.conf.tmp
[Service]
Environment="GOMEMLIMIT=$AGH_GOMEMLIMIT"
Environment="GODEBUG=madvdontneed=1"
MemoryHigh=$AGH_MEM_HIGH
MemoryMax=$AGH_MEM_MAX
LimitNOFILE=1048576
LimitNPROC=512
RuntimeDirectory=adguardhome
RuntimeDirectoryMode=0700
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
ProtectControlGroups=true
RestrictNamespaces=true
RestrictSUIDSGID=true
LockPersonality=true
TimeoutStopSec=15s
ReadWritePaths=-/opt/AdGuardHome -/run/adguardhome
EOF
        fi
        mv -f /etc/systemd/system/AdGuardHome.service.d/10-memory.conf.tmp /etc/systemd/system/AdGuardHome.service.d/10-memory.conf
        chmod 0644 /etc/systemd/system/AdGuardHome.service.d/10-memory.conf 2>/dev/null || true
        rm -f /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
        /opt/AdGuardHome/AdGuardHome -s install >/dev/null 2>&1 || true
        systemctl daemon-reload 2>/dev/null || true
        systemctl restart AdGuardHome || true

        AGH_DNS_READY=0
        for _ in {1..30}; do
            agh_dig_res=$(dig +short +time=2 +tries=1 google.com @127.0.0.1 2>/dev/null || true)
            if systemctl is-active --quiet AdGuardHome && printf '%s\n' "$agh_dig_res" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
                AGH_DNS_READY=1
                break
            fi
            sleep 1
        done

        if [ "$AGH_DNS_READY" -eq 1 ]; then
            cp -L /etc/resolv.conf /tmp/resolv.conf.agh_bak 2>/dev/null || true
            cp -a /etc/nsswitch.conf /tmp/nsswitch.conf.agh_bak 2>/dev/null || true

            systemctl stop systemd-resolved 2>/dev/null || true
            systemctl disable systemd-resolved 2>/dev/null || true
            systemctl mask systemd-resolved 2>/dev/null || true

            python3 - << 'EOF_AGH_NSS'
import os
import re

nss_path = "/etc/nsswitch.conf"
if os.path.exists(nss_path):
    with open(nss_path, "r", encoding="utf-8") as f:
        nss_lines = f.readlines()
    new_lines = []
    for line in nss_lines:
        m = re.match(r"^(\s*hosts:\s*)(.*)$", line)
        if m:
            prefix, rhs = m.group(1), m.group(2)
            tokens = rhs.split()
            filtered = []
            skip_bracket = False
            for tok in tokens:
                if skip_bracket:
                    skip_bracket = False
                    if tok.startswith("[") and tok.endswith("]"):
                        continue
                if tok == "resolve":
                    skip_bracket = True
                    continue
                filtered.append(tok)
            if "files" not in filtered:
                filtered.insert(0, "files")
            if "dns" not in filtered:
                filtered.append("dns")
            new_lines.append(f"{prefix}{' '.join(filtered)}\n")
        else:
            new_lines.append(line)
    with open(nss_path + ".tmp", "w", encoding="utf-8") as f:
        f.writelines(new_lines)
    os.chmod(nss_path + ".tmp", 0o644)
    os.replace(nss_path + ".tmp", nss_path)
EOF_AGH_NSS

            cat << 'EOF_AGH_RESOLV' > /etc/resolv.conf.tmp
nameserver 127.0.0.1
options edns0 trust-ad
EOF_AGH_RESOLV
            write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось переключить /etc/resolv.conf на 127.0.0.1."

            AGH_DIG_SYS=$(dig +short +time=3 google.com 2>/dev/null || true)
            AGH_GETENT_SYS=$(getent ahosts google.com 2>/dev/null || true)
            if printf '%s\n' "$AGH_DIG_SYS" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' && [ -n "$AGH_GETENT_SYS" ]; then
                if [ -d /etc/dhcp/dhclient-enter-hooks.d ]; then
                    cat << 'EOF_DH_NODNS' > /etc/dhcp/dhclient-enter-hooks.d/nodnsupdate.tmp
make_resolv_conf() { :; }
EOF_DH_NODNS
                    mv -f /etc/dhcp/dhclient-enter-hooks.d/nodnsupdate.tmp /etc/dhcp/dhclient-enter-hooks.d/nodnsupdate
                    chmod 0755 /etc/dhcp/dhclient-enter-hooks.d/nodnsupdate 2>/dev/null || true
                fi
                if [ -d /etc/NetworkManager/conf.d ]; then
                    cat << 'EOF_NM_NODNS' > /etc/NetworkManager/conf.d/99-local-dns.conf.tmp
[main]
dns=none
EOF_NM_NODNS
                    mv -f /etc/NetworkManager/conf.d/99-local-dns.conf.tmp /etc/NetworkManager/conf.d/99-local-dns.conf
                    chmod 0644 /etc/NetworkManager/conf.d/99-local-dns.conf 2>/dev/null || true
                fi
                ok "DNS ОС изолирован через 127.0.0.1 (systemd-resolved замаскирован, AdGuard Home Zero-Log в tmpfs)."
            else
                warn "Системный резолвинг через 127.0.0.1 не подтверждён; откат /etc/resolv.conf и /etc/nsswitch.conf."
                systemctl unmask systemd-resolved 2>/dev/null || true
                if [ -s /tmp/nsswitch.conf.agh_bak ]; then
                    mv -f /tmp/nsswitch.conf.agh_bak /etc/nsswitch.conf
                    chmod 0644 /etc/nsswitch.conf 2>/dev/null || true
                fi
                if [ -s /tmp/resolv.conf.agh_bak ]; then
                    mv -f /tmp/resolv.conf.agh_bak /etc/resolv.conf
                    chmod 0644 /etc/resolv.conf 2>/dev/null || true
                fi
                if [ -s /etc/resolv.conf ] && grep -qE '^\s*nameserver\s+127\.0\.0\.53\b' /etc/resolv.conf 2>/dev/null; then
                    systemctl enable --now systemd-resolved >/dev/null 2>&1 || true
                elif [ -s /tmp/resolv.conf.pre_geo_bak.symlink ] && grep -q 'systemd/resolve' /tmp/resolv.conf.pre_geo_bak.symlink 2>/dev/null; then
                    systemctl enable --now systemd-resolved >/dev/null 2>&1 || true
                fi
            fi
            rm -f /tmp/resolv.conf.agh_bak /tmp/nsswitch.conf.agh_bak
        else
            warn "AdGuard Home не ответил на 127.0.0.1:53 за 30с; /etc/resolv.conf оставлен на внешнем DNS."
        fi

        mkdir -p /etc/myprivatecloud
        chmod 0700 /etc/myprivatecloud
        AGH_USER_ENV="$AGH_USER" AGH_PASS_ENV="$AGH_PASS" AGH_DOMAIN_ENV="$AGH_DOMAIN" \
        python3 - << 'EOF_SSO_AGH'
import json, os
data = {
    "user": os.environ.get("AGH_USER_ENV", "admin"),
    "pass": os.environ.get("AGH_PASS_ENV", ""),
    "domain": os.environ.get("AGH_DOMAIN_ENV", "")
}
tmp_p = "/etc/myprivatecloud/sso_agh.json.tmp"
with os.fdopen(os.open(tmp_p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
os.replace(tmp_p, "/etc/myprivatecloud/sso_agh.json")
EOF_SSO_AGH

        ok "AdGuard Home DoH активен на 127.0.0.1:53."
    fi
fi
if [ "${ENABLE_AGH:-0}" -eq 0 ]; then
    if systemctl list-unit-files AdGuardHome.service >/dev/null 2>&1 || systemctl is-active --quiet AdGuardHome 2>/dev/null; then
        systemctl stop AdGuardHome 2>/dev/null || true
        systemctl disable AdGuardHome 2>/dev/null || true
    fi
    if systemctl list-unit-files run-adguardhome.mount >/dev/null 2>&1; then
        systemctl disable --now run-adguardhome.mount >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/run-adguardhome.mount 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
    fi
    if [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
        mv -f /opt/AdGuardHome/AdGuardHome.yaml /opt/AdGuardHome/AdGuardHome.yaml.disabled.bak 2>/dev/null || true
        chmod 0600 /opt/AdGuardHome/AdGuardHome.yaml.disabled.bak 2>/dev/null || true
    fi
    rm -f /etc/myprivatecloud/sso_agh.json 2>/dev/null || true
    if [ -s /tmp/resolv.conf.pre_geo_bak.symlink ] && systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        restore_resolv_backup
        ok "Исходный симлинк /etc/resolv.conf (systemd-resolved) восстановлен (AdGuard Home отключён)."
    elif [ -s /tmp/resolv.conf.pre_geo_bak ] && { ! grep -qE '^\s*nameserver\s+127\.0\.0\.(1|53)\b' /tmp/resolv.conf.pre_geo_bak 2>/dev/null || systemctl is-active --quiet systemd-resolved 2>/dev/null; }; then
        restore_resolv_backup
        ok "Исходный /etc/resolv.conf восстановлен (AdGuard Home отключён)."
    elif [ -e /etc/resolv.conf ] && grep -qE '^\s*nameserver\s+127\.0\.0\.(1|53)\b' /etc/resolv.conf 2>/dev/null; then
        rm -f /etc/dhcp/dhclient-enter-hooks.d/nodnsupdate /etc/NetworkManager/conf.d/99-local-dns.conf /etc/systemd/resolved.conf.d/adguard-disable-stub.conf 2>/dev/null || true
        systemctl unmask systemd-resolved 2>/dev/null || true
        if [ "${GEO_PROFILE:-2}" = "1" ]; then
            printf 'nameserver 77.88.8.8\nnameserver 77.88.8.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf.tmp
        else
            printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 9.9.9.9\n' > /etc/resolv.conf.tmp
        fi
        write_resolv_conf_safe /etc/resolv.conf.tmp || warn "Не удалось переключить /etc/resolv.conf с 127.0.0.1."
        warn "AdGuard Home отключён: /etc/resolv.conf переведён на внешние DNS во избежание потери резолвинга."
    fi
fi

mkdir -p /etc/myprivatecloud
chmod 0700 /etc/myprivatecloud
if [ ! -s /etc/myprivatecloud/sso.key ]; then
    (umask 077 && openssl rand -hex 32 | tr -d '\n' > /etc/myprivatecloud/sso.key.tmp)
    chmod 0600 /etc/myprivatecloud/sso.key.tmp
    mv -f /etc/myprivatecloud/sso.key.tmp /etc/myprivatecloud/sso.key
fi

# =============================================================
#  ВЕБ-МАСКИРОВКА (My Private Cloud Decoy Shield v3.18 - CSP Compliant)
# =============================================================
log "Генерация веб-маскировки (My Private Cloud Decoy Shield v3.18)..."

mkdir -p /var/www/steal
chmod 755 /var/www/steal
python3 - << 'EOF_FAV_GEN'
import os, secrets

def mk_svg(lbl: str) -> str:
    uid = secrets.token_hex(6)
    return f"""<svg viewBox="0 0 100 100" width="100" height="100" xmlns="http://www.w3.org/2000/svg" data-v="{lbl}-{uid}">
    <clipPath id="circleMask"><circle cx="50" cy="50" r="48"/></clipPath>
    <g clip-path="url(#circleMask)">
        <rect x="0" y="0" width="100" height="100" fill="#008dd5"/>
        <polygon points="50,-8 100,21 100,79 50,108 0,79 0,21" fill="#ffffff"/>
        <polygon points="50,6.7 87.5,28.35 87.5,71.65 50,93.3 12.5,71.65 12.5,28.35" fill="#66a88f"/>
        <polygon points="50,28.35 68.75,39.17 68.75,60.83 50,71.65 31.25,60.83 31.25,39.17" fill="#e7ab21"/>
        <g stroke="#000000" stroke-width="4" stroke-linecap="round">
            <line x1="-10" y1="6.7" x2="110" y2="6.7"/>
            <line x1="-10" y1="28.35" x2="110" y2="28.35"/>
            <line x1="-10" y1="50" x2="110" y2="50"/>
            <line x1="-10" y1="71.65" x2="110" y2="71.65"/>
            <line x1="-10" y1="93.3" x2="110" y2="93.3"/>
            <line x1="15.36" y1="-10" x2="84.64" y2="110"/>
            <line x1="40.36" y1="-10" x2="109.64" y2="110"/>
            <line x1="-9.64" y1="-10" x2="59.64" y2="110"/>
            <line x1="84.64" y1="-10" x2="15.36" y2="110"/>
            <line x1="109.64" y1="-10" x2="40.36" y2="110"/>
            <line x1="59.64" y1="-10" x2="-9.64" y2="110"/>
        </g>
    </g>
    <circle cx="50" cy="50" r="48" fill="none" stroke="#000000" stroke-width="5"/>
</svg>
"""

for p, lbl in (("/var/www/html/assets/img/favicon.svg", "main"),):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p + ".tmp", "w", encoding="utf-8") as f:
        f.write(mk_svg(lbl))
    os.chmod(p + ".tmp", 0o644)
    os.replace(p + ".tmp", p)
EOF_FAV_GEN
_decoy_force=0
[ "${INSTALL_MODE:-1}" = "1" ] && _decoy_force=1
generate_decoy_site "node" "/var/www/node" "${NODE_DOMAIN:-$PRIMARY_DOMAIN}" "$NGINX_USER" "$_decoy_force"
generate_decoy_site "steal" "/var/www/steal" "default" "$NGINX_USER" "$_decoy_force"
chmod 0644 /var/www/html/assets/img/favicon.svg 2>/dev/null || true

ln -sf /var/www/html/assets/img/favicon.svg /var/www/html/favicon.svg
ln -sf /var/www/html/assets/img/favicon.svg /var/www/html/favicon.ico

cat << 'EOF' > /var/www/html/robots.txt.tmp
User-agent: *
Disallow: /api/
Allow: /
EOF
mv -f /var/www/html/robots.txt.tmp /var/www/html/robots.txt
chmod 0644 /var/www/html/robots.txt 2>/dev/null || true



cat << 'EOF' > /var/www/html/assets/css/myprivatecloud.css.tmp
:root {
    --bg: #131314;
    --surface: #1e1f20;
    --surface-card: #1e1f20;
    --border: rgba(255, 255, 255, 0.08);
    --accent: #a8c7fa;
    --text: #e3e3e3;
    --text-muted: #9aa0a6;
    --success: #81c995;
}
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body { height: 100%; }
body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Google Sans", sans-serif;
    background-color: var(--bg);
    background-image: radial-gradient(circle at 50% -10%, rgba(66, 133, 244, 0.18) 0%, rgba(155, 114, 207, 0.1) 40%, transparent 80%);
    color: var(--text); line-height: 1.6; overflow-x: hidden;
    min-height: 100vh; min-height: 100dvh; display: flex; flex-direction: column;
}
main { flex: 1 0 auto; display: flex; flex-direction: column; justify-content: center; align-items: center; width: 100%; }
header {
    display: flex; justify-content: space-between; align-items: center; padding: 18px 6%;
    border-bottom: 1px solid var(--border); backdrop-filter: blur(20px);
    position: sticky; top: 0; z-index: 50; background: rgba(19, 19, 20, 0.85);
}
.logo { font-size: 20px; font-weight: 500; display: flex; align-items: center; gap: 10px; color: #fff; letter-spacing: -0.5px; }
.header-actions { display: inline-flex; align-items: center; gap: 12px; }
.btn-header-auth {
    padding: 7px 18px; font-size: 13px; font-weight: 500; border-radius: 999px;
    background: var(--surface-card); border: 1px solid var(--border); color: var(--text);
    cursor: pointer; transition: all 0.2s cubic-bezier(0.4, 0, 0.2, 1);
    display: inline-flex; align-items: center; justify-content: center; user-select: none;
}
.btn-header-auth:hover { border-color: rgba(168, 199, 250, 0.4); background: #242628; transform: translateY(-1px); }
.btn-header-auth:active { transform: translateY(0); }
.hero { text-align: center; padding: 60px 20px; max-width: 900px; margin: 0 auto; width: 100%; }
.hero h1 {
    font-size: clamp(32px, 4.5vw, 48px); font-weight: 600; line-height: 1.25; margin-bottom: 24px;
    letter-spacing: -0.8px; color: #e3e3e3;
}
.btn {
    background: var(--surface-card); border: 1px solid var(--border); color: var(--text);
    padding: 12px 32px; border-radius: 999px; font-size: 15px; font-weight: 500; cursor: pointer;
    transition: all 0.25s cubic-bezier(0.4, 0, 0.2, 1);
    display: inline-flex; align-items: center; justify-content: center; gap: 8px;
    box-shadow: 0 4px 14px rgba(0, 0, 0, 0.2); user-select: none;
}
.btn:hover { transform: translateY(-1px); border-color: rgba(168, 199, 250, 0.4); background: #242628; box-shadow: 0 6px 20px rgba(0, 0, 0, 0.4); }
.btn:active { transform: translateY(0); }
.btn-outline { background: var(--surface-card); border: 1px solid var(--border); color: var(--text); box-shadow: none; }
.modal-overlay {
    position: fixed; top: 0; left: 0; right: 0; bottom: 0; background: rgba(5, 7, 10, 0.85);
    backdrop-filter: blur(16px); display: flex; align-items: center; justify-content: center;
    padding: 20px; z-index: 100; opacity: 0; visibility: hidden; transition: all 0.3s ease;
}
.modal-overlay.active { opacity: 1; visibility: visible; }
.modal-card {
    background: var(--surface); border: 1px solid rgba(255, 255, 255, 0.12); border-radius: 28px;
    width: 100%; max-width: 620px; padding: 36px 32px; box-shadow: 0 25px 50px -12px rgba(0, 0, 0, 0.7);
    transform: translateY(20px); transition: transform 0.3s ease;
}
.modal-overlay.active .modal-card { transform: translateY(0); }
.modal-header { display: flex; justify-content: space-between; align-items: flex-start; margin-bottom: 20px; }
.modal-header h2 { font-size: 21px; font-weight: 500; color: #fff; }
.modal-header p { font-size: 13px; color: var(--text-muted); margin-top: 4px; }
.modal-close { background: transparent; border: none; color: var(--text-muted); cursor: pointer; padding: 4px; display: flex; }
.modal-close:hover { color: #fff; }
.form-group { margin-bottom: 18px; text-align: left; }
.form-group label { display: block; font-size: 13px; font-weight: 500; color: #c4c7c5; margin-bottom: 6px; }
.form-control {
    width: 100%; padding: 13px 16px; background: #131314; border: 1px solid var(--border);
    border-radius: 14px; color: #fff; font-size: 14px; outline: none; transition: all 0.2s ease;
}
.form-control:focus { border-color: var(--accent); box-shadow: 0 0 0 3px rgba(168, 199, 250, 0.2); }
.btn:focus-visible, .btn-header-auth:focus-visible, .modal-close:focus-visible, .hub-card:focus-visible, .form-control:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
.alert-box {
    background: rgba(239, 68, 68, 0.12); border: 1px solid rgba(239, 68, 68, 0.3); color: #fca5a5;
    padding: 12px 14px; border-radius: 12px; font-size: 13px; margin-bottom: 20px; display: none; align-items: center; gap: 10px;
}
.spinner { display: inline-block; vertical-align: middle; width: 18px; height: 18px; border: 2px solid rgba(255, 255, 255, 0.3); border-top: 2px solid #fff; border-radius: 50%; animation: spin 0.8s linear infinite; }
.toast-hud {
    position: fixed; bottom: 30px; right: 30px; background: #1e1f20; border: 1px solid rgba(168, 199, 250, 0.3);
    border-radius: 16px; padding: 16px 20px; box-shadow: 0 10px 30px rgba(0, 0, 0, 0.6);
    display: flex; align-items: flex-start; gap: 14px; z-index: 200; max-width: 380px;
    transform: translateY(100px); opacity: 0; visibility: hidden; transition: all 0.3s ease;
}
.toast-hud.active { transform: translateY(0); opacity: 1; visibility: visible; }
.toast-icon { flex-shrink: 0; color: var(--success); margin-top: 2px; }
.toast-title { font-size: 14px; font-weight: 500; color: #fff; margin-bottom: 4px; }
.toast-desc { font-size: 12px; color: var(--text-muted); line-height: 1.4; }
.hub-grid { display: flex; flex-direction: column; gap: 14px; margin-top: 10px; }
.hub-card {
    background: #171819; border: 1px solid var(--border); border-radius: 18px; padding: 18px;
    display: flex; justify-content: space-between; align-items: center; cursor: pointer;
    transition: all 0.2s ease; text-decoration: none; color: inherit;
}
.hub-card:hover { background: #222325; border-color: rgba(168, 199, 250, 0.4); transform: translateY(-2px); }
.hub-info h4 { font-size: 15px; font-weight: 500; color: #fff; margin-bottom: 4px; }
.hub-info p { font-size: 13px; color: var(--text-muted); margin: 0; }
.hub-arrow { color: var(--accent); font-size: 18px; font-weight: 500; }
.storage-table { width: 100%; border-collapse: collapse; margin-top: 14px; font-size: 13px; }
.storage-table th { text-align: left; padding: 8px 10px; border-bottom: 1px solid var(--border); color: var(--text-muted); font-weight: 500; }
.storage-table td { padding: 10px 10px; border-bottom: 1px solid rgba(255,255,255,0.04); }
.status-pill { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 6px; }
.status-pill.online { background: var(--success); box-shadow: 0 0 6px var(--success); }
.status-pill.offline { background: var(--text-muted); }
.hub-loading { text-align: center; padding: 30px; }
.spinner-center { display: block; margin: 0 auto 10px; }
.actions-cell { white-space: nowrap; text-align: right; }
.actions-group { display: inline-flex; align-items: center; gap: 5px; }
.btn-mini { padding: 4px 10px; font-size: 11px; }
.hub-toolbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 14px; }
.btn-toolbar { padding: 6px 14px; font-size: 12px; }
.hub-meta-box { background: #131314; border: 1px solid var(--border); border-radius: 14px; padding: 12px; font-size: 12px; margin-bottom: 12px; }
.text-success { color: var(--success); }
.peers-table-container { max-height: 240px; overflow-y: auto; }
.peers-empty-td { text-align: center; color: var(--text-muted); padding: 20px; }
footer { margin-top: auto; width: 100%; text-align: center; padding: 24px 20px; color: var(--text-muted); font-size: 13px; border-top: 1px solid var(--border); flex-shrink: 0; }
.qr-modal-overlay { z-index: 150; }
.qr-modal-card { max-width: 440px; text-align: center; }
.qr-display-container { display: flex; justify-content: center; align-items: center; margin: 12px 0 6px; }
.qr-card-inner-large {
    display: inline-flex; flex-direction: column; align-items: center; background: #ffffff;
    border: 1px solid rgba(168, 199, 250, 0.25); border-radius: 24px; padding: 22px;
    box-shadow: 0 16px 40px rgba(0, 0, 0, 0.65);
}
.qr-img-large { width: clamp(260px, 70vw, 320px); height: clamp(260px, 70vw, 320px); display: block; border-radius: 12px; }
.qr-hint-large { margin-top: 14px; font-size: 13px; font-weight: 600; color: #1e1f20; }
.btn-qr-modal-close { width: 100%; height: 46px; margin-top: 18px; }
.dialog-overlay { z-index: 160; }
.dialog-card { max-width: 420px; }
.dialog-actions { display: flex; gap: 10px; justify-content: flex-end; margin-top: 20px; }
.btn-full-width-46 { width: 100%; height: 46px; margin-top: 10px; }
@keyframes spin { 100% { transform: rotate(360deg); } }
EOF
mv -f /var/www/html/assets/css/myprivatecloud.css.tmp /var/www/html/assets/css/myprivatecloud.css
chmod 0644 /var/www/html/assets/css/myprivatecloud.css 2>/dev/null || true

DECOY_LANG="en"
if [ "${GEO_PROFILE:-2}" = "1" ]; then
    DECOY_LANG="ru"
fi

cat << 'EOF' > /var/www/html/assets/js/myprivatecloud.js.tmp
"use strict";

const I18N = {
    ru: {
        doc_title: "My Private Cloud",
        hero_h1: "Облачная инфраструктура распределения данных",
        btn_auth: "Авторизация",
        modal_auth_title: "Авторизация в кластере",
        modal_auth_desc: "Введите учётные данные для доступа к консоли управления",
        auth_user_label: "Идентификатор узла / Email",
        auth_user_ph: "admin@privatecloud.internal",
        auth_key_label: "API Token / Ключ",
        btn_submit_auth: "Подключиться к кластеру",
        hub_title: "Консоль управления хранилищем",
        hub_desc: "Контроллер узлов и репликации данных S3",
        hub_xui_title: "Репликация объектов и буферизация",
        hub_xui_desc: "Распределенный шлюз данных S3 & Zero-Copy I/O",
        hub_agh_title: "Служба каталогов метаданных",
        hub_agh_desc: "Распределенный реестр метаданных объектов с контролем целостности",
        hub_node_title: "Кластерный транспорт узлов хранения",
        hub_node_desc: "Транспортная шина блочной синхронизации кластера",
        node_syncing: "Синхронизация с узлами хранения...",
        node_back_hub: "← Назад в консоль",
        node_new_client: "+ Подключить ноду",
        node_meta: "Подсистема: <strong class=\"text-success\">Distributed Block Storage Fabric</strong> | Кластер синхронизации",
        th_client: "Узел кластера",
        th_ip: "Адрес ноды",
        th_traffic: "Объем I/O",
        th_actions: "Действия",
        peers_empty: "Нет подключенных узлов в пуле хранилища",
        btn_close: "Закрыть",
        btn_cancel: "Отмена",
        btn_create: "Подключить",
        btn_delete: "Отозвать",
        btn_token: "Токен",
        btn_key: ".conf",
        qr_modal_title: "Токен синхронизации узла",
        qr_modal_desc: "Считайте токен узла доверенным клиентом",
        qr_modal_hint: "Считайте в доверенном клиенте",
        add_peer_title: "Регистрация нового узла",
        add_peer_desc: "Добавление узла в пул блочного хранилища",
        add_peer_name_label: "Идентификатор ноды (латиница)",
        del_peer_title: "Подтверждение отключения",
        del_peer_desc: "Отозвать ключ и отключить узел от шины данных?",
        toast_auth_ok_title: "Авторизация успешна",
        toast_auth_ok_desc: "Сессия подтверждена. Добро пожаловать в консоль хранилища.",
        toast_err_conn: "Ошибка защищенного соединения с контроллером кластера.",
        toast_err_unauth: "Недействительный токен кластера или ключ авторизации узла.",
        toast_err_429: "Слишком много попыток входа. Повторите позже.",
        btn_logout: "Выйти из сессии",
        toast_node_attached: "Нода подключена: "
    },
    en: {
        doc_title: "My Private Cloud",
        hero_h1: "Distributed Cloud Data Infrastructure",
        btn_auth: "Authorization",
        modal_auth_title: "Cluster Authorization",
        modal_auth_desc: "Enter node credentials to access management console",
        auth_user_label: "Node Identifier / Email",
        auth_user_ph: "admin@privatecloud.internal",
        auth_key_label: "API Token / Key",
        btn_submit_auth: "Connect to Cluster",
        hub_title: "Storage Management Console",
        hub_desc: "S3 Storage Node & Replication Gateway",
        hub_xui_title: "Object Store Replication & Edge Cache",
        hub_xui_desc: "Distributed S3 Data Plane & Zero-Copy I/O",
        hub_agh_title: "Metadata Directory Service",
        hub_agh_desc: "Distributed Object Catalog & Integrity Verification",
        hub_node_title: "Cluster Interconnect & Node Mesh",
        hub_node_desc: "Dedicated Storage Node Fabric & Block Transport",
        node_syncing: "Synchronizing storage nodes...",
        node_back_hub: "← Back to Console",
        node_new_client: "+ Attach Storage Node",
        node_meta: "Subsystem: <strong class=\"text-success\">Distributed Block Storage Fabric</strong> | Sync Cluster",
        th_client: "Storage Node",
        th_ip: "Node Address",
        th_traffic: "I/O Volume",
        th_actions: "Actions",
        peers_empty: "No active nodes in storage pool",
        btn_close: "Close",
        btn_cancel: "Cancel",
        btn_create: "Attach",
        btn_delete: "Revoke",
        btn_token: "Token",
        btn_key: ".conf",
        qr_modal_title: "Node Sync Token",
        qr_modal_desc: "Scan sync token in trusted client",
        qr_modal_hint: "Scan in trusted client",
        add_peer_title: "Register Storage Node",
        add_peer_desc: "Attach node to block storage pool",
        add_peer_name_label: "Node Identifier (Latin)",
        del_peer_title: "Detach Confirmation",
        del_peer_desc: "Revoke key and detach node from data fabric?",
        toast_auth_ok_title: "Authorization Successful",
        toast_auth_ok_desc: "Session verified. Welcome to storage console.",
        toast_err_conn: "Secure connection error to cluster controller.",
        toast_err_unauth: "Invalid cluster token or node authorization key.",
        toast_err_429: "Too many authorization attempts. Please retry later.",
        btn_logout: "Sign Out",
        toast_node_attached: "Node attached: "
    }
};

const activeLang = document.documentElement.lang === "ru" ? "ru" : "en";

function applyLanguage() {
    const dict = I18N[activeLang] || I18N.en;
    document.querySelectorAll("[data-i18n]").forEach(node => {
        const key = node.dataset.i18n;
        if (dict && dict[key]) {
            if (node.tagName === "INPUT" || node.tagName === "TEXTAREA") {
                node.placeholder = dict[key];
            } else {
                node.textContent = dict[key];
            }
        }
    });
}

function escapeHtml(str) {
    return String(str ?? "").replace(/[&<>"']/g, ch => ({
        "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
    }[ch]));
}

let toastTimer = null;
function showToast(title, desc) {
    const toast = document.getElementById("toastHud");
    if (!toast) return;
    document.getElementById("toastTitle").innerText = title;
    document.getElementById("toastDesc").innerText = desc;
    toast.classList.add("active");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { toast.classList.remove("active"); }, 4500);
}

let lastAuthTrigger = null;
let lastDialogTrigger = null;

function restoreFocus(el) {
    if (el && typeof el.focus === "function" && document.contains(el)) {
        el.focus();
    }
}

function openAuthModal(title) {
    const dict = I18N[activeLang] || I18N.en;
    const modalTitle = document.getElementById("modalTitle");
    const modalDesc = document.getElementById("modalDesc");
    const errAlert = document.getElementById("errorAlert");
    const authModal = document.getElementById("authModal");
    const formEl = document.getElementById("authForm");
    const hubEl = document.getElementById("hubContainer");
    if (!authModal) return;
    if (document.activeElement instanceof HTMLElement) {
        lastAuthTrigger = document.activeElement;
    }
    if (errAlert) errAlert.style.display = "none";
    if (authenticatedSession && authenticatedSession.services) {
        renderAdminHub(authenticatedSession.services);
        authModal.classList.add("active");
        return;
    }
    if (formEl) formEl.style.display = "";
    if (hubEl) hubEl.style.display = "none";
    if (modalTitle) modalTitle.innerText = title || dict.modal_auth_title;
    if (modalDesc) modalDesc.innerText = dict.modal_auth_desc;
    authModal.classList.add("active");
    setTimeout(() => { document.getElementById("cloudUser")?.focus(); }, 100);
}

function closeAuthModal() {
    const m = document.getElementById("authModal");
    if (m && m.classList.contains("active")) {
        m.classList.remove("active");
        restoreFocus(lastAuthTrigger);
        lastAuthTrigger = null;
    }
}

async function logoutAdminHub() {
    if (authenticatedSession && authenticatedSession.token) {
        try {
            await fetch("/api/v1/myprivatecloud/logout", {
                method: "POST",
                headers: { "Authorization": "Bearer " + authenticatedSession.token }
            });
        } catch (e) {}
    }
    authenticatedSession = null;
    currentNodePeers = [];
    const btn = document.getElementById("submitBtn");
    const dict = I18N[activeLang] || I18N.en;
    if (btn) { btn.disabled = false; btn.innerHTML = dict.btn_submit_auth; }
    const keyInput = document.getElementById("cloudKey");
    if (keyInput) keyInput.value = "";
    const hubEl = document.getElementById("hubContainer");
    if (hubEl) { hubEl.innerHTML = ""; hubEl.style.display = "none"; }
    const formEl = document.getElementById("authForm");
    if (formEl) formEl.style.display = "";
    const modalTitle = document.getElementById("modalTitle");
    const modalDesc = document.getElementById("modalDesc");
    if (modalTitle) modalTitle.innerText = dict.modal_auth_title;
    if (modalDesc) modalDesc.innerText = dict.modal_auth_desc;
    closeAuthModal();
}

let authenticatedSession = null;
let currentNodePeers = [];

function renderAdminHub(services) {
    const modalTitle = document.getElementById("modalTitle");
    const modalDesc = document.getElementById("modalDesc");
    const modalBody = document.querySelector("#authModal .modal-card");
    if (!modalBody) return;

    const dict = I18N[activeLang] || I18N.en;
    if (modalTitle) modalTitle.innerText = dict.hub_title;
    if (modalDesc) modalDesc.innerText = dict.hub_desc;

    let aghCard = "";
    if (services.agh_enabled) {
        aghCard = `
            <div class="hub-card" role="button" tabindex="0" data-action="open-agh">
                <div class="hub-info">
                    <h4>${dict.hub_agh_title}</h4>
                    <p>${dict.hub_agh_desc}</p>
                </div>
                <div class="hub-arrow">&rarr;</div>
            </div>
        `;
    }

    let nodeCard = "";
    if (services.nodes_enabled) {
        nodeCard = `
            <div class="hub-card" role="button" tabindex="0" data-action="open-nodes">
                <div class="hub-info">
                    <h4>${dict.hub_node_title}</h4>
                    <p>${dict.hub_node_desc}</p>
                </div>
                <div class="hub-arrow">&rarr;</div>
            </div>
        `;
    }

    const formElement = document.getElementById("authForm");
    if (formElement) formElement.style.display = "none";
    const errBox = document.getElementById("errorAlert");
    if (errBox) errBox.style.display = "none";

    let hubContainer = document.getElementById("hubContainer");
    if (!hubContainer) {
        hubContainer = document.createElement("div");
        hubContainer.id = "hubContainer";
        modalBody.appendChild(hubContainer);
    }

    hubContainer.style.display = "";
    hubContainer.innerHTML = `
        <div class="hub-grid">
            <a href="${escapeHtml(services.panel_url)}" target="_blank" rel="noopener noreferrer" class="hub-card">
                <div class="hub-info">
                    <h4>${dict.hub_xui_title}</h4>
                    <p>${dict.hub_xui_desc}</p>
                </div>
                <div class="hub-arrow">&rarr;</div>
            </a>
            ${nodeCard}
            ${aghCard}
        </div>
        <div class="dialog-actions">
            <button type="button" class="btn btn-outline btn-toolbar" data-action="logout-hub">${dict.btn_logout}</button>
        </div>
    `;
}

async function openNodeManager() {
    const hubContainer = document.getElementById("hubContainer");
    if (!hubContainer || !authenticatedSession) return;

    const dict = I18N[activeLang] || I18N.en;
    hubContainer.innerHTML = `<div class="hub-loading"><div class="spinner spinner-center"></div>${dict.node_syncing}</div>`;

    try {
        const res = await fetch("/api/v1/myprivatecloud/storage/nodes", {
            headers: { "Authorization": "Bearer " + authenticatedSession.token }
        });
        if (!res.ok) throw new Error("HTTP " + res.status);
        const data = await res.json();
        currentNodePeers = data.peers || [];

        let rows = "";
        currentNodePeers.forEach(p => {
            const statusClass = p.is_online ? "online" : "offline";
            const safeName = escapeHtml(p.name);
            const safeIp = escapeHtml(p.ip);
            const safeRx = escapeHtml(p.rx);
            const safeTx = escapeHtml(p.tx);
            const safeKey = escapeHtml(p.public_key);
            rows += `
                <tr>
                    <td><span class="status-pill ${statusClass}"></span><strong>${safeName}</strong></td>
                    <td>${safeIp}</td>
                    <td>&darr; ${safeRx} / &uarr; ${safeTx}</td>
                    <td class="actions-cell">
                        <div class="actions-group">
                            <button type="button" class="btn btn-mini" data-action="show-qr" data-key="${safeKey}">${dict.btn_token}</button>
                            <button type="button" class="btn btn-mini" data-action="download-conf" data-key="${safeKey}">${dict.btn_key}</button>
                            <button type="button" class="btn btn-mini" data-action="remove-peer" data-key="${safeKey}" aria-label="${dict.btn_delete}">&times;</button>
                        </div>
                    </td>
                </tr>
            `;
        });

        hubContainer.innerHTML = `
            <div class="hub-toolbar">
                <button type="button" class="btn btn-outline btn-toolbar" data-action="back-to-hub">${dict.node_back_hub}</button>
                <button type="button" class="btn btn-toolbar" data-action="add-peer">${dict.node_new_client}</button>
            </div>
            <div class="hub-meta-box">
                ${dict.node_meta}
            </div>

            <div class="peers-table-container">
                <table class="storage-table">
                    <thead>
                        <tr><th>${dict.th_client}</th><th>${dict.th_ip}</th><th>${dict.th_traffic}</th><th>${dict.th_actions}</th></tr>
                    </thead>
                    <tbody>${rows || `<tr><td colspan="4" class="peers-empty-td">${dict.peers_empty}</td></tr>`}</tbody>
                </table>
            </div>
        `;
    } catch(err) {
        const errMsg = escapeHtml(err?.message || dict.toast_err_conn);
        hubContainer.innerHTML = `
            <div class="hub-toolbar">
                <button type="button" class="btn btn-outline btn-toolbar" data-action="back-to-hub">${dict.node_back_hub}</button>
            </div>
            <div class="hub-meta-box">${errMsg}</div>
        `;
        showToast(dict.toast_err_conn, err?.message || "");
    }
}

function promptAddPeer() {
    let nextNum = 1;
    if (currentNodePeers && currentNodePeers.length > 0) {
        const nums = currentNodePeers
            .map(p => {
                const m = p.name.match(/^Node-(\d+)$/i);
                return m ? parseInt(m[1], 10) : 0;
            })
            .filter(n => n > 0);
        if (nums.length > 0) {
            nextNum = Math.max(...nums) + 1;
        }
    }
    const dialog = document.getElementById("addPeerDialog");
    const nameInput = document.getElementById("newPeerName");
    if (dialog && nameInput) {
        if (document.activeElement instanceof HTMLElement) lastDialogTrigger = document.activeElement;
        nameInput.value = "Node-" + nextNum;
        dialog.classList.add("active");
        setTimeout(() => { nameInput.focus(); }, 100);
    }
}

async function confirmAddPeerAction() {
    const dialog = document.getElementById("addPeerDialog");
    const nameInput = document.getElementById("newPeerName");
    const name = nameInput ? nameInput.value.trim() : "";
    if (!name || !authenticatedSession) return;
    if (dialog) dialog.classList.remove("active");

    try {
        const res = await fetch("/api/v1/myprivatecloud/storage/node/add", {
            method: "POST",
            headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer " + authenticatedSession.token
            },
            body: JSON.stringify({ name: name })
        });
        if (!res.ok) {
            const errD = await res.json().catch(() => ({}));
            throw new Error(errD.detail || ("HTTP " + res.status));
        }
        const result = await res.json();
        if (result.status === "ok") {
            showToast("OK", (I18N[activeLang] || I18N.en).toast_node_attached + name);
            openNodeManager();
        }
    } catch(e) {
        showToast("Error", e?.message || (I18N[activeLang] || I18N.en).toast_err_conn);
    }
}

async function showQr(pubKey, clientName) {
    const modal = document.getElementById("qrModal");
    const img = document.getElementById("qrModalImg");
    const title = document.getElementById("qrClientTitle");
    if (!modal || !img || !authenticatedSession) return;
    if (document.activeElement instanceof HTMLElement) lastDialogTrigger = document.activeElement;
    if (title) title.innerText = clientName || (I18N[activeLang] || I18N.en).qr_modal_title;

    try {
        const res = await fetch("/api/v1/myprivatecloud/storage/node/token?key=" + encodeURIComponent(pubKey), {
            headers: { "Authorization": "Bearer " + authenticatedSession.token }
        });
        if (!res.ok) {
            let detail = "HTTP " + res.status;
            try {
                const errJson = await res.json();
                if (errJson?.detail) detail = errJson.detail;
            } catch (_) {}
            throw new Error(detail);
        }
        const blob = await res.blob();
        if (img.dataset.blobUrl) {
            URL.revokeObjectURL(img.dataset.blobUrl);
        }
        const blobUrl = URL.createObjectURL(blob);
        img.dataset.blobUrl = blobUrl;
        img.src = blobUrl;
        modal.classList.add("active");
        setTimeout(() => { document.getElementById("qrModalClose")?.focus(); }, 50);
    } catch(err) {
        showToast("Error", err?.message || (I18N[activeLang] || I18N.en).toast_err_conn);
    }
}

function closeQrModal() {
    const modal = document.getElementById("qrModal");
    const img = document.getElementById("qrModalImg");
    if (img && img.dataset.blobUrl) {
        URL.revokeObjectURL(img.dataset.blobUrl);
        delete img.dataset.blobUrl;
        img.src = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";
    }
    if (modal && modal.classList.contains("active")) {
        modal.classList.remove("active");
        restoreFocus(lastDialogTrigger);
        lastDialogTrigger = null;
    }
}

async function downloadNodeKey(publicKey) {
    if (!authenticatedSession) return;
    try {
        const res = await fetch(`/api/v1/myprivatecloud/storage/node/key?key=${encodeURIComponent(publicKey)}`, {
            headers: { "Authorization": "Bearer " + authenticatedSession.token }
        });
        if (!res.ok) {
            let detail = "HTTP " + res.status;
            try {
                const errJson = await res.json();
                if (errJson?.detail) detail = errJson.detail;
            } catch (_) {}
            throw new Error(detail);
        }
        const confText = await res.text();
        const blob = new Blob([confText], { type: "text/plain" });
        const dlUrl = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = dlUrl;
        const safeSlug = String(publicKey || "").replace(/[^A-Za-z0-9_-]/g, "").substring(0, 6) || "peer";
        a.download = `awg0-${safeSlug}.conf`;
        document.body.appendChild(a);
        a.click();
        a.remove();
        setTimeout(() => URL.revokeObjectURL(dlUrl), 1000);
    } catch(e) {
        showToast("Error", e?.message || (I18N[activeLang] || I18N.en).toast_err_conn);
    }
}

let pendingDeleteKey = null;
function removeNodePeer(publicKey) {
    pendingDeleteKey = publicKey;
    const dialog = document.getElementById("confirmDeleteDialog");
    if (dialog) {
        if (document.activeElement instanceof HTMLElement) lastDialogTrigger = document.activeElement;
        dialog.classList.add("active");
    }
}

async function confirmDeletePeerAction() {
    const dialog = document.getElementById("confirmDeleteDialog");
    if (dialog) dialog.classList.remove("active");
    if (!pendingDeleteKey || !authenticatedSession) return;

    try {
        const res = await fetch("/api/v1/myprivatecloud/storage/node/remove", {
            method: "POST",
            headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer " + authenticatedSession.token
            },
            body: JSON.stringify({ public_key: pendingDeleteKey })
        });
        if (!res.ok) throw new Error("HTTP " + res.status);
        openNodeManager();
    } catch(e) {
        showToast("Error", e?.message || (I18N[activeLang] || I18N.en).toast_err_conn);
    } finally {
        pendingDeleteKey = null;
    }
}

async function handleCloudAuth(e) {
    e.preventDefault();
    const dict = I18N[activeLang] || I18N.en;
    const btn = document.getElementById("submitBtn");
    const errBox = document.getElementById("errorAlert");
    const errText = document.getElementById("errorMsg");

    if (errBox) errBox.style.display = "none";
    if (btn) {
        btn.disabled = true;
        btn.innerHTML = '<span class="spinner" aria-hidden="true"></span>';
    }

    try {
        const response = await fetch("/api/v1/myprivatecloud/auth", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
                principal: document.getElementById("cloudUser")?.value || "",
                secret: document.getElementById("cloudKey")?.value || ""
            })
        });
        const rawText = await response.text();
        let result = {};
        try {
            result = rawText ? JSON.parse(rawText) : {};
        } catch (_) {
            result = {};
        }

        if (response.status === 200 && result.status === "ok") {
            authenticatedSession = result;
            renderAdminHub(result.services);
            showToast(dict.toast_auth_ok_title, dict.toast_auth_ok_desc);
        } else if (response.status === 429) {
            if (errText) errText.innerText = result.detail || dict.toast_err_429;
            if (errBox) errBox.style.display = "flex";
        } else {
            if (errText) errText.innerText = result.error || result.detail || dict.toast_err_unauth;
            if (errBox) errBox.style.display = "flex";
        }
    } catch (err) {
        if (errText) errText.innerText = dict.toast_err_conn;
        if (errBox) errBox.style.display = "flex";
    } finally {
        if (btn && !authenticatedSession) {
            btn.disabled = false;
            btn.innerHTML = dict.btn_submit_auth;
        }
    }
}

async function openAdGuardHub() {
    if (!authenticatedSession || !authenticatedSession.token) return;
    const dict = I18N[activeLang] || I18N.en;
    const win = window.open("", "_blank");
    if (win) {
        try { win.opener = null; } catch (_) {}
    }
    try {
        const res = await fetch("/api/v1/myprivatecloud/agh-ticket", {
            method: "POST",
            headers: { "Authorization": "Bearer " + authenticatedSession.token }
        });
        if (!res.ok) {
            const errD = await res.json().catch(() => ({}));
            throw new Error(errD.detail || ("HTTP " + res.status));
        }
        const data = await res.json();
        if (!data || typeof data.url !== "string" || !data.url.startsWith("https://")) {
            throw new Error(dict.toast_err_conn);
        }
        if (win && !win.closed) {
            win.location.replace(data.url);
        } else {
            window.location.assign(data.url);
        }
    } catch (err) {
        if (win && !win.closed) {
            try { win.close(); } catch (_) {}
        }
        showToast(dict.toast_err_conn, err?.message || "");
    }
}

document.addEventListener("click", (e) => {
    const el = e.target.closest("[data-action]");
    if (!el) return;
    const act = el.dataset.action;

    if (act === "open-nodes") openNodeManager();
    if (act === "open-agh") openAdGuardHub();
    if (act === "back-to-hub" && authenticatedSession?.services) renderAdminHub(authenticatedSession.services);
    if (act === "add-peer") promptAddPeer();
    if (act === "show-qr") { const r = el.closest("tr"); const cName = r ? r.querySelector("strong")?.innerText : ""; showQr(el.dataset.key, cName); }
    if (act === "download-conf") downloadNodeKey(el.dataset.key);
    if (act === "remove-peer") removeNodePeer(el.dataset.key);
    if (act === "close-hub") closeAuthModal();
    if (act === "logout-hub") logoutAdminHub();
    if (act === "close-qr-modal") closeQrModal();
    if (act === "cancel-add-peer") { document.getElementById("addPeerDialog")?.classList.remove("active"); restoreFocus(lastDialogTrigger); lastDialogTrigger = null; }
    if (act === "confirm-add-peer") confirmAddPeerAction();
    if (act === "cancel-delete-peer") { document.getElementById("confirmDeleteDialog")?.classList.remove("active"); pendingDeleteKey = null; restoreFocus(lastDialogTrigger); lastDialogTrigger = null; }
    if (act === "confirm-delete-peer") confirmDeletePeerAction();
});

document.addEventListener("keydown", (e) => {
    if ((e.key === "Enter" || e.key === " ") && e.target instanceof HTMLElement && e.target.matches('[role="button"][data-action]')) {
        e.preventDefault();
        e.target.click();
    }
});

window.addEventListener('DOMContentLoaded', () => {
    applyLanguage();
    document.getElementById("headerAuthBtn")?.addEventListener("click", () => openAuthModal());
    document.getElementById("authModalClose")?.addEventListener("click", closeAuthModal);
    document.getElementById("authForm")?.addEventListener("submit", handleCloudAuth);
    document.getElementById("newPeerName")?.addEventListener("keydown", (e) => {
        if (e.key === "Enter") {
            e.preventDefault();
            confirmAddPeerAction();
        }
    });
});

window.addEventListener('keydown', (e) => {
    if (e.key === "Escape") {
        const addDlg = document.getElementById("addPeerDialog");
        const delDlg = document.getElementById("confirmDeleteDialog");
        const qrDlg = document.getElementById("qrModal");
        if (addDlg?.classList.contains("active")) {
            addDlg.classList.remove("active");
            restoreFocus(lastDialogTrigger);
            lastDialogTrigger = null;
        } else if (delDlg?.classList.contains("active")) {
            delDlg.classList.remove("active");
            pendingDeleteKey = null;
            restoreFocus(lastDialogTrigger);
            lastDialogTrigger = null;
        } else if (qrDlg?.classList.contains("active")) {
            closeQrModal();
        } else {
            closeAuthModal();
        }
    }
});
EOF
mv -f /var/www/html/assets/js/myprivatecloud.js.tmp /var/www/html/assets/js/myprivatecloud.js
chmod 0644 /var/www/html/assets/js/myprivatecloud.js 2>/dev/null || true

cat << EOF > /var/www/html/index.html.tmp
<!DOCTYPE html>
<html lang="${DECOY_LANG}">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title data-i18n="doc_title">My Private Cloud</title>
    <link rel="icon" type="image/svg+xml" href="/assets/img/favicon.svg">
    <link rel="stylesheet" href="/assets/css/myprivatecloud.css">
</head>
<body>
    <header>
        <div class="logo">
            <img src="/assets/img/favicon.svg" alt="Cloud Logo" width="28" height="28">
            <span>My Private Cloud</span>
        </div>
        <div class="header-actions">
            <button id="headerAuthBtn" class="btn btn-header-auth" type="button" data-i18n="btn_auth">$([ "$DECOY_LANG" = "ru" ] && echo "Авторизация" || echo "Authorization")</button>
        </div>
    </header>
    <main>
        <section class="hero">
            <h1 data-i18n="hero_h1">$([ "$DECOY_LANG" = "ru" ] && echo "Облачная инфраструктура распределения данных" || echo "Distributed Cloud Data Infrastructure")</h1>
        </section>
    </main>

    <div id="authModal" class="modal-overlay" role="dialog" aria-modal="true" aria-labelledby="modalTitle">
        <div class="modal-card">
            <div class="modal-header">
                <div>
                    <h2 id="modalTitle" data-i18n="modal_auth_title">Authorization</h2>
                    <p id="modalDesc" data-i18n="modal_auth_desc">Enter node credentials to access console</p>
                </div>
                <button id="authModalClose" class="modal-close" type="button" aria-label="Close">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="20" height="20"><path d="M18 6L6 18M6 6l12 12"/></svg>
                </button>
            </div>
            <div id="errorAlert" class="alert-box">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="18" height="18"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>
                <span id="errorMsg">Error</span>
            </div>
            <form id="authForm">
                <div class="form-group">
                    <label for="cloudUser" data-i18n="auth_user_label">Node Identifier / Email</label>
                    <input type="text" id="cloudUser" class="form-control" data-i18n="auth_user_ph" placeholder="admin@privatecloud.internal" required autocomplete="username">
                </div>
                <div class="form-group">
                    <label for="cloudKey" data-i18n="auth_key_label">API Token / Key</label>
                    <input type="password" id="cloudKey" class="form-control" placeholder="••••••••••••••••" required autocomplete="current-password">
                </div>
                <button type="submit" id="submitBtn" class="btn btn-full-width-46" data-i18n="btn_submit_auth">Connect to Cluster</button>
            </form>
        </div>
    </div>

    <div id="toastHud" class="toast-hud" role="status" aria-live="polite">
        <div class="toast-icon">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" width="20" height="20"><polyline points="20 6 9 17 4 12"/></svg>
        </div>
        <div>
            <div id="toastTitle" class="toast-title">Notification</div>
            <div id="toastDesc" class="toast-desc">Synchronized</div>
        </div>
    </div>

    <div id="qrModal" class="modal-overlay qr-modal-overlay" role="dialog" aria-modal="true" aria-labelledby="qrClientTitle">
        <div class="modal-card qr-modal-card">
            <div class="modal-header">
                <div>
                    <h2 id="qrClientTitle" data-i18n="qr_modal_title">Node Sync Token</h2>
                    <p data-i18n="qr_modal_desc">Scan token in trusted client</p>
                </div>
                <button id="qrModalClose" class="modal-close" type="button" aria-label="Close" data-action="close-qr-modal">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="20" height="20"><path d="M18 6L6 18M6 6l12 12"/></svg>
                </button>
            </div>
            <div class="qr-display-container">
                <div class="qr-card-inner-large">
                    <img id="qrModalImg" src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7" class="qr-img-large" alt="Node Token">
                    <span class="qr-hint-large" data-i18n="qr_modal_hint">Scan in trusted client</span>
                </div>
            </div>
            <button type="button" id="qrModalCloseBtn" class="btn btn-qr-modal-close" data-action="close-qr-modal" data-i18n="btn_close">Close</button>
        </div>
    </div>

    <div id="addPeerDialog" class="modal-overlay dialog-overlay" role="dialog" aria-modal="true" aria-labelledby="addPeerTitle">
        <div class="modal-card dialog-card">
            <div class="modal-header">
                <div>
                    <h2 id="addPeerTitle" data-i18n="add_peer_title">Register Storage Node</h2>
                    <p data-i18n="add_peer_desc">Attach node to block storage pool</p>
                </div>
                <button type="button" class="modal-close" data-action="cancel-add-peer" aria-label="Close">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="20" height="20"><path d="M18 6L6 18M6 6l12 12"/></svg>
                </button>
            </div>
            <div class="form-group">
                <label for="newPeerName" data-i18n="add_peer_name_label">Node Identifier (Latin)</label>
                <input type="text" id="newPeerName" class="form-control" placeholder="Node-1">
            </div>
            <div class="dialog-actions">
                <button type="button" class="btn btn-outline" data-action="cancel-add-peer" data-i18n="btn_cancel">Cancel</button>
                <button type="button" class="btn" data-action="confirm-add-peer" data-i18n="btn_create">Attach</button>
            </div>
        </div>
    </div>

    <div id="confirmDeleteDialog" class="modal-overlay dialog-overlay" role="dialog" aria-modal="true" aria-labelledby="delPeerTitle">
        <div class="modal-card dialog-card">
            <div class="modal-header">
                <div>
                    <h2 id="delPeerTitle" data-i18n="del_peer_title">Detach Confirmation</h2>
                    <p data-i18n="del_peer_desc">Revoke key and detach node from data fabric?</p>
                </div>
                <button type="button" class="modal-close" data-action="cancel-delete-peer" aria-label="Close">
                    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" width="20" height="20"><path d="M18 6L6 18M6 6l12 12"/></svg>
                </button>
            </div>
            <div class="dialog-actions">
                <button type="button" class="btn btn-outline" data-action="cancel-delete-peer" data-i18n="btn_cancel">Cancel</button>
                <button type="button" class="btn" data-action="confirm-delete-peer" data-i18n="btn_delete">Revoke</button>
            </div>
        </div>
    </div>

    <footer>&copy; 2026 My Private Cloud</footer>
    <script src="/assets/js/myprivatecloud.js?v=2026-454" defer></script>
</body>
</html>
EOF
mv -f /var/www/html/index.html.tmp /var/www/html/index.html
chmod 0644 /var/www/html/index.html 2>/dev/null || true

cat << 'EOF' > /var/www/html/404.html.tmp
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>404 Not Found</title>
</head>
<body>
<h1>404 Not Found</h1>
<p>The requested resource was not found on this server.</p>
</body>
</html>
EOF
mv -f /var/www/html/404.html.tmp /var/www/html/404.html
chmod 0644 /var/www/html/404.html 2>/dev/null || true

chmod 755 /var /var/www "$WEBROOT"
chmod -R 755 "$WEBROOT/assets" "$WEBROOT/.well-known" 2>/dev/null || true
find "$WEBROOT" -type d -exec chmod 755 {} +
find "$WEBROOT" -type f -exec chmod 644 {} +
chown -R "$NGINX_USER:$NGINX_USER" "$WEBROOT"
# =============================================================
#  БОЕВАЯ КОНФИГУРАЦИЯ NGINX MAINLINE L4/L7 (STREAM TCP 443 ONLY)
# =============================================================
log "Сборка постоянной конфигурации Nginx (Stream L4 Single-Ingress 443 + Zero-SNI Shield)..."
rm -f /etc/nginx/conf.d/00-acme.conf

MODULE_LOAD_LINE=""
if ! nginx -V 2>&1 | grep -qE -- '--with-stream($|[^-=])' && [ -d /etc/nginx/modules-enabled ]; then
    MODULE_LOAD_LINE="include /etc/nginx/modules-enabled/*.conf;"
fi

PANEL_PORT="${PANEL_PORT//[!0-9]/}"
SUB_PORT="${SUB_PORT//[!0-9]/}"
XHTTP_UPSTREAM_LINE=""
XHTTP_BADBOT_MAP_LINE=""
XHTTP_NGINX_LOC_BLOCK=""

if [ "${ENABLE_XHTTP:-0}" -eq 1 ]; then
    XHTTP_STREAM_PORT="${XHTTP_STREAM_PORT//[!0-9]/}"
    if [ -z "${XHTTP_STREAM_PORT:-}" ]; then XHTTP_STREAM_PORT="50443"; fi
    XHTTP_UPSTREAM_LINE="upstream xray_xhttp_stream { server 127.0.0.1:${XHTTP_STREAM_PORT}; keepalive ${NGINX_XHTTP_KEEPALIVE:-64}; keepalive_requests 100000; keepalive_timeout 300s; }"
    _ESC_XHTTP_BASE="${BASE_XHTTP_PATH//./\\.}"
    if [[ "$XHTTP_STREAM_PATH" == */ ]]; then
        XHTTP_BADBOT_MAP_LINE="~^[01]:[01]:${_ESC_XHTTP_BASE}/ 0;"
        _XHTTP_LOC_SPEC="location ^~ ${XHTTP_STREAM_PATH}"
    else
        XHTTP_BADBOT_MAP_LINE="~^[01]:[01]:${_ESC_XHTTP_BASE}(?:/|\\?|\$) 0;"
        _XHTTP_LOC_SPEC="location ~ ^${_ESC_XHTTP_BASE}(?:/|\$)"
    fi
    XHTTP_NGINX_LOC_BLOCK="    ${_XHTTP_LOC_SPEC} {
        if (\$xhttp_allow = 0) { return 404; }
        gzip off;
        proxy_http_version 2;
        proxy_set_header Connection \"\";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_buffer_size ${NGINX_XHTTP_BUF:-64k};
        proxy_buffers ${NGINX_XHTTP_BUFS:-8 64k};
        proxy_busy_buffers_size ${NGINX_XHTTP_BUSY:-128k};
        client_body_buffer_size ${NGINX_XHTTP_BODY_BUF:-512k};
        proxy_max_temp_file_size 0;
        tcp_nodelay on;
        tcp_nopush off;
        proxy_socket_keepalive on;
        client_body_timeout 1h;
        send_timeout 1h;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        client_max_body_size 0;
        proxy_intercept_errors on;
        error_page 400 403 404 405 421 429 500 502 503 504 =404 /404.html;
        proxy_pass http://xray_xhttp_stream;
    }"
    if [ "${INSTALL_MODE:-1}" = "2" ] && [ -n "${EXISTING_DB_PATH:-}" ] && [ -f "$EXISTING_DB_PATH" ]; then
        _EXTRA_XH_RAW=$(EXISTING_DB_PATH="$EXISTING_DB_PATH" MAIN_XP="${XHTTP_STREAM_PORT}" MAIN_XPATH="${XHTTP_STREAM_PATH}" PANEL_P="${PANEL_PORT}" SUB_P="${SUB_PORT}" XH_KA="${NGINX_XHTTP_KEEPALIVE:-64}" XH_BUF="${NGINX_XHTTP_BUF:-64k}" XH_BUFS="${NGINX_XHTTP_BUFS:-8 64k}" XH_BUSY="${NGINX_XHTTP_BUSY:-128k}" XH_BODY="${NGINX_XHTTP_BODY_BUF:-512k}" python3 - << 'EOF_EXTRA_XHTTP'
import base64, json, os, sqlite3
db_p = os.environ["EXISTING_DB_PATH"]
seen_ports = {os.environ.get("MAIN_XP", ""), os.environ.get("PANEL_P", ""), os.environ.get("SUB_P", "")}
seen_paths = {"/" + os.environ.get("MAIN_XPATH", "").strip("/") + "/"}
ups, bbs, locs = [], [], []
conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
cur = conn.cursor()
ib_cols = {r[1] for r in cur.execute("PRAGMA table_info(inbounds)").fetchall()}
parts, params = ["enable = 1", "protocol = 'vless'", "stream_settings LIKE '%xhttp%'"], []
if "node_id" in ib_cols:
    parts.append("(node_id IS NULL OR node_id = 0)")
if "origin_node_guid" in ib_cols:
    pg = cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
    pgv = str(pg[0]).strip() if pg and pg[0] else ""
    if pgv:
        parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
        params.append(pgv)
    else:
        parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
for p_val, st_raw in cur.execute(f"SELECT port, stream_settings FROM inbounds WHERE {' AND '.join(parts)} ORDER BY id ASC", params).fetchall():
    ps = str(p_val or "").strip()
    if not ps.isdigit() or ps in seen_ports:
        continue
    try:
        st = json.loads(st_raw) if st_raw else {}
    except Exception:
        continue
    xp = str(st.get("xhttpSettings", {}).get("path", "")).strip()
    if not xp:
        continue
    xclean = xp.strip("/")
    xnorm = f"/{xclean}/"
    if not xclean or xnorm in seen_paths or xnorm.startswith("/api/v1/myprivatecloud/"):
        continue
    seen_ports.add(ps)
    seen_paths.add(xnorm)
    up_name = f"xray_xhttp_stream_{ps}"
    ups.append(f"    upstream {up_name} {{ server 127.0.0.1:{ps}; keepalive {os.environ['XH_KA']}; keepalive_requests 100000; keepalive_timeout 300s; }}")
    xbase = f"/{xclean}"
    ebase = xbase.replace(".", r"\.")
    if xp.endswith("/"):
        bbs.append(f"        ~^[01]:[01]:{ebase}/ 0;")
        lspec = f"location ^~ {xnorm}"
    else:
        bbs.append(f"        ~^[01]:[01]:{ebase}(?:/|\\?|$) 0;")
        lspec = f"location ~ ^{ebase}(?:/|$)"
    locs.append(
        f"    {lspec} {{\n"
        f"        if ($xhttp_allow = 0) {{ return 404; }}\n"
        f"        gzip off;\n"
        f"        proxy_http_version 2;\n"
        f"        proxy_set_header Connection \"\";\n"
        f"        proxy_set_header Host $host;\n"
        f"        proxy_set_header X-Real-IP $ak_real_ip;\n"
        f"        proxy_set_header X-Forwarded-For $ak_real_ip;\n"
        f"        proxy_set_header X-Forwarded-Proto $scheme;\n"
        f"        proxy_request_buffering off;\n"
        f"        proxy_buffering off;\n"
        f"        proxy_buffer_size {os.environ['XH_BUF']};\n"
        f"        proxy_buffers {os.environ['XH_BUFS']};\n"
        f"        proxy_busy_buffers_size {os.environ['XH_BUSY']};\n"
        f"        client_body_buffer_size {os.environ['XH_BODY']};\n"
        f"        proxy_max_temp_file_size 0;\n"
        f"        tcp_nodelay on;\n"
        f"        tcp_nopush off;\n"
        f"        proxy_socket_keepalive on;\n"
        f"        client_body_timeout 1h;\n"
        f"        send_timeout 1h;\n"
        f"        proxy_read_timeout 1h;\n"
        f"        proxy_send_timeout 1h;\n"
        f"        client_max_body_size 0;\n"
        f"        proxy_intercept_errors on;\n"
        f"        error_page 400 403 404 405 421 429 500 502 503 504 =404 /404.html;\n"
        f"        proxy_pass http://{up_name};\n"
        f"    }}"
    )
conn.close()
if ups:
    print(
        base64.b64encode("\n".join(ups).encode("utf-8")).decode("ascii") + "|" +
        base64.b64encode("\n".join(bbs).encode("utf-8")).decode("ascii") + "|" +
        base64.b64encode("\n".join(locs).encode("utf-8")).decode("ascii")
    )
EOF_EXTRA_XHTTP
        )
        if [ -n "$_EXTRA_XH_RAW" ]; then
            IFS='|' read -r _EX_UP_B64 _EX_BB_B64 _EX_LOC_B64 <<< "$_EXTRA_XH_RAW"
            XHTTP_UPSTREAM_LINE+=$'\n'$(printf '%s' "$_EX_UP_B64" | base64 -d)
            XHTTP_BADBOT_MAP_LINE+=$'\n'$(printf '%s' "$_EX_BB_B64" | base64 -d)
            XHTTP_NGINX_LOC_BLOCK+=$'\n'$(printf '%s' "$_EX_LOC_B64" | base64 -d)
        fi
    fi
fi
if [ -z "${PANEL_PORT:-}" ]; then PANEL_PORT="10443"; fi
if [ -z "${SUB_PORT:-}" ]; then SUB_PORT="55443"; fi
if [ -z "${XHTTP_STREAM_PORT:-}" ]; then XHTTP_STREAM_PORT="50443"; fi

NGINX_RESOLVER_LINE="    resolver 1.1.1.1 8.8.8.8 ipv6=off valid=300s;"
if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
    NGINX_RESOLVER_LINE="    resolver 127.0.0.1 ipv6=off valid=300s;"
elif [ "${GEO_PROFILE:-2}" = "1" ]; then
    NGINX_RESOLVER_LINE="    resolver 77.88.8.8 1.1.1.1 ipv6=off valid=300s;"
fi

mkdir -p /etc/nginx/snippets
chmod 0755 /etc/nginx/snippets
cat << 'EOF_NGX_SEC_SNIP' > /etc/nginx/snippets/hardened-headers.conf.tmp
add_header X-Frame-Options "DENY" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
EOF_NGX_SEC_SNIP
mv -f /etc/nginx/snippets/hardened-headers.conf.tmp /etc/nginx/snippets/hardened-headers.conf
chmod 0644 /etc/nginx/snippets/hardened-headers.conf 2>/dev/null || true

cat << EOF > /etc/nginx/nginx.conf.tmp
user $NGINX_USER;
worker_processes auto;
worker_cpu_affinity auto;
pid /run/nginx.pid;
worker_rlimit_nofile 1048576;
error_log stderr warn;

$MODULE_LOAD_LINE

events {
    worker_connections ${NGINX_WORKER_CONNS:-65535};
    multi_accept on;
    use epoll;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    server_tokens off;
    etag off;
    charset utf-8;
$NGINX_RESOLVER_LINE
    resolver_timeout 5s;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers off;
    ssl_early_data off;

    http2_recv_buffer_size ${NGINX_H2_RECV_BUF:-1m};
    http2_body_preread_size ${NGINX_H2_PREREAD:-512k};
    http2_chunk_size ${NGINX_H2_CHUNK:-64k};
    http2_max_concurrent_streams 128;

    keepalive_timeout 300s;
    keepalive_requests 100000;
    client_body_timeout 300s;
    client_header_timeout 30s;
    send_timeout 300s;
    reset_timedout_connection on;

    map \$proxy_protocol_addr \$ak_real_ip {
        ""      \$remote_addr;
        default \$proxy_protocol_addr;
    }

    upstream panel_3xui { server 127.0.0.1:$PANEL_PORT; keepalive 30; }
    upstream sub_backend { server 127.0.0.1:$SUB_PORT; keepalive 30; }
    $XHTTP_UPSTREAM_LINE
    upstream myprivatecloud_core_backend { server 127.0.0.1:20443; keepalive 16; }
    $([ "${ENABLE_AGH:-0}" -eq 1 ] && echo "upstream adguard_backend { server 127.0.0.1:3000; keepalive 32; }")

    access_log off;

    real_ip_header proxy_protocol;
    set_real_ip_from 127.0.0.1;
    set_real_ip_from ::1;
    set_real_ip_from unix:;

    client_max_body_size 32m;
    client_body_buffer_size 128k;
    large_client_header_buffers 4 16k;
    client_header_buffer_size 4k;

    open_file_cache max=2000 inactive=20s;
    open_file_cache_valid 30s;
    open_file_cache_min_uses 2;

    gzip on;
    gzip_vary on;
    gzip_comp_level 2;
    gzip_min_length 512;
    gzip_proxied any;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml image/svg+xml;

    map \$http_upgrade \$connection_upgrade {
        default upgrade;
        "" close;
    }

    map "\$server_protocol:\$request_method" \$xhttp_allow {
        default 0;
        ~^HTTP/2(\.0)?:POST\$ 1;
    }

    map \$http_user_agent \$badbot_raw {
        default 0;
        "" 1;
        ~*(?:httpclient|lwp-request|axios|\bfetch\b|insomnia|postman|libwww-perl|\bjava\b|\bphp\b|\bruby\b|nuclei|httpx|ffuf|dirsearch|gobuster) 1;
        ~*(?:sqlmap|nikto|masscan|zgrab|zmap|acunetix|dirbuster|wpscan|nmap|hydra|bfexam|censys|shodan|dirb|feroxbuster|katana) 1;
        ~*(?:ahrefs|semrush|mj12bot|dotbot|rogerbot|exabot|sogou|bytespider|yandexbot|pinterest|baidu|duckduckgo|bingbot|googlebot) 1;
        ~*(?:gptbot|claudebot|chatgpt|cohere|omgili|anthropic|google-extended|applebot-extended|meta-externalagent|ccbot|perplexity|openai|perplexities|gemini|bard|anthropic-ai|commoncrawl|diffbot|weborama|bytespider-ai) 1;
        ~*(?:facebookexternalhit|twitterbot|linkedinbot|slackbot|discordbot) 1;
        ~*(?:oai-searchbot|chatgpt-user|operator|meta-externalfetcher|meta-webindexer|duckassistbot|mistralai-user|claude-web|claude-user|perplexity-user|youbot|timpibot|pangubot|petalbot|amazonbot|ai2bot|cohere-ai|deepseek|zgrab2|leakix|internetmeasurement|expanse|projectdiscovery|assetnote|grokbot|claude-searchbot|claude-agent|chatgpt-agent|deepseekbot|mistralai-index|googleother|cohere-training|xai-bot|omgilibot) 1;
    }

    map \$request_uri \$is_scan_attempt {
        default 0;
        ~*\.(?:php|php5|phtml|asp|aspx|jsp|do|action|cgi|pl|py|rb)\$ 1;
        ~*(\.env|\.git|\.config|\.htaccess|\.sql|\.bak|\.old|\.swp|\.ini|config\.php|web\.config|settings\.py)\$ 1;
        ~*^/(?:admin|administrator|wp-admin|wp-login|phpmyadmin|sqladmin|setup|install|dashboard|manager|controlpanel|config|auth|backend|logs)/ 1;
        ~*(\.\./|\.\.\\\\|/etc/passwd|/boot/|/windows/|/proc/) 1;
        ~*^/(?:graphql|swagger-ui|api-docs|redoc)/ 1;
        ~*\.(?:zip|tar\.gz|rar|7z)\$ 1;
        ~*(?:\.git/|wp-json|xmlrpc|/\.env|config\.bak|debug\.log|test\.php) 1;
    }

    map "\$badbot_raw:\$is_scan_attempt:\$request_uri" \$badbot {
        ~^[01]:0:/robots\.txt(\?|\$) 0;
        ~^[01]:0:/\.well-known/ 0;
        ~^[01]:0:/favicon\.(ico|svg)\$ 0;
        ~^[01]:0:/assets/ 0;
        ~^[01]:0:/dns-query 0;
        ~^[01]:0:/api/v1/myprivatecloud/ 0;
        ~^[01]:[01]:${PANEL_PATH//./\\.} 0;
        ~^[01]:[01]:${SUB_PATH//./\\.} 0;
        ~^[01]:[01]:${SUB_JSON_PATH//./\\.} 0;
        ~^[01]:[01]:${SUB_CLASH_PATH//./\\.} 0;
        $XHTTP_BADBOT_MAP_LINE
        ~^(?:1:[01]|0:1): 1;
        default 0;
    }

    limit_req_zone \$binary_remote_addr zone=panel:2m rate=30r/s;
    limit_req_zone \$binary_remote_addr zone=sso_auth:1m rate=10r/m;
    limit_req_zone \$binary_remote_addr zone=subs:512k rate=10r/s;
    limit_req_zone \$binary_remote_addr zone=doh:2m rate=300r/s;
    limit_req_status 429;
    limit_req_log_level info;
    limit_conn_log_level info;

    proxy_hide_header Server;
    proxy_hide_header X-Powered-By;
    proxy_hide_header Via;
    proxy_hide_header X-Varnish;
    proxy_hide_header X-Proxy-Engine;
    proxy_hide_header Alt-Svc;
    proxy_hide_header Age;
    proxy_hide_header CF-Ray;
    proxy_hide_header CF-Cache-Status;

    include /etc/nginx/conf.d/*.conf;
}

stream {
    include /etc/nginx/stream.d/*.conf;
}
EOF
mv -f /etc/nginx/nginx.conf.tmp /etc/nginx/nginx.conf
chmod 0644 /etc/nginx/nginx.conf 2>/dev/null || true

NGINX_PQ_CURVES_LINE=""
NGINX_OSSL_VER=$(nginx -V 2>&1 | sed -nE 's/.*(running|built) with OpenSSL ([0-9]+\.[0-9]+\.[0-9]+).*/\2/p' | tail -n1 || true)
if openssl list -tls-groups 2>/dev/null | grep -qi 'X25519MLKEM768'; then
    if [ -n "$NGINX_OSSL_VER" ] && dpkg --compare-versions "$NGINX_OSSL_VER" "ge" "3.5.0" 2>/dev/null; then
        NGINX_PQ_CURVES_LINE="    ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1;"
    fi
fi

HAS_IPV6_STACK=0
if [ "${DISABLE_IPV6:-0}" -eq 0 ] && [ -f /proc/net/if_inet6 ] && grep -q '00000000000000000000000000000001' /proc/net/if_inet6 2>/dev/null; then
    HAS_IPV6_STACK=1
fi

NGINX_V6_80=""
NGINX_V6_443=""
if [ "$HAS_IPV6_STACK" -eq 1 ]; then
    NGINX_V6_80="    listen [::]:80 default_server;"
    NGINX_V6_443="    listen [::]:443 backlog=65535 reuseport;"
fi

sync_nginx_stream_and_steal() {
    local sync_phase="${1:-bootstrap}"
    local sync_db="${2:-${EXISTING_DB_PATH:-}}"
    local -a local_reality_ports=("${ALL_REALITY_PORTS[@]:-}")
    local -A local_ext_sni_map=()
    local k_sni
    if [ "${#EXT_SNI_TO_PORT[@]}" -gt 0 ]; then
        for k_sni in "${!EXT_SNI_TO_PORT[@]}"; do
            local_ext_sni_map["$k_sni"]="${EXT_SNI_TO_PORT[$k_sni]}"
        done
    fi

    if [ "$sync_phase" = "post_phase3" ] && [ -n "$sync_db" ] && [ -f "$sync_db" ]; then
        local_reality_ports=()
        local_ext_sni_map=()
    fi

    if [ -n "$sync_db" ] && [ -f "$sync_db" ]; then
        local ib_cond=""
        ib_cond=$(get_local_ib_cond "$sync_db")
        local db_prev_reality drp
        db_prev_reality=$(sqlite_ro "$sync_db" "SELECT DISTINCT port FROM inbounds WHERE enable = 1 AND protocol='vless' AND stream_settings LIKE '%reality%' ${ib_cond};")
        for drp in $db_prev_reality; do
            if validate_port "$drp"; then
                local_reality_ports+=("$drp")
                if [ "$sync_phase" = "bootstrap" ]; then
                    ok "Обнаружен действующий порт REALITY из существующей базы: ${drp}"
                fi
            fi
        done

        rm -f "${WORK_RUN_DIR}/nginx_prev_sni_map.txt"
        WORK_RUN_DIR="$WORK_RUN_DIR" EXISTING_DB_PATH="$sync_db" python3 - << 'EOF_EXT_SNI'
import sqlite3, json, os

db_p = os.environ.get("EXISTING_DB_PATH", "")
if os.path.exists(db_p):
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
        cur = conn.cursor()
        cur.execute("PRAGMA table_info(inbounds)")
        _cols_sni = {r[1] for r in cur.fetchall()}
        _sni_parts = []
        _sni_params = []
        if "node_id" in _cols_sni:
            _sni_parts.append("(node_id IS NULL OR node_id = 0)")
        if "origin_node_guid" in _cols_sni:
            cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1")
            _pg_r = cur.fetchone()
            _pg_v = str(_pg_r[0]).strip() if _pg_r and _pg_r[0] else ""
            if _pg_v:
                _sni_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                _sni_params.append(_pg_v)
            else:
                _sni_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
        _nc_sni = (" AND " + " AND ".join(_sni_parts)) if _sni_parts else ""
        cur.execute(f"SELECT port, stream_settings FROM inbounds WHERE enable = 1 AND protocol='vless' AND stream_settings LIKE '%reality%'{_nc_sni}", _sni_params)
        map_out = os.path.join(os.environ["WORK_RUN_DIR"], "nginx_prev_sni_map.txt")
        with os.fdopen(os.open(map_out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f_out:
            for p, st_raw in cur.fetchall():
                if st_raw:
                    st = json.loads(st_raw)
                    rs = st.get("realitySettings", {})
                    for s in rs.get("serverNames", []):
                        if s:
                            f_out.write(f"{str(s).strip().lower()}:{p}\n")
        conn.close()
    except Exception:
        pass
EOF_EXT_SNI
        if [ -f "${WORK_RUN_DIR}/nginx_prev_sni_map.txt" ]; then
            while IFS=: read -r s_name s_port; do
                if [ -n "$s_name" ] && [ -n "$s_port" ]; then
                    local_ext_sni_map["$s_name"]="$s_port"
                fi
            done < "${WORK_RUN_DIR}/nginx_prev_sni_map.txt"
            rm -f "${WORK_RUN_DIR}/nginx_prev_sni_map.txt"
        fi
    fi

    local -A seen_sni_map=()
    local stream_map_rules=""
    local admin_map_rules=""
    local reality_upstreams=""
    local s_dom port ext_sni

    if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ]; then
        admin_map_rules+="        ${PRIMARY_DOMAIN}     nginx_admin_backend;\n"
        seen_sni_map["$PRIMARY_DOMAIN"]=1
        if [ -n "${AGH_DOMAIN:-}" ]; then
            admin_map_rules+="        ${AGH_DOMAIN}     nginx_admin_backend;\n"
            seen_sni_map["$AGH_DOMAIN"]=1
        fi
        if [ -n "${NODE_DOMAIN:-}" ] && [ -z "${seen_sni_map[$NODE_DOMAIN]:-}" ]; then
            seen_sni_map["$NODE_DOMAIN"]=1
            stream_map_rules+="        ${NODE_DOMAIN}     nginx_vpn_backend;\n"
        fi
    else
        stream_map_rules+="        ${PRIMARY_DOMAIN}     nginx_http_backend;\n"
        seen_sni_map["$PRIMARY_DOMAIN"]=1
        if [ -n "${AGH_DOMAIN:-}" ]; then
            stream_map_rules+="        ${AGH_DOMAIN}     nginx_http_backend;\n"
            seen_sni_map["$AGH_DOMAIN"]=1
        fi
    fi

    if [ "$ENABLE_STEAL" -eq 1 ] && [ "${#STEAL_DOMAINS[@]}" -gt 0 ]; then
        for s_dom in "${STEAL_DOMAINS[@]}"; do
            if [ -n "$s_dom" ] && [ -z "${seen_sni_map[$s_dom]:-}" ] && [ -n "${DOMAIN_TO_PORT[$s_dom]:-}" ]; then
                seen_sni_map["$s_dom"]=1
                port="${DOMAIN_TO_PORT[$s_dom]}"
                stream_map_rules+="        ${s_dom}     reality_backend_${port};\n"
                local_reality_ports+=("$port")
            fi
        done
    fi

    if [ "${#local_ext_sni_map[@]}" -gt 0 ]; then
        for ext_sni in "${!local_ext_sni_map[@]}"; do
            if [ -n "$ext_sni" ] && [ -z "${seen_sni_map[$ext_sni]:-}" ]; then
                seen_sni_map["$ext_sni"]=1
                port="${local_ext_sni_map[$ext_sni]}"
                stream_map_rules+="        ${ext_sni}     reality_backend_${port};\n"
                local_reality_ports+=("$port")
            fi
        done
    fi

    mapfile -t local_reality_ports < <(printf "%s\n" "${local_reality_ports[@]:-}" | grep -E "^[0-9]+$" | sort -u || true)
    local -A seen_reality_upstreams=()
    for port in "${local_reality_ports[@]:-}"; do
        if [ -n "$port" ] && [ -z "${seen_reality_upstreams[$port]:-}" ]; then
            seen_reality_upstreams["$port"]=1
            reality_upstreams+="
    upstream reality_backend_${port} {
        server 127.0.0.1:${port} max_fails=0;
    }
"
        fi
    done

    if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ]; then
        cat << EOF > "/etc/nginx/stream.d/00-stream.conf.tmp"
map \$ssl_preread_server_name \$sni_gate_admin {
    hostnames;
    ""                     nginx_admin_backend;
$(echo -e "$admin_map_rules")
    default                nginx_admin_backend;
}
map \$ssl_preread_protocol \$backend_gate_admin {
    ""                     stream_drop_backend;
    "TLSv1.3"              \$sni_gate_admin;
    "TLSv1.2"              \$sni_gate_admin;
    "TLSv1.1"              \$sni_gate_admin;
    "TLSv1"                \$sni_gate_admin;
    "SSLv3"                \$sni_gate_admin;
    default                stream_drop_backend;
}
map \$ssl_preread_server_name \$sni_gate_vpn {
    hostnames;
    ""                     nginx_vpn_backend;
$(echo -e "$stream_map_rules")
    default                nginx_vpn_backend;
}
map \$ssl_preread_protocol \$backend_gate_vpn {
    ""                     stream_drop_backend;
    "TLSv1.3"              \$sni_gate_vpn;
    "TLSv1.2"              \$sni_gate_vpn;
    "TLSv1.1"              \$sni_gate_vpn;
    "TLSv1"                \$sni_gate_vpn;
    "SSLv3"                \$sni_gate_vpn;
    default                stream_drop_backend;
}
upstream nginx_admin_backend { server unix:/dev/shm/nginx-admin.sock; }
upstream nginx_vpn_backend { server unix:/dev/shm/nginx-vpn.sock; }
upstream stream_drop_backend { server unix:/dev/shm/nginx-drop.sock; }
server { listen unix:/dev/shm/nginx-drop.sock proxy_protocol; return ""; }
${reality_upstreams}
server { listen ${ADMIN_LOCAL_IP}:443 backlog=65535 reuseport; proxy_protocol on; proxy_buffer_size ${NGINX_STREAM_BUF:-64k}; proxy_pass \$backend_gate_admin; preread_timeout 5s; ssl_preread on; }
server { listen ${VPN_LOCAL_IP}:443 backlog=65535 reuseport; proxy_protocol on; proxy_buffer_size ${NGINX_STREAM_BUF:-64k}; proxy_pass \$backend_gate_vpn; preread_timeout 5s; ssl_preread on; }
EOF
    else
        local _st_l4="listen 443 backlog=65535 reuseport;"
        [ "${NET_TOPOLOGY:-single}" = "dual_split" ] && [ -n "${ADMIN_LOCAL_IP:-}" ] && _st_l4="listen ${ADMIN_LOCAL_IP}:443 backlog=65535 reuseport;"
        cat << EOF > "/etc/nginx/stream.d/00-stream.conf.tmp"
map \$ssl_preread_server_name \$sni_gate {
    hostnames;
    ""                     nginx_http_backend;
$(echo -e "$stream_map_rules")
    default                nginx_http_backend;
}
map \$ssl_preread_protocol \$backend_gate {
    ""                     stream_drop_backend;
    "TLSv1.3"              \$sni_gate;
    "TLSv1.2"              \$sni_gate;
    "TLSv1.1"              \$sni_gate;
    "TLSv1"                \$sni_gate;
    "SSLv3"                \$sni_gate;
    default                stream_drop_backend;
}
upstream nginx_http_backend { server unix:/dev/shm/nginx-http.sock; }
upstream stream_drop_backend { server unix:/dev/shm/nginx-drop.sock; }
server { listen unix:/dev/shm/nginx-drop.sock proxy_protocol; return ""; }
${reality_upstreams}
server { ${_st_l4}
$([ "${NET_TOPOLOGY:-single}" = "single" ] && echo "${NGINX_V6_443}")
    proxy_protocol on; proxy_buffer_size ${NGINX_STREAM_BUF:-64k}; proxy_pass \$backend_gate; preread_timeout 5s; ssl_preread on; }
EOF
    fi
    mv -f "/etc/nginx/stream.d/00-stream.conf.tmp" "/etc/nginx/stream.d/00-stream.conf"
    chmod 0644 "/etc/nginx/stream.d/00-stream.conf" 2>/dev/null || true

    local -A seen_fb_steal_map=()
    local -a fallback_steal_domains=()
    if [ "${ENABLE_STEAL:-0}" -eq 1 ] && [ "${#STEAL_DOMAINS[@]}" -gt 0 ]; then
        for s_dom in "${STEAL_DOMAINS[@]}"; do
            if [ -n "$s_dom" ] && [ -z "${seen_fb_steal_map[$s_dom]:-}" ]; then
                seen_fb_steal_map["$s_dom"]=1
                fallback_steal_domains+=("$s_dom")
            fi
        done
    fi
    if [ -n "$sync_db" ] && [ -f "$sync_db" ]; then
        local db_s_dom
        while IFS= read -r db_s_dom; do
            if [ -n "$db_s_dom" ] && [ "$db_s_dom" != "$PRIMARY_DOMAIN" ] && [ "$db_s_dom" != "${NODE_DOMAIN:-}" ] && [ "$db_s_dom" != "${AGH_DOMAIN:-}" ] && [ -z "${seen_fb_steal_map[$db_s_dom]:-}" ]; then
                seen_fb_steal_map["$db_s_dom"]=1
                fallback_steal_domains+=("$db_s_dom")
            fi
        done < <(EXISTING_DB_PATH="$sync_db" python3 - << 'EOF_STEAL_FB_DB'
import json, os, sqlite3
db_p = os.environ.get("EXISTING_DB_PATH", "")
seen = set()
if db_p and os.path.exists(db_p):
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=5.0)
        cur = conn.cursor()
        cur.execute("PRAGMA table_info(inbounds)")
        _cols_fb = {r[1] for r in cur.fetchall()}
        _fb_parts = []
        _fb_params = []
        if "node_id" in _cols_fb:
            _fb_parts.append("(node_id IS NULL OR node_id = 0)")
        if "origin_node_guid" in _cols_fb:
            cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1")
            _pg_f = cur.fetchone()
            _pg_fv = str(_pg_f[0]).strip() if _pg_f and _pg_f[0] else ""
            if _pg_fv:
                _fb_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                _fb_params.append(_pg_fv)
            else:
                _fb_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
        _nc_fb = (" AND " + " AND ".join(_fb_parts)) if _fb_parts else ""
        cur.execute(f"SELECT tag, stream_settings FROM inbounds WHERE enable = 1 AND protocol='vless' AND stream_settings LIKE '%reality%'{_nc_fb}", _fb_params)
        for tag, st_raw in cur.fetchall():
            st = json.loads(st_raw) if st_raw else {}
            rs = st.get("realitySettings", {})
            dest = str(rs.get("dest", rs.get("target", ""))).strip()
            if "in-steal" in str(tag or "").lower() or dest == "127.0.0.1:9443":
                for s in rs.get("serverNames", []):
                    s_clean = str(s).strip().lower()
                    if s_clean and s_clean not in seen:
                        seen.add(s_clean)
                        print(s_clean)
        conn.close()
    except Exception:
        pass
EOF_STEAL_FB_DB
        )
    fi

    rm -f /etc/nginx/conf.d/02-steal-fallback.conf /etc/nginx/conf.d/02-steal-fallback.conf.tmp
    if [ "${#fallback_steal_domains[@]}" -gt 0 ]; then
        local _steal_regen=0
        [ "$sync_phase" = "bootstrap" ] && [ "${INSTALL_MODE:-1}" = "1" ] && _steal_regen=1
        for s_dom in "${fallback_steal_domains[@]}"; do
            local s_cert_dir s_dom_esc s_root
            s_dom_esc="${s_dom//./\\.}"
            s_root="/var/www/steal/${s_dom}"
            generate_decoy_site "steal" "$s_root" "$s_dom" "$NGINX_USER" "$_steal_regen"
            s_cert_dir=$(get_ssl_cert_dir "$s_dom")
            if [ ! -s "${s_cert_dir}/fullchain.pem" ] || [ ! -s "${s_cert_dir}/privkey.pem" ]; then
                warn "Для Steal-домена $s_dom отсутствует SSL-сертификат. Генерация локального fallback-сертификата во избежание обрыва рукопожатия на :9443..."
                gen_emergency_selfsigned "$s_dom"
                s_cert_dir=$(get_ssl_cert_dir "$s_dom")
            fi
            local _ssock="/dev/shm/nginx-http.sock"
            [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && _ssock="/dev/shm/nginx-vpn.sock"
            cat << EOF >> "/etc/nginx/conf.d/02-steal-fallback.conf.tmp"
server {
    listen unix:${_ssock} ssl proxy_protocol;
    listen 127.0.0.1:$REALITY_FALLBACK_PORT ssl proxy_protocol;
    http2 on;
    server_name $s_dom;
    set \$sni_mismatch 0;
    if (\$ssl_server_name !~* "^${s_dom_esc}\$") { set \$sni_mismatch 1; }
    if (\$ssl_server_name = "") { set \$sni_mismatch 0; }
    if (\$uri = /404.html) { set \$sni_mismatch 0; }
    if (\$sni_mismatch = 1) { return 421; }
    root $WEBROOT;

    ssl_certificate ${s_cert_dir}/fullchain.pem;
    ssl_certificate_key ${s_cert_dir}/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
${NGINX_PQ_CURVES_LINE}
    ssl_session_tickets off;
    ssl_session_cache shared:SSL_FALLBACK:1m;
    ssl_session_timeout 4h;

    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;

    set \$do_drop 0;
    if (\$badbot) { set \$do_drop 1; }
    if (\$uri = /404.html) { set \$do_drop 0; }
    if (\$do_drop = 1) { return 404; }
    if (\$request_method !~ ^(GET|HEAD|POST)\$) { return 405; }
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;

    location = /robots.txt { root ${s_root}; access_log off; }
    location ~ ^/(favicon\\.ico|favicon\\.svg)\$ { root ${s_root}; try_files /favicon.svg =404; access_log off; expires 30d; }
    location = /assets/img/favicon.svg { root ${s_root}; try_files /favicon.svg =404; access_log off; expires 7d; }
    location ~ ^/[a-z0-9_-]+\\.css\$ { root ${s_root}; expires 7d; access_log off; include /etc/nginx/snippets/hardened-headers.conf; add_header Cache-Control "public, max-age=604800, immutable" always; try_files \$uri =404; }
    location /assets/ { return 404; }
    location = / { default_type text/html; root ${s_root}; try_files /index.html =404; }
    location / { return 404; }
    location = /404.html { root $WEBROOT; internal; }
    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
EOF
        done
        if [ -f /etc/nginx/conf.d/02-steal-fallback.conf.tmp ]; then
            mv -f /etc/nginx/conf.d/02-steal-fallback.conf.tmp /etc/nginx/conf.d/02-steal-fallback.conf
            chmod 0644 /etc/nginx/conf.d/02-steal-fallback.conf 2>/dev/null || true
        fi
    fi
}

AGH_CLIENT_IDS_REGEX="home-router"
if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
    AGH_CLIENT_IDS_REGEX=$(AGH_CID_ENV="${AGH_CLIENT_ID:-}" python3 - << 'EOF_AGH_CID_RE'
import os, re
cids = []
env_cid = os.environ.get("AGH_CID_ENV", "").strip()
if env_cid and re.match(r"^[a-zA-Z0-9._-]+$", env_cid):
    cids.append(env_cid)
yaml_p = "/opt/AdGuardHome/AdGuardHome.yaml"
if os.path.exists(yaml_p):
    with open(yaml_p, "r", encoding="utf-8", errors="ignore") as f:
        ytxt = f.read()
    m_clients = re.search(r"^clients:\n([\s\S]*?)(?=^\S|\Z)", ytxt, re.M)
    if m_clients:
        c_lines = m_clients.group(1).splitlines()
        i = 0
        while i < len(c_lines):
            m_id = re.match(r"^(\s*)ids:(?:\s*(.*))?$", c_lines[i])
            if m_id:
                id_ind = len(m_id.group(1))
                rest = re.sub(r"\s+#.*$", "", (m_id.group(2) or "").strip())
                if rest.startswith("[") and rest.endswith("]"):
                    for p in rest[1:-1].split(","):
                        val = p.strip().strip("\"'")
                        if val and re.match(r"^[a-zA-Z0-9._-]+$", val):
                            cids.append(val)
                    i += 1
                    continue
                i += 1
                while i < len(c_lines):
                    ln = c_lines[i]
                    st = ln.strip()
                    if not st or st.startswith("#"):
                        i += 1
                        continue
                    ind = len(ln) - len(ln.lstrip(" "))
                    if ind < id_ind or (ind == id_ind and not (st.startswith("- ") or st == "-")):
                        break
                    m_v = re.match(r"^\s*-\s+(.+?)\s*$", ln)
                    if m_v:
                        val = re.sub(r"\s+#.*$", "", m_v.group(1)).strip().strip("\"'")
                        if val and re.match(r"^[a-zA-Z0-9._-]+$", val):
                            cids.append(val)
                    i += 1
                continue
            i += 1
uniq, seen = [], set()
for c in cids:
    if c.lower() not in seen:
        seen.add(c.lower())
        uniq.append(re.escape(c))
print("|".join(uniq) if uniq else "home-router")
EOF_AGH_CID_RE
    )
fi

PRIMARY_CERT_DIR=$(get_ssl_cert_dir "$PRIMARY_DOMAIN")
PRIMARY_DOMAIN_ESC="${PRIMARY_DOMAIN//./\\.}"
NODE_DOMAIN_EFF="${NODE_DOMAIN:-$PRIMARY_DOMAIN}"
NODE_CERT_DIR=$(get_ssl_cert_dir "$NODE_DOMAIN_EFF")
if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && { [ ! -s "${NODE_CERT_DIR}/fullchain.pem" ] || [ ! -s "${NODE_CERT_DIR}/privkey.pem" ]; }; then
    warn "Для домена нод $NODE_DOMAIN_EFF отсутствует SSL-сертификат. Генерация локального fallback-сертификата..."
    gen_emergency_selfsigned "$NODE_DOMAIN_EFF"
    NODE_CERT_DIR=$(get_ssl_cert_dir "$NODE_DOMAIN_EFF")
fi
NODE_DOMAIN_ESC="${NODE_DOMAIN_EFF//./\\.}"
ADMIN_SOCK_PATH="/dev/shm/nginx-http.sock"
[ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && ADMIN_SOCK_PATH="/dev/shm/nginx-admin.sock"
: > "/etc/nginx/conf.d/01-main.conf.tmp"
if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ]; then
    cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
server {
    listen ${ADMIN_LOCAL_IP}:80 default_server;
    server_name _;
    access_log off;
    location ^~ /.well-known/acme-challenge/ { root $WEBROOT; default_type "text/plain"; try_files \$uri =404; }
    location / {
        if (\$host = "$PRIMARY_DOMAIN") { return 301 https://\$host\$request_uri; }
        $([ -n "${AGH_DOMAIN:-}" ] && echo "if (\$host = \"$AGH_DOMAIN\") { return 301 https://\$host\$request_uri; }")
        return 444;
    }
}
server {
    listen ${VPN_LOCAL_IP}:80 default_server;
    server_name _;
    access_log off;
    location ^~ /.well-known/acme-challenge/ { root $WEBROOT; default_type "text/plain"; try_files \$uri =404; }
    location / {
        if (\$host = "$NODE_DOMAIN_EFF") { return 301 https://\$host\$request_uri; }
        return 444;
    }
}
EOF
else
    _p80_l4="listen 80 default_server;"
    _p80_v6=""
    if [ "${NET_TOPOLOGY:-single}" = "dual_split" ] && [ -n "${ADMIN_LOCAL_IP:-}" ]; then _p80_l4="listen ${ADMIN_LOCAL_IP}:80 default_server;"; else _p80_v6="${NGINX_V6_80}"; fi
    cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
server {
    ${_p80_l4}
${_p80_v6}
    server_name _;
    access_log off;
    location ^~ /.well-known/acme-challenge/ { root $WEBROOT; default_type "text/plain"; try_files \$uri =404; }
    location / {
        if (\$host = "$PRIMARY_DOMAIN") { return 301 https://\$host\$request_uri; }
        return 444;
    }
}
EOF
fi
FALLBACK_9443_BIND="    listen 127.0.0.1:$REALITY_FALLBACK_PORT ssl default_server proxy_protocol;"
[ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && FALLBACK_9443_BIND=""
cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
server {
    listen unix:${ADMIN_SOCK_PATH} ssl default_server proxy_protocol;
${FALLBACK_9443_BIND}
    server_name _;

    ssl_reject_handshake on;
    ssl_session_tickets off;

    ssl_certificate ${PRIMARY_CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${PRIMARY_CERT_DIR}/privkey.pem;
    root $WEBROOT;
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;
    location = /404.html { root $WEBROOT; internal; }
    location / { return 421; }
    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}

server {
    listen unix:${ADMIN_SOCK_PATH} ssl proxy_protocol;
    http2 on;
    server_name $PRIMARY_DOMAIN;
    set \$sni_mismatch 0;
    if (\$ssl_server_name !~* "^${PRIMARY_DOMAIN_ESC}\$") { set \$sni_mismatch 1; }
    if (\$ssl_server_name = "") { set \$sni_mismatch 0; }
    if (\$uri = /404.html) { set \$sni_mismatch 0; }
    if (\$sni_mismatch = 1) { return 421; }
    root $WEBROOT;
    index index.html;

    ssl_certificate ${PRIMARY_CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${PRIMARY_CERT_DIR}/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
${NGINX_PQ_CURVES_LINE}
    ssl_session_tickets off;
    ssl_session_cache shared:SSL:2m;
    ssl_session_timeout 4h;

    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;

    set \$do_drop 0;
    if (\$badbot) { set \$do_drop 1; }
    if (\$uri = /404.html) { set \$do_drop 0; }
    if (\$do_drop = 1) { return 404; }
    if (\$request_method !~ ^(GET|HEAD|POST)\$) { return 405; }

    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;

    location = ${PANEL_PATH%/} { return 301 ${PANEL_PATH}; }
    location ^~ ${PANEL_PATH} {
        proxy_hide_header Content-Security-Policy;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' ws: wss:; worker-src 'self' blob:; manifest-src 'self'; frame-ancestors 'self';" always;

        limit_req zone=panel burst=40 delay=20;
        proxy_pass http://panel_3xui;
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$connection_upgrade;
    }

EOF
if [ "${NET_TOPOLOGY:-single}" != "dual_iso" ]; then
    cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
    location = ${SUB_PATH%/} { return 301 ${SUB_PATH}; }
    location ^~ ${SUB_PATH} {
        proxy_hide_header Content-Security-Policy;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' ws: wss:; frame-ancestors 'self';" always;

        limit_req zone=subs burst=60 nodelay;
        proxy_pass http://sub_backend;
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Accept-Encoding "";
        gzip off;
        proxy_intercept_errors on;
        error_page 400 403 404 405 421 429 500 502 503 504 =404 /404.html;
    }

    $XHTTP_NGINX_LOC_BLOCK
EOF
fi
cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"

    location = /api/v1/myprivatecloud/auth {
        limit_req zone=sso_auth burst=5 nodelay;
        proxy_pass http://myprivatecloud_core_backend;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    location ^~ /api/v1/myprivatecloud/ {
        proxy_pass http://myprivatecloud_core_backend;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    location ^~ /.well-known/acme-challenge/ {
        root $WEBROOT;
        default_type "text/plain";
        try_files \$uri =404;
    }

    location = /robots.txt {
        root $WEBROOT;
        access_log off;
    }

    location ~ ^/(favicon\\.ico|favicon\\.svg)\$ {
        root $WEBROOT;
        access_log off;
        expires 30d;
    }

    location = / {
        default_type text/html;
        root $WEBROOT;
        try_files /index.html =404;
    }

    location /assets/ {
        root $WEBROOT;
        expires 7d;
        access_log off;
        include /etc/nginx/snippets/hardened-headers.conf;
        add_header Cache-Control "public, max-age=604800, immutable" always;
        try_files \$uri =404;
    }

    location = /404.html {
        root $WEBROOT;
        internal;
    }

    location / {
        try_files /.__mpc_404__ =404;
    }

    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
EOF
if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ]; then
    cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
server {
    listen unix:/dev/shm/nginx-vpn.sock ssl default_server proxy_protocol;
    listen 127.0.0.1:$REALITY_FALLBACK_PORT ssl default_server proxy_protocol;
    server_name _;
    ssl_reject_handshake on;
    ssl_session_tickets off;
    ssl_certificate ${NODE_CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${NODE_CERT_DIR}/privkey.pem;
    root $WEBROOT;
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;
    location = /404.html { root $WEBROOT; internal; }
    location / { return 421; }
    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
server {
    listen unix:/dev/shm/nginx-vpn.sock ssl proxy_protocol;
    http2 on;
    server_name $NODE_DOMAIN_EFF;
    set \$sni_mismatch 0;
    if (\$ssl_server_name !~* "^${NODE_DOMAIN_ESC}\$") { set \$sni_mismatch 1; }
    if (\$ssl_server_name = "") { set \$sni_mismatch 0; }
    if (\$uri = /404.html) { set \$sni_mismatch 0; }
    if (\$sni_mismatch = 1) { return 421; }
    root /var/www/node;
    index index.html;
    ssl_certificate ${NODE_CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${NODE_CERT_DIR}/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
${NGINX_PQ_CURVES_LINE}
    ssl_session_tickets off;
    ssl_session_cache shared:SSL_NODE:2m;
    ssl_session_timeout 4h;
    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
    set \$do_drop 0;
    if (\$badbot) { set \$do_drop 1; }
    if (\$uri = /404.html) { set \$do_drop 0; }
    if (\$do_drop = 1) { return 404; }
    if (\$request_method !~ ^(GET|HEAD|POST)\$) { return 405; }
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;
    location = ${SUB_PATH%/} { return 301 ${SUB_PATH}; }
    location ^~ ${SUB_PATH} {
        proxy_hide_header Content-Security-Policy;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' ws: wss:; frame-ancestors 'self';" always;
        limit_req zone=subs burst=60 nodelay;
        proxy_pass http://sub_backend;
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Accept-Encoding "";
        gzip off;
        proxy_intercept_errors on;
        error_page 400 403 404 405 421 429 500 502 503 504 =404 /404.html;
    }
    $XHTTP_NGINX_LOC_BLOCK
EOF
    if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
        cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
    location ~* ^/dns-query/(?:${AGH_CLIENT_IDS_REGEX})/?\$ {
        if (\$request_method !~ ^(GET|POST)\$) { return 404; }
        limit_req zone=doh burst=500 nodelay;
        proxy_intercept_errors on;
        error_page 400 403 404 405 500 502 503 504 =404 /404.html;
        proxy_pass http://adguard_backend;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto https;
        proxy_buffering off;
    }
    location /dns-query { return 404; }
EOF
    fi
    cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
    location ^~ /.well-known/acme-challenge/ { root $WEBROOT; default_type "text/plain"; try_files \$uri =404; }
    location = /robots.txt { root /var/www/node; access_log off; }
    location ~ ^/(favicon\\.ico|favicon\\.svg)\$ { root /var/www/node; try_files /favicon.svg =404; access_log off; expires 30d; }
    location ~ ^/[a-z0-9_-]+\.css\$ { root /var/www/node; expires 7d; access_log off; include /etc/nginx/snippets/hardened-headers.conf; add_header Cache-Control "public, max-age=604800, immutable" always; try_files \$uri =404; }
    location = / { default_type text/html; root /var/www/node; try_files /index.html =404; }
    location = /404.html { root $WEBROOT; internal; }
    location / { try_files /.__mpc_404__ =404; }
    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
EOF
fi
H2_MASQ_ROOT="$WEBROOT"
H2_MASQ_STATIC_LOC="    location /assets/ { root $WEBROOT; expires 7d; access_log off; include /etc/nginx/snippets/hardened-headers.conf; add_header Cache-Control \"public, max-age=604800, immutable\" always; try_files \$uri =404; }"
if [ "${NET_TOPOLOGY:-single}" = "dual_iso" ]; then
    H2_MASQ_ROOT="/var/www/node"
    H2_MASQ_STATIC_LOC="    location ~ ^/[a-z0-9_-]+\.css\$ { root /var/www/node; expires 7d; access_log off; include /etc/nginx/snippets/hardened-headers.conf; add_header Cache-Control \"public, max-age=604800, immutable\" always; try_files \$uri =404; }"
fi
cat << EOF >> "/etc/nginx/conf.d/01-main.conf.tmp"
server {
    listen 127.0.0.1:8088 default_server;
    server_name _;
    access_log off;
    root ${H2_MASQ_ROOT};
    index index.html;

    add_header X-Frame-Options "DENY" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none';" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;

    if (\$request_method !~ ^(GET|HEAD|POST)\$) { return 405; }
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;

    location = /404.html { root $WEBROOT; internal; }
    location = /robots.txt { root ${H2_MASQ_ROOT}; access_log off; }
    location ~ ^/(favicon\\.ico|favicon\\.svg)\$ { root ${H2_MASQ_ROOT}; try_files /favicon.svg =404; access_log off; expires 30d; }
${H2_MASQ_STATIC_LOC}
    location = / { default_type text/html; root ${H2_MASQ_ROOT}; try_files /index.html =404; }
    location / { return 404; }
}
EOF
mv -f "/etc/nginx/conf.d/01-main.conf.tmp" "/etc/nginx/conf.d/01-main.conf"
chmod 0644 "/etc/nginx/conf.d/01-main.conf" 2>/dev/null || true

sync_nginx_stream_and_steal "bootstrap" "${EXISTING_DB_PATH:-}"

AGH_CERT_DIR=""
if [ "${ENABLE_AGH:-0}" -eq 1 ] && [ -n "${AGH_DOMAIN:-}" ]; then
    AGH_CERT_DIR=$(get_ssl_cert_dir "$AGH_DOMAIN")
fi
if [ "${ENABLE_AGH:-0}" -eq 1 ] && [ -n "$AGH_CERT_DIR" ] && [ -f "${AGH_CERT_DIR}/fullchain.pem" ]; then
    AGH_DOMAIN_ESC="${AGH_DOMAIN//./\\.}"
    AGH_SOCK_PATH="/dev/shm/nginx-http.sock"
    [ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && AGH_SOCK_PATH="/dev/shm/nginx-admin.sock"
    cat << EOF > "/etc/nginx/conf.d/03-adguard.conf.tmp"
map \$http_cookie \$http_cookie_no_sso {
    "~^(.*);[ \t]*agh_sso_token=[^;]*\$" "\$1";
    "~^agh_sso_token=[^;]*;[ \t]*(.*)\$" "\$1";
    "~^agh_sso_token=[^;]*\$" "";
    "~^(.*;[ \t]*)agh_sso_token=[^;]*;[ \t]*(.*)\$" "\$1\$2";
    default \$http_cookie;
}

map \$http_cookie_no_sso \$http_cookie_no_agh {
    "~^(.*);[ \t]*agh_session=[^;]*\$" "\$1";
    "~^agh_session=[^;]*;[ \t]*(.*)\$" "\$1";
    "~^agh_session=[^;]*\$" "";
    "~^(.*;[ \t]*)agh_session=[^;]*;[ \t]*(.*)\$" "\$1\$2";
    default \$http_cookie_no_sso;
}

map "\$agh_sess:\$http_cookie_no_agh" \$agh_merged_cookie {
    ~^:                \$http_cookie_no_sso;
    ~^([^:]+):\$       \$1;
    ~^([^:]+):(.+)\$   "\$1; \$2";
    default            \$http_cookie_no_sso;
}

server {
    listen unix:${AGH_SOCK_PATH} ssl proxy_protocol;
    http2 on;
    server_name $AGH_DOMAIN;
    set \$sni_mismatch 0;
    if (\$ssl_server_name !~* "^${AGH_DOMAIN_ESC}\$") { set \$sni_mismatch 1; }
    if (\$ssl_server_name = "") { set \$sni_mismatch 0; }
    if (\$uri = /404.html) { set \$sni_mismatch 0; }
    if (\$sni_mismatch = 1) { return 421; }
    root $WEBROOT;

    ssl_certificate ${AGH_CERT_DIR}/fullchain.pem;
    ssl_certificate_key ${AGH_CERT_DIR}/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
${NGINX_PQ_CURVES_LINE}
    ssl_session_tickets off;
    ssl_session_cache shared:SSL_AGH:1m;
    recursive_error_pages on;
    ssl_session_timeout 4h;

    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;

    set \$do_drop 0;
    if (\$badbot) { set \$do_drop 1; }
    if (\$uri = /404.html) { set \$do_drop 0; }
    if (\$do_drop = 1) { return 404; }
    error_page 400 403 404 405 413 414 421 429 500 502 503 504 /404.html;

EOF
    if [ "${NET_TOPOLOGY:-single}" != "dual_iso" ]; then
        cat << EOF >> "/etc/nginx/conf.d/03-adguard.conf.tmp"
    location ~* ^/dns-query/(?:${AGH_CLIENT_IDS_REGEX})/?\$ {
        if (\$request_method !~ ^(GET|POST)\$) { return 404; }
        limit_req zone=doh burst=500 nodelay;
        proxy_intercept_errors on;
        error_page 400 403 404 405 500 502 503 504 =404 /404.html;
        proxy_pass http://adguard_backend;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header X-Forwarded-For \$ak_real_ip;
        proxy_set_header X-Forwarded-Proto https;
        proxy_buffering off;
    }
EOF
    fi
    cat << EOF >> "/etc/nginx/conf.d/03-adguard.conf.tmp"

    location /dns-query {
        return 404;
    }

    location = /internal_sso_verify {
        internal;
        proxy_pass http://myprivatecloud_core_backend/api/v1/myprivatecloud/verify-token?\$args;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_set_header X-Original-URI \$request_uri;
        proxy_set_header X-Real-IP \$ak_real_ip;
        proxy_set_header Cookie \$http_cookie;
        proxy_set_header X-Access-Key \$arg_access_key;
    }

    location = /404.html {
        root $WEBROOT;
        internal;
    }

    location @sso_bounce {
        if (\$sso_redir = "1") {
            add_header Set-Cookie \$saved_sso_cookie always;
            add_header Set-Cookie \$agh_cookie always;
            add_header Cache-Control "no-store, private" always;
            add_header X-Frame-Options "SAMEORIGIN" always;
            add_header X-Content-Type-Options "nosniff" always;
            add_header Referrer-Policy "strict-origin-when-cross-origin" always;
            add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
            return 302 https://\$server_name/;
        }
        return 404;
    }

    location / {
        auth_request /internal_sso_verify;
        auth_request_set \$saved_sso_cookie \$upstream_http_set_cookie;
        auth_request_set \$agh_cookie \$upstream_http_x_agh_cookie;
        auth_request_set \$agh_sess \$upstream_http_x_agh_session;
        auth_request_set \$agh_auth \$upstream_http_x_agh_auth;
        auth_request_set \$sso_redir \$upstream_http_x_sso_redir;
        add_header Set-Cookie \$saved_sso_cookie always;
        add_header Set-Cookie \$agh_cookie always;
        error_page 401 = @sso_bounce;
        error_page 403 =404 /404.html;
        error_page 400 404 405 413 414 421 429 500 502 503 504 /404.html;

        proxy_hide_header Content-Security-Policy;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains; preload" always;
        add_header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; frame-ancestors 'self';" always;

        limit_req zone=panel burst=60 delay=30;
        proxy_pass http://adguard_backend;
        proxy_http_version 1.1;
        proxy_set_header Upgrade "";
        proxy_set_header Connection "";
        proxy_set_header Host \$http_host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header Cookie \$agh_merged_cookie;
        proxy_set_header Authorization \$agh_auth;
    }

    error_page 497 @drop_plain;
    location @drop_plain { return 444; }
}
EOF
    mv -f "/etc/nginx/conf.d/03-adguard.conf.tmp" "/etc/nginx/conf.d/03-adguard.conf"
    chmod 0644 "/etc/nginx/conf.d/03-adguard.conf" 2>/dev/null || true
fi

mkdir -p /etc/systemd/system/nginx.service.d/
cat << 'EOF_NGINX_LIM' > /etc/systemd/system/nginx.service.d/10-limits.conf.tmp
[Service]
ExecStartPre=-/bin/rm -f /dev/shm/nginx-http.sock /dev/shm/nginx-admin.sock /dev/shm/nginx-vpn.sock /dev/shm/nginx-drop.sock
LimitNOFILE=1048576
LimitNPROC=512
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
ProtectControlGroups=true
RestrictNamespaces=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=-/var/log/nginx -/var/cache/nginx -/var/lib/nginx -/run -/dev/shm -/var/www/proxy_temp -/var/www/html -/var/www/steal -/var/www/node
EOF_NGINX_LIM
mv -f /etc/systemd/system/nginx.service.d/10-limits.conf.tmp /etc/systemd/system/nginx.service.d/10-limits.conf
chmod 0644 /etc/systemd/system/nginx.service.d/10-limits.conf 2>/dev/null || true
systemctl daemon-reload 2>/dev/null || true

rm -f /dev/shm/nginx-http.sock /dev/shm/nginx-admin.sock /dev/shm/nginx-vpn.sock /dev/shm/nginx-drop.sock 2>/dev/null || true
nginx -t || die "Критическая ошибка синтаксиса Nginx!"
systemctl restart nginx
ok "Внешний шлюз Nginx успешно запущен на порту 443."

# =============================================================
#  ФАЗА 3: ОРХЕСТРАЦИЯ 3X-UI (FULL STAGING), XRAY-CORE И SQLITE
# =============================================================
echo
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  ФАЗА 3: Оркестрация 3X-UI, Xray Core, Pre-Migrate & SQLite         ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

DB_PATH="${EXISTING_DB_PATH:-${XUI_DB_DIR:-/etc/x-ui}/x-ui.db}"
XUI_BIN="/usr/local/x-ui/x-ui"

CUR_XUI_VER=""
if [ -x "$XUI_BIN" ]; then
    CUR_XUI_VER=$("$XUI_BIN" -v 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || echo "")
fi

echo -e "${WHITE}${BOLD}  Выбор синхронизированного профиля 3X-UI + Xray-core:${NC}"
echo -e "  1) ${GREEN}v3.13.5 + комплектный Xray (v26.12.22)${NC} (По умолчанию: выбор разработчика 3X-UI, пины SHA-256)"
echo -e "  2) ${CYAN}v3.12.0 + Xray v26.11.9${NC}  (Консервативный релиз: пины SHA-256)"
echo -e "  3) ${YELLOW}Оставить установленные 3X-UI и Xray без изменений${NC} (только при наличии установленного 3X-UI)"
echo -e "  4) ${WHITE}Последний релиз MHSanaei/3x-ui (GitHub API latest + проверка .sha256)${NC}"
prompt_choice "Выберите целевую связку 3X-UI / Xray" "1" XUI_STACK_CHOICE "1" "2" "3" "4"

XUI_KEEP_BOTH=0
if [ "$XUI_STACK_CHOICE" = "3" ] && [ ! -x "$XUI_BIN" ]; then
    warn "Бинарник 3X-UI ещё не установлен; переключение на профиль [1] v3.13.5."
    XUI_STACK_CHOICE="1"
fi
if [ "$XUI_STACK_CHOICE" = "2" ]; then
    TARGET_XUI_VERSION="v3.12.0"
    TARGET_XRAY_VERSION="v26.11.9"
elif [ "$XUI_STACK_CHOICE" = "3" ]; then
    XUI_KEEP_BOTH=1
    TARGET_XUI_VERSION="v${CUR_XUI_VER:-3.13.5}"
    TARGET_XRAY_VERSION="v26.12.22"
elif [ "$XUI_STACK_CHOICE" = "4" ]; then
    _latest_xui_tag=$(curl -fsSL --connect-timeout 5 -m 10 "https://api.github.com/repos/MHSanaei/3x-ui/releases/latest" 2>/dev/null | jq -r '.tag_name // empty' 2>/dev/null || echo "")
    if [[ ! "$_latest_xui_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        _redir_url=$(curl -fsS -o /dev/null -w '%{url_effective}' -L --connect-timeout 5 -m 10 "https://github.com/MHSanaei/3x-ui/releases/latest" 2>/dev/null || echo "")
        _latest_xui_tag=$(printf '%s' "$_redir_url" | sed -nE 's|.*/releases/tag/(v[0-9]+\.[0-9]+\.[0-9]+).*|\1|p' | head -n1 || echo "")
    fi
    if [[ "$_latest_xui_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        TARGET_XUI_VERSION="$_latest_xui_tag"
        ok "Определён последний релиз MHSanaei/3x-ui: ${TARGET_XUI_VERSION}"
    else
        warn "Не удалось определить latest-тег 3X-UI (API/redirect); используется проверенный релиз v3.13.5."
        TARGET_XUI_VERSION="v3.13.5"
    fi
    TARGET_XRAY_VERSION="v26.12.22"
else
    TARGET_XUI_VERSION="v3.13.5"
    TARGET_XRAY_VERSION="v26.12.22"
fi
export TARGET_XUI_VERSION TARGET_XRAY_VERSION XUI_KEEP_BOTH

XUI_DO_INSTALL_PKG=0
if [ "${XUI_KEEP_BOTH:-0}" -eq 1 ]; then
    XUI_DO_INSTALL_PKG=0
    ok "Сохранены текущие установленные версии 3X-UI (${CUR_XUI_VER:-unknown}) и Xray."
elif [ ! -x "$XUI_BIN" ]; then
    XUI_DO_INSTALL_PKG=1
elif [ "$INSTALL_MODE" = "1" ]; then
    if [ "$CUR_XUI_VER" != "${TARGET_XUI_VERSION#v}" ]; then
        if prompt_yes_no "Обновить установленный пакет 3X-UI (${CUR_XUI_VER:-unknown}) до ${TARGET_XUI_VERSION}?" "y"; then
            XUI_DO_INSTALL_PKG=1
        fi
    fi
elif [ "$INSTALL_MODE" = "2" ]; then
    if [ -n "$CUR_XUI_VER" ] && dpkg --compare-versions "$CUR_XUI_VER" "gt" "${TARGET_XUI_VERSION#v}" 2>/dev/null; then
        warn "В системе установлена 3X-UI v${CUR_XUI_VER}, новее выбранной ${TARGET_XUI_VERSION}. Откат без отката БД опасен (outbounds уже мигрированы)."
        if prompt_yes_no "Сохранить действующую 3X-UI v${CUR_XUI_VER} без даунгрейда?" "y"; then
            XUI_DO_INSTALL_PKG=0
            TARGET_XUI_VERSION="v${CUR_XUI_VER}"
            if dpkg --compare-versions "$CUR_XUI_VER" "ge" "3.13.0" 2>/dev/null; then
                TARGET_XRAY_VERSION="v26.12.22"
            fi
        else
            XUI_DO_INSTALL_PKG=1
        fi
    else
        _xui_def_upd="y"
        if [ -n "$CUR_XUI_VER" ] && [ "$CUR_XUI_VER" = "${TARGET_XUI_VERSION#v}" ]; then
            _xui_def_upd="n"
        fi
        if prompt_yes_no "Установить/обновить полный пакет 3X-UI (${CUR_XUI_VER:-отсутствует} -> ${TARGET_XUI_VERSION}) с сохранением x-ui.db?" "$_xui_def_upd"; then
            XUI_DO_INSTALL_PKG=1
        else
            if [ -n "$CUR_XUI_VER" ] && dpkg --compare-versions "$CUR_XUI_VER" "ge" "3.13.0" 2>/dev/null; then
                TARGET_XUI_VERSION="v${CUR_XUI_VER}"
                TARGET_XRAY_VERSION="v26.12.22"
            elif [ -n "$CUR_XUI_VER" ]; then
                TARGET_XUI_VERSION="v${CUR_XUI_VER}"
                TARGET_XRAY_VERSION="v26.11.9"
            fi
        fi
    fi
fi

if [ "$XUI_DO_INSTALL_PKG" -eq 1 ]; then
    XUI_DL_ARCH="amd64"
    case "$(uname -m)" in
        aarch64|arm64) XUI_DL_ARCH="arm64" ;;
        x86_64) XUI_DL_ARCH="amd64" ;;
        *) die "Неподдерживаемая архитектура для 3X-UI: $(uname -m)" ;;
    esac

    PINNED_XUI_SHA=""
    if [ "$TARGET_XUI_VERSION" = "v3.13.5" ] && [ "$XUI_DL_ARCH" = "amd64" ]; then
        PINNED_XUI_SHA="580cb7efc0e9924b4178216aad043a491cc3fd6ca9020ce2f8db38f1ee883543"
    elif [ "$TARGET_XUI_VERSION" = "v3.13.5" ] && [ "$XUI_DL_ARCH" = "arm64" ]; then
        PINNED_XUI_SHA="cfee1e8ee0c6bae670e668fdf67145d85abb127bacac2217124eebc111335189"
    elif [ "$TARGET_XUI_VERSION" = "v3.13.0" ] && [ "$XUI_DL_ARCH" = "amd64" ]; then
        PINNED_XUI_SHA="7aa3b6126dc28e72605965e239cdb18fff87d065f555ac634694713b74ce3086"
    elif [ "$TARGET_XUI_VERSION" = "v3.13.0" ] && [ "$XUI_DL_ARCH" = "arm64" ]; then
        PINNED_XUI_SHA="0ac5479484ec6256319cf88ffa5e640d941ee243075a4725e465fd17d805d701"
    elif [ "$TARGET_XUI_VERSION" = "v3.12.0" ] && [ "$XUI_DL_ARCH" = "amd64" ]; then
        PINNED_XUI_SHA="1ec662ba9339c97e827e8f6ddf6f3487421203dc95151bb587f68399416bafd2"
    fi

    XUI_TAR="${WORK_DISK_TMP}/x-ui-linux-${XUI_DL_ARCH}.tar.gz"
    rm -f "$XUI_TAR"
    XUI_BASE_URL="https://github.com/MHSanaei/3x-ui/releases/download/${TARGET_XUI_VERSION}/x-ui-linux-${XUI_DL_ARCH}.tar.gz"
    build_github_urls "$XUI_BASE_URL"
    XUI_REL_URLS=("${GH_BUILT_URLS[@]}")
    while ! download_asset "$XUI_TAR" "${XUI_REL_URLS[@]}"; do
        warn "Не удалось загрузить релиз 3X-UI ${TARGET_XUI_VERSION}."
        if ! prompt_yes_no "Повторить попытку загрузки 3X-UI ${TARGET_XUI_VERSION}?" "y"; then
            die "Загрузка 3X-UI отменена."
        fi
    done

    XUI_SAVED_ORIG="${DOWNLOAD_LAST_ORIGIN:-}"
    build_github_urls "${XUI_BASE_URL}.sha256"
    XUI_SHA_URLS=("${GH_BUILT_URLS[@]}")
    DOWNLOAD_LAST_ORIGIN="$XUI_SAVED_ORIG"
    _xui_sha_rc=0
    verify_cross_source_checksum "$XUI_TAR" "$PINNED_XUI_SHA" "sha256" "" "${XUI_SHA_URLS[@]}" || _xui_sha_rc=$?
    if [ "$_xui_sha_rc" -eq 2 ]; then
        rm -f "$XUI_TAR"
        die "КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 3X-UI не прошёл проверку!"
    elif [ "$_xui_sha_rc" -eq 1 ] || [ "$_xui_sha_rc" -eq 10 ]; then
        if ! prompt_yes_no "Продолжить распаковку 3X-UI без независимой верификации SHA-256?" "n"; then
            rm -f "$XUI_TAR"
            die "Установка 3X-UI прервана пользователем."
        fi
    fi

    XUI_UNPACK_DIR="${WORK_DISK_TMP}/xui_pkg_stage"
    rm -rf "$XUI_UNPACK_DIR"
    mkdir -p "$XUI_UNPACK_DIR"
    if ! tar -tzf "$XUI_TAR" >/dev/null 2>&1 || ! tar -zxf "$XUI_TAR" -C "$XUI_UNPACK_DIR" >/dev/null 2>&1 || [ ! -f "${XUI_UNPACK_DIR}/x-ui/x-ui" ]; then
        rm -rf "$XUI_UNPACK_DIR" "$XUI_TAR"
        die "Архив 3X-UI ${TARGET_XUI_VERSION} повреждён или имеет неверную структуру."
    fi
    rm -f "$XUI_TAR"

    systemctl stop x-ui 2>/dev/null || true
    _xw_i=0
    while [ "$_xw_i" -lt 15 ]; do
        pgrep -x x-ui >/dev/null 2>&1 || break
        sleep 1
        _xw_i=$((_xw_i + 1))
    done

    ROLLBACK_ACTIVE=1
    mkdir -p /usr/local/x-ui "${XUI_BIN_DIR:-/usr/local/x-ui/bin}" "${XUI_DB_DIR:-/etc/x-ui}" /etc/systemd/system/x-ui.service.d
    chmod 0700 "${XUI_DB_DIR:-/etc/x-ui}"

    [ -f /usr/local/x-ui/x-ui ] && cp -a /usr/local/x-ui/x-ui /usr/local/x-ui/x-ui.pre_upd.bak 2>/dev/null || true
    [ -f /usr/bin/x-ui ] && cp -a /usr/bin/x-ui /usr/bin/x-ui.pre_upd.bak 2>/dev/null || true
    if [ -f /etc/systemd/system/x-ui.service ]; then
        cp -a /etc/systemd/system/x-ui.service /etc/systemd/system/x-ui.service.pre_upd.bak 2>/dev/null || true
    elif [ ! -f /etc/systemd/system/x-ui.service.pre_upd.bak ]; then
        : > /etc/systemd/system/x-ui.service.pre_upd.absent
    fi
    if [ -f /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf ]; then
        cp -a /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.bak 2>/dev/null || true
    elif [ ! -f /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.bak ]; then
        : > /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.absent
    fi
    [ -f /usr/local/libexec/3x-ui-pg-maintenance ] && cp -a /usr/local/libexec/3x-ui-pg-maintenance /usr/local/libexec/3x-ui-pg-maintenance.pre_upd.bak 2>/dev/null || true

    cp -f "${XUI_UNPACK_DIR}/x-ui/x-ui" /usr/local/x-ui/x-ui.tmp
    chmod 0755 /usr/local/x-ui/x-ui.tmp
    mv -f /usr/local/x-ui/x-ui.tmp /usr/local/x-ui/x-ui

    if [ -f "${XUI_UNPACK_DIR}/x-ui/x-ui.sh" ]; then
        cp -f "${XUI_UNPACK_DIR}/x-ui/x-ui.sh" /usr/bin/x-ui.tmp
        chmod 0755 /usr/bin/x-ui.tmp
        mv -f /usr/bin/x-ui.tmp /usr/bin/x-ui
    fi

    if [ -e /usr/local/libexec/3x-ui-pg-maintenance ] || [ "${XUI_DB_TYPE:-sqlite}" = "postgres" ]; then
        mkdir -p /usr/local/libexec
        cp -f /usr/local/x-ui/x-ui /usr/local/libexec/3x-ui-pg-maintenance.tmp
        chmod 0755 /usr/local/libexec/3x-ui-pg-maintenance.tmp
        mv -f /usr/local/libexec/3x-ui-pg-maintenance.tmp /usr/local/libexec/3x-ui-pg-maintenance
    fi

    if [ -f "${XUI_UNPACK_DIR}/x-ui/x-ui.service.debian" ]; then
        cp -f "${XUI_UNPACK_DIR}/x-ui/x-ui.service.debian" /etc/systemd/system/x-ui.service.tmp
        chmod 0644 /etc/systemd/system/x-ui.service.tmp
        mv -f /etc/systemd/system/x-ui.service.tmp /etc/systemd/system/x-ui.service
    fi
    rm -f /usr/local/x-ui/x-ui.service.debian /usr/local/x-ui/x-ui.service.arch /usr/local/x-ui/x-ui.service.rhel 2>/dev/null || true

    _xui_pkg_bin_dst="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
    rm -rf "${WORK_DISK_TMP}/xui_bundled_dat" "${WORK_DISK_TMP}/xui_bundled_xray"
    mkdir -p "${WORK_DISK_TMP}/xui_bundled_dat"
    chmod 0700 "${WORK_DISK_TMP}/xui_bundled_dat"
    shopt -s nullglob
    for _gd_path in "${XUI_UNPACK_DIR}/x-ui/bin/"*.dat; do
        [ -s "$_gd_path" ] || continue
        _gd="$(basename "$_gd_path")"
        cp -f "$_gd_path" "${WORK_DISK_TMP}/xui_bundled_dat/${_gd}"
        chmod 0644 "${WORK_DISK_TMP}/xui_bundled_dat/${_gd}"
    done
    for _bx_cand in "${XUI_UNPACK_DIR}/x-ui/bin/xray-linux-amd64" "${XUI_UNPACK_DIR}/x-ui/bin/xray-linux-arm64" "${XUI_UNPACK_DIR}/x-ui/bin/xray-linux-arm64-v8a" "${XUI_UNPACK_DIR}/x-ui/bin/xray"; do
        if [ -s "$_bx_cand" ]; then
            cp -f "$_bx_cand" "${WORK_DISK_TMP}/xui_bundled_xray"
            chmod 0700 "${WORK_DISK_TMP}/xui_bundled_xray"
            break
        fi
    done
    for _mtg_path in "${XUI_UNPACK_DIR}/x-ui/bin/"mtg-linux-*; do
        [ -f "$_mtg_path" ] || continue
        _mtg_n="$(basename "$_mtg_path")"
        _dst_m="${_xui_pkg_bin_dst}/${_mtg_n}"
        if [ -e "$_dst_m" ] && [ ! -e "${_dst_m}.pre_upd.bak" ]; then
            cp -a "$_dst_m" "${_dst_m}.pre_upd.bak" 2>/dev/null || true
        fi
        cp -f "$_mtg_path" "${_dst_m}.tmp"
        chmod 0755 "${_dst_m}.tmp"
        mv -f "${_dst_m}.tmp" "$_dst_m"
    done
    shopt -u nullglob

    if [ ! -f /etc/default/x-ui ]; then
        cat << 'EOF_XUI_DEF' > /etc/default/x-ui.tmp
XUI_ENABLE_FAIL2BAN=false
XUI_LOG_FOLDER=/run/x-ui
EOF_XUI_DEF
        chmod 0644 /etc/default/x-ui.tmp
        mv -f /etc/default/x-ui.tmp /etc/default/x-ui
        XUI_LOG_DIR="/run/x-ui"
    fi

    rm -rf "$XUI_UNPACK_DIR"
    systemctl daemon-reload
    systemctl enable x-ui >/dev/null 2>&1 || true
    ok "Полный дистрибутив 3X-UI ${TARGET_XUI_VERSION} установлен через staging."
fi

mkdir -p /etc/systemd/system/x-ui.service.d
_rw_paths_str="-${XUI_DB_DIR:-/etc/x-ui} -${XUI_LOG_DIR:-/var/log/x-ui} -${XUI_BIN_DIR:-/usr/local/x-ui/bin} -/usr/local/x-ui -/run/x-ui -/tmp"
_sysd_ver=$(systemctl --version 2>/dev/null | awk 'NR==1{print $2}' || echo "250")
cat << EOF_SANDBOX_DROPIN > /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.tmp
# Managed by Hardened Master Engine v4.5.0 (synced with /etc/default/x-ui)
[Service]
ReadWritePaths=${_rw_paths_str}
EOF_SANDBOX_DROPIN
if [[ "$_sysd_ver" =~ ^[0-9]+$ ]] && [ "$_sysd_ver" -ge 239 ]; then
    cat << 'EOF_SYSCALL_FLT' >> /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.tmp
SystemCallFilter=@system-service
SystemCallErrorNumber=EPERM
EOF_SYSCALL_FLT
fi
chmod 0644 /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.tmp
mv -f /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.tmp /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf

if [ "$INSTALL_MODE" = "2" ]; then
    for alt_db in "${XUI_DB_DIR:-/etc/x-ui}/x-ui.db" "$DB_PATH" "/etc/x-ui/x-ui.db" "/usr/local/x-ui/bin/x-ui.db" "/etc/x-ui/db/x-ui.db"; do
        if [ -f "$alt_db" ]; then DB_PATH="$alt_db"; break; fi
    done
    XUI_DB_DIR="$(dirname "$DB_PATH")"
    export XUI_DB_DIR
    if [ -f /etc/default/x-ui ]; then
        _cur_xui_dbf=$(awk -F= '/^[[:space:]]*XUI_DB_FOLDER=/{v=$2; gsub(/[[:space:]"\047]/, "", v); print v; exit}' /etc/default/x-ui 2>/dev/null || echo "")
        if [ "$_cur_xui_dbf" != "$XUI_DB_DIR" ]; then
            awk -v d="$XUI_DB_DIR" 'BEGIN{f=0} /^[[:space:]]*XUI_DB_FOLDER=/{print "XUI_DB_FOLDER=" d; f=1; next} {print} END{if(!f) print "XUI_DB_FOLDER=" d}' /etc/default/x-ui > /etc/default/x-ui.tmp
            chmod 0644 /etc/default/x-ui.tmp
            mv -f /etc/default/x-ui.tmp /etc/default/x-ui
        fi
    fi
else
    DB_PATH="${XUI_DB_DIR:-/etc/x-ui}/x-ui.db"
fi

systemctl stop x-ui 2>/dev/null || true
_xw_i2=0
while [ "$_xw_i2" -lt 15 ]; do
    pgrep -x x-ui >/dev/null 2>&1 || break
    sleep 1
    _xw_i2=$((_xw_i2 + 1))
done

if [ -f "$DB_PATH" ]; then
    sqlite3 -cmd ".timeout 10000" "$DB_PATH" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null 2>&1 || true
    cp -a "$DB_PATH" "$XUI_PRE_BAK" 2>/dev/null || true
    chmod 600 "$XUI_PRE_BAK" 2>/dev/null || true
    ROLLBACK_ACTIVE=1
fi

if [ "$INSTALL_MODE" = "1" ]; then
    for old_db in "$DB_PATH" "/etc/x-ui/x-ui.db" "/usr/local/x-ui/bin/x-ui.db" "/etc/x-ui/db/x-ui.db"; do
        if [ -f "$old_db" ]; then
            cp -a "$old_db" "${old_db}.pre_clean.bak" 2>/dev/null || true
            chmod 0600 "${old_db}.pre_clean.bak" 2>/dev/null || true
            rm -f "$old_db" "${old_db}-wal" "${old_db}-shm"
        fi
    done
    mkdir -p "$(dirname "$DB_PATH")"
    chmod 0700 "$(dirname "$DB_PATH")"
    log "Инициализация чистой эталонной схемы БД (x-ui migrate)..."
    XUI_DB_FOLDER="$(dirname "$DB_PATH")" "$XUI_BIN" migrate
    if ! XUI_DB_FOLDER="$(dirname "$DB_PATH")" "$XUI_BIN" setting -username "${ADMIN_USER}" -password "${ADMIN_PASS}" -webBasePath "${RAW_PATH}" -port "${PANEL_PORT}" >/dev/null 2>&1; then
        warn "CLI x-ui setting вернул предупреждение; параметры панели будут синхронизированы напрямую в Stage 1."
    fi
elif [ "$INSTALL_MODE" = "2" ] && [ -f "$DB_PATH" ]; then
    MIGRATE_RUN_DB_SYNC=1
    if [ "${XUI_DO_INSTALL_PKG:-0}" -eq 0 ]; then
        if ! prompt_yes_no "Выполнить pre-migration санацию и x-ui migrate перед синхронизацией (n = пропустить миграцию схемы x-ui.db)?" "y"; then
            MIGRATE_RUN_DB_SYNC=0
            ok "Pre-migration санация и x-ui migrate пропущены по выбору пользователя."
        fi
    fi
    if [ "$MIGRATE_RUN_DB_SYNC" -eq 1 ]; then
    log "Pre-Migration санация унаследованной БД (сироты, JSON-типы, легаси-ключи) перед x-ui migrate..."
    DB_PATH="$DB_PATH" python3 - << 'EOF_PRE_MIG_HEAL'
import json, os, secrets, sqlite3

db_p = os.environ["DB_PATH"]
conn = sqlite3.connect(db_p, timeout=30.0)
cur = conn.cursor()
cur.execute("PRAGMA busy_timeout = 30000")
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}

if "client_traffics" in tables and "inbounds" in tables:
    cur.execute("DELETE FROM client_traffics WHERE inbound_id NOT IN (SELECT id FROM inbounds)")

if "client_inbounds" in tables and "inbounds" in tables and "clients" in tables:
    cur.execute("DELETE FROM client_inbounds WHERE inbound_id <= 0 OR client_id <= 0")
    cur.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
    cur.execute("DELETE FROM client_inbounds WHERE client_id NOT IN (SELECT id FROM clients)")

if "clients" in tables:
    cl_cols = {r[1] for r in cur.execute("PRAGMA table_info(clients)").fetchall()}
    if "group" in cl_cols and "group_name" in cl_cols:
        cur.execute('UPDATE clients SET group_name = "group" WHERE (group_name IS NULL OR group_name = "") AND "group" IS NOT NULL AND "group" != ""')
        try:
            cur.execute('ALTER TABLE clients DROP COLUMN "group"')
        except Exception:
            pass

if "inbounds" in tables:
    for ib_id, s_raw in cur.execute("SELECT id, settings FROM inbounds").fetchall():
        if not s_raw:
            continue
        try:
            s_obj = json.loads(s_raw)
        except Exception:
            continue
        if not isinstance(s_obj, dict) or not isinstance(s_obj.get("clients"), list):
            continue
        changed = False
        seen_keys = set()
        deduped = []
        for cl in s_obj["clients"]:
            if not isinstance(cl, dict):
                changed = True
                continue
            em_k = str(cl.get("email") or "").strip().lower()
            id_k = str(cl.get("id") or "").strip().lower()
            uk = ("e:" + em_k) if em_k else (("i:" + id_k) if id_k else "")
            if uk and uk in seen_keys:
                changed = True
                continue
            if uk:
                seen_keys.add(uk)
            tgv = cl.get("tgId")
            if tgv is not None and (isinstance(tgv, bool) or not isinstance(tgv, int)):
                try:
                    cl["tgId"] = int(str(tgv).strip()) if str(tgv).strip() else 0
                except Exception:
                    cl["tgId"] = 0
                changed = True
            if not cl.get("subId"):
                cl["subId"] = secrets.token_hex(8)
                changed = True
            deduped.append(cl)
        if changed:
            s_obj["clients"] = deduped
            cur.execute("UPDATE inbounds SET settings = ? WHERE id = ?", (json.dumps(s_obj, ensure_ascii=False), ib_id))

if "hosts" in tables:
    h_cols = {r[1] for r in cur.execute("PRAGMA table_info(hosts)").fetchall()}
    for col_arr in ("alpn", "pinned_peer_cert_sha256"):
        if col_arr in h_cols:
            for hid, raw_v in cur.execute(f"SELECT id, {col_arr} FROM hosts").fetchall():
                if raw_v is None or str(raw_v).strip() == "":
                    continue
                sv = str(raw_v).strip()
                try:
                    pv = json.loads(sv)
                    if isinstance(pv, list):
                        continue
                    new_v = json.dumps([str(pv).strip()]) if str(pv).strip() else "[]"
                except Exception:
                    new_v = json.dumps([x.strip() for x in sv.split(",") if x.strip()])
                cur.execute(f"UPDATE hosts SET {col_arr} = ? WHERE id = ?", (new_v, hid))

if "settings" in tables:
    has_rt = cur.execute("SELECT 1 FROM settings WHERE key = 'remarkTemplate' LIMIT 1").fetchone() is not None
    if has_rt:
        cur.execute("DELETE FROM settings WHERE key = 'subRemarkModel'")

conn.commit()
try:
    cur.execute("PRAGMA wal_checkpoint(TRUNCATE)")
except Exception:
    pass
conn.close()
EOF_PRE_MIG_HEAL

    log "Запуск нативного мигратора 3X-UI (x-ui migrate) до старта службы..."
    XUI_DB_FOLDER="$(dirname "$DB_PATH")" "$XUI_BIN" migrate
    fi
fi
if [ "$INSTALL_MODE" = "2" ] && [ "${MIGRATE_RUN_DB_SYNC:-1}" -eq 0 ]; then
    ok "База SQLite 3X-UI сохранена без запуска миграции схемы: $DB_PATH"
else
    ok "База SQLite 3X-UI готова и мигрирована: $DB_PATH"
fi

KEEP_CURRENT_XRAY=0
SYS_ARCH=$(uname -m)
case "$SYS_ARCH" in
    x86_64)
        XRAY_ZIP_ARCH="64"
        XRAY_BIN_NAMES=("xray-linux-amd64" "xray")
        ;;
    aarch64|arm64)
        XRAY_ZIP_ARCH="arm64-v8a"
        XRAY_BIN_NAMES=("xray-linux-arm64" "xray-linux-arm64-v8a" "xray")
        ;;
    *)
        die "Архитектура процессора $SYS_ARCH не поддерживается!"
        ;;
esac

XRAY_BIN=""
for _xb_name in "${XRAY_BIN_NAMES[@]}"; do
    if [ -x "${XUI_BIN_DIR:-/usr/local/x-ui/bin}/${_xb_name}" ]; then
        XRAY_BIN="${XUI_BIN_DIR:-/usr/local/x-ui/bin}/${_xb_name}"
        break
    fi
done
XRAY_BIN="${XRAY_BIN:-${XUI_BIN_DIR:-/usr/local/x-ui/bin}/${XRAY_BIN_NAMES[0]}}"

if [ -s "${WORK_DISK_TMP}/xui_bundled_xray" ]; then
    BUNDLED_XRAY_RAW=$("${WORK_DISK_TMP}/xui_bundled_xray" version 2>/dev/null | awk 'NR==1 {print $2; exit}' | tr -d 'v\r\n' || echo "")
    if [[ "$BUNDLED_XRAY_RAW" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
        TARGET_XRAY_VERSION="v${BUNDLED_XRAY_RAW}"
        ok "Комплектное ядро Xray из пакета 3X-UI ${TARGET_XUI_VERSION}: ${TARGET_XRAY_VERSION}"
    else
        rm -f "${WORK_DISK_TMP}/xui_bundled_xray"
    fi
fi

if [ "${XUI_KEEP_BOTH:-0}" -eq 1 ] && [ ! -x "$XRAY_BIN" ]; then
    warn "Бинарник Xray-core отсутствует; будет выполнена загрузка ${TARGET_XRAY_VERSION}."
    XUI_KEEP_BOTH=0
fi

if [ -x "$XRAY_BIN" ]; then
    CUR_XRAY_RAW=$("$XRAY_BIN" version 2>/dev/null | awk 'NR==1 {print $2; exit}' | tr -d 'v\r\n' || echo "0")
    if [ "${XUI_KEEP_BOTH:-0}" -eq 1 ]; then
        KEEP_CURRENT_XRAY=1
        ok "Сохранено текущее ядро Xray v${CUR_XRAY_RAW} (выбран профиль 3)."
    elif [ "$CUR_XRAY_RAW" = "${TARGET_XRAY_VERSION#v}" ]; then
        KEEP_CURRENT_XRAY=1
        ok "Ядро Xray v${CUR_XRAY_RAW} уже соответствует целевому ${TARGET_XRAY_VERSION}."
    elif [ "$INSTALL_MODE" = "2" ] && [[ "$CUR_XRAY_RAW" =~ ^[0-9]+(\.[0-9]+)+$ ]] && dpkg --compare-versions "$CUR_XRAY_RAW" "gt" "${TARGET_XRAY_VERSION#v}"; then
        warn "В системе установлено ядро Xray v${CUR_XRAY_RAW} (новее целевого ${TARGET_XRAY_VERSION})."
        if prompt_yes_no "Сохранить действующее ядро Xray v${CUR_XRAY_RAW} без отката на ${TARGET_XRAY_VERSION}?" "y"; then
            KEEP_CURRENT_XRAY=1
            ok "Сохранено действующее ядро Xray v${CUR_XRAY_RAW}."
        fi
    fi
    if [ "$KEEP_CURRENT_XRAY" -eq 1 ]; then
        _xb_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
        _primary_xb="${XRAY_BIN_NAMES[0]}"
        _primary_xb_path="${_xb_dir}/${_primary_xb}"
        if [ "$XRAY_BIN" != "$_primary_xb_path" ]; then
            if { [ -e "$_primary_xb_path" ] || [ -L "$_primary_xb_path" ]; } && [ ! -e "${_primary_xb_path}.pre_upd.bak" ] && [ ! -L "${_primary_xb_path}.pre_upd.bak" ]; then
                cp -aP "$_primary_xb_path" "${_primary_xb_path}.pre_upd.bak" 2>/dev/null || true
            fi
            cp -f "$XRAY_BIN" "${_primary_xb_path}.tmp"
            chmod 755 "${_primary_xb_path}.tmp"
            mv -f "${_primary_xb_path}.tmp" "$_primary_xb_path"
            XRAY_BIN="$_primary_xb_path"
        fi
        for _xb_sync in "${XRAY_BIN_NAMES[@]:1}"; do
            _xb_dst="${_xb_dir}/${_xb_sync}"
            if [ ! -L "$_xb_dst" ] || [ "$(readlink "$_xb_dst" 2>/dev/null || echo "")" != "$_primary_xb" ]; then
                if { [ -e "$_xb_dst" ] || [ -L "$_xb_dst" ]; } && [ ! -e "${_xb_dst}.pre_upd.bak" ] && [ ! -L "${_xb_dst}.pre_upd.bak" ]; then
                    cp -aP "$_xb_dst" "${_xb_dst}.pre_upd.bak" 2>/dev/null || true
                fi
                ln -sfn "$_primary_xb" "${_xb_dst}.tmp"
                mv -Tf "${_xb_dst}.tmp" "$_xb_dst"
            fi
        done
    fi
fi

if [ "$KEEP_CURRENT_XRAY" -eq 0 ] && [ "${XUI_KEEP_BOTH:-0}" -eq 0 ] && [ -s "${WORK_DISK_TMP}/xui_bundled_xray" ]; then
    log "Установка комплектного ядра Xray ${TARGET_XRAY_VERSION} (рекомендуемое разработчиком 3X-UI ${TARGET_XUI_VERSION})..."
    _xb_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
    _primary_xb="${XRAY_BIN_NAMES[0]}"
    _primary_xb_path="${_xb_dir}/${_primary_xb}"
    mkdir -p "$_xb_dir"
    if { [ -e "$_primary_xb_path" ] || [ -L "$_primary_xb_path" ]; } && [ ! -e "${_primary_xb_path}.pre_upd.bak" ] && [ ! -L "${_primary_xb_path}.pre_upd.bak" ]; then
        cp -aP "$_primary_xb_path" "${_primary_xb_path}.pre_upd.bak" 2>/dev/null || true
    fi
    cp -f "${WORK_DISK_TMP}/xui_bundled_xray" "${_primary_xb_path}.tmp"
    chmod 755 "${_primary_xb_path}.tmp"
    mv -f "${_primary_xb_path}.tmp" "$_primary_xb_path"
    for bin_name in "${XRAY_BIN_NAMES[@]:1}"; do
        _alias_dst="${_xb_dir}/${bin_name}"
        if { [ -e "$_alias_dst" ] || [ -L "$_alias_dst" ]; } && [ ! -e "${_alias_dst}.pre_upd.bak" ] && [ ! -L "${_alias_dst}.pre_upd.bak" ]; then
            cp -aP "$_alias_dst" "${_alias_dst}.pre_upd.bak" 2>/dev/null || true
        fi
        ln -sfn "$_primary_xb" "${_alias_dst}.tmp"
        mv -Tf "${_alias_dst}.tmp" "$_alias_dst"
    done
    XRAY_BIN="$_primary_xb_path"
    KEEP_CURRENT_XRAY=1
    ok "Комплектное ядро Xray ${TARGET_XRAY_VERSION} установлено в ${_primary_xb_path} (алиасы -> symlink)."
fi

if [ "$KEEP_CURRENT_XRAY" -eq 0 ] && [ "${XUI_KEEP_BOTH:-0}" -eq 0 ]; then
    log "Инспекция архитектуры и установка Xray Core ${TARGET_XRAY_VERSION}..."

    PINNED_XRAY_SHA=""
    if [ "$TARGET_XRAY_VERSION" = "v26.11.9" ] && [ "$XRAY_ZIP_ARCH" = "64" ]; then
        PINNED_XRAY_SHA="b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82"
    fi

    XRAY_ZIP="${WORK_DISK_TMP}/xray-${TARGET_XRAY_VERSION}.zip"
    export XRAY_ZIP
    rm -f "$XRAY_ZIP"

    XRAY_BASE_URL="https://github.com/XTLS/Xray-core/releases/download/${TARGET_XRAY_VERSION}/Xray-linux-${XRAY_ZIP_ARCH}.zip"
    build_github_urls "$XRAY_BASE_URL"
    XRAY_URLS=("${GH_BUILT_URLS[@]}")

    while ! download_asset "$XRAY_ZIP" "${XRAY_URLS[@]}"; do
        warn "Не удалось загрузить бинарник Xray-core (${TARGET_XRAY_VERSION})."
        if ! prompt_yes_no "Повторить попытку загрузки Xray-core?" "y"; then
            exit 1
        fi
    done

    XRAY_SAVED_ORIG="${DOWNLOAD_LAST_ORIGIN:-}"
    build_github_urls "${XRAY_BASE_URL}.dgst"
    XRAY_DGST_URLS=("${GH_BUILT_URLS[@]}")
    DOWNLOAD_LAST_ORIGIN="$XRAY_SAVED_ORIG"
    _xray_sha_rc=0
    verify_cross_source_checksum "$XRAY_ZIP" "$PINNED_XRAY_SHA" "dgst" "" "${XRAY_DGST_URLS[@]}" || _xray_sha_rc=$?
    if [ "$_xray_sha_rc" -eq 2 ]; then
        rm -f "$XRAY_ZIP"
        die "КРИТИЧЕСКАЯ ОШИБКА SUPPLY CHAIN: SHA-256 Xray-core не прошёл проверку!"
    elif [ "$_xray_sha_rc" -eq 1 ] || [ "$_xray_sha_rc" -eq 10 ]; then
        if ! prompt_yes_no "Продолжить установку Xray-core без независимой верификации SHA-256?" "n"; then
            rm -f "$XRAY_ZIP"
            die "Установка Xray-core прервана пользователем."
        fi
    fi

    XRAY_EXTRACT_DIR="${WORK_DISK_TMP}/xray_unpack"
    export XRAY_EXTRACT_DIR
    rm -rf "$XRAY_EXTRACT_DIR"
    python3 - << 'EOF_ZIP'
import zipfile, os
zip_path = os.environ["XRAY_ZIP"]
extract_dir = os.environ["XRAY_EXTRACT_DIR"]
os.makedirs(extract_dir, exist_ok=True)
with zipfile.ZipFile(zip_path, 'r') as zip_ref:
    bad_member = zip_ref.testzip()
    if bad_member is not None:
        raise RuntimeError(f"Повреждённый элемент ZIP: {bad_member}")
    zip_ref.extractall(extract_dir)
EOF_ZIP
    rm -f "$XRAY_ZIP"

    _xb_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
    _primary_xb="${XRAY_BIN_NAMES[0]}"
    _primary_xb_path="${_xb_dir}/${_primary_xb}"
    mkdir -p "$_xb_dir"
    if [ -f "$XRAY_EXTRACT_DIR/xray" ]; then
        if { [ -e "$_primary_xb_path" ] || [ -L "$_primary_xb_path" ]; } && [ ! -e "${_primary_xb_path}.pre_upd.bak" ] && [ ! -L "${_primary_xb_path}.pre_upd.bak" ]; then
            cp -aP "$_primary_xb_path" "${_primary_xb_path}.pre_upd.bak" 2>/dev/null || true
        fi
        cp -f "$XRAY_EXTRACT_DIR/xray" "${_primary_xb_path}.tmp"
        chmod 755 "${_primary_xb_path}.tmp"
        mv -f "${_primary_xb_path}.tmp" "$_primary_xb_path"
        for bin_name in "${XRAY_BIN_NAMES[@]:1}"; do
            _alias_dst="${_xb_dir}/${bin_name}"
            if { [ -e "$_alias_dst" ] || [ -L "$_alias_dst" ]; } && [ ! -e "${_alias_dst}.pre_upd.bak" ] && [ ! -L "${_alias_dst}.pre_upd.bak" ]; then
                cp -aP "$_alias_dst" "${_alias_dst}.pre_upd.bak" 2>/dev/null || true
            fi
            ln -sfn "$_primary_xb" "${_alias_dst}.tmp"
            mv -Tf "${_alias_dst}.tmp" "$_alias_dst"
        done
        for _gf in geoip.dat geosite.dat; do
            if [ -f "$XRAY_EXTRACT_DIR/${_gf}" ] && [ ! -s "${_xb_dir}/${_gf}" ]; then
                cp -f "$XRAY_EXTRACT_DIR/${_gf}" "${_xb_dir}/${_gf}.tmp"
                chmod 0644 "${_xb_dir}/${_gf}.tmp"
                mv -f "${_xb_dir}/${_gf}.tmp" "${_xb_dir}/${_gf}"
            fi
        done
        rm -rf "$XRAY_EXTRACT_DIR"
        ok "Ядро Xray ${TARGET_XRAY_VERSION} зафиксировано в ${_xb_dir}/${_primary_xb} (алиасы -> symlink)."
    else
        die "Не найден бинарный файл xray!"
    fi

    XRAY_BIN=""
    for _xb_cand in "${_xb_dir}/${_primary_xb}" "${_xb_dir}/xray-linux-amd64" "${_xb_dir}/xray-linux-arm64" "${_xb_dir}/xray-linux-arm64-v8a" "${_xb_dir}/xray"; do
        if [ -x "$_xb_cand" ]; then
            XRAY_BIN="$_xb_cand"
            break
        fi
    done
    XRAY_BIN="${XRAY_BIN:-$_primary_xb_path}"
fi

GEO_ASSET_DIR="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
mkdir -p "$GEO_ASSET_DIR"

_fetch_geofile_verified() {
    local geo_fn="$1"
    local repo_owner="$2"
    local repo_name="$3"
    local raw_branch="$4"
    local src_name="$5"
    local req_flag="${6:-0}"
    local dst_p="${GEO_ASSET_DIR}/${geo_fn}"
    local tmp_p="${dst_p}.tmp"
    local rel_url="https://github.com/${repo_owner}/${repo_name}/releases/latest/download/${src_name}"
    local -a dl_urls=()
    local -a sha_urls=()
    local saved_orig=""
    local sha_rc=0

    build_github_urls "$rel_url"
    dl_urls=("${GH_BUILT_URLS[@]}")
    if [ -n "$raw_branch" ]; then
        build_raw_cdn_urls "$repo_owner" "$repo_name" "$raw_branch" "$src_name"
        dl_urls+=("${RAW_BUILT_URLS[@]}")
    fi
    rm -f "$tmp_p"
    log "Загрузка геобазы ${geo_fn} (${repo_owner}/${repo_name})..."
    if ! download_asset "$tmp_p" "${dl_urls[@]}"; then
        rm -f "$tmp_p"
        if [ "$req_flag" -eq 1 ]; then
            warn "Не удалось загрузить обязательную геобазу ${geo_fn}."
        else
            warn "Пропуск дополнительной геобазы ${geo_fn} (источник недоступен)."
        fi
        return 1
    fi
    saved_orig="${DOWNLOAD_LAST_ORIGIN:-}"
    build_github_urls "${rel_url}.sha256sum"
    sha_urls=("${GH_BUILT_URLS[@]}")
    if [ -n "$raw_branch" ]; then
        build_raw_cdn_urls "$repo_owner" "$repo_name" "$raw_branch" "${src_name}.sha256sum"
        sha_urls+=("${RAW_BUILT_URLS[@]}")
    fi
    DOWNLOAD_LAST_ORIGIN="$saved_orig"
    verify_cross_source_checksum "$tmp_p" "" "sha256sum" "" "${sha_urls[@]}" || sha_rc=$?
    if [ "$sha_rc" -eq 2 ]; then
        rm -f "$tmp_p"
        die "ОШИБКА SUPPLY CHAIN: SHA-256 ${geo_fn} не совпал!"
    elif [ "$sha_rc" -eq 1 ] || [ "$sha_rc" -eq 10 ]; then
        if [ "$req_flag" -eq 1 ]; then
            if ! prompt_yes_no "Установить ${geo_fn} без независимой проверки SHA-256 (код ${sha_rc})?" "n"; then
                rm -f "$tmp_p"
                return 1
            fi
        else
            warn "Геобаза ${geo_fn} не прошла независимую проверку SHA-256 (код ${sha_rc}); файл пропущен."
            rm -f "$tmp_p"
            return 1
        fi
    fi
    if [ -e "$dst_p" ] && [ ! -e "${dst_p}.pre_upd.bak" ]; then
        cp -a "$dst_p" "${dst_p}.pre_upd.bak" 2>/dev/null || true
    fi
    chmod 0644 "$tmp_p"
    mv -f "$tmp_p" "$dst_p"
    ok "Геобаза ${geo_fn} установлена в ${GEO_ASSET_DIR}/."
    return 0
}

_install_bundled_geo_if_avail() {
    local geo_fn="$1"
    local b_src="${WORK_DISK_TMP}/xui_bundled_dat/${geo_fn}"
    local dst_p="${GEO_ASSET_DIR}/${geo_fn}"
    [ -s "$b_src" ] || return 1
    if [ -e "$dst_p" ] && [ ! -e "${dst_p}.pre_upd.bak" ]; then
        cp -a "$dst_p" "${dst_p}.pre_upd.bak" 2>/dev/null || true
    fi
    cp -f "$b_src" "${dst_p}.tmp"
    chmod 0644 "${dst_p}.tmp"
    mv -f "${dst_p}.tmp" "$dst_p"
    ok "Геобаза ${geo_fn} установлена из проверенного архива 3X-UI."
    return 0
}

echo
echo -e "${WHITE}${BOLD}  Политика обновления геобаз Xray (источники разработчика 3X-UI):${NC}"
if [ "${TOTAL_RAM_MB:-1024}" -lt 1400 ]; then
    warn "Профиль ОЗУ ${TOTAL_RAM_MB} MB: geosite_RU.dat (~74-90 MB) может повысить риск OOM в cgroup x-ui."
fi
echo -e "  1) ${GREEN}Обновить ВСЕ (Global + RU + IR) до последних версий${NC} (по умолчанию; бэкап *.pre_upd.bak)"
echo -e "  2) ${CYAN}Обновить только Global (Loyalsoldier), RU и IR оставить текущие${NC}"
echo -e "  3) ${YELLOW}Оставить все текущие геобазы без изменений${NC} (докачать только отсутствующие обязательные)"
echo -e "  4) ${WHITE}Выбрать вручную по каждому набору (Global / RU / IR)${NC}"
prompt_choice "Выберите политику обновления геобаз" "1" GEO_POLICY_CHOICE "1" "2" "3" "4"

GEO_GLOBAL_UPD=1
GEO_RU_UPD=1
GEO_IR_UPD=1
case "$GEO_POLICY_CHOICE" in
    2) GEO_GLOBAL_UPD=1; GEO_RU_UPD=0; GEO_IR_UPD=0 ;;
    3) GEO_GLOBAL_UPD=0; GEO_RU_UPD=0; GEO_IR_UPD=0 ;;
    4)
        prompt_yes_no "  Обновить Global (geoip.dat, geosite.dat — Loyalsoldier)?" "y" && GEO_GLOBAL_UPD=1 || GEO_GLOBAL_UPD=0
        prompt_yes_no "  Установить / обновить RU (geoip_RU.dat, geosite_RU.dat — runetfreedom)?" "y" && GEO_RU_UPD=1 || GEO_RU_UPD=0
        prompt_yes_no "  Установить / обновить IR (geoip_IR.dat, geosite_IR.dat — FDeghy)?" "y" && GEO_IR_UPD=1 || GEO_IR_UPD=0
        ;;
esac

_gs_sz=0
if [ -s "${GEO_ASSET_DIR}/geosite.dat" ]; then
    _gs_sz=$(stat -c %s "${GEO_ASSET_DIR}/geosite.dat" 2>/dev/null || echo "0")
fi

for _glb_geo in geoip.dat geosite.dat; do
    if [ "$GEO_GLOBAL_UPD" -eq 1 ] || [ ! -s "${GEO_ASSET_DIR}/${_glb_geo}" ]; then
        _glb_req=0
        if [ ! -s "${GEO_ASSET_DIR}/${_glb_geo}" ]; then
            _glb_req=1
        fi
        if ! _fetch_geofile_verified "$_glb_geo" "Loyalsoldier" "v2ray-rules-dat" "release" "$_glb_geo" "$_glb_req"; then
            if ! _install_bundled_geo_if_avail "$_glb_geo" && [ -s "${GEO_ASSET_DIR}/${_glb_geo}" ]; then
                warn "Сохранена существующая геобаза ${_glb_geo}."
            fi
        fi
    elif [ "$_glb_geo" = "geosite.dat" ] && [ "$_gs_sz" -lt 10485760 ]; then
        warn "Обнаружен уменьшенный geosite.dat (${_gs_sz} байт, вероятно v2fly из архива Xray вместо Loyalsoldier)."
        if prompt_yes_no "Заменить geoip.dat и geosite.dat на расширенные сборки Loyalsoldier/v2ray-rules-dat?" "y"; then
            _fetch_geofile_verified "geoip.dat" "Loyalsoldier" "v2ray-rules-dat" "release" "geoip.dat" 0 || _install_bundled_geo_if_avail "geoip.dat" || true
            _fetch_geofile_verified "geosite.dat" "Loyalsoldier" "v2ray-rules-dat" "release" "geosite.dat" 0 || _install_bundled_geo_if_avail "geosite.dat" || true
        fi
    else
        ok "Сохранена существующая геобаза ${_glb_geo}."
    fi
done

EXT_GEO_NEEDED=""
if [ -f "$DB_PATH" ]; then
    _mr_geo=""
    if sqlite_ro "$DB_PATH" "SELECT 1 FROM sqlite_master WHERE type='table' AND name='master_routings' LIMIT 1;" | grep -qx '1'; then
        _mr_geo=$(sqlite_ro "$DB_PATH" "SELECT * FROM master_routings;" | grep -oE 'ext:(geoip|geosite)_(RU|IR)\.dat' || true)
    fi
    EXT_GEO_NEEDED=$( {
        sqlite_ro "$DB_PATH" "SELECT value FROM settings WHERE key='xrayTemplateConfig' LIMIT 1;" | grep -oE 'ext:(geoip|geosite)_(RU|IR)\.dat' || true
        printf '%s\n' "$_mr_geo"
    } | awk 'NF' | sort -u || true )
fi

for _reg_geo in geoip_RU.dat geosite_RU.dat geoip_IR.dat geosite_IR.dat; do
    _is_req=0
    if printf '%s\n' "$EXT_GEO_NEEDED" | grep -qx "ext:${_reg_geo}"; then
        _is_req=1
    fi
    _want_reg=0
    if [[ "$_reg_geo" == *_RU.dat ]]; then
        _want_reg="$GEO_RU_UPD"
    else
        _want_reg="$GEO_IR_UPD"
    fi
    if [ "$_want_reg" -eq 0 ]; then
        if [ -s "${GEO_ASSET_DIR}/${_reg_geo}" ]; then
            ok "Сохранена существующая геобаза ${_reg_geo}."
            continue
        elif [ "$_is_req" -eq 0 ]; then
            continue
        fi
    fi
    if [ "$_is_req" -eq 1 ] && [ "${TOTAL_RAM_MB:-1024}" -lt 1400 ] && [ "$_reg_geo" = "geosite_RU.dat" ]; then
        warn "В правилах используется ${_reg_geo}, но ОЗУ сервера < 1400 MB (риск OOM-kill в общем cgroup x-ui)."
    fi
    _g_src="geosite.dat"
    if [[ "$_reg_geo" == geoip* ]]; then
        _g_src="geoip.dat"
    fi
    if [[ "$_reg_geo" == *_RU.dat ]]; then
        if ! _fetch_geofile_verified "$_reg_geo" "runetfreedom" "russia-v2ray-rules-dat" "release" "$_g_src" "$_is_req"; then
            if ! _install_bundled_geo_if_avail "$_reg_geo" && [ -s "${GEO_ASSET_DIR}/${_reg_geo}" ]; then
                warn "Сохранена существующая геобаза ${_reg_geo}."
            fi
        fi
    else
        if ! _fetch_geofile_verified "$_reg_geo" "FDeghy" "Iran-v2ray-rules" "release" "$_g_src" "$_is_req"; then
            if ! _install_bundled_geo_if_avail "$_reg_geo" && [ -s "${GEO_ASSET_DIR}/${_reg_geo}" ]; then
                warn "Сохранена существующая геобаза ${_reg_geo}."
            fi
        fi
    fi
done
rm -rf "${WORK_DISK_TMP}/xui_bundled_xray" "${WORK_DISK_TMP}/xui_bundled_dat" 2>/dev/null || true

DETECTED_XUI_VER=$("$XUI_BIN" -v 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || echo "${TARGET_XUI_VERSION#v}")
DETECTED_XRAY_VER=$("$XRAY_BIN" version 2>/dev/null | awk 'NR==1 {print $2; exit}' | tr -d '\r\n' || echo "${TARGET_XRAY_VERSION}")
export DETECTED_XUI_VER DETECTED_XRAY_VER
ok "Активная связка: 3X-UI ${GREEN}v${DETECTED_XUI_VER}${NC} + Xray ${GREEN}${DETECTED_XRAY_VER}${NC}"

MIGRATE_FORCE_MLKEM=1
MIGRATE_XHTTP_FLOW_POLICY="vision"
ATTACH_NEW_IB_CLIENTS=0
if [ "$INSTALL_MODE" = "2" ] && [ -f "$DB_PATH" ]; then
    LOC_COND_X=$(get_local_ib_cond "$DB_PATH")
    if [ "${ENABLE_XHTTP:-0}" -eq 1 ]; then
        CUR_XHTTP_DEC=$(sqlite_ro "$DB_PATH" "SELECT json_extract(settings, '$.decryption') FROM inbounds WHERE (tag='in-xhttp-stream' OR (protocol='vless' AND stream_settings LIKE '%xhttp%')) ${LOC_COND_X} ORDER BY enable DESC, id ASC LIMIT 1;")
        if [ "$CUR_XHTTP_DEC" = "none" ] || [ -z "$CUR_XHTTP_DEC" ]; then
            warn "В действующей базе xHTTP работает без постквантового шифрования (decryption=none)."
            if ! prompt_yes_no "Включить ML-KEM-768 (потребует обновления подписки у существующих клиентов xHTTP)?" "y"; then
                MIGRATE_FORCE_MLKEM=0
            fi
        fi
        echo -e "  ${WHITE}Политика поля flow для текущих клиентов xHTTP при миграции:${NC}"
        echo -e "    1) ${GREEN}Сохранить текущий flow каждого клиента (рекомендуется при клиентах с др. узлов)${NC}"
        echo -e "    2) ${CYAN}Принудительно установить xtls-rprx-vision всем клиентам xHTTP (эталон с ML-KEM-768)${NC}"
        echo -e "    3) ${YELLOW}Очистить flow=\"\" всем клиентам xHTTP (фикс совместимости, если Vision ломает клиентов)${NC}"
        DEF_XHTTP_FLOW_CHOICE="1"
        if [ "${MIGRATE_FORCE_MLKEM:-1}" -eq 1 ]; then
            DEF_XHTTP_FLOW_CHOICE="2"
        fi
        prompt_choice "  Выберите политику flow для xHTTP" "$DEF_XHTTP_FLOW_CHOICE" XHTTP_FLOW_CHOICE "1" "2" "3"
        case "$XHTTP_FLOW_CHOICE" in
            2) MIGRATE_XHTTP_FLOW_POLICY="vision" ;;
            3) MIGRATE_XHTTP_FLOW_POLICY="clear" ;;
            *) MIGRATE_XHTTP_FLOW_POLICY="keep" ;;
        esac
    fi
    EXISTING_CL_CNT=$(sqlite_ro "$DB_PATH" "SELECT COUNT(*) FROM clients;")
    if [ "${EXISTING_CL_CNT:-0}" -gt 0 ]; then
        if prompt_yes_no "При добавлении новых инбаундов привязывать к ним всех текущих активных клиентов (иначе добавится только Test)?" "n"; then
            ATTACH_NEW_IB_CLIENTS=1
        fi
    fi
fi
PRESERVE_CUSTOM_HOSTS=0
if [ "$INSTALL_MODE" = "2" ] && [ -f "$DB_PATH" ]; then
    _h_cnt=$(sqlite_ro "$DB_PATH" "SELECT COUNT(*) FROM hosts;")
    if [ "${_h_cnt:-0}" -gt 0 ]; then
        if prompt_yes_no "Сохранить существующие адреса/SNI в таблице hosts без перезаписи под ${PRIMARY_DOMAIN} (y = сохранить кастомные CDN-хосты)?" "n"; then
            PRESERVE_CUSTOM_HOSTS=1
        fi
    fi
fi
export MIGRATE_XHTTP_FLOW_POLICY ATTACH_NEW_IB_CLIENTS PRESERVE_CUSTOM_HOSTS

VLESS_DECRYPTION=""
VLESS_ENCRYPTION=""
if [ "${ENABLE_XHTTP:-0}" -eq 1 ]; then
    log "Генерация постквантового ключа VLESS Encryption (ML-KEM-768)..."
    rc_vl=0
    if vl_out=$("$XRAY_BIN" vlessenc 2>&1); then
        VL_PAIR=$(VL_OUT="$vl_out" python3 - << 'EOF_VLESSENC'
import os, re
txt = os.environ.get("VL_OUT", "")
blocks = re.split(r"(?=Authentication:\s*)", txt)
ml_blocks = [b for b in blocks if re.search(r"Authentication:\s*ML-KEM-768", b, re.I)]
chosen = ""
for b in ml_blocks:
    if ".native." in b:
        chosen = b
        break
if not chosen and ml_blocks:
    chosen = ml_blocks[0]
if chosen:
    dec_m = re.search(r'"decryption"\s*:\s*"(mlkem768[^"]+)"', chosen)
    enc_m = re.search(r'"encryption"\s*:\s*"(mlkem768[^"]+)"', chosen)
    print(f"{dec_m.group(1) if dec_m else ''}|{enc_m.group(1) if enc_m else ''}")
else:
    pairs = re.findall(r'"decryption"\s*:\s*"(mlkem768[^"]+)"[\s\S]{0,200}?"encryption"\s*:\s*"(mlkem768[^"]+)"', txt)
    if pairs:
        best = max(pairs, key=lambda p: len(p[1]))
        print(f"{best[0]}|{best[1]}")
    else:
        print("|")
EOF_VLESSENC
        )
        VLESS_DECRYPTION="${VL_PAIR%%|*}"
        VLESS_ENCRYPTION="${VL_PAIR#*|}"
    else
        rc_vl=$?
        vl_out="${vl_out:-empty output} (exit code ${rc_vl})"
    fi

    if [[ ! "$VLESS_DECRYPTION" =~ ^mlkem768 ]] || [ -z "$VLESS_ENCRYPTION" ]; then
        warn "Ошибка генерации ключа VLESS Encryption! Xray вернул: $vl_out"
        if ! prompt_yes_no "Продолжить без постквантового шифрования xHTTP?" "n"; then
            exit 1
        fi
        VLESS_DECRYPTION="none"
        VLESS_ENCRYPTION="none"
    else
        ok "Ключ ML-KEM-768 успешно сгенерирован!"
    fi
fi

STEAL_CONFIG_DATA=""
for p in "${STEAL_PORTS_LIST[@]:-}"; do
    if [ -z "$p" ]; then continue; fi
    IFS=$' \t\n' read -r -a doms_arr <<< "${STEAL_PORT_DOMAINS[$p]:-}"
    doms_joined=$(IFS=,; echo "${doms_arr[*]}")
    STEAL_CONFIG_DATA="${STEAL_CONFIG_DATA}${p}=${doms_joined};"
done

CLASSIC_CONFIG_DATA=""
for cp in "${CLASSIC_PORTS_LIST[@]:-}"; do
    if [ -z "$cp" ]; then continue; fi
    IFS=$' \t\n' read -r -a snis_arr <<< "${CLASSIC_PORT_SNIS[$cp]:-}"
    snis_joined=$(IFS=,; echo "${snis_arr[*]}")
    CLASSIC_CONFIG_DATA="${CLASSIC_CONFIG_DATA}${cp}=${snis_joined};"
done

export ENABLE_XHTTP="${ENABLE_XHTTP:-0}"
export ENABLE_NATIVE_AWG="${ENABLE_NATIVE_AWG:-0}"
export DB_PATH PRIMARY_DOMAIN PANEL_PORT PANEL_PATH SUB_PORT SUB_PATH SUB_CLASH_PATH
export XHTTP_STREAM_PORT XHTTP_STREAM_PATH ENABLE_STEAL STEAL_CONFIG_DATA
export ENABLE_CLASSIC CLASSIC_CONFIG_DATA ENABLE_HY2 HY2_PORT ENABLE_AWG_V3 AWG_V3_PORT
export ADMIN_USER ADMIN_PASS
PRIMARY_CERT_DIR=$(get_ssl_cert_dir "$PRIMARY_DOMAIN")
NODE_CERT_DIR=$(get_ssl_cert_dir "${NODE_DOMAIN:-$PRIMARY_DOMAIN}")
export SSL_BASE_DIR PRIMARY_CERT_DIR NODE_CERT_DIR NODE_DOMAIN NET_TOPOLOGY ADMIN_LOCAL_IP VPN_LOCAL_IP ADMIN_PUBLIC_IP VPN_PUBLIC_IP VLESS_DECRYPTION VLESS_ENCRYPTION MIGRATE_FORCE_MLKEM
export STEAL_DOMAINS_STR="${STEAL_DOMAINS[*]:-}" INSTALL_MODE ENABLE_AGH AGH_DOMAIN GEO_PROFILE DISABLE_IPV6

python3 - << 'EOF_PY_STAGE1'
# -*- coding: utf-8 -*-
import os, sys, sqlite3, json, uuid, secrets, base64, time

db_path = os.environ["DB_PATH"]
conn = sqlite3.connect(db_path, timeout=60.0)
cur = conn.cursor()

try:
    cur.execute("PRAGMA busy_timeout = 60000")
    cur.execute("PRAGMA journal_mode = WAL")
    cur.execute("PRAGMA synchronous = NORMAL")
    cur.execute("PRAGMA wal_checkpoint(FULL)")
except Exception:
    pass

domain = os.environ["PRIMARY_DOMAIN"]
node_domain = os.environ.get("NODE_DOMAIN", "").strip() or domain
net_topo = os.environ.get("NET_TOPOLOGY", "single").strip()
vpn_local_ip = os.environ.get("VPN_LOCAL_IP", "").strip()
use_sendthrough = (net_topo != "single" and bool(vpn_local_ip))
sub_host = node_domain if net_topo == "dual_iso" else domain
panel_port = os.environ["PANEL_PORT"]
panel_path = os.environ["PANEL_PATH"]
sub_port = os.environ["SUB_PORT"]
sub_path = os.environ["SUB_PATH"]
sub_json_path = f"{sub_path}sub-json/"
sub_clash_path = os.environ.get("SUB_CLASH_PATH", f"{sub_path}sub-clash/")
admin_u = os.environ["ADMIN_USER"]
admin_p = os.environ["ADMIN_PASS"]
install_mode = os.environ.get("INSTALL_MODE", "1")
enable_agh = os.environ.get("ENABLE_AGH") == "1"
enable_native_awg = os.environ.get("ENABLE_NATIVE_AWG") == "1"
enable_awg_v3 = os.environ.get("ENABLE_AWG_V3") == "1"

cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
tables = set(r[0] for r in cur.fetchall())

if install_mode == "1":
    for tbl in [
        "client_inbounds", "client_traffics", "client_global_traffics",
        "client_change_logs", "client_external_links", "client_hwids",
        "client_traffic_windows", "clients", "client_groups",
        "host_group_client_groups", "host_tombstones", "hosts",
        "inbound_client_ips", "inbound_fallbacks", "inbound_membership_revisions",
        "inbound_move_checkpoints", "inbound_move_jobs", "inbound_move_participant_actions",
        "inbound_move_participants", "inbound_move_peers", "inbounds",
        "master_routings", "node_client_ips", "node_client_replicas",
        "node_client_traffics", "node_pending_client_deletes", "node_pending_depletions",
        "node_pending_replica_retirements", "node_pending_resets", "nodes",
        "outbound_subscriptions", "outbound_traffics", "sub_balancers", "api_tokens",
    ]:
        if tbl in tables:
            cur.execute(f'DELETE FROM "{tbl}"')

cur.execute("SELECT id, username, password FROM users LIMIT 1")
urow = cur.fetchone()
if install_mode == "1":
    hashed_p = admin_p
    try:
        import bcrypt
        hashed_p = bcrypt.hashpw(admin_p.encode("utf-8")[:72], bcrypt.gensalt()).decode("utf-8")
    except Exception:
        import hashlib
        hashed_p = hashlib.sha256(admin_p.encode("utf-8")).hexdigest()
    if urow:
        cur.execute("UPDATE users SET username = ?, password = ? WHERE id = ?", (admin_u, hashed_p, urow[0]))
    else:
        cur.execute("INSERT INTO users (id, username, password) VALUES (1, ?, ?)", (admin_u, hashed_p))
    uid = urow[0] if urow else 1
else:
    uid = urow[0] if urow else 1

settings_data = {
    "webPort": panel_port,
    "webBasePath": panel_path,
    "webListen": "127.0.0.1",
    "webDomain": "",
    "webCertFile": "",
    "webKeyFile": "",
    "subEnable": "true",
    "subPort": sub_port,
    "subListen": "127.0.0.1",
    "subPath": sub_path,
    "subURI": f"https://{sub_host}{sub_path}",
    "subJsonPath": sub_json_path,
    "subJsonURI": f"https://{sub_host}{sub_json_path}",
    "subClashPath": sub_clash_path,
    "subClashURI": f"https://{sub_host}{sub_clash_path}",
    "subDomain": "",
    "subCertFile": "",
    "subKeyFile": "",
    "subUpdates": "12",
    "subEncrypt": "true",
    "subShowInfo": "true",
    "subJsonEnable": "true",
    "subClashEnable": "true",
    "remarkTemplate": "{{INBOUND}}-{{EMAIL}}|\U0001F4CA{{TRAFFIC_LEFT}}|\u23F3{{DAYS_LEFT}}D",
    "timeLocation": "Europe/Moscow",
    "trafficResetDay": "1",
    "sessionMaxAge": "3600",
    "trustedProxyCIDRs": ",".join(["127.0.0.1/32"] + (["10.8.1.0/24"] if enable_awg_v3 else []) + (["10.9.0.0/24"] if enable_native_awg else [])),
    "realityScanCandidates": "",
    "restartXrayOnClientDisable": "true",
    "xrayOutboundTestUrl": "https://www.google.com/generate_204",
    "subJsonAlwaysArray": "true",
    "subClashAutoDetect": "true",
    "subJsonAutoDetect": "false"
}

for k, v in settings_data.items():
    cur.execute("SELECT id FROM settings WHERE key = ?", (k,))
    if cur.fetchone():
        if install_mode == "1" or k in ["webPort", "webBasePath", "webListen", "subPort", "subPath", "subURI", "subJsonPath", "subJsonURI", "subClashPath", "subClashURI", "subListen", "trustedProxyCIDRs", "subJsonAlwaysArray", "subClashAutoDetect", "subShowInfo", "subEnable", "subClashEnable", "subJsonEnable", "remarkTemplate"]:
            cur.execute("UPDATE settings SET value = ? WHERE key = ?", (str(v), k))
    else:
        cur.execute("INSERT INTO settings (key, value) VALUES (?, ?)", (k, str(v)))
cur.execute("DELETE FROM settings WHERE key = 'subRemarkModel'")

routing_rules = [
    {"inboundTag": ["api"], "outboundTag": "api", "type": "field"}
]

direct_dns_ips = ["127.0.0.1"]
dns_ob_tag = "direct-local" if use_sendthrough else "direct"
dns_rule_tag = "mpc-dns-local" if use_sendthrough else "xui-dns-allow"
if enable_agh:
    routing_rules.append({"ip": direct_dns_ips, "outboundTag": dns_ob_tag, "port": "53", "ruleTag": dns_rule_tag, "type": "field"})
routing_rules.append({"ip": ["geoip:private"], "outboundTag": "blocked", "type": "field"})
routing_rules.append({"outboundTag": "blocked", "protocol": ["bittorrent"], "type": "field"})

dns_config = {}
if enable_agh:
    dns_config = {
        "tag": "dns_inbound",
        "hosts": {},
        "servers": [
            {
                "address": "127.0.0.1",
                "domains": [],
                "expectedIPs": [],
                "unexpectedIPs": [],
                "queryStrategy": "UseIPv4",
                "skipFallback": False,
                "disableCache": False,
                "finalQuery": False,
                "serveStale": False,
                "serveExpiredTTL": 0,
                "timeoutMs": 6000,
                "port": 53
            }
        ],
        "queryStrategy": "UseIPv4",
        "disableCache": False,
        "disableFallback": False,
        "disableFallbackIfMatch": False,
        "enableParallelQuery": False,
        "useSystemHosts": False,
        "serveStale": False,
        "serveExpiredTTL": 0
    }

tpl_config = {
    "api": {"services": ["HandlerService", "LoggerService", "StatsService", "RoutingService"], "tag": "api"},
    "dns": dns_config,
    "fakedns": None,
    "inbounds": [{"listen": "127.0.0.1", "port": 62789, "protocol": "tunnel", "settings": {"rewriteAddress": "127.0.0.1"}, "tag": "api"}],
    "log": {"access": "none", "dnsLog": False, "error": "", "loglevel": "warning", "maskAddress": ""},
    "metrics": {"listen": "127.0.0.1:11111", "tag": "metrics_out"},
    "outbounds": [
        {**({"sendThrough": vpn_local_ip} if use_sendthrough else {}), "tag": "direct", "protocol": "freedom", "settings": {}, "streamSettings": {"sockopt": {"domainStrategy": "ForceIPv4" if (use_sendthrough or os.environ.get("DISABLE_IPV6") == "1") else "UseIPv4"}}},
        *( [{"tag": "direct-local", "protocol": "freedom", "settings": {}, "streamSettings": {"sockopt": {"domainStrategy": "UseIPv4"}}}] if use_sendthrough else [] ),
        {"tag": "blocked", "protocol": "blackhole", "settings": {}}
    ],
    "policy": {"system": {"statsInboundDownlink": True, "statsInboundUplink": True, "statsOutboundDownlink": False, "statsOutboundUplink": False}, "levels": {"0": {"statsUserDownlink": True, "statsUserUplink": True}}},
    "routing": {"domainStrategy": "AsIs", "rules": routing_rules},
    "stats": {}
}

cur.execute("SELECT value FROM settings WHERE key = 'xrayTemplateConfig'")
existing_tpl_row = cur.fetchone()
if existing_tpl_row and existing_tpl_row[0] and install_mode == "2":
    try:
        current_tpl = json.loads(existing_tpl_row[0])
        current_tpl["log"] = {"access": "none", "dnsLog": False, "error": "", "loglevel": "warning", "maskAddress": ""}
        routing = current_tpl.setdefault("routing", {})
        if not routing.get("domainStrategy"):
            routing["domainStrategy"] = "AsIs"
        obs_l = current_tpl.setdefault("outbounds", [])
        has_dl = any(isinstance(o, dict) and o.get("tag") == "direct-local" for o in obs_l)
        for ob in obs_l:
            if isinstance(ob, dict) and ob.get("tag") == "direct":
                ob_set = ob.setdefault("settings", {})
                if isinstance(ob_set, dict): ob_set.pop("domainStrategy", None)
                if use_sendthrough:
                    ob["sendThrough"] = vpn_local_ip
                    ob.setdefault("streamSettings", {}).setdefault("sockopt", {})["domainStrategy"] = "ForceIPv4"
                else:
                    ob.pop("sendThrough", None)
                    ob.setdefault("streamSettings", {}).setdefault("sockopt", {})["domainStrategy"] = "ForceIPv4" if os.environ.get("DISABLE_IPV6") == "1" else "UseIPv4"
        if use_sendthrough and not has_dl:
            obs_l.append({"tag": "direct-local", "protocol": "freedom", "settings": {}, "streamSettings": {"sockopt": {"domainStrategy": "UseIPv4"}}})
        elif not use_sendthrough and has_dl:
            current_tpl["outbounds"] = [o for o in obs_l if not (isinstance(o, dict) and o.get("tag") == "direct-local")]
        rules = routing.setdefault("rules", [])
        awg_cidr_set = {"10.8.1.0/24", "10.9.0.0/24"}
        _matcher_keys = (
            "domain", "ip", "port", "sourcePort", "network", "source", "sourceIP",
            "user", "inboundTag", "protocol", "attrs", "vlessRoute", "process",
        )
        def _has_rule_cond(r_obj):
            for mk in _matcher_keys:
                mv = r_obj.get(mk)
                if isinstance(mv, list):
                    if any(str(x).strip() for x in mv):
                        return True
                elif isinstance(mv, dict):
                    if mv:
                        return True
                elif mv is not None and str(mv).strip() != "":
                    return True
            return False

        cleaned_rules = []
        for r_item in rules:
            if not isinstance(r_item, dict):
                continue
            if r_item.get("outboundTag") == "direct" and not r_item.get("port"):
                for rk in ("ip", "source", "sourceIP"):
                    r_vals = r_item.get(rk)
                    if isinstance(r_vals, list):
                        kept_vals = [x for x in r_vals if str(x).strip() not in awg_cidr_set]
                        if kept_vals:
                            r_item[rk] = kept_vals
                        else:
                            r_item.pop(rk, None)
            if r_item.get("ruleTag") in ("xui-dns-allow", "mpc-dns-local") and isinstance(r_item.get("ip"), list):
                r_item["ip"] = [x for x in r_item["ip"] if str(x).strip() != "10.9.0.1"]
            if r_item.get("type", "field") == "field" and not _has_rule_cond(r_item):
                continue
            cleaned_rules.append(r_item)
        rules = cleaned_rules
        if enable_agh:
            current_tpl["dns"] = dns_config
            rules = [
                r for r in rules
                if not (isinstance(r, dict) and r.get("ruleTag") in ("xui-dns-allow", "mpc-dns-local"))
            ]
            for r_chk in rules:
                if (
                    isinstance(r_chk, dict)
                    and isinstance(r_chk.get("ip"), list)
                    and "127.0.0.1" in r_chk["ip"]
                    and str(r_chk.get("port", "")) == "53"
                ):
                    r_chk["outboundTag"] = dns_ob_tag
            api_idx = next(
                (i for i, r_a in enumerate(rules) if isinstance(r_a, dict) and r_a.get("inboundTag") == ["api"]),
                -1,
            )
            ins_at = api_idx + 1 if api_idx >= 0 else 0
            rules.insert(ins_at, {"ip": direct_dns_ips, "outboundTag": dns_ob_tag, "port": "53", "ruleTag": dns_rule_tag, "type": "field"})
        else:
            current_tpl["dns"] = {}
            rules = [
                r for r in rules
                if not (
                    isinstance(r, dict)
                    and (
                        r.get("ruleTag") in ("xui-dns-allow", "mpc-dns-local")
                        or (isinstance(r.get("ip"), list) and "127.0.0.1" in r["ip"] and str(r.get("port", "")) == "53")
                    )
                )
            ]
        routing["rules"] = rules
        cur.execute("UPDATE settings SET value = ? WHERE key = 'xrayTemplateConfig'", (json.dumps(current_tpl, ensure_ascii=False),))
    except Exception:
        pass
else:
    cur.execute("SELECT id FROM settings WHERE key = 'xrayTemplateConfig'")
    if cur.fetchone():
        cur.execute("UPDATE settings SET value = ? WHERE key = 'xrayTemplateConfig'", (json.dumps(tpl_config),))
    else:
        cur.execute("INSERT INTO settings (key, value) VALUES ('xrayTemplateConfig', ?)", (json.dumps(tpl_config),))

conn.commit()
conn.close()
EOF_PY_STAGE1

cat << 'EOF_S2_HELPER' > "${WORK_RUN_DIR}/xui_stage2_helper.py"
# -*- coding: utf-8 -*-
import os, json, base64

P = 2**255 - 19
A24 = 121665

def clamp(k_bytes):
    b = bytearray(k_bytes)
    b[0] &= 248; b[31] &= 127; b[31] |= 64
    return int.from_bytes(b, "little")

def x25519(k, u=9):
    x1, x2, z2, x3, z3 = u, 1, 0, u, 1
    for i in range(254, -1, -1):
        bit = (k >> i) & 1
        if bit: x2, x3 = x3, x2; z2, z3 = z3, z2
        A = (x2 + z2) % P; AA = (A * A) % P; B = (x2 - z2) % P; BB = (B * B) % P
        E = (AA - BB) % P; C = (x3 + z3) % P; D = (x3 - z3) % P
        DA = (D * A) % P; CB = (C * B) % P
        x3 = pow(DA + CB, 2, P); z3 = (x1 * pow(DA - CB, 2, P)) % P
        x2 = (AA * BB) % P; z2 = (E * (AA + A24 * E)) % P
        if bit: x2, x3 = x3, x2; z2, z3 = z3, z2
    return (x2 * pow(z2, P - 2, P)) % P

def gen_reality_keypair():
    raw_b = bytearray(os.urandom(32))
    raw_b[0] &= 248
    raw_b[31] &= 127
    raw_b[31] |= 64
    k = int.from_bytes(raw_b, "little")
    pub = x25519(k, 9).to_bytes(32, "little")
    return base64.urlsafe_b64encode(bytes(raw_b)).decode().rstrip("="), base64.urlsafe_b64encode(pub).decode().rstrip("=")

def gen_wg_keypair():
    raw_b = bytearray(os.urandom(32))
    raw_b[0] &= 248
    raw_b[31] &= 127
    raw_b[31] |= 64
    k = int.from_bytes(raw_b, "little")
    pub = x25519(k, 9).to_bytes(32, "little")
    return base64.b64encode(bytes(raw_b)).decode(), base64.b64encode(pub).decode()

def register_or_get_inbound(ctx, port, proto, tag, remark, s_obj_def, st_obj_def, listen="127.0.0.1"):
    cur = ctx["cur"]
    uid = ctx["uid"]
    install_mode = ctx["install_mode"]
    domain = ctx["domain"]
    node_domain = ctx.get("node_domain") or domain
    node_cert_dir = ctx.get("node_cert_dir") or ""
    xhttp_path = ctx["xhttp_path"]
    vless_dekey = ctx["vless_dekey"]
    vless_enkey = ctx["vless_enkey"]
    active_inbound_ids = ctx["active_inbound_ids"]
    new_inbound_ids = ctx["new_inbound_ids"]
    panel_guid = ctx.get("panel_guid", "")

    cur.execute("PRAGMA table_info(inbounds)")
    ib_cols = {r[1] for r in cur.fetchall()}
    reg_conds = []
    reg_node_params = []
    if "node_id" in ib_cols:
        reg_conds.append("(node_id IS NULL OR node_id = 0)")
    if "origin_node_guid" in ib_cols:
        if panel_guid:
            reg_conds.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
            reg_node_params.append(panel_guid)
        else:
            reg_conds.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
    _nc_reg = (" AND " + " AND ".join(reg_conds)) if reg_conds else ""
    cur.execute(f"SELECT id, port, settings, stream_settings, enable FROM inbounds WHERE tag = ?{_nc_reg} LIMIT 1", [tag] + reg_node_params)
    row = cur.fetchone()
    if row is None and (tag.startswith("in-steal-reality") or tag.startswith("in-classic-reality")):
        _pfx = "in-steal-reality" if tag.startswith("in-steal-reality") else "in-classic-reality"
        cur.execute(
            f"SELECT id, port, settings, stream_settings, enable FROM inbounds WHERE (tag = ? OR tag LIKE ?){_nc_reg} ORDER BY enable DESC, id ASC",
            [_pfx, f"{_pfx}-%"] + reg_node_params,
        )
        for _cand_r in cur.fetchall():
            if _cand_r[0] not in active_inbound_ids:
                row = _cand_r
                break
    if row is None:
        cur.execute(
            f"SELECT id, port, settings, stream_settings, enable FROM inbounds WHERE port = ? AND protocol = ?{_nc_reg} LIMIT 1",
            [port, proto] + reg_node_params,
        )
        _port_r = cur.fetchone()
        if _port_r and _port_r[0] not in active_inbound_ids:
            row = _port_r
    _sniff_enable_agh = ctx["enable_agh"] if "enable_agh" in ctx else (os.environ.get("ENABLE_AGH", "0").strip() == "1")
    if _sniff_enable_agh:
        sniff = json.dumps({"enabled": True, "destOverride": ["http", "tls", "quic"], "routeOnly": True})
    else:
        sniff = json.dumps({"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]})

    if row and install_mode == "2":
        inbound_id = row[0]
        cur_port = int(row[1]) if row[1] is not None else int(port)
        cur_s = json.loads(row[2]) if row[2] else {}
        cur_st = json.loads(row[3]) if row[3] else {}
        cur_enable = int(row[4]) if len(row) > 4 and row[4] is not None else 1
        port_mutated = (cur_port != int(port))
        s_mutated = False
        st_mutated = False

        if "externalProxy" in cur_st and isinstance(cur_st["externalProxy"], list):
            for ep in cur_st["externalProxy"]:
                if isinstance(ep, dict):
                    if "alpn" in ep and isinstance(ep["alpn"], str):
                        val = ep["alpn"].strip()
                        ep["alpn"] = [x.strip() for x in val.split(",") if x.strip()] if val else []
                        st_mutated = True
                    if "pinnedPeerCertSha256" in ep and isinstance(ep["pinnedPeerCertSha256"], str):
                        val = ep["pinnedPeerCertSha256"].strip()
                        ep["pinnedPeerCertSha256"] = [x.strip() for x in val.split(",") if x.strip()] if val else []
                        st_mutated = True

        if "encryption" in cur_s and cur_s["encryption"] == "":
            cur_s["encryption"] = "none"
            s_mutated = True

        if proto == "vless" and "realitySettings" in cur_st:
            if "testseed" in cur_s:
                cur_s.pop("testseed", None)
                s_mutated = True
            rs = cur_st["realitySettings"]
            sids = rs.get("shortIds", [])
            rs_set = rs.setdefault("settings", {})
            if isinstance(rs_set, dict) and not rs_set.get("shortId") and isinstance(sids, list) and sids:
                rs_set["shortId"] = str(sids[0])
                st_mutated = True
            if not rs.get("minClientVer"):
                rs["minClientVer"] = "0.0.0"
                st_mutated = True
            _is_steal_ib = ("in-steal" in tag.lower()) or (str(rs.get("dest", rs.get("target", ""))).strip() == "127.0.0.1:9443")
            if rs.get("dest") != "127.0.0.1:9443" and "in-steal" in tag:
                rs["dest"] = "127.0.0.1:9443"
                rs["target"] = "127.0.0.1:9443"
                rs["xver"] = 1
                st_mutated = True
            _reserved_steal = {d for d in (domain.lower(), node_domain.lower(), str(ctx.get("agh_domain") or "").strip().lower()) if d}
            cur_snames = [str(x).strip().lower() for x in rs.get("serverNames", []) if str(x).strip()]
            if _is_steal_ib and _reserved_steal:
                cur_snames = [x for x in cur_snames if x not in _reserved_steal]
            def_snames = [str(x).strip().lower() for x in st_obj_def.get("realitySettings", {}).get("serverNames", []) if str(x).strip()]
            for _sn in def_snames:
                if _sn not in cur_snames and (not _is_steal_ib or _sn not in _reserved_steal):
                    cur_snames.append(_sn)
            if cur_snames and cur_snames != rs.get("serverNames", []):
                rs["serverNames"] = cur_snames
                st_mutated = True
            if isinstance(rs_set, dict) and cur_snames and (not rs_set.get("serverName") or str(rs_set.get("serverName")).lower() not in cur_snames):
                rs_set["serverName"] = cur_snames[0]
                st_mutated = True
            if "externalProxy" in cur_st and isinstance(cur_st["externalProxy"], list):
                _target_ep_dest = (cur_snames[0] if cur_snames else node_domain) if _is_steal_ib else node_domain
                for _ep in cur_st["externalProxy"]:
                    if isinstance(_ep, dict):
                        if _ep.get("dest") != _target_ep_dest:
                            _ep["dest"] = _target_ep_dest
                            st_mutated = True
                        if _is_steal_ib and cur_snames and str(_ep.get("sni") or "").strip().lower() in _reserved_steal:
                            _ep["sni"] = cur_snames[0]
                            st_mutated = True
            if "tcpSettings" in cur_st:
                if not cur_st["tcpSettings"].get("acceptProxyProtocol"):
                    cur_st["tcpSettings"]["acceptProxyProtocol"] = True
                    st_mutated = True

        if proto == "vless" and tag == "in-xhttp-stream":
            force_mlkem = os.environ.get("MIGRATE_FORCE_MLKEM", "1") == "1"
            flow_policy = os.environ.get("MIGRATE_XHTTP_FLOW_POLICY", "keep")
            if force_mlkem and (not cur_s.get("decryption") or cur_s.get("decryption") == "none") and vless_dekey and vless_dekey != "none":
                cur_s["decryption"] = vless_dekey
                cur_s["encryption"] = vless_enkey
                s_mutated = True
            has_vless_enc = bool(cur_s.get("decryption") and cur_s.get("decryption") != "none")
            has_tls_sec = bool(cur_st.get("security") and cur_st.get("security") != "none")
            for c_item in cur_s.get("clients", []):
                if not isinstance(c_item, dict):
                    continue
                if (not has_vless_enc and not has_tls_sec) or flow_policy == "clear":
                    if c_item.get("flow"):
                        c_item["flow"] = ""
                        s_mutated = True
                elif flow_policy == "vision" and c_item.get("flow") != "xtls-rprx-vision":
                    c_item["flow"] = "xtls-rprx-vision"
                    s_mutated = True
            if "xhttpSettings" in cur_st:
                xh = cur_st["xhttpSettings"]
                ref_xh = {
                    "host": node_domain,
                    "path": xhttp_path,
                    "mode": "stream-one",
                    "noSSEHeader": True,
                    "xPaddingBytes": "120-1120",
                    "xPaddingObfsMode": True,
                    "xPaddingPlacement": "header",
                    "xPaddingHeader": "X-Amz-Meta-Trace",
                    "xPaddingMethod": "tokenish",
                    "xPaddingKey": "X-Amz-Meta-Trace",
                    "enableXmux": True
                }
                for rk, rv in ref_xh.items():
                    if xh.get(rk) != rv:
                        xh[rk] = rv
                        st_mutated = True
                if not isinstance(xh.get("xmux"), dict) or xh["xmux"].get("hKeepAlivePeriod") != 3000 or xh["xmux"].get("maxConnections") not in ("1-3", "2-3"):
                    xh["xmux"] = {"maxConcurrency": "0", "maxConnections": "2-3", "cMaxReuseTimes": "150-300", "hMaxRequestTimes": "300-500", "hMaxReusableSecs": "900-1800", "hKeepAlivePeriod": 3000}
                    st_mutated = True
            if cur_st.get("sockopt", {}).get("trustedXForwardedFor") != ["X-Forwarded-For"]:
                cur_st.setdefault("sockopt", {})["trustedXForwardedFor"] = ["X-Forwarded-For"]
                st_mutated = True
            if "externalProxy" in cur_st and isinstance(cur_st["externalProxy"], list):
                for ep in cur_st["externalProxy"]:
                    if ep.get("dest") != node_domain or ep.get("sni") != node_domain or ep.get("port") != 443 or ep.get("forceTls") != "tls" or not ep.get("remark") or ep.get("fingerprint") != "firefox" or ep.get("alpn") != ["h2"]:
                        ep["dest"] = node_domain
                        ep["sni"] = node_domain
                        ep["port"] = 443
                        ep["forceTls"] = "tls"
                        ep["fingerprint"] = "firefox"
                        ep["alpn"] = ["h2"]
                        if not ep.get("remark"):
                            ep["remark"] = remark
                        st_mutated = True

        if proto == "amneziawg" and "server" in cur_s:
            srv = cur_s["server"]
            if srv.get("contentPaddingAddition") == "0":
                srv["contentPaddingAddition"] = ""
                s_mutated = True
            patch_defaults = {
                "contentPaddingAddition": "", "randomTrailers": False, "disableCookies": True,
                "keepaliveTimeout": "20-25", "rekeyAfterTime": "300-500", "rekeyTimeout": "10-15",
                "rejectAfterTime": "600-900", "maxHandshakeAttempts": "10-15",
                "mtu": 1360, "jc": 4, "jmin": 40, "jmax": 70, "s1": 48, "s2": 60, "s3": 32, "s4": 16
            }
            for pk, pv in patch_defaults.items():
                if pk not in srv or srv[pk] is None or (pk != "contentPaddingAddition" and srv[pk] == ""):
                    srv[pk] = pv
                    s_mutated = True

        if proto == "hysteria":
            hs = cur_st.setdefault("hysteriaSettings", {})
            masq = hs.setdefault("masquerade", {})
            if masq.get("type") != "proxy" or masq.get("url") in (None, "", "http://127.0.0.1:80"):
                masq["type"] = "proxy"; masq["url"] = "http://127.0.0.1:8088"; st_mutated = True
            ts = cur_st.setdefault("tlsSettings", {})
            if ts.get("serverName") != node_domain:
                ts["serverName"] = node_domain; st_mutated = True
            if node_cert_dir:
                exp_c = [{"certificateFile": f"{node_cert_dir}/fullchain.pem", "keyFile": f"{node_cert_dir}/privkey.pem"}]
                if ts.get("certificates") != exp_c:
                    ts["certificates"] = exp_c; st_mutated = True
            fm = cur_st.get("finalmask")
            if not isinstance(fm, dict):
                fm = {}
                cur_st["finalmask"] = fm
                st_mutated = True
            qp = fm.get("quicParams")
            if not isinstance(qp, dict):
                qp = {}
                fm["quicParams"] = qp
                st_mutated = True
            _hy2_qp_def = {
                "congestion": "brutal",
                "bbrProfile": "aggressive",
                "brutalUp": os.environ.get("HY2_BRUTAL_UP", "500 mbps"),
                "brutalDown": os.environ.get("HY2_BRUTAL_DOWN", "500 mbps"),
                "initStreamReceiveWindow": 8388608,
                "maxStreamReceiveWindow": 8388608,
                "initConnectionReceiveWindow": 20971520,
                "maxConnectionReceiveWindow": 20971520,
                "maxIncomingStreams": 1024,
                "disablePathMTUDiscovery": False,
            }
            for _qk, _qv in _hy2_qp_def.items():
                if _qk in ("brutalUp", "brutalDown") and qp.get(_qk):
                    continue
                if qp.get(_qk) != _qv:
                    qp[_qk] = _qv
                    st_mutated = True

        if port_mutated and "externalProxy" in cur_st and isinstance(cur_st["externalProxy"], list) and proto in ("hysteria", "amneziawg"):
            for ep in cur_st["externalProxy"]:
                if isinstance(ep, dict) and ep.get("port") != int(port):
                    ep["port"] = int(port)
                    st_mutated = True

        if proto in ("hysteria", "amneziawg"):
            meta_upd = {}
            if "share_addr_strategy" in ib_cols:
                meta_upd["share_addr_strategy"] = "custom"
            if "share_addr" in ib_cols:
                meta_upd["share_addr"] = node_domain
            if "exclude_from_sub" in ib_cols:
                meta_upd["exclude_from_sub"] = 1 if proto == "amneziawg" else 0
            if meta_upd:
                m_keys = list(meta_upd.keys())
                m_sql = ", ".join(f"{k} = ?" for k in m_keys)
                cur.execute(f"UPDATE inbounds SET {m_sql} WHERE id = ?", [meta_upd[k] for k in m_keys] + [inbound_id])
        cur.execute("SELECT 1 FROM inbounds WHERE tag = ? AND id != ? LIMIT 1", (tag, inbound_id))
        _tag_upd = ", tag = ?" if cur.fetchone() is None else ""
        _tag_args = [tag] if _tag_upd else []
        if s_mutated or st_mutated or port_mutated:
            cur.execute(f"UPDATE inbounds SET enable = ?, listen = ?, port = ?, settings = ?, stream_settings = ?, sniffing = ?{_tag_upd} WHERE id = ?",
                        [cur_enable, listen, int(port), json.dumps(cur_s, ensure_ascii=False), json.dumps(cur_st, ensure_ascii=False), sniff] + _tag_args + [inbound_id])
        else:
            cur.execute(f"UPDATE inbounds SET enable = ?, listen = ?, sniffing = ?{_tag_upd} WHERE id = ?", [cur_enable, listen, sniff] + _tag_args + [inbound_id])
        active_inbound_ids.append(inbound_id)
        return inbound_id
    elif row:
        inbound_id = row[0]
        s_json = json.dumps(s_obj_def, ensure_ascii=False)
        st_json = json.dumps(st_obj_def, ensure_ascii=False)
        share_strat = "custom" if proto in ("hysteria", "amneziawg") else "node"
        share_addr_val = node_domain if proto in ("hysteria", "amneziawg") else ""
        upd_cand = {
            "port": port, "protocol": proto, "remark": remark,
            "settings": s_json, "stream_settings": st_json,
            "listen": listen, "sniffing": sniff, "enable": 1,
            "share_addr_strategy": share_strat, "share_addr": share_addr_val,
            "exclude_from_sub": 1 if proto == "amneziawg" else 0,
        }
        upd_f = {k: v for k, v in upd_cand.items() if k in ib_cols}
        u_keys = list(upd_f.keys())
        u_sql = ", ".join(f"{k} = ?" for k in u_keys)
        cur.execute(f"UPDATE inbounds SET {u_sql} WHERE id = ?", [upd_f[k] for k in u_keys] + [inbound_id])
        active_inbound_ids.append(inbound_id)
        return inbound_id
    else:
        base_tag = tag
        cand_tag = base_tag
        suffix_n = 2
        while cur.execute("SELECT 1 FROM inbounds WHERE tag = ? LIMIT 1", (cand_tag,)).fetchone() is not None:
            cand_tag = f"{base_tag}-local" if suffix_n == 2 else f"{base_tag}-local-{suffix_n}"
            suffix_n += 1
        tag = cand_tag
        s_json = json.dumps(s_obj_def, ensure_ascii=False)
        st_json = json.dumps(st_obj_def, ensure_ascii=False)
        share_strat = "custom" if proto in ("hysteria", "amneziawg") else "node"
        share_addr_val = node_domain if proto in ("hysteria", "amneziawg") else ""
        ins_cand = {
            "user_id": uid, "up": 0, "down": 0, "total": 0,
            "remark": remark, "enable": 1, "expiry_time": 0,
            "listen": listen, "port": port, "protocol": proto,
            "settings": s_json, "stream_settings": st_json,
            "tag": tag, "sniffing": sniff,
            "share_addr_strategy": share_strat, "share_addr": share_addr_val,
            "exclude_from_sub": 1 if proto == "amneziawg" else 0, "disable_flow": 0,
        }
        if panel_guid and "origin_node_guid" in ib_cols:
            ins_cand["origin_node_guid"] = panel_guid
        ins_f = {k: v for k, v in ins_cand.items() if k in ib_cols}
        i_keys = list(ins_f.keys())
        i_ph = ",".join(["?"] * len(i_keys))
        cur.execute(f"INSERT INTO inbounds ({','.join(i_keys)}) VALUES ({i_ph})", [ins_f[k] for k in i_keys])
        inbound_id = cur.lastrowid
        active_inbound_ids.append(inbound_id)
        new_inbound_ids.add(inbound_id)
        return inbound_id
EOF_S2_HELPER
chmod 0600 "${WORK_RUN_DIR}/xui_stage2_helper.py"

python3 - << 'EOF_PY_STAGE2A'
# -*- coding: utf-8 -*-
import os, sys, sqlite3, json, uuid, secrets, time
sys.path.insert(0, os.environ["WORK_RUN_DIR"])
from xui_stage2_helper import gen_reality_keypair, gen_wg_keypair

db_path = os.environ["DB_PATH"]
conn = sqlite3.connect(db_path, timeout=60.0)
cur = conn.cursor()
cur.execute("SELECT id FROM users LIMIT 1")
urow = cur.fetchone()
uid = urow[0] if urow else 1
conn.close()

test_email = "Test"
test_sub_id = f"sub_{secrets.token_hex(10)}"
test_uuid = str(uuid.uuid4())
test_password = secrets.token_hex(8)
test_auth = test_password
reality_short_ids = [secrets.token_hex(8) for _ in range(6)]
reality_hex_sid = reality_short_ids[0]

def_r_priv, def_r_pub = gen_reality_keypair()
def_wg_s_priv, def_wg_s_pub = gen_wg_keypair()
def_wg_c_priv, def_wg_c_pub = gen_wg_keypair()
now_ms = int(time.time() * 1000)

client_reality_dict = {
    "auth": test_auth, "comment": "", "created_at": now_ms, "email": test_email,
    "enable": True, "expiryTime": 0, "flow": "xtls-rprx-vision", "id": test_uuid, "keepAlive": 25,
    "limitIp": 0, "password": test_password, "privateKey": def_wg_c_priv, "publicKey": def_wg_c_pub,
    "reset": 0, "resetDay": 0, "resetMax": 0, "security": "auto", "subId": test_sub_id,
    "tgId": 0, "totalGB": 0, "trafficReset": "never", "trafficResetDay": 1, "updated_at": now_ms
}

client_xhttp_dict = dict(client_reality_dict)
_vless_dec_env = os.environ.get("VLESS_DECRYPTION", "none").strip()
client_xhttp_dict["flow"] = "xtls-rprx-vision" if (_vless_dec_env and _vless_dec_env != "none") else ""

state = {
    "uid": uid, "test_email": test_email, "test_sub_id": test_sub_id,
    "test_uuid": test_uuid, "test_password": test_password, "test_auth": test_auth,
    "reality_short_ids": reality_short_ids, "reality_hex_sid": reality_hex_sid,
    "def_r_priv": def_r_priv, "def_r_pub": def_r_pub,
    "def_wg_s_priv": def_wg_s_priv, "def_wg_s_pub": def_wg_s_pub,
    "def_wg_c_priv": def_wg_c_priv, "def_wg_c_pub": def_wg_c_pub,
    "now_ms": now_ms, "client_reality_dict": client_reality_dict,
    "client_xhttp_dict": client_xhttp_dict
}
with os.fdopen(os.open(os.path.join(os.environ["WORK_RUN_DIR"], "xui_stage2_state.json"), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    json.dump(state, f)
EOF_PY_STAGE2A

python3 - << 'EOF_PY_STAGE2B'
# -*- coding: utf-8 -*-
import os, sys, sqlite3, json, uuid, secrets, time, shutil, base64
sys.path.insert(0, os.environ["WORK_RUN_DIR"])
from xui_stage2_helper import register_or_get_inbound, gen_wg_keypair

with open(os.path.join(os.environ["WORK_RUN_DIR"], "xui_stage2_state.json"), "r", encoding="utf-8") as f:
    st_data = json.load(f)

db_path = os.environ["DB_PATH"]
conn = sqlite3.connect(db_path, timeout=60.0)
cur = conn.cursor()

try:
    cur.execute("PRAGMA busy_timeout = 60000")
    cur.execute("PRAGMA journal_mode = WAL")
    cur.execute("PRAGMA synchronous = NORMAL")
except Exception:
    pass

domain = os.environ["PRIMARY_DOMAIN"]
node_domain = os.environ.get("NODE_DOMAIN", "").strip() or domain
net_topo = os.environ.get("NET_TOPOLOGY", "single").strip()
vpn_local_ip = os.environ.get("VPN_LOCAL_IP", "").strip()
admin_local_ip = os.environ.get("ADMIN_LOCAL_IP", "").strip()
udp_bind_ip = vpn_local_ip if (net_topo == "dual_iso" and vpn_local_ip) else (admin_local_ip if (net_topo == "dual_split" and admin_local_ip) else "0.0.0.0")
node_cert_dir = (os.environ.get("NODE_CERT_DIR") or "").strip() if net_topo == "dual_iso" else (os.environ.get("PRIMARY_CERT_DIR") or "").strip()
xhttp_port = int(os.environ["XHTTP_STREAM_PORT"]) if os.environ.get("XHTTP_STREAM_PORT", "").isdigit() else 0
xhttp_path = os.environ["XHTTP_STREAM_PATH"]
vless_dekey = os.environ["VLESS_DECRYPTION"]
vless_enkey = os.environ["VLESS_ENCRYPTION"]
install_mode = os.environ.get("INSTALL_MODE", "1")
geo_profile = os.environ.get("GEO_PROFILE", "2")

uid = st_data["uid"]
test_email = st_data["test_email"]
test_sub_id = st_data["test_sub_id"]
test_uuid = st_data["test_uuid"]
test_password = st_data["test_password"]
reality_short_ids = st_data["reality_short_ids"]
reality_hex_sid = st_data["reality_hex_sid"]
def_r_priv = st_data["def_r_priv"]
def_r_pub = st_data["def_r_pub"]
def_wg_s_priv = st_data["def_wg_s_priv"]
def_wg_s_pub = st_data["def_wg_s_pub"]
def_wg_c_priv = st_data["def_wg_c_priv"]
def_wg_c_pub = st_data["def_wg_c_pub"]
now_ms = st_data["now_ms"]
client_reality_dict = st_data["client_reality_dict"]
client_xhttp_dict = st_data["client_xhttp_dict"]

vision_inbound_ids = set()
active_inbound_ids = []
new_inbound_ids = set()
cur.execute("SELECT value FROM settings WHERE key = 'panelGuid' LIMIT 1")
_pg_row = cur.fetchone()
panel_guid = str(_pg_row[0]).strip() if _pg_row and _pg_row[0] else ""

ctx = {
    "cur": cur, "uid": uid, "install_mode": install_mode,
    "domain": domain, "node_domain": node_domain, "node_cert_dir": node_cert_dir, "xhttp_path": xhttp_path,
    "vless_dekey": vless_dekey, "vless_enkey": vless_enkey,
    "active_inbound_ids": active_inbound_ids,
    "new_inbound_ids": new_inbound_ids,
    "panel_guid": panel_guid,
    "agh_domain": os.environ.get("AGH_DOMAIN", "").strip().lower(),
    "enable_agh": os.environ.get("ENABLE_AGH", "0").strip() == "1"
}

ib1_id = None
ib2_id = None
ib3_id = None
ib4_id = None
ib5_id = None
steal_hosts_entries = []
classic_hosts_entries = []

# 1. Steal-Oneself REALITY (Anti-Loop Fallback 9443)
if os.environ.get("ENABLE_STEAL") == "1":
    steal_dict = {}
    raw_steal = os.environ.get("STEAL_CONFIG_DATA", "").strip(";")
    if raw_steal:
        for item in raw_steal.split(";"):
            if "=" in item:
                p_part, doms_csv = item.split("=", 1)
                steal_dict[p_part] = [d.strip() for d in doms_csv.split(",") if d.strip()]

    for p_str, doms in steal_dict.items():
        p = int(p_str)
        tag = f"in-steal-reality-{p}" if p != 45443 else "in-steal-reality"
        primary_steal_sni = doms[0] if doms else f"cdn.{domain}"
        remark = f"REALITY Steal-OneSelf ({primary_steal_sni})"
        s_obj = {"clients": [client_reality_dict], "decryption": "none", "encryption": "none"}
        st_obj = {
            "network": "tcp", "security": "reality",
            "tcpSettings": {"acceptProxyProtocol": True, "header": {"type": "none"}},
            "realitySettings": {
                "show": False, "xver": 1, "target": "127.0.0.1:9443", "dest": "127.0.0.1:9443",
                "serverNames": doms, "privateKey": def_r_priv, "minClientVer": "0.0.0",
                "maxClientVer": "", "maxTimediff": 0, "shortIds": reality_short_ids,
                "mldsa65Seed": "",
                "settings": {"publicKey": def_r_pub, "fingerprint": "firefox", "serverName": primary_steal_sni, "shortId": reality_hex_sid, "spiderX": "/", "mldsa65Verify": ""},
                "spiderX": "/"
            },
            "externalProxy": [{"dest": primary_steal_sni, "port": 443, "forceTls": "same", "sni": primary_steal_sni, "remark": remark}]
        }
        ib1_id = register_or_get_inbound(ctx, p, "vless", tag, remark, s_obj, st_obj)
        vision_inbound_ids.add(ib1_id)
        steal_hosts_entries.append((ib1_id, primary_steal_sni, remark))

# 2. Classic REALITY
if os.environ.get("ENABLE_CLASSIC") == "1":
    classic_dict = {}
    raw_classic = os.environ.get("CLASSIC_CONFIG_DATA", "").strip(";")
    if raw_classic:
        for item in raw_classic.split(";"):
            if "=" in item:
                cp_part, snis_csv = item.split("=", 1)
                classic_dict[cp_part] = [s.strip() for s in snis_csv.split(",") if s.strip()]

    for p_str, snis in classic_dict.items():
        p = int(p_str)
        primary_sni = snis[0] if snis else "www.tixeo.com"
        tag = f"in-classic-reality-{p}" if p != 46443 else "in-classic-reality"
        remark = f"REALITY Classic ({primary_sni})"
        c_obj = {"clients": [client_reality_dict], "decryption": "none", "encryption": "none"}
        ct_obj = {
            "network": "tcp", "security": "reality",
            "tcpSettings": {"acceptProxyProtocol": True, "header": {"type": "none"}},
            "realitySettings": {
                "show": False, "xver": 0, "target": f"{primary_sni}:443", "dest": f"{primary_sni}:443",
                "serverNames": snis, "privateKey": def_r_priv, "minClientVer": "0.0.0",
                "maxClientVer": "", "maxTimediff": 0, "shortIds": reality_short_ids,
                "mldsa65Seed": "",
                "settings": {"publicKey": def_r_pub, "fingerprint": "firefox", "serverName": primary_sni, "shortId": reality_hex_sid, "spiderX": "/", "mldsa65Verify": ""},
                "spiderX": "/"
            },
            "externalProxy": [{"dest": node_domain, "port": 443, "forceTls": "same", "sni": primary_sni, "remark": remark}]
        }
        ib2_id = register_or_get_inbound(ctx, p, "vless", tag, remark, c_obj, ct_obj)
        vision_inbound_ids.add(ib2_id)
        classic_hosts_entries.append((ib2_id, primary_sni, remark))

# 3. VLESS xHTTP (Native H2 Stream-One) + ML-KEM-768
if os.environ.get("ENABLE_XHTTP") == "1" and xhttp_port > 0 and xhttp_path:
    remark_xhttp = f"VLESS xHTTP ({node_domain})"
    x_obj = {
        "clients": [client_xhttp_dict],
        "decryption": vless_dekey,
        "encryption": vless_enkey
    }
    xt_obj = {
        "network": "xhttp",
        "xhttpSettings": {
            "path": xhttp_path, "host": node_domain, "mode": "stream-one", "noSSEHeader": True,
            "xPaddingBytes": "120-1120", "xPaddingObfsMode": True,
            "xPaddingPlacement": "header", "xPaddingHeader": "X-Amz-Meta-Trace", "xPaddingMethod": "tokenish",
            "xPaddingKey": "X-Amz-Meta-Trace",
            "xmux": {"maxConcurrency": "0", "maxConnections": "2-3", "cMaxReuseTimes": "150-300", "hMaxRequestTimes": "300-500", "hMaxReusableSecs": "900-1800", "hKeepAlivePeriod": 3000},
            "enableXmux": True
        },
        "security": "none",
        "sockopt": {"trustedXForwardedFor": ["X-Forwarded-For"]},
        "externalProxy": [{"dest": node_domain, "port": 443, "forceTls": "tls", "sni": node_domain, "fingerprint": "firefox", "alpn": ["h2"], "remark": remark_xhttp}]
    }
    ib3_id = register_or_get_inbound(ctx, xhttp_port, "vless", "in-xhttp-stream", remark_xhttp, x_obj, xt_obj)
    if vless_dekey and vless_dekey != "none":
        vision_inbound_ids.add(ib3_id)

# 4. Hysteria 2
if os.environ.get("ENABLE_HY2") == "1":
    hp = int(os.environ["HY2_PORT"])
    ssl_dir = os.environ["SSL_BASE_DIR"]
    cert_dir = node_cert_dir or f"{ssl_dir}/{node_domain}"
    remark_hy2 = f"Hysteria 2 ({node_domain})"
    hy_client = dict(client_reality_dict)
    hy_client.pop("flow", None)
    hy_client["auth"] = test_password
    hy_client["password"] = test_password
    h_obj = {"clients": [hy_client], "version": 2}
    ht_obj = {
        "network": "hysteria",
        "hysteriaSettings": {"version": 2, "udpIdleTimeout": 60, "masquerade": {"type": "proxy", "url": "http://127.0.0.1:8088"}},
        "finalmask": {
            "quicParams": {
                "congestion": "brutal",
                "bbrProfile": "aggressive",
                "brutalUp": os.environ.get("HY2_BRUTAL_UP", "500 mbps"),
                "brutalDown": os.environ.get("HY2_BRUTAL_DOWN", "500 mbps"),
                "initStreamReceiveWindow": 8388608,
                "maxStreamReceiveWindow": 8388608,
                "initConnectionReceiveWindow": 20971520,
                "maxConnectionReceiveWindow": 20971520,
                "maxIncomingStreams": 1024,
                "disablePathMTUDiscovery": False
            }
        },
        "security": "tls",
        "tlsSettings": {
            "serverName": node_domain, "minVersion": "1.3", "maxVersion": "1.3",
            "certificates": [{"certificateFile": f"{cert_dir}/fullchain.pem", "keyFile": f"{cert_dir}/privkey.pem"}],
            "alpn": ["h3"]
        },
        "externalProxy": [{"dest": node_domain, "port": hp, "forceTls": "tls", "alpn": ["h3"], "remark": remark_hy2}]
    }
    ib4_id = register_or_get_inbound(ctx, hp, "hysteria", "in-hysteria2", remark_hy2, h_obj, ht_obj, listen=udp_bind_ip)

# 5. AmneziaWG v3.2 (3X-UI) — выделенный пир AWG-v3-Client (без попадания в подписку Test)
awg3_client_meta = None
if os.environ.get("ENABLE_AWG_V3") == "1":
    a3p = int(os.environ["AWG_V3_PORT"])
    remark_awg3 = f"AmneziaWG v3.2 ({node_domain})"
    awg3_dns_prim = "77.88.8.8" if geo_profile == "1" else "1.1.1.1"
    awg3_dns_sec = "77.88.8.1" if geo_profile == "1" else "8.8.8.8"
    awg3_uuid = str(uuid.uuid4())
    awg3_sub_id = f"sub_{secrets.token_hex(10)}"
    awg3_pwd = secrets.token_hex(8)
    awg3_client_meta = {
        "email": "AWG-v3-Client", "sub_id": awg3_sub_id, "uuid": awg3_uuid,
        "password": awg3_pwd, "auth": awg3_pwd, "priv": def_wg_c_priv, "pub": def_wg_c_pub,
        "ip": "10.8.1.2/32"
    }
    a3_client = {
        "allowedIPs": ["10.8.1.2/32"], "auth": awg3_pwd, "comment": "Dedicated AWG v3.2 Peer",
        "created_at": now_ms, "email": "AWG-v3-Client", "enable": True, "expiryTime": 0,
        "id": awg3_uuid, "keepAlive": 25, "limitIp": 0, "password": awg3_pwd,
        "privateKey": def_wg_c_priv, "publicKey": def_wg_c_pub, "reset": 0, "resetDay": 0,
        "resetMax": 0, "security": "auto", "subId": awg3_sub_id, "tgId": 0, "totalGB": 0,
        "trafficReset": "never", "trafficResetDay": 1, "updated_at": now_ms
    }

    _h_bands = [(100000000, 400000000), (500000000, 800000000), (900000000, 1200000000), (1300000000, 1700000000)]
    _h_vals = []
    for _blo, _bhi in _h_bands:
        _lo = _blo + secrets.randbelow(100000000)
        _hi = min(_lo + 50000000 + secrets.randbelow(100000000), _bhi)
        _h_vals.append(f"{_lo}-{_hi}")
    secrets.SystemRandom().shuffle(_h_vals)
    a3_h1, a3_h2, a3_h3, a3_h4 = _h_vals
    _a3_i1 = "<b 0xc00000000108><r 8><b 0x08><r 8><b 0x004400><r 1174>"

    a3_obj = {
        "clients": [a3_client],
        "server": {
            "h1": a3_h1, "h2": a3_h2, "h3": a3_h3, "h4": a3_h4,
            "i1": _a3_i1,
            "jc": 4, "jmin": 40, "jmax": 70, "s1": 48, "s2": 60, "s3": 32, "s4": 16,
            "mtu": 1360, "primaryDns": awg3_dns_prim, "secondaryDns": awg3_dns_sec,
            "privateKey": def_wg_s_priv, "publicKey": def_wg_s_pub,
            "randomTrailers": False, "disableCookies": True, "contentPaddingAddition": "",
            "keepaliveTimeout": "20-25", "rekeyAfterTime": "300-500", "rekeyTimeout": "10-15",
            "rejectAfterTime": "600-900", "maxHandshakeAttempts": "10-15",
            "subnetCidr": 24, "subnetIp": "10.8.1.0"
        }
    }
    a3t_obj = {"externalProxy": [{"dest": node_domain, "port": a3p, "remark": remark_awg3}]}
    ib5_id = register_or_get_inbound(ctx, a3p, "amneziawg", "in-awg-v3", remark_awg3, a3_obj, a3t_obj, listen=udp_bind_ip)

cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
tables = set(r[0] for r in cur.fetchall())

if "clients" in tables:
    cur.execute("PRAGMA table_info(clients)")
    client_cols = {r[1] for r in cur.fetchall()}

    if install_mode == "1":
        client_data_map = {
            "email": test_email, "sub_id": test_sub_id, "uuid": test_uuid, "password": test_password,
            "auth": test_password, "flow": "xtls-rprx-vision", "security": "auto", "reverse": "",
            "wg_private_key": "", "wg_public_key": "", "wg_allowed_ips": "",
            "wg_pre_shared_key": "", "wg_keep_alive": 25, "wg_forwarded_ports": "", "secret": "",
            "ad_tag": "", "limit_ip": 0, "limit_hwid": 0, "total_gb": 0, "expiry_time": 0,
            "enable": 1, "tg_id": 0, "group_name": "", "group": "", "comment": "", "reset": 0, "reset_day": 0,
            "reset_max": 0, "traffic_reset": "never", "traffic_reset_day": 1,
            "created_at": now_ms, "updated_at": now_ms, "sync_orphaned_at": 0
        }
        filtered_client_data = {k: v for k, v in client_data_map.items() if k in client_cols}
        c_keys = list(filtered_client_data.keys())
        c_vals = [filtered_client_data[k] for k in c_keys]
        placeholders = ",".join(["?"] * len(c_keys))
        cur.execute(f"INSERT INTO clients ({','.join(f'\"{k}\"' for k in c_keys)}) VALUES ({placeholders})", c_vals)
        client_global_id = cur.lastrowid

        test_inbound_ids = [ib_id for ib_id in active_inbound_ids if ib_id is not None and ib_id != ib5_id]
        if "client_inbounds" in tables and client_global_id:
            active_inbound_links = [
                (ib_id, "xtls-rprx-vision" if ib_id in vision_inbound_ids else "")
                for ib_id in test_inbound_ids
            ]
            for ib_id, flow_val in active_inbound_links:
                cur.execute("INSERT OR IGNORE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                            (client_global_id, ib_id, flow_val, now_ms))

        if "client_traffics" in tables:
            for ib_id in test_inbound_ids:
                cur.execute("SELECT 1 FROM client_traffics WHERE LOWER(email) = LOWER(?) LIMIT 1", (test_email,))
                if cur.fetchone() is None:
                    cur.execute("INSERT OR IGNORE INTO client_traffics (inbound_id, enable, email, up, down, expiry_time, total, reset) VALUES (?, 1, ?, 0, 0, 0, 0, 0)",
                                (ib_id, test_email))

        if ib5_id is not None and awg3_client_meta is not None:
            awg3_data_map = {
                "email": awg3_client_meta["email"], "sub_id": awg3_client_meta["sub_id"],
                "uuid": awg3_client_meta["uuid"], "password": awg3_client_meta["password"],
                "auth": awg3_client_meta["auth"], "flow": "", "security": "auto", "reverse": "",
                "wg_private_key": awg3_client_meta["priv"], "wg_public_key": awg3_client_meta["pub"],
                "wg_allowed_ips": awg3_client_meta["ip"], "wg_pre_shared_key": "",
                "wg_keep_alive": 25, "wg_forwarded_ports": "", "secret": "",
                "ad_tag": "", "limit_ip": 0, "limit_hwid": 0, "total_gb": 0, "expiry_time": 0,
                "enable": 1, "tg_id": 0, "group_name": "", "group": "",
                "comment": "Dedicated AWG v3.2 Peer", "reset": 0, "reset_day": 0,
                "reset_max": 0, "traffic_reset": "never", "traffic_reset_day": 1,
                "created_at": now_ms, "updated_at": now_ms, "sync_orphaned_at": 0
            }
            flt_a3 = {k: v for k, v in awg3_data_map.items() if k in client_cols}
            a3_keys = list(flt_a3.keys())
            a3_vals = [flt_a3[k] for k in a3_keys]
            a3_ph = ",".join(["?"] * len(a3_keys))
            cur.execute(f"INSERT INTO clients ({','.join(f'\"{k}\"' for k in a3_keys)}) VALUES ({a3_ph})", a3_vals)
            awg3_cid = cur.lastrowid
            if "client_inbounds" in tables and awg3_cid:
                cur.execute("INSERT OR IGNORE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                            (awg3_cid, ib5_id, "", now_ms))
            if "client_traffics" in tables:
                cur.execute("SELECT 1 FROM client_traffics WHERE LOWER(email) = LOWER(?) LIMIT 1", (awg3_client_meta["email"],))
                if cur.fetchone() is None:
                    cur.execute("INSERT OR IGNORE INTO client_traffics (inbound_id, enable, email, up, down, expiry_time, total, reset) VALUES (?, 1, ?, 0, 0, 0, 0, 0)",
                                (ib5_id, awg3_client_meta["email"]))

    elif install_mode == "2":
        if "inbounds" in tables:
            cur.execute("PRAGMA table_info(inbounds)")
            _dis_ib_cols = {r[1] for r in cur.fetchall()}
            _dis_parts = []
            _dis_params = []
            if "node_id" in _dis_ib_cols:
                _dis_parts.append("(node_id IS NULL OR node_id = 0)")
            if "origin_node_guid" in _dis_ib_cols:
                if panel_guid:
                    _dis_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                    _dis_params.append(panel_guid)
                else:
                    _dis_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
            _nc_dis = (" AND " + " AND ".join(_dis_parts)) if _dis_parts else ""
            if os.environ.get("ENABLE_HY2") != "1":
                cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'hysteria'{_nc_dis}", _dis_params)
            if os.environ.get("ENABLE_AWG_V3") != "1":
                cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'amneziawg'{_nc_dis}", _dis_params)
            if os.environ.get("ENABLE_XHTTP") != "1":
                cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'vless' AND stream_settings LIKE '%xhttp%'{_nc_dis}", _dis_params)
            if os.environ.get("ENABLE_STEAL") != "1":
                cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'vless' AND stream_settings LIKE '%reality%' AND (tag LIKE '%in-steal%' OR stream_settings LIKE '%127.0.0.1:9443%'){_nc_dis}", _dis_params)
            if os.environ.get("ENABLE_CLASSIC") != "1":
                cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'vless' AND stream_settings LIKE '%reality%' AND tag LIKE '%in-classic%'{_nc_dis}", _dis_params)
        if "client_traffics" in tables and "inbounds" in tables:
            if "client_inbounds" in tables and "clients" in tables:
                cur.execute(
                    "UPDATE OR IGNORE client_traffics SET inbound_id = ("
                    "SELECT ci.inbound_id FROM client_inbounds ci "
                    "JOIN clients c ON c.id = ci.client_id "
                    "JOIN inbounds i ON i.id = ci.inbound_id "
                    "WHERE LOWER(c.email) = LOWER(client_traffics.email) "
                    "ORDER BY i.enable DESC, ci.inbound_id ASC LIMIT 1"
                    ") WHERE inbound_id NOT IN (SELECT id FROM inbounds) AND EXISTS ("
                    "SELECT 1 FROM client_inbounds ci JOIN clients c ON c.id = ci.client_id "
                    "JOIN inbounds i ON i.id = ci.inbound_id "
                    "WHERE LOWER(c.email) = LOWER(client_traffics.email))"
                )
            cur.execute("DELETE FROM client_traffics WHERE inbound_id NOT IN (SELECT id FROM inbounds)")

        if "client_inbounds" in tables and "inbounds" in tables:
            cur.execute("PRAGMA table_info(inbounds)")
            _rec_ib_cols = {r[1] for r in cur.fetchall()}
            _rec_parts = []
            _rec_params = []
            if "node_id" in _rec_ib_cols:
                _rec_parts.append("(node_id IS NULL OR node_id = 0)")
            if "origin_node_guid" in _rec_ib_cols:
                if panel_guid:
                    _rec_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                    _rec_params.append(panel_guid)
                else:
                    _rec_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
            _nc_rec = (" WHERE " + " AND ".join(_rec_parts)) if _rec_parts else ""
            xhttp_flow_pol = os.environ.get("MIGRATE_XHTTP_FLOW_POLICY", "keep")
            attach_new_ib = os.environ.get("ATTACH_NEW_IB_CLIENTS", "0") == "1"

            cur.execute(f"SELECT id, protocol, tag, settings, stream_settings FROM inbounds{_nc_rec}", _rec_params)
            for ib_row in cur.fetchall():
                cur_ib_id, cur_ib_proto, cur_ib_tag = ib_row[0], ib_row[1], str(ib_row[2] or "")
                cur_ib_s = json.loads(ib_row[3]) if ib_row[3] else {}
                cur_ib_st = json.loads(ib_row[4]) if ib_row[4] else {}

                if cur_ib_id in new_inbound_ids and cur_ib_proto in ("vless", "hysteria"):
                    cur.execute("SELECT COUNT(*) FROM client_inbounds WHERE inbound_id = ?", (cur_ib_id,))
                    if (cur.fetchone()[0] or 0) == 0:
                        if attach_new_ib:
                            cur.execute("SELECT id, flow FROM clients WHERE enable = 1 AND uuid IS NOT NULL AND uuid != '' AND LOWER(email) != 'awg-v3-client' ORDER BY id ASC")
                            for ex_cid, ex_flow in cur.fetchall():
                                if cur_ib_proto == "hysteria":
                                    f_ov = ""
                                elif cur_ib_tag == "in-xhttp-stream":
                                    has_enc = bool(cur_ib_s.get("decryption") and cur_ib_s.get("decryption") != "none")
                                    if not has_enc or xhttp_flow_pol == "clear":
                                        f_ov = ""
                                    elif xhttp_flow_pol == "vision":
                                        f_ov = "xtls-rprx-vision"
                                    else:
                                        f_ov = str(ex_flow or "")
                                else:
                                    f_ov = str(ex_flow or "xtls-rprx-vision")
                                cur.execute("INSERT OR IGNORE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)", (ex_cid, cur_ib_id, f_ov, now_ms))
                        else:
                            cur.execute("SELECT id FROM clients WHERE LOWER(email) = LOWER(?) LIMIT 1", (test_email,))
                            t_row = cur.fetchone()
                            if t_row:
                                t_cid = t_row[0]
                            else:
                                t_map = {
                                    "email": test_email, "sub_id": test_sub_id, "uuid": test_uuid, "password": test_password,
                                    "auth": test_password, "flow": "xtls-rprx-vision", "security": "auto", "reverse": "",
                                    "wg_private_key": "", "wg_public_key": "", "wg_allowed_ips": "", "wg_pre_shared_key": "",
                                    "wg_keep_alive": 25, "wg_forwarded_ports": "", "secret": "", "ad_tag": "",
                                    "limit_ip": 0, "limit_hwid": 0, "total_gb": 0, "expiry_time": 0, "enable": 1,
                                    "tg_id": 0, "group_name": "", "group": "", "comment": "", "reset": 0,
                                    "reset_day": 0, "reset_max": 0, "traffic_reset": "never", "traffic_reset_day": 1,
                                    "created_at": now_ms, "updated_at": now_ms, "sync_orphaned_at": 0
                                }
                                flt_t = {k: v for k, v in t_map.items() if k in client_cols}
                                tk_list = list(flt_t.keys())
                                cur.execute(f"INSERT INTO clients ({','.join(f'\"{k}\"' for k in tk_list)}) VALUES ({','.join(['?'] * len(tk_list))})", [flt_t[k] for k in tk_list])
                                t_cid = cur.lastrowid
                                if "client_traffics" in tables:
                                    cur.execute("INSERT OR IGNORE INTO client_traffics (inbound_id, enable, email, up, down, expiry_time, total, reset) VALUES (?, 1, ?, 0, 0, 0, 0, 0)", (cur_ib_id, test_email))
                            t_f_ov = "xtls-rprx-vision" if cur_ib_proto == "vless" else ""
                            cur.execute("INSERT OR IGNORE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)", (t_cid, cur_ib_id, t_f_ov, now_ms))

                existing_clients_map = {}
                for old_c in cur_ib_s.get("clients", []):
                    if isinstance(old_c, dict):
                        if old_c.get("id"):
                            existing_clients_map[("id", str(old_c["id"]))] = old_c
                        if old_c.get("email"):
                            existing_clients_map[("email", str(old_c["email"]))] = old_c

                opt_cols = [col for col in ["enable", "expiry_time", "total_gb", "reset", "limit_ip", "tg_id", "comment", "security"] if col in client_cols]
                base_select = "c.id, c.email, c.uuid, c.password, c.auth, c.flow, c.wg_public_key, c.wg_allowed_ips, ci.flow_override, c.sub_id"
                extra_select = (", " + ", ".join(f"c.{col}" for col in opt_cols)) if opt_cols else ""
                cur.execute(
                    f"SELECT {base_select}{extra_select} FROM client_inbounds ci JOIN clients c ON c.id = ci.client_id WHERE ci.inbound_id = ?",
                    (cur_ib_id,)
                )
                mapped_clients = cur.fetchall()

                if mapped_clients:
                    is_xhttp = (cur_ib_tag == "in-xhttp-stream" or cur_ib_st.get("network") == "xhttp")
                    has_xhttp_enc = bool(cur_ib_s.get("decryption") and cur_ib_s.get("decryption") != "none")
                    has_tls_sec = bool(cur_ib_st.get("security") and cur_ib_st.get("security") != "none")
                    reconciled_client_list = []
                    for row_c in mapped_clients:
                        cid, cemail, cuuid, cpwd, cauth, cflow, cwg_pub, cwg_ips, cflow_over, csub_id = row_c[:10]
                        extra_vals = dict(zip(opt_cols, row_c[10:]))
                        prev_c = existing_clients_map.get(("email", str(cemail))) or existing_clients_map.get(("id", str(cuuid))) or {}
                        c_entry = dict(prev_c) if isinstance(prev_c, dict) else {}

                        if cur_ib_proto == "vless":
                            if is_xhttp:
                                if (not has_xhttp_enc and not has_tls_sec) or xhttp_flow_pol == "clear":
                                    target_flow = ""
                                elif xhttp_flow_pol == "vision":
                                    target_flow = "xtls-rprx-vision"
                                elif cflow_over is not None and cflow_over != "":
                                    target_flow = str(cflow_over)
                                elif prev_c.get("flow") is not None:
                                    target_flow = str(prev_c.get("flow"))
                                else:
                                    target_flow = str(cflow or "")
                            else:
                                target_flow = str(cflow_over if (cflow_over is not None and cflow_over != "") else (prev_c.get("flow") or cflow or "xtls-rprx-vision"))

                        resolved_sub_id = str(csub_id).strip() if csub_id else (c_entry.get("subId") or secrets.token_hex(8))
                        if (not csub_id or not str(csub_id).strip()) and "sub_id" in client_cols:
                            cur.execute("UPDATE clients SET sub_id = ? WHERE id = ?", (resolved_sub_id, cid))
                        c_entry.update({
                            "id": cuuid,
                            "email": cemail,
                            "subId": resolved_sub_id,
                            "enable": bool(extra_vals["enable"]) if "enable" in extra_vals and extra_vals["enable"] is not None else c_entry.get("enable", True),
                            "expiryTime": int(extra_vals["expiry_time"]) if "expiry_time" in extra_vals and extra_vals["expiry_time"] is not None else int(c_entry.get("expiryTime", 0) or 0),
                            "totalGB": int(extra_vals["total_gb"]) if "total_gb" in extra_vals and extra_vals["total_gb"] is not None else int(c_entry.get("totalGB", 0) or 0),
                            "reset": int(extra_vals["reset"]) if "reset" in extra_vals and extra_vals["reset"] is not None else int(c_entry.get("reset", 0) or 0)
                        })
                        if "limit_ip" in extra_vals and extra_vals["limit_ip"] is not None:
                            c_entry["limitIp"] = int(extra_vals["limit_ip"])
                        if "tg_id" in extra_vals and extra_vals["tg_id"] is not None:
                            c_entry["tgId"] = int(extra_vals["tg_id"])
                        if "comment" in extra_vals and extra_vals["comment"] is not None:
                            c_entry["comment"] = str(extra_vals["comment"])
                        if cur_ib_proto == "vless":
                            c_entry["flow"] = target_flow
                            if (cflow_over or "") != (target_flow or ""):
                                cur.execute("UPDATE client_inbounds SET flow_override = ? WHERE client_id = ? AND inbound_id = ?", (target_flow, cid, cur_ib_id))
                            if "security" in extra_vals and extra_vals["security"]:
                                c_entry["security"] = str(extra_vals["security"])
                            if cpwd: c_entry["password"] = cpwd
                            if cauth: c_entry["auth"] = cauth
                        elif cur_ib_proto == "hysteria":
                            c_entry["auth"] = cauth if cauth else (cpwd if cpwd else cemail)
                            c_entry["password"] = cpwd if cpwd else (cauth if cauth else cemail)
                            c_entry.pop("flow", None)
                        elif cur_ib_proto in ["amneziawg", "wireguard"]:
                            c_entry["publicKey"] = cwg_pub if cwg_pub else c_entry.get("publicKey", "")
                            try:
                                parsed_aips = json.loads(cwg_ips) if (cwg_ips and cwg_ips.startswith("[")) else ([cwg_ips] if cwg_ips else [])
                            except Exception:
                                parsed_aips = [cwg_ips] if cwg_ips else []
                            if parsed_aips:
                                c_entry["allowedIPs"] = parsed_aips
                            c_entry.pop("flow", None)
                        else:
                            if cpwd: c_entry["password"] = cpwd
                            if cauth: c_entry["auth"] = cauth
                        reconciled_client_list.append(c_entry)

                    cur_ib_s["clients"] = reconciled_client_list
                    cur.execute("UPDATE inbounds SET settings = ? WHERE id = ?",
                                (json.dumps(cur_ib_s, ensure_ascii=False), cur_ib_id))

        if ib5_id is not None and "inbounds" in tables:
            def _is_valid_wg_key(val):
                if not isinstance(val, str) or not val.strip():
                    return False
                try:
                    return len(base64.b64decode(val.strip().encode("ascii"), validate=True)) == 32
                except Exception:
                    return False

            def _norm_cidr(val):
                ip_part = str(val or "").strip().split("/")[0].strip()
                return f"{ip_part}/32" if ip_part else ""

            cur.execute("SELECT settings FROM inbounds WHERE id = ?", (ib5_id,))
            awg_row = cur.fetchone()
            if awg_row:
                awg_s = json.loads(awg_row[0]) if awg_row[0] else {}
                srv_sub = str(awg_s.get("server", {}).get("subnetIp") or "10.8.1.0").strip()
                sub_octets = srv_sub.split(".")
                if len(sub_octets) != 4:
                    sub_octets = ["10", "8", "1", "0"]
                sub_pref = ".".join(sub_octets[:3]) + "."
                used_awg_ips = {f"{sub_pref}0/32", f"{sub_pref}1/32", f"{sub_pref}255/32"}
                ip_owners = {}
                if "wg_allowed_ips" in client_cols:
                    cur.execute(
                        "SELECT c.id, c.wg_allowed_ips FROM client_inbounds ci JOIN clients c ON c.id = ci.client_id WHERE ci.inbound_id = ? AND c.wg_allowed_ips IS NOT NULL AND c.wg_allowed_ips != ''",
                        (ib5_id,)
                    )
                    for c_id_r, c_ip_r in cur.fetchall():
                        nc_r = _norm_cidr(c_ip_r)
                        if nc_r.startswith(sub_pref):
                            used_awg_ips.add(nc_r)
                            ip_owners.setdefault(nc_r, int(c_id_r))
                prev_awg_by_email = {}
                prev_awg_by_uuid = {}
                for old_c in awg_s.get("clients", []):
                    if isinstance(old_c, dict):
                        em_k = str(old_c.get("email") or "").strip()
                        uid_k = str(old_c.get("id") or "").strip()
                        aips_v = old_c.get("allowedIPs")
                        if isinstance(aips_v, list):
                            for ip_x in aips_v:
                                nc = _norm_cidr(ip_x)
                                if nc:
                                    used_awg_ips.add(nc)
                        if em_k:
                            prev_awg_by_email[em_k] = old_c
                        if uid_k:
                            prev_awg_by_uuid[uid_k] = old_c

                def _alloc_awg_ip():
                    for ho in range(2, 255):
                        cand = f"{sub_pref}{ho}/32"
                        if cand not in used_awg_ips:
                            used_awg_ips.add(cand)
                            return cand
                    return ""

                awg_sel_cols = [c for c in ["id", "email", "sub_id", "uuid", "password", "auth", "wg_private_key", "wg_public_key", "wg_allowed_ips", "limit_ip", "total_gb", "expiry_time", "enable", "tg_id", "comment", "reset", "reset_day", "reset_max", "traffic_reset", "traffic_reset_day", "security", "created_at"] if c in client_cols]
                cur.execute("SELECT COUNT(*) FROM client_inbounds WHERE inbound_id = ?", (ib5_id,))
                has_existing_awg_links = (cur.fetchone()[0] or 0) > 0
                if has_existing_awg_links:
                    sel_q = ", ".join(f"c.{col}" for col in awg_sel_cols)
                    cur.execute(f"SELECT {sel_q} FROM client_inbounds ci JOIN clients c ON c.id = ci.client_id WHERE ci.inbound_id = ? ORDER BY c.id ASC", (ib5_id,))
                    all_active_c = cur.fetchall()
                else:
                    cur.execute(f"SELECT {', '.join(awg_sel_cols)} FROM clients WHERE LOWER(email) = 'awg-v3-client' LIMIT 1")
                    all_active_c = cur.fetchall()
                    if not all_active_c:
                        _a3_pk, _a3_pub = gen_wg_keypair()
                        _a3_pwd = secrets.token_hex(8)
                        _a3_ins = {
                            "email": "AWG-v3-Client", "sub_id": f"sub_{secrets.token_hex(10)}",
                            "uuid": str(uuid.uuid4()), "password": _a3_pwd, "auth": _a3_pwd,
                            "flow": "", "security": "auto", "reverse": "",
                            "wg_private_key": _a3_pk, "wg_public_key": _a3_pub, "wg_allowed_ips": "",
                            "wg_pre_shared_key": "", "wg_keep_alive": 25, "wg_forwarded_ports": "",
                            "secret": "", "ad_tag": "", "limit_ip": 0, "limit_hwid": 0,
                            "total_gb": 0, "expiry_time": 0, "enable": 1, "tg_id": 0,
                            "group_name": "", "group": "", "comment": "Dedicated AWG v3.2 Peer",
                            "reset": 0, "reset_day": 0, "reset_max": 0, "traffic_reset": "never",
                            "traffic_reset_day": 1, "created_at": now_ms, "updated_at": now_ms,
                            "sync_orphaned_at": 0
                        }
                        _a3_flt = {k: v for k, v in _a3_ins.items() if k in client_cols}
                        _a3_k = list(_a3_flt.keys())
                        cur.execute(
                            f"INSERT INTO clients ({','.join(f'\"{k}\"' for k in _a3_k)}) VALUES ({','.join(['?'] * len(_a3_k))})",
                            [_a3_flt[k] for k in _a3_k],
                        )
                        cur.execute(f"SELECT {', '.join(awg_sel_cols)} FROM clients WHERE LOWER(email) = 'awg-v3-client' LIMIT 1")
                        all_active_c = cur.fetchall()
                new_awg_clients = []
                cur.execute("PRAGMA table_info(client_inbounds)")
                ci_cols_set = {r[1] for r in cur.fetchall()}
                ct_cols_set = set()
                if "client_traffics" in tables:
                    cur.execute("PRAGMA table_info(client_traffics)")
                    ct_cols_set = {r[1] for r in cur.fetchall()}

                for crow in all_active_c:
                    cd = dict(zip(awg_sel_cols, crow))
                    c_id = int(cd["id"])
                    c_em = str(cd.get("email") or "").strip()
                    c_sub = str(cd.get("sub_id") or "").strip()
                    c_uid = str(cd.get("uuid") or "").strip()
                    if not c_em or not c_sub:
                        continue
                    prev_awg = prev_awg_by_email.get(c_em) or prev_awg_by_uuid.get(c_uid)
                    if prev_awg is not None:
                        pk = str(prev_awg.get("privateKey") or cd.get("wg_private_key") or "").strip()
                        pubk = str(prev_awg.get("publicKey") or cd.get("wg_public_key") or "").strip()
                        if not (_is_valid_wg_key(pk) and _is_valid_wg_key(pubk)):
                            pk, pubk = gen_wg_keypair()
                        pa = prev_awg.get("allowedIPs")
                        aip = _norm_cidr(pa[0]) if isinstance(pa, list) and pa else ""
                        if not aip or not aip.startswith(sub_pref):
                            aip = _alloc_awg_ip()
                        c_entry_awg = dict(prev_awg)
                    else:
                        pk = str(cd.get("wg_private_key") or "").strip()
                        pubk = str(cd.get("wg_public_key") or "").strip()
                        if not (_is_valid_wg_key(pk) and _is_valid_wg_key(pubk)):
                            pk, pubk = gen_wg_keypair()
                        db_ip = _norm_cidr(cd.get("wg_allowed_ips") or "")
                        if db_ip and db_ip.startswith(sub_pref) and ip_owners.get(db_ip) in (None, c_id):
                            used_awg_ips.add(db_ip)
                            ip_owners[db_ip] = c_id
                            aip = db_ip
                        else:
                            aip = _alloc_awg_ip()
                        c_entry_awg = {}

                    if not aip:
                        continue
                    used_awg_ips.add(aip)
                    c_entry_awg.update({
                        "allowedIPs": [aip],
                        "auth": str(cd.get("auth") or ""),
                        "comment": str(cd.get("comment") or ""),
                        "created_at": int(cd.get("created_at") or now_ms),
                        "email": c_em,
                        "enable": bool(cd.get("enable")) if cd.get("enable") is not None else True,
                        "expiryTime": int(cd.get("expiry_time") or 0),
                        "id": c_uid,
                        "keepAlive": 25,
                        "limitIp": int(cd.get("limit_ip") or 0),
                        "password": str(cd.get("password") or ""),
                        "privateKey": pk,
                        "publicKey": pubk,
                        "reset": int(cd.get("reset") or 0),
                        "resetDay": int(cd.get("reset_day") or 0),
                        "resetMax": int(cd.get("reset_max") or 0),
                        "security": str(cd.get("security") or "auto"),
                        "subId": c_sub,
                        "tgId": int(cd.get("tg_id") or 0),
                        "totalGB": int(cd.get("total_gb") or 0),
                        "trafficReset": str(cd.get("traffic_reset") or "never"),
                        "trafficResetDay": int(cd.get("traffic_reset_day") or 1),
                        "updated_at": now_ms,
                    })
                    c_entry_awg.pop("flow", None)
                    new_awg_clients.append(c_entry_awg)

                    upd_sets, upd_vals = [], []
                    for cn, cv in [("wg_private_key", pk), ("wg_public_key", pubk), ("wg_allowed_ips", aip), ("wg_keep_alive", 25), ("updated_at", now_ms)]:
                        if cn in client_cols:
                            upd_sets.append(f'"{cn}" = ?')
                            upd_vals.append(cv)
                    if upd_sets:
                        upd_vals.append(c_id)
                        cur.execute(f"UPDATE clients SET {', '.join(upd_sets)} WHERE id = ?", upd_vals)

                    cur.execute("SELECT 1 FROM client_inbounds WHERE client_id = ? AND inbound_id = ?", (c_id, ib5_id))
                    if cur.fetchone() is None:
                        ci_d = {"client_id": c_id, "inbound_id": ib5_id, "flow_override": "", "created_at": now_ms}
                        ci_f = {k: v for k, v in ci_d.items() if k in ci_cols_set}
                        ci_k = list(ci_f.keys())
                        cur.execute(f"INSERT OR IGNORE INTO client_inbounds ({','.join(ci_k)}) VALUES ({','.join(['?'] * len(ci_k))})", [ci_f[k] for k in ci_k])

                    if ct_cols_set:
                        cur.execute("SELECT 1 FROM client_traffics WHERE LOWER(email) = LOWER(?) LIMIT 1", (c_em,))
                        if cur.fetchone() is None:
                            ct_d = {"inbound_id": ib5_id, "enable": 1, "email": c_em, "up": 0, "down": 0, "expiry_time": int(cd.get("expiry_time") or 0), "total": int(cd.get("total_gb") or 0), "reset": int(cd.get("reset") or 0)}
                            ct_f = {k: v for k, v in ct_d.items() if k in ct_cols_set}
                            ct_k = list(ct_f.keys())
                            cur.execute(f"INSERT OR IGNORE INTO client_traffics ({','.join(ct_k)}) VALUES ({','.join(['?'] * len(ct_k))})", [ct_f[k] for k in ct_k])

                awg_s["clients"] = new_awg_clients
                cur.execute("UPDATE inbounds SET settings = ? WHERE id = ?", (json.dumps(awg_s, ensure_ascii=False), ib5_id))

if "hosts" not in tables:
    cur.execute("""
        CREATE TABLE IF NOT EXISTS hosts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            group_id TEXT DEFAULT '',
            inbound_id INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER DEFAULT 0,
            remark TEXT DEFAULT '',
            address TEXT DEFAULT '',
            port INTEGER DEFAULT 443,
            security TEXT DEFAULT 'same',
            sni TEXT DEFAULT '',
            host_header TEXT DEFAULT '',
            path TEXT DEFAULT '',
            alpn TEXT DEFAULT '',
            fingerprint TEXT DEFAULT '',
            allow_insecure INTEGER DEFAULT 0,
            is_disabled INTEGER DEFAULT 0,
            is_hidden INTEGER DEFAULT 0,
            tags TEXT DEFAULT '',
            ech_config_list TEXT DEFAULT '',
            mux_params TEXT DEFAULT '',
            sockopt_params TEXT DEFAULT '',
            final_mask TEXT DEFAULT '',
            exclude_from_sub_types TEXT DEFAULT ''
        )
    """)

cur.execute("PRAGMA table_info(hosts)")
active_cols = {r[1] for r in cur.fetchall()}

def add_host_entry(gid, ib_id, remark, addr, port, sec, sni="", path="", alpn="", fp="", sort_order=0):
    if ib_id is None:
        return
    if isinstance(alpn, list):
        alpn = json.dumps(alpn)
    elif isinstance(alpn, str) and alpn.strip().startswith("[") and alpn.strip().endswith("]"):
        alpn = alpn.strip()
    elif alpn and isinstance(alpn, str):
        alpn = json.dumps([x.strip() for x in alpn.split(",") if x.strip()])
    else:
        alpn = "[]"
    col_candidates = {
        "group_id": gid, "groupId": gid,
        "inbound_id": ib_id, "inboundId": ib_id,
        "sort_order": sort_order, "sortOrder": sort_order,
        "remark": remark, "address": addr, "port": port, "security": sec,
        "sni": sni, "host_header": "", "hostHeader": "", "path": path,
        "alpn": alpn, "fingerprint": fp, "allow_insecure": 0, "allowInsecure": 0,
        "is_disabled": 0, "isDisabled": 0, "is_hidden": 0, "isHidden": 0,
        "tags": "[]", "ech_config_list": "", "mux_params": "", "sockopt_params": "",
        "final_mask": "", "exclude_from_sub_types": "[]",
        "pinned_peer_cert_sha256": "[]", "node_guids": "[]", "random_count": 1
    }
    insert_data = {k: v for k, v in col_candidates.items() if k in active_cols}
    keys = list(insert_data.keys())
    vals = [insert_data[k] for k in keys]
    placeholders = ",".join(["?"] * len(keys))
    cur.execute(f"INSERT INTO hosts ({','.join(keys)}) VALUES ({placeholders})", vals)

if install_mode == "1":
    for _s_ib_id, _s_sni, _s_rem in steal_hosts_entries:
        add_host_entry(str(uuid.uuid4()), _s_ib_id, _s_rem, _s_sni, 443, "same", sni=_s_sni, fp="firefox", sort_order=1)
    for _c_ib_id, _c_sni, _c_rem in classic_hosts_entries:
        add_host_entry(str(uuid.uuid4()), _c_ib_id, _c_rem, node_domain, 443, "same", sni=_c_sni, fp="firefox", sort_order=1)
    if ib3_id is not None:
        r3 = f"VLESS xHTTP ({node_domain})"
        add_host_entry(str(uuid.uuid4()), ib3_id, r3, node_domain, 443, "tls", sni=node_domain, path=xhttp_path, alpn=json.dumps(["h2"]), fp="firefox", sort_order=2)
    if ib4_id is not None:
        add_host_entry(str(uuid.uuid4()), ib4_id, f"Hysteria 2 ({node_domain})", node_domain, int(os.environ.get("HY2_PORT", 40443)), "tls", sni=node_domain, alpn=json.dumps(["h3"]), sort_order=3)
    if ib5_id is not None:
        add_host_entry(str(uuid.uuid4()), ib5_id, f"AmneziaWG v3.2 ({node_domain})", node_domain, int(os.environ.get("AWG_V3_PORT", 42443)), "same", sort_order=4)
elif install_mode == "2":
    cur.execute("PRAGMA table_info(inbounds)")
    _h_ib_cols = {r[1] for r in cur.fetchall()}
    _h_parts = []
    _h_params = []
    if "node_id" in _h_ib_cols:
        _h_parts.append("(node_id IS NULL OR node_id = 0)")
    if "origin_node_guid" in _h_ib_cols:
        if panel_guid:
            _h_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
            _h_params.append(panel_guid)
        else:
            _h_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
    _nc_hosts = (" WHERE " + " AND ".join(_h_parts)) if _h_parts else ""

    _nc_hosts_en = (_nc_hosts + " AND enable = 1") if _nc_hosts else " WHERE enable = 1"
    cur.execute(f"SELECT id, remark, settings, stream_settings, protocol, port, tag FROM inbounds{_nc_hosts_en}", _h_params)
    ib_rows = cur.fetchall()
    local_ib_ids = [r[0] for r in ib_rows]

    if local_ib_ids:
        _h_ng_cond = " AND (node_guids IS NULL OR node_guids = '' OR node_guids = '[]')" if "node_guids" in active_cols else ""
        _ib_ph = ",".join(["?"] * len(local_ib_ids))
        cur.execute(f"SELECT id, alpn FROM hosts WHERE inbound_id IN ({_ib_ph}){_h_ng_cond}", local_ib_ids)
        for _hid, _val in cur.fetchall():
            _new_alpn = "[]"
            try:
                if _val is not None and str(_val).strip():
                    _parsed = json.loads(_val)
                    if isinstance(_parsed, list):
                        _new_alpn = json.dumps([str(x).strip() for x in _parsed if str(x).strip()])
                    else:
                        _new_alpn = json.dumps([str(_parsed).strip()]) if str(_parsed).strip() else "[]"
            except Exception:
                if _val is not None and str(_val).strip():
                    _new_alpn = json.dumps([x.strip() for x in str(_val).split(",") if x.strip()])
            cur.execute("UPDATE hosts SET alpn = ? WHERE id = ?", (_new_alpn, _hid))

    for cur_ib_id, cur_ib_remark, ib_s_raw, ib_st_raw, ib_proto, cur_ib_port, cur_ib_tag in ib_rows:
        st_info = json.loads(ib_st_raw) if ib_st_raw else {}
        rs_sni = ""
        if "realitySettings" in st_info:
            s_names = st_info["realitySettings"].get("serverNames", [])
            if s_names: rs_sni = s_names[0]
        is_xhttp_ib = (ib_proto == "vless" and st_info.get("network") == "xhttp")
        is_steal_ib = ("in-steal" in str(cur_ib_tag or "").lower() or str(st_info.get("realitySettings", {}).get("dest", "")).strip() == "127.0.0.1:9443")
        target_port = 443 if ib_proto == "vless" else cur_ib_port
        _h_ng_sel = " AND (node_guids IS NULL OR node_guids = '' OR node_guids = '[]')" if "node_guids" in active_cols else ""
        cur.execute(f"SELECT id, sni, group_id, address, path FROM hosts WHERE inbound_id = ?{_h_ng_sel}", (cur_ib_id,))
        existing_h = cur.fetchall()
        def _upd_host(hid, vals_map):
            flt = {k: v for k, v in vals_map.items() if k in active_cols}
            if not flt:
                return
            ks = list(flt.keys())
            cur.execute(f"UPDATE hosts SET {', '.join(f'{k} = ?' for k in ks)} WHERE id = ?", [flt[k] for k in ks] + [hid])

        _preserve_h = os.environ.get("PRESERVE_CUSTOM_HOSTS", "0") == "1"
        if ib_proto == "hysteria":
            if existing_h:
                if not _preserve_h:
                    for h_row in existing_h:
                        gid_keep = h_row[2] if (h_row[2] and str(h_row[2]).strip()) else str(uuid.uuid4())
                        _upd_host(h_row[0], {"group_id": gid_keep, "address": node_domain, "port": target_port, "security": "tls", "sni": node_domain, "alpn": json.dumps(["h3"]), "fingerprint": "", "is_disabled": 0, "is_hidden": 0})
            else:
                add_host_entry(str(uuid.uuid4()), cur_ib_id, cur_ib_remark, node_domain, target_port, "tls", sni=node_domain, alpn=json.dumps(["h3"]), fp="", sort_order=3)
        elif ib_proto in ("amneziawg", "wireguard"):
            if existing_h:
                if not _preserve_h:
                    for h_row in existing_h:
                        gid_keep = h_row[2] if (h_row[2] and str(h_row[2]).strip()) else str(uuid.uuid4())
                        _upd_host(h_row[0], {"group_id": gid_keep, "address": node_domain, "port": target_port, "security": "same", "sni": "", "alpn": "[]", "fingerprint": "", "is_disabled": 0, "is_hidden": 0})
            else:
                add_host_entry(str(uuid.uuid4()), cur_ib_id, cur_ib_remark, node_domain, target_port, "same", sni="", alpn="[]", fp="", sort_order=4)
        elif is_xhttp_ib:
            eff_xhttp_path = xhttp_path or str(st_info.get("xhttpSettings", {}).get("path", "")).strip()
            if existing_h:
                if not _preserve_h:
                    for h_row in existing_h:
                        gid_keep = h_row[2] if (h_row[2] and str(h_row[2]).strip()) else str(uuid.uuid4())
                        row_path = eff_xhttp_path or str(h_row[4] or "").strip()
                        _upd_host(h_row[0], {"group_id": gid_keep, "address": node_domain, "port": 443, "security": "tls", "sni": node_domain, "path": row_path, "alpn": json.dumps(["h2"]), "fingerprint": "firefox", "is_disabled": 0, "is_hidden": 0})
            else:
                add_host_entry(str(uuid.uuid4()), cur_ib_id, cur_ib_remark, node_domain, 443, "tls", sni=node_domain, path=eff_xhttp_path, alpn=json.dumps(["h2"]), fp="firefox", sort_order=2)
        else:
            if existing_h:
                if not _preserve_h:
                    for h_row in existing_h:
                        gid_keep = h_row[2] if (h_row[2] and str(h_row[2]).strip()) else str(uuid.uuid4())
                        _agh_dom_l = os.environ.get("AGH_DOMAIN", "").strip().lower()
                        _raw_hsni = h_row[1].strip() if (h_row[1] and h_row[1].strip()) else ""
                        if is_steal_ib and _raw_hsni.lower() in {d for d in (domain.lower(), node_domain.lower(), _agh_dom_l) if d}:
                            target_sni = rs_sni
                        else:
                            target_sni = _raw_hsni or rs_sni
                        target_addr = (target_sni or node_domain) if is_steal_ib else node_domain
                        _upd_host(h_row[0], {"group_id": gid_keep, "address": target_addr, "port": target_port, "sni": target_sni})
            else:
                add_host_entry(str(uuid.uuid4()), cur_ib_id, cur_ib_remark, (rs_sni or node_domain) if is_steal_ib else node_domain, target_port, "same", sni=rs_sni or node_domain, fp="firefox", sort_order=1)

    if ib3_id is not None:
        _h3_ng = " AND (node_guids IS NULL OR node_guids = '' OR node_guids = '[]')" if "node_guids" in active_cols else ""
        cur.execute(f"SELECT id, group_id FROM hosts WHERE inbound_id = ?{_h3_ng}", (ib3_id,))
        h3_row = cur.fetchone()
        if h3_row:
            if os.environ.get("PRESERVE_CUSTOM_HOSTS", "0") != "1":
                gid3_keep = h3_row[1] if (h3_row[1] and str(h3_row[1]).strip()) else str(uuid.uuid4())
                h3_upd = {k: v for k, v in {"group_id": gid3_keep, "address": node_domain, "port": 443, "sni": node_domain, "path": xhttp_path, "alpn": json.dumps(["h2"])}.items() if k in active_cols}
                if h3_upd:
                    h3_ks = list(h3_upd.keys())
                    cur.execute(f"UPDATE hosts SET {', '.join(f'{k} = ?' for k in h3_ks)} WHERE id = ?", [h3_upd[k] for k in h3_ks] + [h3_row[0]])
        else:
            cur.execute("SELECT remark FROM inbounds WHERE id = ?", (ib3_id,))
            r3_row = cur.fetchone()
            r3 = r3_row[0] if r3_row else f"VLESS xHTTP ({node_domain})"
            add_host_entry(str(uuid.uuid4()), ib3_id, r3, node_domain, 443, "tls", sni=node_domain, path=xhttp_path, alpn=json.dumps(["h2"]), fp="firefox", sort_order=2)

if "client_inbounds" in tables:
    cur.execute("PRAGMA table_info(client_inbounds)")
    if "incarnation" in {r[1] for r in cur.fetchall()}:
        cur.execute("UPDATE client_inbounds SET incarnation = lower(hex(randomblob(16))) WHERE incarnation IS NULL OR incarnation = ''")

conn.commit()
try:
    cur.execute("PRAGMA wal_checkpoint(TRUNCATE)")
except Exception:
    pass
conn.close()

_wrd = os.environ["WORK_RUN_DIR"]
_cred_fd = os.open(os.path.join(_wrd, "vpn_unified_creds.txt"), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(_cred_fd, "w", encoding="utf-8") as f:
    f.write(f"UNIFIED_SUB_ID={test_sub_id}\n")
    f.write(f"UNIFIED_UUID={test_uuid}\n")
    f.write(f"TEST_EMAIL={test_email}\n")

for tmp_p in [os.path.join(_wrd, "xui_stage2_state.json"), os.path.join(_wrd, "xui_stage2_helper.py")]:
    if os.path.exists(tmp_p):
        os.remove(tmp_p)
shutil.rmtree(os.path.join(_wrd, "__pycache__"), ignore_errors=True)
EOF_PY_STAGE2B

if [ -f "$DB_PATH" ]; then
    sqlite3 "$DB_PATH" "PRAGMA wal_checkpoint(TRUNCATE);" 2>/dev/null || true
    chmod 700 "$(dirname "$DB_PATH")" 2>/dev/null || true
    chmod 600 "$DB_PATH" 2>/dev/null || true
    chmod 600 "${DB_PATH}-wal" 2>/dev/null || true
    chmod 600 "${DB_PATH}-shm" 2>/dev/null || true
fi

mkdir -p /etc/systemd/system/x-ui.service.d/
if [ -f /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf ] && [ ! -f /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.bak ]; then
    cp -a /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.bak 2>/dev/null || true
elif [ ! -f /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf ] && [ ! -f /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.bak ]; then
    : > /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.absent
fi
rm -f /etc/systemd/system/x-ui.service.d/10-memory-limit.conf /etc/systemd/system/x-ui.service.d/10-memory-limit.conf.tmp
_xui_rw_extra="-${XUI_DB_DIR:-/etc/x-ui} -${XUI_BIN_DIR:-/usr/local/x-ui/bin} -${XUI_LOG_DIR:-/var/log/x-ui} -/etc/x-ui -/usr/local/x-ui -/run/x-ui -/var/log/x-ui -/proc/sys/net -/tmp"
cat << EOF > /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.tmp
[Service]
Environment="GOMEMLIMIT=$XUI_GOMEMLIMIT"
Environment="GOGC=$XUI_GOGC"
Environment="GODEBUG=madvdontneed=1"
MemoryHigh=$XUI_MEM_HIGH
MemoryMax=$XUI_MEM_MAX
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=read-only
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RuntimeDirectory=x-ui
RuntimeDirectoryMode=0700
ReadWritePaths=${_xui_rw_extra}
LimitNOFILE=1048576
LimitNPROC=512
EOF
mv -f /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.tmp /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf
chmod 0644 /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf 2>/dev/null || true
systemctl daemon-reload

XUI_RESTART_TS=$(date +%s)
systemctl restart x-ui || true

XUI_PANEL_READY=0
XUI_SUB_READY=0
for _ in {1..15}; do
    if systemctl is-active --quiet x-ui; then
        if ss -tlnp 2>/dev/null | grep -qE "127\.0\.0\.1:${PANEL_PORT}\b"; then
            XUI_PANEL_READY=1
        fi
        if ss -tlnp 2>/dev/null | grep -qE "127\.0\.0\.1:${SUB_PORT}\b"; then
            XUI_SUB_READY=1
        fi
        if [ "$XUI_PANEL_READY" -eq 1 ] && [ "$XUI_SUB_READY" -eq 1 ]; then
            break
        fi
    fi
    sleep 1
done

if [ "$XUI_PANEL_READY" -eq 1 ] && [ "$XUI_SUB_READY" -eq 1 ]; then
    ok "Служба 3X-UI успешно запущена на сокетах 127.0.0.1:${PANEL_PORT} (панель) и 127.0.0.1:${SUB_PORT} (подписки)."
elif [ "$XUI_PANEL_READY" -eq 1 ]; then
    journalctl -u x-ui --no-pager -n 20 >&2 || true
    die "Панель 3X-UI слушает 127.0.0.1:${PANEL_PORT}, но сервер подписок не поднялся на 127.0.0.1:${SUB_PORT}."
else
    journalctl -u x-ui --no-pager -n 20 >&2 || true
    die "Служба 3X-UI не поднялась на 127.0.0.1:${PANEL_PORT}."
fi

if [ "${ENABLE_AWG_V3:-0}" -eq 1 ] && validate_port "${AWG_V3_PORT:-}"; then
    log "Проверка UDP-сокета AmneziaWG v3.2 (:${AWG_V3_PORT}, цикл AmneziaWGJob)..."
    AWG3_SOCK_READY=0
    for _ in {1..20}; do
        if systemctl is-active --quiet x-ui && ss -tulnp 2>/dev/null | awk -v port="${AWG_V3_PORT}" '$1=="udp" && $5 ~ (":" port "$") {found=1} END {exit !found}'; then
            AWG3_SOCK_READY=1
            break
        fi
        sleep 1
    done
    if [ "$AWG3_SOCK_READY" -eq 1 ]; then
        ok "Встроенный стек AmneziaWG v3.2 слушает :${AWG_V3_PORT}/udp."
    else
        warn "Сокет :${AWG_V3_PORT}/udp не поднялся за 20с (проверьте пиров in-awg-v3). Инбаунд отключается в 3X-UI и правило UFW снимается."
        ENABLE_AWG_V3=0
        DB_PATH="$DB_PATH" python3 - << 'EOF_AWG3_RB'
import json, os, sqlite3
db_p = os.environ["DB_PATH"]
if os.path.exists(db_p):
    cn = sqlite3.connect(db_p, timeout=30.0)
    cur = cn.cursor()
    _awg_cols = {r[1] for r in cur.execute("PRAGMA table_info(inbounds)").fetchall()}
    _awg_parts = []
    _awg_params = []
    if "node_id" in _awg_cols:
        _awg_parts.append("(node_id IS NULL OR node_id = 0)")
    if "origin_node_guid" in _awg_cols:
        _pg_a = cur.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
        _pg_av = str(_pg_a[0]).strip() if _pg_a and _pg_a[0] else ""
        if _pg_av:
            _awg_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
            _awg_params.append(_pg_av)
        else:
            _awg_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
    _nc_awg_rb = (" AND " + " AND ".join(_awg_parts)) if _awg_parts else ""
    cur.execute(f"UPDATE inbounds SET enable = 0 WHERE protocol = 'amneziawg'{_nc_awg_rb}", _awg_params)
    row_tp = cur.execute("SELECT value FROM settings WHERE key='trustedProxyCIDRs'").fetchone()
    if row_tp and row_tp[0]:
        vals = [x.strip() for x in str(row_tp[0]).split(",") if x.strip() and x.strip() != "10.8.1.0/24"]
        cur.execute("UPDATE settings SET value = ? WHERE key='trustedProxyCIDRs'", (",".join(vals),))
    row_tpl = cur.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig'").fetchone()
    if row_tpl and row_tpl[0]:
        tpl = json.loads(row_tpl[0])
        rules = tpl.get("routing", {}).get("rules", [])
        new_r = []
        _mkeys = ("domain", "ip", "port", "sourcePort", "network", "source", "sourceIP", "user", "inboundTag", "protocol", "attrs", "vlessRoute", "process")
        for r in rules:
            if isinstance(r, dict):
                for k in ("ip", "source", "sourceIP"):
                    if isinstance(r.get(k), list) and "10.8.1.0/24" in r[k]:
                        kept = [x for x in r[k] if x != "10.8.1.0/24"]
                        if kept:
                            r[k] = kept
                        else:
                            r.pop(k, None)
                if r.get("type", "field") == "field" and not any(bool(r.get(mk)) for mk in _mkeys):
                    continue
            new_r.append(r)
        tpl.setdefault("routing", {})["rules"] = new_r
        cur.execute("UPDATE settings SET value = ? WHERE key='xrayTemplateConfig'", (json.dumps(tpl, ensure_ascii=False),))
    cn.commit()
    cn.close()
EOF_AWG3_RB
        XUI_RESTART_TS=$(date +%s)
        systemctl restart x-ui || true
        for _ in {1..10}; do
            if systemctl is-active --quiet x-ui && ss -tlnp 2>/dev/null | grep -qE "127\.0\.0\.1:${PANEL_PORT}\b" && ss -tlnp 2>/dev/null | grep -qE "127\.0\.0\.1:${SUB_PORT}\b"; then
                break
            fi
            sleep 1
        done
    fi
fi

_p3_bin_dir="${XUI_BIN_DIR:-/usr/local/x-ui/bin}"
_p3_xcfg="${_p3_bin_dir}/config.json"
for _ in {1..10}; do
    if [ -s "$_p3_xcfg" ]; then
        _cfg_mt=$(stat -c %Y "$_p3_xcfg" 2>/dev/null || echo "0")
        [ "$_cfg_mt" -ge "$XUI_RESTART_TS" ] && break
    fi
    sleep 1
done
if [ -f "$_p3_xcfg" ]; then
    if XRAY_LOCATION_ASSET="$_p3_bin_dir" "$XRAY_BIN" -test -config "$_p3_xcfg" >/dev/null 2>&1; then
        ok "Конфигурация ядра Xray (${_p3_xcfg}) прошла xray -test."
    else
        XRAY_LOCATION_ASSET="$_p3_bin_dir" "$XRAY_BIN" -test -config "$_p3_xcfg" >&2 || true
        die "Ошибка валидации сгенерированного Xray-конфига (xray -test); выполняется автоматический откат геобаз/ядра из *.pre_upd.bak."
    fi
fi

if ! pgrep -f "${XUI_BIN_DIR:-/usr/local/x-ui/bin}/xray" >/dev/null 2>&1; then
    warn "Процесс Xray ещё не активен; проверьте логи 3X-UI (journalctl -u x-ui -n 20)."
else
    ok "Процесс Xray-core активен и обслуживает инбаунды."
fi

log "Финальная синхронизация Nginx L4 Stream и Steal-Fallback с актуальной БД 3X-UI..."
sync_nginx_stream_and_steal "post_phase3" "$DB_PATH"
nginx -t || die "Ошибка конфигурации Nginx после пост-синхронизации с 3X-UI."
systemctl reload nginx
ok "Nginx L4 Stream и Steal-Fallback синхронизированы с актуальной БД (ROLLBACK_ACTIVE сохраняется до финала Фазы 6)."

UNIFIED_SUB_ID="SUB_Test"
TEST_EMAIL="Test"
if [ -f "${WORK_RUN_DIR}/vpn_unified_creds.txt" ]; then
    # shellcheck source=/dev/null
    . "${WORK_RUN_DIR}/vpn_unified_creds.txt"
    rm -rf "${WORK_DISK_TMP}/xray_unpack" /usr/local/bin/myprivatecloud_core.py.tmp* "${WORK_RUN_DIR}/vpn_unified_creds.txt" "${WORK_RUN_DIR}/xui_stage2_"*
fi

# =============================================================
#  ФАЗА 4: НА ТЕХНОЛОГИЯХ ЯДРА: NATIVE AMNEZIAWG SERVER (DKMS)
# =============================================================
echo
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  ФАЗА 4: Нативный сервер AmneziaWG (Ядро Linux Bare-Metal awg0)     ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

rollback_native_awg_in_xui_and_agh() {
    if [ "${ENABLE_AGH:-0}" -eq 1 ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
        python3 - << 'EOF_AGH_DROP_NAWG'
import os, re
yp = "/opt/AdGuardHome/AdGuardHome.yaml"
with open(yp, "r", encoding="utf-8") as f:
    lines = f.readlines()

in_dns = False
in_bh = False
bh_ind = 2
out = []
changed = False
for ln in lines:
    st = ln.strip()
    if st and not ln[0].isspace() and not st.startswith("#"):
        in_dns = st.startswith("dns:")
        in_bh = False
        out.append(ln)
        continue
    if in_dns:
        m_bh = re.match(r"^(\s+)bind_hosts:\s*(.*)$", ln)
        if m_bh and len(m_bh.group(1)) == 2:
            bh_ind = len(m_bh.group(1))
            rest = m_bh.group(2).strip()
            if rest.startswith("[") and rest.endswith("]") and "10.9.0.1" in rest:
                items = [x.strip().strip("\"'") for x in rest[1:-1].split(",") if x.strip()]
                kept = [x for x in items if x != "10.9.0.1"] or ["127.0.0.1"]
                out.append("  bind_hosts:\n")
                for k in kept:
                    out.append(f"  - {k}\n")
                changed = True
                in_bh = False
                continue
            in_bh = True
            out.append(ln)
            continue
        if in_bh:
            if not st or st.startswith("#"):
                out.append(ln)
                continue
            ind = len(ln) - len(ln.lstrip(" "))
            if ind < bh_ind or (ind == bh_ind and not (st.startswith("- ") or st == "-")):
                in_bh = False
            else:
                if re.match(r'^\s*-\s+["\']?10\.9\.0\.1["\']?\s*(?:#.*)?$', ln):
                    changed = True
                    continue
    out.append(ln)

if changed:
    with os.fdopen(os.open(yp + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
        f.writelines(out)
    os.replace(yp + ".tmp", yp)
EOF_AGH_DROP_NAWG
        rm -f /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf 2>/dev/null || true
        systemctl daemon-reload 2>/dev/null || true
        systemctl restart AdGuardHome 2>/dev/null || true
    fi
    if [ -f "${DB_PATH:-/etc/x-ui/x-ui.db}" ]; then
        local _drop_nawg_rc=0
        DB_PATH="${DB_PATH:-/etc/x-ui/x-ui.db}" python3 - << 'EOF_XUI_DROP_NAWG' || _drop_nawg_rc=$?
import json, os, sqlite3, sys
db_p = os.environ["DB_PATH"]
if os.path.exists(db_p):
    cn = sqlite3.connect(db_p, timeout=30.0)
    cur = cn.cursor()
    changed = False
    row_tp = cur.execute("SELECT value FROM settings WHERE key='trustedProxyCIDRs'").fetchone()
    if row_tp and row_tp[0] and "10.9.0.0/24" in str(row_tp[0]):
        vals = [x.strip() for x in str(row_tp[0]).split(",") if x.strip() and x.strip() != "10.9.0.0/24"]
        cur.execute("UPDATE settings SET value = ? WHERE key='trustedProxyCIDRs'", (",".join(vals),))
        changed = True
    row_tpl = cur.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig'").fetchone()
    if row_tpl and row_tpl[0]:
        tpl = json.loads(row_tpl[0])
        rules = tpl.get("routing", {}).get("rules", [])
        new_r = []
        _mkeys = ("domain", "ip", "port", "sourcePort", "network", "source", "sourceIP", "user", "inboundTag", "protocol", "attrs", "vlessRoute", "process")
        for r in rules:
            if isinstance(r, dict):
                for k in ("ip", "source", "sourceIP"):
                    if isinstance(r.get(k), list) and any(x in ("10.9.0.0/24", "10.9.0.1") for x in r[k]):
                        kept = [x for x in r[k] if x not in ("10.9.0.0/24", "10.9.0.1")]
                        if kept:
                            r[k] = kept
                        else:
                            r.pop(k, None)
                        changed = True
                if r.get("type", "field") == "field" and not any(bool(r.get(mk)) for mk in _mkeys):
                    changed = True
                    continue
            new_r.append(r)
        tpl.setdefault("routing", {})["rules"] = new_r
        if changed:
            cur.execute("UPDATE settings SET value = ? WHERE key='xrayTemplateConfig'", (json.dumps(tpl, ensure_ascii=False),))
    if changed:
        cn.commit()
    cn.close()
    sys.exit(0 if changed else 2)
EOF_XUI_DROP_NAWG
        if [ "$_drop_nawg_rc" -eq 0 ]; then
            systemctl restart x-ui 2>/dev/null || true
        fi
    fi
    local _awg_f
    for _awg_f in /etc/amnezia/amneziawg/awg0.conf /etc/amnezia/amneziawg/clients.json /root/amneziawg-client.conf; do
        if [ -f "$_awg_f" ]; then
            mv -f "$_awg_f" "${_awg_f}.failed.bak" 2>/dev/null || rm -f "$_awg_f" 2>/dev/null || true
            chmod 0600 "${_awg_f}.failed.bak" 2>/dev/null || true
        fi
    done
    rm -f /etc/modules-load.d/amneziawg.conf 2>/dev/null || true
}

git_clone_with_mirror() {
    local repo_url="$1"
    local dest_dir="$2"
    init_gh_mirrors
    build_github_urls "$repo_url"
    local u
    for u in "${GH_BUILT_URLS[@]}"; do
        rm -rf "$dest_dir"
        if git clone --depth 1 "$u" "$dest_dir" 2>/dev/null; then
            return 0
        fi
    done
    local base_repo="${repo_url%.git}"
    local arc_tar="${WORK_DISK_TMP}/git_fallback.tar.gz"
    local arc_unpack="${WORK_DISK_TMP}/git_fallback_unpack"
    local br cand_d extracted_sub
    for br in master main; do
        rm -f "$arc_tar"
        rm -rf "$arc_unpack"
        build_github_urls "${base_repo}/archive/refs/heads/${br}.tar.gz"
        if download_asset "$arc_tar" "${GH_BUILT_URLS[@]}"; then
            mkdir -p "$arc_unpack"
            if tar -zxf "$arc_tar" -C "$arc_unpack" >/dev/null 2>&1; then
                extracted_sub=""
                for cand_d in "$arc_unpack"/*; do
                    if [ -d "$cand_d" ]; then
                        extracted_sub="$cand_d"
                        break
                    fi
                done
                if [ -n "$extracted_sub" ]; then
                    rm -rf "$dest_dir"
                    mv -f "$extracted_sub" "$dest_dir"
                    rm -rf "$arc_unpack" "$arc_tar"
                    return 0
                fi
            fi
        fi
        rm -rf "$arc_unpack" "$arc_tar"
    done
    return 1
}

if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
    log "Установка DKMS-модуля и инструментов AmneziaWG..."
    if [ "$OS_ID" = "ubuntu" ]; then
        wait_for_apt_lock
        log "Установка заголовков ядра linux-headers..."
        apt-get install -y build-essential dkms "linux-headers-$(uname -r)" -q < /dev/null || true
        log "Импорт официального репозитория AmneziaWG по HTTPS (порт 443)..."
        mkdir -p /etc/apt/keyrings
        chmod 0755 /etc/apt/keyrings
        rm -f /etc/apt/keyrings/amnezia.gpg /etc/apt/keyrings/amnezia.gpg.tmp /etc/apt/sources.list.d/amnezia.list /etc/apt/sources.list.d/amnezia*.list /etc/apt/sources.list.d/amnezia*.sources 2>/dev/null || true
        if curl -fsSL --connect-timeout 8 -m 20 "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x4166F2C257290828" | gpg --batch --yes --dearmor -o /etc/apt/keyrings/amnezia.gpg.tmp 2>/dev/null; then
            if [ -s /etc/apt/keyrings/amnezia.gpg.tmp ] && gpg --no-default-keyring --keyring /etc/apt/keyrings/amnezia.gpg.tmp --list-keys 4166F2C257290828 >/dev/null 2>&1; then
                chmod 0644 /etc/apt/keyrings/amnezia.gpg.tmp
                mv -f /etc/apt/keyrings/amnezia.gpg.tmp /etc/apt/keyrings/amnezia.gpg
                LOCAL_UBUNTU_CODENAME="${OS_CODENAME:-noble}"
                if ! curl -fsSL -I --connect-timeout 6 -m 10 "https://ppa.launchpadcontent.net/amnezia/ppa/ubuntu/dists/${LOCAL_UBUNTU_CODENAME}/Release" >/dev/null 2>&1; then
                    LOCAL_UBUNTU_CODENAME="noble"
                fi
                echo "deb [signed-by=/etc/apt/keyrings/amnezia.gpg] https://ppa.launchpadcontent.net/amnezia/ppa/ubuntu ${LOCAL_UBUNTU_CODENAME} main" > /etc/apt/sources.list.d/amnezia.list
                chmod 0644 /etc/apt/sources.list.d/amnezia.list 2>/dev/null || true
                wait_for_apt_lock
                if apt-get update -q -o Dir::Etc::sourcelist="sources.list.d/amnezia.list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0" >/dev/null 2>&1; then
                    wait_for_apt_lock
                    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y amneziawg-dkms amneziawg-tools -q -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" < /dev/null; then
                        patch_amnezia_dkms_kernel_compat
                        if ! dpkg --configure -a >/dev/null 2>&1; then
                            warn "Сборка amneziawg-dkms из PPA не прошла; очистка сломанного пакета перед сборкой из исходников..."
                            apt-get purge -y -q amneziawg-dkms >/dev/null 2>&1 || dpkg --purge --force-all amneziawg-dkms >/dev/null 2>&1 || true
                            dpkg --configure -a >/dev/null 2>&1 || true
                        fi
                    fi
                else
                    warn "Сбой обновления Amnezia PPA; список удалён, переход на сборку из исходников."
                    rm -f /etc/apt/sources.list.d/amnezia.list /etc/apt/keyrings/amnezia.gpg 2>/dev/null || true
                fi
            else
                rm -f /etc/apt/keyrings/amnezia.gpg.tmp 2>/dev/null || true
            fi
        else
            rm -f /etc/apt/keyrings/amnezia.gpg.tmp 2>/dev/null || true
        fi
    fi

    modprobe amneziawg 2>/dev/null || true
    AWG_DKMS_CUR=$(dkms status -m amneziawg -k "$(uname -r)" 2>/dev/null || true)
    KERNEL_REL=$(uname -r)
    AWG_V3_TOOLS_OK=0
    _cur_awg_bin=$(command -v awg 2>/dev/null || echo "")
    if [ -n "$_cur_awg_bin" ] && python3 -c 'import re,sys; d=open(sys.argv[1],"rb").read(); raise SystemExit(0 if (re.search(rb"\x00I1\x00", d) and re.search(rb"\x00S3\x00", d) and re.search(rb"\x00HeaderProtectionKey\x00", d)) else 1)' "$_cur_awg_bin" 2>/dev/null; then
        AWG_V3_TOOLS_OK=1
    fi
    AWG_MOD_V2_OK=0
    for _awg_src_dir in /usr/src/amneziawg-*; do
        [ -d "$_awg_src_dir" ] || continue
        if grep -rqE 'WGDEVICE_A_I1|amneziawg' "$_awg_src_dir" 2>/dev/null && grep -rq 'WGDEVICE_A_I1' "$_awg_src_dir" 2>/dev/null; then
            AWG_MOD_V2_OK=1
            break
        fi
    done
    AWG_MOD_REBUILT=0
    if [ "$AWG_V3_TOOLS_OK" -eq 0 ] || [ "$AWG_MOD_V2_OK" -eq 0 ] || ! command -v awg >/dev/null 2>&1 || ! command -v awg-quick >/dev/null 2>&1 || ! systemctl cat awg-quick@.service >/dev/null 2>&1 || { [ -x /usr/local/bin/awg-quick ] && [ ! -x /usr/bin/awg-quick ]; } || ! grep -qE '^amneziawg\b' /proc/modules 2>/dev/null || [[ "$AWG_DKMS_CUR" != *"installed"* ]]; then
        log "Синхронизация заголовков активного ядра ${KERNEL_REL} и сборка DKMS AmneziaWG..."
        wait_for_apt_lock
        KERNEL_META_HEADERS="linux-headers-amd64"
        if [ "$OS_ID" = "ubuntu" ]; then
            KERNEL_META_HEADERS="linux-headers-generic"
        elif [[ "$KERNEL_REL" == *"-cloud-amd64" ]]; then
            KERNEL_META_HEADERS="linux-headers-cloud-amd64"
        fi
        if [ "$(uname -m)" = "aarch64" ] || [ "$(uname -m)" = "arm64" ]; then
            if [ "$OS_ID" = "ubuntu" ]; then
                KERNEL_META_HEADERS="linux-headers-generic"
            elif [[ "$KERNEL_REL" == *"-cloud-arm64" ]]; then
                KERNEL_META_HEADERS="linux-headers-cloud-arm64"
            else
                KERNEL_META_HEADERS="linux-headers-arm64"
            fi
        fi
        apt-get install -y build-essential git dkms wireguard-tools libmnl-dev make gcc pkgconf -q >/dev/null 2>&1 || \
            apt-get install -y build-essential git dkms wireguard-tools libmnl-dev make gcc pkg-config -q >/dev/null 2>&1 || true
        apt-get install -y "linux-headers-$(uname -r)" -q >/dev/null 2>&1 || true
        apt-get install -y "$KERNEL_META_HEADERS" -q >/dev/null 2>&1 || true

        patch_amnezia_dkms_kernel_compat
        AWG_REG_VER=$(dkms status 2>/dev/null | awk -F'[/,:]' '/amneziawg/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' || true)
        if [ -n "$AWG_REG_VER" ] && [ "$AWG_MOD_V2_OK" -eq 1 ]; then
            if MAKEFLAGS="${BUILD_MAKEFLAGS:-}" dkms build -m amneziawg -v "$AWG_REG_VER" -k "$(uname -r)" >/dev/null 2>&1 && \
               dkms install -m amneziawg -v "$AWG_REG_VER" -k "$(uname -r)" >/dev/null 2>&1; then
                AWG_MOD_REBUILT=1
            fi
            dpkg --configure -a >/dev/null 2>&1 || true
        fi

        AWG_DKMS_CUR=$(dkms status -m amneziawg -k "$(uname -r)" 2>/dev/null || true)
        if [[ "$AWG_DKMS_CUR" != *"installed"* ]] || [ "$AWG_MOD_V2_OK" -eq 0 ]; then
            AWG_CLONE_DIR="/tmp/awg-kernel-src"
            AWG_BUILD_DIR="/usr/src/amneziawg-1.0.0"
            rm -rf "$AWG_CLONE_DIR"
            if dpkg -s amneziawg-dkms >/dev/null 2>&1; then
                apt-get purge -y -q amneziawg-dkms >/dev/null 2>&1 || dpkg --purge --force-all amneziawg-dkms >/dev/null 2>&1 || true
            fi
            while IFS= read -r _old_awg_v; do
                if [ -n "$_old_awg_v" ]; then
                    dkms remove "amneziawg/${_old_awg_v}" --all 2>/dev/null || true
                fi
            done < <(dkms status 2>/dev/null | awk -F'[/,:]' '/amneziawg/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2}' | sort -u || true)
            rm -rf /usr/src/amneziawg-* 2>/dev/null || true
            git_clone_with_mirror "https://github.com/amnezia-vpn/amneziawg-linux-kernel-module.git" "$AWG_CLONE_DIR" || true
            if [ -d "$AWG_CLONE_DIR/src" ]; then
                mkdir -p "$AWG_BUILD_DIR"
                chmod 0755 "$AWG_BUILD_DIR"
                cp -r "$AWG_CLONE_DIR"/src/* "$AWG_BUILD_DIR"/

                cat << 'EOF_DKMS' > "$AWG_BUILD_DIR/dkms.conf.tmp"
PACKAGE_NAME="amneziawg"
PACKAGE_VERSION="1.0.0"
BUILT_MODULE_NAME[0]="amneziawg"
DEST_MODULE_LOCATION[0]="/kernel/net"
AUTOINSTALL="yes"
MAKE[0]="'make' -C $kernel_source_dir M=$dkms_tree/$PACKAGE_NAME/$PACKAGE_VERSION/build"
EOF_DKMS
                mv -f "$AWG_BUILD_DIR/dkms.conf.tmp" "$AWG_BUILD_DIR/dkms.conf"
                chmod 0644 "$AWG_BUILD_DIR/dkms.conf" 2>/dev/null || true
                patch_amnezia_dkms_kernel_compat
                dkms add -m amneziawg -v 1.0.0 2>/dev/null || true
                if MAKEFLAGS="${BUILD_MAKEFLAGS:-}" dkms build -m amneziawg -v 1.0.0 -k "$(uname -r)" >/dev/null 2>&1; then
                    if dkms install -m amneziawg -v 1.0.0 -k "$(uname -r)" >/dev/null 2>&1; then
                        AWG_MOD_REBUILT=1
                    fi
                fi
                rm -rf "$AWG_CLONE_DIR"
            fi
        fi

        AWG_TOOLS_NEED_INSTALL=0
        if [ "$AWG_V3_TOOLS_OK" -eq 0 ] || ! command -v awg >/dev/null 2>&1 || ! command -v awg-quick >/dev/null 2>&1 || ! systemctl cat awg-quick@.service >/dev/null 2>&1; then
            AWG_TOOLS_NEED_INSTALL=1
        elif [ -x /usr/local/bin/awg-quick ] && [ ! -x /usr/bin/awg-quick ]; then
            AWG_TOOLS_NEED_INSTALL=1
        fi
        if [ "$AWG_TOOLS_NEED_INSTALL" -eq 1 ]; then
            TOOLS_BUILD_DIR="/tmp/awg-tools-build"
            rm -rf "$TOOLS_BUILD_DIR"
            git_clone_with_mirror "https://github.com/amnezia-vpn/amneziawg-tools.git" "$TOOLS_BUILD_DIR" || true
            if [ -d "$TOOLS_BUILD_DIR/src" ]; then
                if MAKEFLAGS="${BUILD_MAKEFLAGS:-}" make -C "$TOOLS_BUILD_DIR/src" RUNSTATEDIR=/run >/tmp/awg_tools_build.log 2>&1 && \
                   make -C "$TOOLS_BUILD_DIR/src" install \
                       PREFIX=/usr \
                       BINDIR=/usr/bin \
                       MANDIR=/usr/share/man \
                       RUNSTATEDIR=/run \
                       SYSTEMDUNITDIR=/usr/lib/systemd/system \
                       WITH_WGQUICK=yes \
                       WITH_SYSTEMDUNITS=yes >>/tmp/awg_tools_build.log 2>&1; then
                    if [ -x /usr/bin/awg ] && [ -x /usr/bin/awg-quick ]; then
                        rm -f /usr/local/bin/awg /usr/local/bin/awg-quick
                        hash -r 2>/dev/null || true
                    fi
                    systemctl daemon-reload 2>/dev/null || true
                    ok "Инструменты amneziawg-tools и systemd-юнит awg-quick@.service установлены."
                else
                    warn "Ошибка сборки/установки amneziawg-tools:"
                    tail -n 20 /tmp/awg_tools_build.log >&2 2>/dev/null || true
                fi
                rm -f /tmp/awg_tools_build.log
                rm -rf "$TOOLS_BUILD_DIR"
            fi
        fi
    fi
    mkdir -p /etc/modules-load.d
    echo "amneziawg" > /etc/modules-load.d/amneziawg.conf
    chmod 0644 /etc/modules-load.d/amneziawg.conf 2>/dev/null || true
    if [ "${AWG_MOD_REBUILT:-0}" -eq 1 ]; then
        awg-quick down awg0 2>/dev/null || true
        systemctl stop awg-quick@awg0 2>/dev/null || true
        modprobe -r amneziawg 2>/dev/null || true
    fi
    modprobe amneziawg 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true

    if ! command -v awg >/dev/null 2>&1 || ! command -v awg-quick >/dev/null 2>&1 || ! systemctl cat awg-quick@.service >/dev/null 2>&1 || ! grep -qE '^amneziawg\b' /proc/modules 2>/dev/null; then
        warn "Модуль ядра amneziawg не загружен в /proc/modules или отсутствуют awg/awg-quick/awg-quick@.service. Нативный AmneziaWG awg0 отключён."
        ENABLE_NATIVE_AWG=0
        rollback_native_awg_in_xui_and_agh
    fi
fi

if [ "$ENABLE_NATIVE_AWG" -eq 1 ]; then
    mkdir -p /etc/amnezia/amneziawg
    chmod 700 /etc/amnezia /etc/amnezia/amneziawg

    if [ "$INSTALL_MODE" = "1" ] && [ -f /etc/amnezia/amneziawg/awg0.conf ]; then
        if prompt_yes_no "Обнаружена прежняя конфигурация awg0. Сбросить и сгенерировать новые ключи/пиров (Clean Install)?" "y"; then
            _awg_bak="/etc/amnezia/amneziawg/awg0.conf.pre_clean.bak"
            cp -a /etc/amnezia/amneziawg/awg0.conf "$_awg_bak" 2>/dev/null || true
            chmod 0600 "$_awg_bak" 2>/dev/null || true
            rm -f /etc/amnezia/amneziawg/awg0.conf /etc/amnezia/amneziawg/clients.json /root/amneziawg-client.conf
        fi
    fi

    if [ -f /etc/amnezia/amneziawg/awg0.conf ]; then
        ok "Обнаружена действующая конфигурация awg0 (/etc/amnezia/amneziawg/awg0.conf). Режим сохранения активен."
        if grep -qE '^[#[:space:]]*ListenPort[[:space:]]*=' /etc/amnezia/amneziawg/awg0.conf; then
            sed -i -E "s/^[#[:space:]]*ListenPort[[:space:]]*=.*/ListenPort = $NATIVE_AWG_PORT/" /etc/amnezia/amneziawg/awg0.conf
        else
            sed -i -E "/^\[Interface\]/a ListenPort = $NATIVE_AWG_PORT" /etc/amnezia/amneziawg/awg0.conf
        fi
        if [ -f /root/amneziawg-client.conf ]; then
            sed -i -E "s|^([#[:space:]]*Endpoint[[:space:]]*=[[:space:]]*).*|\1${NODE_DOMAIN:-$PRIMARY_DOMAIN}:${NATIVE_AWG_PORT}|" /root/amneziawg-client.conf 2>/dev/null || true
            chmod 600 /root/amneziawg-client.conf 2>/dev/null || true
        fi
        ok "Рабочий порт сервера AmneziaWG awg0: :${NATIVE_AWG_PORT}/udp"

        CLIENTS_JSON="/etc/amnezia/amneziawg/clients.json"
        if [ ! -f "$CLIENTS_JSON" ]; then
            log "Синтез clients.json из действующих пиров awg0.conf..."
            python3 - << 'EOF_RECON'
import re, json, os
conf_path = "/etc/amnezia/amneziawg/awg0.conf"
clients_json_path = "/etc/amnezia/amneziawg/clients.json"
clients = {}
def _reconstruct():
    if not os.path.exists(conf_path):
        return
    with open(conf_path, "r", encoding="utf-8", errors="ignore") as f:
        content = f.read()
    pending_name = ""
    in_peer = False
    cur_pub = ""
    cur_ip = ""
    cur_name = ""
    peer_idx = 0

    def _flush_peer():
        nonlocal peer_idx, cur_pub, cur_ip, cur_name
        if cur_pub:
            peer_idx += 1
            clients[cur_pub] = {
                "name": cur_name or f"Client-{peer_idx}",
                "private_key": "",
                "public_key": cur_pub,
                "ip": cur_ip or f"10.9.0.{peer_idx + 1}/32",
            }
        cur_pub = ""
        cur_ip = ""
        cur_name = ""

    for ln in content.splitlines():
        st = ln.strip()
        m_nm = re.search(r"# --- Client:\s*([^\n\r]+?)\s*---", st)
        if m_nm:
            pending_name = m_nm.group(1).strip()
            continue
        if st.startswith("[") and st.endswith("]"):
            if in_peer:
                _flush_peer()
            in_peer = (st == "[Peer]")
            if in_peer:
                cur_name = pending_name
            pending_name = ""
            continue
        if in_peer:
            m_pub = re.match(r"PublicKey\s*=\s*(\S+)", st, re.I)
            if m_pub:
                cur_pub = m_pub.group(1).strip()
            m_ip = re.match(r"AllowedIPs\s*=\s*(.+)$", st, re.I)
            if m_ip:
                raw_ips = [x.strip() for x in m_ip.group(1).split(",") if x.strip()]
                v4_ips = [x for x in raw_ips if "." in x]
                cur_ip = v4_ips[0] if v4_ips else (raw_ips[0] if raw_ips else "")
    if in_peer:
        _flush_peer()
    tmp_p = clients_json_path + ".tmp"
    with open(tmp_p, "w", encoding="utf-8") as f:
        json.dump(clients, f, indent=2)
    os.chmod(tmp_p, 0o600)
    os.replace(tmp_p, clients_json_path)

_reconstruct()
EOF_RECON
        fi
        chmod 600 /etc/amnezia/amneziawg/awg0.conf
    else
        log "Генерация криптографически стойких ключей и параметров awg0..."
        AWG_GEN_OUT=$(python3 - << 'EOF_AWG_KEYGEN'
import base64, os, secrets

P = 2**255 - 19
A24 = 121665

def clamp(k_bytes):
    b = bytearray(k_bytes)
    b[0] &= 248
    b[31] &= 127
    b[31] |= 64
    return int.from_bytes(b, "little")

def x25519(k, u=9):
    x1, x2, z2, x3, z3 = u, 1, 0, u, 1
    for i in range(254, -1, -1):
        bit = (k >> i) & 1
        if bit:
            x2, x3 = x3, x2
            z2, z3 = z3, z2
        A = (x2 + z2) % P
        AA = (A * A) % P
        B = (x2 - z2) % P
        BB = (B * B) % P
        E = (AA - BB) % P
        C = (x3 + z3) % P
        D = (x3 - z3) % P
        DA = (D * A) % P
        CB = (C * B) % P
        x3 = pow(DA + CB, 2, P)
        z3 = (x1 * pow(DA - CB, 2, P)) % P
        x2 = (AA * BB) % P
        z2 = (E * (AA + A24 * E)) % P
        if bit:
            x2, x3 = x3, x2
            z2, z3 = z3, z2
    return (x2 * pow(z2, P - 2, P)) % P

def kp():
    raw_b = bytearray(os.urandom(32))
    raw_b[0] &= 248
    raw_b[31] &= 127
    raw_b[31] |= 64
    pub = x25519(int.from_bytes(raw_b, "little"), 9).to_bytes(32, "little")
    return base64.b64encode(bytes(raw_b)).decode(), base64.b64encode(pub).decode()

s_priv, s_pub = kp()
c_priv, c_pub = kp()
bands = [(100000000, 400000000), (500000000, 800000000), (900000000, 1200000000), (1300000000, 1700000000)]
hs_rng = []
hs_one = []
for blo, bhi in bands:
    lo = blo + secrets.randbelow(100000000)
    hi = min(lo + 50000000 + secrets.randbelow(100000000), bhi)
    hs_rng.append(f"{lo}-{hi}")
    hs_one.append(str(lo))
rng = secrets.SystemRandom()
perm = [0, 1, 2, 3]
rng.shuffle(perm)
hs_r_out = [hs_rng[i] for i in perm]
hs_o_out = [hs_one[i] for i in perm]
print(f"{s_priv}|{s_pub}|{c_priv}|{c_pub}|{hs_r_out[0]}|{hs_r_out[1]}|{hs_r_out[2]}|{hs_r_out[3]}|{hs_o_out[0]}|{hs_o_out[1]}|{hs_o_out[2]}|{hs_o_out[3]}")
EOF_AWG_KEYGEN
        )
        IFS='|' read -r AWG_S_PRIV AWG_S_PUB AWG_C_PRIV AWG_C_PUB AWG_H1_R AWG_H2_R AWG_H3_R AWG_H4_R AWG_H1_O AWG_H2_O AWG_H3_O AWG_H4_O <<< "$AWG_GEN_OUT"
        AWG_BIN_PATH=$(command -v awg 2>/dev/null || echo "")
        AWG_SUP_AWG2=0
        if [ -n "$AWG_BIN_PATH" ] && python3 -c 'import re,sys; d=open(sys.argv[1],"rb").read(); raise SystemExit(0 if (re.search(rb"\x00I1\x00", d, re.I) and re.search(rb"\x00S3\x00", d, re.I)) else 1)' "$AWG_BIN_PATH" 2>/dev/null; then
            AWG_SUP_AWG2=1
        fi
        if [ "$AWG_SUP_AWG2" -eq 1 ]; then
            AWG_H1="$AWG_H1_R"
            AWG_H2="$AWG_H2_R"
            AWG_H3="$AWG_H3_R"
            AWG_H4="$AWG_H4_R"
            AWG_I1_VAL="<b 0xc00000000108><r 8><b 0x08><r 8><b 0x004400><r 1174>"
        else
            AWG_H1="$AWG_H1_O"
            AWG_H2="$AWG_H2_O"
            AWG_H3="$AWG_H3_O"
            AWG_H4="$AWG_H4_O"
            AWG_I1_VAL=""
        fi

        (
            umask 077
            cat << EOF > /etc/amnezia/amneziawg/awg0.conf.tmp
[Interface]
Address = 10.9.0.1/24
ListenPort = $NATIVE_AWG_PORT
PrivateKey = $AWG_S_PRIV
MTU = 1360
Jc = 4
Jmin = 40
Jmax = 70
S1 = 48
S2 = 60
H1 = $AWG_H1
H2 = $AWG_H2
H3 = $AWG_H3
H4 = $AWG_H4
EOF
            if [ "$AWG_SUP_AWG2" -eq 1 ]; then
                printf 'S3 = 32\nS4 = 16\n' >> /etc/amnezia/amneziawg/awg0.conf.tmp
            fi
            if [ -n "$AWG_I1_VAL" ]; then printf 'I1 = %s\n' "$AWG_I1_VAL" >> /etc/amnezia/amneziawg/awg0.conf.tmp; fi
            cat << EOF >> /etc/amnezia/amneziawg/awg0.conf.tmp

# --- Client: Test-Client ---
[Peer]
PublicKey = $AWG_C_PUB
AllowedIPs = 10.9.0.2/32
EOF
        )
        chmod 0600 /etc/amnezia/amneziawg/awg0.conf.tmp
        mv -f /etc/amnezia/amneziawg/awg0.conf.tmp /etc/amnezia/amneziawg/awg0.conf

        AWG_DNS_IP="77.88.8.8"
        if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
            AWG_DNS_IP="10.9.0.1"
        elif [ "$GEO_PROFILE" != "1" ]; then
            AWG_DNS_IP="1.1.1.1"
        fi

        (
            umask 077
            cat << EOF > /root/amneziawg-client.conf.tmp
[Interface]
Address = 10.9.0.2/32
PrivateKey = $AWG_C_PRIV
DNS = $AWG_DNS_IP
MTU = 1360
Jc = 4
Jmin = 40
Jmax = 70
S1 = 48
S2 = 60
H1 = $AWG_H1
H2 = $AWG_H2
H3 = $AWG_H3
H4 = $AWG_H4
EOF
            if [ "$AWG_SUP_AWG2" -eq 1 ]; then
                printf 'S3 = 32\nS4 = 16\n' >> /root/amneziawg-client.conf.tmp
            fi
            if [ -n "$AWG_I1_VAL" ]; then printf 'I1 = %s\n' "$AWG_I1_VAL" >> /root/amneziawg-client.conf.tmp; fi
            cat << EOF >> /root/amneziawg-client.conf.tmp

[Peer]
PublicKey = $AWG_S_PUB
Endpoint = ${NODE_DOMAIN:-$PRIMARY_DOMAIN}:${NATIVE_AWG_PORT}
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF
        )
        chmod 0600 /root/amneziawg-client.conf.tmp
        mv -f /root/amneziawg-client.conf.tmp /root/amneziawg-client.conf

        CLIENTS_JSON="/etc/amnezia/amneziawg/clients.json"
        (
            umask 077
            cat << EOF > "$CLIENTS_JSON.tmp"
{
  "${AWG_C_PUB}": {
    "name": "Test-Client",
    "private_key": "${AWG_C_PRIV}",
    "public_key": "${AWG_C_PUB}",
    "ip": "10.9.0.2/32"
  }
}
EOF
        )
        chmod 0600 "$CLIENTS_JSON.tmp"
        mv -f "$CLIENTS_JSON.tmp" "$CLIENTS_JSON"
    fi

    awg-quick down awg0 2>/dev/null || true
    systemctl stop awg-quick@awg0 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
    systemctl enable awg-quick@awg0 >/dev/null 2>&1 || true
    if systemctl restart awg-quick@awg0 && awg show awg0 >/dev/null 2>&1; then
        if [ "${ENABLE_AGH:-0}" -eq 1 ] && [ -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
            python3 - << 'EOF_AGH_ADD_NAWG'
import os, re
yp = "/opt/AdGuardHome/AdGuardHome.yaml"
with open(yp, "r", encoding="utf-8") as f:
    lines = f.readlines()

dns_start = None
dns_end = len(lines)
for i, ln in enumerate(lines):
    st = ln.strip()
    if st and not ln[0].isspace() and not st.startswith("#"):
        if dns_start is not None:
            dns_end = i
            break
        if st.startswith("dns:"):
            dns_start = i

if dns_start is not None:
    dns_lines = lines[dns_start:dns_end]
    bh_idx = None
    bh_end = len(dns_lines)
    bh_rest = ""
    for j in range(1, len(dns_lines)):
        m_bh = re.match(r"^(\s+)bind_hosts:(?:\s*(.*))?$", dns_lines[j])
        if m_bh and len(m_bh.group(1)) == 2:
            bh_idx = j
            bh_rest = re.sub(r"\s+#.*$", "", (m_bh.group(2) or "").strip())
            k = j + 1
            while k < len(dns_lines):
                ln = dns_lines[k]
                st = ln.strip()
                if not st or st.startswith("#"):
                    k += 1
                    continue
                ind = len(ln) - len(ln.lstrip(" "))
                if ind < 2 or (ind == 2 and not (st.startswith("- ") or st == "-")):
                    break
                k += 1
            while k > j + 1 and not dns_lines[k - 1].strip():
                k -= 1
            bh_end = k
            break

    changed = False
    if bh_idx is None:
        ins_at = len(dns_lines)
        while ins_at > 1 and not dns_lines[ins_at - 1].strip():
            ins_at -= 1
        dns_lines[ins_at:ins_at] = ["  bind_hosts:\n", "  - 127.0.0.1\n", "  - 10.9.0.1\n"]
        changed = True
    elif bh_rest.startswith("[") and bh_rest.endswith("]"):
        items = [x.strip().strip("\"'") for x in bh_rest[1:-1].split(",") if x.strip()]
        if "127.0.0.1" not in items:
            items.insert(0, "127.0.0.1")
        if "10.9.0.1" not in items:
            items.append("10.9.0.1")
        dns_lines[bh_idx:bh_end] = ["  bind_hosts:\n"] + [f"  - {x}\n" for x in items]
        changed = True
    else:
        blk = dns_lines[bh_idx:bh_end]
        existing_ips = []
        item_ind = "  "
        for bln in blk[1:]:
            m_it = re.match(r"^(\s*)-\s+(.+?)\s*$", bln)
            if m_it:
                item_ind = m_it.group(1)
                ip_v = re.sub(r"\s+#.*$", "", m_it.group(2)).strip().strip("\"'")
                if ip_v:
                    existing_ips.append(ip_v)
        if "10.9.0.1" not in existing_ips:
            if not existing_ips:
                blk.append(f"{item_ind}- 127.0.0.1\n")
            blk.append(f"{item_ind}- 10.9.0.1\n")
            dns_lines[bh_idx:bh_end] = blk
            changed = True

    if changed:
        out_lines = lines[:dns_start] + dns_lines + lines[dns_end:]
        with os.fdopen(os.open(yp + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
            f.writelines(out_lines)
        os.replace(yp + ".tmp", yp)
EOF_AGH_ADD_NAWG
            mkdir -p /etc/systemd/system/AdGuardHome.service.d
            cat << 'EOF_AGH_AWG_ORD' > /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf.tmp
[Unit]
Wants=awg-quick@awg0.service
After=awg-quick@awg0.service
EOF_AGH_AWG_ORD
            chmod 0644 /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf.tmp
            mv -f /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf.tmp /etc/systemd/system/AdGuardHome.service.d/20-awg-order.conf
            systemctl daemon-reload 2>/dev/null || true
            systemctl restart AdGuardHome 2>/dev/null || true
            AGH_POST_OK=0
            for _ in {1..15}; do
                agh_chk=$(dig +short +time=2 +tries=1 google.com @127.0.0.1 2>/dev/null || true)
                if systemctl is-active --quiet AdGuardHome && printf '%s\n' "$agh_chk" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
                    AGH_POST_OK=1
                    break
                fi
                sleep 1
            done
            if [ "$AGH_POST_OK" -ne 1 ]; then
                warn "AdGuardHome не ответил на 127.0.0.1:53 после перезапуска с awg0."
            fi
        fi
        ok "Нативный сервер AmneziaWG активен на сокете :${NATIVE_AWG_PORT}/udp (awg0)."
    else
        journalctl -u awg-quick@awg0 --no-pager -n 15 >&2 || true
        warn "Служба awg-quick@awg0 не запустилась. Нативный AmneziaWG awg0 отключён."
        systemctl disable awg-quick@awg0 >/dev/null 2>&1 || true
        ENABLE_NATIVE_AWG=0
        rollback_native_awg_in_xui_and_agh
    fi
else
    if systemctl list-unit-files awg-quick@.service >/dev/null 2>&1 || systemctl is-active --quiet awg-quick@awg0 2>/dev/null || [ -f /etc/amnezia/amneziawg/awg0.conf ]; then
        awg-quick down awg0 2>/dev/null || true
        systemctl stop awg-quick@awg0 2>/dev/null || true
        systemctl disable awg-quick@awg0 2>/dev/null || true
        rm -f /etc/modules-load.d/amneziawg.conf 2>/dev/null || true
        for _awg_dis in /etc/amnezia/amneziawg/awg0.conf /etc/amnezia/amneziawg/clients.json /root/amneziawg-client.conf; do
            if [ -f "$_awg_dis" ]; then
                mv -f "$_awg_dis" "${_awg_dis}.disabled.bak" 2>/dev/null || true
                chmod 0600 "${_awg_dis}.disabled.bak" 2>/dev/null || true
            fi
        done
        rollback_native_awg_in_xui_and_agh
    fi
fi

# =============================================================
#  ФАЗА 5: МНОГОПОТОЧНЫЙ ПИТОН-ДЕМОН MY PRIVATE CLOUD CORE GATEWAY
# =============================================================
log "Развёртывание изолированного окружения PEP 668 и стека FastAPI..."
wait_for_apt_lock
if ! apt-get install -y python3-venv python3-pip -q >/dev/null 2>&1; then
    wait_for_apt_lock
    apt-get update -q || true
    apt-get install -y python3-venv python3-pip -q || die "Не удалось установить python3-venv / python3-pip."
fi
rm -rf /opt/myprivatecloud/venv
python3 -m venv /opt/myprivatecloud/venv || die "Ошибка создания venv в /opt/myprivatecloud/venv."
MPC_PIP_PKGS=("fastapi==0.119.1" "uvicorn==0.34.0" "pydantic==2.12.5" "bcrypt==5.1.0")
if ! /opt/myprivatecloud/venv/bin/pip install --no-cache-dir --prefer-binary "${MPC_PIP_PKGS[@]}" -q; then
    /opt/myprivatecloud/venv/bin/pip install --no-cache-dir --prefer-binary "${MPC_PIP_PKGS[@]}" || die "Ошибка установки зависимостей FastAPI в venv."
fi
if [ ! -x /opt/myprivatecloud/venv/bin/uvicorn ]; then
    die "Исполняемый файл /opt/myprivatecloud/venv/bin/uvicorn не найден."
fi

log "Сборка модулей и асинхронного сервиса My Private Cloud Core (FastAPI/uvicorn)..."
cat << 'EOF_CORE_UTILS' > /usr/local/bin/myprivatecloud_utils.py.tmp
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import os, sys, subprocess, hmac, secrets, re, time, sqlite3, json, fcntl, base64, hashlib, threading
import urllib.request, urllib.parse, http.cookiejar
from contextlib import contextmanager
from typing import Optional, Dict, Any, List, Tuple, Iterator

def _get_xui_db_paths() -> List[str]:
    cands: List[str] = []
    if os.path.isfile("/etc/default/x-ui"):
        try:
            with open("/etc/default/x-ui", "r", encoding="utf-8", errors="ignore") as f:
                for ln in f:
                    m = re.match(r"^\s*XUI_DB_FOLDER\s*=\s*(.+?)\s*$", ln)
                    if m:
                        dbf = m.group(1).strip().strip('"').strip("'")
                        if dbf:
                            cands.append(os.path.join(dbf, "x-ui.db"))
        except Exception:
            pass
    for p in ("/etc/x-ui/x-ui.db", "/usr/local/x-ui/bin/x-ui.db", "/etc/x-ui/db/x-ui.db"):
        if p not in cands:
            cands.append(p)
    return cands

DB_PATHS = _get_xui_db_paths()
CLIENTS_FILE = "/etc/amnezia/amneziawg/clients.json"
CONF_PATH = "/etc/amnezia/amneziawg/awg0.conf"
AWG_LOCK_PATH = "/etc/amnezia/amneziawg/.awg0.lock"
CONFIG_ENV = "/etc/myprivatecloud/config.env"
CONFIG_JSON = "/etc/myprivatecloud/config.json"
SSO_AGH_FILE = "/etc/myprivatecloud/sso_agh.json"
KEY_FILE = "/etc/myprivatecloud/sso.key"
REVOKED_TOKENS_FILE = "/etc/myprivatecloud/revoked_tokens.json"
REVOKED_LOCK_PATH = "/etc/myprivatecloud/.revoked.lock"

ACTIVE_SESSIONS: Dict[str, float] = {}
REVOKED_TOKENS: Dict[str, float] = {}
_REVOKED_THREAD_LOCK = threading.Lock()
_REVOKED_MTIME: float = -1.0
_AGH_TICKETS: Dict[str, Tuple[str, float, str]] = {}
_AGH_TICKET_LOCK = threading.Lock()
_AGH_TICKET_TTL: float = 30.0
_MAX_AGH_TICKETS: int = 128
_AGH_TICKETS_DIR = "/run/myprivatecloud"
_AGH_TICKETS_FILE = "/run/myprivatecloud/agh_tickets.json"
_AGH_TICKETS_LOCK_PATH = "/run/myprivatecloud/.agh_tickets.lock"

@contextmanager
def _agh_ticket_store_lock() -> Iterator[bool]:
    with _AGH_TICKET_LOCK:
        if os.path.isdir(_AGH_TICKETS_DIR) and os.access(_AGH_TICKETS_DIR, os.W_OK | os.X_OK):
            lfd = os.open(_AGH_TICKETS_LOCK_PATH, os.O_CREAT | os.O_RDWR, 0o600)
            try:
                fcntl.flock(lfd, fcntl.LOCK_EX)
                yield True
            finally:
                try:
                    fcntl.flock(lfd, fcntl.LOCK_UN)
                finally:
                    os.close(lfd)
        else:
            yield False

def _load_agh_tickets_locked(use_file: bool, now_m: float) -> Dict[str, Tuple[str, float, str]]:
    store: Dict[str, Tuple[str, float, str]] = {}
    if use_file and os.path.isfile(_AGH_TICKETS_FILE):
        try:
            with open(_AGH_TICKETS_FILE, "r", encoding="utf-8") as f:
                raw = json.load(f)
            if isinstance(raw, dict):
                for k, v in raw.items():
                    if (
                        isinstance(k, str)
                        and isinstance(v, list)
                        and len(v) == 3
                        and isinstance(v[0], str)
                        and isinstance(v[1], (int, float))
                        and isinstance(v[2], str)
                        and float(v[1]) > now_m
                    ):
                        store[k] = (v[0], float(v[1]), v[2])
        except Exception:
            store = {}
    elif not use_file:
        for k, v in _AGH_TICKETS.items():
            if v[1] > now_m:
                store[k] = v
    return store

def _save_agh_tickets_locked(use_file: bool, store: Dict[str, Tuple[str, float, str]]) -> None:
    if use_file:
        tmp_p = f"{_AGH_TICKETS_FILE}.tmp.{os.getpid()}.{threading.get_ident()}"
        serializable = {k: [v[0], v[1], v[2]] for k, v in store.items()}
        with os.fdopen(os.open(tmp_p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as fw:
            json.dump(serializable, fw)
        os.replace(tmp_p, _AGH_TICKETS_FILE)
    else:
        _AGH_TICKETS.clear()
        _AGH_TICKETS.update(store)

P = 2**255 - 19
A24 = 121665

def _read_runtime_env() -> Dict[str, str]:
    env_map: Dict[str, str] = {}
    if os.path.exists(CONFIG_ENV):
        try:
            with open(CONFIG_ENV, "r", encoding="utf-8") as f:
                for ln in f:
                    m = re.match(r'^\s*([A-Z0-9_]+)\s*=\s*"?([^"\n\r]*)"?\s*$', ln)
                    if m:
                        env_map[m.group(1)] = m.group(2).strip()
        except Exception:
            pass
    return env_map

def is_agh_enabled() -> bool:
    if os.path.exists(CONFIG_JSON):
        try:
            with open(CONFIG_JSON, "r", encoding="utf-8") as f:
                val = json.load(f).get("enable_agh")
                if isinstance(val, bool):
                    return val
        except Exception:
            pass
    env_map = _read_runtime_env()
    if "ENABLE_AGH" in env_map:
        return env_map["ENABLE_AGH"] == "1"
    return os.environ.get("ENABLE_AGH", "0") == "1"

def get_geo_profile() -> str:
    return os.environ.get("GEO_PROFILE", "2").strip() or "2"

def get_native_awg_port() -> str:
    if os.path.exists(CONF_PATH):
        try:
            with open(CONF_PATH, "r", encoding="utf-8", errors="ignore") as f:
                m = re.search(r"^\s*ListenPort\s*=\s*(\d+)", f.read(), re.M | re.I)
                if m:
                    return m.group(1).strip()
        except Exception:
            pass
    return os.environ.get("NATIVE_AWG_PORT", "41443").strip() or "41443"

def get_server_key() -> bytes:
    if os.path.exists(KEY_FILE):
        try:
            with open(KEY_FILE, "rb") as f:
                raw_k = f.read()
            if len(raw_k) == 32:
                return raw_k
            stripped_k = raw_k.strip()
            if len(stripped_k) >= 64 and re.fullmatch(rb"[0-9a-fA-F]{64,}", stripped_k):
                return bytes.fromhex(stripped_k[:64].decode("ascii"))
            trimmed_k = raw_k.rstrip(b"\r\n")
            if len(trimmed_k) >= 32:
                return trimmed_k
        except Exception:
            pass
    k_hex = secrets.token_hex(32)
    k = bytes.fromhex(k_hex)
    try:
        os.makedirs(os.path.dirname(KEY_FILE), exist_ok=True)
        tmp_k = KEY_FILE + ".tmp"
        with os.fdopen(os.open(tmp_k, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="ascii") as f:
            f.write(k_hex)
        os.replace(tmp_k, KEY_FILE)
    except Exception:
        pass
    return k

SERVER_KEY = get_server_key()

def sign_session_token(user: str, ttl: int = 43200) -> str:
    exp = int(time.time()) + ttl
    salt = secrets.token_hex(6)
    payload = f"{user}:{exp}:{salt}"
    sig = hmac.new(SERVER_KEY, payload.encode("utf-8"), hashlib.sha256).hexdigest()
    raw = f"{payload}:{sig}".encode("utf-8")
    token = base64.urlsafe_b64encode(raw).decode("utf-8").rstrip("=")
    ACTIVE_SESSIONS[token] = float(exp)
    if len(ACTIVE_SESSIONS) > 256:
        now_t = time.time()
        for k_t in [k for k, v in ACTIVE_SESSIONS.items() if v <= now_t]:
            ACTIVE_SESSIONS.pop(k_t, None)
    return token

def _token_digest(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()

def _sync_revoked_cache_locked(now_t: float) -> None:
    global _REVOKED_MTIME
    if not os.path.exists(REVOKED_TOKENS_FILE):
        return
    try:
        st_m = os.stat(REVOKED_TOKENS_FILE).st_mtime
        if st_m != _REVOKED_MTIME:
            with open(REVOKED_TOKENS_FILE, "r", encoding="utf-8") as f:
                raw = json.load(f)
            if isinstance(raw, dict):
                REVOKED_TOKENS.clear()
                for k, v in raw.items():
                    if isinstance(k, str) and isinstance(v, (int, float)) and float(v) > now_t:
                        REVOKED_TOKENS[k] = float(v)
            _REVOKED_MTIME = st_m
    except Exception:
        pass

def revoke_session_token(token: str) -> None:
    global _REVOKED_MTIME
    if not token:
        return
    now_t = time.time()
    t_hash = _token_digest(token)
    try:
        with _agh_ticket_store_lock() as _use_tf:
            now_m = time.monotonic()
            _store = _load_agh_tickets_locked(_use_tf, now_m)
            _kept = {k: v for k, v in _store.items() if not hmac.compare_digest(v[2], t_hash)}
            if len(_kept) != len(_store) or not _use_tf:
                _save_agh_tickets_locked(_use_tf, _kept)
    except Exception:
        pass
    with _REVOKED_THREAD_LOCK:
        ACTIVE_SESSIONS.pop(token, None)
        try:
            os.makedirs(os.path.dirname(REVOKED_LOCK_PATH), exist_ok=True)
            lfd = os.open(REVOKED_LOCK_PATH, os.O_CREAT | os.O_RDWR, 0o600)
            try:
                fcntl.flock(lfd, fcntl.LOCK_EX)
                _sync_revoked_cache_locked(now_t)
                REVOKED_TOKENS[t_hash] = now_t + 43200.0
                cleaned = {k: v for k, v in REVOKED_TOKENS.items() if v > now_t}
                if len(cleaned) > 1024:
                    sorted_items = sorted(cleaned.items(), key=lambda x: x[1], reverse=True)[:1024]
                    cleaned = dict(sorted_items)
                REVOKED_TOKENS.clear()
                REVOKED_TOKENS.update(cleaned)
                tmp_p = f"{REVOKED_TOKENS_FILE}.tmp.{os.getpid()}"
                with os.fdopen(os.open(tmp_p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as fw:
                    json.dump(REVOKED_TOKENS, fw)
                os.replace(tmp_p, REVOKED_TOKENS_FILE)
                _REVOKED_MTIME = os.stat(REVOKED_TOKENS_FILE).st_mtime
            finally:
                try:
                    fcntl.flock(lfd, fcntl.LOCK_UN)
                finally:
                    os.close(lfd)
        except Exception:
            REVOKED_TOKENS[t_hash] = now_t + 43200.0

def _is_hash_revoked_locked(t_hash: str, now_t: float) -> bool:
    for rt, r_exp in list(REVOKED_TOKENS.items()):
        if r_exp <= now_t:
            REVOKED_TOKENS.pop(rt, None)
        elif hmac.compare_digest(t_hash, rt):
            return True
    return False

def get_session_user(token: str) -> Optional[str]:
    if not token:
        return None
    now_t = time.time()
    t_hash = _token_digest(token)
    with _REVOKED_THREAD_LOCK:
        _sync_revoked_cache_locked(now_t)
        if _is_hash_revoked_locked(t_hash, now_t):
            return None
    try:
        padded = token + "=" * (-len(token) % 4)
        raw = base64.urlsafe_b64decode(padded.encode("utf-8")).decode("utf-8")
        if raw.startswith("agh:"):
            return None
        parts = raw.rsplit(":", 3)
        if len(parts) == 4:
            u, exp_str, salt, sig = parts
            if not u.startswith("agh:") and int(exp_str) > now_t:
                payload = f"{u}:{exp_str}:{salt}"
                calc = hmac.new(SERVER_KEY, payload.encode("utf-8"), hashlib.sha256).hexdigest()
                if hmac.compare_digest(sig, calc):
                    return u
    except Exception:
        pass
    return None

def verify_session_token(token: str) -> bool:
    if not token:
        return False
    if get_session_user(token) is not None:
        return True
    now_t = time.time()
    t_hash = _token_digest(token)
    with _REVOKED_THREAD_LOCK:
        _sync_revoked_cache_locked(now_t)
        if _is_hash_revoked_locked(t_hash, now_t):
            return False
    for t, exp in list(ACTIVE_SESSIONS.items()):
        if exp > now_t and hmac.compare_digest(token, t):
            return True
    return False

def issue_agh_ticket(parent_token: str, ttl: float = _AGH_TICKET_TTL) -> Optional[str]:
    user = get_session_user(parent_token)
    if not user:
        return None
    p_hash = _token_digest(parent_token)
    ticket = secrets.token_urlsafe(32)
    t_hash = _token_digest(ticket)
    with _agh_ticket_store_lock() as _use_tf:
        now_m = time.monotonic()
        exp_m = now_m + float(ttl)
        store = _load_agh_tickets_locked(_use_tf, now_m)
        if len(store) >= _MAX_AGH_TICKETS:
            oldest = sorted(store.items(), key=lambda kv: kv[1][1])[: len(store) - _MAX_AGH_TICKETS + 1]
            for ok_k, _ in oldest:
                store.pop(ok_k, None)
        store[t_hash] = (user, exp_m, p_hash)
        _save_agh_tickets_locked(_use_tf, store)
    return ticket

def consume_agh_ticket(ticket: str) -> Optional[Tuple[str, str]]:
    if not ticket or len(ticket) < 16 or len(ticket) > 128:
        return None
    t_hash = _token_digest(ticket)
    matched_key: Optional[str] = None
    matched_val: Optional[Tuple[str, float, str]] = None
    with _agh_ticket_store_lock() as _use_tf:
        now_m = time.monotonic()
        store = _load_agh_tickets_locked(_use_tf, now_m)
        for k, v in list(store.items()):
            if hmac.compare_digest(t_hash, k):
                matched_key = k
                matched_val = v
        if matched_key is not None:
            store.pop(matched_key, None)
            _save_agh_tickets_locked(_use_tf, store)
        elif not _use_tf:
            _save_agh_tickets_locked(_use_tf, store)
    if matched_val is None:
        return None
    user, _, p_hash = matched_val
    now_t = time.time()
    with _REVOKED_THREAD_LOCK:
        _sync_revoked_cache_locked(now_t)
        if _is_hash_revoked_locked(p_hash, now_t):
            return None
    return user, p_hash

def sign_agh_cookie_token(user: str, parent_hash: str, ttl: int = 43200) -> str:
    exp = int(time.time()) + ttl
    salt = secrets.token_hex(6)
    payload = f"agh:{user}:{exp}:{salt}:{parent_hash}"
    sig = hmac.new(SERVER_KEY, payload.encode("utf-8"), hashlib.sha256).hexdigest()
    raw = f"{payload}:{sig}".encode("utf-8")
    return base64.urlsafe_b64encode(raw).decode("utf-8").rstrip("=")

def verify_agh_cookie_token(token: str) -> bool:
    if not token:
        return False
    now_t = time.time()
    t_hash = _token_digest(token)
    try:
        padded = token + "=" * (-len(token) % 4)
        raw = base64.urlsafe_b64decode(padded.encode("utf-8")).decode("utf-8")
        if not raw.startswith("agh:"):
            return False
        parts = raw.rsplit(":", 4)
        if len(parts) != 5:
            return False
        prefix_user, exp_str, salt, parent_hash, sig = parts
        if not prefix_user.startswith("agh:") or int(exp_str) <= now_t:
            return False
        if not re.fullmatch(r"[0-9a-f]{64}", parent_hash):
            return False
        payload = f"{prefix_user}:{exp_str}:{salt}:{parent_hash}"
        calc = hmac.new(SERVER_KEY, payload.encode("utf-8"), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(sig, calc):
            return False
    except Exception:
        return False
    with _REVOKED_THREAD_LOCK:
        _sync_revoked_cache_locked(now_t)
        if _is_hash_revoked_locked(t_hash, now_t) or _is_hash_revoked_locked(parent_hash, now_t):
            return False
    return True

def clamp(k_bytes: bytes) -> int:
    b = bytearray(k_bytes)
    b[0] &= 248
    b[31] &= 127
    b[31] |= 64
    return int.from_bytes(b, "little")

def x25519(k: int, u: int = 9) -> int:
    x1, x2, z2, x3, z3 = u, 1, 0, u, 1
    for i in range(254, -1, -1):
        bit = (k >> i) & 1
        if bit:
            x2, x3 = x3, x2
            z2, z3 = z3, z2
        A = (x2 + z2) % P
        AA = (A * A) % P
        B = (x2 - z2) % P
        BB = (B * B) % P
        E = (AA - BB) % P
        C = (x3 + z3) % P
        D = (x3 - z3) % P
        DA = (D * A) % P
        CB = (C * B) % P
        x3 = pow(DA + CB, 2, P)
        z3 = (x1 * pow(DA - CB, 2, P)) % P
        x2 = (AA * BB) % P
        z2 = (E * (AA + A24 * E)) % P
        if bit:
            x2, x3 = x3, x2
            z2, z3 = z3, z2
    return (x2 * pow(z2, P - 2, P)) % P

def gen_wireguard_keypair() -> Tuple[str, str]:
    raw_b = bytearray(os.urandom(32))
    raw_b[0] &= 248
    raw_b[31] &= 127
    raw_b[31] |= 64
    k = int.from_bytes(raw_b, "little")
    pub = x25519(k, 9).to_bytes(32, "little")
    return base64.b64encode(bytes(raw_b)).decode(), base64.b64encode(pub).decode()

def safe_cmd_output(args: List[str]) -> str:
    try:
        return subprocess.check_output(args, stderr=subprocess.DEVNULL).decode("utf-8")
    except Exception:
        return ""

@contextmanager
def awg_file_lock() -> Iterator[None]:
    os.makedirs(os.path.dirname(AWG_LOCK_PATH), exist_ok=True)
    fd = os.open(AWG_LOCK_PATH, os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)

def load_clients() -> Dict[str, Any]:
    if not os.path.exists(CONF_PATH):
        return {}
    clients: Dict[str, Any] = {}
    if os.path.exists(CLIENTS_FILE):
        try:
            with open(CLIENTS_FILE, "r", encoding="utf-8") as f:
                fcntl.flock(f.fileno(), fcntl.LOCK_SH)
                clients = json.load(f)
                fcntl.flock(f.fileno(), fcntl.LOCK_UN)
        except Exception:
            pass
    return clients

def save_clients(clients: Dict[str, Any]) -> None:
    os.makedirs(os.path.dirname(CLIENTS_FILE), exist_ok=True)
    tmp_p = CLIENTS_FILE + ".tmp"
    with os.fdopen(os.open(tmp_p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
        json.dump(clients, f, indent=2)
    os.replace(tmp_p, CLIENTS_FILE)

def remove_peer_from_awg_conf(conf_text: str, pub_key: str) -> str:
    lines = conf_text.splitlines(keepends=True)
    sections: List[Tuple[str, List[str]]] = []
    cur_header = ""
    cur_lines: List[str] = []
    pending_comments: List[str] = []

    for ln in lines:
        st = ln.strip()
        if st.startswith("[") and st.endswith("]"):
            if cur_header:
                sections.append((cur_header, cur_lines))
            elif pending_comments:
                sections.append(("__preamble__", pending_comments))
                pending_comments = []
            cur_header = st
            cur_lines = pending_comments + [ln]
            pending_comments = []
        elif st.startswith("# --- Client:"):
            pending_comments.append(ln)
        else:
            if pending_comments:
                cur_lines.extend(pending_comments)
                pending_comments = []
            cur_lines.append(ln)
    if cur_header:
        cur_lines.extend(pending_comments)
        sections.append((cur_header, cur_lines))
    elif cur_lines or pending_comments:
        sections.append(("__preamble__", cur_lines + pending_comments))

    kept: List[str] = []
    for hdr, sec_lines in sections:
        if hdr == "[Peer]":
            sec_txt = "".join(sec_lines)
            m_pub = re.search(r"^\s*PublicKey\s*=\s*(\S+)", sec_txt, re.M)
            if m_pub and m_pub.group(1).strip() == pub_key:
                continue
        kept.extend(sec_lines)
    return "".join(kept).rstrip() + "\n"

def verify_credentials(user: str, pwd: str) -> Tuple[bool, str, bool]:
    for db_path in DB_PATHS:
        if not os.path.exists(db_path):
            continue
        try:
            conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=5.0)
            cur = conn.cursor()
            cur.execute("SELECT username, password FROM users WHERE username = ? LIMIT 1", (user,))
            row = cur.fetchone()
            if not row:
                cur.execute("SELECT username, password FROM users WHERE LOWER(username) = LOWER(?) LIMIT 1", (user,))
                row = cur.fetchone()
            tfa_on = False
            try:
                cur.execute("SELECT value FROM settings WHERE key = 'twoFactorEnable' LIMIT 1")
                tfa_row = cur.fetchone()
                if tfa_row and str(tfa_row[0]).strip().lower() == "true":
                    tfa_on = True
            except Exception:
                pass
            conn.close()

            if row:
                canon_user = str(row[0]).strip()
                db_hash = str(row[1]).strip()
                matched = False
                if db_hash.startswith("$2"):
                    import bcrypt
                    if bcrypt.checkpw(pwd.encode("utf-8")[:72], db_hash.encode("utf-8")):
                        matched = True
                elif len(db_hash) == 64 and all(c in "0123456789abcdefABCDEF" for c in db_hash):
                    pwd_sha256 = hashlib.sha256(pwd.encode("utf-8")).hexdigest()
                    if hmac.compare_digest(pwd_sha256.lower(), db_hash.lower()):
                        matched = True
                elif hmac.compare_digest(pwd, db_hash):
                    matched = True
                if matched:
                    return True, canon_user, tfa_on
        except Exception:
            pass
    try:
        import bcrypt
        bcrypt.checkpw(pwd.encode("utf-8")[:72], b"$2b$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy")
    except Exception:
        pass
    return False, "", False

def get_canonical_domains() -> Tuple[str, str]:
    env_map = _read_runtime_env()
    p_dom = (env_map.get("PRIMARY_DOMAIN") or os.environ.get("PRIMARY_DOMAIN", "")).strip()
    a_dom = (env_map.get("AGH_DOMAIN") or os.environ.get("AGH_DOMAIN", "")).strip()

    if os.path.exists(CONFIG_JSON):
        try:
            with open(CONFIG_JSON, "r", encoding="utf-8") as f:
                d = json.load(f)
                if d.get("primary_domain"):
                    p_dom = str(d["primary_domain"]).strip()
                if d.get("agh_domain"):
                    a_dom = str(d["agh_domain"]).strip()
        except Exception:
            pass

    if os.path.exists(SSO_AGH_FILE):
        try:
            with open(SSO_AGH_FILE, "r", encoding="utf-8") as f:
                d = json.load(f)
                if d.get("domain"):
                    a_dom = str(d["domain"]).strip()
        except Exception:
            pass

    if not p_dom and os.path.exists("/etc/nginx/conf.d/01-main.conf"):
        try:
            with open("/etc/nginx/conf.d/01-main.conf", "r", encoding="utf-8") as f:
                m = re.search(r"server_name\s+([^;\s_]+);", f.read())
                if m:
                    p_dom = m.group(1).strip()
        except Exception:
            pass

    if not a_dom and os.path.exists("/etc/nginx/conf.d/03-adguard.conf"):
        try:
            with open("/etc/nginx/conf.d/03-adguard.conf", "r", encoding="utf-8") as f:
                m = re.search(r"server_name\s+([^;\s_]+);", f.read())
                if m:
                    a_dom = m.group(1).strip()
        except Exception:
            pass

    if not a_dom and p_dom:
        clean_base = re.sub(r"^www\.", "", p_dom, flags=re.I)
        a_dom = f"dns.{clean_base}"

    return p_dom, a_dom

def get_node_domain() -> str:
    env_map = _read_runtime_env()
    n_dom = (env_map.get("NODE_DOMAIN") or os.environ.get("NODE_DOMAIN", "")).strip()
    if not n_dom and os.path.exists(CONFIG_JSON):
        try:
            with open(CONFIG_JSON, "r", encoding="utf-8") as f:
                d = json.load(f)
                if d.get("node_domain"): n_dom = str(d["node_domain"]).strip()
        except Exception: pass
    p_dom, _ = get_canonical_domains()
    return n_dom or p_dom

def get_panel_info() -> Tuple[str, str]:
    env_map = _read_runtime_env()
    port = (env_map.get("PANEL_PORT") or os.environ.get("PANEL_PORT", "10443")).strip()
    path = (env_map.get("PANEL_PATH") or os.environ.get("PANEL_PATH", "/my-3x-panel/")).strip()
    for db_path in DB_PATHS:
        if os.path.exists(db_path):
            try:
                conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=5.0)
                cur = conn.cursor()
                cur.execute("SELECT key, value FROM settings WHERE key IN ('webBasePath', 'webPort')")
                for k, v in cur.fetchall():
                    if k == "webBasePath" and v:
                        clean_p = str(v).strip().strip("/")
                        path = f"/{clean_p}/" if clean_p else "/"
                    elif k == "webPort" and v and str(v).isdigit():
                        port = str(v).strip()
                conn.close()
                break
            except Exception:
                pass
    return port, path

def login_3xui_session(user: str, pwd: str, port: str, base_path: str, client_ua: str = "", client_ip: str = "") -> List[str]:
    clean_bp = "/" + base_path.strip("/") + "/" if base_path.strip("/") else "/"
    base_url = f"http://127.0.0.1:{port}{clean_bp}"
    p_dom_host, _ = get_canonical_domains()
    cj = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
    csrf_token = ""

    for probe_path in (f"{base_url}csrf-token", base_url):
        try:
            req_get = urllib.request.Request(probe_path, method="GET")
            req_get.add_header("Accept", "application/json, text/html;q=0.9")
            if p_dom_host:
                req_get.add_header("Host", p_dom_host)
            if client_ua:
                req_get.add_header("User-Agent", client_ua)
            if client_ip:
                req_get.add_header("X-Real-IP", client_ip)
                req_get.add_header("X-Forwarded-For", client_ip)
            with opener.open(req_get, timeout=3.0) as r_get:
                hdr_csrf = r_get.headers.get("X-CSRF-Token") or r_get.headers.get("x-csrf-token")
                if hdr_csrf:
                    csrf_token = hdr_csrf.strip()
                body_txt = r_get.read(65536).decode("utf-8", errors="ignore")
                if not csrf_token and probe_path.endswith("csrf-token"):
                    try:
                        j = json.loads(body_txt)
                        if isinstance(j, dict) and j.get("obj"):
                            csrf_token = str(j["obj"]).strip()
                    except Exception:
                        pass
                if not csrf_token:
                    m_meta = re.search(r'<meta[^>]+name=["\']csrf-token["\'][^>]+content=["\']([^"\']+)["\']', body_txt, re.I)
                    if m_meta:
                        csrf_token = m_meta.group(1).strip()
                if csrf_token:
                    break
        except Exception:
            pass
    if not csrf_token:
        for ck in cj:
            if "csrf" in ck.name.lower() and ck.value:
                csrf_token = ck.value.strip()
                break

    data = urllib.parse.urlencode({"username": user, "password": pwd}).encode("utf-8")
    req_post = urllib.request.Request(f"{base_url}login", data=data, method="POST")
    req_post.add_header("Content-Type", "application/x-www-form-urlencoded")
    if p_dom_host:
        req_post.add_header("Host", p_dom_host)
    req_post.add_header("X-Requested-With", "XMLHttpRequest")
    if client_ua:
        req_post.add_header("User-Agent", client_ua)
    if client_ip:
        req_post.add_header("X-Real-IP", client_ip)
        req_post.add_header("X-Forwarded-For", client_ip)
    if csrf_token:
        req_post.add_header("X-CSRF-Token", csrf_token)

    out_cookies: List[str] = []
    try:
        with opener.open(req_post, timeout=4.0) as resp:
            resp_body = resp.read(16384).decode("utf-8", errors="ignore")
            try:
                j_res = json.loads(resp_body)
                if isinstance(j_res, dict) and j_res.get("success") is False:
                    return []
            except Exception:
                pass
            cookie_map: Dict[str, str] = {}
            for ck in cj:
                c_path = clean_bp if (not ck.path or ck.path == "/") else ck.path
                cookie_map[ck.name] = f"{ck.name}={ck.value}; Path={c_path}; HttpOnly; SameSite=Lax; Secure"
            raw_post_cks = resp.headers.get_all("Set-Cookie") if hasattr(resp.headers, "get_all") else []
            for raw_sc in (raw_post_cks or []):
                nv = raw_sc.split(";", 1)[0].strip()
                if "=" in nv:
                    cname, cval = nv.split("=", 1)
                    cname = cname.strip()
                    if cname:
                        cookie_map[cname] = f"{cname}={cval.strip()}; Path={clean_bp}; HttpOnly; SameSite=Lax; Secure"
            out_cookies = list(cookie_map.values())
    except Exception:
        return []
    return out_cookies

def _get_agh_credentials() -> Tuple[str, str]:
    u = "admin"
    p = ""
    for cfg_file, u_key, p_key in [
        (SSO_AGH_FILE, "user", "pass"),
        (CONFIG_JSON, "agh_user", "agh_pass")
    ]:
        if os.path.exists(cfg_file):
            try:
                with open(cfg_file, "r", encoding="utf-8") as f:
                    d = json.load(f)
                    if d.get(u_key):
                        u = str(d[u_key])
                    if d.get(p_key):
                        p = str(d[p_key])
                        break
            except Exception:
                pass
    return u, p

def get_agh_basic_auth() -> str:
    u, p = _get_agh_credentials()
    if u and p:
        b64 = base64.b64encode(f"{u}:{p}".encode("utf-8")).decode("utf-8")
        return f"Basic {b64}"
    return ""

def login_agh_session() -> str:
    u, p = _get_agh_credentials()
    if not u or not p:
        return ""
    payload = json.dumps({"name": u, "password": p}).encode("utf-8")
    req = urllib.request.Request("http://127.0.0.1:3000/control/login", data=payload, method="POST")
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=3.0) as resp:
            hdrs = resp.headers
            raw_cookies = hdrs.get_all("Set-Cookie") if hasattr(hdrs, "get_all") else [hdrs.get("Set-Cookie")]
            for c in (raw_cookies or []):
                if c and "agh_session=" in c:
                    m_ck = re.search(r"(agh_session=[^;\s]+)", c)
                    if m_ck:
                        return m_ck.group(1)
    except Exception:
        pass
    return ""

_AGH_SESS_CACHE: Dict[str, float] = {}
_AGH_SESS_LOCK = threading.Lock()

def is_agh_session_valid(agh_session_cookie: str) -> bool:
    if not agh_session_cookie:
        return False
    now_t = time.monotonic()
    with _AGH_SESS_LOCK:
        exp_t = _AGH_SESS_CACHE.get(agh_session_cookie)
        if exp_t is not None and exp_t > now_t:
            return True
    req = urllib.request.Request("http://127.0.0.1:3000/control/status", method="GET")
    req.add_header("Cookie", f"agh_session={agh_session_cookie}")
    try:
        with urllib.request.urlopen(req, timeout=2.0) as resp:
            if resp.status == 200:
                with _AGH_SESS_LOCK:
                    if len(_AGH_SESS_CACHE) > 64:
                        for k in [k for k, v in _AGH_SESS_CACHE.items() if v <= now_t]:
                            _AGH_SESS_CACHE.pop(k, None)
                    _AGH_SESS_CACHE[agh_session_cookie] = now_t + 10.0
                return True
    except Exception:
        pass
    with _AGH_SESS_LOCK:
        _AGH_SESS_CACHE.pop(agh_session_cookie, None)
    return False

def build_client_conf(pub_key: str) -> Optional[str]:
    srv: Dict[str, str] = {}
    if os.path.exists(CONF_PATH):
        with open(CONF_PATH, "r", encoding="utf-8", errors="ignore") as f:
            c_text = f.read()
        for k in ["MTU", "Jc", "Jmin", "Jmax", "S1", "S2", "S3", "S4", "H1", "H2", "H3", "H4", "I1", "I2", "I3", "I4", "I5", "HeaderProtectionKey", "ContentPaddingAddition", "ListenPort", "PrivateKey"]:
            m = re.search(r"^\s*" + k + r"\s*=\s*([^\r\n#]+)", c_text, re.M | re.I)
            if m:
                srv[k.upper()] = m.group(1).strip()

    clients = load_clients()
    c_info = clients.get(pub_key)
    if not c_info:
        return None

    c_priv = str(c_info.get("private_key") or "").strip()
    if not c_priv:
        return ""
    c_ip = c_info.get("ip", "10.9.0.2/32")
    s_priv = srv.get("PRIVATEKEY", "")
    s_pub = ""
    if s_priv:
        try:
            raw_s = base64.b64decode(s_priv)
            s_pub = base64.b64encode(x25519(clamp(raw_s), 9).to_bytes(32, "little")).decode()
        except Exception:
            pass
    if not s_pub:
        s_pub = safe_cmd_output(["awg", "show", "awg0", "public-key"]).strip()

    dns_ip = "77.88.8.8" if get_geo_profile() == "1" else "1.1.1.1"
    if is_agh_enabled():
        dns_ip = "10.9.0.1"

    n_dom = get_node_domain()
    port_val = srv.get("LISTENPORT", get_native_awg_port())

    iface_lines = [
        "[Interface]",
        f"Address = {c_ip}",
        f"PrivateKey = {c_priv}",
        f"DNS = {dns_ip}",
        f"MTU = {srv.get('MTU', '1360')}",
    ]
    for _awg_k in ("Jc", "Jmin", "Jmax", "S1", "S2", "S3", "S4", "H1", "H2", "H3", "H4", "I1", "I2", "I3", "I4", "I5", "HeaderProtectionKey", "ContentPaddingAddition"):
        _awg_v = srv.get(_awg_k.upper())
        if _awg_v is not None and _awg_v != "":
            iface_lines.append(f"{_awg_k} = {_awg_v}")
    iface_lines.extend([
        "",
        "[Peer]",
        f"PublicKey = {s_pub}",
        f"Endpoint = {n_dom}:{port_val}",
        "AllowedIPs = 0.0.0.0/0",
        "PersistentKeepalive = 25",
        "",
    ])
    return "\n".join(iface_lines)
EOF_CORE_UTILS
mv -f /usr/local/bin/myprivatecloud_utils.py.tmp /usr/local/bin/myprivatecloud_utils.py
chmod 0644 /usr/local/bin/myprivatecloud_utils.py

cat << 'EOF_CORE_PY' > /usr/local/bin/myprivatecloud_core.py.tmp.tmp
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import asyncio, os, sys, subprocess, re, threading, time
sys.path.insert(0, "/usr/local/bin")
from typing import Optional, Dict, List
from fastapi import FastAPI, HTTPException, Header, Request, status
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel, Field
import uvicorn

from myprivatecloud_utils import (
    CONF_PATH, is_agh_enabled, get_native_awg_port,
    sign_session_token, verify_session_token, revoke_session_token,
    issue_agh_ticket, consume_agh_ticket, sign_agh_cookie_token, verify_agh_cookie_token,
    gen_wireguard_keypair, safe_cmd_output,
    awg_file_lock, load_clients, save_clients,
    remove_peer_from_awg_conf,
    verify_credentials, get_canonical_domains,
    get_panel_info, login_3xui_session,
    get_agh_basic_auth, login_agh_session, is_agh_session_valid, build_client_conf
)

app = FastAPI(title="MyPrivateCloud Core", docs_url=None, redoc_url=None, openapi_url=None)
_VALID_PUBKEY_RE = re.compile(r"^[A-Za-z0-9+/=]{40,50}$")
AUTH_FAIL_TRACKER: Dict[str, List[float]] = {}
AUTH_FAIL_LOCK = threading.Lock()
_MAX_FAIL_IPS = 2048

class AuthIn(BaseModel):
    principal: str = Field(max_length=128)
    secret: str = Field(max_length=256)

class PeerAddIn(BaseModel):
    name: str = Field(max_length=64)

class PeerRemoveIn(BaseModel):
    public_key: str = Field(max_length=64)

def check_token(authorization: Optional[str]) -> bool:
    if not authorization or not authorization.startswith("Bearer "):
        return False
    return verify_session_token(authorization[7:].strip())

@app.post("/api/v1/myprivatecloud/auth")
async def api_auth(data: AuthIn, request: Request):
    client_ip = (request.headers.get("x-real-ip") or (request.client.host if request.client else "") or "127.0.0.1").strip()
    client_ua = (request.headers.get("user-agent") or "").strip()
    now_t = time.time()
    with AUTH_FAIL_LOCK:
        if len(AUTH_FAIL_TRACKER) > 512:
            for ip_k in list(AUTH_FAIL_TRACKER.keys()):
                fresh = [t for t in AUTH_FAIL_TRACKER[ip_k] if now_t - t < 60.0]
                if fresh:
                    AUTH_FAIL_TRACKER[ip_k] = fresh
                else:
                    AUTH_FAIL_TRACKER.pop(ip_k, None)
            if len(AUTH_FAIL_TRACKER) > _MAX_FAIL_IPS:
                oldest_ips = sorted(AUTH_FAIL_TRACKER.items(), key=lambda kv: kv[1][-1])[: len(AUTH_FAIL_TRACKER) - _MAX_FAIL_IPS]
                for ip_k, _ in oldest_ips:
                    AUTH_FAIL_TRACKER.pop(ip_k, None)
        recent_fails = [t for t in AUTH_FAIL_TRACKER.get(client_ip, []) if now_t - t < 60.0]
        if recent_fails:
            AUTH_FAIL_TRACKER[client_ip] = recent_fails
        else:
            AUTH_FAIL_TRACKER.pop(client_ip, None)
        rate_limited = len(recent_fails) >= 10
    if rate_limited:
        raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail="Слишком много попыток входа. Повторите позже.")

    user = data.principal.strip()
    pwd = data.secret
    ok_auth, canon_user, tfa_enabled = await asyncio.to_thread(verify_credentials, user, pwd)
    if ok_auth:
        if tfa_enabled:
            await asyncio.sleep(0.5)
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="В панели 3X-UI включена 2FA: вход через упрощённый SSO недоступен."
            )
        token = sign_session_token(canon_user, ttl=43200)
        panel_port, panel_url = await asyncio.to_thread(get_panel_info)
        _, agh_target = await asyncio.to_thread(get_canonical_domains)

        resp_data = {
            "status": "ok",
            "token": token,
            "services": {
                "panel_url": panel_url,
                "nodes_enabled": os.path.exists(CONF_PATH),
                "awg_port": get_native_awg_port(),
                "agh_enabled": is_agh_enabled() and os.path.exists("/opt/AdGuardHome/AdGuardHome.yaml") and bool(agh_target),
                "agh_url": f"https://{agh_target}/" if agh_target else ""
            }
        }
        resp = JSONResponse(content=resp_data)

        with AUTH_FAIL_LOCK:
            AUTH_FAIL_TRACKER.pop(client_ip, None)
        # Бесшовный SSO-мост в 3X-UI (CSRF + все cookies)
        cookies_3xui = await asyncio.to_thread(
            login_3xui_session, canon_user, pwd, panel_port, panel_url, client_ua=client_ua, client_ip=client_ip
        )
        for ck in cookies_3xui:
            resp.headers.append("Set-Cookie", ck)
        return resp
    with AUTH_FAIL_LOCK:
        AUTH_FAIL_TRACKER.setdefault(client_ip, []).append(time.time())
    await asyncio.sleep(0.5)
    raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Доступ запрещен.")

@app.post("/api/v1/myprivatecloud/agh-ticket")
async def api_agh_ticket(token: Optional[str] = Header(None, alias="Authorization")):
    if not token or not token.startswith("Bearer "):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized")
    bearer = token[7:].strip()
    if not verify_session_token(bearer):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized")
    _, agh_target = await asyncio.to_thread(get_canonical_domains)
    if not (is_agh_enabled() and os.path.exists("/opt/AdGuardHome/AdGuardHome.yaml") and bool(agh_target)):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="AdGuard Home SSO disabled")
    ticket = issue_agh_ticket(bearer, ttl=30.0)
    if not ticket:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Unauthorized")
    return JSONResponse(
        content={"status": "ok", "url": f"https://{agh_target}/?access_key={ticket}", "expires_in": 30},
        headers={"Cache-Control": "no-store, private"},
    )

@app.post("/api/v1/myprivatecloud/logout")
def api_logout(token: Optional[str] = Header(None, alias="Authorization")):
    if token and token.startswith("Bearer "):
        revoke_session_token(token[7:].strip())
    _, panel_url = get_panel_info()
    clean_bp = "/" + panel_url.strip("/") + "/" if panel_url.strip("/") else "/"
    resp = JSONResponse(content={"status": "ok"})
    for ck_del in ("3x-ui", "session", "x-ui"):
        for p_del in dict.fromkeys([clean_bp, "/"]):
            resp.delete_cookie(ck_del, path=p_del, secure=True, httponly=True, samesite="lax")
    resp.delete_cookie("agh_sso_token", path="/", secure=True, httponly=True, samesite="lax")
    resp.delete_cookie("agh_session", path="/", secure=True, httponly=True, samesite="lax")
    return resp

@app.get("/api/v1/myprivatecloud/verify-token")
def api_verify_token(request: Request):
    from urllib.parse import urlparse, parse_qs

    url_token = (
        request.query_params.get("access_key")
        or request.headers.get("x-access-key")
        or ""
    ).strip()
    if not url_token:
        orig_uri = request.headers.get("x-original-uri", "")
        if orig_uri:
            qs = parse_qs(urlparse(orig_uri).query)
            url_token = str(qs.get("access_key", [""])[0]).strip()

    cookie_token = (request.cookies.get("agh_sso_token") or "").strip()

    if url_token:
        consumed = consume_agh_ticket(url_token)
        if consumed is not None:
            t_user, p_hash = consumed
            active_token = sign_agh_cookie_token(t_user, p_hash, ttl=43200)
            is_valid = True
            issue_cookie = True
        else:
            is_valid = False
            active_token = ""
            issue_cookie = False
    elif cookie_token:
        is_valid = verify_agh_cookie_token(cookie_token)
        active_token = ""
        issue_cookie = False
    else:
        is_valid = False
        active_token = ""
        issue_cookie = False

    if is_valid:
        headers: Dict[str, str] = {"Cache-Control": "no-store, private"}
        cur_agh_ck = (request.cookies.get("agh_session") or "").strip()
        has_agh_cookie = is_agh_session_valid(cur_agh_ck) if cur_agh_ck else False
        if issue_cookie or not has_agh_cookie:
            agh_kv = login_agh_session()
            if agh_kv:
                headers["X-AGH-Session"] = agh_kv
                headers["X-AGH-Cookie"] = f"{agh_kv}; Path=/; HttpOnly; SameSite=Lax; Secure"
            else:
                agh_auth = get_agh_basic_auth()
                if agh_auth:
                    headers["X-AGH-Auth"] = agh_auth
        if issue_cookie and active_token:
            headers["X-SSO-Redir"] = "1"
            resp = Response(status_code=401, headers=headers)
            resp.set_cookie(
                key="agh_sso_token",
                value=active_token,
                max_age=43200,
                secure=True,
                httponly=True,
                samesite="lax",
                path="/"
            )
            return resp
        return Response(status_code=200, headers=headers)
    return Response(status_code=403, headers={"Cache-Control": "no-store, private"})

@app.get("/api/v1/myprivatecloud/status")
def api_status(token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    return {
        "status": "online",
        "cluster": "myprivatecloud-edge-ultra",
        "nodes_active": 148,
        "telemetry_rate": "99.998%",
        "version": "3.18.0"
    }

@app.get("/api/v1/myprivatecloud/storage/nodes")
def api_peers(token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    dump = safe_cmd_output(["awg", "show", "awg0", "dump"]).strip()
    name_map: Dict[str, str] = {}
    if os.path.exists(CONF_PATH):
        with open(CONF_PATH, "r", encoding="utf-8", errors="ignore") as f:
            curr_name = ""
            for line in f:
                mn = re.search(r"# --- Client:\s*([^\n\r]+?)\s*---", line)
                if mn:
                    curr_name = mn.group(1).strip()
                mk = re.search(r"PublicKey\s*=\s*([^\s]+)", line)
                if mk and curr_name:
                    name_map[mk.group(1)] = curr_name
                    curr_name = ""
    peers = []
    now = int(time.time())
    clients = load_clients()
    for line in dump.split("\n")[1:]:
        p = line.split("\t")
        if len(p) >= 6:
            pub, ip = p[0], p[3]
            try:
                last_hs = int(p[4])
            except ValueError:
                last_hs = 0
            try:
                rx = int(p[5])
            except ValueError:
                rx = 0
            try:
                tx = int(p[6]) if len(p) >= 7 else 0
            except ValueError:
                tx = 0
            peers.append({
                "name": clients.get(pub, {}).get("name") or name_map.get(pub, pub[:8]),
                "public_key": pub,
                "ip": ip,
                "rx": f"{rx / (1024*1024):.1f} MB",
                "tx": f"{tx / (1024*1024):.1f} MB",
                "is_online": (now - last_hs < 180) if last_hs > 0 else False
            })
    return {"status": "ok", "peers": peers}

@app.post("/api/v1/myprivatecloud/storage/node/add")
def api_peer_add(data: PeerAddIn, token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    if not os.path.exists(CONF_PATH):
        raise HTTPException(status_code=400, detail="AWG is not enabled")
    name = (re.sub(r"[^a-zA-Z0-9_-]", "", data.name).strip() or "Client")[:32]
    priv, pub = gen_wireguard_keypair()

    with awg_file_lock():
        clients = load_clients()
        if any(str(c.get("name", "")).lower() == name.lower() for c in clients.values() if isinstance(c, dict)):
            raise HTTPException(status_code=400, detail=f"Имя '{name}' уже используется")
        with open(CONF_PATH, "r", encoding="utf-8", errors="ignore") as f:
            lines = f.readlines()
        used_octets = {1}
        for l in lines:
            m = re.search(r"AllowedIPs\s*=\s*10\.9\.0\.(\d+)", l)
            if m:
                used_octets.add(int(m.group(1)))
        next_ip = 2
        while next_ip in used_octets and next_ip <= 254:
            next_ip += 1
        if next_ip > 254:
            raise HTTPException(status_code=400, detail="AWG IP pool exhausted")
        client_ip = f"10.9.0.{next_ip}/32"
        awg_res = subprocess.run(["awg", "set", "awg0", "peer", pub, "allowed-ips", client_ip], capture_output=True, text=True)
        if awg_res.returncode != 0:
            raise HTTPException(status_code=500, detail=f"awg0 interface error: {(awg_res.stderr or '').strip() or 'awg set failed'}")
        new_conf = "".join(lines).rstrip() + f"\n\n# --- Client: {name} ---\n[Peer]\nPublicKey = {pub}\nAllowedIPs = {client_ip}\n"
        tmp_c = CONF_PATH + ".tmp"
        try:
            with os.fdopen(os.open(tmp_c, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
                f.write(new_conf)
            os.replace(tmp_c, CONF_PATH)
        except Exception as exc:
            subprocess.run(["awg", "set", "awg0", "peer", pub, "remove"], capture_output=True)
            raise HTTPException(status_code=500, detail=f"Config write error: {exc}")
        clients[pub] = {"name": name, "private_key": priv, "public_key": pub, "ip": client_ip}
        try:
            save_clients(clients)
        except Exception as exc:
            subprocess.run(["awg", "set", "awg0", "peer", pub, "remove"], capture_output=True)
            try:
                with os.fdopen(os.open(tmp_c, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as fw_rb:
                    fw_rb.write("".join(lines))
                os.replace(tmp_c, CONF_PATH)
            except Exception:
                pass
            raise HTTPException(status_code=500, detail=f"clients.json write error: {exc}")
    return {"status": "ok", "public_key": pub, "ip": client_ip, "name": name}

@app.post("/api/v1/myprivatecloud/storage/node/remove")
def api_peer_remove(data: PeerRemoveIn, token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    pub = data.public_key.strip()
    if pub and _VALID_PUBKEY_RE.match(pub):
        with awg_file_lock():
            subprocess.run(["awg", "set", "awg0", "peer", pub, "remove"], capture_output=True)
            if os.path.exists(CONF_PATH):
                with open(CONF_PATH, "r", encoding="utf-8", errors="ignore") as f:
                    txt = f.read()
                new_txt = remove_peer_from_awg_conf(txt, pub)
                tmp_c = CONF_PATH + ".tmp"
                with os.fdopen(os.open(tmp_c, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
                    f.write(new_txt)
                os.replace(tmp_c, CONF_PATH)
            clients = load_clients()
            if pub in clients:
                del clients[pub]
                save_clients(clients)
    return {"status": "ok"}

@app.get("/api/v1/myprivatecloud/storage/node/token")
def api_peer_qr(key: str, token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    key_clean = key.strip()
    if not _VALID_PUBKEY_RE.match(key_clean):
        raise HTTPException(status_code=400, detail="Invalid Key")
    conf_str = build_client_conf(key_clean)
    if conf_str is None:
        raise HTTPException(status_code=404, detail="Peer Not Found")
    if not conf_str:
        raise HTTPException(status_code=409, detail="Client private key is not stored on server (reconstructed peer)")
    try:
        res_qr = subprocess.run(["qrencode", "-t", "PNG", "-s", "8", "-m", "2", "-o", "-"], input=conf_str.encode("utf-8"), capture_output=True, timeout=5)
    except Exception:
        res_qr = None
    img_out = res_qr.stdout if (res_qr and res_qr.returncode == 0 and res_qr.stdout) else b""
    c_type = "image/png"
    if not img_out:
        try:
            res_svg = subprocess.run(["qrencode", "-t", "SVG", "-m", "2", "-o", "-"], input=conf_str.encode("utf-8"), capture_output=True, timeout=5)
            if res_svg.returncode == 0 and res_svg.stdout:
                img_out = res_svg.stdout
                c_type = "image/svg+xml"
        except Exception:
            pass
    if not img_out:
        raise HTTPException(status_code=500, detail="QR generation failed")
    return Response(content=img_out, media_type=c_type, headers={"Cache-Control": "no-store, private"})

@app.get("/api/v1/myprivatecloud/storage/node/key")
def api_peer_conf(key: str, token: Optional[str] = Header(None, alias="Authorization")):
    if not check_token(token):
        raise HTTPException(status_code=401, detail="Unauthorized")
    key_clean = key.strip()
    if not _VALID_PUBKEY_RE.match(key_clean):
        raise HTTPException(status_code=400, detail="Invalid Key")
    conf_str = build_client_conf(key_clean)
    if conf_str is None:
        raise HTTPException(status_code=404, detail="Peer Not Found")
    if not conf_str:
        raise HTTPException(status_code=409, detail="Client private key is not stored on server (reconstructed peer)")
    safe_fn = re.sub(r"[^A-Za-z0-9_-]", "", key_clean)[:8] or "peer"
    return Response(
        content=conf_str.encode("utf-8"),
        media_type="text/plain; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="awg0-{safe_fn}.conf"',
            "Cache-Control": "no-store, private"
        }
    )

if __name__ == "__main__":
    uvicorn.run("myprivatecloud_core:app", host="127.0.0.1", port=20443, log_level="warning")
EOF_CORE_PY
mv -f /usr/local/bin/myprivatecloud_core.py.tmp.tmp /usr/local/bin/myprivatecloud_core.py.tmp
chmod 0644 /usr/local/bin/myprivatecloud_core.py.tmp 2>/dev/null || true
mv -f /usr/local/bin/myprivatecloud_core.py.tmp /usr/local/bin/myprivatecloud_core.py
chmod 0755 /usr/local/bin/myprivatecloud_core.py

_mpc_ro_paths="-/etc/nginx/conf.d -/opt/AdGuardHome"
if [ "${XUI_DB_DIR:-/etc/x-ui}" != "${XUI_BIN_DIR:-/usr/local/x-ui/bin}" ]; then
    _mpc_ro_paths="-${XUI_BIN_DIR:-/usr/local/x-ui/bin} ${_mpc_ro_paths}"
fi
_mpc_rw_paths="-/etc/amnezia/amneziawg -/etc/myprivatecloud -/etc/x-ui -/run/myprivatecloud"
if [ "${XUI_DB_DIR:-/etc/x-ui}" != "/etc/x-ui" ]; then
    _mpc_rw_paths="${_mpc_rw_paths} -${XUI_DB_DIR}"
fi
cat << EOF > /etc/systemd/system/myprivatecloud-core.service.tmp
[Unit]
Description=My Private Cloud Core Gateway Daemon
After=network.target

[Service]
Type=simple
User=root
MemoryHigh=$FASTAPI_MEM_HIGH
MemoryMax=$FASTAPI_MEM_MAX
Environment="ENABLE_AGH=${ENABLE_AGH:-0}"
Environment="GEO_PROFILE=$GEO_PROFILE"
Environment="PRIMARY_DOMAIN=$PRIMARY_DOMAIN"
Environment="PANEL_PORT=$PANEL_PORT"
Environment="PANEL_PATH=$PANEL_PATH"
Environment="AGH_DOMAIN=${AGH_DOMAIN:-}"
Environment="NATIVE_AWG_PORT=$NATIVE_AWG_PORT"
EnvironmentFile=-/etc/myprivatecloud/config.env
ExecStart=/opt/myprivatecloud/venv/bin/uvicorn myprivatecloud_core:app --app-dir /usr/local/bin --host 127.0.0.1 --port 20443 --workers $FASTAPI_WORKERS --no-access-log --log-level warning
Restart=always
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=true
ProtectKernelModules=true
ProtectKernelTunables=true
ProtectKernelLogs=true
ProtectControlGroups=true
ProtectClock=true
ProtectHostname=true
ProtectProc=invisible
ProcSubset=pid
RestrictNamespaces=true
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@mount @swap @reboot @module @raw-io @obsolete @debug @cpu-emulation
IPAddressDeny=any
IPAddressAllow=localhost
RuntimeDirectory=myprivatecloud
RuntimeDirectoryMode=0700
UMask=0077
ReadOnlyPaths=${_mpc_ro_paths}
ReadWritePaths=${_mpc_rw_paths}
LimitNOFILE=1048576
LimitNPROC=512

[Install]
WantedBy=multi-user.target
EOF
mv -f /etc/systemd/system/myprivatecloud-core.service.tmp /etc/systemd/system/myprivatecloud-core.service
chmod 0644 /etc/systemd/system/myprivatecloud-core.service 2>/dev/null || true

systemctl daemon-reload
systemctl enable myprivatecloud-core >/dev/null 2>&1 || true
systemctl restart myprivatecloud-core || true
MPC_READY=0
for _ in {1..10}; do
    if systemctl is-active --quiet myprivatecloud-core && ss -tlnp 2>/dev/null | grep -q "127.0.0.1:20443"; then
        MPC_READY=1
        break
    fi
    sleep 1
done
if [ "$MPC_READY" -eq 1 ]; then
    ok "Служба My Private Cloud Core SSO Gateway запущена на 127.0.0.1:20443 (Zero-Log + HMAC SSO)."
else
    journalctl -u myprivatecloud-core --no-pager -n 20 >&2 || true
    die "Служба My Private Cloud Core SSO Gateway не запустилась на 127.0.0.1:20443."
fi

# =============================================================
#  ФАЗА 6: СЕТЕВОЙ ШЛЮЗ NAT, TCP MSS CLAMPING И ИЗОЛЯЦИЯ UFW
# =============================================================
echo
echo -e "${CYAN}=====================================================================${NC}"
echo -e "${GREEN}  ФАЗА 6: Сетевой шлюз NAT, TCP MSS Clamping и изоляция UFW          ${NC}"
echo -e "${CYAN}=====================================================================${NC}"

ok "Сетевой интерфейс шлюза (Universal WAN Engine): ${GREEN}${DEFAULT_IF}${NC}"

if [ -f /etc/default/ufw ]; then
    sed -i 's/^DEFAULT_FORWARD_POLICY=.*/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw
    TARGET_UFW_IPV6="no"
    if [ "${DISABLE_IPV6:-0}" -eq 0 ] && [ "${HAS_IPV6_STACK:-0}" -eq 1 ]; then
        TARGET_UFW_IPV6="yes"
    fi
    if grep -q "^IPV6=" /etc/default/ufw; then
        sed -i "s/^IPV6=.*/IPV6=${TARGET_UFW_IPV6}/" /etc/default/ufw
    else
        echo "IPV6=${TARGET_UFW_IPV6}" >> /etc/default/ufw
    fi
fi

ufw logging off >/dev/null 2>&1 || true
ufw default deny incoming >/dev/null 2>&1 || true
ufw default allow outgoing >/dev/null 2>&1 || true

NET_TOPOLOGY="${NET_TOPOLOGY:-single}" ADMIN_LOCAL_IP="${ADMIN_LOCAL_IP:-}" VPN_LOCAL_IP="${VPN_LOCAL_IP:-}" \
DISABLE_IPV6="${DISABLE_IPV6:-0}" HAS_IPV6_STACK="${HAS_IPV6_STACK:-0}" \
TARGET_SSH_PORT="$TARGET_SSH_PORT" ENABLE_HY2="${ENABLE_HY2:-0}" HY2_PORT="${HY2_PORT:-}" \
ENABLE_NATIVE_AWG="${ENABLE_NATIVE_AWG:-0}" NATIVE_AWG_PORT="${NATIVE_AWG_PORT:-}" \
ENABLE_AWG_V3="${ENABLE_AWG_V3:-0}" AWG_V3_PORT="${AWG_V3_PORT:-}" \
ENABLE_AGH="${ENABLE_AGH:-0}" python3 - << 'EOF_UFW_PRUNE'
import os, re, subprocess

res = subprocess.run(["ufw", "status", "numbered"], capture_output=True, text=True)
if res.returncode != 0:
    raise SystemExit(0)

net_topo = os.environ.get("NET_TOPOLOGY", "single").strip()
adm_ip = os.environ.get("ADMIN_LOCAL_IP", "").strip()
vpn_ip = os.environ.get("VPN_LOCAL_IP", "").strip()
dis_v6 = os.environ.get("DISABLE_IPV6", "0") == "1"
has_v6 = os.environ.get("HAS_IPV6_STACK", "0") == "1"
ssh_p = os.environ.get("TARGET_SSH_PORT", "22").strip()
hy2_on = os.environ.get("ENABLE_HY2", "0") == "1"
hy2_p = os.environ.get("HY2_PORT", "").strip()
nawg_on = os.environ.get("ENABLE_NATIVE_AWG", "0") == "1"
nawg_p = os.environ.get("NATIVE_AWG_PORT", "").strip()
awg3_on = os.environ.get("ENABLE_AWG_V3", "0") == "1"
awg3_p = os.environ.get("AWG_V3_PORT", "").strip()
agh_on = os.environ.get("ENABLE_AGH", "0") == "1"

managed_comments = {
    "SSH", "SSH Target Port", "HTTP ACME", "HTTPS L4 Router",
    "Hysteria 2", "AmneziaWG Native awg0 Base", "3X-UI AWG v3.2", "AdGuard DNS awg0 UDP", "AdGuard DNS awg0 TCP", "SSH Active Safeguard",
}

to_delete = []
for ln in res.stdout.splitlines():
    m = re.match(r"^\[\s*(\d+)\]\s+(.+?)(?:\s+#\s*(.+?))?\s*$", ln)
    if not m:
        continue
    num, body, cmt = int(m.group(1)), m.group(2).strip(), (m.group(3) or "").strip()
    is_v6_rule = "(v6)" in body
    known_internal_ports = {3000, 8088, 9443, 10443, 11111, 20443, 40443, 41443, 42443, 45443, 46443, 50443, 55443, 62789}
    if cmt not in managed_comments:
        m_ip_p = re.match(r"^(?:([0-9a-fA-F.:/]+)\s+)?(\d+)/(tcp|udp)(?:\s+\(v6\))?\s+ALLOW\b", body, re.I)
        if m_ip_p:
            dst_bind = (m_ip_p.group(1) or "").strip()
            p_chk, pr_chk = int(m_ip_p.group(2)), m_ip_p.group(3).lower()
            if p_chk in (80, 443) and pr_chk == "tcp":
                if is_v6_rule and (net_topo != "single" or dis_v6 or not has_v6):
                    to_delete.append(num)
                elif not is_v6_rule and net_topo != "single" and dst_bind not in ({adm_ip, vpn_ip} if net_topo == "dual_iso" else {adm_ip}):
                    to_delete.append(num)
            elif p_chk in known_internal_ports:
                is_live_vpn = (
                    (pr_chk == "tcp" and str(p_chk) == ssh_p and (net_topo == "single" or (not is_v6_rule and dst_bind == adm_ip)))
                    or (pr_chk == "udp" and hy2_on and hy2_p == str(p_chk) and not is_v6_rule)
                    or (pr_chk == "udp" and nawg_on and nawg_p == str(p_chk) and not is_v6_rule)
                    or (pr_chk == "udp" and awg3_on and awg3_p == str(p_chk) and not is_v6_rule)
                )
                if not is_live_vpn:
                    to_delete.append(num)
        continue
    keep = False
    _ipt = vpn_ip if (net_topo == "dual_iso" and vpn_ip) else (adm_ip if (net_topo == "dual_split" and adm_ip) else "")
    if cmt in ("SSH", "SSH Target Port"):
        if net_topo != "single" and adm_ip:
            keep = (not is_v6_rule) and bool(re.match(rf"^{re.escape(adm_ip)}\s+{re.escape(ssh_p)}/tcp\s+ALLOW\b", body))
        else:
            keep = bool(re.match(rf"^{re.escape(ssh_p)}/tcp(?:\s+\(v6\))?\s+ALLOW\b", body))
    elif cmt in ("HTTP ACME", "HTTPS L4 Router"):
        if net_topo == "single":
            keep = (not is_v6_rule) or (not dis_v6 and has_v6)
        else:
            keep = False
    elif cmt == "Hysteria 2":
        _hp = f"{re.escape(_ipt)}\\s+" if _ipt else "(?:0\\.0\\.0\\.0/0\\s+)?"
        keep = hy2_on and bool(hy2_p) and (not is_v6_rule) and bool(re.match(rf"^{_hp}{re.escape(hy2_p)}/udp\s+ALLOW\b", body))
    elif cmt == "AmneziaWG Native awg0 Base":
        _np = f"{re.escape(_ipt)}\\s+" if _ipt else "(?:0\\.0\\.0\\.0/0\\s+)?"
        keep = nawg_on and bool(nawg_p) and (not is_v6_rule) and bool(re.match(rf"^{_np}{re.escape(nawg_p)}/udp\s+ALLOW\b", body))
    elif cmt == "3X-UI AWG v3.2":
        _ap = f"{re.escape(_ipt)}\\s+" if _ipt else "(?:0\\.0\\.0\\.0/0\\s+)?"
        keep = awg3_on and bool(awg3_p) and (not is_v6_rule) and bool(re.match(rf"^{_ap}{re.escape(awg3_p)}/udp\s+ALLOW\b", body))
    elif cmt == "AdGuard DNS awg0 UDP":
        keep = agh_on and nawg_on and ("53/udp" in body) and ("awg0" in body)
    elif cmt == "AdGuard DNS awg0 TCP":
        keep = agh_on and nawg_on and ("53/tcp" in body) and ("awg0" in body)
    if not keep:
        to_delete.append(num)

for num in sorted(to_delete, reverse=True):
    subprocess.run(["ufw", "--force", "delete", str(num)], stdin=subprocess.DEVNULL, capture_output=True)
EOF_UFW_PRUNE

if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ -n "${ADMIN_LOCAL_IP:-}" ] && [ -n "${VPN_LOCAL_IP:-}" ]; then
    ufw allow to "${ADMIN_LOCAL_IP}" port "${TARGET_SSH_PORT}" proto tcp comment 'SSH' >/dev/null 2>&1 || true
    if [ -n "${SSH_CONNECTION:-}" ]; then
        _cur_ssh_dst=$(echo "$SSH_CONNECTION" | awk '{print $3}')
        [ "$_cur_ssh_dst" = "$VPN_LOCAL_IP" ] && { ufw allow to "${VPN_LOCAL_IP}" port "${TARGET_SSH_PORT}" proto tcp comment 'SSH Active Safeguard' >/dev/null 2>&1 || true; warn "Добавлено временное правило UFW SSH Active Safeguard на IP2; после переподключения к IP1 перезапустите установку или удалите его вручную."; }
    fi
    ufw allow to "${ADMIN_LOCAL_IP}" port 80 proto tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
    ufw allow to "${ADMIN_LOCAL_IP}" port 443 proto tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
    _v_uip="$ADMIN_LOCAL_IP"
    if [ "$NET_TOPOLOGY" = "dual_iso" ]; then
        _v_uip="$VPN_LOCAL_IP"
        ufw allow to "${VPN_LOCAL_IP}" port 80 proto tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
        ufw allow to "${VPN_LOCAL_IP}" port 443 proto tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
    fi
    [ "${ENABLE_HY2:-0}" -eq 1 ] && ufw allow proto udp to "$_v_uip" port "${HY2_PORT}" comment 'Hysteria 2' >/dev/null 2>&1 || true
    [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ] && ufw allow proto udp to "$_v_uip" port "${NATIVE_AWG_PORT}" comment 'AmneziaWG Native awg0 Base' >/dev/null 2>&1 || true
    if [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then ufw allow proto udp to "$_v_uip" port "${AWG_V3_PORT}" comment '3X-UI AWG v3.2' >/dev/null 2>&1 || true
    elif validate_port "${AWG_V3_PORT:-}"; then ufw delete allow proto udp to "$_v_uip" port "${AWG_V3_PORT}" </dev/null >/dev/null 2>&1 || true; fi
else
    ufw allow "${TARGET_SSH_PORT}/tcp" comment 'SSH' >/dev/null 2>&1 || true
    ufw allow 80/tcp comment 'HTTP ACME' >/dev/null 2>&1 || true
    ufw allow 443/tcp comment 'HTTPS L4 Router' >/dev/null 2>&1 || true
    [ "${ENABLE_HY2:-0}" -eq 1 ] && ufw allow proto udp to 0.0.0.0/0 port "${HY2_PORT}" comment 'Hysteria 2' >/dev/null 2>&1 || true
    [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ] && ufw allow proto udp to 0.0.0.0/0 port "${NATIVE_AWG_PORT}" comment 'AmneziaWG Native awg0 Base' >/dev/null 2>&1 || true
    if [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then ufw allow proto udp to 0.0.0.0/0 port "${AWG_V3_PORT}" comment '3X-UI AWG v3.2' >/dev/null 2>&1 || true
    elif validate_port "${AWG_V3_PORT:-}"; then ufw delete allow "${AWG_V3_PORT}/udp" </dev/null >/dev/null 2>&1 || true; ufw delete allow proto udp to 0.0.0.0/0 port "${AWG_V3_PORT}" </dev/null >/dev/null 2>&1 || true; fi
fi
if [ "${ENABLE_AGH:-0}" -eq 1 ] && [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
    ufw allow in on awg0 to 10.9.0.1 port 53 proto udp comment 'AdGuard DNS awg0 UDP' >/dev/null 2>&1 || true
    ufw allow in on awg0 to 10.9.0.1 port 53 proto tcp comment 'AdGuard DNS awg0 TCP' >/dev/null 2>&1 || true
fi

if [ -f /etc/ufw/before.rules ]; then cp -a /etc/ufw/before.rules /tmp/ufw_before_pre_b10.bak 2>/dev/null || true; fi
if [ -f /etc/ufw/before6.rules ]; then cp -a /etc/ufw/before6.rules /tmp/ufw_before6_pre_b10.bak 2>/dev/null || true; fi

NAT_OUT_IF="${DEFAULT_IF}"
if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ -n "${VPN_LOCAL_IP:-}" ]; then
    NAT_OUT_IF="${VPN_IF:-$DEFAULT_IF}"
fi
export HY2_PORT ENABLE_NATIVE_AWG NATIVE_AWG_PORT ENABLE_AWG_V3 ENABLE_AGH DEFAULT_IF NAT_OUT_IF BLOCK_PING DISABLE_IPV6
python3 - << 'EOF_UFW_PYTHON'
# -*- coding: utf-8 -*-
import os, sys, re, subprocess

rules_file = "/etc/ufw/before.rules"
if not os.path.exists(rules_file):
    sys.exit(0)

with open(rules_file, "r", encoding="utf-8") as f:
    content = f.read()

content = re.sub(r'# START HARDENED NAT[\s\S]*?# END HARDENED NAT\n*', '', content)
content = re.sub(r'# START HARDENED MANGLE[\s\S]*?# END HARDENED MANGLE\n*', '', content)
content = re.sub(r'# START HARDENED FORWARD[\s\S]*?# END HARDENED FORWARD\n*', '', content)
content = re.sub(r'# START HARDENED DNS-INPUT[\s\S]*?# END HARDENED DNS-INPUT\n*', '', content)
content = re.sub(r'# START HARDENED SECURITY[\s\S]*?# END HARDENED SECURITY\n*', '', content)
content = content.strip() + "\n"

default_if = os.environ.get("NAT_OUT_IF") or os.environ.get("DEFAULT_IF", "eth0")
awg_native = os.environ.get("ENABLE_NATIVE_AWG") == "1"
awg3 = os.environ.get("ENABLE_AWG_V3") == "1"
enable_agh = os.environ.get("ENABLE_AGH") == "1"
block_ping = os.environ.get("BLOCK_PING") == "1"

# NAT управляется идемпотентной цепочкой HARDENED_NAT в apply-mss-clamp.sh во избежание дублей UFW reload
nat_part = ""

sec_lines = [
    "# START HARDENED SECURITY",
    "-A ufw-before-input -m conntrack --ctstate INVALID -j DROP",
    "-A ufw-before-input -p tcp --tcp-flags ALL NONE -j DROP",
    "-A ufw-before-input -p tcp --tcp-flags ALL ALL -j DROP",
    "-A ufw-before-input -p tcp --tcp-flags SYN,FIN SYN,FIN -j DROP",
    "# END HARDENED SECURITY"
]
if awg_native and enable_agh:
    sec_lines.extend([
        "# START HARDENED DNS-INPUT",
        "-A ufw-before-input -i awg0 -d 10.9.0.1 -p udp --dport 53 -j ACCEPT",
        "-A ufw-before-input -i awg0 -d 10.9.0.1 -p tcp --dport 53 -j ACCEPT",
        "# END HARDENED DNS-INPUT"
    ])

fwd_lines = ["# START HARDENED FORWARD"]
if awg_native:
    fwd_lines.append(f"-A ufw-before-forward -s 10.9.0.0/24 -o {default_if} -j ACCEPT")
    fwd_lines.append(f"-A ufw-before-forward -i {default_if} -d 10.9.0.0/24 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT")
if awg3:
    fwd_lines.append(f"-A ufw-before-forward -s 10.8.1.0/24 -o {default_if} -j ACCEPT")
    fwd_lines.append(f"-A ufw-before-forward -i {default_if} -d 10.8.1.0/24 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT")
fwd_lines.append("# END HARDENED FORWARD")

lines = content.splitlines()
out_lines = []
in_filter = False
sec_inserted = False
fwd_inserted = False
last_chain_idx = -1

for ln in lines:
    st = ln.strip()
    if st == "*filter":
        in_filter = True
        out_lines.append(ln)
        continue
    if in_filter and st == "COMMIT":
        if not sec_inserted:
            insert_at = max(last_chain_idx + 1, 0)
            for offset, s_ln in enumerate(sec_lines):
                out_lines.insert(insert_at + offset, s_ln)
            sec_inserted = True
        if not fwd_inserted and len(fwd_lines) > 2:
            insert_at = len(out_lines)
            if last_chain_idx >= 0:
                for idx_c in range(len(out_lines) - 1, -1, -1):
                    if out_lines[idx_c].strip().startswith(":"):
                        insert_at = idx_c + 1
                        break
            for offset, f_ln in enumerate(fwd_lines):
                out_lines.insert(insert_at + offset, f_ln)
            fwd_inserted = True
        in_filter = False
        out_lines.append(ln)
        continue

    if in_filter and st.startswith(":"):
        out_lines.append(ln)
        last_chain_idx = len(out_lines) - 1
        continue

    if in_filter and block_ping and re.match(r"^-A\s+ufw-before-input\s+-p\s+icmp\s+--icmp-type\s+echo-request\s+-j\s+ACCEPT\b", st):
        ln = re.sub(r"-j\s+ACCEPT\b", "-j DROP", ln)
    elif in_filter and (not block_ping) and re.match(r"^-A\s+ufw-before-input\s+-p\s+icmp\s+--icmp-type\s+echo-request\s+-j\s+DROP\b", st):
        ln = re.sub(r"-j\s+DROP\b", "-j ACCEPT", ln)

    out_lines.append(ln)

    if in_filter and not sec_inserted and re.match(r"^-A\s+ufw-before-input\b.*--(ct)?state\s+(RELATED,ESTABLISHED|ESTABLISHED,RELATED)\b.*-j\s+ACCEPT\b", st):
        out_lines.extend(sec_lines)
        sec_inserted = True
    elif in_filter and not fwd_inserted and len(fwd_lines) > 2 and re.match(r"^-A\s+ufw-before-forward\b.*--(ct)?state\s+(RELATED,ESTABLISHED|ESTABLISHED,RELATED)\b.*-j\s+ACCEPT\b", st):
        out_lines.extend(fwd_lines)
        fwd_inserted = True

final_body = nat_part + "\n".join(out_lines).strip() + "\n"

# Валидация через iptables-restore --test (если доступен)
try:
    res = subprocess.run(["iptables-restore", "--test"], input=final_body, text=True, capture_output=True)
    if res.returncode != 0:
        sys.exit(f"[X] Ошибка синтаксиса собранного /etc/ufw/before.rules: {res.stderr.strip()}")
except FileNotFoundError:
    pass

tmp_r = rules_file + ".tmp"
with os.fdopen(os.open(tmp_r, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    f.write(final_body)
os.replace(tmp_r, rules_file)

rules6_file = "/etc/ufw/before6.rules"
if os.environ.get("DISABLE_IPV6", "0") != "1" and os.path.exists(rules6_file):
    with open(rules6_file, "r", encoding="utf-8") as f6:
        c6 = f6.read()
    c6 = re.sub(r"# START HARDENED SECURITY[\s\S]*?# END HARDENED SECURITY\n*", "", c6)
    sec6_lines = [
        "# START HARDENED SECURITY",
        "-A ufw6-before-input -m conntrack --ctstate INVALID -j DROP",
        "-A ufw6-before-input -p tcp --tcp-flags ALL NONE -j DROP",
        "-A ufw6-before-input -p tcp --tcp-flags ALL ALL -j DROP",
        "-A ufw6-before-input -p tcp --tcp-flags SYN,FIN SYN,FIN -j DROP",
        "# END HARDENED SECURITY",
    ]
    out6 = []
    in_f6 = False
    sec6_ins = False
    last_ch6 = -1
    for ln6 in c6.splitlines():
        st6 = ln6.strip()
        if st6 == "*filter":
            in_f6 = True
            out6.append(ln6)
            continue
        if in_f6 and st6 == "COMMIT":
            if not sec6_ins:
                ins6_at = max(last_ch6 + 1, 0)
                for off6, sl6 in enumerate(sec6_lines):
                    out6.insert(ins6_at + off6, sl6)
                sec6_ins = True
            in_f6 = False
            out6.append(ln6)
            continue
        if in_f6 and st6.startswith(":"):
            out6.append(ln6)
            last_ch6 = len(out6) - 1
            continue
        if in_f6 and block_ping and re.match(r"^-A\s+ufw6-before-input\s+-p\s+ipv6-icmp\s+--icmpv6-type\s+echo-request\s+-j\s+ACCEPT\b", st6):
            ln6 = re.sub(r"-j\s+ACCEPT\b", "-j DROP", ln6)
        elif in_f6 and (not block_ping) and re.match(r"^-A\s+ufw6-before-input\s+-p\s+ipv6-icmp\s+--icmpv6-type\s+echo-request\s+-j\s+DROP\b", st6):
            ln6 = re.sub(r"-j\s+DROP\b", "-j ACCEPT", ln6)
        out6.append(ln6)
        if in_f6 and not sec6_ins and re.match(r"^-A\s+ufw6-before-input\b.*--(ct)?state\s+(RELATED,ESTABLISHED|ESTABLISHED,RELATED)\b.*-j\s+ACCEPT\b", st6):
            out6.extend(sec6_lines)
            sec6_ins = True
    final_b6 = "\n".join(out6).strip() + "\n"
    try:
        r6 = subprocess.run(["ip6tables-restore", "--test"], input=final_b6, text=True, capture_output=True)
        if r6.returncode != 0:
            sys.exit(f"[X] Ошибка синтаксиса собранного /etc/ufw/before6.rules: {r6.stderr.strip()}")
    except FileNotFoundError:
        pass
    tmp_r6 = rules6_file + ".tmp"
    with os.fdopen(os.open(tmp_r6, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f6:
        f6.write(final_b6)
    os.replace(tmp_r6, rules6_file)
EOF_UFW_PYTHON

DENIED_PORTS=("$PANEL_PORT" "$SUB_PORT" 8088 9443 3000 20443)
if [ "${ENABLE_XHTTP:-0}" -eq 1 ] && [ -n "${XHTTP_STREAM_PORT:-}" ]; then
    DENIED_PORTS+=("$XHTTP_STREAM_PORT")
fi
for p in "${ALL_REALITY_PORTS[@]:-}"; do
    if [ -n "$p" ]; then
        DENIED_PORTS+=("$p")
    fi
done

for dp in "${DENIED_PORTS[@]}"; do
    if [ -n "$dp" ]; then
        ufw delete deny "${dp}/tcp" </dev/null >/dev/null 2>&1 || true
    fi
done

if ! ufw --force enable >/dev/null 2>&1 || ! ufw reload >/dev/null 2>&1; then
    warn "Ошибка активации UFW; откат /etc/ufw/before*.rules из временных снимков."
    if [ -f /tmp/ufw_before_pre_b10.bak ]; then
        cp -a /tmp/ufw_before_pre_b10.bak /etc/ufw/before.rules
    fi
    if [ -f /tmp/ufw_before6_pre_b10.bak ]; then
        cp -a /tmp/ufw_before6_pre_b10.bak /etc/ufw/before6.rules
    fi
    ufw --force enable >/dev/null 2>&1 || true
    die "Не удалось активировать фаервол UFW с правилами /etc/ufw/before*.rules."
fi
if ! ufw status 2>/dev/null | grep -qiE '^Status:\s*active'; then
    die "Фаервол UFW не перешёл в активное состояние."
fi
if command -v fail2ban-client >/dev/null 2>&1 && [ -f /etc/fail2ban/jail.local ]; then
    if ! grep -qE '^\s*banaction\s*=' /etc/fail2ban/jail.local; then
        printf 'banaction = ufw\n' >> /etc/fail2ban/jail.local
        systemctl restart fail2ban >/dev/null 2>&1 || true
    fi
fi
rm -f /tmp/ufw_before_pre_b10.bak /tmp/ufw_before6_pre_b10.bak 2>/dev/null || true

MSS_SCRIPT="/usr/local/bin/apply-mss-clamp.sh"
cat << EOF_MSS_SCRIPT > "${MSS_SCRIPT}.tmp"
#!/usr/bin/env bash
set -Eeuo pipefail
while iptables -w 5 -t nat -D POSTROUTING -s 10.9.0.0/24 -o ${DEFAULT_IF} -j MASQUERADE 2>/dev/null; do :; done
while iptables -w 5 -t nat -D POSTROUTING -s 10.8.1.0/24 -o ${DEFAULT_IF} -j MASQUERADE 2>/dev/null; do :; done
while iptables -w 5 -t nat -D POSTROUTING -s 10.9.0.0/24 -o ${VPN_IF:-$DEFAULT_IF} -j MASQUERADE 2>/dev/null; do :; done
while iptables -w 5 -t nat -D POSTROUTING -s 10.8.1.0/24 -o ${VPN_IF:-$DEFAULT_IF} -j MASQUERADE 2>/dev/null; do :; done
while iptables -w 5 -t nat -D POSTROUTING -j HARDENED_NAT 2>/dev/null; do :; done
iptables -w 5 -t nat -F HARDENED_NAT 2>/dev/null || true
iptables -w 5 -t nat -X HARDENED_NAT 2>/dev/null || true
iptables -w 5 -t nat -N HARDENED_NAT

while iptables -w 5 -t mangle -D FORWARD -j HARDENED_MSS 2>/dev/null; do :; done
iptables -w 5 -t mangle -F HARDENED_MSS 2>/dev/null || true
iptables -w 5 -t mangle -X HARDENED_MSS 2>/dev/null || true
iptables -w 5 -t mangle -N HARDENED_MSS
EOF_MSS_SCRIPT

NAT_OUT_IF="${DEFAULT_IF}"
NAT_JUMP="-j MASQUERADE"
if [ "${NET_TOPOLOGY:-single}" != "single" ] && [ -n "${VPN_LOCAL_IP:-}" ]; then
    NAT_OUT_IF="${VPN_IF:-$DEFAULT_IF}"
    NAT_JUMP="-j SNAT --to-source ${VPN_LOCAL_IP}"
fi
if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
    cat << EOF_MSS_NAWG >> "${MSS_SCRIPT}.tmp"
iptables -w 5 -t nat -A HARDENED_NAT -s 10.9.0.0/24 -o ${NAT_OUT_IF} ${NAT_JUMP}
iptables -w 5 -t mangle -A HARDENED_MSS -s 10.9.0.0/24 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1320
iptables -w 5 -t mangle -A HARDENED_MSS -s 10.9.0.0/24 -j RETURN
iptables -w 5 -t mangle -A HARDENED_MSS -d 10.9.0.0/24 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1320
iptables -w 5 -t mangle -A HARDENED_MSS -d 10.9.0.0/24 -j RETURN
EOF_MSS_NAWG
fi
if [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then
    cat << EOF_MSS_AWG3 >> "${MSS_SCRIPT}.tmp"
iptables -w 5 -t nat -A HARDENED_NAT -s 10.8.1.0/24 -o ${NAT_OUT_IF} ${NAT_JUMP}
iptables -w 5 -t mangle -A HARDENED_MSS -s 10.8.1.0/24 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1320
iptables -w 5 -t mangle -A HARDENED_MSS -s 10.8.1.0/24 -j RETURN
iptables -w 5 -t mangle -A HARDENED_MSS -d 10.8.1.0/24 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1320
iptables -w 5 -t mangle -A HARDENED_MSS -d 10.8.1.0/24 -j RETURN
EOF_MSS_AWG3
fi
cat << 'EOF_MSS_TAIL' >> "${MSS_SCRIPT}.tmp"
iptables -w 5 -t nat -A POSTROUTING -j HARDENED_NAT
iptables -w 5 -t mangle -A HARDENED_MSS -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
iptables -w 5 -t mangle -I FORWARD 1 -j HARDENED_MSS
EOF_MSS_TAIL
if [ "${DISABLE_IPV6:-0}" -eq 0 ] && command -v ip6tables >/dev/null 2>&1; then
    cat << 'EOF_MSS6_TAIL' >> "${MSS_SCRIPT}.tmp"
while ip6tables -w 5 -t mangle -D FORWARD -j HARDENED_MSS6 2>/dev/null; do :; done
ip6tables -w 5 -t mangle -F HARDENED_MSS6 2>/dev/null || true
ip6tables -w 5 -t mangle -X HARDENED_MSS6 2>/dev/null || true
if ip6tables -w 5 -t mangle -N HARDENED_MSS6 2>/dev/null; then
    ip6tables -w 5 -t mangle -A HARDENED_MSS6 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || true
    ip6tables -w 5 -t mangle -I FORWARD 1 -j HARDENED_MSS6 2>/dev/null || true
fi
EOF_MSS6_TAIL
fi
mv -f "${MSS_SCRIPT}.tmp" "$MSS_SCRIPT"
chmod 0700 "$MSS_SCRIPT"

cat << EOF_MSS_SVC > /etc/systemd/system/network-mss-clamp.service.tmp
[Unit]
Description=Idempotent NAT and TCP MSS Clamping (HARDENED_NAT / HARDENED_MSS)
After=ufw.service network-online.target
Wants=network-online.target
PartOf=ufw.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${MSS_SCRIPT}

[Install]
WantedBy=multi-user.target
EOF_MSS_SVC
mv -f /etc/systemd/system/network-mss-clamp.service.tmp /etc/systemd/system/network-mss-clamp.service
chmod 0644 /etc/systemd/system/network-mss-clamp.service
mkdir -p /etc/systemd/system/ufw.service.d
cat << EOF_UFW_DROPIN > /etc/systemd/system/ufw.service.d/99-mss-clamp.conf.tmp
[Unit]
Wants=network-mss-clamp.service

[Service]
ExecStartPost=-${MSS_SCRIPT}
EOF_UFW_DROPIN
mv -f /etc/systemd/system/ufw.service.d/99-mss-clamp.conf.tmp /etc/systemd/system/ufw.service.d/99-mss-clamp.conf
chmod 0644 /etc/systemd/system/ufw.service.d/99-mss-clamp.conf
MSS_SCRIPT="$MSS_SCRIPT" python3 - << 'EOF_UFW_AFTER_INIT'
import os, re

after_p = "/etc/ufw/after.init"
mss_p = os.environ["MSS_SCRIPT"]
nl = "\n"
hook_lines = [
    "# START HARDENED UFW AFTER INIT",
    f'if [ -x "{mss_p}" ]; then "{mss_p}" || true; fi',
    "# END HARDENED UFW AFTER INIT",
]
hook_indented = nl.join("    " + ln for ln in hook_lines)

if not os.path.exists(after_p):
    content = (
        "#!/bin/sh\n"
        "set -e\n"
        'case "$1" in\n'
        "start|restart|force-reload)\n"
        f"{hook_indented}\n"
        "    ;;\n"
        "stop|status|flush-all)\n"
        "    ;;\n"
        "esac\n"
        "exit 0\n"
    )
else:
    with open(after_p, "r", encoding="utf-8") as f:
        content = f.read()
    content = re.sub(r"[ \t]*# START HARDENED UFW AFTER INIT[\s\S]*?# END HARDENED UFW AFTER INIT\n?", "", content)
    if re.search(r"^\s*start\)\s*$", content, re.M):
        content = re.sub(
            r"(^\s*start\)\s*\n)",
            lambda m: m.group(1) + hook_indented + "\n",
            content,
            count=1,
            flags=re.M,
        )
    elif re.search(r"^\s*exit\s+0\s*$", content, re.M):
        content = re.sub(
            r"(^\s*exit\s+0\s*$)",
            lambda m: 'case "$1" in\nstart|restart|force-reload)\n' + hook_indented + "\n    ;;\nesac\n" + m.group(1),
            content,
            count=1,
            flags=re.M,
        )
    else:
        content = content.rstrip() + '\ncase "$1" in\nstart|restart|force-reload)\n' + hook_indented + "\n    ;;\nesac\n"

tmp_a = after_p + ".tmp"
with os.fdopen(os.open(tmp_a, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o755), "w", encoding="utf-8") as fw:
    fw.write(content)
os.chmod(tmp_a, 0o755)
os.replace(tmp_a, after_p)
EOF_UFW_AFTER_INIT
systemctl daemon-reload 2>/dev/null || true
systemctl enable --now network-mss-clamp.service >/dev/null 2>&1 || true
systemctl restart network-mss-clamp.service >/dev/null 2>&1 || true
ok "Фаервол UFW настроен на адаптере $DEFAULT_IF. Маршрутизация пулов и изоляция MSS Clamping (1320 + RETURN) активны."

# =============================================================
#  СЛУЖБА РЕГЛАМЕНТНОГО ОБСЛУЖИВАНИЯ, АВТООБНОВЛЕНИЯ И ПЕРЕСБОРКИ AWG
# =============================================================
if [ "${ENABLE_AUTO_UPDATE:-0}" -eq 1 ]; then
    log "Настройка регламентного обслуживания, автообновления ОС/ядра и пересборки AWG..."
    mkdir -p /usr/local/bin /var/backups/vpn-autoupdate
    chmod 0700 /var/backups/vpn-autoupdate

    cat << 'EOF_AUTO_MAINT' > /usr/local/bin/system-autoupdate.sh.tmp
#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
umask 077

export LC_ALL=C.UTF-8
export LANG=C.UTF-8
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

LOCK_FILE="/var/run/system-autoupdate.lock"
exec 201>"$LOCK_FILE"
if ! flock -n 201; then
    echo "[!] Процесс регламентного автообновления уже выполняется."
    exit 0
fi

log()  { echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [+] $*"; }
warn() { echo -e "[$(date '+%Y-%m-%d %H:%M:%S')] [!] $*" >&2; }

patch_awg_compat_sources() {
    python3 - << 'EOF_AUTO_AWG_COMPAT'
import glob, os, re

pr265_block = """/* PR #265: signature-based udp_tunnel sock/socket compat */
#ifndef __compat_udp_tunnel_sock_patched
#define __compat_udp_tunnel_sock_patched 1
#include <net/udp_tunnel.h>
static inline void __compat_setup_udp_tunnel_sock(struct net *net, struct sock *sk, struct udp_tunnel_sock_cfg *cfg)
{
    setup_udp_tunnel_sock(net, __builtin_choose_expr(
        __builtin_types_compatible_p(typeof(&setup_udp_tunnel_sock),
            void (*)(struct net *, struct sock *, struct udp_tunnel_sock_cfg *)),
        sk, sk->sk_socket), cfg);
}
#define setup_udp_tunnel_sock(net, sk, cfg) __compat_setup_udp_tunnel_sock((net), (sk), (cfg))
static inline void __compat_udp_tunnel_sock_release(struct sock *sk)
{
    udp_tunnel_sock_release(__builtin_choose_expr(
        __builtin_types_compatible_p(typeof(&udp_tunnel_sock_release), void (*)(struct sock *)),
        sk, sk->sk_socket));
}
#define udp_tunnel_sock_release(sk) __compat_udp_tunnel_sock_release(sk)
#endif"""

pat_ver7 = re.compile(r"^\s*#\s*if\b.*LINUX_VERSION_CODE.*KERNEL_VERSION\s*\(\s*7\b")
pat_if = re.compile(r"^\s*#\s*(?:if|ifdef|ifndef)\b")
pat_endif = re.compile(r"^\s*#\s*endif\b")
multiline_setup_re = re.compile(r"^[ \t]*#define[ \t]+setup_udp_tunnel_sock\b(?:[^\n]*\\\n)*[^\n]*sk->sk_socket[^\n]*\n?", re.M)
multiline_rel_re = re.compile(r"^[ \t]*#define[ \t]+udp_tunnel_sock_release\b(?:[^\n]*\\\n)*[^\n]*\n?", re.M)
incomplete_pr265_re = re.compile(r"/\* PR #265:.*?#ifndef __compat_udp_tunnel_sock_patched.*?#endif\n?", re.S)

for root_dir in glob.glob("/usr/src/amneziawg-*"):
    for rel in ("compat/compat.h", "src/compat/compat.h"):
        hp = os.path.join(root_dir, rel)
        if not os.path.isfile(hp):
            continue
        with open(hp, "r", encoding="utf-8", errors="ignore") as f:
            txt = f.read()

        lines = txt.splitlines(keepends=True)
        stack = []
        ver7_blocks = []
        for idx, ln in enumerate(lines):
            if pat_if.match(ln):
                stack.append((idx, bool(pat_ver7.match(ln))))
            elif pat_endif.match(ln) and stack:
                s_idx, is_v7 = stack.pop()
                if is_v7:
                    ver7_blocks.append((s_idx, idx))

        nested_v7 = False
        target_span = None
        for s_idx, e_idx in ver7_blocks:
            blk = "".join(lines[s_idx : e_idx + 1])
            if "setup_udp_tunnel_sock" in blk or "__compat_udp_tunnel_sock_patched" in blk:
                nested_v7 = True
                target_span = (s_idx, e_idx)
                break

        has_rel = bool(re.search(r"^[ \t]*#define[ \t]+udp_tunnel_sock_release\(", txt, re.M))
        if not nested_v7 and ("__compat_udp_tunnel_sock_patched" in txt or ("__builtin_types_compatible_p" in txt and "setup_udp_tunnel_sock" in txt)) and has_rel:
            continue

        changed = False
        if target_span is not None:
            s_idx, e_idx = target_span
            if s_idx > 0 and re.search(r"Kernel 7\.0\+ compatibility backport|PR #265:", lines[s_idx - 1]):
                s_idx -= 1
            head = multiline_rel_re.sub("", "".join(lines[:s_idx]))
            tail = multiline_rel_re.sub("", "".join(lines[e_idx + 1 :]))
            txt = head + pr265_block + "\n" + tail
            changed = True
        elif "__compat_udp_tunnel_sock_patched" in txt and not has_rel:
            txt = incomplete_pr265_re.sub(pr265_block + "\n", txt, count=1)
            changed = True
        elif multiline_setup_re.search(txt):
            txt = multiline_rel_re.sub("", txt)
            txt = multiline_setup_re.sub(pr265_block + "\n", txt, count=1)
            changed = True

        if changed:
            tmp = hp + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(txt)
            os.chmod(tmp, 0o644)
            os.replace(tmp, hp)
EOF_AUTO_AWG_COMPAT
}

log "Старт регламентного еженедельного обслуживания сервера..."

BACKUP_DIR="/var/backups/vpn-autoupdate"
mkdir -p "$BACKUP_DIR"
chmod 0700 "$BACKUP_DIR"
TS=$(date +%F_%H%M%S)

if [ -d /etc/amnezia/amneziawg ]; then
    tar -czf "$BACKUP_DIR/awg_backup_${TS}.tar.gz" -C /etc/amnezia amneziawg 2>/dev/null || true
    log "Конфигурации AmneziaWG (awg0) успешно зарезервированы."
fi
_auto_db_cands=()
if [ -f /etc/default/x-ui ]; then
    _auto_xui_dbf=$(awk -F= '/^[[:space:]]*XUI_DB_FOLDER=/{v=$2; gsub(/[[:space:]"\047]/, "", v); print v; exit}' /etc/default/x-ui 2>/dev/null || echo "")
    if [ -n "$_auto_xui_dbf" ]; then
        _auto_db_cands+=("${_auto_xui_dbf}/x-ui.db")
    fi
fi
_auto_db_cands+=("/etc/x-ui/x-ui.db" "/usr/local/x-ui/bin/x-ui.db" "/etc/x-ui/db/x-ui.db")
for db_cand in "${_auto_db_cands[@]}"; do
    if [ -f "$db_cand" ]; then
        if ! sqlite3 -cmd ".timeout 5000" "$db_cand" ".backup '${BACKUP_DIR}/x-ui_backup_${TS}.db'" >/dev/null 2>&1; then
            sqlite3 -cmd ".timeout 5000" "$db_cand" "PRAGMA wal_checkpoint(FULL);" 2>/dev/null || true
            cp -a "$db_cand" "$BACKUP_DIR/x-ui_backup_${TS}.db" 2>/dev/null || true
        fi
        chmod 0600 "$BACKUP_DIR/x-ui_backup_${TS}.db" 2>/dev/null || true
        log "База данных 3X-UI ($db_cand) успешно зарезервирована."
        break
    fi
done
find "$BACKUP_DIR" -type f -mtime +28 -delete 2>/dev/null || true

count=0
while fuser /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock >/dev/null 2>&1; do
    sleep 2
    count=$((count + 2))
    if [ "$count" -ge 120 ]; then
        warn "APT заблокирован более 120 секунд. Отмена текущей итерации."
        exit 1
    fi
done

patch_awg_compat_sources || true
apt-get -o DPkg::Lock::Timeout=120 update -q
apt-get -o DPkg::Lock::Timeout=120 install -y -q "linux-headers-$(uname -r)" 2>/dev/null || true
_hwe_img=$(dpkg-query -W -f='${Package} ${Status}\n' 'linux-image-generic-hwe-*' 2>/dev/null | awk '/install ok installed/{print $1}' | sort -Vr | head -n1 || true)
if [ -n "$_hwe_img" ]; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q "${_hwe_img/linux-image-/linux-headers-}" 2>/dev/null || true
fi
if dpkg-query -W -f='${Status}' linux-image-generic 2>/dev/null | grep -q "install ok installed"; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-generic 2>/dev/null || true
elif dpkg-query -W -f='${Status}' linux-image-cloud-amd64 2>/dev/null | grep -q "install ok installed" || [[ "$(uname -r)" == *"-cloud-amd64" ]]; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-cloud-amd64 2>/dev/null || true
elif dpkg-query -W -f='${Status}' linux-image-cloud-arm64 2>/dev/null | grep -q "install ok installed" || [[ "$(uname -r)" == *"-cloud-arm64" ]]; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-cloud-arm64 2>/dev/null || true
elif dpkg-query -W -f='${Status}' linux-image-amd64 2>/dev/null | grep -q "install ok installed"; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-amd64 2>/dev/null || true
elif dpkg-query -W -f='${Status}' linux-image-arm64 2>/dev/null | grep -q "install ok installed"; then
    apt-get -o DPkg::Lock::Timeout=120 install -y -q linux-headers-arm64 2>/dev/null || true
fi

NGINX_WAS_HELD=0
NGINX_TEMP_HELD=0
# shellcheck disable=SC2317
release_temp_nginx_hold() {
    local rc=$?
    trap - ERR EXIT INT TERM
    if [ "${NGINX_TEMP_HELD:-0}" -eq 1 ]; then
        apt-mark unhold nginx >/dev/null 2>&1 || true
    fi
    exit "$rc"
}
if apt-mark showhold 2>/dev/null | grep -qx 'nginx'; then
    NGINX_WAS_HELD=1
elif dpkg -s nginx >/dev/null 2>&1; then
    if apt-mark hold nginx >/dev/null 2>&1; then
        NGINX_TEMP_HELD=1
        trap release_temp_nginx_hold ERR EXIT INT TERM
    fi
fi

if ! apt-get -o DPkg::Lock::Timeout=120 upgrade --with-new-pkgs -y -q -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"; then
    warn "Обнаружен сбой apt-get upgrade (возможен DKMS postinst); применяю патч совместимости AWG и повторяю..."
    patch_awg_compat_sources || true
    dpkg --configure -a || true
    apt-get -o DPkg::Lock::Timeout=120 install -f -y -q -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"
fi

if [ "$NGINX_WAS_HELD" -eq 0 ] && dpkg -s nginx >/dev/null 2>&1; then
    apt-mark unhold nginx >/dev/null 2>&1 || true
    NGINX_TEMP_HELD=0
    trap - ERR EXIT INT TERM
    NGINX_CAND=$(apt-cache policy nginx 2>/dev/null | awk '/Candidate:/{print $2}')
    NGINX_INST=$(apt-cache policy nginx 2>/dev/null | awk '/Installed:/{print $2}')
    if [ -n "$NGINX_CAND" ] && [ "$NGINX_CAND" != "(none)" ] && [ -n "$NGINX_INST" ] && [ "$NGINX_CAND" != "$NGINX_INST" ]; then
        cp -a /etc/nginx "${BACKUP_DIR}/nginx_cfg_${TS}" 2>/dev/null || true
        if apt-get -o DPkg::Lock::Timeout=120 install -y -q --only-upgrade -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" nginx; then
            if command -v nginx >/dev/null 2>&1 && nginx -t >/dev/null 2>&1; then
                systemctl reload nginx 2>/dev/null || true
                log "Nginx безопасно обновлён до ${NGINX_CAND} (nginx -t PASS)."
            else
                warn "КРИТИЧНО: nginx -t провалился после обновления Nginx до ${NGINX_CAND}! Выполняю откат /etc/nginx из ${BACKUP_DIR}/nginx_cfg_${TS}..."
                if [ -d "${BACKUP_DIR}/nginx_cfg_${TS}" ]; then
                    mv -f /etc/nginx "/etc/nginx.failed_${TS}" 2>/dev/null || true
                    cp -a "${BACKUP_DIR}/nginx_cfg_${TS}" /etc/nginx 2>/dev/null || true
                    if nginx -t >/dev/null 2>&1; then
                        systemctl reload nginx 2>/dev/null || true
                        warn "Конфигурация /etc/nginx восстановлена (nginx -t PASS). Перезагрузка заблокирована."
                    fi
                fi
                exit 1
            fi
        fi
    fi
fi

REBOOT_NEEDED=0
if [ -f /var/run/reboot-required ]; then
    REBOOT_NEEDED=1
    log "Обнаружен флаг обновления ядра Linux (/var/run/reboot-required)."
fi

RUNNING_KERNEL=$(uname -r)
NEW_KERNEL="$RUNNING_KERNEL"
while IFS= read -r kcand; do
    [ -n "$kcand" ] || continue
    if [ -e "/boot/vmlinuz-${kcand}" ] || [ -e "/boot/vmlinux-${kcand}" ]; then
        if dpkg --compare-versions "$kcand" gt "$NEW_KERNEL" 2>/dev/null; then
            NEW_KERNEL="$kcand"
        fi
    fi
done < <(find -L /lib/modules -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort -V || true)

HAS_NEWER_KERNEL=0
if dpkg --compare-versions "$NEW_KERNEL" gt "$RUNNING_KERNEL" 2>/dev/null; then
    HAS_NEWER_KERNEL=1
fi

if [ "$REBOOT_NEEDED" -eq 1 ] || [ "$HAS_NEWER_KERNEL" -eq 1 ]; then
    mapfile -t AWG_DKMS_VERS < <(dkms status 2>/dev/null | awk -F'[/,:]' '/amneziawg/{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2}' | sort -u || true)
    if [ "${#AWG_DKMS_VERS[@]}" -gt 0 ]; then
        AWG_READY_VER=""
        patch_awg_compat_sources || true
        for _av in "${AWG_DKMS_VERS[@]}"; do
            [ -n "$_av" ] || continue
            log "Обнаружен модуль AmneziaWG ($_av). Верификация компиляции под ядро $NEW_KERNEL..."
            if ! dkms status -m amneziawg -v "$_av" -k "$NEW_KERNEL" 2>/dev/null | grep -q "installed"; then
                log "Принудительная сборка amneziawg/$_av под новое ядро $NEW_KERNEL..."
                dkms build -m amneziawg -v "$_av" -k "$NEW_KERNEL" 2>/dev/null || true
                dkms install -m amneziawg -v "$_av" -k "$NEW_KERNEL" 2>/dev/null || true
            fi
            if dkms status -m amneziawg -v "$_av" -k "$NEW_KERNEL" 2>/dev/null | grep -q "installed"; then
                AWG_READY_VER="$_av"
                break
            fi
        done

        if [ -n "$AWG_READY_VER" ]; then
            apt-get -o DPkg::Lock::Timeout=120 autoremove -y -q || true
            log "Модуль amneziawg/$AWG_READY_VER успешно верифицирован для ядра $NEW_KERNEL. Перезагрузка..."
            systemctl reboot
        else
            warn "ВНИМАНИЕ (CIRCUIT BREAKER): ни одна версия amneziawg (${AWG_DKMS_VERS[*]}) НЕ скомпилировалась под ядро $NEW_KERNEL!"
            warn "Перезагрузка заблокирована для защиты работы туннелей. Сервер остается на стабильном ядре $RUNNING_KERNEL."
            exit 0
        fi
    else
        apt-get -o DPkg::Lock::Timeout=120 autoremove -y -q || true
        log "Модуль amneziawg не используется. Безопасная регламентная перезагрузка..."
        systemctl reboot
    fi
else
    apt-get -o DPkg::Lock::Timeout=120 autoremove -y -q || true
    log "Регламентное обслуживание завершено успешно. Смена ядра не производилась."
fi
EOF_AUTO_MAINT
    mv -f /usr/local/bin/system-autoupdate.sh.tmp /usr/local/bin/system-autoupdate.sh
    chmod 0700 /usr/local/bin/system-autoupdate.sh

    cat << 'EOF_MAINT_SERVICE' > /etc/systemd/system/system-autoupdate.service.tmp
[Unit]
Description=Weekly System and AmneziaWG Kernel Maintenance
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/system-autoupdate.sh
TimeoutStartSec=1800
EOF_MAINT_SERVICE
    mv -f /etc/systemd/system/system-autoupdate.service.tmp /etc/systemd/system/system-autoupdate.service
    chmod 0644 /etc/systemd/system/system-autoupdate.service 2>/dev/null || true

    cat << 'EOF_MAINT_TIMER' > /etc/systemd/system/system-autoupdate.timer.tmp
[Unit]
Description=Weekly System and AmneziaWG Kernel Maintenance Timer

[Timer]
OnCalendar=Sun *-*-* 04:00:00 UTC
Persistent=true
RandomizedDelaySec=1800

[Install]
WantedBy=timers.target
EOF_MAINT_TIMER
    mv -f /etc/systemd/system/system-autoupdate.timer.tmp /etc/systemd/system/system-autoupdate.timer
    chmod 0644 /etc/systemd/system/system-autoupdate.timer 2>/dev/null || true

    systemctl daemon-reload
    systemctl enable --now system-autoupdate.timer >/dev/null 2>&1 || true
    ok "Еженедельный таймер автообновления и пересборки AWG активен (каждое воскресенье в 04:00 UTC)."
fi

# =============================================================
#  ФИНАЛ: СОХРАНЕНИЕ УЧЕТНЫХ ДАННЫХ И ДАШБОРД
# =============================================================
REAL_ADMIN_USER="$ADMIN_USER"
if [ "$INSTALL_MODE" = "2" ] && [ -f "${DB_PATH:-}" ]; then
    DB_ADMIN_USER=$(sqlite_ro "$DB_PATH" "SELECT username FROM users LIMIT 1;")
    if [ -n "$DB_ADMIN_USER" ]; then
        REAL_ADMIN_USER="$DB_ADMIN_USER"
    fi
fi

DECOY_BTN_LABEL="Authorization"
if [ "${GEO_PROFILE:-2}" = "1" ]; then
    DECOY_BTN_LABEL="Авторизация"
fi

if [ "${GEO_PROFILE:-2}" = "1" ]; then
    SSO_MENU_ITEMS="1) «Репликация объектов и буферизация» (Панель 3X-UI)"
    if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
        SSO_MENU_ITEMS="${SSO_MENU_ITEMS}  2) «Кластерный транспорт узлов хранения» (AmneziaWG)"
    fi
    if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
        SSO_MENU_ITEMS="${SSO_MENU_ITEMS}  3) «Служба каталогов метаданных» (AdGuard Home)"
    fi
else
    SSO_MENU_ITEMS="1) «Object Store Replication & Edge Cache» (Панель 3X-UI)"
    if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
        SSO_MENU_ITEMS="${SSO_MENU_ITEMS}  2) «Cluster Interconnect & Node Mesh» (AmneziaWG)"
    fi
    if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
        SSO_MENU_ITEMS="${SSO_MENU_ITEMS}  3) «Metadata Directory Service» (AdGuard Home)"
    fi
fi

PQC_STATUS_LABEL=""
if [ "${ENABLE_XHTTP:-0}" -eq 1 ] && [ -f "${DB_PATH:-}" ]; then
    _LOC_C_PQC=$(get_local_ib_cond "$DB_PATH")
    _DB_XHTTP_DEC=$(sqlite_ro "$DB_PATH" "SELECT json_extract(settings, '$.decryption') FROM inbounds WHERE (tag='in-xhttp-stream' OR (protocol='vless' AND stream_settings LIKE '%xhttp%')) ${_LOC_C_PQC} ORDER BY enable DESC, id ASC LIMIT 1;")
    if [[ "${_DB_XHTTP_DEC:-}" =~ ^mlkem768 ]]; then
        PQC_STATUS_LABEL=" + ML-KEM-768"
    fi
elif [[ "${VLESS_DECRYPTION:-}" =~ ^mlkem768 ]] && [ "${MIGRATE_FORCE_MLKEM:-1}" -eq 1 ]; then
    PQC_STATUS_LABEL=" + ML-KEM-768"
fi

HAS_3XUI_INBOUND=0
if { [ "${ENABLE_STEAL:-0}" -eq 1 ] && [ "${#STEAL_PORTS_LIST[@]}" -gt 0 ]; } || \
   [ "${ENABLE_XHTTP:-0}" -eq 1 ] || \
   { [ "${ENABLE_CLASSIC:-0}" -eq 1 ] && [ "${#CLASSIC_PORTS_LIST[@]}" -gt 0 ]; } || \
   [ "${ENABLE_HY2:-0}" -eq 1 ] || \
   [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then
    HAS_3XUI_INBOUND=1
fi

STEAL_PORTS_DISP=$(IFS=' '; echo "${STEAL_PORTS_LIST[*]:-}")
STEAL_DOMS_DISP=$(IFS=' '; echo "${STEAL_DOMAINS[*]:-}")
CLASSIC_PORTS_DISP=$(IFS=' '; echo "${CLASSIC_PORTS_LIST[*]:-}")
EXT_SNI_DISP=$(IFS=' '; echo "${EXT_SNI_LIST[*]:-}")
NODE_DOM_DISP="${NODE_DOMAIN:-$PRIMARY_DOMAIN}"
DOH_DOM_DISP="$AGH_DOMAIN"
[ "${NET_TOPOLOGY:-single}" = "dual_iso" ] && DOH_DOM_DISP="$NODE_DOM_DISP"

STEAL_CRED_BLOCK=""
if [ "${ENABLE_STEAL:-0}" -eq 1 ] && [ "${#STEAL_PORTS_LIST[@]}" -gt 0 ]; then
    STEAL_CRED_BLOCK="[ STEAL-ONESELF REALITY ]
Локальные порты Xray:  ${STEAL_PORTS_DISP} (L4 Ingress 443/tcp)
Домены маскировки:     ${STEAL_DOMS_DISP}
Anti-Loop Fallback:    127.0.0.1:${REALITY_FALLBACK_PORT} (Proxy_Protocol v1)

"
fi

XHTTP_CRED_BLOCK=""
if [ "${ENABLE_XHTTP:-0}" -eq 1 ]; then
    XHTTP_CRED_BLOCK="[ VLESS XHTTP (NATIVE H2 STREAM-ONE) ]
Точка входа:           ${NODE_DOM_DISP}:443
Секретный URI-путь:    ${BASE_XHTTP_PATH}
Транспорт / Flow:      H2 Stream-One + proxy_http_version 2 + xtls-rprx-vision${PQC_STATUS_LABEL}

"
fi

CLASSIC_CRED_BLOCK=""
if [ "${ENABLE_CLASSIC:-0}" -eq 1 ] && [ "${#CLASSIC_PORTS_LIST[@]}" -gt 0 ]; then
    CLASSIC_CRED_BLOCK="[ CLASSIC EXTERNAL REALITY ]
Локальные порты Xray:  ${CLASSIC_PORTS_DISP} (L4 Ingress 443/tcp)
Внешние SNI:           ${EXT_SNI_DISP}

"
fi

NAWG_CRED_BLOCK=""
if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
    NAWG_CONF_NOTE="Действующая конфигурация клиентов сохранена в /etc/amnezia/amneziawg/clients.json"
    if [ -f /root/amneziawg-client.conf ]; then
        NAWG_CONF_NOTE="/root/amneziawg-client.conf (клиент: Test-Client)"
    fi
    NAWG_CRED_BLOCK=$(cat << EOF_NAWG_CRED
[ НА ТЕХНОЛОГИЯХ ЯДРА: НА РАБОЧЕМ ЖЕЛЕЗЕ AMNEZIAWG ]
Интерфейс:             awg0 (Модуль ядра Linux DKMS)
Выделенный порт/хост:  ${NODE_DOM_DISP}:${NATIVE_AWG_PORT}
Клиентский профиль:    ${NAWG_CONF_NOTE}
Стандарт скорости:     MTU 1360 | MSS 1320 | Jc 4 | Jmin 40 | Jmax 70 | S1 48 | S2 60 | S3 32 | S4 16
EOF_NAWG_CRED
)
    NAWG_CRED_BLOCK+=$'\n\n'
fi

AGH_CRED_BLOCK=""
if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
    AGH_CRED_BLOCK=$(cat << EOF_AGH_CRED
[ ПРИВАТНЫЙ ADGUARD HOME DOH ]
Веб-интерфейс:         https://${AGH_DOMAIN}/
Логин администратора:  ${AGH_USER}
Пароль администратора: ${AGH_PASS}
URL DoH для роутера:   https://${DOH_DOM_DISP}/dns-query/${AGH_CLIENT_ID}
Телеметрия (24ч RAM):  $([ "${AGH_RAM_TELEMETRY:-0}" = "1" ] && echo "Включена (tmpfs /run/adguardhome, ${AGH_TMPFS_SIZE})" || echo "Отключена (Strict Zero-Log)")
EOF_AGH_CRED
)
    AGH_CRED_BLOCK+=$'\n\n'
fi

SUB_CRED_BLOCK=""
if [ "$INSTALL_MODE" = "1" ] && [ "$HAS_3XUI_INBOUND" -eq 1 ]; then
    SUB_CRED_BLOCK=$(cat << EOF_SUB_CRED
[ ПОДПИСКИ КЛИЕНТОВ (МУЛЬТИПРОТОКОЛЬНЫЕ) ]
Клиент:                ${TEST_EMAIL}
Прямая ссылка (Base64):https://${NODE_DOM_DISP}${SUB_PATH}${UNIFIED_SUB_ID}
Прямая ссылка (JSON):  https://${NODE_DOM_DISP}${SUB_JSON_PATH}${UNIFIED_SUB_ID}
Прямая ссылка (Clash): https://${NODE_DOM_DISP}${SUB_CLASH_PATH}${UNIFIED_SUB_ID}
EOF_SUB_CRED
)
    SUB_CRED_BLOCK+=$'\n\n'
elif [ "$INSTALL_MODE" = "2" ]; then
    SUB_CRED_BLOCK="[ ПОДПИСКИ КЛИЕНТОВ ]
Все существующие подписки, UUID и ключи сохранены без перезаписи.

"
fi

PANEL_AUTH_CRED_BLOCK="Логин администратора:  ${REAL_ADMIN_USER}
Пароль администратора: Сохранён из прежней базы"
if [ "$INSTALL_MODE" = "1" ]; then
    PANEL_AUTH_CRED_BLOCK="Логин администратора:  ${REAL_ADMIN_USER}
Пароль администратора: ${ADMIN_PASS}"
fi

HY2_CRED_BLOCK=""
if [ "${ENABLE_HY2:-0}" -eq 1 ]; then
    HY2_CRED_BLOCK="[ HYSTERIA 2 ]
Подключение:           ${NODE_DOM_DISP}:${HY2_PORT}/udp

"
fi

AWG3_CRED_BLOCK=""
if [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then
    AWG3_CRED_BLOCK="[ AMNEZIAWG v3.2 (3X-UI) ]
Порт / Хост:           ${NODE_DOM_DISP}:${AWG_V3_PORT}/udp
Клиент (.conf / QR):   AWG-v3-Client (exclude_from_sub=1, без vpn:// в подписках)
Стандарт скорости:     MTU 1360 | MSS 1320 | Jc 4 | S1 48 | S2 60 | S3 32 | S4 16

"
fi

CRED_FILE="/root/vpn_credentials.txt"
CRED_PLAIN_PASS=1
if ! prompt_yes_no "Сохранять пароли администратора открытым текстом в ${CRED_FILE} (chmod 0600)?" "y"; then
    CRED_PLAIN_PASS=0
fi
CRED_PANEL_PASS_DISP="${ADMIN_PASS}"
CRED_AGH_PASS_DISP="${AGH_PASS}"
if [ "$CRED_PLAIN_PASS" -eq 0 ]; then
    CRED_PANEL_PASS_DISP="[СКРЫТО ПО ЗАПРОСУ]"
    CRED_AGH_PASS_DISP="[СКРЫТО ПО ЗАПРОСУ]"
    if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
        AGH_CRED_BLOCK=$(cat << EOF_AGH_CRED_MASK
[ ПРИВАТНЫЙ ADGUARD HOME DOH ]
Веб-интерфейс:         https://${AGH_DOMAIN}/
Логин администратора:  ${AGH_USER}
Пароль администратора: ${CRED_AGH_PASS_DISP}
URL DoH для роутера:   https://${DOH_DOM_DISP}/dns-query/${AGH_CLIENT_ID}
Телеметрия (24ч RAM):  $([ "${AGH_RAM_TELEMETRY:-0}" = "1" ] && echo "Включена (tmpfs /run/adguardhome, ${AGH_TMPFS_SIZE})" || echo "Отключена (Strict Zero-Log)")
EOF_AGH_CRED_MASK
)
        AGH_CRED_BLOCK+=$'\n\n'
    fi
    if [ "$INSTALL_MODE" = "1" ]; then
        PANEL_AUTH_CRED_BLOCK="Логин администратора:  ${REAL_ADMIN_USER}
Пароль администратора: ${CRED_PANEL_PASS_DISP}"
    fi
fi
(
    umask 077
    cat << EOF > "$CRED_FILE.tmp"
=====================================================================
  УЧЕТНЫЕ ДАННЫЕ ВАШЕГО СЕРВЕРА (Hardened Master Engine v4.5.0)
  ОС: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2 | tr -d '"')
  Панель / Ядро:  3X-UI v${DETECTED_XUI_VER:-3.13.5} + Xray-core ${DETECTED_XRAY_VER}
  Nginx Mainline: ${INSTALLED_NGINX_VER} (proxy_http_version 2)
  Режим:          $([ "$INSTALL_MODE" = "2" ] && echo "Safe Migration" || echo "Clean Setup")
  Дата:           $(date '+%Y-%m-%d %H:%M:%S')
=====================================================================

[ СКРЫТЫЙ SSO ШЛЮЗ АДМИНИСТРАТОРА (ZERO-LEAK) ]
Точка входа:           https://${PRIMARY_DOMAIN}/
Инструкция:            Нажмите кнопку «${DECOY_BTN_LABEL}» в правом верхнем углу шапки сайта MyPrivateCloud.
                       В открывшейся замаскированной форме введите логин: ${REAL_ADMIN_USER}
                       и пароль: $([ "$INSTALL_MODE" = "1" ] && echo "${CRED_PANEL_PASS_DISP}" || echo "Ваш пароль администратора 3X-UI")
                       После входа в памяти браузера откроется меню модулей:
                       ${SSO_MENU_ITEMS}

[ ПРЯМОЙ ДОСТУП В ПАНЕЛЬ 3X-UI ]
URL панели:            https://${PRIMARY_DOMAIN}${PANEL_PATH}
${PANEL_AUTH_CRED_BLOCK}
Внутренний сокет:      127.0.0.1:${PANEL_PORT} (Изолирован)

${STEAL_CRED_BLOCK}${XHTTP_CRED_BLOCK}${CLASSIC_CRED_BLOCK}${HY2_CRED_BLOCK}${NAWG_CRED_BLOCK}${AWG3_CRED_BLOCK}${AGH_CRED_BLOCK}${SUB_CRED_BLOCK}[ СЕТЕВЫЕ ПАРАМЕТРЫ ]
Топология / Хосты:     ${NET_TOPOLOGY:-single} | Admin: ${PRIMARY_DOMAIN} (${ADMIN_PUBLIC_IP:-auto}) | Node: ${NODE_DOM_DISP} (${VPN_PUBLIC_IP:-auto})
Сетевой адаптер (WAN): ${DEFAULT_IF}
SSH порт:              ${TARGET_SSH_PORT}

[ ПРОВЕРКА ДОСТУПА И ПЛАНОВАЯ ПЕРЕЗАГРУЗКА ]
1. Откройте НОВОЕ окно консоли и проверьте вход по SSH (порт ${TARGET_SSH_PORT}).
2. При обновлении ядра или для контрольного рестарта выполните: reboot
=====================================================================
EOF
)
chmod 0600 "$CRED_FILE.tmp"
mv -f "$CRED_FILE.tmp" "$CRED_FILE"

for sec_f in \
    /root/vpn_credentials.txt \
    /root/amneziawg-client.conf \
    /etc/myprivatecloud/sso.key \
    /etc/myprivatecloud/sso_agh.json \
    /etc/myprivatecloud/config.env \
    /etc/myprivatecloud/config.json \
    /opt/AdGuardHome/AdGuardHome.yaml \
    /etc/amnezia/amneziawg/awg0.conf \
    /etc/amnezia/amneziawg/clients.json \
    "${DB_PATH:-/etc/x-ui/x-ui.db}" \
    "${DB_PATH:+${DB_PATH}-wal}" \
    "${DB_PATH:+${DB_PATH}-shm}"; do
    if [ -f "$sec_f" ]; then
        chmod 0600 "$sec_f" 2>/dev/null || true
    fi
done

echo
echo -e "${GREEN}=====================================================================${NC}"
echo -e "${GREEN}  СИСТЕМА УСПЕШНО РАЗВЕРНУТА (v4.5.0 MyPrivateCloud ULTRA)!            ${NC}"
echo -e "${GREEN}=====================================================================${NC}"
echo -e "  Сайт-маскировка MyPrivateCloud:  ${CYAN}https://${PRIMARY_DOMAIN}/${NC}"
echo -e "  Скрытый SSO Hub:             ${WHITE}Кнопка «${DECOY_BTN_LABEL}» в правом верхнем углу шапки${NC}"
if [ "$INSTALL_MODE" = "1" ]; then
    echo -e "  Логин: ${WHITE}${REAL_ADMIN_USER}${NC} | Пароль: ${YELLOW}${BOLD}${ADMIN_PASS}${NC}"
fi
echo
echo -e "  Прямой URL панели 3X-UI:     ${CYAN}https://${PRIMARY_DOMAIN}${PANEL_PATH}${NC}"
echo -e "  Сетевой адаптер (WAN):       ${GREEN}${DEFAULT_IF} (Universal Dynamic WAN Engine)${NC}"
echo -e "  Веб-шлюз Nginx Mainline:     ${GREEN}${INSTALLED_NGINX_VER} (L4 Ingress 443/tcp, Zero-SNI Shield, Port 80 444 Drop)${NC}"
if [ "${ENABLE_BBR_TUNING:-0}" -eq 1 ]; then
    echo -e "  Тюнинг ядра (BBR/FQ/TFO):    ${GREEN}Активен (BBR + Loose rp_filter + MTU Probing)${NC}"
fi
DASH_SWAP_SUM=$(get_active_swap_summary)
if [ "$DASH_SWAP_SUM" != "Отсутствует" ]; then
    echo -e "  Подкачка (Swap / ZRAM):      ${GREEN}${DASH_SWAP_SUM}${NC}"
fi
if [ "${ENABLE_AUTO_UPDATE:-0}" -eq 1 ]; then
    if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
        echo -e "  Автообслуживание (ОС/AWG):   ${GREEN}Активно (Вс 04:00 UTC, пересборка AWG + Circuit Breaker ON)${NC}"
    else
        echo -e "  Автообслуживание (ОС/Ядро):  ${GREEN}Активно (Вс 04:00 UTC)${NC}"
    fi
fi

if [ "${ENABLE_STEAL:-0}" -eq 1 ] && [ "${#STEAL_PORTS_LIST[@]}" -gt 0 ]; then
    echo -e "  ${WHITE}Steal-Oneself REALITY:${NC}       ${GREEN}Порты ${STEAL_PORTS_DISP} | Домены: ${STEAL_DOMS_DISP} (Fallback :${REALITY_FALLBACK_PORT})${NC}"
fi
if [ "${ENABLE_XHTTP:-0}" -eq 1 ]; then
    echo -e "  ${WHITE}VLESS xHTTP Inbound:${NC}         ${GREEN}${NODE_DOM_DISP}:443 (${BASE_XHTTP_PATH}, H2 Stream-One, proxy_http_version 2, Vision${PQC_STATUS_LABEL})${NC}"
fi
if [ "${ENABLE_CLASSIC:-0}" -eq 1 ] && [ "${#CLASSIC_PORTS_LIST[@]}" -gt 0 ]; then
    echo -e "  ${WHITE}Classic External REALITY:${NC}    ${GREEN}Порты ${CLASSIC_PORTS_DISP} | SNI: ${EXT_SNI_DISP}${NC}"
fi
if [ "${ENABLE_HY2:-0}" -eq 1 ]; then
    echo -e "  ${WHITE}Hysteria 2:${NC}                  ${GREEN}Выделенный порт :${HY2_PORT}/udp${NC}"
fi
if [ "${ENABLE_NATIVE_AWG:-0}" -eq 1 ]; then
    echo -e "  ${WHITE}AmneziaWG Native (Kernel):${NC}   ${GREEN}awg0 (:${NATIVE_AWG_PORT}/udp, MTU 1360 / MSS 1320)${NC}"
    if [ -f /root/amneziawg-client.conf ]; then
        echo -e "  ${WHITE}Профиль AWG клиента:${NC}         ${GREEN}/root/amneziawg-client.conf (Test-Client)${NC}"
    fi
fi
if [ "${ENABLE_AWG_V3:-0}" -eq 1 ]; then
    echo -e "  ${WHITE}AmneziaWG v3.2 (3X-UI):${NC}      ${GREEN}:${AWG_V3_PORT}/udp (Клиент: AWG-v3-Client, exclude_from_sub=1, MTU 1360)${NC}"
fi
if [ "${ENABLE_AGH:-0}" -eq 1 ]; then
    echo -e "  ${WHITE}Панель AdGuard Home:${NC}         ${CYAN}https://${AGH_DOMAIN}/${NC}"
    echo -e "  ${WHITE}AGH Логин / Пароль:${NC}          ${WHITE}${AGH_USER}${NC} / ${YELLOW}${BOLD}${AGH_PASS}${NC}"
    echo -e "  ${WHITE}Приватный DoH для роутера:${NC}   ${GREEN}https://${DOH_DOM_DISP}/dns-query/${AGH_CLIENT_ID}${NC}"
    echo -e "  ${WHITE}AGH Журнал/Статистика (24ч):${NC} $([ "${AGH_RAM_TELEMETRY:-0}" = "1" ] && echo "${GREEN}RAM tmpfs /run/adguardhome (${AGH_TMPFS_SIZE})${NC}" || echo "${GREEN}Отключены (Strict Zero-Log)${NC}")"
fi

if [ "$INSTALL_MODE" = "1" ] && [ "$HAS_3XUI_INBOUND" -eq 1 ]; then
    echo
    echo -e "  ${BOLD}Клиент «${TEST_EMAIL}» (Единая ссылка Base64):${NC}"
    echo -e "  ${GREEN}https://${NODE_DOM_DISP}${SUB_PATH}${UNIFIED_SUB_ID}${NC}"
    echo
    echo -e "  ${BOLD}Клиент «${TEST_EMAIL}» (JSON для Sing-box):${NC}"
    echo -e "  ${GREEN}https://${NODE_DOM_DISP}${SUB_JSON_PATH}${UNIFIED_SUB_ID}${NC}"
    echo
    echo -e "  ${BOLD}Клиент «${TEST_EMAIL}» (Clash / Mihomo Meta):${NC}"
    echo -e "  ${GREEN}https://${NODE_DOM_DISP}${SUB_CLASH_PATH}${UNIFIED_SUB_ID}${NC}"
fi

echo
echo -e "  ${WHITE}Zero-Leak In-Memory Hub:${NC}     ${GREEN}Разметка меню строится в RAM только после 200 OK${NC}"
echo -e "  Все доступы сохранены в файл: ${CYAN}${CRED_FILE}${NC} (chmod 600)"
echo -e "${YELLOW}---------------------------------------------------------------------${NC}"
echo -e "${YELLOW}${BOLD}ПРОВЕРКА ДОСТУПА И ПЛАНОВАЯ ПЕРЕЗАГРУЗКА:${NC}"
echo -e "${WHITE}1. Откройте ${BOLD}НОВОЕ${NC} окно консоли и проверьте вход по SSH (порт ${TARGET_SSH_PORT}).${NC}"
if [ "${SSH_NO_KEYS_WARN:-0}" -eq 1 ]; then
    echo -e "${RED}${BOLD}[!] ВНИМАНИЕ: Вход по паролю SSH остался активен (ключи не настроены). Добавьте Ed25519-ключ!${NC}"
fi
echo -e "${WHITE}2. При обновлении ядра или для контрольного рестарта выполните: ${GREEN}${BOLD}reboot${NC}"
echo -e "${GREEN}=====================================================================${NC}"

ROLLBACK_ACTIVE=0
rm -f /usr/local/x-ui/x-ui.pre_upd.bak /usr/bin/x-ui.pre_upd.bak /etc/systemd/system/x-ui.service.pre_upd.bak /etc/systemd/system/x-ui.service.pre_upd.absent /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.bak /etc/systemd/system/x-ui.service.d/10-xui-sandbox.conf.pre_upd.absent /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.bak /etc/systemd/system/x-ui.service.d/20-mpc-hardening.conf.pre_upd.absent /usr/local/libexec/3x-ui-pg-maintenance.pre_upd.bak "${XUI_BIN_DIR:-/usr/local/x-ui/bin}"/xray*.pre_upd.bak "${XUI_BIN_DIR:-/usr/local/x-ui/bin}"/*.dat.pre_upd.bak "${XUI_BIN_DIR:-/usr/local/x-ui/bin}"/mtg-linux-*.pre_upd.bak 2>/dev/null || true
rm -rf "${NGINX_PRE_BAK:-}" "${XUI_PRE_BAK:-}" 2>/dev/null || true

echo
if prompt_yes_no "Установить / обновить скрипт аудита безопасности и DPI/ТСПУ (/usr/local/bin/hardcore_dpi_audit.sh)?" "y"; then
    AUDIT_BIN="/usr/local/bin/hardcore_dpi_audit.sh"
    cat << 'EOF_HARDCORE_AUDIT' > "${AUDIT_BIN}.tmp"
#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
umask 077
export LANG=C.UTF-8 LC_ALL=C.UTF-8 PYTHONIOENCODING=utf-8 PYTHONUTF8=1

command -v python3 >/dev/null 2>&1 || {
    echo "[X] Требуется python3." >&2
    exit 1
}

LOCK_DIR="/run/lock"
[ -w "${LOCK_DIR}" ] || LOCK_DIR="/tmp"
exec 200>"${LOCK_DIR}/hardcore_dpi_audit.lock"
flock -n 200 || {
    echo "[X] Аудит уже выполняется." >&2
    exit 1
}

# shellcheck disable=SC2317
cleanup() {
    local rc=$?
    trap - ERR EXIT INT TERM
    rm -f /tmp/hardcore_audit_*.tmp /tmp/hardcore_dpi_audit_*.tmp /root/hardcore_dpi_audit_*.tmp 2>/dev/null || true
    exit "$rc"
}
trap cleanup ERR EXIT INT TERM

python3 - "$@" << 'PY_AUDIT'
# -*- coding: utf-8 -*-
from __future__ import annotations

import argparse
import base64
import glob
import hashlib
import http.client
import ipaddress
import json
import os
import re
import secrets
import shutil
import socket
import sqlite3
import ssl
import stat
import struct
import subprocess
import sys
import time
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Set, Tuple

G = "\033[0;32m"
C = "\033[0;36m"
Y = "\033[1;33m"
R = "\033[0;31m"
D = "\033[0;90m"
B = "\033[1m"
N = "\033[0m"

DDNS_SFX = (
    "duckdns.org",
    "no-ip.org",
    "no-ip.com",
    "ddns.net",
    "hopto.org",
    "zapto.org",
    "dynu.net",
    "ydns.eu",
    "dedyn.io",
    "nip.io",
    "sslip.io",
)
VPN_KWS = (
    "mihomo",
    "singbox",
    "sing-box",
    "happ://",
    "incy://",
    "vless",
    "vmess",
    "trojan",
    "hysteria",
    "reality",
    "xhttp",
    "xray",
    "3x-ui",
    "amnezia",
    "wireguard",
    "xtls-rprx-vision",
    "mlkem768",
)
BANNERS = (
    "<center>nginx</center>",
    "openresty",
    "uvicorn",
    "fastapi",
    "adguard home",
    "dns request failed",
)
SKIP_ASSET_EXT = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif", ".ico", ".woff", ".woff2", ".ttf", ".eot", ".zip")
UA_FIREFOX_2026 = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:148.0) Gecko/20100101 Firefox/148.0"
PQ_COMPAT_FPS = {"chrome", "firefox", "safari", "ios", "edge"}


@dataclass
class Check:
    cid: str
    dom: str
    title: str
    sev: str
    st: str
    ev: str
    fix: str = ""
    view: str = ""
    pub_title: str = ""


@dataclass
class Cfg:
    mode: str
    ip: str
    p_dom: str
    steals: List[str] = field(default_factory=list)
    agh_dom: str = ""
    agh_cid: str = ""
    xhttp_p: str = ""
    panel_p: str = ""
    sub_p: str = ""
    p_port: int = 10443
    s_port: int = 55443
    x_port: int = 50443
    hy2_p: int = 0
    nawg_p: int = 0
    awg3_p: int = 0
    en_agh: bool = False
    en_nawg: bool = False
    r_ports: List[int] = field(default_factory=list)
    db: str = ""
    rl: bool = False
    to: float = 4.0
    pub_ip: str = ""
    net_topo: str = "single"
    node_dom: str = ""
    adm_loc_ip: str = ""
    vpn_loc_ip: str = ""
    vpn_pub_ip: str = ""
    x_ports: List[int] = field(default_factory=list)
    xhttp_paths: List[str] = field(default_factory=list)
    xui_bin: str = "/usr/local/x-ui/bin"


def read_text_safe(path: str) -> str:
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            return f.read()
    except Exception:
        return ""


def cmd(args: List[str], to: int = 10, env: Optional[Dict[str, str]] = None) -> Tuple[int, str, str]:
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=to, env=env)
        return p.returncode, p.stdout, p.stderr
    except Exception as e:
        return -1, "", str(e)


def sock_family(ip: str) -> socket.AddressFamily:
    try:
        if ipaddress.ip_address(ip.split("%", 1)[0]).version == 6:
            return socket.AF_INET6
    except Exception:
        pass
    return socket.AF_INET


def is_ip_literal(val: str) -> bool:
    try:
        ipaddress.ip_address(val.strip().strip("[]"))
        return True
    except Exception:
        return False


def parse_semver(ver_str: str) -> Optional[Tuple[int, int, int]]:
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", ver_str)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2)), int(m.group(3))


def mmh3_32_signed(data: bytes, seed: int = 0) -> int:
    c1 = 0xCC9E2D51
    c2 = 0x1B873593
    h1 = seed & 0xFFFFFFFF
    length = len(data)
    rounded_end = length & ~0x3
    for i in range(0, rounded_end, 4):
        k1 = struct.unpack_from("<I", data, i)[0]
        k1 = (k1 * c1) & 0xFFFFFFFF
        k1 = ((k1 << 15) | (k1 >> 17)) & 0xFFFFFFFF
        k1 = (k1 * c2) & 0xFFFFFFFF
        h1 ^= k1
        h1 = ((h1 << 13) | (h1 >> 19)) & 0xFFFFFFFF
        h1 = (h1 * 5 + 0xE6546B64) & 0xFFFFFFFF
    tail = length & 0x3
    k1 = 0
    if tail == 3:
        k1 ^= data[rounded_end + 2] << 16
    if tail >= 2:
        k1 ^= data[rounded_end + 1] << 8
    if tail >= 1:
        k1 ^= data[rounded_end]
        k1 = (k1 * c1) & 0xFFFFFFFF
        k1 = ((k1 << 15) | (k1 >> 17)) & 0xFFFFFFFF
        k1 = (k1 * c2) & 0xFFFFFFFF
        h1 ^= k1
    h1 ^= length
    h1 ^= h1 >> 16
    h1 = (h1 * 0x85EBCA6B) & 0xFFFFFFFF
    h1 ^= h1 >> 13
    h1 = (h1 * 0xC2B2AE35) & 0xFFFFFFFF
    h1 ^= h1 >> 16
    return -((h1 ^ 0xFFFFFFFF) + 1) if (h1 & 0x80000000) else h1


def tcp_open(ip: str, port: int, to: float = 1.0, fam: Optional[socket.AddressFamily] = None) -> Tuple[bool, bytes]:
    af = fam if fam is not None else sock_family(ip)
    s = socket.socket(af, socket.SOCK_STREAM)
    s.settimeout(to)
    try:
        s.connect((ip, port))
        s.settimeout(0.35)
        try:
            b = s.recv(256)
        except Exception:
            b = b""
        return True, b
    except Exception:
        return False, b""
    finally:
        s.close()


def udp_probe(
    ip: str,
    port: int,
    payload: bytes,
    to: float = 1.0,
    fam: Optional[socket.AddressFamily] = None,
) -> Tuple[str, bytes]:
    af = fam if fam is not None else sock_family(ip)
    s = socket.socket(af, socket.SOCK_DGRAM)
    s.settimeout(to)
    try:
        s.connect((ip, port))
        s.send(payload)
        resp = s.recv(2048)
        return "DATA", resp
    except socket.timeout:
        return "TIMEOUT", b""
    except ConnectionRefusedError:
        return "ICMP_UNREACH", b""
    except OSError:
        return "ERR", b""
    finally:
        s.close()


def raw_tcp(
    ip: str,
    port: int,
    payload: bytes,
    to: float = 2.8,
    fam: Optional[socket.AddressFamily] = None,
) -> Tuple[str, bytes, float]:
    t0 = time.monotonic()
    last_rx_t = t0
    af = fam if fam is not None else sock_family(ip)
    s = socket.socket(af, socket.SOCK_STREAM)
    s.settimeout(to)
    try:
        s.connect((ip, port))
        if payload:
            s.sendall(payload)
        chunks: List[bytes] = []
        s.settimeout(min(to, 1.8))
        try:
            while True:
                buf = s.recv(4096)
                if not buf:
                    break
                last_rx_t = time.monotonic()
                if not chunks:
                    s.settimeout(min(to, 0.25))
                chunks.append(buf)
                if sum(len(x) for x in chunks) > 16384:
                    break
        except socket.timeout:
            if chunks:
                return "DATA", b"".join(chunks), (last_rx_t - t0) * 1000.0
            return "HANG_TIMEOUT", b"", (time.monotonic() - t0) * 1000.0
        except ConnectionResetError:
            return "TCP_RST", b"".join(chunks), (time.monotonic() - t0) * 1000.0
        raw = b"".join(chunks)
        ms = (time.monotonic() - t0) * 1000.0
        return ("DATA", raw, ms) if raw else ("EOF_SILENT", b"", ms)
    except ConnectionResetError:
        return "TCP_RST", b"", (time.monotonic() - t0) * 1000.0
    except socket.timeout:
        return "CONNECT_TIMEOUT", b"", (time.monotonic() - t0) * 1000.0
    except OSError as e:
        return f"ERR_{e.errno}", b"", (time.monotonic() - t0) * 1000.0
    finally:
        s.close()


def http_sni(
    ip: str,
    sni: str,
    meth: str,
    path: str,
    hdrs: Optional[Dict[str, str]] = None,
    body: Optional[bytes] = None,
    to: float = 4.0,
    force_http11: bool = False,
) -> Tuple[int, Dict[str, str], bytes, float, str]:
    cb = shutil.which("curl")
    rh = dict(hdrs or {})
    if "User-Agent" not in rh:
        rh["User-Agent"] = UA_FIREFOX_2026
    if cb:
        res_ip = f"[{ip}]" if sock_family(ip) == socket.AF_INET6 else ip
        proto_flag = "--http1.1" if force_http11 else "--http2"
        c: List[str] = [
            cb,
            "-sS",
            "-i",
            "-k",
            proto_flag,
            "--connect-timeout",
            str(int(max(2.0, to))),
            "-m",
            str(int(to + 2)),
            "--resolve",
            f"{sni}:443:{res_ip}",
            "-X",
            meth,
            "-w",
            "\n__META__%{http_code}|%{time_appconnect}|%{http_version}",
        ]
        if not any(k.lower() == "expect" for k in rh):
            c.extend(["-H", "Expect:"])
        for k, v in rh.items():
            c.extend(["-H", f"{k}:" if v == "" else f"{k}: {v}"])
        if body is not None:
            c.extend(["--data-binary", "@-"])
        c.append(f"https://{sni}{path}")
        try:
            p = subprocess.run(c, input=body, capture_output=True, timeout=int(to + 5))
        except Exception as e:
            raise RuntimeError(str(e))
        out = p.stdout
        mk = b"\n__META__"
        if mk in out:
            hp, mp = out.rsplit(mk, 1)
            mv = mp.decode("utf-8", "replace").strip().split("|")
            st = int(mv[0]) if mv[0].isdigit() else 0
            rtt = float(mv[1]) * 1000.0 if len(mv) > 1 and mv[1] else 0.0
            ver = f"HTTP/{mv[2]}" if len(mv) > 2 else ("HTTP/1.1" if force_http11 else "HTTP/2")
            while True:
                sep = b"\r\n\r\n" if b"\r\n\r\n" in hp else (b"\n\n" if b"\n\n" in hp else b"")
                if not sep:
                    hr, rb = hp, b""
                    break
                hr, rb = hp.split(sep, 1)
                first_ln = hr.decode("utf-8", "replace").splitlines()[0] if hr else ""
                if re.match(r"^HTTP/[\d.]+\s+1\d\d\b", first_ln) and rb.startswith(b"HTTP/"):
                    hp = rb
                    continue
                break
            res_h: Dict[str, str] = {}
            for ln in hr.decode("utf-8", "replace").splitlines()[1:]:
                if ":" in ln:
                    k, v = ln.split(":", 1)
                    res_h[k.strip().lower()] = v.strip()
            if st == 0 and p.returncode != 0:
                err_txt = p.stderr.decode("utf-8", "replace").strip() or f"curl_rc_{p.returncode}"
                raise RuntimeError(err_txt)
            return st, res_h, rb, rtt, ver
        err_txt = p.stderr.decode("utf-8", "replace").strip() or f"curl_rc_{p.returncode}"
        raise RuntimeError(err_txt)

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.set_alpn_protocols(["http/1.1"])

    class SC(http.client.HTTPSConnection):
        def connect(self) -> None:
            raw_s = socket.create_connection((ip, self.port), self.timeout)
            self.sock = ctx.wrap_socket(raw_s, server_hostname=sni)

    t0 = time.monotonic()
    cn = SC(sni, port=443, timeout=to)
    try:
        cn.request(meth, path, body=body, headers=rh)
        r = cn.getresponse()
        return r.status, {k.lower(): v for k, v in r.getheaders()}, r.read(), (time.monotonic() - t0) * 1000.0, "HTTP/1.1"
    finally:
        cn.close()


def _gen_mlkem768_ek() -> bytes:
    buf = bytearray(1152)
    idx = 0
    for _ in range(384):
        a = secrets.randbelow(3329)
        b = secrets.randbelow(3329)
        buf[idx] = a & 0xFF
        buf[idx + 1] = ((a >> 8) & 0x0F) | ((b & 0x0F) << 4)
        buf[idx + 2] = (b >> 4) & 0xFF
        idx += 3
    return bytes(buf) + secrets.token_bytes(32)


def raw_hello(
    sni: Optional[str],
    rver: int = 0x0301,
    cver: int = 0x0303,
    t13: bool = True,
    weak: bool = False,
    corrupt: bool = False,
    pq_mode: str = "mlkem",
    grease_ech: bool = False,
) -> bytes:
    rnd = secrets.token_bytes(32)
    sid = secrets.token_bytes(32) if t13 else b""
    cids = [0x0005, 0x000A, 0x002F, 0x0035] if weak else [0x1301, 0x1302, 0x1303, 0xC02B, 0xC02F]
    craw = b"".join(struct.pack(">H", c) for c in cids)
    exts: List[bytes] = []
    if grease_ech:
        exts.append(struct.pack(">HH", 0x0A0A, 0))
    if sni:
        sb = sni.encode("ascii")
        ent = struct.pack(">BH", 0, len(sb)) + sb
        sl = struct.pack(">H", len(ent)) + ent
        exts.append(struct.pack(">HH", 0, len(sl)) + sl)
    al = b"".join(struct.pack(">B", len(a)) + a for a in (b"h2", b"http/1.1"))
    ab = struct.pack(">H", len(al)) + al
    exts.append(struct.pack(">HH", 0x0010, len(ab)) + ab)
    if pq_mode == "mlkem":
        gr = struct.pack(">5H", 0x11EC, 0x001D, 0x0017, 0x0018, 0x0019)
    elif pq_mode == "kyber_draft":
        gr = struct.pack(">5H", 0x6399, 0x001D, 0x0017, 0x0018, 0x0019)
    else:
        gr = struct.pack(">4H", 0x001D, 0x0017, 0x0018, 0x0019)
    exts.append(struct.pack(">HHH", 0x000A, len(gr) + 2, len(gr)) + gr)
    exts.append(struct.pack(">HHBB", 0x000B, 2, 1, 0))
    sg = struct.pack(">9H", 0x0403, 0x0503, 0x0603, 0x0804, 0x0805, 0x0806, 0x0401, 0x0501, 0x0601)
    exts.append(struct.pack(">HHH", 0x000D, len(sg) + 2, len(sg)) + sg)
    if t13:
        sv = struct.pack(">HH", 0x0304, 0x0303)
        exts.append(struct.pack(">HHB", 0x002B, len(sv) + 1, len(sv)) + sv)
        if pq_mode == "mlkem":
            ks_pq = struct.pack(">HH", 0x11EC, 1216) + _gen_mlkem768_ek() + secrets.token_bytes(32)
            ks_cl = struct.pack(">HH", 0x001D, 32) + secrets.token_bytes(32)
            ks = ks_pq + ks_cl
        elif pq_mode == "kyber_draft":
            ks = struct.pack(">HH", 0x6399, 1216) + secrets.token_bytes(32) + _gen_mlkem768_ek()
        else:
            ks = struct.pack(">HH", 0x001D, 32) + secrets.token_bytes(32)
        exts.append(struct.pack(">HHH", 0x0033, len(ks) + 2, len(ks)) + ks)
        exts.append(struct.pack(">HHBB", 0x002D, 2, 1, 1))
    if grease_ech:
        ech_body = (
            struct.pack(">BHHB", 0, 0x0001, 0x0001, 0)
            + struct.pack(">H", 32)
            + secrets.token_bytes(32)
            + struct.pack(">H", 160)
            + secrets.token_bytes(160)
        )
        exts.append(struct.pack(">HH", 0xFE0D, len(ech_body)) + ech_body)
    if corrupt:
        exts.append(struct.pack(">HH", 0xFFFE, 48) + secrets.token_bytes(16))
    er = b"".join(exts)
    bd = (
        struct.pack(">H", cver)
        + rnd
        + struct.pack(">B", len(sid))
        + sid
        + struct.pack(">H", len(craw))
        + craw
        + b"\x01\x00"
        + struct.pack(">H", len(er))
        + er
    )
    hs = b"\x01" + struct.pack(">I", len(bd))[1:] + bd
    return struct.pack(">BHH", 0x16, rver, len(hs)) + hs


HRR_RANDOM = bytes.fromhex("cf21ad74e59a6111be1d8c021e65b891c2a211167abb8c5e079e09e2c8a8339c")


def parse_server_hello_meta(raw: bytes) -> Dict[str, str]:
    meta: Dict[str, str] = {}
    if len(raw) < 44 or raw[0] != 0x16 or raw[5] != 0x02:
        return meta
    try:
        if raw[11:43] == HRR_RANDOM:
            meta["is_hrr"] = "1"
        hs_len = int.from_bytes(raw[6:9], "big")
        end = min(len(raw), 9 + hs_len)
        pos = 9 + 2 + 32
        if pos >= end:
            return meta
        sid_len = raw[pos]
        pos += 1 + sid_len
        if pos + 3 > end:
            return meta
        cipher = struct.unpack_from(">H", raw, pos)[0]
        meta["cipher_hex"] = f"0x{cipher:04x}"
        pos += 3
        if pos + 2 > end:
            return meta
        exts_len = struct.unpack_from(">H", raw, pos)[0]
        pos += 2
        ext_end = min(end, pos + exts_len)
        ext_ids: List[str] = []
        while pos + 4 <= ext_end:
            eid, elen = struct.unpack_from(">HH", raw, pos)
            pos += 4
            ebody = raw[pos : pos + elen]
            ext_ids.append(f"{eid:04x}")
            if eid == 0x0033 and len(ebody) >= 2:
                grp = struct.unpack_from(">H", ebody, 0)[0]
                g_map = {
                    0x11EC: "X25519MLKEM768",
                    0x001D: "X25519",
                    0x6399: "X25519Kyber768Draft00",
                    0x0017: "P-256",
                }
                meta["key_share"] = g_map.get(grp, f"0x{grp:04x}")
            elif eid == 0x002B and len(ebody) == 2:
                sv = struct.unpack_from(">H", ebody, 0)[0]
                meta["tls_ver"] = f"0x{sv:04x}"
            pos += elen
        if ext_ids:
            meta["exts"] = "-".join(ext_ids)
    except Exception:
        pass
    return meta


def tls_probe_raw(
    ip: str,
    payload: bytes,
    to: float = 2.8,
    fam: Optional[socket.AddressFamily] = None,
) -> Tuple[str, float, int, Dict[str, str]]:
    st, d, ms = raw_tcp(ip, 443, payload, to, fam=fam)
    if st != "DATA":
        return st, ms, 0, {}
    if len(d) >= 7 and d[0] == 0x15:
        return f"TLS_ALERT_{d[6]}", ms, len(d), {}
    if len(d) >= 6 and d[0] == 0x16 and d[5] == 0x02:
        return "SERVER_HELLO", ms, len(d), parse_server_hello_meta(d)
    return f"RAW_{d[:4].hex()}", ms, len(d), {}


def tls_details(ip: str, sni: str, ver: str, to: float = 4.0) -> Tuple[bool, str, List[str], Optional[int]]:
    ctx = ssl.create_default_context()
    ctx.check_hostname = True
    if ver == "1.2":
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    elif ver == "1.3":
        ctx.minimum_version = ssl.TLSVersion.TLSv1_3
        ctx.maximum_version = ssl.TLSVersion.TLSv1_3
    ctx.set_alpn_protocols(["h2", "http/1.1"])
    try:
        with socket.create_connection((ip, 443), to) as r:
            with ctx.wrap_socket(r, server_hostname=sni) as ss:
                cert: Dict[str, Any] = ss.getpeercert() or {}
                sans: List[str] = []
                san_raw = cert.get("subjectAltName", ())
                if isinstance(san_raw, tuple):
                    for e in san_raw:
                        if isinstance(e, tuple) and len(e) == 2 and e[0] == "DNS":
                            sans.append(str(e[1]))
                age: Optional[int] = None
                nb = cert.get("notBefore")
                if isinstance(nb, str):
                    try:
                        nb_dt = datetime.strptime(nb, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=timezone.utc)
                        age = (datetime.now(timezone.utc) - nb_dt).days
                    except Exception:
                        pass
                return True, str(ss.selected_alpn_protocol() or "none"), sans, age
    except ssl.SSLCertVerificationError as e:
        return False, f"CERT_ERR:{e.verify_message}", [], None
    except Exception as e:
        return False, type(e).__name__, [], None


def sclient_fingerprint(ip: str, sni: str) -> Dict[str, str]:
    info: Dict[str, str] = {}
    target_ep = f"[{ip}]:443" if sock_family(ip) == socket.AF_INET6 else f"{ip}:443"
    if shutil.which("openssl"):
        try:
            p = subprocess.run(
                ["openssl", "s_client", "-connect", target_ep, "-servername", sni, "-tls1_3", "-alpn", "h2"],
                input=b"",
                capture_output=True,
                timeout=4,
            )
            out = (p.stdout + p.stderr).decode("utf-8", "ignore")
            for cm in re.finditer(r"^\s*(?:New,\s+TLSv[\d.]+,\s+Cipher\s+is|Cipher\s*:)\s*([^\s(,]+)", out, re.M):
                cv = cm.group(1).strip()
                if cv not in ("0000", "(NONE)"):
                    info["cipher"] = cv
                    break
            for key, pat in (
                ("temp_key", r"^\s*Server Temp Key:\s*(.+)$"),
                ("alpn", r"^\s*ALPN protocol:\s*(\S+)"),
                ("early", r"^\s*Max Early Data:\s*(\d+)"),
            ):
                m = re.search(pat, out, re.M)
                if m:
                    info[key] = m.group(1).strip()
            info["early_data"] = "YES" if ("Early data was accepted" in out or int(info.get("early", "0")) > 0) else "NO"
        except Exception:
            pass
    st_pq, _, _, sh_meta = tls_probe_raw(ip, raw_hello(sni, t13=True, pq_mode="mlkem"), 3.0)
    info["raw_pq_status"] = st_pq
    if st_pq == "SERVER_HELLO":
        if "key_share" in sh_meta:
            info["pq_key_share"] = sh_meta["key_share"]
        if "exts" in sh_meta:
            info["sh_exts"] = sh_meta["exts"]
        if "cipher_hex" in sh_meta:
            info["sh_cipher"] = sh_meta["cipher_hex"]
    return info


def dns_wire(qn: str = "example.com", qtype: int = 1) -> bytes:
    lb = b"".join(bytes([len(p)]) + p.encode("ascii") for p in qn.split(".")) + b"\x00"
    return secrets.token_bytes(2) + b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" + lb + struct.pack(">HH", qtype, 1)


def parse_h_spec(val: Any) -> Tuple[Optional[int], Optional[int]]:
    if val is None or isinstance(val, bool):
        return None, None
    s = str(val).strip()
    if not s:
        return None, None
    if re.fullmatch(r"\d+", s):
        iv = int(s)
        return iv, iv
    m = re.fullmatch(r"(\d+)\s*-\s*(\d+)", s)
    if m:
        return int(m.group(1)), int(m.group(2))
    return None, None


def validate_awg_params(
    nm: str,
    s1: int,
    s2: int,
    s3: int,
    s4: int,
    jc: int,
    hs_raw: List[Any],
    mtu: int,
    has_i1: bool,
    i_vals: List[str],
    hpk_val: str,
) -> Check:
    errs: List[str] = []
    warns: List[str] = []
    has_hpk = bool(hpk_val)

    if s1 + 56 == s2:
        errs.append(f"КОЛЛИЗИЯ S1+56==S2 ({s1}+56={s2})")
    if s1 + 148 == s2 + 92:
        errs.append(f"КОЛЛИЗИЯ длины init/response ({s1}+148=={s2}+92)")
    if s1 > 64 or s2 > 64 or s3 > 64 or s4 > 32:
        warns.append(f"выход за AWG 2.0 лимиты (S1..S3<=64, S4<=32): S={s1}/{s2}/{s3}/{s4}")
    if has_hpk:
        try:
            if len(base64.b64decode(hpk_val.encode("ascii"), validate=True)) != 32:
                errs.append("HeaderProtectionKey не равен 32 байтам")
        except Exception:
            errs.append("невалидный base64 в HeaderProtectionKey")
        if min(s1, s2, s3, s4) < 12:
            errs.append(f"HeaderProtectionKey при S<12 (нужно >=12 для ChaCha20 nonce: {s1}/{s2}/{s3}/{s4})")

    ranges: List[Tuple[int, int]] = []
    for idx, hr in enumerate(hs_raw, 1):
        lo, hi = parse_h_spec(hr)
        if lo is None or hi is None or lo > hi or lo <= 4 or hi > 4294967295:
            errs.append(f"невалидный H{idx}={hr!r}")
        else:
            ranges.append((lo, hi))
    if len(ranges) == 4:
        for i in range(4):
            for j in range(i + 1, 4):
                a_lo, a_hi = ranges[i]
                b_lo, b_hi = ranges[j]
                if max(a_lo, b_lo) <= min(a_hi, b_hi):
                    errs.append(f"пересечение интервалов H{i+1}[{a_lo}-{a_hi}] и H{j+1}[{b_lo}-{b_hi}]")

    if mtu > 1380 or mtu <= 0:
        errs.append(f"MTU={mtu}")
    if jc < 2:
        warns.append(f"низкий Jc={jc}")
    if not has_i1:
        warns.append("отсутствует CPS-сигнатура I1 (риск DPI)")
    else:
        for idx_i, iv in enumerate(i_vals, 1):
            if iv and not re.search(r"<(?:b\s+0x[0-9a-fA-F]+|c|r\s+\d+|rc\s+\d+|rd\s+\d+|t)>", iv):
                errs.append(f"синтаксическая ошибка CPS-тегов в I{idx_i}")

    h_desc = ",".join(str(x) for x in hs_raw)
    i_desc = f"I1={'OK' if has_i1 else 'NO'}"
    if errs:
        return Check(
            f"L2-{nm}",
            "L2. AmneziaWG 2.0/3.1 & ТСПУ-матрица",
            f"Параметры {nm}",
            "CRITICAL",
            "FAIL",
            f"Ошибки: {errs}" + (f"; предупреждения: {warns}" if warns else ""),
            "Исправьте коллизии S1..S4/H1..H4 и CPS-теги AmneziaWG",
            pub_title=f"Матрица параметров AmneziaWG ({nm})",
        )
    if warns:
        return Check(
            f"L2-{nm}",
            "L2. AmneziaWG 2.0/3.1 & ТСПУ-матрица",
            f"Параметры {nm}",
            "MEDIUM",
            "WARN",
            f"S={s1}/{s2}/{s3}/{s4}, Jc={jc}, MTU={mtu}, H=[{h_desc}], {i_desc}; замечания: {warns}",
            "Приведите параметры к AWG 2.0/3.1 (S1-S3<=64, S4<=32, CPS I1)",
            pub_title=f"Матрица параметров AmneziaWG ({nm})",
        )
    return Check(
        f"L2-{nm}",
        "L2. AmneziaWG 2.0/3.1 & ТСПУ-матрица",
        f"Параметры {nm}",
        "INFO",
        "PASS",
        f"S={s1}/{s2}/{s3}/{s4}, Jc={jc}, MTU={mtu}, H=[{h_desc}], {i_desc}, HPK={'ON' if has_hpk else 'OFF'} (без коллизий).",
        pub_title=f"Матрица параметров AmneziaWG ({nm})",
    )


def discover(args: argparse.Namespace) -> Cfg:
    xui_db_dir_env = "/etc/x-ui"
    xui_bin_dir_env = "/usr/local/x-ui/bin"
    if os.path.isfile("/etc/default/x-ui"):
        for dln in read_text_safe("/etc/default/x-ui").splitlines():
            md = re.match(r"^\s*XUI_(DB|BIN)_FOLDER\s*=\s*(.+?)\s*$", dln)
            if md:
                dv = md.group(2).strip().strip('"').strip("'")
                if dv and md.group(1) == "DB":
                    xui_db_dir_env = dv
                elif dv and md.group(1) == "BIN":
                    xui_bin_dir_env = dv
    db_cands = list(dict.fromkeys([os.path.join(xui_db_dir_env, "x-ui.db"), "/etc/x-ui/x-ui.db", "/usr/local/x-ui/bin/x-ui.db", "/etc/x-ui/db/x-ui.db"]))
    has_loc = os.path.exists("/etc/myprivatecloud/config.json") or any(os.path.exists(c) for c in db_cands)
    mode = ("local" if has_loc else "remote") if args.mode == "auto" else args.mode
    env_m: Dict[str, str] = {}
    cfg_j: Dict[str, Any] = {}
    if mode == "local":
        if os.path.exists("/etc/myprivatecloud/config.env"):
            for ln in read_text_safe("/etc/myprivatecloud/config.env").splitlines():
                m = re.match(r'^\s*([A-Z0-9_]+)\s*=\s*"?([^"\n\r]*)"?\s*$', ln)
                if m:
                    env_m[m.group(1)] = m.group(2).strip()
        if os.path.exists("/etc/myprivatecloud/config.json"):
            try:
                with open("/etc/myprivatecloud/config.json", "r", encoding="utf-8") as f:
                    loaded = json.load(f)
                if isinstance(loaded, dict):
                    cfg_j = loaded
            except Exception:
                pass

    t_arg = args.target.strip()
    t_is_ip = is_ip_literal(t_arg)
    net_topo = str(cfg_j.get("net_topology") or env_m.get("NET_TOPOLOGY") or "single").strip()
    p_dom = args.domain or ("" if t_is_ip else t_arg) or str(cfg_j.get("primary_domain") or env_m.get("PRIMARY_DOMAIN") or "")
    n_dom = str(cfg_j.get("node_domain") or env_m.get("NODE_DOMAIN") or p_dom).strip()
    a_dom = args.agh_domain or str(cfg_j.get("agh_domain") or env_m.get("AGH_DOMAIN") or "")
    a_cid = args.agh_client_id or str(env_m.get("AGH_CLIENT_ID") or "")
    adm_loc_ip = str(cfg_j.get("admin_local_ip") or env_m.get("ADMIN_LOCAL_IP") or "").strip()
    vpn_loc_ip = str(cfg_j.get("vpn_local_ip") or env_m.get("VPN_LOCAL_IP") or "").strip()
    vpn_pub_ip = str(cfg_j.get("vpn_public_ip") or env_m.get("VPN_PUBLIC_IP") or "").strip()
    ip = args.target_ip or (t_arg.strip("[]") if t_is_ip else "") or adm_loc_ip

    if mode == "remote" and not p_dom and not ip:
        if sys.stdin.isatty():
            v = input("Введите домен (FQDN) или IP целевого сервера: ").strip()
            if is_ip_literal(v):
                ip = v.strip("[]")
            else:
                p_dom = v
            if not args.steal_domain:
                args.steal_domain = input("Steal-REALITY домен (опц., Enter пропуск): ").strip()
            if not a_dom:
                a_dom = input("AdGuard DoH домен (опц., Enter пропуск): ").strip()
            if not args.xhttp_path:
                args.xhttp_path = input("xHTTP путь (опц., Enter пропуск): ").strip()
        else:
            print(f"{R}[X] Укажите цель: --target <DOMAIN_OR_IP>{N}", file=sys.stderr)
            sys.exit(1)

    if not ip and mode == "local":
        rc, out, _ = cmd(["ip", "-4", "route", "get", "1.1.1.1"], 3)
        ms = re.search(r"\bsrc\s+(\d+\.\d+\.\d+\.\d+)", out) if rc == 0 else None
        if ms:
            ip = ms.group(1)
    if not ip and p_dom:
        try:
            ip = socket.gethostbyname(p_dom)
        except Exception:
            pass
    ip = ip or "127.0.0.1"
    pub_ip = ""
    try:
        if not ipaddress.ip_address(ip.split("%", 1)[0]).is_private:
            pub_ip = ip
    except Exception:
        pass
    if mode == "local" and not pub_ip and shutil.which("curl"):
        for ep in ("https://icanhazip.com", "https://ifconfig.me"):
            rc_p, out_p, _ = cmd(["curl", "-s4", "--connect-timeout", "2", "-m", "3", ep], 4)
            cand_p = out_p.strip()
            if rc_p == 0 and is_ip_literal(cand_p):
                try:
                    if not ipaddress.ip_address(cand_p).is_private:
                        pub_ip = cand_p
                        break
                except Exception:
                    pass

    steals = [x.strip() for x in args.steal_domain.split(",") if x.strip()]
    r_ports: List[int] = []
    xp = args.xhttp_path or ""
    sp = args.sub_path or str(cfg_j.get("sub_path") or env_m.get("SUB_PATH") or "")
    pp = str(cfg_j.get("panel_path") or env_m.get("PANEL_PATH") or "")
    _pp_raw = str(cfg_j.get("panel_port") or env_m.get("PANEL_PORT") or "10443").strip()
    _sp_raw = str(cfg_j.get("sub_port") or env_m.get("SUB_PORT") or "55443").strip()
    p_port = int(_pp_raw) if _pp_raw.isdigit() else 10443
    s_port = int(_sp_raw) if _sp_raw.isdigit() else 55443
    x_port = 50443
    x_ports: List[int] = []
    xhttp_paths: List[str] = [args.xhttp_path] if args.xhttp_path else []
    x_matched = False
    hy2_p = args.hy2_port
    awg3_p = 0
    nawg_p = 0
    db_p = ""
    en_nawg = False
    en_agh = bool(a_dom)

    if mode == "local":
        for cand in db_cands:
            if os.path.exists(cand):
                db_p = cand
                break
        if db_p:
            try:
                cn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=3.0)
                for k, v in cn.execute("SELECT key, value FROM settings WHERE key IN ('webPort','subPort','webBasePath','subPath')"):
                    if k == "webPort" and str(v).isdigit():
                        p_port = int(v)
                    elif k == "subPort" and str(v).isdigit():
                        s_port = int(v)
                    elif k == "webBasePath" and v:
                        pp = str(v)
                    elif k == "subPath" and v and not sp:
                        sp = str(v)
                ib_cols = {r[1] for r in cn.execute("PRAGMA table_info(inbounds)")}
                nc_parts: List[str] = []
                nc_params: List[str] = []
                if "node_id" in ib_cols:
                    nc_parts.append("(node_id IS NULL OR node_id = 0)")
                if "origin_node_guid" in ib_cols:
                    pg_r = cn.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
                    pg_v = str(pg_r[0]).strip() if pg_r and pg_r[0] else ""
                    if pg_v:
                        nc_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                        nc_params.append(pg_v)
                    else:
                        nc_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
                nc_sql = (" AND " + " AND ".join(nc_parts)) if nc_parts else ""
                for pr, port, st_raw, tag in cn.execute(
                    f"SELECT protocol, port, stream_settings, tag FROM inbounds WHERE enable=1{nc_sql}",
                    nc_params,
                ):
                    st = json.loads(st_raw) if st_raw else {}
                    if pr == "vless" and "xhttpSettings" in st:
                        x_ports.append(int(port))
                        p_cand = str(st["xhttpSettings"].get("path", "")).strip()
                        if p_cand and p_cand not in xhttp_paths:
                            xhttp_paths.append(p_cand)
                        if (not x_matched and not args.xhttp_path) or (args.xhttp_path and p_cand.strip("/") == args.xhttp_path.strip("/")):
                            x_port = int(port)
                            xp = xp or p_cand
                            x_matched = True
                    if pr == "vless" and "realitySettings" in st:
                        r_ports.append(int(port))
                        rs_d = st["realitySettings"]
                        if "steal" in str(tag).lower() or str(rs_d.get("dest", rs_d.get("target", ""))).strip() == "127.0.0.1:9443":
                            for sn in rs_d.get("serverNames", []):
                                if sn and str(sn) not in steals:
                                    steals.append(str(sn))
                    if pr == "hysteria" and hy2_p == 0:
                        hy2_p = int(port)
                    if pr == "amneziawg":
                        awg3_p = int(port)
                cn.close()
            except Exception:
                pass
        en_nawg = os.path.exists("/etc/amnezia/amneziawg/awg0.conf")
        if en_nawg:
            mp = re.search(r"^\s*ListenPort\s*=\s*(\d+)", read_text_safe("/etc/amnezia/amneziawg/awg0.conf"), re.M)
            if mp:
                nawg_p = int(mp.group(1))
        en_agh = os.path.exists("/opt/AdGuardHome/AdGuardHome.yaml") and os.path.exists("/etc/nginx/conf.d/03-adguard.conf")
        if en_agh and not a_dom:
            _m_ad = re.search(r"server_name\s+([^;\s_]+);", read_text_safe("/etc/nginx/conf.d/03-adguard.conf"))
            if _m_ad:
                a_dom = _m_ad.group(1).strip().lower()

    if args.awg_ports:
        ap = [int(x.strip()) for x in args.awg_ports.split(",") if x.strip().isdigit()]
        if ap:
            nawg_p = ap[0]
            if len(ap) > 1:
                awg3_p = ap[1]

    return Cfg(
        mode=mode,
        ip=ip,
        p_dom=p_dom,
        steals=steals,
        agh_dom=a_dom,
        agh_cid=a_cid,
        xhttp_p=xp,
        panel_p=pp,
        sub_p=sp,
        p_port=p_port,
        s_port=s_port,
        x_port=x_port,
        hy2_p=hy2_p,
        nawg_p=nawg_p,
        awg3_p=awg3_p,
        en_agh=en_agh,
        en_nawg=en_nawg,
        r_ports=sorted(set(r_ports)),
        db=db_p,
        rl=bool(args.test_ratelimit),
        to=4.0,
        pub_ip=str(cfg_j.get("admin_public_ip") or env_m.get("ADMIN_PUBLIC_IP") or pub_ip),
        net_topo=net_topo,
        node_dom=n_dom,
        adm_loc_ip=adm_loc_ip,
        vpn_loc_ip=vpn_loc_ip,
        vpn_pub_ip=vpn_pub_ip,
        x_ports=sorted(set(x_ports)),
        xhttp_paths=[p for p in dict.fromkeys(xhttp_paths) if p],
        xui_bin=xui_bin_dir_env,
    )


def run_remote_checks(cfg: Cfg) -> List[Check]:
    items: List[Check] = []
    fp_main: Dict[str, str] = {}
    adm_ip = cfg.ip
    vpn_ip = cfg.vpn_pub_ip or cfg.vpn_loc_ip or cfg.ip
    node_dom = cfg.node_dom or cfg.p_dom
    is_dual_iso = (cfg.net_topo == "dual_iso" and bool(vpn_ip) and vpn_ip != adm_ip)
    node_ip = vpn_ip if is_dual_iso else adm_ip
    doh_dom = node_dom if is_dual_iso else cfg.agh_dom
    doh_ip = node_ip if is_dual_iso else adm_ip
    chk_ips = [adm_ip, node_ip] if is_dual_iso else [adm_ip]

    ports = sorted(
        set(
            [
                21, 22, 23, 25, 53, 80, 443, 1080, 3000, 3128, 5201,
                8080, 8088, 8443, 9443, 10443, 11111, 20443, 45443, 46443,
                50443, 55443, 62789, 65140, cfg.p_port, cfg.s_port, cfg.x_port,
            ]
            + cfg.r_ports
            + cfg.x_ports
        )
    )
    intl = {
        53, 1080, 3000, 3128, 5201, 8080, 8088, 8443, 9443, 11111, 20443, 45443,
        46443, 50443, 55443, 62789, 65140, cfg.p_port, cfg.s_port, cfg.x_port,
    } | set(cfg.r_ports) | set(cfg.x_ports)
    op_list: List[str] = []
    exp_int: List[str] = []
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        for p in ports:
            if p <= 0:
                continue
            ok, ban = tcp_open(tip, p, 0.85)
            if ok:
                bs = ban.decode("ascii", "ignore").strip().splitlines()[0][:32] if ban else ""
                op_list.append(f"{pfx}{p}({bs})" if bs else f"{pfx}{p}")
                if p in intl:
                    exp_int.append(f"{pfx}{p}")
    items.append(
        Check(
            "R1-01",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Изоляция внутренних TCP-портов",
            "CRITICAL",
            "FAIL" if exp_int else "PASS",
            f"Открыты внутренние: {exp_int} (все: {', '.join(op_list)})"
            if exp_int
            else f"Открыты только штатные порты: {', '.join(op_list) or 'нет'}",
            "Закройте внутренние порты в UFW и bind на 127.0.0.1",
            f"Внешние порты: {', '.join(op_list)}",
            "Изоляция внутренних TCP-портов",
        )
    )

    pl: List[str] = []
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        for pp in (80, 443):
            _, resp_c, _ = raw_tcp(tip, pp, b"CONNECT 1.1.1.1:443 HTTP/1.1\r\nHost: 1.1.1.1:443\r\n\r\n", 1.8)
            if b"200 Connection established" in resp_c:
                pl.append(f"{pfx}{pp}")
    items.append(
        Check(
            "R1-02",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Защита от Open HTTP/CONNECT Proxy",
            "CRITICAL",
            "FAIL" if pl else "PASS",
            f"Уязвимы порты: {', '.join(pl)}" if pl else "CONNECT-проксирование на 80/443 отклонено.",
            pub_title="Защита от Open HTTP/CONNECT Proxy",
        )
    )

    drop_ok = True
    drop_evs: List[str] = []
    p80_dom_bad: List[str] = []
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        st_i, d_i, _ = raw_tcp(tip, 80, f"GET / HTTP/1.1\r\nHost: {tip}\r\nConnection: close\r\n\r\n".encode("ascii"), 2.0)
        st_f, d_f, _ = raw_tcp(tip, 80, b"GET / HTTP/1.1\r\nHost: evil-scanner.invalid\r\nConnection: close\r\n\r\n", 2.0)
        if not (st_i in ("EOF_SILENT", "TCP_RST") and not d_i and st_f in ("EOF_SILENT", "TCP_RST") and not d_f):
            drop_ok = False
        drop_evs.append(f"{pfx}IP={st_i}/Fake={st_f}")
    st_i = ",".join(drop_evs)
    st_f = "OK" if drop_ok else "LEAK"
    p80_targets = [(adm_ip, cfg.p_dom)] + ([(node_ip, node_dom)] if (is_dual_iso and node_dom) else [])
    for tip, tdom in p80_targets:
        if not tdom:
            continue
        _, d80, _ = raw_tcp(tip, 80, f"GET / HTTP/1.1\r\nHost: {tdom}\r\nConnection: close\r\n\r\n".encode("ascii"), 2.0)
        h80 = d80.decode("utf-8", "ignore").splitlines()[0] if d80 else "NO_DATA"
        if "301" not in h80 or re.search(rb"Server:\s*nginx/\d", d80, re.I):
            p80_dom_bad.append(f"{tdom}:{h80}")
    items.append(
        Check(
            "R1-03",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Порт 80/tcp (IP/Fake-Host 444 Drop & Redirect)",
            "MEDIUM",
            "PASS" if (drop_ok and not p80_dom_bad) else "WARN",
            f"IP={st_i}, FakeHost={st_f}, MainHost={p80_dom_bad or '301 OK'}",
            "Настройте return 444 для _ и 301 для PRIMARY_DOMAIN",
            pub_title="Порт 80/tcp (Drop без Host и 301 Redirect)",
        )
    )

    ptr_parts: List[str] = []
    for _lbl, _pip in ([("IP1", cfg.pub_ip or cfg.ip)] + ([("IP2", cfg.vpn_pub_ip or cfg.vpn_loc_ip)] if is_dual_iso else [])):
        try:
            _is_p = ipaddress.ip_address(_pip.split("%", 1)[0]).is_private
            _pv = "PRIVATE_NAT" if _is_p else socket.gethostbyaddr(_pip)[0]
        except Exception:
            _pv = "NXDOMAIN"
        ptr_parts.append(f"{_lbl}={_pv}" if is_dual_iso else _pv)
    ptr = ", ".join(ptr_parts)
    _all_doms_r104 = list(dict.fromkeys([d for d in [cfg.p_dom, cfg.node_dom, cfg.agh_dom] + cfg.steals if d]))
    ddns = [d for d in _all_doms_r104 if any(d.lower() == x or d.lower().endswith("." + x) for x in DDNS_SFX)]
    items.append(
        Check(
            "R1-04",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Репутация домена и PTR",
            "LOW",
            "WARN" if ddns else "PASS",
            f"DDNS={ddns}; PTR={ptr}" if ddns else f"Собственный домен 2+ уровня; PTR={ptr}",
            pub_title="Репутация домена и PTR-запись",
        )
    )

    aaaa_ips: List[str] = []
    if cfg.p_dom:
        for d in list(dict.fromkeys([x for x in [cfg.p_dom, cfg.node_dom, cfg.agh_dom] + cfg.steals if x])):
            try:
                for fam, _, _, _, sa in socket.getaddrinfo(d, None, socket.AF_INET6):
                    addr6 = str(sa[0]).split("%", 1)[0]
                    if fam == socket.AF_INET6 and addr6 not in aaaa_ips:
                        aaaa_ips.append(addr6)
            except Exception:
                pass
    v6_intl: List[str] = []
    v6_all: List[int] = []
    v6_tls_leak: List[str] = []
    for v6a in aaaa_ips[:4]:
        for vp in sorted(set([22, 53, 80, 443, 3000, 8080, 8088, 8443, 9443, 10443, 11111, 20443, 45443, 46443, 50443, 55443, 62789, cfg.p_port, cfg.s_port, cfg.x_port] + cfg.r_ports + cfg.x_ports)):
            if vp <= 0:
                continue
            if tcp_open(v6a, vp, 0.85, socket.AF_INET6)[0]:
                v6_all.append(vp)
                if vp not in (80, 443):
                    v6_intl.append(f"[{v6a}]:{vp}")
                if vp == 443:
                    st_v6z, _, _, _ = tls_probe_raw(v6a, raw_hello(None, t13=True), 2.0, fam=socket.AF_INET6)
                    if st_v6z == "SERVER_HELLO":
                        v6_tls_leak.append(f"[{v6a}]:ZeroSNI")
        for u_lbl, u_p in (("Hy2", cfg.hy2_p), ("AWG0", cfg.nawg_p), ("AWG3", cfg.awg3_p)):
            if u_p > 0:
                u_st, _ = udp_probe(v6a, u_p, secrets.token_bytes(32), 0.7, fam=socket.AF_INET6)
                if u_st == "DATA" and u_lbl != "Hy2":
                    v6_intl.append(f"[{v6a}]:{u_p}/udp({u_lbl})")
    v6_bad = bool(v6_intl or v6_tls_leak)
    items.append(
        Check(
            "R1-05",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Изоляция IPv6 Dual-Stack (AAAA, порты и Zero-SNI)",
            "CRITICAL" if v6_bad else "INFO",
            "FAIL" if v6_bad else "PASS",
            f"IPv6-утечки: {v6_intl + v6_tls_leak}"
            if v6_bad
            else (
                f"AAAA={aaaa_ips[:2]}, открыты только {sorted(set(v6_all))}, IPv6 Zero-SNI отклонён"
                if aaaa_ips
                else "Записи AAAA отсутствуют, утечек по IPv6 нет."
            ),
            "Отключите AAAA или закройте IPv6 в ip6tables/UFW (IPV6=yes) и проверьте listen [::]:443" if v6_bad else "",
            pub_title="Изоляция IPv6 Dual-Stack (AAAA и Zero-SNI)",
        )
    )

    if cfg.p_dom:
        dom_ip = ""
        try:
            dom_ip = socket.gethostbyname(cfg.p_dom)
        except Exception:
            pass
        cmp_ip = cfg.pub_ip or cfg.ip
        try:
            cmp_priv = ipaddress.ip_address(cmp_ip.split("%", 1)[0]).is_private
        except Exception:
            cmp_priv = True
        is_cdn = bool(dom_ip and cmp_ip and not cmp_priv and dom_ip != cmp_ip)
        leaks_dns: List[str] = []
        if shutil.which("dig"):
            _, txt_out, _ = cmd(["dig", "+short", "TXT", cfg.p_dom, "@1.1.1.1"], 3)
            _, mx_out, _ = cmd(["dig", "+short", "MX", cfg.p_dom, "@1.1.1.1"], 3)
            if is_cdn and cmp_ip in txt_out:
                leaks_dns.append("SPF/TXT содержит origin IP")
            for mx_ln in mx_out.splitlines():
                mx_h = mx_ln.split()[-1].rstrip(".") if mx_ln.split() else ""
                if mx_h and mx_h != ".":
                    try:
                        mx_ip = socket.gethostbyname(mx_h)
                        if is_cdn and mx_ip == cmp_ip:
                            leaks_dns.append(f"MX {mx_h}->origin IP")
                    except Exception:
                        pass
            _, wc_out, _ = cmd(["dig", "+short", "A", f"{secrets.token_hex(5)}.{cfg.p_dom}", "@1.1.1.1"], 3)
            if is_cdn and not wc_out.strip():
                for sub in ("mail", "direct", "origin", "vpn", "panel", "admin"):
                    _, s_out, _ = cmd(["dig", "+short", "A", f"{sub}.{cfg.p_dom}", "@1.1.1.1"], 3)
                    if cmp_ip in s_out.splitlines():
                        leaks_dns.append(f"{sub}.->origin IP")
        items.append(
            Check(
                "R1-06",
                "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
                "DNS Origin Leak (MX / SPF / TXT / Поддомены)",
                "HIGH" if leaks_dns else "INFO",
                "FAIL" if leaks_dns else "PASS",
                f"Обнаружена утечка Origin IP: {leaks_dns}"
                if leaks_dns
                else (
                    "Проксируемый домен (CDN) не раскрывает Origin IP в MX/SPF/поддоменах."
                    if is_cdn
                    else "Прямой A-резолв без лишних MX/SPF утечек."
                ),
                "Удалите прямые A/SPF/MX записи с реальным IP при использовании CDN" if leaks_dns else "",
                pub_title="Защита DNS-метаданных (MX / SPF / Origin IP)",
            )
        )

    svc_leaks: List[str] = []
    h2c_leak = False
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        for svc_name, svc_p in (("xui-metrics", 11111), ("xray-api", 62789), ("mpc-core", 20443), ("agh-http", 3000)):
            if tcp_open(tip, svc_p, 0.7)[0]:
                svc_leaks.append(f"{pfx}{svc_name}:{svc_p}")
        h2c_resp = raw_tcp(tip, 80, b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n", 1.5)
        if h2c_resp[0] == "DATA" and h2c_resp[1].startswith(b"\x00"):
            h2c_leak = True
    items.append(
        Check(
            "R1-07",
            "R1. Периметр L3/L4 (Shodan/Censys/ZMap)",
            "Блокировка h2c на 80/tcp и изоляция сервисных портов API/метрик",
            "CRITICAL",
            "FAIL" if (svc_leaks or h2c_leak) else "PASS",
            f"Утечка: порты={svc_leaks}, h2c={h2c_leak}"
            if (svc_leaks or h2c_leak)
            else "Порты API/метрик/AGH недоступны снаружи, h2c на 80/tcp отклонён.",
            pub_title="Запрет cleartext h2c и изоляция сервисных портов",
        )
    )

    zs_l, bs_l, ips_l = [], [], []
    ok_sni = True
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        z_r, _, _, _ = tls_probe_raw(tip, raw_hello(None, t13=True, pq_mode="mlkem"), cfg.to)
        b_r, _, _, _ = tls_probe_raw(tip, raw_hello("censys-scan-2026.invalid", t13=True, pq_mode="mlkem"), cfg.to)
        i_r, _, _, _ = tls_probe_raw(tip, raw_hello(tip, t13=True, pq_mode="mlkem"), cfg.to)
        zs_l.append(f"{pfx}{z_r}")
        bs_l.append(f"{pfx}{b_r}")
        ips_l.append(f"{pfx}{i_r}")
        if any(x == "SERVER_HELLO" for x in (z_r, b_r, i_r)):
            ok_sni = False
    zs, bs, ips = ",".join(zs_l), ",".join(bs_l), ",".join(ips_l)
    items.append(
        Check(
            "R2-01",
            "R2. TLS Oracle (GFW / ТСПУ / Censys)",
            "Zero-SNI, IP-SNI и Random-SNI Shield (:443)",
            "CRITICAL",
            "PASS" if ok_sni else "FAIL",
            f"Отклонены: Zero-SNI={zs}, IP-SNI={ips}, Fake-SNI={bs}",
            "Включите ssl_reject_handshake on для default_server",
            "Сканер по IP/без SNI не получает X.509 сертификат"
            if ok_sni
            else "УТЕЧКА сертификата без валидного SNI!",
            "Zero-SNI, IP-SNI и Random-SNI Shield (:443)",
        )
    )

    if cfg.p_dom:
        old_evs: List[str] = []
        ok_old = True
        for tip, tdom in ([(adm_ip, cfg.p_dom)] + ([(node_ip, node_dom)] if (is_dual_iso and node_dom) else [])):
            t10, _, _, _ = tls_probe_raw(tip, raw_hello(tdom, 0x0301, 0x0301, False, False, pq_mode="none"), cfg.to)
            t11, _, _, _ = tls_probe_raw(tip, raw_hello(tdom, 0x0302, 0x0302, False, False, pq_mode="none"), cfg.to)
            wk, _, _, _ = tls_probe_raw(tip, raw_hello(tdom, 0x0301, 0x0303, False, True, pq_mode="none"), cfg.to)
            if any(x == "SERVER_HELLO" for x in (t10, t11, wk)):
                ok_old = False
            pfx = f"{tdom}:" if is_dual_iso else ""
            old_evs.append(f"{pfx}T1.0={t10}/T1.1={t11}/Weak={wk}")
        items.append(
            Check(
                "R2-02",
                "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                "Отказ TLS 1.0/1.1 и слабых шифров",
                "HIGH",
                "PASS" if ok_old else "FAIL",
                "; ".join(old_evs),
                pub_title="Отказ TLS 1.0/1.1 и слабых шифров",
            )
        )

        doms_tgt = [(adm_ip, d) for d in (cfg.p_dom, cfg.agh_dom) if d]
        if is_dual_iso and node_dom:
            doms_tgt.append((node_ip, node_dom))
        for sd_x in cfg.steals:
            if sd_x: doms_tgt.append((node_ip, sd_x))
        pmap: Dict[str, str] = {}
        san_l: List[str] = []
        tls_bad: List[str] = []
        y_c: List[str] = []
        for tip, d in doms_tgt:
            o13, al13, sans, age = tls_details(tip, d, "1.3", cfg.to)
            o12, _, _, _ = tls_details(tip, d, "1.2", cfg.to)
            pmap[d] = f"T1.3={'OK' if o13 else 'NO'}/T1.2={'OK' if o12 else 'NO'}/ALPN={al13}"
            if not o13:
                tls_bad.append(f"{d}:T1.3={al13}")
            elif al13 != "h2":
                tls_bad.append(f"{d}:ALPN={al13}")
            if cfg.agh_dom and d != cfg.agh_dom and cfg.agh_dom in sans:
                san_l.append(f"{d}->{cfg.agh_dom}")
            if is_dual_iso and d != cfg.p_dom and cfg.p_dom in sans:
                san_l.append(f"{d}->{cfg.p_dom}")
            if age is not None and age < 7:
                y_c.append(f"{d}({age}д)")
        r203_bad = bool(san_l or tls_bad)
        items.append(
            Check(
                "R2-03",
                "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                "Изоляция SAN сертификатов и ALPN h2",
                "HIGH",
                "FAIL" if r203_bad else "PASS",
                f"Проблемы: SAN={san_l}, TLS/ALPN={tls_bad}"
                if r203_bad
                else f"SAN изолированы ({', '.join(f'{k}:{v}' for k, v in pmap.items())}); новые CT={y_c or 'нет'}",
                pub_title="Изоляция SAN сертификатов и ALPN h2",
            )
        )

        if shutil.which("openssl"):
            chain_warns: List[str] = []
            chain_info: List[str] = []
            for chk_ip, chk_d in ([(adm_ip, cfg.p_dom)] + ([(node_ip, node_dom)] if is_dual_iso else []) + ([(node_ip, cfg.steals[0])] if cfg.steals else [])):
                ep_443 = f"[{chk_ip}]:443" if sock_family(chk_ip) == socket.AF_INET6 else f"{chk_ip}:443"
                rc_sc, out_sc, _ = cmd(["openssl", "s_client", "-connect", ep_443, "-servername", chk_d, "-showcerts"], 4)
                if rc_sc == 0 and out_sc:
                    pems = re.findall(r"-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----", out_sc)
                    der_sz = 0
                    for p_b64 in pems:
                        try:
                            der_sz += len(base64.b64decode("".join(p_b64.split())))
                        except Exception:
                            pass
                    ca_pairs = re.findall(r"^\s*[1-9]\d*\s+s:(.+?)\r?\n\s+i:(.+?)\r?$", out_sc, re.M)
                    has_self_root = any(s.strip() == i.strip() for s, i in ca_pairs)
                    chain_info.append(f"{chk_d}:{len(pems)}cert/{der_sz}B")
                    if der_sz > 6000 or len(pems) > 4 or has_self_root:
                        chain_warns.append(f"{chk_d}({len(pems)}/{der_sz}B{'/self-root' if has_self_root else ''})")
            if chain_info:
                items.append(
                    Check(
                        "R2-07",
                        "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                        "Размер TLS-цепочки сертификатов (Anti-Fragmentation)",
                        "LOW",
                        "WARN" if chain_warns else "PASS",
                        f"Аномальная цепочка (>6KB, >4 cert или self-root): {chain_warns}" if chain_warns else f"Компактная цепочка: {', '.join(chain_info)}",
                        "Проверьте fullchain.pem (уберите лишний root-сертификат из цепочки)" if chain_warns else "",
                        pub_title="Размер TLS-цепочки сертификатов",
                    )
                )

        fp_main = sclient_fingerprint(cfg.ip, cfg.p_dom)
        st_kyb_old, _, _, sh_kyb_old = tls_probe_raw(cfg.ip, raw_hello(cfg.p_dom, t13=True, pq_mode="kyber_draft"), cfg.to)
        pq_ks_main = fp_main.get("pq_key_share") or fp_main.get("temp_key") or "unknown"
        raw_pq_st = fp_main.get("raw_pq_status", "N/A")
        kyb_draft_used = (st_kyb_old == "SERVER_HELLO" and sh_kyb_old.get("is_hrr") != "1" and sh_kyb_old.get("key_share") == "X25519Kyber768Draft00")
        nginx_ossl_ver = ""
        if cfg.mode == "local" and shutil.which("nginx"):
            _, _, nv_full = cmd(["nginx", "-V"], 3)
            m_ossl_all = re.findall(r"(?:running|built) with OpenSSL (\d+\.\d+\.\d+)", nv_full or "")
            if m_ossl_all: nginx_ossl_ver = m_ossl_all[-1]
        ossl_t = parse_semver(nginx_ossl_ver) if nginx_ossl_ver else None
        ossl_pq_capable = (ossl_t is None) or (ossl_t >= (3, 5, 0))
        pq_missing = "MLKEM" not in pq_ks_main.upper()
        raw_pq_bad = raw_pq_st not in ("SERVER_HELLO", "N/A")
        r206_st = "FAIL" if raw_pq_bad else ("WARN" if (kyb_draft_used or pq_missing) else "PASS")
        r206_sev = "HIGH" if raw_pq_bad else ("LOW" if (pq_missing and not ossl_pq_capable and not kyb_draft_used) else "MEDIUM")
        if raw_pq_bad: r206_fix = f"PQ ClientHello отклонён ({raw_pq_st}); проверьте supported_groups/sigalgs"
        elif pq_missing and not ossl_pq_capable: r206_fix = f"Nginx слинкован с OpenSSL {nginx_ossl_ver} (< 3.5): L7 без 0x11EC (на Xray xHTTP/REALITY ML-KEM-768 активен). Для PQ на L7 требуется Debian 13 / Ubuntu 26.04+"
        elif pq_missing: r206_fix = "Настройте ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1:secp384r1; (OpenSSL >= 3.5)"
        else: r206_fix = ""
        ossl_note = f" [Nginx OpenSSL {nginx_ossl_ver}]" if nginx_ossl_ver else ""
        items.append(
            Check(
                "R2-06",
                "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                "PQ TLS X25519MLKEM768 (0x11EC) и JA4S-профиль Main",
                r206_sev,
                r206_st,
                f"PQ_KeyShare={pq_ks_main} (raw={raw_pq_st}), Draft00_0x6399={'USED' if kyb_draft_used else 'REJECTED'}, Cipher={fp_main.get('cipher') or fp_main.get('sh_cipher')}, ALPN={fp_main.get('alpn')}{ossl_note}",
                r206_fix,
                pub_title="PQ TLS X25519MLKEM768 и профиль JA4S",
            )
        )

        if cfg.steals:
            p12 = "T1.2=OK" in pmap.get(cfg.p_dom, "")
            t12_diff = [sd_x for sd_x in cfg.steals if ("T1.2=OK" in pmap.get(sd_x, "")) != p12]
            if is_dual_iso and node_dom and ("T1.2=OK" in pmap.get(node_dom, "")) != p12:
                t12_diff.append(node_dom)
            items.append(
                Check(
                    "R2-04",
                    "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                    "Паритет версий TLS (Main vs Steal/Node)",
                    "MEDIUM",
                    "WARN" if t12_diff else "PASS",
                    f"Расхождение TLS 1.2 у: {t12_diff} ({pmap.get(cfg.p_dom, 'N/A')})"
                    if t12_diff
                    else f"Паритет TLS 1.2 ({cfg.p_dom} vs {len(cfg.steals)} steal).",
                    pub_title="Паритет версий TLS (Main vs Steal-REALITY)",
                )
            )

            if fp_main:
                mism_all: List[str] = []
                for sd_x in cfg.steals:
                    fp_steal = sclient_fingerprint(node_ip, sd_x)
                    if fp_steal:
                        mism = [k for k in ("cipher", "temp_key", "alpn", "pq_key_share", "sh_exts", "raw_pq_status") if fp_main.get(k) != fp_steal.get(k)]
                        if mism:
                            mism_all.append(f"{sd_x}:{mism}")
                items.append(
                    Check(
                        "R2-05",
                        "R2. TLS Oracle (GFW / ТСПУ / Censys)",
                        "JA4S/TLS Stack Паритет (Шифр / KeyShare / PQ 0x11EC)",
                        "MEDIUM",
                        "WARN" if mism_all else "PASS",
                        f"Отличия: {mism_all}"
                        if mism_all
                        else f"Паритет 100% ({len(cfg.steals)} steal): Cipher={fp_main.get('cipher')}, PQ={fp_main.get('pq_key_share')}, ALPN={fp_main.get('alpn')}",
                        pub_title="TLS Stack / PQ KeyShare / JA4S Паритет",
                    )
                )

    r3_targets = [(adm_ip, cfg.p_dom or adm_ip)] + ([(node_ip, node_dom or node_ip)] if is_dual_iso else [])
    ok_p4 = True
    p4_evs: List[str] = []
    for tip, thost in r3_targets:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        sp4, dp4, msp = raw_tcp(
            tip,
            443,
            f"GET / HTTP/1.1\r\nHost: {thost}\r\nConnection: close\r\n\r\n".encode("ascii"),
            3.0,
        )
        if not (sp4 != "HANG_TIMEOUT" and b"nginx" not in dp4.lower() and msp < 1500):
            ok_p4 = False
        p4_evs.append(f"{pfx}{sp4}({msp:.1f}ms/{len(dp4)}B)")
    items.append(
        Check(
            "R3-01",
            "R3. Активные зонды DPI / GFW / ТСПУ",
            "Plain-HTTP-on-443 (Anti-#4610)",
            "HIGH",
            "PASS" if ok_p4 else "FAIL",
            f"Реакция: {', '.join(p4_evs)}",
            view=f"Plain HTTP на 443 -> {', '.join(p4_evs)}",
            pub_title="Plain-HTTP-on-443 (Anti-#4610)",
        )
    )

    ok_j = True
    j_evs: List[str] = []
    for tip, thost in r3_targets:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        j1, m1, _, _ = tls_probe_raw(tip, secrets.token_bytes(64), 2.5)
        j2, m2, _, _ = tls_probe_raw(tip, raw_hello(thost or "example.com", corrupt=True, pq_mode="mlkem"), 2.5)
        if not all(x.startswith("TLS_ALERT_") or x in ("EOF_SILENT", "TCP_RST") for x in (j1, j2)):
            ok_j = False
        j_evs.append(f"{pfx}Junk={j1}({m1:.0f}ms)/Corrupt={j2}({m2:.0f}ms)")
    items.append(
        Check(
            "R3-02",
            "R3. Активные зонды DPI / GFW / ТСПУ",
            "J3 Junk Probing (мусор + битый ClientHello)",
            "HIGH",
            "PASS" if ok_j else "WARN",
            ", ".join(j_evs),
            pub_title="J3 Junk Probing (мусор + битый ClientHello)",
        )
    )

    if cfg.p_dom:
        ech_st, ech_ms, ech_sz, _ = tls_probe_raw(cfg.ip, raw_hello(cfg.p_dom, t13=True, pq_mode="mlkem", grease_ech=True), 2.8)
        ok_ech = ech_st == "SERVER_HELLO" and ech_ms < 1500
        items.append(
            Check(
                "R3-06",
                "R3. Активные зонды DPI / GFW / ТСПУ",
                "Устойчивость к TLS GREASE + ECH (0xFE0D) ClientHello",
                "MEDIUM",
                "PASS" if ok_ech else "WARN",
                f"ECH/GREASE -> {ech_st} ({ech_sz}B за {ech_ms:.1f}ms)",
                pub_title="Устойчивость к TLS GREASE + ECH",
            )
        )

    if cfg.steals and cfg.p_dom:
        c_bad: List[str] = []
        b_bad: List[str] = []
        c_err: List[str] = []
        _r33_paths = list(dict.fromkeys(["/", cfg.panel_p or "/api/v1/myprivatecloud/auth", cfg.xhttp_p or "/"]))
        for sd in cfg.steals:
            for sh in list(dict.fromkeys([x for x in (cfg.p_dom, node_dom, cfg.agh_dom) if x])):
                for pp in _r33_paths:
                    try:
                        sc, _, bc, _, _ = http_sni(node_ip, sd, "GET", pp, {"Host": sh}, to=cfg.to)
                        if sc == 200 or b"3x-ui" in bc.lower() or b"adguard" in bc.lower():
                            c_bad.append(f"{sd}:{sh}{pp}->{sc}")
                        if any(sig.encode("ascii") in bc.lower() for sig in BANNERS):
                            b_bad.append(f"{sd}:{sh}->{sc}")
                    except Exception as ex:
                        c_err.append(f"{sd}:{sh}{pp}:{type(ex).__name__}")
        _r33_st = "FAIL" if (c_bad or b_bad) else ("WARN" if c_err else "PASS")
        items.append(
            Check(
                "R3-03",
                "R3. Активные зонды DPI / GFW / ТСПУ",
                f"Host/SNI Confusion на Fallback ({len(cfg.steals)} steal)",
                "CRITICAL",
                _r33_st,
                f"Пробой={c_bad}; Баннеры={b_bad}"
                if (c_bad or b_bad)
                else (f"Ошибки зондирования (непроверено): {c_err[:3]}" if c_err else f"Подмена Host изолирована на всех {len(cfg.steals)} Steal-доменах."),
                "Проверьте listen 127.0.0.1:9443 и error_page 421/429",
                pub_title="Host/SNI Confusion на Fallback (Steal-REALITY)",
            )
        )
        try:
            rm = sorted(http_sni(node_ip, node_dom, "GET", "/", to=cfg.to)[3] for _ in range(3))[1]
            rs = sorted(http_sni(node_ip, sd, "GET", "/", to=cfg.to)[3] for _ in range(3))[1]
            dl = abs(rs - rm)
            items.append(
                Check(
                    "R3-04",
                    "R3. Активные зонды DPI / GFW / ТСПУ",
                    "Тайминг-дельта ретрансляции (Main vs Steal)",
                    "LOW",
                    "PASS" if dl < 45 else "WARN",
                    f"Main={rm:.1f}ms, Steal={rs:.1f}ms (дельта {dl:.1f}ms)",
                    pub_title="Тайминг-дельта ретрансляции (Main vs Steal)",
                )
            )
        except Exception:
            pass

        r35_bad: List[str] = []
        r35_evs: List[str] = []
        for sd_x in cfg.steals:
            st_sh, ms_sh, sz_sh, _ = tls_probe_raw(node_ip, raw_hello(sd_x, t13=True, pq_mode="mlkem"), cfg.to)
            r35_evs.append(f"{sd_x}:{st_sh}({sz_sh}B/{ms_sh:.0f}ms)")
            if not (st_sh == "SERVER_HELLO" and sz_sh >= 120):
                r35_bad.append(sd_x)
        items.append(
            Check(
                "R3-05",
                "R3. Активные зонды DPI / GFW / ТСПУ",
                "REALITY Fallback & Post-Handshake Probe (Steal PQ)",
                "HIGH",
                "FAIL" if r35_bad else "PASS",
                f"PQ Fallback: {', '.join(r35_evs)}" + (f" (сбой: {r35_bad})" if r35_bad else ""),
                pub_title="REALITY Fallback & Post-Handshake Probe (PQ)",
            )
        )

    if cfg.p_dom:
        try:
            sm, mh, mb, _, vm = http_sni(cfg.ip, cfg.p_dom, "GET", "/", to=cfg.to)
            st_ok = True
            st_parts: List[str] = []
            if is_dual_iso and node_dom:
                snd, _, sb_nd, _, _ = http_sni(node_ip, node_dom, "GET", "/", to=cfg.to)
                if snd != 200 or b"/api/v1/myprivatecloud/" in sb_nd:
                    st_ok = False
                st_parts.append(f"Node={snd}")
            for sd_x in cfg.steals:
                ss, _, sb_steal, _, _ = http_sni(node_ip, sd_x, "GET", "/", to=cfg.to)
                if ss != 200 or b"/api/v1/myprivatecloud/" in sb_steal:
                    st_ok = False
                st_parts.append(f"{sd_x}={ss}")
            st_inf = (", " + ", ".join(st_parts)) if st_parts else ""
            items.append(
                Check(
                    "R4-01",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Доступность веб-декоев (HTTP/2)",
                    "HIGH",
                    "PASS" if (sm == 200 and st_ok) else "FAIL",
                    f"{vm} Main={sm} ({len(mb)}B){st_inf}",
                    pub_title="Доступность веб-декоев (HTTP/2)",
                )
            )

            cls_uas = [
                ("Empty", ""),
                ("Nuclei", "nuclei"),
                ("Sqlmap", "sqlmap/1.7"),
                ("ZGrab2", "Mozilla/5.0 zgrab/0.x"),
                ("Censys", "CensysInspect/1.1"),
                ("Httpx", "httpx"),
            ]
            cls_res: Dict[str, int] = {}
            for lbl, ua in cls_uas:
                cls_res[lbl] = http_sni(cfg.ip, cfg.p_dom, "GET", "/", {"User-Agent": ua}, to=cfg.to)[0]
                time.sleep(0.32)
            bad_cls = [f"{k}->{v}" for k, v in cls_res.items() if v != 404]
            err_leaks: List[str] = []
            for mth, ep in [("GET", "/.env"), ("GET", "/nonexistent-2026-probe"), ("DELETE", "/")]:
                se, _, be, _, _ = http_sni(cfg.ip, cfg.p_dom, mth, ep, to=cfg.to)
                lb = be.decode("utf-8", "ignore").lower()
                for sg in BANNERS:
                    if sg in lb:
                        err_leaks.append(f"{ep}({se}):{sg}")
                time.sleep(0.35)
            items.append(
                Check(
                    "R4-02",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Сканеры (Nuclei/ZGrab2/Censys) и стерильность 404/405",
                    "HIGH",
                    "FAIL" if (bad_cls or err_leaks) else "PASS",
                    f"Аномалии={bad_cls}, баннеры={err_leaks}"
                    if (bad_cls or err_leaks)
                    else f"Сканеры={cls_res}; баннеры ошибок скрыты.",
                    "Уберите баннеры в error_page и проверьте $badbot_raw",
                    pub_title="Сканеры и стерильность 404/405",
                )
            )

            time.sleep(1.5)
            ai_probes: List[Tuple[str, Dict[str, str]]] = [
                ("GPTBot", {"User-Agent": "GPTBot/1.0"}),
                ("OAI-SearchBot", {"User-Agent": "OAI-SearchBot/1.0"}),
                ("ChatGPT-User", {"User-Agent": "ChatGPT-User/1.0"}),
                ("ChatGPT-Agent", {"User-Agent": "Mozilla/5.0 AppleWebKit/537.36 (KHTML, like Gecko) ChatGPT-Agent/1.0", "Signature-Agent": '"https://chatgpt.com"'}),
                ("ClaudeBot", {"User-Agent": "ClaudeBot/1.0"}),
                ("Claude-SearchBot", {"User-Agent": "Claude-SearchBot/1.0"}),
                ("Claude-User", {"User-Agent": "Claude-User/1.0"}),
                ("Claude-Agent", {"User-Agent": "Claude-Agent/1.0"}),
                ("PerplexityBot", {"User-Agent": "PerplexityBot/1.0"}),
                ("Perplexity-User", {"User-Agent": "Perplexity-User/1.0"}),
                ("Meta-ExternalFetcher", {"User-Agent": "Meta-ExternalFetcher/1.1"}),
                ("Meta-ExternalAgent", {"User-Agent": "Meta-ExternalAgent/1.1"}),
                ("GrokBot", {"User-Agent": "GrokBot/1.0"}),
                ("xai-bot", {"User-Agent": "xai-bot/1.0"}),
                ("MistralAI-Index", {"User-Agent": "MistralAI-Index/1.0"}),
                ("MistralAI-User", {"User-Agent": "MistralAI-User/1.0"}),
                ("GoogleOther", {"User-Agent": "GoogleOther/1.0"}),
                ("Bytespider", {"User-Agent": "Bytespider"}),
                ("Amazonbot", {"User-Agent": "Amazonbot/0.1"}),
                ("DeepSeekBot", {"User-Agent": "DeepSeekBot/1.0"}),
                ("CCBot", {"User-Agent": "CCBot/2.0"}),
                ("Cohere-AI", {"User-Agent": "cohere-ai"}),
            ]
            ai_bad: List[str] = []
            for lbl, hdr_p in ai_probes:
                rc_ai = http_sni(cfg.ip, cfg.p_dom, "GET", "/", hdr_p, to=cfg.to)[0]
                if rc_ai != 404:
                    ai_bad.append(f"{lbl}->{rc_ai}")
                time.sleep(0.32)
            items.append(
                Check(
                    "R4-03",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    f"Фильтрация AI-краулеров и агентов 12.2026 ({len(ai_probes)} агентов)",
                    "MEDIUM",
                    "WARN" if ai_bad else "PASS",
                    f"Не возвращён 404 для: {', '.join(ai_bad)}"
                    if ai_bad
                    else f"Все {len(ai_probes)} AI-краулеров/агентов 12.2026 (вкл. Claude-Agent, ChatGPT-Agent, DeepSeek) заблокированы 404.",
                    "Добавьте пропущенные UA (claude-agent|chatgpt-agent|deepseekbot|grokbot) в $badbot_raw"
                    if ai_bad
                    else "",
                    f"AI-боты 12.2026: {', '.join(ai_bad[:3]) if ai_bad else f'все {len(ai_probes)}->404'}",
                    f"Фильтрация AI-краулеров/агентов 12.2026 ({len(ai_probes)})",
                )
            )

            ht = mb.decode("utf-8", "ignore")
            assets = ["/robots.txt"] + [
                m.group(1)
                for m in re.finditer(r'(?:src|href)=["\'](/[^"\'?#]+)', ht, re.I)
                if not m.group(1).lower().endswith(SKIP_ASSET_EXT)
            ][:10]
            texts: List[Tuple[str, str]] = [("/", ht)]
            all_hdrs: List[Tuple[str, Dict[str, str]]] = [("/", mh)]
            for ap_item in set(assets):
                try:
                    sa, ah, ba, _, _ = http_sni(cfg.ip, cfg.p_dom, "GET", ap_item, to=cfg.to)
                    if sa == 200:
                        texts.append((ap_item, ba.decode("utf-8", "ignore")))
                        all_hdrs.append((ap_item, ah))
                except Exception:
                    pass
            kws = [f"{sn}:'{kw}'" for sn, tx in texts for kw in VPN_KWS if kw in tx.lower()]
            allowed_hosts = {h for h in (cfg.p_dom, cfg.node_dom, cfg.agh_dom, "privatecloud.internal", "www.w3.org") if h} | set(cfg.steals)
            cdns: List[str] = []
            for sn, tx in texts:
                for u in re.findall(r"(?:https?|wss?)://([a-zA-Z0-9.-]+)", tx):
                    if u not in allowed_hosts:
                        cdns.append(f"{sn}:{u}")
                for u_rel in re.findall(r"""(?:src|href|url)\s*[=(]\s*["']?//([a-zA-Z0-9.-]+)""", tx, re.I):
                    if u_rel not in allowed_hosts:
                        cdns.append(f"{sn}://{u_rel}")
            items.append(
                Check(
                    "R4-04",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Скан публичных JS/CSS/HTML на VPN-ключи и внешние CDN",
                    "CRITICAL",
                    "FAIL" if (kws or cdns) else "PASS",
                    f"Утечки={kws[:4]} CDN={cdns[:3]}"
                    if (kws or cdns)
                    else f"Проверено {len(texts)} файлов: 0 VPN-маркеров и 0 внешних CDN.",
                    pub_title="Скан публичных ресурсов на VPN-ключи и внешние CDN",
                )
            )

            time.sleep(2.5)
            fz: List[str] = []
            for u in ("/.env", "/.git/config", "/wp-login.php", "/phpmyadmin/", "/admin/", "/panel/", "/x-ui/"):
                st_f_u = http_sni(cfg.ip, cfg.p_dom, "GET", u, to=cfg.to)[0]
                fz.append(f"{u}->{st_f_u}")
                time.sleep(0.35)
            fz_bad = [x for x in fz if not (x.endswith("->404") or x.endswith("->429"))]
            api_bad = [
                u
                for u in ("/api/v1/myprivatecloud/docs", "/api/v1/myprivatecloud/openapi.json", "/api/v1/myprivatecloud/storage/nodes")
                if http_sni(cfg.ip, cfg.p_dom, "GET", u, to=cfg.to)[0] == 200
            ]
            api_st = http_sni(cfg.ip, cfg.p_dom, "GET", "/api/v1/myprivatecloud/status", to=cfg.to)[0]
            miss_h = [h for h in ("strict-transport-security", "x-frame-options", "x-content-type-options", "content-security-policy") if h not in mh]
            csp = mh.get("content-security-policy", "")
            bad_csp = "'unsafe-inline'" in csp or "'unsafe-eval'" in csp
            leak_h = [h for h in ("x-powered-by", "via", "alt-svc", "etag") if h in mh] + (
                [f"server={mh['server']}"] if "/" in mh.get("server", "") else []
            )
            ok_owasp = not (fz_bad or api_bad or api_st != 401 or miss_h or bad_csp or leak_h)
            items.append(
                Check(
                    "R4-05",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "URI Fuzzing, защита API и OWASP-заголовки",
                    "HIGH",
                    "PASS" if ok_owasp else "FAIL",
                    f"fuzz_bad={fz_bad}, api_200={api_bad}, status_code={api_st}, miss_h={miss_h}, bad_csp={bad_csp}, leak={leak_h}"
                    if not ok_owasp
                    else "Fuzzing=404/429, API=401, Swagger=404, HSTS/CSP/Headers OK.",
                    pub_title="URI Fuzzing, защита API и OWASP-заголовки",
                )
            )

            _u_ip = node_ip if (is_dual_iso and node_dom) else cfg.ip
            _u_dom = node_dom if (is_dual_iso and node_dom) else cfg.p_dom
            scan_seq = [http_sni(_u_ip, _u_dom, "GET", f"/rnd-uniform-probe-{i}", to=2.0)[0] for i in range(6)]
            x_seq: List[int] = []
            for _xp_raw in list(dict.fromkeys([p for p in (cfg.xhttp_paths or ([cfg.xhttp_p] if cfg.xhttp_p else [])) if p and p.strip("/")])):
                xp_u = "/" + _xp_raw.strip("/") + "/"
                x_seq.extend(http_sni(node_ip, node_dom, "GET", xp_u, to=2.0)[0] for _ in range(3))
            uni_ok = all(c == 404 for c in scan_seq) and (not x_seq or all(c == 404 for c in x_seq))
            items.append(
                Check(
                    "R4-11",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Унифицированный 404 (отсутствие оракула 429 vs 404 с xHTTP)",
                    "MEDIUM",
                    "PASS" if uni_ok else "WARN",
                    f"rnd_seq={scan_seq}, xhttp_get_seq={x_seq or 'n/a'}",
                    "Уберите limit_req zone=scan с location / в 01-main.conf во избежание 429/404 оракула" if not uni_ok else "",
                    pub_title="Унифицированный 404 (без оракула 429 vs 404)",
                )
            )

            if cfg.rl:
                auth_body = json.dumps({"principal": "audit-probe", "secret": "invalid-probe-" + secrets.token_hex(4)}).encode("utf-8")
                rls = [
                    http_sni(
                        cfg.ip,
                        cfg.p_dom,
                        "POST",
                        "/api/v1/myprivatecloud/auth",
                        {"Content-Type": "application/json"},
                        auth_body,
                        to=2.5,
                    )[0]
                    for _ in range(7)
                ]
                items.append(
                    Check(
                        "R4-06",
                        "R4. Web Decoy, Боты 12.2026 & OWASP",
                        "Rate-Limit защита SSO Auth (zone=sso_auth -> 429)",
                        "MEDIUM",
                        "PASS" if 429 in rls else "WARN",
                        f"Коды серии 7 POST на /auth: {rls}",
                        pub_title="Rate-Limit защита SSO (429)",
                    )
                )

            spoof_h = {
                "X-Forwarded-For": "127.0.0.1",
                "X-Real-IP": "127.0.0.1",
                "Forwarded": "for=127.0.0.1",
                "X-Original-URL": "/api/v1/myprivatecloud/storage/nodes",
            }
            sp_api = http_sni(cfg.ip, cfg.p_dom, "GET", "/api/v1/myprivatecloud/status", spoof_h, to=cfg.to)[0]
            sp_nodes = http_sni(cfg.ip, cfg.p_dom, "GET", "/api/v1/myprivatecloud/storage/nodes", spoof_h, to=cfg.to)[0]
            ip_leaks: List[str] = []
            chk_tokens = list(dict.fromkeys([x for x in (cfg.ip, cfg.pub_ip, cfg.adm_loc_ip, cfg.vpn_loc_ip, cfg.vpn_pub_ip, "127.0.0.1", "10.8.1.", "10.9.0.") if x]))
            _dyn_ports = sorted({10443, 55443, 50443, 20443, 8088, 9443, 62789, 11111, 3000, cfg.p_port, cfg.s_port, cfg.x_port} | set(cfg.x_ports) | set(cfg.r_ports))
            port_pat = re.compile(r":(?:" + "|".join(str(p) for p in _dyn_ports if p > 0) + r")\b")
            for sn, tx in texts:
                for tok in chk_tokens:
                    if tok in tx:
                        ip_leaks.append(f"{sn}:{tok}")
                if port_pat.search(tx):
                    ip_leaks.append(f"{sn}:internal_port")
            for sn, hd in all_hdrs:
                for hk, hv in hd.items():
                    for tok in chk_tokens:
                        if tok in hv:
                            ip_leaks.append(f"hdr {sn}[{hk}]:{tok}")
                    if hk == "location" and port_pat.search(hv):
                        ip_leaks.append(f"hdr {sn}[location]:port")
            sp_bad = sp_api == 200 or sp_nodes == 200 or bool(ip_leaks)
            items.append(
                Check(
                    "R4-07",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Spoofing XFF/X-Real-IP и утечки IP/портов в HTTP",
                    "CRITICAL",
                    "FAIL" if sp_bad else "PASS",
                    f"Bypass/Leak: api={sp_api}, nodes={sp_nodes}, leaks={ip_leaks[:4]}"
                    if sp_bad
                    else "XFF/X-Real-IP спуфинг отклонён (401); утечек IP/внутренних портов в HTML/JS/Headers нет.",
                    pub_title="Защита от Spoofing XFF и утечки IP/портов в HTTP",
                )
            )

            try:
                fav_m = http_sni(cfg.ip, cfg.p_dom, "GET", "/favicon.svg", to=cfg.to)
                if fav_m[0] != 200:
                    fav_m = http_sni(cfg.ip, cfg.p_dom, "GET", "/favicon.ico", to=cfg.to)
                if fav_m[0] == 200 and fav_m[2]:
                    mmh_m = mmh3_32_signed(base64.encodebytes(fav_m[2]), 0)
                    sha_m = hashlib.sha256(fav_m[2]).hexdigest()[:16]
                    fav_hashes: Dict[str, str] = {cfg.p_dom: hashlib.sha256(fav_m[2]).hexdigest()[:16]}
                    _fav_tgts = ([(node_ip, node_dom)] if (is_dual_iso and node_dom) else []) + [(node_ip, s) for s in cfg.steals]
                    for _fip, _fd in _fav_tgts:
                        fav_s = http_sni(_fip, _fd, "GET", "/favicon.svg", to=cfg.to)
                        if fav_s[0] != 200:
                            fav_s = http_sni(_fip, _fd, "GET", "/favicon.ico", to=cfg.to)
                        if fav_s[0] == 200 and fav_s[2]:
                            fav_hashes[_fd] = hashlib.sha256(fav_s[2]).hexdigest()[:16]
                    _rev_fh: Dict[str, List[str]] = {}
                    for _fd, _fh in fav_hashes.items():
                        _rev_fh.setdefault(_fh, []).append(_fd)
                    _dups = [ds for ds in _rev_fh.values() if len(ds) > 1]
                    items.append(
                        Check(
                            "R4-08",
                            "R4. Web Decoy, Боты 12.2026 & OWASP",
                            "Favicon Hash Корреляция (Shodan MMH3 & Censys SHA256)",
                            "LOW",
                            "WARN" if _dups else "PASS",
                            f"Совпадение фавиконов: {_dups} (Main MMH3={mmh_m})"
                            if _dups
                            else f"Все {len(fav_hashes)} фавиконов уникальны (Main MMH3={mmh_m}, SHA256={sha_m}...).",
                            "Задайте уникальный favicon для совпадающих доменов" if _dups else "",
                            pub_title="Корреляция Favicon (Shodan MMH3 & Censys SHA256)",
                        )
                    )
            except Exception as fav_e:
                items.append(
                    Check(
                        "R4-08",
                        "R4. Web Decoy, Боты 12.2026 & OWASP",
                        "Favicon Hash Корреляция (Shodan MMH3 & Censys SHA256)",
                        "LOW",
                        "WARN",
                        f"Ошибка проверки favicon: {fav_e}",
                        pub_title="Корреляция Favicon (Shodan MMH3 & Censys SHA256)",
                    )
                )

            ed_on = fp_main.get("early_data") == "YES" if fp_main else False
            as_on = "alt-svc" in mh
            items.append(
                Check(
                    "R4-10",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Защита от TLS 0-RTT (Early Data) и утечки Alt-Svc",
                    "MEDIUM",
                    "WARN" if (ed_on or as_on) else "PASS",
                    f"early_data={ed_on}, alt_svc={as_on}"
                    if (ed_on or as_on)
                    else "TLS 0-RTT (ssl_early_data) отключён, заголовок Alt-Svc скрыт.",
                    pub_title="Отключение TLS 0-RTT и скрытие Alt-Svc",
                )
            )
        except Exception as e:
            items.append(
                Check(
                    "R4-01",
                    "R4. Web Decoy, Боты 12.2026 & OWASP",
                    "Веб-зондирование",
                    "CRITICAL",
                    "FAIL",
                    f"Сбой HTTPS-пробы: {e}",
                    pub_title="Доступность веб-декоев (HTTP/2)",
                )
            )

    stun_pkt = struct.pack(">HHI12s", 0x0001, 0x0000, 0x2112A442, secrets.token_bytes(12))
    mdns_pkt = dns_wire("_services._dns-sd._udp.local", qtype=12)
    ssdp_pkt = b"M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: ssdp:all\r\n\r\n"
    ntp_pkt = b"\x1b" + b"\x00" * 47
    udp_discovery_probes = [
        ("STUN", 3478, stun_pkt),
        ("mDNS", 5353, mdns_pkt),
        ("UPnP/SSDP", 1900, ssdp_pkt),
        ("NTP", 123, ntp_pkt),
    ]
    udp_exp: List[str] = []
    for tip in chk_ips:
        pfx = "IP2:" if (is_dual_iso and tip == node_ip) else ""
        for pn, pt, pkt in udp_discovery_probes:
            u_st, u_data = udp_probe(tip, pt, pkt, 0.7)
            if u_st == "DATA" and u_data:
                udp_exp.append(f"{pfx}{pn}:{pt}/udp({len(u_data)}B)")
    items.append(
        Check(
            "R4-09",
            "R4. Web Decoy, Боты 12.2026 & OWASP",
            "Изоляция UDP Discovery/Amplification (STUN/mDNS/UPnP/NTP)",
            "MEDIUM",
            "FAIL" if udp_exp else "PASS",
            f"Активны снаружи: {udp_exp}" if udp_exp else "UDP-службы STUN (3478), mDNS (5353), UPnP (1900), NTP (123) изолированы.",
            pub_title="Закрытие STUN / mDNS / UPnP / NTP (UDP)",
        )
    )

    scan_cooled = False
    _x_all_paths = list(dict.fromkeys(["/" + p.strip("/") + "/" for p in (cfg.xhttp_paths or ([cfg.xhttp_p] if cfg.xhttp_p else [])) if p and p.strip("/")]))
    if node_dom and _x_all_paths:
        time.sleep(5.5 if cfg.rl else 4.2)
        scan_cooled = True
        xp = _x_all_paths[0]
        r501_bad: List[str] = []
        r501_evs: List[str] = []
        for xp_i in _x_all_paths:
            try:
                sg, _, bg, _, _ = http_sni(node_ip, node_dom, "GET", xp_i, to=cfg.to)
                sp, _, bp, _, _ = http_sni(node_ip, node_dom, "POST", xp_i, body=secrets.token_bytes(64), to=cfg.to)
                sr, _, br, _, _ = http_sni(node_ip, node_dom, "POST", f"/probe-{secrets.token_hex(4)}/", body=secrets.token_bytes(64), to=cfg.to)
                if sg != 404 or (sp in (500, 502, 504) and sp != sr):
                    r501_bad.append(f"{xp_i}:GET={sg}/POST={sp}/rnd={sr}")
                r501_evs.append(f"GET {xp_i}->{sg}({len(bg)}B), POST->{sp}({len(bp)}B) vs rnd->{sr}({len(br)}B)")
            except Exception as e:
                r501_bad.append(f"{xp_i}:ERR({e})")
                r501_evs.append(f"{xp_i}:ERR({e})")
        items.append(
            Check(
                "R5-01",
                "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                "Differential Oracle xHTTP (GET/POST vs 404)",
                "MEDIUM",
                "WARN" if r501_bad else "PASS",
                "; ".join(r501_evs),
                "Настройте обработку сброса невалидного POST от Xray (proxy_intercept_errors / 404) без 502"
                if r501_bad
                else "",
                f"xHTTP ({len(_x_all_paths)}): {'WARN ' + r501_bad[0] if r501_bad else 'OK'}",
                "Differential Oracle xHTTP (GET/POST)",
            )
        )

        try:
            shd, _, _, _, _ = http_sni(node_ip, node_dom, "HEAD", xp, to=cfg.to)
            sop, _, _, _, _ = http_sni(node_ip, node_dom, "OPTIONS", xp, to=cfg.to)
            sgr, _, bgr, _, _ = http_sni(
                node_ip,
                node_dom,
                "POST",
                xp,
                {"Content-Type": "application/grpc", "X-Amz-Meta-Trace": "probe"},
                secrets.token_bytes(32),
                to=cfg.to,
            )
            time.sleep(2.2)
            sr_h = http_sni(node_ip, node_dom, "HEAD", f"/probe-{secrets.token_hex(4)}/", to=cfg.to)[0]
            time.sleep(2.2)
            sr_g, _, br_g, _, _ = http_sni(
                node_ip,
                node_dom,
                "POST",
                f"/probe-{secrets.token_hex(4)}/",
                {"Content-Type": "application/grpc"},
                secrets.token_bytes(32),
                to=cfg.to,
            )
            diff_x = shd != sr_h or sop != 405 or sgr != sr_g or abs(len(bgr) - len(br_g)) > 64
            items.append(
                Check(
                    "R5-06",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Deep xHTTP Probe (HEAD/OPTIONS/gRPC vs 404)",
                    "LOW",
                    "WARN" if diff_x else "PASS",
                    f"HEAD={shd}(rnd={sr_h}), OPT={sop}, gRPC-POST={sgr}/{len(bgr)}B(rnd={sr_g}/{len(br_g)}B)",
                    pub_title="Deep xHTTP Probe (HEAD/OPTIONS/gRPC)",
                )
            )
        except Exception as e:
            items.append(
                Check("R5-06", "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH", "Deep xHTTP Probe (HEAD/OPTIONS/gRPC vs 404)", "LOW", "WARN", f"Ошибка: {e}", pub_title="Deep xHTTP Probe (HEAD/OPTIONS/gRPC)")
            )

        if shutil.which("curl"):
            h1_bad: List[str] = []
            h1_evs: List[str] = []
            for xp_i in _x_all_paths:
                try:
                    h1_code, _, _, _, h1_ver = http_sni(node_ip, node_dom, "POST", xp_i, body=secrets.token_bytes(32), to=cfg.to, force_http11=True)
                    h1_evs.append(f"{xp_i}:{h1_ver}->{h1_code}")
                    if h1_code not in (404, 421, 426):
                        h1_bad.append(f"{xp_i}->{h1_code}")
                except Exception as e:
                    h1_bad.append(f"{xp_i}:ERR({e})")
                    h1_evs.append(f"{xp_i}:ERR({e})")
            items.append(
                Check(
                    "R5-07",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Запрет деградации xHTTP в HTTP/1.1 (Strictly ALPN h2)",
                    "HIGH",
                    "WARN" if h1_bad else "PASS",
                    "; ".join(h1_evs),
                    "Заблокируйте HTTP/1.1 для xHTTP через map $server_protocol:$request_method" if h1_bad else "",
                    pub_title="Запрет HTTP/1.1 fallback на xHTTP",
                )
            )

        try:
            t_x_list: List[float] = []
            t_r_list: List[float] = []
            for _ in range(3):
                t0_x = time.monotonic()
                http_sni(node_ip, node_dom, "POST", xp, body=secrets.token_bytes(64), to=cfg.to)
                t_x_list.append((time.monotonic() - t0_x) * 1000.0)
                t0_r = time.monotonic()
                http_sni(node_ip, node_dom, "POST", f"/rnd-t-{secrets.token_hex(3)}/", body=secrets.token_bytes(64), to=cfg.to)
                t_r_list.append((time.monotonic() - t0_r) * 1000.0)
            med_x = sorted(t_x_list)[1]
            med_r = sorted(t_r_list)[1]
            t_delta = abs(med_x - med_r)
            items.append(
                Check(
                    "R5-08",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Временной оракул xHTTP POST (медиана RTT сброса)",
                    "LOW",
                    "PASS" if t_delta < 250.0 else "WARN",
                    f"POST xHTTP={med_x:.1f}ms vs POST /rnd={med_r:.1f}ms (дельта {t_delta:.1f}ms)",
                    pub_title="Временной оракул xHTTP POST",
                )
            )
        except Exception as e:
            items.append(
                Check("R5-08", "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH", "Временной оракул xHTTP POST (медиана RTT сброса)", "LOW", "WARN", f"Ошибка: {e}", pub_title="Временной оракул xHTTP POST")
            )

    if node_dom and cfg.sub_p:
        time.sleep(2.5 if scan_cooled else (5.5 if cfg.rl else 4.2))
        sp_norm = "/" + cfg.sub_p.strip("/") + "/"
        try:
            su_code, su_hdr, su_body, _, _ = http_sni(
                node_ip,
                node_dom,
                "GET",
                f"{sp_norm}nonexistent-{secrets.token_hex(4)}",
                {"User-Agent": ""},
                to=cfg.to,
            )
            time.sleep(2.2)
            rnd_code, _, rnd_body, _, _ = http_sni(
                node_ip,
                node_dom,
                "GET",
                f"/rnd-{secrets.token_hex(4)}",
                {"User-Agent": ""},
                to=cfg.to,
            )
            su_leak = (
                su_code in (200, 500, 502)
                or b"3x-ui" in su_body.lower()
                or "127.0.0.1" in su_hdr.get("location", "")
                or (su_code == 404 and abs(len(su_body) - len(rnd_body)) > 40)
            )
            items.append(
                Check(
                    "R5-05",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Изоляция SUB_PATH (Empty-UA & Error Intercept)",
                    "MEDIUM",
                    "WARN" if su_leak else "PASS",
                    f"GET <SUB_PATH>rnd (empty UA) -> HTTP {su_code} ({len(su_body)}B) vs эталон {rnd_code} ({len(rnd_body)}B)"
                    + (" — отличие от Nginx 404" if su_leak else ""),
                    "Добавьте proxy_intercept_errors on; error_page 400 404 ... /404.html в location SUB_PATH" if su_leak else "",
                    pub_title="Изоляция эндпоинта подписок (Error Intercept)",
                )
            )
        except Exception as e:
            items.append(Check("R5-05", "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH", "Изоляция SUB_PATH (Empty-UA & Error Intercept)", "MEDIUM", "WARN", f"Ошибка проверки SUB_PATH: {e}", pub_title="Изоляция эндпоинта подписок (Error Intercept)"))

    if cfg.en_agh and cfg.agh_dom:
        wq = dns_wire("example.com")
        b64q = base64.urlsafe_b64encode(wq).decode("ascii").rstrip("=")
        try:
            ar, ahr, abr, _, _ = http_sni(cfg.ip, cfg.agh_dom, "GET", "/", to=cfg.to)
            adg, _, _, _, _ = http_sni(cfg.ip, cfg.agh_dom, "GET", f"/dns-query?dns={b64q}", {"Accept": "application/dns-message"}, to=cfg.to)
            adp, _, _, _, _ = http_sni(cfg.ip, cfg.agh_dom, "POST", "/dns-query", {"Content-Type": "application/dns-message"}, wq, to=cfg.to)
            root_ok = ar == 404 and "www-authenticate" not in ahr and b"adguard" not in abr.lower()
            items.append(
                Check(
                    "R5-02",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    f"Скрытие админки {cfg.agh_dom} под 404",
                    "CRITICAL",
                    "PASS" if root_ok else "FAIL",
                    f"GET / -> {ar}" + ("" if root_ok else " (ОБНАРУЖЕНА АДМИНКА!)"),
                    pub_title="Скрытие веб-админки DoH под 404",
                )
            )
            open_doh_targets: List[str] = []
            if adg == 200 or adp == 200:
                open_doh_targets.append(f"{cfg.agh_dom}(GET={adg},POST={adp})")
            if doh_dom:
                _bcid = f"invalid-audit-{secrets.token_hex(4)}"
                _bdg, _, _, _, _ = http_sni(doh_ip, doh_dom, "GET", f"/dns-query/{_bcid}?dns={b64q}", {"Accept": "application/dns-message"}, to=cfg.to)
                if _bdg == 200:
                    open_doh_targets.append(f"{doh_dom}/fake-cid(GET={_bdg})")
            if is_dual_iso and doh_dom and doh_dom != cfg.agh_dom:
                ndg, _, _, _, _ = http_sni(doh_ip, doh_dom, "GET", f"/dns-query?dns={b64q}", {"Accept": "application/dns-message"}, to=cfg.to)
                ndp, _, _, _, _ = http_sni(doh_ip, doh_dom, "POST", "/dns-query", {"Content-Type": "application/dns-message"}, wq, to=cfg.to)
                if ndg == 200 or ndp == 200:
                    open_doh_targets.append(f"{doh_dom}(GET={ndg},POST={ndp})")
            open_doh = bool(open_doh_targets)
            items.append(
                Check(
                    "R5-03",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Проверка на Open DoH Resolver (/dns-query)",
                    "HIGH",
                    "WARN" if open_doh else "PASS",
                    f"ПУБЛИЧНЫЙ /dns-query ОТКРЫТ БЕЗ ClientID ({open_doh_targets}) — риск DNS-абуза!"
                    if open_doh
                    else f"Публичный /dns-query закрыт (GET={adg}, POST={adp}" + (", IP2 OK)." if (is_dual_iso and doh_dom and doh_dom != cfg.agh_dom) else ")."),
                    "Ограничьте location /dns-query (return 404)" if open_doh else "",
                    "Open DoH Resolver доступен любому без ClientID!" if open_doh else "Публичный DoH закрыт",
                    "Проверка на Open DoH Resolver (/dns-query)",
                )
            )
            if cfg.agh_cid and doh_dom:
                ac, ahc, abc, _, _ = http_sni(
                    doh_ip,
                    doh_dom,
                    "GET",
                    f"/dns-query/{cfg.agh_cid}?dns={b64q}",
                    {"Accept": "application/dns-message"},
                    to=cfg.to,
                )
                items.append(
                    Check(
                        "R5-04",
                        "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                        f"DoH-резолв с ClientID ({cfg.agh_cid})",
                        "MEDIUM",
                        "PASS" if (ac == 200 and len(abc) > 12) else "FAIL",
                        f"HTTP {ac}, {len(abc)}B, CT={ahc.get('content-type')}",
                        pub_title="DoH-резолв с ClientID",
                    )
                )
        except Exception as e:
            items.append(
                Check(
                    "R5-02",
                    "R5. xHTTP (ML-KEM-768), Sub-Oracle & AdGuard DoH",
                    "Проверка AGH DoH",
                    "HIGH",
                    "WARN",
                    f"Ошибка: {e}",
                    pub_title="Проверка AGH DoH",
                )
            )

    if cfg.hy2_p > 0:
        dc = secrets.token_bytes(8)
        sc_b = secrets.token_bytes(8)
        pkt = bytes([0xC0]) + struct.pack(">I", 0x0A0A0A0A) + bytes([len(dc)]) + dc + bytes([len(sc_b)]) + sc_b
        pkt += secrets.token_bytes(1200 - len(pkt))
        u_st, resp = udp_probe(node_ip, cfg.hy2_p, pkt, 1.5)
        if u_st == "DATA":
            is_vn = len(resp) >= 7 and resp[1:5] == b"\x00\x00\x00\x00"
            amp = len(resp) > len(pkt)
            items.append(
                Check(
                    "R6-01",
                    "R6. Активные UDP DPI-зонды (ТСПУ)",
                    f"Hysteria 2 QUIC GREASE Probe (:{cfg.hy2_p}/udp)",
                    "INFO",
                    "WARN" if amp else "PASS",
                    f"{'RFC 9000 QUIC Version Negotiation' if is_vn else 'UDP ответ'} ({len(resp)}B <= {len(pkt)}B, без амплификации).",
                    view=f"UDP {cfg.hy2_p} распознаётся как QUIC",
                    pub_title="Hysteria 2 QUIC GREASE Probe (без усиления)",
                )
            )
        elif u_st == "TIMEOUT":
            items.append(
                Check(
                    "R6-01",
                    "R6. Активные UDP DPI-зонды (ТСПУ)",
                    f"Hysteria 2 QUIC Probe (:{cfg.hy2_p}/udp)",
                    "MEDIUM",
                    "WARN",
                    "Таймаут ответа на QUIC GREASE.",
                    pub_title="Hysteria 2 QUIC Probe (UDP)",
                )
            )
        else:
            items.append(
                Check(
                    "R6-01",
                    "R6. Активные UDP DPI-зонды (ТСПУ)",
                    f"Hysteria 2 QUIC Probe (:{cfg.hy2_p}/udp)",
                    "HIGH",
                    "FAIL",
                    f"Ошибка {u_st} — служба Hy2 не отвечает!",
                    pub_title="Hysteria 2 QUIC Probe (UDP)",
                )
            )

        hy_obfs = "QUIC_RAW"
        if cfg.db:
            try:
                _cn_hy = sqlite3.connect(f"file:{cfg.db}?mode=ro", uri=True, timeout=3.0)
                _hy_cols = {r[1] for r in _cn_hy.execute("PRAGMA table_info(inbounds)")}
                _hy_nc = " AND (node_id IS NULL OR node_id = 0)" if "node_id" in _hy_cols else ""
                _hy_pr: List[str] = []
                if "origin_node_guid" in _hy_cols:
                    _pg_hy = _cn_hy.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
                    _pg_hv = str(_pg_hy[0]).strip() if _pg_hy and _pg_hy[0] else ""
                    if _pg_hv:
                        _hy_nc += " AND (origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)"
                        _hy_pr.append(_pg_hv)
                    else:
                        _hy_nc += " AND (origin_node_guid IS NULL OR origin_node_guid = '')"
                _rh_ob = _cn_hy.execute(f"SELECT stream_settings FROM inbounds WHERE protocol='hysteria' AND enable=1{_hy_nc} LIMIT 1", _hy_pr).fetchone()
                _cn_hy.close()
                if _rh_ob and _rh_ob[0]:
                    _st_hy = json.loads(_rh_ob[0])
                    _fm_hy = str(_st_hy.get("finalmask") or _st_hy.get("hysteriaSettings", {}).get("obfs") or "")
                    if "salamander" in _fm_hy.lower():
                        hy_obfs = "SALAMANDER"
            except Exception:
                pass
        if u_st == "DATA" and hy_obfs == "QUIC_RAW":
            items.append(
                Check(
                    "R6-03",
                    "R6. Активные UDP DPI-зонды (ТСПУ)",
                    f"Режим обфускации Hysteria 2 (:{cfg.hy2_p}/udp)",
                    "INFO",
                    "PASS",
                    "Открытый QUIC v1 (без Salamander — при блокировке QUIC на ТСПУ рекомендуется включить Salamander).",
                    pub_title="Режим обфускации Hysteria 2 (QUIC / Salamander)",
                )
            )
        elif hy_obfs == "SALAMANDER":
            items.append(
                Check(
                    "R6-03",
                    "R6. Активные UDP DPI-зонды (ТСПУ)",
                    f"Режим обфускации Hysteria 2 (:{cfg.hy2_p}/udp)",
                    "INFO",
                    "PASS" if u_st == "TIMEOUT" else "WARN",
                    f"Активен Salamander ({'Silent Drop на голый QUIC' if u_st == 'TIMEOUT' else 'ответ на QUIC при Salamander'})",
                    pub_title="Режим обфускации Hysteria 2 (QUIC / Salamander)",
                )
            )

    awg_t = [("AWG-Native", cfg.nawg_p), ("AWG-v3", cfg.awg3_p)]
    awg_f: List[str] = []
    awg_ok: List[str] = []
    probes: List[Tuple[str, bytes]] = [
        ("WG1", b"\x01\x00\x00\x00" + secrets.token_bytes(144)),
        ("Junk64", secrets.token_bytes(64)),
        ("STUN", b"\x00\x01\x00\x00\x21\x12\xa4\x42" + secrets.token_bytes(12)),
        ("QUIC", b"\xc0\x00\x00\x01\x08" + secrets.token_bytes(1195)),
    ]
    for lbl, up in awg_t:
        if up <= 0:
            continue
        awg_ok.append(f"{lbl}:{up}")
        for pn, pload in probes:
            u_st, r_udp = udp_probe(node_ip, up, pload, 0.9)
            if u_st == "DATA":
                awg_f.append(f"{lbl}:{up}({pn})->{len(r_udp)}B")
            elif u_st != "TIMEOUT":
                awg_f.append(f"{lbl}:{up}->{u_st}")
    if awg_ok:
        items.append(
            Check(
                "R6-02",
                "R6. Активные UDP DPI-зонды (ТСПУ)",
                f"AmneziaWG Silent Drop ({', '.join(awg_ok)})",
                "HIGH",
                "FAIL" if awg_f else "PASS",
                f"Утечки/ошибки: {awg_f}"
                if awg_f
                else "100% Silent Drop на все 4 DPI-сигнатуры (WG-Type1, Junk-64B, STUN, QUIC).",
                view="Полная UDP-невидимость (Silent Drop)" if not awg_f else f"UDP аномалия: {awg_f[0]}",
                pub_title="AmneziaWG Silent Drop (UDP)",
            )
        )
    return items


def run_local_checks(cfg: Cfg) -> List[Check]:
    items: List[Check] = []

    _m_arch = os.uname().machine.lower()
    _arch_names = ("xray-linux-arm64", "xray-linux-arm64-v8a", "xray") if _m_arch in ("aarch64", "arm64") else ("xray-linux-amd64", "xray")
    xb_cands = [os.path.join(cfg.xui_bin, n) for n in _arch_names] + [os.path.join("/usr/local/x-ui/bin", n) for n in _arch_names]
    xb = next((p for p in xb_cands if os.path.exists(p)), os.path.join(cfg.xui_bin, _arch_names[0]))
    xray_ver_str = "unknown"
    if os.path.exists(xb):
        rc_xv, out_xv, _ = cmd([xb, "version"], 4)
        if rc_xv == 0 and out_xv:
            m_xv = re.search(r"\b(\d+\.\d+\.\d+)\b", out_xv.splitlines()[0])
            if m_xv:
                xray_ver_str = m_xv.group(1)
    stale_alias_note = ""
    _xray_alias = os.path.join(cfg.xui_bin, "xray")
    if os.path.exists(_xray_alias) and not os.path.islink(_xray_alias) and os.path.realpath(_xray_alias) != os.path.realpath(xb):
        rc_xa, out_xa, _ = cmd([_xray_alias, "version"], 4)
        m_xa = re.search(r"\b(\d+\.\d+\.\d+)\b", out_xa.splitlines()[0]) if (rc_xa == 0 and out_xa) else None
        if m_xa and m_xa.group(1) != xray_ver_str:
            stale_alias_note = f"; расхождение копии xray={m_xa.group(1)} (замените на симлинк -> {os.path.basename(xb)})"

    xv_t = parse_semver(xray_ver_str)
    xv_ok = xv_t is not None and xv_t >= (26, 10, 31)
    xv_latest = xv_t is not None and xv_t >= (26, 12, 22)
    items.append(
        Check(
            "L1-07",
            "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
            "Актуальность версии Xray-core (PQ, Go MPTCP surface для CVE-2026-98432, 3X-UI v3.13 sync)",
            "CRITICAL" if (xv_t is not None and xv_t < (26, 10, 31)) else "LOW",
            "FAIL" if (xv_t is not None and not xv_ok) else ("WARN" if (not xv_latest or stale_alias_note) else "PASS"),
            f"Xray-core v{xray_ver_str} [{os.path.basename(xb)}] ({'актуален >= v26.12.22' if xv_latest else ('OK, рекомендуется >= v26.12.22 под 3X-UI v3.13.5' if xv_ok else 'устаревший релиз; CVE-2026-98432 — баг ядра Linux, требуется обновление ядра и net.mptcp.enabled=0!')}){stale_alias_note}",
            "Обновите Xray-core до >= v26.12.22 и свяжите алиас xray симлинком" if (not xv_latest or stale_alias_note) else "",
            pub_title="Актуальность ядра Xray-core (>= v26.12.22)",
        )
    )

    if cfg.db:
        try:
            cn = sqlite3.connect(f"file:{cfg.db}?mode=ro", uri=True, timeout=3.0)
            ib_cols_l = {r[1] for r in cn.execute("PRAGMA table_info(inbounds)")}
            nc_l_parts: List[str] = []
            nc_l_params: List[str] = []
            if "node_id" in ib_cols_l:
                nc_l_parts.append("(node_id IS NULL OR node_id = 0)")
            if "origin_node_guid" in ib_cols_l:
                pg_rl = cn.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
                pg_vl = str(pg_rl[0]).strip() if pg_rl and pg_rl[0] else ""
                if pg_vl:
                    nc_l_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)")
                    nc_l_params.append(pg_vl)
                else:
                    nc_l_parts.append("(origin_node_guid IS NULL OR origin_node_guid = '')")
            nc_l = (" AND " + " AND ".join(nc_l_parts)) if nc_l_parts else ""
            rx_rows = cn.execute(
                f"SELECT tag, listen, settings, stream_settings FROM inbounds WHERE enable=1 AND protocol='vless' AND stream_settings LIKE '%xhttp%'{nc_l} ORDER BY id ASC",
                nc_l_params,
            ).fetchall()
            if rx_rows:
                errs: List[str] = []
                for x_tag, x_lis_raw, x_s_raw, x_st_raw in rx_rows:
                    pfx = f"{x_tag}:" if len(rx_rows) > 1 else ""
                    x_listen = str(x_lis_raw or "").strip()
                    xs = json.loads(x_s_raw)
                    xst = json.loads(x_st_raw)
                    xh = xst.get("xhttpSettings", {})
                    xm = xh.get("xmux", {})
                    ep = (xst.get("externalProxy") or [{}])[0]
                    if x_listen not in ("127.0.0.1", "::1") and not x_listen.startswith("/"):
                        errs.append(f"{pfx}listen={x_listen or '0.0.0.0'}!=127.0.0.1(риск_Xray_#7508)")
                    has_pq = str(xs.get("decryption", "")).startswith("mlkem768")
                    if not has_pq:
                        errs.append(f"{pfx}нет mlkem768")
                    elif any(c.get("flow") != "xtls-rprx-vision" for c in xs.get("clients", []) if isinstance(c, dict) and c.get("enable", True)):
                        errs.append(f"{pfx}нет flow xtls-rprx-vision")
                    if (
                        xh.get("mode") != "stream-one"
                        or not xh.get("xPaddingObfsMode")
                        or xh.get("xPaddingKey") != "X-Amz-Meta-Trace"
                        or xh.get("xPaddingBytes") != "120-1120"
                    ):
                        errs.append(f"{pfx}отклонение xhttpSettings/padding")
                    if xm.get("hKeepAlivePeriod") != 3000 or xm.get("maxConnections") not in ("1-3", "2-3"):
                        errs.append(f"{pfx}xmux")
                    if ep.get("alpn") != ["h2"] or ep.get("fingerprint") != "firefox":
                        errs.append(f"{pfx}externalProxy")
                items.append(
                    Check(
                        "L1-01",
                        "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                        "Эталон xHTTP (ML-KEM-768 + Vision + Padding + listen 127.0.0.1)",
                        "CRITICAL",
                        "FAIL" if errs else "PASS",
                        f"Ошибки: {errs}"
                        if errs
                        else f"Эталон xHTTP соблюдён для всех ({len(rx_rows)}) инбаундов (ML-KEM-768, Vision, X-Amz-Meta-Trace 120-1120, stream-one, xmux 3000s, h2, firefox, listen=127.0.0.1).",
                        "Исправьте xHTTP-параметры и закрепите listen=127.0.0.1 в x-ui.db" if errs else "",
                        pub_title="Эталон xHTTP (ML-KEM-768 + Vision + xmux + listen)",
                    )
                )

            rh = cn.execute(f"SELECT stream_settings FROM inbounds WHERE enable=1 AND protocol='hysteria'{nc_l} LIMIT 1", nc_l_params).fetchone()
            if rh:
                mq = json.loads(rh[0]).get("hysteriaSettings", {}).get("masquerade", {})
                murl = str(mq.get("url", ""))
                if "127.0.0.1:8088" in murl:
                    st_m8 = raw_tcp("127.0.0.1", 8088, b"GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", 1.5)[0]
                    items.append(Check("L1-02", "L1. Стек Nginx 1.31.11+ & Xray v26.12.22", "Hysteria 2 Masquerade Origin (:8088)", "HIGH", "PASS" if st_m8 == "DATA" else "FAIL", f"Masquerade={murl} -> {'HTTP ответ OK' if st_m8 == 'DATA' else f'нет ответа ({st_m8})'}", "Проверьте server { listen 127.0.0.1:8088 } в /etc/nginx/conf.d/01-main.conf" if st_m8 != "DATA" else "", pub_title="Hysteria 2 Masquerade Origin"))
                elif "127.0.0.1:80" in murl:
                    st_m = raw_tcp("127.0.0.1", 80, b"GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", 1.5)[0]
                    is_444 = st_m in ("EOF_SILENT", "TCP_RST")
                    items.append(
                        Check(
                            "L1-02",
                            "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                            "Hysteria 2 Masquerade Origin",
                            "HIGH",
                            "WARN" if is_444 else "PASS",
                            f"Masquerade={murl}: порт 80 рвёт TCP (444 Drop) -> риск 502!" if is_444 else f"Masquerade={murl} отвечает штатно.",
                            "Направьте masquerade на 127.0.0.1:8088" if is_444 else "",
                            pub_title="Hysteria 2 Masquerade Origin",
                        )
                    )

            r_rows = cn.execute(
                f"SELECT tag, listen, stream_settings FROM inbounds WHERE enable=1 AND protocol='vless' AND stream_settings LIKE '%reality%'{nc_l}",
                nc_l_params,
            ).fetchall()
            if r_rows:
                ap_bad: List[str] = []
                gfw_warn: List[str] = []
                for r_tag, r_listen, r_raw in r_rows:
                    rs = json.loads(r_raw).get("realitySettings", {})
                    snames = rs.get("serverNames", [])
                    if "" in snames or not snames:
                        ap_bad.append(f"{r_tag}:empty_serverNames(#7280)")
                    dest = str(rs.get("dest", rs.get("target", "")))
                    xver = int(rs.get("xver", 0) or 0)
                    if dest == "127.0.0.1:9443" and xver != 1:
                        ap_bad.append(f"{r_tag}:xver={xver}!=1")
                    elif dest and dest != "127.0.0.1:9443" and xver != 0:
                        ap_bad.append(f"{r_tag}:classic_xver={xver}!=0")
                    if str(r_listen or "").strip() not in ("127.0.0.1", "::1"):
                        ap_bad.append(f"{r_tag}:listen={r_listen or '0.0.0.0'}!=127.0.0.1")
                    rs_set = rs.get("settings", {})
                    fp_val = str(rs_set.get("fingerprint", "")).strip().lower()
                    if fp_val and fp_val not in PQ_COMPAT_FPS:
                        gfw_warn.append(f"{r_tag}:fp={fp_val}(не_PQ_для_Xray_26.9.8+)")
                    if str(rs.get("mldsa65Seed", "")).strip() and not str(rs_set.get("mldsa65Verify", "")).strip():
                        ap_bad.append(f"{r_tag}:mldsa65Seed_без_mldsa65Verify")
                    mc_ver = str(rs.get("minClientVer") or "").strip()
                    if mc_ver not in ("", "0.0.0", "1.1.1"):
                        gfw_warn.append(f"{r_tag}:minClientVer={mc_ver}")
                items.append(
                    Check(
                        "L1-04",
                        "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                        "Аудит REALITY (Aparecium #7280, xver, PQ fingerprint, listen)",
                        "CRITICAL" if ap_bad else "LOW",
                        "FAIL" if ap_bad else ("WARN" if gfw_warn else "PASS"),
                        f"Критично: {ap_bad}"
                        if ap_bad
                        else (
                            f"Замечания: {gfw_warn} (empty-SNI #7280 и listen=127.0.0.1 защищены)."
                            if gfw_warn
                            else "serverNames без пустых строк (#7280 OK), listen=127.0.0.1, xver и PQ fingerprint корректны."
                        ),
                        "Уберите '' из serverNames, проверьте xver и listen=127.0.0.1"
                        if ap_bad
                        else ("Установите fingerprint='chrome' или 'firefox' для PQ X25519MLKEM768" if gfw_warn else ""),
                        pub_title="Аудит REALITY (Aparecium #7280, xver, PQ, listen)",
                    )
                )

            db_err_l8: List[str] = []
            db_warn_l8: List[str] = []
            ic_row = cn.execute("PRAGMA integrity_check").fetchone()
            if not ic_row or str(ic_row[0]).lower() != "ok":
                db_err_l8.append(f"integrity_check={ic_row[0] if ic_row else 'none'}")
            tbls_l8 = {r[0] for r in cn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            if "client_traffics" in tbls_l8 and "inbounds" in tbls_l8:
                oc_t = cn.execute("SELECT COUNT(*) FROM client_traffics WHERE inbound_id NOT IN (SELECT id FROM inbounds)").fetchone()[0]
                if oc_t > 0:
                    db_err_l8.append(f"orphan_client_traffics={oc_t}")
            if "client_inbounds" in tbls_l8 and "inbounds" in tbls_l8 and "clients" in tbls_l8:
                oc_i = cn.execute("SELECT COUNT(*) FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds) OR client_id NOT IN (SELECT id FROM clients) OR inbound_id <= 0 OR client_id <= 0").fetchone()[0]
                if oc_i > 0:
                    db_err_l8.append(f"orphan_client_inbounds={oc_i}")
                ci_cols_l8 = {r[1] for r in cn.execute("PRAGMA table_info(client_inbounds)")}
                if "incarnation" in ci_cols_l8:
                    empty_inc = cn.execute("SELECT COUNT(*) FROM client_inbounds WHERE incarnation IS NULL OR incarnation = ''").fetchone()[0]
                    if empty_inc > 0:
                        db_warn_l8.append(f"empty_incarnation={empty_inc}")
            if "clients" in tbls_l8:
                cl_cols_l8 = {r[1] for r in cn.execute("PRAGMA table_info(clients)")}
                if "group" in cl_cols_l8:
                    db_warn_l8.append("legacy_group_column")
            if "settings" in tbls_l8:
                has_sub_rm = cn.execute("SELECT 1 FROM settings WHERE key='subRemarkModel' LIMIT 1").fetchone() is not None
                has_rt = cn.execute("SELECT 1 FROM settings WHERE key='remarkTemplate' LIMIT 1").fetchone() is not None
                if has_sub_rm:
                    db_warn_l8.append("legacy_subRemarkModel")
                if not has_rt:
                    db_warn_l8.append("missing_remarkTemplate")
            if not os.path.isfile("/usr/bin/x-ui"):
                db_warn_l8.append("missing_/usr/bin/x-ui")
            items.append(
                Check(
                    "L1-08",
                    "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                    "Целостность x-ui.db (сироты, триггеры 3.13, remarkTemplate)",
                    "HIGH" if db_err_l8 else "LOW",
                    "FAIL" if db_err_l8 else ("WARN" if db_warn_l8 else "PASS"),
                    f"Критические ошибки БД: {db_err_l8}"
                    if db_err_l8
                    else (f"Замечания БД: {db_warn_l8}" if db_warn_l8 else "integrity_check=ok, сирот=0, remarkTemplate и схема 3X-UI согласованы."),
                    "Выполните санацию x-ui.db / обновление через /root/install.sh" if (db_err_l8 or db_warn_l8) else "",
                    pub_title="Целостность БД x-ui.db и паритет 3X-UI",
                )
            )
            cn.close()
        except Exception as e:
            items.append(
                Check(
                    "L1-01",
                    "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                    "Аудит БД x-ui.db",
                    "HIGH",
                    "WARN",
                    f"Ошибка БД: {e}",
                    pub_title="Аудит БД x-ui.db",
                )
            )

    ng_err: List[str] = []
    rc_nt, _, e_nt = cmd(["nginx", "-t"], 5)
    if rc_nt != 0:
        ng_err.append(f"nginx -t: {e_nt.strip()}")
    if os.path.exists("/etc/nginx/conf.d/01-main.conf") and cfg.xhttp_p:
        m1 = read_text_safe("/etc/nginx/conf.d/01-main.conf")
        for req in ("http2 on;", "proxy_http_version 2;", "proxy_request_buffering off;", "proxy_buffering off;"):
            if req not in m1:
                ng_err.append(f"нет {req}")
        if "$xhttp_allow" not in m1 and "if ($request_method != POST)" not in m1:
            ng_err.append("нет фильтра POST-only/HTTP2 для xHTTP")
        elif "$xhttp_allow" in m1 and "$xhttp_allow" not in read_text_safe("/etc/nginx/nginx.conf"):
            ng_err.append("map $xhttp_allow отсутствует в nginx.conf")
    _xcfg_p = os.path.join(cfg.xui_bin, "config.json")
    rc_xt, _, e_xt = (
        cmd([xb, "-test", "-config", _xcfg_p], 6, env={**os.environ, "XRAY_LOCATION_ASSET": cfg.xui_bin})
        if os.path.exists(xb)
        else (-1, "", "нет xray")
    )
    _gs_path = os.path.join(cfg.xui_bin, "geosite.dat")
    _gi_path = os.path.join(cfg.xui_bin, "geoip.dat")
    geo_ok = os.path.isfile(_gi_path) and os.path.isfile(_gs_path)
    _geo_notes: List[str] = []
    if os.path.isfile(_gs_path):
        _gs_mb = os.path.getsize(_gs_path) / (1024 * 1024)
        if _gs_mb < 10.0:
            _geo_notes.append(f"geosite.dat={_gs_mb:.1f}MB(вероятно_v2fly_вместо_Loyalsoldier)")
    _mem_tot_mb = 1024
    _mm_g = re.search(r"^MemTotal:\s+(\d+)\s+kB", read_text_safe("/proc/meminfo"), re.M)
    if _mm_g:
        _mem_tot_mb = int(_mm_g.group(1)) // 1024
    _miss_reg = [fn for fn in ("geoip_RU.dat", "geosite_RU.dat", "geoip_IR.dat", "geosite_IR.dat") if not os.path.isfile(os.path.join(cfg.xui_bin, fn))]
    if _miss_reg and _mem_tot_mb >= 1400:
        _geo_notes.append(f"missing_regional={_miss_reg}")
    items.append(
        Check(
            "L1-03",
            "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
            "Nginx H2 Proxy, xray -test и геобазы",
            "HIGH",
            "FAIL" if (ng_err or rc_xt != 0) else ("WARN" if (not geo_ok or _geo_notes) else "PASS"),
            f"nginx_err={ng_err}, xray_rc={rc_xt} ({e_xt.strip()}), geo_ok={geo_ok}" + (f", notes={_geo_notes}" if _geo_notes else ""),
            "Сохраните Loyalsoldier и региональные *.dat из архива 3X-UI" if (not geo_ok or _geo_notes) else "",
            pub_title="Nginx H2 Proxy, xray -test и геобазы",
        )
    )

    _, _, nv_err = cmd(["nginx", "-v"], 3)
    m_nv = parse_semver(nv_err or "")
    ng_ver_str = f"{m_nv[0]}.{m_nv[1]}.{m_nv[2]}" if m_nv else "0.0.0"
    ng_patched = False
    if m_nv:
        maj, mn, pat = m_nv
        if maj > 1 or (mn % 2 == 1 and (maj, mn, pat) >= (1, 31, 11)) or (mn % 2 == 0 and (maj, mn, pat) >= (1, 30, 9)):
            ng_patched = True
    sctp_mod = bool(re.search(r"^sctp\b", read_text_safe("/proc/modules"), re.M))
    sctp_proto = bool(re.search(r"^SCTP\b", read_text_safe("/proc/net/protocols"), re.M | re.I))
    sctp_loaded = sctp_mod or sctp_proto
    modprobe_txt = "".join(read_text_safe(f) for f in glob.glob("/etc/modprobe.d/*.conf") if os.path.isfile(f))
    sctp_blocked = bool(re.search(r"^[ \t]*install\s+sctp\s+/bin/(false|true)|^[ \t]*blacklist\s+sctp", modprobe_txt, re.M))
    items.append(
        Check(
            "L1-05",
            "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
            "Nginx CVE (1.31.11 auth_request/NGINX2Root) и ядро SCTP",
            "CRITICAL" if (not ng_patched or sctp_loaded) else "MEDIUM",
            "FAIL" if (not ng_patched or sctp_loaded) else ("WARN" if not sctp_blocked else "PASS"),
            f"nginx={ng_ver_str} ({'OK (>=1.31.11/1.30.9 patched)' if ng_patched else 'УЯЗВИМ к CVE-2026-137663 / NGINX2Root!'}), sctp_active={sctp_loaded}, sctp_blacklisted={sctp_blocked}",
            "Обновите nginx >= 1.31.11 (mainline) / 1.30.9 (stable) и заблокируйте sctp в /etc/modprobe.d/99-disable-sctp.conf"
            if (not ng_patched or not sctp_blocked)
            else "",
            pub_title="Защита Nginx (CVE 12.2026) и ядра SCTP",
        )
    )

    if os.path.exists(_xcfg_p):
        try:
            xcfg = json.loads(read_text_safe(_xcfg_p))
            obs: Set[str] = {str(o.get("tag")) for o in xcfg.get("outbounds", []) if isinstance(o, dict) and o.get("tag")}
            if isinstance(xcfg.get("api"), dict) and xcfg["api"].get("tag"):
                obs.add(str(xcfg["api"]["tag"]))
            _mkeys_l1 = ("domain", "ip", "port", "sourcePort", "network", "source", "sourceIP", "user", "inboundTag", "protocol", "attrs", "vlessRoute", "process")
            orphans = [
                r.get("outboundTag")
                for r in xcfg.get("routing", {}).get("rules", [])
                if isinstance(r, dict) and r.get("enabled", True) and r.get("outboundTag") and r.get("outboundTag") not in obs
            ]
            empty_rules = [
                idx_r
                for idx_r, r in enumerate(xcfg.get("routing", {}).get("rules", []))
                if isinstance(r, dict) and r.get("enabled", True) and r.get("type", "field") == "field" and not any(bool(r.get(mk)) for mk in _mkeys_l1)
            ]
            dir_ob = next((o for o in xcfg.get("outbounds", []) if isinstance(o, dict) and o.get("tag") == "direct"), {})
            depr_ds = bool(dir_ob.get("settings", {}).get("domainStrategy"))
            v4_ok = dir_ob.get("streamSettings", {}).get("sockopt", {}).get("domainStrategy") in ("UseIPv4", "ForceIPv4") or depr_ds
            items.append(
                Check(
                    "L1-06",
                    "L1. Стек Nginx 1.31.11+ & Xray v26.12.22",
                    "Целостность routing.rules, IPv4 sockopt и отказ от deprecated freedom.domainStrategy",
                    "HIGH" if empty_rules else "MEDIUM",
                    "FAIL" if empty_rules else ("WARN" if (orphans or not v4_ok or depr_ds) else "PASS"),
                    f"Осиротевшие outboundTag={orphans}, пустые правила={empty_rules}, direct_v4={v4_ok}, deprecated_freedom_ds={depr_ds}"
                    if (orphans or empty_rules or not v4_ok or depr_ds)
                    else "Все outboundTag валидны, пустых правил нет, sockopt.domainStrategy активен без deprecated полей.",
                    "Удалите пустые правила или deprecated settings.domainStrategy в direct outbound" if (orphans or empty_rules or depr_ds) else "",
                    pub_title="Целостность Xray routing и sockopt IPv4",
                )
            )
        except Exception:
            pass

    if cfg.en_nawg and os.path.exists("/etc/amnezia/amneziawg/awg0.conf"):
        at = read_text_safe("/etc/amnezia/amneziawg/awg0.conf")

        def get_awg_int(k: str) -> int:
            m = re.search(rf"^\s*{k}\s*=\s*(\d+)", at, re.M | re.I)
            return int(m.group(1)) if m else 0

        def get_awg_str(k: str) -> str:
            m = re.search(rf"^\s*{k}\s*=\s*([^\r\n#]+)", at, re.M | re.I)
            return m.group(1).strip() if m else ""

        i_list = [get_awg_str(ik) for ik in ("I1", "I2", "I3", "I4", "I5") if get_awg_str(ik)]
        hpk_val = get_awg_str("HeaderProtectionKey")
        items.append(
            validate_awg_params(
                "awg0",
                get_awg_int("S1"),
                get_awg_int("S2"),
                get_awg_int("S3"),
                get_awg_int("S4"),
                get_awg_int("Jc"),
                [get_awg_str("H1"), get_awg_str("H2"), get_awg_str("H3"), get_awg_str("H4")],
                get_awg_int("MTU"),
                bool(get_awg_str("I1")),
                i_list,
                hpk_val,
            )
        )

    if cfg.db and cfg.awg3_p > 0:
        try:
            _cn_awg = sqlite3.connect(f"file:{cfg.db}?mode=ro", uri=True, timeout=3.0)
            _ib_c_awg = {r[1] for r in _cn_awg.execute("PRAGMA table_info(inbounds)")}
            _nc_awg = " AND (node_id IS NULL OR node_id = 0)" if "node_id" in _ib_c_awg else ""
            _nc_awg_p: List[str] = []
            if "origin_node_guid" in _ib_c_awg:
                _pg_awg = _cn_awg.execute("SELECT value FROM settings WHERE key='panelGuid' LIMIT 1").fetchone()
                _pg_awgv = str(_pg_awg[0]).strip() if _pg_awg and _pg_awg[0] else ""
                if _pg_awgv:
                    _nc_awg += " AND (origin_node_guid IS NULL OR origin_node_guid = '' OR origin_node_guid = ?)"
                    _nc_awg_p.append(_pg_awgv)
                else:
                    _nc_awg += " AND (origin_node_guid IS NULL OR origin_node_guid = '')"
            row = _cn_awg.execute(f"SELECT settings FROM inbounds WHERE enable=1 AND protocol='amneziawg'{_nc_awg} LIMIT 1", _nc_awg_p).fetchone()
            _cn_awg.close()
            if row:
                sv = json.loads(row[0]).get("server", {})
                hs_v = [sv.get(k, "") for k in ("h1", "h2", "h3", "h4")]
                i_vals_3 = [str(sv.get(k, "")).strip() for k in ("i1", "i2", "i3", "i4", "i5") if str(sv.get(k, "")).strip()]
                hpk_3 = str(sv.get("headerProtectionKey", "")).strip()
                items.append(
                    validate_awg_params(
                        "AWG-v3",
                        int(sv.get("s1", 0) or 0),
                        int(sv.get("s2", 0) or 0),
                        int(sv.get("s3", 0) or 0),
                        int(sv.get("s4", 0) or 0),
                        int(sv.get("jc", 0) or 0),
                        hs_v,
                        int(sv.get("mtu", 0) or 0),
                        bool(str(sv.get("i1", "")).strip()),
                        i_vals_3,
                        hpk_3,
                    )
                )
        except Exception:
            pass

    _, ss_u, _ = cmd(["ss", "-ulnp"], 4)
    stubs = [ln.strip() for ln in ss_u.splitlines() if re.search(r"127\.0\.0\.5[34]\b", ln)]
    r_ns = re.findall(r"^\s*nameserver\s+(\S+)", read_text_safe("/etc/resolv.conf"), re.M)
    if cfg.en_agh:
        _agh_live_ok = True
        if shutil.which("dig"):
            _rc_ld, _out_ld, _ = cmd(["dig", "+short", "+time=2", "+tries=1", "google.com", "@127.0.0.1"], 4)
            _agh_live_ok = (_rc_ld == 0 and bool(re.search(r"^\d+\.\d+\.\d+\.\d+$", _out_ld, re.M)))
        dns_bad = bool(stubs or r_ns != ["127.0.0.1"] or not _agh_live_ok)
        items.append(
            Check(
                "L3-01",
                "L3. Ядро, DNS Leaks, SSH & Firewall",
                "DNS-утечки ОС и systemd-resolved",
                "HIGH",
                "WARN" if dns_bad else "PASS",
                f"systemd-resolved={len(stubs)} stub, resolv.conf={r_ns}, dig@127.0.0.1={_agh_live_ok}"
                if dns_bad
                else "systemd-resolved выключен, resolv.conf=127.0.0.1, dig@127.0.0.1 OK.",
                pub_title="DNS-утечки ОС и systemd-resolved",
            )
        )

    rc_sh, out_sh, _ = cmd(["sshd", "-T"], 5)
    if rc_sh == 0:
        sm = {ln.split(None, 1)[0].lower(): ln.split(None, 1)[1].strip() for ln in out_sh.splitlines() if len(ln.split(None, 1)) == 2}
        root_ok = sm.get("permitrootlogin") in ("prohibit-password", "without-password", "no")
        pwd_ok = sm.get("passwordauthentication") == "no"
        kbd_ok = sm.get("kbdinteractiveauthentication", "no") != "yes"
        items.append(
            Check(
                "L3-02",
                "L3. Ядро, DNS Leaks, SSH & Firewall",
                "Харденинг SSH (sshd -T)",
                "HIGH" if not root_ok else "CRITICAL",
                "PASS" if (pwd_ok and kbd_ok and root_ok) else ("FAIL" if (not pwd_ok or not kbd_ok) else "WARN"),
                f"port={sm.get('port')}, PasswordAuth={sm.get('passwordauthentication')}, KbdInteractive={sm.get('kbdinteractiveauthentication')}, PermitRootLogin={sm.get('permitrootlogin')}",
                pub_title="Харденинг SSH (Pubkey-Only)",
            )
        )

    _, cc, _ = cmd(["sysctl", "-n", "net.ipv4.tcp_congestion_control"], 3)
    _, qd, _ = cmd(["sysctl", "-n", "net.core.default_qdisc"], 3)
    _, mg, _ = cmd(["iptables", "-t", "mangle", "-S"], 4)
    _, fl, _ = cmd(["iptables", "-S", "ufw-before-input"], 4)
    rc_fb, _, _ = cmd(["fail2ban-client", "status", "sshd"], 4)
    k_ok = (
        cc.strip() == "bbr"
        and qd.strip() in ("fq", "cake")
        and "--clamp-mss-to-pmtu" in mg
        and "INVALID -j DROP" in fl
        and rc_fb == 0
    )
    items.append(
        Check(
            "L3-03",
            "L3. Ядро, DNS Leaks, SSH & Firewall",
            "BBR/FQ, TCPMSS, INVALID Drop и Fail2ban",
            "HIGH",
            "PASS" if k_ok else "WARN",
            f"cc={cc.strip()}, qdisc={qd.strip()}, tcpmss={'--clamp-mss-to-pmtu' in mg}, invalid_drop={'INVALID -j DROP' in fl}, fail2ban_rc={rc_fb}",
            pub_title="BBR/FQ, TCPMSS, INVALID Drop и Fail2ban",
        )
    )

    _, v6_off, _ = cmd(["sysctl", "-n", "net.ipv6.conf.all.disable_ipv6"], 3)
    _, v6_g, _ = cmd(["ip", "-6", "addr", "show", "scope", "global"], 3)
    ufw_v6 = ""
    if os.path.exists("/etc/default/ufw"):
        m_u6 = re.search(r"^\s*IPV6=(\S+)", read_text_safe("/etc/default/ufw"), re.M)
        if m_u6:
            ufw_v6 = m_u6.group(1).lower()
    v6_asym = v6_off.strip() == "0" and bool(v6_g.strip()) and ufw_v6 == "no"
    items.append(
        Check(
            "L3-04",
            "L3. Ядро, DNS Leaks, SSH & Firewall",
            "Локальный паритет IPv6 (sysctl / UFW / global)",
            "CRITICAL" if v6_asym else "INFO",
            "FAIL" if v6_asym else "PASS",
            "Глобальный IPv6 активен при IPV6=no в /etc/default/ufw!"
            if v6_asym
            else f"disable_ipv6={v6_off.strip()}, global_v6={bool(v6_g.strip())}, ufw_ipv6={ufw_v6 or 'n/a'}",
            pub_title="Локальный паритет стека IPv6",
        )
    )

    rc_ufw, out_ufw, _ = cmd(["ufw", "status"], 4)
    rc_ss4, out_ss4, _ = cmd(["ss", "-4", "-tulnp"], 4)
    rc_ss6, out_ss6, _ = cmd(["ss", "-6", "-tulnp"], 4)
    if rc_ufw == 0 and "Status: active" in out_ufw and (rc_ss4 == 0 or rc_ss6 == 0):
        rc_b6, out_b6, _ = cmd(["sysctl", "-n", "net.ipv6.bindv6only"], 2)
        bindv6only = rc_b6 == 0 and out_b6.strip() == "1"
        live_tcp4: Set[int] = set()
        live_udp4: Set[int] = set()
        live_tcp6: Set[int] = set()
        live_udp6: Set[int] = set()
        for ln in (out_ss4.splitlines()[1:] if rc_ss4 == 0 else []):
            cols = ln.split()
            if len(cols) >= 5 and not cols[4].startswith("127."):
                m_pt = re.search(r":(\d+)$", cols[4])
                if m_pt:
                    pt_i = int(m_pt.group(1))
                    if cols[0].startswith("tcp"):
                        live_tcp4.add(pt_i)
                    elif cols[0].startswith("udp"):
                        live_udp4.add(pt_i)
        for ln in (out_ss6.splitlines()[1:] if rc_ss6 == 0 else []):
            cols = ln.split()
            if len(cols) >= 5 and not cols[4].startswith("[::1]:"):
                m_pt = re.search(r":(\d+)$", cols[4])
                if m_pt:
                    pt_i = int(m_pt.group(1))
                    addr = cols[4]
                    is_dual_v4 = (addr.startswith("[::]:") or addr.startswith("*:")) and not bindv6only
                    if cols[0].startswith("tcp"):
                        live_tcp6.add(pt_i)
                        if is_dual_v4:
                            live_tcp4.add(pt_i)
                    elif cols[0].startswith("udp"):
                        live_udp6.add(pt_i)
                        if is_dual_v4:
                            live_udp4.add(pt_i)
        dead_rules: List[str] = []
        for ln in out_ufw.splitlines():
            if " on " in ln:
                continue
            m_r = re.match(r"^\s*(?:([0-9a-fA-F.:/]+)\s+)?(\d+)/(tcp|udp)(\s+\(v6\))?\s+ALLOW\b", ln, re.I)
            if m_r:
                rp = int(m_r.group(2))
                rpr = m_r.group(3).lower()
                is_rule_v6 = bool(m_r.group(4))
                if is_rule_v6:
                    if (rpr == "tcp" and rp not in live_tcp6) or (rpr == "udp" and rp not in live_udp6):
                        dead_rules.append(f"{rp}/{rpr}(v6)")
                else:
                    if (rpr == "tcp" and rp not in live_tcp4) or (rpr == "udp" and rp not in live_udp4):
                        dead_rules.append(f"{rp}/{rpr}")
        items.append(
            Check(
                "L3-05",
                "L3. Ядро, DNS Leaks, SSH & Firewall",
                "Паритет UFW и живых сокетов ss (Anti-ICMP_UNREACH)",
                "HIGH",
                "FAIL" if dead_rules else "PASS",
                f"Открыты в UFW без процесса (риск ICMP_UNREACH): {dead_rules}"
                if dead_rules
                else "Все внешние порты UFW имеют активный слушающий сокет.",
                "Закройте мёртвые правила UFW или поднимите соответствующие службы" if dead_rules else "",
                pub_title="Паритет правил фаервола и живых сокетов",
            )
        )

    def sysctl_int(key: str) -> Optional[int]:
        rc_s, out_s, _ = cmd(["sysctl", "-n", key], 2)
        if rc_s == 0 and out_s.strip().lstrip("-").isdigit():
            return int(out_s.strip())
        return None

    mem_mb = 1024
    m_mem = re.search(r"^MemTotal:\s+(\d+)\s+kB", read_text_safe("/proc/meminfo"), re.M)
    if m_mem:
        mem_mb = int(m_mem.group(1)) // 1024
    min_buf = 16777216 if mem_mb < 750 else 67108864
    min_ct = 32768 if mem_mb < 750 else 131072

    rmem = sysctl_int("net.core.rmem_max") or 0
    wmem = sysctl_int("net.core.wmem_max") or 0
    tfo = sysctl_int("net.ipv4.tcp_fastopen") or 0
    ct_max = sysctl_int("net.netfilter.nf_conntrack_max") or 0
    mptcp_en = sysctl_int("net.mptcp.enabled")
    hl_issues: List[str] = []
    if rmem < min_buf:
        hl_issues.append(f"rmem_max={rmem}<{min_buf}")
    if wmem < min_buf:
        hl_issues.append(f"wmem_max={wmem}<{min_buf}")
    if tfo != 3:
        hl_issues.append(f"tcp_fastopen={tfo}!=3")
    if ct_max < min_ct:
        hl_issues.append(f"nf_conntrack_max={ct_max}<{min_ct}")
    if mptcp_en is not None and mptcp_en != 0:
        hl_issues.append(f"net.mptcp.enabled={mptcp_en}!=0(риск_CVE-2026-98432)")
    buf_label = "16MB Micro" if mem_mb < 750 else "64MB"
    items.append(
        Check(
            "L3-06",
            "L3. Ядро, DNS Leaks, SSH & Firewall",
            f"High-Load Tuning (буферы {buf_label}, TFO=3, conntrack) и MPTCP=0",
            "HIGH" if (mptcp_en is not None and mptcp_en != 0) else "MEDIUM",
            "FAIL" if (mptcp_en is not None and mptcp_en != 0) else ("WARN" if hl_issues else "PASS"),
            f"Отклонения: {hl_issues}"
            if hl_issues
            else f"rmem/wmem={rmem}/{wmem}, TFO=3, conntrack={ct_max}, mptcp={mptcp_en if mptcp_en is not None else 'n/a'}.",
            "Примените net.mptcp.enabled=0 и профиль /etc/sysctl.d/99-hardened-network.conf" if hl_issues else "",
            pub_title="High-Load тюнинг ядра и отключение MPTCP",
        )
    )

    zl_err: List[str] = []
    zl_info: List[str] = []
    if not os.path.exists("/etc/systemd/journald.conf.d/00-volatile.conf") or os.path.isdir("/var/log/journal"):
        zl_err.append("journald на диске")
    if cmd(["systemctl", "is-active", "--quiet", "rsyslog"], 3)[0] == 0:
        zl_err.append("rsyslog активен на диске")
    disk_sys_logs = [
        os.path.basename(lp)
        for lp in ("/var/log/auth.log", "/var/log/syslog", "/var/log/kern.log", "/var/log/daemon.log")
        if os.path.isfile(lp) and os.path.getsize(lp) > 0
    ]
    if disk_sys_logs:
        zl_err.append(f"непустые системные логи на диске: {disk_sys_logs}")
    _ngx_txts = [read_text_safe("/etc/nginx/nginx.conf")] + [read_text_safe(p) for p in glob.glob("/etc/nginx/conf.d/*.conf")]
    if os.path.exists("/etc/nginx/nginx.conf") and "access_log off;" not in _ngx_txts[0]:
        zl_err.append("nginx access_log")
    for _nt in _ngx_txts:
        for _nln in _nt.splitlines():
            _ns = _nln.strip()
            if _ns.startswith("access_log ") and not _ns.startswith("access_log off") and not _ns.startswith("access_log /dev/null"):
                zl_err.append(f"nginx active {_ns[:40]}")
                break
    if os.path.exists(_xcfg_p):
        try:
            xlog = json.loads(read_text_safe(_xcfg_p)).get("log", {})
            if str(xlog.get("access", "")).strip() not in ("none", "/dev/null"):
                zl_err.append(f"Xray log.access={xlog.get('access')!r}")
            if str(xlog.get("loglevel", "")).strip() not in ("warning", "error", "none"):
                zl_err.append(f"Xray log.loglevel={xlog.get('loglevel')!r}")
        except Exception:
            pass
    disk_agh_files = glob.glob("/opt/AdGuardHome/data/querylog.json*") + glob.glob("/opt/AdGuardHome/data/stats.db*")
    if disk_agh_files:
        zl_err.append(f"файлы на диске: {[os.path.basename(x) for x in disk_agh_files]}")
    if os.path.exists("/opt/AdGuardHome/AdGuardHome.yaml"):
        yt = read_text_safe("/opt/AdGuardHome/AdGuardHome.yaml")
        m_ql = re.search(r"(?ms)^querylog:\n((?:  [^\n]*\n)*)", yt)
        m_st = re.search(r"(?ms)^statistics:\n((?:  [^\n]*\n)*)", yt)
        ql_on = bool(m_ql and "enabled: true" in m_ql.group(1))
        st_on = bool(m_st and "enabled: true" in m_st.group(1))
        _, fm_out, _ = cmd(["findmnt", "-T", "/run/adguardhome", "-n", "-o", "FSTYPE,SIZE"], 3)
        is_tmpfs = fm_out.strip().startswith("tmpfs")
        if (ql_on or st_on) and (
            not is_tmpfs
            or (m_ql is not None and 'dir_path: ""' in m_ql.group(1))
            or (m_st is not None and 'dir_path: ""' in m_st.group(1))
        ):
            zl_err.append("AGH логи/статистика не изолированы в tmpfs /run/adguardhome")
        elif ql_on:
            _fm_clean = " ".join(fm_out.split())
            zl_info.append(f"AGH querylog=true в изолированном {_fm_clean}")
    items.append(
        Check(
            "L4-01",
            "L4. Политика Zero-Log, FHS & Systemd Sandboxing",
            "Zero-Log на диске (journald/nginx/Xray/AGH tmpfs)",
            "HIGH",
            "FAIL" if any("на диске" in x or "не изолированы" in x or "Xray log" in x for x in zl_err) else ("WARN" if zl_err else "PASS"),
            f"Нарушения: {zl_err}"
            if zl_err
            else (
                f"Дисковых логов 0; {'; '.join(zl_info)}"
                if zl_info
                else "journald=volatile, nginx access_log=off, Xray access=none/warning, AGH без дисковых логов."
            ),
            "Отключите дисковые логи Xray/AGH или переведите AGH в квотированный tmpfs /run/adguardhome" if (zl_err or zl_info) else "",
            pub_title="Политика Zero-Log и RAM-изоляция телеметрии",
        )
    )

    secret_files = (
        "/root/vpn_credentials.txt",
        "/root/amneziawg-client.conf",
        "/etc/myprivatecloud/sso.key",
        "/etc/myprivatecloud/sso_agh.json",
        "/etc/myprivatecloud/config.env",
        "/etc/myprivatecloud/config.json",
        "/etc/myprivatecloud/revoked_tokens.json",
        "/opt/AdGuardHome/AdGuardHome.yaml",
        "/etc/amnezia/amneziawg/awg0.conf",
        "/etc/amnezia/amneziawg/clients.json",
        *([cfg.db, f"{cfg.db}-wal", f"{cfg.db}-shm"] if cfg.db else ["/etc/x-ui/x-ui.db"]),
        *glob.glob("/etc/letsencrypt/archive/*/privkey*.pem"),
        *glob.glob("/etc/ssl/acme/*/privkey*.pem"),
        *glob.glob("/etc/ssl/emergency/*/privkey*.pem"),
        "/swapfile",
    )
    bad_p: List[str] = []
    for fp in secret_files:
        if os.path.exists(fp):
            f_mode = stat.S_IMODE(os.stat(os.path.realpath(fp)).st_mode)
            if (f_mode & 0o077) != 0:
                bad_p.append(f"{fp}={oct(f_mode)}")
    secret_dirs = ("/etc/myprivatecloud", "/etc/x-ui", "/etc/amnezia/amneziawg", "/root/.ssh")
    for dp in secret_dirs:
        if os.path.isdir(dp):
            d_mode = stat.S_IMODE(os.stat(os.path.realpath(dp)).st_mode)
            if (d_mode & 0o077) != 0:
                bad_p.append(f"{dp}/={oct(d_mode)}")
    items.append(
        Check(
            "L4-02",
            "L4. Политика Zero-Log, FHS & Systemd Sandboxing",
            "Права секретов (файлы <=0600, каталоги <=0700, бит & 0077 == 0)",
            "HIGH",
            "FAIL" if bad_p else "PASS",
            f"Избыточные права: {bad_p}" if bad_p else "Все БД, ключи, конфиги и секретные каталоги изолированы (mask & 0077 == 0).",
            "Выполните chmod 0600 на файлы и chmod 0700 на каталоги секретов" if bad_p else "",
            pub_title="Права секретов и каталогов (<=0600 / <=0700)",
        )
    )

    sb_units = ["x-ui.service", "nginx.service", "myprivatecloud-core.service"]
    if cfg.en_agh:
        sb_units.append("AdGuardHome.service")
    sb_warns: List[str] = []
    for unit in sb_units:
        rc_act, _, _ = cmd(["systemctl", "is-active", "--quiet", unit], 3)
        if rc_act != 0:
            continue
        rc_sh_u, out_u, _ = cmd(
            [
                "systemctl",
                "show",
                unit,
                "-p",
                "NoNewPrivileges",
                "-p",
                "ProtectSystem",
                "-p",
                "ProtectHome",
                "-p",
                "ProtectKernelModules",
                "-p",
                "ProtectKernelTunables",
                "-p",
                "LimitNOFILE",
                "-p",
                "LimitNPROC",
            ],
            4,
        )
        if rc_sh_u != 0:
            continue
        props: Dict[str, str] = {}
        for ln in out_u.splitlines():
            if "=" in ln:
                pk, pv = ln.split("=", 1)
                props[pk.strip()] = pv.strip()
        u_miss: List[str] = []
        if props.get("NoNewPrivileges") != "yes":
            u_miss.append("NoNewPrivileges")
        if props.get("ProtectSystem") not in ("strict", "full"):
            u_miss.append(f"ProtectSystem={props.get('ProtectSystem')}")
        if props.get("ProtectHome") not in ("yes", "true", "read-only"):
            u_miss.append("ProtectHome")
        if props.get("ProtectKernelModules") != "yes":
            u_miss.append("ProtectKernelModules")
        if props.get("ProtectKernelTunables") != "yes":
            u_miss.append("ProtectKernelTunables")
        nofile_s = props.get("LimitNOFILE", "0")
        nproc_s = props.get("LimitNPROC", "0")
        if nofile_s.isdigit() and int(nofile_s) < 1048576:
            u_miss.append(f"LimitNOFILE={nofile_s}")
        if nproc_s.isdigit() and int(nproc_s) < 512:
            u_miss.append(f"LimitNPROC={nproc_s}")
        if u_miss:
            sb_warns.append(f"{unit}:[{','.join(u_miss)}]")
    items.append(
        Check(
            "L4-03",
            "L4. Политика Zero-Log, FHS & Systemd Sandboxing",
            "Systemd Sandboxing и лимиты ресурсов (NOFILE=1048576 / NPROC=512)",
            "MEDIUM",
            "WARN" if sb_warns else "PASS",
            f"Неполная изоляция: {'; '.join(sb_warns)}"
            if sb_warns
            else f"Юниты {', '.join(sb_units)} полностью изолированы (ProtectSystem/ProtectHome/Kernel/NoNewPrivileges/Limits OK).",
            "Добавьте недостающие директивы изоляции в /etc/systemd/system/<unit>.d/" if sb_warns else "",
            pub_title="Systemd Sandboxing и лимиты ресурсов",
        )
    )

    rc_xu, out_xu, _ = cmd(["systemctl", "show", "x-ui.service", "-p", "ProtectSystem", "-p", "ProtectHome", "-p", "PrivateTmp", "-p", "ReadWritePaths"], 4)
    if rc_xu == 0 and out_xu:
        xp_map: Dict[str, str] = {}
        for ln in out_xu.splitlines():
            if "=" in ln:
                xk, xv = ln.split("=", 1)
                xp_map[xk.strip()] = xv.strip()
        xui_sb_issues: List[str] = []
        if xp_map.get("ProtectHome") != "read-only":
            xui_sb_issues.append(f"ProtectHome={xp_map.get('ProtectHome')}!=read-only")
        if xp_map.get("PrivateTmp") == "yes":
            xui_sb_issues.append("PrivateTmp=yes(ломает_web_updater)")
        rwp = xp_map.get("ReadWritePaths", "")
        req_rw = ["/proc/sys/net"]
        if os.path.isfile("/etc/default/x-ui"):
            for dln in read_text_safe("/etc/default/x-ui").splitlines():
                m_df = re.match(r"^\s*XUI_(?:DB|BIN|LOG)_FOLDER\s*=\s*(.+?)\s*$", dln)
                if m_df:
                    dfv = m_df.group(1).strip().strip('"').strip("'")
                    if dfv and dfv not in req_rw:
                        req_rw.append(dfv)
        rwp_tokens = {tok.lstrip("-") for tok in rwp.split()}
        if xp_map.get("ProtectSystem") == "strict" and "/tmp" not in rwp_tokens:
            xui_sb_issues.append("no_rw:/tmp(ломает_xray_web_updater)")
        for rp in req_rw:
            if rp not in rwp_tokens:
                xui_sb_issues.append(f"no_rw:{rp}")
        items.append(
            Check(
                "L4-04",
                "L4. Политика Zero-Log, FHS & Systemd Sandboxing",
                "Паритет x-ui.service и /etc/default/x-ui (ProtectSystem/ProtectHome/PrivateTmp/ReadWritePaths)",
                "MEDIUM",
                "WARN" if xui_sb_issues else "PASS",
                f"Отклонения: {xui_sb_issues}" if xui_sb_issues else f"ProtectSystem={xp_map.get('ProtectSystem')}, ProtectHome=read-only, PrivateTmp=no, /tmp, XUI_* и /proc/sys/net в ReadWritePaths.",
                "Приведите /etc/systemd/system/x-ui.service.d/ к профилю 20-mpc-hardening.conf" if xui_sb_issues else "",
                pub_title="Паритет x-ui.service и /etc/default/x-ui",
            )
        )
    if cfg.net_topo != "single" and cfg.vpn_loc_ip:
        adm_t_ip = cfg.adm_loc_ip or cfg.ip
        vpn_t_ip = cfg.vpn_loc_ip
        node_dom = cfg.node_dom or cfg.p_dom
        if cfg.net_topo == "dual_iso":
            d1_bad: List[str] = []
            for u_lbl, up in (("Hy2", cfg.hy2_p), ("AWG0", cfg.nawg_p), ("AWG3", cfg.awg3_p)):
                if up > 0:
                    us, _ = udp_probe(adm_t_ip, up, secrets.token_bytes(32), 0.6)
                    if us == "DATA": d1_bad.append(f"{u_lbl}:{up}/udp")
            if node_dom and tls_probe_raw(adm_t_ip, raw_hello(node_dom, t13=True), 2.0)[0] == "SERVER_HELLO":
                d1_bad.append(f"SNI:{node_dom}->IP1")
            for _sd1 in cfg.steals:
                if tls_probe_raw(adm_t_ip, raw_hello(_sd1, t13=True), 2.0)[0] == "SERVER_HELLO":
                    d1_bad.append(f"SNI:{_sd1}->IP1")
            rc_sh_d1, out_sh_d1, _ = cmd(["sshd", "-T"], 4)
            m_sp_d1 = re.search(r"^port\s+(\d+)\b", out_sh_d1, re.M | re.I) if rc_sh_d1 == 0 else None
            if m_sp_d1:
                ssh_p_d1 = m_sp_d1.group(1)
                rc_ufw_d1, out_ufw_d1, _ = cmd(["ufw", "status"], 4)
                if rc_ufw_d1 == 0 and "Status: active" in out_ufw_d1:
                    for uln in out_ufw_d1.splitlines():
                        if re.match(rf"^\s*{re.escape(ssh_p_d1)}/tcp(?:\s+\(v6\))?\s+(?:ALLOW|LIMIT)\b", uln, re.I) or re.match(rf"^\s*{re.escape(vpn_t_ip)}\s+{re.escape(ssh_p_d1)}/tcp\s+(?:ALLOW|LIMIT)\b", uln, re.I):
                            d1_bad.append(f"UFW_SSH_exposed_IP2:{ssh_p_d1}/tcp")
                            break
            items.append(Check("D1-01", "D1. Изоляция Dual-IP (Admin IP1 vs VPN IP2)", "Изоляция IP1 от VPN и IP2 от SSH", "HIGH",
                "FAIL" if d1_bad else "PASS", f"Утечки изоляции: {d1_bad}" if d1_bad else "На IP1 закрыты VPN UDP/SNI нод, на IP2 закрыт SSH в UFW.", pub_title="Изоляция Management IP1 и SSH на IP2"))
            d2_bad: List[str] = []
            d2_err: List[str] = []
            for p_chk in [cfg.p_dom] + ([cfg.agh_dom] if cfg.agh_dom else []):
                if p_chk and tls_probe_raw(vpn_t_ip, raw_hello(p_chk, t13=True), 2.0)[0] == "SERVER_HELLO":
                    d2_bad.append(f"SNI:{p_chk}->IP2")
            if node_dom:
                try:
                    sc_nd, _, bd_nd, _, _ = http_sni(vpn_t_ip, node_dom, "GET", "/", to=2.5)
                    if b"/api/v1/myprivatecloud/" in bd_nd or b"authModal" in bd_nd: d2_bad.append("SSO_in_node_decoy")
                    if cfg.panel_p:
                        for _pp in dict.fromkeys([cfg.panel_p, cfg.panel_p.rstrip("/") or "/"]):
                            if http_sni(vpn_t_ip, node_dom, "GET", _pp, to=2.5)[0] in (200, 301, 302, 307, 308):
                                d2_bad.append(f"PANEL_on_IP2({_pp})")
                    _sso_c = http_sni(vpn_t_ip, node_dom, "GET", "/api/v1/myprivatecloud/auth", to=2.5)[0]
                    if _sso_c not in (404, 421):
                        d2_bad.append(f"SSO_API_on_IP2({_sso_c})")
                except Exception as ex:
                    d2_err.append(f"{node_dom}:{type(ex).__name__}")
            items.append(Check("D1-02", "D1. Изоляция Dual-IP (Admin IP1 vs VPN IP2)", "Изоляция IP2 от админки, SSO и SNI панели", "CRITICAL",
                "FAIL" if d2_bad else ("WARN" if d2_err else "PASS"),
                f"Пробой на IP2: {d2_bad}" if d2_bad else (f"Ошибки проверки IP2: {d2_err}" if d2_err else "На IP2 отсутствуют SSO, PANEL_PATH и отклоняются SNI админки."),
                pub_title="Изоляция VPN IP2 от панели управления"))
            d3_warn: List[str] = []
            if node_dom and cfg.p_dom:
                try:
                    f1 = http_sni(adm_t_ip, cfg.p_dom, "GET", "/favicon.svg", to=2.5)
                    f2 = http_sni(vpn_t_ip, node_dom, "GET", "/favicon.svg", to=2.5)
                    if f1[0] == 200 and f2[0] == 200 and f1[2] == f2[2]: d3_warn.append("favicon_identical_IP1_IP2")
                except Exception: pass
            _, v6_g2, _ = cmd(["ip", "-6", "addr", "show", "scope", "global"], 3)
            if v6_g2.strip(): d3_warn.append("global_ipv6_shared_prefix_risk")
            if node_dom and cfg.p_dom:
                def _dom_stem(d_in: str) -> str:
                    dl = d_in.lower().strip().rstrip(".")
                    for sfx in DDNS_SFX:
                        if dl.endswith("." + sfx):
                            return dl[: -(len(sfx) + 1)].split(".")[-1]
                    pts = dl.split(".")
                    return pts[-2] if len(pts) >= 2 else dl
                ps_d, ns_d = _dom_stem(cfg.p_dom), _dom_stem(node_dom)
                if ps_d and ns_d and (ps_d == ns_d or (len(ps_d) >= 4 and len(ns_d) >= 4 and (ps_d in ns_d or ns_d in ps_d))):
                    d3_warn.append(f"shared_domain_stem_ct_risk({ps_d}~{ns_d})")
            items.append(Check("D1-03", "D1. Изоляция Dual-IP (Admin IP1 vs VPN IP2)", "Несвязываемость Favicon, доменов (CT) и отсутствие общего IPv6", "MEDIUM",
                "WARN" if d3_warn else "PASS", f"Риски корреляции: {d3_warn}" if d3_warn else "Фавиконы на IP1/IP2 уникальны, общий IPv6 отключён, корни доменов независимы.", pub_title="Несвязываемость IP1 и IP2 (Favicon / CT / IPv6)"))
        d4_err: List[str] = []
        if os.path.exists(_xcfg_p):
            try:
                xc = json.loads(read_text_safe(_xcfg_p))
                d_ob = next((o for o in xc.get("outbounds", []) if isinstance(o, dict) and o.get("tag") == "direct"), {})
                if d_ob.get("sendThrough") != vpn_t_ip: d4_err.append(f"sendThrough={d_ob.get('sendThrough')}!={vpn_t_ip}")
                if cfg.en_agh:
                    dl_ob = next((o for o in xc.get("outbounds", []) if isinstance(o, dict) and o.get("tag") == "direct-local"), None)
                    if dl_ob is None:
                        d4_err.append("missing_direct-local")
                    elif str(dl_ob.get("sendThrough") or "").strip():
                        d4_err.append("direct-local_has_sendThrough")
                    r_list = xc.get("routing", {}).get("rules", [])
                    first_dns_idx: Optional[int] = None
                    priv_idx: Optional[int] = None
                    mpc_dns_idx: Optional[int] = None
                    xui_dns_idx: Optional[int] = None
                    for r_i, r_o in enumerate(r_list):
                        if not isinstance(r_o, dict) or not r_o.get("enabled", True):
                            continue
                        r_tag = r_o.get("ruleTag")
                        if r_tag == "mpc-dns-local" and mpc_dns_idx is None:
                            mpc_dns_idx = r_i
                        if r_tag == "xui-dns-allow" and xui_dns_idx is None:
                            xui_dns_idx = r_i
                        if priv_idx is None and r_o.get("ip") == ["geoip:private"] and r_o.get("outboundTag") == "blocked":
                            priv_idx = r_i
                        if first_dns_idx is None and isinstance(r_o.get("ip"), list) and "127.0.0.1" in r_o["ip"] and str(r_o.get("port", "")) == "53":
                            first_dns_idx = r_i
                    if first_dns_idx is None:
                        d4_err.append("missing_127.0.0.1_dns_rule")
                    elif r_list[first_dns_idx].get("outboundTag") != "direct-local":
                        d4_err.append(f"dns_rule_bad_outbound={r_list[first_dns_idx].get('outboundTag')}")
                    if priv_idx is not None and first_dns_idx is not None and first_dns_idx > priv_idx:
                        d4_err.append("dns_rule_below_geoip_private")
                    if mpc_dns_idx is None:
                        d4_err.append("missing_mpc-dns-local_tag")
                    elif xui_dns_idx is not None and mpc_dns_idx > xui_dns_idx:
                        d4_err.append("mpc-dns-local_below_xui-dns-allow")
                    if shutil.which("dig"):
                        rc_dg, out_dg, _ = cmd(["dig", "+short", "+time=2", "+tries=1", "google.com", "@127.0.0.1"], 4)
                        if rc_dg != 0 or not re.search(r"^\d+\.\d+\.\d+\.\d+$", out_dg, re.M):
                            d4_err.append("agh_127.0.0.1_dns_timeout")
            except Exception: d4_err.append("xray_json_err")
        if cfg.en_nawg or cfg.awg3_p > 0:
            _, nat_out, _ = cmd(["iptables", "-t", "nat", "-S", "HARDENED_NAT"], 3)
            for _sub_on, _sub_cidr in ((cfg.en_nawg, "10.9.0.0/24"), (cfg.awg3_p > 0, "10.8.1.0/24")):
                if _sub_on and not any((_sub_cidr in ln and f"--to-source {vpn_t_ip}" in ln) for ln in nat_out.splitlines()):
                    d4_err.append(f"SNAT_missing_{_sub_cidr}->{vpn_t_ip}")
        if shutil.which("curl"):
            exp_pub = cfg.vpn_pub_ip or vpn_t_ip
            eg_ok = False
            last_eg = "err"
            for eg_ep in ("https://icanhazip.com", "https://ifconfig.me"):
                rc_eg, out_eg, _ = cmd(["curl", "-s4", "--interface", vpn_t_ip, "--connect-timeout", "3", "-m", "5", eg_ep], 6)
                cand_eg = out_eg.strip()
                if rc_eg == 0 and is_ip_literal(cand_eg):
                    last_eg = cand_eg
                    if not exp_pub or cand_eg == exp_pub:
                        eg_ok = True
                    break
            if not eg_ok: d4_err.append(f"live_egress={last_eg}!={exp_pub}")
        items.append(Check("D1-04", "D1. Изоляция Dual-IP (Admin IP1 vs VPN IP2)", "Верификация Egress IP2 (sendThrough, direct-local, SNAT, PBR)", "HIGH",
            "FAIL" if d4_err else "PASS", f"Ошибки Egress: {d4_err}" if d4_err else f"Xray sendThrough={vpn_t_ip}, SNAT и живой выход подтверждены.", pub_title="Верификация Egress IP2 (sendThrough / SNAT)"))
    return items


def main() -> int:
    ap = argparse.ArgumentParser(description="Hardcore DPI / GFW / TSPU & Hardening Auditor (12.2026)")
    ap.add_argument("target", nargs="?", default="", help="Домен или IP (позиционный или --target)")
    ap.add_argument("--target", dest="target_flag", default="", help="Целевой домен или IP")
    ap.add_argument("--mode", choices=["auto", "local", "remote"], default="auto")
    ap.add_argument("--target-ip", "--ip", dest="target_ip", default="")
    ap.add_argument("--domain", default="")
    ap.add_argument("--steal-domain", "--steal", dest="steal_domain", default="")
    ap.add_argument("--agh-domain", "--agh", dest="agh_domain", default="")
    ap.add_argument("--agh-client-id", default="")
    ap.add_argument("--xhttp-path", "--xhttp", dest="xhttp_path", default="")
    ap.add_argument("--sub-path", default="")
    ap.add_argument("--hy2-port", "--hy2", dest="hy2_port", type=int, default=0)
    ap.add_argument("--awg-ports", "--awg", dest="awg_ports", default="")
    ap.add_argument("--test-ratelimit", "--rate-limit", dest="test_ratelimit", action="store_true")
    ap.add_argument("--public", action="store_true", help="Вывести в stdout только анонимный отчёт (подробный сохранится в файл)")
    args = ap.parse_args()
    if args.target_flag and not args.target:
        args.target = args.target_flag

    cfg = discover(args)
    items = run_remote_checks(cfg)
    if cfg.mode == "local":
        if os.geteuid() != 0 and not args.public:
            print(f"{Y}[!] Запуск без root ограничивает локальные проверки.{N}")
        items.extend(run_local_checks(cfg))

    ps = sum(1 for x in items if x.st == "PASS")
    wr = sum(1 for x in items if x.st == "WARN")
    fl = sum(1 for x in items if x.st == "FAIL")
    tot = ps + wr + fl
    sc = int((ps / tot) * 100) if tot else 0
    views = [
        (it.cid, "CLEAN" if it.st == "PASS" else ("MEDIUM" if it.st == "WARN" else "HIGH RISK"), it.view)
        for it in items
        if it.view
    ]

    if not args.public:
        print(f"{C}{'=' * 78}\n{B}  HARDCORE DPI / GFW / ТСПУ И АУДИТ БОТОВ 12.2026 (Режим: {cfg.mode.upper()}){N}")
        print(f"  IP: {cfg.ip} | Main: {cfg.p_dom or 'N/A'} | Steal: {','.join(cfg.steals) or 'N/A'} | AGH: {cfg.agh_dom or 'выкл'}\n{'=' * 78}{N}")
        cur_d = ""
        for it in items:
            if it.dom != cur_d:
                cur_d = it.dom
                print(f"\n{C}{B}[ {cur_d} ]{N}")
            mk = f"{G}[✓ PASS]{N}" if it.st == "PASS" else (f"{R}[✗ FAIL]{N}" if it.st == "FAIL" else f"{Y}[! WARN]{N}")
            print(f"  {mk} {B}{it.cid:<8}{N} ({it.sev:<8}) {it.title}\n           {D}└─ {it.ev}{N}")
            if it.fix and it.st in ("FAIL", "WARN"):
                print(f"           {Y}   Фикс: {it.fix}{N}")

        print(f"\n{C}{'=' * 78}\n{B}  МАТРИЦА ВИДИМОСТИ: ГЛАЗАМИ СКАНЕРОВ / БОТОВ / DPI / GFW / ТСПУ{N}\n{'-' * 78}{N}")
        for cid, rsk, vw in views:
            cl = G if rsk == "CLEAN" else (Y if rsk == "MEDIUM" else R)
            print(f"  {cl}[{rsk:<9}]{N} {B}{cid:<7}{N} {vw}")

    pub_lines = [
        "==============================================================================",
        f"  ANONYMOUS DPI & SECURITY AUDIT REPORT (12.2026) | Score: {sc}%",
        f"  Total={tot} | PASS={ps} | WARN={wr} | FAIL={fl}",
        "==============================================================================",
    ]
    pub_json_items: List[Dict[str, str]] = []
    for it in items:
        p_t = it.pub_title or it.title
        pub_lines.append(f"[{it.st:<4}] {it.cid:<8} | {p_t}")
        pub_json_items.append({"id": it.cid, "title": p_t, "result": it.st})
    pub_lines.append("==============================================================================")

    print(f"\n{C}{'=' * 78}\n{B}  АНОНИМНЫЙ ОТЧЁТ (ДЛЯ ПУБЛИКАЦИИ — БЕЗ IP, ДОМЕНОВ И ПУТЕЙ){N}\n{'-' * 78}{N}")
    for it in items:
        p_t = it.pub_title or it.title
        cl = G if it.st == "PASS" else (Y if it.st == "WARN" else R)
        print(f"  {cl}[{it.st:<4}]{N} {B}{it.cid:<8}{N} | {p_t}")

    out_dir = "/root" if os.access("/root", os.W_OK) else "/tmp"
    safe_t = re.sub(r"[^a-zA-Z0-9._-]", "_", cfg.p_dom or cfg.ip) or "target"
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    txt_p = os.path.join(out_dir, f"hardcore_dpi_audit_{safe_t}_{ts}.txt")
    json_p = os.path.join(out_dir, f"hardcore_dpi_audit_{safe_t}_{ts}.json")
    pub_txt_p = os.path.join(out_dir, f"hardcore_dpi_audit_public_{ts}.txt")
    pub_json_p = os.path.join(out_dir, f"hardcore_dpi_audit_public_{ts}.json")

    lines = (
        [
            f"HARDCORE DPI / GFW / TSPU AUDIT REPORT ({ts})",
            f"Mode: {cfg.mode} | IP: {cfg.ip} | Main: {cfg.p_dom} | Steal: {cfg.steals} | AGH: {cfg.agh_dom}",
            f"Summary: PASS={ps} | WARN={wr} | FAIL={fl} | Score={sc}%",
            "",
            "=== DPI VISIBILITY ===",
        ]
        + [f"[{r}] {c}: {v}" for c, r, v in views]
        + ["", "=== CHECKLIST ==="]
    )
    for it in items:
        lines.append(f"[{it.st}] [{it.cid}] ({it.sev}) {it.title} -> {it.ev}")
        if it.fix and it.st in ("FAIL", "WARN"):
            lines.append(f"   FIX: {it.fix}")

    for path, content in (
        (txt_p, "\n".join(lines) + "\n"),
        (
            json_p,
            json.dumps(
                {"config": asdict(cfg), "summary": {"pass": ps, "warn": wr, "fail": fl, "score": sc}, "items": [asdict(x) for x in items]},
                indent=2,
                ensure_ascii=False,
            ),
        ),
        (pub_txt_p, "\n".join(pub_lines) + "\n"),
        (
            pub_json_p,
            json.dumps({"summary": {"total": tot, "pass": ps, "warn": wr, "fail": fl, "score": sc}, "items": pub_json_items}, indent=2, ensure_ascii=False),
        ),
    ):
        with os.fdopen(os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as fw:
            fw.write(content)
        os.replace(path + ".tmp", path)

    print(f"{C}{'=' * 78}{N}")
    print(f"  ИТОГ: {G}PASS={ps}{N} | {Y}WARN={wr}{N} | {R}FAIL={fl}{N} | Индекс стойкости: {B}{sc}%{N}")
    print(f"  1) Подробный (0600): {C}{txt_p}{N} | {C}{json_p}{N}")
    print(f"  2) Анонимный (0600): {G}{pub_txt_p}{N} | {G}{pub_json_p}{N}")
    print(f"{C}{'=' * 78}{N}")
    return 1 if fl > 0 else 0


if __name__ == "__main__":
    sys.exit(main())
PY_AUDIT
EOF_HARDCORE_AUDIT
    chmod 0700 "${AUDIT_BIN}.tmp"
    mv -f "${AUDIT_BIN}.tmp" "$AUDIT_BIN"
    ok "Скрипт аудита установлен: ${CYAN}${AUDIT_BIN}${NC} (chmod 0700)"

    echo
    if prompt_yes_no "Провести комплексный аудит безопасности и DPI/ТСПУ прямо сейчас?" "y"; then
        echo -e "  1) ${GREEN}Стандартный локальный + внешний аудит${NC} (--mode local)"
        echo -e "  2) ${YELLOW}Расширенный аудит с проверкой Rate-Limit${NC} (--mode local --test-ratelimit)"
        echo -e "  3) ${CYAN}Анонимный вывод в консоль + полный отчёт в файл${NC} (--mode local --public)"
        prompt_choice "Выберите режим аудита" "1" AUDIT_MODE_CHOICE "1" "2" "3"
        AUDIT_ARGS=("--mode" "local")
        if [ "$AUDIT_MODE_CHOICE" = "2" ]; then
            AUDIT_ARGS+=("--test-ratelimit")
        elif [ "$AUDIT_MODE_CHOICE" = "3" ]; then
            AUDIT_ARGS+=("--public")
        fi
        audit_rc=0
        "$AUDIT_BIN" "${AUDIT_ARGS[@]}" || audit_rc=$?
        if [ "$audit_rc" -eq 0 ]; then
            ok "Финальный аудит завершён успешно (FAIL=0)."
        else
            warn "Аудит зафиксировал замечания (код: $audit_rc). Отчёт сохранён в /root/hardcore_dpi_audit_*.txt; повторите проверку после reboot: ${AUDIT_BIN} --mode local"
        fi
    else
        log "Аудит отложен. Для запуска после reboot выполните: ${CYAN}${AUDIT_BIN} --mode local${NC}"
    fi
else
    log "Установка скрипта аудита hardcore_dpi_audit.sh пропущена (только по запросу)."
fi

exit 0

#!/usr/bin/env bash
# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  nginx.sh  —  Interactive Nginx Domain Setup  v4.0.0                         ║
# ║  Ubuntu 20.04 / 22.04 / 24.04 LTS  ·  Debian 11 / 12 / 13                   ║
# ╠══════════════════════════════════════════════════════════════════════════════╣
# ║                                                                              ║
# ║  WHAT THIS DOES                                                              ║
# ║  01. Preflight  — root check, OS detection, dependency check                 ║
# ║  02. Domain     — configure domain, www handling, conflict resolution        ║
# ║  03. Site Type  — Static files, Reverse Proxy, PHP-FPM                       ║
# ║  04. SSL        — acme.sh (Let's Encrypt / ZeroSSL / BuyPass), self-signed   ║
# ║  05. Performance — Gzip, static-asset caching                                ║
# ║  06. Rate Limits — per-IP request rate & connection limiting                 ║
# ║  07. Logging & Auth — custom log paths, HTTP basic authentication            ║
# ║  08. File Upload — size limits, allowed types, upload directory              ║
# ║  09. Security   — headers, bot blocking, method limiting, IP restriction     ║
# ║  10. Generate & apply Nginx config                                           ║
# ║  11. SSL provisioning (acme.sh multi-CA with auto-renewal cron)              ║
# ║  12. Test & reload Nginx                                                     ║
# ║                                                                              ║
# ╠══════════════════════════════════════════════════════════════════════════════╣
# ║                                                                              ║
# ║  USAGE                                                                       ║
# ║    sudo ./nginx.sh                    (interactive — recommended)            ║
# ║    sudo ./nginx.sh --migrate-http     (migrate existing sites to HTTP/2+3)   ║
# ║    sudo ./nginx.sh --migrate-http -y  (non-interactive migration)            ║
# ║                                                                              ║
# ║  SSL PROVIDERS                                                               ║
# ║    acme.sh  Let's Encrypt → ZeroSSL → BuyPass Go SSL  (multi-CA fallback)   ║
# ║    Auto-renews every 30 days · nginx reloaded silently · config never touched║
# ║                                                                              ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

set -euo pipefail

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#  CONFIG
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

readonly SCRIPT_VERSION="4.0.0"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LOG_FILE="/var/log/nginx_provision.log"

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#  COLORS
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

if [[ -t 1 ]] && tput colors &>/dev/null && (( $(tput colors) >= 8 )); then
    R=$'\033[0m'  BOLD=$'\033[1m'  DIM=$'\033[2m'
    GRN=$'\033[38;5;82m'   BLU=$'\033[38;5;33m'   CYN=$'\033[38;5;45m'
    YLW=$'\033[38;5;220m'  PRP=$'\033[38;5;135m'
    WHT=$'\033[38;5;255m'  GRY=$'\033[38;5;244m'  RED=$'\033[38;5;196m'
    TICK="${GRN}✔${R}"  CROSS="${RED}✘${R}"  WARN_IC="${YLW}⚠${R}"
    ARROW="${CYN}›${R}"  BULLET="${PRP}◆${R}"
else
    R='' BOLD='' DIM='' GRN='' BLU='' CYN='' YLW='' PRP='' WHT='' GRY='' RED=''
    TICK='[OK]' CROSS='[ERR]' WARN_IC='[WARN]' ARROW='->' BULLET='*'
fi

# Aliases — preserve compatibility with existing code in this script
GREEN="$GRN"; RESET="$R"; CYAN="$CYN"; YELLOW="$YLW"; BLUE="$BLU"

readonly HR2="════════════════════════════════════════════════════════════════════════════"
readonly HR="────────────────────────────────────────────────────────────────────────────"

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#  OUTPUT
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

_log()    { printf '[%s] [%-5s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" >> "$LOG_FILE" 2>/dev/null || true; }
info()    { echo -e "  ${ARROW}  ${GRY}$*${R}";              _log INFO  "$*"; }
success() { echo -e "  ${TICK}  $*";                         _log INFO  "$*"; }
warn()    { echo -e "  ${WARN_IC}  ${YLW}$*${R}";            _log WARN  "$*"; }
error()   { echo -e "  ${CROSS}  ${RED}$*${R}" >&2;          _log ERROR "$*"; }
die()     { echo -e "\n  ${CROSS}  ${RED}${BOLD}FATAL: $*${R}\n" >&2; _log ERROR "$*"; exit 1; }

banner() {
    clear 2>/dev/null || true
    echo ""
    echo -e "${BLU}${BOLD}  ╔${HR2}╗${R}"
    printf  "  ${BLU}${BOLD}║${R}  ${WHT}${BOLD}%-72s${R}  ${BLU}${BOLD}║${R}\n" \
            "nginx.sh  --  Nginx Domain Setup Script  v${SCRIPT_VERSION}"
    printf  "  ${BLU}${BOLD}║${R}  ${GRY}%-72s${R}  ${BLU}${BOLD}║${R}\n" \
            "Ubuntu 20.04+ / Debian 11+  |  Static, Node.js, Laravel, PHP"
    echo -e "${BLU}${BOLD}  ╠${HR2}╣${R}"
    printf  "  ${BLU}${BOLD}║${R}  ${GRN}%-72s${R}  ${BLU}${BOLD}║${R}\n" \
            "acme.sh SSL  --  Let's Encrypt -> ZeroSSL -> BuyPass Go SSL (Multi-CA)"
    printf  "  ${BLU}${BOLD}║${R}  ${GRY}%-72s${R}  ${BLU}${BOLD}║${R}\n" \
            "Auto-renews every 30 days | nginx reloads silently | config safe"
    echo -e "${BLU}${BOLD}  ╠${HR2}╣${R}"
    printf  "  ${BLU}${BOLD}║${R}  ${DIM}${GRY}%-72s${R}  ${BLU}${BOLD}║${R}\n" \
            "github.com/mojahid2021/Production-Server"
    echo -e "${BLU}${BOLD}  ╚${HR2}╝${R}"
    echo ""
}

ask_yes_no() {
  local prompt="$1" default="${2:-n}" yn_hint
  [[ "$default" == "y" ]] && yn_hint="[Y/n]" || yn_hint="[y/N]"
  while true; do
    read -rp "$(echo -e "${YELLOW}?${RESET} ${prompt} ${yn_hint}: ")" choice
    choice="${choice:-$default}"
    case "${choice,,}" in y|yes) return 0 ;; n|no) return 1 ;; *) warn "Please enter y or n." ;; esac
  done
}

ask_input() {
  local prompt="$1" default="${2:-}" hint=""
  [[ -n "$default" ]] && hint=" (default: ${default})"
  read -rp "$(echo -e "${CYAN}→${RESET} ${prompt}${hint}: ")" val
  echo "${val:-$default}"
}

section()     { echo ""; echo -e "  ${BLU}${BOLD}┌─ $*${R}"; echo -e "  ${BLU}${DIM}│${R}"; }
section_end() { echo -e "  ${BLU}${DIM}└${HR:0:60}${R}"; echo ""; }
divider()     { echo -e "  ${BLU}${DIM}${HR:0:60}${R}"; }
sub_info()    { echo -e "    ${GRY}${*}${R}"; }

ensure_dir() {
  local dir="$1"
  if [[ ! -d "$dir" ]]; then
    mkdir -p "$dir"
    chown -R "${NGINX_USER:-www-data}:${NGINX_GROUP:-www-data}" "$dir" 2>/dev/null || true
    chmod 755 "$dir"
    success "Directory created: ${dir}"
  fi
}

# ─── Root check ───────────────────────────────────────────────────────────────
check_root() {
  if [[ "$EUID" -ne 0 ]]; then
    die "Run as root: sudo ./nginx.sh"
  fi
}

# ─── Detect OS ────────────────────────────────────────────────────────────────
detect_os() {
  export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
  OS_ID="unknown"
  OS_VERSION_ID=""
  OS_CODENAME=""
  local os_pretty="Linux"
  if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_VERSION_ID="${VERSION_ID:-}"
    OS_CODENAME="${VERSION_CODENAME:-}"
    os_pretty="${PRETTY_NAME:-$OS_ID}"
  fi
  if   command -v apt-get &>/dev/null; then PKG_MGR="apt";    OS_FAMILY="debian"; NGINX_USER="www-data"; NGINX_GROUP="www-data"
  elif command -v dnf     &>/dev/null; then PKG_MGR="dnf";    OS_FAMILY="rhel";   NGINX_USER="nginx";    NGINX_GROUP="nginx"
  elif command -v yum     &>/dev/null; then PKG_MGR="yum";    OS_FAMILY="rhel";   NGINX_USER="nginx";    NGINX_GROUP="nginx"
  elif command -v pacman  &>/dev/null; then PKG_MGR="pacman"; OS_FAMILY="arch";   NGINX_USER="http";     NGINX_GROUP="http"
  else die "Unsupported OS — cannot detect package manager."; fi
  info "Detected: ${os_pretty} (id=${OS_ID}, pkg=${PKG_MGR}, family=${OS_FAMILY}, nginx user=${NGINX_USER})"
}

uses_sites_enabled() {
  [[ -d /etc/nginx/sites-available && -d /etc/nginx/sites-enabled ]] && \
    grep -qE 'sites-enabled' /etc/nginx/nginx.conf 2>/dev/null
}

# ─── Dependency pre-flight check & auto-install ───────────────────────────────
#
#  Checks every tool the script may need and installs missing ones upfront.
#  Nothing interactive — fully automatic with progress reporting.
#
check_dependencies() {
  section "Dependency Check"

  # ── Connect with init.sh canonical server metadata if present ───────────────
  if [[ -f /etc/production-server.conf ]]; then
    source /etc/production-server.conf 2>/dev/null || true
    info "Connected to init.sh server metadata (/etc/production-server.conf)."
  fi

  # ── Helper: install a package ───────────────────────────────────────────────
  pkg_install() {
    local pkg_apt="$1" pkg_dnf="${2:-$1}" pkg_pac="${3:-$1}"
    case "$PKG_MGR" in
      apt)    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$pkg_apt" ;;
      dnf)    dnf     install -y -q "$pkg_dnf" ;;
      yum)    yum     install -y -q "$pkg_dnf" ;;
      pacman) pacman  -Sy --noconfirm --needed "$pkg_pac" ;;
    esac
  }

  # ── 1. bash >= 4 ────────────────────────────────────────────────────────────
  local bash_ver="${BASH_VERSINFO[0]:-0}"
  if (( bash_ver < 4 )); then
    die "Bash 4+ required (found bash ${bash_ver}). On macOS run: brew install bash"
  fi
  success "bash ${BASH_VERSION} — ok"

  # ── 2. curl or wget (for acme.sh download) ──────────────────────────────────
  if command -v curl &>/dev/null; then
    success "curl $(curl --version 2>/dev/null | head -1 | awk '{print $2}') — ok"
  elif command -v wget &>/dev/null; then
    success "wget $(wget --version 2>/dev/null | head -1 | awk '{print $3}') — ok"
  else
    warn "Neither curl nor wget found — installing curl..."
    case "$PKG_MGR" in
      apt)    apt-get update -qq && apt-get install -y curl ;;
      dnf|yum) ${PKG_MGR} install -y curl ;;
      pacman) pacman -Sy --noconfirm curl ;;
    esac
    command -v curl &>/dev/null && success "curl installed." || die "Failed to install curl."
  fi

  # ── 3. openssl (cert generation + htpasswd hashing) ─────────────────────────
  if command -v openssl &>/dev/null; then
    success "openssl $(openssl version 2>/dev/null | awk '{print $2}') — ok"
  else
    warn "openssl not found — installing..."
    pkg_install openssl openssl openssl || true
    command -v openssl &>/dev/null && success "openssl installed." || die "Failed to install openssl."
  fi

  # ── 4. cron daemon (acme.sh auto-renewal) ────────────────────────────────────
  local cron_ok=false
  for cron_cmd in crontab crond cron; do
    command -v "$cron_cmd" &>/dev/null && { cron_ok=true; break; }
  done
  if $cron_ok; then
    success "cron — ok"
  else
    warn "cron not found — installing..."
    case "$PKG_MGR" in
      apt)    apt-get install -y cron && systemctl enable cron  2>/dev/null || true ;;
      dnf|yum) ${PKG_MGR} install -y cronie && systemctl enable crond 2>/dev/null || true ;;
      pacman) pacman -Sy --noconfirm cronie && systemctl enable cronie 2>/dev/null || true ;;
    esac
    command -v crontab &>/dev/null && success "cron installed." || warn "Could not install cron — auto-renewal may not work."
  fi

  # ── 5. systemctl / service (init system) ─────────────────────────────────────
  if command -v systemctl &>/dev/null; then
    success "systemctl — ok"
  elif command -v service &>/dev/null; then
    success "service (SysV init) — ok"
  else
    warn "No systemctl or service found — nginx reload may require manual intervention."
  fi

  # ── 6. socat (optional, used by acme.sh standalone mode) ─────────────────────
  if command -v socat &>/dev/null; then
    success "socat — ok (optional)"
  else
    info "socat not found — installing (used by acme.sh standalone mode)..."
    pkg_install socat socat socat || true
    command -v socat &>/dev/null && success "socat installed." || warn "socat not available — acme.sh will use webroot mode only."
  fi

  # ── 7. coreutils: awk, grep, sed, cut, date ──────────────────────────────────
  local core_ok=true
  for tool in awk grep sed cut date; do
    if ! command -v "$tool" &>/dev/null; then
      warn "Missing coreutil: ${tool}"
      core_ok=false
    fi
  done
  $core_ok && success "coreutils (awk, grep, sed, cut, date) — ok"

  # ── 8. util-linux: mktemp ────────────────────────────────────────────────────
  if command -v mktemp &>/dev/null; then
    success "mktemp — ok"
  else
    warn "mktemp not found — installing util-linux..."
    pkg_install util-linux util-linux util-linux || true
  fi

  # ── 9. apache2-utils / httpd-tools (htpasswd — only if basic auth will be used)
  #       Not required upfront; we check/install it lazily in handle_basic_auth().
  #       Just report its current status here.
  if command -v htpasswd &>/dev/null; then
    success "htpasswd — ok (basic auth ready)"
  else
    info "htpasswd not present — will install automatically if basic auth is enabled."
  fi

  # ── 10. logrotate (optional — for nginx log rotation) ────────────────────────
  if command -v logrotate &>/dev/null; then
    success "logrotate — ok (optional)"
  else
    info "logrotate not found — installing (recommended for log management)..."
    pkg_install logrotate logrotate logrotate || true
    command -v logrotate &>/dev/null && success "logrotate installed." || warn "logrotate not available."
  fi

  # ── 11. ufw / firewalld (optional — firewall awareness) ──────────────────────
  if command -v ufw &>/dev/null; then
    success "ufw — ok (firewall detected)"
    if ufw status 2>/dev/null | grep -E '(80/tcp|443/tcp|Nginx)' &>/dev/null; then
      success "Nginx ports (80/443) already permitted in UFW (configured by init.sh) — no duplication needed."
    elif ask_yes_no "Automatically open nginx ports (80/443 TCP + 443/udp for HTTP/3) in UFW?" "y"; then
      if (ufw allow 'Nginx Full' 2>/dev/null || (ufw allow 80/tcp 2>/dev/null && ufw allow 443/tcp 2>/dev/null)) && \
         ufw allow 443/udp comment 'HTTPS HTTP/3 QUIC' 2>/dev/null; then
        success "Nginx ports (80/443 TCP + 443/udp) opened in UFW."
      else
        warn "Failed to open nginx ports in UFW."
      fi
    else
      info "Ensure ports 80/443 TCP and 443/udp are open: sudo ufw allow 80/tcp && sudo ufw allow 443/tcp && sudo ufw allow 443/udp"
    fi
  elif command -v firewall-cmd &>/dev/null; then
    success "firewalld — ok (firewall detected)"
    if ask_yes_no "Automatically open nginx ports (80/443 TCP + 443/udp for HTTP/3) in firewalld?" "y"; then
      firewall-cmd --add-service=http --add-service=https --add-port=443/udp --permanent 2>/dev/null && \
      firewall-cmd --reload 2>/dev/null && \
      success "Nginx ports (80/443 TCP + 443/udp) opened in firewalld." || warn "Failed to open nginx ports in firewalld."
    else
      info "Ensure ports open: firewall-cmd --add-service=http --add-service=https --add-port=443/udp --permanent"
    fi
  else
    info "No ufw/firewalld detected — ensure ports 80, 443/tcp, and 443/udp are open manually."
  fi

  echo ""
  success "Dependency check complete."
  divider
}

# ─── Install Nginx ────────────────────────────────────────────────────────────
install_nginx() {
  if command -v nginx &>/dev/null; then
    NGINX_VERSION=$(nginx -v 2>&1 | grep -o '[0-9][^ ]*')
    success "Nginx already installed — version ${NGINX_VERSION}"
    return
  fi
  warn "Nginx is NOT installed."
  ask_yes_no "Install Nginx now?" "y" || die "Nginx required. Exiting."
  info "Installing Nginx..."
  case "$PKG_MGR" in
    apt)    apt-get update -qq && apt-get install -y nginx ;;
    dnf)    dnf install -y nginx    && systemctl enable nginx ;;
    yum)    yum install -y epel-release && yum install -y nginx && systemctl enable nginx ;;
    pacman) pacman -Sy --noconfirm nginx && systemctl enable nginx ;;
  esac
  success "Nginx installed."
}

# ─── Check whether installed Nginx supports `http2 on;` (>= 1.25.1) ──────────
nginx_supports_http2_directive() {
  local ver="${NGINX_VERSION:-}"
  if [[ -z "$ver" ]]; then
    ver=$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
  fi
  [[ -z "$ver" ]] && return 1
  local major=0 minor=0 patch=0
  IFS='.' read -r major minor patch <<< "$ver"
  major="${major:-0}"; minor="${minor:-0}"; patch="${patch:-0}"
  # Strip any trailing non-digit characters (e.g. "1.25.1-ubuntu1")
  major="${major%%[!0-9]*}"; minor="${minor%%[!0-9]*}"; patch="${patch%%[!0-9]*}"
  major="${major:-0}"; minor="${minor:-0}"; patch="${patch:-0}"
  if (( major > 1 || (major == 1 && minor > 25) || (major == 1 && minor == 25 && patch >= 1) )); then
    return 0
  fi
  return 1
}

# ─── Check whether installed Nginx was compiled with HTTP/3 (QUIC) ───────────
nginx_supports_http3() {
  command -v nginx &>/dev/null || return 1
  nginx -V 2>&1 | grep -q -- '--with-http_v3_module'
}

# ─── Ensure a single global QUIC reuseport listener exists ───────────────────
ensure_quic_reuseport_listener() {
  local quic_conf="/etc/nginx/conf.d/00-quic-reuseport.conf"
  if [[ -f "$quic_conf" ]]; then
    return 0
  fi
  if grep -RqsE '^[[:space:]]*listen[[:space:]]+([^#]*[[:space:]])?443[[:space:]][^#]*quic[^#]*(reuseport|default_server)' \
      /etc/nginx/sites-enabled /etc/nginx/conf.d /etc/nginx/nginx.conf 2>/dev/null; then
    info "Existing QUIC reuseport/default_server listener detected — skipping global file creation."
    return 0
  fi
  mkdir -p /etc/nginx/conf.d
  cat > "$quic_conf" <<'QUIC'
# Managed by nginx.sh — single global QUIC reuseport listener for HTTP/3
server {
    listen 443 quic reuseport default_server;
    listen [::]:443 quic reuseport default_server;
    server_name _;
    ssl_reject_handshake on;
}
QUIC
  success "Global HTTP/3 QUIC listener configured → ${quic_conf}"
}

# ─── Ensure UDP port 443 is open for HTTP/3 (QUIC) ───────────────────────────
open_http3_firewall_port() {
  if command -v ufw &>/dev/null; then
    if ufw status 2>/dev/null | grep -qE '443/udp'; then
      success "UDP port 443 (HTTP/3 QUIC) already permitted in UFW."
    elif ufw allow 443/udp comment 'HTTPS HTTP/3 QUIC' >/dev/null 2>&1; then
      success "UDP port 443 (HTTP/3 QUIC) opened in UFW."
    else
      warn "Failed to open UDP port 443 in UFW — run: sudo ufw allow 443/udp"
    fi
  elif command -v firewall-cmd &>/dev/null; then
    if firewall-cmd --list-ports 2>/dev/null | grep -q '443/udp'; then
      success "UDP port 443 (HTTP/3 QUIC) already permitted in firewalld."
    elif firewall-cmd --add-port=443/udp --permanent >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1; then
      success "UDP port 443 (HTTP/3 QUIC) opened in firewalld."
    else
      warn "Failed to open UDP port 443 in firewalld — run: sudo firewall-cmd --add-port=443/udp --permanent && sudo firewall-cmd --reload"
    fi
  else
    info "Ensure UDP port 443 is open in your firewall for HTTP/3 (QUIC)."
  fi
}

# ─── Install acme.sh ──────────────────────────────────────────────────────────
install_acmesh() {
  ACMESH_BIN="${HOME}/.acme.sh/acme.sh"
  ACMESH_DIR="${HOME}/.acme.sh"

  if [[ -f "$ACMESH_BIN" ]]; then
    local ver; ver=$("$ACMESH_BIN" --version 2>/dev/null | head -1 || echo "unknown")
    success "acme.sh already installed — ${ver}"
    return
  fi

  info "Installing acme.sh (pure-shell ACME client, zero dependencies)..."

  # Ensure curl or wget is available
  if ! command -v curl &>/dev/null && ! command -v wget &>/dev/null; then
    info "Installing curl..."
    case "$PKG_MGR" in
      apt)    apt-get install -y curl ;;
      dnf|yum) ${PKG_MGR} install -y curl ;;
      pacman) pacman -Sy --noconfirm curl ;;
    esac
  fi

  # Install acme.sh without running as a service — we manage the cron ourselves.
  # Download the actual acme.sh script directly (not the get.acme.sh wrapper).
  # Using the wrapper via "sh get.acme.sh --home DIR" causes "Unknown parameter: ----home"
  # because the wrapper appends "-- $@" when calling the installer, doubling the dashes.
  # acme.sh's --install routine does `cp acme.sh` (relative path) to copy itself,
  # so the downloaded file MUST be named "acme.sh" inside a dedicated temp directory.
  local _tmp_dir; _tmp_dir="$(mktemp -d)"
  local _acme_installer="${_tmp_dir}/acme.sh"
  local _acme_url="https://raw.githubusercontent.com/acmesh-official/acme.sh/master/acme.sh"
  if command -v curl &>/dev/null; then
    curl -fsSL "$_acme_url" -o "$_acme_installer" 2>&1 \
      || { rm -rf "$_tmp_dir"; die "Failed to download acme.sh installer. Check internet connectivity."; }
  else
    wget -qO "$_acme_installer" "$_acme_url" 2>&1 \
      || { rm -rf "$_tmp_dir"; die "Failed to download acme.sh installer. Check internet connectivity."; }
  fi
  (cd "$_tmp_dir" && sh acme.sh --install --home "$ACMESH_DIR" \
    --accountemail "${ACME_EMAIL:-admin@example.com}" --no-cron 2>&1 | tail -5)
  rm -rf "$_tmp_dir"

  # Re-source so the alias is available in this session
  # shellcheck source=/dev/null
  [[ -f "${ACMESH_DIR}/acme.sh.env" ]] && source "${ACMESH_DIR}/acme.sh.env" 2>/dev/null || true

  if [[ ! -f "$ACMESH_BIN" ]]; then
    die "acme.sh installation failed. Check internet connectivity and try again."
  fi
  success "acme.sh installed: ${ACMESH_BIN}"
}

# ─── STEP 1 — Domain & www ────────────────────────────────────────────────────

# Purge everything for a domain: nginx config, SSL cert, doc root, acme.sh cert
purge_domain() {
  local d="$1"
  warn "Removing all existing configuration for: ${d}"

  # Nginx config & symlink
  local conf="/etc/nginx/sites-available/${d}.conf"
  local link="/etc/nginx/sites-enabled/${d}.conf"
  local confd="/etc/nginx/conf.d/${d}.conf"
  [[ -L "$link" ]]  && { rm -f "$link";  success "Removed symlink: ${link}"; }
  [[ -f "$conf" ]]  && { rm -f "$conf";  success "Removed config:  ${conf}"; }
  [[ -f "$confd" ]] && { rm -f "$confd"; success "Removed config:  ${confd}"; }

  # Revoke & remove acme.sh certificate
  local acme_bin="${HOME}/.acme.sh/acme.sh"
  if [[ -f "$acme_bin" ]]; then
    "$acme_bin" --remove -d "$d" 2>/dev/null && success "acme.sh cert removed for ${d}." || true
  fi

  # Remove stable cert dir
  local cert_dir="/etc/ssl/acmesh/${d}"
  [[ -d "$cert_dir" ]] && { rm -rf "$cert_dir"; success "Removed cert dir: ${cert_dir}"; }

  # Remove self-signed certs if present
  rm -f "/etc/ssl/selfsigned/${d}.crt" "/etc/ssl/selfsigned/${d}.key" 2>/dev/null || true

  # Remove htpasswd file
  local htpf="/etc/nginx/.htpasswd_${d//./_}"
  [[ -f "$htpf" ]] && { rm -f "$htpf"; success "Removed htpasswd: ${htpf}"; }

  # Remove acme.sh renewal cron for this domain (keep other domains' cron intact)
  # The global acme.sh cron stays — it handles all domains via --cron

  # Reload nginx to drop the removed vhost
  if nginx -t 2>/dev/null; then
    systemctl reload nginx 2>/dev/null || service nginx reload 2>/dev/null || true
    success "Nginx reloaded — ${d} vhost removed."
  fi

  echo ""
  success "Cleanup complete. Proceeding with fresh setup for ${d}."
  echo ""
}

collect_domain() {
  section "Domain"
  while true; do
    DOMAIN=$(ask_input "Enter your domain name" "")
    # Trim leading/trailing whitespace, then strip protocol prefix and path
    DOMAIN="${DOMAIN#"${DOMAIN%%[![:space:]]*}"}"
    DOMAIN="${DOMAIN%"${DOMAIN##*[![:space:]]}"}"
    DOMAIN="${DOMAIN#http://}"
    DOMAIN="${DOMAIN#https://}"
    DOMAIN="${DOMAIN%%/*}"
    DOMAIN="${DOMAIN,,}"
    DOMAIN="${DOMAIN//[[:space:]]/}"
    if [[ -z "$DOMAIN" ]]; then
      warn "Domain name cannot be empty."
    elif [[ "$DOMAIN" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$ ]]; then
      break
    else
      warn "Enter a valid domain name (e.g. example.com or sub.example.com)."
    fi
  done
  info "Domain: ${DOMAIN}"

  # ── Conflict check ────────────────────────────────────────────────────────
  local conf_path="/etc/nginx/sites-available/${DOMAIN}.conf"
  [[ -f "/etc/nginx/conf.d/${DOMAIN}.conf" ]] && conf_path="/etc/nginx/conf.d/${DOMAIN}.conf"
  if [[ -f "$conf_path" ]]; then
    echo ""
    warn "An existing Nginx configuration was found for: ${DOMAIN}"
    warn "File: ${conf_path}"
    echo ""
    echo -e "  ${CYAN}Options:${RESET}"
    sub_info "1) Remove existing config, SSL cert, htpasswd — start completely fresh"
    sub_info "2) Keep existing config and abort this setup"
    echo ""
    while true; do
      read -rp "$(echo -e "${YELLOW}?${RESET} Choose [1/2]: ")" _conflict
      case "${_conflict:-}" in
        1)
          purge_domain "$DOMAIN"
          break
          ;;
        2)
          echo ""
          info "Keeping existing configuration. Exiting."
          exit 0
          ;;
        *)
          warn "Please enter 1 or 2."
          ;;
      esac
    done
  fi

  echo ""
  info "www.${DOMAIN} — choose handling:"
  sub_info "1) Serve BOTH ${DOMAIN} AND www.${DOMAIN} — same config, no redirect (recommended)"
  sub_info "2) Primary domain only"
  read -rp "$(echo -e "${YELLOW}?${RESET} Choose [1/2] (default: 1): ")" _w
  case "${_w:-1}" in
    2) ENABLE_WWW=false ;;
    *) ENABLE_WWW=true  ;;
  esac
  [[ "$ENABLE_WWW" == "true" ]] && info "SAN cert will cover both ${DOMAIN} and www.${DOMAIN}." || true
}

# ─── STEP 2 — Site type & backend ─────────────────────────────────────────────
collect_site_type() {
  section "Site Type"
  sub_info "1) Static files (HTML / CSS / JS)"
  sub_info "2) Reverse proxy  (Node.js, Python/Django, Ruby, Go, etc.)"
  sub_info "3) PHP-FPM        (Laravel, WordPress, CodeIgniter, Symfony, raw PHP)"
  echo ""
  while true; do
    read -rp "$(echo -e "${YELLOW}?${RESET} Choose [1/2/3]: ")" _st
    case "${_st:-}" in
      1) SITE_TYPE="static"; break ;;
      2) SITE_TYPE="proxy";  break ;;
      3) SITE_TYPE="php";    break ;;
      *) warn "Please enter 1, 2, or 3." ;;
    esac
  done

  PROXY_PASS=""; PROXY_PORT=""; PROXY_HOST="127.0.0.1"
  FEAT_WEBSOCKET=false; PHP_SOCK=""; PHP_FRAMEWORK=""
  ROOT_DIR=""; SERVE_PROXY_STATIC=false

  case "$SITE_TYPE" in
    proxy)
      if [[ -n "${DEPLOY_USER:-}" ]] && command -v pm2 &>/dev/null; then
        local pm2_list
        pm2_list=$(su - "$DEPLOY_USER" -c 'export NVM_DIR="$HOME/.nvm"; source "$NVM_DIR/nvm.sh" 2>/dev/null; pm2 jlist 2>/dev/null' 2>/dev/null | grep -o '"name":"[^"]*"' | cut -d'"' -f4 | tr '\n' ' ' || true)
        if [[ -n "$pm2_list" ]]; then
          sub_info "PM2 apps detected under deploy user (${DEPLOY_USER}): ${pm2_list}"
        fi
      fi
      PROXY_HOST=$(ask_input "Backend host/IP" "127.0.0.1")
      while true; do
        PROXY_PORT=$(ask_input "Backend port (e.g. 3000, 8000, 8080)" "")
        [[ "$PROXY_PORT" =~ ^[0-9]+$ ]] && (( PROXY_PORT >= 1 && PROXY_PORT <= 65535 )) && break
        warn "Enter a valid port number (1–65535)."
      done
      if [[ "$PROXY_PORT" == "9090" ]]; then
        PROXY_PASS="https://${PROXY_HOST}:${PROXY_PORT}"
        info "Proxying to: ${PROXY_PASS} (Cockpit TLS)"
        info "Port 9090 (Cockpit Web Console) detected — automatically enabling TLS proxy, WebSocket & live streaming optimization."
        FEAT_WEBSOCKET=true
      else
        PROXY_PASS="http://${PROXY_HOST}:${PROXY_PORT}"
        info "Proxying to: ${PROXY_PASS}"
        ask_yes_no "Enable WebSocket support? (Socket.io, ws://, etc.)" "n" && FEAT_WEBSOCKET=true
      fi
      # Public/static assets directory — optional for non-Cockpit reverse proxies
      if [[ "$PROXY_PORT" != "9090" ]]; then
        if ask_yes_no "Serve a local static/public directory alongside this proxy?" "n"; then
          SERVE_PROXY_STATIC=true
          ROOT_DIR=$(ask_input "Static directory path" "/var/www/${DOMAIN}/public")
          ensure_dir "$ROOT_DIR"
        fi
      fi
      ;;
    php)
      sub_info "1) Laravel / Lumen  2) WordPress  3) CodeIgniter  4) Symfony  5) Raw PHP"
      read -rp "$(echo -e "${YELLOW}?${RESET} Framework [1-5] (default: 5): ")" _fw
      case "${_fw:-5}" in
        1) PHP_FRAMEWORK="laravel" ;;  2) PHP_FRAMEWORK="wordpress" ;;
        3) PHP_FRAMEWORK="codeigniter" ;; 4) PHP_FRAMEWORK="symfony" ;; *) PHP_FRAMEWORK="php" ;;
      esac
      info "Framework: ${PHP_FRAMEWORK}"
      local _def_sock="unix:/run/php/php8.2-fpm.sock"
      local _found_sock
      _found_sock=$(find /run/php /run/php-fpm -maxdepth 2 -name '*.sock' 2>/dev/null | head -1 || true)
      [[ -n "$_found_sock" ]] && _def_sock="unix:${_found_sock}"
      PHP_SOCK=$(ask_input "PHP-FPM socket or address" "$_def_sock")
      ROOT_DIR=$(ask_input "Document root (Enter = auto-create)" "/var/www/${DOMAIN}/public")
      ensure_dir "$ROOT_DIR"
      if [[ ! -f "${ROOT_DIR}/index.php" && ! -f "${ROOT_DIR}/index.html" ]]; then
        cat > "${ROOT_DIR}/index.php" <<PHP
<?php echo "<h1>🚀 ${DOMAIN} is live!</h1><p>PHP " . phpversion() . " running.</p>";
PHP
        chown "${NGINX_USER}:${NGINX_GROUP}" "${ROOT_DIR}/index.php" 2>/dev/null || true
        success "Placeholder index.php created."
      fi
      ;;
    static)
      ROOT_DIR=$(ask_input "Document root (Enter = auto-create)" "/var/www/${DOMAIN}/public")
      ensure_dir "$ROOT_DIR"
      if [[ ! -f "${ROOT_DIR}/index.html" ]]; then
        cat > "${ROOT_DIR}/index.html" <<HTML
<!DOCTYPE html>
<html lang="en">
<head><meta charset="UTF-8"><title>Welcome to ${DOMAIN}</title>
<style>body{font-family:sans-serif;text-align:center;padding:60px;background:#f4f4f4;}
h1{color:#333;}p{color:#666;}</style></head>
<body><h1>🚀 ${DOMAIN} is Live!</h1><p>Nginx is serving your domain.</p></body></html>
HTML
        chown "${NGINX_USER}:${NGINX_GROUP}" "${ROOT_DIR}/index.html" 2>/dev/null || true
        success "Placeholder index.html created."
      fi
      ;;
  esac
}

# ─── STEP 3 — SSL (acme.sh multi-CA) ─────────────────────────────────────────
collect_ssl() {
  section "SSL / HTTPS"

  FEAT_SSL=false; SSL_MODE=""; HTTP_TO_HTTPS=false; HSTS=false; FEAT_HTTP3=false
  SSL_CERT_PATH=""; SSL_KEY_PATH=""; ACME_CA="letsencrypt"

  ask_yes_no "Enable SSL/HTTPS?" "y" || return 0
  FEAT_SSL=true

  echo ""
  info "SSL provider:"
  sub_info "1) acme.sh — Let's Encrypt          (free, 90-day, most trusted, auto-renewal)"
  sub_info "2) acme.sh — ZeroSSL                (free, 90-day, different infrastructure, CA fallback)"
  sub_info "3) acme.sh — BuyPass Go SSL         (free, 180-day certs — fewer renewals)"
  sub_info "4) acme.sh — Multi-CA auto-fallback (Try LE first → ZeroSSL → BuyPass automatically)"
  sub_info "5) Self-signed                      (dev/testing only — browser warning)"
  sub_info "6) Manual / existing cert           (provide your own paths)"
  echo ""
  info "Recommendation: Option 4 (Multi-CA) for maximum uptime — zero interruption."
  echo ""

  read -rp "$(echo -e "${YELLOW}?${RESET} Choose SSL provider [1-6] (default: 4): ")" _sslp
  case "${_sslp:-4}" in
    1) SSL_MODE="acmesh"; ACME_CA="letsencrypt" ;;
    2) SSL_MODE="acmesh"; ACME_CA="zerossl" ;;
    3) SSL_MODE="acmesh"; ACME_CA="buypass" ;;
    4) SSL_MODE="acmesh"; ACME_CA="multi" ;;
    5) SSL_MODE="selfsigned"; ACME_CA="" ;;
    6) SSL_MODE="manual"; ACME_CA=""
       SSL_CERT_PATH=$(ask_input "Certificate file path (.crt/.pem)" "/etc/ssl/${DOMAIN}/fullchain.pem")
       SSL_KEY_PATH=$(ask_input  "Private key file path (.key)"      "/etc/ssl/${DOMAIN}/privkey.pem") ;;
    *) SSL_MODE="acmesh"; ACME_CA="multi" ;;
  esac

  if [[ "$SSL_MODE" == "acmesh" ]]; then
    ACME_EMAIL=$(ask_input "Email address for certificate notices" "admin@${DOMAIN}")
    # Store email globally for acme.sh install step
  fi

  ask_yes_no "Redirect HTTP → HTTPS?" "y"  && HTTP_TO_HTTPS=true
  ask_yes_no "Enable HSTS header?" "y"     && HSTS=true
  if nginx_supports_http3; then
    ask_yes_no "Enable HTTP/3 (QUIC over UDP 443) alongside HTTP/2?" "y" && FEAT_HTTP3=true || true
  else
    info "HTTP/3 (QUIC) not available in this Nginx build — using HTTP/2."
  fi
}

# ─── STEP 4 — Performance ─────────────────────────────────────────────────────
collect_performance() {
  section "Performance"
  FEAT_GZIP=false; FEAT_CACHE=false
  ask_yes_no "Enable Gzip compression?" "y"                       && FEAT_GZIP=true  || true
  ask_yes_no "Cache static assets (images, CSS, JS, fonts)?" "y" && FEAT_CACHE=true || true
}

# ─── STEP 5 — Rate & connection limits ────────────────────────────────────────
collect_rate_limits() {
  section "Rate & Connection Limits"
  FEAT_RATE_LIMIT=false; RATE_LIMIT_RPS="10r/s"; RATE_LIMIT_BURST="20"
  FEAT_CONN_LIMIT=false; CONN_LIMIT_MAX="20"
  if ask_yes_no "Enable request rate limiting (per IP)?" "n"; then
    FEAT_RATE_LIMIT=true
    while true; do
      RATE_LIMIT_RPS=$(ask_input "Max requests per second per IP (e.g. 10r/s, 60r/m)" "10r/s")
      [[ "$RATE_LIMIT_RPS" =~ ^[0-9]+r/[sm]$ ]] && break
      warn "Format must be <number>r/s or <number>r/m (e.g. 10r/s)."
    done
    while true; do
      RATE_LIMIT_BURST=$(ask_input "Burst allowance" "20")
      [[ "$RATE_LIMIT_BURST" =~ ^[0-9]+$ ]] && (( RATE_LIMIT_BURST >= 1 )) && break
      warn "Burst must be a positive integer."
    done
  fi
  if ask_yes_no "Enable simultaneous connection limit (per IP)?" "n"; then
    FEAT_CONN_LIMIT=true
    while true; do
      CONN_LIMIT_MAX=$(ask_input "Max simultaneous connections per IP" "20")
      [[ "$CONN_LIMIT_MAX" =~ ^[0-9]+$ ]] && (( CONN_LIMIT_MAX >= 1 )) && break
      warn "Connection limit must be a positive integer."
    done
  fi
}

# ─── STEP 6 — Logging & auth ──────────────────────────────────────────────────
collect_misc() {
  section "Logging & Auth"
  FEAT_LOGGING=false; LOG_ACCESS=""; LOG_ERROR=""
  FEAT_AUTH=false; AUTH_USER=""
  FEAT_ERROR_PAGES=false
  if ask_yes_no "Configure custom log paths?" "n"; then
    FEAT_LOGGING=true
    LOG_ACCESS=$(ask_input "Access log path" "/var/log/nginx/${DOMAIN}-access.log")
    LOG_ERROR=$(ask_input  "Error log path"  "/var/log/nginx/${DOMAIN}-error.log")
  fi
  if ask_yes_no "Enable HTTP Basic Authentication?" "n"; then
    FEAT_AUTH=true
    AUTH_USER=$(ask_input "Username" "admin")
  fi
  ask_yes_no "Enable custom server error page (50x — hides default Nginx error pages)?" "y" && FEAT_ERROR_PAGES=true || true
}

# ─── STEP 7 — File upload ─────────────────────────────────────────────────────
collect_upload() {
  section "File Upload"
  FEAT_UPLOAD=false; UPLOAD_MAX_SIZE="10M"; UPLOAD_DIR=""
  UPLOAD_ALLOWED_TYPES="jpg|jpeg|png|gif|webp|pdf|doc|docx|xls|xlsx|zip|tar|gz"
  UPLOAD_TIMEOUT="60"; UPLOAD_DISABLE_EXEC=false

  ask_yes_no "Configure file upload permissions?" "n" || return 0
  FEAT_UPLOAD=true
  while true; do
    UPLOAD_MAX_SIZE=$(ask_input "Max upload size (e.g. 10M, 50M, 100M)" "10M")
    [[ "$UPLOAD_MAX_SIZE" =~ ^[0-9]+[kKmMgG]?$ ]] && break
    warn "Enter a valid Nginx size (e.g. 10M, 512K, 1G)."
  done
  while true; do
    UPLOAD_TIMEOUT=$(ask_input "Upload timeout in seconds" "60")
    [[ "$UPLOAD_TIMEOUT" =~ ^[0-9]+$ ]] && (( UPLOAD_TIMEOUT >= 1 )) && break
    warn "Timeout must be a positive integer."
  done
  if [[ "${SITE_TYPE:-}" != "proxy" || "${SERVE_PROXY_STATIC:-false}" == "true" ]]; then
    # Allowed file types — optional customisation
    if ask_yes_no "Customize allowed upload file types?" "n"; then
      info "Current default: ${UPLOAD_ALLOWED_TYPES}"
      UPLOAD_ALLOWED_TYPES=$(ask_input "Allowed extensions (pipe-separated)" "$UPLOAD_ALLOWED_TYPES")
    else
      info "Using default allowed types: ${UPLOAD_ALLOWED_TYPES}"
    fi
    # Upload directory — optional custom path
    UPLOAD_DIR="${ROOT_DIR:-/var/www/${DOMAIN}/public}/uploads"
    if ask_yes_no "Set a custom upload directory path?" "n"; then
      UPLOAD_DIR=$(ask_input "Upload directory path" "$UPLOAD_DIR")
    fi
    ensure_dir "$UPLOAD_DIR"
    ask_yes_no "Disable PHP/script execution inside upload directory? (recommended)" "y" && UPLOAD_DISABLE_EXEC=true
  else
    info "Reverse proxy mode: uploads will stream directly to backend (${PROXY_PASS})."
  fi
}

# ─── STEP 8 — Security ────────────────────────────────────────────────────────
collect_security() {
  section "Security"
  FEAT_SECURITY=false; FEAT_HIDE_VERSION=false; FEAT_BLOCK_DOTFILES=false
  FEAT_BLOCK_SENSITIVE=false; FEAT_LIMIT_METHODS=false; ALLOWED_METHODS="GET POST HEAD"
  FEAT_BLOCK_BOTS=false; FEAT_BLOCK_ATTACKS=false; FEAT_BLOCK_XMLRPC=false
  FEAT_BUFFER_LIMITS=false; FEAT_IP_RESTRICT=false; RESTRICTED_PATH=""; ALLOWED_IPS=""

  ask_yes_no "Enable security hardening?" "y" || return 0

  info "Configure each rule:"
  echo ""
  ask_yes_no "  Security headers (CSP, X-Frame, Referrer-Policy, COOP…)?" "y" && FEAT_SECURITY=true
  ask_yes_no "  Hide Nginx version (server_tokens off)?" "y"                   && FEAT_HIDE_VERSION=true
  ask_yes_no "  Block hidden/dot files (.env, .git, .htaccess, .aws…)?" "y"  && FEAT_BLOCK_DOTFILES=true
  ask_yes_no "  Block sensitive file types (.sql, .log, .bak, .sh…)?" "y"    && FEAT_BLOCK_SENSITIVE=true
  if ask_yes_no "  Restrict allowed HTTP methods?" "y"; then
    FEAT_LIMIT_METHODS=true
    local _m_def="1"
    [[ "${SITE_TYPE:-}" == "proxy" ]] && _m_def="2"
    sub_info "  1) GET POST HEAD                          — static/simple"
    sub_info "  2) GET POST HEAD PUT PATCH DELETE OPTIONS — REST API / Reverse Proxy"
    sub_info "  3) Custom"
    read -rp "$(echo -e "${YELLOW}?${RESET}   Choose [1-3] (default: ${_m_def}): ")" _mc
    case "${_mc:-$_m_def}" in
      2) ALLOWED_METHODS="GET POST HEAD PUT PATCH DELETE OPTIONS" ;;
      3) ALLOWED_METHODS=$(ask_input "   Methods (space-separated)" "GET POST HEAD PUT PATCH DELETE OPTIONS") ;;
      *) ALLOWED_METHODS="GET POST HEAD" ;;
    esac
  fi
  ask_yes_no "  Block malicious bots & vulnerability scanners?" "y"           && FEAT_BLOCK_BOTS=true
  ask_yes_no "  Block URI attack patterns (SQLi, path traversal, XSS)?" "y" && FEAT_BLOCK_ATTACKS=true
  if [[ "${SITE_TYPE:-}" == "php" ]]; then
    ask_yes_no "  Block xmlrpc.php endpoint?" "y" && FEAT_BLOCK_XMLRPC=true
  fi
  ask_yes_no "  Buffer/header size limits (buffer overflow protection)?" "y" && FEAT_BUFFER_LIMITS=true
  if ask_yes_no "  Restrict a sensitive path to specific IPs?" "n"; then
    FEAT_IP_RESTRICT=true
    RESTRICTED_PATH=$(ask_input "   Path to restrict" "/admin")
    [[ "$RESTRICTED_PATH" != /* ]] && RESTRICTED_PATH="/${RESTRICTED_PATH}"
    RESTRICTED_PATH="${RESTRICTED_PATH%/}"
    [[ -z "$RESTRICTED_PATH" ]] && RESTRICTED_PATH="/admin"
    ALLOWED_IPS=$(ask_input     "   Allowed IPs (space-separated)" "127.0.0.1")
  fi
}

# ─── Summary & confirmation ───────────────────────────────────────────────────
confirm_summary() {
  section "Configuration Summary"
  echo -e "  ${BOLD}Domain         :${RESET} ${DOMAIN}"
  if [[ "$ENABLE_WWW" == "true" ]]; then
    echo -e "  ${BOLD}www            :${RESET} BOTH ${DOMAIN} and www.${DOMAIN} — same config, no redirect"
  else
    echo -e "  ${BOLD}www            :${RESET} Primary domain only"
  fi
  case "${SITE_TYPE}" in
    proxy)  echo -e "  ${BOLD}Site type      :${RESET} Reverse proxy → ${PROXY_PASS}" ;;
    php)    echo -e "  ${BOLD}Site type      :${RESET} PHP-FPM (${PHP_FRAMEWORK})" ;;
    static) echo -e "  ${BOLD}Site type      :${RESET} Static files" ;;
  esac
  [[ -n "${ROOT_DIR:-}" ]] && echo -e "  ${BOLD}Document root  :${RESET} ${ROOT_DIR}"
  echo ""
  echo -e "  ${BOLD}── SSL ──────────────────────────────────────${RESET}"
  echo -e "  ${BOLD}SSL enabled    :${RESET} ${FEAT_SSL}"
  if [[ "$FEAT_SSL" == "true" ]]; then
    case "$SSL_MODE" in
      acmesh)
        case "$ACME_CA" in
          multi)       echo -e "  ${BOLD}SSL provider   :${RESET} acme.sh — Multi-CA auto-fallback (LE → ZeroSSL → BuyPass)" ;;
          letsencrypt) echo -e "  ${BOLD}SSL provider   :${RESET} acme.sh — Let's Encrypt" ;;
          zerossl)     echo -e "  ${BOLD}SSL provider   :${RESET} acme.sh — ZeroSSL" ;;
          buypass)     echo -e "  ${BOLD}SSL provider   :${RESET} acme.sh — BuyPass Go SSL (180-day)" ;;
        esac
        echo -e "  ${BOLD}Renewal        :${RESET} Automatic every 30 days, nginx reloaded silently"
        echo -e "  ${BOLD}Nginx config   :${RESET} NEVER modified on renewal (acme.sh does not touch it)"
        ;;
      selfsigned) echo -e "  ${BOLD}SSL provider   :${RESET} Self-signed (dev only)" ;;
      manual)     echo -e "  ${BOLD}SSL provider   :${RESET} Manual cert: ${SSL_CERT_PATH}" ;;
    esac
    echo -e "  ${BOLD}HTTP→HTTPS     :${RESET} ${HTTP_TO_HTTPS}"
    echo -e "  ${BOLD}HSTS           :${RESET} ${HSTS}"
    if [[ "${FEAT_HTTP3:-false}" == "true" ]]; then
      echo -e "  ${BOLD}HTTP protocols :${RESET} HTTP/2 + HTTP/3 (QUIC, UDP 443)"
    else
      echo -e "  ${BOLD}HTTP protocols :${RESET} HTTP/2"
    fi
  fi
  echo ""
  echo -e "  ${BOLD}── Performance ──────────────────────────────${RESET}"
  echo -e "  ${BOLD}Gzip           :${RESET} ${FEAT_GZIP}"
  echo -e "  ${BOLD}Static cache   :${RESET} ${FEAT_CACHE}"
  if [[ "$FEAT_RATE_LIMIT" == "true" ]]; then
    echo -e "  ${BOLD}Rate limiting  :${RESET} ${FEAT_RATE_LIMIT} (${RATE_LIMIT_RPS}, burst ${RATE_LIMIT_BURST})"
  else
    echo -e "  ${BOLD}Rate limiting  :${RESET} ${FEAT_RATE_LIMIT}"
  fi
  if [[ "$FEAT_CONN_LIMIT" == "true" ]]; then
    echo -e "  ${BOLD}Conn limit     :${RESET} ${FEAT_CONN_LIMIT} (max ${CONN_LIMIT_MAX}/IP)"
  else
    echo -e "  ${BOLD}Conn limit     :${RESET} ${FEAT_CONN_LIMIT}"
  fi
  echo ""
  echo -e "  ${BOLD}── File upload ──────────────────────────────${RESET}"
  echo -e "  ${BOLD}Upload         :${RESET} ${FEAT_UPLOAD}"
  if [[ "$FEAT_UPLOAD" == "true" ]]; then
    echo -e "  ${BOLD}Max size       :${RESET} ${UPLOAD_MAX_SIZE}  |  Timeout: ${UPLOAD_TIMEOUT}s"
    echo -e "  ${BOLD}Allowed types  :${RESET} ${UPLOAD_ALLOWED_TYPES}"
    [[ -n "$UPLOAD_DIR" ]] && echo -e "  ${BOLD}Upload dir     :${RESET} ${UPLOAD_DIR}"
    echo -e "  ${BOLD}Disable exec   :${RESET} ${UPLOAD_DISABLE_EXEC}"
  fi
  echo ""
  echo -e "  ${BOLD}── Security ─────────────────────────────────${RESET}"
  echo -e "  ${BOLD}Sec headers    :${RESET} ${FEAT_SECURITY}  |  Hide version: ${FEAT_HIDE_VERSION}"
  echo -e "  ${BOLD}Block dotfiles :${RESET} ${FEAT_BLOCK_DOTFILES}  |  Sensitive types: ${FEAT_BLOCK_SENSITIVE}"
  if [[ "$FEAT_LIMIT_METHODS" == "true" ]]; then
    echo -e "  ${BOLD}Limit methods  :${RESET} ${FEAT_LIMIT_METHODS} (${ALLOWED_METHODS})"
  else
    echo -e "  ${BOLD}Limit methods  :${RESET} ${FEAT_LIMIT_METHODS}"
  fi
  echo -e "  ${BOLD}Block bots     :${RESET} ${FEAT_BLOCK_BOTS}  |  Attacks: ${FEAT_BLOCK_ATTACKS}"
  echo -e "  ${BOLD}XML-RPC block  :${RESET} ${FEAT_BLOCK_XMLRPC}  |  Buffer limits: ${FEAT_BUFFER_LIMITS}"
  if [[ "$FEAT_IP_RESTRICT" == "true" ]]; then
    echo -e "  ${BOLD}IP restriction :${RESET} ${FEAT_IP_RESTRICT} (${RESTRICTED_PATH} → ${ALLOWED_IPS})"
  else
    echo -e "  ${BOLD}IP restriction :${RESET} ${FEAT_IP_RESTRICT}"
  fi
  divider
  ask_yes_no "Proceed with this configuration?" "y" || { echo "Aborted. No changes made."; exit 0; }
}

# ─── Config emitter helpers ───────────────────────────────────────────────────
emit_security_headers() {
  local pad="${1:-    }"
  [[ "$FEAT_SSL" == "true" && "$HSTS" == "true" ]] && \
    echo "${pad}add_header Strict-Transport-Security \"max-age=63072000; includeSubDomains; preload\" always;"
  [[ "$FEAT_SSL" == "true" && "${FEAT_HTTP3:-false}" == "true" ]] && \
    echo "${pad}add_header Alt-Svc 'h3=\":443\"; ma=86400' always;"
  if [[ "$FEAT_SECURITY" == "true" ]]; then
    local csp="default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:;"
    [[ "${SITE_TYPE:-}" == "proxy" ]] && \
      csp="default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; connect-src 'self' https: wss: ws:;"
    cat <<SECHDR
${pad}add_header X-Content-Type-Options            "nosniff"                               always;
${pad}add_header X-XSS-Protection                  "1; mode=block"                         always;
${pad}add_header Referrer-Policy                   "strict-origin-when-cross-origin"       always;
${pad}add_header Permissions-Policy                "camera=(), microphone=(), geolocation=()" always;
${pad}add_header X-Permitted-Cross-Domain-Policies "none"                                  always;
${pad}add_header Cross-Origin-Opener-Policy        "same-origin"                           always;
SECHDR
    if [[ ! ( "${SITE_TYPE:-}" == "proxy" && "${PROXY_PORT:-}" == "9090" ) ]]; then
      echo "${pad}add_header X-Frame-Options                   \"SAMEORIGIN\"                            always;"
      echo "${pad}add_header Content-Security-Policy           \"${csp}\"                                always;"
    fi
    [[ "${SITE_TYPE:-}" != "proxy" ]] && \
      echo "${pad}add_header Cross-Origin-Embedder-Policy      \"require-corp\"                          always;"
  fi
}

emit_proxy_directives() {
  local pad="${1:-        }"
  cat <<PROXYD
${pad}proxy_pass            ${PROXY_PASS};
${pad}proxy_http_version    1.1;
${pad}proxy_set_header      Host              \$host;
${pad}proxy_set_header      X-Real-IP         \$remote_addr;
${pad}proxy_set_header      X-Forwarded-For   \$proxy_add_x_forwarded_for;
${pad}proxy_set_header      X-Forwarded-Proto \$proxy_x_forwarded_proto;
${pad}proxy_set_header      X-Forwarded-Host  \$host;
${pad}proxy_set_header      X-Forwarded-Port  \$server_port;
${pad}proxy_connect_timeout 10s;
${pad}proxy_buffering       off;
PROXYD
  [[ "$FEAT_HIDE_VERSION" == "true" ]] && echo "${pad}proxy_hide_header     X-Powered-By;"
  [[ "$FEAT_UPLOAD" == "true" ]]       && echo "${pad}proxy_request_buffering off;"
  if [[ "$PROXY_PORT" == "9090" ]]; then
    echo "${pad}proxy_ssl_verify      off;"
    [[ "$FEAT_UPLOAD" != "true" ]] && echo "${pad}proxy_request_buffering off;"
    echo "${pad}proxy_read_timeout    86400s;"
    echo "${pad}proxy_send_timeout    86400s;"
    echo "${pad}gzip                  off;"
    echo "${pad}proxy_set_header      Upgrade           \$http_upgrade;"
    echo "${pad}proxy_set_header      Connection        \$connection_upgrade;"
  else
    [[ "$FEAT_UPLOAD" != "true" ]] && echo "${pad}proxy_read_timeout    90s;"
    if [[ "$FEAT_WEBSOCKET" == "true" ]]; then
      echo "${pad}proxy_set_header      Upgrade           \$http_upgrade;"
      echo "${pad}proxy_set_header      Connection        \$connection_upgrade;"
    fi
  fi
}

emit_php_fastcgi() {
  local pad="${1:-    }"
  cat <<PHPF
${pad}location ~ \.php\$ {
${pad}    fastcgi_split_path_info ^(.+\.php)(/.+)\$;
${pad}    try_files               \$fastcgi_script_name =404;
${pad}    include                 fastcgi_params;
${pad}    fastcgi_pass            ${PHP_SOCK};
${pad}    fastcgi_param           SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
${pad}    fastcgi_read_timeout    60s;
${pad}    fastcgi_buffer_size     16k;
${pad}    fastcgi_buffers         4 16k;
${pad}}
PHPF
}

ensure_error_pages() {
  local err_dir="/var/www/html"
  local tpl_file="${SCRIPT_DIR}/templates/error-pages/50x.html"
  local f="${err_dir}/50x.html"
  mkdir -p "$err_dir"

  if [[ ! -f "$f" ]]; then
    if [[ -f "$tpl_file" ]]; then
      cp "$tpl_file" "$f"
    else
      cat > "$f" <<'EHTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Service Unavailable</title>
  <style>
    :root { --bg: #070a10; --grid: rgba(255,255,255,0.026); --line: rgba(255,255,255,0.09); --pill-bg: rgba(255,255,255,0.035); --text: #f8fafc; --muted: #94a3b8; --subtle: #64748b; --accent: #f43f5e; --ok: #10b981; --glow-1: rgba(244,63,94,0.18); --glow-2: rgba(99,102,241,0.10); }
    @media (prefers-color-scheme: light) { :root { --bg: #f8fafc; --grid: rgba(15,23,42,0.035); --line: rgba(15,23,42,0.09); --pill-bg: rgba(15,23,42,0.035); --text: #09090b; --muted: #52525b; --subtle: #94a3b8; --accent: #e11d48; --ok: #059669; --glow-1: rgba(225,29,72,0.12); --glow-2: rgba(99,102,241,0.08); } }
    *, *::before, *::after { box-sizing: border-box; margin: 0; padding: 0; }
    body { position: relative; overflow: hidden; min-height: 100vh; display: grid; grid-template-rows: 1fr auto; justify-items: center; align-items: center; padding: 32px 24px 22px; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Inter, Helvetica, Arial, sans-serif; background-color: var(--bg); background-image: linear-gradient(to right, var(--grid) 1px, transparent 1px), linear-gradient(to bottom, var(--grid) 1px, transparent 1px); background-size: 48px 48px; color: var(--text); -webkit-font-smoothing: antialiased; }
    body::before { content: ""; position: fixed; inset: -10%; background: radial-gradient(560px circle at 46% 28%, var(--glow-1), transparent 70%), radial-gradient(520px circle at 58% 42%, var(--glow-2), transparent 70%); pointer-events: none; animation: auroraShift 10s ease-in-out infinite; }
    main { position: relative; z-index: 1; width: 100%; max-width: 560px; text-align: center; }
    .status { display: inline-flex; align-items: center; gap: 9px; padding: 6px 14px; border-radius: 999px; background: var(--pill-bg); border: 1px solid var(--line); font-size: 11.5px; font-weight: 600; letter-spacing: 0.12em; text-transform: uppercase; color: var(--accent); margin-bottom: 22px; backdrop-filter: blur(8px); animation: fadeUp 0.5s cubic-bezier(0.22, 1, 0.36, 1) both; }
    .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 10px var(--accent); animation: statusBlink 2.6s ease-in-out infinite; }
    .code { font-size: clamp(88px, 19vw, 140px); font-weight: 800; line-height: 0.92; letter-spacing: -0.055em; background: linear-gradient(180deg, var(--text) 32%, var(--subtle) 128%); -webkit-background-clip: text; background-clip: text; color: transparent; filter: drop-shadow(0 12px 32px var(--glow-1)); margin-bottom: 18px; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.06s both; }
    h1 { font-size: clamp(22px, 4vw, 28px); font-weight: 650; letter-spacing: -0.025em; margin-bottom: 12px; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.12s both; }
    p { max-width: 44ch; margin: 0 auto 28px; font-size: 15px; line-height: 1.68; color: var(--muted); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.18s both; }
    .telemetry { display: inline-flex; align-items: center; justify-content: center; gap: 14px; flex-wrap: wrap; padding: 8px 16px; border-radius: 999px; background: var(--pill-bg); border: 1px solid var(--line); font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; font-size: 12px; color: var(--muted); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.24s both; }
    .t-item { display: inline-flex; align-items: center; gap: 7px; }
    .t-dot { width: 6px; height: 6px; border-radius: 50%; }
    .t-dot.ok { background: var(--ok); box-shadow: 0 0 8px var(--ok); }
    .t-dot.err { background: var(--accent); box-shadow: 0 0 8px var(--accent); animation: statusBlink 2.6s ease-in-out infinite; }
    .t-sep { color: var(--line); }
    .divider { width: 180px; height: 1px; margin: 28px auto 0; background: linear-gradient(90deg, transparent, var(--line), transparent); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.28s both; }
    footer { position: relative; z-index: 1; padding-top: 16px; font-size: 12px; color: var(--subtle); letter-spacing: 0.03em; text-align: center; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.32s both; }
    .brand { color: var(--muted); font-weight: 600; }
    @keyframes fadeUp { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: translateY(0); } }
    @keyframes statusBlink { 0%, 100% { opacity: 1; } 50% { opacity: 0.38; } }
    @keyframes auroraShift { 0%, 100% { transform: translate3d(0,0,0) scale(1); opacity: 0.9; } 50% { transform: translate3d(0,-10px,0) scale(1.04); opacity: 1; } }
    @media (prefers-reduced-motion: reduce) { *, *::before, *::after { animation: none !important; } }
  </style>
</head>
<body>
  <main>
    <div class="status"><span class="dot"></span>Service Unavailable</div>
    <div class="code"><!--# echo var="status" default="5xx" --></div>
    <h1>Upstream Service Unavailable</h1>
    <p>The server is reachable, but the upstream application is currently restarting, under maintenance, or not yet configured.</p>
    <div class="telemetry">
      <span class="t-item"><span class="t-dot ok"></span>Edge: Online</span>
      <span class="t-sep">|</span>
      <span class="t-item"><span class="t-dot err"></span>Upstream: HTTP <!--# echo var="status" default="5xx" --></span>
    </div>
    <div class="divider"></div>
  </main>
  <footer>Maintained by <span class="brand">LuneCode</span></footer>
</body>
</html>
EHTML
    fi
    chown "${NGINX_USER}:${NGINX_GROUP}" "$f" 2>/dev/null || true
    chmod 644 "$f"
  fi
}

ensure_default_page() {
  local def_dir="/var/www/html"
  local tpl_file="${SCRIPT_DIR}/templates/default.html"
  local f="${def_dir}/index.html"
  mkdir -p "$def_dir"

  if [[ -f "$tpl_file" ]]; then
    cp "$tpl_file" "$f"
  elif [[ ! -f "$f" ]] || grep -q "Welcome to nginx" "$f" 2>/dev/null; then
    cat > "$f" <<'DHTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Server Ready</title>
  <style>
    :root { --bg: #070a10; --grid: rgba(255,255,255,0.026); --line: rgba(255,255,255,0.09); --pill-bg: rgba(255,255,255,0.035); --text: #f8fafc; --muted: #94a3b8; --subtle: #64748b; --accent: #10b981; --glow-1: rgba(16,185,129,0.16); --glow-2: rgba(59,130,246,0.10); }
    @media (prefers-color-scheme: light) { :root { --bg: #f8fafc; --grid: rgba(15,23,42,0.035); --line: rgba(15,23,42,0.09); --pill-bg: rgba(15,23,42,0.035); --text: #09090b; --muted: #52525b; --subtle: #94a3b8; --accent: #059669; --glow-1: rgba(5,150,105,0.12); --glow-2: rgba(59,130,246,0.08); } }
    *, *::before, *::after { box-sizing: border-box; margin: 0; padding: 0; }
    body { position: relative; overflow: hidden; min-height: 100vh; display: grid; grid-template-rows: 1fr auto; justify-items: center; align-items: center; padding: 32px 24px 22px; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Inter, Helvetica, Arial, sans-serif; background-color: var(--bg); background-image: linear-gradient(to right, var(--grid) 1px, transparent 1px), linear-gradient(to bottom, var(--grid) 1px, transparent 1px); background-size: 48px 48px; color: var(--text); -webkit-font-smoothing: antialiased; }
    body::before { content: ""; position: fixed; inset: -10%; background: radial-gradient(560px circle at 46% 28%, var(--glow-1), transparent 70%), radial-gradient(520px circle at 58% 42%, var(--glow-2), transparent 70%); pointer-events: none; animation: auroraShift 10s ease-in-out infinite; }
    main { position: relative; z-index: 1; width: 100%; max-width: 560px; text-align: center; }
    .status { display: inline-flex; align-items: center; gap: 9px; padding: 6px 14px; border-radius: 999px; background: var(--pill-bg); border: 1px solid var(--line); font-size: 11.5px; font-weight: 600; letter-spacing: 0.12em; text-transform: uppercase; color: var(--accent); margin-bottom: 22px; backdrop-filter: blur(8px); animation: fadeUp 0.5s cubic-bezier(0.22, 1, 0.36, 1) both; }
    .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 10px var(--accent); animation: statusBlink 2.6s ease-in-out infinite; }
    .title-display { font-size: clamp(58px, 14vw, 94px); font-weight: 800; line-height: 0.96; letter-spacing: -0.05em; background: linear-gradient(180deg, var(--text) 32%, var(--subtle) 128%); -webkit-background-clip: text; background-clip: text; color: transparent; filter: drop-shadow(0 12px 32px var(--glow-1)); margin-bottom: 18px; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.06s both; }
    h1 { font-size: clamp(20px, 3.8vw, 25px); font-weight: 650; letter-spacing: -0.025em; margin-bottom: 12px; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.12s both; }
    p { max-width: 44ch; margin: 0 auto 28px; font-size: 15px; line-height: 1.68; color: var(--muted); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.18s both; }
    .telemetry { display: inline-flex; align-items: center; justify-content: center; gap: 14px; flex-wrap: wrap; padding: 8px 16px; border-radius: 999px; background: var(--pill-bg); border: 1px solid var(--line); font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; font-size: 12px; color: var(--muted); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.24s both; }
    .t-item { display: inline-flex; align-items: center; gap: 7px; }
    .t-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--accent); box-shadow: 0 0 8px var(--accent); animation: statusBlink 2.6s ease-in-out infinite; }
    .t-sep { color: var(--line); }
    .divider { width: 180px; height: 1px; margin: 28px auto 0; background: linear-gradient(90deg, transparent, var(--line), transparent); animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.28s both; }
    footer { position: relative; z-index: 1; padding-top: 16px; font-size: 12px; color: var(--subtle); letter-spacing: 0.03em; text-align: center; animation: fadeUp 0.55s cubic-bezier(0.22, 1, 0.36, 1) 0.32s both; }
    .brand { color: var(--muted); font-weight: 600; }
    @keyframes fadeUp { from { opacity: 0; transform: translateY(10px); } to { opacity: 1; transform: translateY(0); } }
    @keyframes statusBlink { 0%, 100% { opacity: 1; } 50% { opacity: 0.38; } }
    @keyframes auroraShift { 0%, 100% { transform: translate3d(0,0,0) scale(1); opacity: 0.9; } 50% { transform: translate3d(0,-10px,0) scale(1.04); opacity: 1; } }
    @media (prefers-reduced-motion: reduce) { *, *::before, *::after { animation: none !important; } }
  </style>
</head>
<body>
  <main>
    <div class="status"><span class="dot"></span>Server Online</div>
    <div class="title-display">Ready</div>
    <h1>No Site Configured</h1>
    <p>This server is online and reachable, but no domain is currently configured for this address.</p>
    <div class="telemetry">
      <span class="t-item"><span class="t-dot"></span>Edge: Online</span>
      <span class="t-sep">|</span>
      <span class="t-item"><span class="t-dot"></span>Host: Default</span>
    </div>
    <div class="divider"></div>
  </main>
  <footer>Maintained by <span class="brand">LuneCode</span></footer>
</body>
</html>
DHTML
  fi
  chown "${NGINX_USER}:${NGINX_GROUP}" "$f" 2>/dev/null || true
  chmod 644 "$f"
  rm -f "${def_dir}/index.nginx-debian.html" 2>/dev/null || true

  local def_conf=""
  if uses_sites_enabled; then
    def_conf="/etc/nginx/sites-available/000-default.conf"
    cat > "$def_conf" <<'DEFC'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    server_tokens off;
    autoindex off;
    root /var/www/html;
    index index.html;

    location ~ /\. { deny all; return 404; }
    location = / {
        try_files /index.html =404;
    }
    location / {
        return 404;
    }
}
DEFC
    rm -f /etc/nginx/sites-enabled/default
    ln -sf "$def_conf" /etc/nginx/sites-enabled/000-default.conf
  else
    rm -f /etc/nginx/conf.d/default.conf 2>/dev/null || true
    def_conf="/etc/nginx/conf.d/000-default.conf"
    cat > "$def_conf" <<'DEFC'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    server_tokens off;
    autoindex off;
    root /var/www/html;
    index index.html;

    location ~ /\. { deny all; return 404; }
    location = / {
        try_files /index.html =404;
    }
    location / {
        return 404;
    }
}
DEFC
  fi
}

ensure_global_http_snippets() {
  mkdir -p /etc/nginx/conf.d

  if ! grep -rqE '^[[:space:]]*autoindex[[:space:]]+off;' /etc/nginx/nginx.conf /etc/nginx/conf.d/ 2>/dev/null; then
    cat > /etc/nginx/conf.d/00-security.conf <<'SECC'
# Disable directory listing globally across all server blocks
autoindex off;
SECC
  fi

  local _has_conn_map=false _has_proto_map=false
  grep -rq '\$connection_upgrade' /etc/nginx/nginx.conf /etc/nginx/conf.d/ 2>/dev/null && _has_conn_map=true
  grep -rq '\$proxy_x_forwarded_proto' /etc/nginx/nginx.conf /etc/nginx/conf.d/ 2>/dev/null && _has_proto_map=true
  if [[ "$_has_conn_map" == "false" || "$_has_proto_map" == "false" ]]; then
    {
      echo "# Shared reverse-proxy maps (WebSocket Connection & Cloudflare/upstream X-Forwarded-Proto)"
      if [[ "$_has_conn_map" == "false" ]]; then
        cat <<'CMAP'
map $http_upgrade $connection_upgrade {
    default upgrade;
    ""      close;
}
CMAP
      fi
      if [[ "$_has_proto_map" == "false" ]]; then
        cat <<'PMAP'
map $http_x_forwarded_proto $proxy_x_forwarded_proto {
    default $http_x_forwarded_proto;
    ""      $scheme;
}
PMAP
      fi
    } >> /etc/nginx/conf.d/proxy-maps.conf
  fi

  if [[ "$FEAT_GZIP" == "true" ]] && \
     ! grep -rqE '^[[:space:]]*gzip[[:space:]]+on;' /etc/nginx/nginx.conf /etc/nginx/conf.d/ 2>/dev/null; then
    cat > /etc/nginx/conf.d/gzip.conf <<'GZIP'
gzip on;
gzip_vary on;
gzip_proxied any;
gzip_comp_level 6;
gzip_buffers 16 8k;
gzip_http_version 1.1;
gzip_min_length 256;
gzip_types
  application/atom+xml application/geo+json application/javascript
  application/x-javascript application/json application/ld+json
  application/manifest+json application/rdf+xml application/rss+xml
  application/xhtml+xml application/xml font/eot font/otf font/ttf
  image/svg+xml text/css text/javascript text/plain text/xml;
GZIP
  fi

  if [[ "$FEAT_BLOCK_BOTS" == "true" ]] && \
     ! grep -rq '\$bad_bot' /etc/nginx/nginx.conf /etc/nginx/conf.d/ 2>/dev/null; then
    cat > /etc/nginx/conf.d/bad-bots.conf <<'BOTM'
map $http_user_agent $bad_bot {
    default           0;
    ~*masscan         1; ~*nikto          1; ~*sqlmap         1;
    ~*nmap            1; ~*zgrab          1; ~*nuclei         1;
    ~*dirbuster       1; ~*dirb           1; ~*gobuster       1;
    ~*hydra           1; ~*metasploit     1; ~*w3af           1;
    ~*acunetix        1; ~*qualys         1; ~*nessus         1;
    ~*openvas         1; ~*python-requests 1; ~*go-http-client 1;
    ""                1;
}
BOTM
  fi
}

# ─── Generate nginx config ────────────────────────────────────────────────────
generate_config() {
  section "Generating Nginx Configuration"
  if uses_sites_enabled; then
    CONF_FILE="/etc/nginx/sites-available/${DOMAIN}.conf"
    mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  else
    CONF_FILE="/etc/nginx/conf.d/${DOMAIN}.conf"
    mkdir -p /etc/nginx/conf.d
  fi

  ensure_global_http_snippets
  [[ "$FEAT_ERROR_PAGES" == "true" ]] && ensure_error_pages
  [[ "$FEAT_LOGGING" == "true" ]] && mkdir -p "$(dirname "$LOG_ACCESS")" "$(dirname "$LOG_ERROR")"

  if [[ -f "$CONF_FILE" ]]; then
    local bak
    bak="${CONF_FILE}.bak.$(date +%Y%m%d%H%M%S)"
    cp "$CONF_FILE" "$bak"
    warn "Existing config backed up → ${bak}"
  fi

  local server_name="${DOMAIN}"
  [[ "$ENABLE_WWW" == "true" ]] && server_name="${DOMAIN} www.${DOMAIN}"

  # Cert paths — set based on SSL mode chosen
  local ssl_crt="" ssl_key=""
  case "${SSL_MODE:-}" in
    acmesh)
      ssl_crt="/etc/ssl/acmesh/${DOMAIN}/fullchain.pem"
      ssl_key="/etc/ssl/acmesh/${DOMAIN}/privkey.pem"
      ;;
    selfsigned)
      ssl_crt="/etc/ssl/selfsigned/${DOMAIN}.crt"
      ssl_key="/etc/ssl/selfsigned/${DOMAIN}.key"
      ;;
    manual)
      ssl_crt="$SSL_CERT_PATH"
      ssl_key="$SSL_KEY_PATH"
      ;;
  esac

  if [[ "$FEAT_SSL" == "true" && "${FEAT_HTTP3:-false}" == "true" ]]; then
    ensure_quic_reuseport_listener
  fi

  {
    echo "# ============================================================================="
    echo "# Nginx config for: ${server_name}"
    echo "# Site type : ${SITE_TYPE}${PHP_FRAMEWORK:+ (${PHP_FRAMEWORK})}"
    [[ "$SITE_TYPE" == "proxy" ]] && echo "# Backend   : ${PROXY_PASS}"
    echo "# SSL       : ${SSL_MODE:-none}${ACME_CA:+ / ${ACME_CA}}"
    echo "# Generated : $(date)"
    echo "# NOTE      : Cert paths are never modified by acme.sh renewal — safe."
    echo "# ============================================================================="
    echo ""

    # ── Top-level http-context zones (per-domain unique names) ───────────────
    [[ "$FEAT_RATE_LIMIT" == "true" ]] && \
      echo "limit_req_zone \$binary_remote_addr zone=${DOMAIN//./_}_req:10m rate=${RATE_LIMIT_RPS};"$'\n'

    [[ "$FEAT_CONN_LIMIT" == "true" ]] && \
      echo "limit_conn_zone \$binary_remote_addr zone=${DOMAIN//./_}_conn:10m;"$'\n'

    # Port-80 block: redirect to HTTPS or keep ACME challenge reachable
    if [[ "$FEAT_SSL" == "true" && "$HTTP_TO_HTTPS" == "true" ]]; then
      cat <<REDIR
server {
    listen 80;
    listen [::]:80;
    server_name ${server_name};

    # ACME challenge — required for acme.sh HTTP-01 renewals
    location /.well-known/acme-challenge/ {
        root /var/www/letsencrypt;
        try_files \$uri =404;
        allow all;
    }

    location / {
        return 301 https://\$host\$request_uri;
    }
}

REDIR
    elif [[ "$FEAT_SSL" == "true" && "${SSL_MODE:-}" == "acmesh" ]]; then
      cat <<ACME80
server {
    listen 80;
    listen [::]:80;
    server_name ${server_name};

    # Permanent ACME HTTP-01 challenge handler for acme.sh renewals
    location /.well-known/acme-challenge/ {
        root /var/www/letsencrypt;
        try_files \$uri =404;
        allow all;
    }

    location / {
        return 404;
    }
}

ACME80
    fi

    # Main server block
    echo "server {"
    if [[ "$FEAT_SSL" == "true" ]]; then
      if nginx_supports_http2_directive; then
        echo "    listen 443 ssl;"
        echo "    listen [::]:443 ssl;"
        if [[ "${FEAT_HTTP3:-false}" == "true" ]]; then
          echo "    listen 443 quic;"
          echo "    listen [::]:443 quic;"
        fi
        echo "    http2 on;"
        [[ "${FEAT_HTTP3:-false}" == "true" ]] && echo "    http3 on;"
      else
        echo "    listen 443 ssl http2;"
        echo "    listen [::]:443 ssl http2;"
        if [[ "${FEAT_HTTP3:-false}" == "true" ]]; then
          echo "    listen 443 quic;"
          echo "    listen [::]:443 quic;"
          echo "    http3 on;"
        fi
      fi
    else
      echo "    listen 80;"
      echo "    listen [::]:80;"
    fi
    echo ""
    echo "    server_name ${server_name};"
    echo "    autoindex off;"
    echo "    disable_symlinks if_not_owner;"
    [[ -n "${ROOT_DIR:-}" ]] && echo "    root  ${ROOT_DIR};"
    [[ "$FEAT_HIDE_VERSION" == "true" ]] && echo "    server_tokens off;"
    [[ "$FEAT_BUFFER_LIMITS" == "true" ]] && cat <<'BUF'
    client_body_buffer_size     16k;
    client_header_buffer_size    4k;
    large_client_header_buffers  4 16k;
    client_header_timeout        10s;
    client_body_timeout          10s;
    keepalive_timeout            65s;
    send_timeout                 10s;
BUF
    if [[ "$SITE_TYPE" == "php" ]]; then
      echo "    index index.php index.html index.htm;"
    elif [[ "$SITE_TYPE" == "static" || "$SERVE_PROXY_STATIC" == "true" ]]; then
      echo "    index index.html index.htm;"
    fi
    echo ""
    if [[ "$FEAT_LOGGING" == "true" ]]; then
      echo "    access_log ${LOG_ACCESS};"
      echo "    error_log  ${LOG_ERROR} warn;"
    else
      echo "    access_log /var/log/nginx/${DOMAIN}-access.log;"
      echo "    error_log  /var/log/nginx/${DOMAIN}-error.log warn;"
    fi
    echo ""

    # SSL cert block
    if [[ "$FEAT_SSL" == "true" ]]; then
      echo "    # ── SSL ──────────────────────────────────────────────────────────────────"
      echo "    # Certs managed by acme.sh — DO NOT edit these paths"
      echo "    # Renewal runs silently every 30 days and reloads nginx automatically"
      echo "    ssl_certificate     ${ssl_crt};"
      echo "    ssl_certificate_key ${ssl_key};"
      cat <<'SSLP'
    ssl_protocols             TLSv1.2 TLSv1.3;
    ssl_ciphers               ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305;
    ssl_prefer_server_ciphers off;
    ssl_session_cache         shared:SSL:10m;
    ssl_session_timeout       1d;
    ssl_session_tickets       off;
    # NOTE: OCSP stapling is intentionally omitted for ACME/self-signed certs
    # because Let's Encrypt permanently discontinued OCSP in 2025.
SSLP
      if [[ "${SSL_MODE:-}" == "manual" && -f "$ssl_crt" ]]; then
        local _ocsp_uri=""
        _ocsp_uri=$(openssl x509 -in "$ssl_crt" -noout -ocsp_uri 2>/dev/null || true)
        if [[ -n "$_ocsp_uri" ]]; then
          cat <<'OCSP'
    ssl_stapling              on;
    ssl_stapling_verify       on;
    ssl_trusted_certificate   /etc/ssl/certs/ca-certificates.crt;
    resolver                  1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 valid=300s;
    resolver_timeout          5s;
OCSP
        fi
      fi
      echo ""
    fi

    emit_security_headers "    "

    # Bad bots & URI attack patterns (applies to all site types)
    [[ "$FEAT_BLOCK_BOTS" == "true" ]] && printf '\n    if ($bad_bot) { return 444; }\n'
    [[ "$FEAT_BLOCK_ATTACKS" == "true" ]] && cat <<'ATTACKS'
    if ($request_uri ~* "(union.*select|select.*from|insert.*into|drop.*table|exec\()") { return 403; }
    if ($request_uri ~* "(\.\.\/|%2e%2e%2f|%252e%252e|\.\.%2f)") { return 403; }
    if ($request_uri ~* "(<script|javascript:|vbscript:|onload=|onerror=|onclick=)") { return 403; }
    if ($request_uri ~* "(etc/passwd|etc/shadow|proc/self|boot\.ini)") { return 403; }
    if ($request_uri ~* "(base64_decode|eval\(|system\(|passthru\(|shell_exec\()") { return 403; }
ATTACKS

    [[ "$FEAT_RATE_LIMIT" == "true" ]] && {
      printf '\n    limit_req  zone=%s_req burst=%s nodelay;\n' "${DOMAIN//./_}" "$RATE_LIMIT_BURST"
      printf '    limit_req_status 429;\n'
    }
    [[ "$FEAT_CONN_LIMIT" == "true" ]] && {
      printf '    limit_conn %s_conn %s;\n' "${DOMAIN//./_}" "$CONN_LIMIT_MAX"
      printf '    limit_conn_status 429;\n'
    }

    if [[ "$FEAT_LIMIT_METHODS" == "true" ]]; then
      local mc; mc=$(echo "$ALLOWED_METHODS" | tr ' ' '|')
      printf '\n    if ($request_method !~ ^(%s)$) { return 405; }\n' "$mc"
    fi

    [[ "$FEAT_UPLOAD" == "true" ]] && cat <<UPLSZ

    client_max_body_size  ${UPLOAD_MAX_SIZE};
    client_body_timeout   ${UPLOAD_TIMEOUT}s;
    proxy_read_timeout    ${UPLOAD_TIMEOUT}s;
    proxy_send_timeout    ${UPLOAD_TIMEOUT}s;
UPLSZ

    [[ "$FEAT_AUTH" == "true" ]] && cat <<AUTH

    auth_basic           "Restricted Area";
    auth_basic_user_file /etc/nginx/.htpasswd_${DOMAIN//./_};
AUTH

    if [[ "$FEAT_ERROR_PAGES" == "true" ]]; then
      if [[ "$SITE_TYPE" == "proxy" ]]; then
        cat <<'ERRPP'

    proxy_intercept_errors on;
    error_page 502 503 504 /50x.html;
    location = /50x.html { root /var/www/html; ssi on; internal; }
ERRPP
      else
        cat <<'ERRP'

    error_page 500 502 503 504 /50x.html;
    location = /50x.html { root /var/www/html; ssi on; internal; }
ERRP
      fi
    fi

    if [[ "$FEAT_CACHE" == "true" && ( "$SITE_TYPE" != "proxy" || "$SERVE_PROXY_STATIC" == "true" ) ]]; then
      echo ""
      echo "    location ~* \.(jpg|jpeg|png|gif|ico|svg|webp|woff|woff2|ttf|eot|otf|css|js)\$ {"
      [[ "$SITE_TYPE" == "proxy" ]] && echo "        try_files \$uri @proxy_backend;"
      echo "        expires 1y;"
      echo "        add_header Cache-Control \"public, immutable\";"
      emit_security_headers "        "
      echo "        access_log off;"
      echo "    }"
    fi

    # Security location blocks
    [[ "$FEAT_BLOCK_DOTFILES" == "true" ]] && cat <<'DOTF'

    location ~ /\.(?!well-known) { deny all; access_log off; log_not_found off; return 404; }
    location ~* /\.(env|git|gitignore|htaccess|htpasswd|npmrc|aws|dockerenv|ssh)$ { deny all; return 404; }
DOTF

    [[ "$FEAT_BLOCK_SENSITIVE" == "true" && "$SITE_TYPE" != "proxy" ]] && cat <<'SENS'

    location ~* \.(sql|log|bak|backup|old|orig|conf|config|ini|yml|yaml|sh|bash|py|rb|pl|swp)$ {
        deny all; access_log off; log_not_found off; return 404;
    }
    location ~* /(phpinfo|php-info|test|debug|info|adminer|phpmyadmin)\.php$ { deny all; return 404; }
SENS

    [[ "$FEAT_BLOCK_XMLRPC" == "true" ]] && \
      printf '\n    location = /xmlrpc.php { deny all; access_log off; log_not_found off; return 444; }\n'

    if [[ "$FEAT_IP_RESTRICT" == "true" ]]; then
      echo ""
      echo "    location ~ ^${RESTRICTED_PATH}(/|\$) {"
      local -a _ip_list=()
      IFS=' ' read -ra _ip_list <<< "$ALLOWED_IPS"
      for _ip in "${_ip_list[@]}"; do
        [[ -n "$_ip" ]] && echo "        allow ${_ip};"
      done
      echo "        deny  all;"
      case "$SITE_TYPE" in
        proxy)
          emit_proxy_directives "        "
          ;;
        php)
          if [[ "$PHP_FRAMEWORK" == "wordpress" ]]; then
            echo '        try_files $uri $uri/ /index.php?$args;'
          else
            echo '        try_files $uri $uri/ /index.php?$query_string;'
          fi
          emit_php_fastcgi "        "
          ;;
        static)
          echo '        try_files $uri $uri/index.html =404;'
          ;;
      esac
      echo "    }"
    fi

    # Upload exec lock
    if [[ "$FEAT_UPLOAD" == "true" && -n "$UPLOAD_DIR" && "$UPLOAD_DISABLE_EXEC" == "true" ]]; then
      local root_clean="${ROOT_DIR%/}"
      local udir_clean="${UPLOAD_DIR%/}"
      local uloc="" use_alias=false
      if [[ "$udir_clean" == "${root_clean}/"* ]]; then
        uloc="/${udir_clean#${root_clean}/}"
      else
        uloc="/uploads"
        use_alias=true
      fi
      echo ""
      echo "    location ^~ ${uloc}/ {"
      [[ "$use_alias" == "true" ]] && echo "        alias ${udir_clean}/;"
      echo "        location ~* \.(php|php[3-9]|phtml|pl|py|jsp|asp|sh|cgi)\$ { deny all; return 403; }"
      [[ -n "$UPLOAD_ALLOWED_TYPES" ]] && {
        echo "        location ~* \.(${UPLOAD_ALLOWED_TYPES})\$ { try_files \$uri =404; }"
      }
      echo "        return 404;"
      echo "    }"
    fi

    # Main location block
    echo ""
    case "$SITE_TYPE" in
      proxy)
        echo "    location / {"
        emit_proxy_directives "        "
        echo "    }"
        if [[ "$SERVE_PROXY_STATIC" == "true" && "$FEAT_CACHE" == "true" ]]; then
          echo ""
          echo "    location @proxy_backend {"
          emit_proxy_directives "        "
          echo "    }"
        fi
        ;;
      php)
        case "$PHP_FRAMEWORK" in
          laravel|codeigniter|symfony|php)
            printf '    location / { try_files $uri $uri/ /index.php?$query_string; }\n' ;;
          wordpress)
            printf '    location / { try_files $uri $uri/ /index.php?$args; }\n' ;;
        esac
        echo ""
        emit_php_fastcgi "    "
        echo "    location ~ /\.ht { deny all; }"
        ;;
      static)
        printf '    location / { try_files $uri $uri/index.html =404; }\n' ;;
    esac

    echo "}"
  } > "$CONF_FILE"

  success "Config written → ${CONF_FILE}"
}

# ─── Enable site ──────────────────────────────────────────────────────────────
enable_site() {
  ensure_default_page

  if uses_sites_enabled; then
    local link="/etc/nginx/sites-enabled/${DOMAIN}.conf"
    [[ -L "$link" ]] && rm "$link"
    ln -s "/etc/nginx/sites-available/${DOMAIN}.conf" "$link"
    success "Site enabled → ${link}"
  else
    success "Site enabled → ${CONF_FILE}"
  fi
}

# ─── acme.sh cert issuance with multi-CA fallback ─────────────────────────────
issue_acmesh_cert() {
  local ca_server="$1"      # ACME server URL or alias
  local ca_name="$2"        # Human-readable name
  local -a domain_args=(-d "${DOMAIN}")
  [[ "$ENABLE_WWW" == "true" ]] && domain_args+=(-d "www.${DOMAIN}")

  local cert_dir="/etc/ssl/acmesh/${DOMAIN}"
  mkdir -p "$cert_dir"
  chmod 700 "$cert_dir"  # Restrict access to root only

  info "Trying ${ca_name}..."

  # Issue certificate — capture exit code safely without triggering set -e
  local _issue_rc=0
  local _issue_out=""
  _issue_out=$("$ACMESH_BIN" --issue \
    --server "$ca_server" \
    --webroot "/var/www/letsencrypt" \
    "${domain_args[@]}" \
    --keylength ec-256 \
    --force 2>&1) || _issue_rc=$?
  _log INFO "$_issue_out"
  echo "$_issue_out" | tail -8

  if [[ "$_issue_rc" -eq 0 || "$_issue_rc" -eq 2 ]]; then
    # Install/copy certs to a stable path that nginx references
    if ! "$ACMESH_BIN" --install-cert \
      -d "${DOMAIN}" \
      --cert-file      "${cert_dir}/cert.pem" \
      --key-file       "${cert_dir}/privkey.pem" \
      --fullchain-file "${cert_dir}/fullchain.pem" \
      --reloadcmd      "systemctl reload nginx 2>/dev/null || service nginx reload 2>/dev/null || true" 2>&1 | tail -3; then
      error "Failed to install certificate from ${ca_name}."
      return 1
    fi
    
    # ── Fix certificate file permissions ────────────────────────────────────
    [[ -f "${cert_dir}/privkey.pem" ]] && chmod 600 "${cert_dir}/privkey.pem"  # Private key: read for root only
    [[ -f "${cert_dir}/cert.pem" ]] && chmod 644 "${cert_dir}/cert.pem"        # Public cert: readable to all
    [[ -f "${cert_dir}/fullchain.pem" ]] && chmod 644 "${cert_dir}/fullchain.pem"  # Full chain: readable to all
    
    # ── Validate certificate is functional ──────────────────────────────────────
    if ! openssl x509 -in "${cert_dir}/fullchain.pem" -noout 2>/dev/null; then
      warn "Certificate file exists but validation failed for: ${DOMAIN}"
      return 1
    fi
    
    # ── Verify certificate chain is complete ────────────────────────────────
    local _chain_count; _chain_count=$(grep -c "BEGIN CERTIFICATE" "${cert_dir}/fullchain.pem" 2>/dev/null || echo 0)
    if [[ "$_chain_count" -lt 2 ]]; then
      warn "Certificate chain incomplete (${_chain_count} cert(s) found, expected ≥2)"
    fi
    
    # ── Display certificate details for verification ────────────────────────
    local _issuer; _issuer=$(openssl x509 -in "${cert_dir}/fullchain.pem" -noout -issuer 2>/dev/null | sed 's/issuer=//')
    local _notbefore; _notbefore=$(openssl x509 -in "${cert_dir}/fullchain.pem" -noout -dates 2>/dev/null | grep notBefore | cut -d= -f2)
    local _notafter; _notafter=$(openssl x509 -in "${cert_dir}/fullchain.pem" -noout -dates 2>/dev/null | grep notAfter | cut -d= -f2)
    local _san; _san=$(openssl x509 -in "${cert_dir}/fullchain.pem" -noout -text 2>/dev/null | grep -A 1 "Subject Alternative Name" | tail -1 | sed 's/^[[:space:]]*//;s/,/, /g' || echo "N/A")
    
    success "${ca_name} certificate issued and installed."
    info "Issuer:     ${_issuer}"
    info "Valid from: ${_notbefore}"
    info "Valid to:   ${_notafter}"
    info "Domains:    ${_san}"
    success "Auto-renewal: every 30 days, nginx reloads automatically."
    return 0
  fi
  
  error "Failed to issue certificate from ${ca_name}. Check your DNS configuration and port 80 access."
  return 1
}


handle_ssl_setup() {
  [[ "$FEAT_SSL" != "true" ]] && return
  section "SSL Certificate Setup"
  SSL_ISSUED=true

  case "$SSL_MODE" in
    # ── acme.sh ───────────────────────────────────────────────────────────────
    acmesh)
      # Prepare webroot for HTTP-01 challenge
      ensure_dir "/var/www/letsencrypt/.well-known/acme-challenge"
      
      # ── Set proper permissions for acme challenge directory ──────────────────
      chmod 755 /var/www/letsencrypt/.well-known/acme-challenge
      chmod 755 /var/www/letsencrypt/.well-known
      chmod 755 /var/www/letsencrypt

      # Install acme.sh if needed
      [[ -n "${ACME_EMAIL:-}" ]] || ACME_EMAIL=$(ask_input "Email for certificate notices" "admin@${DOMAIN}")
      install_acmesh

      local cert_dir="/etc/ssl/acmesh/${DOMAIN}"
      mkdir -p "$cert_dir"

      # ── Pre-load nginx so it serves port 80 for the HTTP-01 ACME challenge ──
      # The generated nginx config references SSL cert files that don't exist yet.
      # Create temporary dummy self-signed certs so nginx can pass the config test
      # and reload before the real cert is issued.
      if [[ ! -f "${cert_dir}/fullchain.pem" || ! -f "${cert_dir}/privkey.pem" ]]; then
        info "Creating temporary self-signed certificate for initial nginx load..."
        openssl req -x509 -nodes -days 1 \
          -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
          -keyout "${cert_dir}/privkey.pem" \
          -out    "${cert_dir}/fullchain.pem" \
          -subj   "/CN=${DOMAIN}" 2>/dev/null
        cp "${cert_dir}/fullchain.pem" "${cert_dir}/cert.pem"
        # ── Set proper permissions on self-signed certs ────────────────────────
        chmod 600 "${cert_dir}/privkey.pem"    # Private key: read for root only
        chmod 644 "${cert_dir}/cert.pem"       # Public cert: readable to all
        chmod 644 "${cert_dir}/fullchain.pem"  # Full chain: readable to all
      fi

      # Reload nginx so the ACME challenge path is served on port 80
      if nginx -t 2>/dev/null; then
        systemctl reload-or-restart nginx 2>/dev/null || service nginx reload 2>/dev/null || service nginx start 2>/dev/null || true
        info "Nginx reloaded — port 80 now serves ACME challenge."
      else
        warn "Nginx config test failed before cert issuance — HTTP-01 challenge may fail."
      fi

      local _retry_domains="-d ${DOMAIN}"
      [[ "$ENABLE_WWW" == "true" ]] && _retry_domains+=" -d www.${DOMAIN}"

      case "$ACME_CA" in
        letsencrypt)
          if ! issue_acmesh_cert "letsencrypt" "Let's Encrypt"; then
            SSL_ISSUED=false
            warn "Let's Encrypt failed. Try: ${ACMESH_BIN} --issue --server letsencrypt --webroot /var/www/letsencrypt ${_retry_domains}"
          fi
          ;;
        zerossl)
          if ! issue_acmesh_cert "zerossl" "ZeroSSL"; then
            SSL_ISSUED=false
            warn "ZeroSSL failed. Try: ${ACMESH_BIN} --issue --server zerossl --webroot /var/www/letsencrypt ${_retry_domains}"
          fi
          ;;
        buypass)
          if ! issue_acmesh_cert "https://api.buypass.com/acme/directory" "BuyPass Go SSL"; then
            SSL_ISSUED=false
            warn "BuyPass failed. Try: ${ACMESH_BIN} --issue --server https://api.buypass.com/acme/directory --webroot /var/www/letsencrypt ${_retry_domains}"
          fi
          ;;
        multi)
          info "Multi-CA mode: trying Let's Encrypt first..."
          if ! issue_acmesh_cert "letsencrypt" "Let's Encrypt"; then
            warn "Let's Encrypt failed — trying ZeroSSL..."
            if ! issue_acmesh_cert "zerossl" "ZeroSSL"; then
              warn "ZeroSSL failed — trying BuyPass Go SSL..."
              issue_acmesh_cert "https://api.buypass.com/acme/directory" "BuyPass Go SSL" || \
                die "All CA attempts failed. Check DNS records and port 80 access."
            fi
          fi
          ;;
      esac

      # Add a daily cron for acme.sh renewal checks
      if ! crontab -l 2>/dev/null | grep -q "acme.sh --cron"; then
        (crontab -l 2>/dev/null; \
          echo "0 3 * * * \"${ACMESH_BIN}\" --cron --home \"${ACMESH_DIR}\" > /dev/null 2>&1") | crontab -
        success "Renewal cron set: daily 3 AM — runs silently, reloads nginx on success."
      fi
      ;;

    # ── Self-signed ───────────────────────────────────────────────────────────
    selfsigned)
      mkdir -p /etc/ssl/selfsigned
      info "Generating self-signed certificate for ${DOMAIN}..."
      
      if [[ "$ENABLE_WWW" == "true" ]]; then
        local tmp_cnf; tmp_cnf=$(mktemp /tmp/ossl-XXXXXX.cnf)
        cat > "$tmp_cnf" <<CNF
[req]
default_bits=2048
prompt=no
default_md=sha256
distinguished_name=dn
x509_extensions=v3_req
[dn]
C=US
ST=State
L=City
O=Development
CN=${DOMAIN}
[v3_req]
basicConstraints=CA:FALSE
keyUsage=nonRepudiation, digitalSignature, keyEncipherment
subjectAltName=@alt
[alt]
DNS.1=${DOMAIN}
DNS.2=www.${DOMAIN}
CNF
        openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
          -keyout "/etc/ssl/selfsigned/${DOMAIN}.key" \
          -out    "/etc/ssl/selfsigned/${DOMAIN}.crt" \
          -config "$tmp_cnf" 2>/dev/null || {
          warn "Failed to generate self-signed certificate"
          rm -f "$tmp_cnf"
          return 1
        }
        rm -f "$tmp_cnf"
        
        # ── Validate generated certificate ─────────────────────────────────────
        if openssl x509 -in "/etc/ssl/selfsigned/${DOMAIN}.crt" -noout 2>/dev/null; then
          chmod 600 "/etc/ssl/selfsigned/${DOMAIN}.key"
          chmod 644 "/etc/ssl/selfsigned/${DOMAIN}.crt"
          local _san_list; _san_list=$(openssl x509 -in "/etc/ssl/selfsigned/${DOMAIN}.crt" -noout -text 2>/dev/null | grep -A 1 "Subject Alternative Name" | tail -1 | sed 's/^[[:space:]]*//;s/,/, /g')
          local _notafter; _notafter=$(openssl x509 -in "/etc/ssl/selfsigned/${DOMAIN}.crt" -noout -dates 2>/dev/null | grep notAfter | cut -d= -f2)
          success "Self-signed SAN cert: ${DOMAIN} + www.${DOMAIN}"
          info "Domains:   ${_san_list}"
          info "Expires:   ${_notafter}"
          info "Note:      ⚠️  Browser warning expected (self-signed only for dev/testing)"
        else
          error "Certificate validation failed"
          return 1
        fi
      else
        openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
          -keyout "/etc/ssl/selfsigned/${DOMAIN}.key" \
          -out    "/etc/ssl/selfsigned/${DOMAIN}.crt" \
          -subj   "/C=US/ST=State/L=City/O=Development/CN=${DOMAIN}" 2>/dev/null || {
          warn "Failed to generate self-signed certificate"
          return 1
        }
        
        # ── Validate generated certificate ─────────────────────────────────────
        if openssl x509 -in "/etc/ssl/selfsigned/${DOMAIN}.crt" -noout 2>/dev/null; then
          chmod 600 "/etc/ssl/selfsigned/${DOMAIN}.key"
          chmod 644 "/etc/ssl/selfsigned/${DOMAIN}.crt"
          local _notafter; _notafter=$(openssl x509 -in "/etc/ssl/selfsigned/${DOMAIN}.crt" -noout -dates 2>/dev/null | grep notAfter | cut -d= -f2)
          success "Self-signed certificate generated"
          info "Domain:    ${DOMAIN}"
          info "Expires:   ${_notafter}"
          info "Note:      ⚠️  Browser warning expected (self-signed only for dev/testing)"
        else
          error "Certificate validation failed"
          return 1
        fi
      fi
      ;;

    # ── Manual ────────────────────────────────────────────────────────────────
    manual)
      info "Validating manual SSL certificates..."
      
      # ── Validate certificate file exists and is valid ────────────────────
      if [[ ! -f "$SSL_CERT_PATH" ]]; then
        error "Certificate file not found: ${SSL_CERT_PATH}"
        return 1
      fi
      
      if ! openssl x509 -in "$SSL_CERT_PATH" -noout 2>/dev/null; then
        error "Certificate validation failed: ${SSL_CERT_PATH}"
        return 1
      fi
      
      # ── Validate private key exists and is valid ────────────────────────
      if [[ ! -f "$SSL_KEY_PATH" ]]; then
        error "Private key file not found: ${SSL_KEY_PATH}"
        return 1
      fi
      
      if ! openssl pkey -in "$SSL_KEY_PATH" -noout 2>/dev/null; then
        error "Private key validation failed: ${SSL_KEY_PATH}"
        return 1
      fi
      
      # ── Verify certificate chain completeness ──────────────────────────
      if grep -q "BEGIN CERTIFICATE" "$SSL_CERT_PATH"; then
        local _chain_count; _chain_count=$(grep -c "BEGIN CERTIFICATE" "$SSL_CERT_PATH")
        if [[ "$_chain_count" -eq 1 ]]; then
          warn "Certificate appears to be standalone (only leaf cert). For full chain, concatenate: leaf + intermediate + root"
        fi
      fi
      
      # ── Display certificate details ────────────────────────────────────
      local _subject; _subject=$(openssl x509 -in "$SSL_CERT_PATH" -noout -subject 2>/dev/null | sed 's/subject=//')
      local _issuer; _issuer=$(openssl x509 -in "$SSL_CERT_PATH" -noout -issuer 2>/dev/null | sed 's/issuer=//')
      local _notafter; _notafter=$(openssl x509 -in "$SSL_CERT_PATH" -noout -dates 2>/dev/null | grep notAfter | cut -d= -f2)
      
      success "Manual certificates validated successfully"
      info "Subject:   ${_subject}"
      info "Issuer:    ${_issuer}"
      info "Expires:   ${_notafter}"
      
      # ── Check expiration warning (openssl -checkend is portable, no GNU date) ─
      if ! openssl x509 -in "$SSL_CERT_PATH" -noout -checkend 0 2>/dev/null; then
        error "Certificate has EXPIRED — replace it before proceeding"
        return 1
      elif ! openssl x509 -in "$SSL_CERT_PATH" -noout -checkend 2592000 2>/dev/null; then
        warn "Certificate expires within 30 days — renewal recommended"
      fi
      ;;
  esac
}

# ─── Basic auth ───────────────────────────────────────────────────────────────
handle_basic_auth() {
  [[ "$FEAT_AUTH" != "true" ]] && return
  section "Basic Authentication"
  local htpf="/etc/nginx/.htpasswd_${DOMAIN//./_}"
  command -v htpasswd &>/dev/null || case "$PKG_MGR" in
    apt)     DEBIAN_FRONTEND=noninteractive apt-get install -y -qq apache2-utils ;;
    dnf|yum) ${PKG_MGR} install -y -q httpd-tools ;;
    pacman)  pacman -Sy --noconfirm --needed apache ;;
  esac
  local _ap=""
  trap 'stty echo 2>/dev/null || true' RETURN
  stty -echo
  read -rp "$(echo -e "${YELLOW}?${RESET} Password for '${AUTH_USER}': ")" _ap
  stty echo; echo ""
  trap - RETURN
  if command -v htpasswd &>/dev/null; then
    htpasswd -nbB "$AUTH_USER" "$_ap" > "$htpf"
  else
    echo "${AUTH_USER}:$(openssl passwd -apr1 "$_ap")" > "$htpf"
  fi
  chown "root:${NGINX_GROUP:-www-data}" "$htpf" 2>/dev/null || true
  chmod 640 "$htpf"
  success "htpasswd created: ${htpf}"
}

# ─── Test & reload ────────────────────────────────────────────────────────────
test_and_reload() {
  section "Testing & Reloading Nginx"
  if [[ "${FEAT_SSL:-false}" == "true" && "${FEAT_HTTP3:-false}" == "true" ]]; then
    open_http3_firewall_port
  fi
  nginx -t 2>&1 || { error "Config test FAILED."; warn "Fix: ${CONF_FILE}"; exit 1; }
  success "Config test passed."
  if systemctl reload-or-restart nginx 2>/dev/null || \
     service nginx reload 2>/dev/null || \
     service nginx start 2>/dev/null; then
    success "Nginx reloaded."
  else
    warn "Could not reload — run: sudo systemctl reload-or-restart nginx"
  fi

  if [[ "$SITE_TYPE" == "proxy" && "$PROXY_PORT" == "9090" ]]; then
    local -a _cockpit_domains=("${DOMAIN}")
    [[ "${ENABLE_WWW:-false}" == "true" ]] && _cockpit_domains+=("www.${DOMAIN}")
    if command -v cockpit_add_origin &>/dev/null; then
      local _cd
      for _cd in "${_cockpit_domains[@]}"; do
        cockpit_add_origin "$_cd" 2>/dev/null || true
      done
    elif [[ -f /etc/cockpit/cockpit.conf || -d /etc/cockpit ]] || systemctl list-unit-files cockpit.socket &>/dev/null 2>&1; then
      local _cockpit_conf="/etc/cockpit/cockpit.conf"
      local _cockpit_changed=false _ctmp _cd
      local _origin_pairs=""
      for _cd in "${_cockpit_domains[@]}"; do
        _origin_pairs+=" https://${_cd} wss://${_cd}"
      done
      mkdir -p /etc/cockpit
      if [[ ! -f "$_cockpit_conf" ]]; then
        cat > "$_cockpit_conf" <<COCKPITFALLBACK
[WebService]
Origins = https://localhost:9090 http://localhost:9090 https://127.0.0.1:9090 http://127.0.0.1:9090${_origin_pairs}
ProtocolHeader = X-Forwarded-Proto
ForwardedForHeader = X-Forwarded-For
AllowUnencrypted = true
COCKPITFALLBACK
        chmod 644 "$_cockpit_conf"
        _cockpit_changed=true
      elif ! grep -q '^\[WebService\]' "$_cockpit_conf" 2>/dev/null; then
        printf '\n[WebService]\nOrigins = https://localhost:9090 http://localhost:9090 https://127.0.0.1:9090 http://127.0.0.1:9090%s\nProtocolHeader = X-Forwarded-Proto\nForwardedForHeader = X-Forwarded-For\nAllowUnencrypted = true\n' "$_origin_pairs" >> "$_cockpit_conf"
        _cockpit_changed=true
      else
        # Strip legacy wildcard tokens (https://* / wss://*) that Cockpit rejects/ignores
        if grep -qE '^Origins[[:space:]]*=.*(https://\*|wss://\*)' "$_cockpit_conf" 2>/dev/null; then
          _ctmp=$(mktemp)
          awk '/^Origins[[:space:]]*=/ { gsub(/[[:space:]]+(https|wss):\/\/\*/, ""); } { print }' "$_cockpit_conf" > "$_ctmp"
          mv "$_ctmp" "$_cockpit_conf"
          chmod 644 "$_cockpit_conf"
          _cockpit_changed=true
        fi
        if grep -q '^Origins[[:space:]]*=' "$_cockpit_conf" 2>/dev/null; then
          for _cd in "${_cockpit_domains[@]}"; do
            if ! awk -v target="https://${_cd}" '
                /^Origins[[:space:]]*=/ {
                    for (i = 1; i <= NF; i++) if ($i == target) found = 1
                }
                END { exit (found ? 0 : 1) }
            ' "$_cockpit_conf"; then
              _ctmp=$(mktemp)
              awk -v dom="$_cd" '/^Origins[[:space:]]*=/ { $0 = $0 " https://" dom " wss://" dom } { print }' "$_cockpit_conf" > "$_ctmp"
              mv "$_ctmp" "$_cockpit_conf"
              chmod 644 "$_cockpit_conf"
              _cockpit_changed=true
            fi
          done
        else
          _ctmp=$(mktemp)
          awk -v pairs="$_origin_pairs" '{ print } /^\[WebService\]/ { print "Origins = https://localhost:9090 http://localhost:9090 https://127.0.0.1:9090 http://127.0.0.1:9090" pairs }' "$_cockpit_conf" > "$_ctmp"
          mv "$_ctmp" "$_cockpit_conf"
          chmod 644 "$_cockpit_conf"
          _cockpit_changed=true
        fi
        if ! grep -q '^ProtocolHeader' "$_cockpit_conf" 2>/dev/null; then
          _ctmp=$(mktemp)
          awk '{ print } /^\[WebService\]/ { print "ProtocolHeader = X-Forwarded-Proto" }' "$_cockpit_conf" > "$_ctmp"
          mv "$_ctmp" "$_cockpit_conf"
          chmod 644 "$_cockpit_conf"
          _cockpit_changed=true
        fi
        if ! grep -q '^ForwardedForHeader' "$_cockpit_conf" 2>/dev/null; then
          _ctmp=$(mktemp)
          awk '{ print } /^\[WebService\]/ { print "ForwardedForHeader = X-Forwarded-For" }' "$_cockpit_conf" > "$_ctmp"
          mv "$_ctmp" "$_cockpit_conf"
          chmod 644 "$_cockpit_conf"
          _cockpit_changed=true
        fi
        if ! grep -q '^AllowUnencrypted' "$_cockpit_conf" 2>/dev/null; then
          _ctmp=$(mktemp)
          awk '{ print } /^\[WebService\]/ { print "AllowUnencrypted = true" }' "$_cockpit_conf" > "$_ctmp"
          mv "$_ctmp" "$_cockpit_conf"
          chmod 644 "$_cockpit_conf"
          _cockpit_changed=true
        fi
      fi
      if $_cockpit_changed; then
        systemctl stop cockpit.service 2>/dev/null || true
        systemctl restart cockpit.socket 2>/dev/null || true
        success "Registered ${_cockpit_domains[*]} in Cockpit Origins (${_cockpit_conf})."
      fi
    fi
  fi
}

# ─── Final summary ────────────────────────────────────────────────────────────
final_summary() {
  divider
  if [[ "${SSL_MODE:-}" == "acmesh" && "${SSL_ISSUED:-true}" != "true" ]]; then
    echo -e "${YELLOW}${BOLD}"
    echo "  ⚠   Setup finished, but SSL certificate issuance failed (temporary 1-day self-signed cert is active)."
    echo -e "${RESET}"
  else
    echo -e "${GREEN}${BOLD}"
    echo "  ✅  Setup complete!"
    echo -e "${RESET}"
  fi
  local proto="http"; [[ "$FEAT_SSL" == "true" ]] && proto="https"
  echo -e "  ${BOLD}Live URL       :${RESET} ${proto}://${DOMAIN}"
  [[ "$ENABLE_WWW" == "true" ]] && \
    echo -e "                   ${proto}://www.${DOMAIN}  ${CYAN}(same server — no redirect)${RESET}"
  [[ "$SITE_TYPE" == "proxy" ]] && echo -e "  ${BOLD}Proxying to    :${RESET} ${PROXY_PASS}"
  echo -e "  ${BOLD}Config         :${RESET} ${CONF_FILE}"
  [[ -n "${ROOT_DIR:-}" ]] && echo -e "  ${BOLD}Document root  :${RESET} ${ROOT_DIR}"
  [[ -n "${UPLOAD_DIR:-}" ]] && echo -e "  ${BOLD}Upload dir     :${RESET} ${UPLOAD_DIR}  (max ${UPLOAD_MAX_SIZE})"
  if [[ "${FEAT_SSL:-false}" == "true" ]]; then
    if [[ "${FEAT_HTTP3:-false}" == "true" ]]; then
      echo -e "  ${BOLD}Protocols      :${RESET} HTTP/2 + HTTP/3 (QUIC, UDP 443)"
    else
      echo -e "  ${BOLD}Protocols      :${RESET} HTTP/2"
    fi
  fi
  if [[ "${SSL_MODE:-}" == "acmesh" ]]; then
    echo -e "  ${BOLD}SSL certs      :${RESET} /etc/ssl/acmesh/${DOMAIN}/"
    echo -e "  ${BOLD}Renewal        :${RESET} Automatic (acme.sh cron, 3 AM daily)"
    echo -e "  ${BOLD}On renewal     :${RESET} systemctl reload nginx — zero downtime"
  fi
  if [[ "$SITE_TYPE" == "proxy" && "$PROXY_PORT" == "9090" ]]; then
    echo ""
    echo -e "  ${YELLOW}${BOLD}Cockpit Security Tip:${RESET}"
    echo -e "  For public Cockpit domains, consider restricting access with IP allow-listing"
    echo -e "  or Cloudflare Access. Private SSH tunnel access ('tunnel') also remains available."
  fi
  echo ""
  echo -e "  ${CYAN}Commands:${RESET}"
  echo -e "  sudo nginx -t"
  echo -e "  sudo systemctl reload nginx"
  echo -e "  ${ACMESH_BIN:-~/.acme.sh/acme.sh} --cron          # test renewal manually"
  echo -e "  ${ACMESH_BIN:-~/.acme.sh/acme.sh} --list          # view all certs & expiry"
  echo -e "  tail -f /var/log/nginx/${DOMAIN}-error.log"
  divider
}

# ─── Migrate a single Nginx config file to modern HTTP/2 + HTTP/3 ────────────
migrate_http_conf_file() {
  local src="$1"
  local dst="$2"
  local migrate_http2="${3:-0}"
  local enable_http3="${4:-0}"
  local disable_stapling="${5:-0}"

  awk \
    -v migrate_http2="$migrate_http2" \
    -v enable_http3="$enable_http3" \
    -v disable_stapling="$disable_stapling" '
    function count_char(s, ch,    i, n) {
      n = 0
      for (i = 1; i <= length(s); i++) {
        if (substr(s, i, 1) == ch) n++
      }
      return n
    }

    function split_comment(line,    pos) {
      pos = index(line, "#")
      if (pos > 0) {
        code_part = substr(line, 1, pos - 1)
        comment_part = substr(line, pos)
      } else {
        code_part = line
        comment_part = ""
      }
    }

    function reset_block() {
      in_server = 0
      depth = 0
      buf_len = 0
      is_ssl_443 = 0
      has_ipv4_ssl = 0
      has_ipv6_ssl = 0
      has_ipv4_quic = 0
      has_ipv6_quic = 0
      has_http2_dir = 0
      has_http3_dir = 0
      has_altsvc = 0
      last_listen_idx = 0
      indent = "    "
    }

    function flush_block(    i, line, lead, rest, ws_len) {
      if (!is_ssl_443) {
        for (i = 1; i <= buf_len; i++) {
          print buf[i]
        }
        reset_block()
        return
      }

      for (i = 1; i <= buf_len; i++) {
        line = buf[i]
        split_comment(line)

        if (migrate_http2 == 1 && code_part ~ /^[[:space:]]*listen[[:space:]]+/) {
          if (code_part ~ /(^|[[:space:]:])443([[:space:];])/ && code_part ~ /[[:space:]]http2([[:space:];])/) {
            while (match(code_part, /[[:space:]]+http2([[:space:];])/)) {
              code_part = substr(code_part, 1, RSTART - 1) substr(code_part, RSTART + RLENGTH - 1)
            }
            line = code_part comment_part
          }
        }

        if (enable_http3 == 1 && code_part ~ /^[[:space:]]*ssl_protocols[[:space:]]+/ && code_part !~ /TLSv1\.3/) {
          sub(/[[:space:]]*;/, " TLSv1.3;", code_part)
          line = code_part comment_part
        }

        if (disable_stapling == 1 && code_part ~ /^[[:space:]]*ssl_stapling(_verify)?[[:space:]]+/) {
          match(line, /^[[:space:]]*/)
          ws_len = RLENGTH
          lead = substr(line, 1, ws_len)
          rest = substr(line, ws_len + 1)
          line = lead "# " rest " # disabled: no OCSP responder"
        }

        print line

        if (i == last_listen_idx) {
          if (enable_http3 == 1 && has_ipv4_ssl && !has_ipv4_quic) {
            print indent "listen 443 quic;"
          }
          if (enable_http3 == 1 && has_ipv6_ssl && !has_ipv6_quic) {
            print indent "listen [::]:443 quic;"
          }
          if (migrate_http2 == 1 && !has_http2_dir) {
            print indent "http2 on;"
          }
          if (enable_http3 == 1 && !has_http3_dir) {
            print indent "http3 on;"
          }
          if (enable_http3 == 1 && !has_altsvc) {
            print indent "add_header Alt-Svc \x27h3=\":443\"; ma=86400\x27 always;"
          }
        }
      }

      reset_block()
    }

    BEGIN { reset_block() }

    {
      split_comment($0)

      if (!in_server) {
        if (code_part ~ /^[[:space:]]*server[[:space:]]*\{/) {
          in_server = 1
          depth = count_char(code_part, "{") - count_char(code_part, "}")
          buf_len = 1
          buf[buf_len] = $0
          if (depth <= 0) {
            flush_block()
          }
        } else {
          print $0
        }
        next
      }

      buf_len++
      buf[buf_len] = $0

      if (depth == 1) {
        if (code_part ~ /^[[:space:]]*listen[[:space:]]+/) {
          if (code_part ~ /(^|[[:space:]:])443([[:space:];])/) {
            last_listen_idx = buf_len
            if (match($0, /^[[:space:]]*/)) {
              if (RLENGTH > 0) indent = substr($0, 1, RLENGTH)
            }
            if (code_part ~ /[[:space:]]ssl([[:space:];])/) {
              is_ssl_443 = 1
              if (code_part ~ /\[::\]:443/) {
                has_ipv6_ssl = 1
              } else {
                has_ipv4_ssl = 1
              }
            }
            if (code_part ~ /[[:space:]]quic([[:space:];])/) {
              if (code_part ~ /\[::\]:443/) {
                has_ipv6_quic = 1
              } else {
                has_ipv4_quic = 1
              }
            }
          }
        } else if (code_part ~ /^[[:space:]]*http2[[:space:]]+on[[:space:]]*;/) {
          has_http2_dir = 1
        } else if (code_part ~ /^[[:space:]]*http3[[:space:]]+on[[:space:]]*;/) {
          has_http3_dir = 1
        } else if (code_part ~ /Alt-Svc/) {
          has_altsvc = 1
        }
      }

      depth += count_char(code_part, "{") - count_char(code_part, "}")
      if (depth <= 0) {
        flush_block()
      }
    }

    END {
      if (in_server && buf_len > 0) {
        flush_block()
      }
    }
  ' "$src" > "$dst"
}

# ─── Migrate all existing sites in /etc/nginx/sites-available/ ───────────────
migrate_http_protocols() {
  local auto_yes="${1:-false}"
  section "HTTP/2 & HTTP/3 Migration"

  if ! command -v nginx &>/dev/null; then
    die "Nginx is not installed."
  fi

  NGINX_VERSION=$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "unknown")
  info "Detected Nginx version: ${NGINX_VERSION}"

  local migrate_http2=0
  local enable_http3=0
  if nginx_supports_http2_directive; then
    migrate_http2=1
    success "Modern 'http2 on;' directive supported (Nginx >= 1.25.1)."
  else
    warn "Nginx < 1.25.1 — keeping legacy 'listen 443 ssl http2;' syntax."
  fi

  if nginx_supports_http3; then
    enable_http3=1
    success "HTTP/3 (QUIC) module detected (--with-http_v3_module)."
  else
    warn "HTTP/3 (QUIC) module not compiled into this Nginx build — migrating HTTP/2 only."
  fi

  if (( migrate_http2 == 0 && enable_http3 == 0 )); then
    warn "Installed Nginx (${NGINX_VERSION}) does not support modern 'http2 on;' or HTTP/3. Nothing to migrate."
    return 0
  fi

  local sites_avail="/etc/nginx/sites-available"
  local -a configs=()
  local f base
  shopt -s nullglob
  for f in "${sites_avail}"/*.conf; do
    base="$(basename "$f")"
    [[ "$base" == *.bak* || "$base" == _acme_challenge_* ]] && continue
    configs+=("$f")
  done
  shopt -u nullglob

  if (( ${#configs[@]} == 0 )); then
    info "No site configs found in ${sites_avail}."
    return 0
  fi

  info "Found ${#configs[@]} site config(s) to inspect in ${sites_avail}."
  if [[ "$auto_yes" != "true" ]]; then
    ask_yes_no "Proceed with backing up and migrating existing SSL site configs?" "y" || {
      info "Migration cancelled. No changes made."
      return 0
    }
  fi

  local backup_dir="/etc/nginx/backups/http-migrate-$(date +%Y%m%d%H%M%S)"
  mkdir -p "$backup_dir"
  local quic_conf="/etc/nginx/conf.d/00-quic-reuseport.conf"
  local quic_conf_existed=false
  [[ -f "$quic_conf" ]] && quic_conf_existed=true
  local quic_conf_created=false

  local -a changed_files=()
  local tmp_out cert_path ocsp_uri disable_stapling
  tmp_out="$(mktemp)"

  for f in "${configs[@]}"; do
    disable_stapling=0
    cert_path=$(awk '/^[[:space:]]*ssl_certificate[[:space:]]+/ { gsub(/;/, "", $2); print $2; exit }' "$f" 2>/dev/null || true)
    if [[ -n "$cert_path" ]]; then
      if [[ -f "$cert_path" ]]; then
        ocsp_uri=$(openssl x509 -in "$cert_path" -noout -ocsp_uri 2>/dev/null || true)
        [[ -z "$ocsp_uri" ]] && disable_stapling=1
      elif [[ "$cert_path" == /etc/ssl/acmesh/* || "$cert_path" == /etc/letsencrypt/* || "$cert_path" == /etc/ssl/selfsigned/* ]]; then
        disable_stapling=1
      fi
    fi

    migrate_http_conf_file "$f" "$tmp_out" "$migrate_http2" "$enable_http3" "$disable_stapling"
    if ! cmp -s "$f" "$tmp_out"; then
      cp -p "$f" "${backup_dir}/$(basename "$f")"
      cp "$tmp_out" "$f"
      changed_files+=("$f")
      success "Migrated → ${f}"
    else
      info "Already up to date: ${f}"
    fi
  done
  rm -f "$tmp_out"

  if (( enable_http3 == 1 )); then
    ensure_quic_reuseport_listener
    if [[ "$quic_conf_existed" == "false" && -f "$quic_conf" ]]; then
      quic_conf_created=true
    fi
    open_http3_firewall_port
  fi

  section "Testing & Reloading Nginx"
  if nginx -t 2>&1; then
    success "Config test passed."
    systemctl reload nginx 2>/dev/null || service nginx reload 2>/dev/null || \
      warn "Could not reload — run: sudo systemctl reload nginx"
    success "Nginx reloaded."
    divider
    echo -e "${GREEN}${BOLD}"
    echo "  ✅  HTTP/2 & HTTP/3 migration complete!"
    echo -e "${RESET}"
    echo -e "  ${BOLD}Configs updated:${RESET} ${#changed_files[@]}"
    echo -e "  ${BOLD}Backup dir     :${RESET} ${backup_dir}"
    (( enable_http3 == 1 )) && echo -e "  ${BOLD}QUIC listener  :${RESET} ${quic_conf}"
    echo ""
    echo -e "  ${CYAN}Verify:${RESET}"
    echo -e "  sudo nginx -t"
    echo -e "  curl -I --http2 https://your-domain.com"
    (( enable_http3 == 1 )) && echo -e "  curl -I --http3 https://your-domain.com"
    divider
  else
    error "nginx -t FAILED — rolling back all changes..."
    local cf
    for cf in "${changed_files[@]}"; do
      cp -p "${backup_dir}/$(basename "$cf")" "$cf"
      warn "Restored: ${cf}"
    done
    if [[ "$quic_conf_created" == "true" ]]; then
      rm -f "$quic_conf"
      warn "Removed: ${quic_conf}"
    fi
    die "Migration rolled back. Original configs preserved in ${backup_dir}."
  fi
}

# ─── Usage ────────────────────────────────────────────────────────────────────
show_usage() {
  cat <<USAGE
Usage: sudo ./nginx.sh [OPTIONS]

Options:
  (no options)           Interactive domain setup wizard
  --migrate-http         Migrate existing SSL sites to modern HTTP/2 + HTTP/3
  --migrate              Alias for --migrate-http
  --migrate-http2-http3  Alias for --migrate-http
  -y, --yes              Skip confirmation prompt during migration
  -h, --help             Show this help message
USAGE
}

# ─── Main ─────────────────────────────────────────────────────────────────────
main() {
  local mode="wizard"
  local auto_yes="false"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --migrate|--migrate-http|--migrate-http2-http3) mode="migrate" ;;
      -y|--yes) auto_yes="true" ;;
      -h|--help) show_usage; exit 0 ;;
      *) die "Unknown option: $1 (try --help)" ;;
    esac
    shift
  done

  if [[ "$mode" == "migrate" ]]; then
    banner
    check_root
    migrate_http_protocols "$auto_yes"
    exit 0
  fi

  banner
  check_root
  detect_os
  check_dependencies
  install_nginx
  collect_domain
  collect_site_type
  collect_ssl
  collect_performance
  collect_rate_limits
  collect_misc
  collect_upload
  collect_security
  confirm_summary
  generate_config
  enable_site
  handle_ssl_setup
  handle_basic_auth
  test_and_reload
  final_summary
}

main "$@"
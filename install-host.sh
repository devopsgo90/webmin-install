#!/usr/bin/env bash
#
# install-host.sh — install Webmin on the host and bind it to loopback.
#
# This gives Webmin root-level control of the host. Use only on a host you
# administer, and do not expose port 10000 directly.
#
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DOMAIN=""
EMAIL=""
HOST_PORT="10000"
PASSWORD_FILE=""
NO_NGINX=0
DRY_RUN=0

log()  { printf '[host] %s\n' "$*"; }
warn() { printf '[host][WARN] %s\n' "$*" >&2; }
die()  { printf '[host][ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: sudo ./install-host.sh [options]

Install Webmin on this host, bind it to 127.0.0.1:10000 with TLS, and
optionally configure nginx + Let's Encrypt for a public domain.

Options:
  --domain DOMAIN        Public domain (enables nginx/LE; requires root)
  --email EMAIL          ACME email for --domain
  --port PORT            Loopback port (default: 10000)
  --password-file FILE   Read root password from FILE (first line)
  --no-nginx             Do not configure nginx even with --domain
  --dry-run              Print the plan; change nothing
  -h, --help             Show this help

Environment:
  WEBMIN_ROOT_PASSWORD   Root password (prefer prompt/file; visible in environ)

Notes:
  - Webmin on the host manages the host (root-level). Use with care.
  - If the webmin package is already installed, this script refuses to run.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --domain) [ "$#" -ge 2 ] || die "--domain requires a value"; DOMAIN="$2"; shift ;;
        --domain=*) DOMAIN="${1#*=}" ;;
        --email) [ "$#" -ge 2 ] || die "--email requires a value"; EMAIL="$2"; shift ;;
        --email=*) EMAIL="${1#*=}" ;;
        --port) [ "$#" -ge 2 ] || die "--port requires a value"; HOST_PORT="$2"; shift ;;
        --port=*) HOST_PORT="${1#*=}" ;;
        --password-file) [ "$#" -ge 2 ] || die "--password-file requires a path"; PASSWORD_FILE="$2"; shift ;;
        --password-file=*) PASSWORD_FILE="${1#*=}" ;;
        --no-nginx) NO_NGINX=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) die "unknown option: $1 (try --help)" ;;
    esac
    shift
done

case "$HOST_PORT" in
    ''|*[!0-9]*) die "--port must be a number" ;;
esac
if ! { [ "$HOST_PORT" -ge 1 ] && [ "$HOST_PORT" -le 65535 ]; }; then
    die "--port out of range"
fi

if [ -n "$DOMAIN" ] && [ -z "$EMAIL" ]; then
    die "--email is required with --domain"
fi
if [ -n "$DOMAIN" ]; then
    if ! [[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]; then
        die "invalid domain: $DOMAIN"
    fi
fi

if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
fi
case "${ID:-}" in
    debian|ubuntu) ;;
    *) die "this installer supports Debian/Ubuntu (found: ${ID:-unknown})" ;;
esac

if dpkg -s webmin >/dev/null 2>&1; then
    die "the webmin package is already installed. Remove/uninstall it first, or use the existing installation."
fi

if [ "$DRY_RUN" -eq 1 ]; then
    log "dry run: OS=${PRETTY_NAME:-unknown} port=$HOST_PORT domain=${DOMAIN:-<none>}"
    log "would add the official Webmin apt repo and install the webmin package"
    log "would configure /etc/webmin/miniserv.conf: bind=127.0.0.1 port=$HOST_PORT ssl=1 listen=0"
    log "would generate /etc/webmin/miniserv.pem if missing"
    log "would set the root password (prompt, WEBMIN_ROOT_PASSWORD, or --password-file)"
    log "would enable/start webmin and verify https://127.0.0.1:$HOST_PORT/session_login.cgi"
    if [ -n "$DOMAIN" ] && [ "$NO_NGINX" -eq 0 ]; then
        log "would run: sudo bash $SCRIPT_DIR/setup-nginx.sh --domain $DOMAIN --email $EMAIL --backend 127.0.0.1:$HOST_PORT"
    else
        log "no nginx/LE changes"
    fi
    exit 0
fi

[ "$(id -u)" -eq 0 ] || die "run this script with sudo"

if ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | grep -qE "(:|\.)${HOST_PORT}$"; then
    die "port $HOST_PORT is already in use; stop that service or choose another --port"
fi

if [ -n "$PASSWORD_FILE" ]; then
    [ -r "$PASSWORD_FILE" ] || die "cannot read password file: $PASSWORD_FILE"
    perms="$(stat -c '%a' "$PASSWORD_FILE" 2>/dev/null || echo '???')"
    case "$perms" in
        600|400) ;;
        *) warn "password file permissions are $perms; prefer 600/400" ;;
    esac
fi

# --- install Webmin --------------------------------------------------------
log "installing prerequisites"
apt-get update -qq
apt-get install -y -qq ca-certificates curl gnupg openssl iproute2

log "adding the official Webmin apt repository"
install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://download.webmin.com/developers-key.asc \
    | gpg --dearmor -o /etc/apt/keyrings/webmin.gpg
echo 'deb [signed-by=/etc/apt/keyrings/webmin.gpg] https://download.webmin.com/download/newkey/repository stable contrib' \
    > /etc/apt/sources.list.d/webmin.list
apt-get update -qq
log "installing webmin package"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq webmin

# The package may start/miniserv on all interfaces; stop it before hardening.
systemctl stop webmin 2>/dev/null || true
systemctl disable webmin 2>/dev/null || true

if [ -e /etc/webmin ] && [ ! -e /etc/webmin.bak-install ]; then
    BACKUP="/var/backups/webmin-etc-webmin-$(date -u +%Y%m%dT%H%M%SZ).tar.gz"
    mkdir -p /var/backups
    tar -czf "$BACKUP" -C / etc/webmin
    log "backed up existing /etc/webmin to $BACKUP"
fi

# --- bind to loopback with TLS ---------------------------------------------
CONF="/etc/webmin/miniserv.conf"
[ -f "$CONF" ] || die "$CONF not found after package installation"
cp -a "$CONF" "$CONF.bak-install-$(date -u +%Y%m%dT%H%M%SZ)"

set_conf() {
    local key="$1" val="$2"
    if grep -qE "^${key}=" "$CONF"; then
        sed -i "s|^${key}=.*|${key}=${val}|" "$CONF"
    else
        printf '%s=%s\n' "$key" "$val" >> "$CONF"
    fi
}

log "configuring Webmin to listen on 127.0.0.1:$HOST_PORT"
set_conf bind 127.0.0.1
set_conf port "$HOST_PORT"
set_conf ssl 1
set_conf listen 0

CERT="/etc/webmin/miniserv.pem"
if [ ! -s "$CERT" ]; then
    FQDN="$(hostname -f 2>/dev/null || hostname)"
    log "generating self-signed Webmin certificate for $FQDN"
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -keyout /tmp/webmin.key -out /tmp/webmin.crt \
        -subj "/CN=$FQDN" \
        -addext "subjectAltName=DNS:$FQDN,DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
    cat /tmp/webmin.crt /tmp/webmin.key > "$CERT"
    chmod 600 "$CERT"
    rm -f /tmp/webmin.key /tmp/webmin.crt
fi

# --- root password ---------------------------------------------------------
PW="${WEBMIN_ROOT_PASSWORD:-}"
if [ -z "$PW" ] && [ -n "$PASSWORD_FILE" ]; then
    PW="$(head -n 1 "$PASSWORD_FILE")"
fi
ROOT_STATE="$(passwd -S root | awk '{print $2}')"
if [ -z "$PW" ]; then
    if [ "$ROOT_STATE" = "P" ]; then
        log "root already has a password; using it for Webmin"
    else
        [ -t 0 ] || die "root has no usable password; set one interactively or provide WEBMIN_ROOT_PASSWORD/--password-file"
        printf 'New root password: ' >&2
        read -r -s PW
        printf '\n' >&2
        printf 'Repeat root password: ' >&2
        read -r -s PW2
        printf '\n' >&2
        [ "$PW" = "$PW2" ] || die "passwords do not match"
    fi
fi
if [ -n "$PW" ]; then
    [ "${#PW}" -ge 8 ] || die "use a root password of at least 8 characters"
    case "$PW" in
        *$'\n'*) die "password must not contain newlines" ;;
    esac
    HASH="$(openssl passwd -6 "$PW")"
    usermod -p "$HASH" root
    log "root password updated (SHA-512)"
fi

# --- start/verify ----------------------------------------------------------
log "enabling and starting webmin"
systemctl enable --now webmin

ready=0
for _ in $(seq 1 60); do
    if curl -kfsS --max-time 3 "https://127.0.0.1:${HOST_PORT}/session_login.cgi" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    echo "[host][ERROR] Webmin did not become ready; journalctl -u webmin -n 100 --no-pager" >&2
    exit 1
fi

if ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | grep -qE "(^|:)${HOST_PORT}$"; then
    if ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | grep -qE "(^|.*\\b)(0\\.0\\.0\\.0|\\[::\\]):${HOST_PORT}$"; then
        warn "Webmin also appears to listen on a wildcard interface; check miniserv.conf bind/port"
    fi
fi
if ! ss -lnt 2>/dev/null | awk 'NR>1 {print $4}' | grep -qE "127\\.0\\.0\\.1:${HOST_PORT}$"; then
    warn "could not confirm 127.0.0.1:$HOST_PORT listener; check miniserv.conf"
fi

# --- optional public TLS ---------------------------------------------------
if [ -n "$DOMAIN" ] && [ "$NO_NGINX" -eq 0 ]; then
    log "configuring nginx/Let's Encrypt for $DOMAIN"
    bash "$SCRIPT_DIR/setup-nginx.sh" \
        --domain "$DOMAIN" \
        --email "$EMAIL" \
        --backend "127.0.0.1:${HOST_PORT}"
fi

cat <<EOF

Webmin is installed on the host.

Backend    : https://127.0.0.1:$HOST_PORT/ (loopback, TLS)
EOF
if [ -n "$DOMAIN" ]; then
    echo "Public URL: https://$DOMAIN/ (if nginx/LE configured)"
else
    echo "Public URL: none (loopback only)"
fi
cat <<EOF

Login      : root (password set during installation)

Next:
  - Change the root password inside Webmin after first login.
  - Check logs: journalctl -u webmin -n 100 --no-pager
  - Do not open port $HOST_PORT to the internet.

Warning: this Webmin manages the host. Restrict access (IP allowlist/2FA)
and keep it on a trusted machine.
EOF

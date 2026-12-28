#!/usr/bin/env bash
#
# setup-nginx.sh — create a TLS nginx vhost for Webmin on 127.0.0.1:PORT.
#
# Root-only: writes /etc/nginx/sites-available/webmin, obtains/renews a
# Let's Encrypt certificate with certbot (webroot), and reloads nginx safely.
#
set -euo pipefail
umask 077

DOMAIN=""
EMAIL=""
BACKEND="127.0.0.1:10000"
RENEW=0
DRY_RUN=0

log()  { printf '[nginx] %s\n' "$*"; }
warn() { printf '[nginx][WARN] %s\n' "$*" >&2; }
die()  { printf '[nginx][ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: sudo bash setup-nginx.sh --domain DOMAIN --email EMAIL [options]

Create/replace an nginx vhost that proxies HTTPS to a loopback Webmin
backend and obtains/maintains a Let's Encrypt certificate.

Options:
  --domain DOMAIN       Public domain (required)
  --email EMAIL         ACME email (required)
  --backend HOST:PORT   Webmin backend (default: 127.0.0.1:10000; must be loopback)
  --renew               Force certificate renewal
  --dry-run             Print the plan; change nothing
  -h, --help            Show this help
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --domain) [ "$#" -ge 2 ] || die "--domain requires a value"; DOMAIN="$2"; shift ;;
        --domain=*) DOMAIN="${1#*=}" ;;
        --email) [ "$#" -ge 2 ] || die "--email requires a value"; EMAIL="$2"; shift ;;
        --email=*) EMAIL="${1#*=}" ;;
        --backend) [ "$#" -ge 2 ] || die "--backend requires a value"; BACKEND="$2"; shift ;;
        --backend=*) BACKEND="${1#*=}" ;;
        --renew) RENEW=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) die "unknown option: $1 (try --help)" ;;
    esac
    shift
done

[ -n "$DOMAIN" ] || die "--domain is required"
[ -n "$EMAIL" ] || die "--email is required"
if ! [[ "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]; then
    die "invalid domain: $DOMAIN"
fi
if ! [[ "$EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
    die "invalid email: $EMAIL"
fi

BACKEND_HOST="${BACKEND%:*}"
BACKEND_PORT="${BACKEND##*:}"
case "$BACKEND_HOST" in
    127.0.0.1|localhost) ;;
    *) die "backend must be 127.0.0.1 or localhost (got: $BACKEND_HOST)" ;;
esac
case "$BACKEND_PORT" in
    ''|*[!0-9]*) die "invalid backend port: $BACKEND_PORT" ;;
esac
if ! { [ "$BACKEND_PORT" -ge 1 ] && [ "$BACKEND_PORT" -le 65535 ]; }; then
    die "backend port out of range"
fi

WEBROOT="/var/www/certbot"
SITE="/etc/nginx/sites-available/webmin"
ENABLED="/etc/nginx/sites-enabled/webmin"
MAP="/etc/nginx/conf.d/webmin-upgrade-map.conf"
CERT="/etc/letsencrypt/live/$DOMAIN/fullchain.pem"
KEY="/etc/letsencrypt/live/$DOMAIN/privkey.pem"

if [ "$DRY_RUN" -eq 1 ]; then
    log "dry run: domain=$DOMAIN backend=$BACKEND renew=$RENEW"
    log "would ensure nginx/certbot, write $MAP, $SITE and $ENABLED"
    log "would use certificate: $CERT"
    log "would install certbot renewal hook and enable certbot.timer"
    exit 0
fi

[ "$(id -u)" -eq 0 ] || die "run this script with sudo"

if ! command -v nginx >/dev/null 2>&1; then
    log "installing nginx"
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx
fi
if ! command -v certbot >/dev/null 2>&1; then
    log "installing certbot"
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq certbot
fi

mkdir -p "$WEBROOT"

SITE_BACKUP=""
SUCCESS=0
restore_original() {
    if [ -n "$SITE_BACKUP" ] && [ -f "$SITE_BACKUP" ]; then
        cp "$SITE_BACKUP" "$SITE"
    else
        rm -f "$SITE" "$ENABLED"
    fi
    if nginx -t >/dev/null 2>&1; then
        systemctl reload nginx || true
    fi
}
on_exit() {
    rc=$?
    if [ "$SUCCESS" -ne 1 ]; then
        warn "restoring previous nginx site"
        restore_original
    fi
    exit "$rc"
}
trap on_exit EXIT

backup_site() {
    if [ -f "$SITE" ]; then
        SITE_BACKUP="$SITE.bak-$(date -u +%Y%m%dT%H%M%SZ)"
        cp -a "$SITE" "$SITE_BACKUP"
        log "backup: $SITE_BACKUP"
    fi
}

write_http_only() {
    cat > "$SITE" <<EOF
# Webmin — managed by setup-nginx.sh — $DOMAIN (HTTP/ACME)
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    location ^~ /.well-known/acme-challenge/ {
        root $WEBROOT;
        default_type text/plain;
    }
    location / {
        return 503;
    }
}
EOF
    ln -sfn "$SITE" "$ENABLED"
}

write_full() {
    cat > "$SITE" <<EOF
# Webmin — managed by setup-nginx.sh — $DOMAIN
# HTTP/ACME
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    location ^~ /.well-known/acme-challenge/ {
        root $WEBROOT;
        default_type text/plain;
    }
    location / {
        return 301 https://\$host\$request_uri;
    }
}

# HTTPS :443 -> Webmin backend ($BACKEND)
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name $DOMAIN;

    ssl_certificate     $CERT;
    ssl_certificate_key $KEY;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:WEBMIN:10m;
    ssl_session_timeout 10m;

    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    client_max_body_size 200M;

    location / {
        proxy_pass https://$BACKEND;
        proxy_ssl_server_name on;

        # The backend uses a self-signed Webmin certificate. For production,
        # import the Webmin CA and enable proxy_ssl_verify where possible.
        proxy_ssl_verify off;

        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Forwarded-Port 443;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$webmin_connection_upgrade;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_buffering off;
        proxy_redirect https://$DOMAIN:$BACKEND_PORT/ https://$DOMAIN/;
        proxy_redirect https://$BACKEND/ https://$DOMAIN/;
    }
}
EOF
    ln -sfn "$SITE" "$ENABLED"
}

reload_nginx() {
    if ! nginx -t; then
        die "nginx configuration test failed; restoring previous site"
    fi
    systemctl reload nginx
}

backup_site

log "writing WebSocket map: $MAP"
cat > "$MAP" <<'EOF'
# Webmin — WebSocket upgrade handling
map $http_upgrade $webmin_connection_upgrade {
    default upgrade;
    ''      close;
}
EOF

if [ "$RENEW" -eq 1 ] || [ ! -f "$CERT" ] || [ ! -f "$KEY" ]; then
    if [ ! -f "$CERT" ] || [ ! -f "$KEY" ]; then
        log "no certificate yet; installing temporary HTTP-only vhost"
        write_http_only
        reload_nginx
    else
        log "certificate exists; keeping HTTPS vhost while renewing"
        write_full
        reload_nginx
    fi

    log "requesting/renewing certificate for $DOMAIN"
    if [ "$RENEW" -eq 1 ]; then
        certbot certonly --webroot -w "$WEBROOT" -d "$DOMAIN" \
            --email "$EMAIL" --agree-tos -n --force-renewal
    else
        certbot certonly --webroot -w "$WEBROOT" -d "$DOMAIN" \
            --email "$EMAIL" --agree-tos -n --keep-until-expiring
    fi

    if ! { [ -f "$CERT" ] && [ -f "$KEY" ]; }; then
        die "certificate missing after certbot"
    fi
else
    log "certificate exists; skipping issuance (use --renew to force)"
fi

log "writing full HTTPS vhost"
write_full
reload_nginx

log "installing certificate renewal hook"
mkdir -p /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/webmin-reload.sh <<'HOOK'
#!/usr/bin/env bash
nginx -t && systemctl reload nginx
HOOK
chmod +x /etc/letsencrypt/renewal-hooks/deploy/webmin-reload.sh
systemctl is-enabled certbot.timer >/dev/null 2>&1 || systemctl enable --now certbot.timer

sleep 2
CODE="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "https://$DOMAIN/session_login.cgi" || true)"
log "https://$DOMAIN/session_login.cgi -> HTTP $CODE (expect 200)"
if [ "$CODE" != "200" ]; then
    die "public URL did not return 200; check DNS, firewall, certificate, and nginx logs"
fi

SUCCESS=1
trap - EXIT

cat <<EOF

Nginx is proxying https://$DOMAIN/ -> $BACKEND (Webmin).

Certificate: $CERT
Renewal    : certbot.timer + deployment hook reloads nginx

Keep Webmin bound to loopback; do not publish $BACKEND directly.
EOF

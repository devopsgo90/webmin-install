#!/usr/bin/env bash
#
# install-docker.sh — build/run Webmin in Docker and optionally publish it
# through nginx with a Let's Encrypt certificate.
#
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="${IMAGE:-webmin-install:latest}"
CONTAINER="${CONTAINER:-webmin}"
HOST_PORT="${HOST_PORT:-10000}"
DOMAIN=""
EMAIL=""
HOSTNAME_FOR_CERT=""
RECREATE=0
NO_BUILD=0
DRY_RUN=0
PASSWORD_FILE=""

log()  { printf '[docker] %s\n' "$*"; }
warn() { printf '[docker][WARN] %s\n' "$*" >&2; }
die()  { printf '[docker][ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: sudo ./install-docker.sh [options]

Build and run Webmin in Docker, published on 127.0.0.1:10000 by default.
With --domain/--email, also configure nginx + Let's Encrypt.

Options:
  --domain DOMAIN        Public domain (enables nginx/LE; requires root)
  --email EMAIL          ACME email for --domain
  --container NAME       Container name (default: webmin)
  --image TAG            Image name/tag (default: webmin-install:latest)
  --port PORT            Host port on 127.0.0.1 (default: 10000)
  --hostname HOST        Hostname/cert SAN (default: --domain or webmin.local)
  --password-file FILE   Read root password from FILE (first line); prefer
                        interactive prompt or WEBMIN_ROOT_PASSWORD
  --recreate             Remove an existing container with the same name
  --no-build             Use the existing image, do not build
  --dry-run              Print the plan; change nothing
  -h, --help             Show this help

Environment:
  WEBMIN_ROOT_PASSWORD   Root password (prefer prompt/file; visible in environ)
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --domain) [ "$#" -ge 2 ] || die "--domain requires a value"; DOMAIN="$2"; shift ;;
        --domain=*) DOMAIN="${1#*=}" ;;
        --email) [ "$#" -ge 2 ] || die "--email requires a value"; EMAIL="$2"; shift ;;
        --email=*) EMAIL="${1#*=}" ;;
        --container) [ "$#" -ge 2 ] || die "--container requires a value"; CONTAINER="$2"; shift ;;
        --container=*) CONTAINER="${1#*=}" ;;
        --image) [ "$#" -ge 2 ] || die "--image requires a value"; IMAGE="$2"; shift ;;
        --image=*) IMAGE="${1#*=}" ;;
        --port) [ "$#" -ge 2 ] || die "--port requires a value"; HOST_PORT="$2"; shift ;;
        --port=*) HOST_PORT="${1#*=}" ;;
        --hostname) [ "$#" -ge 2 ] || die "--hostname requires a value"; HOSTNAME_FOR_CERT="$2"; shift ;;
        --hostname=*) HOSTNAME_FOR_CERT="${1#*=}" ;;
        --password-file) [ "$#" -ge 2 ] || die "--password-file requires a path"; PASSWORD_FILE="$2"; shift ;;
        --password-file=*) PASSWORD_FILE="${1#*=}" ;;
        --recreate) RECREATE=1 ;;
        --no-build) NO_BUILD=1 ;;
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
    [ "$(id -u)" -eq 0 ] || die "--domain/--email require root (nginx/Let's Encrypt setup)"
fi

if [ -z "$HOSTNAME_FOR_CERT" ]; then
    if [ -n "$DOMAIN" ]; then HOSTNAME_FOR_CERT="$DOMAIN"; else HOSTNAME_FOR_CERT="webmin.local"; fi
fi

command -v docker >/dev/null 2>&1 || die "docker not found"
docker info >/dev/null 2>&1 || die "Docker daemon is not available (check permissions/daemon)"

if [ "$DRY_RUN" -eq 1 ]; then
    log "dry run: image=$IMAGE container=$CONTAINER host_port=$HOST_PORT cert_hostname=$HOSTNAME_FOR_CERT"
    log "would build: docker build -t $IMAGE $SCRIPT_DIR/docker"
    log "would run container on 127.0.0.1:$HOST_PORT -> 443 with volumes webmin-webmin-config/webmin-webmin-var"
    if [ -n "$DOMAIN" ]; then
        log "would run: sudo bash $SCRIPT_DIR/setup-nginx.sh --domain $DOMAIN --email $EMAIL --backend 127.0.0.1:$HOST_PORT"
    else
        log "no --domain: no nginx/LE changes; access via SSH tunnel to 127.0.0.1:$HOST_PORT"
    fi
    if [ -n "${WEBMIN_ROOT_PASSWORD:-}" ] || [ -n "$PASSWORD_FILE" ]; then
        log "root password: supplied (not printed)"
    else
        log "root password: will be requested interactively"
    fi
    exit 0
fi

# --- root password ---------------------------------------------------------
PW="${WEBMIN_ROOT_PASSWORD:-}"
if [ -z "$PW" ] && [ -n "$PASSWORD_FILE" ]; then
    [ -r "$PASSWORD_FILE" ] || die "cannot read password file: $PASSWORD_FILE"
    PW="$(head -n 1 "$PASSWORD_FILE")"
fi
if [ -z "$PW" ]; then
    [ -t 0 ] || die "no root password; set WEBMIN_ROOT_PASSWORD, use --password-file, or run interactively"
    printf 'Webmin root password: ' >&2
    read -r -s PW
    printf '\n' >&2
    printf 'Repeat password: ' >&2
    read -r -s PW2
    printf '\n' >&2
    [ "$PW" = "$PW2" ] || die "passwords do not match"
fi
[ "${#PW}" -ge 8 ] || die "use a root password of at least 8 characters"
case "$PW" in
    *$'\n'*) die "password must not contain newlines" ;;
esac

ENV_FILE="$(mktemp "${TMPDIR:-/tmp}/webmin-env.XXXXXX")"
chmod 600 "$ENV_FILE"
cleanup() { rm -f "$ENV_FILE"; }
trap cleanup EXIT
printf 'WEBMIN_ROOT_PASSWORD=%s\n' "$PW" > "$ENV_FILE"

# --- build / existing container --------------------------------------------
if [ "$NO_BUILD" -eq 0 ]; then
    log "building image $IMAGE from docker/"
    docker build -t "$IMAGE" "$SCRIPT_DIR/docker"
else
    log "skipping build (--no-build)"
fi

if docker container inspect "$CONTAINER" >/dev/null 2>&1; then
    if [ "$RECREATE" -ne 1 ]; then
        die "container '$CONTAINER' already exists. Use --recreate to replace it (volumes persist), or choose --container NAME."
    fi
    warn "replacing existing container '$CONTAINER' (named volumes persist)"
    docker rm -f "$CONTAINER" >/dev/null
fi

log "starting container $CONTAINER"
docker run -d \
    --name "$CONTAINER" \
    --hostname "$HOSTNAME_FOR_CERT" \
    -p "127.0.0.1:${HOST_PORT}:443" \
    --env-file "$ENV_FILE" \
    -e WEBMIN_HOSTNAME="$HOSTNAME_FOR_CERT" \
    -v webmin-webmin-config:/etc/webmin \
    -v webmin-webmin-var:/var/webmin \
    --restart unless-stopped \
    "$IMAGE" >/dev/null

# --- wait for Webmin -------------------------------------------------------
ready=0
for _ in $(seq 1 60); do
    if curl -kfsS --max-time 3 "https://127.0.0.1:${HOST_PORT}/session_login.cgi" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 1
done
if [ "$ready" -ne 1 ]; then
    echo "[docker][ERROR] Webmin did not become ready; container logs:" >&2
    docker logs --tail 100 "$CONTAINER" >&2 || true
    exit 1
fi

# --- optional public TLS ---------------------------------------------------
if [ -n "$DOMAIN" ]; then
    log "configuring nginx/Let's Encrypt for $DOMAIN"
    bash "$SCRIPT_DIR/setup-nginx.sh" \
        --domain "$DOMAIN" \
        --email "$EMAIL" \
        --backend "127.0.0.1:${HOST_PORT}"
fi

cat <<EOF

Webmin Docker container is ready.

Container   : $CONTAINER (image $IMAGE)
Backend     : 127.0.0.1:$HOST_PORT (HTTPS, loopback only)
EOF
if [ -n "$DOMAIN" ]; then
    echo "Public URL : https://$DOMAIN/"
else
    echo "Public URL : none (loopback only)"
fi
cat <<EOF
Login       : root (password set during installation)

Next:
  - Change the root password inside Webmin after first login.
  - Check logs: docker logs --tail 100 $CONTAINER
  - If no public URL and you need local access:
      ssh -L $HOST_PORT:127.0.0.1:$HOST_PORT user@server
    then open https://localhost:$HOST_PORT/

Security: do not publish 127.0.0.1:$HOST_PORT directly. Webmin is a
root-level panel; restrict/protect it before exposing it.
EOF

#!/usr/bin/env bash
# Webmin container entrypoint:
#   - optionally set root password from WEBMIN_ROOT_PASSWORD (SHA-512 crypt)
#   - generate a self-signed cert for WEBMIN_HOSTNAME if none exists
#   - start miniserv and restart it if it becomes unreachable
#
# WEBMIN_HOSTNAME defaults to the container hostname. Set it to the public
# domain when using an nginx reverse proxy so the generated cert/SAN matches.
set -u

HOST="${WEBMIN_HOSTNAME:-${HOSTNAME:-webmin.local}}"

if [ -n "${WEBMIN_ROOT_PASSWORD:-}" ]; then
    # Debian 12/PAM rejects yescrypt ($y$) hashes; use SHA-512 crypt.
    HASH="$(openssl passwd -6 "$WEBMIN_ROOT_PASSWORD")"
    usermod -p "$HASH" root
    echo "[entrypoint] root password updated from WEBMIN_ROOT_PASSWORD (SHA-512)"
fi

if [ ! -s /etc/webmin/miniserv.pem ]; then
    echo "[entrypoint] generating self-signed cert for $HOST"
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -keyout /tmp/webmin.key -out /tmp/webmin.crt \
        -subj "/CN=$HOST" \
        -addext "subjectAltName=DNS:$HOST,DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
    cat /tmp/webmin.crt /tmp/webmin.key > /etc/webmin/miniserv.pem
    chmod 600 /etc/webmin/miniserv.pem
    rm -f /tmp/webmin.key /tmp/webmin.crt
fi

wait_ready() {
    for _ in $(seq 1 60); do
        if curl -sk --max-time 3 https://127.0.0.1:443/ >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    return 1
}

/etc/init.d/webmin start >/dev/null 2>&1 || true
if ! wait_ready; then
    echo "[entrypoint] webmin failed to become ready; restarting once" >&2
    /etc/init.d/webmin restart >/dev/null 2>&1 || true
    wait_ready || echo "[entrypoint] WARNING: webmin still not ready" >&2
fi

echo "[entrypoint] webmin listening on 0.0.0.0:443 (https, published as 10000)"
while true; do
    if ! curl -sk --max-time 5 https://127.0.0.1:443/ >/dev/null 2>&1; then
        echo "[entrypoint] webmin unreachable, restarting" >&2
        /etc/init.d/webmin restart >/dev/null 2>&1 || true
        sleep 3
    fi
    sleep 15
done

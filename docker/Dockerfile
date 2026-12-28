FROM debian:bookworm-slim

# Webmin from the official Webmin apt repository (stable suite).
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg procps iproute2 sudo openssl \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://download.webmin.com/developers-key.asc \
        | gpg --dearmor -o /etc/apt/keyrings/webmin.gpg \
    && echo 'deb [signed-by=/etc/apt/keyrings/webmin.gpg] https://download.webmin.com/download/newkey/repository stable contrib' \
        > /etc/apt/sources.list.d/webmin.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends webmin \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*

# Webmin listens on 443 inside the container; the host publishes it on
# 127.0.0.1:10000. This keeps Webmin-generated URLs on the canonical :443
# behind an nginx reverse proxy.
RUN sed -i -e 's/^port=10000$/port=443/' -e 's/^listen=10000$/listen=443/' /etc/webmin/miniserv.conf \
    && rm -f /etc/webmin/miniserv.pem /var/webmin/miniserv.pid

# Webmin serves HTTPS on 443 by default (self-signed cert until replaced).
EXPOSE 443

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
    CMD curl -sk --max-time 5 https://127.0.0.1:443/ >/dev/null || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

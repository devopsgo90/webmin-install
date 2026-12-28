# Webmin di Docker

## Image

`docker/Dockerfile` memakai `debian:bookworm-slim`, menambahkan repo resmi Webmin, memasang paket `webmin`, mengubah port/miniserv ke 443, dan memakai `entrypoint.sh`.

Build:

```bash
cd webmin-install
docker build -t webmin-install:latest docker
```

## Jalankan manual

```bash
docker run -d \
  --name webmin \
  --hostname webmin.local \
  -p 127.0.0.1:10000:443 \
  -e WEBMIN_ROOT_PASSWORD='<password>' \
  -e WEBMIN_HOSTNAME=webmin.local \
  -v webmin-webmin-config:/etc/webmin \
  -v webmin-webmin-var:/var/webmin \
  --restart unless-stopped \
  webmin-install:latest
```

Untuk produksi, hindari password di argv. Gunakan `install-docker.sh` (prompt/`--password-file`/env file temporary) atau `--env-file` dengan file mode 600.

`-p 127.0.0.1:10000:443` penting: jangan publish `0.0.0.0:10000`.

## Volume

- `webmin-webmin-config` -> `/etc/webmin` (konfigurasi, user, module).
- `webmin-webmin-var` -> `/var/webmin` (data/cache/logs Webmin).

Volume ini bertahan saat container dihapus/dibuat ulang. Backup dengan `docker run --rm -v ...:/data -v "$PWD":/backup alpine tar czf /backup/...` atau `docker volume` lalu tar di host.

## Entrypoint

`entrypoint.sh`:

- menetapkan root password dari `WEBMIN_ROOT_PASSWORD` (SHA-512);
- membuat self-signed cert di `/etc/webmin/miniserv.pem` bila kosong, SAN berdasarkan `WEBMIN_HOSTNAME`/localhost/127.0.0.1;
- menjalankan `/etc/init.d/webmin`, memantau dan restart bila tidak ready.

Jika `WEBMIN_ROOT_PASSWORD` diberikan setiap container start, password root di-set ulang. Itu bisa dipakai untuk recrea; jika tidak, password yang tersimpan di volume dipakai.

## Update/rebuld

```bash
cd webmin-install
docker build -t webmin-install:latest docker
docker rm -f webmin
docker run ... (sama seperti install-docker.sh atau pakai --recreate)
```

`install-docker.sh --recreate` mengganti container dengan volume tetap. Password root di-set ulang oleh entrypoint bila env diberikan.

## Log/health

```bash
docker logs --tail 100 webmin
docker ps --filter name=webmin
docker inspect --format '{{json .State.Health}}' webmin
```

Healthcheck memakai `https://127.0.0.1:443/` dengan `-k`.

## Backup volume

Konfigurasi Webmin termasuk user/password/module; anggap rahasia. Beri mode 600 pada arsip dan enkripsi bila dibawa keluar.

## Catatan isolate

Container tidak mendapat socket Docker atau mount host oleh `install-docker.sh`. Tetapi container bisa menjangkau layanan lain di network host. Jangan pasang `/var/run/docker.sock` atau mount root kecuali memang perlu dan memahami risiko.

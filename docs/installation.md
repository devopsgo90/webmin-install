# Instalasi Webmin

Pilih satu mode. Jangan jalankan keduanya pada host yang sama dengan port/backend yang sama.

## Mode Docker (terisolasi)

Prasyarat: Docker + akses `docker`, domain (opsional) dan email untuk Let's Encrypt.

```bash
git clone https://github.com/devopsgo90/webmin-install.git
cd webmin-install

# Dengan publikasi nginx/LE
sudo ./install-docker.sh \
  --domain webmin.example.com \
  --email you@example.com

# Tanpa publikasi (loopback saja)
./install-docker.sh
```

Yang dilakukan:

- Build image `webmin-install:latest` dari `docker/`.
- Jalankan container `webmin` dengan volume `webmin-webmin-config` dan `webmin-webmin-var`.
- Publish `127.0.0.1:10000` -> container `443/tcp`.
- Set password root lewat prompt/file/env, lalu verifikasi `https://127.0.0.1:10000/session_login.cgi`.
- Jika `--domain`/`--email` dipakai, panggil `setup-nginx.sh` untuk vhost + certificate.

Jika container sudah ada, script menolak. Pakai `--recreate` (volume tetap) atau `--container NAME`.

Tanpa domain, akses lokal lewat SSH tunnel:

```bash
ssh -L 10000:127.0.0.1:10000 user@server
# buka https://localhost:10000
```

## Mode Host

Prasyarat: Debian/Ubuntu, `sudo`, port 10000 bebas. Domain/email opsional untuk nginx/LE.

```bash
git clone https://github.com/devopsgo90/webmin-install.git
cd webmin-install

sudo ./install-host.sh \
  --domain webmin.example.com \
  --email you@example.com

# atau tanpa publikasi:
sudo ./install-host.sh
```

Script:

1. Menambahkan repo resmi Webmin dan memasang paket `webmin`.
2. Menghentikan/menonaktifkan service yang mungkin otomatis start.
3. Mengonfigurasi `/etc/webmin/miniserv.conf`: `bind=127.0.0.1`, `port=10000`, `ssl=1`, `listen=0`.
4. Membuat `/etc/webmin/miniserv.pem` self-signed bila belum ada.
5. Menyetel password root (prompt/`WEBMIN_ROOT_PASSWORD`/`--password-file`).
6. Start/enable `webmin`, verifikasi loopback.
7. Memasang nginx + Let's Encrypt bila domain diberikan.

Webmin di host adalah panel root. Hanya jalankan di host yang Anda kelola. Jangan buka port 10000 ke internet.

Jika paket `webmin` sudah terpasang, script menolak. Lepas dulu bila memang ingin instalasi ulang.

## Password root

- Prompt interaktif adalah pilihan paling aman (tidak di argv/log).
- `WEBMIN_ROOT_PASSWORD` praktis tapi terlihat di environment/process; untuk server bersama, hindari.
- `--password-file` dibaca dari baris pertama; file sebaiknya `600`.
- Password diset dengan SHA-512 crypt (Webmin/PAM di Debian sering menolak yescrypt).
- Ganti password setelah login pertama; buat user operasional terpisah bila perlu.

## Sertifikat dan nginx

`setup-nginx.sh`:

- memastikan nginx/certbot terpasang;
- membuat map WebSocket di `/etc/nginx/conf.d/webmin-upgrade-map.conf`;
- menulis vhost di `/etc/nginx/sites-available/webmin` dan symlink `sites-enabled`;
- meminta cert lewat webroot (`/var/www/certbot`);
- memasang hook renewal untuk reload nginx;
- memverifikasi `https://DOMAIN/session_login.cgi` -> 200.

Domain harus punya A/AAAA ke server dan port 80 bisa dijangkau untuk HTTP-01. Jika 443 dipakai layanan lain, hentikan/pindahkan dulu.

Script membuat backup vhost sebelum mengganti dan memulihkan jika `nginx -t` gagal.

## Verifikasi

```bash
# Docker
docker ps --filter name=webmin
curl -kI https://127.0.0.1:10000/session_login.cgi
curl -I https://webmin.example.com/session_login.cgi

# Host
systemctl status webmin --no-pager
sudo ss -lntp | grep ':10000'
curl -kI https://127.0.0.1:10000/session_login.cgi
```

## Uninstall/cleanup

Docker:

```bash
docker rm -f webmin
docker rmi webmin-install:latest
docker volume rm webmin-webmin-config webmin-webmin-var   # hapus data!
```

Host:

```bash
sudo systemctl disable --now webmin
sudo apt-get purge -y webmin
# sisakan? periksa /etc/webmin, /var/lib/webmin, /var/log/webmin
```

Menghapus volume/paket menghapus data/config. Backup dulu.

## Catatan

- Instalasi menginstal Webmin stable dari repo resmi; versi bisa berubah lama kelala.
- Docker image memakai Debian bookworm dan repo Webmin stable.
- Host mode menginstal Webmin langsung di host; jangan digabung dengan Docker mode pada port/backend yang sama.
- Untuk migrasi Docker -> host atau sebaliknya, hentikan mode lama, pasang mode baru, lalu sesuaikan nginx/backend. Repo ini tidak menyertakan script migrasi otomatis.

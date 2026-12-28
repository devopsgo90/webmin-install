# Webmin Install

Instalasi Webmin (panel administrasi web) dalam dua mode:

- **Docker** — Webmin berjalan di container, terisolasi dari host, hanya terdengar di `127.0.0.1:10000`. Cocok jika Anda hanya ingin mengelola layanan dalam container/aplikasi, bukan host.
- **Host** — Webmin dipasang sebagai paket di host dan berjalan di `127.0.0.1:10000`. Mode ini bisa mengelola host (user, service, firewall, file), jadi beri hak istimewa hati-hati.

Keduanya bisa dipublikasikan lewat nginx dengan TLS Let's Encrypt. Panel default Webmin memakai login root; ini kuat, lihat bagian keamanan.

Repo ini adalah toolkit instalasi/operasi, bukan resmi Webmin. Webmin dan paketnya masih dari upstream/webmin.com.

## Requirement

| Kebutuhan | Docker | Host |
| --- | --- | --- |
| OS | Linux dengan Docker | Debian/Ubuntu (uji 24.04/26.04) |
| Hak akses | user di grup `docker` atau root | `sudo`/root |
| Port | `10000/tcp` di loopback | `10000/tcp` di loopback |
| Publik (opsional) | domain + email untuk Let's Encrypt, port 80/443 | sama |
| RAM | ~1 GB disarankan | ~1 GB disarankan |

Untuk publikasi, domain harus punya A/AAAA ke server dan port 80 terbuka untuk validasi ACME. Jangan buka port 10000 ke internet; nginx yang mempublikasikan.

## Cepat: Docker

```bash
git clone https://github.com/devopsgo90/webmin-install.git
cd webmin-install

# Membentuk password secara interaktif (tidak di argv/log)
sudo ./install-docker.sh \
  --domain webmin.example.com \
  --email you@example.com
```

Script akan:

1. Build image dari `docker/`.
2. Membuat container `webmin` dengan volume `webmin-webmin-config` dan `webmin-webmin-var`.
3. Publish `127.0.0.1:10000` -> container HTTPS 443.
4. Menyalinkan password root lewat env (di-passing lewat file temporary mode 600, tidak di argv).
5. Menunggu Webmin siap, lalu memasang nginx vhost + certificate Let's Encrypt untuk domain.
6. Memverifikasi `https://DOMAIN/session_login.cgi`.

Jika tidak mau dipublikasikan, jangan pakai `--domain`:

```bash
sudo ./install-docker.sh
```

Panel hanya di `127.0.0.1:10000`; akses lewat SSH tunnel:

```bash
ssh -L 10000:127.0.0.1:10000 user@server
# buka https://localhost:10000
```

Password root diset saat instalasi. Ganti setelah login pertama di Webmin.

Jika container sudah ada, script menolak kecuali `--recreate` (volume tetap; password root di-set ulang oleh entrypoint). Gunakan `--container NAME` / `--image TAG` / `--port PORT` untuk nama/kustomisasi.

## Cepat: Host

```bash
sudo ./install-host.sh \
  --domain webmin.example.com \
  --email you@example.com
```

Script akan:

1. Menambahkan repo resmi Webmin dan memasang paket `webmin`.
2. Mengonfigurasi `/etc/webmin/miniserv.conf` untuk mendengar `127.0.0.1:10000` dengan TLS.
3. Membuat self-signed backend certificate bila belum ada.
4. Menyetel password root (prompt, atau `WEBMIN_ROOT_PASSWORD` dari environment).
5. Memulai/menable `webmin`, memverifikasi loopback, lalu memasang nginx + Let's Encrypt jika domain diberikan.

Webmin di host adalah root-panel. Jangan menjalankannya pada host yang tidak Anda kelola, dan jangan membuka 10000 ke internet.

Jika sudah ada paket Webmin, script akan menolak untuk menghindari overwrite. Lepas/hapus dulu jika memang ingin instalasi ulang.

## Password dan kredensial

- Password root diberikan lewat prompt interaktif, `WEBMIN_ROOT_PASSWORD`, atau `--password-file` (jika disediakan). Jangan taruh password di argv publik/log.
- Script menulis file env temporary mode 600 lalu menghapusnya.
- Webmin menyimpan konfigurasi di volume/container atau `/etc/webmin`. Setelah login, ganti password dan buat user operasional terpisah bila perlu.
- Jangan commit file `.env`, file password, atau output yang mengandung kredensial.

## Keamanan

- Webmin memakai login root secara default. Untuk panel publik, pertimbangkan:
  - batasi domain/IP di nginx/firewall,
  - aktifkan 2FA/OTP di Webmin (jika tersedia/modul),
  - ganti password root dan password admin,
  - jangan buka port 10000;
  - pantau log login.
- Container Docker tidak mendapat socket Docker atau mount host secara default. Tetapi container tetap bisa menjangkau layanan lain di network host; jangan anggap isolasi sempurna.
- TLS backend Webmin self-signed; nginx memverifikasi dengan `proxy_ssl_verify off` di contoh. Untuk produksi, impor CA Webmin dan aktifkan verifikasi, atau ganti dengan certificate yang sama di backend.
- Backup volume/`/etc/webmin` dan password recovery plan. Webmin punya modul Backup Configuration; untuk Docker, backup nama volume.
- Lihat `docs/security.md`.

## File utama

| Path | Fungsi |
| --- | --- |
| `install-docker.sh` | Build/run Webmin di Docker + opsional nginx/LE |
| `install-host.sh` | Pasang Webmin di host + opsional nginx/LE |
| `setup-nginx.sh` | Buat nginx vhost, certbot, WebSocket, renewal hook |
| `docker/Dockerfile` | Image Debian + Webmin dari repo resmi |
| `docker/entrypoint.sh` | Set root password, cert self-signed, jalankan/miniserv supervision |
| `docs/` | Instalasi, Docker, host, keamanan, troubleshooting |

## Operasi ringan

```bash
docker ps --filter name=webmin
docker logs --tail 100 webmin
curl -kI https://127.0.0.1:10000/session_login.cgi

# host mode
systemctl status webmin --no-pager
sudo ss -lntp | grep ':10000'
```

Untuk upgrade image, build ulang dan `--recreate` (volume menjaga config). Untuk host, ikuti prosedur upgrade resmi Webmin. Jangan upgrade serentak tanpa backup.

## Catatan

- Repo ini menginstal Webmin 2.x stable dari repo resmi. Versi tepat bergantung pada saat build/instal.
- Docker mode menonaktifkan port 10000 publik dan memaksa bind loopback.
- Host mode memberi Webmin akses admin host; gunakan hanya jika perlu mengelola host.
- `--dry-run` tersedia di installer untuk melihat rencana, tetapi skrip yang mengubah sistem tetap butuh root.

## Status pengujian

- Image Docker `docker/Dockerfile` sudah dibuild dan container diuji pada port loopback (HTTP 200 di `/session_login.cgi`).
- `install-docker.sh`, `install-host.sh`, dan `setup-nginx.sh` lolos syntax/ShellCheck dan dry-run. Installer host belum dijalankan pada host produksi.

## Lisensi

Kode/script repo ini: MIT. Webmin sendiri lisensi terpisah (lihat upstream/`LICENCE` Webmin). Image Dockerfile memasang paket Webmin dari repository resmi.

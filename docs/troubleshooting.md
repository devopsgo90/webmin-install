# Troubleshooting

Mulai dari:

```bash
docker ps -a --filter name=webmin
docker logs --tail 100 webmin
sudo systemctl status webmin --no-pager -l
sudo ss -lntp | grep -E ':(10000|443|80)\b'
curl -kI https://127.0.0.1:10000/session_login.cgi
```

## Container Webmin tidak siap / unhealthy

1. Cek log:
   ```bash
   docker logs --tail 200 webmin
   ```
2. Pastikan port loopback bebas dan container benar:
   ```bash
   docker ps -a --filter name=webmin
   sudo ss -lntp | grep ':10000'
   ```
3. Jika entrypoint gagal membuat cert/menulis password, cek permission volume `/etc/webmin` dan `/var/webmin`, serta apakah `WEBMIN_ROOT_PASSWORD` valid (tanpa newline).
4. Hapus container test/recreate dengan volume tetap:
   ```bash
   docker rm -f webmin
   # jalankan ulang install-docker.sh --recreate
   ```
   Volume disimpan; password root bisa di-set ulang lewat env pada create.

## Port 10000 sudah dipakai

```bash
sudo ss -lntp | grep ':10000'
```

Stop layanan/container lama atau pakai `--port 10100` (dan sesuaikan nginx/backend). Jangan publish port yang sama di dua proses.

## Build Docker gagal

- Cek koneksi internet dan disk (`df -h /`).
- Repo Webmin/key mungkin tersedia ulang; coba build ulang.
- Pastikan `docker/Dockerfile` dan `docker/entrypoint.sh` ada dan entri point `entrypoint.sh` executable (Dockerfile melakukan chmod).
- Cek log build; kegagalan `apt-get install webmin` biasanya koneksi/repo/key.

## HTTPS publik 502/504

- Pastikan backend Webmin hidup di `127.0.0.1:10000`:
  ```bash
  curl -kI https://127.0.0.1:10000/session_login.cgi
  ```
- Cek `proxy_pass` di vhost dan port backend. Jika memakai `--port` lain, sesuaikan.
- Cek `nginx -t`, `journalctl -u nginx`, dan `docker logs webmin`.
- Jika 504, naikkan `proxy_read_timeout`/`proxy_send_timeout` atau periksa kemacetan backend.

## Certbot gagal / sertifikat tidak terbit

- Domain harus A/AAAA ke server dan port 80 terbuka untuk HTTP-01.
- Pastikan webroot `/var/www/certbot` bisa dibaca nginx dan challenge path aktif.
- Cek `certbot certificates`, `journalctl -u certbot`/log certbot, dan rate limit Let's Encrypt.
- Jangan pakai `--force-renewal` berulang; rate limit bisa mengganggu.
- Jika DNS berpindah, tunggu propagasi dan lewati cache.

## Webmin login gagal / password tidak berlaku

- Pastikan mengakses HTTPS dan port benar; Webmin bisa memakai redirect/HTTPS.
- Cek status root: `sudo passwd -S root` (P = password set).
- Debian 12+ PAM bisa menolak hash yescrypt; installer/entrypoint memakai SHA-512. Jika password lama dibuat dengan yescrypt, set ulang.
- Cek `/etc/webmin/miniserv.conf` (`bind`, `port`, `ssl`) dan log Webmin.
- Untuk host mode, root host dan password Webmin terkait; reset dengan cara aman (single-user/console) bila terkunci.

## Instalasi host gagal

- Repo/key Webmin: cek `apt-get update` dan `/etc/apt/sources.list.d/webmin.list`.
- Port 10000 dipakai: pindahkan port atau hentikan layanan lama.
- Package sudah terpasang: script menolak; uninstall/backup dulu.
- Service tidak start: `journalctl -u webmin -n 200 --no-pager`, periksa `/etc/webmin/miniserv.conf` dan cert.
- Password root tidak bisa diset: cek status akun root (`passwd -S root`) dan akses console/root.

## Nginx/config

- `nginx -t` gagal: baca error; `setup-nginx.sh` memulihkan vhost lama bila gagal.
- Symlink `sites-enabled/webmin` benar; tidak ada vhost domain ganda.
- Renewal hook: `/etc/letsencrypt/renewal-hooks/deploy/webmin-reload.sh` ada dan executable.
- Cert expired/rentang: `certbot renew --dry-run`.

## Data/volume

- Container: volume `webmin-webmin-config`/`webmin-webmin-var`; hapus container tidak menghapus volume.
- Host: backup `/etc/webmin` sebelum perubahan/upgrade.
- Jangan hapus volume/paket sebelum backup; data Webmin (user, konfigurasi, log) bisa hilang.

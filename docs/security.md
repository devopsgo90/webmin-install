# Keamanan Webmin

Webmin adalah panel administrasi dengan hak root (di host) atau akses kontrol container (di Docker). Perlakukan seperti layanan administrasi sensitif, bukan aplikasi publik biasa.

## Default yang disarankan

- Webmin hanya mendengar `127.0.0.1:10000`.
- Akses publik hanya melalui nginx/LE, dan sebaiknya dibatasi:
  - allowlist IP/VPN, atau
  - authenticator/identity proxy di depan, atau
  - 2FA/OTP di Webmin bila tersedia.
- Ganti password root/default; buat user operasional terpisah bila model kerja mengizinkan.
- Aktifkan pembatasan login/failed login dan pantau log Webmin/SSH.
- Jangan buka port 10000 di firewall/cloud security group.

## Mode host

Webmin di host dapat mengubah sistem: user, service, firewall, file, package. Konsekuensi kompromi = kompromi host. Prinsip:

- Jalankan di host yang trusted dan dedicated.
- Batasi IP/subnet yang bisa mencapai domain panel.
- Pertimbangkan reverse proxy dengan auth tambahan (mis. OAuth2 proxy) jika banyak pengguna.
- Gunakan 2FA bila tersedia, dan audit siapa yang login.
- Jangan memberi Webmin plugin/modul yang tidak perlu.
- Simpan password root di manager password; jangan di repo/chat.

## Mode Docker

Container tidak mendapat socket Docker atau mount host oleh `install-docker.sh`. Tetapi:

- Container tetap bisa menjangkau layanan host/lain via network.
- Jangan mount `/var/run/docker.sock`, `/` host, atau file sensitif tanpa kebutuhan.
- Jangan jalankan container dengan `--privileged`.
- Webmin di container bukan root host kecuali Anda memberikan akses/mount tersebut; namun jangan anggap isolasi absolut.

Backup volume config/var dengan hati-hati; berisi konfigurasi/user Webmin.

## TLS

- Backend Webmin memakai self-signed cert; nginx contoh memakai `proxy_ssl_verify off` untuk kemudahan.
- Untuk produksi, impor CA Webmin di nginx dan aktifkan `proxy_ssl_verify on` dengan `proxy_ssl_trusted_certificate`, atau pasang certificate yang sama di backend.
- Pastikan cert LE valid, auto-renew, dan hook reload nginx.
- HSTS di nginx; hati-hati saat pertama kali/switching.

## Kredensial dan backup

- Password root diset lewat prompt/file/env. Hindari argv publik; `WEBMIN_ROOT_PASSWORD` terlihat di environment/proses.
- File env temporary dibuat mode 600 dan dihapus; pastikan tidak tersisa di `/tmp`/log.
- `/etc/webmin`, volume Docker, dan backup berisi kredensial/hash; enkripsi dan batasi akses.
- Jangan commit `.env`, file password, atau output script yang memuat kredensial.

## Port

- 80/443: publik hanya jika perlu panel/LE HTTP-01.
- 10000: loopback saja.
- 22: batasi user/IP, gunakan key-based auth, matikan login root password bila memungkinkan.
- Port lain: jangan terbuka hanya karena Webmin terpasang.

## Pemeliharaan

- Patch OS dan Webmin lewat prosedur resmi; snapshot/backup sebelum upgrade.
- Pantau RAM/disk; Webmin dan container bisa memakai sumber daya.
- Review akses/integrasi reguler; hapus user/module/token tidak digunakan.
- Jika browser/klien mempercayai certificate sendiri, kelola trust dengan disiplin; jangan mengabaikan peringatan TLS permanen.

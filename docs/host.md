# Webmin di host

Mode ini menginstal Webmin sebagai paket di host. Webmin bisa mengelola user, service, firewall, kernel, file, dan lain-lain dengan hak root. Gunakan hanya di host yang Anda kelola.

## Instalasi

```bash
sudo ./install-host.sh --domain webmin.example.com --email you@example.com
```

Atau tanpa publikasi:

```bash
sudo ./install-host.sh
```

Script akan:

1. Memasang dependensi (`ca-certificates`, `curl`, `gnupg`, `openssl`, `iproute2`).
2. Menambahkan repo resmi Webmin (`download.webmin.com`) dan memasang `webmin`.
3. Menghentikan/menonaktifkan `webmin` bila paket memulai service otomatis.
4. Backup `/etc/webmin` bila ada (ke `/var/backups/`).
5. Mengonfigurasi `/etc/webmin/miniserv.conf`:
   - `bind=127.0.0.1`
   - `port=10000`
   - `ssl=1`
   - `listen=0` (nonaktifkan socket cluster/UDP sesuai script)
6. Membuat `/etc/webmin/miniserv.pem` self-signed bila kosong, SAN hostname/localhost/127.0.0.1.
7. Menyetel password root (prompt, env, atau file).
8. Enable/start `webmin` dan verifikasi `https://127.0.0.1:10000/session_login.cgi`.
9. Opsional memanggil `setup-nginx.sh` untuk domain publik.

Jika paket `webmin` sudah terpasang, script menolak. Untuk instalasi ulang, hapus paket/backup dulu.

## Konfigurasi dan port

Webmin di host akan mendengar `127.0.0.1:10000`, bukan `0.0.0.0:10000`. Cek:

```bash
sudo ss -lntp | grep ':10000'
```

Yang diharapkan `127.0.0.1:10000`, bukan `0.0.0.0:10000`/`[*]:10000`. Jika tidak, periksa `/etc/webmin/miniserv.conf` dan restart `webmin`.

Jangan buka port 10000 di firewall/security group. Gunakan nginx/SSH tunnel.

## Password root

Script menetapkan password root host (bukan hanya password Webmin) bila diberikan/absen. Ini menyangkut akun `root` sistem. Gunakan password kuat dan simpan di password manager. Webmin juga memakai PAM; Debian 12+ sering menolak yescrypt, sehingga script memakai SHA-512 (`openssl passwd -6`).

Jika root sudah punya password dan tidak ada input, script memakai password yang ada dan tidak mengubahnya.

## Nginx/publikasi

`install-host.sh` memanggil `setup-nginx.sh` bila `--domain`/`--email` diberikan dan `--no-nginx` tidak dipakai. Vhost menuju `127.0.0.1:10000` dengan TLS Let's Encrypt, WebSocket, dan renewal hook.

Lihat `docs/security.md` untuk pembatasan akses. Root panel publik berisiko; pertimbangkan allowlist IP/VPN, 2FA, dan pemisahan domain.

## Backup/restore

Backup `/etc/webmin` dan (jika perlu) `/var/lib/webmin`, `/var/log/webmin`, `/etc/default/webmin`. Webmin juga punya modul Backup Configuration. Simpan backup root-only/enkripsi.

Sebelum upgrade/ perubahan besar:

```bash
sudo tar czf /var/backups/webmin-etc-$(date +%Y%m%dT%H%M%SZ).tar.gz -C / etc/webmin
```

## Upgrade

Ikuti prosedur upgrade resmi Webmin; versi paket harus konsisten dengan modul/plugins. Snapshot/backup dulu. Jangan campur versi major. Setelah upgrade, cek:

```bash
systemctl status webmin --no-pager
curl -kI https://127.0.0.1:10000/session_login.cgi
```

## Uninstall

```bash
sudo systemctl disable --now webmin
sudo apt-get purge -y webmin
```

Periksa dan hapus sisa/config bila tidak perlu:

```bash
sudo ls -d /etc/webmin /var/lib/webmin /var/log/webmin /etc/default/webmin 2>/dev/null
```

Hapus manual setelah backup. Hapus nginx vhost bila tidak lagi dipakai.

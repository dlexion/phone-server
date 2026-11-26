# Phone Server Infrastructure (IaC)

This repository contains the Infrastructure as Code (IaC) configuration for a home micro-server running on a repurposed Google Pixel 3 XL (Rooted, LineageOS 22) via Termux. 

The server utilizes `runit` for strict process management, isolates application data, and includes automated, health-checked backups via `rclone` and Gatus.

## 📂 Directory Structure

```text
phone-server/
├── .secrets/           # Git-ignored live environment variables (.env)
├── configs/            # App configs, env_templates/, and cron templates
├── scripts/            # Boot init, watchdogs, backups, health checks, and utilities
├── services/           # runit app service definitions (run, finish, control/)
└── services-meta/      # runit meta-services supervised by system runsvdir
```

## 🛠️ Core Stack

- **Environment:** Termux on rooted, de-Googled LineageOS 22 (Android)
- **Process Manager:** `runit` (two-tier supervision hierarchy)
- **DNS & AdBlocking:** AdGuard Home
- **Notes:** Memos
- **Dashboard:** Glance
- **System Monitoring:** Beszel (Hub & Agent)
- **Service Health Check:** Gatus (Monitors health of all active services)
- **Password Manager:** Vaultwarden (Alpine proot-distro)
- **Audiobooks:** Audiobookshelf (Debian proot-distro)
- **Seedbox:** qBittorrent-nox
- **IoT Integration:** Qingping Air Monitor Scripts
- **Backups & Alerts:** Rclone + Cron + SQLite Hot Dumps + Telegram alerts
- **Watchdogs:** `ssd-watchdog.sh` (auto-recovers USB-C SSD drops) & `network-watchdog.sh` (auto-recovers Wi-Fi)
- **Reverse Proxy:** Caddy
- **Storage:** Split layout — `~/local-data/` (internal UFS flash) for critical Vaultwarden & Memos SQLite DBs; `~/server-data/` (external USB-C SSD) for media, logs, backups, and high-write DBs (FileBrowser & rclone WebDAV)

## 🚀 Deployment & Restoration

If deploying to a fresh Termux environment or restoring from a crash, follow these steps.

1. **Clone the repository:**
```bash
git clone <repository_url> $HOME/phone-server
```

2. **Initialize secrets:**

Create `.secrets/` and populate from templates. **Edit each file to fill in actual values.**
```bash
mkdir -p $HOME/phone-server/.secrets
for template in $HOME/phone-server/configs/env_templates/*.example; do
    cp "$template" "$HOME/phone-server/.secrets/$(basename "${template%.example}")"
done
bash $HOME/phone-server/scripts/validate_envs.sh
```

3. **Create internal data directories for critical DBs:**
```bash
mkdir -p $HOME/local-data/vaultwarden $HOME/local-data/memos
```

4. **Wire up the system runit meta-service:**

This symlink makes the system-level `runsvdir` supervise your app services, so they auto-recover even after an OOM kill.
```bash
ln -sf $HOME/phone-server/services-meta/phone-services \
       $PREFIX/var/service/phone-services
```

5. **Symlink the boot script:**
```bash
mkdir -p ~/.termux/boot
ln -sf $HOME/phone-server/scripts/boot-init.sh ~/.termux/boot/00-system-init.sh
chmod +x $HOME/phone-server/scripts/boot-init.sh
```

6. **Configure `cron` (`crontab -e`):**
   - Nightly backups (`backup_memos.sh`, `backup_system.sh`)
   - Watchdogs every 2 minutes (`ssd-watchdog.sh` logging to `$TMPDIR/ssd-watchdog.log`, and `network-watchdog.sh`)

7. **Reboot or start manually:**
```bash
# Or start without rebooting:
bash ~/.termux/boot/00-system-init.sh
```

> ⚠️ All scripts must be executable: `chmod +x <script>`

## 🔧 Recovery & Health Checks

- **Memory & OOM Protection:** Memory pressure is handled by Android's `zram0` and system swap (no swapfile is kept on the external USB SSD). If an OOM event kills `runsvdir`, `phone-services` automatically runs `kill-orphans.sh` on restart to clear orphaned ports.
- **USB-C SSD Drops:** `phone-services` checks `/proc/mounts` and waits before starting app services if `~/server-data` is not mounted. If the SSD disconnects or goes read-only at runtime, `ssd-watchdog.sh` stops app services, unmounts the stale mount, runs `e2fsck -p`, remounts the new block device, and restarts services with a Telegram alert.

Check all app services and HTTP endpoints:
```bash
bash ~/phone-server/scripts/check-services.sh
```

If services show `runsv not running` or you need to manually force an orphan cleanup:
```bash
bash ~/phone-server/scripts/recover-services.sh
```

For a normal supervised restart of all app services:
```bash
sv restart $PREFIX/var/service/phone-services
```
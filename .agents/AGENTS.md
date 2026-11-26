# 📱 Pixel 3 XL Home Server - AI Context & Architecture

This document serves as the absolute source of truth for the home server architecture running on a Google Pixel 3 XL. AI assistants must read and adhere to these guidelines before suggesting any code, configuration, or architectural changes.

## 1. Hardware & Environment
- **Device:** Google Pixel 3 XL (Snapdragon 845, 4GB RAM).
- **OS:** De-Googled LineageOS 22 (Rooted, no GMS) -> Termux (Linux environment). Airplane mode is enabled with `wifi` excluded from `airplane_mode_radios` so the cellular modem stays off while Wi-Fi/Ethernet remain active. Root access is available if system-level interventions are required.
- **Network:** Connected via Type-C Ethernet Hub + Power Delivery (and Wi-Fi with `scripts/network-watchdog.sh`). Tailscale is used as an Exit Node (100.X.Y.Z).
- **Power Management:** Android battery restrictions disabled; Magisk `acc` (Advanced Charging Controller) limits battery charge (45-55%) for 24/7 longevity. `termux-wake-lock` is strictly active to prevent Doze mode and CPU sleep.
- **Memory Management:** Android's built-in `zram0` and system swap already handle memory pressure. The 4GB external SSD swapfile (`/data/data/com.termux/files/home/server-data/swapfile`) was removed from `boot-init.sh` because keeping swap on an external USB SSD risks kernel hangs on unexpected power/USB disconnects.
- **Process Management:** `runit` daemon is the sole process manager. All services run via individual `run` scripts.

## 2. Architectural Constraints (The "Strict NO" List)
To prevent thermal throttling and ensure 24/7 uptime on an ARM64 Android kernel, the following are strictly prohibited:
- **NO Docker / Containers:** Do not suggest Docker, Docker Compose, Coolify, CasaOS, or Nextcloud.
- **NO Heavy Media Servers (Jellyfin/Plex):** We attempted to run Jellyfin (both via proot-distro and natively). However, .NET 8 memory allocation and SkiaSharp background threading cause massive memory pressure. This triggers Android's OOM Killer or Phantom Process Killer, which forcefully terminates the entire Termux environment, bringing down all other services. Do NOT suggest or attempt to install Jellyfin or Plex. Use WebDAV or lightweight C/Go alternatives (like minidlna) for Direct Play.
- **NO Heavy Runtimes:** Prefer lightweight native binaries (Go, Rust, C, Python).
- **NO Hardcoded Secrets:** Passwords, tokens, and keys must NEVER be written in code or `*.yml` configs.

## 3. SECURITY RULES
### Forbidden Paths
You are strictly prohibited from reading, modifying, or accessing the following paths on the host device:
- `~/.config/rclone/rclone.conf` (Contains highly sensitive cloud provider tokens and encryption passwords)
- `~/phone-server/.secrets/*` (Contains environment variables with passwords, such as `boot.env` and `vaultwarden.env`)
- `~/phone-server/.secrets/` (The entire secrets directory)

### Agent Behavior Constraints
1. **No Snooping:** Never run `cat`, `less`, `view_file`, or `grep` on any of the forbidden paths listed above.
2. **User Interaction:** If a troubleshooting step absolutely requires knowing the contents of one of those files (e.g., verifying a port number in `boot.env`), you must stop and ask the user to manually verify the non-sensitive parts of the file for you.
3. **Implicit Secrets:** Treat any file with `.env` in the `.secrets` directory as completely off-limits, even if it is not explicitly listed above.

## 4. Infrastructure as Code (IaC) & Repository Structure
The system is managed via a centralized Git repository (`~/phone-server`) with symlinks pointing to Termux system paths.

- `/configs/` - Configuration files (e.g., `*.yml`).
- `/scripts/` - Automation and utilities (e.g., `utils.sh`, backups).
- `/services/` - `runit` service definitions (the `run` scripts for app services).
- `/services-meta/` - `runit` meta-services that are supervised by the system-level `runsvdir` (e.g., `phone-services` which wraps `runsvdir` for `/services/`).
- `.secrets/*.env` pattern - Secrets are isolated in gitignored `.env` files.
- **Env Templates:** `configs/env_templates/*.example` serve as the source of truth for variables. Changes must be validated using `scripts/validate_envs.sh`.
- **Templating Fallback:** If a service strictly lacks native env var support, `envsubst` combined with `*.yml.template` files can be used as a workaround in the `run` script.
- **Data Volume Pattern:** Split storage layout separated from the git codebase:
  - **Internal flash (`~/local-data/`):** Critical, low-write SQLite databases (`vaultwarden`, `memos`) live on internal UFS storage so USB-C power flaps/disconnects cannot corrupt them.
  - **External SSD (`~/server-data/`):** Media, logs, backups, temp files, and continuous-write databases (Beszel, FileBrowser, qBittorrent, Audiobookshelf).
- **Boot Script:** `scripts/boot-init.sh` is the source of truth for the `termux:boot` script, symlinked at `~/.termux/boot/00-system-init.sh`. It retries SSD detection with Type-C `data_role`/`port_type` nudges and always starts `runsvdir` (`sshd`/`crond`) even if the SSD is missing.

## 5. Current Tech Stack
- **Dashboard:** Glance
- **Monitoring:** Beszel (Hub + Agent)
- **Adblock & DNS:** AdGuard Home
- **Notes:** Memos
- **Uptime & Health:** Gatus
- **Password Manager:** Vaultwarden (Alpine proot-distro, port 8095)
- **Seedbox:** qBittorrent-nox (optimized for mobile CPU/RAM).
- **Audiobooks:** Audiobookshelf (Node.js inside Debian proot-distro — avoids android_ndk_path glibc issue; ABS cloned at /root/audiobookshelf inside Debian; server-data bind-mounted at /server-data; books library path inside ABS UI: /server-data/files/audiobooks; update via scripts/update-audiobookshelf.sh; client Nuxt 2 static files built to client/dist/ via install script — required for the UI to load).
- **Custom Scripts:** Qingping Air Monitor (Python script fetching cloud data to `air_data.json`).
- **Reverse Proxy:** Caddy (Handling internal domain routing and static files).
- **Storage:** External SSD + FileBrowser + rclone WebDAV.

## 6. Planned / Upcoming Additions
- **Android Push Notifications**: Telegram alerts (`send_telegram_notification` in `scripts/utils.sh` + `.secrets/telegram.env`) already handle watchdog notifications; native unified push (e.g. ntfy or Gotify) remains optional.
- **Kavita**: Deploy an E-Book, Comic, and Manga reader/server.
- **Syncthing**: Deploy continuous file synchronization (to be evaluated later based on use cases).

## 7. Process Management Architecture

The system uses a **two-tier runit supervision hierarchy** to ensure all services are automatically restarted even if the inner `runsvdir` is killed by Android's OOM killer:

```
termux:boot → scripts/boot-init.sh → exec runsvdir $PREFIX/var/service
                                           ├── sshd
                                           ├── crond
                                           └── phone-services  ← services-meta/phone-services/run
                                                 └── runsvdir ~/phone-server/services/
                                                       ├── adguard, beszel, caddy, vaultwarden...
```

- **`$PREFIX/var/service/phone-services`** is a symlink to `services-meta/phone-services`. It must be created on fresh setup: `ln -sf ~/phone-server/services-meta/phone-services $PREFIX/var/service/phone-services`
- **Mount Guard:** `services-meta/phone-services/run` verifies `~/server-data` is present in `/proc/mounts` before launching `kill-orphans.sh` and the inner `runsvdir`, preventing services from starting against an empty local directory if the SSD is missing.
- **Cron Watchdogs:**
  - `scripts/ssd-watchdog.sh` (every 2m, logs to `$TMPDIR/ssd-watchdog.log`): verifies `~/server-data` is mounted `rw`, its block device exists, and writes succeed; on failure, stops `phone-services`, runs `kill-orphans.sh`, unmounts the stale mount, runs `e2fsck -p`, remounts the current device, restarts `phone-services`, and notifies Telegram.
  - `scripts/network-watchdog.sh` (every 2m): detects Wi-Fi/internet loss after router reboots and triggers Wi-Fi scan/toggle via `su -c` with Telegram recovery alerts.
- **Orphan Cleanup (Pre-flight):** The `services-meta/phone-services/run` script automatically executes `scripts/kill-orphans.sh` *before* starting the inner `runsvdir`. This proactively kills any init-adopted orphan processes holding ports, completely preventing `bind: address already in use` crash-loops after an OOM event.
- **Finish scripts:** Every service has a `finish` script (`services/<name>/finish`) that kills any lingering process before the next supervised start. Direct Termux-user services use `pkill -x <binary>`; `su -c` wrapped services (adguard, beszel-agent, caddy) use `su -c 'pkill -x <binary>'`.
- **Manual Recovery:** If services are completely stuck, `bash ~/phone-server/scripts/recover-services.sh` can be run to invoke the orphan cleanup manually.
- **Server Health Inquiries:** When asked about server status or health ("состояние сервера", "роботоспособность"), prioritize inspecting the custom application services in `~/phone-server/services/*` by running `scripts/check-services.sh` (or `ssh pixel 'check-services'` when executing remotely from a PC) and present the results in a structured markdown table (Service, Runit Status, PID, Uptime, Port, Response).

## 8. Development & Coding Guidelines
- **Language:** ALL code, scripts, comments, and logs MUST be in English.
- **Bash Strict Mode:** New scripts should adopt `set -euo pipefail` for fail-fast execution.
- **Early Exit Pattern:** Write linear Bash code. Avoid deep nested `if-else`. Fail fast and log accurately.
- **Modularity:** Source `utils.sh` for repeated tasks like logging or Gatus health-check pings.
- **Cleanup:** Adopt the `trap` command to ensure temporary files or lock files are removed if a script fails or is interrupted.
- **Environment Variables:** Do NOT use the `export` keyword in `.env` files. Sourcing should be done using the `set -a` and `set +a` pattern inside `runit` scripts.
- **Runit `finish` scripts:** Every service that binds a port MUST have a `finish` script. When Android's OOM killer or a crash kills `runsvdir`, the service process is re-parented to init (PPid=1) and survives as an orphan, blocking the port for the next supervised start. The `finish` script is called by runsv on every exit and must kill any such orphan. For `su -c` wrapped services, the root child must be killed via `su -c 'pkill -x <binary>'`.

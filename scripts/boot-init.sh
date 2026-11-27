#!/data/data/com.termux/files/usr/bin/bash
# Boot init script for Pixel 3 XL home server.
# Source of truth: ~/phone-server/scripts/boot-init.sh
# Deploy: ln -sf ~/phone-server/scripts/boot-init.sh ~/.termux/boot/00-system-init.sh
#
# Architecture:
#   termux:boot -> this script -> runsvdir $PREFIX/var/service
#                                  ├── sshd
#                                  ├── crond
#                                  └── phone-services  (symlink -> services-meta/phone-services)
#                                        └── runsvdir ~/phone-server/services
#                                              ├── adguard, beszel, caddy, ...

set -euo pipefail

TERMUX_UID="$(id -u)"
TERMUX_GID="$(id -g)"
MOUNT_POINT="/data/data/com.termux/files/home/server-data"

PHONE_SVC_SRC="/data/data/com.termux/files/home/phone-server/services-meta/phone-services"
PHONE_SVC_LINK="/data/data/com.termux/files/usr/var/service/phone-services"

# --- Source profile early so PATH and TMPDIR are available ---
# shellcheck disable=SC1091
. /data/data/com.termux/files/usr/etc/profile

# --- Wake lock ---
termux-wake-lock

# --- SSD detection helpers ---
find_ssd() {
    su -c "blkid | grep 'server-data' | cut -d ':' -f 1" || true
}

nudge_typec_host() {
    if su -c "[ -e /sys/class/typec/port0/data_role ] && ! grep -q '\[host\]' /sys/class/typec/port0/data_role" 2>/dev/null; then
        echo "[WARN] Type-C data_role is not host; switching to host..."
        su -c "echo host > /sys/class/typec/port0/data_role" || true
    fi
}

reset_typec_port_type() {
    if su -c "[ -e /sys/class/typec/port0/port_type ]" 2>/dev/null; then
        echo "[WARN] Toggling Type-C port_type (source -> dual) to re-enumerate USB hub..."
        su -c "echo source > /sys/class/typec/port0/port_type" || true
        sleep 2
        su -c "echo dual > /sys/class/typec/port0/port_type" || true
    fi
}

# --- Mount SSD (with retries and Type-C role nudge) ---
echo "[INFO] Searching for SSD with label server-data..."
DISK_PATH=""
MAX_ATTEMPTS=12
for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
    DISK_PATH=$(find_ssd)
    if [[ -n "$DISK_PATH" ]]; then
        break
    fi
    echo "[WARN] SSD 'server-data' not found (attempt ${attempt}/${MAX_ATTEMPTS})."
    if (( attempt == 3 )); then
        nudge_typec_host
    elif (( attempt == 7 )); then
        reset_typec_port_type
    fi
    if (( attempt < MAX_ATTEMPTS )); then
        sleep 5
    fi
done

if [[ -n "$DISK_PATH" ]]; then
    echo "[INFO] Disk found at: $DISK_PATH"
    echo "[INFO] Setting SELinux to Permissive mode..."
    su -c "setenforce 0"

    mkdir -p "$MOUNT_POINT"

    if su -c "mount | grep -q '$MOUNT_POINT'"; then
        echo "[INFO] Disk already mounted."
    else
        echo "[INFO] Mounting disk..."
        su -c "mount -t ext4 -o rw,nosuid,nodev '$DISK_PATH' '$MOUNT_POINT'"
        sleep 1
        CURRENT_OWNER=$(stat -c '%u:%g' "$MOUNT_POINT" 2>/dev/null || true)
        if [[ "$CURRENT_OWNER" != "${TERMUX_UID}:${TERMUX_GID}" ]]; then
            echo "[INFO] Transferring ownership to Termux user (${CURRENT_OWNER:-unknown} -> ${TERMUX_UID}:${TERMUX_GID})..."
            su -c "chown -R ${TERMUX_UID}:${TERMUX_GID} '$MOUNT_POINT'"
        fi
    fi

    echo "[SUCCESS] SSD mounted and ready."
    LOG_DIR="${MOUNT_POINT}/logs"
else
    echo "[ERROR] Disk 'server-data' not found after retries. Continuing with sshd/crond only."
    LOG_DIR="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
    (
        sleep 15
        # shellcheck source=utils.sh
        . /data/data/com.termux/files/home/phone-server/scripts/utils.sh
        send_telegram_notification "⚠️ Pixel 3 XL: SSD 'server-data' not found on boot. sshd/crond started; app services paused until SSD is mounted." || true
    ) >/dev/null 2>&1 &
fi

# --- Ensure var/service symlink for phone-services exists ---
# The phone-services runit service wraps runsvdir for ~/phone-server/services.
# This means if that runsvdir ever crashes, the system runit auto-restarts it.
if [[ ! -L "$PHONE_SVC_LINK" ]]; then
    echo "[INFO] Creating phone-services symlink in var/service..."
    ln -sf "$PHONE_SVC_SRC" "$PHONE_SVC_LINK"
fi

# --- Disable Android Phantom Process Killer ---
echo "[INFO] Disabling Phantom Process Killer..."
su -c "device_config put activity_manager max_phantom_processes 2147483647" || true
su -c "settings put global settings_enable_monitor_phantom_procs false" || true

# --- Whitelist Tailscale from Android Doze ---
echo "[INFO] Whitelisting Tailscale from Android Doze..."
su -c "dumpsys deviceidle whitelist +com.tailscale.ipn" || true

mkdir -p "$LOG_DIR"

# Single runsvdir for $PREFIX/var/service.
# It supervises: sshd, crond, and phone-services (which in turn supervises
# all ~/phone-server/services/* via its own nested runsvdir).
exec runsvdir /data/data/com.termux/files/usr/var/service >> "${LOG_DIR}/runit-system.log" 2>&1

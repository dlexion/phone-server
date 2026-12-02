#!/data/data/com.termux/files/usr/bin/bash
# SSD watchdog for Pixel 3 XL home server.
# Intended to be run periodically via cron (e.g., every 2 minutes).
# Detects stale/read-only/disconnected SSD mounts (e.g., sdi1 -> sdj1 after
# USB-C power flaps), safely stops services, remounts, and restarts services.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=utils.sh
. "${SCRIPT_DIR}/utils.sh"

MOUNT_POINT="/data/data/com.termux/files/home/server-data"
PHONE_SVC_LINK="/data/data/com.termux/files/usr/var/service/phone-services"

TMP_DIR="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
LOCK_FILE="${TMP_DIR}/ssd-watchdog.lock"
STATE_FILE="${TMP_DIR}/ssd-watchdog.missing"
HEALTH_FILE="${MOUNT_POINT}/.ssd-healthcheck"

cleanup() {
    rm -f "$LOCK_FILE"
}
trap cleanup EXIT

# Prevent overlapping runs
if [[ -f "$LOCK_FILE" ]]; then
    LOCK_PID=$(cat "$LOCK_FILE" 2>/dev/null || true)
    if [[ -n "$LOCK_PID" ]] && kill -0 "$LOCK_PID" 2>/dev/null; then
        exit 0
    fi
fi
echo $$ > "$LOCK_FILE"

# --- Fast path: verify mount exists, is rw, block device exists, and write works ---
MOUNT_LINE=$(awk -v mp="$MOUNT_POINT" '$2 == mp { print $1 " " $4; exit }' /proc/mounts)
MOUNTED_DEV=""
MOUNT_OPTS=""
FAIL_REASON=""

if [[ -z "$MOUNT_LINE" ]]; then
    FAIL_REASON="not mounted"
else
    MOUNTED_DEV="${MOUNT_LINE%% *}"
    MOUNT_OPTS="${MOUNT_LINE#* }"
    if [[ ",${MOUNT_OPTS}," != *",rw,"* ]]; then
        FAIL_REASON="mounted read-only (${MOUNT_OPTS})"
    elif [[ ! -b "$MOUNTED_DEV" ]]; then
        FAIL_REASON="block device ${MOUNTED_DEV} missing"
    elif ! touch "$HEALTH_FILE" 2>/dev/null; then
        FAIL_REASON="write probe failed on ${MOUNTED_DEV}"
    fi
fi

if [[ -z "$FAIL_REASON" ]]; then
    if [[ -f "$STATE_FILE" ]]; then
        rm -f "$STATE_FILE"
        log_info "SSD 'server-data' is back online (${MOUNTED_DEV})."
        send_telegram_notification "✅ Pixel 3 XL: SSD 'server-data' is back online (${MOUNTED_DEV})." || true
    fi
    exit 0
fi

# --- Recovery path ---
OLD_DEV="${MOUNTED_DEV:-none}"
log_err "SSD health check failed (${FAIL_REASON}); starting recovery..."

# Stop app services first so open file descriptors on the stale mount are released
sv down "$PHONE_SVC_LINK" >/dev/null 2>&1 || true
sleep 2
bash "${SCRIPT_DIR}/kill-orphans.sh" || true
sleep 1

# Unmount stale mount if still present in /proc/mounts
if grep -q " ${MOUNT_POINT} " /proc/mounts; then
    log_info "Unmounting stale ${MOUNT_POINT}..."
    su -c "umount '$MOUNT_POINT'" 2>/dev/null || su -c "umount -l '$MOUNT_POINT'" 2>/dev/null || true
fi

# Locate current block device for server-data
NEW_DEV=$(su -c "blkid | grep 'server-data' | cut -d ':' -f 1" || true)
if [[ -z "$NEW_DEV" ]]; then
    log_err "SSD 'server-data' not found via blkid; app services remain paused."
    if [[ ! -f "$STATE_FILE" ]]; then
        touch "$STATE_FILE"
        send_telegram_notification "⚠️ Pixel 3 XL: SSD 'server-data' disconnected and not found. App services paused; will auto-recover once detected." || true
    fi
    exit 1
fi

# Safe non-interactive filesystem check before remounting (prefer Termux e2fsck for newer ext4 features)
TERMUX_E2FSCK="/data/data/com.termux/files/usr/bin/e2fsck"
TERMUX_LIB="/data/data/com.termux/files/usr/lib"
FSCK_CMD=""
if [[ -x "$TERMUX_E2FSCK" ]]; then
    FSCK_CMD="LD_LIBRARY_PATH='${TERMUX_LIB}' '${TERMUX_E2FSCK}'"
elif su -c "[ -x /system/bin/e2fsck ]" 2>/dev/null; then
    FSCK_CMD="/system/bin/e2fsck"
fi

if [[ -n "$FSCK_CMD" ]]; then
    FSCK_RC=0
    su -c "${FSCK_CMD} -p '${NEW_DEV}'" || FSCK_RC=$?
    if (( FSCK_RC > 2 )); then
        log_err "e2fsck returned ${FSCK_RC} for ${NEW_DEV}; attempting mount anyway."
    else
        log_info "e2fsck completed (rc=${FSCK_RC}) on ${NEW_DEV}."
    fi
fi

# Remount and verify write access
su -c "setenforce 0" || true
mkdir -p "$MOUNT_POINT"
if ! su -c "mount -t ext4 -o rw,nosuid,nodev '$NEW_DEV' '$MOUNT_POINT'" || ! touch "$HEALTH_FILE"; then
    log_err "Failed to remount ${NEW_DEV} at ${MOUNT_POINT} or verify write access; app services remain paused."
    if [[ ! -f "$STATE_FILE" ]]; then
        touch "$STATE_FILE"
        send_telegram_notification "🚨 Pixel 3 XL: Failed to remount SSD 'server-data' (${NEW_DEV}). App services remain paused; manual check may be required." || true
    fi
    exit 1
fi

# Restart app services
sv up "$PHONE_SVC_LINK"
rm -f "$STATE_FILE"

log_info "SSD recovered (${OLD_DEV} -> ${NEW_DEV}), remounted rw, and services restarted."
send_telegram_notification "🔄 Pixel 3 XL: SSD recovered (${OLD_DEV} → ${NEW_DEV}), remounted rw and services restarted." || true

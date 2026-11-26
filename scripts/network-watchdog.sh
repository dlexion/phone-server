#!/data/data/com.termux/files/usr/bin/bash
# Network watchdog for Pixel 3 XL home server.
# Intended to be run periodically via cron (e.g., every 2 minutes).
# Detects Wi-Fi/internet loss after router reboots and nudges Android to reconnect.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=utils.sh
. "${SCRIPT_DIR}/utils.sh"

TMP_DIR="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
LOCK_FILE="${TMP_DIR}/network-watchdog.lock"
STATE_FILE="${TMP_DIR}/network-watchdog.failures"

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

check_connectivity() {
    ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 && return 0
    ping -c 1 -W 3 8.8.8.8 >/dev/null 2>&1 && return 0
    return 1
}

FAIL_COUNT=0
if [[ -f "$STATE_FILE" ]]; then
    FAIL_COUNT=$(cat "$STATE_FILE" 2>/dev/null || echo 0)
    [[ "$FAIL_COUNT" =~ ^[0-9]+$ ]] || FAIL_COUNT=0
fi

# Fast path: internet is reachable
if check_connectivity; then
    if (( FAIL_COUNT > 0 )); then
        log_info "Network connectivity restored after ${FAIL_COUNT} failed check(s)."
        rm -f "$STATE_FILE"
        send_telegram_notification "📶 Pixel 3 XL: network restored after ${FAIL_COUNT} failed check(s)." || true
    fi
    exit 0
fi

# Connectivity failed
FAIL_COUNT=$((FAIL_COUNT + 1))
echo "$FAIL_COUNT" > "$STATE_FILE"
log_err "Network check failed (consecutive failures: ${FAIL_COUNT})."

# First failure: trigger a gentle Wi-Fi scan without disrupting an active link
if (( FAIL_COUNT == 1 )); then
    log_info "Triggering Wi-Fi scan to prompt auto-reconnect..."
    su -c "cmd wifi start-scan" >/dev/null 2>&1 || true
    exit 0
fi

# Subsequent even failures (2, 4, 6...): cycle Wi-Fi to clear stuck Android states
if (( FAIL_COUNT % 2 == 0 )); then
    log_info "Cycling Wi-Fi interface to recover connectivity..."
    su -c "svc wifi disable" >/dev/null 2>&1 || true
    sleep 3
    su -c "svc wifi enable" >/dev/null 2>&1 || true
    sleep 5
    su -c "cmd wifi start-scan" >/dev/null 2>&1 || true
    exit 0
fi

# Odd failures >= 3: just scan while waiting for the previous toggle to settle
log_info "Still offline; triggering Wi-Fi scan..."
su -c "cmd wifi start-scan" >/dev/null 2>&1 || true

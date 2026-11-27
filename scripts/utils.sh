#!/data/data/com.termux/files/usr/bin/sh

log_info() { echo "[INFO] $(date '+%Y-%m-%d %H:%M:%S') - $*"; }
log_ok()   { echo "[OK] $(date '+%Y-%m-%d %H:%M:%S') - $*"; }
log_warn() { echo "[WARN] $(date '+%Y-%m-%d %H:%M:%S') - $*"; }
log_err()  { echo "[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - $*" >&2; }

ping_gatus() {
    local endpoint="$1"
    local success="$2"
    local error_msg="${3:-}"
    local token="${4:-$SYSTEM_BACKUP_TOKEN}"
    local url="$GATUS_API_URL/${endpoint}/external"

    if [ -n "$error_msg" ]; then
        curl -sS --connect-timeout 5 --max-time 15 \
             -G -X POST "$url" \
             --data-urlencode "success=${success}" \
             --data-urlencode "error=${error_msg}" \
             -H "Authorization: Bearer $token" \
             -o /dev/null
    else
        curl -sS --connect-timeout 5 --max-time 15 \
             -G -X POST "$url" \
             --data-urlencode "success=${success}" \
             -H "Authorization: Bearer $token" \
             -o /dev/null
    fi
}

send_telegram_notification() {
    local message="$1"
    local env_file="$HOME/phone-server/.secrets/telegram.env"
    
    # Load tokens if not already in the environment
    if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
        if [ -f "$env_file" ]; then
            set -a
            . "$env_file"
            set +a
        fi
    fi
    
    if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
        log_err "Cannot send telegram notification: TELEGRAM_BOT_TOKEN or TELEGRAM_CHAT_ID missing."
        return 1
    fi
    
    curl -sS --connect-timeout 5 --max-time 15 \
        -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
        -d "chat_id=${TELEGRAM_CHAT_ID}" \
        --data-urlencode "text=${message}" \
        -o /dev/null
}
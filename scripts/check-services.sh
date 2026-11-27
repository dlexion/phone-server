#!/data/data/com.termux/files/usr/bin/bash
# scripts/check-services.sh
#
# Inspects and reports the health and status of custom runit application
# services located in ~/phone-server/services/*.

set -euo pipefail

SERVICES_DIR="${SERVICES_DIR:-$HOME/phone-server/services}"
BOOT_ENV="${BOOT_ENV:-$HOME/phone-server/.secrets/boot.env}"

if [[ -f "$BOOT_ENV" ]]; then
    set -a
    # shellcheck disable=SC1090
    . "$BOOT_ENV"
    set +a
fi
if [[ ! -d "$SERVICES_DIR" ]]; then
    echo "Error: Services directory not found at $SERVICES_DIR" >&2
    exit 1
fi
# Define known primary ports and check types
declare -A SERVICE_PORTS=(
    ["adguard"]="${ADGUARD_PORT:-3000}"
    ["audiobookshelf"]="${AUDIOBOOKSHELF_PORT:-13378}"
    ["beszel"]="${BESZEL_PORT:-8090}"
    ["beszel-agent"]="45876"
    ["caddy"]="80"
    ["filebrowser"]="${FILEBROWSER_PORT:-8085}"
    ["gatus"]="${GATUS_PORT:-8080}"
    ["glance"]="${GLANCE_PORT:-8081}"
    ["memos"]="${MEMOS_PORT:-5230}"
    ["qbittorrent"]="${QBITTORRENT_PORT:-8087}"
    ["vaultwarden"]="${VAULTWARDEN_PORT:-8095}"
    ["webdav"]="${WEBDAV_PORT:-8086}"
)

declare -A SERVICE_TYPES=(
    ["beszel-agent"]="tcp"
)

format_uptime() {
    local s="$1"
    local d=$((s / 86400))
    local h=$(((s % 86400) / 3600))
    local m=$(((s % 3600) / 60))
    local sec=$((s % 60))

    if (( d > 0 )); then
        echo "${d}d ${h}h ${m}m"
    elif (( h > 0 )); then
        echo "${h}h ${m}m"
    else
        echo "${m}m ${sec}s"
    fi
}

check_endpoint() {
    local name="$1"
    local port="${SERVICE_PORTS[$name]:-}"
    local type="${SERVICE_TYPES[$name]:-http}"

    if [[ -z "$port" ]]; then
        echo "-"
        return
    fi

    if [[ "$type" == "tcp" ]]; then
        if timeout 2 bash -c "</dev/tcp/127.0.0.1/$port" 2>/dev/null; then
            echo "TCP OK"
        else
            echo "TCP ERR"
        fi
    else
        local code
        code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 "http://127.0.0.1:$port" 2>/dev/null || echo "ERR")
        if [[ "$code" == "000" || "$code" == "ERR" ]]; then
            echo "ERR"
        else
            echo "$code"
        fi
    fi
}

total_count=0
running_count=0
down_count=0

# Table header
printf "%-16s %-8s %-8s %-14s %-8s %-10s\n" "SERVICE" "STATUS" "PID" "UPTIME" "PORT" "RESPONSE"
printf "%-16s %-8s %-8s %-14s %-8s %-10s\n" "-------" "------" "---" "------" "----" "--------"

for svc_path in "${SERVICES_DIR}"/*/; do
    [[ -d "$svc_path" ]] || continue
    svc_name=$(basename "$svc_path")
    total_count=$(( total_count + 1 ))

    raw_status=$(sv status "$svc_path" 2>&1 || true)

    main_status=$(printf '%s\n' "$raw_status" | head -n1 | sed 's/;.*//')

    state=$(printf '%s\n' "$main_status" | awk -F: '{print $1}' || true)
    pid=$(printf '%s\n' "$main_status" | grep -o 'pid [0-9]*' | head -n1 | awk '{print $2}' || true)
    uptime_sec=$(printf '%s\n' "$main_status" | grep -oE '[0-9]+s' | head -n1 | tr -d 's' || true)

    if [[ "$state" == "run" ]]; then
        running_count=$(( running_count + 1 ))
        formatted_uptime=$(format_uptime "${uptime_sec:-0}")
    else
        down_count=$(( down_count + 1 ))
        formatted_uptime="-"
    fi

    port="${SERVICE_PORTS[$svc_name]:--}"
    response=$(check_endpoint "$svc_name")

    printf "%-16s %-8s %-8s %-14s %-8s %-10s\n" \
        "$svc_name" \
        "${state:-down}" \
        "${pid:--}" \
        "$formatted_uptime" \
        "$port" \
        "$response"
done

echo ""
echo "Summary: $total_count services | $running_count running | $down_count down"

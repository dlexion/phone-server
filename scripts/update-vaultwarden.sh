#!/data/data/com.termux/files/usr/bin/bash
# scripts/update-vaultwarden.sh
# Safely updates Vaultwarden and Web Vault inside Alpine proot-distro

set -euo pipefail

BACKUP_DIR="$HOME/server-data/temp/vaultwarden-backups"
DATA_DIR="$HOME/server-data/data/vaultwarden"

echo "[INFO] Creating database backup before update..."
mkdir -p "$BACKUP_DIR"
if [ -f "$DATA_DIR/db.sqlite3" ]; then
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    BACKUP_FILE="$BACKUP_DIR/db_backup_${TIMESTAMP}.sqlite3"
    sqlite3 "$DATA_DIR/db.sqlite3" ".backup '$BACKUP_FILE'"
    echo "[INFO] Database backup created at: $BACKUP_FILE"
fi

echo "[INFO] Stopping vaultwarden service..."
pkill -9 -x vaultwarden 2>/dev/null || true
pkill -9 -f "proot.*alpine" 2>/dev/null || true
sv force-stop ~/phone-server/services/vaultwarden 2>/dev/null || true
sleep 2

echo "[INFO] Upgrading packages inside Alpine container..."
proot-distro login alpine --shared-tmp -- sh -c "
    apk update
    apk upgrade
"

echo "[INFO] Starting vaultwarden service..."
sv start ~/phone-server/services/vaultwarden
sleep 4

echo "[INFO] Checking status..."
sv status ~/phone-server/services/vaultwarden

echo "[INFO] Verifying /alive endpoint..."
STATUS_CODE=""
for i in $(seq 1 10); do
    STATUS_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:8095/alive 2>/dev/null || echo "000")
    if [ "$STATUS_CODE" = "200" ]; then
        break
    fi
    sleep 1
done

if [ "$STATUS_CODE" = "200" ]; then
    echo "[SUCCESS] Vaultwarden is up and responding (HTTP 200)."
else
    echo "[WARN] Vaultwarden returned HTTP $STATUS_CODE. Check logs for details."
fi

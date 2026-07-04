#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

DATA_DIR="$HOME/server-data/data/vaultwarden"
BACKUP_DIR="$HOME/server-data/temp/vaultwarden-backups"

mkdir -p "$BACKUP_DIR"

if [ ! -f "$DATA_DIR/db.sqlite3" ]; then
    echo "[WARN] No database found at $DATA_DIR/db.sqlite3. Exiting."
    exit 0
fi

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="${BACKUP_DIR}/db_backup_${TIMESTAMP}.sqlite3"

echo "[INFO] Running online sqlite3 backup..."
sqlite3 "$DATA_DIR/db.sqlite3" ".backup '${BACKUP_FILE}'"

echo "[INFO] Uploading to secure_cloud: remote..."
rclone copy "${BACKUP_FILE}" secure_cloud:VaultwardenBackup/ || echo "[WARN] rclone upload failed! Check if secure_cloud: is configured."

echo "[INFO] Cleaning up backups older than 7 days locally..."
find "$BACKUP_DIR" -name "db_backup_*.sqlite3" -type f -mtime +7 -delete

echo "[SUCCESS] Backup complete."

#!/data/data/com.termux/files/usr/bin/bash

set -euo pipefail

. "$HOME/phone-server/.secrets/boot.env"
. "$HOME/phone-server/.secrets/backup.env"
. "$HOME/phone-server/scripts/utils.sh"

SERVICE="vaultwarden"
TIMESTAMP=$(date +%Y-%m-%d_%H-%M)
VAULT_DATA_DIR="$HOME/local-data/vaultwarden"
ARCHIVE_NAME="vaultwarden_backup.tar.gz"
TEMP_ARCHIVE_FILE="$TEMP_DIR/$ARCHIVE_NAME"
BACKUP_STAGING_DIR="$TEMP_DIR/vaultwarden_backup_staging"

RCLONE_ARGS=()
if [[ -n "${RCLONE_OPTS:-}" ]]; then
    read -r -a RCLONE_ARGS <<< "$RCLONE_OPTS"
fi

cleanup() {
    log_info "Cleaning up temporary files..."
    rm -rf "$BACKUP_STAGING_DIR" "$TEMP_ARCHIVE_FILE"
}
trap cleanup EXIT

log_info "Starting backup for: $SERVICE"

if [[ ! -f "$VAULT_DATA_DIR/db.sqlite3" ]]; then
    log_err "Database not found at $VAULT_DATA_DIR/db.sqlite3"
    ping_gatus "maintenance_backup-vaultwarden" "false" "SQL-DB-Missing" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

rm -rf "$BACKUP_STAGING_DIR"
mkdir -p "$BACKUP_STAGING_DIR" "$TEMP_DIR"

log_info "Creating SQLite hot dump..."
if ! sqlite3 "$VAULT_DATA_DIR/db.sqlite3" ".backup '$BACKUP_STAGING_DIR/db.sqlite3'"; then
    log_err "SQLite backup command failed!"
    ping_gatus "maintenance_backup-vaultwarden" "false" "SQL-Dump-Failed" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

if [[ ! -s "$BACKUP_STAGING_DIR/db.sqlite3" ]]; then
    log_err "Dump file not created or is empty!"
    ping_gatus "maintenance_backup-vaultwarden" "false" "SQL-Dump-Missing" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

# Include attachments, sends, and RSA keys when present
for item in attachments sends; do
    if [[ -d "$VAULT_DATA_DIR/$item" ]]; then
        cp -a "$VAULT_DATA_DIR/$item" "$BACKUP_STAGING_DIR/"
    fi
done
for key_file in "$VAULT_DATA_DIR"/rsa_key.*; do
    if [[ -f "$key_file" ]]; then
        cp -a "$key_file" "$BACKUP_STAGING_DIR/"
    fi
done

log_info "Creating archive..."
TAR_STATUS=0
tar -czf "$TEMP_ARCHIVE_FILE" -C "$BACKUP_STAGING_DIR" . || TAR_STATUS=$?

if [[ $TAR_STATUS -gt 1 ]]; then
    log_err "Error creating archive (code $TAR_STATUS)"
    ping_gatus "maintenance_backup-vaultwarden" "false" "Tar-failed" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

log_info "Uploading to rclone cloud..."
if ! rclone mkdir "$RCLONE_REMOTE:$REMOTE_ROOT/$SERVICE/current/" "${RCLONE_ARGS[@]}"; then
    log_err "rclone mkdir failed"
    ping_gatus "maintenance_backup-vaultwarden" "false" "Rclone-mkdir-failed" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

if rclone copy "$TEMP_ARCHIVE_FILE" "$RCLONE_REMOTE:$REMOTE_ROOT/$SERVICE/current/" \
    --backup-dir "$RCLONE_REMOTE:$REMOTE_ROOT/$SERVICE/archive/$TIMESTAMP/" "${RCLONE_ARGS[@]}"; then

    log_info "Backup uploaded successfully!"
    ping_gatus "maintenance_backup-vaultwarden" "true" "" "$VAULTWARDEN_BACKUP_TOKEN" \
        || log_err "Warning: failed to ping Gatus"

    rclone delete "$RCLONE_REMOTE:$REMOTE_ROOT/$SERVICE/archive" --min-age "${RETENTION_DAYS}d" "${RCLONE_ARGS[@]}" 2>/dev/null \
        || log_info "Archive cleanup skipped (archive directory may not exist yet)."
else
    log_err "rclone upload failed"
    ping_gatus "maintenance_backup-vaultwarden" "false" "Rclone-failed" "$VAULTWARDEN_BACKUP_TOKEN" || true
    exit 1
fi

log_info "Script finished."
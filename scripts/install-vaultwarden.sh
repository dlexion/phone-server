#!/data/data/com.termux/files/usr/bin/bash
# scripts/install-vaultwarden.sh — run once on fresh setup
# Vaultwarden runs inside a Alpine proot-distro container.

set -euo pipefail

echo "[INFO] Installing proot-distro if not present..."
pkg install -y proot-distro

echo "[INFO] Installing Alpine rootfs if not present..."
if [ ! -d "/data/data/com.termux/files/usr/var/lib/proot-distro/containers/alpine" ]; then
    proot-distro install alpine
fi

echo "[INFO] Installing vaultwarden inside Alpine..."
proot-distro login alpine --shared-tmp -- sh -c "
    apk update -q
    apk add vaultwarden vaultwarden-web-vault
"

echo "[INFO] Creating data directories..."
mkdir -p "$HOME/server-data/data/vaultwarden"

echo ""
echo "[SUCCESS] Vaultwarden installed."
echo "[NEXT]    sv start ~/phone-server/services/vaultwarden"
echo "[UI]      http://vault.pixel"

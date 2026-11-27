#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE_DIR="$REPO_ROOT/configs/env_templates"
SECRETS_DIR="$REPO_ROOT/.secrets"

echo "[INFO] Validating environments..."

ERRORS=0

# Function to extract keys from a file
get_keys() {
    local file="$1"
    # 1. Ignore full-line comments and empty lines
    # 2. Strip 'export ' prefix if present
    # 3. Extract the key (part before '=')
    awk '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        {
            sub(/^[[:space:]]*export[[:space:]]+/, "")
            sub(/=.*/, "")
            if ($0 != "") print
        }
    ' "$file"
}

# Iterate over all live .env files to ensure they are documented and match templates
for env_file in "$SECRETS_DIR"/*.env; do
    [ -e "$env_file" ] || continue
    
    filename=$(basename "$env_file")
    template_file="$TEMPLATE_DIR/${filename}.example"
    
    if [ ! -f "$template_file" ]; then
        echo "[ERROR] Missing template for live environment: $template_file"
        ERRORS=$((ERRORS + 1))
        continue
    fi
    
    # Check if live keys exist in the template (Did you document it?)
    for key in $(get_keys "$env_file"); do
        if ! grep -q "^[[:space:]]*\(export \)\?$key=" "$template_file"; then
            echo "[ERROR] Undocumented key: '$key' is missing from $template_file"
            ERRORS=$((ERRORS + 1))
        fi
    done
    
    # Check if template keys exist in the live file (Did you configure it?)
    for key in $(get_keys "$template_file"); do
        if ! grep -q "^[[:space:]]*\(export \)\?$key=" "$env_file"; then
            echo "[ERROR] Missing live config: '$key' is missing from $env_file (found in template)"
            ERRORS=$((ERRORS + 1))
        fi
    done
done

# Ensure every template has a corresponding live env file
for template_file in "$TEMPLATE_DIR"/*.env.example; do
    [ -e "$template_file" ] || continue

    env_name=$(basename "${template_file%.example}")
    if [ ! -f "$SECRETS_DIR/$env_name" ]; then
        echo "[ERROR] Missing live environment file for template: $SECRETS_DIR/$env_name"
        ERRORS=$((ERRORS + 1))
    fi
done

if [ "$ERRORS" -gt 0 ]; then
    echo "[FAIL] Validation failed with $ERRORS error(s)."
    exit 1
fi

echo "[SUCCESS] All templates and live environments are perfectly synced!"
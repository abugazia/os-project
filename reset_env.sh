#!/usr/bin/env bash
set -euo pipefail

ROLE="${1:-}"
ASSUME_YES="${2:-}"
PURGE_SSH="${3:-}"

if [[ "$ASSUME_YES" == "--purge-ssh" && -z "$PURGE_SSH" ]]; then
    PURGE_SSH="--purge-ssh"
    ASSUME_YES=""
fi

usage() {
    cat <<'EOF'
Usage: ./reset_env.sh <alpha|beta> [--yes] [--purge-ssh]

What it resets:
- Project directories: ~/config ~/data ~/exchange ~/logs ~/backup ~/keys
- Project hosts entries: alpha-vm, beta-vm
- GPG keyrings (all keys for current user)
- Running monitor scripts (alpha_analyze.sh, beta_alert.sh)
- Role-specific setup:
  alpha -> Redis bind/protected-mode reverted to defaults; redis-server restarted
  beta  -> vm-monitor systemd service removed

Optional:
- --purge-ssh removes ~/.ssh/id_rsa, ~/.ssh/id_rsa.pub and related known_hosts entries
EOF
}

if [[ -z "$ROLE" || ( "$ROLE" != "alpha" && "$ROLE" != "beta" ) ]]; then
    usage
    exit 1
fi

if [[ "$ASSUME_YES" != "--yes" && -n "$ASSUME_YES" ]]; then
    usage
    exit 1
fi

if [[ -n "$PURGE_SSH" && "$PURGE_SSH" != "--purge-ssh" ]]; then
    usage
    exit 1
fi

if [[ "$ASSUME_YES" != "--yes" ]]; then
    echo "This will remove setup/runtime state for role '$ROLE' on $(hostname)."
    read -r -p "Type YES to continue: " CONFIRM
    if [[ "$CONFIRM" != "YES" ]]; then
        echo "Aborted."
        exit 1
    fi
fi

echo "Stopping role-related background scripts if running..."
while IFS= read -r pid; do
    [[ -n "$pid" ]] && kill "$pid" || true
done < <(ps -eo pid=,args= | awk '/[b]ash .*alpha_analyze\.sh/ {print $1}')

while IFS= read -r pid; do
    [[ -n "$pid" ]] && kill "$pid" || true
done < <(ps -eo pid=,args= | awk '/[b]ash .*beta_alert\.sh/ {print $1}')

echo "Removing project directories..."
rm -rf "$HOME/config" "$HOME/data" "$HOME/exchange" "$HOME/logs" "$HOME/backup" "$HOME/keys"

echo "Removing project host aliases from /etc/hosts..."
sudo sed -i '/[[:space:]]alpha-vm$/d' /etc/hosts
sudo sed -i '/[[:space:]]beta-vm$/d' /etc/hosts

echo "Resetting GPG keyring for current user..."
rm -rf "$HOME/.gnupg"

if [[ "$PURGE_SSH" == "--purge-ssh" ]]; then
    echo "Purging SSH keys/entries generated during setup..."
    rm -f "$HOME/.ssh/id_rsa" "$HOME/.ssh/id_rsa.pub"
fi

mkdir -p "$HOME/.ssh"
touch "$HOME/.ssh/known_hosts"
chmod 700 "$HOME/.ssh"
chmod 600 "$HOME/.ssh/known_hosts"
# Remove host aliases from known_hosts (works with hashed entries too).
ssh-keygen -R alpha-vm -f "$HOME/.ssh/known_hosts" >/dev/null 2>&1 || true
ssh-keygen -R beta-vm -f "$HOME/.ssh/known_hosts" >/dev/null 2>&1 || true

if [[ "$ROLE" == "alpha" ]]; then
    echo "Resetting redis-server configuration (alpha role)..."
    REDIS_CONF="/etc/redis/redis.conf"

    if sudo grep -q '^bind 0\.0\.0\.0$' "$REDIS_CONF"; then
        sudo sed -i 's/^bind 0\.0\.0\.0$/bind 127.0.0.1 ::1/' "$REDIS_CONF"
    fi

    if sudo grep -q '^protected-mode no$' "$REDIS_CONF"; then
        sudo sed -i 's/^protected-mode no$/protected-mode yes/' "$REDIS_CONF"
    fi

    sudo systemctl restart redis-server
    echo "redis-server restarted."
fi

if [[ "$ROLE" == "beta" ]]; then
    echo "Resetting vm-monitor service (beta role)..."
    if sudo systemctl list-unit-files | grep -q '^vm-monitor\.service'; then
        sudo systemctl stop vm-monitor || true
        sudo systemctl disable vm-monitor || true
    fi

    if [[ -f /etc/systemd/system/vm-monitor.service ]]; then
        sudo rm -f /etc/systemd/system/vm-monitor.service
        sudo systemctl daemon-reload
    fi

fi

echo "Reset complete for role '$ROLE'."
echo "Next: rerun setup in order: alpha setup -> beta setup -> alpha setup -> beta setup."

#!/usr/bin/env bash
echo "Starting Beta VM setup..."

# Update system
echo "Updating package list..."
sudo apt update

# Install required packages
echo "Installing required packages..."
# Note that we added build-essential because it's needed for compiling C programs
sudo apt install -y redis-server redis-tools jq gnupg build-essential
echo "Packages installed."

# Hostname to IP mapping
alpha_host="alpha-vm"
alpha_ip="192.168.122.20"

beta_host="beta-vm"
beta_ip=$(hostname -I | awk '{print $1}')

echo "Configuring /etc/hosts for peer resolution..."

# Add or replace entries in /etc/hosts. These are needed for connceting via ssh without having to type the ip address each time but by just using the hostname.

# sed is a stream based editor that uses commands that are similar to vim commands. It works by searching for a specific pattern and then performing the specified action on it. The modified file is sent to stdout. In this case here, we are deleting all lines that start with the hostname. The -i flag is used to edit the file in-place (write the changes to the original file, not to stdout).
sudo sed -i "/$alpha_host/d" /etc/hosts
sudo sed -i "/$beta_host/d" /etc/hosts

# We use tee here becuase a regular shell redirection wouldn't work because we require su privileges to write to /etc/hosts, and shell redirection will use the current user who ran the script, not root. For more info on tee, read the friendly manual.
echo "$alpha_ip   $alpha_host" | sudo tee -a /etc/hosts >/dev/null
echo "$beta_ip    $beta_host" | sudo tee -a /etc/hosts >/dev/null

echo "/etc/hosts updated."

# Base directories
config_dir=~/config
data_dir=~/data
exchange_dir=~/exchange
log_dir=~/logs
backup_dir=~/backup
keys_dir=~/keys
c_prog_dir=~/c_programs

# GPG keys
pub_key="$keys_dir/public.key"
peer_key="$keys_dir/peer.key"

# Create directory structure
echo "Creating directory structure..."
mkdir -p "$data_dir"
mkdir -p "$exchange_dir"/{inbox,outbox}
mkdir -p "$log_dir"/{sent,rejected}
mkdir -p "$backup_dir/logs"
mkdir -p "$config_dir"
mkdir -p "$keys_dir"
mkdir -p "$c_prog_dir"
echo "Directories created."

# Initialize metrics file
echo "[]" >"$data_dir/metrics.json"
echo "metrics.json initialized."

# Create configuration files
echo "Creating configuration files..."

jq -n '{
 "peer_hostname":"alpha-vm",
 "peer_user":"qustudent",
 "ssh_key":"~/.ssh/id_rsa",
 "collect_interval_sec":60,
 "exchange_interval_sec":300,
 "data_dir":"~/data",
 "log_dir":"~/logs",
 "redis_host":"alpha-vm",
 "redis_port":6379,
 "backup_passphrase_env":"123"
}' >"$config_dir/settings.json"

jq -n '{
 "cpu_warn":70,
 "cpu_crit":90,
 "mem_warn":75,
 "mem_crit":90,
 "disk_warn":80,
 "disk_crit":95
}' >"$config_dir/thresholds.json"

echo "Configuration files created."

# Generate GPG key if not present
key_name=$HOSTNAME
if ! gpg --list-keys "$key_name" >/dev/null 2>&1; then
    echo "Generating GPG key..."
    gpg --batch --passphrase '' \
        --quick-gen-key "$key_name" default default never
    echo "GPG key generated."
else
    echo "GPG key already exists."
fi

# Export public key
gpg --export -a "$key_name" >"$pub_key"
echo "Public key exported to $pub_key"

# Send to peer VM
peer=$(jq -r .peer_hostname "$config_dir/settings.json")
peer_user=$(jq -r .peer_user "$config_dir/settings.json")
gpg_passphrase=$(jq -r '.backup_passphrase_env // empty' "$config_dir/settings.json")

# Simple SSH setup (key-based auth)
echo "Configuring SSH access to $peer..."
mkdir -p ~/.ssh
chmod 700 ~/.ssh
if [ ! -f ~/.ssh/id_rsa ]; then
    ssh-keygen -t rsa -b 4096 -N "" -f ~/.ssh/id_rsa
    echo "SSH key generated."
else
    echo "SSH key already exists."
fi
touch ~/.ssh/known_hosts
ssh-keyscan -H "$peer" >>~/.ssh/known_hosts 2>/dev/null ||
    echo "Could not fetch $peer host key now."
if command -v ssh-copy-id >/dev/null 2>&1; then
    # Interactive step: install local SSH key on peer VM.
    echo -e "\033[1;33mNow go to Alpha VM. When ready, come back and enter the password prompt below.\033[0m"
    ssh-copy-id -i ~/.ssh/id_rsa.pub "$peer_user@$peer" ||
        echo "SSH key copy skipped/failed. Run again when peer is ready."
else
    echo "ssh-copy-id not found. Install openssh-client if needed."
fi

echo "Sending public key to $peer..."
scp "$pub_key" "$peer_user@$peer:$peer_key" ||
    echo "SCP failed. Peer VM may not be ready yet."

# Try pulling peer public key and importing it
echo "Getting peer GPG public key from $peer..."
scp "$peer_user@$peer:$pub_key" "$peer_key" ||
    echo "Could not fetch peer public key now."

# Import peer key
echo "Importing peer key..."
if [ -f "$peer_key" ]; then
    gpg --import "$peer_key"
    echo "Locally signing peer key..."
    peer_fpr="$(gpg --with-colons --import-options show-only --import "$peer_key" 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
    if [ -n "$gpg_passphrase" ]; then
        gpg --batch --yes --pinentry-mode loopback --passphrase "$gpg_passphrase" --quick-lsign-key "$peer_fpr" ||
            echo "Could not locally sign peer key now."
    else
        gpg --batch --yes --quick-lsign-key "$peer_fpr" ||
            echo "Could not locally sign peer key now."
    fi
    echo "Peer key imported."
else
    echo "Peer key not found. Run setup again later."
fi

# Configure Redis to allow external connections
redis_conf=/etc/redis/redis.conf
echo "Configuring Redis to allow external connections.."
if sudo grep -q "^bind " $redis_conf; then
    sudo sed -i 's/^bind .*/bind 0.0.0.0/' $redis_conf
else
    echo "bind 0.0.0.0" | sudo tee -a $redis_conf >/dev/null
fi

if sudo grep -q "^protected-mode " $redis_conf; then
    sudo sed -i 's/^protected-mode .*/protected-mode no/' $redis_conf
else
    echo "protected-mode no" | sudo tee -a $redis_conf >/dev/null
fi

echo "Redis configuration updated."

# Enable and start Redis server
echo "Starting Redis..."
sudo systemctl daemon-reload
sudo systemctl restart redis-server
sudo systemctl enable --now redis-server
echo "Redis service enabled."

# Verify Redis Connection to Alpha
echo "Testing connection to Alpha Redis..."

redis_host=$(jq -r .redis_host "$config_dir/settings.json")
redis_port=$(jq -r .redis_port "$config_dir/settings.json")

if redis-cli -h "$redis_host" -p "$redis_port" ping | grep -q PONG; then
    echo "Connected to Alpha Redis successfully."
else
    echo "Could not connect to Alpha Redis."
fi

# Make scripts executable
chmod +x "$HOME/beta_collect.sh" "$HOME/beta_send.sh" "$HOME/beta_alert.sh" "$HOME/beta_service.sh" "$HOME/beta_backup.sh" "$HOME/c_programs/beta_log_report.sh" "$HOME/docs/setup.sh" 2>/dev/null

echo "Beta setup completed."

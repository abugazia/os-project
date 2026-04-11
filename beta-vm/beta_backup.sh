#!/usr/bin/env bash

metrics_file="$HOME/data/metrics.json"
logs_dir="$HOME/logs"
inbox_dir="$HOME/exchange/inbox"
outbox_dir="$HOME/exchange/outbox"
backup_dir="$HOME/backup"
settings_file="$HOME/config/settings.json"

mkdir -p "$backup_dir" "$backup_dir/logs"

passphrase=$(jq -r '.backup_passphrase_env // empty' "$settings_file")
if [ -z "$passphrase" ]; then
    echo "Error: backup_passphrase_env is missing in $settings_file"
    exit 1
fi

archive_file="$backup_dir/archive.tar.gz"
backup_filename="backup_$(date -u +"%Y%m%d_%H%M%S").tar.gz.gpg"
backup_path="$backup_dir/$backup_filename"

log_files=$(find "$logs_dir" -maxdepth 1 -type f -name "*.log")
inbox_files=$(find "$inbox_dir" -maxdepth 1 -type f)

# Package metrics + logs + inbox into one archive.
tar -czf "$archive_file" "$metrics_file" $log_files $inbox_files

# Symmetric GPG encryption for backup artifact.
if gpg --batch --yes --pinentry-mode loopback --passphrase "$passphrase" --symmetric --output "$backup_path" "$archive_file"; then
    rm -f "$archive_file"
else
    rm -f "$archive_file"
    echo "Error: backup encryption failed."
    exit 1
fi

rotated_count=0
while IFS= read -r log_file; do
    [ -n "$log_file" ] || continue
    # Compress old logs, then move to backup/logs.
    gzip "$log_file"
    mv "${log_file}.gz" "$backup_dir/logs/"
    rotated_count=$((rotated_count + 1))
done < <(find "$logs_dir" -type f -name "*.log" -mtime +7)

# Delete expired backup archives.
deleted_backups=$(find "$backup_dir" -type f -name "backup_*.tar.gz.gpg" -mtime +30 -print | wc -l)
find "$backup_dir" -type f -name "backup_*.tar.gz.gpg" -mtime +30 -delete

cleaned_inbox=$(find "$inbox_dir" -type f -mtime +3 -print | wc -l)
find "$inbox_dir" -type f -mtime +3 -delete

cleaned_outbox=$(find "$outbox_dir" -type f -mtime +3 -print | wc -l)
find "$outbox_dir" -type f -mtime +3 -delete

backup_size=$(du -h "$backup_path" | cut -f1)
echo "BACKUP created $backup_path (size=$backup_size)"
echo "ROTATED $rotated_count log files to $backup_dir/logs/"
echo "CLEANED $((cleaned_inbox + cleaned_outbox)) stale exchange files"
echo "DELETED $deleted_backups backup(s) older than 30 days"

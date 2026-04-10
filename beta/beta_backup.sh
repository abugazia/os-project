metrics_file="$HOME/data/metrics.json"
logs_dir="$HOME/logs"
inbox_dir="$HOME/exchange/inbox"
outbox_dir="$HOME/exchange/outbox"
backup_dir="$HOME/backups"
settings_file="$HOME/config/settings.json"

tar -czvf archive.tar.gz ~/data/metrics.json ~/logs/*.log ~/exchange/inbox/*

passphrase=$(jq -r '.backup_passphrase_env' "$settings_file")
if [ -z "$passphrase" ]; then
    echo "Error: Backup passphrase not set in config or environment variable."
    exit 1
fi

backup_filename="backup_$(date -u +"%Y%m%d_%H%M%S").tar.gz.gpg"
gpg --batch --yes --passphrase "$passphrase" -c archive.tar.gz -o "$backup_dir/$backup_filename"
rm archive.tar.gz
echo "Backup created: $backup_dir/$backup_filename"

find "$logs_dir" -type f -name "*.log" -mtime +7 -exec gzip {} \; -exec mv {}.gz "$backup_dir/logs/" \;
find "$backup_dir" -type f -name "backup_*.tar.gz.gpg" -mtime +30 -delete
echo "Log rotation and backup cleanup completed."

find "$inbox_dir" -type f -mtime +3 -delete
find "$outbox_dir" -type f -mtime +3 -delete
echo "Old files in exchange directories cleaned up."

backup_size=$(du -h "$backup_dir/$backup_filename" | cut -f1)
rotated_count=$(find "$logs_dir" -type f -name "*.log.gz" -mtime +7 | wc -l)
deleted_backups=$(find "$backup_dir" -type f -name "backup_*.tar.gz.gpg" -mtime +30 -delete -print | wc -l)
cleaned_inbox=$(find "$inbox_dir" -type f -mtime +3 -delete -print | wc -l)
cleaned_outbox=$(find "$outbox_dir" -type f -mtime +3 -delete -print | wc -l)
echo "BACKUP created $backup_dir/$backup_filename (size=$backup_size)"
echo "ROTATED $rotated_count log files to $backup_dir/logs/"
echo "CLEANED $((cleaned_inbox + cleaned_outbox)) stale exchange files"
echo "DELETED $deleted_backups backup(s) older than 30 days"

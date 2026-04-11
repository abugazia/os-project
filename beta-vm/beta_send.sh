#!/usr/bin/env bash

config_file="$HOME/config/settings.json"

peer_hostname=$(jq -r '.peer_hostname' "$config_file")
peer_user=$(jq -r '.peer_user' "$config_file")
outbox_dir="$HOME/exchange/outbox"
inbox_dir="$HOME/exchange/inbox"
sent_log_dir="$HOME/logs/sent"
rejected_log_dir="$HOME/logs/rejected"
metrics_file="$HOME/data/metrics.json"
exchange_log="$HOME/logs/exchange.log"
peer_key_file="$HOME/keys/peer.key"
gpg_recipient="$peer_hostname"

sent_count=0
received_count=0
valid_count=0
rejected_count=0

if [ -f "$peer_key_file" ]; then
    peer_fpr=$(gpg --with-colons --import-options show-only --import "$peer_key_file" 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')
    if [ -n "$peer_fpr" ]; then
        gpg_recipient="$peer_fpr"
    fi
fi

for JSON_FILE in "$outbox_dir"/*.json; do
    [ -e "$JSON_FILE" ] || continue
    # Encrypt each outgoing snapshot for the peer.

    gpg_file="${JSON_FILE}.gpg"
    gpg --yes --batch --output "$gpg_file" --encrypt --recipient "$gpg_recipient" "$JSON_FILE"

    if scp "$gpg_file" "$peer_user@$peer_hostname:~/exchange/inbox/"; then
        ts_prefix=$(date -u +"%Y%m%d_%H%M%S")
        mv "$JSON_FILE" "$sent_log_dir/${ts_prefix}_$(basename "$JSON_FILE")"
        sent_count=$((sent_count + 1))
        echo "[$(date -u +"%Y-%m-%dT%H:%M:%SZ")] SENT $(basename "$gpg_file") to $peer_hostname" >>"$exchange_log"
    fi
done

for IN_GPG in "$inbox_dir"/*.gpg; do
    [ -e "$IN_GPG" ] || continue
    # Decrypt received payload and append to metrics.json.

    received_count=$((received_count + 1))
    decrypted_json="${IN_GPG%.gpg}.json"

    flag='valid'
    if gpg --yes --batch --output "$decrypted_json" --decrypt "$IN_GPG"; then
        tmp_metrics_file="${metrics_file}.tmp"
        if jq '. + [input]' "$metrics_file" "$decrypted_json" >"$tmp_metrics_file" && mv "$tmp_metrics_file" "$metrics_file"; then
            rm -f "$IN_GPG" "$decrypted_json"
            valid_count=$((valid_count + 1))
        else
            ts_prefix=$(date -u +"%Y%m%d_%H%M%S")
            echo "REJECTED $IN_GPG at $ts_prefix" >>"$rejected_log_dir/rejections.log"
            mv "$IN_GPG" "$rejected_log_dir/${ts_prefix}_$(basename "$IN_GPG")"
            rm -f "$decrypted_json" "$tmp_metrics_file"
            rejected_count=$((rejected_count + 1))
            flag='rejected'
        fi
    else
        ts_prefix=$(date -u +"%Y%m%d_%H%M%S")
        echo "REJECTED $IN_GPG at $ts_prefix" >>"$rejected_log_dir/rejections.log"
        mv "$IN_GPG" "$rejected_log_dir/${ts_prefix}_$(basename "$IN_GPG")"
        rm -f "$decrypted_json"
        rejected_count=$((rejected_count + 1))
        flag='rejected'
    fi
    echo "[$(date -u +"%Y-%m-%dT%H:%M:%SZ")] RECEIVED $(basename "$IN_GPG") $flag" >>"$exchange_log"
done

echo "SENT $sent_count files to $peer_hostname | RECEIVED $received_count files (valid=$valid_count rejected=$rejected_count)"

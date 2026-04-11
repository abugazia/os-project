#!/usr/bin/env bash

thresholds_file="$HOME/config/thresholds.json"
settings_file="$HOME/config/settings.json"
metrics_file="$HOME/data/metrics.json"
alerts_log="$HOME/logs/alerts.log"

cpu_warn=$(jq -r '.cpu_warn' "$thresholds_file")
cpu_crit=$(jq -r '.cpu_crit' "$thresholds_file")
mem_warn=$(jq -r '.mem_warn' "$thresholds_file")
mem_crit=$(jq -r '.mem_crit' "$thresholds_file")
disk_warn=$(jq -r '.disk_warn' "$thresholds_file")
disk_crit=$(jq -r '.disk_crit' "$thresholds_file")

interval=$(jq -r '.collect_interval_sec // 60' "$settings_file")
redis_host=$(jq -r '.redis_host // "localhost"' "$settings_file")
redis_port=$(jq -r '.redis_port // 6379' "$settings_file")

alert_seq=0

alert() {
    local hostname="$1"
    local metric="$2"
    local value="$3"
    local warn_threshold="$4"
    local crit_threshold="$5"
    local snapshot_ts="$6"

    local severity=""
    local threshold=""

    # Here, we use awk to compare the values because regular shell compariosn only works for integers. The awk statemet exit works by returning 0 (success) if the condition is true and 1 (failure) if the condition is false.
    if echo "$value $crit_threshold" | awk '{exit !($1 >= $2)}'; then
        severity="CRITICAL"
        threshold="$crit_threshold"
    elif echo "$value $warn_threshold" | awk '{exit !($1 >= $2)}'; then
        severity="WARNING"
        threshold="$warn_threshold"
    else
        return
    fi

    alert_seq=$((alert_seq + 1))
    local alert_id="ALT_$(date -u +"%Y%m%d_%H%M%S")_$(printf "%04d" "$alert_seq")"

    local alert_json=$(jq -nc \
        --arg alert_id "$alert_id" \
        --arg hostname "$hostname" \
        --arg metric "$metric" \
        --argjson value "$value" \
        --argjson threshold "$threshold" \
        --arg severity "$severity" \
        --arg timestamp "$snapshot_ts" \
        '{alert_id:$alert_id,hostname:$hostname,metric:$metric,value:$value,threshold:$threshold,severity:$severity,timestamp:$timestamp}')

    echo "$alert_json" >>"$alerts_log"
    redis-cli -h "$redis_host" -p "$redis_port" PUBLISH "vm-alerts" "$alert_json" >/dev/null
    echo "ALERT $severity $hostname $metric=$value (threshold=$threshold)"
}

while true; do
    # Too lazy to explain. Read jq manual.
    # Keep one latest snapshot per hostname.
    latest_per_host=$(jq -c 'reverse | unique_by(.hostname)' "$metrics_file")

    echo "$latest_per_host" | jq -c '.[]' | while read -r snapshot; do
        hostname=$(echo "$snapshot" | jq -r '.hostname')
        timestamp=$(echo "$snapshot" | jq -r '.timestamp')

        cpu_pct=$(echo "$snapshot" | jq -r '.cpu_pct')
        mem_pct=$(echo "$snapshot" | jq -r '.mem_pct')
        disk_pct=$(echo "$snapshot" | jq -r '.disk_pct')

        # Check each metric against warn/critical thresholds.
        alert "$hostname" "cpu_pct" "$cpu_pct" "$cpu_warn" "$cpu_crit" "$timestamp"
        alert "$hostname" "mem_pct" "$mem_pct" "$mem_warn" "$mem_crit" "$timestamp"
        alert "$hostname" "disk_pct" "$disk_pct" "$disk_warn" "$disk_crit" "$timestamp"
    done

    sleep "$interval"
done

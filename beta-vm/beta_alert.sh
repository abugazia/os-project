#!/usr/bin/env bash

settings_file="$HOME/config/settings.json"
thresholds_file="$HOME/config/thresholds.json"
metrics_file="$HOME/data/metrics.json"
peer_alerts_log="$HOME/logs/peer_alerts.log"
local_alerts_log="$HOME/logs/alerts.log"

mkdir -p "$HOME/logs"
touch "$peer_alerts_log" "$local_alerts_log"

alpha_host=$(jq -r '.redis_host // "alpha-vm"' "$settings_file")
alpha_port=$(jq -r '.redis_port // 6379' "$settings_file")
interval=$(jq -r '.collect_interval_sec // 60' "$settings_file")

cpu_warn=$(jq -r '.cpu_warn' "$thresholds_file")
cpu_crit=$(jq -r '.cpu_crit' "$thresholds_file")
mem_warn=$(jq -r '.mem_warn' "$thresholds_file")
mem_crit=$(jq -r '.mem_crit' "$thresholds_file")
disk_warn=$(jq -r '.disk_warn' "$thresholds_file")
disk_crit=$(jq -r '.disk_crit' "$thresholds_file")
local_hostname=$(hostname)

alert_seq=0

print_peer_notification() {
    local alert_json="$1"
    local severity hostname metric value threshold timestamp prefix

    severity=$(echo "$alert_json" | jq -r '.severity // "WARNING"')
    hostname=$(echo "$alert_json" | jq -r '.hostname // .target // "unknown"')
    metric=$(echo "$alert_json" | jq -r '.metric // .type // "event"')
    value=$(echo "$alert_json" | jq -r '.value // .to // "n/a"')
    threshold=$(echo "$alert_json" | jq -r '.threshold // "n/a"')
    timestamp=$(echo "$alert_json" | jq -r '.timestamp // ""')

    if [ "$severity" = "CRITICAL" ]; then
        prefix="[CRIT]"
    else
        prefix="[WARN]"
    fi

    if [ -n "$timestamp" ] && [ "$threshold" != "n/a" ]; then
        echo "$prefix $timestamp $hostname $metric=$value (threshold=$threshold)"
    elif [ -n "$timestamp" ]; then
        echo "$prefix $timestamp $hostname $metric=$value"
    else
        echo "$prefix $hostname $metric=$value"
    fi
}

subscribe_peer_alerts() {
    local backoff=2

    while true; do
        # Keep a live subscription to vm-alerts.
        redis-cli -h "$alpha_host" -p "$alpha_port" SUBSCRIBE vm-alerts 2>/dev/null | while read -r kind; do
            local channel payload alert_json

            read -r channel || break
            read -r payload || break

            if [ "$kind" != "message" ]; then
                continue
            fi

            alert_json="$payload"
            if [ -z "$alert_json" ]; then
                continue
            fi

            # Save raw channel payload and print a friendly line.
            printf "%s\n" "$alert_json" >>"$peer_alerts_log"
            print_peer_notification "$alert_json"
        done

        local now=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
        echo "$now redis_subscribe_failed host=$alpha_host port=$alpha_port retry_in=${backoff}s" >>"$local_alerts_log"
        sleep "$backoff"

        if [ "$backoff" -lt 60 ]; then
            backoff=$((backoff * 2))
            if [ "$backoff" -gt 60 ]; then
                backoff=60
            fi
        fi
    done
}

publish_local_alert() {
    local hostname="$1"
    local metric="$2"
    local value="$3"
    local warn_threshold="$4"
    local crit_threshold="$5"
    local snapshot_ts="$6"
    local severity threshold alert_id alert_json prefix

    if echo "$value $crit_threshold" | awk '{exit !($1 >= $2)}'; then
        severity="CRITICAL"
        threshold="$crit_threshold"
        prefix="[CRIT]"
    elif echo "$value $warn_threshold" | awk '{exit !($1 >= $2)}'; then
        severity="WARNING"
        threshold="$warn_threshold"
        prefix="[WARN]"
    else
        return
    fi

    alert_seq=$((alert_seq + 1))
    alert_id="ALT_$(date -u +"%Y%m%d_%H%M%S")_$(printf "%04d" "$alert_seq")"

    alert_json=$(jq -nc \
        --arg alert_id "$alert_id" \
        --arg hostname "$hostname" \
        --arg metric "$metric" \
        --argjson value "$value" \
        --argjson threshold "$threshold" \
        --arg severity "$severity" \
        --arg timestamp "$snapshot_ts" \
        '{alert_id:$alert_id,hostname:$hostname,metric:$metric,value:$value,threshold:$threshold,severity:$severity,timestamp:$timestamp}')

    echo "$alert_json" >>"$local_alerts_log"
    # Send local alert to Redis for peer visibility.
    redis-cli -h "$alpha_host" -p "$alpha_port" PUBLISH vm-alerts "$alert_json" >/dev/null 2>&1 || {
        local now
        now=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
        echo "$now redis_publish_failed metric=$metric host=$hostname" >>"$local_alerts_log"
    }
}

subscribe_peer_alerts &
subscriber_pid=$!

cleanup() {
    kill "$subscriber_pid" >/dev/null 2>&1
    exit 0
}
trap cleanup EXIT INT TERM

while true; do
    # Latest snapshot per hostname from shared metrics history.
    latest_per_host=$(jq -c 'reverse | unique_by(.hostname)' "$metrics_file")

    echo "$latest_per_host" | jq -c '.[]' | while read -r snapshot; do
        hostname=$(echo "$snapshot" | jq -r '.hostname')
        timestamp=$(echo "$snapshot" | jq -r '.timestamp')

        if [ "$hostname" != "$local_hostname" ]; then
            # Local analysis is limited to this beta host.
            continue
        fi

        cpu_pct=$(echo "$snapshot" | jq -r '.cpu_pct')
        mem_pct=$(echo "$snapshot" | jq -r '.mem_pct')
        disk_pct=$(echo "$snapshot" | jq -r '.disk_pct')

        publish_local_alert "$hostname" "cpu_pct" "$cpu_pct" "$cpu_warn" "$cpu_crit" "$timestamp"
        publish_local_alert "$hostname" "mem_pct" "$mem_pct" "$mem_warn" "$mem_crit" "$timestamp"
        publish_local_alert "$hostname" "disk_pct" "$disk_pct" "$disk_warn" "$disk_crit" "$timestamp"
    done

    sleep "$interval"
done

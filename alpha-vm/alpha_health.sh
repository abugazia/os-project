#!/usr/bin/env bash

peer_host="$1"
settings_file="$HOME/config/settings.json"
health_log="$HOME/logs/health.log"
state_file="$HOME/logs/.health_state_${peer_host}"

if [ -z "$peer_host" ]; then
    echo "Usage: $0 <peer-hostname>"
    exit 1
fi

ping_status="FAIL"
ssh_status="CLOSED"
redis_status="CLOSED"
svc_redis_status="unknown"
ssh_opts="-o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new"

redis_host=$(jq -r '.redis_host // "localhost"' "$settings_file")
redis_port=$(jq -r '.redis_port // 6379' "$settings_file")

if ping -c 1 -W 2 "$peer_host" >/dev/null 2>&1; then
    ping_status="OK"
fi

# https://stackoverflow.com/questions/4922943/test-if-remote-tcp-port-is-open-from-a-shell-script#comment84323772_14701003
if timeout 2 bash -c "</dev/tcp/$peer_host/22" >/dev/null 2>&1; then
    # TCP 22 reachable.
    ssh_status="OPEN"
fi

if timeout 2 bash -c "</dev/tcp/$peer_host/6379" >/dev/null 2>&1; then
    # TCP 6379 reachable.
    redis_status="OPEN"
fi

if [ "$ssh_status" = "OPEN" ]; then
    svc_redis_status=$(ssh $ssh_opts "$peer_host" "systemctl is-active redis-server 2>/dev/null || systemctl is-active redis 2>/dev/null" | head -n 1)
    [ -n "$svc_redis_status" ] || svc_redis_status="unknown"
fi

current_state="DOWN"
if [ "$ping_status" = "OK" ] && [ "$ssh_status" = "OPEN" ]; then
    current_state="UP"
fi

prev_state=""
if [ -f "$state_file" ]; then
    prev_state=$(cat "$state_file")
fi

echo "$current_state" >"$state_file"

timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
echo "$timestamp target=$peer_host ping=$ping_status ssh=$ssh_status redis=$redis_status svc_redis=$svc_redis_status" >>"$health_log"

if [ -n "$prev_state" ] && [ "$prev_state" != "$current_state" ]; then
    # Publish only on UP/DOWN transitions.
    alert_json=$(jq -nc \
        --arg alert_id "STATE_$(date -u +"%Y%m%d_%H%M%S")" \
        --arg target "$peer_host" \
        --arg from "$prev_state" \
        --arg to "$current_state" \
        --arg timestamp "$timestamp" \
        '{alert_id:$alert_id,type:"peer_state_change",target:$target,from:$from,to:$to,timestamp:$timestamp}')

    redis-cli -h "$redis_host" -p "$redis_port" PUBLISH "vm-alerts" "$alert_json" >/dev/null
fi

echo "target=$peer_host ping=$ping_status ssh=$ssh_status redis=$redis_status svc_redis=$svc_redis_status state=$current_state"

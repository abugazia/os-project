#!/usr/bin/env bash

action="$1"

print_usage() {
    echo "Usage: $0 {install|start|stop|status|logs}"
}

if [ -z "$action" ]; then
    print_usage
    exit 1
elif [ "$action" = "install" ]; then
    service_name="vm-monitor"
    unit_file="/etc/systemd/system/${service_name}.service"
    settings_file="$HOME/config/settings.json"
    collect_script="$HOME/beta_collect.sh"
    run_user="$(whoami)"
    interval="$(jq -r '.collect_interval_sec // 60' "$settings_file")"

    # Write systemd unit that runs collector in a loop.
    sudo tee "$unit_file" >/dev/null <<UNIT
[Unit]
Description=VM Monitoring Collection Service
After=network.target

[Service]
Type=simple
User=$run_user
WorkingDirectory=$HOME
Environment=HOME=$HOME
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/bin/bash -lc 'while true; do "$collect_script"; sleep $interval; done'
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

    sudo systemctl daemon-reload
    sudo systemctl enable "$service_name"
elif [ "$action" = "start" ]; then
    sudo systemctl start vm-monitor
    sudo systemctl is-active --quiet vm-monitor || exit 1
    echo "Started vm-monitor"
elif [ "$action" = "stop" ]; then
    sudo systemctl stop vm-monitor
    sudo systemctl is-active --quiet vm-monitor && exit 1
    echo "Stopped vm-monitor"
elif [ "$action" = "status" ]; then
    state="$(systemctl is-active vm-monitor 2>/dev/null || echo "inactive")"
    substate="$(systemctl show vm-monitor -p SubState --value 2>/dev/null)"
    pid="$(systemctl show vm-monitor -p MainPID --value 2>/dev/null)"

    uptime="n/a"
    memory="n/a"

    # If service has a real PID, compute uptime + memory.
    if [ -n "$pid" ] && [ "$pid" != "0" ] && ps -p "$pid" >/dev/null 2>&1; then
        etime="$(ps -o etime -p "$pid" | awk 'NR==2 { print $1 }')"
        if echo "$etime" | grep -q "-"; then
            # This is an amazing feature we discovered that basically removes the longest/shortest suffix/prefix matching the given regular expression. We can also use awk instead by choosing the field separator as '-'.
            days_part="${etime%%-*}"
            hms_part="${etime#*-}"
        else
            days_part="0"
            hms_part="$etime"
        fi

        colons="$(echo "$hms_part" | awk -F: '{print NF-1}')"
        if [ "$colons" -eq 2 ]; then
            hours="$(echo "$hms_part" | awk -F: '{print $1+0}')"
            mins="$(echo "$hms_part" | awk -F: '{print $2+0}')"
        else
            hours="0"
            mins="$(echo "$hms_part" | awk -F: '{print $1+0}')"
        fi
        [ -z "$hours" ] && hours="0"
        [ -z "$mins" ] && mins="0"
        uptime=""
        if [ "$days_part" != "0" ]; then
            uptime="${days_part}d"
        fi
        if [ "$hours" != "0" ]; then
            uptime="${uptime}${hours}h"
        fi
        uptime="${uptime}${mins}m"

        rss_kb="$(ps -o rss= -p "$pid")"
        if [ -n "$rss_kb" ]; then
            memory="$(awk -v kb="$rss_kb" 'BEGIN {printf "%.1fMB", kb/1024}')"
        fi
    fi

    echo "SERVICE vm-monitor"
    echo "state=$state ($substate)"
    echo "pid=${pid:-0}"
    echo "uptime=$uptime"
    echo "memory=$memory"
elif [ "$action" = "logs" ]; then
    journalctl -u vm-monitor --no-pager -n 20
else
    print_usage
    exit 1
fi

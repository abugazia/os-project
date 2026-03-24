#!/usr/bin/env bash

config_file="$HOME/config/settings.json"

if [ ! -f "$config_file" ]; then
    echo "Missing config file: $config_file"
    exit 1
fi

# Read peer hostname and paths from config/settings.json
peer_hostname=$(jq -r '.peer_hostname' "$config_file")
data_dir=$(jq -r '.data_dir' "$config_file")
log_dir=$(jq -r '.log_dir' "$config_file")
data_dir="${data_dir/#\~/$HOME}"
log_dir="${log_dir/#\~/$HOME}"

# Collect metrics
# -F in awk sets the field separator, in this case to ', '. The first awk command extracts the idle CPU percentage from the output of top, and the second awk command calculates the used CPU percentage by subtracting the idle percentage from 100.
cpu_pct=$(top -bn1 | awk -F', ' '/Cpu\(s\)/ { print $4 }' | awk '{ print 100 - $1 }')
mem_pct=$(free | awk '/Mem:/ {printf "%.1f", $3/$2 * 100}')
# NR is the current record number in awk (remember that awk is stream based), so NR==2 means we want to process the second line of the output from df, which contains the disk usage information for '/'. The tr -d '%' command is used to remove the percentage sign from the output, because we want only the numeric value so that we can substract.
disk_pct=$(df -h / | awk 'NR==2 { print $5 }' | tr -d '%')
# We need for 1 minute so we pick the first field.
load_avg=$(awk '{print $1}' /proc/loadavg)
# NR is the current record number in awk, so we skip the first line and print only the second one which contains the command name. For a quick overview of awk, read this:
# https://www.geeksforgeeks.org/linux-unix/awk-command-unixlinux-examples/.
top_procs=$(ps -eo %cpu,comm --sort=-%cpu | awk 'NR>1 && NR<=6 {print $2}' | jq -R . | jq -s .)

# Snapshot metadata
snapshot_timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
file_timestamp=$(date -u +"%Y%m%d_%H%M%S")
hostname_value=$(hostname)

metrics_file="$data_dir/metrics.json"
outbox_dir="$HOME/exchange/outbox"
snapshot_file="$outbox_dir/snapshot_${file_timestamp}.json"
# length in jq returns the number of elements in the array, so by adding 1 we get the next ID for the new snapshot. This assumes that the metrics.json file is an array of snapshot objects.
snapshot_id=$(jq 'length + 1' "$metrics_file")

# Notice here that we use --argjson for numeric values and --arg for string values when constructing the JSON object with jq. This ensures that the types are preserved correctly in the resulting JSON. If we used --arg for numeric values, they would be treated as strings in the JSON output, which could cause issues when processing the data later on.
snapshot_json=$(jq -n \
    --argjson id "$snapshot_id" \
    --arg timestamp "$snapshot_timestamp" \
    --arg hostname "$hostname_value" \
    --argjson cpu_pct "$cpu_pct" \
    --argjson mem_pct "$mem_pct" \
    --argjson disk_pct "$disk_pct" \
    --arg load_avg "$load_avg" \
    --argjson top_procs "$top_procs" \
    '{
        id: $id,
        timestamp: $timestamp,
        hostname: $hostname,
        cpu_pct: $cpu_pct,
        mem_pct: $mem_pct,
        disk_pct: $disk_pct,
        load_avg: $load_avg,
        top_procs: $top_procs
    }')

# Because jq doesn't support in-place editing like sed with its -i option, we write to a temporary file and then move it back to the original file.
jq --argjson snapshot "$snapshot_json" '. + [$snapshot]' "$metrics_file" >"${metrics_file}.tmp" && mv "${metrics_file}.tmp" "$metrics_file"

echo "$snapshot_json" >"$snapshot_file"

# basename is used to extract just the filename from the full path.
echo "COLLECTED $(basename "$snapshot_file") (cpu=$cpu_pct% mem=$mem_pct% disk=$disk_pct%)"

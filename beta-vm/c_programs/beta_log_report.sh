#!/usr/bin/env bash

c_prog_dir="$HOME/c_programs"
log_dir="$HOME/logs"
summary_log="$log_dir/log_summary.log"
source_file="$c_prog_dir/log_report.c"
binary_file="$c_prog_dir/log_report"

if [ ! -x "$binary_file" ] || [ "$source_file" -nt "$binary_file" ]; then
    # Build only when binary is missing or source changed.
    make -C "$c_prog_dir" build
fi

# Gather all current .log files for the C reporter.
log_files=$(find "$log_dir" -name "*.log" -type f | tr '\n' ' ')

if [ -z "$log_files" ]; then
    echo "No .log files found in $log_dir"
    exit 0
fi

report_output=$("$binary_file" $log_files)
timestamp_utc=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# Append one timestamped report block.
echo "[$timestamp_utc]" >>"$summary_log"
echo "$report_output" >>"$summary_log"
echo "" >>"$summary_log"

echo "$report_output"
echo "Summary appended to $summary_log"

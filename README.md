# OS Project (CMPS 405) — Current Repo Guide

This README reflects the **current scripts and structure in this repository**.

## Repository Structure

- `alpha/`
  - `alpha_collect.sh`
  - `alpha_send.sh`
  - `alpha_analyze.sh`
  - `alpha_health.sh`
  - `docs/setup.sh`
- `beta/`
  - `beta_collect.sh`
  - `beta_send.sh`
  - `beta_alert.sh`
  - `beta_service.sh`
  - `beta_backup.sh`
  - `c_programs/`
    - `log_report.c`
    - `beta_log_report.sh`
    - `Makefile`
  - `docs/setup.sh`
- `OS_Project_Spring_2026.pdf`

## Note
The username and hostname used in setup.sh are different from the ones in the project document to have simpler names as following:

**peer_user**: qustudent -> ubuntu

**peer_hostname**: {alpha|beta}-vm -> {alpha|beta}

## Setup Scripts

Run on each VM:

- Alpha: `alpha/docs/setup.sh`
- Beta: `beta/docs/setup.sh`

These scripts currently handle package install, directory/config creation, SSH key setup, GPG key exchange, and Redis service setup.

GPG signing and backup now use `backup_passphrase_env` from `~/config/settings.json`
(default value set by setup is `123`).

### Initial bootstrap order (important)

During setup, each script prints a highlighted message right before `ssh-copy-id`
to help with switching between Alpha/Beta terminals during first-time bootstrap as follows:
"Now go to Beta/Alpha VM. When ready, come back and enter the password prompt below."

For first-time SSH + GPG exchange, run setup scripts **4 times total**:
1. Run Alpha setup until you reach the "ubuntu@beta's password:" password prompt.
2. Run Beta Setup until you reach the "ubuntu@alpha's password:" password prompt.
3. Go back to Alpha setup and type the password to continue finishing the setup.
4. Go back to Beta setup and type the password to continue finishing the setup. 

These extra steps are needed because each side needs the other side's keys to exist first.

## Reset and Rerun From Scratch

If you want to wipe setup/runtime state and rerun everything:

```bash
# On Alpha VM
./reset_env.sh alpha --yes

# On Beta VM
./reset_env.sh beta --yes
```

Note: reset now **removes** the project directories entirely; setup recreates them.
`~/c_programs` is kept.

Optional (also remove generated SSH keypair):

```bash
./reset_env.sh alpha --yes --purge-ssh
./reset_env.sh beta --yes --purge-ssh
```

Then rerun setup in order:

1. Alpha setup
2. Beta setup
3. Alpha setup again
4. Beta setup again

## Alpha Scripts

- `alpha_collect.sh`
  - Reads config from `~/config/settings.json`
  - Collects CPU/mem/disk/load/top-procs
  - Appends snapshot to `~/data/metrics.json`
  - Writes snapshot file to `~/exchange/outbox/`

- `alpha_send.sh`
  - Encrypts outbox JSON files with peer public key
  - Sends `.gpg` files to peer inbox via SCP
  - Moves sent originals to `~/logs/sent/`
  - Decrypts incoming `.gpg` from `~/exchange/inbox/`
  - Appends valid snapshots to `~/data/metrics.json`
  - Moves failed decrypt files to `~/logs/rejected/`

- `alpha_analyze.sh`
  - Reads thresholds from `~/config/thresholds.json`
  - Runs in loop using `collect_interval_sec` (default 60)
  - Evaluates latest-per-host metrics from `~/data/metrics.json`
  - Writes alert JSON lines to `~/logs/alerts.log`
  - Publishes alerts to Redis channel `vm-alerts`

- `alpha_health.sh`
  - Input: peer hostname argument
  - Checks ping, TCP 22, TCP 6379
  - Attempts SSH service check (`systemctl is-active redis-server` with `redis` fallback)
  - Appends structured health line to `~/logs/health.log`
  - Publishes UP/DOWN state-change alerts to `vm-alerts`

## Beta Scripts

- `beta_collect.sh`
  - Collects local metrics and appends snapshots (same style as alpha collector)

- `beta_send.sh`
  - Same encrypted exchange flow as alpha send
  - Also logs transactions to `~/logs/exchange.log`

- `beta_alert.sh`
  - Subscribes to Alpha Redis `vm-alerts`
  - Logs received channel alert JSON lines to `~/logs/peer_alerts.log`
  - Prints `[WARN]` / `[CRIT]` notifications
  - Runs local threshold analysis for **Beta host only** and publishes local alerts back to `vm-alerts`
  - Writes local alerts and subscribe/publish failure retries to `~/logs/alerts.log`
  - Retries Redis subscribe with exponential backoff (2s, 4s, 8s... max 60s)

- `beta_service.sh`
  - Input arg actions: `install | start | stop | status | logs`
  - `install`: writes `/etc/systemd/system/vm-monitor.service`, reloads daemon, enables service
  - `start`: starts `vm-monitor` and confirms
  - `stop`: stops `vm-monitor` and confirms
  - `status`: prints structured summary (state, pid, uptime, memory)
  - `logs`: shows last 20 journal entries for `vm-monitor`

- `beta_backup.sh`
  - Creates encrypted backup archives in `~/backup/`
  - Rotates old log files to `~/backup/logs/`
  - Cleans stale exchange files and prunes old backup archives

## Beta C Program (IPC)

- `beta/c_programs/log_report.c`
  - Uses `fork()`, shared `pipe()`, and `wait()` to summarize multiple log files
  - Reports per-file line counts, WARNING/CRITICAL counts, and last timestamp
- `beta/c_programs/beta_log_report.sh`
  - Builds when needed, discovers `~/logs/*.log`, runs `log_report`, appends output to `~/logs/log_summary.log`
- `beta/c_programs/Makefile`
  - Targets: `build`, `run`, `clean`

## Notes

- This README describes the scripts as they exist **now** in this repo.
- If script behavior changes, update this README in the same commit.

## Quick run commands

From repo root:

```bash
# Alpha side
./alpha/alpha_collect.sh
./alpha/alpha_send.sh
./alpha/alpha_analyze.sh
./alpha/alpha_health.sh beta

# Beta side
./beta/beta_collect.sh
./beta/beta_send.sh
./beta/beta_alert.sh
./beta/beta_backup.sh
./beta/beta_service.sh install
./beta/beta_service.sh start
./beta/beta_service.sh status
./beta/beta_service.sh logs
./beta/beta_service.sh stop

# Beta C program
make -C ./beta/c_programs run
```

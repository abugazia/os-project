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
`setup.sh` now matches the project naming:

**peer_user**: `qustudent`

**peer_hostname**: `alpha-vm` / `beta-vm`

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

For first-time SSH + GPG exchange, do the following:
1. Run Alpha setup until you reach the "qustudent@beta-vm's password:" password prompt.
2. Run Beta Setup until you reach the "qustudent@alpha-vm's password:" password prompt.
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
./alpha/alpha_health.sh beta-vm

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

## End-to-End Test & Demo Guide (Detailed)

This section is a full validation walkthrough for final demo day.

Use two terminals (or two SSH sessions):

- **Terminal A** on `alpha-vm`
- **Terminal B** on `beta-vm`

All commands below assume repository path `~/os-project`.

---

### 1) Pre-check VM identity and networking

On **alpha-vm**:

```bash
hostname
whoami
ip -4 addr show | grep "inet "
```

On **beta-vm**:

```bash
hostname
whoami
ip -4 addr show | grep "inet "
```

Expected:

- hostnames are `alpha-vm` and `beta-vm`
- username is `qustudent` (or your chosen project user)
- each VM has reachable LAN IP

Optional connectivity test:

```bash
# From alpha-vm
ping -c 2 beta-vm

# From beta-vm
ping -c 2 alpha-vm
```

---

### 2) Clean reset (both VMs)

On **alpha-vm**:

```bash
cd ~/os-project
./reset_env.sh alpha --yes --purge-ssh
```

On **beta-vm**:

```bash
cd ~/os-project
./reset_env.sh beta --yes --purge-ssh
```

What this validates:

- project state is reproducible from scratch
- old keys/known_hosts/project data are removed
- services return to baseline

---

### 3) First-time bootstrap order (interactive handoff flow)

Run setup scripts in this practical sequence:

1. Start `alpha/docs/setup.sh` on **alpha-vm**
2. When it reaches SSH password prompt guidance, switch to **beta-vm**
3. Start `beta/docs/setup.sh`
4. When beta reaches its SSH password prompt guidance, switch back and continue
5. Complete both scripts
6. Run each script one more time to ensure both sides have exchanged/imported keys

Commands:

```bash
# alpha-vm
cd ~/os-project
./alpha/docs/setup.sh

# beta-vm
cd ~/os-project
./beta/docs/setup.sh

# alpha-vm (2nd pass)
./alpha/docs/setup.sh

# beta-vm (2nd pass)
./beta/docs/setup.sh
```

---

### 4) Verify config and core files

On both VMs:

```bash
jq . ~/config/settings.json
jq . ~/config/thresholds.json
ls -lah ~/keys
ls -lah ~/exchange/inbox ~/exchange/outbox
ls -lah ~/logs
```

Check:

- `peer_hostname` and `peer_user` values are correct
- keys exist (`public.key`, `peer.key`)
- logs/exchange directories exist

---

### 5) Redis verification

On **alpha-vm** (server side):

```bash
redis-cli ping
sudo systemctl status redis-server --no-pager
```

On **beta-vm** (client + local service check):

```bash
redis-cli -h alpha-vm -p 6379 ping
sudo systemctl status redis-server --no-pager
```

Expected:

- remote ping to alpha-vm returns `PONG`
- local redis service active on each VM (depending on your setup intent)

---

### 6) Metrics generation + encrypted exchange

On **alpha-vm**:

```bash
./alpha/alpha_collect.sh
ls -lah ~/exchange/outbox
./alpha/alpha_send.sh
```

On **beta-vm** (before processing inbox):

```bash
ls -lah ~/exchange/inbox
```

Then process on beta:

```bash
./beta/beta_send.sh
ls -lah ~/exchange/inbox
tail -n 20 ~/logs/exchange.log
```

What this validates:

- outbox creation
- GPG encryption + SCP transfer
- inbox consumption/decryption
- metrics append behavior

---

### 7) Alerting pipeline (Redis channel + local analysis)

On **beta-vm** (leave running):

```bash
./beta/beta_alert.sh
```

On **alpha-vm** (trigger producer):

```bash
./alpha/alpha_analyze.sh
```

Observe:

- stdout on beta with `[WARN]` / `[CRIT]`
- `~/logs/peer_alerts.log` (channel-received alerts)
- `~/logs/alerts.log` (beta local alerts + retry/publish failure entries)

Useful tails:

```bash
# beta-vm
tail -n 30 ~/logs/peer_alerts.log
tail -n 30 ~/logs/alerts.log
```

---

### 8) Health monitor test

On **alpha-vm**:

```bash
./alpha/alpha_health.sh beta-vm
tail -n 10 ~/logs/health.log
```

Expected fields include:

- `ping=...`
- `ssh=...`
- `redis=...`
- `svc_redis=...`
- state transitions published to `vm-alerts` when DOWN/UP changes happen

---

### 9) Controlled threshold test (disk pressure using `df` + `fallocate`)

This is useful to *force* disk threshold alerts for demo.

#### 9.1 Check current disk usage

On target VM (alpha or beta):

```bash
df -h /
df -P / | awk 'NR==2 {print "Used%=" $5}'
```

#### 9.2 See current configured thresholds

```bash
jq . ~/config/thresholds.json
```

If disk warning is `80` and critical is `95`, you can either:

- temporarily lower threshold for demo, or
- actually consume disk space until usage crosses threshold

#### 9.3 Create a large file to increase root usage

```bash
# Create a 2G file (adjust size as needed)
fallocate -l 2G ~/data/demo_disk_fill.bin

# Re-check usage
df -h /
df -P / | awk 'NR==2 {print "Used%=" $5}'
```

If still below target, increase:

```bash
fallocate -l 4G ~/data/demo_disk_fill.bin
df -h /
```

#### 9.4 Trigger analyzer again

```bash
# alpha-vm
./alpha/alpha_collect.sh
./alpha/alpha_analyze.sh
```

Then inspect alerts:

```bash
tail -n 20 ~/logs/alerts.log
```

#### 9.5 Cleanup after demo (important)

```bash
rm -f ~/data/demo_disk_fill.bin
sync
df -h /
```

---

### 10) Beta backup script validation

On **beta-vm**:

```bash
./beta/beta_backup.sh
ls -lah ~/backup
ls -lah ~/backup/logs
```

Verify:

- `backup_*.tar.gz.gpg` exists
- output includes ROTATED/CLEANED/DELETED counts

---

### 11) C IPC program validation (`fork` + `pipe` + `wait`)

On **beta-vm**:

```bash
cd ~/c_programs
make clean
make build
make run
```

Expected output includes:

- `LOG SUMMARY REPORT`
- per-file rows
- `TOTAL` row
- `CHILDREN: forked=... exited_ok=... exited_err=...`

Also verify wrapper logging:

```bash
tail -n 40 ~/logs/log_summary.log
```

---

### 12) Service manager script validation

On **beta-vm**:

```bash
./beta/beta_service.sh install
./beta/beta_service.sh start
./beta/beta_service.sh status
./beta/beta_service.sh logs
./beta/beta_service.sh stop
```

---

### 13) Final demo-ready checklist

Before recording/presenting:

- [ ] setup rerun passes cleanly
- [ ] Redis reachable from beta to alpha
- [ ] encrypted exchange works both ways
- [ ] beta alert subscriber prints severity notifications
- [ ] peer/local alert logs contain expected categories
- [ ] health check lines written with full status fields
- [ ] backup creates encrypted archive + summary
- [ ] C wrapper + program produce combined report + child exit summary

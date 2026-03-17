# CMPS 405 — Operating Systems Lab Project Guide

**Secure Peer-to-Peer Linux VM Monitoring & Incident Response System**
Ubuntu Server 22.04 | Alpha VM + Beta VM

This document provides a **complete implementation guide** for the CMPS 405 PBL project, including:

- Environment setup
- Full architecture explanation
- Script implementations
- Redis alert system
- Systemd monitoring service
- Backup automation
- C program with fork/pipe IPC
- Makefile build system
- Networking concepts relevant to the project
- Demo preparation checklist

---

# 1. System Architecture

```mermaid
flowchart LR

A[Alpha VM<br>Redis Server + Analyzer]
B[Beta VM<br>Monitoring Client]

A -->|Encrypted Snapshots (GPG + SCP)| B
B -->|Encrypted Snapshots (GPG + SCP)| A

A -->|Publish Alerts| R[Redis Channel vm-alerts]
R -->|Subscribe| B

A -->|Store Metrics| M1[(metrics.json)]
B -->|Store Metrics| M2[(metrics.json)]

B -->|Fork-per-file| C[C Program<br>log_report]

C -->|Log Summary| L[(log_summary.log)]
```

### Alpha VM

Responsibilities:

- Collect metrics
- Store metrics
- Analyze thresholds
- Run Redis server
- Publish alerts
- Monitor peer health

### Beta VM

Responsibilities:

- Collect metrics
- Exchange snapshots
- Subscribe to Redis alerts
- Run monitoring daemon
- Perform encrypted backups
- Run log analysis C program

---

# 2. Virtual Machine Setup

Install **Ubuntu Server 22.04 LTS**.

| VM    | Hostname | RAM | CPU |
| ----- | -------- | --- | --- |
| Alpha | alpha-vm | 4GB | 4   |
| Beta  | beta-vm  | 2GB | 2   |

Set hostname.

Alpha:

```bash
sudo hostnamectl set-hostname alpha-vm
```

Beta:

```bash
sudo hostnamectl set-hostname beta-vm
```

Networking concept:

Equivalent Cisco command:

```
Router(config)# hostname alpha-vm
```

Reference
[https://linux.die.net/man/1/hostnamectl](https://linux.die.net/man/1/hostnamectl)

---

# 3. Install Required Packages

Update system:

```bash
sudo apt update && sudo apt upgrade -y
```

Alpha:

```bash
sudo apt install redis-server jq gnupg netcat-openbsd build-essential -y
```

Beta:

```bash
sudo apt install redis-tools jq gnupg netcat-openbsd build-essential -y
```

### Why these packages are required

| Package         | Purpose              |
| --------------- | -------------------- |
| redis-server    | Alert message broker |
| redis-tools     | Redis client         |
| jq              | JSON parsing         |
| gnupg           | Encryption           |
| netcat-openbsd  | TCP port testing     |
| build-essential | Compile C program    |

Networking analogy:

`netcat` behaves like:

```
telnet host port
```

Reference
[https://redis.io/docs/](https://redis.io/docs/)
[https://stedolan.github.io/jq/](https://stedolan.github.io/jq/)

---

# 4. Enable Redis (Alpha)

```bash
sudo systemctl enable redis-server
sudo systemctl start redis-server
```

Test Redis:

```bash
redis-cli ping
```

Expected:

```
PONG
```

Concept: **publish-subscribe messaging**

Reference
[https://redis.io/docs/interact/pubsub/](https://redis.io/docs/interact/pubsub/)

---

# 5. SSH Key Authentication

Generate key:

```bash
ssh-keygen
```

Copy to peer:

```bash
ssh-copy-id user@beta-vm
ssh-copy-id user@alpha-vm
```

Test:

```bash
ssh beta-vm
```

Concept:

SSH uses **public key cryptography**.

Reference
[https://www.ssh.com/academy/ssh/keygen](https://www.ssh.com/academy/ssh/keygen)

---

# 6. Directory Structure

Run on both VMs:

```bash
mkdir -p ~/data
mkdir -p ~/exchange/inbox
mkdir -p ~/exchange/outbox
mkdir -p ~/logs/sent
mkdir -p ~/logs/rejected
mkdir -p ~/backup/logs
```

Initialize database:

```bash
echo "[]" > ~/data/metrics.json
```

Reference
[https://stedolan.github.io/jq/manual/](https://stedolan.github.io/jq/manual/)

---

# 7. Configuration Files

Create directory:

```bash
mkdir config
```

## settings.json

```json
{
  "peer_hostname": "beta-vm",
  "peer_user": "user",
  "ssh_key": "~/.ssh/id_rsa",
  "collect_interval_sec": 60,
  "exchange_interval_sec": 300,
  "data_dir": "~/data",
  "log_dir": "~/logs",
  "redis_host": "alpha-vm",
  "redis_port": 6379,
  "backup_passphrase_env": "VM_BACKUP_KEY"
}
```

## thresholds.json

```json
{
  "cpu_warn": 70,
  "cpu_crit": 90,
  "mem_warn": 75,
  "mem_crit": 90,
  "disk_warn": 80,
  "disk_crit": 95
}
```

Concept: **separating configuration from code**

Reference
[https://12factor.net/config](https://12factor.net/config)

---

# 8. GPG Encryption Setup

Generate key:

```bash
gpg --quick-gen-key alpha-vm-key
```

Export key:

```bash
gpg --export -a > public.key
```

Send to peer:

```bash
scp public.key beta-vm:
```

Import:

```bash
gpg --import public.key
```

Reference
[https://gnupg.org/documentation/](https://gnupg.org/documentation/)

---

# 9. Setup Script (Alpha)

`docs/setup.sh`

```bash
#!/bin/bash

set -e

echo "Installing packages..."
sudo apt update
sudo apt install redis-server jq gnupg netcat-openbsd build-essential -y

echo "Creating directories..."
mkdir -p ~/data ~/exchange/inbox ~/exchange/outbox ~/logs/sent ~/logs/rejected ~/backup/logs

echo "Initializing metrics database..."
echo "[]" > ~/data/metrics.json

echo "Generating GPG key if missing..."
if ! gpg --list-keys >/dev/null 2>&1; then
gpg --batch --passphrase '' --quick-gen-key alpha-vm-key default default never
fi

echo "Setting permissions..."
chmod +x *.sh

echo "Configuring Redis..."
sudo systemctl enable redis-server
sudo systemctl start redis-server

redis-cli ping
```

---

# 10. Setup Script (Beta)

`docs/setup.sh`

```bash
#!/bin/bash

set -e

sudo apt update
sudo apt install redis-tools jq gnupg netcat-openbsd build-essential -y

mkdir -p ~/data ~/exchange/inbox ~/exchange/outbox ~/logs/sent ~/logs/rejected ~/backup/logs

echo "[]" > ~/data/metrics.json

if ! gpg --list-keys >/dev/null 2>&1; then
gpg --batch --passphrase '' --quick-gen-key beta-vm-key default default never
fi

chmod +x *.sh

echo "Creating monitoring service..."

jq -rn \
  --arg user "$(whoami)" \
  --arg dir "$(pwd)" \
  --arg exec "$(pwd)/beta_collect.sh" \
  '"[Unit]\nDescription=VM Monitoring Service\nAfter=network.target\n\n[Service]\nType=simple\nUser=\($user)\nWorkingDirectory=\($dir)\nExecStart=\($exec)\nRestart=on-failure\nRestartSec=10\n\n[Install]\nWantedBy=multi-user.target"' \
  > /tmp/vm-monitor.service
sudo mv /tmp/vm-monitor.service /etc/systemd/system/vm-monitor.service

sudo systemctl daemon-reload
sudo systemctl enable vm-monitor

echo "Testing Redis connection..."

redis-cli -h alpha-vm ping
```

---

# 11. alpha_collect.sh

```bash
#!/bin/bash

timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
hostname=$(hostname)

cpu=$(top -bn1 | grep "Cpu(s)" | awk '{print $2+$4}')
mem=$(free | awk '/Mem:/ {printf "%.2f",$3/$2*100}')
disk=$(df / | awk 'NR==2 {print $5}' | sed 's/%//')
load=$(uptime | awk -F'load average:' '{print $2}' | cut -d',' -f1)

procs=$(ps -eo comm,%cpu --sort=-%cpu | head -6 | tail -5 | awk '{print $1}' | jq -R . | jq -s .)

id=$(jq length ~/data/metrics.json)

snapshot=$(jq -n \
--arg id "$id" \
--arg ts "$timestamp" \
--arg host "$hostname" \
--arg cpu "$cpu" \
--arg mem "$mem" \
--arg disk "$disk" \
--arg load "$load" \
--argjson procs "$procs" \
'{id:($id|tonumber),timestamp:$ts,hostname:$host,cpu_pct:($cpu|tonumber),mem_pct:($mem|tonumber),disk_pct:($disk|tonumber),load_avg:$load,top_procs:$procs}')

echo $snapshot | jq '.'

jq ". += [$snapshot]" ~/data/metrics.json > tmp && mv tmp ~/data/metrics.json

file=~/exchange/outbox/snapshot_$(date +%Y%m%d_%H%M%S).json
echo $snapshot > $file

echo "COLLECTED $(basename $file)"
```

---

# 12. alpha_send.sh

```bash
#!/bin/bash

peer=$(jq -r '.peer_hostname' config/settings.json)
user=$(jq -r '.peer_user' config/settings.json)

sent=0
recv=0
valid=0
rej=0

for f in ~/exchange/outbox/*.json; do

gpg -e -r $peer $f

scp $f.gpg $user@$peer:~/exchange/inbox/

mv $f ~/logs/sent/

((sent++))

done

for f in ~/exchange/inbox/*.gpg; do

if gpg -d $f > tmp.json; then

jq '. += [input]' ~/data/metrics.json tmp.json > new.json
mv new.json ~/data/metrics.json

((valid++))

else

mv $f ~/logs/rejected/
((rej++))

fi

((recv++))

done

echo "SENT $sent | RECEIVED $recv (valid=$valid rejected=$rej)"
```

---

# 13. C Program (log_report.c)

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>

#define BUF 256

int main(int argc, char *argv[]) {

int pipefd[2];
pipe(pipefd);

for(int i=1;i<argc;i++){

pid_t pid=fork();

if(pid==0){

close(pipefd[0]);

FILE *f=fopen(argv[i],"r");

if(!f) exit(1);

char line[BUF];
int lines=0,w=0,c=0;
char last[64]="";

while(fgets(line,sizeof(line),f)){

lines++;

if(strstr(line,"WARNING")) w++;
if(strstr(line,"CRITICAL")) c++;

strncpy(last,line,63);

}

char out[BUF];

sprintf(out,"%s|%d|%d|%d|%s",argv[i],lines,w,c,last);

write(pipefd[1],out,strlen(out)+1);

fclose(f);

exit(0);

}

}

close(pipefd[1]);

char buf[BUF];

while(read(pipefd[0],buf,sizeof(buf))>0)
printf("%s\n",buf);

for(int i=1;i<argc;i++) wait(NULL);

}
```

---

# 14. Makefile

```make
CC=gcc
CFLAGS=-Wall -Wextra
TARGET=log_report

build:
	$(CC) $(CFLAGS) -o $(TARGET) $(TARGET).c

run: build
	./beta_log_report.sh

clean:
	rm -f $(TARGET)

.PHONY: build run clean
```

---

# 15. Demo Checklist

Before the demo verify:

Redis running:

```
systemctl status redis-server
```

Monitoring service:

```
systemctl status vm-monitor
```

Alert system:

```
redis-cli SUBSCRIBE vm-alerts
```

Test C program:

```
make run
```

Test snapshot exchange:

```
./alpha_send.sh
```

---

# 16. Recommended Implementation Order

1. Setup VMs
2. SSH configuration
3. Package installation
4. Directory structure
5. Redis server
6. GPG encryption
7. Metric collector scripts
8. Snapshot exchange
9. Threshold analyzer
10. Redis alerts
11. systemd monitoring service
12. Backup automation
13. C program
14. Makefile
15. Demo testing
# 증거 자료

수집 시각: 2027-01-01 18:59:25

## 0. 리눅스 환경

```console
$ grep PRETTY_NAME /etc/os-release
PRETTY_NAME="Ubuntu 22.04.5 LTS"
```

```console
$ uname -a
Linux codyssey 7.2.9-orbstack-00391-g2b298d05fbd4 #1 SMP PREEMPT Mon Oct 12 05:39:36 UTC 2026 aarch64 aarch64 aarch64 GNU/Linux
```

```console
$ hostname; ps -p 1 -o comm=
codyssey
systemd
```

## 1. SSH

```console
$ sshd -T | grep -E '^(port|permitrootlogin) '
port 20022
permitrootlogin no
```

```console
$ ss -tulnp | grep sshd
tcp   LISTEN 0      128                 0.0.0.0:20022      0.0.0.0:*    users:(("sshd",pid=3930,fd=3))           
tcp   LISTEN 0      128                    [::]:20022         [::]:*    users:(("sshd",pid=3930,fd=4))           
```

## 2. 방화벽

```console
$ ufw status verbose
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
20022/tcp                  ALLOW IN    Anywhere                  
15034/tcp                  ALLOW IN    Anywhere                  
20022/tcp (v6)             ALLOW IN    Anywhere (v6)             
15034/tcp (v6)             ALLOW IN    Anywhere (v6)             

```

## 3. 계정과 그룹

```console
$ id agent-admin; id agent-dev; id agent-test
uid=1000(agent-admin) gid=1002(agent-admin) groups=1002(agent-admin),1000(agent-common),1001(agent-core)
uid=1001(agent-dev) gid=1003(agent-dev) groups=1003(agent-dev),1000(agent-common),1001(agent-core)
uid=1002(agent-test) gid=1004(agent-test) groups=1004(agent-test),1000(agent-common)
```

## 4. 디렉토리와 권한

```console
$ ls -ld /home/agent-admin/agent-app /home/agent-admin/agent-app/upload_files /home/agent-admin/agent-app/api_keys /home/agent-admin/agent-app/bin /var/log/agent-app
drwxr-x---  1 agent-admin agent-common  64 Jan  1 18:23 /home/agent-admin/agent-app
drwxrws---+ 1 agent-admin agent-core    44 Jan  1 18:27 /home/agent-admin/agent-app/api_keys
drwxr-x---  1 agent-dev   agent-core    20 Jan  1 18:59 /home/agent-admin/agent-app/bin
drwxrws---+ 1 agent-admin agent-common   0 Jan  1 18:19 /home/agent-admin/agent-app/upload_files
drwxrws---+ 1 agent-admin agent-core   102 Jan  1 18:42 /var/log/agent-app
```

```console
$ ls -l /home/agent-admin/agent-app/bin
total 8
-rwxr-x--- 1 agent-dev agent-core 4437 Jan  1 18:40 monitor.sh
```

```console
$ getfacl -p /home/agent-admin /home/agent-admin/agent-app/upload_files /home/agent-admin/agent-app/api_keys /var/log/agent-app
# file: /home/agent-admin
# owner: agent-admin
# group: agent-admin
user::rwx
group::r-x
group:agent-common:--x
mask::r-x
other::---

# file: /home/agent-admin/agent-app/upload_files
# owner: agent-admin
# group: agent-common
# flags: -s-
user::rwx
group::rwx
other::---
default:user::rwx
default:group::rwx
default:other::---

# file: /home/agent-admin/agent-app/api_keys
# owner: agent-admin
# group: agent-core
# flags: -s-
user::rwx
group::rwx
other::---
default:user::rwx
default:group::rwx
default:other::---

# file: /var/log/agent-app
# owner: agent-admin
# group: agent-core
# flags: -s-
user::rwx
group::rwx
other::---
default:user::rwx
default:group::rwx
default:other::---

```

agent-test는 upload_files에 쓸 수 있고, api_keys와 로그는 볼 수 없어야 한다.

```console
$ sudo -u agent-test sh -c 'touch /home/agent-admin/agent-app/upload_files/acl-test && echo upload_files: OK && rm /home/agent-admin/agent-app/upload_files/acl-test'
upload_files: OK
```

```console
$ sudo -u agent-test ls /home/agent-admin/agent-app/api_keys
ls: cannot open directory '/home/agent-admin/agent-app/api_keys': Permission denied
```

```console
$ sudo -u agent-test ls /var/log/agent-app
ls: cannot open directory '/var/log/agent-app': Permission denied
```

## 5. 앱 환경과 LISTEN

```console
$ sudo -iu agent-admin env | grep AGENT_
AGENT_UPLOAD_DIR=/home/agent-admin/agent-app/upload_files
AGENT_PORT=15034
AGENT_KEY_PATH=/home/agent-admin/agent-app/api_keys
AGENT_HOME=/home/agent-admin/agent-app
AGENT_LOG_DIR=/var/log/agent-app
```

```console
$ ls -l /home/agent-admin/agent-app/api_keys
total 8
-rw-rw---- 1 agent-admin agent-core 19 Jan  1 18:27 secret.key
-rw-rw---- 1 agent-admin agent-core 19 Jan  1 18:21 t_secret.key
```

```console
$ ss -tlnp | grep ':15034'
LISTEN 0      1            0.0.0.0:15034      0.0.0.0:*    users:(("agent-app",pid=4478,fd=4))
```

## 6. monitor.sh

```console
$ sudo -u agent-admin /home/agent-admin/agent-app/bin/monitor.sh
====== SYSTEM MONITOR RESULT ======

[HEALTH CHECK]
Checking process 'agent-app'... [OK] (PID: 4478)
Checking port 15034... [OK]
Checking firewall (ufw)... [OK]

[RESOURCE MONITORING]
CPU Usage : 0.6%
MEM Usage : 12.0%
DISK Used : 52%

[WARNING] MEM threshold exceeded (12.0% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
```

## 7. cron 자동 실행

```console
$ crontab -l -u agent-admin
* * * * * /home/agent-admin/agent-app/bin/monitor.sh > /dev/null 2>> /var/log/agent-app/cron-error.log
```

```console
$ wc -l /var/log/agent-app/monitor.log; date; sleep 65; date; wc -l /var/log/agent-app/monitor.log
20 /var/log/agent-app/monitor.log
Fri Jan  1 18:59:27 KST 2027
Fri Jan  1 19:00:32 KST 2027
21 /var/log/agent-app/monitor.log
```

```console
$ tail -n 5 /var/log/agent-app/monitor.log
[2027-01-01 18:57:02] PID:4478 CPU:0.6% MEM:18.5% DISK_USED:52%
[2027-01-01 18:58:02] PID:4478 CPU:1.0% MEM:14.0% DISK_USED:52%
[2027-01-01 18:59:02] PID:4478 CPU:0.6% MEM:15.1% DISK_USED:52%
[2027-01-01 18:59:27] PID:4478 CPU:0.6% MEM:12.0% DISK_USED:52%
[2027-01-01 19:00:03] PID:4478 CPU:1.5% MEM:16.3% DISK_USED:52%
```

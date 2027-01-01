# Codyssey B4-1: 리눅스 서버 보안 설정과 시스템 관제 자동화

SSH와 방화벽으로 접근을 제한하고, 역할별 계정으로 앱을 실행하며, 매분 상태를 로그로 남기는 서버 환경을 만들었다.

- 환경: Ubuntu 22.04 (OrbStack Linux machine, 이름 `codyssey`)
- 증거 자료: [docs/evidence.md](docs/evidence.md)

| 스크립트 | 역할 |
| --- | --- |
| [scripts/monitor.sh](scripts/monitor.sh) | 상태 점검, 자원 수집, 로그 기록, 로테이션 |
| [scripts/collect_evidence.sh](scripts/collect_evidence.sh) | 증거 수집 |

## 1. 준비

```bash
sudo apt update
sudo apt install -y openssh-server ufw acl cron
sudo systemctl enable --now ssh cron
```

## 2. SSH

```bash
sudo tee /etc/ssh/sshd_config.d/00-agent.conf <<'CONF'
Port 20022
PermitRootLogin no
CONF
sudo sshd -t
sudo systemctl restart ssh
```

- `sshd -t`로 문법을 먼저 검사한다. 잘못된 설정으로 재시작하면 SSH 접속이 끊긴다.
- 확인: `sudo sshd -T | grep -E '^(port|permitrootlogin) '`

## 3. 방화벽 (UFW)

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 20022/tcp
sudo ufw allow 15034/tcp
sudo ufw enable
```

- 허용 규칙을 넣은 뒤에 켠다. 순서가 반대면 원격 서버에서는 자기 접속이 막힐 수 있다.
- 확인: `sudo ufw status verbose`

## 4. 계정과 그룹

```bash
sudo groupadd agent-common
sudo groupadd agent-core
sudo useradd -m -s /bin/bash -G agent-common,agent-core agent-admin
sudo useradd -m -s /bin/bash -G agent-common,agent-core agent-dev
sudo useradd -m -s /bin/bash -G agent-common agent-test
sudo passwd agent-admin
```

`passwd`는 SSH 접속 확인용 비밀번호를 정한다. Mac 터미널에서 두 가지를 확인한다.

```bash
ssh -p 20022 agent-admin@codyssey.orb.local
ssh -p 20022 root@codyssey.orb.local
```

첫 번째는 접속되고, 두 번째는 비밀번호를 넣어도 `Permission denied`가 나와야 한다.

| 계정 | agent-common | agent-core | 역할 |
| --- | --- | --- | --- |
| agent-admin | O | O | 운영, 앱과 cron 실행 |
| agent-dev | O | O | 개발, monitor.sh 소유 |
| agent-test | O | X | 테스트 |

## 5. 디렉토리와 권한

```bash
AH=/home/agent-admin/agent-app
sudo install -d -o agent-admin -g agent-common -m 750  $AH
sudo install -d -o agent-admin -g agent-common -m 2770 $AH/upload_files
sudo install -d -o agent-admin -g agent-core   -m 2770 $AH/api_keys
sudo install -d -o agent-dev   -g agent-core   -m 750  $AH/bin
sudo install -d -o agent-admin -g agent-core   -m 2770 /var/log/agent-app
sudo setfacl -m g:agent-common:x /home/agent-admin
sudo setfacl -d -m g::rwx,o::- $AH/upload_files $AH/api_keys /var/log/agent-app
```

| 경로 | 그룹 | 권한 | agent-test |
| --- | --- | --- | --- |
| `$AGENT_HOME` | agent-common | 750 | 읽기 |
| `upload_files` | agent-common | 2770 | 읽기, 쓰기 |
| `api_keys` | agent-core | 2770 | 접근 불가 |
| `/var/log/agent-app` | agent-core | 2770 | 접근 불가 |

- `2770`의 `2`(setgid): 새 파일이 만든 사람의 그룹이 아니라 디렉토리의 그룹을 물려받는다.
- 기본 ACL(`-d`): 새 파일에 그룹 쓰기 권한이 자동으로 붙는다. 없으면 한 사람이 만든 파일을 다른 팀원이 고칠 수 없다.
- `/home/agent-admin`은 기본 750이라 다른 계정이 그 아래로 들어갈 수 없다. 통과 권한(`x`)만 열어서 홈의 파일 목록은 보이지 않는다.

## 6. 환경 변수와 키 파일

```bash
sudo tee /etc/profile.d/agent-app.sh <<'CONF'
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys
export AGENT_LOG_DIR=/var/log/agent-app
CONF
echo agent_api_key_test | sudo -u agent-admin tee /home/agent-admin/agent-app/api_keys/t_secret.key
sudo -u agent-admin cp /home/agent-admin/agent-app/api_keys/t_secret.key /home/agent-admin/agent-app/api_keys/secret.key
```

- 과제 문서와 제공된 앱이 요구하는 값이 달라서 앱에 맞췄다. 과정은 [11번](#11-문제-해결-기록)에 적었다.

| 항목 | 과제 문서 | 실제 앱 |
| --- | --- | --- |
| `AGENT_KEY_PATH` | `$AGENT_HOME/api_keys/t_secret.key` | `$AGENT_HOME/api_keys` |
| 키 파일 이름 | `t_secret.key` | `secret.key` |


- 확인: `sudo -iu agent-admin env | grep AGENT_`

## 7. 앱 실행

제공 파일 중 CPU에 맞는 것을 `agent-app`이라는 이름으로 설치한다. Apple Silicon은 `arm64`, Intel은 `x86`이다.

```bash
sudo install -o agent-admin -g agent-core -m 750 agent-app-linux-arm64 /home/agent-admin/agent-app/agent-app
```

새 터미널에서 agent-admin으로 실행하고 켜 둔다. 종료는 Ctrl+C.

```console
$ sudo -iu agent-admin
$ cd $AGENT_HOME
$ ./agent-app
```

실행 결과:

```text
>>> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
   ... Running as service user 'agent-admin' (uid=1000)
[2/5] Verifying Environment Variables     [OK]
   ... All required Envs correct
[3/5] Checking Required Files             [OK]
   ... Verified 'secret.key' with correct key string.
[4/5] Checking Port Availability          [OK]
   ... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
   ... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY
```

![앱 부팅 성공](docs/images/app-boot-ok.png)

## 8. monitor.sh

```bash
sudo install -o agent-dev -g agent-core -m 750 scripts/monitor.sh /home/agent-admin/agent-app/bin/
```

| 점검 | 방법 | 비정상일 때 |
| --- | --- | --- |
| 프로세스 | 실행 파일 이름이 `agent-app`과 정확히 일치 | exit 1 |
| 포트 | `ss`로 TCP 15034 LISTEN 확인 | exit 1 |
| 방화벽 | `/etc/ufw/ufw.conf`의 `ENABLED` | 경고만 |
| CPU | `/proc/stat`을 1초 간격으로 두 번 읽은 차이 | 20% 초과 시 경고 |
| 메모리 | `(MemTotal - MemAvailable) / MemTotal` | 10% 초과 시 경고 |
| 디스크 | `df -P /` | 80% 초과 시 경고 |

- 프로세스를 `pgrep -f agent-app`으로 찾으면 경로에 `agent-app`이 들어간 monitor.sh 자신도 잡힌다. 앱이 꺼져도 정상으로 나오므로 쓰지 않았다.
- 앱은 프로세스 2개로 실행되고 그중 하나만 포트를 연다. 로그에는 포트를 연 쪽의 PID를 남긴다.
- `ufw status`는 root 권한이 필요하다. 관제 계정에 sudo를 주지 않으려고 설정 파일을 읽는다. 대신 커널에 실제로 적용된 규칙까지는 확인하지 못한다.
- `monitor.log`가 10MB가 되면 `.1`로 밀어낸다. 현재 파일을 포함해 10개만 남는다.

실행 결과 (메모리가 기준 10%를 넘어 경고가 나온 경우):

![monitor.sh 실행 결과](docs/images/monitor-run.png)

## 9. cron

```bash
echo '* * * * * /home/agent-admin/agent-app/bin/monitor.sh > /dev/null 2>> /var/log/agent-app/cron-error.log' | sudo crontab -u agent-admin -
```

- 정상 출력은 버리고 오류만 `cron-error.log`에 남긴다. 결과는 이미 `monitor.log`에 있다.
- cron은 `/etc/profile.d`를 읽지 않는다. 그래서 monitor.sh 안에 기본값을 두었다.

## 10. 증거 수집

앱이 켜져 있는 상태에서 실행한다. 로그가 늘어나는지 보려고 65초를 기다린다.

```bash
sudo bash scripts/collect_evidence.sh | tee docs/evidence.md
```

## 11. 문제 해결 기록

| 증상 | 원인을 찾은 방법 | 해결 |
| --- | --- | --- |
| SSH가 20022가 아니라 2022에서 열림 | `sshd -t`는 통과했지만 `ss -tlnp`로 실제 포트를 보고 오타를 발견 | 설정을 `Port 20022`로 수정 |
| `systemctl restart ssh` 실패 | `sshd -t`가 2번째 줄 `PermitLogin`을 모르는 옵션이라고 알려 줌 | `PermitRootLogin`으로 수정 |
| 앱 `[2/5]` 실패: `Key Path Mismatch` | 오류의 `Expected` 값이 파일이 아니라 폴더였음 | `AGENT_KEY_PATH`를 `api_keys` 폴더로 변경 |
| 앱 `[3/5]` 실패: `Missing File: secret.key` | 오류에 앱이 찾는 파일 위치가 나옴 | `t_secret.key`를 `secret.key`로 복사 |

- `sshd -t`는 문법만 검사한다. 값이 요구사항과 맞는지는 실제 포트를 따로 확인해야 한다.

![앱 부팅 실패](docs/images/app-boot-fail.png)

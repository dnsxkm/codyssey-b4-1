#!/usr/bin/env bash
# 제출용 증거를 실제 명령 출력으로 모은다. 설정은 바꾸지 않는다.
# 사용법: sudo bash scripts/collect_evidence.sh | tee docs/evidence.md
set -uo pipefail
if [ "$(id -u)" -ne 0 ]; then
  echo "[ERROR] run with sudo" >&2
  exit 1
fi

HOME_DIR=/home/agent-admin/agent-app
LOG=/var/log/agent-app/monitor.log

run() {
  printf '\n```console\n$ %s\n' "$1"
  bash -c "$1" 2>&1
  printf '```\n'
}

echo "# 증거 자료"
echo
echo "수집 시각: $(date '+%Y-%m-%d %H:%M:%S')"

printf '\n## 0. 리눅스 환경\n'
run "grep PRETTY_NAME /etc/os-release"
run "uname -a"
run "hostname; ps -p 1 -o comm="
printf '\n## 1. SSH\n'
run "sshd -T | grep -E '^(port|permitrootlogin) '"
run "ss -tulnp | grep sshd"
printf '\n## 2. 방화벽\n'
run "ufw status verbose"
printf '\n## 3. 계정과 그룹\n'
run "id agent-admin; id agent-dev; id agent-test"
printf '\n## 4. 디렉토리와 권한\n'
run "ls -ld $HOME_DIR $HOME_DIR/upload_files $HOME_DIR/api_keys $HOME_DIR/bin /var/log/agent-app"
run "ls -l $HOME_DIR/bin"
run "getfacl -p /home/agent-admin $HOME_DIR/upload_files $HOME_DIR/api_keys /var/log/agent-app"
echo
echo "agent-test는 upload_files에 쓸 수 있고, api_keys와 로그는 볼 수 없어야 한다."
run "sudo -u agent-test sh -c 'touch $HOME_DIR/upload_files/acl-test && echo upload_files: OK && rm $HOME_DIR/upload_files/acl-test'"
run "sudo -u agent-test ls $HOME_DIR/api_keys"
run "sudo -u agent-test ls /var/log/agent-app"
printf '\n## 5. 앱 환경과 LISTEN\n'
run "sudo -iu agent-admin env | grep AGENT_"
run "ls -l $HOME_DIR/api_keys"
run "ss -tlnp | grep ':15034'"
printf '\n## 6. monitor.sh\n'
run "sudo -u agent-admin $HOME_DIR/bin/monitor.sh"
printf '\n## 7. cron 자동 실행\n'
run "crontab -l -u agent-admin"
run "wc -l $LOG; date; sleep 65; date; wc -l $LOG"
run "tail -n 5 $LOG"

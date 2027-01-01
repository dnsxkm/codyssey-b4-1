#!/usr/bin/env bash
# 시스템 상태를 점검하고 monitor.log에 한 줄을 남긴다.
# 앱 프로세스나 포트가 비정상이면 로그를 남기지 않고 exit 1로 끝난다.
set -uo pipefail

# cron은 로그인 셸의 환경 변수를 읽지 않으므로 기본값을 직접 둔다.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

APP_NAME="${AGENT_APP_NAME:-agent-app}"
APP_PORT="${AGENT_PORT:-15034}"
LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
LOG_FILE="$LOG_DIR/monitor.log"

CPU_LIMIT=20
MEM_LIMIT=10
DISK_LIMIT=80
MAX_BYTES="${MONITOR_MAX_BYTES:-$((10 * 1024 * 1024))}"  # 파일 하나의 최대 크기
MAX_FILES=10                                             # monitor.log 포함 전체 개수

fail() {
  echo "[ERROR] $(date '+%Y-%m-%d %H:%M:%S') $*" >&2
  exit 1
}

# 실행 파일 이름이 정확히 APP_NAME인 PID만 찾는다.
# pgrep -f를 쓰면 경로에 agent-app이 들어간 monitor.sh 자신도 잡힌다.
find_pids() {
  ps -eo pid=,args= | awk -v name="$APP_NAME" '
    function base(p) { sub(/.*\//, "", p); return p }
    base($2) == name || (base($2) ~ /^python/ && base($3) == name) { print $1 }'
}

# 포트를 LISTEN 중인 PID (자기 계정의 프로세스만 보인다)
find_listener_pid() {
  ss -Hltnp "sport = :$APP_PORT" 2>/dev/null | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u
}

# /proc/stat을 1초 간격으로 두 번 읽어 그 사이의 사용률을 구한다.
cpu_usage() {
  local before after
  before=$(head -n 1 /proc/stat)
  sleep 1
  after=$(head -n 1 /proc/stat)
  printf '%s\n%s\n' "$before" "$after" | awk '
    { total = 0; for (i = 2; i <= 9; i++) total += $i; idle = $5 + $6 }
    NR == 1 { t = total; d = idle }
    NR == 2 { diff = total - t; printf "%.1f", (diff > 0 ? (diff - (idle - d)) * 100 / diff : 0) }'
}

mem_usage() {
  awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 }
       END { printf "%.1f", (t - a) * 100 / t }' /proc/meminfo
}

disk_usage() {
  df -P / | awk 'NR == 2 { sub(/%/, "", $5); print $5 }'
}

# Bash는 소수를 비교하지 못하므로 awk로 비교한다.
warn_if_over() {
  local name=$1 value=$2 limit=$3
  if awk -v v="$value" -v l="$limit" 'BEGIN { exit !(v > l) }'; then
    echo "[WARNING] $name threshold exceeded (${value}% > ${limit}%)"
  fi
}

# monitor.log -> .1 -> .2 ... -> .9, 가장 오래된 파일은 덮어써서 사라진다.
rotate_log() {
  local size i
  [ -f "$LOG_FILE" ] || return 0
  size=$(stat -c %s "$LOG_FILE")
  [ "$size" -ge "$MAX_BYTES" ] || return 0
  for ((i = MAX_FILES - 2; i >= 1; i--)); do
    if [ -f "$LOG_FILE.$i" ]; then
      mv -f "$LOG_FILE.$i" "$LOG_FILE.$((i + 1))"
    fi
  done
  mv -f "$LOG_FILE" "$LOG_FILE.1"
}

echo "====== SYSTEM MONITOR RESULT ======"
echo
echo "[HEALTH CHECK]"

pids=$(find_pids)
[ -n "$pids" ] || fail "process '$APP_NAME' is not running"
pid=$(head -n 1 <<< "$pids")
# 같은 이름의 프로세스가 여러 개면 포트를 연 쪽을 기록한다.
for candidate in $(find_listener_pid); do
  if grep -qx "$candidate" <<< "$pids"; then
    pid=$candidate
  fi
done
echo "Checking process '$APP_NAME'... [OK] (PID: $pid)"

[ -n "$(ss -Hltn "sport = :$APP_PORT")" ] || fail "TCP port $APP_PORT is not listening"
echo "Checking port $APP_PORT... [OK]"

# 'ufw status'는 root만 실행할 수 있어서 누구나 읽을 수 있는 설정 파일로 확인한다.
if grep -qsi '^ENABLED=yes' /etc/ufw/ufw.conf; then
  echo "Checking firewall (ufw)... [OK]"
else
  echo "[WARNING] firewall (ufw) is not enabled"
fi

cpu=$(cpu_usage)
mem=$(mem_usage)
disk=$(disk_usage)
for value in "$cpu" "$mem" "$disk"; do
  [[ $value =~ ^[0-9]+(\.[0-9]+)?$ ]] || fail "could not collect resource usage"
done

echo
echo "[RESOURCE MONITORING]"
echo "CPU Usage : ${cpu}%"
echo "MEM Usage : ${mem}%"
echo "DISK Used : ${disk}%"
echo
warn_if_over CPU "$cpu" "$CPU_LIMIT"
warn_if_over MEM "$mem" "$MEM_LIMIT"
warn_if_over DISK_USED "$disk" "$DISK_LIMIT"

[ -w "$LOG_DIR" ] || fail "cannot write to $LOG_DIR"

# cron과 수동 실행이 겹쳐도 로테이션과 기록이 섞이지 않게 잠근다.
exec 9>> "$LOG_DIR/.monitor.lock" || fail "cannot open lock file"
flock -w 10 9 || fail "another monitor.sh is holding the lock"
rotate_log
echo "[$(date '+%Y-%m-%d %H:%M:%S')] PID:$pid CPU:${cpu}% MEM:${mem}% DISK_USED:${disk}%" >> "$LOG_FILE" \
  || fail "cannot write to $LOG_FILE"
echo "[INFO] Log appended: $LOG_FILE"

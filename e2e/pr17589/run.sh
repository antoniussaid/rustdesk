#!/bin/bash
# PR 17589 e2e on a GitHub macOS runner: the installed service and --server with /dev/console
# owned by root while the user is logged in (the #17489 state), plus the real login window.
# usage: run.sh <RustDesk.app> <variant>
set -u
SRC_APP="$1"
VARIANT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${RUNNER_TEMP:-/tmp}/r17589"
OUT="$WORK/out"
mkdir -p "$WORK/state" "$OUT"
UID_=$(id -u)
APP=/Applications/RustDesk.app
SVC_LABEL=com.carriez.RustDesk_service
AGT_LABEL=com.carriez.RustDesk_server
DAEMON_PLIST=/Library/LaunchDaemons/$SVC_LABEL.plist
AGENT_PLIST=/Library/LaunchAgents/$AGT_LABEL.plist
USER_PREFS="$HOME/Library/Preferences/com.carriez.RustDesk"
ROOT_PREFS=/var/root/Library/Preferences/com.carriez.RustDesk
USER_LOGS="$HOME/Library/Logs/RustDesk"
ROOT_LOGS=/var/root/Library/Logs/RustDesk
SUMMARY="$OUT/summary.txt"
PWFILE="$WORK/state/pw"
PROBE="$WORK/consoleprobe"
echo "1970-01-01 00:00:00" >"$WORK/state/mark"

step() { echo; echo "=================== $(date +%T) $*"; }

app_version() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null
}

# Throwaway password, written before the first start (AGENTS.md e2e rules); never printed.
write_user_prefs() {
  mkdir -p "$USER_PREFS"
  openssl rand -hex 12 >"$PWFILE"
  echo "password = '$(cat "$PWFILE")'" >"$USER_PREFS/RustDesk.toml"
  {
    echo "[options]"
    echo "direct-server = 'Y'"
    echo "custom-rendezvous-server = '127.0.0.1'"
    echo "allow-auto-update = 'Y'"
  } >"$USER_PREFS/RustDesk2.toml"
}

# What install.scpt does, plus the agent load the GUI performs after it.
install_services() {
  sudo "$APP/Contents/MacOS/service" --write-plists
  sudo mkdir -p "$ROOT_PREFS"
  sudo cp -f "$USER_PREFS/RustDesk.toml" "$USER_PREFS/RustDesk2.toml" "$ROOT_PREFS/"
  sudo launchctl bootout system/$SVC_LABEL 2>/dev/null || true
  sudo launchctl bootstrap system "$DAEMON_PLIST"
  launchctl bootstrap gui/"$UID_" "$AGENT_PLIST" 2>/dev/null ||
    sudo launchctl bootstrap gui/"$UID_" "$AGENT_PLIST"
}

wait_ready() {
  local i
  for i in $(seq 1 60); do
    if [ -S /tmp/RustDesk-service/ipc_service ] && [ -S /tmp/RustDesk-"$UID_"/ipc ]; then
      echo "sockets ready after ${i}s"
      return 0
    fi
    sleep 1
  done
  echo "sockets not ready after 60s"
  return 1
}

restart_server() {
  launchctl kickstart -k gui/"$UID_"/$AGT_LABEL 2>/dev/null ||
    sudo launchctl kickstart -k gui/"$UID_"/$AGT_LABEL
}

restart_service() {
  sudo launchctl kickstart -k system/$SVC_LABEL
}

logfiles() {
  sudo find "$USER_LOGS" "$ROOT_LOGS" -type f -name '*.log' 2>/dev/null | sort
}

# flexi_logger renames rCURRENT on every start, so select lines by timestamp, not offset.
snap() {
  date '+%Y-%m-%d %H:%M:%S' >"$WORK/state/mark"
}

newlines() {
  local f tag mark
  mark=$(cat "$WORK/state/mark" 2>/dev/null)
  logfiles | while read -r f; do
    tag=$(echo "$f" | sed -e "s|$HOME|~|" -e 's|/Library/Logs/RustDesk||')
    sudo cat "$f" | awk -v m="$mark" -v t="$tag" 'substr($0, 2, 19) >= m { print "[" t "] " $0 }'
  done
}

screen_locked() {
  ioreg -n Root -d1 2>/dev/null | grep -cE 'CGSSessionScreenIsLocked"=(Yes|true)'
}

console_user() {
  printf 'show State:/Users/ConsoleUser\n' | scutil | awk '/^  (Name|UID) :/ {printf "%s=%s ", $1, $3}'
}

console_line() {
  echo "console: owner=$(stat -f '%u' /dev/console) scutil=[$(console_user)] locked=$(screen_locked)"
}

# Counts only: the RESULT lines go to the public job log and summary.txt.
report() {
  local label=$1 new="$WORK/state/new-$1.txt"
  newlines >"$new"
  cp "$new" "$OUT/new-$label.txt"
  local starts fail ok rej skip upd0 fallback
  starts=$(grep -c 'tries of ipc service connection: 30' "$new")
  fail=$(grep -c 'initial config sync from root failed' "$new")
  ok=$(grep -cE 'sync config from root|root config is empty' "$new")
  rej=$(grep -c 'Rejected unauthorized connection on protected service-scoped IPC' "$new")
  skip=$(grep -c 'skipped config sync' "$new")
  upd0=$(grep -c 'IPC connection failed for uid 0' "$new")
  fallback=$(grep -c '/dev/console is owned by root but' "$new")
  echo "RESULT $VARIANT [$label] $(console_line) server_starts=$starts initial_sync_failed=$fail synced=$ok root_rejected=$rej skipped=$skip update_uid0_failed=$upd0 fallback_warn=$fallback" |
    tee -a "$SUMMARY"
  snap
}

# What a controller sees after logging in with the password: PeerInfo.username and whether a CM starts.
login_check() {
  local label=$1 out
  out=$(python3 -I "$HERE/login.py" 127.0.0.1 21118 pw "$PWFILE" 2>&1)
  sleep 2
  echo "RESULT-LOGIN $VARIANT [$label] $(echo "$out" | grep '^RESULT' | sed 's/^RESULT //') owner=$(stat -f '%u' /dev/console) cm_procs=$(pgrep -f 'RustDesk [-]-cm' | wc -l | tr -d ' ')" |
    tee -a "$SUMMARY"
}

step "environment ($VARIANT)"
sw_vers
echo "uid=$UID_ user=$(id -un)"
console_line
swiftc -O -o "$PROBE" "$HERE/consoleprobe.swift" 2>&1 | tail -3
"$PROBE" once

step "install"
write_user_prefs
ditto "$SRC_APP" "$APP"
echo "installed app version: $(app_version)"
install_services
wait_ready
sleep 25
report install
login_check normal

step "/dev/console owned by root while $(id -un) stays logged in, restart --server"
sudo chown 0 /dev/console
console_line
restart_server
sleep 30
report owner0-server-restart
login_check owner0

step "restart the root service too, still owner 0"
restart_service
sleep 3
restart_server
sleep 45
report owner0-service-restart
login_check owner0-after-service-restart

step "restore the owner"
sudo chown "$UID_" /dev/console
console_line
restart_server
sleep 30
report restored
login_check restored

step "fast user switch to the real login window"
sudo defaults write /Library/Preferences/.GlobalPreferences MultipleSessionEnabled -bool true
"$PROBE" fus
sleep 5
"$PROBE" once
console_line
restart_server
sleep 30
report loginwindow-server-restart
login_check loginwindow

step "pack the logs (encrypted)"
cd "$OUT" && tar -cf "$WORK/logs.tar" new-*.txt && rm -f new-*.txt
openssl rand -hex 32 >"$WORK/k"
openssl enc -aes-256-cbc -pbkdf2 -salt -pass file:"$WORK/k" -in "$WORK/logs.tar" -out "$OUT/logs.tar.enc"
openssl pkeyutl -encrypt -pubin -inkey "$HERE/logs.pub.pem" -in "$WORK/k" -out "$OUT/logs.key.enc"
rm -f "$WORK/k" "$WORK/logs.tar"
echo
cat "$SUMMARY"

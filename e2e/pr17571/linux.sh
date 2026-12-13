#!/bin/bash
# PR 17571 final-head e2e, Linux X11 controller: a real Xorg with xf86-input-libinput and uinput devices
# (high-resolution wheel, standard wheel, TrackPoint). The host is an Xvfb desktop in a container on this
# runner that logs every wheel button (4-7) it gets; each case counts the buttons it caused.
# Usage: linux.sh <out> <base.deb> <pr.deb>
set -euo pipefail
out=$1 base_deb=$2 pr_deb=$3
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
shared=$RUNNER_TEMP/shared
mkdir -p "$shared"
log() { echo "$(date -u +%H:%M:%S.%3N) $*" | tee -a "$out/timeline.txt"; }
# Throwaway password: the host listens on this runner's loopback only.
pw=e2eWheel6pw
echo "127.0.0.1 wheel17571-host.test" | sudo tee -a /etc/hosts >/dev/null
addr=wheel17571-host.test:31218

sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  xserver-xorg-core xserver-xorg-video-dummy xserver-xorg-input-libinput libinput-tools \
  python3-evdev openbox xdotool x11-utils x11-apps xinput imagemagick dbus-x11 >/dev/null
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$base_deb" >/dev/null
sudo systemctl disable --now rustdesk >/dev/null 2>&1 || true
sudo modprobe uinput
log "libinput $(libinput --version), xf86-input-libinput $(dpkg-query -W -f '${Version}' xserver-xorg-input-libinput), kernel $(uname -r)"

# Host
cp "$here/host-init.sh" "$here/wheellog.py" "$shared/"
echo "$pw" > "$shared/hostpw"
touch "$shared/wheel.log"; chmod 666 "$shared/wheel.log"; chmod 644 "$shared"/*.sh "$shared"/*.py "$shared/hostpw"; chmod 777 "$shared"
cp "$base_deb" "$shared/host.deb"; chmod 644 "$shared/host.deb"
docker build -q -t e2ehost -f "$here/Containerfile" "$here" >/dev/null
docker run -d --name host --shm-size=1g -p 127.0.0.1:31218:31218 -v "$shared:/shared" e2ehost sleep infinity >/dev/null
docker exec host bash -c 'dpkg-deb -x /shared/host.deb / && ln -sf /usr/share/rustdesk/rustdesk /usr/bin/rustdesk'
docker exec -u ubuntu host bash /shared/host-init.sh > "$out/host-init.txt" 2>&1 || true
sleep 3; ss -ltn | grep -q ':31218 ' && log "host listening"

# Controller
sudo python3 -u "$here/mouse.py" /tmp/mouse.fifo > "$out/mouse.txt" 2>&1 &
for i in $(seq 50); do grep -q ready "$out/mouse.txt" 2>/dev/null && break; sleep 0.2; done
sudo Xorg :1 -config "$here/xorg.conf" -noreset -nolisten tcp -novtswitch -sharevts -logfile "$out/xorg.log" >/dev/null 2>&1 &
for i in $(seq 50); do DISPLAY=:1 xdpyinfo >/dev/null 2>&1 && break; sleep 0.2; done
export DISPLAY=:1
eval "$(dbus-launch --sh-syntax)"
openbox >/dev/null 2>&1 &
sleep 2
xinput list > "$out/xinput-list.txt"
seq=0
mouse() {
  seq=$((seq + 1))
  echo "$1 $2 $seq" | sudo tee /tmp/mouse.fifo >/dev/null
  for i in $(seq 200); do grep -qx "done $seq" "$out/mouse.txt" && return; sleep 0.1; done
  log "mouse timeout $1 $2"
}
case_() {
  local tag=$1 kind=$2 n=$3 b a seg
  log "== case $tag $kind:$n start"
  b=$(wc -l < "$shared/wheel.log")
  mouse "$kind" "$n"
  sleep 3
  a=$(wc -l < "$shared/wheel.log")
  seg=$(sed -n "$((b + 1)),${a}p" "$shared/wheel.log")
  log "RESULT $tag $kind:$n up=$(grep -c 'button=4' <<< "$seg" || true) down=$(grep -c 'button=5' <<< "$seg" || true) left=$(grep -c 'button=6' <<< "$seg" || true) right=$(grep -c 'button=7' <<< "$seg" || true)"
  sleep 2
}

mkdir -p ~/.config/rustdesk
printf "[options]\ncustom-rendezvous-server = '127.0.0.1:1'\nenable-lan-discovery = 'N'\n" > ~/.config/rustdesk/RustDesk2.toml
printf "[options]\nenable-check-update = 'N'\n" > ~/.config/rustdesk/RustDesk_local.toml

run_variant() {
  local variant=$1 deb=$2
  sudo dpkg-deb -x "$deb" /
  log "== variant $variant: librustdesk $(md5sum /usr/share/rustdesk/lib/librustdesk.so | cut -c1-12), app.so $(md5sum /usr/share/rustdesk/lib/libapp.so | cut -c1-12)"
  (setsid rustdesk --connect "$addr" --password "$pw" > "$out/main-$variant.out" 2>&1 &)
  local w=
  for i in $(seq 60); do w=$(xdotool search --name 'wheel17571-host' 2>/dev/null | head -1) && [ -n "$w" ] && break; sleep 1; done
  sleep 15
  eval "$(xdotool getwindowgeometry --shell "$w")"
  xdotool windowactivate "$w" 2>/dev/null || true
  xdotool mousemove $((X + WIDTH / 2)) $((Y + HEIGHT / 2))
  sleep 2
  xwd -id "$w" -silent | convert xwd:- "$out/session-$variant.png" || true
  for c in "hires -1" "hires 1" "hires -3" "std -3" "std 3"; do case_ "$variant" $c; done
  # GTK drops the first scroll event after the pointer enters: leave and come back before each.
  local ox=$((X + WIDTH + 10)); [ $ox -lt 1920 ] || ox=$((X > 10 ? X - 10 : 0))
  for k in 1 2; do
    xdotool mousemove $ox $((Y + HEIGHT / 2)); sleep 1
    xdotool mousemove $((X + WIDTH / 2)) $((Y + HEIGHT / 2)); sleep 1
    case_ "$variant-reenter$k" hires -1
  done
  # TrackPoint: middle button held, diagonal start so both axes scroll, then mostly sideways.
  case_ "$variant" tp 30
  case_ "$variant" tp 30
  pkill -x rustdesk || true
  sleep 6
}
run_variant base "$base_deb"
run_variant pr "$pr_deb"
cp "$shared/wheel.log" "$out/host-wheel.log"
grep RESULT "$out/timeline.txt"
log "== done"

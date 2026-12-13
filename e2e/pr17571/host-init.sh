#!/bin/bash
# As ubuntu in the host container: X11 desktop with a full-screen xterm, direct access on 31218,
# and a log of every wheel button (4-7) the X server gets, with UTC times.
Xvfb :99 -screen 0 1280x800x24 -nolisten tcp >/tmp/xvfb.log 2>&1 &
sleep 1
eval "$(dbus-launch --sh-syntax)"
echo "export DISPLAY=:99 DBUS_SESSION_BUS_ADDRESS='$DBUS_SESSION_BUS_ADDRESS'" > /tmp/env.sh
. /tmp/env.sh
openbox >/tmp/openbox.log 2>&1 &
sleep 1
(setsid xterm -geometry 200x60+0+0 -sl 100000 -e bash -c 'seq 1 50000; exec sleep infinity' >/dev/null 2>&1 &)
(setsid bash -c 'stdbuf -oL xinput test-xi2 --root | python3 -u /shared/wheellog.py >> /shared/wheel.log' >/dev/null 2>&1 &)
C=$HOME/.config/rustdesk; mkdir -p $C
printf "password = '%s'\n" "$(cat /shared/hostpw)" > $C/RustDesk.toml
cat > $C/RustDesk2.toml <<EOT
[options]
custom-rendezvous-server = '127.0.0.1:1'
direct-server = 'Y'
direct-access-port = '31218'
verification-method = 'use-permanent-password'
enable-lan-discovery = 'N'
EOT
printf "[options]\nenable-check-update = 'N'\n" > $C/RustDesk_local.toml
(setsid rustdesk --server > /tmp/server.out 2>&1 &)
sleep 5; pgrep -a rustdesk; xinput list --short

# Reads `xinput test-xi2 --root` and prints one line per raw wheel button press: UTC time, button, device.
import sys, datetime
ev = None
dev = None
for line in sys.stdin:
    s = line.strip()
    if s.startswith('EVENT type'):
        ev = s
        dev = None
    elif s.startswith('device:'):
        dev = s.split(':', 1)[1].strip()
    elif s.startswith('detail:') and ev and '(RawButtonPress)' in ev:
        b = int(s.split(':', 1)[1])
        if b in (4, 5, 6, 7):
            t = datetime.datetime.now(datetime.timezone.utc).strftime('%H:%M:%S.%f')[:-3]
            print(f'{t} button={b} device={dev}', flush=True)
        ev = None

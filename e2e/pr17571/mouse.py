# uinput devices inside the VM: a mouse with a high-resolution wheel (8 x 15/120 a notch, as
# hid-logitech-hidpp reports the M720), a standard-wheel mouse, and an absolute pointer to place the cursor.
# FIFO commands: "<hires|std> <notches> <id>" (negative = down), "abs <x> <y> <id>" (0..32767), "tp <events> <id>".
import os, sys, time
from evdev import UInput, AbsInfo, ecodes as e

btn = [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE]
rel = [e.REL_X, e.REL_Y, e.REL_WHEEL]
mice = {
    'hires': UInput({e.EV_KEY: btn, e.EV_REL: rel + [e.REL_WHEEL_HI_RES]}, name='e2e hires wheel mouse', vendor=0x046d, product=0x1024),
    'std': UInput({e.EV_KEY: btn, e.EV_REL: rel}, name='e2e standard wheel mouse', vendor=0x1234, product=0x5678),
}
ax = AbsInfo(value=0, min=0, max=32767, fuzz=0, flat=0, resolution=0)
# A pointing stick: libinput scrolls it while the middle button is held (button scrolling).
tp = UInput({e.EV_KEY: btn, e.EV_REL: [e.REL_X, e.REL_Y]}, name='e2e TPPS/2 TrackPoint', vendor=0x0002, product=0x000a,
            input_props=[e.INPUT_PROP_POINTER, e.INPUT_PROP_POINTING_STICK])
absdev = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT], e.EV_ABS: [(e.ABS_X, ax), (e.ABS_Y, ax)]}, name='e2e abs pointer', vendor=0x0627, product=0x0001)
fifo = sys.argv[1]
os.mkfifo(fifo)
print('ready', flush=True)
while True:
    with open(fifo) as f:
        for line in f:
            kind, a, b = line.split()[:3]
            if kind == 'abs':
                absdev.write(e.EV_ABS, e.ABS_X, int(a))
                absdev.write(e.EV_ABS, e.ABS_Y, int(b))
                absdev.syn()
                print(f'done {line.split()[3]}', flush=True)
                continue
            if kind == 'tp':
                # Held middle button, a diagonal start so both axes scroll, then mostly sideways.
                tp.write(e.EV_KEY, e.BTN_MIDDLE, 1); tp.syn(); time.sleep(0.35)
                tp.write(e.EV_REL, e.REL_X, 8); tp.write(e.EV_REL, e.REL_Y, 6); tp.syn(); time.sleep(0.015)
                for _ in range(int(a)):
                    tp.write(e.EV_REL, e.REL_X, 3); tp.write(e.EV_REL, e.REL_Y, 1); tp.syn(); time.sleep(0.015)
                time.sleep(0.1)
                tp.write(e.EV_KEY, e.BTN_MIDDLE, 0); tp.syn()
                print(f'done {b}', flush=True)
                continue
            n = int(a)
            step = 1 if n > 0 else -1
            m = mice[kind]
            for _ in range(abs(n)):
                if kind == 'hires':
                    for i in range(8):
                        m.write(e.EV_REL, e.REL_WHEEL_HI_RES, 15 * step)
                        if i == 7:
                            m.write(e.EV_REL, e.REL_WHEEL, step)
                        m.syn()
                        time.sleep(0.012)
                else:
                    m.write(e.EV_REL, e.REL_WHEEL, step)
                    m.syn()
                time.sleep(0.15)
            print(f'done {b}', flush=True)

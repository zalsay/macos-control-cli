#!/usr/bin/env python3
"""Forward MBC uinput devices into an X server that has no evdev input (Xvfb).

`mbc --local` creates real kernel input devices ("MBC Virtual Mouse" /
"MBC Virtual Keyboard") for the lifetime of one invocation.  A normal Xorg
session with libinput/evdev reads them directly; Xvfb does not, so this bridge
reads the same /dev/input/event* nodes and replays them through XTEST, which is
also the path the desktop's x11vnc session uses for human input.

Usage: uinput-x11-bridge.py [--display :11] [--size 1920x1080]
"""
import argparse
import ctypes
import ctypes.util
import glob
import os
import struct
import subprocess
import time

EV_SYN, EV_KEY, EV_REL, EV_ABS = 0x00, 0x01, 0x02, 0x03
SYN_REPORT = 0
ABS_X, ABS_Y = 0x00, 0x01
REL_HWHEEL, REL_WHEEL = 0x06, 0x08
BTN_LEFT = 0x110
EVENT = struct.Struct("llHHi")


def log(msg):
    print(f"{time.strftime('%H:%M:%S')} {msg}", flush=True)


class X:
    def __init__(self, display):
        self.x11 = ctypes.CDLL(ctypes.util.find_library("X11"))
        self.xtst = ctypes.CDLL(ctypes.util.find_library("Xtst"))
        self.x11.XOpenDisplay.restype = ctypes.c_void_p
        self.x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self.dpy = self.x11.XOpenDisplay(display.encode())
        if not self.dpy:
            raise SystemExit(f"cannot open display {display}")
        self.x11.XFlush.argtypes = [ctypes.c_void_p]
        self.xtst.XTestFakeMotionEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
        self.xtst.XTestFakeButtonEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
        self.xtst.XTestFakeKeyEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]

    def motion(self, x, y):
        self.xtst.XTestFakeMotionEvent(self.dpy, -1, x, y, 0)

    def button(self, number, press):
        self.xtst.XTestFakeButtonEvent(self.dpy, number, 1 if press else 0, 0)

    def key(self, keycode, press):
        self.xtst.XTestFakeKeyEvent(self.dpy, keycode, 1 if press else 0, 0)

    def flush(self):
        self.x11.XFlush(self.dpy)


def screen_size(display):
    out = subprocess.run(["xrandr", "--query"], env={**os.environ, "DISPLAY": display},
                         capture_output=True, text=True, timeout=10).stdout
    for line in out.splitlines():
        if line.startswith("Screen 0:"):
            part = line.split("current", 1)[1].split(",", 1)[0].split()
            return int(part[0]), int(part[2])
    raise SystemExit("cannot read screen size from xrandr")


def scan():
    found = {}
    for path in glob.glob("/sys/class/input/event*"):
        name_path = os.path.join(path, "device/name")
        try:
            with open(name_path) as f:
                name = f.read().strip()
        except OSError:
            continue
        if name.startswith("MBC Virtual"):
            node = "/dev/input/" + os.path.basename(path)
            if os.path.exists(node):
                found[node] = name
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--display", default=":11")
    parser.add_argument("--size", default=None, help="WxH; default from xrandr")
    args = parser.parse_args()
    width, height = (map(int, args.size.lower().split("x")) if args.size
                     else screen_size(args.display))
    x = X(args.display)
    log(f"bridge ready display={args.display} screen={width}x{height}")

    devices = {}  # fd -> {"node":..., "name":..., "buf":b"", "px":None, "py":None}
    warned = set()
    try:
        while True:
            for node, name in scan().items():
                if any(d["node"] == node for d in devices.values()):
                    continue
                try:
                    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
                except OSError as e:
                    if node not in warned:
                        warned.add(node)
                        log(f"open {node} failed: {e} (retrying)")
                    continue
                warned.discard(node)
                devices[fd] = {"node": node, "name": name, "buf": b"",
                               "px": None, "py": None}
                log(f"attached {node} ({name})")
            for fd in list(devices):
                try:
                    data = os.read(fd, EVENT.size * 32)
                except BlockingIOError:
                    continue
                except OSError:
                    log(f"detached {devices[fd]['node']} ({devices[fd]['name']})")
                    os.close(fd)
                    del devices[fd]
                    continue
                if not data:
                    log(f"detached {devices[fd]['node']} ({devices[fd]['name']})")
                    os.close(fd)
                    del devices[fd]
                    continue
                d = devices[fd]
                d["buf"] += data
                while len(d["buf"]) >= EVENT.size:
                    chunk, d["buf"] = d["buf"][:EVENT.size], d["buf"][EVENT.size:]
                    _, _, etype, code, value = EVENT.unpack(chunk)
                    if etype == EV_ABS:
                        if code == ABS_X:
                            d["px"] = value
                        elif code == ABS_Y:
                            d["py"] = value
                    elif etype == EV_KEY:
                        if code == BTN_LEFT:
                            x.button(1, value == 1)
                            log(f"mouse button 1 {'down' if value else 'up'}")
                        else:
                            keycode = code + 8
                            if 8 < keycode < 256:
                                x.key(keycode, value == 1)
                                log(f"key evdev={code} x={keycode} {'down' if value else 'up'}")
                    elif etype == EV_REL and code in (REL_WHEEL, REL_HWHEEL):
                        if code == REL_WHEEL:
                            button = 4 if value > 0 else 5
                        else:
                            button = 7 if value > 0 else 6
                        for _ in range(abs(value)):
                            x.button(button, True)
                            x.button(button, False)
                        log(f"wheel {'v' if code == REL_WHEEL else 'h'} {value}")
                    elif etype == EV_SYN and code == SYN_REPORT:
                        if d["px"] is not None or d["py"] is not None:
                            px = round((d["px"] or 0) / 10000 * width)
                            py = round((d["py"] or 0) / 10000 * height)
                            px = min(px, width - 1)
                            py = min(py, height - 1)
                            d["px"] = d["py"] = None
                            x.motion(px, py)
                            log(f"motion {px},{py}")
                        x.flush()
            time.sleep(0.01)
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""
Simulated Cisco 8831 DCU - try screens and key handling without the hardware

It stands in for the USB device, so cisco_8831_dcu.py runs unchanged. Packets
are decoded from protocol/payload_description.md, not with the driver's own
code, so a packing mistake in the driver shows up in the picture.

From the command line:
    python3 simulator.py example/system_info.py --keys "down down" --save shot.png

From Python:
    from simulator import SimulatedDCU
    from cisco_8831_dcu import CiscoDCU

    sim = SimulatedDCU()
    with sim.plugged_in(), CiscoDCU() as dcu:
        dcu.lcd.screen(img)
        sim.press('top1')
        print(dcu.get_keypress())
        sim.save('shot.png')

What it cannot tell you: real USB timing, how contrast looks on the glass, or
whether a V02/V03 unit behaves the same. It only knows what is in the notes.
"""
import argparse
import contextlib
import errno
import os
import queue
import runpy
import signal
import sys
import threading
import time

import usb.core
from PIL import Image

WIDTH = 396
HEIGHT = 162
PACKET_SIZE = 64

KEY_CODES = {
    '1': 0x00, '2': 0x01, '3': 0x02, 'top1': 0x03, 'up': 0x04,
    '4': 0x05, '5': 0x06, '6': 0x07, 'top2': 0x08, 'enter': 0x09,
    '7': 0x0a, '8': 0x0b, '9': 0x0c, 'top3': 0x0d, 'down': 0x0e,
    'star': 0x0f, '0': 0x10, 'hash': 0x11, 'top4': 0x12,
    'speaker': 0x13, 'volume_up': 0x14, 'volume_down': 0x15, 'mute': 0x16,
}

# (background, pixel) colours, roughly matching photos of a V01 unit
LIT = ((92, 168, 255), (8, 22, 74))
UNLIT = ((142, 158, 120), (52, 64, 46))


class ProtocolError(ValueError):
    """The driver sent something the protocol notes do not allow"""


class _Endpoint:
    """Belongs to one plugging-in, and stays dead after the cable is pulled"""

    def __init__(self, sim):
        self._sim = sim
        self._events = sim._events

    def _use(self):
        if self not in self._sim._interface:
            raise usb.core.USBError('No such device (it may have been disconnected)',
                                    errno=errno.ENODEV)
        self._sim.claimed = True    # pyusb claims the interface on first use


class _OutEndpoint(_Endpoint):
    bEndpointAddress = 0x01

    def write(self, data, timeout=None):
        self._use()
        self._sim._receive(bytes(data))
        return len(data)


class _InEndpoint(_Endpoint):
    bEndpointAddress = 0x81

    def read(self, size, timeout=None):
        self._use()
        wait = None if not timeout else timeout / 1000
        try:
            packet = self._events.get(timeout=wait)
        except queue.Empty:
            raise usb.core.USBTimeoutError('Operation timed out') from None
        self._use()     # the cable may have been pulled while waiting
        return packet


class _Context:
    """The part of a pyusb device that usb.util.dispose_resources() uses"""

    def __init__(self, sim):
        self._sim = sim

    def dispose(self, device, close_handle=True):
        self._sim.claimed = False


class SimulatedDCU:
    """A pretend DCU. Read its state from the attributes below."""

    def __init__(self, vid=0x1cbe, pid=0x0009):
        self.idVendor = vid
        self.idProduct = pid
        self.rows_received = 0      # total row packets, to measure efficiency
        self.claimed = False        # True while a program holds the interface
        self._ctx = _Context(self)
        self._lock = threading.Lock()
        self._changes = 0
        self._interface = []
        self.plug_in()

    # The cable

    def plug_in(self):
        """Start afresh, as the unit does when it gets power"""
        with self._lock:
            self.backlight = False
            self.contrast = None    # last level sent
            self.led = bytes(4)     # last LED bytes sent, exactly as received
            self._glass = Image.new('1', (WIDTH, HEIGHT), 0)
            self._changes += 1
        self._events = queue.Queue()
        self._interface = [_InEndpoint(self), _OutEndpoint(self)]

    def unplug(self):
        """Pull the cable: every use of the device fails from now on"""
        self._interface = []
        self.claimed = False
        self._events.put(None)      # wake up a waiting read

    # What pyusb would offer

    def get_active_configuration(self):
        return {(0, 0): self._interface}

    @contextlib.contextmanager
    def plugged_in(self):
        """While active, usb.core.find() finds this device and no real one"""
        real_find = usb.core.find

        def find(find_all=False, idVendor=None, idProduct=None, **kwargs):
            match = (bool(self._interface)
                     and idVendor in (None, self.idVendor)
                     and idProduct in (None, self.idProduct))
            if find_all:
                return iter([self] if match else [])
            return self if match else None

        usb.core.find = find
        try:
            yield self
        finally:
            usb.core.find = real_find

    # What a person would do

    def press(self, key):
        """Press and release a key, by name ('top1') or code (0x03)"""
        self.key_down(key)
        self.key_up(key)

    def key_down(self, key):
        self._send_key(key, 1)

    def key_up(self, key):
        self._send_key(key, 0)

    def pixel(self, x, y):
        """True if the pixel is dark"""
        with self._lock:
            return bool(self._glass.getpixel((x, y)))

    def glass(self):
        """The pixels as a 1-bit image, in the form the driver is given"""
        with self._lock:
            return self._glass.copy()

    def screenshot(self, scale=2):
        """The screen as a person would see it"""
        background, ink = LIT if self.backlight else UNLIT
        glass = self.glass()
        img = Image.new('RGB', glass.size, background)
        img.paste(ink, mask=glass)
        return img.resize((WIDTH * scale, HEIGHT * scale), Image.Resampling.NEAREST)

    def save(self, path, scale=2):
        """Save a screenshot, never leaving a half-written file behind"""
        root, ext = os.path.splitext(path)
        temporary = f'{root}.part{ext}'
        self.screenshot(scale).save(temporary)
        os.replace(temporary, path)

    # Inside the device

    def _send_key(self, key, state):
        code = KEY_CODES[key] if isinstance(key, str) else key
        packet = bytearray(PACKET_SIZE)
        packet[0:8] = bytes([0x30, 0x00, 0x08, 0x00, code, 0x00, state, 0x00])
        self._events.put(packet)

    def _receive(self, packet):
        if len(packet) != PACKET_SIZE:
            raise ProtocolError(f'packet is {len(packet)} bytes, not {PACKET_SIZE}')
        command = int.from_bytes(packet[0:2], 'little')
        length = int.from_bytes(packet[2:4], 'little')
        if length != PACKET_SIZE:
            raise ProtocolError(f'length field is {length}, not {PACKET_SIZE}')

        with self._lock:
            if command == 0x42:
                self._receive_row(packet)
            elif command == 0x4a:
                self.backlight = packet[4] != 0
            elif command == 0x4c:
                level = int.from_bytes(packet[4:6], 'little')
                if not 1 <= level <= 30:
                    raise ProtocolError(f'contrast {level} is not in 1 to 30')
                self.contrast = level
            elif command == 0x50:
                self.led = packet[4:8]
            elif command == 0x11:
                pass  # hardware version query: the reply is not documented
            else:
                raise ProtocolError(f'unknown command 0x{command:02x}')
            self._changes += 1

    def _receive_row(self, packet):
        row = int.from_bytes(packet[6:8], 'little')
        if row >= HEIGHT:
            raise ProtocolError(f'row {row} is off the screen')
        if packet[8:10] != b'\x8c\x01':
            raise ProtocolError(f'bytes 8-9 are {packet[8:10].hex()}, not 8c01')
        # The first bit sent is the right-hand edge of the screen
        bits = int.from_bytes(packet[10:60], 'big')
        for i in range(WIDTH):
            self._glass.putpixel((WIDTH - 1 - i, row), (bits >> (399 - i)) & 1)
        self.rows_received += 1


def _key(text):
    """A key name, or a code such as 0x17"""
    if text in KEY_CODES:
        return text
    try:
        if text.startswith('0x'):
            return int(text, 16)
    except ValueError:
        pass
    raise SystemExit(f"Unknown key '{text}'. Use: {' '.join(KEY_CODES)}")


def main():
    parser = argparse.ArgumentParser(
        description='Run a program against a simulated Cisco 8831 DCU.')
    parser.add_argument('program', help='Python program that uses cisco_8831_dcu')
    parser.add_argument('--save', default='dcu.png', metavar='FILE',
                        help='picture of the screen, updated as it changes (default: dcu.png)')
    parser.add_argument('--scale', type=int, default=2, help='picture size (default: 2)')
    parser.add_argument('--keys', default='', help='keys to press, such as "down down 5"')
    parser.add_argument('--gap', type=float, default=1.0,
                        help='seconds before each key press (default: 1)')
    parser.add_argument('--seconds', type=float, metavar='N',
                        help='stop N seconds after the last key (default: run until Ctrl+C)')
    args = parser.parse_args()
    keys = [_key(k) for k in args.keys.split()]

    # The program may import cisco_8831_dcu from here or from its own folder
    here = os.path.dirname(os.path.abspath(__file__))
    sys.path[:0] = [os.path.dirname(os.path.abspath(args.program)), here]
    sys.argv = [args.program]

    sim = SimulatedDCU()
    finished = threading.Event()

    def keep_picture_current():
        saved = -1
        while not finished.wait(0.1):
            if sim._changes != saved:
                saved = sim._changes
                sim.save(args.save, args.scale)

    def press_keys():
        for key in keys:
            if finished.wait(args.gap):
                return
            sim.press(key)
        if args.seconds is None or finished.wait(args.seconds):
            return
        # Ask again if need be: a bare "except:" in the program can swallow Ctrl+C
        os.kill(os.getpid(), signal.SIGINT)
        while not finished.wait(2):
            os.kill(os.getpid(), signal.SIGINT)

    painter = threading.Thread(target=keep_picture_current, daemon=True)
    painter.start()
    threading.Thread(target=press_keys, daemon=True).start()
    started = time.time()
    try:
        with sim.plugged_in():
            runpy.run_path(args.program, run_name='__main__')
    except KeyboardInterrupt:
        pass
    finally:
        finished.set()
        painter.join()
        sim.save(args.save, args.scale)
        print(f'[simulator] {args.save} saved. {sim.rows_received} rows sent '
              f'in {time.time() - started:.1f}s, backlight '
              f"{'on' if sim.backlight else 'off'}, contrast {sim.contrast}, "
              f'LED bytes {sim.led.hex()}')


if __name__ == '__main__':
    main()

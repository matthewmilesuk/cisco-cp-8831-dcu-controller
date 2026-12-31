"""
Driver for the Cisco 8831 DCU: display, keypad and LEDs over USB

    from cisco_8831_dcu import CiscoDCU, WIDTH, HEIGHT

    with CiscoDCU() as dcu:
        dcu.lcd.screen(img)         # 1-bit PIL image, 396x162, 1 = dark pixel
        dcu.lcd.contrast(15)        # 1 to 30
        dcu.lcd.backlight(True)
        dcu.led.mute('red')         # or 'off'

        while dcu.is_connected:
            event = dcu.get_keypress()
            if event:
                print(event['key'])     # 'top1', '5', 'mute'...

CiscoDCU(reconnect=True) survives the cable being pulled out and put back.
The packets are described in protocol/payload_description.md.
"""
import logging
import struct
import threading
import time
from queue import Empty, Queue

import usb.core
import usb.util
from PIL import Image, ImageDraw, ImageFont

VID = 0x1cbe
PID = 0x0009
WIDTH = 396
HEIGHT = 162
ROW_BYTES = 50              # 396 pixels and 4 spare bits
PACKET_SIZE = 64

CMD_ROW = 0x42
CMD_BACKLIGHT = 0x4A
CMD_CONTRAST = 0x4C
CMD_LED = 0x50

CONTRAST_MIN, CONTRAST_DEFAULT, CONTRAST_MAX = 1, 15, 30
READ_TIMEOUT_MS = 50
DEBOUNCE = 0.05             # seconds
RECONNECT_INTERVAL = 1.0    # seconds between looks for an unplugged device

log = logging.getLogger(__name__)


def make_packet(command, payload):
    """Command and packet length as 16-bit little-endian, then the payload"""
    header = struct.pack('<HH', command, PACKET_SIZE)
    return (header + payload).ljust(PACKET_SIZE, b'\0')


def find_endpoint(interface, direction):
    return usb.util.find_descriptor(
        interface,
        custom_match=lambda e:
            usb.util.endpoint_direction(e.bEndpointAddress) == direction)


class LCDDisplay:
    """The screen, its backlight and its contrast"""

    def __init__(self, ep_out):
        self.ep_out = ep_out
        self.last_image = None
        self._rows = [None] * HEIGHT    # what the device is showing
        self._lock = threading.Lock()

    def screen(self, img):
        """Show a 1-bit, 396x162 PIL image. Only changed rows are sent."""
        if img.size != (WIDTH, HEIGHT) or img.mode != '1':
            raise ValueError(f"Image must be {WIDTH}x{HEIGHT} in mode '1', "
                             f"got {img.width}x{img.height} in mode '{img.mode}'")
        # The device draws from right to left
        data = img.transpose(Image.Transpose.FLIP_LEFT_RIGHT).tobytes()
        with self._lock:
            for y in range(HEIGHT):
                row = data[y * ROW_BYTES:(y + 1) * ROW_BYTES]
                if row != self._rows[y]:
                    header = struct.pack('<HHH', 0, y, WIDTH)
                    self.ep_out.write(make_packet(CMD_ROW, header + row))
                    self._rows[y] = row
            self.last_image = img.copy()

    def clear(self):
        self.screen(Image.new('1', (WIDTH, HEIGHT), 0))

    def contrast(self, level):
        """Set the contrast. Levels outside 1 to 30 use the nearest one."""
        level = max(CONTRAST_MIN, min(CONTRAST_MAX, level))
        self.ep_out.write(make_packet(CMD_CONTRAST, struct.pack('<H', level)))

    def backlight(self, on):
        self.ep_out.write(make_packet(CMD_BACKLIGHT, struct.pack('<H', bool(on))))


class LEDControl:
    """The LEDs in the mute and call buttons"""

    COLORS = {'red': 0xFF0000, 'off': 0x000000}

    def __init__(self, ep_out):
        self.ep_out = ep_out

    def mute(self, color):
        """
        Set the LED to 'red', 'off' or a number.

        The byte order of the number is not settled: this sends 0xFF0000 as
        00 00 ff, but protocol/payload_description.md gives red as ff 00 00.
        """
        if isinstance(color, str):
            if color.lower() not in self.COLORS:
                raise ValueError(f"Unknown color: {color}")
            color = self.COLORS[color.lower()]
        self.ep_out.write(make_packet(CMD_LED, struct.pack('<I', color & 0xFFFFFF)))


class KeypressListener:
    """Reads keypresses in a background thread"""

    KEY_MAP = {
        0x00: '1', 0x01: '2', 0x02: '3',
        0x05: '4', 0x06: '5', 0x07: '6',
        0x0a: '7', 0x0b: '8', 0x0c: '9',
        0x0f: 'star', 0x10: '0', 0x11: 'hash',
        0x04: 'up', 0x09: 'enter', 0x0e: 'down',
        0x03: 'top1', 0x08: 'top2', 0x0d: 'top3', 0x12: 'top4',
        0x14: 'volume_up', 0x15: 'volume_down',
        0x13: 'speaker', 0x16: 'mute',
    }

    def __init__(self, ep_in, on_disconnect):
        """
        on_disconnect: called from the thread when the device goes away.
            Returns an IN endpoint to carry on with, or None to stop.
        """
        self.ep_in = ep_in
        self._on_disconnect = on_disconnect
        self._queue = Queue()
        self._stopping = threading.Event()
        self._last_key = None
        self._last_time = 0
        self._thread = threading.Thread(target=self._listen, daemon=True)
        self._thread.start()

    def get(self, timeout=0.2):
        """Next keypress as {'key': name, 'code': number}, or None on timeout"""
        try:
            return self._queue.get(timeout=timeout)
        except Empty:
            return None

    def stop(self):
        self._stopping.set()
        self._thread.join(timeout=1)

    def _listen(self):
        while self.ep_in is not None and not self._stopping.is_set():
            try:
                self._handle(self.ep_in.read(PACKET_SIZE, timeout=READ_TIMEOUT_MS))
            except usb.core.USBTimeoutError:
                pass
            except usb.core.USBError as e:
                log.warning('Lost the DCU: %s', e)
                self.ep_in = self._on_disconnect()

    def _handle(self, data):
        if len(data) < 7 or data[6] != 1:
            return  # a release, or not a keypress
        code, now = data[4], time.monotonic()
        if code == self._last_key and now - self._last_time <= DEBOUNCE:
            return
        self._last_key, self._last_time = code, now
        self._queue.put({'key': self.KEY_MAP.get(code, f'0x{code:02X}'), 'code': code})


class ReconnectingOutput:
    """
    Stands in for the OUT endpoint when reconnecting is on.

    Remembers the last packet for each row and each setting. While the device
    is away packets are only remembered; connect() sends them all to it when
    it returns, since it has lost everything it was showing.
    """

    def __init__(self, ep):
        self._ep = ep
        self._state = {}
        self._lock = threading.Lock()

    def write(self, packet):
        # Every row is remembered separately, and every other command once
        item = (packet[0], packet[6]) if packet[0] == CMD_ROW else packet[0]
        with self._lock:
            self._state[item] = packet
            if self._ep is None:
                return
            try:
                self._ep.write(packet)
            except usb.core.USBTimeoutError:
                raise
            except usb.core.USBError:
                self._ep = None     # the keypress listener will notice too

    def disconnect(self):
        with self._lock:
            self._ep = None

    def connect(self, ep):
        with self._lock:
            for packet in self._state.values():
                ep.write(packet)
            self._ep = ep


class CiscoDCU:
    """The whole unit. Use it in a "with" block, or call close() when done."""

    def __init__(self, reconnect=False, usb_id=(VID, PID)):
        """
        reconnect: if the device is unplugged, wait for it to come back and put
            the screen, backlight, contrast and LED back as they were.
            Meanwhile is_connected is False, drawing is remembered and no keys
            arrive. By default is_connected turns False for good.
        usb_id: (vendor, product), for a unit that uses another one.
        """
        self._usb_id = usb_id
        self.keypress = None
        self.is_sleeping = False
        self._dev = None
        self._closed = threading.Event()
        self._before_sleep = None
        self._sleep_image = None
        try:
            ep_in, ep_out = self._open()
            self._output = ReconnectingOutput(ep_out) if reconnect else None
            self.lcd = LCDDisplay(self._output or ep_out)
            self.led = LEDControl(self._output or ep_out)
            self.keypress = KeypressListener(ep_in, self._connection_lost)
            self.lcd.backlight(True)
            self.lcd.clear()
            self.lcd.contrast(CONTRAST_DEFAULT)
        except BaseException:
            self.close()
            raise

    @property
    def is_connected(self):
        """False once the device is unplugged or closed"""
        return self._dev is not None

    def get_keypress(self, timeout=0.2):
        """Next keypress as {'key': name, 'code': number}, or None on timeout"""
        return self.keypress.get(timeout=timeout)

    def set_sleep_screen(self, show_message=True):
        """Turn the backlight off, by default with a "sleeping..." message"""
        if self.is_sleeping:
            return
        self.is_sleeping = True
        self._sleep_image = None
        if show_message:
            self._before_sleep = self.lcd.last_image
            img = Image.new('1', (WIDTH, HEIGHT), 0)
            ImageDraw.Draw(img).text((WIDTH // 2, HEIGHT // 2), 'sleeping...', fill=1,
                                     font=ImageFont.load_default(16), anchor='mm')
            self.lcd.screen(img)
            self._sleep_image = self.lcd.last_image
        self.lcd.backlight(False)

    def wake_from_sleep(self, restore_screen=True):
        """Turn the backlight on, and by default replace the sleep message"""
        if not self.is_sleeping:
            return
        self.is_sleeping = False
        # Anything drawn since going to sleep is newer, so leave that alone
        if restore_screen and self.lcd.last_image is self._sleep_image:
            self.lcd.screen(self._before_sleep)
        self.lcd.backlight(True)

    def debug(self, enable=True):
        """Print what the driver is doing"""
        logging.basicConfig()
        log.setLevel(logging.DEBUG if enable else logging.NOTSET)

    def close(self):
        """Let go of the device. Safe to call more than once."""
        self._closed.set()
        if self.keypress:
            self.keypress.stop()
        self._release()

    def __enter__(self):
        return self

    def __exit__(self, *exc_info):
        self.close()

    def _open(self):
        """Find and flush the device. Returns its IN and OUT endpoints."""
        vendor, product = self._usb_id
        dev = usb.core.find(idVendor=vendor, idProduct=product)
        if dev is None:
            raise RuntimeError(f'Cisco 8831 DCU not found (USB ID {vendor:04x}:{product:04x})')
        self._dev = dev
        interface = dev.get_active_configuration()[(0, 0)]
        ep_in = find_endpoint(interface, usb.util.ENDPOINT_IN)
        ep_out = find_endpoint(interface, usb.util.ENDPOINT_OUT)
        self._flush(ep_in)
        log.info('Connected to the DCU')
        return ep_in, ep_out

    @staticmethod
    def _flush(ep_in):
        """Drop keypresses from before we connected"""
        try:
            while True:
                ep_in.read(PACKET_SIZE, timeout=READ_TIMEOUT_MS)
        except usb.core.USBTimeoutError:
            pass

    def _release(self):
        dev, self._dev = self._dev, None
        if dev is not None:
            try:
                usb.util.dispose_resources(dev)
            except usb.core.USBError as e:
                log.debug('Could not release the DCU: %s', e)

    def _connection_lost(self):
        """Runs in the listener thread. Returns a new IN endpoint, or None."""
        self._release()
        if self._output is None:
            return None
        self._output.disconnect()
        log.warning('Waiting for the DCU to be plugged back in')
        while not self._closed.wait(RECONNECT_INTERVAL):
            try:
                ep_in, ep_out = self._open()
                self._output.connect(ep_out)
                return ep_in
            except (usb.core.USBError, RuntimeError) as e:
                # Not there yet, or not ready (udev may still be setting it up)
                log.debug('Still waiting: %s', e)
                self._release()
        return None

"""
Softkey link: the dial pad's packets, made small enough for Bluetooth

    app = App(write, frame_size)        # the computer
    app.send(packets)                   # 64-byte packets, as for USB
    keys = app.receive(frame)           # 64-byte key packets

    board = Board(notify, write_usb)    # the board with the dial pad on it
    board.receive(frame)
    board.key(packet)

The rules are in protocol/link.md, and protocol/vectors/link.txt has examples
to test another version against. This one uses nothing but Python, and knows
nothing about Bluetooth: you give it something to send a frame with.
"""
from collections import deque

VERSION = 1
WIDTH, HEIGHT, ROW_BYTES, PACKET_SIZE = 396, 162, 50, 64
FRAME_MIN = 55              # one row that would not squash
FRAME_MAX = 244             # the most that fits one Bluetooth packet
WINDOW_MAX = 64

ROWS, BACKLIGHT, CONTRAST, LIGHT, KEY = 0x42, 0x4A, 0x4C, 0x50, 0x30    # as over USB
STATUS, TAKEN, LOST = 0x01, 0x02, 0x03                                  # only on the link
NO_PAD, READY, IN_USE = 0, 1, 2

FROM_APP = {ROWS, BACKLIGHT, CONTRAST, LIGHT}
FROM_BOARD = {STATUS, TAKEN, LOST, KEY}
BODY_SIZES = {BACKLIGHT: 1, CONTRAST: 1, LIGHT: 3, KEY: 4, STATUS: 3, TAKEN: 1, LOST: 0}


class BadFrame(ValueError):
    """The other end broke the rules. Disconnect."""


# Rows

def squash(row):
    """PackBits: n under 128 means n+1 bytes follow, n over 128 means repeat the next byte 257-n times"""
    out, plain, i = bytearray(), bytearray(), 0
    while i < len(row):
        run = 1
        while i + run < len(row) and run < 128 and row[i + run] == row[i]:
            run += 1
        # A run of two is only worth it when no plain bytes are waiting
        if run > 2 or (run == 2 and not plain):
            if plain:
                out += bytes([len(plain) - 1]) + plain
                plain.clear()
            out += bytes([257 - run, row[i]])
            i += run
        else:
            plain.append(row[i])
            i += 1
    if plain:
        out += bytes([len(plain) - 1]) + plain
    return bytes(out)


def unsquash(data, size=ROW_BYTES):
    out, i = bytearray(), 0
    while i < len(data):
        n = data[i]
        if n == 128:
            raise BadFrame('128 is not used')
        part = data[i + 1:i + 2 + n] if n < 128 else data[i + 1:i + 2] * (257 - n)
        if len(part) != (n + 1 if n < 128 else 257 - n) or len(out) + len(part) > size:
            raise BadFrame('row does not fit')
        out += part
        i += 2 + n if n < 128 else 2
    if len(out) != size:
        raise BadFrame('row is too short')
    return bytes(out)


# Messages: (kind, body)

def to_messages(packets):
    """Squash 64-byte packets for the dial pad. Neighbouring rows that match become one message."""
    messages, last = [], None       # last: [first row, how many, pixels] of the message being built
    for packet in packets:
        packet = bytes(packet)
        kind = packet[0] if len(packet) == PACKET_SIZE and packet[1:4] == b'\0\x40\0' else None
        if kind == ROWS:
            y, pixels = packet[6], packet[10:60]
            if last and y == last[0] + last[1] and pixels == last[2]:
                last[1] += 1
                messages.pop()
            else:
                last = [y, 1, pixels]
            squashed = squash(pixels)
            body = bytes(last[:2]) + (squashed if len(squashed) < ROW_BYTES else pixels)
        elif kind in (BACKLIGHT, CONTRAST, LIGHT):
            last = None
            body = packet[4:4 + BODY_SIZES[kind]]
        else:
            raise ValueError('Not a packet for the dial pad')
        messages.append((kind, body))
    return messages


def to_packets(kind, body):
    """The 64-byte USB packets for one message. Nothing else can ever reach the dial pad."""
    if kind == ROWS:
        if len(body) < 3 or body[1] < 1 or body[0] + body[1] > HEIGHT:
            raise BadFrame('no such row')
        pixels = body[2:] if len(body) == 2 + ROW_BYTES else unsquash(body[2:])
        return [_packet(kind, bytes([0, 0, y, 0, 0x8c, 0x01]) + pixels) for y in range(body[0], body[0] + body[1])]
    if kind == CONTRAST and not 1 <= body[0] <= 30:
        raise BadFrame('contrast is 1 to 30')
    if kind == BACKLIGHT and body[0] > 1:
        raise BadFrame('backlight is 0 or 1')
    return [_packet(kind, body)]


def _packet(kind, payload):
    return (bytes([kind, 0, PACKET_SIZE, 0]) + payload).ljust(PACKET_SIZE, b'\0')


def _key_packet(body):
    return (bytes([KEY, 0, 8, 0]) + body).ljust(PACKET_SIZE, b'\0')


# Frames: a number that goes up by one each time, then whole messages

def to_frames(messages, frame_size, number=0):
    """Fit messages into as few frames as possible, in order"""
    if frame_size < FRAME_MIN:
        raise ValueError(f'Frames of {frame_size} bytes are too small, {FRAME_MIN} is the least')
    frame_size = min(frame_size, FRAME_MAX)
    frames = []
    for kind, body in messages:
        message = bytes([kind, len(body)]) + body
        if not frames or len(frames[-1]) + len(message) > frame_size:
            frames.append(bytes([(number + len(frames)) % 256]))
        frames[-1] += message
    return frames


def from_frame(frame, allowed):
    """(number, messages). Checks all of it first, so half a frame is never used."""
    frame = bytes(frame)
    if not 3 <= len(frame) <= FRAME_MAX:
        raise BadFrame('wrong size')
    messages, i = [], 1
    while i < len(frame):
        kind, size = frame[i], frame[i + 1] if i + 1 < len(frame) else 0
        body = frame[i + 2:i + 2 + size]
        if i + 2 + size > len(frame):
            raise BadFrame('cut short')
        if kind not in allowed or size != BODY_SIZES.get(kind, size):
            raise BadFrame('unknown message')
        messages.append((kind, body))
        i += 2 + size
    return frame[0], messages


# The two ends

class App:
    """The computer's end. Give it packets, and it sends them no faster than the board can take them."""

    def __init__(self, write, frame_size=FRAME_MAX):
        """write: sends one frame"""
        self._write = write
        self._size = frame_size
        self._number = 0            # of the next frame
        self._waiting = deque()     # frames not sent yet
        self._sent = 0              # frames sent that the board has not taken yet
        self._window = 0            # none may be sent until the board says hello
        self._expected = None
        self.pad = None             # NO_PAD, READY or IN_USE once known
        self.needs_everything = False   # send() the whole screen and every setting, then this clears

    @property
    def is_done(self):
        """Everything given to send() has reached the dial pad"""
        return not self._waiting and not self._sent

    def send(self, packets):
        frames = to_frames(to_messages(packets), self._size, self._number)
        self._number = (self._number + len(frames)) % 256
        self._waiting += frames
        self.needs_everything = False
        self._push()

    def receive(self, frame):
        """Returns any key packets in it, as they would come from USB"""
        number, messages = from_frame(frame, FROM_BOARD)
        if self._expected not in (None, number):
            raise BadFrame('something from the board went missing')
        self._expected = (number + 1) % 256
        keys = []
        for kind, body in messages:
            if kind == KEY:
                keys.append(_key_packet(body))
            elif kind == STATUS:
                version, self._window, self.pad = body
                if version != VERSION or not 1 <= self._window <= WINDOW_MAX or self.pad > IN_USE:
                    raise BadFrame('the board speaks another version')
                self.needs_everything = self.pad == READY
            elif kind == TAKEN:
                # How many are still on their way, counting back from the last one sent
                left = (self._number - len(self._waiting) - 1 - body[0]) % 256
                if left >= self._sent:
                    raise BadFrame('took a frame that was never sent')
                self._sent = left
            elif kind == LOST:
                self.needs_everything = True
        self._push()
        return keys

    def _push(self):
        while self._waiting and self._sent < self._window:
            self._sent += 1
            self._write(self._waiting.popleft())


class Board:
    """The board's end. It passes on what it is told and remembers nothing about the screen."""

    def __init__(self, notify, write_usb, window=8, pad=READY):
        """notify: sends one frame. write_usb: sends one 64-byte packet to the dial pad."""
        self._notify = notify
        self._write_usb = write_usb
        self._window = window
        self._number = 0
        self._expected = 0
        self._pad = pad
        self.set_pad(pad)

    def set_pad(self, pad):
        """The dial pad was plugged in or pulled out, or another computer has it"""
        self._pad = pad
        self._say(STATUS, bytes([VERSION, self._window, pad]))

    def receive(self, frame):
        number, messages = from_frame(frame, FROM_APP)
        packets = [packet for message in messages for packet in to_packets(*message)]
        lost = number != self._expected
        self._expected = (number + 1) % 256
        if self._pad == READY:
            for packet in packets:
                self._write_usb(packet)
        self._say(TAKEN, bytes([number]))
        if lost:
            self._say(LOST)

    def key(self, packet):
        """A 64-byte packet from the dial pad. Anything that isn't a key is dropped."""
        if self._pad == READY and len(packet) >= 8 and bytes(packet[:4]) == bytes([KEY, 0, 8, 0]):
            self._say(KEY, bytes(packet[4:8]))

    def _say(self, kind, body=b''):
        frame = to_frames([(kind, body)], FRAME_MIN, self._number)[0]
        self._number = (self._number + 1) % 256
        self._notify(frame)

"""Softkey link: the shared examples, and a whole session over a pretend radio"""
import random
import sys
import unittest
from collections import deque
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT), str(ROOT / 'protocol')]

import softkey_link as link     # noqa: E402
from cisco_8831_dcu import HEIGHT, WIDTH, LCDDisplay        # noqa: E402
from simulator import SimulatedDCU      # noqa: E402

ALLOWED = {'app': link.FROM_APP, 'board': link.FROM_BOARD}


def read_vectors():
    cases, bad = [], []
    for line in (ROOT / 'protocol/vectors/link.txt').read_text().splitlines():
        name, _, value = line.partition(': ')
        if name == 'case':
            cases.append({'case': value, 'packet': [], 'frame': []})
        elif name in ('packet', 'frame'):
            cases[-1][name].append(bytes.fromhex(value))
        elif name == 'bad':
            who, frame, why = value.split(' ', 2)
            bad.append((who, bytes.fromhex(frame.strip('-')), why))
        elif line and not line.startswith('#'):
            cases[-1][name] = value
    return cases, bad


def packets_in(frame, who):
    packets = []
    for kind, body in link.from_frame(frame, ALLOWED[who])[1]:
        if kind == link.KEY:
            packets.append(link._key_packet(body))
        elif kind in link.FROM_APP:
            packets += link.to_packets(kind, body)
    return packets


class VectorsTest(unittest.TestCase):
    cases, bad = read_vectors()

    def test_there_are_some(self):
        self.assertGreater(len(self.cases), 5)
        self.assertGreater(len(self.bad), 10)

    def test_packets_to_frames(self):
        for case in self.cases:
            if case['from'] == 'app':
                with self.subTest(case['case']):
                    frames = link.to_frames(link.to_messages(case['packet']), int(case['size']), int(case['number']))
                    self.assertEqual(frames, case['frame'])

    def test_frames_to_packets(self):
        for case in self.cases:
            with self.subTest(case['case']):
                packets = [p for frame in case['frame'] for p in packets_in(frame, case['from'])]
                self.assertEqual(packets, case['packet'])
                self.assertTrue(all(len(frame) <= int(case['size']) for frame in case['frame']))

    def test_bad_frames(self):
        for who, frame, why in self.bad:
            with self.subTest(why), self.assertRaises(link.BadFrame):
                packets_in(frame, who)


class SquashTest(unittest.TestCase):
    def rows(self):
        chance = random.Random(8831)
        for _ in range(2000):
            row = b''
            while len(row) < 50:
                row += bytes([chance.choice([0, 0, 255, chance.randrange(256)])]) * chance.choice([1, 1, 2, 3, 20])
            yield row[:50]

    def test_there_and_back(self):
        for row in self.rows():
            self.assertEqual(link.unsquash(link.squash(row)), row)

    def test_someone_elses_packbits_agrees(self):
        """Pillow has its own, for TIFF files"""
        for row in self.rows():
            theirs = Image.frombytes('1', (400, 1), link.squash(row), 'packbits', '1')
            self.assertEqual(theirs.tobytes(), row)

    def test_noise_never_does_harm(self):
        """Whatever arrives is either refused or turns into allowed packets"""
        chance = random.Random(1)
        for _ in range(20000):
            frame = chance.randbytes(chance.randrange(0, 40))
            if chance.random() < 0.8 and len(frame) > 3:       # often start out plausible
                kind = chance.choice(sorted(link.FROM_APP))
                frame = bytes([0, kind, link.BODY_SIZES.get(kind, len(frame) - 3)]) + frame[3:]
            try:
                packets = packets_in(frame, 'app')
            except link.BadFrame:
                continue
            for packet in packets:
                self.assertEqual(len(packet), 64)
                self.assertIn(packet[0], link.FROM_APP)

    def test_only_dial_pad_packets_are_sent(self):
        for packet in (b'', bytes(64), bytes([0x11, 0, 64, 0]).ljust(64, b'\0'), bytes([0x4A, 0, 64, 0, 1])):
            with self.assertRaises(ValueError):
                link.to_messages([packet])


class Radio:
    """Carries frames both ways, one at a time, and can lose one"""

    def __init__(self, frame_size=link.FRAME_MAX, window=8):
        self.sim = SimulatedDCU()
        self.air, self.keys, self.lose = deque(), [], set()
        self.most_waiting = self.frames = 0
        self.app = link.App(self.to_board, frame_size)
        self.board = link.Board(lambda f: self.air.append((self.app_hears, f)), self.sim._receive, window)
        self.packets = []
        self.lcd = LCDDisplay(self)

    def write(self, packet):        # what the driver thinks is USB
        self.packets.append(packet)

    def show(self, img):
        self.lcd.screen(img)
        self.app.send(self.packets)
        self.packets = []

    def to_board(self, frame):
        self.frames += 1
        if self.frames not in self.lose:
            self.air.append((self.board.receive, frame))

    def app_hears(self, frame):
        self.keys += self.app.receive(frame)

    def run(self):
        while self.air:
            self.most_waiting = max(self.most_waiting, sum(1 for to, _ in self.air if to == self.board.receive))
            to, frame = self.air.popleft()
            to(frame)


def page(text):
    img = Image.new('1', (WIDTH, HEIGHT), 0)
    draw = ImageDraw.Draw(img)
    draw.text((10, 10), text, fill=1)
    draw.line((0, HEIGHT - 1, WIDTH - 1, 40), fill=1)
    draw.rectangle((WIDTH - 9, 60, WIDTH - 1, 90), fill=1)
    return img


class SessionTest(unittest.TestCase):
    def same(self, radio, img):
        self.assertTrue(radio.app.is_done)
        self.assertEqual(radio.sim.glass().tobytes(), img.tobytes())

    def test_the_picture_arrives(self):
        for size in (55, 60, 182, 244, 512):
            radio = Radio(size)
            radio.run()
            for img in (page('one'), page('two'), Image.frombytes('1', (WIDTH, HEIGHT), random.Random(size).randbytes(8100))):
                radio.show(img)
                radio.run()
                self.same(radio, img)

    def test_nothing_is_sent_before_hello(self):
        radio = Radio()
        radio.show(page('early'))
        self.assertEqual(radio.frames, 0)
        radio.run()
        self.same(radio, page('early'))

    def test_never_more_than_the_window(self):
        radio = Radio(55, window=3)
        radio.show(page('steady'))
        radio.run()
        self.assertEqual(radio.most_waiting, 3)
        self.same(radio, page('steady'))

    def test_a_lost_frame_is_noticed_and_put_right(self):
        radio = Radio()
        radio.run()
        radio.lose = {2}
        radio.show(page('gap'))
        radio.run()
        self.assertTrue(radio.app.needs_everything)
        self.assertNotEqual(radio.sim.glass().tobytes(), page('gap').tobytes())
        radio.lcd = LCDDisplay(radio)       # forget what was sent
        radio.show(page('gap'))
        radio.run()
        self.assertFalse(radio.app.needs_everything)
        self.same(radio, page('gap'))

    def test_losing_the_last_frame_leaves_it_waiting(self):
        """So the app must give up after a few seconds. See protocol/link.md."""
        radio = Radio()
        radio.run()
        radio.lose = {1}
        radio.app.send([bytes([0x4A, 0, 64, 0, 1]).ljust(64, b'\0')])
        radio.run()
        self.assertFalse(radio.app.is_done)

    def test_keys(self):
        radio = Radio()
        radio.run()
        radio.sim.press('mute')
        sent = [bytes(radio.sim._events.get_nowait()) for _ in range(2)]
        for packet in sent:
            radio.board.key(packet)
        radio.board.key(b'not a key at all')
        radio.run()
        self.assertEqual(radio.keys, sent)

    def test_pulling_out_the_dial_pad(self):
        radio = Radio()
        radio.run()
        radio.board.set_pad(link.NO_PAD)
        radio.show(page('nobody is looking'))
        radio.run()
        self.assertEqual((radio.app.pad, radio.sim.rows_received), (link.NO_PAD, 0))
        self.assertTrue(radio.app.is_done)
        radio.board.set_pad(link.READY)
        radio.run()
        self.assertTrue(radio.app.needs_everything)

    def test_the_numbers_go_round(self):
        radio = Radio()
        radio.run()
        for n in range(600):
            radio.show(page(str(n)))
            radio.run()
        self.assertGreater(radio.frames, 600)
        self.assertFalse(radio.app.needs_everything)
        self.same(radio, page('599'))

    def test_a_board_that_makes_no_sense(self):
        for frame in ('00' '010302' '0801', '00' '0103' '010001', '00' '020105'):
            with self.subTest(frame), self.assertRaises(link.BadFrame):
                link.App(lambda f: None).receive(bytes.fromhex(frame))

    def test_frames_too_small_to_use(self):
        with self.assertRaises(ValueError):
            Radio(20).show(page('x'))


if __name__ == '__main__':
    unittest.main()

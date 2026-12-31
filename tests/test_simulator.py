"""Run with: python3 -m unittest discover tests"""
import os
import sys
import tempfile
import unittest

import usb.core
from PIL import Image, ImageChops, ImageDraw

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))

from cisco_8831_dcu import CiscoDCU, KeypressListener
from simulator import HEIGHT, KEY_CODES, ProtocolError, SimulatedDCU, WIDTH


def lopsided_image():
    """Different at every edge, so a flip or an offset cannot go unnoticed"""
    img = Image.new('1', (WIDTH, HEIGHT), 0)
    draw = ImageDraw.Draw(img)
    draw.rectangle((0, 0, 9, 4), fill=1)
    draw.line((WIDTH - 1, 30, WIDTH - 1, HEIGHT - 1), fill=1)
    draw.line((20, 10, 300, 150), fill=1)
    draw.text((40, 100), 'left to right', fill=1)
    return img


class SimulatorTest(unittest.TestCase):
    def setUp(self):
        self.sim = SimulatedDCU()
        plug = self.sim.plugged_in()
        plug.__enter__()
        self.addCleanup(plug.__exit__, None, None, None)

    def connect(self):
        dcu = CiscoDCU()
        self.addCleanup(dcu.close)
        return dcu

    def test_known_packet(self):
        # Built by hand from the protocol notes, without the driver
        packet = bytearray(64)
        packet[0:10] = bytes([0x42, 0, 0x40, 0, 0, 0, 7, 0, 0x8c, 0x01])
        packet[10] = 0x80
        self.sim._receive(bytes(packet))
        self.assertTrue(self.sim.pixel(WIDTH - 1, 7))
        self.assertEqual(self.sim.glass().getbbox(), (WIDTH - 1, 7, WIDTH, 8))

    def test_startup(self):
        self.connect()
        self.assertTrue(self.sim.backlight)
        self.assertEqual(self.sim.contrast, 15)
        self.assertIsNone(self.sim.glass().getbbox())

    def test_picture_arrives_the_right_way_round(self):
        dcu = self.connect()
        img = lopsided_image()
        dcu.lcd.screen(img)
        self.assertIsNone(ImageChops.logical_xor(img, self.sim.glass()).getbbox())

    def test_every_key(self):
        dcu = self.connect()
        self.assertEqual(set(KEY_CODES), set(KeypressListener.KEY_MAP.values()))
        for name, code in KEY_CODES.items():
            self.sim.press(name)
            self.assertEqual(dcu.get_keypress(timeout=2), {'key': name, 'code': code})
        self.assertIsNone(dcu.get_keypress(timeout=0.1))

    def test_led_bytes_are_reported_as_sent(self):
        dcu = self.connect()
        dcu.led.mute(0x030201)
        self.assertEqual(self.sim.led, bytes([1, 2, 3, 0]))

    def test_different_usb_id_is_not_found(self):
        with SimulatedDCU(pid=0x1234).plugged_in():
            with self.assertRaises(RuntimeError):
                CiscoDCU()

    def test_real_find_is_put_back(self):
        faked = usb.core.find
        with SimulatedDCU().plugged_in():
            self.assertIsNot(usb.core.find, faked)
        self.assertIs(usb.core.find, faked)

    def test_bad_packets_are_refused(self):
        for bad in (b'\x42', bytes(64), b'\x99\x00\x40' + bytes(61),
                    b'\x42\x00\x40\x00\x00\x00\xa2\x00\x8c\x01' + bytes(54)):
            with self.assertRaises(ProtocolError):
                self.sim._receive(bad)

    def test_screenshot(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'shot.png')
            self.sim.save(path, scale=3)
            with Image.open(path) as shot:
                self.assertEqual(shot.size, (WIDTH * 3, HEIGHT * 3))
            self.assertEqual(os.listdir(folder), ['shot.png'])


if __name__ == '__main__':
    unittest.main()

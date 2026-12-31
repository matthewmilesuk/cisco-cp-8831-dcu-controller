"""Bugs found in the driver, kept here so they stay fixed"""
import os
import re
import signal
import sys
import threading
import unittest

from PIL import Image, ImageChops, ImageDraw, ImageOps

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))

from cisco_8831_dcu import CiscoDCU
from simulator import HEIGHT, SimulatedDCU, WIDTH


def picture():
    img = Image.new('1', (WIDTH, HEIGHT), 0)
    draw = ImageDraw.Draw(img)
    draw.rectangle((5, 20, 90, 60), fill=1)
    draw.text((10, 100), 'hello', fill=1)
    return img


class DriverFixesTest(unittest.TestCase):
    def setUp(self):
        self.sim = SimulatedDCU()
        plug = self.sim.plugged_in()
        plug.__enter__()
        self.addCleanup(plug.__exit__, None, None, None)
        self.dcu = CiscoDCU()
        self.addCleanup(self.dcu.close)

    def rows_sent_for(self, img):
        before = self.sim.rows_received
        self.dcu.lcd.screen(img)
        return self.sim.rows_received - before

    def assertShows(self, img):
        self.assertIsNone(ImageChops.logical_xor(img, self.sim.glass()).getbbox())

    def test_unchanged_screen_sends_nothing(self):
        self.dcu.lcd.screen(picture())
        self.assertEqual(self.rows_sent_for(picture()), 0)

    def test_one_changed_row_sends_one_row(self):
        self.dcu.lcd.screen(picture())
        changed = picture()
        changed.putpixel((200, 30), 1)
        self.assertEqual(self.rows_sent_for(changed), 1)
        self.assertShows(changed)

    def test_mirrored_screen_is_not_skipped(self):
        self.dcu.lcd.screen(picture())
        mirrored = ImageOps.mirror(picture())
        self.dcu.lcd.screen(mirrored)
        self.assertShows(mirrored)

    def test_wake_restores_the_screen(self):
        for message in (True, False):
            with self.subTest(message=message):
                self.dcu.lcd.screen(picture())
                self.dcu.set_sleep_screen(show_message=message)
                self.assertFalse(self.sim.backlight)
                self.dcu.wake_from_sleep()
                self.assertTrue(self.sim.backlight)
                self.assertShows(picture())

    def test_ctrl_c_works_while_waiting_for_a_key(self):
        timer = threading.Timer(0.1, os.kill, (os.getpid(), signal.SIGINT))
        timer.start()
        self.addCleanup(timer.join)
        with self.assertRaises(KeyboardInterrupt):
            self.dcu.get_keypress(timeout=2)

    def test_udev_rules_do_not_overlap(self):
        readme = os.path.join(os.path.dirname(__file__), '..', 'README.md')
        with open(readme, encoding='utf-8') as f:
            rules = re.findall(r'ATTRS\{idProduct\}=="(\w+)", MODE="(\w+)"', f.read())
        self.assertEqual(dict(rules), {'0009': '0666', '00ff': '0660'})
        self.assertEqual(len(rules), 2)


if __name__ == '__main__':
    unittest.main()

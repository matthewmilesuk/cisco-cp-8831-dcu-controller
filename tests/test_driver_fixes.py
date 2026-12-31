"""Bugs found in the driver, kept here so they stay fixed"""
import os
import re
import signal
import sys
import threading
import time
import unittest
from unittest import mock

from PIL import Image, ImageChops, ImageDraw, ImageOps

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))

import usb.core

import cisco_8831_dcu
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

    def test_wake_keeps_what_was_drawn_while_asleep(self):
        for message in (True, False):
            with self.subTest(message=message):
                self.dcu.lcd.screen(picture())
                self.dcu.set_sleep_screen(show_message=message)
                newer = ImageOps.mirror(picture())
                self.dcu.lcd.screen(newer)
                self.dcu.wake_from_sleep()
                self.assertShows(newer)

    def test_close_releases_the_device(self):
        self.assertTrue(self.sim.claimed)
        self.dcu.close()
        self.assertFalse(self.sim.claimed)

    def test_contrast_stays_in_range(self):
        for asked, sent in ((0, 1), (-5, 1), (22, 22), (31, 30), (255, 30)):
            self.dcu.lcd.contrast(asked)
            self.assertEqual(self.sim.contrast, sent)

    def test_only_one_bit_images_are_accepted(self):
        for mode in ('L', 'RGB'):
            with self.assertRaises(ValueError):
                self.dcu.lcd.screen(Image.new(mode, (WIDTH, HEIGHT)))

    def test_sleeping_again_without_a_message(self):
        self.dcu.lcd.screen(picture())
        self.dcu.set_sleep_screen()
        self.dcu.wake_from_sleep(restore_screen=False)
        message = self.sim.glass()
        self.dcu.set_sleep_screen(show_message=False)
        self.dcu.wake_from_sleep()
        self.assertShows(message)

    def test_udev_rules(self):
        readme = os.path.join(os.path.dirname(__file__), '..', 'PYTHON.md')
        with open(readme, encoding='utf-8') as f:
            rules = re.findall(r'ATTRS\{idProduct\}=="(\w+)", MODE="(\w+)"', f.read())
        self.assertEqual(dict(rules), {'0009': '0660', '00ff': '0600'})
        self.assertEqual(len(rules), 2)


class StartupTest(unittest.TestCase):
    def test_keys_pressed_before_the_program_started_are_dropped(self):
        for _ in range(10):
            sim = SimulatedDCU()
            sim.press('1')
            sim.press('2')
            with sim.plugged_in(), CiscoDCU() as dcu:
                self.assertIsNone(dcu.get_keypress(timeout=0.05))
                sim.press('3')
                self.assertEqual(dcu.get_keypress(timeout=2)['key'], '3')


class UnplugTest(unittest.TestCase):
    def connect(self, **kwargs):
        self.sim = SimulatedDCU()
        plug = self.sim.plugged_in()
        plug.__enter__()
        self.addCleanup(plug.__exit__, None, None, None)
        fast = mock.patch.object(cisco_8831_dcu, 'RECONNECT_INTERVAL', 0.02)
        fast.start()
        self.addCleanup(fast.stop)
        self.dcu = CiscoDCU(**kwargs)
        self.addCleanup(self.dcu.close)

    def wait_until(self, condition):
        deadline = time.time() + 5
        while not condition():
            self.assertLess(time.time(), deadline, 'took too long')
            time.sleep(0.01)

    def unplug(self):
        self.sim.unplug()
        self.wait_until(lambda: not self.dcu.is_connected)

    def plug_in(self):
        self.sim.plug_in()
        self.wait_until(lambda: self.dcu.is_connected
                        and self.dcu._output._ep is not None)

    def assertShows(self, img):
        self.assertIsNone(ImageChops.logical_xor(img, self.sim.glass()).getbbox())

    def test_failed_start_lets_go_of_the_device(self):
        sim = SimulatedDCU()
        with sim.plugged_in(), \
                mock.patch.object(cisco_8831_dcu.LCDDisplay, 'clear', side_effect=OSError):
            with self.assertRaises(OSError):
                CiscoDCU()
        self.assertFalse(sim.claimed)

    def test_unplug_is_noticed(self):
        self.connect()
        self.assertTrue(self.dcu.is_connected)
        self.unplug()
        with self.assertRaises(usb.core.USBError):
            self.dcu.lcd.screen(picture())
        self.sim.plug_in()
        time.sleep(0.2)
        self.assertFalse(self.dcu.is_connected)

    def test_everything_comes_back(self):
        self.connect(reconnect=True)
        self.dcu.lcd.screen(picture())
        self.dcu.lcd.contrast(22)
        self.dcu.led.mute(0x030201)
        for _ in range(3):
            self.unplug()
            self.assertIsNone(self.dcu.get_keypress(timeout=0.01))
            self.plug_in()
            self.assertShows(picture())
            self.assertTrue(self.sim.backlight)
            self.assertEqual(self.sim.contrast, 22)
            self.assertEqual(self.sim.led, bytes([1, 2, 3, 0]))
            self.sim.press('top1')
            self.assertEqual(self.dcu.get_keypress(timeout=2)['key'], 'top1')

    def test_drawing_while_unplugged_is_not_lost(self):
        self.connect(reconnect=True)
        self.dcu.lcd.screen(picture())
        self.unplug()
        newer = ImageOps.mirror(picture())
        self.dcu.lcd.screen(newer)
        self.dcu.lcd.backlight(0)
        self.plug_in()
        self.assertShows(newer)
        self.assertFalse(self.sim.backlight)

    def test_drawing_right_through_an_unplug(self):
        self.connect(reconnect=True)
        stop = threading.Event()
        failures = []

        def draw():
            flip = False
            while not stop.is_set():
                flip = not flip
                try:
                    self.dcu.lcd.screen(ImageOps.mirror(picture()) if flip else picture())
                except Exception as e:
                    failures.append(e)
                    return

        thread = threading.Thread(target=draw)
        thread.start()
        try:
            for _ in range(5):
                time.sleep(0.05)
                self.unplug()
                self.plug_in()
        finally:
            stop.set()
            thread.join()
        self.assertEqual(failures, [])
        self.dcu.lcd.screen(picture())
        self.assertShows(picture())

    def test_close_while_unplugged(self):
        self.connect(reconnect=True)
        self.unplug()
        self.dcu.close()
        self.assertFalse(self.dcu.keypress._thread.is_alive())
        self.sim.plug_in()
        time.sleep(0.1)
        self.assertFalse(self.sim.claimed)


if __name__ == '__main__':
    unittest.main()

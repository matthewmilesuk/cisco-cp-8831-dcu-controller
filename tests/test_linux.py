"""Softkey for Linux, on a simulated dial pad"""
import base64
import json
import os
import queue
import sys
import tempfile
import threading
import time
import unittest
from contextlib import contextmanager
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / 'linux')]

import health       # noqa: E402
import pages        # noqa: E402
import plugins      # noqa: E402
import softkey      # noqa: E402
from simulator import SimulatedDCU      # noqa: E402

WELL = {'name': 'server', 'address': '192.0.2.7', 'problems': [], 'remark': 'All well, up 3 days'}


def wait(what, until):
    end = time.monotonic() + 15
    while time.monotonic() < end:
        if until():
            return
        time.sleep(0.02)
    raise AssertionError(f'Gave up waiting: {what}')


def write_plugin(folder, name, script, **extra):
    inside = Path(folder) / 'plugins' / name
    inside.mkdir(parents=True)
    manifest = {'id': name, 'name': name.title(), 'run': ['sh', 'plugin.sh'], 'pages': [{'id': 'p', 'name': 'Page'}], **extra}
    (inside / 'plugin.json').write_text(json.dumps(manifest))
    (inside / 'plugin.sh').write_text(script)


class LinuxTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        real = health.check
        health.check = lambda: dict(WELL)
        self.addCleanup(setattr, health, 'check', real)

    def config(self, text=''):
        path = Path(self.folder) / 'config.toml'
        path.write_text(text)
        return softkey.Config(path)

    @contextmanager
    def running(self, config='', plug_in=True):
        sim = SimulatedDCU()
        if not plug_in:
            sim.unplug()
        app = softkey.Softkey(self.config(config))
        with sim.plugged_in():
            if not plug_in:
                sim.unplug()
            thread = threading.Thread(target=app.run)
            thread.start()
            try:
                if plug_in:
                    wait('the first screen', lambda: app.dcu and self.shows(sim, app))
                yield app, sim
            finally:
                app.stop()
                thread.join(10)
                self.assertFalse(thread.is_alive())

    @staticmethod
    def shows(sim, app):
        """The glass, as decoded by the simulator, is the page as drawn"""
        return sim.glass().tobytes() == app.picture().tobytes()

    def test_works_with_no_settings(self):
        with self.running() as (app, sim):
            self.assertEqual(app.route, 'home')
            self.assertTrue(sim.backlight)
            sim.press('top1')
            wait('the load page', lambda: app.route != 'home' and app.route[0].pages.get('load', {}).get('bars'))
            wait('it on the glass', lambda: self.shows(sim, app))
            sim.press('enter')
            wait('home', lambda: app.route == 'home')
        # Nothing old is left behind
        self.assertFalse(sim.backlight)
        self.assertIsNone(sim.glass().getbbox())

    def test_more_and_number_keys(self):
        with self.running() as (app, sim):
            sim.press('2')      # does nothing from home
            sim.press('top4')
            wait('More', lambda: app.route == 'more')
            sim.press('2')
            wait('the stopwatch', lambda: app.route[1:] == ('stopwatch',))
            sim.press('top2')
            wait('it to run', lambda: app.route[0].pages.get('stopwatch', {}).get('keys', [''])[0] == 'Stop')
            sim.press('top1')
            wait('home', lambda: app.route == 'home')

    def test_first_key_in_the_dark_only_lights_it(self):
        with self.running() as (app, sim):
            app.last_use -= 16 * 60
            wait('dark', lambda: not sim.backlight)
            sim.press('top4')
            wait('light', lambda: sim.backlight)
            self.assertEqual(app.route, 'home')

    def test_unplugged_and_put_back(self):
        with self.running(plug_in=False) as (app, sim):
            time.sleep(0.3)
            self.assertIsNone(app.dcu)
            sim.plug_in()
            wait('it to be found', lambda: app.dcu and self.shows(sim, app))
            sim.unplug()
            time.sleep(0.2)
            sim.plug_in()
            wait('the screen to return', lambda: sim.backlight and self.shows(sim, app))

    def test_servers(self):
        with self.running('[keys]\nsoft3 = "servers/all"\n[plugins.servers]\non = true\nservers = """\nGone = 127.0.0.1:9\n"""') as (app, sim):
            app.last_use -= 16 * 60
            wait('the news', lambda: any(p.alert == 'Gone is down' for p in app.plugins))
            wait('light for the news', lambda: sim.backlight)
            sim.press('top3')
            wait('the tile', lambda: app.route != 'home' and app.route[0].pages.get('all', {}).get('tiles') == [{'text': 'Gone', 'state': 'bad'}])

    def test_a_new_problem_lights_the_screen(self):
        with self.running() as (app, sim):
            app.last_use -= 16 * 60
            wait('dark', lambda: not sim.backlight)
            calm = app.home().tobytes()
            app.events.put(('health', {**WELL, 'problems': ['nginx failed']}))
            wait('light', lambda: sim.backlight)
            self.assertNotEqual(app.home().tobytes(), calm)

    def test_badly_behaved_plugins(self):
        write_plugin(self.folder, 'crash', 'echo oops; exit 3')
        write_plugin(self.folder, 'stuck', 'sleep 60 & sleep 60')
        write_plugin(self.folder, 'silly', '''
            echo '[]'; echo 'null'; echo '{"type":"page","page":"nope","content":{}}'; echo '{"type":"page","page":"p","content":5}'
            echo '{"type":"page","page":"p","content":{"title":7,"big":["x"],"lines":"no","bars":[1,{"value":"x"},{"value":1e999}],"tiles":{"a":1},"keys":9,"image":"!!"}}'
            cat >/dev/null''')
        on = ''.join(f'[plugins.{name}]\non = true\n' for name in ('crash', 'stuck', 'silly'))
        with self.running('[keys]\nsoft1 = "silly/p"\n' + on) as (app, sim):
            by_id = {p.id: p for p in app.plugins}
            wait('the crash', lambda: by_id['crash'].problem == 'Stopped with error 3')
            for _ in range(5000):
                by_id['stuck'].send({'type': 'refresh', 'page': 'p'})
            sim.press('top1')
            wait('the silly page', lambda: app.route == (by_id['silly'], 'p') and by_id['silly'].pages)
            wait('it to be drawn', lambda: self.shows(sim, app))
            app._retry[by_id['crash']] = 0
            wait('another try', lambda: by_id['crash'].run_number > 1 and by_id['crash'].problem)
            started = time.monotonic()
        self.assertLess(time.monotonic() - started, 5)

    def test_others_stay_off_until_turned_on(self):
        write_plugin(self.folder, 'extra', 'cat')
        app = softkey.Softkey(self.config())
        self.assertEqual({p.id for p in app.plugins if app.config.is_on(p)}, {'clock', 'this-computer'})
        app = softkey.Softkey(self.config('[plugins.clock]\non = false\n[plugins.extra]\non = true'))
        self.assertEqual({p.id for p in app.plugins if app.config.is_on(p)}, {'extra', 'this-computer'})
        self.assertIsNone(app.page_on('soft2'))

    def test_bad_settings_say_what_is_wrong(self):
        for text in ('[screen', 'screen = 1', '[screen]\ncontrast = 99', '[screen]\ndim_after = "x"', '[keys]\nsoft4 = "a/b"', 'usb_id = "hello"', 'usb_id = 5'):
            with self.assertRaises(softkey.BadConfig, msg=text):
                self.config(text)
        remarks = softkey.Softkey(self.config('[keys]\n1 = "a/b"\n2 = 5\n[plugins.nope]\non = true\n[plugins.clock]\ncolour = "red"')).remarks
        self.assertEqual(len(remarks), 4, remarks)

    def test_warns_when_a_secret_can_be_read_by_all(self):
        write_plugin(self.folder, 'locked', 'cat', settings=[{'key': 'token', 'label': 'Key', 'kind': 'secret'}])
        config = self.config('[plugins.locked]\ntoken = "s3cret"')
        os.chmod(config.path, 0o640)
        self.assertEqual(softkey.Softkey(config).remarks, [])
        os.chmod(config.path, 0o644)
        remarks = softkey.Softkey(config).remarks
        self.assertEqual(len(remarks), 1)
        self.assertNotIn('s3cret', remarks[0])

    def test_plugin_ids_cannot_point_elsewhere(self):
        for number, name in enumerate(('..', 'a/b', '', None, '-x')):
            write_plugin(self.folder, f'bad{number}', 'cat', id=name)
        found, problems = plugins.find(Path(self.folder) / 'plugins', False, queue.Queue())
        self.assertEqual((found, len(problems)), ([], 5))

    def test_example_settings_are_right(self):
        text = (HERE.parent / 'linux/config.example.toml').read_text()
        self.assertEqual(softkey.Softkey(self.config(text)).remarks, [])
        # and again with everything that is commented out put in
        lines = [line[2:] if line.startswith(('# usb_id', '# 3 =', '# [', '# on', '# every', '# servers', '# """', '# Router', '# Plex', '# Website')) else line for line in text.splitlines()]
        app = softkey.Softkey(self.config('\n'.join(lines)))
        self.assertEqual(app.remarks, [])
        self.assertIsNotNone(app.page_on('3'))

    def test_a_picture_goes_straight_through(self):
        data = bytes(range(256)) * 32
        data = data[:8100]
        self.assertEqual(len(pages.draw({'image': base64.b64encode(data).decode()}).tobytes()), 8100)
        self.assertIsNone(pages.picture(base64.b64encode(data[:-1]).decode()))


class HealthTest(unittest.TestCase):
    def test_looks_at_this_machine(self):
        found = health.check()
        self.assertTrue(found['name'] and found['address'] and found['remark'])
        self.assertIsInstance(found['problems'], list)


if __name__ == '__main__':
    unittest.main()

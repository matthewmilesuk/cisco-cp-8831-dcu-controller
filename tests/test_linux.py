"""Softkey for Linux, on a simulated dial pad"""
import base64
import json
import os
import queue
import re
import shutil
import subprocess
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

    @contextmanager
    def asking(self, confirm='{"soft2":"Restart nginx?","5":"Stop it?"}'):
        """A plugin with keys to confirm, on screen. Gives the app, the dial pad and what the plugin has heard."""
        heard = Path(self.folder) / 'heard'
        write_plugin(self.folder, 'risky', f'''
            echo '{{"type":"page","page":"p","content":{{"big":"Running","keys":["Restart","Look"],"confirm":{confirm}}}}}'
            while read -r line; do
                echo "$line" >> '{heard}'
                case $line in *'"up"'*) echo '{{"type":"page","page":"p","content":{{"confirm":{{"soft2":"Restart Plex?"}}}}}}' ;; esac
            done''')

        def keys():
            messages = [json.loads(line) for line in heard.read_text().splitlines()]
            return [(m['key'], m.get('confirmed')) for m in messages if m['type'] == 'key']
        with self.running('[keys]\nsoft1 = "risky/p"\n[plugins.risky]\non = true') as (app, sim):
            sim.press('top1')
            wait('the page', lambda: app.route != 'home' and app.route[0].pages.get('p') and heard.exists())
            yield app, sim, keys

    def test_confirm_with_the_code(self):
        with self.asking() as (app, sim, keys):
            sim.press('top3')
            wait('an ordinary key', lambda: keys() == [('soft3', None)])
            sim.press('top2')
            wait('the question', lambda: app.question and self.shows(sim, app))
            code = app.question.code
            self.assertRegex(code, r'^\d\d$')
            self.assertNotEqual(code[0], code[1])
            for key in ('up', 'volume_up', 'top3', 'star'):     # none of these do anything
                sim.press(key)
            sim.press(code[0])
            wait('the first digit', lambda: app.question.typed == code[0])
            self.assertEqual(len(keys()), 1)
            sim.press(code[1])
            wait('the key', lambda: keys() == [('soft3', None), ('soft2', True)])
            self.assertIsNone(app.question)
            time.sleep(0.1)     # the code may have ended in 5, and the same key again at once is taken as a bounce
            sim.press('5')      # numbers can need it too
            wait('the next question', lambda: app.question and app.question.text == 'Stop it?')

    def test_confirm_wrong_code(self):
        with self.asking() as (app, sim, keys):
            sim.press('top2')
            wait('the question', lambda: app.question)
            wrong = '12' if app.question.code != '12' else '34'
            for key in (*wrong, *'5678'):       # the extra ones are swallowed too
                sim.press(key)
            wait('it to say so', lambda: app.question.why_not == 'That was not the code' and self.shows(sim, app))
            sim.press('top1')
            wait('the page again', lambda: app.question is None)
            self.assertNotEqual(app.route, 'home')
            sim.press('top3')
            wait('an ordinary key', lambda: keys())
            self.assertEqual(keys(), [('soft3', None)])

    def test_confirm_runs_out_of_time(self):
        with self.asking() as (app, sim, keys):
            sim.press('top2')
            wait('the question', lambda: app.question)
            self.assertAlmostEqual(app.question.ends - time.monotonic(), 15, delta=1)
            code = app.question.code
            sim.press(code[0])
            wait('the first digit', lambda: app.question.typed)
            app.question.ends -= 15
            sim.press(code[1])      # right, but too late
            wait('it to give up', lambda: app.question.why_not == 'Time ran out')
            wait('the page again', lambda: app.question is None)
            self.assertEqual(keys(), [])

    def test_confirm_cancelled(self):
        with self.asking() as (app, sim, keys):
            for key, route in (('top1', 'risky'), ('enter', 'home')):
                sim.press('top2')
                wait('the question', lambda: app.question)
                sim.press(key)
                wait('it to go', lambda: app.question is None)
                self.assertEqual(app.route if route == 'home' else app.route[0].id, route)
            self.assertEqual(keys(), [])

    def test_confirm_dropped_if_the_page_changes(self):
        with self.asking() as (app, sim, keys):
            sim.press('top2')
            wait('the question', lambda: app.question)
            code = app.question.code
            app.question.plugin.send({'type': 'key', 'page': 'p', 'key': 'up'})     # makes it change its mind
            wait('it to be dropped', lambda: app.question and app.question.why_not == 'The page changed')
            for key in code:
                sim.press(key)
            wait('the page again', lambda: app.question is None)
            self.assertEqual(keys(), [('up', None)])

    def test_confirm_when_it_makes_no_sense(self):
        plugin = type('Fake', (), {'pages': {}})()
        def asks(content, key='soft2'):
            plugin.pages = {'p': content}
            return softkey.Question.needed(plugin, 'p', key)
        for content in ({}, {'confirm': None}, {'confirm': {}}, {'confirm': {'soft3': 'Sure?'}}):
            self.assertIsNone(asks(content), content)
        for confirm in ({'soft2': ''}, {'soft2': None}, {'soft2': 5}, ['soft3'], 'soft3', False, 0):
            self.assertEqual(asks({'confirm': confirm}), 'Are you sure?', confirm)
        self.assertIsNone(softkey.Question.needed(plugin, 'not sent yet', 'soft2'))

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

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        for name, value in {'MDSTAT': self.folder / 'mdstat', 'ZFS_POOLS': self.folder / 'zfs', 'SENSORS': self.folder / 'hwmon', '_too_hot': {}}.items():
            self.addCleanup(setattr, health, name, getattr(health, name))
            setattr(health, name, value)
        (self.folder / 'bin').mkdir()
        self.addCleanup(os.environ.__setitem__, 'PATH', os.environ['PATH'])
        os.environ['PATH'] = f'{self.folder}/bin:{os.environ["PATH"]}'

    def write(self, name, text):
        path = self.folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def command(self, name, script):
        self.write(f'bin/{name}', f'#!/bin/sh\n{script}\n').chmod(0o755)

    def test_silent_where_there_is_nothing_to_check(self):
        self.command('zpool', 'echo asked > "$0.asked"')
        for look in (health.unhealthy_pools, health.degraded_raid, health.high_temperatures):
            self.assertEqual(list(look()), [])
        self.assertFalse((self.folder / 'bin/zpool.asked').exists(), 'zpool should not run without ZFS')
        # ZFS but no pools, RAID but no arrays, sensors but no temperatures
        (self.folder / 'zfs').mkdir()
        self.write('mdstat', 'Personalities : \nunused devices: <none>\n')
        self.write('hwmon/hwmon0/name', 'ups\n')
        for look in (health.unhealthy_pools, health.degraded_raid, health.high_temperatures):
            self.assertEqual(list(look()), [])

    def test_zfs_from_the_kernel(self):
        """As in the service, where zpool is not allowed to ask"""
        self.command('zpool', 'echo "Permission denied the ZFS utilities must be run as root." >&2; exit 1')
        self.write('zfs/tank/state', 'ONLINE\n')
        self.write('zfs/backup/state', 'ONLINE\n')
        self.assertEqual(list(health.unhealthy_pools()), [])
        self.write('zfs/tank/state', 'DEGRADED\n')
        self.write('zfs/backup/state', 'SUSPENDED\n')
        self.assertEqual(list(health.unhealthy_pools()), ['Pool backup is suspended', 'Pool tank is degraded'])

    def test_zfs_from_zpool(self):
        self.write('zfs/tank/state', 'ONLINE\n')
        self.command('zpool', '[ "$*" = "status -x" ] && echo "all pools are healthy"')
        self.assertEqual(list(health.unhealthy_pools()), [])
        self.command('zpool', """cat <<'END'
  pool: tank
 state: ONLINE
status: One or more devices has experienced an unrecoverable error.
config:

\tNAME        STATE     READ WRITE CKSUM
\ttank        ONLINE       0     0     0
\t  sda       ONLINE       0     0     4

errors: No known data errors

  pool: old
 state: FAULTED
END""")
        self.assertEqual(list(health.unhealthy_pools()), ['Pool tank has errors', 'Pool old is faulted'])

    def test_raid(self):
        self.write('mdstat', """Personalities : [raid1] [raid6] [raid5] [raid4]
md0 : active raid1 sdb1[1] sda1[0]
      1046528 blocks super 1.2 [2/2] [UU]
      bitmap: 0/8 pages [0KB], 65536KB chunk

md1 : active raid1 sdb2[1](F) sda2[0]
      1046528 blocks super 1.2 [2/1] [U_]
      bitmap: 1/8 pages [4KB], 65536KB chunk

md2 : active raid5 sde1[4] sdd1[1] sdc1[0]
      20953088 blocks super 1.2 level 5, 512k chunk, algorithm 2 [3/2] [UU_]
      [==>..................]  recovery = 12.6% (1331200/10476544) finish=0.8min speed=190171K/sec

md3 : active raid1 sdg1[1] sdf1[0]
      1046528 blocks super 1.2 [2/2] [UU]
      [=>...................]  check =  8.0% (84000/1046528) finish=0.1min speed=84000K/sec

md4 : active raid0 sdh1[1] sdi1[0]
      2093056 blocks super 1.2 512k chunks

md5 : inactive sdj1[0](S)
      1046528 blocks super 1.2

md127 : inactive sdk[0](S)
      5201 blocks super external:imsm

unused devices: <none>
""")
        self.assertEqual(list(health.degraded_raid()), ['RAID md1 is missing a disk', 'RAID md2 is rebuilding', 'RAID md5 is not working'])

    def sensor(self, number, kind, now, **limits):
        self.write(f'hwmon/hwmon{number}/name', kind + '\n')
        for name, value in {'input': now, **limits}.items():
            self.write(f'hwmon/hwmon{number}/temp1_{name}', f'{value}\n')

    def look_twice(self):
        list(health.high_temperatures())
        return list(health.high_temperatures())

    def test_temperatures(self):
        self.sensor(0, 'coretemp', 94_000, max=80_000, crit=100_000)        # busy, but as designed
        self.sensor(1, 'nvme', 60_000, max=81_850, crit=84_850)
        self.sensor(2, 'nct6775', 118_000, max=80_000)                      # nothing connected
        self.sensor(3, 'jc42', 127_000, max=80_000)                         # nonsense
        self.sensor(4, 'mystery', 99_000)                                   # no limit to go by
        self.sensor(5, 'jc42', 50_000, max=0, crit=0)
        self.sensor(6, 'jc42', 'oops', max=50_000)
        self.assertEqual(self.look_twice(), [])
        self.sensor(0, 'coretemp', 96_000, max=80_000, crit=100_000)
        self.sensor(1, 'nvme', 80_000, max=81_850, crit=84_850)
        self.write('hwmon/nvme3/x', '')
        (self.folder / 'hwmon/hwmon1/device').symlink_to('../nvme3')
        self.sensor(7, 'drivetemp', 61_000, max=60_000)
        self.write('hwmon/hwmon7/device/block/sdb/size', '')
        self.sensor(8, 'cpu_thermal', 81_000, crit=110_000)                 # a Raspberry Pi
        self.assertEqual(self.look_twice(), ['Disk nvme3 is too hot', 'Disk sdb is too hot', 'Processor is too hot'])

    def test_a_moment_of_heat_is_not_news(self):
        def at(now):
            self.sensor(0, 'nvme', now, crit=85_000)
            return bool(list(health.high_temperatures()))
        self.assertEqual([at(t) for t in (81_000, 70_000, 81_000, 81_000, 78_000, 76_000, 78_000)],
                         [False, False, False, True, True, False, False])

    def test_one_broken_check_does_not_stop_the_others(self):
        self.write('zfs/tank/state', 'DEGRADED\n')
        self.folder.joinpath('mdstat').mkdir()      # cannot be read
        self.assertIn('Pool tank is degraded', health.check()['problems'])


@unittest.skipUnless(shutil.which('dpkg-deb'), 'needs dpkg-deb')
class PackageTest(unittest.TestCase):
    """What is in the package. Installing it needs root, so that is not done here."""

    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.root = Path(folder.name) / 'root'
        subprocess.run([HERE.parent / 'linux/build-deb.sh', folder.name], check=True, stdout=subprocess.DEVNULL)
        package, = Path(folder.name).glob('*.deb')
        cls.listing = subprocess.run(['dpkg-deb', '-c', package], check=True, capture_output=True, text=True).stdout
        subprocess.run(['dpkg-deb', '-R', package, cls.root], check=True)
        cls.installer = (HERE.parent / 'linux/install.sh').read_text()

    def test_same_files_as_the_installer(self):
        for ours, theirs in (('linux/60-softkey.rules', 'etc/udev/rules.d/60-softkey.rules'), ('linux/softkey.service', 'etc/systemd/system/softkey.service'),
                             ('linux/config.example.toml', 'etc/softkey/config.toml'), ('linux/softkey.py', 'opt/softkey/linux/softkey.py'),
                             ('cisco_8831_dcu.py', 'opt/softkey/cisco_8831_dcu.py'), ('plugins/basics/clock/plugin.sh', 'opt/softkey/plugins/basics/clock/plugin.sh')):
            self.assertEqual((HERE.parent / ours).read_bytes(), (self.root / theirs).read_bytes(), theirs)
        # Every file the program is made of, so a new one is not forgotten
        for ours in (HERE.parent / 'linux').iterdir():
            if ours.suffix in ('.py', '.js'):
                self.assertEqual(ours.read_bytes(), (self.root / 'opt/softkey/linux' / ours.name).read_bytes(), ours.name)
        self.assertNotIn('__pycache__', self.listing)
        for line in self.listing.splitlines():
            self.assertIn(' root/root ', line)
        self.assertRegex(self.listing, r'-rw-r----- .* \./etc/softkey/config\.toml')

    def test_same_commands_as_the_installer(self):
        for name, program in (('usr/bin/softkey', 'softkey.py'), ('usr/sbin/softkey-update', 'update.py')):
            self.assertIn(f' ./{name} -> /opt/softkey/linux/{program}\n', self.listing)
            self.assertIn(f'ln -sf "$app/linux/{program}" /{name}\n', self.installer)
            self.assertRegex(self.listing, rf'-rwxr-xr-x .* \./opt/softkey/linux/{re.escape(program)}\n')
        version = (HERE.parent / 'linux/version.txt').read_text()
        self.assertEqual((self.root / 'opt/softkey/linux/version.txt').read_text(), version)
        self.assertIn(f'Version: {version}', (self.root / 'DEBIAN/control').read_text())

    def test_settings_are_kept(self):
        self.assertIn('/etc/softkey/config.toml', (self.root / 'DEBIAN/conffiles').read_text().split())

    def test_needs_what_the_installer_installs(self):
        wanted = re.search(r'--no-install-recommends \\\n(.*)', self.installer)[1].split()
        depends = re.search(r'^Depends: (.*)', (self.root / 'DEBIAN/control').read_text(), re.M)[1]
        self.assertLessEqual(set(wanted), {part.split()[0] for part in depends.split(', ')})

    def test_purge_leaves_nothing_behind(self):
        kept = re.search(r'^StateDirectory=(.*)', (HERE.parent / 'linux/softkey.service').read_text(), re.M)[1]
        purge = (self.root / 'DEBIAN/postrm').read_text().split('purge)')[1].split(';;')[0]
        self.assertRegex(purge, rf'rm -rf .*/var/lib/{kept}\b')

    def test_same_ping_setting_as_the_installer(self):
        def ping(script):
            return re.search(r'^# Some systems let nobody.*?^esac$', script, re.M | re.S)[0]
        self.assertEqual(ping((self.root / 'DEBIAN/postinst').read_text()), ping(self.installer))

    def test_scripts_are_sound(self):
        for name in ('preinst', 'postinst', 'prerm', 'postrm'):
            subprocess.run(['sh', '-n', self.root / 'DEBIAN' / name], check=True)


if __name__ == '__main__':
    unittest.main()

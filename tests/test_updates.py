"""Updates for Linux: a key made for the test, and a server on this computer standing in for GitHub"""
import base64
import hashlib
import http.server
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / 'linux'), str(HERE)]

import softkey      # noqa: E402
import update       # noqa: E402
import updates      # noqa: E402
import test_linux   # noqa: E402
from test_linux import wait         # noqa: E402

DEB = b'not really a package'


class Key:
    """Signs the way tools/updates.swift does: raw Ed25519 of the exact bytes, in base64"""

    def __init__(self, folder):
        self.folder = Path(folder)
        self.place = self.folder / 'throwaway.pem'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ed25519', '-out', self.place], check=True)
        public = subprocess.run(['openssl', 'pkey', '-in', self.place, '-pubout', '-outform', 'DER'], check=True, capture_output=True).stdout
        self.public = base64.b64encode(public[-32:]).decode()

    def sign(self, data):
        (self.folder / 'signing').write_bytes(data)
        return base64.b64encode(subprocess.run(['openssl', 'pkeyutl', '-sign', '-inkey', self.place, '-rawin', '-in', self.folder / 'signing'],
                                               check=True, capture_output=True).stdout) + b'\n'


class PretendGitHub:
    """files is what it has. A tuple is a redirect. asked is what it was asked for."""

    def __init__(self):
        self.files, self.asked = {}, []
        outer = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                outer.asked.append((self.path, dict(self.headers)))
                has = outer.files.get(self.path.rpartition('/')[2])
                if isinstance(has, tuple):
                    self.send_response(302)
                    self.send_header('Location', has[0])
                    return self.end_headers()
                if isinstance(has, int):
                    return self.send_error(has)
                if has is None:
                    return self.send_error(404)
                self.send_response(200)
                self.end_headers()      # with no length given, as nothing should count on one
                try:
                    self.wfile.write(has)
                except OSError:
                    pass                # it had heard enough

            def log_message(self, *_):
                pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.address = f'http://127.0.0.1:{self.server.server_port}/latest/'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class WithGitHub(unittest.TestCase):
    def setUp(self):
        super().setUp()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.key = Key(folder.name)
        self.github = PretendGitHub()
        self.addCleanup(self.github.close)
        self.source = self.updates()

    def updates(self, installed='0.4.0', **more):
        return updates.Updates(**{'key': self.key.public, 'address': self.github.address, 'is_allowed': lambda url: url.startswith(self.github.address), 'installed': installed, **more})

    def release(self, version='0.5.0', data=DEB, by=None, format=1, **more):
        entry = {'version': version, 'file': f'softkey_{version}_all.deb', 'sha256': hashlib.sha256(data).hexdigest(), 'size': len(data), 'notes': 'New things.', **more}
        listing = json.dumps({'format': format, 'platforms': {'mac': {'version': '9.0', 'file': 'x.dmg'}, 'linux': entry}}, indent=2).encode()
        self.github.files = {'softkey-updates.json': listing, 'softkey-updates.json.sig': (by or self.key).sign(listing), entry['file']: data}
        return entry

    def problem(self, source=None):
        with self.assertRaises(updates.Problem) as caught:
            (source or self.source).look()
        return str(caught.exception)


class LookingTest(WithGitHub):
    def test_only_ever_up(self):
        self.release('0.5.0')
        self.assertEqual(self.source.look().version, '0.5.0')
        for installed in ('0.5.0', '0.5', '0.10.0', '1.0'):
            self.assertIsNone(self.updates(installed).look(), installed)
        self.release('0.10.0')
        self.assertEqual(self.updates('0.9.9').look().version, '0.10.0')

    def test_says_nothing_about_who_is_asking(self):
        self.release()
        self.source.look()
        self.assertEqual([path for path, _ in self.github.asked], ['/latest/softkey-updates.json', '/latest/softkey-updates.json.sig'])
        for _, headers in self.github.asked:
            self.assertEqual(headers.pop('User-Agent'), 'Softkey')
            self.assertLessEqual(set(headers), {'Host', 'Accept-Encoding', 'Connection'})

    def test_signature(self):
        self.release()
        good = dict(self.github.files)
        with tempfile.TemporaryDirectory() as folder:
            self.release(by=Key(folder))
        self.assertEqual(self.problem(), updates.UNSIGNED)
        for change in ({'softkey-updates.json': good['softkey-updates.json'].replace(b'0.5.0', b'0.6.0')}, {'softkey-updates.json': good['softkey-updates.json'] + b'\n'},
                       {'softkey-updates.json.sig': b''}, {'softkey-updates.json.sig': b'!!'}, {'softkey-updates.json.sig': base64.b64encode(bytes(64))},
                       {'softkey-updates.json.sig': base64.b64encode(bytes(65))}, {'softkey-updates.json.sig': None}, {'softkey-updates.json.sig': b'x' * 5000}, {'softkey-updates.json': b' ' * 70000}):
            self.github.files = {**good, **change}
            self.assertEqual(self.problem(), updates.UNSIGNED, change)
        self.github.files = good
        self.assertEqual(self.source.look().version, '0.5.0')

    def test_a_normal_install_takes_no_other_key_or_address(self):
        self.release()
        self.assertEqual(self.problem(self.updates(key=updates.KEY)), updates.UNSIGNED)
        self.assertEqual(self.problem(self.updates(is_allowed=updates.is_github)), updates.UNREACHABLE)
        usual = updates.Updates()
        self.assertEqual((usual.key, usual.address, usual.is_allowed), (updates.KEY, updates.ADDRESS, updates.is_github))
        self.assertEqual(len(base64.b64decode(updates.KEY)), 32)
        # and there is no way in from outside
        for name in ('updates.py', 'update.py'):
            code = (HERE.parent / 'linux' / name).read_text()
            self.assertNotIn('getenv', code)
            self.assertEqual(code.count('os.environ'), 1 if name == 'update.py' else 0)     # only for a proxy
        self.assertTrue((HERE.parent / 'linux/update.py').read_text().startswith('#!/usr/bin/python3 -I'))

    def test_only_goes_to_github(self):
        for url, right in (('https://github.com/x', True), ('https://objects.githubusercontent.com/x', True), ('http://github.com/x', False), ('https://github.com.example/x', False),
                           ('https://githubusercontent.com.example/', False), ('https://github.com@example.com/', False), ('file:///etc/passwd', False), ('https://xgithubusercontent.com/', False)):
            self.assertEqual(updates.is_github(url), right, url)
        self.release()
        for away in (f'http://localhost:{self.github.server.server_port}/latest/softkey-updates.json', 'file:///etc/hostname'):
            before = len(self.github.asked)
            self.github.files['softkey-updates.json'] = (away,)
            self.assertEqual(self.problem(), updates.UNREACHABLE)
            self.assertEqual(len(self.github.asked), before + 1)

    def test_no_releases_and_no_answer(self):
        self.assertEqual(self.problem(), 'No updates yet.')
        self.release()
        self.github.files['softkey-updates.json'] = 500
        self.assertEqual(self.problem(), updates.UNREACHABLE)
        self.assertEqual(self.problem(self.updates(address='http://127.0.0.1:1/', is_allowed=lambda _: True)), updates.UNREACHABLE)

    def test_a_list_that_is_ours_but_wrong(self):
        for wrong in ({'version': '0.5.0-beta'}, {'version': 5}, {'version': '0.5.٠'}, {'version': '1' * 9 + '.0'}, {'file': '../softkey.deb'}, {'file': 'softkey.dmg'}, {'file': '-o.deb'}, {'file': 'a\n.deb'},
                      {'sha256': 'x' * 64}, {'sha256': None}, {'size': 0}, {'size': '9'}, {'size': True}, {'size': updates.BIGGEST + 1}):
            self.release(**{'version': '0.5.0', **wrong})
            self.assertEqual(self.problem(), updates.WRONG, wrong)
        for text in (b'[]', b'{"format":1}', b'{"format":1,"platforms":[]}', b'nonsense', b'\xff', b'[' * 60000):
            self.github.files = {'softkey-updates.json': text, 'softkey-updates.json.sig': self.key.sign(text)}
            self.assertEqual(self.problem(), updates.WRONG, text[:20])
        self.release(format=2)
        self.assertIn('too old', self.problem())
        text = b'{"format":1,"platforms":{"mac":{}}}'
        self.github.files = {'softkey-updates.json': text, 'softkey-updates.json.sig': self.key.sign(text)}
        self.assertEqual(self.problem(), 'No updates yet.')

    def test_download(self):
        entry = self.release()
        new = self.source.look()
        self.assertEqual(self.source.download(new), DEB)
        for data in (DEB[:-1], DEB + b'!', DEB[::-1], b''):
            self.github.files[entry['file']] = data
            with self.assertRaisesRegex(updates.Problem, re.escape(updates.CHANGED)):
                self.source.download(new)
        self.github.files[entry['file']] = None
        with self.assertRaisesRegex(updates.Problem, updates.UNREACHABLE):
            self.source.download(new)

    def test_notes_are_only_words(self):
        self.release(notes='Better\n\x1b[2Jclock\u202e' + 'x' * 900)
        notes = self.source.look().notes
        self.assertTrue(notes.startswith('Better [2Jclockx'))
        self.assertEqual(len(notes), 500)

    def test_agrees_with_the_tool_that_signs(self):
        """It needs a Mac, so its rules are read here rather than run"""
        tool = (HERE.parent / 'tools/updates.swift').read_text()
        version, file = re.findall(r'wholeMatch\(of: #/(.*?)/#\)', tool)
        name = f'softkey_{updates.VERSION}_all.deb'
        self.assertIn('"$out/softkey_${version}_all.deb"', (HERE.parent / 'linux/build-deb.sh').read_text())
        self.assertRegex(updates.VERSION, f'^{version}$')
        self.assertRegex(name, f'^{file}$')
        self.release(updates.VERSION)
        self.assertEqual(self.updates('0.0.1').look().file, name)


class CheckingTest(WithGitHub, test_linux.LinuxTest):
    """From the dial pad and the command line"""
    # Only the ways of running it are wanted from there, not its tests again
    for name in dir(test_linux.LinuxTest):
        if name.startswith('test_'):
            locals()[name] = None

    def check(self, source=None):
        out = io.StringIO()
        with redirect_stdout(out):
            softkey.check_updates(source or self.source)
        return out.getvalue()

    def test_from_the_command_line(self):
        self.assertEqual(self.check(), 'No updates yet.\n')
        self.release()
        with mock.patch.object(updates, 'IS_INSTALLED', True):
            self.assertEqual(self.check(), 'Softkey 0.5.0 is ready. You have 0.4.0.\nNew things.\nTo install it: sudo softkey-update\n')
        self.assertIn('git pull', self.check())
        self.assertEqual(self.check(self.updates('0.5.0')), 'You have the latest version, 0.5.0.\n')
        self.github.files = {'softkey-updates.json': b'{}'}
        with self.assertRaisesRegex(SystemExit, 'signed'):
            self.check()

    def test_from_the_dial_pad(self):
        with self.running() as (app, sim):
            app.updates = self.updates('0.5.0')
            sim.press('top4')
            wait('More', lambda: app.route == 'more' and self.shows(sim, app))
            threading.Event().wait(0.1)         # any quicker looks like the key bouncing
            sim.press('top4')
            wait('About', lambda: app.route == 'about' and self.shows(sim, app))
            self.assertEqual(self.github.asked, [])        # not until someone asks
            self.release()
            sim.press('top2')
            wait('it to look', lambda: app.update == ('You have the latest version', None))
            threading.Event().wait(0.1)
            app.updates = self.source
            sim.press('top2')
            wait('the news', lambda: app.update[1] == '0.5.0')
            wait('it on the glass', lambda: self.shows(sim, app))
            self.assertEqual(app.about()['lines'], ['0.5.0 is ready. To install it:', 'git pull'])
            self.github.files = {'softkey-updates.json': b'{}'}
            threading.Event().wait(0.1)
            sim.press('top2')
            wait('the problem', lambda: app.update == (updates.UNSIGNED, None))
            self.assertEqual(len(app.about()['lines']), 2)
            threading.Event().wait(0.1)
            sim.press('top1')
            wait('More', lambda: app.route == 'more')

    def test_the_daily_check_is_off_until_turned_on(self):
        self.release()
        with mock.patch.object(softkey, 'FIRST_UPDATE_CHECK', 0.1), mock.patch.object(updates, 'Updates', lambda: self.source):
            with self.running() as (app, sim):
                threading.Event().wait(0.6)
                self.assertEqual(self.github.asked, [])
            with self.running('[updates]\ndaily_check = true') as (app, sim):
                app.is_dim = True
                app.set_light()
                wait('the news', lambda: app.update[1] == '0.5.0')
                wait('it on the glass', lambda: self.shows(sim, app))
                self.assertFalse(sim.backlight)         # it can wait until someone looks
                with mock.patch.object(softkey.pages, 'draw') as draw:
                    app.home()
                page, _, note = draw.call_args[0]
                self.assertIsNone(note)
                self.assertEqual(page['lines'], ['All well, up 3 days', 'Softkey 0.5.0 is ready: see More, About'])
        with self.assertRaisesRegex(softkey.BadConfig, 'daily_check'):
            self.config('[updates]\ndaily_check = "yes"')


@unittest.skipUnless(shutil.which('dpkg-deb'), 'needs dpkg-deb')
class CommandTest(WithGitHub):
    """softkey-update, up to where it would change this machine. tests/try_updates.sh goes the rest of the way in a throwaway system."""

    def setUp(self):
        super().setUp()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        for target, value in (('KEPT', self.folder / 'kept'), ('keep_present', mock.Mock()), ('install', mock.Mock(return_value=True)), ('service', lambda: (True, 1))):
            patch = mock.patch.object(update, target, value)
            patch.start()
            self.addCleanup(patch.stop)

    def build(self, version):
        subprocess.run([HERE.parent / 'linux/build-deb.sh', self.folder], check=True, stdout=subprocess.DEVNULL, env={'PATH': '/usr/bin:/bin', 'VERSION': version})
        return (self.folder / f'softkey_{version}_all.deb').read_bytes()

    def go(self, answer='y', kind='package', root=True, source=None):
        """What it said, and what it stopped with"""
        out, end = io.StringIO(), None
        asked = []
        with redirect_stdout(out), mock.patch.object(update.updates, 'how_installed', lambda: kind), mock.patch.object(update.os, 'geteuid', lambda: 0 if root else 1000), \
                mock.patch.object(sys, 'argv', ['softkey-update']):
            try:
                update.main(source or self.source, lambda question: asked.append(question) or answer)
            except SystemExit as e:
                end = e.code
        self.asked = asked
        return out.getvalue(), end

    def test_asks_first(self):
        self.release(data=self.build('0.5.0'))
        for answer in ('', 'n', 'what'):
            said, end = self.go(answer)
            self.assertIn('Softkey 0.5.0 is ready. You have 0.4.0.', said)
            self.assertIn('Nothing was changed.', said)
            self.assertIsNone(end)
        update.install.assert_not_called()
        self.assertNotIn('/latest/softkey_0.5.0_all.deb', [path for path, _ in self.github.asked])
        said, end = self.go('y')
        self.assertIsNone(end)
        self.assertTrue(said.endswith('Softkey 0.5.0 is installed.\n'))
        update.install.assert_called_once()
        self.assertNotIn('install.sh', said)
        self.assertIn('install.sh', self.go('n', kind='script')[0])

    def test_nothing_to_do(self):
        self.assertEqual(self.go(), ('No updates yet.\n', None))
        self.release()
        self.assertEqual(self.go(source=self.updates('0.5.0')), ('You have the latest version, 0.5.0.\n', None))
        self.assertIn('sudo', self.go(root=False)[1])
        self.assertIn('git pull', self.go(kind=None)[1])
        self.assertEqual(self.asked, [])

    def test_not_what_was_promised(self):
        self.release(data=self.build('0.5.0'))
        self.github.files['softkey_0.5.0_all.deb'] = self.build('0.5.1')
        self.assertIn('Nothing', self.go('n')[0])
        self.assertIn("isn't what it should be", self.go('y')[1])
        # Properly signed, but the package inside is an older one, or isn't a package
        for data in (self.build('0.3.0'), DEB):
            self.release(data=data)
            self.assertEqual(self.go()[1], updates.CHANGED)
        update.install.assert_not_called()

    def test_no_way_back_means_no_update(self):
        self.release(data=self.build('0.5.0'))
        update.keep_present.return_value = None
        self.assertIn('nothing was changed', self.go()[1])
        update.install.assert_not_called()


if __name__ == '__main__':
    unittest.main()

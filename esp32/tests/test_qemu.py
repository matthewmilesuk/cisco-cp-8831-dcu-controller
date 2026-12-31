"""
The real firmware, on an emulated ESP32-S3 with a pretend dial pad:

    . $IDF_PATH/export.sh && ./fetch.sh && tests/build_qemu.sh all && python3 -m unittest discover -s tests -p test_qemu.py

It has no Wi-Fi and no USB, as QEMU doesn't. Those need a real board.
"""
import http.client
import http.server
import os
import random
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path

from common import ESP, PASSWORD, Site, picture, plugin, read_digits, says
from test_home_assistant import ITEMS, TOKEN, PretendHomeAssistant

BUILD = Path(os.environ.get('SOFTKEY_QEMU_BUILD', ESP / 'build-qemu'))
KEYS = ['Clock', 'Timer', 'Stopwatch', 'More']


@unittest.skipUnless((BUILD / 'flash.bin').exists() and shutil.which('qemu-system-xtensa'), 'needs QEMU and tests/build_qemu.sh')
class BoardTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.port = random.randrange(30000, 40000)
        shutil.copy(BUILD / 'flash.bin', f'{cls.folder.name}/flash.bin')
        console = f'{cls.folder.name}/console'
        cls.qemu = subprocess.Popen(
            ['timeout', '-k', '2', '900', 'qemu-system-xtensa', '-machine', 'esp32s3', '-m', '8M', '-accel', 'tcg,thread=single',
             '-nographic', '-monitor', 'none', '-serial', f'unix:{console},server,nowait', '-drive', f'file={cls.folder.name}/flash.bin,if=mtd,format=raw',
             '-nic', f'user,model=open_eth,hostfwd=tcp:127.0.0.1:{cls.port}-:80'],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cls.lines = []
        cls.console = socket.socket(socket.AF_UNIX)
        for _ in range(100):
            try:
                cls.console.connect(console)
                break
            except OSError:
                time.sleep(0.1)

        def listen():
            with cls.console.makefile('r', errors='replace') as said:
                for line in said:
                    cls.lines.append(line.rstrip())
        threading.Thread(target=listen, daemon=True).start()
        cls.site = Site(cls.port)

    @classmethod
    def tearDownClass(cls):
        cls.qemu.terminate()
        cls.qemu.wait()
        cls.console.close()
        Path(os.environ.get('SOFTKEY_CONSOLE_LOG', '/dev/null')).write_text('\n'.join(cls.lines))
        cls.folder.cleanup()

    def tell(self, line):
        self.console.sendall(f'{line}\n'.encode())

    def pad(self):
        before = len(self.lines)
        self.tell('screen')
        line = self.site.until(lambda: next((line for line in self.lines[before:] if line.startswith('screen ') and len(line) == 16209), None), 'the pretend dial pad')
        _, lit, data = line.split()
        return picture(bytes.fromhex(data)), lit == '1'

    def answers(self, seconds=60):
        def there():
            try:
                return self.site.get('/api/state')[1]
            except (OSError, ValueError, http.client.HTTPException):
                return None
        return self.site.until(there, 'the website', seconds)

    def crashed(self):
        return [line for line in self.lines if 'Guru Meditation' in line or 'abort()' in line or 'assert failed' in line or 'stack overflow' in line or 'makes no sense' in line]

    # In order, on one board, as someone would

    def test_1_first_visit(self):
        site = self.site
        self.assertTrue(self.answers()['needsPassword'])
        self.assertEqual(site.ask('GET', '/api/all')[0], 401)
        site.until(lambda: says(self.pad()[0], {'title': 'Softkey', 'big': '10.0.2.15', 'lines': ['Open that in a web browser to set up']}, KEYS, most=700), 'the address on the screen')
        site.fine('/api/setup/code')
        time.sleep(0.3)
        shown, lit = self.pad()
        self.assertTrue(lit)
        code = read_digits(shown, spaced=True)
        self.assertTrue(says(shown, {'title': 'Setting a password', 'big': f'{code[:3]} {code[3:]}', 'lines': ['Type this on the web page.', "If you didn't ask for it, press any key."]}, ['Cancel']))
        self.assertEqual(site.post('/api/setup', {'code': '1', 'password': PASSWORD})[0], 403)
        started = time.monotonic()
        site.fine('/api/setup', {'code': code, 'password': PASSWORD, 'zone': 'Europe/London'})
        print(f'\nSetting a password took {time.monotonic() - started:.1f} s here')
        status, headers, page = site.ask('GET', '/')
        self.assertEqual((status, headers['Content-Encoding']), (200, 'gzip'))
        self.assertIn("default-src 'none'", headers['Content-Security-Policy'])

    def test_2_login(self):
        self.site.fine('/api/logout')
        self.assertEqual(self.site.get('/api/all')[0], 401)
        self.assertEqual(self.site.post('/api/login', {'password': 'wrong'})[0], 403)
        self.site.fine('/api/login', {'password': PASSWORD})
        self.assertEqual(self.site.ask('POST', '/api/key', {'key': 'ok'}, own=False)[0], 403)
        self.assertEqual(self.site.ask('GET', '/api/all', headers={'Host': 'evil.example'})[0], 403)
        self.assertEqual(self.site.ask('PUT', '/api/key', b'{}')[0], 405)
        self.assertEqual(self.site.get('/api/all')[0], 200)

    def test_3_keys(self):
        site = self.site
        self.tell('key soft2')
        site.until_says({'title': 'Timer', 'detail': 'Type a time', 'big': '0:00'}, ['Back', 'Start', 'Clear'])
        for key in ('1', '3', '0'):
            self.tell(f'key {key}')
        site.until_says({'title': 'Timer', 'detail': 'Type a time', 'big': '1:30'}, ['Back', 'Start', 'Clear'])
        site.until(lambda: self.pad()[0].tobytes() == site.screen().tobytes(), 'the dial pad shows the same')
        site.press('soft3', 'soft1')

    def test_4_plugins(self):
        site = self.site
        found = site.fine('/api/plugin/look', plugin('let n = 0; on("key", key => { if (key === "2") n++; if (key === "9") for (;;); draw() }); const draw = () => show("main", { big: `Hello ${n}` }); draw()'))
        site.fine('/api/plugin/add', {'token': found['token']})
        self.assertFalse(site.plugin('test')['on'])
        site.fine('/api/plugin/switch', {'id': 'test', 'on': True})
        site.press('soft4', site.plugin('test')['pages'][0]['slot'])
        site.until_says({'big': 'Hello 0'})
        site.press('2', '2')
        site.until_says({'big': 'Hello 2'})
        site.press('9')
        site.until(lambda: '2 seconds' in site.plugin('test')['problem'], 'stopped for running on')
        site.fine('/api/plugin/switch', {'id': 'test', 'on': False})
        self.assertFalse(site.plugin('test')['running'])

    def test_5_home_assistant(self):
        site = self.site
        home = PretendHomeAssistant()
        self.addCleanup(home.close)
        address = home.address.replace('127.0.0.1', '10.0.2.2')     # this computer, from inside
        site.fine('/api/plugin/settings', {'id': 'home-assistant', 'values': {'address': address, 'token': TOKEN, 'items': ITEMS, 'player': 'media_player.kitchen'}})
        site.fine('/api/plugin/switch', {'id': 'home-assistant', 'on': True})
        site.press('ok', 'soft4', site.plugin('home-assistant')['pages'][0]['slot'])
        site.until(lambda: home.asked >= 9, 'it asks', 20)
        site.until(lambda: not says(site.screen(), {'title': 'House', 'lines': ['Loading']}), 'the page')
        time.sleep(1)
        site.press('1')
        site.until(lambda: home.states['light.lamp']['state'] == 'on', 'the lamp')
        site.press('ok', 'volumeUp')
        site.until(lambda: home.states['media_player.kitchen']['attributes']['volume_level'] == 0.45, 'the volume')
        self.assertLessEqual(home.most, 4)
        memory = site.plugin('home-assistant')['memory']
        about = site.get('/api/all')[1]['about']
        print(f'\nHome Assistant plugin uses {memory / 1024:.0f} KB. Free: {about["freeMemory"] / 1048576:.1f} of {about["totalMemory"] / 1048576:.1f} MB, and {about["freeFast"] / 1024:.0f} KB fast (least {about["leastFast"] / 1024:.0f})')
        site.fine('/api/plugin/switch', {'id': 'home-assistant', 'on': False})

    def test_6_a_link(self):
        """Over real https, with a certificate made for the tests"""
        data = plugin('show("main", { big: "Linked" })', id='linked')

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(302 if self.path == '/away.zip' else 200)
                if self.path == '/away.zip':
                    self.send_header('Location', 'http://10.0.2.2/plain.zip')
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *_):
                pass

        def serve(certificate, key):
            server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(certificate, key)
            server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
            server.handle_error = lambda *_: None
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
            return server.server_port

        def look(link):
            self.site.fine('/api/plugin/look', {'link': link})
            return self.site.until(lambda: (got := self.site.get('/api/plugin/found')) and not got[1].get('looking') and got, link, 40)

        good = serve(BUILD / 'test-keys/server.pem', BUILD / 'test-keys/server.key')
        status, found = look(f'https://10.0.2.2:{good}/a.zip?key=secret')
        self.assertEqual((status, found.get('source')), (200, 'https://10.0.2.2/a.zip'), found)
        self.site.fine('/api/plugin/add', {'token': found['token']})
        self.assertEqual(look(f'https://10.0.2.2:{good}/away.zip')[0], 400)
        subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-subj', '/CN=10.0.2.2', '-addext', 'subjectAltName=IP:10.0.2.2',
                        '-keyout', f'{self.folder.name}/bad.key', '-out', f'{self.folder.name}/bad.pem'], check=True, capture_output=True)
        status, found = look(f'https://10.0.2.2:{serve(f"{self.folder.name}/bad.pem", f"{self.folder.name}/bad.key")}/a.zip')
        self.assertEqual((status, found['problem']), (400, 'Its certificate is not trusted here'))
        self.site.fine('/api/plugin/remove', {'id': 'linked'})

    def update(self, data):
        return self.site.ask('POST', '/api/update', data)

    def restarted(self, before):
        self.site.until(lambda: sum('Restarting' in line for line in self.lines) > before, 'it restarts', 30)
        time.sleep(2)
        self.answers()
        self.site.fine('/api/login', {'password': PASSWORD})

    def test_7_updates(self):
        site = self.site
        restarts = lambda: sum('Restarting' in line for line in self.lines)
        other = Site(self.port)
        self.assertEqual(other.ask('POST', '/api/update', b'x' * 1000)[0], 401)
        self.assertEqual(self.update(b'x' * 100000)[0], 400)
        firmware = (BUILD / 'softkey.bin').read_bytes()
        self.assertEqual(self.update(firmware[:500000] + b'!' + firmware[500001:])[0], 400)      # damaged
        before = restarts()
        self.assertEqual(self.update(firmware)[0], 200)
        self.restarted(before)
        self.assertIn('new', site.get('/api/all')[1]['about']['updateNews'])
        self.assertEqual(self.update(firmware)[0], 400)                 # not while the last one is being checked
        self.assertIsNotNone(site.plugin('test'))                       # everything is still there
        site.until(lambda: any('works, so it stays' in line for line in self.lines), 'it is kept', 60)
        self.assertEqual(self.crashed(), [])

    @unittest.skipUnless((BUILD / 'broken/softkey.bin').exists(), 'needs tests/build_qemu.sh all')
    def test_8_going_back(self):
        """A new version that crashes is undone by itself"""
        broken = (BUILD / 'broken/softkey.bin').read_bytes()
        started = sum('No network socket' in line or 'Calling app_main' in line for line in self.lines)
        self.assertEqual(self.update(broken)[0], 200)
        self.site.until(lambda: any('abort() was called' in line for line in self.lines), 'it crashes', 60)
        time.sleep(4)
        self.answers()
        self.site.fine('/api/login', {'password': PASSWORD})
        self.assertIn('put back', self.site.get('/api/all')[1]['about']['updateNews'])
        self.assertGreater(sum('Calling app_main' in line for line in self.lines), started)
        self.assertIsNotNone(self.site.plugin('test'))


if __name__ == '__main__':
    unittest.main()

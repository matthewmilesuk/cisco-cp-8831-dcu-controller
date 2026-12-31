"""
The real firmware, on an emulated ESP32-S3 with a pretend dial pad:

    . $IDF_PATH/export.sh && ./fetch.sh && tests/build_qemu.sh && python3 -m unittest discover -s tests -p test_qemu.py

It has no Wi-Fi and no USB, as QEMU doesn't. Those need a real board.
"""
import http.client
import http.server
import json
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

from common import ESP, PASSWORD, Site, keys_for, picture, plugin, read_digits, says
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
             '-nic', f'user,model=open_eth,hostfwd=tcp:127.0.0.1:{cls.port}-:80,hostfwd=tcp:127.0.0.1:{cls.port + 10000}-:8032'],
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
        sizes = {path: len(site.ask('GET', path)[2]) for path in ('/', '/design.css', '/softkey.css', '/app.js', '/inter.woff2')}
        print(f'The website is {sum(sizes.values()) / 1024:.0f} KB as sent: {sizes}')
        self.assertIn('immutable', site.ask('GET', '/inter.woff2')[1]['Cache-Control'])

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

    def test_3b_wifi(self):
        """On the dial pad itself, with pretend networks"""
        self.tell('key ok')
        for key in ('soft4', 'soft4', 'soft2'):
            self.tell(f'key {key}')
            time.sleep(0.3)
        for password, page, keys in (('wrong horse', {'title': 'Home', 'big': 'Not joined', 'lines': ["That password didn't work"]}, ['Networks', '', '', 'Try again']),
                                     ('correct horse', {'title': 'Home', 'big': 'It works', 'lines': ["It's saved for when the cable is out"]}, ['Done'])):
            for key in ('ok', *keys_for(password)[0], 'soft4'):
                self.tell(f'key {key}')
                time.sleep(0.16)      # emulated time runs unevenly, and quicker repeats look like a bouncing key
            self.site.until(lambda: says(self.pad()[0], page, keys), page)
            self.tell('key soft1')
            time.sleep(0.3)
        network = self.site.get('/api/wifi')[1]
        self.assertEqual((network['wifi'], network['kind']), ('Home', 'wired'))
        self.assertFalse(any('horse' in line for line in self.lines))

    def test_3c_bluetooth(self):
        """The messages that a phone app sends, from Espressif's own client"""
        try:
            from provision import Phone
        except (ImportError, KeyError):
            self.skipTest('needs IDF_PATH, protobuf and cryptography')
        import cv2
        import numpy

        def code():
            shown = self.pad()[0].convert('L').point(lambda v: 255 - v)
            said, *_ = cv2.QRCodeDetector().detectAndDecode(numpy.array(shown.resize((1188, 486), 0)))
            return json.loads(said)['pop'] if said.startswith('{') else None

        def press(*keys):
            for key in keys:
                self.tell(f'key {key}')
                time.sleep(0.3)
        press('ok', 'soft4', 'soft4', 'soft2', 'soft3')
        first = self.site.until(code, 'the code', 20)
        self.assertEqual(json.loads(Phone(self.port + 10000).ask('proto-ver', b'?'))['prov']['sec_ver'], 2)
        for wrong in range(3):
            with self.assertRaises(PermissionError):
                Phone(self.port + 10000).start(f'{(int(first) + 1 + wrong) % 1000000:06}')
        self.site.until(lambda: says(self.pad()[0], {'title': 'Bluetooth', 'big': 'Turned off', 'lines': ['Too many wrong codes were tried']}, ['Back', 'New code']), 'it stops')
        with self.assertRaises(OSError):
            Phone(self.port + 10000).start(first)        # even with the right one
        press('soft2')
        second = self.site.until(code, 'another code', 20)
        self.assertNotEqual(first, second)
        phone = Phone(self.port + 10000)
        with self.assertRaises(PermissionError):
            phone.ask('prov-config', b'\x08\x02')     # nothing without the code
        phone = Phone(self.port + 10000)
        phone.start(second)
        self.assertEqual(phone.networks(), [('Home', 'WPA2_PSK'), ('Café'.encode().decode('latin-1'), 'Open'), ('Neighbour <b>5G</b>', 'WPA2_PSK'), ('A network with a name of 32 bits', 'WPA2_PSK'), ('Attic', 'WPA2_PSK')])
        self.assertFalse(phone.join('Home', 'short'))
        self.assertTrue(phone.join('Home', 'wrong horse'))
        self.site.until(lambda: phone.how() == 'failed', 'it says so')
        self.assertTrue(phone.join('Home', 'correct horse'))
        self.site.until(lambda: phone.how() == 'connected', 'it works')
        self.assertNotIn(b'horse', phone.sent)
        self.assertNotIn(second.encode(), phone.sent)
        self.site.until(lambda: any('bluetooth: Stopped' in line for line in self.lines[-60:]), 'off by itself', 20)
        press('soft1')
        self.assertFalse(any(secret in line for line in self.lines if not line.startswith('screen ') for secret in (first, second, 'horse')))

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

    def test_5_time(self):
        """It says which DNS server it was given, and when it last heard the time"""
        about = self.site.get('/api/all')[1]['about']
        self.assertEqual(about['dns'][0], '10.0.2.3')
        clock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(clock.close)
        try:
            clock.bind(('127.0.0.1', 123))
        except PermissionError:
            self.skipTest('only root can be a time server')
        clock.settimeout(30)
        self.site.fine('/api/settings', {'timeServer': '10.0.2.2'})        # this computer, from inside
        asked, where = clock.recvfrom(100)
        seconds = (int(time.time()) + 2208988800).to_bytes(4, 'big') + bytes(4)
        clock.sendto(b'\x24\x01\x00\x00' + bytes(12) + seconds + asked[40:48] + seconds + seconds, where)
        self.site.until(lambda: self.site.get('/api/all')[1]['about'].get('timeAgo', 99) < 20, 'the time')
        self.assertNotEqual(self.site.get('/api/all')[1]['clock'], '')
        self.tell('zones')      # the linker once hid most of them, and only on the board
        found = self.site.until(lambda: next((line for line in self.lines if line.startswith('zones ')), None), 'the zones').split()
        self.assertGreater(int(found[1]), 500)
        self.assertEqual(found[1], found[3])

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

    def test_5_history(self):
        """QEMU has no temperature sensor, so that has to be a gap and not a number"""
        for name, count in (('live', 150), ('hour', 240), ('day', 720)):
            history = self.site.get(f'/api/history?range={name}')[1]
            self.assertEqual((len(history['degrees']), len(history['link']), history['now']), (count, count, 'c'))
            self.assertEqual(set(history['degrees']), {None})
        events = [one['text'] for one in self.site.get('/api/activity')[1]['events']]
        self.assertEqual(events[-1], 'The power came on')
        self.assertIn('Network cable connected', events)
        self.assertNotIn('horse', ' '.join(events))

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

    def test_7_updates_are_checked(self):
        """
        Only what is refused. QEMU stops for good part of the way through storing a whole new version.
        On a real board, "update" and "crash" in the trial build's console go through the rest: see README.md.
        """
        update = lambda site, data: site.ask('POST', '/api/update', data)[0]
        self.assertEqual(update(Site(self.port), b'x' * 1000), 401)
        self.assertEqual(update(self.site, b'x' * 100), 400)
        self.assertEqual(update(self.site, b'x' * 100000), 400)

    def test_8_restarting(self):
        """With a plugin added, which is read as it starts"""
        before = sum('Calling app_main' in line for line in self.lines)
        self.site.fine('/api/restart')
        self.site.until(lambda: sum('Calling app_main' in line for line in self.lines) > before, 'it restarts', 30)
        time.sleep(2)
        self.answers()
        self.assertEqual(self.site.get('/api/all')[0], 401)         # everyone has to sign in again
        self.site.fine('/api/login', {'password': PASSWORD})
        self.assertEqual(self.site.get('/api/activity')[1]['events'][-1]['text'], 'Softkey restarted')     # and nothing from before
        self.assertFalse(self.site.plugin('test')['on'])
        self.site.fine('/api/plugin/switch', {'id': 'test', 'on': True})
        self.site.press('soft4', self.site.plugin('test')['pages'][0]['slot'])
        self.site.until_says({'big': 'Hello 0'})
        self.assertEqual(self.crashed(), [])


if __name__ == '__main__':
    unittest.main()

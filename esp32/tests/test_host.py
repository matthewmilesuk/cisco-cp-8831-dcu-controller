"""
Everything but the board itself, on this computer:

    ./fetch.sh && make -f tests/Makefile && python3 -m unittest discover -s tests -p test_host.py
"""
import gzip
import http.server
import json
import os
import random
import re
import subprocess
import tempfile
import threading
import time
import unittest
import zoneinfo
from base64 import b64encode
from datetime import datetime, timezone
from hashlib import sha256
from pathlib import Path

import cv2
import numpy

from common import ESP, PASSWORD, ROOT, Site, keys_for, differences, pages, picture, plugin, read_digits, says
from test_home_assistant import ITEMS, TOKEN, PretendHomeAssistant

BUILD = Path(os.environ.get('SOFTKEY_BUILD', ESP / 'build-host'))
port = random.randrange(20000, 30000)


class CoreTest(unittest.TestCase):
    def test_parts(self):
        zones = sorted(zoneinfo.available_timezones() - {'localtime', 'Factory'})
        when = [int(datetime(year, month, day, hour, 59, 59, tzinfo=timezone.utc).timestamp())
                for year in (2028, 2029) for month in range(1, 13) for day in (1, 14, 28) for hour in (0, 13)]
        # Either side of the changes in Europe in 2028, and Australia
        when += [1837645199, 1837645200, 1856393999, 1856394000, 1853942399, 1853942400]
        # Rules that follow the moon can't be written this way
        zones = [zone for zone in zones if zone not in ('Africa/Casablanca', 'Africa/El_Aaiun')]
        asked = [(zone, second) for zone in zones for second in when]
        done = subprocess.run([BUILD / 'core', ROOT / 'protocol/vectors'], input=''.join(f'{zone} {second}\n' for zone, second in asked), capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout[:2000])
        for (zone, second), said in zip(asked, done.stdout.splitlines(), strict=True):
            t = datetime.fromtimestamp(second, zoneinfo.ZoneInfo(zone))
            self.assertEqual(said, f'{zone} {t.year}-{t.month}-{t.day} {t.hour}:{t.minute}:{t.second} {t:%A}')

    def test_pages_look_like_linux(self):
        tiles = [{'text': 'Router', 'state': 'ok'}, {'text': 'NAS', 'state': 'bad'}, {'text': 'Lamp', 'state': 'on'}, {'text': 'A very long name indeed'}, {'text': 'Zoë’s café'}]
        cases = [
            ({'title': 'nas-01', 'detail': '14:05', 'big': '192.0.2.10', 'lines': ['All well']}, ['Load', 'Clock', 'Timer', 'More'], None),
            ({'title': 'Clock', 'detail': 'Thu 31 Dec', 'big': '14:05:09'}, ['Back'], None),
            ({'title': 'Servers', 'detail': '1 of 5 down', 'tiles': tiles}, ['Back', 'Check'], None),
            ({'title': 'Load', 'bars': [{'label': 'CPU', 'value': .42}, {'label': 'Memory', 'value': 9, 'text': '6.4 GB'}, {'label': 'Disk', 'value': 'x'}]}, ['Back'], None),
            ({'title': 'x', 'big': '21:30', 'lines': ['one', 'two', 'three']}, ['Back'], 'NAS is down +2'),
            ({'tiles': [{'text': str(i)} for i in range(12)]}, ['Back', '', '', ''], 'A very long note that cannot possibly fit in the box'),
            ({'title': 'Живой', 'lines': ['Привет, мир', 'a' * 80, 5, None]}, [], None),
            ({'title': 5, 'big': ['odd'], 'lines': 'odd', 'bars': {}, 'tiles': None, 'image': 'odd'}, ['Back'], None),
            ({'lines': ['a', 'b', 'c', 'd', 'e', 'f', 'g']}, ['', 'Two'], None)]
        asked = '\n'.join(json.dumps({'page': page, 'keys': keys, 'note': note}) for page, keys, note in cases)
        drawn = subprocess.run([BUILD / 'pages'], input=asked.encode(), capture_output=True, check=True).stdout
        self.assertEqual(len(drawn), 8100 * len(cases))
        for i, (page, keys, note) in enumerate(cases):
            ours = picture(drawn[i * 8100:(i + 1) * 8100])
            if page.get('title') == 5:
                continue        # only has to survive it
            self.assertLessEqual(differences(ours, pages.draw(page, keys, note)), 6, page)


class Running(unittest.TestCase):
    options = ()
    extra = {}

    def setUp(self):
        global port
        port += 1
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.begin()

    def begin(self):
        self.program = subprocess.Popen([BUILD / 'softkey-host', str(port), self.folder.name, *self.options], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, env={**os.environ, **self.extra})
        self.said = []
        ready = threading.Event()

        def listen(program, said):
            for line in program.stdout:
                said.append(line.rstrip('\n'))
                if line == 'ready\n':
                    ready.set()
        threading.Thread(target=listen, args=(self.program, self.said), daemon=True).start()
        self.assertTrue(ready.wait(10))
        self.addCleanup(self.end)
        self.site = Site(port)

    def end(self):
        self.program.kill()
        self.program.wait()
        self.program.stdin.close()
        self.program.stdout.close()

    def tell(self, line):
        self.program.stdin.write(line + '\n')

    def keys(self, *keys):
        """Presses them on the pretend dial pad, at a pace a person could"""
        for key in keys:
            self.tell(f'key {key}')
            time.sleep(0.06)

    def pad(self):
        """What the pretend dial pad is showing, and whether it is lit"""
        before = len(self.said)
        self.tell('screen')
        line = self.site.until(lambda: next((line for line in self.said[before:] if line.startswith('screen ')), None), 'the pretend dial pad')
        _, lit, data = line.split()
        return picture(bytes.fromhex(data)), lit == '1'

    def set_up(self):
        self.site.fine('/api/setup/code')
        code = read_digits(self.pad()[0], spaced=True)
        self.site.fine('/api/setup', {'code': code, 'password': PASSWORD, 'zone': 'Europe/London'})


class FirstTimeTest(Running):
    def test_password(self):
        site = self.site
        self.assertTrue(site.get('/api/state')[1]['needsPassword'])
        for path in ('/api/all', '/api/screen', '/api/wifi', '/api/plugin/found'):
            self.assertEqual(site.ask('GET', path)[0], 401, path)
        for path in ('/api/key', '/api/settings', '/api/plugin/look', '/api/plugin/add', '/api/apikey/make', '/api/restart', '/api/update', '/api/password', '/api/wifi/join'):
            self.assertEqual(site.ask('POST', path, {})[0], 401, path)
        self.assertEqual(site.post('/api/setup', {'code': '', 'password': PASSWORD})[0], 410)
        site.fine('/api/setup/code')
        shown, _ = self.pad()
        code = read_digits(shown, spaced=True)
        self.assertTrue(says(shown, {'title': 'Setting a password', 'big': f'{code[:3]} {code[3:]}', 'lines': ['Type this on the web page.', "If you didn't ask for it, press any key."]}, ['Cancel']))
        wrong = '000000' if code != '000000' else '111111'
        self.assertEqual(site.post('/api/setup', {'code': wrong, 'password': PASSWORD})[0], 403)
        self.assertEqual(site.post('/api/setup', {'code': code, 'password': 'short'})[0], 400)
        site.fine('/api/setup', {'code': code, 'password': PASSWORD})
        self.assertEqual(site.get('/api/all')[0], 200)
        # Not twice
        self.assertEqual(site.post('/api/setup/code')[0], 403)
        self.assertEqual(site.post('/api/setup', {'code': code, 'password': 'another password'})[0], 403)
        kept = Path(self.folder.name, 'settings.json').read_text()
        self.assertNotIn(PASSWORD, kept)
        self.assertGreaterEqual(json.loads(kept)['password']['rounds'], 10000)

    def test_cancelled_at_the_dial_pad(self):
        self.site.fine('/api/setup/code')
        code = read_digits(self.pad()[0], spaced=True)
        self.tell('key 5')
        time.sleep(0.2)
        self.assertEqual(self.site.post('/api/setup', {'code': code, 'password': PASSWORD})[0], 410)

    def test_code_cannot_be_guessed(self):
        self.site.fine('/api/setup/code')
        code = read_digits(self.pad()[0], spaced=True)
        for i in range(5):
            self.assertEqual(self.site.post('/api/setup', {'code': str(i), 'password': PASSWORD})[0], 403)
        self.assertEqual(self.site.post('/api/setup', {'code': code, 'password': PASSWORD})[0], 429)


class DesignTest(unittest.TestCase):
    """The website's looks come from one file, which is never edited here"""

    def test_names_and_colours(self):
        web = ESP / 'web'
        design, ours, script, page = ((web / name).read_text() for name in ('design.css', 'softkey.css', 'app.js', 'index.html'))
        self.assertEqual(sha256(design.encode()).hexdigest(), '6a1f35ea2062f1acc1732466acf7599555a0eaf27434f3607e1aee9c51acb0e9')
        for text in (ours, script):
            for name in set(re.findall(r'--(?:bm|sk)-[a-z0-9-]+', text)):
                self.assertIn(f'{name}:', design + ours, name)
        parts = set(re.findall(r'\.(bm-[a-z]+)', design))
        for name in set(re.findall(r"\bbm-[a-z]+\b", re.sub(r'--bm-[a-z0-9-]+', '', script))):
            self.assertIn(name, parts)
        # No colours but the dial pad's own, in one place
        plain = re.sub(r'--sk-[a-z-]+:#[0-9a-f]{6}', '', ours)
        for text in (plain, script):
            self.assertEqual(re.findall(r"#[0-9a-fA-F]{6}\b|#[0-9a-fA-F]{3}\b|\brgba?\(|\bhsla?\(", text), [])
        # Nothing is fetched from anywhere else
        for text in (design, ours, page.replace('http://www.w3.org/2000/svg', '')):
            self.assertNotIn('http', text)
        self.assertEqual(re.findall(r"(?:fetch|ask|open|url)\(\s*['\"`]https?:", script), [])


class WebsiteTest(Running):
    def setUp(self):
        super().setUp()
        self.set_up()

    def is_home(self, note=None):
        clock = f'{datetime.now(zoneinfo.ZoneInfo("Europe/London")):%H:%M}'
        return says(self.site.screen(), {'title': 'Softkey', 'detail': clock, 'big': '192.0.2.10', 'lines': [' ' if note else 'Wired']}, ['Clock', 'Timer', 'Stopwatch', 'More'], note)

    def test_login(self):
        _, headers, _ = Site(port).ask('POST', '/api/login', {'password': PASSWORD})
        self.assertIn('HttpOnly', headers['Set-Cookie'])
        self.assertIn('SameSite=Strict', headers['Set-Cookie'])
        other = Site(port)
        for _ in range(5):
            self.assertEqual(other.post('/api/login', {'password': 'wrong'})[0], 403)
        self.assertEqual(other.post('/api/login', {'password': PASSWORD})[0], 429)
        self.assertEqual(self.site.get('/api/all')[0], 200)         # someone already in carries on
        self.site.fine('/api/logout')
        self.assertEqual(self.site.get('/api/all')[0], 401)

    def test_changing_the_password(self):
        second = Site(port)
        second.fine('/api/login', {'password': PASSWORD})
        self.assertEqual(self.site.post('/api/password', {'old': 'wrong', 'new': 'a new password'})[0], 403)
        self.site.fine('/api/password', {'old': PASSWORD, 'new': 'a new password'})
        self.assertEqual(self.site.get('/api/all')[0], 200)
        self.assertEqual(second.get('/api/all')[0], 401)

    def test_other_websites_are_refused(self):
        key = {'key': 'soft2'}
        site = self.site
        self.assertEqual(site.ask('POST', '/api/key', key, own=False)[0], 403)
        self.assertEqual(site.ask('POST', '/api/key', key, headers={'Origin': 'http://evil.example'})[0], 403)
        self.assertEqual(site.ask('POST', '/api/key', key, headers={'Sec-Fetch-Site': 'cross-site'})[0], 403)
        self.assertEqual(site.ask('POST', '/api/key', key, headers={'Origin': f'http://127.0.0.1:{port}', 'Sec-Fetch-Site': 'same-origin'})[0], 200)
        # A name made to lead here
        for path in ('/', '/api/all', '/api/state'):
            self.assertEqual(site.ask('GET', path, headers={'Host': 'evil.example'})[0], 403, path)
        self.assertEqual(site.ask('GET', '/api/all', headers={'Host': 'softkey.local'})[0], 200)
        site.fine('/api/settings', {'webName': 'dialpad.example'})
        self.assertEqual(site.ask('GET', '/api/all', headers={'Host': 'dialpad.example'})[0], 200)

    def test_files(self):
        status, headers, data = self.site.ask('GET', '/')
        self.assertEqual((status, headers['Content-Encoding']), (200, 'gzip'))
        self.assertEqual(self.site.ask('GET', '/', headers={'If-None-Match': headers['ETag']})[0], 304)
        self.assertEqual(self.site.ask('GET', '/../settings.json')[0], 404)
        self.assertIn("font-src 'self'", headers['Content-Security-Policy'])
        # The font is the largest part, so a browser only asks for it once
        status, headers, data = Site(port).ask('GET', '/inter.woff2')
        self.assertEqual((status, headers['Content-Type'], gzip.decompress(data)[:4]), (200, 'font/woff2', b'wOF2'))
        self.assertIn('immutable', headers['Cache-Control'])
        self.assertIn(b'SIL Open Font License', gzip.decompress(self.site.ask('GET', '/inter-licence.txt')[2]))
        total = sum(len(self.site.ask('GET', path)[2]) for path in ('/', '/design.css', '/softkey.css', '/app.js', '/inter.woff2'))
        self.assertLess(total, 100 * 1024)

    def events(self):
        return [(one['kind'], one['state'], one['text'], one['from']) for one in self.site.get('/api/activity')[1]['events']]

    def test_history(self):
        site = self.site
        for path in ('/api/history?range=live', '/api/activity'):
            self.assertEqual(Site(port).ask('GET', path)[0], 401, path)
        self.assertEqual(site.ask('GET', '/api/history?range=week')[0], 400)
        self.assertNotIn('degrees', site.get('/api/all')[1])
        self.assertEqual(set(site.get('/api/history?range=live')[1]['degrees']), {None})
        self.tell('warm 51.8')
        live = site.until(lambda: (now := site.get('/api/history?range=live')[1])['degrees'][-1] and now, 'a reading')
        self.assertEqual((live['degrees'][-1], live['now'], len(live['degrees']), len(live['link'])), (51.8, 'c', 150, 150))
        self.assertEqual(site.get('/api/all')[1]['degrees'], 51.8)
        self.tell('warm')
        site.until(lambda: site.get('/api/history?range=live')[1]['degrees'][-1] is None, 'a gap')

    def test_network_changes(self):
        site = self.site
        site.until(lambda: ('network', 'good', 'Network cable connected', '') in self.events(), 'the cable')
        site.fine('/api/wifi/join', {'name': 'Home', 'password': 'correct horse'})
        site.until(lambda: ('network', 'good', 'New Wi-Fi saved, for when the cable is out', '') in self.events(), 'saved')
        self.tell('unwired')
        # It looks once a second, so it may or may not see the moment in between
        site.until(lambda: self.events()[0][2] in ('Joined Wi-Fi', 'Network cable unplugged. Now on Wi-Fi'), 'on Wi-Fi')
        self.assertEqual(site.get('/api/all')[1]['signal'], 3)
        self.tell('signal -85')
        site.until(lambda: site.get('/api/history?range=live')[1]['now'] == 'w', 'weak')
        self.tell('drop')
        site.until(lambda: self.events()[0][:3] == ('network', 'bad', 'Lost Wi-Fi'), 'lost')
        self.assertIn('l', site.get('/api/history?range=day')[1]['link'])
        site.until(lambda: self.events()[0][2] == 'Joined Wi-Fi again', 'and back')
        # A wrong password for another is not losing the one it had
        site.fine('/api/wifi/join', {'name': 'Home', 'password': 'wrong horse'})
        site.until(lambda: self.events()[0][2] == "The new Wi-Fi didn't work", 'the wrong password')
        time.sleep(2.5)
        self.assertEqual(self.events()[0][2], "The new Wi-Fi didn't work")
        said = json.dumps(site.get('/api/activity')[1])
        self.assertNotIn('horse', said)
        self.assertNotIn('Home', said)

    def test_what_is_listed(self):
        site = self.site
        self.assertEqual(self.events()[-1][:3], ('start', '', 'Softkey started'))
        site.add(plugin('on("key", key => { if (key === "1") alert("Oven is hot"); if (key === "2") for (;;) ; if (key === "5") alert("") })'))
        site.press('soft4', '2', '1')
        site.until(lambda: self.events()[0] == ('alert', 'warn', 'Oven is hot', 'Sample'), 'the alert')
        self.assertEqual(site.plugin('test')['alert'], 'Oven is hot')
        site.press('5', '1')
        site.until(lambda: site.get('/api/activity')[1]['events'][0].get('times') == 2, 'counted')
        site.press('2')
        site.until(lambda: self.events()[0][:2] == ('plugin', 'bad') and 'Stopped' in self.events()[0][2], 'the problem')
        before = self.events()
        site.press('ok', 'soft2', '1', '2', '3', 'soft1')                   # keys are nobody's business
        self.keys('soft4', '5', 'ok')
        self.assertEqual(self.events(), before)
        key = site.fine('/api/apikey/make', {'name': 'Doorbell'})['key']
        Site(port).ask('POST', '/api/v1/alert', {'text': 'Someone is at the door'}, headers={'Authorization': f'Bearer {key}'}, own=False)
        self.assertEqual(self.events()[0], ('alert', 'warn', 'Someone is at the door', 'Doorbell'))
        self.assertEqual(Site(port).ask('GET', '/api/activity', headers={'Authorization': f'Bearer {key}'})[0], 401)
        # A new version says so, and one that was put back does too. The rest is gone.
        for version, state, words in (('0.2.0', 'good', 'Updated from 0.1.0 to 0.2.0'), ('0.1.9', 'warn', 'Went back from 0.2.0 to 0.1.9')):
            self.end()
            self.extra = {'SOFTKEY_TEST_VERSION': version}
            self.begin()
            self.site.fine('/api/login', {'password': PASSWORD})
            events = self.events()
            self.assertEqual(events[-2:], [('update', state, words, ''), ('start', '', 'Softkey started', '')])
            self.assertNotIn('alert', [one[0] for one in events])

    def test_settings(self):
        site = self.site
        for wrong in ({'zone': 'Mars/Base'}, {'contrast': 31}, {'contrast': 1.5}, {'hours': '13'}, {'usb': '1cbe'}, {'usb': '1cbe:00ff'}, {'name': ''}, {'timeServer': 'a b'}):
            self.assertEqual(site.post('/api/settings', wrong)[0], 400, wrong)
        site.fine('/api/settings', {'name': 'Desk', 'zone': 'Asia/Tokyo', 'hours': '12', 'contrast': 20, 'dimAfter': 0, 'timeServer': '192.0.2.1'})
        t = datetime.now(zoneinfo.ZoneInfo('Asia/Tokyo'))
        clock = f'{t:%I:%M %p}'.lstrip('0')
        site.until_says({'title': 'Desk', 'detail': clock, 'big': '192.0.2.10', 'lines': ['Wired']}, ['Clock', 'Timer', 'Stopwatch', 'More'])
        self.end()
        self.begin()
        self.site.fine('/api/login', {'password': PASSWORD})
        self.assertEqual(self.site.get('/api/all')[1]['name'], 'Desk')

    def test_keys_and_pages(self):
        site = self.site
        self.tell('key soft4')
        site.until_says({'tiles': [{'text': 'World Clock' if n == 0 else ''} for n in range(9)]}, ['Back', '', '', 'About'])
        self.tell('key 1')
        site.until(lambda: says(site.screen(), {'title': 'World Clock', 'lines': [
            f'{datetime.now(zoneinfo.ZoneInfo(zone)):%H:%M  %a}   {name}' for name, zone in (('London', 'Europe/London'), ('New York', 'America/New_York'), ('Tokyo', 'Asia/Tokyo'))]}, ['Back']), 'World Clock')
        self.tell('key ok')
        site.until(lambda: self.is_home(), 'home')
        # The dial pad itself, from its packets, shows the same
        self.assertEqual(self.pad()[0].tobytes(), site.screen().tobytes())
        site.fine('/api/keys', {'soft1': 'clock/stopwatch', '5': 'clock/world', 'soft2': ''})
        keys = site.get('/api/all')[1]['keys']
        self.assertEqual((keys['soft1'], keys['5'], keys['soft2']), ('clock/stopwatch', '', ''))
        self.assertEqual(site.post('/api/keys', {'0': 'clock/clock'})[0], 400)

    def test_timer(self):
        site = self.site
        site.press('soft2', '2')
        site.until_says({'title': 'Timer', 'detail': 'Type a time', 'big': '0:02', 'lines': []}, ['Back', 'Start', 'Clear'])
        site.press('soft2', 'ok')
        site.until(lambda: self.is_home('Time’s up'), 'the timer ends')
        site.press('soft2', 'soft2')
        site.until_says({'title': 'Timer', 'detail': 'Type a time', 'big': '0:00'}, ['Back', 'Start', 'Clear'])

    def test_unplugging(self):
        self.tell('unplug')
        self.site.until(lambda: not self.site.get('/api/state')[1]['pad'])
        self.site.press('soft3')
        self.tell('plug')
        self.site.until_says({'title': 'Stopwatch', 'big': '0:00'}, ['Back', 'Start'])
        shown, lit = self.pad()
        self.assertTrue(lit)
        self.assertEqual(shown.tobytes(), self.site.screen().tobytes())

    def test_forgetting_the_password_takes_someone_at_the_dial_pad(self):
        site = self.site
        site.press('soft4', 'soft4', 'soft3')           # nothing happens from here
        about, _ = self.pad()
        self.assertTrue(says(about, {'title': 'Softkey', 'detail': f'{datetime.now(zoneinfo.ZoneInfo("Europe/London")):%H:%M}',
                                     'lines': ['Wired, 192.0.2.10', 'The website has a password', 'Softkey 0.1.0', 'DNS server 192.0.2.1', 'Time last set 2 minutes ago']}, ['Back', 'Wi-Fi', 'Password']))
        self.tell('key soft3')
        time.sleep(0.2)
        code = read_digits(self.pad()[0])
        self.assertTrue(says(site.screen(), {'title': 'Look at the dial pad', 'big': 'Private', 'lines': ['It is showing something meant only', 'for whoever is in front of it.']}))
        site.press(*code)                               # nor can the code be typed from here
        self.assertEqual(site.get('/api/all')[0], 200)
        for digit in code:
            self.tell(f'key {digit}')
        site.until(lambda: site.get('/api/all')[0] == 401, 'forgotten')
        self.assertTrue(site.get('/api/state')[1]['needsPassword'])

    def test_api_keys(self):
        site = self.site
        key = site.fine('/api/apikey/make', {'name': 'Doorbell'})['key']
        listed = site.get('/api/all')[1]['apiKeys']
        self.assertEqual([one['name'] for one in listed], ['Doorbell'])
        self.assertNotIn(key, json.dumps(site.get('/api/all')[1]))
        self.assertNotIn(key, Path(self.folder.name, 'settings.json').read_text())
        outside, given = Site(port), {'Authorization': f'Bearer {key}'}
        self.assertEqual(outside.ask('GET', '/api/v1/screen')[0], 401)
        self.assertEqual(outside.ask('GET', '/api/all', headers=given)[0], 401)     # only for its own addresses
        outside.ask('POST', '/api/v1/alert', {'text': 'Someone is at the door'}, headers=given, own=False)
        site.until(lambda: self.is_home('Someone is at the door'), 'the alert')
        status, headers, data = outside.ask('GET', '/api/v1/screen', headers=given)
        self.assertEqual((status, data[:11]), (200, b'P4\n396 162\n'))
        self.assertEqual(outside.ask('POST', '/api/v1/key', {'key': 'nope'}, headers=given)[0], 400)
        self.assertEqual(outside.ask('POST', '/api/v1/key', {'key': 'ok'}, headers=given)[0], 200)
        site.until(lambda: self.is_home(), 'seen')
        site.fine('/api/apikey/remove', {'id': listed[0]['id']})
        self.assertEqual(outside.ask('GET', '/api/v1/screen', headers=given)[0], 401)

    # Plugins

    def test_adding_and_removing(self):
        site = self.site
        data = plugin('show("main", { big: "Hello", lines: [settings.colour] })', version='1.1', hosts=['api.example.com'],
                      settings=[{'key': 'colour', 'label': 'Colour', 'kind': 'choice', 'initial': 'Red', 'options': ['Red', 'Blue']}, {'key': 'token', 'label': 'Token', 'kind': 'secret'}])
        found = site.fine('/api/plugin/look', data)
        self.assertEqual((found['name'], found['hosts'], found['source']), ('Sample', ['api.example.com'], 'A .zip file'))
        self.assertIsNone(site.plugin('test'))
        self.assertEqual(site.post('/api/plugin/add', {'token': 'wrong'})[0], 410)
        site.fine('/api/plugin/add', {'token': found['token']})
        self.assertFalse(site.plugin('test')['on'])
        site.fine('/api/plugin/switch', {'id': 'test', 'on': True})
        slot = site.plugin('test')['pages'][0]['slot']
        self.assertEqual(slot, '2')
        site.press('soft4', slot)
        site.until_says({'big': 'Hello', 'lines': ['Red']})
        self.assertEqual(site.post('/api/plugin/settings', {'id': 'test', 'values': {'colour': 'Green'}})[0], 400)
        site.fine('/api/plugin/settings', {'id': 'test', 'values': {'colour': 'Blue', 'token': 'very-secret'}})
        site.until_says({'big': 'Hello', 'lines': ['Blue']})
        self.assertNotIn('very-secret', json.dumps(site.get('/api/all')[1]))
        self.assertTrue(site.plugin('test')['settings'][1]['isSet'])
        # A newer one keeps its settings, but has to be turned on again
        self.assertEqual(site.fine('/api/plugin/look', plugin('show("main", { big: "Newer", lines: [settings.colour] })', settings=[{'key': 'colour', 'label': 'Colour', 'kind': 'text'}]))['replaces'], 'version 1.1')
        site.fine('/api/plugin/add', {'token': site.get('/api/plugin/found')[1]['token']})
        self.assertFalse(site.plugin('test')['on'])
        self.end()
        self.begin()
        site = self.site
        site.fine('/api/login', {'password': PASSWORD})
        site.fine('/api/plugin/switch', {'id': 'test', 'on': True})
        site.press('soft4', '2')
        site.until_says({'big': 'Newer', 'lines': ['Blue']})
        site.fine('/api/plugin/remove', {'id': 'test'})
        self.assertIsNone(site.plugin('test'))
        self.assertNotIn('very-secret', Path(self.folder.name, 'settings.json').read_text())
        self.assertEqual(site.post('/api/plugin/remove', {'id': 'clock'})[0], 400)
        # One can't pass itself off as one that comes with Softkey
        taken = site.fine('/api/plugin/look', plugin('1', id='clock'))
        self.assertEqual(site.post('/api/plugin/add', {'token': taken['token']})[0], 400)

    def test_bad_files(self):
        site = self.site
        for data in (b'not a zip', plugin('1', id='../up'), plugin('1', script='../x.js'), plugin('x' * 70000), plugin('1')[:-30]):
            status, answer = site.post('/api/plugin/look', data)
            self.assertEqual(status, 400)
            self.assertTrue(answer['problem'])
        found = site.fine('/api/plugin/look', {'files': {'mine/plugin.json': b64encode(json.dumps({'id': 'mine', 'name': 'Mine', 'script': 'a.js', 'pages': [{'id': 'a'}]}).encode()).decode(), 'mine/a.js': 'MQ=='}})
        self.assertEqual(found['source'], 'A folder')

    def test_links(self):
        site = self.site
        for link in ('http://example.com/a.zip', 'https://example.com/a', 'nonsense', 'https://github.com/owner', 'https://github.com/a/b/tree/main/../../c', 'https://me:pw@example.com/a.zip'):
            site.fine('/api/plugin/look', {'link': link})
            answer = site.until(lambda: (got := site.get('/api/plugin/found')) and not (got[1] or {}).get('looking') and got, link)
            self.assertEqual(answer[0], 400, link)

    def test_limits(self):
        site = self.site
        site.add(plugin('show("main", { big: "Fine" }); on("key", key => { if (key === "1") for (;;); if (key === "2") { const all = []; for (;;) all.push("x".repeat(1000) + all.length) } if (key === "3") throw new Error("Oops") })'))
        site.press('soft4', '2')
        site.until_says({'big': 'Fine'})
        site.press('3')
        site.until(lambda: any('Oops' in line for line in site.plugin('test')['messages']), 'the message')
        self.assertTrue(site.plugin('test')['running'])
        site.press('1')
        start = time.monotonic()
        site.fine('/api/keys', {})                  # everything else carries on
        self.assertLess(time.monotonic() - start, 0.5)
        site.until(lambda: '2 seconds' in site.plugin('test')['problem'], 'stopped for running on')
        self.assertTrue(site.plugin('clock')['running'])
        site.fine('/api/plugin/restart', {'id': 'test'})
        site.until_says({'big': 'Fine'})
        site.press('2')
        site.until(lambda: 'memory' in site.plugin('test')['problem'], 'stopped for its memory')
        site.press('ok')
        site.until(lambda: self.is_home('Sample stopped'), 'the note')

    def test_what_a_script_can_reach(self):
        self.site.add(plugin('''
            const out = {}
            const tries = { eval: () => eval("1"), fn: () => new Function("1"), hidden: () => (() => {}).constructor("return 1")(), hidden2: () => (async () => {}).constructor("return 1")(),
                host: () => host("[]"), std: () => std.exit(), settings: () => { "use strict"; settings.a = 1; return settings.a ?? (() => { throw 1 })() }, require: () => require("fs") }
            for (const name in tries) try { tries[name](); out[name] = "worked" } catch { out[name] = "no" }
            import("./other.js").then(() => { out.import = "worked" }, () => { out.import = "no" }).then(() => {
                const t = time("Asia/Tokyo"), kinds = [t.hour, t.day, t.month, t.year].every(n => typeof n === "number")
                const fine = kinds && /^\\d{4}-\\d\\d-\\d\\d$/.test(t.date) && t.weekday.endsWith("day") && time("Mars/Base") === null
                show("main", { big: Object.values(out).every(said => said === "no") && fine ? "Safe" : JSON.stringify(out) })
            })'''))
        self.site.press('soft4', '2')
        self.site.until_says({'big': 'Safe'})

    def test_store_and_timers(self):
        site = self.site
        script = '''let n = Number(store.get("n") ?? 0); store.set("n", String(n + 1))
            let problems = 0; for (const [k, v] of [["big", "x".repeat(4001)], ["", "x"]]) try { store.set(k, v) } catch { problems++ }
            for (let i = 0; i < 40; i++) try { store.set("k" + i, "é".repeat(20)) } catch { problems++ }
            let ticks = 0; const id = every(0.05, () => { if (++ticks === 3) { cancel(id); after(0.3, () => show("main", { lines: [`${n} ${problems} ${ticks}`] })) } })'''
        site.add(plugin(script))
        site.press('soft4', '2')
        site.until_says({'lines': ['0 11 3']})
        site.fine('/api/plugin/restart', {'id': 'test'})
        site.until_says({'lines': ['1 11 3']})

    def test_asking_first(self):
        site = self.site
        site.add(plugin('''let n = 0; const draw = () => show("main", { big: String(n), keys: ["Go"], confirm: { soft2: "Restart nginx?" } }); draw()
            on("key", (key, page, { confirmed }) => { if (key === "soft2") n += confirmed === true ? 10 : 1; if (key === "soft3") n += 100; draw() })'''))
        site.press('soft4', '2')
        site.until_says({'big': '0'}, ['Back', 'Go'])
        site.press('soft2')
        time.sleep(0.2)
        code = read_digits(site.screen())
        self.assertNotEqual(code[0], code[1])
        self.assertTrue(any(says(site.screen(), {'title': 'Restart nginx?', 'detail': f'{left} s', 'big': code, 'lines': ['To go ahead, type this on the number keys']}, ['Cancel']) for left in range(10, 16)))
        site.press('soft3', code[0], code[1])           # soft3 does nothing while it asks
        site.until_says({'big': '10'}, ['Back', 'Go'])
        site.press('soft2')
        time.sleep(0.2)
        wrong = read_digits(site.screen())[::-1]
        site.press(*wrong)
        site.until_says({'title': 'Restart nginx?', 'big': 'Not done', 'lines': ['That was not the code']}, ['Back'])
        site.press('soft1', 'soft3')
        site.until_says({'big': '110'}, ['Back', 'Go'])

    def test_keys_from_any_page(self):
        site = self.site
        site.add(plugin('let n = 5; on("key", (key, page) => { if (page !== null) return; n += key === "volumeUp" ? 1 : -1; alert(`Volume ${n}`) })',
                        everywhere={'keys': ['volumeUp', 'volumeDown'], 'needs': 'player'}, settings=[{'key': 'player', 'label': 'Player', 'kind': 'text'}]))
        site.press('soft3', 'volumeUp')
        time.sleep(0.3)
        site.until_says({'title': 'Stopwatch', 'big': '0:00'}, ['Back', 'Start'])
        site.fine('/api/plugin/settings', {'id': 'test', 'values': {'player': 'kitchen'}})
        site.press('volumeUp')
        site.until_says({'title': 'Stopwatch', 'big': '0:00'}, ['Back', 'Start'], 'Volume 6')
        site.until_says({'title': 'Stopwatch', 'big': '0:00'}, ['Back', 'Start'])       # and then it goes
        site.fine('/api/plugin/settings', {'id': 'test', 'values': {}, 'everywhere': False})
        site.press('volumeUp')
        time.sleep(0.3)
        self.assertTrue(says(site.screen(), {'title': 'Stopwatch', 'big': '0:00'}, ['Back', 'Start']))

    def test_only_the_hosts_it_listed(self):
        asked = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                asked.append((self.headers['Host'], self.path, self.headers.get('Authorization'), self.command, self.rfile.read(int(self.headers.get('Content-Length') or 0))))
                to = {'/away': f'http://localhost:{self.server.server_port}/there', '/near': '/there', '/port': f'http://127.0.0.1:{second.server_port}/there', '/round': '/round'}.get(self.path)
                self.send_response(302 if to else 200)
                if to:
                    self.send_header('Location', to)
                self.end_headers()
                self.wfile.write(b'x' * 300000 if self.path == '/large' else b'"hello"')

            do_POST = do_GET

            def log_message(self, *_):
                pass

        servers = [http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler) for _ in range(2)]
        first, second = servers
        for server in servers:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
        site = self.site
        script = '''on("refresh", async () => {
            const out = []
            const go = async (path, options) => { try { const r = await http((path.startsWith("http") ? "" : settings.address) + path, options); out.push(r.json()) } catch (e) { out.push("no") } }
            const headers = { Authorization: "key" }
            await go("/near", { headers }); await go("/away", { headers }); await go("/port", { headers }); await go("/round"); await go("/large"); await go("http://localhost:PORT/")
            await go("/post", { method: "POST", body: "hé" }); await go("/bad", { headers: { "X": "a\\r\\nY: b" } })
            try { await connect("localhost", PORT, 1); out.push("worked") } catch { out.push("no") }
            out.push(await connect("127.0.0.1", PORT, 1), await connect("127.0.0.1", 1, 1), await ping("127.0.0.1", 1))
            show("main", { lines: [out.slice(0, 6).join(" "), out.slice(6).join(" ")] })
        })'''.replace('PORT', str(first.server_port))
        site.add(plugin(script, hosts=['setting:address'], settings=[{'key': 'address', 'label': 'Address', 'kind': 'text'}]))
        site.fine('/api/plugin/settings', {'id': 'test', 'values': {'address': f'http://127.0.0.1:{first.server_port}'}})
        site.press('soft4', '2')
        site.until_says({'lines': ['hello no hello no no no', 'hello no no true false true']})
        self.assertNotIn('localhost', ' '.join(str(one[0]) for one in asked))
        there = [one for one in asked if one[1] == '/there']
        self.assertEqual([one[2] for one in there[:2]], ['key', None])      # the key stays where it was meant for
        self.assertIn(('POST', 'hé'.encode()), [(one[3], one[4]) for one in asked])
        self.assertTrue(site.plugin('test')['running'])

    def test_servers(self):
        site = self.site
        up = http.server.ThreadingHTTPServer(('127.0.0.1', 0), http.server.BaseHTTPRequestHandler)
        threading.Thread(target=up.serve_forever, daemon=True).start()
        self.addCleanup(up.server_close)
        self.addCleanup(up.shutdown)
        self.assertFalse(site.plugin('servers')['on'])
        site.fine('/api/plugin/settings', {'id': 'servers', 'values': {'servers': f'Router = 127.0.0.1\nNAS = 127.0.0.1:{up.server_port}\nPlex = http://127.0.0.1:9/'}})
        site.fine('/api/plugin/switch', {'id': 'servers', 'on': True})
        site.press('soft4', '2')
        site.until_says({'title': 'Servers', 'detail': '1 of 3 down', 'tiles': [{'text': 'Router', 'state': 'ok'}, {'text': 'NAS', 'state': 'ok'}, {'text': 'Plex', 'state': 'bad'}]}, ['Back', 'Check'])
        site.press('ok')
        site.until(lambda: self.is_home('Plex is down'), 'the note')

    def test_home_assistant(self):
        """The plugin from plugins/optional, exactly as it is"""
        site = self.site
        home = PretendHomeAssistant()
        self.addCleanup(home.close)
        self.assertFalse(site.plugin('home-assistant')['on'])
        site.fine('/api/plugin/settings', {'id': 'home-assistant', 'values': {'address': home.address, 'token': TOKEN, 'items': ITEMS, 'player': 'media_player.kitchen'}})
        site.fine('/api/plugin/switch', {'id': 'home-assistant', 'on': True})
        site.press('soft4', '2')
        site.until(lambda: home.asked >= 9, 'it asks')
        site.until(lambda: not says(site.screen(), {'title': 'House', 'lines': ['Loading']}), 'the page')
        site.press('1')
        site.until(lambda: home.states['light.lamp']['state'] == 'on', 'the lamp')
        site.press('ok', 'volumeUp')
        site.until(lambda: home.states['media_player.kitchen']['attributes']['volume_level'] == 0.45, 'the volume')
        site.until(lambda: self.is_home('Volume 45%'), 'the volume shows')
        self.assertLessEqual(home.most, 4)


class UpdateTest(Running):
    """Checking for updates, with a stand-in for GitHub and a key made here"""

    def setUp(self):
        self.keys = tempfile.TemporaryDirectory()
        self.addCleanup(self.keys.cleanup)
        self.key = f'{self.keys.name}/key.pem'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ed25519', '-out', self.key], check=True)
        public = subprocess.run(['openssl', 'pkey', '-in', self.key, '-pubout', '-outform', 'DER'], check=True, capture_output=True).stdout[-32:]
        self.files = files = {}

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                data = files.get(self.path[1:])
                self.send_response(200 if data is not None else 404)
                self.end_headers()
                self.wfile.write(data or b'')

            def log_message(self, *_):
                pass

        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.extra = {'SOFTKEY_TEST_KEY': b64encode(public).decode(), 'SOFTKEY_TEST_PLACE': f'http://127.0.0.1:{server.server_port}/'}
        super().setUp()
        self.set_up()

    def offer(self, version='0.2.0', firmware=b'new firmware', board='esp32-s3', **more):
        entry = {'version': version, 'file': 'softkey-esp32.bin', 'sha256': sha256(firmware).hexdigest(), 'size': len(firmware), 'notes': 'Better.', **more}
        listed = json.dumps({'format': 1, 'platforms': {board: entry}}).encode()
        path = Path(self.keys.name, 'list')
        path.write_bytes(listed)
        signature = subprocess.run(['openssl', 'pkeyutl', '-sign', '-rawin', '-inkey', self.key, '-in', path], check=True, capture_output=True).stdout
        self.files.update({'softkey-updates.json': listed, 'softkey-updates.json.sig': b64encode(signature), 'softkey-esp32.bin': firmware})

    def after(self, path):
        self.site.fine(path)
        return self.site.until(lambda: (now := self.site.get('/api/update/state')[1])['step'] not in ('checking', 'installing') and now, path)

    def test_updates(self):
        self.assertEqual(Site(port).ask('POST', '/api/update/install', {})[0], 401)
        self.assertEqual(self.after('/api/update/check')['problem'], 'No updates yet.')
        self.offer('0.1.0')
        self.assertEqual(self.after('/api/update/check')['step'], 'latest')
        self.offer('0.0.9')
        self.assertEqual(self.after('/api/update/check')['step'], 'latest')
        self.offer(board='mac')
        self.assertIn('No updates for this board', self.after('/api/update/check')['problem'])
        for wrong in ({'file': '../x.bin'}, {'file': 'a/b.bin'}, {'sha256': 'x'}, {'size': 0}, {'size': 1 << 30}, {'version': 'new'}):
            self.offer(**wrong)
            self.assertEqual(self.after('/api/update/check')['step'], 'problem', wrong)
        self.offer()
        ready = self.after('/api/update/check')
        self.assertEqual((ready['step'], ready['version'], ready['notes']), ('ready', '0.2.0', 'Better.'))
        self.assertFalse(any(line.startswith('installed') for line in self.said))       # not until asked
        self.site.fine('/api/update/install')
        self.site.until(lambda: f'installed {sha256(b"new firmware").hexdigest()}' in self.said and 'restart' in self.said, 'installed')

    def test_tampering(self):
        self.offer()
        good = dict(self.files)
        self.files['softkey-updates.json'] = good['softkey-updates.json'].replace(b'0.2.0', b'0.3.0')
        self.assertIn("isn't signed properly", self.after('/api/update/check')['problem'])
        self.files.pop('softkey-updates.json.sig')
        self.assertIn("isn't signed properly", self.after('/api/update/check')['problem'])
        for firmware in (b'evil firmware', b'new_firmware', b''):
            self.files.update(good, **{'softkey-esp32.bin': firmware})
            self.assertEqual(self.after('/api/update/check')['step'], 'ready')
            self.assertIn("wasn't installed", self.after('/api/update/install')['problem'])
        self.assertFalse(any(line.startswith('installed') for line in self.said))


class WifiTest(Running):
    """Setting up Wi-Fi with the dial pad's own keys. The pretend networks are in pretend_wifi.h."""
    options = ('--offline',)

    def setUp(self):
        super().setUp()
        self.site.until(lambda: self.site.get('/api/wifi')[1]['places'], 'networks')

    def wifi(self):
        return self.site.get('/api/wifi')[1]

    def saved(self):
        path = Path(self.folder.name, 'settings.json')
        return json.loads(path.read_text()).get('wifi') if path.exists() else None

    def shows(self, page, keys):
        try:
            self.site.until(lambda: says(self.pad()[0], page, keys), page)
        except AssertionError:
            self.pad()[0].convert('L').point(lambda v: 255 - v).save('/tmp/softkey-screen.png')
            raise

    def test_the_list(self):
        places = self.wifi()['places']
        self.assertEqual([place['name'] for place in places], ['Home', 'Office', 'Café', 'Neighbour <b>5G</b>', 'A network with a name of 32 bits', 'Attic'])
        self.assertEqual((places[0]['strength'], places[0]['locked'], places[2]['locked']), (3, True, False))
        self.keys('down', 'ok')
        self.shows({'title': 'Office', 'big': "Can't use this", 'lines': ['It wants a user name as well,', "which Softkey can't give it"]}, ['Back'])

    def test_joining(self):
        self.keys('ok', *keys_for('wrong horse')[0], 'soft4')
        failed = ['Networks', '', '', 'Try again']
        self.shows({'title': 'Home', 'big': 'Not joined', 'lines': ["That password didn't work", '']}, failed)
        self.assertIsNone(self.saved())
        # What was typed is still there, so only the wrong part needs changing
        self.keys('soft4', *['soft2'] * 11, *keys_for('correct horse')[0], 'soft4')
        self.shows({'title': 'Joined Home', 'big': '192.0.2.77', 'lines': ['Open that in a web browser', 'on a phone or computer']}, ['Done'])
        self.assertEqual(self.saved(), {'name': 'Home', 'password': 'correct horse'})
        self.keys('soft1')
        self.assertEqual(self.wifi()['kind'], 'wifi')
        # Another that doesn't work changes nothing
        self.keys('soft4', 'soft4', 'soft2')
        time.sleep(0.8)
        self.keys('up', 'up', 'ok', *keys_for('whatever1')[0], 'soft4')
        self.shows({'title': 'Attic', 'big': 'Not joined', 'lines': ["It couldn't be found. Is it in range?", 'Still set to use Home']}, failed)
        self.assertEqual(self.saved()['name'], 'Home')
        self.site.until(lambda: self.wifi()['kind'] == 'wifi', 'back on the one that works')
        self.assertFalse(any('horse' in line or 'whatever1' in line for line in self.said))

    def test_short_open_and_hidden(self):
        self.keys('ok', '2', 'soft4')                               # too short to try
        time.sleep(0.2)
        self.assertFalse(any(line.startswith('wifi: join') for line in self.said))
        self.keys('soft1', 'down', 'down', 'ok')                    # Café, which has no password
        self.shows({'title': 'Joined Café', 'big': '192.0.2.77', 'lines': ['Open that in a web browser', 'on a phone or computer']}, ['Done'])
        self.assertEqual(self.saved(), {'name': 'Café', 'password': ''})
        self.keys('soft1', 'soft4', 'soft4', 'soft2', 'up', 'ok', *keys_for('Hidden')[0], 'soft4', *keys_for('~`|\\ aZ9')[0], 'soft4')
        self.site.until(lambda: self.saved()['name'] == 'Hidden', 'the hidden one')
        self.assertEqual(self.saved()['password'], '~`|\\ aZ9')

    def test_every_character(self):
        """All of printable ASCII, through the real keys, 63 at a time"""
        every = ''.join(map(chr, range(32, 127)))
        self.keys('up')         # to "Another network"
        for part in (every[:48], every[48:]):
            self.keys('ok', '2', 'soft4', *keys_for(part)[0], 'soft3')
            time.sleep(0.2)
            count = len(self.said)
            self.keys('soft4')
            self.site.until(lambda: any(line == 'wifi: join a' for line in self.said[count:]), 'it tries')
            self.site.until(lambda: self.wifi()['problem'], 'it fails')
            self.assertEqual(self.tried(), part)
            self.keys('soft1')

    def tried(self):
        before = len(self.said)
        self.tell('tried')
        return self.site.until(lambda: next((line[6:] for line in self.said[before:] if line.startswith('tried ')), None), 'what was tried')

    def test_holding_a_key(self):
        self.keys('ok', 'soft3', '2')
        self.tell('hold 7')
        self.tell('hold 7')
        time.sleep(2)
        self.keys(*'5', 'ok', '*', '*', *'12345')
        self.keys('soft4')
        self.site.until(lambda: self.wifi()['problem'], 'it fails')
        self.assertEqual(self.tried(), 'a77j12345')

    def test_nothing_shows_elsewhere(self):
        """Not on the website or the API, and they can't press these keys"""
        self.keys('soft4', 'soft1')
        self.tell('wired')
        self.site.until(lambda: self.wifi()['kind'] == 'wired', 'a cable')
        self.keys('soft1')
        self.set_up()
        self.keys('soft4', 'soft4', 'soft2')
        key = self.site.fine('/api/apikey/make', {'name': 'Test'})['key']
        private = {'title': 'Look at the dial pad', 'big': 'Private', 'lines': ['It is showing something meant only', 'for whoever is in front of it.']}
        for keys in ((), ('ok', '2', 'soft3'), ('soft1', 'soft4'), ('soft1', 'soft3')):
            self.keys(*keys)
            time.sleep(0.2)
            self.assertTrue(says(self.site.screen(), private))
            _, _, data = Site(self.site.port).ask('GET', '/api/v1/screen', headers={'Authorization': f'Bearer {key}'})
            self.assertTrue(says(picture(data[-8100:]), private))
        before = self.pad()[0].tobytes()
        self.site.press('soft1', 'down', 'ok', '5')
        self.assertEqual(self.pad()[0].tobytes(), before)
        # With a cable in, one that works is only kept for later
        self.keys('soft1', 'ok', *keys_for('correct horse')[0], 'soft4')
        self.shows({'title': 'Home', 'big': 'It works', 'lines': ["It's saved for when the cable is out"]}, ['Done'])
        self.assertEqual((self.wifi()['kind'], self.saved()['name']), ('wired', 'Home'))

    def read_qr(self):
        shown = self.pad()[0].convert('L').point(lambda v: 255 - v)
        for scale in (1, 3):
            said, *_ = cv2.QRCodeDetector().detectAndDecode(numpy.array(shown.resize((396 * scale, 162 * scale), 0)))
            if said:
                return said

    def bluetooth(self, *keys):
        """Turns it on, and returns the code on the screen, from both its digits and its QR code"""
        self.keys(*keys)
        code = json.loads(self.site.until(self.read_qr, 'its QR code'))
        name = code.pop('name')
        self.assertRegex(name, '^PROV_Softkey-....$')
        self.assertIn(f'bluetooth: open {name}', self.said)
        digits = code.pop('pop')
        self.assertEqual(code, {'ver': 'v1', 'username': 'wifiprov', 'transport': 'ble'})
        self.assertRegex(digits, '^[0-9]{6}$')
        return digits

    def test_over_bluetooth(self):
        """Its pages. The messages themselves are tried in test_qemu.py."""
        first = self.bluetooth('soft3')
        self.tell('wrong codes')
        self.shows({'title': 'Bluetooth', 'big': 'Turned off', 'lines': ['Too many wrong codes were tried']}, ['Back', 'New code'])
        self.assertEqual(self.said.count('bluetooth: closed'), 1)
        second = self.bluetooth('soft2')
        self.assertNotEqual(first, second)
        self.keys('soft1')                                          # going back turns it off
        self.site.until(lambda: self.said.count('bluetooth: closed') == 2, 'off')
        third = self.bluetooth('soft3')
        self.tell('from the app Home/wrong horse')
        self.site.until(lambda: self.wifi()['problem'], 'it fails')
        self.assertEqual(self.said.count('bluetooth: closed'), 2)   # so it can be tried again
        self.assertIsNone(self.saved())
        self.tell('from the app Home/correct horse')
        self.shows({'title': 'Joined Home', 'big': '192.0.2.77', 'lines': ['Open that in a web browser', 'on a phone or computer']}, ['Done'])
        self.keys('soft1')
        self.site.until(lambda: self.said.count('bluetooth: closed') == 3, 'off by itself', 12)
        self.assertEqual(self.saved(), {'name': 'Home', 'password': 'correct horse'})
        self.assertFalse(any(code in line for line in self.said for code in (first, second, third, 'horse') if not line.startswith('screen ')))

    def test_with_a_phone(self):
        """The hotspot, whose QR code is read here the way a phone would"""
        self.keys('soft4')
        name, password = self.site.until(lambda: next((line.split()[2:] for line in self.said if line.startswith('wifi: hotspot Softkey')), None), 'the hotspot')
        self.assertEqual(self.read_qr(), f'WIFI:T:WPA;S:{name};P:{password};;')
        site = self.site
        # A phone looking for a website it knows is sent to this one
        status, headers, _ = site.ask('GET', '/generate_204', headers={'Host': 'connectivitycheck.example'})
        self.assertEqual((status, headers['Location']), (302, 'http://192.168.4.1/'))
        self.assertEqual(site.ask('GET', '/api/all')[0], 401)       # Wi-Fi only, until there is a password
        site.fine('/api/wifi/join', {'name': 'Home', 'password': 'wrong horse'})
        site.until(lambda: self.wifi()['problem'], 'it says why')
        self.assertTrue(self.wifi()['hotspot'])
        site.fine('/api/wifi/join', {'name': 'Home', 'password': 'correct horse'})
        self.shows({'title': 'Joined Home', 'big': '192.0.2.77', 'lines': ['Open that in a web browser', 'on a phone or computer']}, ['Done'])
        self.assertTrue(self.wifi()['hotspot'])                     # for a moment, so the phone hears
        self.assertNotIn('correct horse', json.dumps(self.wifi()))

    def test_leaving_the_phone_way(self):
        self.keys('soft4')
        self.site.until(lambda: self.wifi()['hotspot'], 'open')
        self.keys('soft1')
        self.site.until(lambda: not self.wifi()['hotspot'], 'closed')


if __name__ == '__main__':
    unittest.main()

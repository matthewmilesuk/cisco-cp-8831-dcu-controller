"""What the tests share: a browser of sorts, and a pair of eyes for the dial pad's screen"""
import http.client
import io
import json
import sys
import time
import zipfile
from pathlib import Path

from PIL import Image, ImageFont

ESP = Path(__file__).resolve().parent.parent
ROOT = ESP.parent
sys.path[:0] = [str(ROOT), str(ROOT / 'linux'), str(ROOT / 'tests')]

import pages        # noqa: E402

PASSWORD = 'pretend password'

# One way of measuring text, whatever this computer has installed
pages.font = lambda size: ImageFont.truetype('DejaVuSansCondensed-Bold.ttf', size, layout_engine=ImageFont.Layout.BASIC)


def picture(data):
    return Image.frombytes('1', (396, 162), data)


def differences(ours, theirs):
    """Dark pixels in one with nothing dark within a pixel in the other. Letters may sit a pixel up or down."""
    def grown(image):
        out = Image.new('L', image.size)
        for x in (-1, 0, 1):
            for y in (-1, 0, 1):
                out.paste(255, (x, y), image)
        return out
    def outside(image, other):
        return sum(a and not b for a, b in zip(image.convert('L').tobytes(), grown(other).tobytes()))
    return outside(ours, theirs) + outside(theirs, ours)


def says(image, page, keys=(), note=None, most=6):
    """Whether the screen shows this page, by drawing it the way the Linux version does"""
    return differences(image, pages.draw(page, list(keys), note)) <= most


def read_digits(image, spaced=False):
    """Reads the large number on the screen, as a person would"""
    count = 7 if spaced else 2
    out = ''
    face = pages.font(62)
    left = 8
    for i in range(count):
        if spaced and i == 3:
            left += round(face.getlength(' ', mode='1'))
            continue
        width = round(face.getlength('0', mode='1'))
        area = (left, 33, left + width, 84)
        scores = {}
        for digit in '0123456789':
            page = Image.new('1', (396, 162))
            pen = pages.ImageDraw.Draw(page)
            pen.fontmode = '1'
            pen.text((left, round(33 + 62 * 0.8)), digit, 1, face, 'ls')
            scores[digit] = differences(image.crop(area), page.crop(area))
        out += min(scores, key=scores.get)
        left += width
    return out


LETTERS = {'0': ' 0', '1': '.,-_@!?\'"/:()1', '2': 'abc2', '3': 'def3', '4': 'ghi4', '5': 'jkl5', '6': 'mno6', '7': 'pqrs7', '8': 'tuv8', '9': 'wxyz9', '#': '#$%&*+=;<>[]{}\\|^~`'}


def keys_for(text, capital=False):
    """The keys that type some text, as README.md explains it. Returns them, and whether it is left on ABC."""
    keys = []
    for letter in text:
        if letter.isalpha() and letter.isupper() != capital:
            keys += ['*', '*'] if capital else ['*']        # ABC goes to 123, then abc
            capital = not capital
        key, places = next((key, letters) for key, letters in LETTERS.items() if letter.lower() in letters)
        keys += [key] * (places.index(letter.lower()) + 1) + ['ok']         # the centre key settles it
    return keys, capital


def plugin(code, **manifest):
    """A plugin's .zip"""
    about = {'id': 'test', 'name': 'Sample', 'version': '1.0', 'script': 'plugin.js', 'uses': ['Nothing'], 'pages': [{'id': 'main', 'name': 'Main'}], **manifest}
    out = io.BytesIO()
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as file:
        file.writestr('a-folder/plugin.json', json.dumps(about))
        file.writestr('a-folder/plugin.js', code)
        file.writestr('a-folder/README.md', 'Not needed')
    return out.getvalue()


class Site:
    """Uses the website the way its own page does"""

    def __init__(self, port):
        self.port = port
        self.cookie = None
        self.frame = 0

    def ask(self, method, path, body=None, headers=None, own=True):
        """Returns the status, the headers and the body"""
        given = {'Host': f'127.0.0.1:{self.port}'}
        if self.cookie:
            given['Cookie'] = self.cookie
        if own:
            given['X-Softkey'] = '1'
        if isinstance(body, dict):
            body, given['Content-Type'] = json.dumps(body).encode(), 'application/json'
        elif body is not None:
            given['Content-Type'] = 'application/zip'
        given.update(headers or {})
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=60)
        try:
            connection.request(method, path, body, given)
            reply = connection.getresponse()
            data = reply.read()
        finally:
            connection.close()
        if cookie := reply.getheader('Set-Cookie'):
            self.cookie = cookie.split(';')[0]
        return reply.status, reply.headers, data

    def get(self, path, **more):
        status, _, data = self.ask('GET', path, **more)
        return status, json.loads(data or 'null')

    def post(self, path, body=None, **more):
        status, _, data = self.ask('POST', path, {} if body is None else body, **more)
        return status, json.loads(data or 'null')

    def fine(self, path, body=None):
        status, answer = self.post(path, body)
        assert status == 200, (path, status, answer)
        return answer

    def screen(self):
        status, _, data = self.ask('GET', '/api/screen')
        assert status == 200, status
        return picture(data)

    def press(self, *keys):
        for key in keys:
            self.fine('/api/key', {'key': key})

    def plugin(self, name):
        return next((one for one in self.get('/api/all')[1]['plugins'] if one['id'] == name), None)

    def add(self, data):
        """Adds a plugin from a .zip, and turns it on"""
        found = self.fine('/api/plugin/look', data)
        self.fine('/api/plugin/add', {'token': found['token']})
        self.fine('/api/plugin/switch', {'id': found['id'], 'on': True})
        return found

    def until(self, right, what='', seconds=10):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if (answer := right()):
                return answer
            time.sleep(0.05)
        raise AssertionError(f'Gave up waiting: {what}')

    def until_says(self, page, keys=('Back',), note=None, seconds=10):
        try:
            self.until(lambda: says(self.screen(), page, keys, note), page, seconds)
        except AssertionError:
            self.screen().convert('L').point(lambda v: 255 - v).save('/tmp/softkey-screen.png')
            raise

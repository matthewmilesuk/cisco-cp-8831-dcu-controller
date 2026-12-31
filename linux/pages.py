"""
Draws pages for the dial pad's screen.

The same rules as the Mac app: labels sit over their keys, tiles copy the number
keys, solid black means on or needs you, and nothing is smaller than 16 pixels.
"""
import base64
import binascii
import functools
import math

from PIL import Image, ImageDraw, ImageFont

WIDTH, HEIGHT = 396, 162
# The narrow one fits more on. It comes in fonts-dejavu-extra.
FONTS = ('DejaVuSansCondensed-Bold.ttf', 'DejaVuSans-Bold.ttf')


@functools.lru_cache(maxsize=128)
def font(size):
    for name in FONTS:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default(size)


def text_of(value):
    """Plugins can send anything, so make sure it is one line of text"""
    return ' '.join(str(value).split()) if value is not None else ''


def wrap(text, width=380, size=17):
    """As many lines as it needs"""
    lines = ['']
    for word in text.split():
        longer = f'{lines[-1]} {word}'.strip()
        if lines[-1] and font(size).getlength(longer) > width:
            lines.append(word)
        else:
            lines[-1] = longer
    return lines


def list_of(value, most):
    return value[:most] if isinstance(value, list) else []


class Pen:
    def __init__(self):
        self.image = Image.new('1', (WIDTH, HEIGHT), 0)
        self.draw = ImageDraw.Draw(self.image)
        self.draw.fontmode = '1'

    def fit(self, text, width, height):
        """The largest size that fits"""
        size = min(height, width / max(font(100).getlength(text), 1) * 100)
        return max(int(size), 16)

    def text(self, text, x, baseline, size, align='l', width=math.inf, inverted=False):
        """Returns the width it used"""
        face = font(size)
        if face.getlength(text) > width:
            while text and face.getlength(text + '…') > width:
                text = text[:-1]
            text = text.rstrip() + '…'
        self.draw.text((round(x), round(baseline)), text, fill=0 if inverted else 1, font=face, anchor=align + 's')
        return face.getlength(text)

    def box(self, x, y, width, height, filled):
        self.draw.rounded_rectangle((x, y, x + width - 1, y + height - 1), 4, fill=1 if filled else 0, outline=1)

    def bar(self, bar, top):
        self.text(text_of(bar.get('label')), 8, top + 18, 17, width=84)
        self.draw.rectangle((98, top, 317, top + 23), outline=1)
        value = bar.get('value')
        value = min(max(value, 0), 1) if isinstance(value, (int, float)) and math.isfinite(value) else 0
        length = round(214 * value)
        if length:
            self.draw.rectangle((101, top + 3, 100 + length, top + 20), fill=1)
        label = bar.get('text')
        self.text(f'{value:.0%}' if label is None else text_of(label), 388, top + 18, 17, 'r', width=66)

    def tiles(self, tiles, top):
        rows = (len(tiles) + 2) // 3
        height = int((134 - top - (rows - 1) * 4) / rows)
        for i, tile in enumerate(tiles):
            x, y = 6 + i % 3 * 129, top + i // 3 * (height + 4)
            state = tile.get('state')
            solid = state in ('on', 'bad')
            self.box(x, y, 126, height, solid)
            middle, left = y + height // 2, x + 9
            if state in ('ok', 'bad'):
                self.mark(state == 'bad', left, middle - 5, solid)
                left += 19
            else:
                left += round(self.text(str(i + 1), left, middle + 8, 22, inverted=solid)) + 6
            self.text(text_of(tile.get('text')), left, middle + 6, 16, width=x + 123 - left, inverted=solid)

    def mark(self, bad, x, y, inverted):
        lines = [[(0, 0), (10, 10)], [(10, 0), (0, 10)]] if bad else [[(0, 6), (4, 10), (12, 0)]]
        for line in lines:
            self.draw.line([(x + a, y + b) for a, b in line], fill=0 if inverted else 1, width=3)

    def note(self, text):
        """A solid box over the soft keys on the right, for something that needs you"""
        width = min(font(16).getlength(text) + 24, 240)
        self.box(int(388 - width), 104, int(width), 30, True)
        self.text(text, 388 - width / 2, 125, 16, 'm', width=width - 12, inverted=True)

    def soft_keys(self, labels):
        labels = [text_of(label) for label in labels[:4]]
        if not any(labels):
            return
        self.draw.line((0, 138, WIDTH, 138), fill=1)
        for i, label in enumerate(labels):
            if i:
                self.draw.line((i * 99, 138, i * 99, HEIGHT), fill=1)
            self.text(label, i * 99 + 50, 156, 16, 'm', width=93)


def picture(data):
    """A page that a plugin drew itself, or None if it is not the right size"""
    try:
        raw = base64.b64decode(data, validate=True)
        return Image.frombytes('1', (WIDTH, HEIGHT), raw) if len(raw) == 8100 else None
    except (TypeError, ValueError, binascii.Error):
        return None


def draw(page, soft_keys=(), note=None):
    """page is the content of a plugin's page message"""
    image = picture(page.get('image')) if page.get('image') else None
    if image:
        return image
    pen = Pen()
    top = 6
    title, detail, big = (text_of(page.get(name)) for name in ('title', 'detail', 'big'))
    lines = list_of(page.get('lines'), 6)
    bars = [bar for bar in list_of(page.get('bars'), 3) if isinstance(bar, dict)]
    tiles = [tile for tile in list_of(page.get('tiles'), 9) if isinstance(tile, dict)]
    if title or detail:
        used = pen.text(detail, 388, 20, 16, 'r', width=180)
        pen.text(title, 8, 20, 18, width=372 - used)
        pen.draw.line((8, 27, 388, 27), fill=1)
        top = 33
    if tiles:
        pen.tiles(tiles, top)
    else:
        if big:
            size = pen.fit(big, 380, 62 if lines or bars else 100)
            pen.text(big, 8, top + size * 0.80, size)
            top += int(size * 0.80) + 14
        for bar in bars:
            if top + 26 <= 138:
                pen.bar(bar, top)
                top += 34
        for line in lines:
            if top + 20 <= 138:
                pen.text(text_of(line), 8, top + 15, 17, width=380)
                top += 22
    if note:
        pen.note(text_of(note))
    pen.soft_keys(list(soft_keys))
    return pen.image

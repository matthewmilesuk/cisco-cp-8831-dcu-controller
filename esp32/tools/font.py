#!/usr/bin/env python3
"""
Makes core/font.bin: DejaVu Sans Condensed Bold, already drawn at each size, so
the board doesn't have to. Only needed to change the sizes or letters.

    python3 tools/font.py /usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf core/font.bin

The font comes from https://dejavu-fonts.github.io, whose licence allows this.

The file, all numbers little-endian:
  sizes: count (2 bytes), then for each: size (2), letters (2), where they start (4)
  each letter, in order: code (2), advance, width, height, left, up from the baseline (1 each, left and up signed), spare (1), pixels start (4)
  pixels: each row is compared with the one above, then stored as runs of "same" and "different",
          four bits to a run. 15 means 15 and carry on.
"""
import struct
import sys

from PIL import Image, ImageDraw, ImageFont

SMALL = [16, 17, 18, 20, 22]
LARGE = [24, 26, 28, 30, 33, 36, 39, 42, 46, 50, 54, 58, 62, 67, 72, 78, 84, 92, 100]
LATIN = [*range(0x20, 0x7f), *range(0xa0, 0x180), *map(ord, '–—‘’“”„•…‹›€™−×÷←↑→↓≤≥≈')]
REST = [*range(0x384, 0x3cf), *range(0x400, 0x460), *map(ord, '✓✗★☆●○■□▲▼▶◀♪')]


def runs(mask, width, height):
    pixels = [[1 if mask.getpixel((x, y)) else 0 for x in range(width)] for y in range(height)]
    flat = [p ^ (pixels[y - 1][x] if y else 0) for y, row in enumerate(pixels) for x, p in enumerate(row)]
    out, colour, length = [], 0, 0

    def end():
        n = length
        while n >= 15:
            out.append(15)
            n -= 15
        out.append(n)
    for p in flat:
        if p != colour:
            end()
            colour, length = p, 0
        length += 1
    end()
    if len(out) % 2:
        out.append(0)
    return bytes(a << 4 | b for a, b in zip(out[::2], out[1::2]))


def main(source, target):
    sizes, letters, pixels = [], [], b''
    for size in SMALL + LARGE:
        font = ImageFont.truetype(source, size, layout_engine=ImageFont.Layout.BASIC)
        missing = font.getmask('\uffff', mode='1')
        start, count = len(letters), 0
        for code in sorted(set(LATIN + (REST if size in SMALL else []))):
            mask = font.getmask(chr(code), mode='1')
            if code > 0x7e and bytes(mask) == bytes(missing) and mask.size == missing.size:
                continue
            left, top, width, height, data = 0, 0, 0, 0, b''
            # Drawn after a tall letter, as Pillow moves a line up a pixel or not depending on what is in it
            before = 'Ǻ' + ' ' * 4
            image = Image.new('1', (600, 300))
            ink = ImageDraw.Draw(image)
            ink.fontmode = '1'
            ink.text((100, 150), before + chr(code), 1, font, 'ls')
            start_x = 100 + round(font.getlength(before, mode='1'))
            ink.rectangle((0, 0, start_x - size // 2, 300), 0)
            box = image.getbbox()
            if box:
                left, top, width, height = box[0] - start_x, box[1] - 150, box[2] - box[0], box[3] - box[1]
                data = runs(image.crop(box), width, height)
            letters.append((code, round(font.getlength(chr(code), mode='1')), width, height, left, -top, 0, len(pixels)))
            pixels += data
            count += 1
        sizes.append((size, count, start))
    head = 2 + 8 * len(sizes)
    before = head + 12 * len(letters)
    letters = b''.join(struct.pack('<HBBBbbBI', *letter, before + start) for *letter, start in letters)
    with open(target, 'wb') as out:
        out.write(struct.pack('<H', len(sizes)))
        for size, count, start in sizes:
            out.write(struct.pack('<HHI', size, count, head + 12 * start))
        out.write(letters + pixels)
    print(f'{len(sizes)} sizes, {before + len(pixels)} bytes')


if __name__ == '__main__':
    main(*sys.argv[1:])

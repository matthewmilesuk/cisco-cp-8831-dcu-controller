#!/usr/bin/env python3
"""Show a picture on the Cisco 8831 DCU, and leave it there"""
import sys
from pathlib import Path

from PIL import Image, ImageOps

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from cisco_8831_dcu import HEIGHT, WIDTH, CiscoDCU


def load_image(path):
    """Fit any picture to the screen, as 1-bit with dark pixels set"""
    with Image.open(path) as img:
        img = img.convert('L').resize((WIDTH, HEIGHT), Image.Resampling.LANCZOS)
    return ImageOps.invert(img).convert('1', dither=Image.Dither.NONE)


if __name__ == '__main__':
    picture = load_image(HERE / 'eva_unit02_face.png')
    with CiscoDCU() as dcu:
        dcu.lcd.screen(picture)

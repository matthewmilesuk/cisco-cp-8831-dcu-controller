#!/usr/bin/env python3
"""
System information on the Cisco 8831 DCU: overview, CPU, memory, disk, network

    up / top1        previous screen
    down / top2      next screen
    enter            refresh now
    volume + / -     contrast
    Ctrl+C           exit
"""
import platform
import socket
import sys
import time
from pathlib import Path

import psutil
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from cisco_8831_dcu import (CONTRAST_DEFAULT, CONTRAST_MAX, CONTRAST_MIN, HEIGHT,
                            WIDTH, CiscoDCU)

LEFT, RIGHT = 10, 385
GB = 1024 ** 3
MONOSPACE_FONTS = (
    'DejaVuSansMono.ttf', 'LiberationMono-Regular.ttf', 'UbuntuMono-R.ttf',
    'Menlo.ttc',    # macOS
)


def load_font(size):
    for name in MONOSPACE_FONTS:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default(size)


SMALL, MEDIUM, LARGE = load_font(13), load_font(18), load_font(22)


class Page:
    """A blank screen with a heading, and helpers to fill it"""

    def __init__(self, title, font=MEDIUM):
        self.image = Image.new('1', (WIDTH, HEIGHT), 0)
        self.draw = ImageDraw.Draw(self.image)
        self.text(LEFT, 3, title, font)
        self.line(30)

    def text(self, x, y, text, font=SMALL):
        self.draw.text((x, y), text, font=font, fill=1)

    def line(self, y):
        self.draw.line((LEFT, y, RIGHT, y), fill=1)

    def bar(self, y, percent):
        """A bar with its percentage beside it, readable however full it is"""
        end = 335
        self.draw.rectangle((LEFT, y, end, y + 12), outline=1)
        self.draw.rectangle((LEFT, y, LEFT + (end - LEFT) * percent / 100, y + 12), fill=1)
        self.text(end + 8, y - 1, f'{percent:3.0f}%')


def overview_page():
    page = Page(platform.node()[:26], LARGE)
    memory = psutil.virtual_memory()
    minutes = int(time.time() - psutil.boot_time()) // 60
    days, hours = minutes // 1440, minutes // 60 % 24
    page.text(LEFT, 38, f'System: {os_name()[:36]}')
    page.text(LEFT, 56, f'Kernel: {platform.release()[:36]}')
    page.text(LEFT, 74, f'Uptime: {days}d {hours}h {minutes % 60}m')
    page.text(LEFT, 92, f'CPUs:   {psutil.cpu_count()}    RAM: {memory.total / GB:.1f}GB')
    page.line(115)
    page.text(LEFT, 125, f'CPU {psutil.cpu_percent():3.0f}%    MEM {memory.percent:3.0f}%', MEDIUM)
    return page.image


def os_name():
    try:
        return platform.freedesktop_os_release()['PRETTY_NAME']
    except (OSError, KeyError):     # not Linux
        return f'{platform.system()} {platform.mac_ver()[0]}'


def cpu_page():
    page = Page('CPU')
    cores = psutil.cpu_percent(percpu=True)
    page.bar(38, sum(cores) / len(cores))
    # Three columns of six, with the last place saying how many are not shown
    shown = cores if len(cores) <= 18 else cores[:17]
    labels = [f'C{i}: {percent:3.0f}%' for i, percent in enumerate(shown)]
    if len(shown) < len(cores):
        labels.append(f'+{len(cores) - len(shown)} more')
    for i, label in enumerate(labels):
        page.text(LEFT + i // 6 * 130, 60 + i % 6 * 16, label)
    return page.image


def memory_page():
    page = Page('Memory')
    y = 38
    for name, usage in (('RAM', psutil.virtual_memory()), ('Swap', psutil.swap_memory())):
        if usage.total:
            page.text(LEFT, y, f'{name}: {usage.used / GB:.1f}GB of {usage.total / GB:.1f}GB')
            page.bar(y + 19, usage.percent)
            y += 44
    page.text(LEFT, y, f'Available: {psutil.virtual_memory().available / GB:.1f}GB')
    return page.image


def disk_page():
    page = Page('Disks')
    y = 36
    for partition in psutil.disk_partitions():
        try:
            usage = psutil.disk_usage(partition.mountpoint)
        except OSError:     # an empty drive, or no permission
            continue
        page.text(LEFT, y, f'{partition.mountpoint[:22]}  {usage.used / GB:.0f}GB of {usage.total / GB:.0f}GB')
        page.bar(y + 18, usage.percent)
        y += 42
        if y > HEIGHT - 36:
            break
    return page.image


def network_page():
    """IPv4 addresses of the interfaces that are up"""
    page = Page('Network')
    stats = psutil.net_if_stats()
    lines = [f'{name[:15]:15} {address.address}'
             for name, addresses in psutil.net_if_addrs().items()
             for address in addresses
             if address.family == socket.AF_INET
             and not address.address.startswith('127.')
             and name in stats and stats[name].isup]
    if len(lines) > 7:
        lines[6:] = [f'+{len(lines) - 6} more']
    for i, line in enumerate(lines or ['Not connected']):
        page.text(LEFT, 38 + i * 17, line)
    return page.image


# Each page, and how often to refresh it in seconds
PAGES = ((overview_page, 2), (cpu_page, 1), (memory_page, 3), (disk_page, 5), (network_page, 5))


def run(dcu):
    current = 0
    contrast = CONTRAST_DEFAULT
    refresh_at = 0
    while dcu.is_connected:
        if time.monotonic() >= refresh_at:
            page, interval = PAGES[current]
            dcu.lcd.screen(page())
            refresh_at = time.monotonic() + interval

        event = dcu.get_keypress()
        key = event['key'] if event else None
        if key in ('up', 'top1', 'down', 'top2', 'enter'):
            step = {'up': -1, 'top1': -1, 'enter': 0}.get(key, 1)
            current = (current + step) % len(PAGES)
            refresh_at = 0
        elif key in ('volume_up', 'volume_down'):
            contrast += 1 if key == 'volume_up' else -1
            contrast = max(CONTRAST_MIN, min(CONTRAST_MAX, contrast))
            dcu.lcd.contrast(contrast)


if __name__ == '__main__':
    print(__doc__)
    try:
        with CiscoDCU() as dcu:
            run(dcu)
    except KeyboardInterrupt:
        pass

"""How this machine is, for the home page"""
import os
import re
import shutil
import socket
import subprocess
from pathlib import Path

REAL_DISKS = {'ext2', 'ext3', 'ext4', 'xfs', 'btrfs', 'zfs', 'f2fs', 'bcachefs'}
NEARLY_FULL = 0.90
LOW_MEMORY = 0.05


def address():
    """The address used to reach other networks. Nothing is sent to find out."""
    for family, somewhere in ((socket.AF_INET, '192.0.2.1'), (socket.AF_INET6, '2001:db8::1')):
        with socket.socket(family, socket.SOCK_DGRAM) as s:
            try:
                s.connect((somewhere, 9))
                return s.getsockname()[0]
            except OSError:
                pass
    return None


def uptime():
    minutes = int(float(Path('/proc/uptime').read_text().split()[0]) // 60)
    days, hours = minutes // 1440, minutes // 60 % 24
    if days:
        return f'{days} day{"s" * (days > 1)}'
    return f'{hours} hour{"s" * (hours > 1)}' if hours else f'{minutes} min'


def full_disks():
    seen = set()
    for line in Path('/proc/mounts').read_text().splitlines():
        device, where, kind, options = line.split()[:4]
        # A read-only disk is often full on purpose
        if kind not in REAL_DISKS or device in seen or 'ro' in options.split(','):
            continue
        seen.add(device)
        where = re.sub(r'\\(\d{3})', lambda m: chr(int(m[1], 8)), where)
        try:
            disk = shutil.disk_usage(where)
        except OSError:
            continue
        # As df does, leaving out the space kept for root
        used = disk.used / max(disk.used + disk.free, 1)
        if used >= NEARLY_FULL:
            yield f'{where} is {used:.0%} full'


def low_memory():
    numbers = dict(re.findall(r'^(\w+):\s+(\d+)', Path('/proc/meminfo').read_text(), re.M))
    if int(numbers.get('MemAvailable', 1)) / int(numbers.get('MemTotal', 1)) < LOW_MEMORY:
        yield 'Memory is nearly full'


def failed_services():
    try:
        listing = subprocess.run(['systemctl', '--failed', '--plain', '--no-legend', '--no-pager'],
                                 capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        return
    names = [line.split()[0].removesuffix('.service') for line in listing.splitlines() if line.strip()]
    if len(names) == 1:
        yield f'{names[0]} failed'
    elif names:
        yield f'{len(names)} services failed'


def check():
    """{'name', 'address', 'problems', 'remark'}, with the worst problems first"""
    problems = []
    for look in (failed_services, full_disks, low_memory):
        try:
            problems += look()
        except (OSError, ValueError):
            pass        # not every machine or container shows everything
    where = address()
    try:
        remark = 'Restart needed for updates' if os.path.exists('/run/reboot-required') else f'All well, up {uptime()}'
    except (OSError, ValueError):
        remark = 'All well'
    return {'name': socket.gethostname().split('.')[0], 'address': where or 'No network', 'problems': problems, 'remark': remark}

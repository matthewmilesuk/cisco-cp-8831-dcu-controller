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

MDSTAT = Path('/proc/mdstat')
ZFS_POOLS = Path('/proc/spl/kstat/zfs')
SENSORS = Path('/sys/class/hwmon')
# For a processor that gives no limit, or a Raspberry Pi, which slows down long before the limit it gives
USUAL_LIMITS = {'k10temp': 95, 'zenpower': 95, 'coretemp': 95, 'cpu_thermal': 80}
# Motherboard chips often have inputs with nothing connected, which read as nonsense
UNSURE_CHIPS = ('nct', 'it8', 'w83', 'f71')
NEAR_LIMIT = 5              # degrees below the point where a part protects itself
_too_hot = {}               # sensor: how many looks in a row it has been too hot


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


def output_of(*command):
    """What it says, or nothing if it is missing or stuck"""
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=10, env={**os.environ, 'LC_ALL': 'C'}).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ''


def failed_services():
    listing = output_of('systemctl', '--failed', '--plain', '--no-legend', '--no-pager')
    names = [line.split()[0].removesuffix('.service') for line in listing.splitlines() if line.strip()]
    if len(names) == 1:
        yield f'{names[0]} failed'
    elif names:
        yield f'{len(names)} services failed'


def unhealthy_pools():
    """ZFS pools that have lost a disk or found errors"""
    if not ZFS_POOLS.is_dir():
        return
    # The kernel says how each pool is. It answers even when a pool is stuck, and needs no permission.
    states = {file.parent.name: file.read_text().strip() for file in sorted(ZFS_POOLS.glob('*/state'))}
    troubled = {pool: state for pool, state in states.items() if state != 'ONLINE'}
    if not troubled:
        # zpool also knows about errors in a pool that is still online. The service's own limits
        # keep it from asking, unless you allow that. See linux/README.md.
        for part in re.split(r'^ *pool: ', output_of('zpool', 'status', '-x'), flags=re.M)[1:]:
            state = re.search(r'^ *state: (\S+)', part, re.M)
            troubled[part.split()[0]] = state[1] if state else 'ONLINE'
    for pool, state in troubled.items():
        yield f'Pool {pool} has errors' if state == 'ONLINE' else f'Pool {pool} is {state.lower()}'


def degraded_raid():
    """Linux software RAID with a disk missing"""
    if not MDSTAT.exists():
        return
    for name, about in re.findall(r'^(md\S*) : (.*(?:\n[ \t]+.*)*)', MDSTAT.read_text(), re.M):
        disks = re.search(r'\[(\d+)/(\d+)\] \[[U_]+\]', about)
        if about.startswith('broken') or (about.startswith('inactive') and 'external:' not in about):
            yield f'RAID {name} is not working'
        elif disks and int(disks[2]) < int(disks[1]):
            yield f'RAID {name} is rebuilding' if 'recovery' in about else f'RAID {name} is missing a disk'


def degrees(file):
    """None if it has no such file, or the number can't be right"""
    try:
        value = int(file.read_text()) / 1000
    except (OSError, ValueError):
        return None
    return value if 0 < value < 125 else None


def part_name(chip, kind):
    """What a person would call the thing this sensor is in"""
    if kind in USUAL_LIMITS:
        return 'Processor'
    if kind == 'drivetemp':
        return next((f'Disk {disk.name}' for disk in chip.glob('device/block/*')), 'A disk')
    if kind == 'nvme':
        return f'Disk {(chip / "device").resolve().name}'
    return kind


def high_temperatures():
    """
    Parts at their own limit, on two looks in a row. No number is given, as one
    that keeps changing would keep lighting the screen.
    """
    hot = set()
    for file in SENSORS.glob('hwmon*/temp*_input'):
        chip = file.parent
        try:
            kind = (chip / 'name').read_text().strip()
        except OSError:
            continue
        if kind.startswith(UNSURE_CHIPS):
            continue
        now, highest, usual = (degrees(file.with_name(file.name.replace('_input', end))) for end in ('_input', '_crit', '_max'))
        limit = highest - NEAR_LIMIT if highest else usual
        if kind in USUAL_LIMITS:
            limit = min(limit or 125, USUAL_LIMITS[kind])
        if now is None or limit is None:
            continue
        looks = _too_hot.get(file, 0)
        # Once it is hot, it has to cool a little further before that is over
        _too_hot[file] = looks + 1 if now >= limit - (3 if looks > 1 else 0) else 0
        if _too_hot[file] > 1:
            hot.add(part_name(chip, kind))
    for name in sorted(hot):
        yield f'{name} is too hot'


def check():
    """{'name', 'address', 'problems', 'remark'}, with the worst problems first"""
    problems = []
    for look in (unhealthy_pools, degraded_raid, failed_services, high_temperatures, full_disks, low_memory):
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
